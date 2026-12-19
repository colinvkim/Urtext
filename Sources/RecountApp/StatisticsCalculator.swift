import Foundation
import RecountCore

struct StatisticsCalculationInput: Sendable {
    var dataset: MessageDataset
    var calendar: Calendar
    var range: DateRange
    var excludedPeople: Set<String>
    var excludedConversations: Set<String>
    var cachedEngine: StatisticsEngine?
}

struct StatisticsSummary: Sendable {
    var engine: StatisticsEngine
    var overview: StatisticsReport
    var people: [PersonStatistics]
    var groups: [GroupStatistics]
}

/// Runs the statistics off the main actor. Tests replace it to hold results back.
protocol StatisticsCalculating: Sendable {
    func summary(for input: StatisticsCalculationInput) async -> StatisticsSummary?
    func report(for scope: StatisticsScope, in range: DateRange, using engine: StatisticsEngine) async -> StatisticsReport?
}

struct LocalStatisticsCalculator: StatisticsCalculating {
    @concurrent func summary(for input: StatisticsCalculationInput) async -> StatisticsSummary? {
        let engine = input.cachedEngine ?? StatisticsEngine(dataset: input.dataset, excludedPersonIDs: input.excludedPeople,
                                                             excludedConversationIDs: input.excludedConversations,
                                                             calendar: input.calendar)
        guard !Task.isCancelled else { return nil }
        let overview = engine.report(in: input.range)
        guard !Task.isCancelled else { return nil }
        return StatisticsSummary(engine: engine, overview: overview,
                                 people: engine.people(in: input.range), groups: engine.groups(in: input.range))
    }

    @concurrent func report(for scope: StatisticsScope, in range: DateRange, using engine: StatisticsEngine) async -> StatisticsReport? {
        Task.isCancelled ? nil : engine.report(for: scope, in: range)
    }
}
