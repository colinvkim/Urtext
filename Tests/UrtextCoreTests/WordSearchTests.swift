import Foundation
import Testing
import UrtextCore

@Suite("Conversation word counts")
struct WordSearchTests {
    @Test("Attachment placeholders are unavailable for text analysis while captions remain searchable")
    func attachmentTextCoverage() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        let voice = archivedBody("\u{FFFC}").map { String(format: "%02X", $0) }.joined()
        let caption = archivedBody("\u{FFFC}caption 🌟").map { String(format: "%02X", $0) }.joined()
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'friend@example.com');
            INSERT INTO message (ROWID, guid, date, text, attributedBody, is_audio_message) VALUES
              (1, 'voice', 700000001, NULL, X'\(voice)', 1),
              (2, 'photos', 700000002, char(65532, 10, 32, 65532), NULL, 0),
              (3, 'caption', 700000003, 'first' || char(65532) || 'caption', NULL, 0),
              (4, 'archived', 700000004, char(65532), X'\(caption)', 0),
              (5, 'empty-column', 700000005, '', X'\(voice)', 0),
              (6, 'spaces', 700000006, char(32, 9, 160), X'\(caption)', 0),
              (7, 'empty-recording', 700000007, '', NULL, 1);
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let data = try MessagesImporter().load(from: fixture.url)
        let count = try MessageWordSearch.count("caption", in: data.messages, from: fixture.url)
        #expect(count.totalOccurrences == 3)
        #expect(count.unavailableMessages == 4)
        #expect(data.notes.contains(.messagesWithoutText(4)))
        let report = StatisticsEngine(dataset: data).report(in: DatePreset.allTime.resolve(availableDates: data.messages.map(\.date)))
        #expect(report.emojiAnalyzedMessages == 3)
        #expect(report.emojis.map(\.emoji) == ["🌟"])
        #expect(report.emojis.first?.total == 2)
    }

    @Test("Voice transcripts and strings in unrelated archives stay out of word and emoji counts")
    func voiceTranscript() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        let speech = "spoken 🍐"
        let attribute = [NSAttributedString.Key("IMAudioTranscription"): speech]
        func blob(_ object: Any) -> String {
            let data = typedstream(of: object)
            return "X'\(data.map { String(format: "%02X", $0) }.joined())'"
        }
        let recording = NSAttributedString(string: "\u{FFFC}", attributes: attribute)
        let caption = NSMutableAttributedString(string: "\u{FFFC}caption 🍎", attributes: attribute)
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'friend@example.com');
            INSERT INTO message (ROWID, guid, date, text, attributedBody, is_audio_message) VALUES
              (1, 'voice', 700000001, NULL, \(blob(recording)), 1),
              (2, 'caption', 700000002, char(65532), \(blob(caption)), 1),
              (3, 'unrelated', 700000003, char(65532), \(blob([speech])), 1);
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let data = try MessagesImporter().load(from: fixture.url)
        #expect(data.messages.map(\.emojiCounts) == [nil, ["🍎": 1], nil])
        #expect(data.messages.allSatisfy { $0.attachments == [.voiceMessage: 1] })
        let words = try MessageWordSearch.count("spoken", in: data.messages, from: fixture.url)
        #expect(words.totalOccurrences == 0)
        #expect(words.unavailableMessages == 2)
        #expect(try MessageWordSearch.count("caption", in: data.messages, from: fixture.url).totalOccurrences == 1)
    }

    @Test("An edit after import invalidates both plain and archived text until refresh")
    func editsAfterImport() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        let body = archivedBody("updated").map { String(format: "%02X", $0) }.joined()
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'friend@example.com');
            INSERT INTO message (ROWID, guid, date, date_edited, text) VALUES
              (1, 'first-edit', 700000000, 0, 'original'), (2, 'another-edit', 700000001, 700000002, 'original'),
              (3, 'unchanged', 700000003, 700000004, 'updated');
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let original = try MessagesImporter().load(from: fixture.url)
        try fixture.execute("""
            UPDATE message SET text = 'updated', date_edited = 700000005 WHERE ROWID = 1;
            UPDATE message SET text = NULL, attributedBody = X'\(body)', date_edited = 700000006 WHERE ROWID = 2;
            """)
        let stale = try MessageWordSearch.count("updated", in: original.messages, from: fixture.url)
        #expect(stale.totalOccurrences == 1)
        #expect(stale.unavailableMessages == 2)
        let refreshed = try MessagesImporter().load(from: fixture.url)
        let current = try MessageWordSearch.count("updated", in: refreshed.messages, from: fixture.url)
        #expect(current.totalOccurrences == 3)
        #expect(current.unavailableMessages == 0)
    }

    @Test("Only unique messages count toward search coverage on an older schema")
    func searchCoverageWithoutEditMetadata() throws {
        let fixture = try DatabaseFixture()
        try fixture.execute("""
            CREATE TABLE message (date INTEGER, is_from_me INTEGER, text TEXT);
            CREATE TABLE chat (style INTEGER, chat_identifier TEXT);
            CREATE TABLE chat_message_join (chat_id INTEGER, message_id INTEGER);
            INSERT INTO chat VALUES (45, 'a@example.com');
            INSERT INTO message VALUES (700000000, 1, 'hello');
            INSERT INTO chat_message_join VALUES (1, 1);
            """)
        let data = try MessagesImporter().load(from: fixture.url)
        let first = try #require(data.messages.first)
        var missing = first
        missing.id = "missing"
        missing.sourceRowID = nil
        var event = first
        event.id = "event"
        event.kind = .system
        let result = try MessageWordSearch.count("hello", in: [event, first, first, missing], from: fixture.url)
        #expect(result.totalMessages == 2)
        #expect(result.unavailableMessages == 1)
        #expect(result.sentOccurrences == 1)
    }

    @Test("Counts occurrences and matching messages using imported scope, dates, and exclusions")
    func conversationCounts() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        let body = archivedBody("Hello from the body").map { String(format: "%02X", $0) }.joined()
        try fixture.execute("""
            INSERT INTO handle (ROWID, id) VALUES (1, 'friend@example.com');
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES
              (1, 45, 'friend@example.com'), (2, 43, 'group'), (3, 45, 'friend@example.com');
            INSERT INTO chat_handle_join VALUES (1, 1), (2, 1), (3, 1);
            INSERT INTO message (ROWID, guid, date, is_from_me, handle_id, text, associated_message_type, item_type, date_edited) VALUES
              (1, 'sent', 700000000, 1, NULL, 'hello HELLO! shello hello123 hello_world', 0, 0, 700000001),
              (2, 'received', 700000001, 0, 1, '''Hello'' hello—hello.', 0, 0, 0),
              (3, 'SENT', 700000000, 1, NULL, 'hello hello hello hello hello', 0, 0, 0),
              (4, 'formatted', 700000002, 0, 1, NULL, 0, 0, 0),
              (5, 'reaction', 700000003, 0, 1, 'hello', 2000, 0, 0),
              (6, 'system', 700000004, 0, 1, 'hello', 0, 2, 0),
              (7, 'old', 699999999, 1, NULL, 'hello', 0, 0, 0),
              (8, 'group', 700000005, 1, NULL, 'hello hello hello hello', 0, 0, 0),
              (9, 'other-service', 700000006, 0, 1, 'Hello', 0, 0, 0),
              (10, 'unsent', 700000007, 1, NULL, 'hello', 0, 0, 0),
              (11, 'end-boundary', 700000010, 1, NULL, 'hello', 0, 0, 0),
              (12, 'body-only', 700000008, 0, 1, NULL, 0, 0, 0);
            UPDATE message SET is_sent = 0 WHERE ROWID = 10;
            UPDATE message SET attributedBody = X'\(body)' WHERE ROWID = 12;
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message WHERE ROWID NOT IN (8, 9);
            INSERT INTO chat_message_join VALUES (1, 1), (2, 8), (3, 9);
            """)
        let before = try Data(contentsOf: fixture.url)
        let dataset = try MessagesImporter().load(from: fixture.url)
        let range = DateRange(start: Date(timeIntervalSinceReferenceDate: 700000000),
                              end: Date(timeIntervalSinceReferenceDate: 700000010))
        let person = "address:friend@example.com"
        let engine = StatisticsEngine(dataset: dataset)
        let messages = engine.searchableMessages(for: .person(person), in: range)
        let count = try MessageWordSearch.count("  HeLLo  ", in: messages, from: fixture.url)
        #expect(count.word == "hello")
        #expect(count.totalOccurrences == 7)
        #expect(count.sentOccurrences == 2)
        #expect(count.receivedOccurrences == 5)
        #expect(count.matchingMessages == 4)
        #expect(count.searchedMessages == 4)
        #expect(count.totalMessages == 5)
        #expect(count.unavailableMessages == 1)
        let group = engine.searchableMessages(for: .group("group:group"), in: range)
        #expect(try MessageWordSearch.count("hello", in: group, from: fixture.url).totalOccurrences == 4)
        let excluded = StatisticsEngine(dataset: dataset, excludedPersonIDs: [person])
        #expect(excluded.searchableMessages(for: .person(person), in: range).isEmpty)
        #expect(excluded.searchableMessages(for: .group("group:group"), in: range).count == 1)
        #expect(StatisticsEngine(dataset: dataset, excludedConversationIDs: ["group:group"])
            .searchableMessages(for: .group("group:group"), in: range).isEmpty)
        #expect(try Data(contentsOf: fixture.url) == before)
    }

    @Test("Whole-word matching handles punctuation, contractions, Unicode, and literal input")
    func wordMatching() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'friend@example.com');
            INSERT INTO message (ROWID, guid, date, is_from_me, text) VALUES
              (1, 'words', 700000000, 1, 'Cat cat! catch scatter cat2 cat_name. can can’t CAN''T. ice ice-cream. Café CAFÉ cafe. [word] word. 123 1234. Straße hello1️⃣hello2⃣ hello3');
            INSERT INTO chat_message_join VALUES (1, 1);
            """)
        let dataset = try MessagesImporter().load(from: fixture.url)
        for (word, expected) in [("cat", 2), ("can", 1), ("can’t", 2), ("ice", 1), ("ice-cream", 1),
                                  ("café", 2), ("cafe", 1), ("word", 2), ("123", 1), ("missing", 0),
                                  ("STRASSE", 1), ("hello", 2), ("hello3", 1)] {
            let result = try MessageWordSearch.count(word, in: dataset.messages, from: fixture.url)
            #expect(result.totalOccurrences == expected, "Incorrect count for \(word)")
            #expect(result.matchingMessages == (expected > 0 ? 1 : 0))
        }
        let street = try MessageWordSearch.count("Straße", in: dataset.messages, from: fixture.url)
        #expect(street.word == "straße")
        for invalid in ["", "   ", "two words", ".*", "hello%", "' OR 1=1 --", "🎉", "1️⃣"] {
            #expect(throws: WordSearchError.self) {
                try MessageWordSearch.count(invalid, in: dataset.messages, from: fixture.url)
            }
        }
    }

    @Test("Unavailable text, removed rows, replacement rows, and older schemas report partial coverage")
    func unavailableContent() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'friend@example.com');
            INSERT INTO message (ROWID, guid, date, is_from_me, text) VALUES
              (1, 'replaced', 700000000, 1, 'hello'), (2, 'deleted', 700000001, 1, 'hello'),
              (3, NULL, 700000002, 0, 'hello hello'), (4, 'empty', 700000003, 1, '');
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let messages = try MessagesImporter().load(from: fixture.url).messages
        try fixture.execute("UPDATE message SET guid = 'replacement' WHERE ROWID = 1; DELETE FROM message WHERE ROWID = 2;")
        let count = try MessageWordSearch.count("hello", in: messages, from: fixture.url)
        #expect(count.totalOccurrences == 2)
        #expect(count.searchedMessages == 1)
        #expect(count.unavailableMessages == 3)
        try fixture.execute("ALTER TABLE message DROP COLUMN text;")
        let oldSchema = try MessageWordSearch.count("hello", in: messages, from: fixture.url)
        #expect(oldSchema.totalOccurrences == 0)
        #expect(oldSchema.searchedMessages == 0)
        #expect(oldSchema.unavailableMessages == 4)
    }

    @Test("Large conversations search every batch and cancellation abandons a count")
    func largeConversationAndCancellation() async throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'friend@example.com');
            WITH RECURSIVE ids(n) AS (VALUES(1) UNION ALL SELECT n + 1 FROM ids WHERE n < 1001)
            INSERT INTO message (ROWID, guid, date, is_from_me, text)
              SELECT n, 'message-' || n, 700000000 + n, n % 2, 'hello hello' FROM ids;
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let messages = try MessagesImporter().load(from: fixture.url).messages
        let count = try MessageWordSearch.count("hello", in: messages, from: fixture.url)
        #expect(count.totalOccurrences == 2002)
        #expect(count.searchedMessages == 1001)
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try MessageWordSearch.count("hello", in: messages, from: fixture.url)
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
    }

    @Test("Words count in languages written without spaces or with invisible joiners")
    func otherWritingSystems() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'friend@example.com');
            INSERT INTO message (ROWID, guid, date, is_from_me, text) VALUES
              (1, 'chinese', 700000000, 1, '你好吗？你好'), (2, 'japanese', 700000001, 1, '明日は東京に行く'),
              (3, 'thai', 700000002, 1, 'ขอบคุณมาก'), (4, 'persian', 700000003, 1, 'من می\u{200C}خواهم'),
              (5, 'korean', 700000004, 1, '안녕 친구야');
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let messages = try MessagesImporter().load(from: fixture.url).messages
        for (word, expected) in [("你好", 2), ("東京", 1), ("ขอบคุณ", 1), ("می\u{200C}خواهم", 1), ("می", 0), ("안녕", 1), ("친구", 0)] {
            let result = try MessageWordSearch.count(word, in: messages, from: fixture.url)
            #expect(result.totalOccurrences == expected, "Incorrect count for \(word)")
        }
    }
}
