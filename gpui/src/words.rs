use std::{
    collections::{BTreeMap, HashSet},
    path::Path,
    sync::{Arc, LazyLock, atomic::AtomicBool},
};

use icu_normalizer::ComposingNormalizer;
use regex::Regex;
use rusqlite::{Connection, params_from_iter};

use crate::{
    importer::{apple_date, check_cancelled, columns, describe, nonempty, snapshot, text},
    model::{MessageKind, MessageRecord},
};

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct WordCount {
    pub word: String,
    pub sent_occurrences: usize,
    pub received_occurrences: usize,
    pub matching_messages: usize,
    pub searched_messages: usize,
    pub total_messages: usize,
}

impl WordCount {
    pub fn total_occurrences(&self) -> usize {
        self.sent_occurrences + self.received_occurrences
    }

    pub fn unavailable_messages(&self) -> usize {
        self.total_messages - self.searched_messages
    }
}

static TOKENS: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"[\p{L}\p{N}_][\p{L}\p{M}\p{N}_]*(?:['-][\p{L}\p{N}_][\p{L}\p{M}\p{N}_]*)*")
        .expect("word token pattern")
});

fn normalize(s: &str) -> String {
    ComposingNormalizer::new_nfc()
        .normalize(s)
        .replace('’', "'")
        .to_lowercase()
}

pub fn count(
    word: &str,
    messages: &[&MessageRecord],
    path: &Path,
    cancel: &Arc<AtomicBool>,
) -> Result<WordCount, String> {
    let word = normalize(word.trim());
    if !TOKENS
        .find(&word)
        .is_some_and(|m| m.range() == (0..word.len()))
    {
        return Err("Enter a single word. Apostrophes, hyphens, and numbers are supported.".into());
    }
    check_cancelled(cancel)?;
    let mut seen = HashSet::new();
    let mut by_row = BTreeMap::new();
    for &record in messages {
        if record.kind == MessageKind::Message
            && seen.insert(&record.id)
            && let Some(row_id) = record.source_row_id
        {
            by_row.entry(row_id).or_insert(record);
        }
    }
    let mut result = WordCount {
        word,
        total_messages: seen.len(),
        ..Default::default()
    };
    if by_row.is_empty() {
        return Ok(result);
    }
    let db = snapshot(path, true, cancel).map_err(describe)?;
    count_rows(&db, &by_row, &mut result, cancel)?;
    Ok(result)
}

fn count_rows(
    db: &Connection,
    by_row: &BTreeMap<i64, &MessageRecord>,
    result: &mut WordCount,
    cancel: &AtomicBool,
) -> Result<(), String> {
    let fields = columns(db, "message").map_err(describe)?;
    if !fields.contains("date") || !fields.contains("is_from_me") {
        return Err(describe(rusqlite::Error::InvalidQuery));
    }
    if !fields.contains("text") {
        return Ok(());
    }
    let guid = if fields.contains("guid") {
        "guid"
    } else {
        "NULL"
    };
    let row_ids: Vec<_> = by_row.keys().collect();
    for batch in row_ids.chunks(500) {
        check_cancelled(cancel)?;
        let placeholders = vec!["?"; batch.len()].join(",");
        let mut statement = db.prepare_cached(&format!(
            "SELECT ROWID, {guid}, CAST(date AS INTEGER), CAST(is_from_me AS INTEGER), text FROM message WHERE ROWID IN ({placeholders})"
        )).map_err(describe)?;
        let mut rows = statement.query(params_from_iter(batch)).map_err(describe)?;
        while let Some(row) = rows.next().map_err(describe)? {
            check_cancelled(cancel)?;
            let row_id = row.get::<_, i64>(0).map_err(describe)?;
            let record = by_row[&row_id];
            let id = nonempty(row, 1)
                .map_err(describe)?
                .map(|s| s.to_lowercase())
                .unwrap_or_else(|| format!("row:{row_id}"));
            let date = apple_date(row.get(2).map_err(describe)?);
            let from_me = row
                .get::<_, Option<i64>>(3)
                .map_err(describe)?
                .unwrap_or_default()
                != 0;
            if id != record.id || date != Some(record.date) || from_me != record.is_from_me {
                continue;
            }
            let Some(body) = text(row, 4).map_err(describe)? else {
                continue;
            };
            let body = normalize(&body);
            let mut hits = 0;
            for (index, token) in TOKENS.find_iter(&body).enumerate() {
                if index % 1024 == 0 {
                    check_cancelled(cancel)?;
                }
                hits += usize::from(token.as_str() == result.word);
            }
            result.searched_messages += 1;
            result.matching_messages += usize::from(hits > 0);
            if from_me {
                result.sent_occurrences += hits;
            } else {
                result.received_occurrences += hits;
            }
        }
    }
    Ok(())
}
