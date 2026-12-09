import Foundation
import Testing
import CSQLite
import RecountCore
@testable import RecountApp

@Suite("Contact details lifecycle", .serialized)
@MainActor
struct ContactLifecycleTests {
    private let address = "+1 (415) 555-0123"

    @Test("Authorized imports refresh names without requesting permission again")
    func authorizedImportsRefreshNames() async throws {
        let suite = "dev.recount.contacts-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let firstPhoto = Data([1, 2, 3])
        let updatedPhoto = Data([4, 5, 6])
        let lookup = LookupRecorder(names: [address: "Alex"], thumbnails: [address: firstPhoto])
        let store = AppStore(defaults: defaults, contactsAuthorized: { true }, contactLookup: { addresses, requestAccess in
            try await lookup.resolve(addresses, requestAccess: requestAccess)
        })
        let url = try fixtureDatabase()
        defer { try? FileManager.default.removeItem(at: url) }

        await store.importMessages(from: url)
        let personID = try #require(store.dataset?.people.first?.id)
        #expect(store.dataset?.people.first?.name == "Alex")
        #expect(store.contactPhoto(for: personID) == firstPhoto)
        #expect(await lookup.requestAccessValues == [false])
        #expect(await lookup.addresses == [[address]])

        await lookup.setNames([address: "Alex Updated"])
        await lookup.setThumbnails([address: updatedPhoto])
        await store.importMessages(from: url)
        #expect(store.dataset?.people.first?.name == "Alex Updated")
        #expect(store.contactPhoto(for: personID) == updatedPhoto)
        #expect(await lookup.requestAccessValues == [false, false])
        #expect(store.dataset?.messages.count == 1)
        #expect(store.contactsMessage == "Matched names for 1 of 1 addresses. Photos loaded: 1.")
    }

    @Test("Importing without Contacts authorization never starts a Contacts lookup")
    func unauthorizedImportDoesNotPrompt() async throws {
        let suite = "dev.recount.contacts-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let photo = Data([1, 2, 3])
        let lookup = LookupRecorder(names: [address: "Alex"], thumbnails: [address: photo])
        let store = AppStore(defaults: defaults, contactsAuthorized: { false }, contactLookup: { addresses, requestAccess in
            try await lookup.resolve(addresses, requestAccess: requestAccess)
        })
        let url = try fixtureDatabase()
        defer { try? FileManager.default.removeItem(at: url) }
        await store.importMessages(from: url)
        #expect(await lookup.requestAccessValues.isEmpty)
        #expect(store.dataset?.people.first?.name == address)
        let personID = try #require(store.dataset?.people.first?.id)
        #expect(store.contactPhoto(for: personID) == nil)

        store.isImporting = true
        await store.resolveContacts()
        #expect(await lookup.requestAccessValues.isEmpty)
        store.isImporting = false

        // The explicit action may request access, and local labels retain priority.
        await store.resolveContacts()
        #expect(await lookup.requestAccessValues == [true])
        #expect(store.contactPhoto(for: personID) == photo)
        store.setLabel("My label", for: personID)
        await lookup.setNames([address: "Updated contact"])
        await store.resolveContacts()
        #expect(store.dataset?.people.first?.name == "My label")
        #expect(store.contactPhoto(for: personID) == photo)
        store.setLabel("", for: personID)
        #expect(store.dataset?.people.first?.name == "Updated contact")
    }

    @Test("Forgetting data prevents a delayed Contacts result from restoring names")
    func lateNamesAreDiscarded() async throws {
        let suite = "dev.recount.contacts-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let gate = LookupGate()
        let store = AppStore(defaults: defaults, contactsAuthorized: { false }, contactLookup: { _, _ in
            await gate.resolve()
        })
        store.dataset = MessageDataset(messages: [], people: [Person(id: "person", address: address)], conversations: [])
        let task = Task { await store.resolveContacts() }
        try await waitUntil(timeout: .seconds(5)) { await gate.isWaiting }
        store.forgetData()
        await gate.finish(ContactResolution(names: [address: "Late name"], thumbnails: [address: Data([1, 2, 3])],
                                            unmatchedCount: 0, ambiguousCount: 0))
        await task.value
        #expect(store.dataset == nil)
        #expect(store.contactsMessage == nil)
        #expect(!store.isResolvingContacts)
        store.dataset = MessageDataset(messages: [], people: [Person(id: "person", address: address)], conversations: [])
        #expect(store.contactPhoto(for: "person") == nil)
    }

    @Test("Photo-only matches survive local labels and clear when photos disappear or access fails")
    func photoRefreshAndFailure() async throws {
        let suite = "dev.recount.contacts-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let firstPhoto = Data([1, 2, 3])
        let updatedPhoto = Data([4, 5, 6])
        let lookup = LookupRecorder(names: [:], thumbnails: [address: firstPhoto])
        let store = AppStore(defaults: defaults, contactsAuthorized: { false }, contactLookup: { addresses, requestAccess in
            try await lookup.resolve(addresses, requestAccess: requestAccess)
        })
        store.dataset = MessageDataset(messages: [], people: [Person(id: "person", address: address)], conversations: [])
        await store.resolveContacts()
        #expect(store.dataset?.people.first?.name == address)
        #expect(store.contactPhoto(for: "person") == firstPhoto)
        store.setLabel("My label", for: "person")
        #expect(store.contactPhoto(for: "person") == firstPhoto)

        await lookup.setNames([address: "Alex"])
        await lookup.setThumbnails([address: updatedPhoto])
        await store.resolveContacts()
        #expect(store.dataset?.people.first?.name == "My label")
        #expect(store.contactPhoto(for: "person") == updatedPhoto)

        await lookup.setThumbnails([:])
        await store.resolveContacts()
        #expect(store.contactPhoto(for: "person") == nil)
        #expect(store.dataset?.people.first?.name == "My label")
        await lookup.setThumbnails([address: updatedPhoto])
        await store.resolveContacts()
        #expect(store.contactPhoto(for: "person") == updatedPhoto)
        await lookup.setUnavailable(true)
        await store.resolveContacts()
        #expect(store.contactPhoto(for: "person") == nil)
        #expect(store.dataset?.people.first?.name == "My label")
    }

    @Test("Photos remain session-only and are cleared for sample data and Forget All Data")
    func photosAreIsolatedAndForgotten() async throws {
        let suite = "dev.recount.contacts-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let photo = Data([1, 2, 3])
        let lookup = LookupRecorder(names: [address: "Alex"], thumbnails: [address: photo])
        let store = AppStore(defaults: defaults, contactsAuthorized: { false }, contactLookup: { addresses, requestAccess in
            try await lookup.resolve(addresses, requestAccess: requestAccess)
        })
        let dataset = MessageDataset(messages: [], people: [Person(id: "person", address: address)], conversations: [])
        store.dataset = dataset
        await store.resolveContacts()
        #expect(store.contactPhoto(for: "person") == photo)
        #expect(defaults.persistentDomain(forName: suite)?.isEmpty != false)
        let anotherSession = AppStore(defaults: defaults, contactsAuthorized: { false })
        anotherSession.dataset = dataset
        #expect(anotherSession.contactPhoto(for: "person") == nil)

        store.loadDemo()
        try await waitUntil(timeout: .seconds(10)) { !store.isImporting }
        #expect(store.isDemo)
        #expect(store.contactPhoto(for: "person") == nil)
        #expect(store.dataset?.people.allSatisfy { store.contactPhoto(for: $0.id) == nil } == true)
        let lookupCount = await lookup.requestAccessValues.count
        await store.resolveContacts()
        #expect(await lookup.requestAccessValues.count == lookupCount)

        store.dataset = dataset
        store.isDemo = false
        #expect(store.contactPhoto(for: "person") == nil)
        await store.resolveContacts()
        #expect(store.contactPhoto(for: "person") == photo)
        store.forgetData()
        store.dataset = dataset
        #expect(store.contactPhoto(for: "person") == nil)
    }

    private func fixtureDatabase() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("recount-contacts-\(UUID().uuidString).db")
        var database: OpaquePointer?
        guard sqlite3_open(url.path, &database) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        defer { sqlite3_close(database) }
        let timestamp = Int64(Date.now.timeIntervalSinceReferenceDate * 1_000_000_000)
        let sql = """
            CREATE TABLE message(guid TEXT, date INTEGER, is_from_me INTEGER, handle_id INTEGER);
            CREATE TABLE handle(id TEXT);
            CREATE TABLE chat(style INTEGER, chat_identifier TEXT);
            CREATE TABLE chat_handle_join(chat_id INTEGER, handle_id INTEGER);
            CREATE TABLE chat_message_join(chat_id INTEGER, message_id INTEGER);
            INSERT INTO handle VALUES ('+1 (415) 555-0123');
            INSERT INTO chat VALUES (45, '+1 (415) 555-0123');
            INSERT INTO chat_handle_join VALUES (1, 1);
            INSERT INTO message VALUES ('test-message', \(timestamp), 0, 1);
            INSERT INTO chat_message_join VALUES (1, 1);
            """
        guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        return url
    }
}

private actor LookupRecorder {
    var names: [String: String]
    var thumbnails: [String: Data]
    var unavailable = false
    var requestAccessValues: [Bool] = []
    var addresses: [[String]] = []
    init(names: [String: String], thumbnails: [String: Data] = [:]) {
        self.names = names; self.thumbnails = thumbnails
    }
    func setNames(_ names: [String: String]) { self.names = names }
    func setThumbnails(_ thumbnails: [String: Data]) { self.thumbnails = thumbnails }
    func setUnavailable(_ unavailable: Bool) { self.unavailable = unavailable }
    func resolve(_ addresses: [String], requestAccess: Bool) throws -> ContactResolution {
        self.addresses.append(addresses)
        requestAccessValues.append(requestAccess)
        if unavailable { throw CocoaError(.fileReadNoPermission) }
        return ContactResolution(names: names, thumbnails: thumbnails, unmatchedCount: 0, ambiguousCount: 0)
    }
}

private actor LookupGate {
    var continuation: CheckedContinuation<ContactResolution, Never>?
    var isWaiting: Bool { continuation != nil }
    func resolve() async -> ContactResolution {
        await withCheckedContinuation { continuation = $0 }
    }
    func finish(_ result: ContactResolution) {
        continuation?.resume(returning: result)
        continuation = nil
    }
}
