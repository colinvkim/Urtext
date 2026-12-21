import Foundation
import UniformTypeIdentifiers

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
    private var attachmentsByMessageRow: [Int64: MessageAttachments] = [:]
    private var records: [MessageRecord] = []
    /// Positions in `records` by message ID.
    private var messageIndexes: [String: Int] = [:]

    private var missingAttachmentMetadata = false
    private var unknownHandles = Set<Int64>()
    private var uncertainChats = 0
    private var orphans = 0
    private var ambiguousIndexes = Set<Int>()
    private var invalidDates = 0
    private var unsent = 0
    private var withdrawalsByIndex: [Int: WithdrawalCoverage] = [:]
    private var revisionsByIndex: [Int: TextRevision] = [:]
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

    /// The authorizer blocks file names. Hidden attachments, such as link previews, don't count.
    mutating func readAttachments() throws {
        let columns = try database.columns(in: "attachment")
        guard !columns.isEmpty,
              try database.columns(in: "message_attachment_join").isSuperset(of: ["message_id", "attachment_id"]) else {
            missingAttachmentMetadata = true
            return
        }
        let guid = columns.column("guid", prefix: "a.")
        try database.query("""
            SELECT j.message_id, a.ROWID, \(columns.column("mime_type", prefix: "a.")),
                   \(columns.column("uti", prefix: "a.")), \(columns.column("is_sticker", prefix: "a.")),
                   \(columns.column("hide_attachment", prefix: "a.")), CASE WHEN \(guid) GLOB 'at_*' THEN lower(\(guid)) END
            FROM message_attachment_join AS j JOIN attachment AS a ON a.ROWID = j.attachment_id
            """) { row in
            let type = StoredAttachment(mimeType: row.string(2), uti: row.nonemptyString(3), isSticker: row.integer(4) != 0)
            let hidden = row.integer(5) != 0
            let partGUID = row.string(6)
            if hidden {
                guard case .possibleRecording(let source) = type, source != .untyped || partGUID != nil else { return }
            }
            attachmentsByMessageRow[row.integer(0), default: MessageAttachments()].byID[row.integer(1)] = (type, hidden, partGUID)
        }
    }

    mutating func readMessages() throws {
        let column = { [messageColumns] in messageColumns.column($0, prefix: "m.") }
        var fields = ["m.ROWID"] + RawMessage.columns.map(column) + ["j.chat_id"]
        let chatColumn = Int32(fields.count - 1)
        fields.append(messageColumns.messageTextColumns(prefix: "m."))
        fields.append(column("message_summary_info"))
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
        guard let timestamp = MessagesTimestamp(message.date) else { invalidDates += 1; return }
        let date = timestamp.date
        if message.isFromMe && message.isSent == 0 && !message.isDelivered {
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
        let (kind, isUnrecognized) = message.classification
        let index: Int
        if let existing {
            index = existing
            duplicates += 1
            if conversationID != records[index].conversationID {
                records[index].conversationID = conversationID
                if !records[index].isFromMe { records[index].senderID = sender(of: message, in: conversationID) }
            }
        } else {
            if isUnrecognized { unrecognizedEvents += 1 }
            index = records.count
            messageIndexes[id] = index
            records.append(MessageRecord(id: id, date: date, conversationID: conversationID,
                                         senderID: sender(of: message, in: conversationID),
                                         isFromMe: message.isFromMe, kind: kind,
                                         sourceRowID: message.rowID, sourceEditDate: message.editDate,
                                         reaction: message.reaction))
            records[index].sourceNanosecond = timestamp.nanosecond
        }
        if ambiguous { ambiguousIndexes.insert(index) }
        guard kind == .message, records[index].kind == .message, records[index].isFromMe == message.isFromMe else { return }
        try mergeContent(of: message, timestamp: timestamp, text: text, edits: edits, at: index)
    }

    private mutating func mergeContent(of message: RawMessage, timestamp: MessagesTimestamp, text: String?, edits: EditSummary?, at index: Int) throws {
        guard let first = records[index].sourceRowID else { return }
        let isCopy = first != message.rowID
        if isCopy {
            if records[index].copyRowIDs == nil { records[index].copyRowIDs = [first] }
            records[index].copyRowIDs?.append(message.rowID)
        }
        let copyAttachments = isCopy ? attachmentsByMessageRow.removeValue(forKey: message.rowID) : nil
        let change: WithdrawalCoverage.Change
        if let edits, edits.isUnsent {
            change = withdrawalsByIndex[index, default: .partial([])].include(edits)
        } else {
            change = isCopy && withdrawalsByIndex[index] != nil ? .ignore : .merge
        }
        switch change {
        case .ignore: return
        case .suppress:
            attachmentsByMessageRow[first] = nil
            revisionsByIndex[index] = nil
            records[index].textOverride = .retracted
            records[index].sourceEditDate = nil
            records[index].sourceUnsentParts = nil
            records[index].isEdited = false
            records[index].emojiCounts = nil
            records[index].attachments = [:]
            return
        case .replace:
            if isCopy { attachmentsByMessageRow[first] = copyAttachments }
        case .merge:
            if let copyAttachments {
                attachmentsByMessageRow[first, default: MessageAttachments()].byID.merge(copyAttachments.byID) { current, _ in current }
            }
        }
        if message.isVoiceMessage { attachmentsByMessageRow[first, default: MessageAttachments()].isVoiceMessage = true }
        records[index].attachments = attachmentsByMessageRow[first]?.counts(
            messageID: records[index].id, withdrawn: edits?.unsentParts ?? []) ?? [:]

        var revision = TextRevision(date: MessagesTimestamp(message.editDate)?.duration,
                                    latestEdit: edits?.latestEdit.map { .seconds($0) },
                                    isEdited: edits?.isEdited == true,
                                    hasText: text != nil)
        var useText = true
        if isCopy, change == .merge {
            let previous = revisionsByIndex[index] ?? TextRevision(hasText: records[index].emojiCounts != nil)
            useText = revision.selectText(over: previous)
        }
        if revision.needsTracking { revisionsByIndex[index] = revision }
        else if isCopy { revisionsByIndex[index] = nil }
        records[index].isEdited = revision.isEdited
        if useText {
            if isCopy {
                records[index].textOverride = .copy(rowID: message.rowID, date: timestamp.date, nanosecond: timestamp.nanosecond)
            }
            records[index].sourceEditDate = message.editDate
            records[index].sourceUnsentParts = edits?.unsentParts
            records[index].emojiCounts = try text.map(EmojiExtractor.count(in:))
        }
    }

    /// Nil for my own messages. An unknown sender in a direct conversation is its one participant.
    private mutating func sender(of message: RawMessage, in conversationID: String) -> String? {
        if message.isFromMe { return nil }
        if let handle = message.handleID, handle > 0 {
            if handles[handle] == nil, let person = conversations[conversationID]?.personID,
               people[person]?.addresses.isEmpty == false { return person }
            return personID(forHandle: handle)
        }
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
        if missingAttachmentMetadata { notes.append(.missingAttachmentMetadata) }
        if !messageColumns.contains("is_audio_message") { notes.append(.missingVoiceMessageFlag) }
        let retractedIndexes = withdrawalsByIndex.keys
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
                          "balloon_bundle_id", "associated_message_guid", "is_sent", "date_delivered", "is_delivered",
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
    let isDelivered: Bool
    let isVoiceMessage: Bool
    let editDate: Int64?
    let reaction: Reaction?

    init(row: MetadataRow) {
        rowID = row.integer(0); guid = row.nonemptyString(1); date = row.optionalInteger(2)
        isFromMe = row.integer(3) != 0; handleID = row.optionalInteger(4)
        associatedType = row.optionalInteger(5); itemType = row.integer(6); groupAction = row.integer(7)
        isSystem = row.integer(8) != 0; isService = row.integer(9) != 0
        balloonID = row.nonemptyString(10); associatedGUID = row.nonemptyString(11)
        isSent = row.optionalInteger(12); isDelivered = row.integer(13) > 0 || row.integer(14) != 0
        isVoiceMessage = row.integer(16) != 0
        editDate = row.optionalInteger(17)
        reaction = Reaction(code: associatedType, emoji: row.nonemptyString(15), target: associatedGUID)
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

private enum WithdrawalCoverage {
    case partial(Set<String>)
    case conflict(Set<String>)
    case full

    enum Change { case merge, replace, ignore, suppress }

    mutating func include(_ edits: EditSummary) -> Change {
        if edits.isFullyUnsent {
            self = .full
            return .suppress
        }
        let incoming = edits.unsentParts
        let known: Set<String>
        switch self {
        case .full: return .ignore
        case .partial(let parts) where parts == incoming: return .merge
        case .partial(let parts), .conflict(let parts): known = parts
        }
        if incoming.isSuperset(of: known) {
            self = .partial(incoming)
            return .replace
        }
        if incoming.isSubset(of: known) { return .ignore }
        self = .conflict(known.union(incoming))
        return .suppress
    }
}

private struct TextRevision {
    private enum Order { case older, same, newer }

    var date: Duration?
    var latestEdit: Duration?
    var isEdited = false
    var hasText: Bool
    var needsTracking: Bool { date != nil || isEdited }

    mutating func selectText(over previous: Self) -> Bool {
        switch order(relativeTo: previous) {
        case .older:
            self = previous
            return false
        case .newer: return true
        case .same:
            date = date ?? previous.date
            latestEdit = latestEdit ?? previous.latestEdit
            isEdited = isEdited || previous.isEdited
            if hasText && !previous.hasText { return true }
            hasText = previous.hasText
            return false
        }
    }

    private func order(relativeTo previous: Self) -> Order {
        if let date, let priorDate = previous.date, date != priorDate {
            return date > priorDate ? .newer : .older
        }
        if let latestEdit, let priorEdit = previous.latestEdit {
            if latestEdit == priorEdit { return .same }
            return latestEdit > priorEdit ? .newer : .older
        }
        let current = date ?? latestEdit ?? .zero
        let prior = previous.date ?? previous.latestEdit ?? .zero
        if current != prior { return current > prior ? .newer : .older }
        if current == .zero, isEdited != previous.isEdited { return isEdited ? .newer : .older }
        return .same
    }
}

private struct MessageAttachments {
    var byID: [Int64: (type: StoredAttachment, hidden: Bool, guid: String?)] = [:]
    var isVoiceMessage = false

    func counts(messageID: String, withdrawn: Set<String>) -> [AttachmentKind: Int] {
        enum Visibility: Comparable { case visible, hidden, withdrawn }
        var counts: [AttachmentKind: Int] = [:]
        var recording = (source: RecordingSource.none, visibility: Visibility.visible)
        var visibleCandidates = 0
        for attachment in byID.values {
            let removed = withdrawn.contains { attachment.guid == "at_\($0)_\(messageID)" }
            let visibility: Visibility = removed ? .withdrawn : (attachment.hidden ? .hidden : .visible)
            switch attachment.type {
            case .item(let kind):
                if visibility == .visible { counts[kind, default: 0] += 1 }
            case .possibleRecording(let source):
                if source == .untyped && visibility == .hidden { continue }
                if visibility == .visible { visibleCandidates += 1 }
                if (source, visibility) > recording { recording = (source, visibility) }
            }
        }
        if isVoiceMessage && recording.visibility != .withdrawn {
            counts[.voiceMessage] = 1
            if recording.source != .none && recording.visibility == .visible { visibleCandidates -= 1 }
        }
        if visibleCandidates > 0 { counts[.file, default: 0] += visibleCandidates }
        return counts
    }
}

private enum RecordingSource: Comparable { case none, untyped, audio, caf }

private enum StoredAttachment {
    case item(AttachmentKind)
    case possibleRecording(RecordingSource)

    init(mimeType: String?, uti: String?, isSticker: Bool) {
        if isSticker { self = .item(.sticker); return }
        let mime = mimeType?.prefix { $0 != ";" }.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if mime.isEmpty || mime == "application/octet-stream" {
            if let uti { self.init(uti: uti) }
            else { self = .possibleRecording(.untyped) }
        } else {
            self = if mime == "image/gif" { .item(.gif) }
                else if mime.hasPrefix("image/") { .item(.photo) }
                else if mime.hasPrefix("video/") { .item(.video) }
                else if mime == "audio/x-caf" || mime == "audio/caf" { .possibleRecording(.caf) }
                else if mime.hasPrefix("audio/") { .possibleRecording(.audio) }
                else { .item(.file) }
        }
    }

    private init(uti: String) {
        // LaunchServices can be unavailable even for built-in types.
        switch uti.lowercased() {
        case "com.compuserve.gif": self = .item(.gif)
        case "public.jpeg", "public.jpeg-2000", "public.jpeg-xl", "public.png", "public.tiff",
             "public.heic", "public.heif", "public.heics", "public.avif", "public.camera-raw-image", "public.svg-image",
             "com.microsoft.bmp", "com.microsoft.ico", "org.webmproject.webp":
            self = .item(.photo)
        case "public.video", "public.mpeg-4", "public.mpeg", "public.mpeg-2-video", "public.avi", "public.3gpp",
             "com.apple.quicktime-movie", "org.webmproject.webm":
            self = .item(.video)
        case "com.apple.coreaudio-format": self = .possibleRecording(.caf)
        case "public.mpeg-4-audio", "public.mp3", "public.aac-audio", "public.aifc-audio", "public.aiff-audio",
             "com.apple.m4a-audio", "com.apple.quicktime-audio", "com.apple.protected-mpeg-4-audio",
             "com.microsoft.waveform-audio", "org.3gpp.adaptive-multi-rate-audio", "org.xiph.flac":
            self = .possibleRecording(.audio)
        default:
            guard let type = UTType(uti) else { self = .item(.file); return }
            self = if type.conforms(to: .gif) { .item(.gif) }
                else if type.conforms(to: .image) { .item(.photo) }
                else if type.conforms(to: .movie) { .item(.video) }
                else if type.conforms(to: .audio) { .possibleRecording(.audio) }
                else { .item(.file) }
        }
    }
}

private extension Reaction {
    /// Reads `associated_message_type`. 2000–2005 add a classic tapback and 3000–3005 remove one,
    /// 2006 and 3006 do the same for an emoji, 2007 and 3007 for a sticker. 1000 places a sticker on a bubble.
    init?(code: Int64?, emoji: String?, target: String?) {
        guard let code, code == 1000 || (2000...2007).contains(code) || (3000...3007).contains(code) else { return nil }
        let (id, part) = target.map(Self.parse(target:)) ?? (nil, 0)
        if code == 1000 {
            self.init(placingStickerOn: id, targetPart: part)
            return
        }
        let classic: [Tapback] = [.loved, .liked, .disliked, .laughed, .emphasized, .questioned]
        let variant = Int(code % 1000)
        let tapback: Tapback = switch variant {
        case classic.indices: classic[variant]
        case 6: .emoji(emoji)
        default: .sticker
        }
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
