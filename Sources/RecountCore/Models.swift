import Foundation

public enum MessageKind: String, Codable, Sendable {
    case message, reaction, system, edit
}

public struct MessageRecord: Codable, Identifiable, Sendable, Hashable {
    public var id: String
    public var date: Date
    public var conversationID: String
    public var senderID: String?
    public var isFromMe: Bool
    public var kind: MessageKind
    /// The original SQLite row, used for explicit, on-demand text searches.
    public var sourceRowID: Int64?
    /// Nil means text was unavailable or not analyzed; an empty dictionary means no emoji were found.
    public var emojiCounts: [String: Int]?
    public init(id: String, date: Date, conversationID: String, senderID: String?, isFromMe: Bool, kind: MessageKind = .message, emojiCounts: [String: Int]? = nil, sourceRowID: Int64? = nil) {
        self.id = id; self.date = date; self.conversationID = conversationID
        self.senderID = senderID; self.isFromMe = isFromMe; self.kind = kind
        self.emojiCounts = emojiCounts
        self.sourceRowID = sourceRowID
    }
}

public struct Person: Codable, Identifiable, Sendable, Hashable {
    public var id: String
    public var address: String
    public var displayName: String?
    public init(id: String, address: String, displayName: String? = nil) {
        self.id = id; self.address = address; self.displayName = displayName
    }
    public var name: String { displayName ?? address }
}

public struct Conversation: Codable, Identifiable, Sendable, Hashable {
    public enum NameSource: String, Codable, Sendable {
        case explicit
        case participants
    }

    public var id: String
    public var name: String
    /// Explicit titles remain literal; participant titles can follow resolved names and local labels.
    public var nameSource: NameSource
    public var participantIDs: [String]
    public var isGroup: Bool
    public init(id: String, name: String, participantIDs: [String], isGroup: Bool, nameSource: NameSource = .explicit) {
        self.id = id; self.name = name; self.participantIDs = participantIDs; self.isGroup = isGroup
        self.nameSource = nameSource
    }
}

public struct MessageDataset: Codable, Sendable {
    public var messages: [MessageRecord]
    public var people: [Person]
    public var conversations: [Conversation]
    public var importedAt: Date
    public var sourceName: String
    public var notes: [ImportNote]
    public var emojiAnalysisEnabled: Bool
    public init(messages: [MessageRecord], people: [Person], conversations: [Conversation], importedAt: Date = .now, sourceName: String = "Messages", notes: [ImportNote] = [], emojiAnalysisEnabled: Bool = false) {
        self.messages = messages; self.people = people; self.conversations = conversations
        self.importedAt = importedAt; self.sourceName = sourceName; self.notes = notes
        self.emojiAnalysisEnabled = emojiAnalysisEnabled
    }
    public static let empty = MessageDataset(messages: [], people: [], conversations: [])
}

/// Something the importer skipped, merged, or could not classify. Counts are records unless named otherwise.
public enum ImportNote: Codable, Sendable, Hashable {
    /// The database has no reaction or item-type columns, so events may count as messages.
    case missingEventMetadata
    /// The database has no message GUIDs, so duplicates across rows cannot be found.
    case missingMessageIdentifiers
    /// Records without a conversation were skipped. They can be deleted history.
    case orphanedRecords(Int)
    /// Records linked to more than one conversation were counted once, preferring a group.
    case multipleConversations(Int)
    /// Records with a missing or impossible timestamp were skipped.
    case invalidDates(Int)
    /// Outgoing records that were never sent or delivered were skipped.
    case unsentMessages(Int)
    /// Rows that repeat a message GUID were counted once.
    case duplicateMessages(Int)
    /// Senders with no handle record. They appear with placeholder names.
    case unknownSenders(Int)
    /// Conversations whose participants were missing or inconsistent.
    case uncertainConversations(Int)
    /// Records with an unrecognized event type were counted as system events.
    case unrecognizedEvents(Int)
    /// Edited messages count once, at their original date.
    case editedMessages(Int)
    /// Messages with no plain text to analyze for emoji.
    case messagesWithoutText(Int)
}
