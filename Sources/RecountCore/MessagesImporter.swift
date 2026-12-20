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
    private var ambiguous = 0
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
        let oldestLinkedChat = try readLinkedChats()
        let fields = ["ROWID", chatColumns.column("style"), chatColumns.column("chat_identifier"),
                      chatColumns.column("display_name"), chatColumns.column("guid")]
        try database.query("SELECT \(fields.joined(separator: ", ")) FROM chat ORDER BY ROWID") { row in
            addChat(RawChat(row: row), oldestLinkedChat: oldestLinkedChat)
        }
    }

    /// chat_lookup ties one conversation's chat rows across services (iMessage, SMS, RCS).
    /// Rows sharing an identifier are one conversation. Maps each linked row to its oldest row.
    private func readLinkedChats() throws -> [Int64: Int64] {
        guard try database.columns(in: "chat_lookup").isSuperset(of: ["identifier", "chat"]) else { return [:] }
        var chatsByIdentifier: [String: Set<Int64>] = [:]
        try database.query("SELECT identifier, chat FROM chat_lookup") { row in
            if let identifier = row.string(0) { chatsByIdentifier[identifier, default: []].insert(row.integer(1)) }
        }
        var oldestLinkedChat: [Int64: Int64] = [:]
        func oldest(_ chat: Int64) -> Int64 {
            var chat = chat
            while let next = oldestLinkedChat[chat], next != chat { chat = next }
            return chat
        }
        for chats in chatsByIdentifier.values where chats.count > 1 {
            let roots = Set(chats.map(oldest))
            let root = roots.min()!
            for chat in roots { oldestLinkedChat[chat] = root }
        }
        for chat in oldestLinkedChat.keys { oldestLinkedChat[chat] = oldest(chat) }
        return oldestLinkedChat
    }

    private mutating func addChat(_ chat: RawChat, oldestLinkedChat: [Int64: Int64]) {
        var members = members[chat.rowID, default: []]
        // A group can have only one remaining member. Multiple distinct addresses are
        // kept out of People even when a damaged database labels that chat as direct.
        let isGroup = chat.style == 43 || members.count > 1 || (chat.style != 45 && chat.guid?.contains(";+;") == true)
        if chat.style == 45 && members.count > 1 { uncertainChats += 1 }
        if members.isEmpty && !isGroup {
            if let identifier = chat.identifier, Self.isAddress(identifier) {
                let personID = Self.personID(for: identifier)
                people[personID] = people[personID] ?? Person(id: personID, addresses: [identifier])
                members.insert(personID)
            } else {
                members.insert(addUnknownPerson("unknown:chat:\(chat.rowID)"))
                uncertainChats += 1
            }
        }
        let id: String
        if isGroup, let oldest = oldestLinkedChat[chat.rowID], oldest != chat.rowID, let linked = conversationIDs[oldest],
           conversations[linked]?.isGroup == true {
            id = linked
        } else if isGroup {
            id = "group:\(chat.identifier ?? chat.guid ?? String(chat.rowID))"
        } else {
            id = "direct:\(members.first!)" // A direct chat has exactly one member by now.
        }
        var conversation = conversations[id] ?? Conversation(id: id, participantIDs: [], isGroup: isGroup)
        conversation.participantIDs = members.union(conversation.participantIDs).sorted()
        if isGroup, let title = chat.displayName { conversation.title = title }
        conversations[id] = conversation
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

    /// Never selects *. The text (or the body's string) is analyzed in
    /// memory and only its emoji counts are kept. The edit summary is read only for messages
    /// with an edit date or no text, which is where Messages records edits and Undo Send.
    /// Attachment-only and multipart bubbles use the same single message identifier.
    mutating func readMessages() throws {
        var fields = ["m.ROWID"] + RawMessage.columns.map { messageColumns.column($0, prefix: "m.") } + ["j.chat_id"]
        let chatColumn = Int32(fields.count - 1)
        fields += ["text", "attributedBody"].map { messageColumns.column($0, prefix: "m.") }
        let column = { [messageColumns] in messageColumns.column($0, prefix: "m.") }
        fields.append("""
            CASE WHEN \(column("date_edited")) > 0 OR (COALESCE(\(column("text")), '') = '' AND \(column("attributedBody")) IS NULL)
            THEN \(column("message_summary_info")) END
            """)
        let query = """
            SELECT \(fields.joined(separator: ", "))
            FROM message AS m LEFT JOIN chat_message_join AS j ON j.message_id = m.ROWID
            ORDER BY m.ROWID, j.chat_id
            """
        // A message has one row for each chat it is in, so add it once its last row is read.
        var pending: (message: RawMessage, text: String?, edits: EditSummary?)?
        var chats = Set<Int64>()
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
            if let chat = row.optionalInteger(chatColumn) { chats.insert(chat) }
        }
        if let pending { try add(pending.message, in: chats, text: pending.text, edits: pending.edits) }
    }

    private mutating func add(_ message: RawMessage, in chats: Set<Int64>, text: String?, edits: EditSummary?) throws {
        guard let date = Date(messagesTimestamp: message.date) else { invalidDates += 1; return }
        if message.isFromMe && message.isSent == 0 && (message.dateDelivered ?? 0) <= 0 {
            unsent += 1
            return
        }
        // Orphan rows can be deleted/recoverable history. Do not guess a direct chat
        // using their sender, which would incorrectly pull group messages into People.
        let candidates = Set(chats.compactMap { conversationIDs[$0] })
        guard let conversationID = preferredConversation(candidates) else { orphans += 1; return }
        if candidates.count > 1 { ambiguous += 1 }

        let id = message.guid?.lowercased() ?? "row:\(message.rowID)"
        let (kind, isUnrecognized) = message.classification
        if messageIndexes[id] == nil {
            if isUnrecognized { unrecognizedEvents += 1 }
            messageIndexes[id] = records.count
            records.append(MessageRecord(id: id, date: date, conversationID: conversationID,
                                         senderID: sender(of: message, in: conversationID),
                                         isFromMe: message.isFromMe, kind: kind,
                                         emojiCounts: try kind == .message ? text.map(EmojiExtractor.count(in:)) : nil,
                                         sourceRowID: message.rowID,
                                         attachments: kind == .message ? attachments(of: message) : [:],
                                         reaction: message.reaction))
        } else {
            duplicates += 1
        }
        // A later duplicate can carry the edit or Undo Send. Count the original once.
        if let edits, let index = messageIndexes[id], records[index].kind == .message {
            if edits.isEdited { records[index].isEdited = true }
            if edits.isUnsent { retractedIndexes.insert(index) }
        }
    }

    /// Messages flags voice messages but often stores their recordings without a type.
    private func attachments(of message: RawMessage) -> [AttachmentKind: Int] {
        message.isVoiceMessage ? [.voiceMessage: 1] : attachments[message.rowID] ?? [:]
    }

    /// When a message's chats disagree, prefer a group, then the lowest conversation ID.
    private func preferredConversation(_ candidates: Set<String>) -> String? {
        candidates.count < 2 ? candidates.first
            : candidates.filter { conversations[$0]?.isGroup == true }.min() ?? candidates.min()
    }

    /// Nil for my own messages. An unknown sender in a direct conversation is its one participant.
    private mutating func sender(of message: RawMessage, in conversationID: String) -> String? {
        if message.isFromMe { return nil }
        if let handle = message.handleID, handle > 0 { return personID(forHandle: handle) }
        return conversations[conversationID]?.personID ?? addUnknownPerson("unknown:sender:\(conversationID)")
    }

    // MARK: Result

    func dataset() -> MessageDataset {
        let usedConversations = Set(records.map(\.conversationID))
        let importedConversations = conversations.values.filter { usedConversations.contains($0.id) }.sorted { $0.id < $1.id }
        let usedPeople = Set(importedConversations.flatMap(\.participantIDs)).union(records.compactMap(\.senderID))
        return MessageDataset(messages: records.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date },
                              people: people.values.filter { usedPeople.contains($0.id) }.sorted { $0.id < $1.id },
                              conversations: importedConversations, notes: notes)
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
            (orphans, ImportNote.orphanedRecords), (ambiguous, ImportNote.multipleConversations),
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
                          "associated_message_emoji", "is_audio_message"]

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
    let reaction: Reaction?

    init(row: MetadataRow) {
        rowID = row.integer(0); guid = row.nonemptyString(1); date = row.optionalInteger(2)
        isFromMe = row.integer(3) != 0; handleID = row.optionalInteger(4)
        associatedType = row.optionalInteger(5); itemType = row.integer(6); groupAction = row.integer(7)
        isSystem = row.integer(8) != 0; isService = row.integer(9) != 0
        balloonID = row.nonemptyString(10); associatedGUID = row.nonemptyString(11)
        isSent = row.optionalInteger(12); dateDelivered = row.optionalInteger(13)
        isVoiceMessage = row.integer(15) != 0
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
