import AppKit
import Charts
import UrtextCore
import SwiftUI

struct ReportSection<Content: View, Accessory: View>: View {
    let title: LocalizedStringResource
    var subtitle: LocalizedStringResource? = nil
    var titleHelp: LocalizedStringResource? = nil
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                        if let titleHelp {
                            Image(systemName: "info.circle")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .accessibilityLabel(titleHelp)
                                .help(titleHelp)
                        }
                    }
                    if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                accessory
            }
            content
        }
        .padding(18)
        // Takes any height `Columns` offers, so cards side by side end together.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.fill.quaternary, in: .rect(cornerRadius: 18, style: .continuous))
    }
}

extension ReportSection where Accessory == EmptyView {
    init(title: LocalizedStringResource, subtitle: LocalizedStringResource? = nil, titleHelp: LocalizedStringResource? = nil,
         @ViewBuilder content: () -> Content) {
        self.init(title: title, subtitle: subtitle, titleHelp: titleHelp, accessory: { EmptyView() }, content: content)
    }
}

struct PageSection<Content: View>: View {
    let title: LocalizedStringResource
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            content
        }
        .padding(.top, 16)
    }
}

struct AllTimeSection<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        PageSection(title: .allTime) { content }
    }
}

extension VerticalAlignment {
    private enum StatValue: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[.top] }
    }

    /// Keeps the values of neighboring `StatView`s on one line when only some of their titles wrap.
    static let statValue = VerticalAlignment(StatValue.self)
}

struct StatView: View {
    let title: LocalizedStringResource
    let value: String
    var detail: LocalizedStringResource? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text(value).font(.title2.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                .alignmentGuide(.statValue) { $0[.firstTextBaseline] }
            if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct Summary: View {
    let report: StatisticsReport
    let calendar: Calendar
    var names = DirectionNames()
    let stats: [StatView]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom, spacing: 32) {
                    total
                    Spacer(minLength: 0)
                    split.frame(minWidth: 260, maxWidth: 320)
                }
                VStack(alignment: .leading, spacing: 16) {
                    total
                    split
                }
            }
            Divider()
            HStack(alignment: .statValue, spacing: 24) {
                ForEach(stats.indices, id: \.self) { stats[$0] }
            }
        }
        .padding(.bottom, 8)
    }

    private var total: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(report.total.formatted())
                    .font(.system(size: 60, weight: .regular, design: .serif))
                    .monospacedDigit()
                Text(.messagesTotalUnit(count: report.total)).font(.title2).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .fixedSize()
            if let change = report.change(calendar: calendar) {
                Label(change.text, systemImage: change.symbol).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var split: some View {
        DirectionSplit(leading: report.sent, trailing: report.received, leadingTitle: names.sent, trailingTitle: names.received)
    }
}

struct DirectionSplit: View {
    let leading: Int
    let trailing: Int
    let leadingTitle: String
    let trailingTitle: String
    var showsShares = false

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: "\(leadingTitle) \(value(leading))")
                Spacer()
                Text(verbatim: "\(trailingTitle) \(value(trailing))").foregroundStyle(.secondary)
            }
            .font(.callout.weight(.medium))
            .monospacedDigit()
            .lineLimit(1)
            SplitBar(leading: leading, trailing: trailing, height: 10)
        }
        .accessibilityElement(children: .combine)
    }

    private func value(_ count: Int) -> String {
        guard showsShares else { return count.formatted() }
        return (Double(count) / Double(max(leading + trailing, 1))).wholePercent
    }
}

struct Avatar: View {
    let name: String
    var size: CGFloat = 32
    var isGroup = false
    var photo: Data? = nil

    private var initials: String {
        guard let first = name.first, first.isLetter else { return "" }
        return name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }

    var body: some View {
        ZStack {
            if let photo, let image = NSImage(data: photo) {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Circle().fill(.gray.gradient)
                Group {
                    if isGroup || initials.isEmpty {
                        Image(systemName: isGroup ? "person.2.fill" : "person.fill").font(.system(size: size * 0.42))
                    } else {
                        Text(initials).font(.system(size: size * 0.4, weight: .medium, design: .rounded))
                    }
                }
                .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }
}

struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }

    private struct Row: View {
        let configuration: Configuration
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .background {
                    if isHovering || configuration.isPressed {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(configuration.isPressed ? AnyShapeStyle(.fill.secondary) : AnyShapeStyle(.fill.tertiary))
                            .padding(.horizontal, -8)
                    }
                }
                .onHover { isHovering = $0 }
        }
    }
}

extension ButtonStyle where Self == RowButtonStyle {
    static var row: RowButtonStyle { RowButtonStyle() }
}

struct PersonButton<Content: View>: View {
    let store: AppStore
    let personID: String
    var avatarSize: CGFloat = 32
    var spacing: CGFloat = 12
    var verticalPadding: CGFloat = 0
    @ViewBuilder let content: (String) -> Content

    var body: some View {
        let name = store.personName(personID)
        Button { store.open(.person(personID)) } label: {
            HStack(spacing: spacing) {
                Avatar(name: name, size: avatarSize, photo: store.contactPhoto(for: personID))
                content(name)
            }
            .padding(.vertical, verticalPadding)
            .contentShape(.rect)
        }
        .buttonStyle(.row)
    }
}

struct PeopleCounts: View {
    let store: AppStore
    let title: LocalizedStringResource
    let counts: [PersonCount]
    /// A count with its noun, for VoiceOver.
    let spokenCount: (Int) -> LocalizedStringResource

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            if counts.isEmpty {
                Text(.noOneYet).foregroundStyle(.tertiary).padding(.vertical, 3)
            }
            ForEach(counts.prefix(5)) { count in
                PersonButton(store: store, personID: count.personID, avatarSize: 26, spacing: 10, verticalPadding: 3) { name in
                    Text(name).lineLimit(1)
                    Spacer()
                    Text(count.count.formatted()).monospacedDigit().foregroundStyle(.secondary)
                }
                .accessibilityLabel(store.personName(count.personID))
                .accessibilityValue(spokenCount(count.count))
            }
        }
        .frame(minWidth: 240, maxWidth: .infinity, alignment: .leading)
    }
}

struct ParticipantMeters: View {
    let store: AppStore
    let participants: [ParticipantStatistics]

    var body: some View {
        let most = Double(max(participants.map(\.count).max() ?? 0, 1))
        ForEach(participants) { participant in
            VStack(spacing: 5) {
                HStack {
                    Text(store.participantName(participant)).lineLimit(1)
                    Spacer()
                    Text(participant.count.formatted()).monospacedDigit().foregroundStyle(.secondary)
                }
                Meter(fraction: Double(participant.count) / most, isEmphasized: participant.isMe)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

struct SplitBar: View {
    let leading: Int
    let trailing: Int
    var height: CGFloat = 8
    /// The total the full width stands for, so bars in a list compare. Nil fills the width.
    var scale: Int? = nil

    var body: some View {
        let total = leading + trailing
        let gap: CGFloat = leading > 0 && trailing > 0 ? 2 : 0
        GeometryReader { geometry in
            // The smallest totals still show a dot for each side.
            let filled = total == 0 ? 0 : geometry.size.width * CGFloat(total) / CGFloat(max(scale ?? total, total))
            let width = max(filled - gap, total == 0 ? 0 : height)
            HStack(spacing: gap) {
                if leading > 0 { Capsule().fill(.tint).frame(width: width * CGFloat(leading) / CGFloat(total)) }
                if trailing > 0 { Capsule().fill(.tint.opacity(0.35)).frame(width: width * CGFloat(trailing) / CGFloat(total)) }
            }
        }
        .frame(height: height)
        .background(.fill.tertiary, in: .capsule)
        .accessibilityHidden(true)
    }
}

struct Meter: View {
    let fraction: Double
    var isEmphasized = true
    private let height: CGFloat = 6

    var body: some View {
        GeometryReader { geometry in
            Capsule()
                .fill(isEmphasized ? AnyShapeStyle(.tint) : AnyShapeStyle(.tint.opacity(0.45)))
                // The smallest counts still show a dot.
                .frame(width: fraction > 0 ? max(geometry.size.width * min(fraction, 1), height) : 0)
        }
        .frame(height: height)
        .background(.fill.tertiary, in: .capsule)
        .accessibilityHidden(true)
    }
}

/// Picks one of several years. Nil, or a year that isn't listed, means the first.
struct YearPicker: View {
    let years: [Int]
    @Binding var year: Int?

    nonisolated static func shown(_ year: Int?, in years: [Int]) -> Int? {
        year.flatMap { years.contains($0) ? $0 : nil } ?? years.first
    }

    var body: some View {
        Picker(.yearLabel, selection: Binding { Self.shown(year, in: years) ?? 0 } set: { year = $0 }) {
            ForEach(years, id: \.self) { Text(verbatim: String($0)).tag($0) }
        }
        .labelsHidden().fixedSize()
    }
}

struct ActivityChart: View {
    let report: StatisticsReport
    let calendar: Calendar
    var names = DirectionNames()
    @State private var showsCalendar = false
    @State private var calendarYear: Int?

    private var unit: Calendar.Component {
        switch report.activityGranularity { case .day: .day; case .week: .weekOfYear; case .month: .month }
    }

    private var title: LocalizedStringResource {
        if showsCalendar { return .messagesByDay }
        switch report.activityGranularity {
        case .day: return .messagesByDay
        case .week: return .messagesByWeek
        case .month: return .messagesByMonth
        }
    }

    var body: some View {
        let years = HeatmapNavigation.years(of: report.dailyActivity, calendar: calendar)
        ReportSection(title: title) {
            HStack(spacing: 12) {
                if showsCalendar && years.count > 1 { YearPicker(years: years, year: $calendarYear) }
                Picker(.chartStyle, selection: $showsCalendar) {
                    Image(systemName: "chart.bar.fill").help(.chartStyleBars).tag(false)
                    Image(systemName: "calendar").help(.chartStyleCalendar).tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
        } content: {
            if showsCalendar {
                CalendarHeatmap(days: report.dailyActivity, calendar: calendar,
                                shownYear: YearPicker.shown(calendarYear, in: years), year: $calendarYear)
            } else {
                SentReceivedBars(buckets: report.activity, unit: unit, calendar: calendar,
                                 names: names, labelsEveryMonth: labelsEveryMonth, label: bucketLabel)
                    .frame(height: 200)
                    .accessibilityLabel(title)
                    .accessibilityValue(names.counts(sent: report.sent, received: report.received))
            }
        }
    }

    /// Weekly bars over a year or less have room for every month's name.
    private var labelsEveryMonth: Bool {
        guard report.activityGranularity == .week, let first = report.activity.first?.date,
              let last = report.activity.last?.date else { return false }
        return last.timeIntervalSince(first) < 400 * 86_400
    }

    private func bucketLabel(_ date: Date) -> String {
        let dates = [report.dailyActivity.first?.date, report.dailyActivity.last?.date].compactMap { $0 }
        return DateLabels.bucket(date, granularity: report.activityGranularity, calendar: calendar,
                                 includeYear: DateLabels.spansYears(dates, calendar: calendar))
    }
}

struct SentReceivedBars: View {
    let buckets: [DateBucket]
    let unit: Calendar.Component
    let calendar: Calendar
    var names = DirectionNames()
    var labelsEveryMonth = false
    let label: (Date) -> String
    @State private var selectedDate: Date?

    var body: some View {
        let selected = selectedDate.flatMap { date in
            buckets.first { calendar.isDate($0.date, equalTo: date, toGranularity: unit) }
        }
        Chart {
            ForEach(buckets) { bucket in
                BarMark(x: .value(.axisDate, bucket.date, unit: unit), y: .value(.axisMessages, bucket.sent))
                    .foregroundStyle(by: .value(.axisDirection, names.sent))
                BarMark(x: .value(.axisDate, bucket.date, unit: unit), y: .value(.axisMessages, bucket.received))
                    .foregroundStyle(by: .value(.axisDirection, names.received))
            }
            if let selected {
                RuleMark(x: .value(.axisDate, selected.date, unit: unit))
                    .foregroundStyle(.secondary.opacity(0.3))
                    .annotation(position: .top, overflowResolution: .init(x: .fit, y: .disabled)) {
                        ChartCallout(title: label(selected.date),
                                     lines: [String(localized: .messageCount(count: selected.count)),
                                             names.counts(sent: selected.sent, received: selected.received)])
                    }
            }
        }
        .chartForegroundStyleScale([names.sent: Color.accentColor, names.received: Color.accentColor.opacity(0.35)])
        .chartLegend(position: .bottom, alignment: .leading)
        .chartXAxis {
            AxisMarks(values: labelsEveryMonth ? .stride(by: .month) : .automatic) { value in
                AxisGridLine()
                AxisTick()
                if labelsEveryMonth {
                    // At its full width, so the last month isn't cut short at the edge of the plot.
                    AxisValueLabel {
                        if let date = value.as(Date.self) { Text(DateLabels.month(date, calendar: calendar)).fixedSize() }
                    }
                } else {
                    AxisValueLabel()
                }
            }
        }
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisGridLine(); AxisValueLabel() } }
        .chartXSelection(value: $selectedDate)
        .environment(\.calendar, calendar)
        .environment(\.timeZone, calendar.timeZone)
    }
}

struct ChartCallout: View {
    let title: String
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.callout.weight(.semibold))
            ForEach(lines, id: \.self) { Text($0).font(.callout).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(.regularMaterial, in: .rect(cornerRadius: 10, style: .continuous))
        .fixedSize()
    }
}

struct Punchcard: View {
    let cells: [PunchcardCell]
    let calendar: Calendar
    @State private var hoveredHour: Double?
    @State private var hoveredRow: Double?

    /// Rows count down from the top so the calendar's first weekday comes first.
    private func row(_ weekday: Int) -> Int { 6 - (weekday - calendar.firstWeekday + 7) % 7 }
    private func weekday(row: Int) -> Int { (6 - row + calendar.firstWeekday - 1) % 7 + 1 }

    var body: some View {
        let maximum = max(cells.map(\.count).max() ?? 0, 1)
        let hovered = hoveredHour.flatMap { hour in
            hoveredRow.flatMap { row in
                cells.first { $0.hour == Int(hour) && self.row($0.weekday) == Int(row) }
            }
        }
        Chart {
            ForEach(cells) { cell in
                square(cell)
                    .foregroundStyle(cell.count == 0 ? Color.secondary.opacity(0.08)
                                     : Color.accentColor.opacity(0.2 + 0.8 * Double(cell.count) / Double(maximum)))
                    .clipShape(.rect(cornerRadius: 4, style: .continuous))
            }
            if let hovered {
                square(hovered)
                    .foregroundStyle(.clear)
                    .accessibilityHidden(true)
                    // The top rows have no room above them, so their callout goes below.
                    .annotation(position: row(hovered.weekday) >= 5 ? .bottom : .top, spacing: 4,
                                overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        ChartCallout(title: String(localized: .weekdayAndHour(weekday: calendar.standaloneWeekdaySymbols[hovered.weekday - 1],
                                                                                hour: DateLabels.hour(hovered.hour))),
                                     lines: [String(localized: .messageCount(count: hovered.count))])
                    }
            }
        }
        .chartXScale(domain: 0...24)
        .chartYScale(domain: 0...7)
        .chartXAxis {
            AxisMarks(values: [0, 6, 12, 18]) { value in
                AxisValueLabel { if let hour = value.as(Int.self) { Text(DateLabels.hour(hour)) } }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: (0..<7).map { Double($0) + 0.5 }) { value in
                AxisValueLabel {
                    if let position = value.as(Double.self) {
                        Text(calendar.shortStandaloneWeekdaySymbols[weekday(row: Int(position)) - 1])
                    }
                }
            }
        }
        .chartXSelection(value: $hoveredHour)
        .chartYSelection(value: $hoveredRow)
        .frame(height: 210)
        .accessibilityLabel(.messagesByWeekdayAndHour)
    }

    private func square(_ cell: PunchcardCell) -> RectangleMark {
        let row = Double(row(cell.weekday))
        return RectangleMark(xStart: .value(.axisHour, Double(cell.hour) + 0.06), xEnd: .value(.axisHour, Double(cell.hour) + 0.94),
                             yStart: .value(.axisWeekday, row + 0.08), yEnd: .value(.axisWeekday, row + 0.92))
    }
}

struct CalendarHeatmap: View {
    let days: [DateBucket]
    let calendar: Calendar
    let shownYear: Int?
    @Binding var year: Int?
    @State private var selectedDate: Date?
    private let cell: CGFloat = 13
    private let gap: CGFloat = 3

    private var yearDays: [DateBucket] { days.filter { calendar.component(.year, from: $0.date) == shownYear } }
    private var selected: DateBucket? { days.first { $0.date == selectedDate } }

    var body: some View {
        let scale = HeatmapScale(counts: days.map(\.count))
        let shown = yearDays
        let offset = shown.first.map { HeatmapNavigation.leadingDays($0.date, calendar: calendar) } ?? 0
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 4) {
                    ZStack(alignment: .topLeading) {
                        ForEach(HeatmapNavigation.monthMarkers(days: shown, calendar: calendar)) { marker in
                            Text(DateLabels.month(marker.date, calendar: calendar))
                                .offset(x: CGFloat(marker.column) * (cell + gap))
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(height: 14, alignment: .topLeading)
                    LazyHGrid(rows: Array(repeating: GridItem(.fixed(cell), spacing: gap), count: 7), spacing: gap) {
                        ForEach(0..<offset, id: \.self) { _ in Color.clear.frame(width: cell, height: cell) }
                        ForEach(shown) { day in
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(HeatmapScale.style(level: scale.level(of: day.count)))
                                .frame(width: cell, height: cell)
                                .overlay {
                                    if day.date == selectedDate {
                                        RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(.primary, lineWidth: 1.5)
                                    }
                                }
                                .onHover { if $0 { selectedDate = day.date } }
                        }
                    }
                    // Cleared here rather than by each square, so crossing the gaps between them doesn't flicker.
                    .onHover { if !$0 { selectedDate = nil } }
                }
                .padding(2)
            }
            // Too narrow for the year, it starts at the latest days.
            .defaultScrollAnchor(.trailing, for: .initialOffset)
            .id(shownYear)
            HStack {
                Text(summary).font(.callout).foregroundStyle(.secondary)
                Spacer()
                legend
            }
        }
        .onChange(of: shownYear) { _, year in
            if let date = selectedDate, calendar.component(.year, from: date) != year { selectedDate = nil }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(.messagesByDay)
        .accessibilityValue(summary)
        .accessibilityAdjustableAction { direction in
            move(byDays: direction == .increment ? 1 : -1)
        }
    }

    private var legend: some View {
        HStack(spacing: gap) {
            Text(.lessShade).padding(.trailing, 3)
            ForEach(0...HeatmapScale.levels, id: \.self) { level in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(HeatmapScale.style(level: level))
                    .frame(width: cell, height: cell)
            }
            Text(.moreShade).padding(.leading, 3)
        }
        .font(.caption).foregroundStyle(.secondary)
        .fixedSize()
        .help(.shadesHelp)
    }

    private var summary: LocalizedStringResource {
        guard let selected else { return .hoverOverDay }
        let date = DateLabels.day(selected.date, calendar: calendar, includeYear: true)
        return .dayAndMessageCounts(date: date, messages: selected.count, sent: selected.sent)
    }

    private func move(byDays offset: Int) {
        guard let date = HeatmapNavigation.moving(from: selectedDate ?? yearDays.last?.date, byDays: offset,
                                                  in: days, calendar: calendar) else { return }
        selectedDate = date
        year = calendar.component(.year, from: date)
    }
}

/// Shades active days by rank, a quarter of them to each level, so one very busy day doesn't flatten the rest.
struct HeatmapScale {
    static let levels = 4
    /// The highest count in each level but the last.
    private let limits: [Int]

    init(counts: [Int]) {
        let active = counts.filter { $0 > 0 }.sorted()
        limits = active.isEmpty ? [] : (1..<Self.levels).map { active[(active.count - 1) * $0 / Self.levels] }
    }

    /// 0 for a day without messages, then 1 through `levels`. Equal counts always share a level.
    func level(of count: Int) -> Int {
        count == 0 ? 0 : 1 + limits.count { count > $0 }
    }

    static func style(level: Int) -> AnyShapeStyle {
        level == 0 ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(Color.accentColor.opacity([0.25, 0.5, 0.75, 1][level - 1]))
    }
}

enum HeatmapNavigation {
    struct MonthMarker: Identifiable, Equatable {
        let date: Date
        let column: Int
        var id: Date { date }
    }

    static func years(of days: [DateBucket], calendar: Calendar) -> [Int] {
        guard let first = days.first?.date, let last = days.last?.date else { return [] }
        return (calendar.component(.year, from: first)...calendar.component(.year, from: last)).reversed()
    }

    static func leadingDays(_ date: Date, calendar: Calendar) -> Int {
        (calendar.component(.weekday, from: date) - calendar.firstWeekday + 7) % 7
    }

    static func monthMarkers(days: [DateBucket], calendar: Calendar) -> [MonthMarker] {
        guard let first = days.first else { return [] }
        let offset = leadingDays(first.date, calendar: calendar)
        var markers: [MonthMarker] = []
        for (index, day) in days.enumerated() {
            if index == 0 || !calendar.isDate(day.date, equalTo: days[index - 1].date, toGranularity: .month) {
                markers.append(MonthMarker(date: day.date, column: (offset + index) / 7))
            }
        }
        // A very short first partial month would overlap the next month's label.
        if markers.count > 1, markers[1].column - markers[0].column < 3 { markers.removeFirst() }
        return markers
    }

    static func moving(from date: Date?, byDays offset: Int, in days: [DateBucket], calendar: Calendar) -> Date? {
        guard let first = days.first?.date, let last = days.last?.date else { return nil }
        let current = date ?? last
        let target = calendar.startOfDay(for: calendar.date(byAdding: .day, value: offset, to: current) ?? current)
        let clamped = max(first, min(last, target))
        return days.first(where: { $0.date >= clamped })?.date ?? last
    }
}

enum DateLabels {
    static func spansYears(_ dates: [Date], calendar: Calendar) -> Bool {
        guard let first = dates.first else { return false }
        let year = calendar.component(.year, from: first)
        return dates.contains { calendar.component(.year, from: $0) != year }
    }

    static func day(_ date: Date, calendar: Calendar, includeYear: Bool, locale: Locale = .autoupdatingCurrent) -> String {
        let monthAndDay = style(calendar, locale).month(.wide).day()
        return date.formatted(includeYear ? monthAndDay.year() : monthAndDay)
    }

    static func bucket(_ date: Date, granularity: ActivityGranularity, calendar: Calendar, includeYear: Bool,
                       locale: Locale = .autoupdatingCurrent) -> String {
        switch granularity {
        case .day: day(date, calendar: calendar, includeYear: includeYear, locale: locale)
        case .week: String(localized: .weekOf(day: day(date, calendar: calendar, includeYear: true, locale: locale)))
        case .month: date.formatted(style(calendar, locale).month(.wide).year())
        }
    }

    /// "Jan 1 – Dec 19, 2025", naming the last day the range includes.
    static func range(_ range: DateRange, calendar: Calendar, locale: Locale = .autoupdatingCurrent) -> String {
        let formatter = DateIntervalFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: range.start, to: max(range.start, range.end.addingTimeInterval(-1)))
    }

    /// "5 minutes ago" or "yesterday", for use inside a sentence.
    static func relative(_ date: Date, calendar: Calendar, locale: Locale = .autoupdatingCurrent) -> String {
        date.formatted(Date.RelativeFormatStyle(presentation: .named, locale: locale, calendar: calendar,
                                                capitalizationContext: .middleOfSentence))
    }

    /// "7 PM" or "19 Uhr" where the locale names the hour, "19:00" where it would be a bare number.
    static func hour(_ hour: Int, locale: Locale = .autoupdatingCurrent) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: 2001, month: 1, day: 1, hour: hour))!
        let hourOnly = style(calendar, locale).hour()
        let short = date.formatted(hourOnly)
        return short.contains(where: \.isLetter) ? short : date.formatted(hourOnly.minute())
    }

    static func month(_ date: Date, calendar: Calendar, locale: Locale = .autoupdatingCurrent) -> String {
        date.formatted(style(calendar, locale).month(.abbreviated))
    }

    private static func style(_ calendar: Calendar, _ locale: Locale) -> Date.FormatStyle {
        Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    }
}
