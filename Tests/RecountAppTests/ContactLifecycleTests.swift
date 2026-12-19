import Foundation
import Testing
import CSQLite
import RecountCore
@testable import RecountApp

@Suite("Contact details lifecycle", .serialized)
@MainActor
struct ContactLifecycleTests {
    private let address = "+1 (415) 555-0123"
    private let source = DataSource.database(URL(fileURLWithPath: "/tmp/recount-contacts.db"))
    private var onePerson: MessageDataset {
        MessageDataset(messages: [], people: [Person(id: "person", addresses: [address])], conversations: [])
    }

    private func makeStore(_ defaults: UserDefaults, access: ContactAccessState, lookup: LookupRecorder) -> AppStore {
        AppStore(defaults: defaults, contactAccess: { access }, contactLookup: { addresses, requestAccess in
            try await lookup.resolve(addresses, requestAccess: requestAccess)
        })
    }

    @Test("Authorized imports refresh names without requesting permission again")
    func authorizedImportsRefreshNames() async throws {
        let suite = "com.colinkim.Recount.contacts-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let firstPhoto = Data([1, 2, 3])
        let updatedPhoto = Data([4, 5, 6])
        let lookup = LookupRecorder(names: [address: "Alex"], thumbnails: [address: firstPhoto])
        let store = makeStore(defaults, access: .authorized, lookup: lookup)
        let url = try fixtureDatabase()
        defer { try? FileManager.default.removeItem(at: url) }

        await store.load(.database(url))
        let personID = try #require(store.dataset?.people.first?.id)
        #expect(store.person(personID)?.name == "Alex")
        #expect(store.contactPhoto(for: personID) == firstPhoto)
        #expect(await lookup.requestAccessValues == [false])
        #expect(await lookup.addresses == [[address]])

        await lookup.setNames([address: "Alex Updated"])
        await lookup.setThumbnails([address: updatedPhoto])
        await store.load(.database(url))
        #expect(store.person(personID)?.name == "Alex Updated")
        #expect(store.contactPhoto(for: personID) == updatedPhoto)
        #expect(await lookup.requestAccessValues == [false, false])
        #expect(store.dataset?.messages.count == 1)
        #expect(store.contactsLookup == .matched(names: 1, addresses: 1))
    }

    @Test("Importing without Contacts authorization never starts a Contacts lookup")
    func unauthorizedImportDoesNotPrompt() async throws {
        let suite = "com.colinkim.Recount.contacts-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let photo = Data([1, 2, 3])
        let lookup = LookupRecorder(names: [address: "Alex"], thumbnails: [address: photo])
        let store = makeStore(defaults, access: .notDetermined, lookup: lookup)
        let url = try fixtureDatabase()
        defer { try? FileManager.default.removeItem(at: url) }
        await store.load(.database(url))
        #expect(await lookup.requestAccessValues.isEmpty)
        let personID = try #require(store.dataset?.people.first?.id)
        #expect(store.person(personID)?.name == address)
        #expect(store.contactPhoto(for: personID) == nil)

        // An import in progress blocks the request.
        store.importState = .loading(.database(url))
        await store.resolveContacts()
        #expect(await lookup.requestAccessValues.isEmpty)
        store.importState = .idle

        // The explicit action may request access, and local labels keep priority.
        await store.resolveContacts()
        #expect(await lookup.requestAccessValues == [true])
        #expect(store.contactPhoto(for: personID) == photo)
        store.setLabel("My label", for: .person(personID))
        await lookup.setNames([address: "Updated contact"])
        await store.resolveContacts()
        #expect(store.person(personID)?.name == "My label")
        #expect(store.contactPhoto(for: personID) == photo)
        store.setLabel("", for: .person(personID))
        #expect(store.person(personID)?.name == "Updated contact")
    }

    @Test("Forgetting data prevents a delayed Contacts result from restoring names")
    func lateNamesAreDiscarded() async throws {
        let suite = "com.colinkim.Recount.contacts-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let gate = LookupGate()
        let store = AppStore(defaults: defaults, contactAccess: { .notDetermined }, contactLookup: { _, _ in
            await gate.resolve()
        })
        store.install(onePerson, from: source)
        let task = Task { await store.resolveContacts() }
        try await waitUntil(timeout: .seconds(5)) { await gate.isWaiting }
        store.forgetData()
        await gate.finish(ContactResolution(names: [address: "Late name"], thumbnails: [address: Data([1, 2, 3])],
                                            unmatchedCount: 0, ambiguousCount: 0))
        await task.value
        #expect(store.dataset == nil)
        #expect(store.contactsLookup == .idle)
        store.install(onePerson, from: source)
        #expect(store.contactPhoto(for: "person") == nil)
        #expect(store.person("person")?.name == address)
    }

    @Test("Photo-only matches survive local labels and clear when photos disappear or access fails")
    func photoRefreshAndFailure() async throws {
        let suite = "com.colinkim.Recount.contacts-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let firstPhoto = Data([1, 2, 3])
        let updatedPhoto = Data([4, 5, 6])
        let lookup = LookupRecorder(names: [:], thumbnails: [address: firstPhoto])
        let store = makeStore(defaults, access: .notDetermined, lookup: lookup)
        store.install(onePerson, from: source)
        await store.resolveContacts()
        #expect(store.person("person")?.name == address)
        #expect(store.contactPhoto(for: "person") == firstPhoto)
        store.setLabel("My label", for: .person("person"))
        #expect(store.contactPhoto(for: "person") == firstPhoto)

        await lookup.setNames([address: "Alex"])
        await lookup.setThumbnails([address: updatedPhoto])
        await store.resolveContacts()
        #expect(store.person("person")?.name == "My label")
        #expect(store.contactPhoto(for: "person") == updatedPhoto)

        await lookup.setThumbnails([:])
        await store.resolveContacts()
        #expect(store.contactPhoto(for: "person") == nil)
        #expect(store.person("person")?.name == "My label")
        await lookup.setThumbnails([address: updatedPhoto])
        await store.resolveContacts()
        #expect(store.contactPhoto(for: "person") == updatedPhoto)
        await lookup.setUnavailable(true)
        await store.resolveContacts()
        #expect(store.contactsLookup == .failed)
        #expect(store.contactPhoto(for: "person") == nil)
        #expect(store.person("person")?.name == "My label")
    }

    @Test("Photos stay in memory and are cleared for sample data and Forget All Data")
    func photosAreIsolatedAndForgotten() async throws {
        let suite = "com.colinkim.Recount.contacts-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let photo = Data([1, 2, 3])
        let lookup = LookupRecorder(names: [address: "Alex"], thumbnails: [address: photo])
        let store = makeStore(defaults, access: .notDetermined, lookup: lookup)
        store.install(onePerson, from: source)
        await store.resolveContacts()
        #expect(store.contactPhoto(for: "person") == photo)
        #expect(defaults.persistentDomain(forName: suite)?.isEmpty != false)
        let anotherSession = AppStore(defaults: defaults, contactAccess: { .notDetermined })
        anotherSession.install(onePerson, from: source)
        #expect(anotherSession.contactPhoto(for: "person") == nil)

        await store.load(.sample)
        #expect(store.isSample)
        #expect(store.contactPhoto(for: "person") == nil)
        let samplePeople = try #require(store.dataset?.people)
        #expect(samplePeople.allSatisfy { store.contactPhoto(for: $0.id) == nil })
        let lookupCount = await lookup.requestAccessValues.count
        await store.resolveContacts()
        #expect(await lookup.requestAccessValues.count == lookupCount)

        store.install(onePerson, from: source)
        #expect(store.contactPhoto(for: "person") == nil)
        await store.resolveContacts()
        #expect(store.contactPhoto(for: "person") == photo)
        store.forgetData()
        store.install(onePerson, from: source)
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
