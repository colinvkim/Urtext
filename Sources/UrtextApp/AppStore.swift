import Contacts
import Observation
import UrtextCore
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

enum ImportEvent: Equatable, Sendable {
    case started, finished(succeeded: Bool), cleared
}

enum ContactsLookup: Equatable {
    case idle
    case resolving
    case matched(names: Int, addresses: Int)
    case failed
}

@MainActor @Observable
final class AppStore {
    // MARK: Data

    private(set) var databaseURL: URL?
    /// The original import. Only the directory and reports change when someone is renamed or combined.
    private(set) var dataset: MessageDataset?
    var importFailure: String?
    var isImporting: Bool { loading != nil }
    @ObservationIgnored var onImport: ((ImportEvent) -> Void)?
    var isChoosingDatabase = false

    // MARK: Statistics

    private var preset: DatePreset = .thisYear
    private var customStart: Date?
    private var customEnd: Date?
    let calendar: Calendar
    private let statistics: StatisticsCache
    var range: DateRange? { statistics.summary?.range }
    var displayedPreset: DatePreset { statistics.summary?.preset ?? preset }
    var overviewReport: StatisticsReport? { statistics.summary?.overview }
    var people: [PersonStatistics] { overviewReport?.people ?? [] }
    var groups: [GroupStatistics] { overviewReport?.groups ?? [] }
    var revision: Int { statistics.revision }
    var isCalculating: Bool { statistics.isCalculating }

    private(set) var choices = SavedChoices()
    private(set) var contactAccess: ContactAccessState
    private(set) var contactsLookup: ContactsLookup = .idle

    let navigation = Navigation()
    private let directory = ConversationDirectory()
    private var contacts = ContactResolution(names: [:])
    private var loading: Task<Bool, Never>?
    private var contactsTask: Task<Void, Never>?
    /// Every window has its own. Forgetting data clears them all.
    private let undoManagers = NSHashTable<UndoManager>.weakObjects()
    private let defaults: UserDefaults
    private let readContactAccess: @Sendable () -> ContactAccessState
    private let contactLookup: @Sendable ([String], Bool) async throws -> ContactResolution
    private let messageLoader: @Sendable (URL) async throws -> MessageDataset

    init(defaults: UserDefaults = .standard,
         contactAccess: @escaping @Sendable () -> ContactAccessState = { .current },
         contactLookup: @escaping @Sendable ([String], Bool) async throws -> ContactResolution = ContactResolver.names(for:requestAccess:),
         statisticsCalculator: any StatisticsCalculating = LocalStatisticsCalculator(),
         messageLoader: @escaping @Sendable (URL) async throws -> MessageDataset = AppStore.importDatabase) {
        self.defaults = defaults
        self.readContactAccess = contactAccess
        self.contactLookup = contactLookup
        self.statistics = StatisticsCache(statisticsCalculator)
        self.messageLoader = messageLoader
        self.contactAccess = contactAccess()
        var calendar = Calendar(identifier: .gregorian)
        // Without a locale, a calendar's weekday names are in English.
        calendar.locale = .autoupdatingCurrent
        calendar.timeZone = .current
        calendar.firstWeekday = 2
        self.calendar = calendar
    }

    func report(for scope: StatisticsScope) -> StatisticsReport? {
        statistics.report(for: scope)
    }

    func person(_ id: String) -> Person? { directory.people[id] }
    func group(_ id: String) -> Conversation? { directory.groups[id] }

    func personName(_ id: String) -> String { person(id)?.name ?? String(localized: .unknownSender) }

    func contactPhoto(for personID: String) -> Data? { directory.photos[personID] }

    func participantName(_ participant: ParticipantStatistics) -> String {
        participant.isMe ? String(localized: .you) : personName(participant.id)
    }

    var periodDescription: String? {
        range.map { DateLabels.range($0, calendar: calendar) }
    }

    // MARK: Navigation

    func open(_ scope: StatisticsScope) {
        if exists(scope) { navigation.push(scope) }
    }

    var topPeople: [PersonStatistics] { Array(people.prefix(5)) }

    var searchResults: SearchResults? {
        Search(query: navigation.search, people: directory.people.values)
            .results(in: statistics.summary, groups: directory.groups)
    }

    func openFirstSearchResult() {
        guard let first = searchResults?.first else { return }
        show(first)
    }

    func show(_ scope: StatisticsScope) {
        if exists(scope) { navigation.reveal(scope) }
        navigation.search = ""
    }

    private func exists(_ scope: StatisticsScope) -> Bool {
        switch scope {
        case .all: false
        case .person(let id): person(id) != nil
        case .group(let id): group(id) != nil
        }
    }

    private func reconcileNavigation() {
        navigation.reconcile { scope in
            let scope = shown(scope)
            return exists(scope) ? scope : nil
        }
    }

    private func shown(_ scope: StatisticsScope) -> StatisticsScope {
        if case .person(let id) = scope, let combined = directory.grouping.personIDs[id] { .person(combined) } else { scope }
    }

    // MARK: Importing

    /// Returns whether this database supplied the data on screen. Names from Contacts follow on their own.
    @discardableResult
    func load(_ url: URL) async -> Bool {
        await startLoading(url)?.value ?? false
    }

    @discardableResult
    func startLoading(_ url: URL) -> Task<Bool, Never>? {
        guard loading == nil else { return nil }
        importFailure = nil
        let task = Task { await read(url) }
        loading = task
        onImport?(.started)
        return task
    }

    func reload() {
        guard let databaseURL else { return }
        startLoading(databaseURL)
    }

    func cancelLoading() {
        guard let loading else { return }
        loading.cancel()
        self.loading = nil
        onImport?(.finished(succeeded: false))
    }

    private func read(_ url: URL) async -> Bool {
        do {
            let data = try await messageLoader(url)
            guard !Task.isCancelled else { return false }
            loading = nil
            install(data, from: url)
            if contactAccess == .authorized { Task { await resolveContacts(requestAccess: false) } }
            return true
        } catch {
            guard !Task.isCancelled else { return false }
            importFailure = error is CancellationError ? nil : errorMessage(error)
            loading = nil
            onImport?(.finished(succeeded: false))
            return false
        }
    }

    /// Shows a dataset. A new source resets browsing; a refresh of the same one keeps it.
    func install(_ data: MessageDataset, from url: URL) {
        let isRefresh = databaseURL == url
        // A refresh keeps the names on screen until the next Contacts lookup replaces them.
        if !isRefresh {
            choices = SavedChoices(from: defaults)
            clearContacts()
        }
        databaseURL = url
        dataset = data
        if !isRefresh { navigation.reset() }
        rebuildDirectory(newImport: true)
        onImport?(.finished(succeeded: true))
    }

    @concurrent nonisolated static func importDatabase(_ url: URL) async throws -> MessageDataset {
        try MessagesImporter().load(from: url)
    }

    // MARK: Statistics

    /// Switches every number to a period. Choosing Custom again applies its new dates.
    func choose(_ preset: DatePreset) {
        guard preset != self.preset || preset == .custom else { return }
        self.preset = preset
        refreshStatistics()
    }

    func chooseCustomRange(from start: Date, through end: Date) {
        customStart = start
        customEnd = end
        choose(.custom)
    }

    private func refreshStatistics(rebuildEngine: Bool = false) {
        guard let dataset else { return }
        let input = StatisticsCalculationInput(dataset: dataset, grouping: directory.grouping, calendar: calendar,
                                               preset: preset, customStart: customStart, customEnd: customEnd,
                                               excludedPeople: hiddenPersonIDs, excludedConversations: choices.hiddenGroups,
                                               cachedEngine: rebuildEngine ? nil : statistics.summary?.engine)
        statistics.refresh(input, directory: directory)
    }

    func loadReport(for scope: StatisticsScope) async {
        await statistics.loadReport(for: scope)
    }

    func countWord(_ word: String, for scope: StatisticsScope) async throws -> WordSearchResult {
        let revision = revision
        guard let url = databaseURL, let summary = await statistics.currentSummary() else { throw CancellationError() }
        let result = try await Self.countWord(word, for: scope, using: summary.engine, in: summary.range, from: url)
        guard revision == self.revision, databaseURL == url else { throw CancellationError() }
        return result
    }

    @concurrent private nonisolated static func countWord(_ word: String, for scope: StatisticsScope,
                                                          using engine: StatisticsEngine, in range: DateRange,
                                                          from url: URL) async throws -> WordSearchResult {
        try Task.checkCancellation()
        return try MessageWordSearch.count(word, in: engine.searchableMessages(for: scope, in: range), from: url)
    }

    // MARK: Hiding and labels

    /// Hidden people as they show now. A combined person is hidden when any of their addresses is.
    var hiddenPersonIDs: Set<String> { Set(choices.hiddenPeople.map { directory.grouping.personIDs[$0] ?? $0 }) }

    func isHidden(_ scope: StatisticsScope) -> Bool {
        switch scope {
        case .all: false
        case .person(let id): directory.members(of: id).contains(where: choices.hiddenPeople.contains)
        case .group(let id): choices.hiddenGroups.contains(id)
        }
    }

    func setHidden(_ hidden: Bool, _ scope: StatisticsScope, undoManager: UndoManager? = nil) {
        // Settings can still unhide saved IDs missing from the current import.
        guard !hidden || exists(scope), isHidden(scope) != hidden else { return }
        switch scope {
        case .all: return
        case .person(let id): setHidden(hidden, directory.members(of: id), in: \.hiddenPeople, undoManager: undoManager)
        case .group(let id): setHidden(hidden, [id], in: \.hiddenGroups, undoManager: undoManager)
        }
    }

    /// Undo puts back exactly the entries this changes, even if Contacts has combined or split the person since.
    private func setHidden(_ hidden: Bool, _ ids: [String], in list: WritableKeyPath<SavedChoices, Set<String>> & Sendable,
                           undoManager: UndoManager?) {
        let changed = ids.filter { choices[keyPath: list].contains($0) != hidden }
        if hidden { choices[keyPath: list].formUnion(changed) } else { choices[keyPath: list].subtract(changed) }
        choices.save(to: defaults)
        registerUndo(undoManager, named: hidden ? .hideAction : .showAction) { [weak undoManager] in
            $0.setHidden(!hidden, changed, in: list, undoManager: undoManager)
        }
        refreshStatistics(rebuildEngine: true)
    }

    /// A combined person's label is the first one set on any of their addresses, in ID order.
    func label(for scope: StatisticsScope) -> String? {
        switch scope {
        case .all: nil
        case .person(let id): directory.label(for: id, choices: choices)
        case .group(let id): choices.groupLabels[id]
        }
    }

    /// A blank label goes back to the contact, group, or generated name.
    func setLabel(_ label: String, for scope: StatisticsScope) {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = trimmed.isEmpty ? nil : trimmed
        switch scope {
        case .all: return
        case .person(let id):
            guard person(id) != nil else { return }
            for member in directory.members(of: id) { choices.personLabels[member] = value }
        case .group(let id):
            guard group(id) != nil else { return }
            choices.groupLabels[id] = value
        }
        choices.save(to: defaults)
        directory.applyNames(contacts: contacts, choices: choices)
        statistics.applyNames(from: directory)
    }

    // MARK: Combining addresses

    /// Whether a person's addresses show as separate people, or nil when no one else in the data shares their contact card.
    func showsAddressesSeparately(_ personID: String) -> Bool? {
        directory.sharedCards[personID].map(choices.separatedCards.contains)
    }

    func setAddressesSeparate(_ separate: Bool, for personID: String, undoManager: UndoManager? = nil) {
        guard let card = directory.sharedCards[personID] else { return }
        setAddressesSeparate(separate, card: card, undoManager: undoManager)
    }

    /// Undo applies to the original card even if Contacts access or the address-to-card mapping changes.
    private func setAddressesSeparate(_ separate: Bool, card: String, undoManager: UndoManager?) {
        guard choices.separatedCards.contains(card) != separate else { return }
        if separate { choices.separatedCards.insert(card) } else { choices.separatedCards.remove(card) }
        choices.save(to: defaults)
        registerUndo(undoManager, named: separate ? .showAddressesSeparately : .combineAddresses) { [weak undoManager] in
            $0.setAddressesSeparate(!separate, card: card, undoManager: undoManager)
        }
        rebuildDirectory()
    }

    private func rebuildDirectory(newImport: Bool = false) {
        let previous = directory.grouping.personIDs
        directory.rebuild(dataset ?? .empty, contacts: contacts, choices: choices)
        reconcileNavigation()
        if newImport || previous != directory.grouping.personIDs {
            refreshStatistics(rebuildEngine: true)
        } else {
            statistics.applyNames(from: directory)
        }
    }

    // MARK: Contacts

    func refreshContactAccess() {
        let previous = contactAccess
        contactAccess = readContactAccess()
        if previous != .authorized, contactAccess == .authorized, dataset != nil {
            Task { await resolveContacts(requestAccess: false) }
        } else if previous == .authorized, contactAccess != .authorized {
            // Without access, no names, photos, or combined addresses from Contacts stay on screen.
            clearContacts()
            rebuildDirectory()
        }
    }

    /// Matches addresses to Contacts. Only an explicit request may show the system prompt.
    func resolveContacts(requestAccess: Bool = true) async {
        guard dataset != nil, contactsLookup != .resolving, !isImporting || !requestAccess else { return }
        contactsLookup = .resolving
        let lookup = contactLookup
        let task = Task {
            var addresses: [String], result: ContactResolution?
            repeat {
                addresses = importedAddresses
                result = try? await lookup(addresses, requestAccess)
                guard !Task.isCancelled else { return }
                // A refresh during the lookup can bring people it didn't ask about.
            } while addresses != importedAddresses
            contactAccess = readContactAccess()
            // Contacts can be turned off during the lookup too.
            if contactAccess == .denied || contactAccess == .restricted { result = nil }
            contacts = result ?? ContactResolution(names: [:])
            contactsLookup = result.map { .matched(names: $0.names.count, addresses: Set(addresses).count) } ?? .failed
            contactsTask = nil
            rebuildDirectory()
        }
        contactsTask = task
        await task.value
    }

    private var importedAddresses: [String] { dataset?.people.flatMap(\.addresses) ?? [] }

    private func clearContacts() {
        contactsTask?.cancel(); contactsTask = nil
        contactsLookup = .idle
        contacts = ContactResolution(names: [:])
    }

    /// Undo applies only to the database it was registered against.
    private func registerUndo(_ undoManager: UndoManager?, named name: LocalizedStringResource, _ undo: @escaping @MainActor (AppStore) -> Void) {
        guard let undoManager else { return }
        undoManagers.add(undoManager)
        let url = databaseURL
        undoManager.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated {
                guard store.databaseURL == url else { return }
                undo(store)
            }
        }
        if !undoManager.isUndoing, !undoManager.isRedoing { undoManager.setActionName(String(localized: name)) }
    }

    // MARK: Forgetting

    var hasDataToForget: Bool {
        databaseURL != nil || SavedChoices(from: defaults) != SavedChoices()
    }

    func forgetData() {
        loading?.cancel(); loading = nil
        clearContacts()
        statistics.invalidate()
        databaseURL = nil
        dataset = nil
        importFailure = nil
        choices = SavedChoices()
        directory.rebuild(.empty, contacts: contacts, choices: choices)
        for undoManager in undoManagers.allObjects { undoManager.removeAllActions(withTarget: self) }
        navigation.reset()
        SavedChoices.remove(from: defaults)
        onImport?(.cleared)
    }
}
