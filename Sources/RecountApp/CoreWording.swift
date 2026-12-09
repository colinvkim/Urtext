import RecountCore

// Plain wording for the typed results that RecountCore returns. Core holds no user-facing prose.

extension ImportNote {
    var text: String {
        switch self {
        case .missingEventMetadata: "This older database has no event details, so some reactions may count as messages."
        case .missingMessageIdentifiers: "This database has no message IDs, so repeated rows can't be merged."
        case .orphanedRecords(let count): "Skipped records with no conversation: \(count.formatted())"
        case .multipleConversations(let count): "Records in more than one conversation, counted once: \(count.formatted())"
        case .invalidDates(let count): "Skipped records with no valid date: \(count.formatted())"
        case .unsentMessages(let count): "Skipped messages that were never sent: \(count.formatted())"
        case .duplicateMessages(let count): "Repeated messages, counted once: \(count.formatted())"
        case .unknownSenders(let count): "Senders with no contact details: \(count.formatted())"
        case .uncertainConversations(let count): "Conversations with unclear participants: \(count.formatted())"
        case .unrecognizedEvents(let count): "Unrecognized events, counted as system events: \(count.formatted())"
        case .editedMessages(let count): "Edited messages, counted once at their original date: \(count.formatted())"
        case .messagesWithoutText(let count): "Messages with no text for emoji counts: \(count.formatted())"
        }
    }
}

extension PeriodComparison {
    var text: String {
        switch self {
        case .available(let previousTotal, _): previousTotal == 0 ? "No messages in the previous period" : "Compared with the previous period"
        case .extendsPastImport: "These dates continue past the import"
        case .notEnoughHistory: "Not enough earlier history to compare"
        case .noPreviousPeriod: "All imported history"
        }
    }
}

extension DatePreset {
    var title: String {
        switch self {
        case .thisYear: "This year"
        case .lastYear: "Last year"
        case .past12Months: "Past 12 months"
        case .allTime: "All time"
        case .custom: "Custom"
        }
    }
}

extension Person {
    var name: String { displayName ?? address ?? "Unknown sender" }
}

extension Conversation {
    var name: String { displayName ?? title ?? "Unnamed group" }
}

extension MessagesImportError {
    var message: String {
        switch self {
        case .notLocalFile: "Choose a database file on this Mac."
        case .cannotOpen: "Recount can’t open this database. Check Full Disk Access in System Settings, then reopen Recount."
        case .unsupportedSchema: "This file isn’t a Messages database."
        case .busy: "Messages is updating its database. Try again in a moment."
        case .unreadable: "This database couldn’t be read. It may be damaged."
        }
    }
}

extension WordSearchError {
    var message: String { "Enter one word." }
}
