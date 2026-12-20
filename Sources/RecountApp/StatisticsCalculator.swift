import Foundation
import Observation
import RecountCore

struct StatisticsCalculationInput: Sendable {
    let dataset: MessageDataset
    let grouping: PeopleGrouping
    let calendar: Calendar
    let preset: DatePreset
    let customStart: Date?
    let customEnd: Date?
    let excludedPeople: Set<String>
    let excludedConversations: Set<String>
    let cachedEngine: StatisticsEngine?
}

struct StatisticsSummary: Sendable {
    let engine: StatisticsEngine
    let preset: DatePreset
    let range: DateRange
    var overview: StatisticsReport

    /// Only these rows embed names. Other report values refer to people and groups by ID.
    @MainActor mutating func applyNames(from directory: ConversationDirectory) {
        let names = directory.people
        let conversations = directory.groups
        func update(_ rows: inout [PersonStatistics]) {
            var changed = false
            for index in rows.indices {
                if let person = names[rows[index].id], person.displayName != rows[index].person.displayName {
                    rows[index].person = person
                    changed = true
                }
            }
            if changed { rows.sort(by: PersonStatistics.precedes) }
        }
        update(&overview.people)
        for index in overview.topContactsByMonth.indices {
            update(&overview.topContactsByMonth[index].leaders)
        }
        for index in overview.groups.indices {
            if let group = conversations[overview.groups[index].id] { overview.groups[index].conversation = group }
        }
    }
}

protocol StatisticsCalculating: Sendable {
    func summary(for input: StatisticsCalculationInput) async -> StatisticsSummary?
    func report(for scope: StatisticsScope, in range: DateRange, using engine: StatisticsEngine) async -> StatisticsReport?
}

struct LocalStatisticsCalculator: StatisticsCalculating {
    @concurrent func summary(for input: StatisticsCalculationInput) async -> StatisticsSummary? {
        guard !Task.isCancelled else { return nil }
        let engine = input.cachedEngine ?? StatisticsEngine(dataset: input.grouping.applying(to: input.dataset),
                                                             excludedPersonIDs: input.excludedPeople,
                                                             excludedConversationIDs: input.excludedConversations,
                                                             calendar: input.calendar)
        guard !Task.isCancelled else { return nil }
        let range = input.preset.resolve(availableDates: engine.activityBounds, customStart: input.customStart,
                                         customEnd: input.customEnd, calendar: input.calendar)
        guard let overview = try? engine.report(in: range, checkCancellation: Task.checkCancellation) else { return nil }
        return StatisticsSummary(engine: engine, preset: input.preset, range: range, overview: overview)
    }

    @concurrent func report(for scope: StatisticsScope, in range: DateRange, using engine: StatisticsEngine) async -> StatisticsReport? {
        try? engine.report(for: scope, in: range, checkCancellation: Task.checkCancellation)
    }
}

@MainActor @Observable
final class StatisticsCache {
    private(set) var summary: StatisticsSummary?
    private(set) var revision = 0
    var isCalculating: Bool { calculation != nil }

    private let calculator: any StatisticsCalculating
    private var calculation: Task<Void, Never>?
    private var details: [StatisticsScope: StatisticsReport] = [:]
    private var pending: [StatisticsScope: Task<Void, Never>] = [:]

    init(_ calculator: any StatisticsCalculating) { self.calculator = calculator }

    func refresh(_ input: StatisticsCalculationInput, directory: ConversationDirectory) {
        // A period change can keep showing the previous dates and numbers together.
        // Changes to the data or visibility must remove the old results immediately.
        invalidate(keepSummary: input.cachedEngine != nil)
        calculation = Task {
            var result = await calculator.summary(for: input)
            guard !Task.isCancelled else { return }
            result?.applyNames(from: directory)
            summary = result
            calculation = nil
        }
    }

    func applyNames(from directory: ConversationDirectory) {
        summary?.applyNames(from: directory)
    }

    func report(for scope: StatisticsScope) -> StatisticsReport? {
        scope == .all ? summary?.overview : details[scope]
    }

    /// A new request must use the selected dates even while the previous summary is still on screen.
    func currentSummary() async -> StatisticsSummary? {
        let requested = revision
        if let calculation { await calculation.value }
        return requested == revision && !Task.isCancelled ? summary : nil
    }

    func loadReport(for scope: StatisticsScope) async {
        guard let summary = await currentSummary(), scope != .all, details[scope] == nil else { return }
        if let task = pending[scope] { return await task.value }
        let task = Task { [range = summary.range, engine = summary.engine] in
            let report = await calculator.report(for: scope, in: range, using: engine)
            guard !Task.isCancelled else { return }
            pending[scope] = nil
            details[scope] = report
        }
        pending[scope] = task
        await task.value
    }

    func invalidate(keepSummary: Bool = false) {
        revision += 1
        calculation?.cancel()
        calculation = nil
        for task in pending.values { task.cancel() }
        pending = [:]
        details = [:]
        if !keepSummary { summary = nil }
    }
}
