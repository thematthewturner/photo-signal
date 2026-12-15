import Foundation
import SQLite3

/// A vote is independent of either frame's individual keeper rating.
package enum FrameChoice: Int, Sendable {
    case left = -1, tie = 0, right = 1
}

extension Library {
    private func comparison(_ left: Photo, _ right: Photo) throws -> (Store, [Store.Value], Int) {
        guard left.id != right.id, left.hash != right.hash else { throw CatalogIssue.invalid }
        let order = left.id < right.id ? 1 : -1
        var key = [Store.Value]()
        for photo in order == 1 ? [left,right] : [right,left] {
            guard let revision = photo.revision, !revision.isEmpty,
                  try reviewedPhotos(month: photo.month, ids: [photo.id]) == [photo]
            else { throw CatalogIssue.invalid }
            key += [.text(photo.id), .text(photo.hash), .text(revision)]
        }
        let db = try ratingStore()
        try db.script("""
            CREATE TABLE IF NOT EXISTS frame_votes(
                a TEXT NOT NULL, hash_a TEXT NOT NULL, revision_a TEXT NOT NULL,
                b TEXT NOT NULL, hash_b TEXT NOT NULL, revision_b TEXT NOT NULL,
                vote INTEGER NOT NULL CHECK(vote IN (-1,0,1)),
                PRIMARY KEY(a,hash_a,revision_a,b,hash_b,revision_b))
            """)
        return (db, key, order)
    }

    package func frameChoice(_ left: Photo, _ right: Photo) throws -> FrameChoice? {
        let (db, key, order) = try comparison(left, right)
        var choice: FrameChoice?
        try db.execute("""
            SELECT vote FROM frame_votes WHERE a=? AND hash_a=? AND revision_a=?
                AND b=? AND hash_b=? AND revision_b=?
            """, key) { row in
            guard let result = FrameChoice(rawValue: order * Int(sqlite3_column_int(row, 0)))
            else { throw CatalogIssue.invalid }
            choice = result
        }
        return choice
    }

    package func chooseFrame(_ choice: FrameChoice, _ left: Photo, _ right: Photo) throws {
        let (db, key, order) = try comparison(left, right)
        try db.execute("""
            INSERT INTO frame_votes VALUES(?,?,?,?,?,?,?)
            ON CONFLICT(a,hash_a,revision_a,b,hash_b,revision_b) DO UPDATE SET vote=excluded.vote
            """, key + [.int(Int64(order * choice.rawValue))])
    }
}
