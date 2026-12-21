import Foundation

/// Imports metadata and emoji counts from a local Messages database.
/// A read transaction includes committed WAL records and keeps every query on one snapshot.
public struct MessagesImporter: Sendable {
    public init() {}

    public func load(from url: URL) throws -> MessageDataset {
        let database = try MetadataDatabase(url: url)
        return try database.snapshot {
            try Task.checkCancellation()
            var reader = try DatasetReader(database: database)
            try reader.readHandles()
            try reader.readMembers()
            try reader.readConversations()
            try reader.readAttachments()
            try Task.checkCancellation()
            try reader.readMessages()
            return reader.dataset()
        }
    }
}

/// Builds a dataset from one snapshot. Each step uses what the steps before it read:
/// handles, then each chat's members, then conversations, then attachment types, then messages.
private struct DatasetReader {
    private let database: MetadataDatabase
    private let messageColumns: Set<String>
    private let chatColumns: Set<String>

    private var people: [String: Person] = [:]
    /// Person IDs by handle row.
    private var handles: [Int64: String] = [:]
    /// Person IDs by chat row.
    private var members: [Int64: Set<String>] = [:]
    private var conversations: [String: Conversation] = [:]
    /// Conversation IDs by chat row.
    private var conversationIDs: [Int64: String] = [:]
    /// How many of each kind of attachment a message row has.
    private var attachments: [Int64: [AttachmentKind: Int]] = [:]
    private var records: [MessageRecord] = []
    /// Positions in `records` by message ID.
    private var messageIndexes: [String: Int] = [:]

    private var unknownHandles = Set<Int64>()
    private var uncertainChats = 0
    private var orphans = 0
    private var ambiguousIndexes = Set<Int>()
    private var invalidDates = 0
    private var unsent = 0
    private var retractedIndexes = Set<Int>()
    private var duplicates = 0
    private var unrecognizedEvents = 0

    init(database: MetadataDatabase) throws {
        self.database = database
        messageColumns = try database.columns(in: "message")
        chatColumns = try database.columns(in: "chat")
        guard messageColumns.isSuperset(of: ["date", "is_from_me"]), !chatColumns.isEmpty,
              try database.columns(in: "chat_message_join").isSuperset(of: ["chat_id", "message_id"]) else {
            throw MessagesImportError.unsupportedSchema
        }
    }

    // MARK: People

    mutating func readHandles() throws {
        guard try database.columns(in: "handle").contains("id") else { return }
        try database.query("SELECT ROWID, id FROM handle ORDER BY ROWID") { row in
            let rowID = row.integer(0)
            let address = row.string(1)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let id = address.isEmpty ? "unknown:handle:\(rowID)" : Self.personID(for: address)
            handles[rowID] = id
            people[id] = people[id] ?? Person(id: id, addresses: address.isEmpty ? [] : [address])
        }
    }

    mutating func readMembers() throws {
        guard try database.columns(in: "chat_handle_join").isSuperset(of: ["chat_id", "handle_id"]) else { return }
        try database.query("SELECT chat_id, handle_id FROM chat_handle_join") { row in
            let handle = row.integer(1)
            guard handle > 0 else { return }
            members[row.integer(0), default: []].insert(personID(forHandle: handle))
        }
    }

    /// The person behind a handle row, or a person without an address when the row is gone.
    private mutating func personID(forHandle handle: Int64) -> String {
        if let known = handles[handle] { return known }
        unknownHandles.insert(handle)
        return addUnknownPerson("unknown:handle:\(handle)")
    }

    private mutating func addUnknownPerson(_ id: String) -> String {
        people[id] = Person(id: id, addresses: [])
        return id
    }

    /// Conservative normalization merges the same address across services without guessing a country code.
    private static func normalizedAddress(_ address: String) -> String {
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

    // MARK: Conversations

    mutating func readConversations() throws {
        let fields = ["ROWID", chatColumns.column("style"), chatColumns.column("chat_identifier"),
                      chatColumns.column("display_name"), chatColumns.column("guid")]
        var groups: [RawChat] = []
        try database.query("SELECT \(fields.joined(separator: ", ")) FROM chat ORDER BY ROWID") { row in
            let chat = RawChat(row: row)
            let multiple = members[chat.rowID, default: []].count > 1
            if chat.style == 45 && multiple { uncertainChats += 1 }
            // A group may have only one remaining member. Conversely, a damaged direct chat
            // with several participants must stay out of People.
            if chat.style == 43 || multiple || (chat.style != 45 && chat.guid?.contains(";+;") == true) {
                groups.append(chat)
            } else {
                addDirectChat(chat)
            }
        }
        let linked = try readLinkedChats(groups)
        for chat in groups {
            let id = linked[chat.rowID].flatMap { conversationIDs[$0] } ?? "group:\(chat.identifier ?? chat.guid ?? String(chat.rowID))"
            var group = conversations[id] ?? Conversation(id: id, participantIDs: [], isGroup: true)
            group.participantIDs = members[chat.rowID, default: []].union(group.participantIDs).sorted()
            if let title = chat.displayName { group.title = title }
            conversations[id] = group
            conversationIDs[chat.rowID] = id
        }
    }

    /// Only an existing group can anchor a link across iMessage, SMS and RCS.
    private func readLinkedChats(_ groups: [RawChat]) throws -> [Int64: Int64] {
        guard groups.count > 1, try database.columns(in: "chat_lookup").isSuperset(of: ["identifier", "chat"]) else { return [:] }
        let groupIDs = Set(groups.map(\.rowID))
        var links: [String: Set<Int64>] = [:]
        try database.query("SELECT identifier, chat FROM chat_lookup") { row in
            let chat = row.integer(1)
            if groupIDs.contains(chat), let identifier = row.nonemptyString(0) {
                links[identifier, default: []].insert(chat)
            }
        }
        var byIdentifier: [String: Set<Int64>] = [:]
        for group in groups {
            if let identifier = group.identifier { byIdentifier[identifier, default: []].insert(group.rowID) }
        }
        return linkedIDs(Array(links.values) + byIdentifier.values)
    }

    private mutating func addDirectChat(_ chat: RawChat) {
        let person: String
        if let member = members[chat.rowID]?.first {
            person = member
        } else if let address = chat.identifier, Self.isAddress(address) {
            person = Self.personID(for: address)
            people[person] = people[person] ?? Person(id: person, addresses: [address])
        } else {
            person = addUnknownPerson("unknown:chat:\(chat.rowID)")
            uncertainChats += 1
        }
        let id = "direct:\(person)"
        conversations[id] = Conversation(id: id, participantIDs: [person], isGroup: false)
        conversationIDs[chat.rowID] = id
    }

    // MARK: Messages

    /// Reads types only. The authorizer blocks attachment file names. Hidden attachments, such as the
    /// images and data behind link previews, don't count.
    mutating func readAttachments() throws {
        let columns = try database.columns(in: "attachment")
        guard columns.contains("mime_type"),
              try database.columns(in: "message_attachment_join").isSuperset(of: ["message_id", "attachment_id"]) else { return }
        try database.query("""
            SELECT j.message_id, a.mime_type, \(columns.column("is_sticker", prefix: "a."))
            FROM message_attachment_join AS j JOIN attachment AS a ON a.ROWID = j.attachment_id
            WHERE COALESCE(\(columns.column("hide_attachment", prefix: "a.")), 0) = 0
            """) { row in
            let kind = AttachmentKind(mimeType: row.string(1), isSticker: row.integer(2) != 0)
            attachments[row.integer(0), default: [:]][kind, default: 0] += 1
        }
    }

    mutating func readMessages() throws {
        let column = { [messageColumns] in messageColumns.column($0, prefix: "m.") }
        var fields = ["m.ROWID"] + RawMessage.columns.map(column) + ["j.chat_id"]
        let chatColumn = Int32(fields.count - 1)
        fields.append(messageColumns.messageTextColumns(prefix: "m."))
        fields.append("""
            CASE WHEN \(column("date_edited")) > 0 OR (COALESCE(\(column("text")), '') = '' AND \(column("attributedBody")) IS NULL)
            THEN \(column("message_summary_info")) END
            """)
        let query = """
            SELECT \(fields.joined(separator: ", "))
            FROM message AS m LEFT JOIN chat_message_join AS j ON j.message_id = m.ROWID
            ORDER BY m.ROWID
            """
        // A message has one row for each chat it is in, so add it once its last row is read.
        var pending: (message: RawMessage, text: String?, edits: EditSummary?)?
        var chats: [String] = []
        var scannedRows = 0
        try database.query(query) { row in
            scannedRows += 1
            if scannedRows.isMultiple(of: 4096) { try Task.checkCancellation() }
            if pending?.message.rowID != row.integer(0) {
                if let pending { try add(pending.message, in: chats, text: pending.text, edits: pending.edits) }
                let message = RawMessage(row: row)
                let isMessage = message.classification.kind == .message
                pending = (message,
                           isMessage ? AttributedBody.text(plain: row.string(chatColumn + 1), body: row.blob(chatColumn + 2)) : nil,
                           isMessage ? row.blob(chatColumn + 3).flatMap(EditSummary.init) : nil)
                chats.removeAll(keepingCapacity: true)
            }
            if let chat = row.optionalInteger(chatColumn), let id = conversationIDs[chat] { chats.append(id) }
        }
        if let pending { try add(pending.message, in: chats, text: pending.text, edits: pending.edits) }
    }

    private mutating func add(_ message: RawMessage, in chats: [String], text: String?, edits: EditSummary?) throws {
        guard let date = Date(messagesTimestamp: message.date) else { invalidDates += 1; return }
        if message.isFromMe && message.isSent == 0 && (message.dateDelivered ?? 0) <= 0 {
            unsent += 1
            return
        }
        // Orphan rows can be deleted/recoverable history. Do not guess a direct chat
        // using their sender, which would incorrectly pull group messages into People.
        guard let first = chats.first else { orphans += 1; return }
        let id = message.guid?.lowercased() ?? "row:\(message.rowID)"
        let existing = messageIndexes[id]
        // Resolve chat joins and duplicate GUIDs together. Groups win, then the smallest ID.
        var conversationID = existing.map { records[$0].conversationID } ?? first
        var ambiguous = false
        for candidate in chats where candidate != conversationID {
            ambiguous = true
            let group = conversations[candidate]?.isGroup == true
            let currentGroup = conversations[conversationID]?.isGroup == true
            if group == currentGroup {
                conversationID = min(candidate, conversationID)
            } else if group {
                conversationID = candidate
            }
        }
        let index: Int
        if let existing {
            index = existing
            duplicates += 1
            // Keep the original date and text source, but never carry a guessed direct sender into a group.
            if conversationID != records[index].conversationID {
                records[index].conversationID = conversationID
                if !records[index].isFromMe { records[index].senderID = sender(of: message, in: conversationID) }
            }
        } else {
            let (kind, isUnrecognized) = message.classification
            if isUnrecognized { unrecognizedEvents += 1 }
            index = records.count
            messageIndexes[id] = index
            records.append(MessageRecord(id: id, date: date, conversationID: conversationID,
                                         senderID: sender(of: message, in: conversationID),
                                         isFromMe: message.isFromMe, kind: kind,
                                         emojiCounts: try kind == .message ? text.map(EmojiExtractor.count(in:)) : nil,
                                         sourceRowID: message.rowID, sourceEditDate: message.editDate,
                                         attachments: kind == .message ? attachments(of: message) : [:],
                                         reaction: message.reaction))
        }
        if ambiguous { ambiguousIndexes.insert(index) }
        // A later duplicate can carry the edit or Undo Send. Count the original once.
        if let edits, records[index].kind == .message {
            if edits.isEdited { records[index].isEdited = true }
            if edits.isUnsent { retractedIndexes.insert(index) }
        }
    }

    /// Messages flags voice messages but often stores their recordings without a type.
    private func attachments(of message: RawMessage) -> [AttachmentKind: Int] {
        message.isVoiceMessage ? [.voiceMessage: 1] : attachments[message.rowID] ?? [:]
    }

    /// Nil for my own messages. An unknown sender in a direct conversation is its one participant.
    private mutating func sender(of message: RawMessage, in conversationID: String) -> String? {
        if message.isFromMe { return nil }
        if let handle = message.handleID, handle > 0 { return personID(forHandle: handle) }
        return conversations[conversationID]?.personID ?? addUnknownPerson("unknown:sender:\(conversationID)")
    }

    // MARK: Result

    func dataset() -> MessageDataset {
        let usedConversations = Set(records.lazy.map(\.conversationID))
        let importedConversations = conversations.values.filter { usedConversations.contains($0.id) }.sorted { $0.id < $1.id }
        let usedPeople = Set(importedConversations.flatMap(\.participantIDs)).union(records.lazy.compactMap(\.senderID))
        var data = MessageDataset(messages: records.sorted(by: MessageRecord.precedes),
                                  people: people.values.filter { usedPeople.contains($0.id) }.sorted { $0.id < $1.id },
                                  conversations: importedConversations, notes: notes)
        data.hasCanonicalMessages = true
        return data
    }

    private var notes: [ImportNote] {
        var notes: [ImportNote] = []
        if !messageColumns.isSuperset(of: ["associated_message_type", "item_type"]) { notes.append(.missingEventMetadata) }
        if !messageColumns.contains("guid") { notes.append(.missingMessageIdentifiers) }
        if !retractedIndexes.isEmpty {
            let mine = retractedIndexes.count { records[$0].isFromMe }
            notes.append(.retractedMessages(byMe: mine, byOthers: retractedIndexes.count - mine))
        }
        let withoutText = records.count { $0.kind == .message && $0.emojiCounts == nil }
        let counted: [(Int, (Int) -> ImportNote)] = [
            (orphans, ImportNote.orphanedRecords), (ambiguousIndexes.count, ImportNote.multipleConversations),
            (invalidDates, ImportNote.invalidDates), (unsent, ImportNote.unsentMessages),
            (duplicates, ImportNote.duplicateMessages), (unknownHandles.count, ImportNote.unknownSenders),
            (uncertainChats, ImportNote.uncertainConversations), (unrecognizedEvents, ImportNote.unrecognizedEvents),
            (records.count { $0.isEdited }, ImportNote.editedMessages), (withoutText, ImportNote.messagesWithoutText)
        ]
        return notes + counted.compactMap { count, note in count > 0 ? note(count) : nil }
    }
}

public enum MessagesImportError: Error, Sendable {
    /// The URL is not a file on this Mac.
    case notLocalFile
    /// SQLite could not open the file, for example if access to its folder was denied.
    case cannotOpen
    /// The file is not a Messages database.
    case unsupportedSchema
    /// Messages holds a lock on the database.
    case busy
    /// SQLite failed partway through reading.
    case unreadable
}

private struct RawChat {
    let rowID: Int64
    let style: Int64?
    let identifier: String?
    /// A stored title is literal, even if it resembles an address or participant list.
    let displayName: String?
    let guid: String?

    init(row: MetadataRow) {
        rowID = row.integer(0); style = row.optionalInteger(1); identifier = row.nonemptyString(2)
        displayName = row.string(3).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        guid = row.nonemptyString(4)
    }
}

private struct RawMessage {
    /// The columns `init(row:)` reads after the row ID, in order.
    static let columns = ["guid", "date", "is_from_me", "handle_id", "associated_message_type",
                          "item_type", "group_action_type", "is_system_message", "is_service_message",
                          "balloon_bundle_id", "associated_message_guid", "is_sent", "date_delivered",
                          "associated_message_emoji", "is_audio_message", "date_edited"]

    let rowID: Int64
    let guid: String?
    let date: Int64?
    let isFromMe: Bool
    let handleID: Int64?
    let associatedType: Int64?
    let itemType: Int64
    let groupAction: Int64
    let isSystem: Bool
    let isService: Bool
    let balloonID: String?
    let associatedGUID: String?
    let isSent: Int64?
    let dateDelivered: Int64?
    let isVoiceMessage: Bool
    let editDate: Int64?
    let reaction: Reaction?

    init(row: MetadataRow) {
        rowID = row.integer(0); guid = row.nonemptyString(1); date = row.optionalInteger(2)
        isFromMe = row.integer(3) != 0; handleID = row.optionalInteger(4)
        associatedType = row.optionalInteger(5); itemType = row.integer(6); groupAction = row.integer(7)
        isSystem = row.integer(8) != 0; isService = row.integer(9) != 0
        balloonID = row.nonemptyString(10); associatedGUID = row.nonemptyString(11)
        isSent = row.optionalInteger(12); dateDelivered = row.optionalInteger(13)
        isVoiceMessage = row.integer(15) != 0
        editDate = row.optionalInteger(16)
        reaction = Reaction(code: associatedType, emoji: row.nonemptyString(14), target: associatedGUID)
    }

    var classification: (kind: MessageKind, isUnrecognized: Bool) {
        if reaction != nil { return (.reaction, false) }
        let associated = associatedType ?? 0
        if associated == 4000 { return (.system, false) } // A poll vote is an event.
        if itemType != 0 || groupAction != 0 || isSystem || isService {
            return (.system, !(0...8).contains(itemType))
        }
        guard [0, 2, 3].contains(associated) else { return (.system, true) }
        if balloonID?.contains("com.apple.messages.Polls") == true,
           let target = associatedGUID, target.lowercased() != guid?.lowercased() {
            return (.system, false)
        }
        return (.message, false)
    }
}

private extension AttachmentKind {
    init(mimeType: String?, isSticker: Bool) {
        let type = mimeType?.lowercased() ?? ""
        self = if isSticker { .sticker }
            else if type == "image/gif" { .gif }
            else if type.hasPrefix("image/") { .photo }
            else if type.hasPrefix("video/") { .video }
            else { .file }
    }
}

private extension Reaction {
    /// Reads `associated_message_type`. 2000–2005 add a classic tapback and 3000–3005 remove one,
    /// 2006 and 3006 do the same for an emoji, and 1000, 2007, and 3007 are stickers. Nil for other codes.
    init?(code: Int64?, emoji: String?, target: String?) {
        guard let code, code == 1000 || (2000...2007).contains(code) || (3000...3007).contains(code) else { return nil }
        let classic: [Tapback] = [.loved, .liked, .disliked, .laughed, .emphasized, .questioned]
        let variant = Int(code % 1000)
        let tapback: Tapback = switch code {
        case 1000: .sticker
        case _ where variant < classic.count: classic[variant]
        case _ where variant == 6: .emoji(emoji)
        default: .sticker
        }
        let (id, part) = target.map(Self.parse(target:)) ?? (nil, 0)
        self.init(tapback: tapback, isRemoval: code >= 3000, targetID: id, targetPart: part)
    }

    /// "p:1/GUID" names part 1 of a message and "bp:GUID" its body. Either way the message is GUID,
    /// lowercased like `MessageRecord.id`.
    private static func parse(target: String) -> (id: String?, part: Int) {
        if target.hasPrefix("p:"), let slash = target.firstIndex(of: "/") {
            return (target[target.index(after: slash)...].lowercased(), Int(target[..<slash].dropFirst(2)) ?? 0)
        }
        return ((target.hasPrefix("bp:") ? target.dropFirst(3) : Substring(target)).lowercased(), 0)
    }
}
