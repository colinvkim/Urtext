use std::{
    collections::{HashMap, HashSet},
    sync::Arc,
};

use chrono::{DateTime, FixedOffset, NaiveDate, Timelike};
use recount::{
    model::{Conversation, Dataset, MessageKind, MessageRecord, NameSource, Person, calendar},
    stats::{ActivityGranularity, DatePreset, DateRange, Engine, HighlightKind, Scope},
};

fn date(year: i32, month: u32, day: u32) -> NaiveDate {
    NaiveDate::from_ymd_opt(year, month, day).unwrap()
}
fn at(day: NaiveDate, hour: u32) -> DateTime<FixedOffset> {
    calendar()
        .at_local_time(day.and_hms_opt(hour, 0, 0).unwrap())
        .unwrap()
}

fn message(id: &str, chat: &str, day: NaiveDate, from_me: bool) -> MessageRecord {
    MessageRecord {
        id: id.into(),
        conversation_id: chat.into(),
        date: at(day, 12),
        sender_id: (!from_me).then(|| "alice".into()),
        is_from_me: from_me,
        kind: MessageKind::Message,
        service: "iMessage".into(),
        source_row_id: None,
        emoji_counts: None,
    }
}

fn dataset(messages: Vec<MessageRecord>) -> Arc<Dataset> {
    let people = ["alice", "bob"].map(|id| Person {
        id: id.into(),
        address: format!("{id}@example.com"),
        display_name: Some(id.into()),
    });
    let chats: [(&str, &[&str], bool); 6] = [
        ("a", &["alice"], false),
        ("sms", &["alice"], false),
        ("b", &["bob"], false),
        ("g", &["alice", "bob"], true),
        ("malformed", &["alice", "bob"], false),
        ("unknown", &["unsaved"], false),
    ];
    let conversations = chats
        .into_iter()
        .map(|(id, participants, is_group)| Conversation {
            id: id.into(),
            name: id.into(),
            participant_ids: participants.iter().map(|&p| p.into()).collect(),
            is_group,
            name_source: NameSource::Explicit,
        })
        .collect();
    Arc::new(Dataset {
        messages: messages.into(),
        people: Vec::from(people),
        conversations,
        imported_at: at(date(2025, 4, 3), 12),
        source_name: "Test".into(),
        warnings: Vec::new(),
        emoji_analysis_enabled: true,
    })
}

#[test]
fn scoped_rows_count_once_and_respect_conversation_exclusions() {
    let day = date(2025, 3, 8);
    let first = message("sent", "a", day, true);
    let mut records = vec![
        first.clone(),
        first,
        message("sms", "sms", day, false),
        message("bob", "b", day, false),
        message("group", "g", day, false),
        message("mine", "g", day, true),
        message("no-chat", "missing", day, false),
    ];
    for (id, kind) in [
        ("tapback", MessageKind::Reaction),
        ("edited", MessageKind::Edit),
        ("event", MessageKind::System),
    ] {
        records.push(MessageRecord {
            kind,
            ..message(id, "a", day, false)
        });
    }
    let data = dataset(records);
    let empty = HashSet::new();
    let range = DatePreset::Custom.resolve(day, &data, (day, day));
    let engine = Engine::new(data.clone(), &empty, &empty);
    let overview = engine.report(&Scope::All, &range);
    assert_eq!(
        (
            overview.total,
            overview.sent,
            overview.received,
            overview.both_sent_days
        ),
        (5, 2, 3, 1)
    );
    assert_eq!(
        (overview.reactions, overview.edits, overview.system_events),
        (1, 1, 1)
    );
    let alice = Scope::Person("alice".into());
    assert_eq!(engine.report(&alice, &range).direct_share, Some(2.0 / 3.0));
    assert_eq!(
        engine
            .searchable_messages(&alice, &range)
            .iter()
            .map(|m| m.id.as_str())
            .collect::<Vec<_>>(),
        ["sent", "sms"]
    );
    let excluded = Engine::new(data.clone(), &HashSet::from(["alice".into()]), &empty);
    assert!(excluded.searchable_messages(&alice, &range).is_empty());
    assert_eq!(excluded.people(&range)[0].person.id, "bob");
    let group = Scope::Group("g".into());
    let contributors = excluded.report(&group, &range).participants;
    assert_eq!(
        contributors
            .iter()
            .map(|p| (p.name.as_str(), p.count))
            .collect::<Vec<_>>(),
        [("You", 1), ("alice", 1), ("bob", 0)]
    );
    let excluded = Engine::new(data, &empty, &HashSet::from(["g".into()]));
    assert!(excluded.groups(&range).is_empty());
    assert_eq!(excluded.report(&Scope::All, &range).total, 3);
}

#[test]
fn monthly_leaders_keep_empty_months_and_ties_and_emoji_coverage_counts_missing_text() {
    let jan = date(2025, 1, 1);
    let mar = date(2025, 3, 1);
    let counts = Some(HashMap::from([("👍🏽".into(), 3)]));
    let data = dataset(vec![
        MessageRecord {
            emoji_counts: counts.clone(),
            ..message("sent", "a", jan, true)
        },
        MessageRecord {
            emoji_counts: Some(HashMap::new()),
            ..message("none", "sms", jan, false)
        },
        message("missing", "b", jan, false),
        message("invalid", "malformed", mar, false),
        message("unknown", "unknown", mar, false),
        message("alice", "a", mar, false),
        message("bob", "b", mar, false),
        MessageRecord {
            kind: MessageKind::Edit,
            emoji_counts: counts,
            ..message("edit", "b", mar, false)
        },
    ]);
    let engine = Engine::new(data.clone(), &HashSet::new(), &HashSet::new());
    let range = DatePreset::Custom.resolve(mar, &data, (jan, mar));
    let r = engine.report(&Scope::All, &range);
    let ranks: Vec<Vec<(&str, usize)>> = r
        .top_contacts_by_month
        .iter()
        .map(|m| {
            m.leaders
                .iter()
                .map(|p| (p.person.id.as_str(), p.total))
                .collect()
        })
        .collect();
    assert_eq!(
        ranks,
        [vec![("alice", 2)], vec![], vec![("alice", 1), ("bob", 1)]]
    );
    assert_eq!(
        r.highlights
            .iter()
            .find(|h| h.kind == HighlightKind::TopPerson)
            .unwrap()
            .target_id
            .as_deref(),
        Some("alice")
    );
    assert_eq!(
        (r.emoji_analyzed_messages, r.emoji_unavailable_messages),
        (2, 5)
    );
    assert_eq!(
        r.emojis
            .iter()
            .map(|e| (e.emoji.as_str(), e.sent, e.received))
            .collect::<Vec<_>>(),
        [("👍🏽", 3, 0)]
    );
    let mut disabled = (*data).clone();
    disabled.emoji_analysis_enabled = false;
    let r = Engine::new(Arc::new(disabled), &HashSet::new(), &HashSet::new())
        .report(&Scope::All, &range);
    assert_eq!(
        (r.emoji_analyzed_messages, r.emoji_unavailable_messages),
        (0, 7)
    );
    assert!(r.emojis.is_empty());
}

#[test]
fn local_dates_cover_full_days_and_require_a_complete_comparison() {
    let today = date(2025, 4, 3);
    let spring = date(2025, 3, 8);
    let last = date(2025, 3, 10);
    let tomorrow = last.succ_opt().unwrap();
    let data = dataset(vec![
        message("old", "b", date(2023, 9, 1), false),
        message("previous", "a", date(2025, 3, 5), false),
        MessageRecord {
            date: at(spring, 0),
            ..message("start", "a", spring, false)
        },
        MessageRecord {
            date: at(last, 23),
            ..message("late", "a", last, true)
        },
        MessageRecord {
            date: at(tomorrow, 0),
            ..message("end", "a", tomorrow, false)
        },
    ]);
    let engine = Engine::new(data.clone(), &HashSet::new(), &HashSet::new());
    let range = DatePreset::Custom.resolve(today, &data, (spring, last));
    let r = engine.report(&Scope::Person("alice".into()), &range);
    assert_eq!(
        (r.period_days, r.total, r.previous_total, r.percent_change),
        (3, 2, Some(1), Some(100.0))
    );
    assert_eq!(r.previous_range.unwrap().start, date(2025, 3, 5));
    assert_eq!(
        r.daily_activity.iter().map(|b| b.count).collect::<Vec<_>>(),
        [1, 0, 1]
    );
    assert_eq!(r.busiest_day.unwrap().date, spring);
    assert_eq!(r.hourly_activity[23].count, 1);
    assert_eq!(r.first_available.unwrap().date_naive(), date(2025, 3, 5));
    assert_eq!(r.latest_available.unwrap().hour(), 0);
    let resolve = |preset: DatePreset| preset.resolve(today, &data, (today, today));
    let last_year = resolve(DatePreset::LastYear);
    assert_eq!(
        (last_year.start, last_year.end),
        (date(2024, 1, 1), date(2025, 1, 1))
    );
    assert_eq!(
        engine.report(&Scope::All, &last_year).activity_granularity,
        ActivityGranularity::Week
    );
    let rolling = resolve(DatePreset::Past12Months);
    assert_eq!(
        (rolling.start, rolling.end),
        (date(2024, 4, 4), date(2025, 4, 4))
    );
    let future = DatePreset::Custom.resolve(today, &data, (today, date(2025, 4, 20)));
    assert_eq!(engine.report(&Scope::All, &future).previous_total, None);
    let insufficient = DateRange {
        start: date(2024, 1, 1),
        end: date(2025, 1, 1),
        previous: Some((date(2023, 1, 1), date(2024, 1, 1))),
    };
    assert_eq!(
        engine.report(&Scope::All, &insufficient).previous_range,
        None
    );
}
