import UrtextCore
import SwiftUI

struct PersonHistorySection: View {
    let history: PersonHistory
    let calendar: Calendar
    let names: DirectionNames
    let theirReplyTitle: LocalizedStringResource

    var body: some View {
        ReportSection(title: .history, subtitle: .textingSince(month: monthName(history.firstMessage))) {
            VStack(alignment: .leading, spacing: 20) {
                SentReceivedBars(buckets: history.months, unit: .month, calendar: calendar, names: names, label: monthName)
                    .frame(height: 170)
                    .accessibilityLabel(.messagesByMonthAllTime)
                if !history.years.isEmpty { years }
                if let note = leftOutNote {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var years: some View {
        Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 10) {
            GridRow {
                Text(.yearLabel)
                Text(.conversationsYouStarted)
                Text(.yourReplyTime)
                Text(theirReplyTitle)
            }
            .font(.subheadline).foregroundStyle(.secondary)
            ForEach(history.years) { year in
                GridRow {
                    Text(String(calendar.component(.year, from: year.year)))
                    HStack(spacing: 10) {
                        Text(year.startShare.wholePercent)
                            .frame(minWidth: 38, alignment: .trailing)
                        Meter(fraction: year.startShare).frame(width: 72)
                    }
                    .help(.startedConversations(started: year.startedByMe, total: year.startedByMe + year.startedByThem))
                    Text(year.myReplies.text).help(.medianOfReplies(count: year.myReplies.samples))
                    Text(year.theirReplies.text).help(.medianOfReplies(count: year.theirReplies.samples))
                }
                .monospacedDigit()
            }
        }
    }

    private var leftOutNote: LocalizedStringResource? {
        let shown = Set(history.years.map { calendar.component(.year, from: $0.year) })
        let active = Set(history.months.filter { $0.count > 0 }.map { calendar.component(.year, from: $0.date) })
        let leftOut = active.subtracting(shown).sorted()
        guard !leftOut.isEmpty else { return nil }
        let years = leftOut.map(String.init).formatted(.list(type: .and))
        return leftOut.count == 1 ? .yearMissing(years: years, minimum: YearTrend.minimumReplies)
            : .yearsMissing(years: years, minimum: YearTrend.minimumReplies)
    }

    private func monthName(_ date: Date) -> String {
        DateLabels.bucket(date, granularity: .month, calendar: calendar, includeYear: true)
    }
}
