import Foundation
import Testing
@testable import RecountCore
@testable import RecountApp

@Suite("Insights presentation")
struct InsightsPresentationTests {
    @Test("Emoji rankings change with direction and omit zero-count entries")
    func directionalEmojiRankings() {
        let emojis = [
            EmojiStatistics(emoji: "❤️", sent: 7, received: 1),
            EmojiStatistics(emoji: "🎉", sent: 0, received: 10),
            EmojiStatistics(emoji: "👍", sent: 4, received: 0)
        ]
        #expect(EmojiDirection.all.ranked(emojis).map(\.emoji) == ["🎉", "❤️", "👍"])
        #expect(EmojiDirection.sent.ranked(emojis).map(\.emoji) == ["❤️", "👍"])
        #expect(EmojiDirection.received.ranked(emojis).map(\.emoji) == ["🎉", "❤️"])
        #expect(EmojiDirection.sent.ranked(emojis).reduce(0) { $0 + EmojiDirection.sent.count($1) } == 11)
        #expect(EmojiDirection.received.ranked(emojis).reduce(0) { $0 + EmojiDirection.received.count($1) } == 11)
    }

    @Test("Equal emoji counts have a stable order independent of the source order")
    func stableEmojiTies() {
        let emojis = [
            EmojiStatistics(emoji: "👍🏽", sent: 2, received: 2),
            EmojiStatistics(emoji: "👨‍👩‍👧‍👦", sent: 2, received: 2),
            EmojiStatistics(emoji: "❤️", sent: 2, received: 2)
        ]
        for direction in EmojiDirection.allCases {
            #expect(direction.ranked(emojis).map(\.emoji) == direction.ranked(emojis.reversed()).map(\.emoji))
            #expect(direction.ranked(emojis).map(\.emoji) == emojis.map(\.emoji).sorted())
        }
    }

    @Test("A busiest-month highlight names the statistics month and year and discloses ties")
    func calendarAndTieInHighlight() throws {
        let date = try #require(ISO8601DateFormatter().date(from: "2026-01-01T00:30:00Z"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let highlight = StatisticsHighlight.busiestMonth(date, messages: 12, isTie: true)
        let presentation = HighlightPresentation(highlight, calendar: calendar, locale: Locale(identifier: "en_US_POSIX"), name: { $0 })
        #expect(presentation.title == "December 2025 tied for your busiest month")
        #expect(presentation.detail == "12 messages in the selected dates")
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        #expect(HighlightPresentation(highlight, calendar: calendar, locale: Locale(identifier: "en_US_POSIX"), name: { $0 }).title == "January 2026 tied for your busiest month")
    }
}
