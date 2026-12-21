import Foundation
import CSQLite

struct MetadataRow {
    let statement: OpaquePointer
    func integer(_ index: Int32) -> Int64 { sqlite3_column_int64(statement, index) }
    func optionalInteger(_ index: Int32) -> Int64? { sqlite3_column_type(statement, index) == SQLITE_NULL ? nil : integer(index) }
    func string(_ index: Int32) -> String? {
        guard let text = sqlite3_column_text(statement, index) else { return nil }
        let bytes = UnsafeBufferPointer(start: text, count: Int(sqlite3_column_bytes(statement, index)))
        return String(decoding: bytes, as: UTF8.self)
    }
    func blob(_ index: Int32) -> Data? {
        guard let bytes = sqlite3_column_blob(statement, index) else { return nil }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, index)))
    }
    func nonemptyString(_ index: Int32) -> String? {
        guard let value = string(index)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
}

/// A read-only connection to a Messages database.
final class MetadataDatabase {
    private let connection: OpaquePointer

    init(url: URL) throws {
        guard url.isFileURL else { throw MessagesImportError.notLocalFile }
        var db: OpaquePointer?
        let result = sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil)
        guard result == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            throw MessagesImportError.cannotOpen
        }
        connection = db
        sqlite3_busy_timeout(connection, 3_000)
        // A second guard: of the content fields, permit only message's text, attributedBody, and
        // message_summary_info. Deny the others and every SQL write even if a future query changes.
        sqlite3_set_authorizer(connection, { _, action, first, second, _, _ in
            switch action {
            case SQLITE_SELECT, SQLITE_FUNCTION, SQLITE_TRANSACTION: return SQLITE_OK
            case SQLITE_PRAGMA:
                let name = first.map { String(cString: $0).lowercased() } ?? ""
                return ["query_only", "table_info"].contains(name) ? SQLITE_OK : SQLITE_DENY
            case SQLITE_READ:
                let table = first.map { String(cString: $0).lowercased() } ?? ""
                let field = second.map { String(cString: $0).lowercased() } ?? ""
                if table == "message", ["text", "attributedbody", "message_summary_info"].contains(field) { return SQLITE_OK }
                let contentFields: Set<String> = ["text", "subject", "attributedbody", "payload_data", "message_summary_info", "filename", "transfer_name"]
                return contentFields.contains(field) ? SQLITE_DENY : SQLITE_OK
            default: return SQLITE_DENY
            }
        }, nil)
    }

    deinit { sqlite3_close(connection) }

    /// Runs `body` in one read transaction, so every query sees the same snapshot, committed WAL records included.
    func snapshot<Result>(_ body: () throws -> Result) throws -> Result {
        try execute("PRAGMA query_only = ON")
        try execute("BEGIN DEFERRED TRANSACTION")
        defer { try? execute("ROLLBACK") }
        return try body()
    }

    func columns(in table: String) throws -> Set<String> {
        var columns = Set<String>()
        try query("PRAGMA table_info(\"\(table)\")") { row in
            if let name = row.string(1) { columns.insert(name.lowercased()) }
        }
        return columns
    }

    func execute(_ sql: String) throws { try query(sql) { _ in } }

    func query(_ sql: String, each: (MetadataRow) throws -> Void) throws {
        var statement: OpaquePointer?
        let prepared = sqlite3_prepare_v2(connection, sql, -1, &statement, nil)
        guard prepared == SQLITE_OK, let statement else { throw error(for: prepared) }
        defer { sqlite3_finalize(statement) }
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { return }
            guard result == SQLITE_ROW else { throw error(for: result) }
            try each(MetadataRow(statement: statement))
        }
    }

    private func error(for code: Int32) -> MessagesImportError {
        switch code & 0xff {
        case SQLITE_BUSY, SQLITE_LOCKED: .busy
        case SQLITE_PERM, SQLITE_AUTH, SQLITE_CANTOPEN: .cannotOpen
        case SQLITE_ERROR, SQLITE_NOTADB: .unsupportedSchema
        default: .unreadable
        }
    }
}

extension Set<String> {
    /// How to select a column that older databases may not have. A missing one reads as NULL.
    func column(_ name: String, prefix: String = "") -> String {
        contains(name.lowercased()) ? "\(prefix)\"\(name)\"" : "NULL"
    }

    func messageTextColumns(prefix: String = "") -> String {
        let plain = column("text", prefix: prefix)
        guard contains("attributedbody") else { return "\(plain), NULL" }
        return """
            \(plain), CASE WHEN COALESCE(\(plain), '') = ''
                OR instr(\(plain), char(65532)) OR instr(\(plain), char(65533))
            THEN \(column("attributedBody", prefix: prefix)) END
            """
    }
}

/// Messages stores seconds since 2001, or nanoseconds in newer databases.
struct MessagesTimestamp {
    private let raw: Int64
    private let inNanoseconds: Bool

    init?(_ raw: Int64?) {
        guard let raw, raw > 0 else { return nil }
        self.raw = raw
        inNanoseconds = raw >= 1_000_000_000_000
        guard inNanoseconds || raw < 31_525_344_000 else { return nil } // Before year 3000.
    }

    /// Keep nanosecond precision when comparing edits. Date rounds nearby values together.
    var duration: Duration { inNanoseconds ? .nanoseconds(raw) : .seconds(raw) }
    var seconds: TimeInterval { inNanoseconds ? Double(raw) / 1_000_000_000 : Double(raw) }
}

extension Date {
    init?(messagesTimestamp raw: Int64?) {
        guard let timestamp = MessagesTimestamp(raw) else { return nil }
        self.init(timeIntervalSinceReferenceDate: timestamp.seconds)
    }
}
