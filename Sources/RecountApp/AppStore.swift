import Observation
import RecountCore
import SwiftUI
import Contacts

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

struct ExclusionChange: Identifiable {
    let id = UUID()
    let personID: String?
    let conversationID: String?
    let name: String
    let wasExcluded: Bool

    var message: String { "\(name) \(wasExcluded ? "included" : "excluded")" }
}

enum AppSection: String, CaseIterable, Identifiable {
    case overview = "Overview", people = "People", groups = "Groups"
    var id: String { rawValue }
    var symbol: String {
        switch self { case .overview: "chart.bar.xaxis"; case .people: "person.2"; case .groups: "bubble.left.and.bubble.right" }
    }
}

@MainActor @Observable
final class AppStore {
    var section: AppSection = .overview
    var selectedPersonID: String?
    var selectedGroupID: String?
    var peopleSelectionID: String?
    var groupSelectionID: String?
    var peopleSearch = ""
    var groupsSearch = ""
    var searchFocusRequest = 0
    var searchFocusSection: AppSection?
    var preset: DatePreset = .thisYear
    var customStart = Calendar.current.date(byAdding: .month, value: -1, to: .now)!
    var customEnd = Date.now
    var showImport = false
    var showDatabasePicker = false
    var showPrivacy = false
    var isImporting = false
    var isCalculating = false
    var isResolvingContacts = false
    var errorMessage: String?
    var contactsMessage: String?
    var contactsAccess: ContactAccessState = .notDetermined
    var contactsSetupDismissed = false
    var showImportNotes = false
    var importNotesDismissed = false
    var exclusionChange: ExclusionChange?
    var dataset: MessageDataset? {
        didSet { engine = nil; rebuildPhotoLookup() }
    }
    var isDemo = false
    var overviewReport: StatisticsReport?
    var people: [PersonStatistics] = []
    var groups: [GroupStatistics] = []
    var range: DateRange?
    var calendar: Calendar
    var excludedPersonIDs: Set<String>
    var excludedConversationIDs: Set<String>
    var localLabels: [String: String]
    var localGroupLabels: [String: String]
    private var importURL: URL?
    private var revision = 0
    private var sourceGeneration = 0
    private var calculation: Task<Void, Never>?
    private var calculationWorker: Task<StatisticsSummary?, Never>?
    private var detailCalculations: [StatisticsScope: Task<Void, Never>] = [:]
    private var detailWorkers: [StatisticsScope: Task<StatisticsReport?, Never>] = [:]
    private var detailReports: [StatisticsScope: StatisticsReport] = [:]
    private var importWorker: Task<MessageDataset, Error>?
    private var wordSearchWorkers: [UUID: Task<WordSearchResult, Error>] = [:]
    private var engine: StatisticsEngine?
    private var originalNames: [String: String] = [:]
    private var originalGroupNames: [String: String] = [:]
    private var contactNames: [String: String] = [:]
    private var contactThumbnails: [String: Data] = [:] {
        didSet { rebuildPhotoLookup() }
    }
    private var contactPhotosByPersonID: [String: Data] = [:]
    private let defaults: UserDefaults
    private let contactsAuthorized: @Sendable () -> Bool
    private let contactLookup: @Sendable ([String], Bool) async throws -> ContactResolution
    private let statisticsCalculator: any StatisticsCalculating
    private let messageLoader: @Sendable (URL, Bool) async throws -> MessageDataset
    private let contactAccessStatus: @Sendable () -> ContactAccessState

    init(defaults: UserDefaults = .standard,
         contactsAuthorized: @escaping @Sendable () -> Bool = { ContactResolver.isAuthorized },
         contactLookup: @escaping @Sendable ([String], Bool) async throws -> ContactResolution = { addresses, requestAccess in
             try await ContactResolver.names(for: addresses, requestAccess: requestAccess)
         },
         statisticsCalculator: any StatisticsCalculating = LocalStatisticsCalculator(),
         messageLoader: @escaping @Sendable (URL, Bool) async throws -> MessageDataset = { url, analyzeEmojis in
             try MessagesImporter().load(from: url, analyzeEmojis: analyzeEmojis)
         },
         contactAccessStatus: @escaping @Sendable () -> ContactAccessState = { .current }) {
        self.defaults = defaults
        self.contactsAuthorized = contactsAuthorized
        self.contactLookup = contactLookup
        self.statisticsCalculator = statisticsCalculator
        self.messageLoader = messageLoader
        self.contactAccessStatus = contactAccessStatus
        self.contactsAccess = contactsAuthorized() ? .authorized : contactAccessStatus()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        calendar.firstWeekday = 2
        self.calendar = calendar
        excludedPersonIDs = Set(defaults.stringArray(forKey: "excludedPeople") ?? [])
        excludedConversationIDs = Set(defaults.stringArray(forKey: "excludedConversations") ?? [])
        localLabels = defaults.dictionary(forKey: "localLabels") as? [String: String] ?? [:]
        localGroupLabels = defaults.dictionary(forKey: "localGroupLabels") as? [String: String] ?? [:]
    }

    var scope: StatisticsScope {
        if section == .people, let selectedPersonID { return .person(selectedPersonID) }
        if section == .groups, let selectedGroupID { return .group(selectedGroupID) }
        return .all
    }

    var report: StatisticsReport? { report(for: scope) }
    var wordSearchRevision: Int { revision }

    func report(for scope: StatisticsScope) -> StatisticsReport? {
        scope == .all ? overviewReport : detailReports[scope]
    }

    /// Contacts thumbnails stay in memory and follow the imported address, independently of local labels.
    func contactPhoto(for personID: String) -> Data? {
        isDemo ? nil : contactPhotosByPersonID[personID]
    }

    var search: String {
        get {
            switch section { case .people: peopleSearch; case .groups: groupsSearch; case .overview: "" }
        }
        set {
            switch section { case .people: peopleSearch = newValue; case .groups: groupsSearch = newValue; case .overview: break }
        }
    }

    var canGoBack: Bool { scope != .all }

    var selectedPerson: Person? { dataset?.people.first { $0.id == selectedPersonID } }
    var selectedGroup: Conversation? { dataset?.conversations.first { $0.id == selectedGroupID } }
    var timezoneLabel: String { calendar.timeZone.identifier.replacingOccurrences(of: "_", with: " ") }
    var excludedCount: Int { excludedPersonIDs.count + excludedConversationIDs.count }
    var importStatus: String? {
        guard isImporting else { return nil }
        if importWorker == nil { return "Preparing import…" }
        return preparingDemo ? "Preparing sample data…" : "Reading messages…"
    }
    private var preparingDemo = false
    var sourceDescription: String? {
        guard let importURL else { return isDemo ? "Sample data" : nil }
        return importURL.standardizedFileURL == URL.messagesDatabase.standardizedFileURL ? "Messages on this Mac" : importURL.lastPathComponent
    }
    var sourcePath: String? { importURL?.path }
    var importNotes: [String] {
        guard !isDemo else { return [] }
        return dataset?.warnings.filter { !$0.hasPrefix("Only history available on this Mac is included.") } ?? []
    }
    var canOfferContactsSetup: Bool {
        dataset != nil && !isDemo && !contactsSetupDismissed && contactsAccess != .authorized
    }
    var contactsActionTitle: String {
        switch contactsAccess {
        case .authorized: "Refresh names & photos"
        case .notDetermined: "Enable Contacts"
        case .denied, .restricted: "Open Contacts Settings"
        }
    }
    func refreshContactsAccess(loadNewlyAuthorized: Bool = true) {
        let previous = contactsAccess
        contactsAccess = contactsAuthorized() ? .authorized : contactAccessStatus()
        if loadNewlyAuthorized, previous != .authorized, contactsAccess == .authorized,
           dataset != nil, !isDemo, !isImporting, !isResolvingContacts {
            let generation = sourceGeneration
            Task {
                guard generation == sourceGeneration else { return }
                await resolveContacts(requestAccess: false)
            }
        }
    }
    var periodDescription: String? {
        guard let range else { return nil }
        let formatter = DateIntervalFormatter()
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .medium; formatter.timeStyle = .none
        return formatter.string(from: range.start, to: range.end.addingTimeInterval(-1))
    }

    func navigate(to section: AppSection) {
        if self.section != section { searchFocusSection = nil }
        self.section = section
        ensureDetailReport(for: scope)
        updateCalculatingState()
    }

    func openPerson(_ id: String) {
        guard dataset?.people.contains(where: { $0.id == id }) == true else { return }
        peopleSelectionID = id; selectedPersonID = id
        navigate(to: .people)
    }

    func openGroup(_ id: String) {
        guard dataset?.conversations.contains(where: { $0.id == id && $0.isGroup }) == true else { return }
        groupSelectionID = id; selectedGroupID = id
        navigate(to: .groups)
    }

    func goBack() {
        switch section {
        case .people: selectedPersonID = nil
        case .groups: selectedGroupID = nil
        case .overview: break
        }
        updateCalculatingState()
    }

    func focusSearch() {
        guard section != .overview else { return }
        goBack()
        searchFocusSection = section
        searchFocusRequest += 1
    }

    func loadDemo() {
        guard !isImporting else { return }
        cancelWordSearches()
        isImporting = true
        preparingDemo = true
        sourceGeneration += 1
        isResolvingContacts = false
        let generation = sourceGeneration
        let calendar = calendar
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return DemoData.make(calendar: calendar)
        }
        importWorker = worker
        Task {
            defer { if generation == sourceGeneration { isImporting = false; importWorker = nil } }
            guard let sample = try? await worker.value, generation == sourceGeneration else { return }
            dataset = sample; isDemo = true; importURL = nil; showImport = false
            exclusionChange = nil; showImportNotes = false; importNotesDismissed = false
            excludedPersonIDs = []; excludedConversationIDs = []; localLabels = [:]; localGroupLabels = [:]
            contactNames = [:]; contactThumbnails = [:]; contactsMessage = nil
            originalNames = Dictionary(sample.people.compactMap { person in person.displayName.map { (person.id, $0) } }, uniquingKeysWith: { first, _ in first })
            originalGroupNames = Dictionary(sample.conversations.filter(\.isGroup).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            resetBrowsingState()
            overviewReport = nil; people = []; groups = []
            preset = .thisYear
            refreshStatistics()
        }
    }

    /// Returns whether the database was read and is still the current dataset.
    @discardableResult
    func importMessages(from url: URL, analyzeEmojis: Bool? = nil) async -> Bool {
        guard !isImporting else { return false }
        cancelWordSearches()
        let sameSource = !isDemo && importURL?.standardizedFileURL == url.standardizedFileURL
        isImporting = true
        preparingDemo = false
        errorMessage = nil
        sourceGeneration += 1
        isResolvingContacts = false
        let generation = sourceGeneration
        defer { if generation == sourceGeneration { isImporting = false; importWorker = nil } }
        do {
            let loader = messageLoader
            // Refresh preserves the completed import's choice. A cancelled import dialog
            // and sample data never enable text analysis for a later real import.
            let includeEmojis = analyzeEmojis ?? (!isDemo && dataset?.emojiAnalysisEnabled == true)
            let worker = Task.detached(priority: .userInitiated) {
                try await loader(url, includeEmojis)
            }
            importWorker = worker
            let imported = try await worker.value
            guard generation == sourceGeneration else { return false }
            if isDemo {
                excludedPersonIDs = Set(defaults.stringArray(forKey: "excludedPeople") ?? [])
                excludedConversationIDs = Set(defaults.stringArray(forKey: "excludedConversations") ?? [])
                localLabels = defaults.dictionary(forKey: "localLabels") as? [String: String] ?? [:]
                localGroupLabels = defaults.dictionary(forKey: "localGroupLabels") as? [String: String] ?? [:]
                contactNames = [:]; contactThumbnails = [:]; contactsMessage = nil
            }
            dataset = imported; isDemo = false; importURL = url
            exclusionChange = nil; showImportNotes = false; importNotesDismissed = false
            if !sameSource { contactsSetupDismissed = false }
            originalNames = [:]
            originalGroupNames = Dictionary(imported.conversations.filter(\.isGroup).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            // Permission and address-book contents may have changed since the last import.
            contactNames = [:]; contactThumbnails = [:]; contactsMessage = nil
            if sameSource { reconcileBrowsingState() }
            else {
                resetBrowsingState()
                overviewReport = nil; people = []; groups = []
            }
            applyNames(); showImport = false; refreshStatistics()
            // The read has committed. Subsequent calculation and optional Contacts refresh
            // are separate stages; Cancel only applies before replacing the dataset.
            importWorker = nil; isImporting = false
            refreshContactsAccess(loadNewlyAuthorized: false)
            if contactsAuthorized() { await resolveContacts(requestAccess: false) }
            else { contactsMessage = nil }
            return generation == sourceGeneration
        } catch {
            if generation == sourceGeneration, !(error is CancellationError) { errorMessage = error.localizedDescription }
            return false
        }
    }

    @discardableResult
    func importDefaultMessages(analyzeEmojis: Bool? = nil) async -> Bool {
        await importMessages(from: .messagesDatabase, analyzeEmojis: analyzeEmojis)
    }

    func cancelImport() {
        guard isImporting else { return }
        sourceGeneration += 1
        importWorker?.cancel(); importWorker = nil
        isImporting = false; isResolvingContacts = false
        errorMessage = nil
    }

    func chooseDatabase() {
        showDatabasePicker = true
    }

    func reimport() {
        if isDemo { loadDemo() }
        else if let importURL { Task { await importMessages(from: importURL) } }
        else { showImport = true }
    }

    func countWord(_ word: String, for scope: StatisticsScope) async throws -> WordSearchResult {
        guard !isDemo, !isImporting, let importURL, let engine, let range else { throw CancellationError() }
        let revision = revision
        let generation = sourceGeneration
        let id = UUID()
        let worker = Task.detached(priority: .userInitiated) {
            let messages = engine.searchableMessages(for: scope, in: range)
            return try MessageWordSearch.count(word, in: messages, from: importURL)
        }
        wordSearchWorkers[id] = worker
        defer { wordSearchWorkers[id] = nil }
        return try await withTaskCancellationHandler {
            let result = try await worker.value
            try Task.checkCancellation()
            guard revision == self.revision, generation == sourceGeneration else { throw CancellationError() }
            return result
        } onCancel: {
            worker.cancel()
        }
    }

    private func cancelWordSearches() {
        for worker in wordSearchWorkers.values { worker.cancel() }
        wordSearchWorkers.removeAll()
    }

    func refreshStatistics() {
        guard let dataset else { return }
        cancelWordSearches()
        revision += 1
        let revision = revision
        cancelCalculations()
        isCalculating = true
        let calendar = calendar
        let range = preset.resolve(now: .now, availableDates: dataset.messages.map(\.date), customStart: customStart, customEnd: customEnd, calendar: calendar)
        self.range = range
        let input = StatisticsCalculationInput(dataset: dataset, calendar: calendar, range: range,
                                               excludedPeople: excludedPersonIDs, excludedConversations: excludedConversationIDs,
                                               cachedEngine: engine)
        let calculator = statisticsCalculator
        let worker = Task.detached(priority: .userInitiated) {
            await calculator.summary(for: input)
        }
        calculationWorker = worker
        calculation = Task {
            guard let result = await worker.value, !Task.isCancelled, revision == self.revision else { return }
            self.engine = result.engine
            self.overviewReport = result.overview
            self.people = result.people; self.groups = result.groups
            self.calculationWorker = nil; self.calculation = nil
            self.ensureDetailReport(for: self.scope)
            self.updateCalculatingState()
        }
    }

    private func ensureDetailReport(for scope: StatisticsScope) {
        guard scope != .all, detailReports[scope] == nil, detailCalculations[scope] == nil,
              calculation == nil, let engine, let range else { return }
        let revision = revision
        let calculator = statisticsCalculator
        let worker = Task.detached(priority: .userInitiated) {
            await calculator.report(for: scope, in: range, using: engine)
        }
        detailWorkers[scope] = worker
        detailCalculations[scope] = Task {
            guard let result = await worker.value, !Task.isCancelled, revision == self.revision else { return }
            // Cache by scope even if the user has since opened another person or section.
            self.detailReports[scope] = result
            self.detailWorkers[scope] = nil; self.detailCalculations[scope] = nil
            self.updateCalculatingState()
        }
    }

    private func updateCalculatingState() {
        isCalculating = calculation != nil || detailCalculations[scope] != nil
    }

    private func cancelCalculations() {
        calculation?.cancel(); calculationWorker?.cancel()
        calculation = nil; calculationWorker = nil
        for task in detailCalculations.values { task.cancel() }
        for worker in detailWorkers.values { worker.cancel() }
        detailCalculations.removeAll(); detailWorkers.removeAll(); detailReports.removeAll()
    }

    private func resetBrowsingState() {
        section = .overview
        selectedPersonID = nil; selectedGroupID = nil
        peopleSelectionID = nil; groupSelectionID = nil
        peopleSearch = ""; groupsSearch = ""
        searchFocusSection = nil
    }

    private func reconcileBrowsingState() {
        guard let dataset else { return }
        let peopleIDs = Set(dataset.people.map(\.id))
        let groupIDs = Set(dataset.conversations.filter(\.isGroup).map(\.id))
        if let selectedPersonID, !peopleIDs.contains(selectedPersonID) { self.selectedPersonID = nil }
        if let peopleSelectionID, !peopleIDs.contains(peopleSelectionID) { self.peopleSelectionID = nil }
        if let selectedGroupID, !groupIDs.contains(selectedGroupID) { self.selectedGroupID = nil }
        if let groupSelectionID, !groupIDs.contains(groupSelectionID) { self.groupSelectionID = nil }
    }

    func toggleExclusion(personID: String? = nil, conversationID: String? = nil) {
        if let personID {
            exclusionChange = ExclusionChange(personID: personID, conversationID: nil,
                                             name: dataset?.people.first { $0.id == personID }?.name ?? "Person",
                                             wasExcluded: excludedPersonIDs.contains(personID))
        } else if let conversationID {
            exclusionChange = ExclusionChange(personID: nil, conversationID: conversationID,
                                             name: dataset?.conversations.first { $0.id == conversationID }?.name ?? "Group",
                                             wasExcluded: excludedConversationIDs.contains(conversationID))
        }
        if let personID {
            if excludedPersonIDs.contains(personID) { excludedPersonIDs.remove(personID) }
            else { excludedPersonIDs.insert(personID) }
        }
        if let conversationID {
            if excludedConversationIDs.contains(conversationID) { excludedConversationIDs.remove(conversationID) }
            else { excludedConversationIDs.insert(conversationID) }
        }
        if !isDemo {
            defaults.set(Array(excludedPersonIDs), forKey: "excludedPeople")
            defaults.set(Array(excludedConversationIDs), forKey: "excludedConversations")
        }
        engine = nil; refreshStatistics()
    }

    func undoExclusion() {
        guard let change = exclusionChange else { return }
        if let id = change.personID {
            if change.wasExcluded { excludedPersonIDs.insert(id) } else { excludedPersonIDs.remove(id) }
        }
        if let id = change.conversationID {
            if change.wasExcluded { excludedConversationIDs.insert(id) } else { excludedConversationIDs.remove(id) }
        }
        exclusionChange = nil
        if !isDemo {
            defaults.set(Array(excludedPersonIDs), forKey: "excludedPeople")
            defaults.set(Array(excludedConversationIDs), forKey: "excludedConversations")
        }
        engine = nil; refreshStatistics()
    }

    func setLabel(_ label: String, for personID: String) {
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        localLabels[personID] = label.isEmpty ? nil : label
        if !isDemo { defaults.set(localLabels, forKey: "localLabels") }
        applyNames(); refreshStatistics()
    }

    func setGroupLabel(_ label: String, for conversationID: String) {
        guard let conversation = dataset?.conversations.first(where: { $0.id == conversationID && $0.isGroup }) else { return }
        if originalGroupNames[conversationID] == nil { originalGroupNames[conversationID] = conversation.name }
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        localGroupLabels[conversationID] = label.isEmpty ? nil : label
        if !isDemo { defaults.set(localGroupLabels, forKey: "localGroupLabels") }
        applyNames(); refreshStatistics()
    }

    func resolveContacts(requestAccess: Bool = true) async {
        // Manual lookups must not capture the previous dataset while an import is in flight.
        // The automatic, nonprompting lookup runs after the new dataset has been installed.
        guard !isDemo, let dataset, !isResolvingContacts, !isImporting || !requestAccess else { return }
        let generation = sourceGeneration
        let addresses = dataset.people.map(\.address)
        isResolvingContacts = true
        defer { if generation == sourceGeneration { isResolvingContacts = false; refreshContactsAccess(loadNewlyAuthorized: false) } }
        do {
            let result = try await contactLookup(addresses, requestAccess)
            guard generation == sourceGeneration else { return }
            contactNames = result.names; contactThumbnails = result.thumbnails
            applyNames(); refreshStatistics()
            let total = Set(addresses).count
            var message = "Matched names for \(result.names.count.formatted()) of \(total.formatted()) addresses."
            if !result.thumbnails.isEmpty {
                message += " Photos loaded: \(result.thumbnails.count.formatted())."
            }
            if result.ambiguousCount > 0 {
                message += " \(result.ambiguousCount.formatted()) addresses match multiple contacts."
            }
            contactsMessage = message
        } catch {
            if generation == sourceGeneration {
                contactNames = [:]; contactThumbnails = [:]; applyNames(); refreshStatistics()
                contactsMessage = "Couldn’t load contact names and photos. Check Contacts access in System Settings, then try again."
            }
        }
    }

    private func applyNames() {
        guard var data = dataset else { return }
        for index in data.people.indices {
            let person = data.people[index]
            if let name = localLabels[person.id] ?? contactNames[person.address] {
                data.people[index].displayName = name
            } else { data.people[index].displayName = originalNames[person.id] }
        }
        let peopleByID = Dictionary(data.people.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for index in data.conversations.indices {
            let conversation = data.conversations[index]
            guard conversation.isGroup else { continue }
            if let label = localGroupLabels[conversation.id] {
                data.conversations[index].name = label
            } else if conversation.nameSource == .participants {
                let names = conversation.participantIDs.compactMap { peopleByID[$0]?.name }
                data.conversations[index].name = names.isEmpty ? "Unnamed group" : names.joined(separator: ", ")
            } else if let original = originalGroupNames[conversation.id] {
                data.conversations[index].name = original
            }
        }
        dataset = data; engine = nil
    }

    private func rebuildPhotoLookup() {
        guard let dataset else { contactPhotosByPersonID = [:]; return }
        contactPhotosByPersonID = Dictionary(dataset.people.compactMap { person in
            contactThumbnails[person.address].map { (person.id, $0) }
        }, uniquingKeysWith: { first, _ in first })
    }

    func forgetData() {
        revision += 1; sourceGeneration += 1
        cancelWordSearches()
        cancelCalculations(); importWorker?.cancel()
        importWorker = nil; engine = nil
        dataset = nil; overviewReport = nil; people = []; groups = []; range = nil
        importURL = nil; contactNames = [:]; contactThumbnails = [:]; localLabels = [:]; originalNames = [:]; contactsMessage = nil
        localGroupLabels = [:]; originalGroupNames = [:]; exclusionChange = nil
        showImportNotes = false; importNotesDismissed = false; contactsSetupDismissed = false
        excludedPersonIDs = []; excludedConversationIDs = []
        resetBrowsingState()
        isDemo = false; isCalculating = false
        isImporting = false; isResolvingContacts = false
        for key in ["localLabels", "localGroupLabels", "excludedPeople", "excludedConversations"] { defaults.removeObject(forKey: key) }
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

protocol StatisticsCalculating: Sendable {
    func summary(for input: StatisticsCalculationInput) async -> StatisticsSummary?
    func report(for scope: StatisticsScope, in range: DateRange, using engine: StatisticsEngine) async -> StatisticsReport?
}

struct LocalStatisticsCalculator: StatisticsCalculating {
    func summary(for input: StatisticsCalculationInput) async -> StatisticsSummary? {
        guard !Task.isCancelled else { return nil }
        let engine = input.cachedEngine ?? StatisticsEngine(dataset: input.dataset, excludedPersonIDs: input.excludedPeople,
                                                             excludedConversationIDs: input.excludedConversations, calendar: input.calendar)
        guard !Task.isCancelled else { return nil }
        let overview = engine.report(in: input.range)
        guard !Task.isCancelled else { return nil }
        let people = engine.people(in: input.range)
        let groups = engine.groups(in: input.range)
        guard !Task.isCancelled else { return nil }
        return StatisticsSummary(engine: engine, overview: overview, people: people, groups: groups)
    }

    func report(for scope: StatisticsScope, in range: DateRange, using engine: StatisticsEngine) async -> StatisticsReport? {
        guard !Task.isCancelled else { return nil }
        let report = engine.report(for: scope, in: range)
        return Task.isCancelled ? nil : report
    }
}
