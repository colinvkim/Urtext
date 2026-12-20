import AppKit
import CSQLite
import Foundation
import Synchronization
import Testing
import UniformTypeIdentifiers
import RecountCore
@testable import RecountApp

@Suite("Onboarding flow")
struct OnboardingFlowTests {
    /// Supplies the store inputs to the pure state machine without loading any files.
    private struct Journey: Equatable {
        var flow: OnboardingFlow
        var hasData = false
        var isLoading = false
        var step: OnboardingStep { flow.step }
        var exit: OnboardingFlow.Exit? { flow.exit(hasData: hasData) }

        init(asksContacts: Bool) { flow = OnboardingFlow(asksContacts: asksContacts) }

        @discardableResult
        mutating func send(_ event: OnboardingEvent) -> OnboardingFlow.Effect? {
            switch event {
            case .database(.started): isLoading = true
            case .database(.finished(let succeeded)):
                isLoading = false
                if succeeded { hasData = true }
            case .database(.cleared): hasData = false; isLoading = false
            default: break
            }
            let effect = flow.send(event, hasData: hasData, isLoading: isLoading)
            if effect == .importMessages { isLoading = true }
            return effect
        }
    }

    /// Sends events in order and returns the flow, so each test reads as one user journey.
    private func flow(asksContacts: Bool = false, _ events: OnboardingEvent...) -> Journey {
        var flow = Journey(asksContacts: asksContacts)
        for event in events { flow.send(event) }
        return flow
    }

    @Test("Getting started without Messages access leads through Settings to the success moment")
    func messagesAccessJourney() {
        var flow = flow(.access(.denied), .access(.denied))
        #expect(flow.step == .messagesAccess(.chooseFolder))
        #expect(flow.exit == .back)
        flow.send(.folderDenied)
        #expect(flow.step == .messagesAccess(.settings))
        flow.send(.settingsOpened)
        #expect(flow.step == .messagesAccess(.waiting))
        #expect(flow.send(.access(.denied)) == nil)
        #expect(flow.step == .messagesAccess(.waiting))
        #expect(flow.send(.access(.granted)) == .importMessages)
        #expect(flow.step == .accessGranted)
        flow.send(.celebrationEnded)
        #expect(flow.step == .importing)
        flow.send(.database(.finished(succeeded: true)))
        #expect(flow.step == .finished)
    }

    @Test("The success moment stays up even when the import finishes first")
    func successMomentOutlastsAFastImport() {
        var flow = flow(.access(.denied), .access(.denied), .access(.granted), .database(.finished(succeeded: true)))
        #expect(flow.step == .accessGranted)
        flow.send(.celebrationEnded)
        #expect(flow.step == .finished)
    }

    @Test("A Mac with no Messages database stays on its step until a file opens")
    func missingDatabase() {
        var flow = flow(.access(.missing))
        #expect(flow.exit == nil)
        flow.send(.back)
        #expect(flow.step == .missingDatabase)
        flow.send(.database(.started))
        #expect(flow.step == .importing)
        flow.send(.database(.finished(succeeded: true)))
        #expect(flow.step == .finished)
    }

    @Test("The Contacts question never holds up the import")
    func contactsWhileImporting() {
        var flow = Journey(asksContacts: true)
        #expect(flow.send(.access(.granted)) == .importMessages)
        #expect(flow.step == .contacts)
        flow.send(.contactsAnswered)
        #expect(flow.step == .importing)
        flow.send(.database(.finished(succeeded: true)))
        #expect(flow.step == .finished)
    }

    @Test("The Contacts question waits for its answer when the import finishes first")
    func contactsAfterImport() {
        var flow = flow(asksContacts: true, .access(.granted), .database(.finished(succeeded: true)))
        #expect(flow.step == .contacts)
        flow.send(.contactsAnswered)
        #expect(flow.step == .finished)
    }

    @Test("The Contacts question follows the success moment and is asked once")
    func contactsAfterGrant() {
        var flow = flow(asksContacts: true, .access(.denied), .access(.denied), .access(.granted), .celebrationEnded)
        #expect(flow.step == .contacts)
        flow.send(.contactsAnswered)
        flow.send(.database(.finished(succeeded: true)))
        flow.send(.database(.cleared))
        #expect(flow.step == .welcome)
        flow.send(.access(.granted))
        #expect(flow.step == .importing)
    }

    @Test("A database file asks the Contacts question before it shows")
    func contactsBeforeDatabaseFile() {
        var flow = flow(asksContacts: true, .access(.missing), .database(.started))
        #expect(flow.step == .contacts)
        flow.send(.contactsAnswered)
        #expect(flow.step == .importing)
        flow.send(.database(.finished(succeeded: true)))
        #expect(flow.step == .finished)
    }

    @Test("A failed import returns to the welcome screen", arguments: [false, true])
    func failedImport(asksContacts: Bool) {
        let flow = flow(asksContacts: asksContacts, .access(.granted), .database(.finished(succeeded: false)))
        #expect(flow.step == .welcome)
    }

    @Test("Asking for Messages from inside the app detours through Messages access and returns to the app")
    func detourFromTheApp() {
        var flow = flow(.access(.denied), .database(.started), .database(.finished(succeeded: true)), .access(.denied))
        #expect(flow.step == .messagesAccess(.chooseFolder))
        #expect(flow.exit == .cancel)
        flow.send(.back)
        #expect(flow.step == .finished)

        flow.send(.access(.denied))
        #expect(flow.send(.access(.granted)) == .importMessages)
        flow.send(.celebrationEnded)
        #expect(flow.step == .importing)
        flow.send(.database(.finished(succeeded: false)))
        #expect(flow.step == .finished)
    }

    @Test("Asking for Messages from inside the app on a Mac without them can cancel back to the app")
    func missingDatabaseOverData() {
        var flow = flow(.access(.missing), .database(.started), .database(.finished(succeeded: true)), .access(.missing))
        #expect(flow.step == .missingDatabase)
        #expect(flow.exit == .cancel)
        flow.send(.back)
        #expect(flow.step == .finished)
    }

    @Test("Repeating onboarding shows the folder step even with access, then returns to the data")
    func repeatOnboarding() {
        var flow = flow(.access(.granted), .database(.finished(succeeded: true)), .restarted(asksContacts: true))
        #expect(flow.step == .welcome)
        #expect(flow.exit == nil)
        #expect(flow.send(.access(.granted)) == nil)
        #expect(flow.step == .messagesAccess(.chooseFolder))
        #expect(flow.send(.access(.granted)) == .importMessages)
        #expect(flow.step == .accessGranted)
        flow.send(.celebrationEnded)
        #expect(flow.step == .contacts)
        flow.send(.contactsAnswered)
        #expect(flow.step == .importing)
        flow.send(.database(.finished(succeeded: true)))
        #expect(flow.step == .finished)
    }

    @Test("Data that arrives another way ends onboarding")
    func dataFromElsewhere() {
        let flow = flow(.access(.denied), .access(.denied), .database(.finished(succeeded: true)))
        #expect(flow.step == .finished)
    }

    @Test("A late timer or access check changes nothing once the step has moved on")
    func staleEvents() {
        var flow = flow(asksContacts: true, .access(.granted), .database(.finished(succeeded: true)), .contactsAnswered)
        let finished = flow
        #expect(finished.step == .finished)
        for event in [OnboardingEvent.access(.granted), .celebrationEnded, .settingsOpened, .contactsAnswered, .back] {
            #expect(flow.send(event) == nil)
            #expect(flow == finished)
        }
    }
}

/// Writes the smallest database the access check can read: SQLite with a `message` table.
func writeMessagesDatabase(to url: URL) throws { try writeMessagesDatabase(to: url, messages: 1) }

func writeMessagesDatabase(to url: URL, messages: Int) throws {
    var database: OpaquePointer?
    defer { sqlite3_close(database) }
    try #require(sqlite3_open(url.path, &database) == SQLITE_OK)
    try #require(sqlite3_exec(database, "CREATE TABLE message (ROWID INTEGER PRIMARY KEY)", nil, nil, nil) == SQLITE_OK)
    for _ in 0..<messages {
        try #require(sqlite3_exec(database, "INSERT INTO message DEFAULT VALUES", nil, nil, nil) == SQLITE_OK)
    }
}

@Suite("Messages access")
@MainActor
struct MessagesAccessTests {
    private func temporaryFile(permissions: Int, write: (URL) throws -> Void = writeMessagesDatabase) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "recount-access-\(UUID().uuidString).db")
        try write(url)
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
        return url
    }

    @Test("A database SQLite can query means access is granted, with or without messages", arguments: [0, 1])
    func readableDatabase(messages: Int) throws {
        let url = try temporaryFile(permissions: 0o644) { try writeMessagesDatabase(to: $0, messages: messages) }
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(MessagesAccessController(databaseURL: url).check() == .granted)
    }

    @Test("A database another app has locked isn't reported as missing permission")
    func lockedDatabase() throws {
        let url = try temporaryFile(permissions: 0o644)
        defer { try? FileManager.default.removeItem(at: url) }
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        try #require(sqlite3_open(url.path, &database) == SQLITE_OK)
        try #require(sqlite3_exec(database, "BEGIN EXCLUSIVE", nil, nil, nil) == SQLITE_OK)
        #expect(MessagesAccessController(databaseURL: url).check() == .granted)
    }

    /// macOS can allow chat.db itself while it blocks the -wal and -shm files SQLite needs.
    @Test("A file that opens but that SQLite can't query means access is denied")
    func fileOpensButSQLiteFails() throws {
        let url = try temporaryFile(permissions: 0o644) { try Data("not a database".utf8).write(to: $0) }
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(FileHandle(forReadingAtPath: url.path) != nil)
        #expect(MessagesAccessController(databaseURL: url).check() == .denied)
    }

    @Test("The Settings fallback matches the instructions for each macOS version")
    func settingsPane() {
        var opened: [URL] = []
        for permission in [MessagesAccessSettings.messagesFolder, .fullDiskAccess] {
            MessagesAccessController(settings: permission, open: { opened.append($0) }).openSettings()
        }
        #expect(opened.map(\.absoluteString) == [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        ])
        if #available(macOS 27.3, *) {
            #expect(MessagesAccessSettings.current == .messagesFolder)
        } else {
            #expect(MessagesAccessSettings.current == .fullDiskAccess)
        }
    }

    @Test("Reopening launches a new instance of this app")
    func relaunchesThisApp() {
        let app = URL(fileURLWithPath: "/Applications/Recount.app")
        var launched: [URL] = []
        MessagesAccessController(appURL: app, launchNewInstance: { launched.append($0) }).relaunch()
        #expect(launched == [app])
    }

    @Test("The dragged icon carries the app bundle's file URL")
    func dragCarriesTheAppBundle() async throws {
        let app = URL(fileURLWithPath: "/Applications/Recount.app")
        let provider = MessagesAccessController(appURL: app).dragProvider()
        #expect(provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier))
        let dropped: URL = try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, error in
                if let url { continuation.resume(returning: url) }
                else { continuation.resume(throwing: error ?? CocoaError(.fileNoSuchFile)) }
            }
        }
        #expect(dropped.isFileURL)
        #expect(dropped.standardizedFileURL == app.standardizedFileURL)
    }

    private let panel = CGSize(width: 300, height: 100)
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    @Test("The helper sits to the right of System Settings, level with its middle")
    func helperBesideSettings() {
        let settings = CGRect(x: 200, y: 200, width: 700, height: 500)
        #expect(HelperPlacement.origin(for: panel, beside: settings, in: screen) == CGPoint(x: 900, y: 400))
    }

    @Test("The helper moves to the left when the right side has no room")
    func helperOnTheLeft() {
        let settings = CGRect(x: 700, y: 200, width: 700, height: 500)
        #expect(HelperPlacement.origin(for: panel, beside: settings, in: screen) == CGPoint(x: 400, y: 400))
    }

    @Test("The helper stays on screen when System Settings hangs off an edge")
    func helperStaysOnScreen() {
        let settings = CGRect(x: 200, y: -400, width: 700, height: 500)
        #expect(HelperPlacement.origin(for: panel, beside: settings, in: screen).y == 0)
    }

    @Test("The helper avoids the Add button when neither side has room")
    func helperOnSmallScreen() {
        let settings = CGRect(x: 100, y: 100, width: 1300, height: 700)
        #expect(HelperPlacement.origin(for: panel, beside: settings, in: screen) == CGPoint(x: 0, y: 800))
        #expect(HelperPlacement.origin(for: panel, beside: nil, in: screen) == CGPoint(x: 570, y: 48))
    }
}

@Suite("Onboarding model", .serialized)
@MainActor
final class OnboardingModelTests {
    private let defaults = TestDefaults()
    private let database = FileManager.default.temporaryDirectory.appending(path: "recount-model-\(UUID().uuidString).db")
    private let imports = Mutex(0)
    private let contactRequests = Mutex(0)
    private var broughtToFront = 0

    deinit {
        try? FileManager.default.removeItem(at: database)
    }

    private func setDatabase(permissions: Int) throws {
        if !FileManager.default.fileExists(atPath: database.path) { try writeMessagesDatabase(to: database) }
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: database.path)
    }

    private func makeModel(contacts: ContactAccessState = .denied,
                           chooseFolder: @escaping @MainActor (URL) async -> URL? = { $0 },
                           contactLookup: @escaping @Sendable ([String], Bool) async throws -> ContactResolution = { _, _ in .init(names: [:]) })
        -> OnboardingModel {
        let dataset = MessageDataset(
            messages: [MessageRecord(id: "1", date: .now, conversationID: "alice", senderID: "a", isFromMe: false)],
            people: [Person(id: "a", addresses: ["alice@example.com"])],
            conversations: [Conversation(id: "alice", title: "Alice", participantIDs: ["a"], isGroup: false)])
        let store = AppStore(defaults: defaults, contactAccess: { contacts }, contactLookup: contactLookup,
                             messageLoader: { _ in
                                 self.imports.withLock { $0 += 1 }
                                 return dataset
                             })
        let access = MessagesAccessController(databaseURL: database, chooseFolder: chooseFolder,
                                              open: { _ in }, bringToFront: { self.broughtToFront += 1 })
        return OnboardingModel(store: store, access: access, helper: nil, defaults: defaults,
                               requestContacts: {
                                   self.contactRequests.withLock { $0 += 1 }
                                   // The system prompt stays up until the user answers it.
                                   try? await Task.sleep(for: .milliseconds(50))
                               })
    }

    @Test("Forgetting data without a main window resets onboarding before the next start")
    func forgetWithoutWindow() async {
        let model = makeModel()
        await model.openDatabase(database)
        #expect(model.step == .finished)
        model.store.forgetData()
        #expect(model.step == .welcome)
        model.start()
        #expect(model.step == .welcome)
    }

    @Test("A stopped reader returning late cannot dismiss Replay or reset a newer import", arguments: [false, true])
    func cancelBeforeReplay(startAnother: Bool) async throws {
        let gate = ImportGate()
        let store = AppStore(defaults: defaults, contactAccess: { .denied }, messageLoader: { url in
            await gate.load(url.lastPathComponent)
        })
        let model = OnboardingModel(store: store, helper: nil, defaults: defaults)
        store.install(.empty, from: database)
        let old = Task { await model.openDatabase(database.appendingPathComponent("old")) }
        try await waitUntil { await gate.hasStarted("old") }
        store.cancelLoading()
        model.restart()
        #expect(model.step == .welcome)
        let newer = startAnother ? store.startLoading(database.appendingPathComponent("new")) : nil
        if startAnother {
            try await waitUntil { await gate.hasStarted("new") }
            #expect(model.step == .importing)
        }
        await gate.finish("old", with: .empty)
        await old.value
        #expect(model.step == (startAnother ? .importing : .welcome))
        #expect(store.isImporting == startAnother)
        if let newer {
            await gate.finish("new", with: .empty)
            #expect(await newer.value)
            #expect(model.step == .finished)
        }
    }

    @Test("A returning user with access goes straight to their data")
    func launchWithAccess() async throws {
        try setDatabase(permissions: 0o644)
        let model = makeModel()
        model.start()
        #expect(model.step == .importing)
        try await waitUntil { model.step == .finished }
        #expect(model.store.dataset?.messages.count == 1)
        #expect(imports.withLock { $0 } == 1)
    }

    @Test("Cancelling the folder picker stays on the guide without importing")
    func cancelFolder() async throws {
        try setDatabase(permissions: 0o000)
        let model = makeModel { folder in
            #expect(folder == self.database.deletingLastPathComponent())
            return nil
        }
        model.start()
        model.checkAccess()
        await model.chooseFolder()
        #expect(model.step == .messagesAccess(.chooseFolder))
        #expect(imports.withLock { $0 } == 0)
        model.back()
        #expect(model.step == .welcome)
    }

    @Test("A different folder can be corrected, and Settings appears only if the database stays blocked")
    func retryFolder() async throws {
        try setDatabase(permissions: 0o000)
        var first = true
        let model = makeModel { folder in
            defer { first = false }
            return first ? folder.appending(path: "Other") : folder
        }
        model.start()
        model.checkAccess()
        await model.chooseFolder()
        #expect(model.step == .messagesAccess(.wrongFolder))
        await model.chooseFolder()
        #expect(model.step == .messagesAccess(.settings))
        #expect(imports.withLock { $0 } == 0)
    }

    @Test("If choosing the folder reveals a missing database, offer to open a database file")
    func missingAfterChoosing() async throws {
        try setDatabase(permissions: 0o000)
        let model = makeModel()
        model.start()
        model.checkAccess()
        try FileManager.default.removeItem(at: database)
        await model.chooseFolder()
        #expect(model.step == .missingDatabase)
        #expect(imports.withLock { $0 } == 0)
    }

    @Test("The Settings fallback automatically continues once access appears")
    func accessAppearsWhileWaiting() async throws {
        try setDatabase(permissions: 0o000)
        let model = makeModel()
        model.start()
        model.checkAccess()
        await model.chooseFolder()
        model.openSettings()
        #expect(model.step == .messagesAccess(.waiting))
        try setDatabase(permissions: 0o644)
        try await waitUntil { model.step == .accessGranted }
        #expect(broughtToFront == 1)
        try await waitUntil { model.step == .finished }
        #expect(imports.withLock { $0 } == 1)
    }

    @Test("Choosing the folder checks SQLite immediately and imports once")
    func accessAfterChoosing() async throws {
        try setDatabase(permissions: 0o000)
        let model = makeModel()
        model.start()
        #expect(model.step == .welcome)
        model.checkAccess()
        #expect(model.step == .messagesAccess(.chooseFolder))
        #expect(imports.withLock { $0 } == 0)

        try setDatabase(permissions: 0o644)
        await model.chooseFolder()
        #expect(model.step == .accessGranted)
        #expect(broughtToFront == 1)
        try await waitUntil { model.step == .finished }
        #expect(model.store.dataset != nil)
        #expect(imports.withLock { $0 } == 1)
    }

    @Test("Cancelling Messages access returns to the open database")
    func importWithoutAccess() async throws {
        try setDatabase(permissions: 0o000)
        let model = makeModel()
        model.start()
        let copy = database.appendingPathExtension("copy")
        await model.openDatabase(copy)
        #expect(model.step == .finished)

        await model.importMessages()
        #expect(model.step == .messagesAccess(.chooseFolder))
        model.back()
        #expect(model.step == .finished)
        #expect(model.store.databaseURL == copy)
        #expect(imports.withLock { $0 } == 1)
    }

    @Test("A database copy asks about Contacts once, even when this Mac has no history")
    func openDatabaseWithoutLocalHistory() async throws {
        let model = makeModel(contacts: .notDetermined)
        model.start()
        #expect(model.step == .missingDatabase)
        let copy = database.appendingPathExtension("copy")
        await model.openDatabase(copy)
        #expect(model.step == .contacts)
        #expect(model.store.databaseURL == copy)
        await model.answerContacts(use: false)
        #expect(model.step == .finished)

        try setDatabase(permissions: 0o644)
        await model.importMessages()
        #expect(model.step == .finished)
        #expect(model.store.databaseURL == database)
        #expect(imports.withLock { $0 } == 2)
    }

    @Test("Declining Contacts asks nothing of the system and is remembered")
    func contactsAskedOnce() async throws {
        try setDatabase(permissions: 0o644)
        let first = makeModel(contacts: .notDetermined)
        first.start()
        #expect(first.step == .contacts)
        await first.answerContacts(use: false)
        #expect(contactRequests.withLock { $0 } == 0)
        try await waitUntil { first.step == .finished }

        let second = makeModel(contacts: .notDetermined)
        second.start()
        #expect(second.step == .importing)
    }

    @Test("Repeating onboarding keeps the data on screen and imports once more",
          arguments: [(ContactAccessState.notDetermined, true), (.denied, false)])
    func repeatWithData(contacts: ContactAccessState, asksContacts: Bool) async throws {
        try setDatabase(permissions: 0o644)
        let model = makeModel(contacts: contacts)
        model.start()
        if asksContacts { await model.answerContacts(use: false) }
        try await waitUntil { model.step == .finished }

        model.restart()
        #expect(model.step == .welcome)
        #expect(model.store.dataset != nil)
        model.checkAccess()
        #expect(model.step == .messagesAccess(.chooseFolder))
        #expect(imports.withLock { $0 } == 1)
        await model.chooseFolder()
        #expect(model.step == .accessGranted)
        try await waitUntil { model.step == (asksContacts ? .contacts : .finished) }
        if asksContacts { await model.answerContacts(use: false) }
        try await waitUntil { model.step == .finished }
        #expect(imports.withLock { $0 } == 2)
    }

    @Test("Replayed onboarding stays on its step when names from the last import arrive")
    func repeatWhileNamesLoad() async throws {
        try setDatabase(permissions: 0o644)
        let gate = LookupGate()
        let model = makeModel(contacts: .authorized, contactLookup: { _, _ in await gate.resolve() })
        model.start()
        try await waitUntil { await gate.isWaiting }
        #expect(model.step == .finished)

        model.restart()
        model.checkAccess()
        await gate.finish(ContactResolution(names: ["alice@example.com": "Alice"]))
        try await waitUntil { model.store.person("a")?.name == "Alice" }
        #expect(model.step == .messagesAccess(.chooseFolder))
    }

    @Test("A second answer while the system prompt is up asks the system nothing more")
    func contactsAnsweredTwice() async throws {
        try setDatabase(permissions: 0o644)
        let model = makeModel(contacts: .notDetermined)
        model.start()
        async let first: Void = model.answerContacts(use: true)
        async let second: Void = model.answerContacts(use: true)
        _ = await (first, second)
        #expect(contactRequests.withLock { $0 } == 1)
        try await waitUntil { model.step == .finished }
    }

    @Test("Contacts is not asked about once macOS already has an answer",
          arguments: [ContactAccessState.denied, .restricted])
    func contactsAlreadyDecided(state: ContactAccessState) throws {
        try setDatabase(permissions: 0o644)
        let model = makeModel(contacts: state)
        model.start()
        #expect(model.step == .importing)
    }
}
