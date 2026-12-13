import Foundation
import SQLite3

/// Confined to the owning worker. No connection crosses a task boundary.
final class Store {
    let handle: OpaquePointer
    enum Value {
        case text(String), int(Int64), double(Double), null
        static func optional(_ value: String?) -> Value { value.map(Value.text) ?? .null }
    }

    init(_ file: URL) throws {
        let parent = file.deletingLastPathComponent()
        guard let directory = realpath(parent.path, nil) else { throw CatalogIssue.missing }
        defer { free(directory) }
        let path = String(cString: directory) + "/" + file.lastPathComponent
        var pointer: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOFOLLOW
        guard sqlite3_open_v2(path, &pointer, flags, nil) == SQLITE_OK, let pointer else {
            sqlite3_close(pointer)
            throw CatalogIssue.unreadable
        }
        handle = pointer
        sqlite3_busy_timeout(handle, 2000)
        try script("PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL; PRAGMA foreign_keys=ON; PRAGMA trusted_schema=OFF;")
    }

    deinit { sqlite3_close(handle) }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try script("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try script("COMMIT")
            return result
        } catch {
            try? script("ROLLBACK")
            throw error
        }
    }

    // Only static, developer-authored SQL is permitted here.
    func script(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw CatalogIssue.invalid }
    }

    func execute(_ sql: String, _ values: [Value] = [], row: (OpaquePointer) throws -> Void = { _ in }) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw CatalogIssue.invalid
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_bind_parameter_count(statement) == values.count else { throw CatalogIssue.invalid }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let result: Int32
            switch value {
            case .text(let text):
                guard !text.utf8.contains(0) else { throw CatalogIssue.invalid }
                result = sqlite3_bind_text(statement, index, text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            case .int(let number): result = sqlite3_bind_int64(statement, index, number)
            case .double(let number): result = sqlite3_bind_double(statement, index, number)
            case .null: result = sqlite3_bind_null(statement, index)
            }
            guard result == SQLITE_OK else { throw CatalogIssue.invalid }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try row(statement)
            case SQLITE_DONE: return
            default: throw CatalogIssue.unreadable
            }
        }
    }

    func integer(_ sql: String, _ args: [Value] = []) throws -> Int64 {
        var result: Int64?
        try execute(sql, args) { row in
            guard result == nil, sqlite3_column_type(row, 0) == SQLITE_INTEGER else { throw CatalogIssue.invalid }
            result = sqlite3_column_int64(row, 0)
        }
        guard let result else { throw CatalogIssue.invalid }
        return result
    }

    func requireChange() throws {
        guard sqlite3_changes(handle) == 1 else { throw CatalogIssue.invalid }
    }

    static func text(_ row: OpaquePointer, _ column: Int32) -> String? {
        sqlite3_column_text(row, column).map { String(cString: $0) }
    }
}
