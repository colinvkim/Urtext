use std::collections::HashMap;
use std::f64::consts::TAU;

use chrono::{DateTime, Datelike, FixedOffset, NaiveDate};

use crate::model::{
    Conversation, Dataset, MessageKind, MessageRecord, NameSource, Person, calendar,
};

const PEOPLE: [&str; 12] = [
    "Maya Chen",
    "Alex Morgan",
    "Sam Rivera",
    "Jamie Park",
    "Priya Shah",
    "Oliver Brooks",
    "Sophie Nguyen",
    "Noah Kim",
    "Emma Wilson",
    "Leo Martinez",
    "Zoe Cooper",
    "Avery Taylor",
];
const VOLUMES: [usize; 12] = [29, 24, 19, 16, 13, 11, 9, 7, 6, 5, 4, 3];
const GROUPS: [(&str, &[usize]); 5] = [
    ("The Sunday Club", &[0, 1, 2, 4, 8]),
    ("Family", &[3, 5, 9]),
    ("Weekend Wanderers", &[0, 2, 6, 10]),
    ("Dinner plans", &[1, 4, 7, 11]),
    ("Book Club", &[3, 6, 8, 10, 11]),
];
const HOURS: [u32; 24] = [
    8, 9, 9, 10, 11, 12, 12, 13, 14, 16, 17, 17, 18, 18, 19, 19, 19, 20, 20, 20, 21, 21, 22, 23,
];

struct Generator {
    state: u64,
    now: DateTime<FixedOffset>,
    records: Vec<MessageRecord>,
}

impl Generator {
    fn draw(&mut self, upper: usize) -> usize {
        self.state = self.state.wrapping_add(0x9e3779b97f4a7c15);
        let mut value = self.state;
        value = (value ^ (value >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
        value = (value ^ (value >> 27)).wrapping_mul(0x94d049bb133111eb);
        ((value ^ (value >> 31)) % upper as u64) as usize
    }

    fn conversation(
        &mut self,
        day: NaiveDate,
        chat: &Conversation,
        count: usize,
        sent_percent: usize,
    ) {
        for _ in 0..count {
            let hour = HOURS[self.draw(HOURS.len())];
            let time = day
                .and_hms_opt(hour, self.draw(60) as u32, self.draw(60) as u32)
                .unwrap();
            let Some(date) = calendar().at_local_time(time) else {
                continue;
            };
            if date > self.now {
                continue;
            }
            let sent = self.draw(100) < sent_percent;
            let sender = (!sent)
                .then(|| chat.participant_ids[self.draw(chat.participant_ids.len())].clone());
            let service = match self.draw(100) {
                0..=91 => "iMessage",
                92..=97 => "SMS",
                _ => "RCS",
            };
            let sequence = self.records.len() + 1;
            let emoji_counts = match sequence % 13 {
                0 | 1 => HashMap::from([("😂".into(), 1 + sequence % 3)]),
                2 => HashMap::from([("❤️".into(), 1)]),
                3 => HashMap::from([("🙌".into(), 1), ("🎉".into(), 1)]),
                4 => HashMap::from([("👍🏽".into(), 1)]),
                5 => HashMap::from([("👩🏽‍💻".into(), 1)]),
                _ => HashMap::new(),
            };
            self.records.push(MessageRecord {
                id: format!("demo-{sequence}"),
                date,
                conversation_id: chat.id.clone(),
                sender_id: sender.clone(),
                is_from_me: sent,
                service: service.into(),
                kind: MessageKind::Message,
                emoji_counts: Some(emoji_counts),
                source_row_id: None,
            });
            let kind = match self.draw(120) {
                0..=7 => MessageKind::Reaction,
                8 => MessageKind::Edit,
                _ => continue,
            };
            self.records.push(MessageRecord {
                id: format!("demo-{}", sequence + 1),
                date,
                conversation_id: chat.id.clone(),
                sender_id: sender,
                is_from_me: sent,
                service: service.into(),
                kind,
                emoji_counts: None,
                source_row_id: None,
            });
        }
    }
}

pub fn make(now: DateTime<FixedOffset>) -> Dataset {
    let people: Vec<_> = PEOPLE
        .iter()
        .enumerate()
        .map(|(index, name)| Person {
            id: format!("demo-person-{index}"),
            address: format!("{}@example.com", name.to_lowercase().replace(' ', ".")),
            display_name: Some((*name).into()),
        })
        .collect();
    let mut conversations: Vec<_> = people
        .iter()
        .map(|p| Conversation {
            id: format!("direct-{}", p.id),
            name: p.name().into(),
            participant_ids: vec![p.id.clone()],
            is_group: false,
            name_source: NameSource::Explicit,
        })
        .collect();
    conversations.extend(
        GROUPS
            .iter()
            .enumerate()
            .map(|(i, (name, ids))| Conversation {
                id: format!("demo-group-{i}"),
                name: (*name).into(),
                participant_ids: ids.iter().map(|&i| people[i].id.clone()).collect(),
                is_group: true,
                name_source: NameSource::Explicit,
            }),
    );
    let (direct, groups) = conversations.split_at(people.len());
    let first = NaiveDate::from_ymd_opt(now.year() - 2, 1, 1).unwrap();
    let mut generator = Generator {
        state: 0x5245434f554e54,
        now,
        records: Vec::with_capacity(100_000),
    };
    for (index, day) in first
        .iter_days()
        .take_while(|day| *day <= now.date_naive())
        .enumerate()
    {
        if generator.draw(100) < 5 && index > 0 {
            continue;
        }
        let month = day.month() as usize;
        let weekend = day.weekday().number_from_monday() >= 6;
        for (i, chat) in direct.iter().enumerate() {
            if index != 0 && generator.draw(100) >= (84 - i * 5).max(17) {
                continue;
            }
            let seasonal = 0.82 + 0.28 * ((month + i * 2) as f64 / 12.0 * TAU).sin();
            let trend = 0.86 + (day.year() - first.year()) as f64 * 0.10;
            let mut count =
                ((VOLUMES[i] as f64 * seasonal * trend * (45 + generator.draw(115)) as f64 / 100.0)
                    as usize)
                    .max(1);
            if month == 7 && day.day() == 14 && i < 3 {
                count *= 3
            }
            if index % 43 == i {
                count += 35 + generator.draw(40)
            }
            generator.conversation(day, chat, count, 43 + i % 4 * 3);
        }
        for (i, chat) in groups.iter().enumerate() {
            let chance = [71, 79, 47, 34, 24][i] + if weekend { 12 } else { 0 };
            if generator.draw(100) >= chance {
                continue;
            }
            let mut count = [19, 15, 14, 11, 9][i] + generator.draw(18);
            if weekend {
                count = count * 5 / 4
            }
            if index % 67 == i {
                count *= 3
            }
            generator.conversation(day, chat, count, 22 + i * 3);
            if generator.draw(180) == 0
                && let Some(date) = calendar().at_local_time(day.and_hms_opt(0, 0, 0).unwrap())
            {
                generator.records.push(MessageRecord {
                    id: format!("demo-{}", generator.records.len() + 1),
                    date,
                    conversation_id: chat.id.clone(),
                    sender_id: None,
                    is_from_me: false,
                    kind: MessageKind::System,
                    service: "iMessage".into(),
                    emoji_counts: None,
                    source_row_id: None,
                });
            }
        }
    }
    generator
        .records
        .sort_unstable_by(|a, b| a.date.cmp(&b.date).then_with(|| a.id.cmp(&b.id)));
    Dataset {
        messages: generator.records.into(),
        people,
        conversations,
        imported_at: now,
        source_name: "Sample data".into(),
        warnings: vec![
            "These are invented conversations. Your Messages have not been accessed.".into(),
        ],
        emoji_analysis_enabled: true,
    }
}
