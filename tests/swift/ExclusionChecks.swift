import Foundation
import SQLite3
import PhotoSignalCore

/// Probe the reservation boundary without authorizing a single dispatch.
func checkExclusions(root: URL) throws {
    let fm = FileManager.default
    guard root.path.hasPrefix(fm.temporaryDirectory.resolvingSymlinksInPath().path + "/"),
          root.lastPathComponent.hasPrefix("exclusion-") else { throw CatalogIssue.unsafePath }
    let history = root.appendingPathComponent("cloud-index")
    let expected = try JSONDecoder().decode([Int64].self, from: Data(contentsOf: root.appendingPathComponent("totals.json")))
    let folders = try fm.contentsOfDirectory(at: history, includingPropertiesForKeys: nil)
        .filter { fm.fileExists(atPath: $0.appendingPathComponent("run.sqlite").path) }
    guard !folders.isEmpty, !fm.fileExists(atPath: history.appendingPathComponent("2099-12").path)
    else { throw CatalogIssue.invalid }
    let ledger = try IndexLedger(base: root, month: "2099-12", contract: fixtureContract())
    let baseline = ledger.totals
    guard [Int64(baseline.requests), baseline.spent, baseline.held] == expected else { throw CatalogIssue.invalid }
    let fresh = UUID().uuidString
    func probe(_ asset: String, _ hash: String, _ expectedIssue: IndexIssue) throws {
        let input = IndexInput(asset: asset, version: fresh, preview: hash, path: "unused", sample: "probe")
        do {
            _ = try ledger.reserve(input) { false }
            throw CatalogIssue.invalid
        } catch let issue as IndexIssue {
            guard issue == expectedIssue else { throw CatalogIssue.invalid }
        }
    }
    let available = baseline.spent <= Pricing.cap - Pricing.reservation - baseline.held
    try probe(fresh, fresh, available ? .consent : .budget)
    var attempts = 0
    for folder in folders {
        let file = folder.appendingPathComponent("run.sqlite")
        guard try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
            throw CatalogIssue.unsafePath
        }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK else {
            throw CatalogIssue.unreadable
        }
        let query = """
            SELECT j.asset_id,j.input_sha256,j.analysis_input_sha256,a.id
            FROM jobs j LEFT JOIN attempts a ON a.job_id=j.job_id
            WHERE a.id IS NOT NULL OR j.status IN ('success','failed','unknown','running')
                OR j.classification_json IS NOT NULL
            """
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { throw CatalogIssue.invalid }
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW, let id = sqlite3_column_text(statement, 0),
                  let hash = sqlite3_column_text(statement, 1) else { throw CatalogIssue.invalid }
            if sqlite3_column_type(statement, 3) != SQLITE_NULL { attempts += 1 }
            try probe(String(cString: id), fresh, .review)
            try probe(fresh, String(cString: hash), .review)
            if let analyzed = sqlite3_column_text(statement, 2), analyzed.pointee != 0 {
                try probe(fresh, String(cString: analyzed), .review)
            }
        }
    }
    guard attempts == baseline.requests, ledger.totals == baseline, ledger.batchCount == 0 else {
        throw CatalogIssue.invalid
    }
}
