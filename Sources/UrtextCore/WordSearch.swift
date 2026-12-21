import Foundation

public struct WordSearchResult: Sendable {
    public let word: String
    public internal(set) var sentOccurrences = 0
    public internal(set) var receivedOccurrences = 0
    public internal(set) var matchingMessages = 0
    public internal(set) var searchedMessages = 0
    public let totalMessages: Int
    public var totalOccurrences: Int { sentOccurrences + receivedOccurrences }
    public var unavailableMessages: Int { totalMessages - searchedMessages }

    mutating func include(_ text: String, fromMe: Bool, counter: WordCounter) throws {
        let count = try counter.occurrences(in: text)
        searchedMessages += 1
        if count > 0 { matchingMessages += 1 }
        if fromMe { sentOccurrences += count } else { receivedOccurrences += count }
    }
}

public enum WordSearchError: Error, Sendable {
    /// The input is not one word.
    case invalidWord
}

/// Counts whole words without retaining message text or changing the source database.
public enum MessageWordSearch {
    public static func count(_ word: String, in messages: [MessageRecord], from url: URL) throws -> WordSearchResult {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        let counter = try WordCounter(trimmed)
        try Task.checkCancellation()
        var seen = Set<String>()
        var byRow: [Int64: Int] = [:]
        for (index, message) in messages.enumerated() {
            if index.isMultiple(of: 4096) { try Task.checkCancellation() }
            guard message.kind == .message, seen.insert(message.id).inserted else { continue }
            if let row = message.textSource?.rowID, byRow[row] == nil { byRow[row] = index }
        }
        let result = WordSearchResult(word: trimmed.lowercased(), totalMessages: seen.count)
        guard !byRow.isEmpty else { return result }
        let database = try MetadataDatabase(url: url)
        return try database.snapshot { try count(counter, in: messages, byRow: byRow, from: database, into: result) }
    }

    private static func count(_ counter: WordCounter, in messages: [MessageRecord], byRow: [Int64: Int],
                              from db: MetadataDatabase, into empty: WordSearchResult) throws -> WordSearchResult {
        var result = empty
        let columns = try db.columns(in: "message")
        guard columns.contains("date"), columns.contains("is_from_me") else {
            throw MessagesImportError.unsupportedSchema
        }
        guard columns.contains("text") || columns.contains("attributedbody") else { return result }
        let rows = byRow.keys.sorted()
        let fields = ["guid", "date", "is_from_me", "date_edited", "message_summary_info"]
            .map { columns.column($0) }.joined(separator: ", ")
        // Bounded primary-key lookups read text only for the selected imported records.
        // The query contains numeric row IDs; the user's word never enters SQL.
        for start in stride(from: 0, to: rows.count, by: 500) {
            try Task.checkCancellation()
            let ids = rows[start..<min(start + 500, rows.count)].map(String.init).joined(separator: ",")
            try db.query("SELECT ROWID, \(fields), \(columns.messageTextColumns()) FROM message WHERE ROWID IN (\(ids))") { row in
                try Task.checkCancellation()
                guard let index = byRow[row.integer(0)] else { return }
                let message = messages[index]
                let id = row.nonemptyString(1)?.lowercased() ?? "row:\(row.integer(0))"
                // A database can change after import. Do not search a replacement row.
                guard message.id == id, let source = message.textSource, let timestamp = MessagesTimestamp(row.integer(2)),
                      source.date == timestamp.date, source.nanosecond == nil || source.nanosecond == timestamp.nanosecond,
                      message.isFromMe == (row.integer(3) != 0), message.sourceEditDate == row.optionalInteger(4) else { return }
                let edits = row.blob(5).flatMap(EditSummary.init)
                guard edits?.isFullyUnsent != true, message.sourceUnsentParts == edits?.unsentParts else { return }
                if let copies = message.copyRowIDs, columns.contains("guid"), columns.contains("message_summary_info"),
                   try hasNewWithdrawal(for: message, in: copies.filter({ $0 != source.rowID }), from: db) { return }
                guard let text = AttributedBody.text(plain: row.string(6), body: row.blob(7)) else { return }
                try result.include(text, fromMe: message.isFromMe, counter: counter)
            }
        }
        return result
    }

    private static func hasNewWithdrawal(for message: MessageRecord, in copies: [Int64], from db: MetadataDatabase) throws -> Bool {
        let ids = copies.map(String.init).joined(separator: ",")
        var withdrawn = false
        try db.query("SELECT guid, is_from_me, message_summary_info FROM message WHERE ROWID IN (\(ids))") { row in
            try Task.checkCancellation()
            guard row.nonemptyString(0)?.lowercased() == message.id, (row.integer(1) != 0) == message.isFromMe,
                  let summary = row.blob(2).flatMap(EditSummary.init) else { return }
            if summary.isFullyUnsent || !summary.unsentParts.isSubset(of: message.sourceUnsentParts ?? []) {
                withdrawn = true
            }
        }
        return withdrawn
    }
}

struct WordCounter {
    private let word: String
    /// Finds every word in a text, or only this one in a language written without spaces.
    private let candidates: NSRegularExpression

    init(_ input: String) throws {
        word = Self.normalize(input)
        // Persian joins some words with the invisible U+200C, the way English does with a hyphen.
        let words = try NSRegularExpression(pattern: "[\\p{L}\\p{N}_][\\p{L}\\p{M}\\p{N}_]*(?:['\\x{200C}\\x{200D}-][\\p{L}\\p{N}_][\\p{L}\\p{M}\\p{N}_]*)*")
        let range = NSRange(word.startIndex..., in: word)
        guard !word.isEmpty, words.firstMatch(in: word, range: range)?.range == range else {
            throw WordSearchError.invalidWord
        }
        // These scripts run a whole sentence together, so the word counts wherever it appears.
        let unspaced = "[\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Thai}\\p{Lao}\\p{Khmer}\\p{Myanmar}]"
        candidates = word.range(of: unspaced, options: .regularExpression) == nil ? words
            : try NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: word) + "(?!\\p{M})")
    }

    func occurrences(in text: String) throws -> Int {
        let text = Self.normalize(text)
        var count = 0
        var cancelled = false
        candidates.enumerateMatches(in: text, range: NSRange(text.startIndex..., in: text)) { match, _, stop in
            if Task.isCancelled { cancelled = true; stop.pointee = true; return }
            if let match, let range = Range(match.range, in: text), text[range] == word { count += 1 }
        }
        if cancelled { throw CancellationError() }
        return count
    }

    private static func normalize(_ text: String) -> String {
        let text = text.unicodeScalars.contains("\u{20E3}")
            ? text.replacingOccurrences(of: "[0-9]\u{FE0F}?\u{20E3}", with: " ", options: .regularExpression)
            : text
        return text.precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: "’", with: "'")
            .folding(options: .caseInsensitive, locale: nil)
    }
}
