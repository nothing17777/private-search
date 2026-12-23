import Foundation
import SQLite3

enum SQLValue {
    case int(Int64), double(Double), text(String), blob([Int8]), null
}

struct SQLError: Error, CustomStringConvertible {
    let description: String
}

/// The few parts of the SQLite C API the store needs. Not thread-safe: it lives inside an actor.
final class SQLiteDatabase {
    private var handle: OpaquePointer?
    // Tells SQLite to copy bound bytes, since Swift frees them right after the call.
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(path: String) throws {
        guard sqlite3_open(path, &handle) == SQLITE_OK else {
            let message = String(cString: sqlite3_errmsg(handle))
            sqlite3_close(handle)
            throw SQLError(description: "cannot open \(path): \(message)")
        }
        sqlite3_busy_timeout(handle, 5000)
    }

    deinit { sqlite3_close(handle) }

    var lastInsertedID: Int64 { sqlite3_last_insert_rowid(handle) }

    /// For scripts with several statements and no parameters.
    func script(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }

    func transaction(_ body: () throws -> Void) throws {
        try script("BEGIN IMMEDIATE")
        do {
            try body()
            try script("COMMIT")
        } catch {
            try? script("ROLLBACK")
            throw error
        }
    }

    /// Runs one statement and calls `row` for each result row.
    func run(_ sql: String, _ values: [SQLValue] = [], row: (Row) -> Void = { _ in }) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { throw failure() }
        defer { sqlite3_finalize(statement) }

        for (offset, value) in values.enumerated() {
            let i = Int32(offset + 1)
            switch value {
            case .int(let v): sqlite3_bind_int64(statement, i, v)
            case .double(let v): sqlite3_bind_double(statement, i, v)
            case .text(let v): sqlite3_bind_text(statement, i, v, Int32(v.utf8.count), transient)
            case .blob(let v): _ = v.withUnsafeBytes { sqlite3_bind_blob(statement, i, $0.baseAddress, Int32($0.count), transient) }
            case .null: sqlite3_bind_null(statement, i)
            }
        }

        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: row(Row(statement: statement))
            case SQLITE_DONE: return
            default: throw failure()
            }
        }
    }

    private func failure() -> SQLError { SQLError(description: String(cString: sqlite3_errmsg(handle))) }

    struct Row {
        let statement: OpaquePointer?

        func int(_ column: Int32) -> Int64 { sqlite3_column_int64(statement, column) }
        func double(_ column: Int32) -> Double { sqlite3_column_double(statement, column) }
        func isNull(_ column: Int32) -> Bool { sqlite3_column_type(statement, column) == SQLITE_NULL }

        func text(_ column: Int32) -> String {
            guard let pointer = sqlite3_column_text(statement, column) else { return "" }
            let count = Int(sqlite3_column_bytes(statement, column))
            return String(decoding: UnsafeBufferPointer(start: pointer, count: count), as: UTF8.self)
        }

        func blob(_ column: Int32) -> [Int8] {
            guard let pointer = sqlite3_column_blob(statement, column) else { return [] }
            let count = Int(sqlite3_column_bytes(statement, column))
            return [Int8](UnsafeBufferPointer(start: pointer.assumingMemoryBound(to: Int8.self), count: count))
        }
    }
}
