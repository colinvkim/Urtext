import Foundation
import Testing
import RecountCore
@testable import RecountApp

@Suite("Chart date presentation")
struct ChartPresentationTests {
    private let locale = Locale(identifier: "en_US_POSIX")

    private func calendar(_ timezone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timezone)!
        calendar.firstWeekday = 2
        return calendar
    }

    @Test("Daily labels and year boundaries use the statistics timezone")
    func dailyDatesAcrossNewYear() throws {
        let before = try #require(ISO8601DateFormatter().date(from: "2025-12-31T23:30:00Z"))
        let after = try #require(ISO8601DateFormatter().date(from: "2026-01-01T00:30:00Z"))
        let pacific = calendar("America/Los_Angeles")
        let utc = calendar("UTC")

        #expect(!DateLabels.spansYears([before, after], calendar: pacific))
        #expect(DateLabels.spansYears([before, after], calendar: utc))
        #expect(DateLabels.day(after, calendar: pacific, includeYear: true, locale: locale) == "December 31, 2025")
        #expect(DateLabels.day(after, calendar: utc, includeYear: true, locale: locale) == "January 1, 2026")
        #expect(DateLabels.day(after, calendar: pacific, includeYear: false, locale: locale) == "December 31")
    }

    @Test("Monthly labels identify the month and year instead of an arbitrary day")
    func monthIncludesYear() throws {
        let date = try #require(ISO8601DateFormatter().date(from: "2026-01-01T00:30:00Z"))
        #expect(DateLabels.bucket(date, granularity: .month, calendar: calendar("America/Los_Angeles"), includeYear: false, locale: locale) == "December 2025")
        #expect(DateLabels.bucket(date, granularity: .month, calendar: calendar("UTC"), includeYear: false, locale: locale) == "January 2026")
    }

    @Test("Weekly selections clearly name their starting week, including the year")
    func weeklyLabel() throws {
        let date = try #require(ISO8601DateFormatter().date(from: "2025-12-29T08:00:00Z"))
        #expect(DateLabels.bucket(date, granularity: .week, calendar: calendar("America/Los_Angeles"), includeYear: false, locale: locale) == "Week of December 29, 2025")
        #expect(!DateLabels.spansYears([], calendar: calendar("UTC")))
    }

    @Test("Comparison labels include the final selected day instead of the exclusive endpoint")
    func comparisonRangeEnd() throws {
        let calendar = calendar("America/Los_Angeles")
        let start = try #require(calendar.date(from: DateComponents(year: 2024, month: 2, day: 1)))
        let end = try #require(calendar.date(from: DateComponents(year: 2024, month: 3, day: 1)))
        let range = DateRange(start: start, end: end)
        let label = DateLabels.range(range, calendar: calendar, locale: Locale(identifier: "en_US"))
        #expect(label.replacing("\u{2009}", with: " ") == "Feb 1 – 29, 2024")
    }

    @Test("Hour labels honor the locale's clock convention")
    func localizedHours() {
        #expect(DateLabels.hour(0, locale: locale).contains("12"))
        #expect(DateLabels.hour(18, locale: locale).contains("PM"))
        let british = DateLabels.hour(18, locale: Locale(identifier: "en_GB"))
        #expect(british.contains("18"))
        #expect(!british.contains("PM"))
    }

    @Test("Heatmap navigation crosses years and clamps at the available history")
    func heatmapYearNavigation() throws {
        let calendar = calendar("UTC")
        let first = try #require(calendar.date(from: DateComponents(year: 2025, month: 12, day: 29)))
        let days = (0..<14).map { DateBucket(date: calendar.date(byAdding: .day, value: $0, to: first)!) }
        let nextWeek = HeatmapNavigation.moving(from: first, byDays: 7, in: days, calendar: calendar)
        #expect(nextWeek == days[7].date)
        #expect(calendar.component(.year, from: try #require(nextWeek)) == 2026)
        #expect(HeatmapNavigation.moving(from: first, byDays: -7, in: days, calendar: calendar) == first)
        #expect(HeatmapNavigation.moving(from: days.last!.date, byDays: 7, in: days, calendar: calendar) == days.last!.date)
        #expect(HeatmapNavigation.moving(from: nil, byDays: 1, in: [], calendar: calendar) == nil)
    }

    @Test("Heatmap day navigation preserves calendar days across daylight saving changes")
    func heatmapDSTNavigation() throws {
        let calendar = calendar("America/Los_Angeles")
        let first = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7)))
        let days = (0..<4).map { DateBucket(date: calendar.date(byAdding: .day, value: $0, to: first)!) }
        #expect(days[2].date.timeIntervalSince(days[1].date) == 23 * 60 * 60)
        #expect(HeatmapNavigation.moving(from: days[1].date, byDays: 1, in: days, calendar: calendar) == days[2].date)
        #expect(HeatmapNavigation.moving(from: days[2].date, byDays: -1, in: days, calendar: calendar) == days[1].date)
    }

    @Test("The calendar lists every year it covers, latest first, and falls back to the latest")
    func heatmapYears() throws {
        let calendar = calendar("UTC")
        let first = try #require(calendar.date(from: DateComponents(year: 2024, month: 12, day: 30)))
        let days = (0..<400).map { DateBucket(date: calendar.date(byAdding: .day, value: $0, to: first)!) }
        let years = HeatmapNavigation.years(of: days, calendar: calendar)
        #expect(years == [2026, 2025, 2024])
        #expect(HeatmapNavigation.years(of: [], calendar: calendar).isEmpty)
        #expect(YearPicker.shown(nil, in: years) == 2026)
        #expect(YearPicker.shown(2025, in: years) == 2025)
        #expect(YearPicker.shown(2019, in: years) == 2026)
    }

    @Test("Calendar shades split active days into quarters and leave empty days out")
    func heatmapShades() {
        let scale = HeatmapScale(counts: [0, 0, 10, 20, 30, 40, 50, 60, 70, 5000])
        #expect([0, 10, 20, 30, 40, 50, 60, 70, 5000].map(scale.level) == [0, 1, 1, 2, 2, 3, 3, 4, 4])
        #expect(HeatmapScale(counts: [0, 7, 7, 7]).level(of: 7) == 1)
        #expect(HeatmapScale(counts: [0, 0]).level(of: 0) == 0)
    }

    @Test("Heatmap month columns use the calendar's first weekday")
    func heatmapMonthColumns() throws {
        var calendar = calendar("UTC")
        let first = try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 1)))
        let days = (0..<33).map { DateBucket(date: calendar.date(byAdding: .day, value: $0, to: first)!) }
        #expect(HeatmapNavigation.monthMarkers(days: days, calendar: calendar).map(\.column) == [0, 4])
        calendar.firstWeekday = 1
        #expect(HeatmapNavigation.monthMarkers(days: days, calendar: calendar).map(\.column) == [0, 5])
        let partialMonth = Array(days.suffix(3))
        let markers = HeatmapNavigation.monthMarkers(days: partialMonth, calendar: calendar)
        #expect(markers.count == 1)
        #expect(calendar.component(.month, from: try #require(markers.first).date) == 2)
    }
}
