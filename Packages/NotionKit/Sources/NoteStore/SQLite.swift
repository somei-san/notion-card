import Foundation
import SQLite3

struct SQLiteError: Error, CustomStringConvertible {
    let code: Int32
    let message: String

    var description: String { "SQLite \(code): \(message)" }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// SQLiteの薄いラッパー。`NoteStore`（actor）の中からだけ使う。
final class SQLiteConnection {
    private var handle: OpaquePointer?

    init(path: String) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let result = sqlite3_open_v2(path, &handle, flags, nil)
        guard result == SQLITE_OK else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            sqlite3_close(handle)
            throw SQLiteError(code: result, message: message)
        }
        try execute("PRAGMA foreign_keys = ON")
    }

    deinit {
        sqlite3_close(handle)
    }

    private var errorMessage: String {
        String(cString: sqlite3_errmsg(handle))
    }

    /// 結果を返さないSQLを実行する（複数文も可）。
    func execute(_ sql: String) throws {
        let result = sqlite3_exec(handle, sql, nil, nil, nil)
        guard result == SQLITE_OK else { throw SQLiteError(code: result, message: errorMessage) }
    }

    func prepare(_ sql: String) throws -> Statement {
        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard result == SQLITE_OK, let statement else {
            throw SQLiteError(code: result, message: errorMessage)
        }
        return Statement(statement: statement, connection: self)
    }

    /// まとめて書く。途中で失敗したら全部取り消す。
    func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let value = try body()
            try execute("COMMIT")
            return value
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    /// 直前の UPDATE / DELETE で変わった行数。
    var changes: Int {
        Int(sqlite3_changes(handle))
    }

    var userVersion: Int {
        get throws {
            let statement = try prepare("PRAGMA user_version")
            return try statement.step() ? statement.int(0) : 0
        }
    }

    final class Statement {
        private let statement: OpaquePointer
        private let connection: SQLiteConnection

        fileprivate init(statement: OpaquePointer, connection: SQLiteConnection) {
            self.statement = statement
            self.connection = connection
        }

        deinit {
            sqlite3_finalize(statement)
        }

        /// 値を順に結び付ける（1始まり）。
        @discardableResult
        func bind(_ values: SQLValue...) throws -> Statement {
            try bind(values)
        }

        @discardableResult
        func bind(_ values: [SQLValue]) throws -> Statement {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
            for (offset, value) in values.enumerated() {
                let index = Int32(offset + 1)
                let result: Int32
                switch value {
                case .null:
                    result = sqlite3_bind_null(statement, index)
                case let .int(value):
                    result = sqlite3_bind_int64(statement, index, Int64(value))
                case let .double(value):
                    result = sqlite3_bind_double(statement, index, value)
                case let .text(value):
                    result = sqlite3_bind_text(statement, index, value, -1, SQLITE_TRANSIENT)
                case let .blob(value):
                    result = value.withUnsafeBytes { buffer in
                        sqlite3_bind_blob(statement, index, buffer.baseAddress, Int32(buffer.count), SQLITE_TRANSIENT)
                    }
                }
                guard result == SQLITE_OK else {
                    throw SQLiteError(code: result, message: connection.errorMessage)
                }
            }
            return self
        }

        /// 1行進める。行があれば true。
        func step() throws -> Bool {
            let result = sqlite3_step(statement)
            switch result {
            case SQLITE_ROW: return true
            case SQLITE_DONE: return false
            default: throw SQLiteError(code: result, message: connection.errorMessage)
            }
        }

        /// 行を返さない文を実行する。
        func run(_ values: SQLValue...) throws {
            try bind(values)
            while try step() {}
        }

        func isNull(_ column: Int32) -> Bool {
            sqlite3_column_type(statement, column) == SQLITE_NULL
        }

        func int(_ column: Int32) -> Int {
            Int(sqlite3_column_int64(statement, column))
        }

        func double(_ column: Int32) -> Double {
            sqlite3_column_double(statement, column)
        }

        func text(_ column: Int32) -> String {
            guard let pointer = sqlite3_column_text(statement, column) else { return "" }
            return String(cString: pointer)
        }

        func blob(_ column: Int32) -> Data {
            let count = Int(sqlite3_column_bytes(statement, column))
            guard count > 0, let pointer = sqlite3_column_blob(statement, column) else { return Data() }
            return Data(bytes: pointer, count: count)
        }
    }
}

enum SQLValue {
    case null
    case int(Int)
    case double(Double)
    case text(String)
    case blob(Data)

    static func date(_ date: Date?) -> SQLValue {
        date.map { .double($0.timeIntervalSince1970) } ?? .null
    }
}
