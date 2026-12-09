import Foundation
import CSQLite

/// Imports metadata and, when requested, emoji counts from a local Messages database.
/// A read transaction includes committed WAL records and keeps every query on one snapshot.
public struct MessagesImporter: Sendable {
    public init() {}

    public func load(from url: URL, analyzeEmojis: Bool = false) throws -> MessageDataset {
        guard url.isFileURL else { throw MessagesImportError.notLocalFile }
        let db = try MetadataDatabase(url: url, allowsPlainText: analyzeEmojis)
        try db.execute("PRAGMA query_only = ON")
        try db.execute("BEGIN DEFERRED TRANSACTION")
        defer { try? db.execute("ROLLBACK") }
        try Task.checkCancellation()

        let messageColumns = try db.columns(in: "message")
        guard ["date", "is_from_me"].allSatisfy(messageColumns.contains) else {
            throw MessagesImportError.unsupportedSchema
        }
        let chatColumns = try db.columns(in: "chat")
        let handleColumns = try db.columns(in: "handle")
        let memberColumns = try db.columns(in: "chat_handle_join")
        let joinColumns = try db.columns(in: "chat_message_join")
        guard ["chat_id", "message_id"].allSatisfy(joinColumns.contains), !chatColumns.isEmpty else {
            throw MessagesImportError.unsupportedSchema
        }

        var warnings = ["Only history available on this Mac is included. Messages in iCloud and deleted history may be incomplete."]
        if !messageColumns.contains("associated_message_type") || !messageColumns.contains("item_type") {
            warnings.append("This older database omits some event metadata. Reaction and system-event separation may be incomplete.")
        }
        if !messageColumns.contains("guid") {
            warnings.append("This database has no message identifiers. Messages are counted once per row; duplicates across rows cannot be identified.")
        }

        var people: [String: Person] = [:]
        var handles: [Int64: String] = [:]
        if handleColumns.contains("id") {
            try db.query("SELECT ROWID, id FROM handle ORDER BY ROWID") { row in
                let rowID = row.integer(0)
                let address = row.string(1)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let id = address.isEmpty ? "unknown:handle:\(rowID)" : Self.personID(for: address)
                handles[rowID] = id
                people[id] = people[id] ?? Person(id: id, address: address.isEmpty ? "Unknown sender (\(rowID))" : address)
            }
        }

        var participants: [Int64: Set<String>] = [:]
        var unknownHandles = Set<Int64>()
        if ["chat_id", "handle_id"].allSatisfy(memberColumns.contains) {
            try db.query("SELECT chat_id, handle_id FROM chat_handle_join") { row in
                let handle = row.integer(1)
                guard handle > 0 else { return }
                let id: String
                if let known = handles[handle] { id = known }
                else {
                    id = "unknown:handle:\(handle)"
                    people[id] = Person(id: id, address: "Unknown sender (\(handle))")
                    unknownHandles.insert(handle)
                }
                participants[row.integer(0), default: []].insert(id)
            }
        }

        var conversations: [String: Conversation] = [:]
        var chatToConversation: [Int64: String] = [:]
        var chatServices: [Int64: String] = [:]
        var uncertainChats = 0
        let chatFields = ["ROWID", column("style", in: chatColumns), column("chat_identifier", in: chatColumns),
                          column("display_name", in: chatColumns), column("guid", in: chatColumns),
                          column("service_name", in: chatColumns)]
        try db.query("SELECT \(chatFields.joined(separator: ", ")) FROM chat ORDER BY ROWID") { row in
            let rowID = row.integer(0)
            let style = row.optionalInteger(1)
            let identifier = row.nonemptyString(2)
            // A stored title is literal, even if it resembles an address or participant list.
            let displayName = row.string(3).flatMap {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0
            }
            let guid = row.nonemptyString(4)
            var members = participants[rowID, default: []]
            // A group can have only one remaining member. Multiple distinct addresses are
            // kept out of People even when a damaged database labels that chat as direct.
            let isGroup = style == 43 || members.count > 1 || (style != 45 && guid?.contains(";+;") == true)
            if style == 45 && members.count > 1 { uncertainChats += 1 }
            if members.isEmpty && !isGroup {
                if let identifier, Self.isAddress(identifier) {
                    let personID = Self.personID(for: identifier)
                    people[personID] = people[personID] ?? Person(id: personID, address: identifier)
                    members.insert(personID)
                } else {
                    let unknown = "unknown:chat:\(rowID)"
                    people[unknown] = Person(id: unknown, address: "Unknown conversation (\(rowID))")
                    members.insert(unknown)
                    uncertainChats += 1
                }
            }
            let sortedMembers = members.sorted()
            let id: String
            if isGroup { id = "group:\(identifier ?? guid ?? String(rowID))" }
            else { id = "direct:\(sortedMembers[0])" }
            let mergedMembers = Array(Set(conversations[id]?.participantIDs ?? []).union(members)).sorted()
            let fallbackName = isGroup
                ? (mergedMembers.isEmpty ? "Unnamed group" : mergedMembers.compactMap { people[$0]?.name }.joined(separator: ", "))
                : (people[mergedMembers[0]]?.name ?? "Unknown conversation")
            if var existing = conversations[id] {
                existing.participantIDs = mergedMembers
                if let displayName, isGroup {
                    existing.name = displayName
                    existing.nameSource = .explicit
                } else if existing.nameSource == .participants { existing.name = fallbackName }
                conversations[id] = existing
            } else {
                conversations[id] = Conversation(id: id, name: isGroup ? displayName ?? fallbackName : fallbackName,
                                                  participantIDs: mergedMembers, isGroup: isGroup,
                                                  nameSource: isGroup && displayName != nil ? .explicit : .participants)
            }
            chatToConversation[rowID] = id
            chatServices[rowID] = row.nonemptyString(5)
        }
        try Task.checkCancellation()

        // Never SELECT *, join attachments, or decode body archives/edit history. The optional
        // text field is analyzed in memory and only its emoji counts enter the dataset.
        // Attachment-only and multipart bubbles use the same single message identifier.
        let metadata = ["guid", "date", "is_from_me", "handle_id", "service", "associated_message_type",
                        "item_type", "group_action_type", "date_edited", "is_system_message", "is_service_message",
                        "balloon_bundle_id", "associated_message_guid", "is_sent", "date_delivered"]
        var fields = ["m.ROWID"] + metadata.map { column($0, in: messageColumns, prefix: "m.") } + ["j.chat_id"]
        if analyzeEmojis { fields.append(column("text", in: messageColumns, prefix: "m.")) }
        let query = """
            SELECT \(fields.joined(separator: ", "))
            FROM message AS m LEFT JOIN chat_message_join AS j ON j.message_id = m.ROWID
            ORDER BY m.ROWID, j.chat_id
            """
        var records: [MessageRecord] = []
        var messageIndexes: [String: Int] = [:]
        var editIndexes: [String: Int] = [:]
        var pending: RawMessage?
        var pendingText: String?
        var pendingChats = Set<Int64>()
        var orphans = 0
        var ambiguous = 0
        var invalidDates = 0
        var unsent = 0
        var duplicates = 0
        var unknownTypes = Set<String>()
        var scannedRows = 0

        func append(_ message: RawMessage, chats: Set<Int64>, text: String?) throws {
            guard let date = Self.appleDate(message.date) else { invalidDates += 1; return }
            if message.isFromMe && message.isSent == 0 && (message.dateDelivered ?? 0) <= 0 {
                unsent += 1
                return
            }
            let mapped = Set(chats.compactMap { chatToConversation[$0] })
            // Orphan rows can be deleted/recoverable history. Do not guess a direct chat
            // using their sender, which would incorrectly pull group messages into People.
            guard !mapped.isEmpty else { orphans += 1; return }
            if mapped.count > 1 { ambiguous += 1 }
            let conversationID = mapped.sorted {
                let leftGroup = conversations[$0]?.isGroup == true
                let rightGroup = conversations[$1]?.isGroup == true
                return leftGroup != rightGroup ? leftGroup : $0 < $1
            }[0]
            let id = message.guid?.lowercased() ?? "row:\(message.rowID)"
            let classification = Self.classify(message)
            if let unknown = classification.unknown { unknownTypes.insert(unknown) }

            if messageIndexes[id] == nil {
                var sender: String?
                if !message.isFromMe {
                    if let handle = message.handleID, handle > 0 {
                        sender = handles[handle]
                        if sender == nil {
                            let unknown = "unknown:handle:\(handle)"
                            sender = unknown
                            people[unknown] = Person(id: unknown, address: "Unknown sender (\(handle))")
                            unknownHandles.insert(handle)
                        }
                    }
                    if sender == nil {
                        if let conversation = conversations[conversationID], !conversation.isGroup, conversation.participantIDs.count == 1 {
                            sender = conversation.participantIDs[0]
                        } else {
                            let unknown = "unknown:sender:\(conversationID)"
                            people[unknown] = Person(id: unknown, address: "Unknown participant")
                            sender = unknown
                        }
                    }
                }
                let service = message.service ?? chats.sorted().compactMap { chatServices[$0] }.first ?? "Unknown"
                let emojiCounts = analyzeEmojis && classification.kind == .message
                    ? try text.map { try EmojiExtractor.count(in: $0) } : nil
                messageIndexes[id] = records.count
                records.append(MessageRecord(id: id, date: date, conversationID: conversationID, senderID: sender,
                                             isFromMe: message.isFromMe, kind: classification.kind, service: service,
                                             emojiCounts: emojiCounts, sourceRowID: message.rowID))
            } else { duplicates += 1 }

            // date_edited belongs to the original message, not another sent message.
            // Expose one latest-edit event separately without opening edit-history content.
            if classification.kind == .message, let editDate = Self.appleDate(message.dateEdited),
               let originalIndex = messageIndexes[id] {
                if let index = editIndexes[id] {
                    records[index].date = max(records[index].date, editDate)
                } else {
                    var event = records[originalIndex]
                    event.id = "latest-edit:\(id)"
                    event.kind = .edit
                    event.date = editDate
                    event.emojiCounts = nil
                    editIndexes[id] = records.count
                    records.append(event)
                }
            }
        }

        try db.query(query) { row in
            scannedRows += 1
            if scannedRows.isMultiple(of: 4096) { try Task.checkCancellation() }
            let rowID = row.integer(0)
            if pending?.rowID != rowID {
                if let pending { try append(pending, chats: pendingChats, text: pendingText) }
                let message = RawMessage(row: row)
                pending = message
                pendingText = analyzeEmojis && Self.classify(message).kind == .message ? row.string(17) : nil
                pendingChats.removeAll(keepingCapacity: true)
            }
            if let chat = row.optionalInteger(16) { pendingChats.insert(chat) }
        }
        if let pending { try append(pending, chats: pendingChats, text: pendingText) }
        if orphans > 0 { warnings.append("\(orphans) records without an available conversation were omitted; they may include deleted history.") }
        if ambiguous > 0 { warnings.append("\(ambiguous) records linked to multiple conversations were counted once. A group was preferred when the links disagreed.") }
        if invalidDates > 0 { warnings.append("\(invalidDates) records with missing or invalid timestamps were omitted.") }
        if unsent > 0 { warnings.append("\(unsent) outgoing records not marked as sent or delivered were omitted.") }
        if duplicates > 0 { warnings.append("\(duplicates) duplicate message identifiers were counted once.") }
        if !unknownHandles.isEmpty { warnings.append("\(unknownHandles.count) missing sender records are displayed with local unknown-sender labels.") }
        if uncertainChats > 0 { warnings.append("\(uncertainChats) conversations had incomplete or inconsistent participant metadata; unknown labels or group classification were used.") }
        if !unknownTypes.isEmpty {
            warnings.append("Unrecognized event types (\(unknownTypes.sorted().joined(separator: ", "))) were kept with system events and excluded from message totals.")
        }
        if !editIndexes.isEmpty {
            warnings.append("Edited messages count once at their original date. The separate edit count records the latest edit of each message; full edit and unsend history is not read.")
        }
        if analyzeEmojis {
            let unavailable = records.filter { $0.kind == .message && $0.emojiCounts == nil }.count
            warnings.append("Emoji analysis reads available plain text locally and retains only emoji counts. Attributed message bodies are not decoded; emoji totals may be incomplete.")
            if unavailable > 0 {
                warnings.append("\(unavailable) messages had no available plain text for emoji analysis, including attachment-only or attributed-body-only messages.")
            }
        }
        let usedConversations = Set(records.map(\.conversationID))
        let importedConversations = conversations.values.filter { usedConversations.contains($0.id) }.sorted { $0.id < $1.id }
        let usedPeople = Set(importedConversations.flatMap(\.participantIDs)).union(records.compactMap(\.senderID))
        return MessageDataset(messages: records.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date },
                              people: people.values.filter { usedPeople.contains($0.id) }.sorted { $0.id < $1.id },
                              conversations: importedConversations, sourceName: url.lastPathComponent, warnings: warnings,
                              emojiAnalysisEnabled: analyzeEmojis)
    }

    /// Conservative normalization merges the same address across services without guessing a country code.
    public static func normalizedAddress(_ address: String) -> String {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.contains("@") { return trimmed }
        let allowed = CharacterSet(charactersIn: "+0123456789 ()-.")
        if !trimmed.isEmpty && trimmed.unicodeScalars.allSatisfy(allowed.contains) {
            return trimmed.filter { $0 == "+" || $0.isNumber }
        }
        return trimmed
    }

    private static func personID(for address: String) -> String { "address:\(normalizedAddress(address))" }

    private static func isAddress(_ address: String) -> Bool {
        let normalized = normalizedAddress(address)
        return normalized.contains("@") || (!normalized.isEmpty && normalized.allSatisfy { $0.isNumber || $0 == "+" })
    }

    private static func appleDate(_ raw: Int64?) -> Date? {
        guard let raw, raw > 0 else { return nil }
        let seconds = raw >= 1_000_000_000_000 ? Double(raw) / 1_000_000_000 : Double(raw)
        // Reject corrupt values that would produce impractical calendar ranges.
        guard seconds < 31_525_344_000 else { return nil } // Before year 3000.
        return Date(timeIntervalSinceReferenceDate: seconds)
    }

    private static func classify(_ message: RawMessage) -> (kind: MessageKind, unknown: String?) {
        let associated = message.associatedType ?? 0
        if associated == 1000 || (2000...2007).contains(associated) || (3000...3007).contains(associated) {
            return (.reaction, nil)
        }
        if associated == 4000 { return (.system, nil) } // A poll vote is an event.
        if message.itemType != 0 || message.groupAction != 0 || message.isSystem || message.isService {
            let unknown = (0...6).contains(message.itemType) ? nil : "item \(message.itemType)"
            return (.system, unknown)
        }
        guard [0, 2, 3].contains(associated) else { return (.system, "association \(associated)") }
        if message.balloonID?.contains("com.apple.messages.Polls") == true,
           let target = message.associatedGUID, target.lowercased() != message.guid?.lowercased() {
            return (.system, nil)
        }
        return (.message, nil)
    }

    private func column(_ name: String, in columns: Set<String>, prefix: String = "") -> String {
        columns.contains(name.lowercased()) ? "\(prefix)\"\(name)\"" : "NULL"
    }
}

public enum MessagesImportError: LocalizedError, Sendable {
    case notLocalFile
    case cannotOpen
    case unsupportedSchema
    case busy
    case unreadable

    public var errorDescription: String? {
        switch self {
        case .notLocalFile: "Choose a Messages database stored on this Mac."
        case .cannotOpen: "Recount couldn’t open this database. For your Messages library, enable Recount in System Settings → Privacy & Security → Full Disk Access, then quit and reopen Recount. For a copy, check that the file and any matching -wal and -shm files are accessible."
        case .unsupportedSchema: "This file doesn’t have a supported Apple Messages database structure. Choose chat.db from a Mac Messages library."
        case .busy: "Messages is busy updating its database. Wait a moment and import again."
        case .unreadable: "The database couldn’t be read. Choose an intact chat.db with any matching -wal and -shm files beside it, then try again. Recount hasn’t changed the database."
        }
    }
}

private struct RawMessage {
    let rowID: Int64
    let guid: String?
    let date: Int64?
    let isFromMe: Bool
    let handleID: Int64?
    let service: String?
    let associatedType: Int64?
    let itemType: Int64
    let groupAction: Int64
    let dateEdited: Int64?
    let isSystem: Bool
    let isService: Bool
    let balloonID: String?
    let associatedGUID: String?
    let isSent: Int64?
    let dateDelivered: Int64?

    init(row: MetadataRow) {
        rowID = row.integer(0); guid = row.nonemptyString(1); date = row.optionalInteger(2)
        isFromMe = row.integer(3) != 0; handleID = row.optionalInteger(4); service = row.nonemptyString(5)
        associatedType = row.optionalInteger(6); itemType = row.integer(7); groupAction = row.integer(8)
        dateEdited = row.optionalInteger(9); isSystem = row.integer(10) != 0; isService = row.integer(11) != 0
        balloonID = row.nonemptyString(12); associatedGUID = row.nonemptyString(13)
        isSent = row.optionalInteger(14); dateDelivered = row.optionalInteger(15)
    }
}

struct MetadataRow {
    let statement: OpaquePointer
    func integer(_ index: Int32) -> Int64 { sqlite3_column_int64(statement, index) }
    func optionalInteger(_ index: Int32) -> Int64? { sqlite3_column_type(statement, index) == SQLITE_NULL ? nil : integer(index) }
    func string(_ index: Int32) -> String? {
        guard let text = sqlite3_column_text(statement, index) else { return nil }
        let bytes = UnsafeBufferPointer(start: text, count: Int(sqlite3_column_bytes(statement, index)))
        return String(decoding: bytes, as: UTF8.self)
    }
    func nonemptyString(_ index: Int32) -> String? {
        guard let value = string(index)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
}

final class MetadataDatabase {
    private let connection: OpaquePointer
    private let allowsPlainText: Bool

    init(url: URL, allowsPlainText: Bool) throws {
        self.allowsPlainText = allowsPlainText
        var db: OpaquePointer?
        let result = sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil)
        guard result == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            throw MessagesImportError.cannotOpen
        }
        connection = db
        sqlite3_busy_timeout(connection, 3_000)
        // A second guard: permit only message.text with explicit opt-in, deny every other
        // content field and every SQL write even if a future query changes.
        sqlite3_set_authorizer(connection, { context, action, first, second, _, _ in
            switch action {
            case SQLITE_SELECT, SQLITE_FUNCTION, SQLITE_TRANSACTION: return SQLITE_OK
            case SQLITE_PRAGMA:
                let name = first.map { String(cString: $0).lowercased() } ?? ""
                return ["query_only", "table_info"].contains(name) ? SQLITE_OK : SQLITE_DENY
            case SQLITE_READ:
                let table = first.map { String(cString: $0).lowercased() } ?? ""
                let field = second.map { String(cString: $0).lowercased() } ?? ""
                if table == "message", field == "text", let context,
                   Unmanaged<MetadataDatabase>.fromOpaque(context).takeUnretainedValue().allowsPlainText {
                    return SQLITE_OK
                }
                let contentFields: Set<String> = ["text", "subject", "attributedbody", "payload_data", "message_summary_info", "filename"]
                return contentFields.contains(field) ? SQLITE_DENY : SQLITE_OK
            default: return SQLITE_DENY
            }
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    deinit { sqlite3_close(connection) }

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
