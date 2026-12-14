import Foundation

/// Review decisions never change attempts, quarantine, consent or the cap.
package struct HeldRequest: Sendable, Equatable {
    package let month: String
    package let number: Int64
    package let nanodollars: Int64
    package let retained: Bool
    fileprivate let fingerprint: String
}

package struct HoldReview: Sendable {
    private let base: URL
    package init(base: URL) { self.base = base }
    private var decisions: URL { base.appendingPathComponent("hold-review.sqlite") }

    package func requests() throws -> [HeldRequest] {
        try locked { $0 }
    }

    package func retain(_ request: HeldRequest, confirmed: Bool) throws {
        guard confirmed else { throw IndexIssue.consent }
        try locked { rows in
            guard !request.retained, rows.contains(request) else { throw IndexIssue.review }
            let db = try Store(decisions)
            try db.transaction {
                try db.script("CREATE TABLE IF NOT EXISTS retained(fingerprint TEXT PRIMARY KEY, reviewed_at TEXT NOT NULL)")
                try db.execute("INSERT INTO retained VALUES(?,?)",
                               [.text(request.fingerprint), .text(ISO8601DateFormatter().string(from: Date()))])
            }
        }
    }

    private func locked<T>(_ body: ([HeldRequest]) throws -> T) throws -> T {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: base.appendingPathComponent("READ_ONLY_RECOVERY").path) else {
            throw IndexIssue.consent
        }
        let root = base.appendingPathComponent("cloud-index")
        guard fm.fileExists(atPath: root.path) else { return try body([]) }
        guard try root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
            throw CatalogIssue.unsafePath
        }
        let lease = try WorkerLease(root)
        defer { withExtendedLifetime(lease) {} }
        var retained = Set<String>()
        if fm.fileExists(atPath: decisions.path) {
            try CatalogReader.read(decisions) { reader in
                try reader.rows("SELECT fingerprint FROM retained") { row in
                    guard let key = Store.text(row,0) else { throw CatalogIssue.invalid }
                    retained.insert(key)
                }
            }
        }
        var rows = [HeldRequest]()
        let folders = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey,.isSymbolicLinkKey])
        for folder in folders.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
            try Task.checkCancellation()
            let info = try folder.resourceValues(forKeys: [.isDirectoryKey,.isSymbolicLinkKey])
            guard info.isSymbolicLink == false else { throw CatalogIssue.unsafePath }
            guard info.isDirectory == true else { continue }
            let file = folder.appendingPathComponent("run.sqlite")
            guard fm.fileExists(atPath: file.path) else { throw CatalogIssue.missing }
            let month = folder.lastPathComponent
            try CatalogReader.read(file) { reader in
                try reader.rows(BillingGuard.query + " WHERE cost IS NULL ORDER BY id") { row in
                    var amount = IndexTotals()
                    try amount.include(row)
                    let entry = try BillingGuard.Entry(row: row)
                    let key = sha256(try JSONEncoder().encode([month, String(entry.id), entry.identity]))
                    rows.append(HeldRequest(month: month, number: entry.id, nanodollars: amount.held,
                                            retained: retained.contains(key), fingerprint: key))
                }
            }
        }
        return try body(rows)
    }
}
