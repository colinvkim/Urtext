import Contacts
import Foundation
import Observation

enum MessagesAccessStep: Equatable, Sendable {
    case chooseFolder, wrongFolder, settings, waiting
}

enum OnboardingStep: Equatable, Sendable {
    case launching
    case welcome
    case messagesAccess(MessagesAccessStep)
    case missingDatabase
    case accessGranted
    case contacts
    case importing
    case finished
}

enum OnboardingEvent: Equatable, Sendable {
    case access(MessagesAccess)
    case wrongFolder
    case folderDenied
    case settingsOpened
    case back
    case celebrationEnded
    case contactsAnswered
    case database(ImportEvent)
    case restarted(asksContacts: Bool)
}

struct OnboardingFlow: Equatable, Sendable {
    enum Effect: Equatable, Sendable { case importMessages }
    /// Back returns to the welcome screen, Cancel to the data onboarding covers.
    enum Exit: Equatable, Sendable { case back, cancel }

    private(set) var step: OnboardingStep = .launching
    /// The Contacts question is still due. It is asked once, unless the user repeats onboarding.
    private(set) var asksContacts: Bool

    init(asksContacts: Bool) { self.asksContacts = asksContacts }

    #if DEBUG
    init(pinnedAt step: OnboardingStep) {
        self.init(asksContacts: step == .contacts)
        self.step = step
    }
    #endif

    @discardableResult
    mutating func send(_ event: OnboardingEvent, hasData: Bool, isLoading: Bool) -> Effect? {
        let home: OnboardingStep = hasData ? .finished : .welcome
        let afterImport: OnboardingStep = isLoading ? .importing : home
        switch (step, event) {
        case (.messagesAccess, .access(.granted)):
            step = .accessGranted
            return .importMessages
        case (.finished, .restarted(let asksContacts)) where !isLoading:
            self.asksContacts = asksContacts
            step = .welcome
        case (.welcome, .access(.granted)) where hasData:
            // Only a repeat has data behind the welcome screen. It shows the folder step even though access is there.
            step = .messagesAccess(.chooseFolder)
        case (.launching, .access(.granted)), (.welcome, .access(.granted)):
            step = asksContacts ? .contacts : .importing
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
        case (_, .back) where exit(hasData: hasData) != nil:
            step = home
        case (.accessGranted, .celebrationEnded):
            step = asksContacts ? .contacts : afterImport
        case (.contacts, .contactsAnswered):
            asksContacts = false
            step = afterImport
        case (_, .database(.started)):
            // Refreshes and database switches keep the current report visible.
            if step != .finished, step != .accessGranted { step = asksContacts ? .contacts : .importing }
        case (_, .database(.finished(succeeded: true))):
            // The success moment and the Contacts question end on their own events.
            if step != .accessGranted, step != .contacts { step = home }
        case (_, .database(.finished(succeeded: false))):
            step = home
        case (_, .database(.cleared)):
            step = .welcome
        default:
            break
        }
        return nil
    }

    func exit(hasData: Bool) -> Exit? {
        switch step {
        case .messagesAccess: hasData ? .cancel : .back
        case .missingDatabase: hasData ? .cancel : nil
        default: nil
        }
    }
}

@MainActor @Observable
final class OnboardingModel {
    private var flow: OnboardingFlow
    var step: OnboardingStep { flow.step }
    var exit: OnboardingFlow.Exit? { flow.exit(hasData: store.dataset != nil) }
    private(set) var isAnsweringContacts = false

    let store: AppStore
    let access: MessagesAccessController
    private let defaults: UserDefaults
    private let requestContacts: @Sendable () async -> Void
    private let helper: MessagesAccessHelper?
    private var stepTask: Task<Void, Never>?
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
        // Store transitions are synchronous, even with no window open. A cancelled reader
        // cannot deliver a second completion when it eventually returns.
        store.onImport = { [weak self] event in self?.send(.database(event)) }
    }

    func start() {
        guard step == .launching else { return }
        #if DEBUG
        if let pinned = OnboardingStep.pinned(by: defaults) {
            isPinned = true
            flow = OnboardingFlow(pinnedAt: pinned)
            if pinned == .messagesAccess(.waiting) { helper?.show(access: access) }
            return
        }
        #endif
        checkAccess()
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

    /// Shows onboarding again over the current data. Contacts comes up only while macOS has no answer.
    func restart() { send(.restarted(asksContacts: store.contactAccess == .notDetermined)) }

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

    func openDatabase(_ url: URL) async {
        await store.load(url)
    }

    func importMessages() async {
        let result = access.check()
        if result == .granted {
            await openDatabase(access.databaseURL)
        } else {
            send(.access(result))
        }
    }

    private func send(_ event: OnboardingEvent) {
        let previous = step
        let effect = flow.send(event, hasData: store.dataset != nil, isLoading: store.isImporting)
        if step != previous { stepChanged() }
        if effect == .importMessages { store.startLoading(access.databaseURL) }
    }

    private func stepChanged() {
        stepTask?.cancel()
        stepTask = nil
        if step == .messagesAccess(.waiting) {
            startPolling()
        } else {
            helper?.close()
        }
        if step == .accessGranted {
            access.bringToFront()
            stepTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(1.6)) } catch { return }
                self?.send(.celebrationEnded)
            }
        }
    }

    private func startPolling() {
        guard !isPinned else { return }
        stepTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                helper?.follow()
                checkAccess()
            }
        }
    }
}
