import RecountCore
import SwiftUI

/// Every direct message with a person since the first, whatever period is selected.
struct PersonHistorySection: View {
    let history: PersonHistory
    let calendar: Calendar
    let names: DirectionNames
    /// "Maya’s median reply time"
    let theirReplyTitle: String

    var body: some View {
        ReportSection(title: "History", subtitle: "Texting since \(monthName(history.firstMessage))") {
            VStack(alignment: .leading, spacing: 20) {
                SentReceivedBars(buckets: history.months, unit: .month, calendar: calendar, names: names, label: monthName)
                    .frame(height: 170)
                    .accessibilityLabel("Messages by month, all time")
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
                Text("Year")
                Text("Conversations you started")
                Text("Your median reply time")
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
                    .help("You started \(year.startedByMe.formatted()) of \(plural(year.startedByMe + year.startedByThem, "conversation")).")
                    Text(year.myReplies.text).help("Median of \(plural(year.myReplies.samples, "reply", "replies")).")
                    Text(year.theirReplies.text).help("Median of \(plural(year.theirReplies.samples, "reply", "replies")).")
                }
                .monospacedDigit()
            }
        }
    }

    /// Names the years with messages that had too few replies to show.
    private var leftOutNote: String? {
        let shown = Set(history.years.map { calendar.component(.year, from: $0.year) })
        let active = Set(history.months.filter { $0.count > 0 }.map { calendar.component(.year, from: $0.date) })
        let leftOut = active.subtracting(shown).sorted()
        guard !leftOut.isEmpty else { return nil }
        let names = leftOut.map(String.init).formatted(.list(type: .and))
        return "\(names) \(leftOut.count == 1 ? "is" : "are") missing from the table because at least one of you replied fewer than \(YearTrend.minimumReplies) times."
    }

    private func monthName(_ date: Date) -> String {
        DateLabels.bucket(date, granularity: .month, calendar: calendar, includeYear: true)
    }
}
