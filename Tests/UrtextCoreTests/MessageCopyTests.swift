import Foundation
import Testing
@testable import UrtextCore

@Suite("Copies of the same message")
struct MessageCopyTests {
    @Test("Word search skips rows whose withdrawn parts changed without an edit date")
    func withdrawalAfterImport() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        let partial = try editSummaryBlob(unsent: [0], parts: 2)
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'a@example.com');
            INSERT INTO message (ROWID, guid, date, text, message_summary_info) VALUES
              (1, 'gone', 700000000, 'caption', NULL),
              (2, 'changed', 700000001, 'caption', NULL),
              (3, 'unchanged', 700000002, 'caption', \(partial)),
              (4, 'copied', 700000003, 'caption', NULL),
              (5, 'COPIED', 700000003, NULL, NULL),
              (6, 'override', 700000004, NULL, NULL),
              (7, 'OVERRIDE', 700000004, 'caption', NULL);
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let data = try MessagesImporter().load(from: fixture.url)
        try fixture.execute("""
            UPDATE message SET message_summary_info = \(try editSummaryBlob(unsent: [0])) WHERE ROWID IN (1, 5);
            UPDATE message SET message_summary_info = \(partial) WHERE ROWID IN (2, 6);
            """)
        let count = try MessageWordSearch.count("caption", in: data.messages, from: fixture.url)
        #expect(count.totalOccurrences == 1)
        #expect(count.unavailableMessages == 4)
    }

    @Test("Word search checks the exact send timestamp of the row that supplied the text")
    func changedTimestamp() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'a@example.com');
            INSERT INTO message (ROWID, guid, date, text) VALUES
              (1, 'single', 700000000000000000, 'caption'),
              (2, 'copy', 700000001000000000, NULL),
              (3, 'COPY', 700000001000000001, 'caption');
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let data = try MessagesImporter().load(from: fixture.url)
        #expect(try MessageWordSearch.count("caption", in: data.messages, from: fixture.url).totalOccurrences == 2)
        try fixture.execute("UPDATE message SET date = date + 1, text = 'replacement' WHERE ROWID IN (1, 3);")
        let count = try MessageWordSearch.count("replacement", in: data.messages, from: fixture.url)
        #expect(count.totalOccurrences == 0)
        #expect(count.unavailableMessages == 2)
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
        let edited = try editSummaryBlob(edited: ["0"])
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
        let edited = try editSummaryBlob(edited: ["0"])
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
              (\(original), 'gone', 700000000, 'withdrawn 🍏', 700000003, \(try editSummaryBlob(edited: ["0"]))),
              (\(retraction), 'GONE', 700000000, NULL, 700000004, \(try editSummaryBlob(unsent: [0]))),
              (\(original + 2), 'partial', 700000001, 'withdrawn 🍐', 0, NULL),
              (\(retraction + 2), 'PARTIAL', 700000001, 'caption 🍎', 700000004, \(try editSummaryBlob(unsent: [1], parts: 2))),
              (5, 'residual', 700000002, 'withdrawn 🍒', 700000004, \(try editSummaryBlob(unsent: [0])));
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
        let firstUndo = try editSummaryBlob(unsent: [0], parts: 3)
        let secondUndo = try editSummaryBlob(unsent: [0, 1], parts: 3)
        let firstEdit = try editSummaryBlob(edited: ["0"], editDates: [700000003, 700000004])
        let secondEdit = try editSummaryBlob(edited: ["0"], editDates: [700000003, 700000004, 700000005.5])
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
        let previous = try editSummaryBlob(edited: ["2"], unsent: [0], parts: 3, editDates: [700000004])
        let latest = try editSummaryBlob(edited: ["2"], unsent: [0], parts: 3, editDates: [700000004, 700000005])
        let same = try editSummaryBlob(edited: ["0"], editDates: [700000006])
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
        let noCaption = try editSummaryBlob(unsent: [0], parts: 4)
        let noVideo = try editSummaryBlob(unsent: [1], parts: 4)
        let both = try editSummaryBlob(unsent: [0, 1], parts: 4)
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
}
