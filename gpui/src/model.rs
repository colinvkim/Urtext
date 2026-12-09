use std::collections::HashMap;
use std::sync::{Arc, OnceLock};

use chrono::{DateTime, Datelike, FixedOffset, NaiveDateTime, Timelike, Utc};
use jiff::{Timestamp, civil, tz::TimeZone};
use objc2_foundation::NSString;

pub struct Calendar {
    zone: TimeZone,
}

pub fn calendar() -> &'static Calendar {
    static CALENDAR: OnceLock<Calendar> = OnceLock::new();
    CALENDAR.get_or_init(|| Calendar {
        zone: TimeZone::system(),
    })
}

impl Calendar {
    pub fn name(&self) -> &str {
        self.zone.iana_name().unwrap_or("Local time")
    }

    pub fn now(&self) -> DateTime<FixedOffset> {
        let now = Utc::now();
        self.at_timestamp(now.timestamp(), now.timestamp_subsec_nanos())
            .expect("system clock is in the calendar's supported range")
    }

    pub fn at_timestamp(&self, seconds: i64, nanos: u32) -> Option<DateTime<FixedOffset>> {
        let utc = DateTime::from_timestamp(seconds, nanos)?;
        let instant = Timestamp::new(seconds, nanos.try_into().ok()?).ok()?;
        let offset = FixedOffset::east_opt(self.zone.to_offset(instant).seconds())?;
        Some(utc.with_timezone(&offset))
    }

    pub fn at_local_time(&self, time: NaiveDateTime) -> Option<DateTime<FixedOffset>> {
        let civil = civil::DateTime::new(
            time.year().try_into().ok()?,
            time.month() as i8,
            time.day() as i8,
            time.hour() as i8,
            time.minute() as i8,
            time.second() as i8,
            time.nanosecond() as i32,
        )
        .ok()?;
        let stamp = self.zone.to_timestamp(civil).ok()?.as_nanosecond();
        self.at_timestamp(
            stamp.div_euclid(1_000_000_000) as i64,
            stamp.rem_euclid(1_000_000_000) as u32,
        )
    }
}

pub fn compare_names(left: &str, right: &str) -> std::cmp::Ordering {
    NSString::from_str(left)
        .localizedStandardCompare(&NSString::from_str(right))
        .into()
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MessageKind {
    Message,
    Reaction,
    System,
    Edit,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MessageRecord {
    pub id: String,
    pub date: DateTime<FixedOffset>,
    pub conversation_id: String,
    pub sender_id: Option<String>,
    pub is_from_me: bool,
    pub kind: MessageKind,
    pub service: String,
    pub source_row_id: Option<i64>,
    pub emoji_counts: Option<HashMap<String, usize>>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Person {
    pub id: String,
    pub address: String,
    pub display_name: Option<String>,
}

impl Person {
    pub fn name(&self) -> &str {
        self.display_name.as_deref().unwrap_or(&self.address)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NameSource {
    Explicit,
    Participants,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Conversation {
    pub id: String,
    pub name: String,
    pub participant_ids: Vec<String>,
    pub is_group: bool,
    pub name_source: NameSource,
}

#[derive(Clone, Debug)]
pub struct Dataset {
    pub messages: Arc<[MessageRecord]>,
    pub people: Vec<Person>,
    pub conversations: Vec<Conversation>,
    pub imported_at: DateTime<FixedOffset>,
    pub source_name: String,
    pub warnings: Vec<String>,
    pub emoji_analysis_enabled: bool,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn startup_zone_uses_each_messages_historical_offset() {
        let calendar = Calendar {
            zone: TimeZone::get("America/Los_Angeles").unwrap(),
        };
        let from_iso = |text: &str| {
            let instant = DateTime::parse_from_rfc3339(text).unwrap();
            calendar
                .at_timestamp(instant.timestamp(), instant.timestamp_subsec_nanos())
                .unwrap()
        };
        let before = from_iso("2025-03-09T09:59:59Z");
        let after = from_iso("2025-03-09T10:00:00Z");
        assert_eq!(before.to_rfc3339(), "2025-03-09T01:59:59-08:00");
        assert_eq!(after.to_rfc3339(), "2025-03-09T03:00:00-07:00");
        assert_eq!(calendar.at_local_time(after.naive_local()), Some(after));
    }
}
