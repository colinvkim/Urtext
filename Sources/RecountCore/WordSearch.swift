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
        let counter = try WordCounter(word)
        try Task.checkCancellation()
        guard url.isFileURL else { throw MessagesImportError.notLocalFile }
        var seen = Set<String>()
        let messages = messages.filter { $0.kind == .message && seen.insert($0.id).inserted }
        var result = WordSearchResult(word: counter.word, totalMessages: messages.count)
        guard !messages.isEmpty else { return result }
        let db = try MetadataDatabase(url: url, allowsPlainText: true)
        try db.execute("PRAGMA query_only = ON")
        try db.execute("BEGIN DEFERRED TRANSACTION")
        defer { try? db.execute("ROLLBACK") }
        let columns = try db.columns(in: "message")
        guard columns.contains("date"), columns.contains("is_from_me") else {
            throw MessagesImportError.unsupportedSchema
        }
        guard columns.contains("text") || columns.contains("attributedbody") else { return result }
        let byRow = Dictionary(messages.compactMap { message in
            message.sourceRowID.map { ($0, message) }
        }, uniquingKeysWith: { first, _ in first })
        let rows = byRow.keys.sorted()
        let guid = columns.contains("guid") ? "guid" : "NULL"
        let text = columns.contains("text") ? "text" : "NULL"
        let body = columns.contains("attributedbody") ? "attributedBody" : "NULL"
        // Bounded primary-key lookups read text only for the selected imported records.
        // The query contains numeric row IDs; the user's word never enters SQL.
        for start in stride(from: 0, to: rows.count, by: 500) {
            try Task.checkCancellation()
            let ids = rows[start..<min(start + 500, rows.count)].map(String.init).joined(separator: ",")
            try db.query("SELECT ROWID, \(guid), \(text), date, is_from_me, \(body) FROM message WHERE ROWID IN (\(ids))") { row in
                try Task.checkCancellation()
                guard let message = byRow[row.integer(0)] else { return }
                let id = row.nonemptyString(1)?.lowercased() ?? "row:\(row.integer(0))"
                // A database can change after import. Do not search a replacement row.
                let rawDate = row.integer(3)
                let seconds = rawDate >= 1_000_000_000_000 ? Double(rawDate) / 1_000_000_000 : Double(rawDate)
                guard message.id == id, message.date == Date(timeIntervalSinceReferenceDate: seconds),
                      message.isFromMe == (row.integer(4) != 0),
                      let text = AttributedBody.text(plain: row.string(2), body: row.blob(5)) else { return }
                try result.include(text, fromMe: message.isFromMe, counter: counter)
            }
        }
        return result
    }
}

struct WordCounter {
    let word: String
    private let tokens: NSRegularExpression

    init(_ input: String) throws {
        word = Self.normalize(input.trimmingCharacters(in: .whitespacesAndNewlines))
        tokens = try NSRegularExpression(pattern: "[\\p{L}\\p{N}_][\\p{L}\\p{M}\\p{N}_]*(?:['-][\\p{L}\\p{N}_][\\p{L}\\p{M}\\p{N}_]*)*")
        let range = NSRange(word.startIndex..., in: word)
        guard !word.isEmpty, tokens.firstMatch(in: word, range: range)?.range == range else {
            throw WordSearchError.invalidWord
        }
    }

    func occurrences(in text: String) throws -> Int {
        let text = Self.normalize(text)
        var count = 0
        var cancelled = false
        tokens.enumerateMatches(in: text, range: NSRange(text.startIndex..., in: text)) { match, _, stop in
            if Task.isCancelled { cancelled = true; stop.pointee = true; return }
            if let match, let range = Range(match.range, in: text), text[range] == word { count += 1 }
        }
        if cancelled { throw CancellationError() }
        return count
    }

    private static func normalize(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: "’", with: "'")
            .lowercased(with: Locale(identifier: "en_US_POSIX"))
    }
}
