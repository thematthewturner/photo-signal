import Foundation
import SQLite3
import CryptoKit

/// An independent, append-only record of what the native worker has already
/// counted. Replacing a monthly file cannot silently erase a charge or hold.
final class BillingGuard {
    struct Entry {
        let id: Int64
        let identity: String
        let state: String

        init(row: OpaquePointer) throws {
            guard sqlite3_column_type(row, 3) == SQLITE_INTEGER,
                  let status = Store.text(row, 0) else { throw CatalogIssue.invalid }
            id = sqlite3_column_int64(row, 3)
            let job = Store.text(row, 4)
            let started = Store.text(row, 5)
            let reservation = sqlite3_column_type(row, 2) == SQLITE_NULL ? nil :
                String(sqlite3_column_double(row, 2).bitPattern)
            let values: [String?] = [job, started, reservation]
            identity = sha256(try JSONEncoder().encode(values))
            if sqlite3_column_type(row, 1) == SQLITE_NULL {
                // Recovery changes running to unknown without releasing its hold.
                state = "held"
            } else {
                state = status + "/" + String(sqlite3_column_double(row, 1).bitPattern)
            }
        }
    }

    static let query = "SELECT status,cost,reservation,id,job_id,started FROM attempts"
    private let db: Store
    private var expected: [String:Int] = [:]
    private var observed = Set<String>()

    init(base: URL, required: Bool) throws {
        let url = base.appendingPathComponent("billing-guard.sqlite")
        let exists = FileManager.default.fileExists(atPath: url.path)
        if required && !exists { throw CatalogIssue.missing }
        db = try Store(url)
        if exists {
            guard try db.integer("PRAGMA user_version") == 1 else { throw CatalogIssue.invalid }
            try CatalogReader(db: db.handle).validate()
        } else {
            try db.transaction {
                try db.script("""
                    CREATE TABLE history(month TEXT NOT NULL, attempt INTEGER NOT NULL,
                      identity TEXT NOT NULL, state TEXT NOT NULL, PRIMARY KEY(month,attempt));
                    PRAGMA user_version=1;
                    """)
            }
        }
        try db.execute("SELECT month,count(*) FROM history GROUP BY month") { row in
            guard let key = Store.text(row,0) else { throw CatalogIssue.invalid }
            expected[key] = Int(sqlite3_column_int64(row,1))
        }
    }

    private func append(_ entry: Entry, month: String) throws {
        try db.execute("INSERT INTO history VALUES(?,?,?,?)",
                       [.text(month),.int(entry.id),.text(entry.identity),.text(entry.state)])
    }

    func check(_ entries: [Entry], month: String) throws {
        var previous = [Int64:(String,String)]()
        try db.execute("SELECT attempt,identity,state FROM history WHERE month=?", [.text(month)]) { row in
            guard let identity = Store.text(row,1), let state = Store.text(row,2) else { throw CatalogIssue.invalid }
            previous[sqlite3_column_int64(row,0)] = (identity,state)
        }
        var additions = [Entry]()
        for entry in entries {
            if let record = previous.removeValue(forKey: entry.id) {
                guard record == (entry.identity,entry.state) else { throw IndexIssue.review }
            } else { additions.append(entry) }
        }
        guard previous.isEmpty else { throw CatalogIssue.missing }
        if !additions.isEmpty {
            try db.transaction { for entry in additions { try append(entry, month: month) } }
        }
        observed.insert(month)
    }

    func finish() throws {
        guard Set(expected.keys).isSubset(of: observed) else { throw CatalogIssue.missing }
    }

    func record(_ id: Int64, in store: Store, month: String, settlement: Bool) throws {
        var found = false
        try store.execute(Self.query + " WHERE id=?", [.int(id)]) { row in
            let entry = try Entry(row: row)
            if settlement {
                try db.execute("""
                    UPDATE history SET state=? WHERE month=? AND attempt=? AND identity=? AND state='held'
                    """, [.text(entry.state),.text(month),.int(id),.text(entry.identity)])
                try db.requireChange()
            } else { try append(entry, month: month) }
            found = true
        }
        guard found else { throw CatalogIssue.missing }
    }
}
