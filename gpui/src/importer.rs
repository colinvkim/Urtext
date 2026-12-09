use std::{
    collections::{BTreeMap, BTreeSet, HashMap, HashSet},
    path::Path,
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
    },
    time::Duration,
};

use chrono::{DateTime, FixedOffset};
use rusqlite::{
    Connection, Error, OpenFlags, Result as DbResult, Row,
    ffi::{self, ErrorCode},
    hooks::{AuthAction, AuthContext, Authorization},
    types::ValueRef,
};
use unicode_properties::{EmojiStatus, UnicodeEmoji, emoji::is_regional_indicator};
use unicode_segmentation::UnicodeSegmentation;

use crate::model::{Conversation, Dataset, MessageKind, MessageRecord, NameSource, Person};

const UNSUPPORTED: &str =
    "Choose a chat.db from an Apple Messages library. This database has an unsupported structure.";

pub(crate) fn describe(error: Error) -> String {
    match error.sqlite_error_code() {
        Some(ErrorCode::OperationInterrupted) => "Cancelled.",
        Some(ErrorCode::DatabaseBusy | ErrorCode::DatabaseLocked) => "Messages is updating its database. Try again in a moment.",
        Some(ErrorCode::CannotOpen | ErrorCode::PermissionDenied | ErrorCode::AuthorizationForStatementDenied) =>
            "Recount couldn’t open this database. For your library, enable Full Disk Access in System Settings, then quit and reopen Recount. For a copy, check that the database and its matching -wal and -shm files are accessible.",
        Some(ErrorCode::NotADatabase | ErrorCode::Unknown) => UNSUPPORTED,
        _ if matches!(error, Error::InvalidQuery) => UNSUPPORTED,
        _ => "Recount couldn’t read this database. Choose an intact chat.db with any matching -wal and -shm files beside it.",
    }.to_owned()
}

fn check(cancel: &AtomicBool) -> DbResult<()> {
    if cancel.load(Ordering::Relaxed) {
        Err(Error::SqliteFailure(
            ffi::Error::new(ffi::SQLITE_INTERRUPT),
            None,
        ))
    } else {
        Ok(())
    }
}

pub(crate) fn check_cancelled(cancel: &AtomicBool) -> Result<(), String> {
    check(cancel).map_err(describe)
}

pub(crate) fn snapshot(
    path: &Path,
    text_allowed: bool,
    cancel: &Arc<AtomicBool>,
) -> DbResult<Connection> {
    check(cancel)?;
    let db = Connection::open_with_flags(
        path,
        OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
    )?;
    db.busy_timeout(Duration::from_secs(3))?;
    db.execute_batch("PRAGMA trusted_schema=OFF; PRAGMA query_only=ON; BEGIN DEFERRED")?;
    let cancel = cancel.clone();
    db.progress_handler(4096, Some(move || cancel.load(Ordering::Relaxed)))?;
    db.authorizer(Some(move |request: AuthContext<'_>| {
        let allowed = request.accessor.is_none()
            && match request.action {
                AuthAction::Select => true,
                AuthAction::Pragma { pragma_name, .. } => {
                    pragma_name.eq_ignore_ascii_case("table_info")
                }
                AuthAction::Read {
                    table_name,
                    column_name,
                } => match column_name.to_ascii_lowercase().as_str() {
                    "text" => text_allowed && table_name.eq_ignore_ascii_case("message"),
                    "subject"
                    | "attributedbody"
                    | "payload_data"
                    | "message_summary_info"
                    | "filename" => false,
                    _ => true,
                },
                _ => false,
            };
        if allowed {
            Authorization::Allow
        } else {
            Authorization::Deny
        }
    }))?;
    Ok(db)
}

pub(crate) fn columns(db: &Connection, table: &str) -> DbResult<HashSet<String>> {
    db.prepare(&format!("PRAGMA table_info(\"{table}\")"))?
        .query_map([], |row| Ok(row.get::<_, String>(1)?.to_ascii_lowercase()))?
        .collect()
}

enum Field {
    Text(&'static str),
    Integer(&'static str),
}

impl Field {
    fn select(self, columns: &HashSet<String>, prefix: &str) -> String {
        let name = match self {
            Self::Text(name) | Self::Integer(name) => name,
        };
        if !columns.contains(name) {
            return "NULL".into();
        }
        match self {
            Self::Text(_) => format!("{prefix}\"{name}\""),
            Self::Integer(_) => format!("CAST({prefix}\"{name}\" AS INTEGER)"),
        }
    }
}

pub(crate) fn text(row: &Row<'_>, index: usize) -> DbResult<Option<String>> {
    Ok(match row.get_ref(index)? {
        ValueRef::Null => None,
        ValueRef::Text(value) | ValueRef::Blob(value) => {
            Some(String::from_utf8_lossy(value).into_owned())
        }
        ValueRef::Integer(value) => Some(value.to_string()),
        ValueRef::Real(value) => Some(value.to_string()),
    })
}

pub(crate) fn nonempty(row: &Row<'_>, index: usize) -> DbResult<Option<String>> {
    Ok(text(row, index)?.and_then(|s| {
        let s = s.trim();
        (!s.is_empty()).then(|| s.to_owned())
    }))
}

pub(crate) fn apple_date(raw: Option<i64>) -> Option<DateTime<FixedOffset>> {
    let raw = raw.filter(|value| *value > 0)?;
    let (seconds, nanos) = if raw >= 1_000_000_000_000 {
        (raw / 1_000_000_000, (raw % 1_000_000_000) as u32)
    } else {
        (raw, 0)
    };
    if seconds >= 31_525_344_000 {
        return None;
    }
    crate::model::calendar().at_timestamp(978_307_200 + seconds, nanos)
}

fn normalized_address(address: &str) -> String {
    let value = address.trim().to_lowercase();
    if value
        .chars()
        .all(|c| c.is_ascii_digit() || "+ ()-.".contains(c))
    {
        value
            .chars()
            .filter(|c| c.is_ascii_digit() || *c == '+')
            .collect()
    } else {
        value
    }
}

fn is_address(value: &str) -> bool {
    value.contains('@') || (!value.is_empty() && value.chars().all(|c| c == '+' || c.is_numeric()))
}

#[derive(Default)]
struct Directory {
    people: BTreeMap<String, Person>,
    conversations: BTreeMap<String, Conversation>,
    handles: HashMap<i64, String>,
    chats: HashMap<i64, String>,
    services: HashMap<i64, String>,
    unknown_handles: HashSet<i64>,
    uncertain_chats: usize,
}

impl Directory {
    fn person(&mut self, id: String, address: String) -> String {
        self.people.entry(id.clone()).or_insert_with(|| Person {
            id: id.clone(),
            address,
            display_name: None,
        });
        id
    }

    fn handle(&mut self, row_id: i64) -> String {
        if let Some(id) = self.handles.get(&row_id) {
            return id.clone();
        }
        self.unknown_handles.insert(row_id);
        self.person(
            format!("unknown:handle:{row_id}"),
            format!("Unknown sender ({row_id})"),
        )
    }

    fn read(db: &Connection) -> DbResult<Self> {
        let mut directory = Self::default();
        if columns(db, "handle")?.contains("id") {
            let mut statement = db.prepare("SELECT ROWID, id FROM handle ORDER BY ROWID")?;
            let mut rows = statement.query([])?;
            while let Some(row) = rows.next()? {
                let row_id = row.get(0)?;
                let (id, address) = match nonempty(row, 1)? {
                    Some(address) => (format!("address:{}", normalized_address(&address)), address),
                    None => (
                        format!("unknown:handle:{row_id}"),
                        format!("Unknown sender ({row_id})"),
                    ),
                };
                let id = directory.person(id, address);
                directory.handles.insert(row_id, id);
            }
        }
        let mut participants: HashMap<i64, BTreeSet<String>> = HashMap::new();
        let membership = columns(db, "chat_handle_join")?;
        if membership.contains("handle_id") && membership.contains("chat_id") {
            let mut statement = db.prepare("SELECT CAST(chat_id AS INTEGER), CAST(handle_id AS INTEGER) FROM chat_handle_join WHERE chat_id IS NOT NULL")?;
            let mut rows = statement.query([])?;
            while let Some(row) = rows.next()? {
                if let Some(handle) = row.get::<_, Option<i64>>(1)?.filter(|id| *id > 0) {
                    participants
                        .entry(row.get(0)?)
                        .or_default()
                        .insert(directory.handle(handle));
                }
            }
        }
        let fields = columns(db, "chat")?;
        if fields.is_empty() {
            return Err(Error::InvalidQuery);
        }
        use Field::{Integer, Text};
        let fields = [
            Integer("style"),
            Text("chat_identifier"),
            Text("display_name"),
            Text("guid"),
            Text("service_name"),
        ]
        .map(|field| field.select(&fields, ""))
        .join(", ");
        let mut statement =
            db.prepare(&format!("SELECT ROWID, {fields} FROM chat ORDER BY ROWID"))?;
        let mut rows = statement.query([])?;
        while let Some(row) = rows.next()? {
            let row_id = row.get(0)?;
            let style: Option<i64> = row.get(1)?;
            let identifier = nonempty(row, 2)?;
            let title = text(row, 3)?.filter(|s| !s.trim().is_empty());
            let guid = nonempty(row, 4)?;
            let mut members = participants.remove(&row_id).unwrap_or_default();
            let is_group = style == Some(43)
                || members.len() > 1
                || (style != Some(45) && guid.as_deref().is_some_and(|s| s.contains(";+;")));
            directory.uncertain_chats += usize::from(style == Some(45) && members.len() > 1);
            let id = if is_group {
                format!(
                    "group:{}",
                    identifier.or(guid).unwrap_or_else(|| row_id.to_string())
                )
            } else {
                if members.is_empty() {
                    let person = if let Some(address) =
                        identifier.filter(|s| is_address(&normalized_address(s)))
                    {
                        directory
                            .person(format!("address:{}", normalized_address(&address)), address)
                    } else {
                        directory.uncertain_chats += 1;
                        directory.person(
                            format!("unknown:chat:{row_id}"),
                            format!("Unknown conversation ({row_id})"),
                        )
                    };
                    members.insert(person);
                }
                format!(
                    "direct:{}",
                    members.first().expect("direct chat has one member")
                )
            };
            let conversation = directory
                .conversations
                .entry(id.clone())
                .or_insert_with(|| Conversation {
                    id: id.clone(),
                    name: String::new(),
                    name_source: NameSource::Participants,
                    participant_ids: vec![],
                    is_group,
                });
            members.extend(std::mem::take(&mut conversation.participant_ids));
            conversation.participant_ids = members.into_iter().collect();
            if let Some(title) = title.filter(|_| is_group) {
                conversation.name = title;
                conversation.name_source = NameSource::Explicit;
            } else if conversation.name_source == NameSource::Participants {
                conversation.name = if conversation.participant_ids.is_empty() {
                    "Unnamed group".into()
                } else {
                    conversation
                        .participant_ids
                        .iter()
                        .map(|id| directory.people[id].name())
                        .collect::<Vec<_>>()
                        .join(", ")
                };
            }
            directory.chats.insert(row_id, id);
            if let Some(service) = nonempty(row, 5)? {
                directory.services.insert(row_id, service);
            }
        }
        Ok(directory)
    }
}

#[derive(Default)]
struct Notes {
    orphans: usize,
    ambiguous: usize,
    invalid_dates: usize,
    unsent: usize,
    duplicates: usize,
    unknown_types: BTreeSet<String>,
}

struct RawMessage {
    row_id: i64,
    id: String,
    date: Option<DateTime<FixedOffset>>,
    from_me: bool,
    handle: Option<i64>,
    service: Option<String>,
    kind: MessageKind,
    unknown_event: Option<String>,
    edit_date: Option<DateTime<FixedOffset>>,
    unsent: bool,
    body: Option<String>,
    chats: BTreeSet<i64>,
}

fn classify(row: &Row<'_>, guid: Option<&str>) -> DbResult<(MessageKind, Option<String>)> {
    let int = |i: usize| row.get::<_, Option<i64>>(i).map(Option::unwrap_or_default);
    let associated = int(6)?;
    let item = int(7)?;
    let kind = if matches!(associated, 1000 | 2000..=2007 | 3000..=3007) {
        MessageKind::Reaction
    } else if associated == 4000 {
        MessageKind::System
    } else if item != 0 || int(8)? != 0 || int(10)? != 0 || int(11)? != 0 {
        if !(0..=6).contains(&item) {
            return Ok((MessageKind::System, Some(format!("item {item}"))));
        }
        MessageKind::System
    } else if !matches!(associated, 0 | 2 | 3) {
        return Ok((
            MessageKind::System,
            Some(format!("association {associated}")),
        ));
    } else if nonempty(row, 12)?.is_some_and(|s| s.contains("com.apple.messages.Polls"))
        && nonempty(row, 13)?.is_some_and(|s| Some(s.to_lowercase().as_str()) != guid)
    {
        MessageKind::System
    } else {
        MessageKind::Message
    };
    Ok((kind, None))
}

impl RawMessage {
    fn read(row: &Row<'_>, analyze_emojis: bool) -> DbResult<Self> {
        let row_id = row.get(0)?;
        let guid = nonempty(row, 1)?.map(|s| s.to_lowercase());
        let (kind, unknown_event) = classify(row, guid.as_deref())?;
        let from_me = row.get::<_, Option<i64>>(3)?.unwrap_or_default() != 0;
        Ok(Self {
            row_id,
            id: guid.unwrap_or_else(|| format!("row:{row_id}")),
            date: apple_date(row.get(2)?),
            from_me,
            handle: row.get(4)?,
            service: nonempty(row, 5)?,
            kind,
            unknown_event,
            edit_date: apple_date(row.get(9)?),
            unsent: from_me
                && row.get::<_, Option<i64>>(14)? == Some(0)
                && row.get::<_, Option<i64>>(15)?.unwrap_or_default() <= 0,
            body: if analyze_emojis && kind == MessageKind::Message {
                text(row, 17)?
            } else {
                None
            },
            chats: BTreeSet::new(),
        })
    }
}

struct Import {
    directory: Directory,
    messages: Vec<MessageRecord>,
    by_id: HashMap<String, usize>,
    edits: HashMap<String, usize>,
    notes: Notes,
}

impl Import {
    fn append(&mut self, raw: RawMessage, cancel: &AtomicBool) -> DbResult<()> {
        let Some(date) = raw.date else {
            self.notes.invalid_dates += 1;
            return Ok(());
        };
        if raw.unsent {
            self.notes.unsent += 1;
            return Ok(());
        }
        let mapped: BTreeSet<_> = raw
            .chats
            .iter()
            .filter_map(|i| self.directory.chats.get(i))
            .collect();
        let Some(chosen) = mapped
            .iter()
            .min_by_key(|id| (!self.directory.conversations[**id].is_group, **id))
        else {
            self.notes.orphans += 1;
            return Ok(());
        };
        self.notes.ambiguous += usize::from(mapped.len() > 1);
        let conversation_id = (*chosen).clone();
        if let Some(event) = raw.unknown_event {
            self.notes.unknown_types.insert(event);
        }
        let index = if let Some(&index) = self.by_id.get(&raw.id) {
            self.notes.duplicates += 1;
            index
        } else {
            let sender_id = if raw.from_me {
                None
            } else if let Some(handle) = raw.handle.filter(|id| *id > 0) {
                Some(self.directory.handle(handle))
            } else {
                let chat = &self.directory.conversations[&conversation_id];
                Some(if !chat.is_group && chat.participant_ids.len() == 1 {
                    chat.participant_ids[0].clone()
                } else {
                    self.directory.person(
                        format!("unknown:sender:{conversation_id}"),
                        "Unknown participant".into(),
                    )
                })
            };
            let service = raw
                .service
                .or_else(|| {
                    raw.chats
                        .iter()
                        .find_map(|id| self.directory.services.get(id).cloned())
                })
                .unwrap_or_else(|| "Unknown".into());
            let index = self.messages.len();
            self.by_id.insert(raw.id.clone(), index);
            self.messages.push(MessageRecord {
                id: raw.id.clone(),
                date,
                conversation_id,
                sender_id,
                is_from_me: raw.from_me,
                kind: raw.kind,
                service,
                source_row_id: Some(raw.row_id),
                emoji_counts: raw
                    .body
                    .as_deref()
                    .map(|s| count_emojis(s, cancel))
                    .transpose()?,
            });
            index
        };
        if let Some(edit_date) = raw.edit_date.filter(|_| raw.kind == MessageKind::Message) {
            if let Some(&edit) = self.edits.get(&raw.id) {
                self.messages[edit].date = self.messages[edit].date.max(edit_date);
            } else {
                let original = &self.messages[index];
                self.edits.insert(raw.id.clone(), self.messages.len());
                self.messages.push(MessageRecord {
                    id: format!("latest-edit:{}", raw.id),
                    kind: MessageKind::Edit,
                    date: edit_date,
                    emoji_counts: None,
                    ..original.clone()
                });
            }
        }
        Ok(())
    }
}

pub fn load(
    path: &Path,
    analyze_emojis: bool,
    cancel: &Arc<AtomicBool>,
) -> Result<Dataset, String> {
    let db = snapshot(path, analyze_emojis, cancel).map_err(describe)?;
    load_snapshot(&db, path, analyze_emojis, cancel).map_err(describe)
}

fn load_snapshot(
    db: &Connection,
    path: &Path,
    analyze_emojis: bool,
    cancel: &AtomicBool,
) -> DbResult<Dataset> {
    let metadata = columns(db, "message")?;
    let join = columns(db, "chat_message_join")?;
    if !metadata.contains("date")
        || !metadata.contains("is_from_me")
        || !join.contains("chat_id")
        || !join.contains("message_id")
    {
        return Err(Error::InvalidQuery);
    }
    let mut import = Import {
        directory: Directory::read(db)?,
        messages: vec![],
        by_id: HashMap::new(),
        edits: HashMap::new(),
        notes: Notes::default(),
    };
    use Field::{Integer, Text};
    let mut fields = vec!["m.ROWID".into()];
    fields.extend(
        [
            Text("guid"),
            Integer("date"),
            Integer("is_from_me"),
            Integer("handle_id"),
            Text("service"),
            Integer("associated_message_type"),
            Integer("item_type"),
            Integer("group_action_type"),
            Integer("date_edited"),
            Integer("is_system_message"),
            Integer("is_service_message"),
            Text("balloon_bundle_id"),
            Text("associated_message_guid"),
            Integer("is_sent"),
            Integer("date_delivered"),
        ]
        .map(|field| field.select(&metadata, "m.")),
    );
    fields.push("CAST(j.chat_id AS INTEGER)".into());
    if analyze_emojis {
        fields.push(Text("text").select(&metadata, "m."));
    }
    let mut statement = db.prepare(&format!(
        "SELECT {} FROM message m LEFT JOIN chat_message_join j ON j.message_id=m.ROWID ORDER BY m.ROWID, j.chat_id",
        fields.join(", ")
    ))?;
    let mut rows = statement.query([])?;
    let mut pending: Option<RawMessage> = None;
    while let Some(row) = rows.next()? {
        check(cancel)?;
        let row_id = row.get(0)?;
        if pending.as_ref().is_none_or(|m| m.row_id != row_id) {
            if let Some(done) = pending.take() {
                import.append(done, cancel)?;
            }
            pending = Some(RawMessage::read(row, analyze_emojis)?);
        }
        if let Some(chat) = row.get(16)? {
            pending
                .as_mut()
                .expect("message has been read")
                .chats
                .insert(chat);
        }
    }
    if let Some(done) = pending {
        import.append(done, cancel)?;
    }
    let mut warnings = vec!["Only history available on this Mac is included. Messages in iCloud and deleted history may be incomplete.".into()];
    if !metadata.contains("associated_message_type") || !metadata.contains("item_type") {
        warnings.push("This older database omits event metadata. Reaction and system-event counts may be incomplete.".into());
    }
    if !metadata.contains("guid") {
        warnings.push("Messages have no identifiers. Duplicate rows cannot be identified.".into());
    }
    let notes = import.notes;
    for (count, detail) in [
        (
            notes.orphans,
            "records without an available conversation were omitted.",
        ),
        (
            notes.ambiguous,
            "records linked to multiple conversations were counted once, preferring groups.",
        ),
        (
            notes.invalid_dates,
            "records with missing or invalid timestamps were omitted.",
        ),
        (
            notes.unsent,
            "outgoing records not marked as sent or delivered were omitted.",
        ),
        (
            notes.duplicates,
            "duplicate message identifiers were counted once.",
        ),
        (
            import.directory.unknown_handles.len(),
            "missing sender records use unknown-sender labels.",
        ),
        (
            import.directory.uncertain_chats,
            "conversations had incomplete or inconsistent participant metadata.",
        ),
    ] {
        if count > 0 {
            warnings.push(format!("{count} {detail}"));
        }
    }
    if !notes.unknown_types.is_empty() {
        warnings.push(format!(
            "Unrecognized event types ({}) are included in system events.",
            notes
                .unknown_types
                .into_iter()
                .collect::<Vec<_>>()
                .join(", ")
        ));
    }
    if !import.edits.is_empty() {
        warnings.push("Edits count separately at the latest edit date of each message. Full edit and unsend history is unavailable.".into());
    }
    if analyze_emojis {
        warnings.push(
            "Emoji counts use available plain text. Formatted message bodies are excluded.".into(),
        );
        let missing = import
            .messages
            .iter()
            .filter(|m| m.kind == MessageKind::Message && m.emoji_counts.is_none())
            .count();
        if missing > 0 {
            warnings.push(format!(
                "{missing} messages had no available plain text for emoji analysis."
            ));
        }
    }
    let used_chats: HashSet<_> = import.messages.iter().map(|m| &m.conversation_id).collect();
    let conversations: Vec<_> = import
        .directory
        .conversations
        .into_values()
        .filter(|chat| used_chats.contains(&chat.id))
        .collect();
    let used_people: HashSet<_> = conversations
        .iter()
        .flat_map(|chat| &chat.participant_ids)
        .chain(import.messages.iter().filter_map(|m| m.sender_id.as_ref()))
        .collect();
    let people = import
        .directory
        .people
        .into_values()
        .filter(|person| used_people.contains(&person.id))
        .collect();
    import
        .messages
        .sort_by(|a, b| a.date.cmp(&b.date).then_with(|| a.id.cmp(&b.id)));
    check(cancel)?;
    Ok(Dataset {
        messages: import.messages.into(),
        people,
        conversations,
        imported_at: crate::model::calendar().now(),
        source_name: path
            .file_name()
            .unwrap_or_default()
            .to_string_lossy()
            .into_owned(),
        warnings,
        emoji_analysis_enabled: analyze_emojis,
    })
}

fn count_emojis(body: &str, cancel: &AtomicBool) -> DbResult<HashMap<String, usize>> {
    let mut counts = HashMap::new();
    for (index, cluster) in body.graphemes(true).enumerate() {
        if index % 1024 == 0 {
            check(cancel)?;
        }
        if is_emoji(cluster) {
            *counts.entry(cluster.to_owned()).or_default() += 1;
        }
    }
    Ok(counts)
}

fn is_keycap_base(c: char) -> bool {
    c == '#' || c == '*' || c.is_ascii_digit()
}

fn is_emoji(cluster: &str) -> bool {
    let mut scalars = cluster.chars();
    let Some(first) = scalars.next().filter(|c| c.is_emoji_char()) else {
        return false;
    };
    if is_keycap_base(first) {
        return matches!(scalars.as_str(), "\u{20e3}" | "\u{fe0f}\u{20e3}");
    }
    if is_regional_indicator(first) {
        return scalars.next().is_some_and(is_regional_indicator) && scalars.next().is_none();
    }
    if first == '🏴'
        && let Some(tags) = scalars.as_str().strip_suffix('\u{e007f}')
    {
        return !tags.is_empty()
            && tags
                .chars()
                .all(|c| ('\u{e0020}'..='\u{e007e}').contains(&c));
    }
    let mut presented = false;
    for component in cluster.split('\u{200d}') {
        let mut chars = component.chars();
        let Some(base) = chars.next() else {
            return false;
        };
        use EmojiStatus::*;
        let status = base.emoji_status();
        if !base.is_emoji_char()
            || status == EmojiPresentationAndModifierAndEmojiComponent
            || is_keycap_base(base)
            || is_regional_indicator(base)
        {
            return false;
        }
        let suffix = chars.as_str();
        let variation = suffix.starts_with('\u{fe0f}');
        let tail = suffix.strip_prefix('\u{fe0f}').unwrap_or(suffix);
        let mut modifier = tail.chars();
        let modified = modifier
            .next()
            .is_some_and(|c| c.emoji_status() == EmojiPresentationAndModifierAndEmojiComponent)
            && modifier.next().is_none()
            && matches!(status, EmojiModifierBase | EmojiPresentationAndModifierBase);
        if !tail.is_empty() && !modified {
            return false;
        }
        presented |= variation
            || modified
            || matches!(
                status,
                EmojiPresentation
                    | EmojiPresentationAndModifierBase
                    | EmojiPresentationAndEmojiComponent
            );
    }
    presented
}

#[cfg(test)]
mod tests;
