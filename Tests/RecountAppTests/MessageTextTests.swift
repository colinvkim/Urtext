import Foundation
import Testing
import CSQLite
import RecountCore
@testable import RecountApp

@Suite("Message text", .serialized)
@MainActor
struct MessageTextTests {
    @Test("Imports count emoji even if an earlier version had counting turned off")
    func emojiImport() async throws {
        let suite = "com.colinkim.Recount.emoji-state.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "countsEmoji")
        let store = AppStore(defaults: defaults, contactAccess: { .denied })
        #expect(!store.hasDataToForget)
        let url = try makeDatabase(text: "hello 🎉🎉")
        defer { try? FileManager.default.removeItem(at: url) }
        store.preset = .allTime
        #expect(await store.load(url))
        try await waitForStatistics(store)
        #expect(store.overviewReport?.emojis.first?.emoji == "🎉")
        #expect(store.overviewReport?.emojis.first?.sent == 2)
        #expect(defaults.object(forKey: "countsEmoji") == nil)
    }

    @Test("Search follows the imported source and date changes")
    func importedSource() async throws {
        let suite = "com.colinkim.Recount.word-search.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let url = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = AppStore(defaults: defaults, contactAccess: { .denied })
        await store.load(url)
        store.preset = .allTime
        store.refreshStatistics()
        try await waitForStatistics(store)
        let person = try #require(store.dataset?.people.first)
        let scope = StatisticsScope.person(person.id)
        let all = try await store.countWord("hello", for: scope)
        #expect(all.totalOccurrences == 3)

        store.preset = .custom
        store.customStart = Date(timeIntervalSinceReferenceDate: 700000000)
        store.customEnd = store.customStart
        store.refreshStatistics()
        try await waitForStatistics(store)
        #expect(try await store.countWord("hello", for: scope).totalOccurrences == 1)

        // The second file has the same message IDs and dates but different text.
        let other = try makeDatabase(text: "goodbye")
        defer { try? FileManager.default.removeItem(at: other) }
        await store.load(other)
        try await waitForStatistics(store)
        #expect(try await store.countWord("hello", for: scope).totalOccurrences == 0)
        #expect(try await store.countWord("goodbye", for: scope).totalOccurrences == 1)

        store.forgetData()
        await #expect(throws: CancellationError.self) { try await store.countWord("hello", for: scope) }
    }

    @Test("A count that can't read the database says why")
    func unreadableDatabase() async throws {
        let suite = "com.colinkim.Recount.word-search.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let url = try makeDatabase()
        let store = AppStore(defaults: defaults, contactAccess: { .denied })
        await store.load(url)
        store.preset = .allTime
        store.refreshStatistics()
        try await waitForStatistics(store)
        let person = try #require(store.dataset?.people.first)
        try FileManager.default.removeItem(at: url)

        let error = await #expect(throws: MessagesImportError.self) {
            try await store.countWord("hello", for: .person(person.id))
        }
        #expect(errorMessage(try #require(error)) == MessagesImportError.cannotOpen.message)
        #expect(errorMessage(WordSearchError.invalidWord) == "Enter one word.")
    }

    private func makeDatabase(text: String = "hello") throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("recount-message-text-\(UUID().uuidString).db")
        var connection: OpaquePointer?
        guard sqlite3_open(url.path, &connection) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        defer { sqlite3_close(connection) }
        let sql = """
            CREATE TABLE message (guid TEXT, date INTEGER, is_from_me INTEGER, text TEXT);
            CREATE TABLE handle (id TEXT);
            CREATE TABLE chat (style INTEGER, chat_identifier TEXT);
            CREATE TABLE chat_handle_join (chat_id INTEGER, handle_id INTEGER);
            CREATE TABLE chat_message_join (chat_id INTEGER, message_id INTEGER);
            INSERT INTO handle VALUES ('friend@example.com');
            INSERT INTO chat VALUES (45, 'friend@example.com');
            INSERT INTO chat_handle_join VALUES (1, 1);
            INSERT INTO message VALUES ('first', 700000000, 1, '\(text)'), ('second', 700086400, 0, 'hello hello');
            INSERT INTO chat_message_join VALUES (1, 1), (1, 2);
            """
        guard sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        return url
    }
}
