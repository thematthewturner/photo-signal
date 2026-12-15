import Foundation
import SQLite3
import PhotoSignalCore
import Darwin

private let contract = IndexContract(prompt: Data("prompt".utf8), schema: Data("schema".utf8))
private let sample = IndexInput(asset: "sample", version: "1", preview: "fixture", path: "unit", sample: "1")

func crashLedgerChild(root: URL) throws {
    let ledger = try IndexLedger(base: root, month: "2000-02", contract: contract)
    let interrupted = IndexInput(asset: "interrupted", version: "1", preview: "interrupted-hash", path: "unit", sample: "2")
    _ = try ledger.reserve(interrupted) { true }
    kill(getpid(), SIGKILL)
}

private func expect(_ error: IndexIssue, _ body: () throws -> Void) throws {
    do {
        try body()
        fatalError("Expected ledger rejection")
    } catch let actual as IndexIssue {
        precondition(actual == error)
    }
}

private func inspectLedger(_ file: URL, sql: String) throws -> String {
    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { throw CatalogIssue.missing }
    var stmt: OpaquePointer?
    defer { sqlite3_finalize(stmt) }
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, sqlite3_step(stmt) == SQLITE_ROW,
          let result = sqlite3_column_text(stmt, 0) else { throw CatalogIssue.invalid }
    return String(cString: result)
}

func checkLedger(root: URL) throws {
    let recovery = root.appendingPathComponent("recovery")
    try FileManager.default.createDirectory(at: recovery, withIntermediateDirectories: true)
    try Data().write(to: recovery.appendingPathComponent("READ_ONLY_RECOVERY"))
    try expect(.consent) { _ = try IndexLedger(base: recovery, month: "2000-01", contract: contract) }
    precondition(!FileManager.default.fileExists(atPath: recovery.appendingPathComponent("cloud-index").path))
    try expect(.invalidUsage) { _ = try Pricing(input: 3, output: 1, cached: 4) }
    let price = try Pricing(input: 10, output: 5, cached: 5)
    precondition(price.cost == 3400)
    let month = "2000-01"
    let db = root.appendingPathComponent("cloud-index/2000-01/run.sqlite")
    do {
        let ledger = try IndexLedger(base: root, month: month, contract: contract)
        try expect(.busy) { _ = try IndexLedger(base: root, month: "2000-02", contract: contract) }
        try expect(.consent) { _ = try ledger.reserve(sample) { false } }
        let before = try inspectLedger(db, sql: "SELECT count(*) FROM attempts")
        precondition(before == "0")
        let id = try ledger.reserve(sample) { true }
        let visible = try inspectLedger(db, sql: "SELECT status FROM attempts WHERE reservation>0 AND cost IS NULL")
        precondition(visible == "running")
        try expect(.busy) { _ = try ledger.reserve(sample) { true } }
        try ledger.settle(id, usage: price, classification: "{}", seconds: 1)
        precondition(ledger.totals.spent == price.cost && ledger.totals.held == 0)
        try expect(.review) { try ledger.settle(id, usage: price, classification: "{}", seconds: 1) }
        try expect(.review) { _ = try ledger.reserve(sample) { true } }
    }
    let process = Process()
    guard let executable = Bundle.main.executableURL else { throw CatalogIssue.missing }
    process.executableURL = executable
    process.arguments = ["--crash-ledger-test", root.path]
    try process.run()
    process.waitUntilExit()
    precondition(process.terminationReason == .uncaughtSignal && process.terminationStatus == SIGKILL)
    do {
        let ledger = try IndexLedger(base: root, month: "2000-02", contract: contract)
        precondition(ledger.interrupted && ledger.totals.held >= Pricing.reservation)
        try expect(.interrupted) { _ = try ledger.reserve(sample) { true } }
    }
    let review = HoldReview(base: root)
    let pending = try review.requests()
    precondition(pending.count == 1 && !pending[0].retained && pending[0].nanodollars >= Pricing.reservation)
    try expect(.consent) { try review.retain(pending[0], confirmed: false) }
    try review.retain(pending[0], confirmed: true)
    try expect(.review) { try review.retain(pending[0], confirmed: true) }
    let kept = try HoldReview(base: root).requests()
    precondition(kept.count == 1 && kept[0].retained && kept[0].nanodollars == pending[0].nanodollars)
    try expect(.consent) { _ = try HoldReview(base: recovery).requests() }
    let interrupted = root.appendingPathComponent("cloud-index/2000-02/run.sqlite")
    let state = try inspectLedger(interrupted, sql: "SELECT status FROM attempts WHERE cost IS NULL")
    precondition(state == "unknown")
    do {
        let ledger = try IndexLedger(base: root, month: "2000-03", contract: contract)
        try expect(.busy) { _ = try review.requests() }
        precondition(ledger.totals.held == pending[0].nanodollars)
        let interruptedInput = IndexInput(asset: "interrupted", version: "2", preview: "different", path: "unit", sample: "2")
        try expect(.review) { _ = try ledger.reserve(interruptedInput) { true } }
        let copy = IndexInput(asset: "copy", version: "2", preview: "fixture", path: "unit", sample: "2")
        try expect(.review) { _ = try ledger.reserve(copy) { true } }
        let other = IndexInput(asset: "sample", version: "2", preview: "changed", path: "unit", sample: "2")
        try expect(.review) { _ = try ledger.reserve(other) { true } }
        try expect(.review) { _ = try ledger.reserve(sample) { true } }
        let new = IndexInput(asset: "other", version: "1", preview: "new", path: "unit", sample: "3")
        let id = try ledger.reserve(new) { true }
        try ledger.settle(id, usage: nil, classification: nil, seconds: 1)
        precondition(ledger.totals.held >= 2 * Pricing.reservation)
        try expect(.interrupted) { _ = try ledger.reserve(new) { true } }
    }
    func mutate(_ file: URL, _ sql: String) {
        var connection: OpaquePointer?
        precondition(sqlite3_open(file.path, &connection) == SQLITE_OK)
        defer { sqlite3_close(connection) }
        precondition(sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK)
    }
    mutate(db, "UPDATE jobs SET analysis_input_sha256='original-hash' WHERE status='success'")
    do {
        let ledger = try IndexLedger(base: root, month: "2000-03", contract: contract)
        let alias = IndexInput(asset: "alias", version: "9", preview: "original-hash", path: "unit", sample: "8")
        try expect(.review) { _ = try ledger.reserve(alias) { true } }
    }
    func rejectRewrite(_ file: URL, _ change: String, _ restore: String) throws {
        mutate(file, change)
        try expect(.review) { _ = try IndexLedger(base: root, month: "2000-04", contract: contract) }
        mutate(file, restore)
    }
    try rejectRewrite(db, "UPDATE attempts SET cost=0", "UPDATE attempts SET cost=0.0000034")
    try rejectRewrite(interrupted, "UPDATE attempts SET reservation=0.000001",
                      "UPDATE attempts SET reservation=0.0042768")
    try rejectRewrite(interrupted, "UPDATE attempts SET status='success',cost=0",
                      "UPDATE attempts SET status='unknown',cost=NULL")
    let guardFile = root.appendingPathComponent("billing-guard.sqlite")
    let moved = root.appendingPathComponent("guard-backup.sqlite")
    try FileManager.default.moveItem(at: guardFile, to: moved)
    do {
        _ = try IndexLedger(base: root, month: "2000-04", contract: contract)
        fatalError("Missing billing checkpoint accepted")
    } catch CatalogIssue.missing {}
    try FileManager.default.moveItem(at: moved, to: guardFile)
    mutate(db, "INSERT INTO attempts(job_id,status,cost,reservation) SELECT job_id,'success',34.99,0 FROM jobs LIMIT 1")
    do {
        let ledger = try IndexLedger(base: root, month: "2000-04", contract: contract)
        let fresh = IndexInput(asset: "last", version: "1", preview: "last", path: "unit", sample: "4")
        try expect(.budget) { _ = try ledger.reserve(fresh) { true } }
    }
    try FileManager.default.moveItem(at: db.deletingLastPathComponent(), to: root.appendingPathComponent("removed-month"))
    do {
        _ = try IndexLedger(base: root, month: "2000-04", contract: contract)
        fatalError("Missing ledger was counted as zero")
    } catch CatalogIssue.missing {}
}
