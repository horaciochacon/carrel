import Foundation
import SQLite3

/// Reads a database with the SQLite that every Mac has. Only for a copy that nobody else uses, as
/// SQLite may write files of its own beside it.
final class SQLiteFile {
    struct Failure: Error, Equatable { let words: String }

    private var handle: OpaquePointer?

    init(_ file: URL) throws(Failure) {
        // Whatever comes of it, there is something to close.
        guard sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            let failure = failure
            sqlite3_close(handle)
            throw failure
        }
    }

    deinit { sqlite3_close(handle) }

    private var failure: Failure { Failure(words: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "out of memory") }

    /// One line of an answer. A column is known by its place, from 0.
    struct Row {
        fileprivate let statement: OpaquePointer

        func number(_ column: Int32) -> Int? {
            sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(statement, column))
        }
        func text(_ column: Int32) -> String { sqlite3_column_text(statement, column).map { String(cString: $0) } ?? "" }
    }

    func read(_ question: String, _ take: (Row) -> Void) throws(Failure) {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, question, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure }
        defer { sqlite3_finalize(statement) }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: take(Row(statement: statement))
            case SQLITE_DONE: return
            default: throw failure
            }
        }
    }

    func hasTable(_ name: String) throws(Failure) -> Bool {
        var isThere = false
        try read("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = '\(name)'") { _ in isThere = true }
        return isThere
    }
}
