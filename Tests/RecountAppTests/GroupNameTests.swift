import Foundation
import Testing
import CSQLite
import RecountCore
@testable import RecountApp

@Suite("Group display names", .serialized)
@MainActor
struct GroupNameTests {
    private let phone = "+14155550123"
    private let email = "blair@example.com"
    private let unknown = "unknown@example.com"
    private var addressList: String { "\(phone), \(email), \(unknown)" }

    @Test("Generated group titles resolve participants while explicit address-like titles stay literal")
    func resolveOnlyGeneratedTitles() async throws {
        let suite = "com.colinkim.Recount.group-name-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let lookup = GroupNameLookup(names: [phone: "Alex", email: "Blair"])
        let store = AppStore(defaults: defaults, contactAccess: { .notDetermined }, contactLookup: { addresses, _ in
            await lookup.resolve(addresses)
        })
        let url = try fixtureDatabase()
        defer { try? FileManager.default.removeItem(at: url) }

        await store.load(.database(url))
        #expect(store.importState == .idle)
        #expect(conversation("generated", in: store)?.name == addressList)
        #expect(conversation("generated", in: store)?.title == nil)
        #expect(conversation("literal-list", in: store)?.name == addressList)
        #expect(conversation("literal-list", in: store)?.title == addressList)

        await store.resolveContacts()
        try await waitForStatistics(store)
        #expect(conversation("generated", in: store)?.name == "Alex, Blair, \(unknown)")
        #expect(store.groups.first { $0.id == "group:generated" }?.conversation.name == "Alex, Blair, \(unknown)")
        #expect(conversation("literal-phone", in: store)?.name == phone)
        #expect(conversation("literal-email", in: store)?.name == email)
        #expect(conversation("literal-list", in: store)?.name == addressList)
        #expect(conversation("empty", in: store)?.name == "Unnamed group")
        #expect(await lookup.lastAddresses == Set([phone, email, unknown]))
        #expect(store.overviewReport?.total == 5)
    }

    @Test("Generated titles track local labels, refreshed contacts, and lost matches")
    func refreshParticipantNames() async throws {
        let suite = "com.colinkim.Recount.group-name-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let lookup = GroupNameLookup(names: [phone: "Alex", email: "Blair"])
        let store = AppStore(defaults: defaults, contactAccess: { .authorized }, contactLookup: { addresses, _ in
            await lookup.resolve(addresses)
        })
        let url = try fixtureDatabase()
        defer { try? FileManager.default.removeItem(at: url) }
        await store.load(.database(url))
        #expect(conversation("generated", in: store)?.name == "Alex, Blair, \(unknown)")
        let personID = try #require(store.dataset?.people.first { $0.addresses == [phone] }?.id)

        store.setLabel("My label", for: .person(personID))
        #expect(conversation("generated", in: store)?.name == "My label, Blair, \(unknown)")
        await lookup.setNames([phone: "Updated Alex", email: "Blair"])
        await store.resolveContacts()
        #expect(conversation("generated", in: store)?.name == "My label, Blair, \(unknown)")
        store.setLabel("", for: .person(personID))
        #expect(conversation("generated", in: store)?.name == "Updated Alex, Blair, \(unknown)")

        // Contact names are display labels; two addresses may resolve to the same name.
        await lookup.setNames([phone: "Alex", email: "Alex"])
        await store.load(.database(url))
        #expect(conversation("generated", in: store)?.name == "Alex, Alex, \(unknown)")
        #expect(conversation("generated", in: store)?.participantIDs.count == 3)
        await lookup.setNames([:])
        await store.resolveContacts()
        try await waitForStatistics(store)
        #expect(conversation("generated", in: store)?.name == addressList)
        #expect(store.groups.first { $0.id == "group:generated" }?.conversation.name == addressList)
        #expect(conversation("literal-phone", in: store)?.name == phone)
        #expect(conversation("literal-email", in: store)?.name == email)
        #expect(conversation("literal-list", in: store)?.name == addressList)
    }

    private func conversation(_ identifier: String, in store: AppStore) -> Conversation? {
        store.dataset?.conversations.first { $0.id == "group:\(identifier)" }
    }

    private func fixtureDatabase() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("recount-group-names-\(UUID().uuidString).db")
        var database: OpaquePointer?
        guard sqlite3_open(url.path, &database) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        defer { sqlite3_close(database) }
        let timestamp = Int64(Date.now.timeIntervalSinceReferenceDate * 1_000_000_000)
        let sql = """
            CREATE TABLE message(guid TEXT, date INTEGER, is_from_me INTEGER, handle_id INTEGER);
            CREATE TABLE handle(id TEXT);
            CREATE TABLE chat(style INTEGER, chat_identifier TEXT, display_name TEXT);
            CREATE TABLE chat_handle_join(chat_id INTEGER, handle_id INTEGER);
            CREATE TABLE chat_message_join(chat_id INTEGER, message_id INTEGER);
            INSERT INTO handle VALUES ('+14155550123'), ('blair@example.com'), ('unknown@example.com');
            INSERT INTO chat VALUES (43, 'generated', NULL),
                (43, 'literal-phone', '+14155550123'),
                (43, 'literal-email', 'blair@example.com'),
                (43, 'literal-list', '+14155550123, blair@example.com, unknown@example.com'),
                (43, 'empty', NULL);
            INSERT INTO chat_handle_join SELECT chat.ROWID, handle.ROWID FROM chat CROSS JOIN handle WHERE chat.ROWID < 5;
            INSERT INTO message SELECT 'message-' || ROWID, \(timestamp), 1, 0 FROM chat;
            INSERT INTO chat_message_join SELECT ROWID, ROWID FROM chat;
            """
        guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        return url
    }
}

private actor GroupNameLookup {
    var names: [String: String]
    var lastAddresses: Set<String> = []
    init(names: [String: String]) { self.names = names }
    func setNames(_ names: [String: String]) { self.names = names }
    func resolve(_ addresses: [String]) -> ContactResolution {
        lastAddresses = Set(addresses)
        return ContactResolution(names: names, unmatchedCount: lastAddresses.subtracting(names.keys).count, ambiguousCount: 0)
    }
}
