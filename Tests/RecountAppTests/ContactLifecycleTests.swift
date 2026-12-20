import Foundation
import Synchronization
import Testing
import CSQLite
import RecountCore
@testable import RecountApp

@Suite("Contact details lifecycle", .serialized)
@MainActor
struct ContactLifecycleTests {
    private let address = "+1 (415) 555-0123"
    private let source = URL(fileURLWithPath: "/tmp/recount-contacts.db")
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
        let defaults = TestDefaults()
        let firstPhoto = Data([1, 2, 3])
        let updatedPhoto = Data([4, 5, 6])
        let lookup = LookupRecorder(names: [address: "Alex"], thumbnails: [address: firstPhoto])
        let store = makeStore(defaults, access: .authorized, lookup: lookup)
        let url = try fixtureDatabase()
        defer { try? FileManager.default.removeItem(at: url) }

        await store.load(url)
        let personID = try #require(store.dataset?.people.first?.id)
        try await waitUntil { store.person(personID)?.name == "Alex" }
        #expect(store.contactPhoto(for: personID) == firstPhoto)
        #expect(await lookup.requestAccessValues == [false])
        #expect(await lookup.addresses == [[address]])

        await lookup.setNames([address: "Alex Updated"])
        await lookup.setThumbnails([address: updatedPhoto])
        await store.load(url)
        try await waitUntil { store.person(personID)?.name == "Alex Updated" }
        #expect(store.contactPhoto(for: personID) == updatedPhoto)
        #expect(await lookup.requestAccessValues == [false, false])
        #expect(store.dataset?.messages.count == 1)
        #expect(store.contactsLookup == .matched(names: 1, addresses: 1))
    }

    @Test("Importing without Contacts authorization never starts a Contacts lookup")
    func unauthorizedImportDoesNotPrompt() async throws {
        let defaults = TestDefaults()
        let photo = Data([1, 2, 3])
        let lookup = LookupRecorder(names: [address: "Alex"], thumbnails: [address: photo])
        let store = makeStore(defaults, access: .notDetermined, lookup: lookup)
        let url = try fixtureDatabase()
        defer { try? FileManager.default.removeItem(at: url) }
        await store.load(url)
        #expect(await lookup.requestAccessValues.isEmpty)
        let personID = try #require(store.dataset?.people.first?.id)
        #expect(store.person(personID)?.name == address)
        #expect(store.contactPhoto(for: personID) == nil)

        // An import in progress blocks the request.
        let refresh = try #require(store.startLoading(url))
        await store.resolveContacts()
        #expect(await lookup.requestAccessValues.isEmpty)
        store.cancelLoading()
        _ = await refresh.value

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
        let defaults = TestDefaults()
        let gate = LookupGate()
        let store = AppStore(defaults: defaults, contactAccess: { .notDetermined }, contactLookup: { _, _ in
            await gate.resolve()
        })
        store.install(onePerson, from: source)
        let task = Task { await store.resolveContacts() }
        try await waitUntil(timeout: .seconds(5)) { await gate.isWaiting }
        store.forgetData()
        await gate.finish(ContactResolution(names: [address: "Late name"], thumbnails: [address: Data([1, 2, 3])]))
        await task.value
        #expect(store.dataset == nil)
        #expect(store.contactsLookup == .idle)
        store.install(onePerson, from: source)
        #expect(store.contactPhoto(for: "person") == nil)
        #expect(store.person("person")?.name == address)
    }

    @Test("Photo-only matches survive local labels and clear when photos disappear or access fails")
    func photoRefreshAndFailure() async throws {
        let defaults = TestDefaults()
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

    @Test("Photos stay in memory and are cleared when switching databases or forgetting data")
    func photosAreIsolatedAndForgotten() async throws {
        let defaults = TestDefaults()
        let photo = Data([1, 2, 3])
        let lookup = LookupRecorder(names: [address: "Alex"], thumbnails: [address: photo])
        let store = makeStore(defaults, access: .notDetermined, lookup: lookup)
        store.install(onePerson, from: source)
        await store.resolveContacts()
        #expect(store.contactPhoto(for: "person") == photo)
        #expect(defaults.values.isEmpty)
        let anotherSession = AppStore(defaults: defaults, contactAccess: { .notDetermined })
        anotherSession.install(onePerson, from: source)
        #expect(anotherSession.contactPhoto(for: "person") == nil)

        store.install(onePerson, from: URL(fileURLWithPath: "/tmp/other-contacts.db"))
        #expect(store.contactPhoto(for: "person") == nil)
        #expect(store.contactsLookup == .idle)

        store.install(onePerson, from: source)
        #expect(store.contactPhoto(for: "person") == nil)
        await store.resolveContacts()
        #expect(store.contactPhoto(for: "person") == photo)
        store.forgetData()
        store.install(onePerson, from: source)
        #expect(store.contactPhoto(for: "person") == nil)
    }

    @Test("People who first appear in a refresh get names even when a lookup was already running")
    func refreshDuringLookup() async throws {
        let gate = LookupGate()
        var refreshed = onePerson
        refreshed.people.append(Person(id: "new", addresses: ["blair@example.com"]))
        let imports = Mutex([onePerson, refreshed])
        let store = AppStore(defaults: TestDefaults(), contactAccess: { .authorized }, contactLookup: { addresses, _ in
            let all = await gate.resolve()
            return ContactResolution(names: all.names.filter { addresses.contains($0.key) })
        }, messageLoader: { _ in imports.withLock { $0.removeFirst() } })
        let names = ContactResolution(names: [address: "Alex", "blair@example.com": "Blair"])
        Task { await store.load(source) }
        try await waitUntil { await gate.isWaiting }
        Task { await store.load(source) }
        try await waitUntil { store.person("new") != nil }
        await gate.finish(names)
        try await waitUntil(timeout: .seconds(5)) { await gate.isWaiting }
        await gate.finish(names)
        try await waitUntil { store.contactsLookup == .matched(names: 2, addresses: 2) }
        #expect(store.person("person")?.name == "Alex")
        #expect(store.person("new")?.name == "Blair")
    }

    @Test("Contacts allowed during a refresh brings names even when the refresh is stopped")
    func accessDuringStoppedRefresh() async throws {
        let access = ContactAccessSwitch(.denied)
        let imports = Mutex(0)
        let data = onePerson
        let names = ContactResolution(names: [address: "Alex"])
        let store = AppStore(defaults: TestDefaults(), contactAccess: { access.value }, contactLookup: { _, _ in names }, messageLoader: { _ in
            // Every import after the first runs until it is stopped.
            if imports.withLock({ $0 += 1; return $0 }) > 1 { try await Task.sleep(for: .seconds(60)) }
            return data
        })
        await store.load(source)
        let refresh = Task { await store.load(source) }
        try await waitUntil { imports.withLock { $0 } == 2 }
        access.value = .authorized
        store.refreshContactAccess()
        store.cancelLoading()
        #expect(await refresh.value == false)
        try await waitUntil(timeout: .seconds(5)) { store.person("person")?.name == "Alex" }
    }

    @Test("Contacts turned off while names load leaves no names or photos on screen")
    func accessLostDuringLookup() async throws {
        let access = ContactAccessSwitch(.authorized)
        let gate = LookupGate()
        let store = AppStore(defaults: TestDefaults(), contactAccess: { access.value }, contactLookup: { _, _ in await gate.resolve() })
        store.install(onePerson, from: source)
        let lookup = Task { await store.resolveContacts(requestAccess: false) }
        try await waitUntil { await gate.isWaiting }
        access.value = .denied
        await gate.finish(ContactResolution(names: [address: "Alex"], thumbnails: [address: Data([1, 2, 3])]))
        await lookup.value
        #expect(store.contactAccess == .denied)
        #expect(store.person("person")?.name == address)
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
        return ContactResolution(names: names, thumbnails: thumbnails)
    }
}
