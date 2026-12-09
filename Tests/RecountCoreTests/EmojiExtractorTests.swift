import Foundation
import Testing
@testable import RecountCore

@Suite("Emoji extraction")
struct EmojiExtractorTests {
    @Test("Joined emoji, modifiers, flags, and keycaps remain whole")
    func completeGraphemes() throws {
        let england = "\u{1F3F4}\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}"
        let text = "Hello 😂😂 👩🏽‍💻 👨‍👩‍👧‍👦 👍🏽 👍🏻 🇺🇸 1️⃣ #️⃣ *️⃣ 2⃣ ❤️ ©️ \(england)"
        #expect(try EmojiExtractor.count(in: text) == [
            "😂": 2, "👩🏽‍💻": 1, "👨‍👩‍👧‍👦": 1, "👍🏽": 1, "👍🏻": 1, "🇺🇸": 1,
            "1️⃣": 1, "#️⃣": 1, "*️⃣": 1, "2⃣": 1, "❤️": 1, "©️": 1, england: 1
        ])
    }

    @Test("Text presentation, ordinary symbols, and nonemoji combining text are excluded")
    func excludesText() throws {
        #expect(try EmojiExtractor.count(in: "A private sentence. 0123456789 # * © ® ™ ❤ ☀ ☕︎ 🏽 🇦") == [:])
        #expect(try EmojiExtractor.count(in: "é é 中文 العربية https://example.com/a#1") == [:])
        #expect(try EmojiExtractor.count(in: "🙂\u{0301} A\u{FE0F} 1\u{FE0F} 👩\u{200D}") == [:])
    }

    @Test("Extraction observes task cancellation")
    func cancellation() async throws {
        let task = Task { () throws -> [String: Int] in
            withUnsafeCurrentTask { $0?.cancel() }
            return try EmojiExtractor.count(in: "😂")
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test("Datasets saved before emoji analysis decode with analysis disabled")
    func legacyDecoding() throws {
        let legacy = Data(#"{"messages":[{"id":"old","date":0,"conversationID":"c","isFromMe":true,"kind":"message","service":"iMessage"}],"people":[],"conversations":[],"importedAt":0,"sourceName":"Messages","warnings":[]}"#.utf8)
        let dataset = try JSONDecoder().decode(MessageDataset.self, from: legacy)
        #expect(!dataset.emojiAnalysisEnabled)
        #expect(dataset.messages[0].emojiCounts == nil)
    }
}
