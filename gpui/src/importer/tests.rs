use super::*;
use crate::words;
use rusqlite::params;
use std::fs;
use tempfile::TempDir;

struct Fixture {
    _dir: TempDir,
    path: std::path::PathBuf,
    db: Connection,
}

impl Fixture {
    fn new() -> Self {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("chat.db");
        let db = Connection::open(&path).unwrap();
        db.execute_batch("
            CREATE TABLE handle (id TEXT);
            CREATE TABLE chat (style INTEGER, chat_identifier TEXT, display_name TEXT, guid TEXT, service_name TEXT);
            CREATE TABLE chat_handle_join(chat_id INTEGER, handle_id INTEGER);
            CREATE TABLE chat_message_join(chat_id INTEGER, message_id INTEGER);
            CREATE TABLE message(guid TEXT,date INTEGER,is_from_me INTEGER, handle_id INTEGER,service TEXT,
                associated_message_type INTEGER,item_type INTEGER,group_action_type INTEGER,date_edited INTEGER,
                is_system_message INTEGER,is_service_message INTEGER,balloon_bundle_id TEXT,associated_message_guid TEXT,
                is_sent INTEGER,date_delivered INTEGER,text TEXT,attributedBody BLOB,subject TEXT);
        ").unwrap();
        Self {
            _dir: dir,
            path,
            db,
        }
    }

    fn sql(&self, sql: &str) {
        self.db.execute_batch(sql).unwrap();
    }

    fn load(&self, emojis: bool) -> Dataset {
        load(&self.path, emojis, &Arc::default()).unwrap()
    }
}

#[test]
fn messages_merge_across_services_and_ambiguous_links_prefer_groups() {
    let f = Fixture::new();
    f.sql("
        INSERT INTO handle VALUES (' +1 (415) 555-0101 '), ('+14155550101'),('other@example.com');
        INSERT INTO chat VALUES (45, 'one',NULL,NULL,'SMS'),(45,'two',NULL,NULL,'iMessage'),
            (43,'group',NULL,NULL,NULL),(43,'group','  Weekend  ',NULL,NULL),(45,'broken',NULL,NULL,NULL);
        INSERT INTO chat_handle_join VALUES (1,1),(2,2),(3,1),(4,3),(5,1),(5,3);
        INSERT INTO message (guid,date,is_from_me,handle_id,service,date_edited,text) VALUES
            ('ONE',700000000000000001,1,NULL,NULL,700000050,'private 😂😂' || char(0) || '👩🏽‍💻'),
            ('one',700000000000000001,1,NULL,'SMS',700000060,'private duplicate 🎉'),
            ('two',700000002,0,2,'MMS',NULL,NULL),('shared',700000003,0,88,NULL,NULL,'abc'),
            ('orphan',700000004,1,NULL,NULL,NULL,NULL),('unknown',700000005,0,NULL,NULL,NULL,NULL);
        INSERT INTO chat_message_join VALUES (1,1),(2,1),(1,1),(2,2),(1,3),(2,4),(3,4),(5,6);
    ");
    let before = fs::read(&f.path).unwrap();
    let data = f.load(true);
    let record = |id: &str| data.messages.iter().find(|m| m.id == id).unwrap();
    assert_eq!(data.messages.len(), 5);
    assert_eq!(record("one").service, "SMS");
    assert_eq!(record("one").date.timestamp_subsec_nanos(), 1);
    assert_eq!(
        record("two").sender_id.as_deref(),
        Some("address:+14155550101")
    );
    assert_eq!(record("two").emoji_counts, None);
    assert_eq!(
        record("one").emoji_counts.as_ref().unwrap(),
        &HashMap::from([("😂".into(), 2), ("👩🏽‍💻".into(), 1)])
    );
    assert_eq!(record("latest-edit:one").kind, MessageKind::Edit);
    assert_eq!(
        record("latest-edit:one").date,
        apple_date(Some(700000060)).unwrap()
    );
    assert!(record("latest-edit:one").emoji_counts.is_none());
    assert_eq!(record("shared").conversation_id, "group:group");
    assert_eq!(
        record("shared").sender_id.as_deref(),
        Some("unknown:handle:88")
    );
    assert_eq!(
        record("unknown").sender_id.as_deref(),
        Some("unknown:sender:group:broken")
    );
    let group = data
        .conversations
        .iter()
        .find(|g| g.id == "group:group")
        .unwrap();
    assert_eq!(group.name, "  Weekend  ");
    assert_eq!(group.name_source, NameSource::Explicit);
    assert_eq!(
        group.participant_ids,
        ["address:+14155550101", "address:other@example.com"]
    );
    for expected in [
        "without an available conversation",
        "multiple conversations",
        "duplicate message",
        "inconsistent participant",
        "no available plain text",
    ] {
        assert!(
            data.warnings.iter().any(|s| s.contains(expected)),
            "{expected}"
        );
    }
    assert_eq!(fs::read(&f.path).unwrap(), before);
    assert!(
        f.load(false)
            .messages
            .iter()
            .all(|m| m.emoji_counts.is_none())
    );
}

#[test]
fn read_only_snapshot_sees_committed_wal_and_limits_text_access() {
    let f = Fixture::new();
    f.sql("PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0;
        INSERT INTO chat(style,chat_identifier) VALUES(45,'person@example.com');
        INSERT INTO message(guid,date,is_from_me,text,subject) VALUES('visible',700000000,1,'hello','private');
        INSERT INTO chat_message_join VALUES(1,1);
        BEGIN; INSERT INTO message(guid,date,is_from_me) VALUES('uncommitted',700000001,1);
        INSERT INTO chat_message_join VALUES(1,2);");
    let wal = f.path.with_file_name("chat.db-wal");
    let db_before = fs::read(&f.path).unwrap();
    let wal_before = fs::read(&wal).unwrap();
    assert_eq!(
        f.load(false)
            .messages
            .iter()
            .map(|m| m.id.as_str())
            .collect::<Vec<_>>(),
        ["visible"]
    );
    for allow in [false, true] {
        let reader = snapshot(&f.path, allow, &Arc::default()).unwrap();
        assert_eq!(reader.prepare("SELECT text FROM message").is_ok(), allow);
        assert!(
            reader
                .prepare("SELECT subject,attributedBody FROM message")
                .is_err()
        );
        assert!(
            reader
                .execute_batch("CREATE TABLE mutation(value)")
                .is_err()
        );
    }
    assert_eq!(fs::read(wal).unwrap(), wal_before);
    assert_eq!(fs::read(&f.path).unwrap(), db_before);
}

#[test]
fn supports_legacy_schema_without_text_and_rejects_unsupported_files() {
    let f = Fixture::new();
    f.sql("DROP TABLE message; CREATE TABLE message(date INTEGER,is_from_me INTEGER);
        DROP TABLE chat_handle_join; DROP TABLE handle; DROP TABLE chat; CREATE TABLE chat(chat_identifier TEXT);
        INSERT INTO chat VALUES('PERSON@example.COM');
        INSERT INTO message VALUES(700000000,0),(NULL,1),(0,1),(-1,1),(31525344000,1),('damaged',1);
        INSERT INTO chat_message_join SELECT 1,ROWID FROM message;");
    let data = f.load(true);
    assert_eq!(data.messages.len(), 1);
    assert_eq!(data.messages[0].id, "row:1");
    assert_eq!(
        data.messages[0].sender_id.as_deref(),
        Some("address:person@example.com")
    );
    assert_eq!(data.messages[0].emoji_counts, None);
    assert!(
        data.warnings
            .iter()
            .any(|w| w.contains("5 records with missing"))
    );
    let result = words::count(
        "hello",
        &data.messages.iter().collect::<Vec<_>>(),
        &f.path,
        &Arc::default(),
    )
    .unwrap();
    assert_eq!(result.unavailable_messages(), 1);
    f.sql("DROP TABLE chat_message_join");
    assert!(
        load(&f.path, false, &Arc::default())
            .unwrap_err()
            .contains("unsupported")
    );
    let missing = f.path.with_file_name("absent.db");
    assert!(load(&missing, false, &Arc::default()).is_err());
    assert!(!missing.exists());
}

#[test]
fn events_and_unsent_messages_follow_messages_metadata() {
    let f = Fixture::new();
    f.sql("INSERT INTO chat(style,chat_identifier) VALUES(43,'g');");
    for (index, (associated, item)) in [
        (0, 0),
        (2, 0),
        (3, 0),
        (1000, 0),
        (2000, 0),
        (2006, 0),
        (2007, 0),
        (3000, 0),
        (3006, 0),
        (3007, 0),
        (0, 2),
        (0, 5),
        (0, 6),
        (0, 50),
        (9999, 0),
        (4000, 0),
    ]
    .iter()
    .enumerate()
    {
        f.db.execute(
            "INSERT INTO message(guid,date,is_from_me,associated_message_type,item_type,text)
            VALUES(?1,?2,1,?3,?4,'😂')",
            params![
                index.to_string(),
                700000000 + index as i64,
                associated,
                item
            ],
        )
        .unwrap();
    }
    f.sql("INSERT INTO message(guid,date,is_from_me,balloon_bundle_id,associated_message_guid) VALUES
        ('poll',700000021,1,'com.apple.messages.Polls',NULL),('vote',700000022,1,'com.apple.messages.Polls','poll');
        INSERT INTO message(guid,date,is_from_me,is_sent,date_delivered) VALUES
        ('unsent',700000023,1,0,0),('delivered',700000024,1,0,700000025),('incoming',700000025,0,0,0);
        INSERT INTO chat_message_join SELECT 1,ROWID FROM message;");
    let data = f.load(true);
    let count = |kind| data.messages.iter().filter(|m| m.kind == kind).count();
    assert_eq!(count(MessageKind::Reaction), 7);
    assert_eq!(count(MessageKind::System), 7);
    assert_eq!(count(MessageKind::Message), 6);
    assert!(
        data.messages
            .iter()
            .filter(|m| m.kind != MessageKind::Message)
            .all(|m| m.emoji_counts.is_none())
    );
    assert!(
        data.warnings
            .iter()
            .any(|w| w.contains("item 50") && w.contains("association 9999"))
    );
    assert!(data.warnings.iter().any(|w| w.contains("1 outgoing")));
}

#[test]
fn counts_complete_emoji_clusters_only() {
    let england = "🏴\u{e0067}\u{e0062}\u{e0065}\u{e006e}\u{e0067}\u{e007f}";
    let emoji = [
        "😂",
        "👩🏽‍💻",
        "👨‍👩‍👧‍👦",
        "👍🏽",
        "👍🏻",
        "🇺🇸",
        "1️⃣",
        "#️⃣",
        "*️⃣",
        "2⃣",
        "❤️",
        "©️",
        england,
    ];
    let text = format!(
        "{} A 0123456789 # * © ® ™ ❤ ☀ ☕︎ 🏽 🇦 🙂\u{0301} A\u{fe0f} 1\u{fe0f} 👩\u{200d}",
        emoji.join(" ")
    );
    assert_eq!(
        count_emojis(&text, &AtomicBool::default()).unwrap(),
        emoji.map(|s| (s.to_owned(), 1)).into_iter().collect()
    );
}

#[test]
fn word_counts_validate_token_boundaries_and_recheck_changed_rows() {
    let f = Fixture::new();
    f.sql("INSERT INTO chat(style,chat_identifier) VALUES(45,'test@example.com');
        INSERT INTO message (guid,date,is_from_me,text) VALUES
         ('one',700000000000000001,1,'Hello hello hello123 hello_world shello can can’t CAN''T ice ice-cream Café CAFÉ cafe'),
         ('two',700000001,0,'Hello—hello'),('empty',700000002,1,''),('body',700000003,0,NULL),
         ('missing',700000004,0,'hello'),('replaced',700000005,0,'hello'),('redated',700000006,1,'hello'),
         ('direction',700000007,0,'hello');
         INSERT INTO chat_message_join SELECT 1,ROWID FROM message;");
    let data = f.load(false);
    f.sql("DELETE FROM message WHERE guid='missing'; UPDATE message SET guid='other' WHERE guid='replaced';
           UPDATE message SET date=700000099 WHERE guid='redated'; UPDATE message SET is_from_me=1 WHERE guid='direction'");
    let mut messages: Vec<_> = data.messages.iter().collect();
    messages.push(&data.messages[0]);
    let search = |word| words::count(word, &messages, &f.path, &Arc::default());
    let result = search("  HeLLo  ").unwrap();
    assert_eq!(
        (
            result.sent_occurrences,
            result.received_occurrences,
            result.matching_messages
        ),
        (2, 2, 2)
    );
    assert_eq!(
        (
            result.searched_messages,
            result.total_messages,
            result.unavailable_messages()
        ),
        (3, 8, 5)
    );
    for (word, count) in [
        ("can", 1),
        ("can’t", 2),
        ("ice", 1),
        ("ice-cream", 1),
        ("café", 2),
        ("cafe", 1),
        ("missing", 0),
    ] {
        assert_eq!(search(word).unwrap().total_occurrences(), count, "{word}");
    }
    for invalid in ["", "  ", "two words", ".*", "hello%", "' OR 1=1 --", "🎉"] {
        assert!(search(invalid).is_err(), "{invalid}");
    }
}

#[test]
fn large_conversations_read_every_batch_and_respect_cancellation() {
    let f = Fixture::new();
    f.sql("INSERT INTO chat(style,chat_identifier) VALUES (45,'friend@example.com');
        WITH RECURSIVE ids(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM ids WHERE n<1001)
        INSERT INTO message(guid,date,is_from_me,text) SELECT 'id-'||n,700000000+n,n%2,'hello hello' FROM ids;
        INSERT INTO chat_message_join SELECT 1,ROWID FROM message;");
    let data = f.load(false);
    let all = data.messages.iter().collect::<Vec<_>>();
    let result = words::count("hello", &all, &f.path, &Arc::default()).unwrap();
    assert_eq!(
        (result.total_occurrences(), result.searched_messages),
        (2002, 1001)
    );
    let cancelled = Arc::new(AtomicBool::new(true));
    assert!(words::count("hello", &all, &f.path, &cancelled).is_err());
    assert!(load(&f.path, true, &cancelled).is_err());
}
