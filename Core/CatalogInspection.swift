import Foundation
import SQLite3

package enum CatalogIssue: Error {
    case missing, unreadable, invalid, unsafePath
}

/// Open an existing file without allowing creation, schema changes or SQL from input.
struct CatalogReader {
    let db: OpaquePointer

    static func read<T>(_ file: URL, _ body: (CatalogReader) throws -> T) throws -> T {
        guard FileManager.default.fileExists(atPath: file.path) else { throw CatalogIssue.missing }
        guard try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
              let resolved = realpath(file.path, nil) else { throw CatalogIssue.unsafePath }
        defer { free(resolved) }
        return try readPath(String(cString: resolved), flags: SQLITE_OPEN_READONLY | SQLITE_OPEN_NOFOLLOW, body)
    }

    static func readDisplay<T>(_ file: URL, _ body: (CatalogReader) throws -> T) throws -> T {
        let snapshot = try LibraryReadSnapshot(files: [file])
        let result = try readLibrary(file, snapshot: snapshot, body)
        try snapshot.validate()
        return result
    }

    static func readLibrary<T>(_ file: URL, snapshot: LibraryReadSnapshot, _ body: (CatalogReader) throws -> T) throws -> T {
        try readPath(snapshot.path(file), flags: SQLITE_OPEN_READONLY | SQLITE_OPEN_NOFOLLOW | SQLITE_OPEN_URI, body)
    }

    private static func readPath<T>(_ path: String, flags: Int32, _ body: (CatalogReader) throws -> T) throws -> T {
        var handle: OpaquePointer?
        let code = sqlite3_open_v2(path, &handle, flags, nil)
        defer { sqlite3_close(handle) }
        guard code == SQLITE_OK, let handle else { throw CatalogIssue.unreadable }
        sqlite3_busy_timeout(handle, 500)
        guard sqlite3_exec(handle, "PRAGMA trusted_schema=OFF; BEGIN", nil, nil, nil) == SQLITE_OK else {
            throw CatalogIssue.unreadable
        }
        return try body(CatalogReader(db: handle))
    }

    func rows(_ query: String, parameters: [String] = [], _ visit: (OpaquePointer) throws -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw CatalogIssue.invalid
        }
        defer { sqlite3_finalize(statement) }
        for (offset, value) in parameters.enumerated() {
            guard sqlite3_bind_text(statement, Int32(offset + 1), value, -1,
                                    unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK else {
                throw CatalogIssue.invalid
            }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try visit(statement)
            case SQLITE_DONE: return
            default: throw CatalogIssue.unreadable
            }
        }
    }

    func validate() throws {
        try rows("PRAGMA quick_check") { row in
            guard String(cString: sqlite3_column_text(row, 0)) == "ok" else { throw CatalogIssue.invalid }
        }
        try rows("PRAGMA foreign_key_check") { _ in throw CatalogIssue.invalid }
    }
}

/// Preliminary consistency check only. This never authorizes dispatch or cutover.
package struct CatalogInspection: Sendable {
    package private(set) var assets: Int64 = 0
    package private(set) var months = 0
    package private(set) var byMonth = [String:[Int64]]()
    package private(set) var totals = IndexTotals()
    package private(set) var attempts: Int64 = 0
    package private(set) var unresolved: Int64 = 0
    package private(set) var settled = 0.0
    package private(set) var held = 0.0

    package init(copy root: URL) throws {
        let base = root.resolvingSymlinksInPath()
        let live = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/PhotoSignal").resolvingSymlinksInPath()
        guard base.path != live.path, !base.path.hasPrefix(live.path + "/") else { throw CatalogIssue.unsafePath }
        try CatalogReader.read(base.appendingPathComponent("catalog.sqlite")) { reader in
            try reader.validate()
            try reader.rows("SELECT count(*) FROM assets") { assets = sqlite3_column_int64($0, 0) }
            try reader.rows("SELECT source_modified_at,input_sha256 FROM semantic_metadata LIMIT 0") { _ in }
        }
        let history = base.appendingPathComponent("cloud-index")
        guard history.resolvingSymlinksInPath().path == history.path else { throw CatalogIssue.unsafePath }
        for folder in try FileManager.default.contentsOfDirectory(at: history, includingPropertiesForKeys: [.isDirectoryKey]) {
            guard try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else { throw CatalogIssue.unsafePath }
            guard try folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { continue }
            var monthly = IndexTotals()
            try CatalogReader.read(folder.appendingPathComponent("run.sqlite")) { reader in
                try reader.validate()
                try reader.rows("SELECT status,cost,reservation FROM attempts") { row in
                    try monthly.include(row)
                    try totals.include(row)
                    let pending = sqlite3_column_type(row, 1) == SQLITE_NULL
                    let index: Int32 = pending ? 2 : 1
                    let amount = sqlite3_column_double(row, index)
                    guard [SQLITE_INTEGER, SQLITE_FLOAT].contains(sqlite3_column_type(row, index)),
                          amount.isFinite, amount >= 0, !pending || amount > 0 else { throw CatalogIssue.invalid }
                    attempts += 1
                    if pending { held += amount; unresolved += 1 }
                    else { settled += amount }
                }
                byMonth[folder.lastPathComponent] = [Int64(monthly.requests),monthly.spent,monthly.held]
                months += 1
            }
        }
    }
}
