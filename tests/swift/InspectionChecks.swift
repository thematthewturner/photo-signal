import Foundation
import PhotoSignalCore
import SQLite3

func checkInspection(root: URL) throws {
    func create(_ url: URL, _ sql: String) {
        var db: OpaquePointer?
        precondition(sqlite3_open(url.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
    }
    let month = root.appendingPathComponent("cloud-index/2000-01")
    try FileManager.default.createDirectory(at: month, withIntermediateDirectories: true)
    let catalog = root.appendingPathComponent("catalog.sqlite")
    let ledger = month.appendingPathComponent("run.sqlite")
    create(catalog, "CREATE TABLE assets(id); INSERT INTO assets VALUES(1); CREATE TABLE semantic_metadata(source_modified_at,input_sha256)")
    create(ledger, """
        CREATE TABLE attempts(status,cost,reservation);
        INSERT INTO attempts VALUES('success',20,1),('unknown',NULL,2),('running',NULL,1);
        """)
    let original = try Data(contentsOf: ledger)
    let report = try CatalogInspection(copy: root)
    precondition(report.months == 1 && report.assets == 1 && report.attempts == 3)
    precondition(report.held == 3 && report.settled == 20 && report.unresolved == 2)
    precondition(report.byMonth["2000-01"] == [3,20_000_000_000,3_000_000_000])
    precondition(report.totals.held == 3_000_000_000)
    let after = try Data(contentsOf: ledger)
    precondition(original == after)
    create(ledger, "INSERT INTO attempts VALUES('running',1,1)")
    do {
        _ = try CatalogInspection(copy: root)
        fatalError("Running request cannot be settled")
    } catch CatalogIssue.invalid {}
    create(ledger, "DELETE FROM attempts WHERE status='running' AND cost=1")
    create(ledger, "INSERT INTO attempts VALUES('unknown',NULL,NULL)")
    do {
        _ = try CatalogInspection(copy: root)
        fatalError("Missing reservations must fail inspection")
    } catch CatalogIssue.invalid {}
}
