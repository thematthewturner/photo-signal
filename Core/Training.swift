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
    struct Frame: Codable, Hashable {
        let id, digest, revision: String
    }
    struct Vote: Codable {
        let first, second: Frame
        let choice: Int
    }
    let frameVotes: [Vote]?
    let methods: [String]
    let examples: [Example]
    static let names = ["Baseline","Technical","Warmth proxy","Significance proxy"]
    static let order = ["No","Maybe","Yes"]
}

package struct TrainingReview: Sendable {
    fileprivate let entries: [Highlight]
    fileprivate let votes: [(Photo, Photo, Int)]
    package var voteCount: Int { votes.count }
    package let existingVotes: Int
    package let unavailableVotes: Int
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
              !file.examples.isEmpty || file.frameVotes?.isEmpty == false else { throw CatalogIssue.invalid }
        var seen = Set<[String]>(), entries = [Highlight]()
        var unavailable = 0, unrated = 0, existing = 0, unversioned = 0
        var votes = [(Photo, Photo, Int)]()
        var existingVotes = 0, unavailableVotes = 0
        var pairs = Set<[TrainingFile.Frame]>()
        let store = try ratingStore()
        let indexed = Set(try months())
        try CatalogReader.readDisplay(base.appendingPathComponent("catalog.sqlite")) { reader in
            func resolve(_ frame: TrainingFile.Frame) throws -> Photo? {
                var month: String?
                try reader.rows("SELECT created_at FROM assets WHERE asset_id=? AND active=1 AND media_type=1",
                                parameters: [frame.id]) { row in
                    month = Store.text(row, 0).map { String($0.prefix(7)) }
                }
                guard let month, indexed.contains(month) else { return nil }
                let rows = try page(month: month, query: "", favorites: false, ids: [frame.id])
                guard rows.count == 1, let photo = rows.first, photo.id == frame.id,
                      photo.hash == frame.digest, photo.revision == frame.revision else { return nil }
                return photo
            }
            for vote in file.frameVotes ?? [] {
                try Task.checkCancellation()
                let a = vote.first, b = vote.second
                guard a.id < b.id, a.digest != b.digest, FrameChoice(rawValue: vote.choice) != nil,
                      [a.id,b.id,a.digest,b.digest,a.revision,b.revision].allSatisfy({ !$0.isEmpty && !$0.utf8.contains(0) }),
                      pairs.insert([a,b]).inserted else { throw CatalogIssue.invalid }
                guard let first = try resolve(a), let second = try resolve(b) else {
                    unavailableVotes += 1
                    continue
                }
                if try frameChoice(first, second) != nil { existingVotes += 1; continue }
                votes.append((first, second, vote.choice))
            }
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
        return TrainingReview(entries: entries, votes: votes, existingVotes: existingVotes,
                              unavailableVotes: unavailableVotes, unavailable: unavailable, unrated: unrated,
                              existing: existing, unversioned: unversioned)
    }

    package func importTraining(_ review: TrainingReview, includeVotes: Bool = true) throws -> Int {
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
            guard includeVotes else { return inserted }
            for (first, second, choice) in review.votes {
                try Task.checkCancellation()
                var values = [Store.Value]()
                for photo in [first, second] {
                    guard let revision = photo.revision,
                          try reviewedPhotos(month: photo.month, ids: [photo.id]) == [photo]
                    else { throw CatalogIssue.invalid }
                    values += [.text(photo.id), .text(photo.hash), .text(revision)]
                }
                try db.execute("INSERT INTO frame_votes VALUES(?,?,?,?,?,?,?) ON CONFLICT DO NOTHING",
                               values + [.int(Int64(choice))])
                inserted += Int(sqlite3_changes(db.handle))
            }
            return inserted
        }
    }

    package func exportTraining() throws -> Data {
        var rows = [TrainingFile.Example]()
        let db = try ratingStore()
        var votes = [TrainingFile.Vote]()
        try db.transaction {
            try db.execute("SELECT a,hash_a,revision_a,b,hash_b,revision_b,vote FROM frame_votes ORDER BY 1,2,3,4,5,6") { row in
                let fields = (0...5).compactMap { Store.text(row, Int32($0)) }
                let choice = Int(sqlite3_column_int64(row, 6))
                guard fields.count == 6, FrameChoice(rawValue: choice) != nil else { throw CatalogIssue.invalid }
                votes.append(.init(first: .init(id: fields[0], digest: fields[1], revision: fields[2]),
                                   second: .init(id: fields[3], digest: fields[4], revision: fields[5]),
                                   choice: choice))
            }
            try db.execute("SELECT * FROM ratings ORDER BY asset,digest,revision") { row in
                guard let id = Store.text(row,0), let digest = Store.text(row,1), let revision = Store.text(row,2) else { throw CatalogIssue.invalid }
                let label = Int(sqlite3_column_int(row,6))
                guard TrainingFile.order.indices.contains(label) else { throw CatalogIssue.invalid }
                let scores = [0.0, sqlite3_column_double(row,3), sqlite3_column_double(row,4), sqlite3_column_double(row,5)]
                rows.append(.init(id: id, labels: .init(keeper: TrainingFile.order[label], must: nil),
                                  revision: revision, digest: digest, scores: scores))
            }
        }
        guard !rows.isEmpty || !votes.isEmpty else { throw HighlightError.insufficientRatings }
        let data = try JSONEncoder().encode(TrainingFile(frameVotes: votes, methods: TrainingFile.names, examples: rows))
        guard data.count <= 16 * 1024 * 1024 else { throw CatalogIssue.invalid }
        return data
    }
}
