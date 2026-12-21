import Foundation

public enum MessageKind: String, Codable, Sendable {
    case message, reaction, system
}

/// What an attachment is, going by its type. The attachment itself is never opened.
public enum AttachmentKind: String, Codable, Sendable, CaseIterable {
    case photo, video, gif, voiceMessage, sticker
    /// Documents, contacts, audio files, and anything without a known type.
    case file
}

public struct MessageRecord: Codable, Identifiable, Sendable, Hashable {
    public var id: String
    public var date: Date
    public var conversationID: String
    public var senderID: String?
    /// The first SQLite row for this message, even when a copy supplies the current text.
    public var sourceRowID: Int64?
    var copyRowIDs: [Int64]?
    var sourceUnsentParts: Set<String>?
    /// Orders imports whose dates round to the same instant.
    var sourceNanosecond: Int32?
    /// The exact edit timestamp of the row that supplies the text.
    public var sourceEditDate: Int64?
    // Group the flags in the padding after the optional timestamp.
    public var isFromMe: Bool
    public var kind: MessageKind
    /// Whether the sender edited the message after sending it, however many times.
    public var isEdited: Bool
    /// Nil means text was unavailable; an empty dictionary means no emoji were found.
    public var emojiCounts: [String: Int]?
    /// How many of each kind of attachment the message has. A voice message counts as one.
    public var attachments: [AttachmentKind: Int]
    /// What a reaction record adds or removes. Nil for every other kind.
    public var reaction: Reaction?

    enum TextOverride: Codable, Sendable, Hashable {
        case copy(rowID: Int64, date: Date, nanosecond: Int32?)
        case retracted
    }
    var textOverride: TextOverride?

    var textSource: (rowID: Int64, date: Date, nanosecond: Int32?)? {
        switch textOverride {
        case nil: sourceRowID.map { ($0, date, sourceNanosecond) }
        case .copy(let rowID, let date, let nanosecond): (rowID, date, nanosecond)
        case .retracted: nil
        }
    }

    public init(id: String, date: Date, conversationID: String, senderID: String?, isFromMe: Bool, kind: MessageKind = .message,
                emojiCounts: [String: Int]? = nil, sourceRowID: Int64? = nil, sourceEditDate: Int64? = nil,
                attachments: [AttachmentKind: Int] = [:], isEdited: Bool = false, reaction: Reaction? = nil) {
        self.id = id; self.date = date; self.conversationID = conversationID
        self.senderID = senderID; self.isFromMe = isFromMe; self.kind = kind
        self.emojiCounts = emojiCounts
        self.sourceRowID = sourceRowID
        self.sourceEditDate = sourceEditDate
        self.attachments = attachments
        self.isEdited = isEdited
        self.reaction = reaction
    }
}

/// A tapback, sticker, or emoji reaction, or the removal of one.
public struct Reaction: Codable, Sendable, Hashable {
    public var tapback: Tapback
    public var isRemoval: Bool
    private var placedSticker: Bool?
    /// Each sticker placed on a bubble stands independently of its sticker Tapback.
    public var isStickerPlacement: Bool { placedSticker == true }
    /// The `MessageRecord.id` of the message reacted to. Nil when the database doesn't say.
    public var targetID: String?
    /// Which part of that message, such as the second of several photos. The first is 0.
    public var targetPart: Int
    public init(tapback: Tapback, isRemoval: Bool = false, targetID: String?, targetPart: Int = 0) {
        self.tapback = tapback
        self.isRemoval = isRemoval
        self.targetID = targetID
        self.targetPart = targetPart
    }

    public init(placingStickerOn targetID: String?, targetPart: Int = 0) {
        self.init(tapback: .sticker, targetID: targetID, targetPart: targetPart)
        placedSticker = true
    }
}

public enum Tapback: Codable, Sendable, Hashable {
    case loved, liked, disliked, laughed, emphasized, questioned
    /// Any emoji as a reaction. Nil when the database doesn't store which one.
    case emoji(String?)
    case sticker
}

public struct Person: Codable, Identifiable, Sendable, Hashable {
    public var id: String
    /// Phone numbers and email addresses, primary first. The importer gives each person one, or none
    /// when the database has no handle. A person combined from several addresses has them all.
    public var addresses: [String]
    /// The name to show. The importer leaves it nil; the app fills it from Contacts and labels.
    public var displayName: String?
    public init(id: String, addresses: [String], displayName: String? = nil) {
        self.id = id; self.addresses = addresses; self.displayName = displayName
    }
}

public struct Conversation: Codable, Identifiable, Sendable, Hashable {
    public var id: String
    /// The group's own name from Messages, kept literally. Nil for direct conversations and unnamed groups.
    public var title: String?
    /// The name to show. The importer leaves it nil; the app fills it.
    public var displayName: String?
    public var participantIDs: [String]
    public var isGroup: Bool
    public init(id: String, title: String? = nil, participantIDs: [String], isGroup: Bool) {
        self.id = id; self.title = title; self.participantIDs = participantIDs; self.isGroup = isGroup
    }
}

public struct MessageDataset: Codable, Sendable {
    public var messages: [MessageRecord] {
        didSet { hasCanonicalMessages = false }
    }
    // Only the importer guarantees unique IDs in date order. Revalidate after mutation or decoding.
    var hasCanonicalMessages = false
    private enum CodingKeys: CodingKey { case messages, people, conversations, importedAt, notes }
    public var people: [Person]
    public var conversations: [Conversation]
    public var importedAt: Date
    public var notes: [ImportNote]
    public init(messages: [MessageRecord], people: [Person], conversations: [Conversation], importedAt: Date = .now, notes: [ImportNote] = []) {
        self.messages = messages; self.people = people; self.conversations = conversations
        self.importedAt = importedAt; self.notes = notes
    }
    public static let empty = MessageDataset(messages: [], people: [], conversations: [])
}

extension MessageRecord {
    static func precedes(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.date != rhs.date { return lhs.date < rhs.date }
        let left = lhs.sourceNanosecond ?? 0, right = rhs.sourceNanosecond ?? 0
        if left != right { return left < right }
        switch (lhs.sourceRowID, rhs.sourceRowID) {
        case let (left?, right?) where left != right: return left < right
        case (_?, nil): return true
        case (nil, _?): return false
        default: return lhs.id < rhs.id
        }
    }
}

/// Something the importer skipped, merged, or could not classify. Counts are records unless named otherwise.
public enum ImportNote: Codable, Sendable, Hashable {
    /// The database has no reaction or item-type columns, so events may count as messages.
    case missingEventMetadata
    /// The database has no message GUIDs, so duplicates across rows cannot be found.
    case missingMessageIdentifiers
    case missingAttachmentMetadata
    case missingVoiceMessageFlag
    /// Records without a conversation were skipped. They can be deleted history.
    case orphanedRecords(Int)
    /// Records linked to more than one conversation were counted once, preferring a group.
    case multipleConversations(Int)
    /// Records with a missing or impossible timestamp were skipped.
    case invalidDates(Int)
    /// Outgoing records that were never sent or delivered were skipped.
    case unsentMessages(Int)
    /// Messages that were fully or partly taken back with Undo Send. They still count.
    case retractedMessages(byMe: Int, byOthers: Int)
    /// Rows that repeat a message GUID were counted once.
    case duplicateMessages(Int)
    /// Senders with no handle record. They have no address.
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
