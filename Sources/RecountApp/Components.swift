import AppKit
import SwiftUI
import Charts
import RecountCore

enum RecountStyle {
    static let forest = adaptive(light: 0x17664E, dark: 0x79C6A3)
    static let forestFill = Color(red: 0.09, green: 0.36, blue: 0.27)
    static let sent = adaptive(light: 0x17664E, dark: 0x529B7C, highContrast: (0x0B4833, 0x579E80))
    static let received = adaptive(light: 0xA1C7AF, dark: 0xC7DFC8, highContrast: (0x70927C, 0xE0F3DC))
    static let background = adaptive(light: 0xF5F4EF, dark: 0x1B1E1B)
    static let secondaryBackground = adaptive(light: 0xFFFEFA, dark: 0x252A25)
    static let border = Color(nsColor: .separatorColor)

    private static func adaptive(light: Int, dark: Int, highContrast: (light: Int, dark: Int)? = nil) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = switch appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
            case .darkAqua: dark
            case .accessibilityHighContrastAqua: highContrast?.light ?? light
            case .accessibilityHighContrastDarkAqua: highContrast?.dark ?? dark
            default: light
            }
            return NSColor(srgbRed: CGFloat((rgb >> 16) & 0xff) / 255,
                           green: CGFloat((rgb >> 8) & 0xff) / 255,
                           blue: CGFloat(rgb & 0xff) / 255, alpha: 1)
        })
    }
}

struct Panel<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14)
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background(RecountStyle.secondaryBackground, in: shape)
            .overlay { shape.strokeBorder(RecountStyle.border, lineWidth: 0.75) }
            .accessibilityElement(children: .contain)
    }
}

struct ReportPair<Leading: View, Trailing: View>: View {
    var minimumWidth: CGFloat = 720
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    @State private var sideBySide = false

    var body: some View {
        let layout = sideBySide
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
        layout {
            leading.frame(maxWidth: .infinity)
            trailing.frame(maxWidth: .infinity)
        }
        .onGeometryChange(for: Bool.self) { [minimumWidth] geometry in
            geometry.size.width >= minimumWidth
        } action: { sideBySide = $0 }
    }
}

struct SectionHeading: View {
    let title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            if let subtitle { Text(subtitle).font(.callout).foregroundStyle(.secondary) }
        }
    }
}

struct Avatar: View {
    let name: String
    var index = 0
    var size: CGFloat = 36
    var isGroup = false
    var photoData: Data? = nil
    @State private var photo: NSImage?
    private var color: Color {
        let palette: [Color] = [RecountStyle.forest, .purple, .orange, .teal, .pink, .indigo, .brown]
        let hash = name.utf8.reduce(0) { ($0 + Int($1)) % palette.count }
        return palette[hash]
    }
    private var initials: String {
        if name.contains("@") || name.first?.isNumber == true || name.first == "+" { return "" }
        return name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }
    var body: some View {
        ZStack {
            Circle().fill(color.opacity(0.13))
            if let photo {
                Image(nsImage: photo).resizable().scaledToFill()
                    .frame(width: size, height: size).clipShape(Circle())
            }
            else if isGroup { Image(systemName: "person.3.fill").font(.system(size: size * 0.34)).foregroundStyle(color) }
            else if initials.isEmpty { Image(systemName: "person.fill").font(.system(size: size * 0.42)).foregroundStyle(color) }
            else { Text(initials).font(.system(size: max(11, size * 0.33), weight: .semibold, design: .rounded)).foregroundStyle(color) }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .onChange(of: photoData, initial: true) { _, data in
            photo = data.flatMap(NSImage.init(data:))
        }
    }
}

extension View {
    /// Native, immediate hover information that does not consume clicks or take keyboard focus.
    func statisticHover(title: String, lines: [String]) -> some View {
        modifier(StatisticHoverModifier(title: title, lines: lines))
    }
}

private struct StatisticHoverModifier: ViewModifier {
    let title: String
    let lines: [String]
    @State private var isPresented = false

    func body(content: Content) -> some View {
        content
            .background(StatisticHoverAnchor(title: title, lines: lines, isPresented: isPresented))
            .onAppear { isPresented = true }
            .onDisappear { isPresented = false }
    }
}

private struct StatisticHoverAnchor: NSViewRepresentable {
    @Environment(\.isEnabled) private var isEnabled
    let title: String
    let lines: [String]
    let isPresented: Bool

    func makeNSView(context: Context) -> StatisticHoverAnchorView {
        StatisticHoverAnchorView()
    }

    func updateNSView(_ view: StatisticHoverAnchorView, context: Context) {
        view.title = title
        view.lines = lines
        view.isHoverEnabled = isEnabled && isPresented
        if view.isHovering { StatisticHoverPanel.shared.show(title: title, lines: lines, from: view) }
    }

    static func dismantleNSView(_ view: StatisticHoverAnchorView, coordinator: ()) {
        view.isHoverEnabled = false
    }
}

@MainActor
private final class StatisticHoverAnchorView: NSView {
    var title = ""
    var lines: [String] = []
    var isHovering = false
    var isHoverEnabled = false {
        didSet {
            guard isHoverEnabled != oldValue else { return }
            if !isHoverEnabled { endHover() }
            updateTrackingAreas()
        }
    }
    private var tracking: NSTrackingArea?

    var canPresentHover: Bool {
        guard isHoverEnabled, let window, window.isKeyWindow, NSApp.isActive,
              !isHiddenOrHasHiddenAncestor, !visibleRect.isEmpty else { return false }
        var ancestor: NSView? = self
        while let view = ancestor {
            guard view.alphaValue > 0 else { return false }
            ancestor = view.superview
        }
        return true
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        tracking = nil
        guard isHoverEnabled, window != nil, !isHiddenOrHasHiddenAncestor, !visibleRect.isEmpty else {
            endHover()
            return
        }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard canPresentHover else { return }
        isHovering = true
        StatisticHoverPanel.shared.show(title: title, lines: lines, from: self)
    }

    override func mouseExited(with event: NSEvent) {
        endHover()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { endHover() }
        updateTrackingAreas()
    }

    override func layout() {
        super.layout()
        if isHovering && !canPresentHover { endHover() }
    }

    private func endHover() {
        isHovering = false
        StatisticHoverPanel.shared.hide(from: self)
    }
}

@MainActor
private final class StatisticHoverPanel {
    static let shared = StatisticHoverPanel()
    private weak var anchor: StatisticHoverAnchorView?
    private var panel: NSPanel?
    private var eventMonitor: Any?
    private var notificationObservers: [NSObjectProtocol] = []

    private init() {
        let center = NotificationCenter.default
        notificationObservers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        })
        notificationObservers.append(center.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] notification in
            let windowID = (notification.object as? NSWindow).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let self, let window = self.anchor?.window, ObjectIdentifier(window) == windowID else { return }
                self.hide()
            }
        })
    }

    func show(title: String, lines: [String], from view: StatisticHoverAnchorView) {
        guard view.canPresentHover, let window = view.window else {
            hide(from: view)
            return
        }
        let panel = panel ?? makePanel()
        self.panel = panel
        anchor = view
        let content = NSHostingView(rootView: StatisticHoverContent(title: title, lines: lines))
        let size = content.fittingSize
        panel.contentView = content
        let rect = window.convertToScreen(view.convert(view.bounds, to: nil))
        let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? rect
        let x = max(screen.minX + 8, min(rect.midX - size.width / 2, screen.maxX - size.width - 8))
        let above = rect.maxY + 8
        let y = above + size.height <= screen.maxY - 8 ? above : rect.minY - size.height - 8
        panel.setFrame(NSRect(origin: NSPoint(x: x, y: max(screen.minY + 8, y)), size: size), display: true)
        panel.orderFront(nil)
        if eventMonitor == nil {
            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown]) { [weak self] event in
                MainActor.assumeIsolated { self?.hide() }
                return event
            }
        }
    }

    func hide(from view: StatisticHoverAnchorView) {
        guard anchor === view else { return }
        hide()
    }

    private func hide() {
        anchor?.isHovering = false
        anchor = nil
        panel?.orderOut(nil)
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        eventMonitor = nil
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.transient, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        return panel
    }
}

private struct StatisticHoverContent: View {
    let title: String
    let lines: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).fontWeight(.semibold)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line).foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .frame(width: 230, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(RecountStyle.border))
        .accessibilityHidden(true)
    }
}

struct MetricStrip: View {
    let report: StatisticsReport
    var calendar: Calendar = .current
    @State private var showsComparison = false
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) {
                totalMetric
                sentMetric
                receivedMetric
                activeDaysMetric
            }
            .frame(minWidth: 700)
            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow { totalMetric; sentMetric }
                GridRow { receivedMetric; activeDaysMetric }
            }
        }
    }

    private var totalMetric: some View {
        metric("Total messages", value: report.total.formatted(), symbol: "bubble.left.and.bubble.right", featured: true) {
            if let previousTotal = report.previousTotal, let previousRange = report.previousRange {
                Button { showsComparison.toggle() } label: {
                    if let change = report.percentChange {
                        Label(change == 0 ? "No change vs. prior period" : "\(abs(change).formatted(.number.precision(.fractionLength(1))))% vs. prior period",
                              systemImage: change == 0 ? "minus" : change > 0 ? "arrow.up.right" : "arrow.down.right")
                            .accessibilityLabel(change == 0 ? "No change versus the previous period" : "\(abs(change).formatted(.number.precision(.fractionLength(1)))) percent \(change > 0 ? "increase" : "decrease") versus the previous period")
                    } else {
                        Label(report.comparisonNote ?? "Previous period", systemImage: "info.circle")
                    }
                }
                .buttonStyle(.plain)
                .help("Show comparison dates and message totals")
                .accessibilityHint("Show comparison dates and message totals")
                .popover(isPresented: $showsComparison, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Period comparison").font(.headline)
                        LabeledContent("Selected period", value: "\(report.total.formatted()) messages")
                        VStack(alignment: .leading, spacing: 4) {
                            LabeledContent("Previous period", value: "\(previousTotal.formatted()) messages")
                            Text(ActivityDateLabels.range(previousRange, calendar: calendar))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(Color(nsColor: .labelColor))
                    .padding(16)
                    .frame(width: 320)
                }
            } else if let note = report.comparisonNote {
                Text(note)
            }
        }
    }

    private var sentMetric: some View {
        metric("Sent", value: report.sent.formatted(), symbol: "arrow.up.right") {
            Text("\(percentage(report.sent, of: report.total)) of messages").foregroundStyle(.secondary)
        }
    }

    private var receivedMetric: some View {
        metric("Received", value: report.received.formatted(), symbol: "arrow.down.left") {
            Text("\(percentage(report.received, of: report.total)) of messages").foregroundStyle(.secondary)
        }
    }

    private var activeDaysMetric: some View {
        metric("Active days", value: report.activeDays.formatted(), symbol: "calendar") {
            Text("of \(report.periodDays.formatted()) days").foregroundStyle(.secondary)
        }
    }

    private func metric<Footer: View>(_ title: String, value: String, symbol: String, featured: Bool = false,
                                      @ViewBuilder footer: () -> Footer) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        return VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.callout.weight(.medium))
                .foregroundStyle(featured ? Color.white : .secondary)
            Text(value)
                .font(.system(size: 34, weight: .regular, design: .serif))
                .monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
            footer()
                .font(.caption)
                .lineLimit(2, reservesSpace: true)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 28, alignment: .topLeading)
        }
        .foregroundStyle(featured ? Color.white : .primary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15)
        .background(featured ? RecountStyle.forestFill : RecountStyle.secondaryBackground, in: shape)
        .overlay { shape.strokeBorder(RecountStyle.border, lineWidth: 0.75) }
        .accessibilityElement(children: featured ? .contain : .combine)
    }
}

/// Date labels share the same calendar and timezone as aggregation, including selection annotations.
enum ActivityDateLabels {
    static func spansYears(_ dates: [Date], calendar: Calendar) -> Bool {
        guard let first = dates.first else { return false }
        let year = calendar.component(.year, from: first)
        return dates.contains { calendar.component(.year, from: $0) != year }
    }

    static func day(_ date: Date, calendar: Calendar, includeYear: Bool, locale: Locale = .autoupdatingCurrent) -> String {
        formatted(date, template: includeYear ? "MMMMdy" : "MMMMd", calendar: calendar, locale: locale)
    }

    static func bucket(_ date: Date, granularity: ActivityGranularity, calendar: Calendar, includeYear: Bool, locale: Locale = .autoupdatingCurrent) -> String {
        switch granularity {
        case .day: return day(date, calendar: calendar, includeYear: includeYear, locale: locale)
        case .week: return "Week of \(day(date, calendar: calendar, includeYear: true, locale: locale))"
        case .month: return formatted(date, template: "MMMMy", calendar: calendar, locale: locale)
        }
    }

    static func range(_ range: DateRange, calendar: Calendar, locale: Locale = .autoupdatingCurrent) -> String {
        let last = calendar.date(byAdding: .day, value: -1, to: range.end) ?? range.start
        return "\(day(range.start, calendar: calendar, includeYear: true, locale: locale)) – \(day(max(range.start, last), calendar: calendar, includeYear: true, locale: locale))"
    }

    static func hour(_ hour: Int, locale: Locale = .autoupdatingCurrent) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: 2001, month: 1, day: 1, hour: hour))!
        return formatted(date, template: "jmm", calendar: calendar, locale: locale)
    }

    static func month(_ date: Date, calendar: Calendar, locale: Locale = .autoupdatingCurrent) -> String {
        formatted(date, template: "MMM", calendar: calendar, locale: locale)
    }

    private static func formatted(_ date: Date, template: String, calendar: Calendar, locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }
}

func percentage(_ value: Int, of total: Int) -> String {
    guard total > 0 else { return "0%" }
    return (Double(value) / Double(total)).formatted(.percent.precision(.fractionLength(0)))
}

struct ActivityPanel: View {
    let report: StatisticsReport
    let calendar: Calendar
    var monthlyOnly = false
    @State private var mode = 0
    @State private var selectedDate: Date?
    private var buckets: [DateBucket] { monthlyOnly ? report.monthlyActivity : report.activity }
    private var granularity: ActivityGranularity { monthlyOnly ? .month : report.activityGranularity }
    private var includesYear: Bool {
        ActivityDateLabels.spansYears([report.dailyActivity.first?.date, report.dailyActivity.last?.date].compactMap { $0 }, calendar: calendar)
    }
    private var unit: Calendar.Component {
        switch granularity { case .day: return .day; case .week: return .weekOfYear; case .month: return .month }
    }
    private func bucketLabel(_ date: Date) -> String {
        ActivityDateLabels.bucket(date, granularity: granularity, calendar: calendar, includeYear: includesYear)
    }
    private var selectedBucket: DateBucket? {
        guard let selectedDate else { return nil }
        return buckets.first { calendar.isDate($0.date, equalTo: selectedDate, toGranularity: unit) }
    }
    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top) {
                    SectionHeading(title: chartTitle)
                    Spacer()
                    if !monthlyOnly {
                        Picker("Activity view", selection: $mode) {
                            Text("Chart").tag(0)
                            Text("Calendar").tag(1)
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                        .accessibilityLabel("Activity chart or calendar heatmap")
                    }
                }
                if report.total == 0 {
                    ContentUnavailableView("No messages in this period", systemImage: "bubble.left", description: Text("Try a different date range."))
                        .frame(height: 205)
                } else if mode == 1 && !monthlyOnly {
                    CalendarHeatmap(days: report.dailyActivity, calendar: calendar)
                        .frame(height: 255)
                } else {
                    Chart {
                        ForEach(buckets, id: \.date) { bucket in
                            BarMark(x: .value("Date", bucket.date, unit: unit), y: .value("Messages", bucket.sent))
                                .foregroundStyle(by: .value("Direction", "Sent"))
                                .accessibilityLabel(Text("\(bucketLabel(bucket.date)), sent"))
                                .accessibilityValue(Text("\(bucket.sent.formatted()) messages"))
                            BarMark(x: .value("Date", bucket.date, unit: unit), y: .value("Messages", bucket.received))
                                .foregroundStyle(by: .value("Direction", "Received"))
                                .accessibilityLabel(Text("\(bucketLabel(bucket.date)), received"))
                                .accessibilityValue(Text("\(bucket.received.formatted()) messages"))
                        }
                        if let bucket = selectedBucket {
                            RuleMark(x: .value("Selected date", bucket.date, unit: unit))
                                .foregroundStyle(.secondary.opacity(0.4))
                                .annotation(position: .top, overflowResolution: .init(x: .fit, y: .disabled)) {
                                    VStack(spacing: 3) {
                                        Text(bucketLabel(bucket.date)).fontWeight(.medium)
                                        Text("\(bucket.count.formatted()) messages")
                                        Text("\(bucket.sent.formatted()) sent · \(bucket.received.formatted()) received").foregroundStyle(.secondary)
                                    }
                                    .font(.callout).padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                                }
                                .accessibilityHidden(true)
                        }
                    }
                    .chartForegroundStyleScale(["Sent": RecountStyle.sent, "Received": RecountStyle.received])
                    .chartLegend(position: .bottom, alignment: .leading, spacing: 18)
                    .chartXAxis { AxisMarks(values: .automatic(desiredCount: 9)) { _ in AxisValueLabel(); AxisTick() } }
                    .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3])); AxisValueLabel() } }
                    .chartXSelection(value: $selectedDate)
                    .frame(height: 205)
                    .environment(\.calendar, calendar)
                    .environment(\.timeZone, calendar.timeZone)
                    .accessibilityLabel(monthlyOnly ? "Monthly message activity" : "Message activity over time")
                    .accessibilityValue("\(report.sent.formatted()) sent and \(report.received.formatted()) received messages")
                }
            }
        }
    }
    private var chartTitle: String {
        if monthlyOnly { return "Monthly messages" }
        if mode == 1 { return "Daily messages" }
        switch report.activityGranularity { case .day: return "Daily messages"; case .week: return "Weekly messages"; case .month: return "Monthly messages" }
    }
}

enum HeatmapNavigation {
    struct MonthMarker: Identifiable, Equatable {
        let date: Date
        let column: Int
        var id: Date { date }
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
        // A very short first partial month can share a column with the next one.
        if markers.count > 1, markers[1].column - markers[0].column < 3 { markers.removeFirst() }
        return markers
    }

    static func moving(from date: Date?, byDays offset: Int, in days: [DateBucket], calendar: Calendar) -> Date? {
        guard let first = days.first?.date, let last = days.last?.date else { return nil }
        let current = date ?? last
        let target = calendar.date(byAdding: .day, value: offset, to: current) ?? current
        let clamped = max(first, min(last, target))
        return days.first(where: { $0.date >= clamped })?.date ?? last
    }
}

struct CalendarHeatmap: View {
    let days: [DateBucket]
    let calendar: Calendar
    @State private var selectedYear: Int?
    @State private var selectedDate: Date?
    @FocusState private var hasKeyboardFocus: Bool
    private let cell: CGFloat = 14
    private var years: [Int] { Array(Set(days.map { calendar.component(.year, from: $0.date) })).sorted() }
    private var visibleYear: Int { selectedYear ?? years.last ?? calendar.component(.year, from: .now) }
    private var visibleDays: [DateBucket] { days.filter { calendar.component(.year, from: $0.date) == visibleYear } }
    private var selectedDay: DateBucket? { days.first { $0.date == selectedDate } }
    private var selectionSummary: String {
        guard let day = selectedDay else { return "Select a day to see message counts." }
        return "\(ActivityDateLabels.day(day.date, calendar: calendar, includeYear: true)): \(day.count.formatted()) messages, \(day.sent.formatted()) sent and \(day.received.formatted()) received"
    }

    var body: some View {
        let largestCount = days.map(\.count).max() ?? 0
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Year", selection: Binding(get: { visibleYear }, set: { selectYear($0) })) {
                    ForEach(years, id: \.self) { Text(String($0)).tag($0) }
                }
                .fixedSize()
                .disabled(years.count < 2)
                Button("Latest") { if let year = years.last { selectYear(year) } }
                    .buttonStyle(.link)
                    .help("Jump to the latest year and most recent active day")
                Spacer()
                Text("Arrow keys explore days").foregroundStyle(.secondary)
            }
            .font(.callout)

            calendarGrid(maximum: max(largestCount, 1))

            Text(selectionSummary)
                .font(.callout)
                .lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .topLeading)
                .accessibilityHidden(true)

            HStack(spacing: 4) {
                Text("Less").padding(.trailing, 3)
                ForEach(0..<5) { level in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(level == 0 ? Color.primary.opacity(0.1) : RecountStyle.forest.opacity(Double(level) / 4))
                        .frame(width: 10, height: 10)
                }
                Text("More").padding(.leading, 3)
                Spacer()
                Text("Max \(largestCount.formatted()) / day")
            }
            .font(.callout).foregroundStyle(.secondary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Calendar intensity")
            .accessibilityValue("More intense color indicates more messages. Maximum \(largestCount.formatted()) messages in a day across the selected period.")
        }
        .onChange(of: days.map(\.date), initial: true) { _, dates in
            if selectedDate == nil || !dates.contains(selectedDate!) {
                if let year = years.last { selectYear(year) }
            }
        }
    }

    private func calendarGrid(maximum: Int) -> some View {
        let yearDays = visibleDays
        let offset = yearDays.first.map { HeatmapNavigation.leadingDays($0.date, calendar: calendar) } ?? 0
        let columns = (offset + yearDays.count + 6) / 7
        return HStack(alignment: .top, spacing: 6) {
            VStack(spacing: 3) {
                Color.clear.frame(height: 22)
                ForEach(0..<7) { row in
                    Text(row.isMultiple(of: 2) ? calendar.shortStandaloneWeekdaySymbols[(calendar.firstWeekday - 1 + row) % 7] : "")
                        .font(.callout).frame(width: 30, height: cell)
                }
            }
            .frame(width: 30)
            .accessibilityHidden(true)
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    VStack(alignment: .leading, spacing: 6) {
                        ZStack(alignment: .topLeading) {
                            ForEach(HeatmapNavigation.monthMarkers(days: yearDays, calendar: calendar)) { marker in
                                Text(ActivityDateLabels.month(marker.date, calendar: calendar))
                                    .font(.callout).foregroundStyle(.secondary)
                                    .fixedSize()
                                    .offset(x: CGFloat(marker.column) * (cell + 3))
                            }
                        }
                        .frame(width: CGFloat(columns) * (cell + 3) + 24, height: 17, alignment: .topLeading)
                        LazyHGrid(rows: Array(repeating: GridItem(.fixed(cell), spacing: 3), count: 7), spacing: 3) {
                            ForEach(0..<offset, id: \.self) { _ in Color.clear.frame(width: cell, height: cell) }
                            ForEach(yearDays) { day in
                                CalendarHeatmapDay(day: day, calendar: calendar, maximum: maximum, size: cell, isSelected: selectedDate == day.date)
                                    .id(day.date)
                                    .onTapGesture {
                                        selectedDate = day.date
                                        hasKeyboardFocus = true
                                    }
                            }
                        }
                        .padding(2)
                    }
                }
                .onChange(of: selectedDate, initial: true) { _, date in
                    if let date { proxy.scrollTo(date, anchor: .center) }
                }
            }
        }
        .frame(height: 145, alignment: .top)
        .focusable()
        .focused($hasKeyboardFocus)
        .onMoveCommand { direction in
            switch direction {
            case .left: move(byDays: -7)
            case .right: move(byDays: 7)
            case .up: move(byDays: -1)
            case .down: move(byDays: 1)
            @unknown default: break
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Daily message calendar")
        .accessibilityValue(selectionSummary)
        .accessibilityHint("Use up and down arrows to move by day, or left and right arrows to move by week.")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: move(byDays: 1)
            case .decrement: move(byDays: -1)
            @unknown default: break
            }
        }
    }

    private func selectYear(_ year: Int) {
        selectedYear = year
        let yearDays = days.filter { calendar.component(.year, from: $0.date) == year }
        selectedDate = (yearDays.last(where: { $0.count > 0 }) ?? yearDays.last)?.date
    }

    private func move(byDays offset: Int) {
        guard let date = HeatmapNavigation.moving(from: selectedDate, byDays: offset, in: days, calendar: calendar) else { return }
        selectedYear = calendar.component(.year, from: date)
        selectedDate = date
    }
}

private struct CalendarHeatmapDay: View {
    let day: DateBucket
    let calendar: Calendar
    let maximum: Int
    let size: CGFloat
    var isSelected = false
    @Environment(\.colorSchemeContrast) private var contrast

    private var dateLabel: String {
        ActivityDateLabels.day(day.date, calendar: calendar, includeYear: true)
    }

    private var messageSummary: String {
        let total = day.count.formatted()
        let sent = day.sent.formatted()
        let received = day.received.formatted()
        return "\(total) messages, \(sent) sent and \(received) received"
    }

    private var color: Color {
        guard day.count > 0 else { return Color.primary.opacity(contrast == .increased ? 0.2 : 0.1) }
        let intensity = 0.2 + 0.8 * sqrt(Double(day.count) / Double(maximum))
        return RecountStyle.forest.opacity(intensity)
    }

    var body: some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(color)
            .frame(width: size, height: size)
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 2).strokeBorder(Color.primary, lineWidth: 1.5)
                        .padding(-2)
                }
            }
            .statisticHover(title: dateLabel, lines: ["\(day.count.formatted()) messages", "\(day.sent.formatted()) sent · \(day.received.formatted()) received"])
            .accessibilityLabel(dateLabel)
            .accessibilityValue(messageSummary)
    }
}

struct CompactStat: View {
    let symbol: String
    let title: String
    let value: String
    var note: String? = nil
    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: symbol).font(.body).foregroundStyle(RecountStyle.forest).frame(width: 21).padding(.top, 2).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.callout).foregroundStyle(.secondary)
                Text(value).font(.body.weight(.semibold))
                if let note { Text(note).font(.callout).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}
