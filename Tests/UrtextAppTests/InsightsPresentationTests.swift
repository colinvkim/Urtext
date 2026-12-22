import Foundation
import Testing
@testable import UrtextCore
@testable import UrtextApp

@Suite("Insights presentation")
struct InsightsPresentationTests {
    private let locale = Locale(identifier: "en_US_POSIX")

    @Test("A busiest-month highlight names the statistics month and year and discloses ties")
    func calendarAndTieInHighlight() throws {
        let date = try #require(ISO8601DateFormatter().date(from: "2026-01-01T00:30:00Z"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let highlight = StatisticsHighlight.busiestMonth(date, messages: 12, isTie: true)
        #expect(String(localized: highlight.sentence(calendar: calendar, locale: locale, name: { $0 }))
                == "December 2025 tied for your busiest month, with 12 messages.")
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        #expect(String(localized: highlight.sentence(calendar: calendar, locale: locale, name: { $0 }))
                == "January 2026 tied for your busiest month, with 12 messages.")
    }

    @Test("A person highlight uses the name on screen and a singular count")
    func personHighlightUsesName() {
        let highlight = StatisticsHighlight.topPerson(personID: "a", messages: 1)
        let sentence = highlight.sentence(calendar: Calendar(identifier: .gregorian), locale: locale) { id in
            id == "a" ? "Alex" : "Someone else"
        }
        #expect(String(localized: sentence) == "Your busiest direct chat was with Alex (1 message).")
    }

    @Test("Streak and fastest reply highlights keep their conversational wording")
    func conversationalHighlights() throws {
        let start = try #require(ISO8601DateFormatter().date(from: "2026-06-03T12:00:00Z"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let streak = StatisticsHighlight.longestStreak(personID: "a", streak: DayStreak(start: start, days: 14))
        #expect(String(localized: streak.sentence(calendar: calendar, locale: locale, name: { _ in "Alex" }))
                == "You and Alex talked 14 days in a row, starting June 3.")
        let replies = ReplyTime(median: 250, samples: 20)
        let fastest = StatisticsHighlight.quickestReplier(personID: "a", replies: replies)
        #expect(String(localized: fastest.sentence(calendar: calendar, locale: locale, name: { _ in "Alex" }))
                == "Alex replies fastest, usually within 4 min.")
    }

    @Test("The change names the dates it compares with")
    func changeNamesDates() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        func date(_ year: Int, _ month: Int) -> Date { calendar.date(from: DateComponents(year: year, month: month))! }
        let january = DateRange(start: date(2025, 1), end: date(2025, 2))
        var report = StatisticsEngine(dataset: MessageDataset(messages: [], people: [], conversations: []), calendar: calendar)
            .report(in: DateRange(start: date(2025, 2), end: date(2025, 3)))
        func change(from previous: Int, to total: Int) -> String? {
            report.total = total
            report.comparison = .available(previousTotal: previous, previousRange: january)
            return report.change(calendar: calendar, locale: Locale(identifier: "en_US"))?.text.replacing("\u{2009}", with: " ")
        }
        #expect(change(from: 100, to: 106) == "Up 6% from Jan 1 – 31, 2025")
        #expect(change(from: 100, to: 50) == "Down 50% from Jan 1 – 31, 2025")
        #expect(change(from: 100, to: 100) == "Same as Jan 1 – 31, 2025")
        #expect(change(from: 0, to: 5) == "None in Jan 1 – 31, 2025")
        report.comparison = .noPreviousPeriod
        #expect(report.change(calendar: calendar) == nil)
    }

    @Test("Counts name the two sides on a conversation page, and say sent and received elsewhere")
    func directionCounts() {
        #expect(DirectionNames().counts(sent: 61, received: 102) == "61 sent, 102 received")
        #expect(DirectionNames(sent: "You", received: "Maya").counts(sent: 61, received: 102) == "You 61, Maya 102")
    }
}
