import Foundation

package struct PhotoGroup: Sendable {
    package let id: String
    package let name: String
    package let tag: Bool
    package let count: Int
}

extension Library {
    var organization: URL { base.appendingPathComponent("organization.sqlite") }

    private func organizer() throws -> Store {
        let db = try Store(organization)
        try db.script("""
            CREATE TABLE IF NOT EXISTS groups_v1(id TEXT PRIMARY KEY,name TEXT NOT NULL,
              tag INTEGER NOT NULL, normalized TEXT NOT NULL, UNIQUE(tag,normalized));
            CREATE TABLE IF NOT EXISTS members(group_id TEXT REFERENCES groups_v1(id) ON DELETE CASCADE,
              asset_id TEXT NOT NULL, PRIMARY KEY(group_id,asset_id));
            CREATE INDEX IF NOT EXISTS member_asset ON members(asset_id,group_id);
            """)
        return db
    }

    package func memberships(of photo: Photo) throws -> [String] {
        guard FileManager.default.fileExists(atPath: organization.path) else { return [] }
        return try CatalogReader.readDisplay(organization) { reader in
            var labels = [String]()
            try reader.rows("""
                SELECT name,tag FROM members JOIN groups_v1 ON id=group_id
                WHERE asset_id=? ORDER BY tag,normalized
                """, parameters: [photo.id]) { row in
                guard let name = Store.text(row,0) else { throw CatalogIssue.invalid }
                labels.append(Store.text(row,1) == "1" ? "#" + name : name)
            }
            return labels
        }
    }

    package func groups() throws -> [PhotoGroup] {
        guard FileManager.default.fileExists(atPath: organization.path) else { return [] }
        var result = [PhotoGroup]()
        try organizer().execute("""
            SELECT id,name,tag,count(asset_id) FROM groups_v1 LEFT JOIN members ON group_id=id
            GROUP BY id ORDER BY tag,normalized
            """) { row in
            guard let id = Store.text(row,0), let name = Store.text(row,1),
                  let count = Int(Store.text(row,3) ?? "") else { throw CatalogIssue.invalid }
            result.append(PhotoGroup(id: id, name: name, tag: Store.text(row,2) == "1", count: count))
        }
        return result
    }

    package func createGroup(_ title: String, tag: Bool, photos: [Photo]) throws {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...100).contains(name.count), name.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw CatalogIssue.invalid
        }
        let db = try organizer(), id = UUID().uuidString
        try db.transaction {
            try db.execute("INSERT INTO groups_v1 VALUES(?,?,?,?) ON CONFLICT(tag,normalized) DO NOTHING",
                           [.text(id), .text(name), .int(tag ? 1 : 0), .text(name.lowercased().precomposedStringWithCanonicalMapping)])
            try db.requireChange()
            try assign(db, id, photos, false)
        }
    }

    private func assign(_ db: Store, _ id: String, _ photos: [Photo], _ remove: Bool) throws {
        for photo in photos {
            try db.execute(remove ? "DELETE FROM members WHERE group_id=? AND asset_id=?" :
                "INSERT OR IGNORE INTO members VALUES(?,?)", [.text(id),.text(photo.id)])
        }
    }

    package func updateGroup(_ group: PhotoGroup, photos: [Photo], remove: Bool) throws {
        let db = try organizer()
        try db.transaction { try assign(db, group.id, photos, remove) }
    }
}
