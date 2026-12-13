import Foundation
import SQLite3

private struct TrainingFile: Codable {
    struct Labels: Codable {
        let keeper: String?
        let must: Bool?
    }
    struct Example: Codable {
        let id: String
        let labels: Labels?
        let revision: String?
        let digest: String?
        let scores: [Double]?
    }
    let methods: [String]
    let examples: [Example]
    static let names = ["Baseline","Technical","Warmth proxy","Significance proxy"]
    static let order = ["No","Maybe","Yes"]
}

package struct TrainingReview: Sendable {
    fileprivate let entries: [Highlight]
    package let unavailable: Int
    package let unrated: Int
    package let existing: Int
    package let unversioned: Int
    package var count: Int { entries.count }
}

extension Library {
    package func reviewTraining(_ data: Data) throws -> TrainingReview {
        guard data.count <= 16 * 1024 * 1024 else { throw CatalogIssue.invalid }
        let file = try JSONDecoder().decode(TrainingFile.self, from: data)
        guard file.methods.dropFirst().prefix(3).elementsEqual(TrainingFile.names.dropFirst()),
              !file.examples.isEmpty else { throw CatalogIssue.invalid }
        var seen = Set<[String]>(), entries = [Highlight]()
        var unavailable = 0, unrated = 0, existing = 0, unversioned = 0
        let store = try ratingStore()
        let indexed = Set(try months())
        try CatalogReader.read(base.appendingPathComponent("catalog.sqlite")) { reader in
            for example in file.examples {
                try Task.checkCancellation()
                let id = example.id
                guard !id.isEmpty, !id.utf8.contains(0), seen.insert([id,example.revision ?? "",example.digest ?? ""]).inserted else { throw CatalogIssue.invalid }
                guard let label = example.labels?.keeper, !label.isEmpty else { unrated += 1; continue }
                guard let value = TrainingFile.order.firstIndex(of: label) else { throw CatalogIssue.invalid }
                var pick: Highlight?
                try reader.rows("""
                    SELECT a.created_at,s.classification_json,
                      (SELECT count(*) FROM people p WHERE p.asset_id=a.asset_id AND p.source='apple_photos')
                    FROM assets a JOIN semantic_metadata s USING(asset_id)
                    WHERE a.asset_id=? AND a.active=1 AND a.media_type=1 AND a.modified_at=s.source_modified_at
                    """, parameters: [id]) { row in
                    guard let date = Store.text(row,0), let raw = Store.text(row,1),
                          let record = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String:Any],
                          ["photo","panorama"].contains(record["image_type"] as? String ?? "") else { return }
                    let month = String(date.prefix(7))
                    guard indexed.contains(month) else { return }
                    let matches = try page(month: month, query: "", favorites: false, ids: [id])
                    guard matches.count == 1, let photo = matches.first,
                          example.revision == nil || example.revision == photo.revision,
                          example.digest == nil || example.digest == photo.hash else { return }
                    let count = Int(sqlite3_column_int(row,2))
                    pick = Highlight(photo, record, count, Date(timeIntervalSince1970: 0), SIMD3(0.25,0.3,0.45),
                                     example.labels?.must == true ? 2 : value)
                }
                guard let pick else { unavailable += 1; continue }
                if try store.integer("SELECT count(*) FROM ratings WHERE asset=? AND digest=? AND revision=?",
                    [.text(id),.text(pick.photo.hash),.text(pick.photo.revision ?? "")]) > 0 {
                    existing += 1
                    continue
                }
                if example.revision == nil || example.digest == nil { unversioned += 1 }
                entries.append(pick)
            }
        }
        return TrainingReview(entries: entries, unavailable: unavailable, unrated: unrated,
                              existing: existing, unversioned: unversioned)
    }

    package func importTraining(_ review: TrainingReview) throws -> Int {
        let db = try ratingStore()
        return try db.transaction {
            var inserted = 0
            for pick in review.entries {
                try Task.checkCancellation()
                guard let rating = pick.rating, let revision = pick.photo.revision,
                      try reviewedPhotos(month: pick.photo.month, ids: [pick.id]) == [pick.photo]
                else { throw CatalogIssue.invalid }
                try db.execute("""
                    INSERT INTO ratings VALUES(?,?,?,?,?,?,?) ON CONFLICT(asset,digest,revision) DO NOTHING
                    """, [.text(pick.id),.text(pick.photo.hash),.text(revision),.double(pick.features.x),
                          .double(pick.features.y),.double(pick.features.z),.int(Int64(rating))])
                inserted += Int(sqlite3_changes(db.handle))
            }
            return inserted
        }
    }

    package func exportTraining() throws -> Data {
        var rows = [TrainingFile.Example]()
        let db = try ratingStore()
        try db.execute("SELECT * FROM ratings ORDER BY asset,digest,revision") { row in
            guard let id = Store.text(row,0), let digest = Store.text(row,1), let revision = Store.text(row,2) else { throw CatalogIssue.invalid }
            let label = Int(sqlite3_column_int(row,6))
            guard TrainingFile.order.indices.contains(label) else { throw CatalogIssue.invalid }
            let scores = [0.0, sqlite3_column_double(row,3), sqlite3_column_double(row,4), sqlite3_column_double(row,5)]
            rows.append(.init(id: id, labels: .init(keeper: TrainingFile.order[label], must: nil),
                              revision: revision, digest: digest, scores: scores))
        }
        guard !rows.isEmpty else { throw HighlightError.insufficientRatings }
        return try JSONEncoder().encode(TrainingFile(methods: TrainingFile.names, examples: rows))
    }
}
