import Contacts
import Foundation
import Observation

enum MessagesAccessStep: Equatable, Sendable {
    case chooseFolder, wrongFolder, settings, waiting
}

enum OnboardingStep: Equatable, Sendable {
    /// The first access check has not come back yet.
    case launching
    case welcome
    case messagesAccess(MessagesAccessStep)
    case missingDatabase
    /// The short success moment after access appears.
    case accessGranted
    case contacts
    case importing
    /// Onboarding is off screen and the app shows its data.
    case finished
}

enum OnboardingEvent: Equatable, Sendable {
    /// The result of opening the Messages database.
    case access(MessagesAccess)
    case wrongFolder
    case folderDenied
    case settingsOpened
    case back
    case celebrationEnded
    case contactsAnswered
    /// Sample data, a database file, or Messages started loading.
    case loadStarted(DataSource)
    case loadFinished(succeeded: Bool)
    case dataCleared
}

/// The onboarding state machine. Every transition lives in `send`.
struct OnboardingFlow: Equatable, Sendable {
    enum Effect: Equatable, Sendable { case importMessages }
    /// Back returns to the welcome screen, Cancel to the data onboarding covers.
    enum Exit: Equatable, Sendable { case back, cancel }

    private(set) var step: OnboardingStep = .launching
    /// The Contacts question is still due. It is asked once, ever.
    private(set) var asksContacts: Bool
    /// The app has data to return to, so leaving a step lands on `.finished` instead of `.welcome`.
    private(set) var hasData = false
    private(set) var isLoading = false

    init(asksContacts: Bool) { self.asksContacts = asksContacts }

    #if DEBUG
    init(pinnedAt step: OnboardingStep) {
        self.init(asksContacts: step == .contacts)
        self.step = step
    }
    #endif

    @discardableResult
    mutating func send(_ event: OnboardingEvent) -> Effect? {
        switch (step, event) {
        case (.messagesAccess, .access(.granted)):
            step = .accessGranted
            isLoading = true
            return .importMessages
        case (.launching, .access(.granted)), (.welcome, .access(.granted)):
            isLoading = true
            step = afterAccess
            return .importMessages
        case (.launching, .access(.denied)):
            step = .welcome
        case (.welcome, .access(.denied)), (.finished, .access(.denied)):
            step = .messagesAccess(.chooseFolder)
        case (.messagesAccess, .folderDenied):
            step = .messagesAccess(.settings)
        case (.messagesAccess, .wrongFolder):
            step = .messagesAccess(.wrongFolder)
        case (.launching, .access(.missing)), (.welcome, .access(.missing)), (.finished, .access(.missing)),
             (.messagesAccess, .access(.missing)):
            step = .missingDatabase
        case (.messagesAccess, .settingsOpened):
            step = .messagesAccess(.waiting)
        case (_, .back) where exit != nil:
            step = home
        case (.accessGranted, .celebrationEnded):
            step = afterAccess
        case (.contacts, .contactsAnswered):
            asksContacts = false
            step = afterAccess
        case (_, .loadStarted(let source)):
            isLoading = true
            // Real messages bring the Contacts question first while it is due. Sample people aren't in Contacts.
            step = source == .sample ? .importing : afterAccess
        case (_, .loadFinished(succeeded: true)):
            isLoading = false
            hasData = true
            // The success moment and the Contacts question end on their own events.
            if step != .accessGranted, step != .contacts { step = .finished }
        case (_, .loadFinished(succeeded: false)):
            isLoading = false
            step = home
        case (_, .dataCleared):
            hasData = false
            isLoading = false
            step = .welcome
        default:
            break
        }
        return nil
    }

    /// How the user leaves the current step. With no data behind it, the missing-database step has nowhere to go back to.
    var exit: Exit? {
        switch step {
        case .messagesAccess: hasData ? .cancel : .back
        case .missingDatabase: hasData ? .cancel : nil
        default: nil
        }
    }

    private var afterAccess: OnboardingStep { asksContacts ? .contacts : isLoading ? .importing : home }
    private var home: OnboardingStep { hasData ? .finished : .welcome }
}

/// Runs the flow against the real app: checks access, polls, shows the helper, and starts imports.
@MainActor @Observable
final class OnboardingModel {
    private(set) var flow: OnboardingFlow
    var step: OnboardingStep { flow.step }
    /// The Contacts answer is on its way, so the system request can't fire twice.
    private(set) var isAnsweringContacts = false

    let store: AppStore
    let access: MessagesAccessController
    private let defaults: UserDefaults
    private let requestContacts: @Sendable () async -> Void
    private let helper: MessagesAccessHelper?
    private var polling: Task<Void, Never>?
    /// A step forced for screenshots stays put: nothing polls or imports behind it.
    private var isPinned = false

    private static let contactsAnsweredKey = "onboardingContactsAnswered"

    init(store: AppStore, access: MessagesAccessController = MessagesAccessController(),
         helper: MessagesAccessHelper? = MessagesAccessHelper(), defaults: UserDefaults = .standard,
         requestContacts: @escaping @Sendable () async -> Void = { _ = try? await CNContactStore().requestAccess(for: .contacts) }) {
        self.store = store
        self.access = access
        self.helper = helper
        self.defaults = defaults
        self.requestContacts = requestContacts
        flow = OnboardingFlow(asksContacts: store.contactAccess == .notDetermined
                              && !defaults.bool(forKey: Self.contactsAnsweredKey))
    }

    /// Launch. With access the import starts right away, otherwise the welcome screen shows.
    func start(arguments: [String] = CommandLine.arguments) {
        guard step == .launching else { return }
        #if DEBUG
        if let pinned = OnboardingStep.pinned(by: defaults) {
            isPinned = true
            flow = OnboardingFlow(pinnedAt: pinned)
            if pinned == .messagesAccess(.waiting) { helper?.show(access: access) }
            return
        }
        #endif
        if arguments.contains("--demo") { loadSample() } else { checkAccess() }
    }

    func checkAccess() { send(.access(access.check())) }

    func chooseFolder() async {
        let folder = access.databaseURL.deletingLastPathComponent()
        guard let selection = await access.chooseFolder(folder), case .messagesAccess = step else { return }
        guard selection.standardizedFileURL.path == folder.standardizedFileURL.path else {
            send(.wrongFolder)
            return
        }
        let result = access.check()
        send(result == .denied ? .folderDenied : .access(result))
    }

    /// Also brings back a helper the user closed.
    func openSettings() {
        access.openSettings()
        send(.settingsOpened)
        helper?.show(access: access)
    }

    func back() { send(.back) }

    func answerContacts(use: Bool) async {
        guard !isAnsweringContacts else { return }
        isAnsweringContacts = true
        defer { isAnsweringContacts = false }
        if use {
            await requestContacts()
            store.refreshContactAccess()
        }
        defaults.set(true, forKey: Self.contactsAnsweredKey)
        send(.contactsAnswered)
    }

    func loadSample() {
        send(.loadStarted(.sample))
        Task { await store.load(.sample) }
    }

    func openDatabase(_ url: URL) async {
        await load(.database(url))
    }

    /// The app's route to Messages on this Mac. Without access it leads into the access step.
    func importMessages() async {
        let result = access.check()
        if result == .granted {
            await load(.database(access.databaseURL))
        } else {
            send(.access(result))
        }
    }

    /// Inside the app the current data stays on screen while real messages load, unless the Contacts question is due.
    private func load(_ source: DataSource) async {
        if step != .finished || flow.asksContacts { send(.loadStarted(source)) }
        send(.loadFinished(succeeded: await store.load(source)))
    }

    /// The store gained or lost its dataset, whoever caused it.
    func datasetChanged(hasData: Bool) {
        send(hasData ? .loadFinished(succeeded: true) : .dataCleared)
    }

    private func send(_ event: OnboardingEvent) {
        let previous = step
        let effect = flow.send(event)
        if step != previous { stepChanged() }
        if effect == .importMessages {
            Task { send(.loadFinished(succeeded: await store.load(.database(access.databaseURL)))) }
        }
    }

    private func stepChanged() {
        if step == .messagesAccess(.waiting) {
            startPolling()
        } else {
            polling?.cancel()
            polling = nil
            helper?.close()
        }
        if step == .accessGranted {
            access.bringToFront()
            Task {
                try? await Task.sleep(for: .seconds(1.6))
                send(.celebrationEnded)
            }
        }
    }

    private func startPolling() {
        guard polling == nil, !isPinned else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                helper?.follow()
                checkAccess()
            }
        }
    }
}

#if DEBUG
extension OnboardingStep {
    /// `-RecountOnboardingStep <name>` on the command line forces a step for screenshots.
    static func pinned(by defaults: UserDefaults) -> OnboardingStep? {
        switch defaults.string(forKey: "RecountOnboardingStep") {
        case "welcome": .welcome
        case "messagesAccess": .messagesAccess(.chooseFolder)
        case "messagesAccessSettings": .messagesAccess(.settings)
        case "messagesAccessHelper": .messagesAccess(.waiting)
        case "missingDatabase": .missingDatabase
        case "accessGranted": .accessGranted
        case "contacts": .contacts
        case "importing": .importing
        default: nil
        }
    }
}
#endif
