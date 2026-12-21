import Foundation
import Testing
import CSQLite
@testable import UrtextCore

@Suite("Messages metadata import")
struct ImporterTests {
    @Test("Group preference spans all copies of a GUID and is reported once", arguments: [true, false])
    func duplicateGUIDInDifferentChats(groupFirst: Bool) throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'a@example.com'), (2, 43, 'group');
            INSERT INTO handle (ROWID, id) VALUES (3, 'b@example.com');
            INSERT INTO message (ROWID, guid, date, handle_id, date_edited, message_summary_info) VALUES
              (1, 'same', 700000000, \(groupFirst ? 3 : 0), 0, NULL),
              (2, 'SAME', 700000001, \(groupFirst ? 0 : 3), 700000002, \(try summary(edited: ["0"]))),
              (3, 'same', 700000003, 0, 0, NULL);
            INSERT INTO chat_message_join VALUES (\(groupFirst ? 2 : 1), 1), (\(groupFirst ? 1 : 2), 2), (1, 3), (2, 3);
            """)
        let data = try MessagesImporter().load(from: fixture.url)
        #expect(data.messages.count == 1)
        #expect(data.messages.first?.conversationID == "group:group")
        #expect(data.messages.first?.senderID == "address:b@example.com")
        #expect(data.messages.first?.sourceRowID == 1)
        #expect(data.messages.first?.isEdited == true)
        #expect(data.notes.contains(.multipleConversations(1)))
        #expect(data.notes.contains(.duplicateMessages(2)))
        #expect(StatisticsEngine(dataset: data).allPeople.isEmpty)
    }

    @Test("Copies share voice flags and count each visible attachment once per message", arguments: [true, false])
    func duplicateMedia(emptyFirst: Bool) throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        let voice = emptyFirst ? 2 : 1
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'a@example.com');
            INSERT INTO message (ROWID, guid, date) VALUES
              (1, 'voice', 700000001), (2, 'VOICE', 700000001),
              (3, 'photos', 700000002), (4, 'PHOTOS', 700000002), (5, 'photos', 700000002),
              (6, 'other', 700000003);
            UPDATE message SET is_audio_message = 1 WHERE ROWID = \(voice);
            INSERT INTO attachment (ROWID, mime_type, hide_attachment) VALUES
              (1, 'image/png', 0), (2, 'image/png', 0), (3, 'image/jpeg', 0), (4, 'image/png', 1);
            INSERT INTO message_attachment_join VALUES
              (\(voice + 2), 1), (\(voice + 2), 1), (\(voice + 2), 2), (5, 2), (5, 3), (5, 4), (6, 1);
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let data = try MessagesImporter().load(from: fixture.url)
        #expect(data.messages.map(\.attachments) == [[.voiceMessage: 1], [.photo: 3], [.photo: 1]])
        let report = StatisticsEngine(dataset: data).report(in: DatePreset.allTime.resolve(availableDates: data.messages.map(\.date)))
        #expect(report.total == 3)
        #expect(report.attachments.photoSenders == [PersonCount(personID: "address:a@example.com", count: 4)])
        #expect(report.attachments.voiceMessageSenders == [PersonCount(personID: "address:a@example.com", count: 1)])
    }

    @Test("A newer edit supplies words and emoji without moving the message to another day")
    func duplicateEdits() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        let edited = try summary(edited: ["0"])
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'a@example.com');
            INSERT INTO message (ROWID, guid, date, text, date_edited, message_summary_info) VALUES
              (1, 'edit', 700000000, 'before 🍏', 0, NULL),
              (2, 'EDIT', 700100000, 'current 🍎', 700100003, \(edited)),
              (3, 'edit', 700000000, 'older 🍐', 700100002, \(edited)),
              (4, 'incomplete', 700000001, NULL, 0, NULL),
              (5, 'INCOMPLETE', 700000001, 'caption 🎉', 0, NULL);
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let data = try MessagesImporter().load(from: fixture.url)
        let range = DateRange(start: Date(timeIntervalSinceReferenceDate: 700000000),
                              end: Date(timeIntervalSinceReferenceDate: 700000002))
        let messages = StatisticsEngine(dataset: data).searchableMessages(for: .all, in: range)
        #expect(messages.map(\.id) == ["edit", "incomplete"])
        #expect(messages.map(\.emojiCounts) == [["🍎": 1], ["🎉": 1]])
        #expect(messages.first?.isEdited == true)
        for (word, expected) in [("current", 1), ("before", 0), ("older", 0), ("caption", 1)] {
            let result = try MessageWordSearch.count(word, in: messages, from: fixture.url)
            #expect(result.totalOccurrences == expected)
        }
        try fixture.execute("UPDATE message SET date_edited = 700100004 WHERE ROWID = 2;")
        let stale = try MessageWordSearch.count("current", in: messages, from: fixture.url)
        #expect(stale.unavailableMessages == 1)
        #expect(stale.totalOccurrences == 0)
    }

    @Test("Copies preserve nanosecond edit order and combine text and metadata from the same revision",
          arguments: [true, false])
    func duplicateRevisions(currentFirst: Bool) throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        let current = currentFirst ? 1 : 2
        let other = currentFirst ? 2 : 1
        let edited = try summary(edited: ["0"])
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'a@example.com');
            INSERT INTO message (ROWID, guid, date, text, date_edited, message_summary_info) VALUES
              (\(current), 'precise', 700000000, 'current 🍎', 700000001000000001, \(edited)),
              (\(other), 'precise', 700000000, 'older 🍐', 700000001000000000, \(edited)),
              (\(current + 2), 'split', 700000001, 'current 🍎', 700000003, NULL),
              (\(other + 2), 'split', 700000001, NULL, 700000003, \(edited)),
              (\(current + 4), 'missing', 700000002, NULL, 700000005, \(edited)),
              (\(other + 4), 'missing', 700000002, 'older 🍐', 700000004, \(edited));
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let data = try MessagesImporter().load(from: fixture.url)
        #expect(data.messages.map(\.emojiCounts) == [["🍎": 1], ["🍎": 1], nil])
        #expect(data.notes.contains(.editedMessages(3)))
        let words = try MessageWordSearch.count("current", in: data.messages, from: fixture.url)
        #expect(words.totalOccurrences == 2)
        #expect(words.unavailableMessages == 1)
        #expect(try MessageWordSearch.count("older", in: data.messages, from: fixture.url).totalOccurrences == 0)
    }

    @Test("Undo Send supersedes older copies without erasing a surviving caption", arguments: [true, false])
    func duplicateRetractions(unsentFirst: Bool) throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        let original = unsentFirst ? 2 : 1
        let retraction = unsentFirst ? 1 : 2
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'a@example.com');
            INSERT INTO message (ROWID, guid, date, text, date_edited, message_summary_info) VALUES
              (\(original), 'gone', 700000000, 'withdrawn 🍏', 700000003, \(try summary(edited: ["0"]))),
              (\(retraction), 'GONE', 700000000, NULL, 700000004, \(try summary(unsent: [0]))),
              (\(original + 2), 'partial', 700000001, 'withdrawn 🍐', 0, NULL),
              (\(retraction + 2), 'PARTIAL', 700000001, 'caption 🍎', 700000004, \(try summary(unsent: [1], parts: 2))),
              (5, 'residual', 700000002, 'withdrawn 🍒', 700000004, \(try summary(unsent: [0])));
            INSERT INTO attachment (ROWID, mime_type) VALUES (1, 'image/jpeg');
            INSERT INTO message_attachment_join VALUES (\(original + 2), 1), (5, 1);
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let data = try MessagesImporter().load(from: fixture.url)
        #expect(data.messages.map(\.isEdited) == [false, false, false])
        #expect(data.messages.map(\.emojiCounts) == [nil, ["🍎": 1], nil])
        #expect(data.messages.allSatisfy { $0.attachments.isEmpty })
        #expect(data.notes.contains(.retractedMessages(byMe: 0, byOthers: 3)))
        #expect(try MessageWordSearch.count("withdrawn", in: data.messages, from: fixture.url).totalOccurrences == 0)
        #expect(try MessageWordSearch.count("caption", in: data.messages, from: fixture.url).totalOccurrences == 1)
    }

    @Test("Partial Undo Send and edit histories identify the latest copy even with tied or absent dates",
          arguments: [true, false])
    func progressiveSummaries(currentFirst: Bool) throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        let current = currentFirst ? 1 : 2
        let other = currentFirst ? 2 : 1
        let firstUndo = try summary(unsent: [0], parts: 3)
        let secondUndo = try summary(unsent: [0, 1], parts: 3)
        let firstEdit = try summary(edited: ["0"], editDates: [700000003, 700000004])
        let secondEdit = try summary(edited: ["0"], editDates: [700000003, 700000004, 700000005.5])
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'a@example.com');
            INSERT INTO message (ROWID, guid, date, text, date_edited, message_summary_info) VALUES
              (\(current), 'caption', 700000000, NULL, 0, \(secondUndo)),
              (\(other), 'caption', 700000000, 'older 🍐', 0, \(firstUndo)),
              (\(current + 2), 'video', 700000001, NULL, 700000004, \(secondUndo)),
              (\(other + 2), 'video', 700000001, NULL, 700000004, \(firstUndo)),
              (\(current + 4), 'edited', 700000002, 'current 🍎', NULL, \(secondEdit)),
              (\(other + 4), 'edited', 700000002, 'older 🍐', NULL, \(firstEdit));
            INSERT INTO attachment (ROWID, mime_type) VALUES (1, 'image/gif'), (2, 'video/mp4');
            INSERT INTO message_attachment_join VALUES
              (1, 1), (2, 1), (3, 1), (4, 1), (\(other + 2), 2);
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let data = try MessagesImporter().load(from: fixture.url)
        #expect(data.messages.map(\.attachments) == [[.gif: 1], [.gif: 1], [:]])
        #expect(data.messages.map(\.emojiCounts) == [nil, nil, ["🍎": 1]])
        #expect(data.notes.contains(.retractedMessages(byMe: 0, byOthers: 2)))
        #expect(try MessageWordSearch.count("older", in: data.messages, from: fixture.url).totalOccurrences == 0)
        #expect(try MessageWordSearch.count("current", in: data.messages, from: fixture.url).totalOccurrences == 1)
    }

    @Test("A caption edit preserves photos when both copies withdrew the same part", arguments: [true, false])
    func compatibleCopies(currentFirst: Bool) throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        let current = currentFirst ? 1 : 2
        let other = currentFirst ? 2 : 1
        let previous = try summary(edited: ["2"], unsent: [0], parts: 3, editDates: [700000004])
        let latest = try summary(edited: ["2"], unsent: [0], parts: 3, editDates: [700000004, 700000005])
        let same = try summary(edited: ["0"], editDates: [700000006])
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'a@example.com');
            INSERT INTO message (ROWID, guid, date, text, date_edited, message_summary_info) VALUES
              (\(current), 'edited', 700000000, 'caption 🍎', 700000005, \(latest)),
              (\(other), 'edited', 700000000, 'older 🍐', 700000004, \(previous)),
              (\(current + 2), 'empty', 700000001, 'caption 🍎', 0, NULL),
              (\(other + 2), 'empty', 700000001, '', 0, NULL),
              (\(current + 4), 'split', 700000002, 'caption 🍎', 0, \(same)),
              (\(other + 4), 'split', 700000002, NULL, 700000006, \(same));
            INSERT INTO attachment (ROWID, mime_type) VALUES (1, 'image/jpeg');
            INSERT INTO message_attachment_join VALUES (\(other), 1);
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let data = try MessagesImporter().load(from: fixture.url)
        #expect(data.messages.first?.attachments == [.photo: 1])
        #expect(data.messages.map(\.emojiCounts) == [["🍎": 1], ["🍎": 1], ["🍎": 1]])
        #expect(try MessageWordSearch.count("caption", in: data.messages, from: fixture.url).totalOccurrences == 3)
        #expect(try MessageWordSearch.count("older", in: data.messages, from: fixture.url).totalOccurrences == 0)
    }

    @Test("Conflicting Undo Sends need a copy that accounts for every withdrawn part", arguments: [true, false])
    func conflictingWithdrawals(captionFirst: Bool) throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        let caption = captionFirst ? 1 : 2
        let video = captionFirst ? 2 : 1
        let noCaption = try summary(unsent: [0], parts: 4)
        let noVideo = try summary(unsent: [1], parts: 4)
        let both = try summary(unsent: [0, 1], parts: 4)
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'a@example.com');
            INSERT INTO message (ROWID, guid, date, text, message_summary_info) VALUES
              (\(caption), 'conflict', 700000000, 'withdrawn 🍐', \(noVideo)),
              (\(video), 'conflict', 700000000, NULL, \(noCaption)),
              (\(caption + 2), 'resolved', 700000001, 'withdrawn 🍐', \(noVideo)),
              (\(video + 2), 'resolved', 700000001, NULL, \(noCaption)),
              (5, 'resolved', 700000001, 'survives 🍎', \(both));
            INSERT INTO attachment (ROWID, mime_type) VALUES (1, 'video/mp4'), (2, 'image/gif');
            INSERT INTO message_attachment_join VALUES (\(video), 1), (\(video + 2), 1), (5, 2);
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let data = try MessagesImporter().load(from: fixture.url)
        #expect(data.messages.map(\.attachments) == [[:], [.gif: 1]])
        #expect(data.messages.map(\.emojiCounts) == [nil, ["🍎": 1]])
        #expect(data.notes.contains(.retractedMessages(byMe: 0, byOthers: 2)))
        #expect(try MessageWordSearch.count("withdrawn", in: data.messages, from: fixture.url).totalOccurrences == 0)
        #expect(try MessageWordSearch.count("survives", in: data.messages, from: fixture.url).totalOccurrences == 1)
    }

    @Test("Counts real messages once, including attachment-only and multipart messages")
    func messageDeduplication() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            INSERT INTO handle (ROWID, id, service) VALUES (1, '+1 (415) 555-0101', 'iMessage'), (2, '+14155550101', 'SMS');
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, '+14155550101'), (2, 45, '+14155550101');
            INSERT INTO chat_handle_join VALUES (1, 1), (2, 2);
            INSERT INTO message (ROWID, guid, date, is_from_me, handle_id, service, text) VALUES
              (1, 'multipart', 700000000000000000, 1, 0, 'iMessage', 'private text'),
              (2, 'attachment-only', 700000001000000000, 0, 1, 'MMS', NULL),
              (3, 'MULTIPART', 700000000000000000, 1, 0, 'SMS', 'duplicate private text'),
              (4, 'reply', 700000003000000000, 0, 2, 'RCS', 'private text');
            INSERT INTO chat_message_join VALUES (1, 1), (1, 1), (2, 1), (1, 2), (2, 3), (2, 4);
            INSERT INTO message_attachment_join VALUES (1, 1), (1, 2), (1, 3), (2, 4), (2, 5);
            """)
        let before = try Data(contentsOf: fixture.url)
        let dataset = try MessagesImporter().load(from: fixture.url)
        #expect(dataset.messages.filter { $0.kind == .message }.count == 3)
        #expect(dataset.messages.filter(\.isFromMe).count == 1)
        #expect(dataset.people.count == 1)
        #expect(dataset.conversations.count == 1)
        #expect(dataset.conversations.first?.isGroup == false)
        #expect(try Data(contentsOf: fixture.url) == before)
        let encoded = String(decoding: try JSONEncoder().encode(dataset), as: UTF8.self)
        #expect(!encoded.contains("private text"))
        #expect(dataset.notes == [.duplicateMessages(1), .messagesWithoutText(1)])
    }

    @Test("Emoji analysis counts canonical messages and retains no message text")
    func emojiAnalysis() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'person@example.com');
            INSERT INTO message (ROWID, guid, date, is_from_me, text, associated_message_type, date_edited) VALUES
              (1, 'original', 700000000, 1, 'private sentence 😂😂' || char(0) || ' 👩🏽‍💻', 0, 700000020),
              (2, 'missing-text', 700000001, 0, NULL, 0, 0),
              (3, 'no-emoji', 700000002, 0, 'another private sentence', 0, 0),
              (4, 'reaction', 700000003, 0, '😂', 2006, 0),
              (5, 'ORIGINAL', 700000004, 1, '🎉🎉🎉', 0, 0),
              (6, 'empty-text', 700000005, 1, '', 0, 0),
              (7, 'orphan', 700000006, 1, '🎉', 0, 0),
              (8, 'invalid-date', 0, 1, '🎉', 0, 0);
            UPDATE message SET attributedBody = X'FF010203', payload_data = X'FE010203', message_summary_info = X'FD010203';
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message WHERE ROWID != 7;
            INSERT INTO chat_message_join VALUES (1, 1);
            """)
        let before = try Data(contentsOf: fixture.url)
        let dataset = try MessagesImporter().load(from: fixture.url)
        #expect(dataset.messages.count == 5)
        #expect(dataset.messages.first { $0.id == "original" }?.emojiCounts == ["😂": 2, "👩🏽‍💻": 1])
        #expect(dataset.messages.first { $0.id == "missing-text" }?.emojiCounts == nil)
        #expect(dataset.messages.first { $0.id == "no-emoji" }?.emojiCounts == [:])
        #expect(dataset.messages.first { $0.id == "empty-text" }?.emojiCounts == [:])
        #expect(dataset.messages.filter { $0.kind != .message }.allSatisfy { $0.emojiCounts == nil })
        #expect(try Data(contentsOf: fixture.url) == before)
        #expect(dataset.notes.contains(.messagesWithoutText(1)))
        let encoded = String(decoding: try JSONEncoder().encode(dataset), as: UTF8.self)
        #expect(!encoded.contains("private sentence"))
        #expect(!encoded.contains("attributedBody"))
        #expect(!encoded.contains("🎉"))
    }

    @Test("Emoji are counted from the archived body when the text column is empty")
    func emojiFromBody() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        let hex = archivedBody("see you soon 🎉🎉").map { String(format: "%02X", $0) }.joined()
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'person@example.com');
            INSERT INTO message (ROWID, guid, date, is_from_me, text, attributedBody) VALUES
              (1, 'body-only', 700000000, 0, NULL, X'\(hex)'),
              (2, 'damaged-body', 700000001, 0, NULL, X'FF0102');
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let dataset = try MessagesImporter().load(from: fixture.url)
        #expect(dataset.messages.first { $0.id == "body-only" }?.emojiCounts == ["🎉": 2])
        #expect(dataset.messages.first { $0.id == "damaged-body" }?.emojiCounts == nil)
        #expect(dataset.notes == [.messagesWithoutText(1)])
        let encoded = String(decoding: try JSONEncoder().encode(dataset), as: UTF8.self)
        #expect(!encoded.contains("see you soon"))
    }

    @Test("Group chat rows linked across services in chat_lookup are one group")
    func linkedGroupRows() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            CREATE TABLE chat_lookup (identifier TEXT NOT NULL, domain TEXT NOT NULL, chat INTEGER NOT NULL, priority INTEGER DEFAULT 0);
            INSERT INTO handle (ROWID, id) VALUES (1, '+15550000001'), (2, '+15550000002');
            INSERT INTO chat (ROWID, style, chat_identifier, display_name) VALUES
              (1, 43, 'chat-imessage', 'Climbing'), (2, 43, 'chat-rcs', NULL), (3, 43, 'chat-other', NULL);
            INSERT INTO chat_handle_join VALUES (1, 1), (1, 2), (2, 1), (2, 2), (3, 1), (3, 2);
            INSERT INTO chat_lookup VALUES ('group-1', 'iMessageGroupID', 1, 0), ('group-1', 'RCSConversationID', 2, 0),
              ('group-2', 'iMessageGroupID', 3, 0);
            INSERT INTO message (ROWID, guid, date, is_from_me) VALUES
              (1, 'a', 700000000, 1), (2, 'b', 700000001, 0), (3, 'c', 700000002, 0);
            INSERT INTO chat_message_join VALUES (1, 1), (2, 2), (3, 3);
            """)
        let dataset = try MessagesImporter().load(from: fixture.url)
        let groups = dataset.conversations.filter(\.isGroup)
        #expect(groups.map(\.id).sorted() == ["group:chat-imessage", "group:chat-other"])
        #expect(groups.first { $0.id == "group:chat-imessage" }?.title == "Climbing")
        #expect(dataset.messages.filter { $0.conversationID == "group:chat-imessage" }.count == 2)
    }

    @Test("Only group rows anchor links, even when older direct or missing rows share the identifier")
    func linkedGroupsIgnoreNonGroups() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            CREATE TABLE chat_lookup (identifier TEXT, chat INTEGER);
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES
              (1, 45, 'a@example.com'), (2, 43, 'g1'), (3, 43, 'g2'), (4, 43, 'g2'), (5, 43, 'g3'), (6, 43, 'other');
            INSERT INTO chat_lookup VALUES ('shared', 0), ('shared', 1), ('shared', 2), ('shared', 3),
              ('another', 4), ('another', 5), ('unrelated', 1), ('unrelated', 6);
            INSERT INTO message (ROWID, guid, date, is_from_me) SELECT ROWID, 'm' || ROWID, 700000000 + ROWID, 1 FROM chat;
            INSERT INTO chat_message_join SELECT ROWID, ROWID FROM chat;
            """)
        let data = try MessagesImporter().load(from: fixture.url)
        #expect(data.conversations.map(\.id) == ["direct:address:a@example.com", "group:g1", "group:other"])
        #expect(data.messages.count { $0.conversationID == "group:g1" } == 4)
    }

    @Test("Database authorizer permits message text and blocks other content and writes")
    func contentAuthorizer() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("ALTER TABLE message ADD COLUMN subject TEXT; CREATE TABLE other (text TEXT);")
        let database = try MetadataDatabase(url: fixture.url)
        for field in ["text", "attributedBody", "message_summary_info"] {
            try database.execute("SELECT \(field) FROM message")
        }
        for field in ["subject", "payload_data"] {
            #expect(throws: MessagesImportError.self) { try database.execute("SELECT \(field) FROM message") }
        }
        for field in ["filename", "transfer_name"] {
            #expect(throws: MessagesImportError.self) { try database.execute("SELECT \(field) FROM attachment") }
        }
        #expect(throws: MessagesImportError.self) { try database.execute("SELECT text FROM other") }
        #expect(throws: MessagesImportError.self) { try database.execute("DELETE FROM message") }
        #expect(throws: MessagesImportError.self) { try database.execute("PRAGMA user_version = 1") }
    }

    @Test("Emoji analysis tolerates databases without a plain-text column")
    func emojiAnalysisWithoutTextColumn() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            ALTER TABLE message DROP COLUMN text;
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'person@example.com');
            INSERT INTO message (ROWID, guid, date, is_from_me) VALUES (1, 'no-text-column', 700000000, 1);
            INSERT INTO chat_message_join VALUES (1, 1);
            """)
        let dataset = try MessagesImporter().load(from: fixture.url)
        #expect(dataset.messages.count == 1)
        #expect(dataset.messages[0].emojiCounts == nil)
        #expect(dataset.notes == [.messagesWithoutText(1)])
    }

    @Test("Tapbacks, custom emoji, removals, edits, and group events are separate")
    func eventClassification() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            INSERT INTO handle (ROWID, id) VALUES (1, 'person@example.com');
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'person@example.com');
            INSERT INTO chat_handle_join VALUES (1, 1);
            INSERT INTO message (ROWID, guid, date, is_from_me, associated_message_type, item_type, group_action_type, date_edited) VALUES
              (1, 'original', 700000000, 1, 0, 0, 0, 700000020),
              (2, 'love', 700000001, 0, 2000, 0, 0, 0),
              (3, 'remove-love', 700000002, 1, 3000, 0, 0, 0),
              (4, 'emoji', 700000003, 0, 2006, 0, 0, 0),
              (5, 'remove-emoji', 700000004, 1, 3006, 0, 0, 0),
              (6, 'sticker', 700000005, 0, 1000, 0, 0, 0),
              (7, 'new-sticker', 700000006, 1, 2007, 0, 0, 0),
              (8, 'remove-sticker', 700000007, 0, 3007, 0, 0, 0),
              (9, 'rename', 700000008, 1, 0, 2, 0, 0),
              (10, 'join', 700000009, 0, 0, 0, 1, 0),
              (11, 'audio-kept', 700000010, 1, 0, 5, 0, 0),
              (12, 'shareplay', 700000011, 0, 0, 6, 0, 0),
              (13, 'future-associated', 700000012, 1, 9999, 0, 0, 0),
              (14, 'future-item', 700000013, 0, 0, 50, 0, 0),
              (15, 'poll-vote', 700000014, 1, 4000, 0, 0, 0),
              (16, 'standard-2', 700000015, 0, 2, 0, 0, 0),
              (17, 'standard-3', 700000016, 1, 3, 0, 0, 0),
              (18, 'transcript-sharing-stopped', 700000017, 0, 0, 7, 0, 0),
              (19, 'emergency-location', 700000018, 1, 0, 8, 0, 0);
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let dataset = try MessagesImporter().load(from: fixture.url)
        #expect(dataset.messages.filter { $0.kind == .message }.count == 3)
        #expect(dataset.messages.filter { $0.kind == .reaction }.count == 7)
        #expect(dataset.messages.filter { $0.kind == .system }.count == 9)
        #expect(dataset.messages.first { $0.id == "original" }?.kind == .message)
        #expect(dataset.notes.contains(.unrecognizedEvents(2)))
        #expect(dataset.messages.filter { $0.kind != .reaction }.allSatisfy { $0.reaction == nil })
        // This schema has no emoji column, so the emoji reaction can't say which emoji it was.
        #expect(dataset.messages.first { $0.id == "emoji" }?.reaction == Reaction(tapback: .emoji(nil), targetID: nil))
    }

    @Test("Every reaction code keeps its tapback, removal, target, and part")
    func reactionDetail() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            ALTER TABLE message ADD COLUMN associated_message_emoji TEXT;
            INSERT INTO handle (ROWID, id) VALUES (1, 'person@example.com');
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'person@example.com');
            INSERT INTO chat_handle_join VALUES (1, 1);
            INSERT INTO message (ROWID, guid, date, is_from_me, handle_id, associated_message_type,
                                 associated_message_guid, associated_message_emoji) VALUES
              (1, 'AB12-TARGET', 700000000, 1, 0, 0, NULL, NULL),
              (2, 'love', 700000001, 0, 1, 2000, 'p:0/AB12-TARGET', NULL),
              (3, 'like', 700000002, 0, 1, 2001, 'p:12/AB12-TARGET', NULL),
              (4, 'dislike', 700000003, 0, 1, 2002, 'bp:AB12-TARGET', NULL),
              (5, 'laugh', 700000004, 0, 1, 2003, 'AB12-TARGET', NULL),
              (6, 'emphasize', 700000005, 0, 1, 2004, 'p:0/AB12-TARGET', NULL),
              (7, 'question', 700000006, 0, 1, 2005, 'p:0/AB12-TARGET', NULL),
              (8, 'emoji', 700000007, 0, 1, 2006, 'p:0/AB12-TARGET', '🫶🏽'),
              (9, 'sticker', 700000008, 0, 1, 2007, 'p:0/AB12-TARGET', NULL),
              (10, 'old-sticker', 700000009, 0, 1, 1000, 'p:0/AB12-TARGET', NULL),
              (11, 'unlove', 700000010, 0, 1, 3000, 'p:0/AB12-TARGET', NULL),
              (12, 'unlike', 700000011, 0, 1, 3001, 'p:0/AB12-TARGET', NULL),
              (13, 'undislike', 700000012, 0, 1, 3002, 'p:0/AB12-TARGET', NULL),
              (14, 'unlaugh', 700000013, 0, 1, 3003, 'p:0/AB12-TARGET', NULL),
              (15, 'unemphasize', 700000014, 0, 1, 3004, 'p:0/AB12-TARGET', NULL),
              (16, 'unquestion', 700000015, 0, 1, 3005, 'p:0/AB12-TARGET', NULL),
              (17, 'unemoji', 700000016, 0, 1, 3006, 'p:0/AB12-TARGET', '🫶🏽'),
              (18, 'unsticker', 700000017, 0, 1, 3007, 'p:0/AB12-TARGET', NULL),
              (19, 'untargeted', 700000018, 1, 0, 2000, NULL, NULL);
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let dataset = try MessagesImporter().load(from: fixture.url)
        let target = "ab12-target"
        let expected: [String: Reaction] = [
            "love": Reaction(tapback: .loved, targetID: target),
            "like": Reaction(tapback: .liked, targetID: target, targetPart: 12),
            "dislike": Reaction(tapback: .disliked, targetID: target),
            "laugh": Reaction(tapback: .laughed, targetID: target),
            "emphasize": Reaction(tapback: .emphasized, targetID: target),
            "question": Reaction(tapback: .questioned, targetID: target),
            "emoji": Reaction(tapback: .emoji("🫶🏽"), targetID: target),
            "sticker": Reaction(tapback: .sticker, targetID: target),
            "old-sticker": Reaction(placingStickerOn: target),
            "unlove": Reaction(tapback: .loved, isRemoval: true, targetID: target),
            "unlike": Reaction(tapback: .liked, isRemoval: true, targetID: target),
            "undislike": Reaction(tapback: .disliked, isRemoval: true, targetID: target),
            "unlaugh": Reaction(tapback: .laughed, isRemoval: true, targetID: target),
            "unemphasize": Reaction(tapback: .emphasized, isRemoval: true, targetID: target),
            "unquestion": Reaction(tapback: .questioned, isRemoval: true, targetID: target),
            "unemoji": Reaction(tapback: .emoji("🫶🏽"), isRemoval: true, targetID: target),
            "unsticker": Reaction(tapback: .sticker, isRemoval: true, targetID: target),
            "untargeted": Reaction(tapback: .loved, targetID: nil)
        ]
        let imported = Dictionary(uniqueKeysWithValues: dataset.messages.map { ($0.id, $0) })
        for (id, reaction) in expected {
            #expect(imported[id]?.kind == .reaction, "\(id)")
            #expect(imported[id]?.reaction == reaction, "\(id)")
        }
        #expect(imported[target]?.kind == .message)
        #expect(imported[target]?.reaction == nil)
    }

    @Test("Groups count outgoing messages once and never become direct contacts")
    func groupMapping() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            INSERT INTO handle (ROWID, id) VALUES (1, 'person@example.com'), (2, 'friend@example.com');
            INSERT INTO chat (ROWID, style, chat_identifier, display_name) VALUES
              (1, 45, 'person@example.com', NULL), (2, 43, 'chat-single-member', 'Old friends'),
              (3, NULL, 'chat-two-members', 'Trip'), (4, 43, 'chat-no-members', NULL);
            INSERT INTO chat_handle_join VALUES (1, 1), (2, 1), (3, 1), (3, 2);
            INSERT INTO message (ROWID, guid, date, is_from_me, handle_id) VALUES
              (1, 'direct', 700000000, 0, 1), (2, 'group-outgoing', 700000001, 1, 0),
              (3, 'group-incoming', 700000002, 0, 2), (4, 'unknown', 700000003, 0, 88),
              (5, 'ambiguous', 700000004, 1, 0), (6, 'orphan', 700000005, 0, 1),
              (7, 'missing-sender', 700000006, 0, 0);
            INSERT INTO chat_message_join VALUES (1, 1), (2, 2), (3, 3), (3, 4), (1, 5), (3, 5), (4, 7);
            """)
        let dataset = try MessagesImporter().load(from: fixture.url)
        #expect(dataset.messages.count == 6)
        #expect(dataset.conversations.filter(\.isGroup).count == 3)
        #expect(dataset.messages.first { $0.id == "group-outgoing" }?.conversationID == "group:chat-single-member")
        #expect(dataset.messages.first { $0.id == "ambiguous" }?.conversationID == "group:chat-two-members")
        #expect(dataset.messages.first { $0.id == "unknown" }?.senderID == "unknown:handle:88")
        #expect(dataset.messages.first { $0.id == "missing-sender" }?.senderID != nil)
        #expect(dataset.notes.contains(.orphanedRecords(1)))
        #expect(dataset.notes.contains(.multipleConversations(1)))
    }

    @Test("Missing, empty, and blank group titles import as no title")
    func generatedGroupNames() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            INSERT INTO handle (ROWID, id) VALUES (1, '+14155550101'), (2, 'alice@example.com');
            INSERT INTO chat (ROWID, style, chat_identifier, display_name) VALUES
              (1, 43, 'null-title', NULL), (2, 43, 'empty-title', ''),
              (3, 43, 'whitespace-title', '   '), (4, 43, 'no-members', NULL);
            INSERT INTO chat_handle_join VALUES (1, 1), (1, 2), (2, 1), (2, 2), (3, 1), (3, 2);
            INSERT INTO message (ROWID, guid, date, is_from_me)
              SELECT ROWID, 'group-' || ROWID, 700000000 + ROWID, 1 FROM chat;
            INSERT INTO chat_message_join SELECT ROWID, ROWID FROM chat;
            """)
        let dataset = try MessagesImporter().load(from: fixture.url)
        #expect(dataset.conversations.count == 4)
        #expect(dataset.conversations.allSatisfy { $0.title == nil })
        for conversation in dataset.conversations where conversation.id != "group:no-members" {
            #expect(conversation.participantIDs.count == 2)
        }
        #expect(dataset.conversations.first { $0.id == "group:no-members" }?.participantIDs.isEmpty == true)
    }

    @Test("Explicit group titles stay literal regardless of their contents", arguments: [
        "12345", "+14155550101", "alice@example.com", "+14155550101, alice@example.com", "  Weekend plans  "
    ])
    func literalGroupNames(title: String) throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        let escapedTitle = title.replacingOccurrences(of: "'", with: "''")
        try fixture.execute("""
            INSERT INTO handle (ROWID, id) VALUES (1, '+14155550101'), (2, 'alice@example.com');
            INSERT INTO chat (ROWID, style, chat_identifier, display_name) VALUES (1, 43, 'named', '\(escapedTitle)');
            INSERT INTO chat_handle_join VALUES (1, 1), (1, 2);
            INSERT INTO message (ROWID, guid, date, is_from_me) VALUES (1, 'named-group', 700000000, 1);
            INSERT INTO chat_message_join VALUES (1, 1);
            """)
        let conversation = try #require(MessagesImporter().load(from: fixture.url).conversations.first)
        #expect(conversation.title == title)
    }

    @Test("Duplicate group rows preserve explicit titles and merge generated participants in either order", arguments: [true, false])
    func duplicateGroupNames(namedFirst: Bool) throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        let firstTitle = namedFirst ? "'  Weekend plans  '" : "NULL"
        let secondTitle = namedFirst ? "NULL" : "'  Weekend plans  '"
        let firstMember = namedFirst ? 1 : 2
        let secondMember = namedFirst ? 2 : 1
        try fixture.execute("""
            INSERT INTO handle (ROWID, id) VALUES (1, '+14155550101'), (2, 'alice@example.com');
            INSERT INTO chat (ROWID, style, chat_identifier, display_name) VALUES
              (1, 43, 'named', \(firstTitle)), (2, 43, 'named', \(secondTitle)),
              (3, 43, 'generated', NULL), (4, 43, 'generated', '');
            INSERT INTO chat_handle_join VALUES (1, \(firstMember)), (2, \(secondMember)),
              (3, \(firstMember)), (4, \(secondMember));
            INSERT INTO message (ROWID, guid, date, is_from_me)
              SELECT ROWID, 'group-' || ROWID, 700000000 + ROWID, 1 FROM chat;
            INSERT INTO chat_message_join SELECT ROWID, ROWID FROM chat;
            """)
        let dataset = try MessagesImporter().load(from: fixture.url)
        #expect(dataset.messages.count == 4)
        #expect(dataset.conversations.count == 2)
        let named = try #require(dataset.conversations.first { $0.id == "group:named" })
        let generated = try #require(dataset.conversations.first { $0.id == "group:generated" })
        #expect(named.title == "  Weekend plans  ")
        #expect(generated.title == nil)
        #expect(named.participantIDs == ["address:+14155550101", "address:alice@example.com"])
        #expect(generated.participantIDs == named.participantIDs)
    }

    @Test("Empty and older schemas tolerate optional missing columns")
    func olderSchema() throws {
        let fixture = try DatabaseFixture()
        try fixture.execute("""
            CREATE TABLE message (date INTEGER, is_from_me INTEGER, handle_id INTEGER);
            CREATE TABLE chat (chat_identifier TEXT);
            CREATE TABLE handle (id TEXT);
            CREATE TABLE chat_message_join (chat_id INTEGER, message_id INTEGER);
            CREATE TABLE chat_handle_join (chat_id INTEGER, handle_id INTEGER);
            """)
        let empty = try MessagesImporter().load(from: fixture.url)
        #expect(empty.messages.isEmpty)
        #expect(empty.notes == [.missingEventMetadata, .missingMessageIdentifiers])
        try fixture.execute("""
            INSERT INTO handle VALUES ('PERSON@EXAMPLE.COM');
            INSERT INTO chat VALUES ('person@example.com');
            INSERT INTO chat_handle_join VALUES (1, 1);
            INSERT INTO message VALUES (500000000, 0, 1);
            INSERT INTO chat_message_join VALUES (1, 1);
            """)
        let dataset = try MessagesImporter().load(from: fixture.url)
        #expect(dataset.messages.count == 1)
        #expect(dataset.messages[0].date == Date(timeIntervalSinceReferenceDate: 500000000))
        #expect(dataset.messages[0].id == "row:1")
        #expect(dataset.people[0].id == "address:person@example.com")
    }

    @Test("Committed WAL records are visible and the database is unchanged")
    func walSnapshot() throws {
        let fixture = try DatabaseFixture()
        try fixture.execute("PRAGMA journal_mode = WAL; PRAGMA wal_autocheckpoint = 0;")
        try fixture.createSchema()
        try fixture.execute("""
            INSERT INTO handle (ROWID, id) VALUES (1, 'person@example.com');
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'person@example.com');
            INSERT INTO chat_handle_join VALUES (1, 1);
            INSERT INTO message (ROWID, guid, date, is_from_me) VALUES (1, 'wal-only', 700000000, 1);
            INSERT INTO chat_message_join VALUES (1, 1);
            """)
        let walURL = URL(fileURLWithPath: fixture.url.path + "-wal")
        #expect(FileManager.default.fileExists(atPath: walURL.path))
        let mainBefore = try Data(contentsOf: fixture.url)
        let walBefore = try Data(contentsOf: walURL)
        // An uncommitted message must not leak into the imported snapshot.
        try fixture.execute("BEGIN; INSERT INTO message (ROWID, guid, date, is_from_me) VALUES (2, 'uncommitted', 700000001, 1); INSERT INTO chat_message_join VALUES (1, 2);")
        let dataset = try MessagesImporter().load(from: fixture.url)
        #expect(dataset.messages.map(\.id) == ["wal-only"])
        #expect(try Data(contentsOf: fixture.url) == mainBefore)
        #expect(try Data(contentsOf: walURL) == walBefore)
        try fixture.execute("ROLLBACK")
    }

    @Test("Unsupported files and nonlocal URLs return useful errors")
    func unsupportedFiles() throws {
        let fixture = try DatabaseFixture()
        try fixture.execute("CREATE TABLE unrelated (value TEXT)")
        #expect(throws: MessagesImportError.unsupportedSchema) { try MessagesImporter().load(from: fixture.url) }
        #expect(throws: MessagesImportError.notLocalFile) { try MessagesImporter().load(from: URL(string: "https://example.com/chat.db")!) }
        let missing = fixture.url.deletingLastPathComponent().appendingPathComponent("missing.db")
        #expect(throws: MessagesImportError.cannotOpen) { try MessagesImporter().load(from: missing) }
        #expect(!FileManager.default.fileExists(atPath: missing.path))
    }

    @Test("Invalid dates and unsent rows are omitted, while delivered messages remain")
    func invalidAndUnsentRows() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            ALTER TABLE message ADD COLUMN is_delivered INTEGER;
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'person@example.com');
            INSERT INTO message (ROWID, guid, date, is_from_me, is_sent, date_delivered) VALUES
              (1, 'queued', 700000000, 1, 0, 0), (2, 'delivered', 700000001, 1, 0, 700000002),
              (3, 'received', 700000002, 0, 0, 0), (4, 'missing-date', NULL, 0, 1, 0),
              (5, 'zero-date', 0, 0, 1, 0), (6, 'negative-date', -1, 0, 1, 0),
              (7, 'delivered-voice', 700000003, 1, 0, 0);
            UPDATE message SET is_delivered = 1, is_audio_message = 1 WHERE ROWID = 7;
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let dataset = try MessagesImporter().load(from: fixture.url)
        #expect(dataset.messages.map(\.id) == ["delivered", "received", "delivered-voice"])
        #expect(dataset.messages.last?.attachments == [.voiceMessage: 1])
        #expect(dataset.notes == [.invalidDates(3), .unsentMessages(1), .messagesWithoutText(3)])
    }

    @Test("An undated summary can identify the current caption or an edit on another copy")
    func undatedSummaries() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'person@example.com');
            INSERT INTO message (ROWID, guid, date, text, date_edited, message_summary_info) VALUES
              (1, 'partial', 700000000, 'old', 0, NULL),
              (2, 'PARTIAL', 700000000, 'caption', 0, \(try summary(unsent: [0], parts: 2))),
              (3, 'edited', 700000001, 'old', 0, NULL),
              (4, 'EDITED', 700000001, 'new', NULL, \(try summary(edited: ["0"]))),
              (5, 'EDITED', 700000001, 'old', 0, NULL);
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let data = try MessagesImporter().load(from: fixture.url)
        #expect(data.notes.contains(.retractedMessages(byMe: 0, byOthers: 1)))
        #expect(data.notes.contains(.editedMessages(1)))
        for (word, expected) in [("old", 0), ("caption", 1), ("new", 1)] {
            let count = try MessageWordSearch.count(word, in: data.messages, from: fixture.url)
            #expect(count.totalOccurrences == expected)
        }
    }

    @Test("Edits and Undo Send come from the summary's lists of parts, once per original message")
    func editedAndUnsentMessages() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'person@example.com');
            INSERT INTO message (ROWID, guid, date, is_from_me, text, date_edited, message_summary_info) VALUES
              (1, 'edited',           700000000, 1, 'new', 700000010, \(try summary(edited: ["0"]))),
              (2, 'unsent',           700000001, 0, NULL,  700000011, \(try summary(unsent: [0]))),
              (3, 'edited-unsent',    700000002, 0, NULL,  700000012, \(try summary(edited: ["0"], unsent: [0]))),
              (4, 'photo-unsent',     700000003, 0, 'caption', 700000013, \(try summary(unsent: [0], parts: 2))),
              (5, 'text-edited-photo-unsent', 700000004, 0, 'caption', 700000014, \(try summary(edited: ["1"], unsent: [0], parts: 2))),
              (6, 'date-only',        700000005, 0, 'text', 700000015, \(try summary())),
              (7, 'no-summary',       700000006, 0, 'text', 700000016, NULL),
              (8, 'damaged',          700000007, 0, 'text', 700000017, X'FD010203'),
              (9, 'no-edit-date',     700000008, 0, 'text', 0, \(try summary())),
              (10, 'copied',          700000009, 0, 'text', 0, NULL),
              (11, 'COPIED',          700000009, 0, 'text', 700000018, \(try summary(edited: ["0"]))),
              (12, 'mine-undated',    700000010, 1, NULL, 0, \(try summary(unsent: [0]))),
              (13, 'MINE-UNDATED',    700000010, 1, NULL, 0, \(try summary(unsent: [0])));
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let data = try MessagesImporter().load(from: fixture.url)
        #expect(data.messages.filter(\.isEdited).map(\.id) == ["edited", "text-edited-photo-unsent", "copied"])
        #expect(data.notes.contains(.editedMessages(3)))
        #expect(data.notes.contains(.retractedMessages(byMe: 1, byOthers: 4)))
        #expect(data.messages.count == 11)
        #expect(!String(decoding: try JSONEncoder().encode(data), as: UTF8.self).contains("secret"))
    }

    @Test("Databases without an edit summary column import with no edited messages")
    func missingEditSummaryColumn() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            ALTER TABLE message DROP COLUMN message_summary_info;
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'person@example.com');
            INSERT INTO message (ROWID, guid, date, is_from_me, text, date_edited) VALUES (1, 'old', 700000000, 1, 'text', 700000010);
            INSERT INTO chat_message_join VALUES (1, 1);
            """)
        #expect(try MessagesImporter().load(from: fixture.url).messages.map(\.isEdited) == [false])
    }

    @Test("Attachments count by type, leaving out hidden ones, and a voice message counts once without a type")
    func attachmentKinds() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'person@example.com');
            INSERT INTO message (ROWID, guid, date, is_from_me, associated_message_type, is_audio_message) VALUES
              (1, 'mixed', 700000000, 1, 0, 0), (2, 'voice', 700000001, 0, 0, 1), (3, 'expired-voice', 700000002, 0, 0, 1),
              (4, 'link', 700000003, 0, 0, 0), (5, 'sticker-reaction', 700000004, 0, 1000, 0), (6, 'text', 700000005, 0, 0, 0);
            INSERT INTO attachment (ROWID, filename, transfer_name, mime_type, is_sticker, hide_attachment) VALUES
              (1, 'secret-name', 'secret-name', 'image/heic', 0, 0), (2, NULL, NULL, 'IMAGE/PNG', 0, 0), (3, NULL, NULL, 'image/gif', 0, 0),
              (4, NULL, NULL, 'video/quicktime', 0, 0), (5, NULL, NULL, 'application/pdf', 0, 0), (6, NULL, NULL, 'audio/mpeg', 0, 0),
              (7, NULL, NULL, 'image/png', 1, 0), (8, NULL, NULL, NULL, 0, 0), (9, NULL, NULL, 'image/png', 0, 1), (10, NULL, NULL, 'image/png', 1, 0);
            INSERT INTO message_attachment_join (message_id, attachment_id) VALUES
              (1, 1), (1, 2), (1, 3), (1, 4), (1, 5), (1, 6), (1, 7), (2, 8), (4, 9), (5, 10);
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let data = try MessagesImporter().load(from: fixture.url)
        let attachments = Dictionary(uniqueKeysWithValues: data.messages.map { ($0.id, $0.attachments) })
        #expect(attachments["mixed"] == [.photo: 2, .gif: 1, .video: 1, .file: 2, .sticker: 1])
        #expect(attachments["voice"] == [.voiceMessage: 1])
        #expect(attachments["expired-voice"] == [.voiceMessage: 1])
        for id in ["link", "sticker-reaction", "text"] { #expect(attachments[id] == [:]) }
        #expect(!String(decoding: try JSONEncoder().encode(data), as: UTF8.self).contains("secret-name"))
    }

    @Test("Databases without attachment tables or the voice message flag still import")
    func missingAttachmentSchema() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            DROP TABLE attachment; DROP TABLE message_attachment_join;
            ALTER TABLE message DROP COLUMN is_audio_message;
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'person@example.com');
            INSERT INTO message (ROWID, guid, date, is_from_me) VALUES (1, 'old', 700000000, 1);
            INSERT INTO chat_message_join VALUES (1, 1);
            """)
        #expect(try MessagesImporter().load(from: fixture.url).messages.map(\.attachments) == [[:]])
    }

    @Test("A poll creation is one message; poll updates are events")
    func pollUpdates() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 43, 'chat-poll');
            INSERT INTO message (ROWID, guid, date, is_from_me, balloon_bundle_id, associated_message_guid) VALUES
              (1, 'poll', 700000000, 1, 'com.apple.messages.Polls', NULL),
              (2, 'poll-update', 700000001, 0, 'com.apple.messages.Polls', 'poll');
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let dataset = try MessagesImporter().load(from: fixture.url)
        #expect(dataset.messages.first { $0.id == "poll" }?.kind == .message)
        #expect(dataset.messages.first { $0.id == "poll-update" }?.kind == .system)
    }

    @Test("A read-only database and directory can be imported")
    func readOnlyFiles() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'person@example.com');
            INSERT INTO message (ROWID, guid, date, is_from_me) VALUES (1, 'read-only', 700000000, 1);
            INSERT INTO chat_message_join VALUES (1, 1);
            """)
        fixture.close()
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: fixture.url.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: fixture.directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fixture.directory.path) }
        let before = try Data(contentsOf: fixture.url)
        let result = try MessagesImporter().load(from: fixture.url)
        #expect(result.messages.count == 1)
        #expect(try Data(contentsOf: fixture.url) == before)
    }
}

final class DatabaseFixture {
    let directory: URL
    let url: URL
    private var connection: OpaquePointer?

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("urtext-fixture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        url = directory.appendingPathComponent("chat.db")
        guard sqlite3_open(url.path, &connection) == SQLITE_OK else { throw FixtureError.database }
    }

    deinit {
        close()
        try? FileManager.default.removeItem(at: directory)
    }

    func close() {
        if let connection { sqlite3_close(connection) }
        connection = nil
    }

    func execute(_ sql: String) throws {
        guard sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK else {
            let description = connection.map { String(cString: sqlite3_errmsg($0)) } ?? "closed database"
            throw FixtureError.sql(description)
        }
    }

    func createSchema() throws {
        try execute("""
            CREATE TABLE message (
              ROWID INTEGER PRIMARY KEY, guid TEXT, date INTEGER, is_from_me INTEGER DEFAULT 0,
              handle_id INTEGER, service TEXT, associated_message_type INTEGER DEFAULT 0,
              item_type INTEGER DEFAULT 0, group_action_type INTEGER DEFAULT 0, date_edited INTEGER DEFAULT 0,
              is_system_message INTEGER DEFAULT 0, is_service_message INTEGER DEFAULT 0,
              balloon_bundle_id TEXT, associated_message_guid TEXT, is_sent INTEGER, date_delivered INTEGER,
              is_audio_message INTEGER DEFAULT 0,
              text TEXT, attributedBody BLOB, payload_data BLOB, message_summary_info BLOB);
            CREATE TABLE handle (ROWID INTEGER PRIMARY KEY, id TEXT, service TEXT);
            CREATE TABLE chat (ROWID INTEGER PRIMARY KEY, style INTEGER, chat_identifier TEXT, display_name TEXT, guid TEXT, service_name TEXT);
            CREATE TABLE chat_handle_join (chat_id INTEGER, handle_id INTEGER);
            CREATE TABLE chat_message_join (chat_id INTEGER, message_id INTEGER);
            CREATE TABLE attachment (ROWID INTEGER PRIMARY KEY, filename TEXT, transfer_name TEXT, mime_type TEXT,
              is_sticker INTEGER DEFAULT 0, hide_attachment INTEGER DEFAULT 0);
            CREATE TABLE message_attachment_join (message_id INTEGER, attachment_id INTEGER);
            """)
    }
}

/// A `message_summary_info` value as an SQL blob, listing the given edited and unsent parts.
private func summary(edited: [String] = [], unsent: [Int] = [], parts: Int = 1, editDates: [Double] = [700000000.5]) throws -> String {
    let ranges = Dictionary(uniqueKeysWithValues: (0..<parts).map { (String($0), ["lo": $0 * 4, "le": 4]) })
    var plist: [String: Any] = ["otr": ranges]
    if !edited.isEmpty {
        let events: [[String: Any]] = editDates.map { ["t": Data("secret".utf8), "d": $0] }
        plist["ec"] = Dictionary(uniqueKeysWithValues: edited.map { ($0, events) })
    }
    if !unsent.isEmpty { plist["rp"] = unsent }
    let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
    return "X'\(data.map { String(format: "%02X", $0) }.joined())'"
}

private enum FixtureError: Error {
    case database
    case sql(String)
}
