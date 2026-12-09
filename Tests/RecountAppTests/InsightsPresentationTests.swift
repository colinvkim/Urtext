import Foundation
import Testing
import RecountCore
@testable import RecountApp

@Suite("Insights presentation")
struct InsightsPresentationTests {
    private let locale = Locale(identifier: "en_US_POSIX")

    @Test("A busiest-month highlight names the statistics month and year and discloses ties")
    func calendarAndTieInHighlight() throws {
        let date = try #require(ISO8601DateFormatter().date(from: "2026-01-01T00:30:00Z"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let highlight = StatisticsHighlight.busiestMonth(date, messages: 12, isTie: true)
        #expect(highlight.sentence(calendar: calendar, locale: locale, name: { $0 })
                == "December 2025 tied for your busiest month, with 12 messages.")
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        #expect(highlight.sentence(calendar: calendar, locale: locale, name: { $0 })
                == "January 2026 tied for your busiest month, with 12 messages.")
    }

    @Test("A person highlight uses the name on screen and a singular count")
    func personHighlightUsesName() {
        let highlight = StatisticsHighlight.topPerson(personID: "a", messages: 1)
        let sentence = highlight.sentence(calendar: Calendar(identifier: .gregorian), locale: locale) { id in
            id == "a" ? "Alex" : "Someone else"
        }
        #expect(sentence == "You texted Alex most, 1 message in all.")
    }
}
