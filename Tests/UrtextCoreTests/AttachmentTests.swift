import Foundation
import Testing
@testable import UrtextCore

@Suite("Attachment classification")
struct AttachmentTests {
    @Test("One voice flag covers at most one recording across copies and keeps unrelated files")
    func voiceAndOtherMedia() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            ALTER TABLE attachment ADD COLUMN uti TEXT;
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'a@example.com');
            INSERT INTO message (ROWID, guid, date, is_audio_message, item_type) VALUES
              (1, 'mixed', 700000001, 1, 0), (2, 'MIXED', 700000001, 0, 0),
              (3, 'ordinary', 700000002, 0, 0), (4, 'untyped', 700000003, 1, 0),
              (5, 'hidden', 700000004, 1, 0), (6, 'expired', 700000005, 1, 0),
              (7, 'kept', 700000006, 1, 5), (8, 'recording', 700000007, 1, 0),
              (9, 'generic', 700000008, 1, 0);
            INSERT INTO attachment (ROWID, mime_type, uti, hide_attachment) VALUES
              (1, 'audio/x-caf; codecs=opus', NULL, 0), (2, 'audio/mpeg', NULL, 0),
              (3, NULL, 'com.adobe.pdf', 0), (4, 'image/heic', NULL, 0),
              (5, NULL, NULL, 0), (6, NULL, 'com.apple.coreaudio-format', 1),
              (7, NULL, 'com.apple.coreaudio-format', 0), (8, 'application/pdf', NULL, 0),
              (9, 'application/octet-stream', NULL, 0);
            INSERT INTO message_attachment_join VALUES
              (1, 4), (2, 1), (2, 2), (2, 3), (2, 4), (3, 2), (3, 7), (4, 5), (4, 4),
              (5, 6), (5, 3), (5, 8), (5, 2), (7, 7), (8, 7), (8, 3), (9, 9);
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let data = try MessagesImporter().load(from: fixture.url)
        let counts = Dictionary(uniqueKeysWithValues: data.messages.map { ($0.id, $0.attachments) })
        #expect(counts["mixed"] == [.voiceMessage: 1, .file: 2, .photo: 1])
        #expect(counts["ordinary"] == [.file: 2])
        #expect(counts["untyped"] == [.voiceMessage: 1, .photo: 1])
        #expect(counts["hidden"] == [.voiceMessage: 1, .file: 3])
        #expect(counts["expired"] == [.voiceMessage: 1])
        #expect(counts["kept"] == [:])
        #expect(counts["recording"] == [.voiceMessage: 1, .file: 1])
        #expect(counts["generic"] == [.voiceMessage: 1])
        let report = StatisticsEngine(dataset: data).report(in: DatePreset.allTime.resolve(availableDates: data.messages.map(\.date)))
        #expect(report.total == 7)
        #expect(report.attachments.voiceMessageSenders == [PersonCount(personID: "address:a@example.com", count: 6)])
    }

    @Test("Undo Send removes only the attachments identified by the withdrawn parts")
    func withdrawnMedia() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        let undo = try editSummaryBlob(unsent: [0], parts: 2)
        try fixture.execute("""
            ALTER TABLE attachment ADD COLUMN guid TEXT;
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'a@example.com');
            INSERT INTO message (ROWID, guid, date, is_audio_message, message_summary_info) VALUES
              (1, 'photos', 700000001, 0, \(undo)), (2, 'voice', 700000002, 1, \(undo)),
              (3, 'kept', 700000003, 1, \(undo)), (4, 'hidden', 700000004, 1, \(undo)),
              (5, 'preview', 700000005, 1, NULL);
            INSERT INTO attachment (ROWID, guid, mime_type) VALUES
              (1, 'at_0_PHOTOS', 'image/jpeg'), (2, 'at_1_photos', 'image/png'),
              (3, 'at_0_voice', 'audio/x-caf'), (4, 'at_1_voice', 'audio/mpeg'),
              (5, 'at_0_kept', 'audio/mpeg'), (6, 'at_1_kept', 'audio/x-caf');
            INSERT INTO attachment (ROWID, guid, mime_type, hide_attachment) VALUES
              (7, 'at_0_hidden', 'application/octet-stream', 1), (8, 'at_1_preview', NULL, 1), (9, 'at_0_preview', NULL, 0);
            INSERT INTO message_attachment_join VALUES
              (1, 1), (1, 2), (2, 3), (2, 4), (3, 5), (3, 6), (3, 1), (4, 7), (5, 8), (5, 9);
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let data = try MessagesImporter().load(from: fixture.url)
        #expect(data.messages.map(\.attachments) == [
            [.photo: 1], [.file: 1], [.voiceMessage: 1, .photo: 1], [:], [.voiceMessage: 1]
        ])
    }

    @Test("Stickers take precedence over MIME types and missing MIME types use the UTI")
    func mediaTypes() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            ALTER TABLE attachment ADD COLUMN uti TEXT;
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'a@example.com');
            INSERT INTO message (ROWID, guid, date) VALUES (1, 'media', 700000001);
            INSERT INTO attachment (ROWID, mime_type, uti, is_sticker) VALUES
              (1, ' IMAGE/GIF ; name=sample.gif', NULL, 0), (2, NULL, 'com.compuserve.gif', 0),
              (3, NULL, 'public.jpeg', 0), (4, ' ', 'public.heic', 0),
              (5, NULL, 'public.mpeg-4', 0), (6, NULL, 'com.apple.quicktime-movie', 0),
              (7, 'video/mp4', 'public.png', 1), (8, 'image/png', 'public.mpeg-4', 0),
              (9, NULL, 'example.unknown', 0), (10, NULL, NULL, 0);
            INSERT INTO message_attachment_join SELECT 1, ROWID FROM attachment;
            INSERT INTO chat_message_join VALUES (1, 1);
            """)
        let media = try MessagesImporter().load(from: fixture.url)
        #expect(media.messages.first?.attachments == [.gif: 2, .photo: 3, .video: 2, .sticker: 1, .file: 2])

        try fixture.execute("ALTER TABLE attachment DROP COLUMN mime_type;")
        let utiOnly = try MessagesImporter().load(from: fixture.url)
        #expect(utiOnly.messages.first?.attachments == [.gif: 1, .photo: 2, .video: 3, .sticker: 1, .file: 3])

        try fixture.execute("ALTER TABLE attachment DROP COLUMN uti;")
        let untyped = try MessagesImporter().load(from: fixture.url)
        #expect(untyped.messages.first?.attachments == [.sticker: 1, .file: 9])
    }

    @Test("Common image, video and audio identifiers also work with generic MIME types", arguments: [
        "com.microsoft.waveform-audio", "public.aiff-audio", "org.3gpp.adaptive-multi-rate-audio",
        "org.xiph.flac", "com.apple.protected-mpeg-4-audio"
    ])
    func genericTypes(audioType: String) throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            ALTER TABLE attachment ADD COLUMN uti TEXT;
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'a@example.com');
            INSERT INTO message (ROWID, guid, date, is_audio_message) VALUES
              (1, 'files', 700000000, 0), (2, 'voice', 700000001, 1);
            INSERT INTO attachment (ROWID, uti) VALUES
              (1, 'public.tiff'), (2, 'org.webmproject.webp'), (3, 'public.avif'),
              (4, 'public.video'), (5, 'public.avi'), (6, 'org.webmproject.webm'),
              (7, '\(audioType)'), (8, 'com.adobe.pdf'), (9, 'public.mpeg-2-video'),
              (10, 'public.camera-raw-image'), (11, 'public.svg-image'), (12, 'com.microsoft.ico');
            UPDATE attachment SET mime_type = 'application/octet-stream' WHERE ROWID IN (2, 5, 7, 8);
            INSERT INTO message_attachment_join SELECT 1, ROWID FROM attachment;
            INSERT INTO message_attachment_join VALUES (2, 7), (2, 8);
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let data = try MessagesImporter().load(from: fixture.url)
        #expect(data.messages.map(\.attachments) == [
            [.photo: 6, .video: 4, .file: 2], [.voiceMessage: 1, .file: 1]
        ])
    }
}
