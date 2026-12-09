import Contacts
import Observation
import RecountCore
import SwiftUI

enum ContactAccessState: Sendable {
    case notDetermined, authorized, denied, restricted

    static var current: Self {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized, .limited: .authorized
        case .denied: .denied
        case .restricted: .restricted
        default: .notDetermined
        }
    }
}

/// Where the shown messages came from.
enum DataSource: Hashable, Sendable {
    case sample
    case database(URL)
}

/// The import in flight, or how the last one ended.
enum ImportState: Equatable {
    case idle
    case loading(DataSource)
    case failed(String)

    var isLoading: Bool { if case .loading = self { true } else { false } }
}

/// The last Contacts lookup.
enum ContactsLookup: Equatable {
    case idle
    case resolving
    case matched(names: Int, addresses: Int)
    case failed
}

enum AppSection: String, CaseIterable, Identifiable {
    case overview, people, groups
    var id: Self { self }
}

/// A sidebar row: a section, or a person or group listed under it.
enum SidebarItem: Hashable {
    case section(AppSection)
    case page(StatisticsScope)
}

@MainActor @Observable
final class AppStore {
    // MARK: Data

    private(set) var source: DataSource?
    /// The loaded data with contact names, labels, and generated group names applied.
    private(set) var dataset: MessageDataset?
    var importState: ImportState = .idle
    var isChoosingDatabase = false
    var countsEmoji: Bool {
        didSet {
            defaults.set(countsEmoji, forKey: Keys.countsEmoji)
            // Read again with the new choice, replacing a read already under way.
            if case .database = source {
                cancelLoading()
                reload()
            }
        }
    }

    // MARK: Statistics

    var preset: DatePreset = .thisYear
    var customStart = Calendar.current.date(byAdding: .month, value: -1, to: .now)!
    var customEnd = Date.now
    let calendar: Calendar
    private(set) var range: DateRange?
    private(set) var overviewReport: StatisticsReport?
    private(set) var people: [PersonStatistics] = []
    private(set) var groups: [GroupStatistics] = []
    /// Changes whenever the numbers on screen go stale.
    private(set) var revision = 0
    var isCalculating: Bool { calculation != nil }

    // MARK: Names and hiding

    private(set) var hiddenPeople: Set<String> = []
    private(set) var hiddenGroups: Set<String> = []
    private(set) var personLabels: [String: String] = [:]
    private(set) var groupLabels: [String: String] = [:]
    /// Contact cards whose addresses show as separate people.
    private(set) var separatedCards: Set<String> = []

    // MARK: Contacts

    private(set) var contactAccess: ContactAccessState
    private(set) var contactsLookup: ContactsLookup = .idle

    // MARK: Navigation

    var section: AppSection = .overview
    var paths: [AppSection: [StatisticsScope]] = [:]
    var peopleSearch = ""
    var groupsSearch = ""
    /// The sidebar search, which Find focuses from any page.
    var search = ""
    var peopleSelection: String?
    var groupSelection: String?

    // MARK: Private

    private var loaded: MessageDataset?
    /// The loaded data with each contact card's addresses combined into one person, before names.
    private var combined: MessageDataset?
    /// The ID each combined person shows under, keyed by every imported person ID it combines.
    private var combinedIDs: [String: String] = [:]
    /// The contact card of each imported person who shares one with another person in the data.
    private var sharedCards: [String: String] = [:]
    private var engine: StatisticsEngine?
    private var detailReports: [StatisticsScope: StatisticsReport] = [:]
    private var loading: Task<Bool, Never>?
    private var calculation: Task<Void, Never>?
    private var detailCalculations: [StatisticsScope: Task<Void, Never>] = [:]
    private var contactsTask: Task<Void, Never>?
    private var contactNames: [String: String] = [:]
    private var contactPhotos: [String: Data] = [:]
    private var contactCards: [String: String] = [:]
    private var photosByPersonID: [String: Data] = [:]
    private let defaults: UserDefaults
    private let readContactAccess: @Sendable () -> ContactAccessState
    private let contactLookup: @Sendable ([String], Bool) async throws -> ContactResolution
    private let statisticsCalculator: any StatisticsCalculating
    private let messageLoader: @Sendable (URL, Bool) async throws -> MessageDataset

    private enum Keys {
        static let hiddenPeople = "excludedPeople"
        static let hiddenGroups = "excludedConversations"
        static let personLabels = "localLabels"
        static let groupLabels = "localGroupLabels"
        static let countsEmoji = "countsEmoji"
        static let separatedCards = "separatedContacts"
        static let saved = [hiddenPeople, hiddenGroups, personLabels, groupLabels, countsEmoji, separatedCards]
    }

    init(defaults: UserDefaults = .standard,
         contactAccess: @escaping @Sendable () -> ContactAccessState = { .current },
         contactLookup: @escaping @Sendable ([String], Bool) async throws -> ContactResolution = ContactResolver.names(for:requestAccess:),
         statisticsCalculator: any StatisticsCalculating = LocalStatisticsCalculator(),
         messageLoader: @escaping @Sendable (URL, Bool) async throws -> MessageDataset = AppStore.importDatabase(_:countsEmoji:)) {
        self.defaults = defaults
        self.readContactAccess = contactAccess
        self.contactLookup = contactLookup
        self.statisticsCalculator = statisticsCalculator
        self.messageLoader = messageLoader
        self.contactAccess = contactAccess()
        self.countsEmoji = defaults.object(forKey: Keys.countsEmoji) as? Bool ?? true
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        calendar.firstWeekday = 2
        self.calendar = calendar
    }

    var isSample: Bool { source == .sample }

    func report(for scope: StatisticsScope) -> StatisticsReport? {
        scope == .all ? overviewReport : detailReports[scope]
    }

    func person(_ id: String) -> Person? { dataset?.people.first { $0.id == id } }
    func group(_ id: String) -> Conversation? { dataset?.conversations.first { $0.id == id && $0.isGroup } }

    /// Contacts photos stay in memory and follow the imported address.
    func contactPhoto(for personID: String) -> Data? { photosByPersonID[personID] }

    func participantName(_ participant: ParticipantStatistics) -> String {
        participant.isMe ? "You" : person(participant.id)?.name ?? "Unknown sender"
    }

    var periodDescription: String? {
        guard let range else { return nil }
        let formatter = DateIntervalFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: range.start, to: range.end.addingTimeInterval(-1))
    }

    // MARK: Navigation

    /// The pages pushed onto the current section.
    var path: [StatisticsScope] {
        get { paths[section] ?? [] }
        set { paths[section] = newValue }
    }

    /// Pushes a person or group onto the current section's stack.
    func open(_ scope: StatisticsScope) {
        guard exists(scope), path.last != scope else { return }
        paths[section, default: []].append(scope)
    }

    /// The busiest people in the selected period, as the sidebar and the Overview list them.
    var topPeople: [PersonStatistics] { Array(people.prefix(5)) }

    /// The person on top of People when the sidebar lists them, otherwise the current section.
    var sidebarSelection: SidebarItem {
        get {
            if section == .people, case .person(let id)? = path.last, topPeople.contains(where: { $0.id == id }) {
                return .page(.person(id))
            }
            return .section(section)
        }
        set {
            switch newValue {
            case .section(let section):
                // Moving from a person's row to the section they're shown in goes back to its list.
                if section == self.section, case .page = sidebarSelection { path = [] }
                self.section = section
            case .page(let scope):
                reveal(scope)
                search = ""
            }
        }
    }

    /// The people and groups the sidebar search finds, or nil when the search is blank.
    var searchResults: SearchResults? {
        let search = Search(query: search, people: dataset?.people ?? [])
        guard !search.isBlank else { return nil }
        return SearchResults(people: people.filter { search.matches($0.person) },
                             groups: groups.filter { search.matches($0.conversation) })
    }

    /// Opens the top search result, as Return in the search field does.
    func openFirstSearchResult() {
        guard let first = searchResults?.first else { return }
        sidebarSelection = .page(first)
    }

    /// Shows a person on People, or a group on Groups, as the one page on that stack with its row selected.
    func reveal(_ scope: StatisticsScope) {
        guard exists(scope) else { return }
        switch scope {
        case .all: return
        case .person(let id): section = .people; peopleSelection = id
        case .group(let id): section = .groups; groupSelection = id
        }
        path = [scope]
    }

    private func exists(_ scope: StatisticsScope) -> Bool {
        switch scope {
        case .all: false
        case .person(let id): person(id) != nil
        case .group(let id): group(id) != nil
        }
    }

    /// Follows people who were combined, and drops pages for people and groups the data no longer has.
    private func reconcileNavigation() {
        for (section, path) in paths {
            var kept: [StatisticsScope] = []
            for scope in path.map(shown) {
                guard exists(scope) else { break }
                if kept.last != scope { kept.append(scope) }
            }
            if kept != path { paths[section] = kept }
        }
        if let id = peopleSelection, person(id) == nil { peopleSelection = person(combinedIDs[id] ?? id)?.id }
        if let id = groupSelection, group(id) == nil { groupSelection = nil }
    }

    /// The scope as it shows now: an address combined into a person becomes that person.
    private func shown(_ scope: StatisticsScope) -> StatisticsScope {
        if case .person(let id) = scope, let combined = combinedIDs[id] { .person(combined) } else { scope }
    }

    private func resetNavigation() {
        section = .overview
        paths = [:]
        peopleSearch = ""; groupsSearch = ""; search = ""
        peopleSelection = nil; groupSelection = nil
    }

    // MARK: Importing

    /// Reads a source and shows it. Returns whether the data on screen came from it.
    @discardableResult
    func load(_ source: DataSource) async -> Bool {
        guard !importState.isLoading else { return false }
        importState = .loading(source)
        let task = Task { await read(source) }
        loading = task
        return await task.value
    }

    func reload() {
        guard let source else { return }
        Task { await load(source) }
    }

    func cancelLoading() {
        guard importState.isLoading else { return }
        loading?.cancel()
        loading = nil
        importState = .idle
    }

    private func read(_ source: DataSource) async -> Bool {
        do {
            let data = switch source {
            case .sample: await Self.makeSample(calendar: calendar)
            case .database(let url): try await messageLoader(url, countsEmoji)
            }
            try Task.checkCancellation()
            install(data, from: source)
            importState = .idle
            loading = nil
            if contactAccess == .authorized, !isSample { await resolveContacts(requestAccess: false) }
            return self.source == source
        } catch is CancellationError {
            return false
        } catch {
            guard !Task.isCancelled else { return false }
            importState = .failed((error as? MessagesImportError)?.message ?? error.localizedDescription)
            loading = nil
            return false
        }
    }

    /// Shows a dataset. A new source resets browsing; a refresh of the same one keeps it.
    func install(_ data: MessageDataset, from source: DataSource) {
        let isRefresh = self.source == source
        // A refresh keeps the names on screen until the next Contacts lookup replaces them.
        if !isRefresh {
            loadSavedChoices(for: source)
            clearContacts()
            if source == .sample { contactCards = DemoData.contactCards }
        }
        self.source = source
        loaded = data
        combinePeople()
        if !isRefresh {
            resetNavigation()
            overviewReport = nil; people = []; groups = []
        }
        refreshStatistics()
    }

    /// Sample data starts clean and saves nothing. A database restores the saved choices.
    private func loadSavedChoices(for source: DataSource) {
        let saved = source != .sample
        hiddenPeople = saved ? Set(defaults.stringArray(forKey: Keys.hiddenPeople) ?? []) : []
        hiddenGroups = saved ? Set(defaults.stringArray(forKey: Keys.hiddenGroups) ?? []) : []
        personLabels = saved ? defaults.dictionary(forKey: Keys.personLabels) as? [String: String] ?? [:] : [:]
        groupLabels = saved ? defaults.dictionary(forKey: Keys.groupLabels) as? [String: String] ?? [:] : [:]
        separatedCards = saved ? Set(defaults.stringArray(forKey: Keys.separatedCards) ?? []) : []
    }

    @concurrent nonisolated static func importDatabase(_ url: URL, countsEmoji: Bool) async throws -> MessageDataset {
        try MessagesImporter().load(from: url, analyzeEmojis: countsEmoji)
    }

    @concurrent private nonisolated static func makeSample(calendar: Calendar) async -> MessageDataset {
        DemoData.make(calendar: calendar)
    }

    // MARK: Statistics

    func refreshStatistics() {
        guard let dataset else { return }
        revision += 1
        cancelCalculations()
        let range = preset.resolve(now: .now, availableDates: dataset.messages.map(\.date),
                                   customStart: customStart, customEnd: customEnd, calendar: calendar)
        self.range = range
        let input = StatisticsCalculationInput(dataset: dataset, calendar: calendar, range: range,
                                               excludedPeople: hiddenPersonIDs, excludedConversations: hiddenGroups,
                                               cachedEngine: engine)
        let calculator = statisticsCalculator
        calculation = Task {
            let summary = await calculator.summary(for: input)
            guard !Task.isCancelled else { return }
            calculation = nil
            guard let summary else { return }
            engine = summary.engine
            overviewReport = summary.overview
            people = summary.people
            groups = summary.groups
        }
    }

    /// Calculates a person's or group's report once per revision, after the summary it builds on.
    func loadReport(for scope: StatisticsScope) async {
        if let calculation { await calculation.value }
        if let pending = detailCalculations[scope] { return await pending.value }
        guard scope != .all, detailReports[scope] == nil, calculation == nil, let engine, let range else { return }
        let calculator = statisticsCalculator
        let task = Task {
            let report = await calculator.report(for: scope, in: range, using: engine)
            guard !Task.isCancelled else { return }
            detailCalculations[scope] = nil
            detailReports[scope] = report
        }
        detailCalculations[scope] = task
        await task.value
    }

    private func cancelCalculations() {
        calculation?.cancel()
        calculation = nil
        for task in detailCalculations.values { task.cancel() }
        detailCalculations = [:]
        detailReports = [:]
    }

    func countWord(_ word: String, for scope: StatisticsScope) async throws -> WordSearchResult {
        guard case .database(let url) = source, !importState.isLoading, let engine, let range else { throw CancellationError() }
        let revision = revision
        let messages = engine.searchableMessages(for: scope, in: range)
        let result = try await Self.countWord(word, in: messages, from: url)
        guard revision == self.revision, source == .database(url) else { throw CancellationError() }
        return result
    }

    @concurrent private nonisolated static func countWord(_ word: String, in messages: [MessageRecord],
                                                          from url: URL) async throws -> WordSearchResult {
        try MessageWordSearch.count(word, in: messages, from: url)
    }

    // MARK: Hiding and labels

    /// Hidden people as they show now. A combined person is hidden when any of their addresses is.
    var hiddenPersonIDs: Set<String> { Set(hiddenPeople.map { combinedIDs[$0] ?? $0 }) }

    func isHidden(_ scope: StatisticsScope) -> Bool {
        switch scope {
        case .all: false
        case .person(let id): members(of: id).contains(where: hiddenPeople.contains)
        case .group(let id): hiddenGroups.contains(id)
        }
    }

    /// Hides or shows a group, or a person's direct messages at every address they combine. Edit › Undo reverses it.
    func setHidden(_ hidden: Bool, _ scope: StatisticsScope, undoManager: UndoManager? = nil) {
        guard isHidden(scope) != hidden else { return }
        switch scope {
        case .all: return
        case .person(let id):
            for member in members(of: id) { if hidden { hiddenPeople.insert(member) } else { hiddenPeople.remove(member) } }
        case .group(let id): if hidden { hiddenGroups.insert(id) } else { hiddenGroups.remove(id) }
        }
        if !isSample {
            defaults.set(Array(hiddenPeople), forKey: Keys.hiddenPeople)
            defaults.set(Array(hiddenGroups), forKey: Keys.hiddenGroups)
        }
        registerUndo(undoManager, named: hidden ? "Hide" : "Show") { $0.setHidden(!hidden, scope, undoManager: undoManager) }
        engine = nil
        refreshStatistics()
    }

    /// A combined person's label is the first one set on any of their addresses, in ID order.
    func label(for scope: StatisticsScope) -> String? {
        switch scope {
        case .all: nil
        case .person(let id): members(of: id).compactMap { personLabels[$0] }.first
        case .group(let id): groupLabels[id]
        }
    }

    /// A blank label goes back to the contact, group, or generated name.
    func setLabel(_ label: String, for scope: StatisticsScope) {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = trimmed.isEmpty ? nil : trimmed
        switch scope {
        case .all: return
        case .person(let id):
            for member in members(of: id) { personLabels[member] = value }
            if !isSample { defaults.set(personLabels, forKey: Keys.personLabels) }
        case .group(let id):
            guard group(id) != nil else { return }
            groupLabels[id] = value
            if !isSample { defaults.set(groupLabels, forKey: Keys.groupLabels) }
        }
        applyNames()
        refreshStatistics()
    }

    // MARK: Combining addresses

    /// Whether a person's addresses show as separate people, or nil when no one else in the data shares their contact card.
    func showsAddressesSeparately(_ personID: String) -> Bool? {
        sharedCards[personID].map(separatedCards.contains)
    }

    /// Shows the addresses on a person's contact card as separate people, or as one person again. Edit › Undo reverses it.
    func setAddressesSeparate(_ separate: Bool, for personID: String, undoManager: UndoManager? = nil) {
        guard let card = sharedCards[personID], separatedCards.contains(card) != separate else { return }
        if separate { separatedCards.insert(card) } else { separatedCards.remove(card) }
        if !isSample { defaults.set(separatedCards.sorted(), forKey: Keys.separatedCards) }
        registerUndo(undoManager, named: separate ? "Show Addresses Separately" : "Combine Addresses") {
            $0.setAddressesSeparate(!separate, for: personID, undoManager: undoManager)
        }
        combinePeople()
        refreshStatistics()
    }

    /// The imported person IDs a person on screen stands for, smallest first: their own, or every one combined into it.
    private func members(of personID: String) -> [String] {
        let members = combinedIDs.filter { $0.value == personID }.keys.sorted()
        return members.isEmpty ? [personID] : members
    }

    /// Combines the addresses on each contact card into one person, except on cards shown separately, then applies names.
    private func combinePeople() {
        if let loaded {
            let cards = loaded.people.compactMap { person in
                person.addresses.compactMap { contactCards[$0] }.first.map { (person: person.id, card: $0) }
            }
            let shared = Dictionary(grouping: cards, by: \.card).filter { $0.value.count > 1 }
            sharedCards = Dictionary(uniqueKeysWithValues: shared.values.joined().map { ($0.person, $0.card) })
            let groups = shared.filter { !separatedCards.contains($0.key) }.values.map { Set($0.map(\.person)) }
            combinedIDs = loaded.combinedPersonIDs(groups)
            combined = loaded.combiningPeople(groups)
        } else {
            sharedCards = [:]; combinedIDs = [:]; combined = nil
        }
        applyNames()
        reconcileNavigation()
    }

    private func applyNames() {
        guard var data = combined else { dataset = nil; photosByPersonID = [:]; return }
        for index in data.people.indices {
            let person = data.people[index]
            let contactName = person.addresses.compactMap { contactNames[$0] }.first
            data.people[index].displayName = label(for: .person(person.id)) ?? contactName ?? person.displayName
        }
        let names = Dictionary(data.people.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        for index in data.conversations.indices where data.conversations[index].isGroup {
            let conversation = data.conversations[index]
            let participants: [String] = conversation.participantIDs.compactMap { names[$0] }
            let generated: String? = participants.isEmpty ? nil : participants.joined(separator: ", ")
            data.conversations[index].displayName = groupLabels[conversation.id] ?? conversation.title ?? generated
        }
        var photos: [String: Data] = [:]
        for person in data.people {
            photos[person.id] = person.addresses.compactMap { contactPhotos[$0] }.first
        }
        photosByPersonID = photos
        dataset = data
        engine = nil
    }

    // MARK: Contacts

    /// Picks up a change made in System Settings, and fetches names when access just arrived.
    func refreshContactAccess() {
        let previous = contactAccess
        contactAccess = readContactAccess()
        if previous != .authorized, contactAccess == .authorized, loaded != nil, !isSample, !importState.isLoading {
            Task { await resolveContacts(requestAccess: false) }
        } else if previous == .authorized, contactAccess != .authorized, !isSample {
            // Without access, no names, photos, or combined addresses from Contacts stay on screen.
            clearContacts()
            combinePeople()
            refreshStatistics()
        }
    }

    /// Matches addresses to Contacts. Only an explicit request may show the system prompt.
    func resolveContacts(requestAccess: Bool = true) async {
        guard !isSample, let loaded, contactsLookup != .resolving, !importState.isLoading || !requestAccess else { return }
        let addresses = loaded.people.flatMap(\.addresses)
        contactsLookup = .resolving
        let lookup = contactLookup
        let task = Task {
            let result = try? await lookup(addresses, requestAccess)
            guard !Task.isCancelled else { return }
            contactNames = result?.names ?? [:]
            contactPhotos = result?.thumbnails ?? [:]
            contactCards = result?.contactIdentifiers ?? [:]
            contactsLookup = result.map { .matched(names: $0.names.count, addresses: Set(addresses).count) } ?? .failed
            contactsTask = nil
            contactAccess = readContactAccess()
            combinePeople()
            refreshStatistics()
        }
        contactsTask = task
        await task.value
    }

    /// Drops the last Contacts lookup and anything waiting on one.
    private func clearContacts() {
        contactsTask?.cancel(); contactsTask = nil
        contactsLookup = .idle
        contactNames = [:]; contactPhotos = [:]; contactCards = [:]
    }

    /// Undo applies only to the data it was registered against, not after Forget All Data or a new source.
    private func registerUndo(_ undoManager: UndoManager?, named name: String, _ undo: @escaping @MainActor (AppStore) -> Void) {
        guard let undoManager else { return }
        let source = source
        undoManager.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated {
                guard store.source == source else { return }
                undo(store)
            }
        }
        if !undoManager.isUndoing, !undoManager.isRedoing { undoManager.setActionName(name) }
    }

    // MARK: Forgetting

    /// Clears the loaded data and every saved choice. Messages and Contacts are untouched.
    func forgetData() {
        loading?.cancel(); loading = nil
        clearContacts()
        cancelCalculations()
        revision += 1
        source = nil; loaded = nil; engine = nil
        combinePeople()
        importState = .idle
        overviewReport = nil; people = []; groups = []; range = nil
        hiddenPeople = []; hiddenGroups = []; personLabels = [:]; groupLabels = [:]; separatedCards = []
        resetNavigation()
        countsEmoji = true
        for key in Keys.saved { defaults.removeObject(forKey: key) }
    }
}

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
