use std::cmp::Reverse;
use std::collections::{HashMap, HashSet};
use std::sync::Arc;

use chrono::{DateTime, Datelike, Duration, FixedOffset, Months, NaiveDate, Timelike};

use crate::model::{Conversation, Dataset, MessageKind, MessageRecord, Person, compare_names};

#[derive(Clone, Debug, Default, Hash, PartialEq, Eq)]
pub enum Scope {
    #[default]
    All,
    Person(String),
    Group(String),
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum DatePreset {
    #[default]
    ThisYear,
    LastYear,
    Past12Months,
    AllTime,
    Custom,
}

impl DatePreset {
    pub const ALL: [Self; 5] = [
        Self::ThisYear,
        Self::LastYear,
        Self::Past12Months,
        Self::AllTime,
        Self::Custom,
    ];

    pub fn label(self) -> &'static str {
        match self {
            Self::ThisYear => "This year",
            Self::LastYear => "Last year",
            Self::Past12Months => "Past 12 months",
            Self::AllTime => "All time",
            Self::Custom => "Custom",
        }
    }

    pub fn resolve(
        self,
        today: NaiveDate,
        dataset: &Dataset,
        custom: (NaiveDate, NaiveDate),
    ) -> DateRange {
        let tomorrow = today.succ_opt().unwrap_or(today);
        let year = today.with_ordinal(1).unwrap();
        let last_year = |day: NaiveDate| day.checked_sub_months(Months::new(12)).unwrap_or(day);
        let (start, end, previous) = match self {
            Self::ThisYear => (year, tomorrow, Some((last_year(year), last_year(tomorrow)))),
            Self::LastYear => (
                last_year(year),
                year,
                Some((last_year(last_year(year)), last_year(year))),
            ),
            Self::Past12Months => {
                let start = last_year(tomorrow);
                (start, tomorrow, Some((last_year(start), start)))
            }
            Self::AllTime => {
                let dates = dataset.messages.iter().map(|m| m.date.date_naive());
                let start = dates.clone().min().unwrap_or(today);
                let end = dates.max().unwrap_or(today);
                (start, end.succ_opt().unwrap_or(end), None)
            }
            Self::Custom => {
                let start = custom.0.min(custom.1);
                let last = custom.0.max(custom.1);
                let end = last.succ_opt().unwrap_or(last);
                let previous = start
                    .checked_sub_signed(end - start)
                    .map(|first| (first, start));
                (start, end, previous)
            }
        };
        DateRange {
            start,
            end,
            previous,
        }
    }
}

#[derive(Clone, Copy, Debug, Hash, PartialEq, Eq)]
pub struct DateRange {
    pub start: NaiveDate,
    pub end: NaiveDate,
    pub previous: Option<(NaiveDate, NaiveDate)>,
}

impl DateRange {
    pub fn contains(self, day: NaiveDate) -> bool {
        self.start <= day && day < self.end
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Default)]
pub enum ActivityGranularity {
    #[default]
    Day,
    Week,
    Month,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct DateBucket {
    pub date: NaiveDate,
    pub count: usize,
    pub sent: usize,
    pub received: usize,
}

#[derive(Clone, Debug)]
pub struct PatternBucket {
    pub index: usize,
    pub label: String,
    pub count: usize,
}

#[derive(Clone, Debug)]
pub struct PersonStatistics {
    pub person: Person,
    pub total: usize,
    pub sent: usize,
    pub received: usize,
    pub active_days: usize,
    pub latest_message: Option<DateTime<FixedOffset>>,
}

#[derive(Clone, Debug)]
pub struct GroupStatistics {
    pub conversation: Conversation,
    pub total: usize,
    pub sent: usize,
    pub received: usize,
    pub active_days: usize,
    pub latest_message: Option<DateTime<FixedOffset>>,
}

#[derive(Clone, Debug)]
pub struct ParticipantStatistics {
    pub id: String,
    pub name: String,
    pub count: usize,
    pub is_me: bool,
}

#[derive(Clone, Debug)]
pub struct EmojiStatistics {
    pub emoji: String,
    pub sent: usize,
    pub received: usize,
}

impl EmojiStatistics {
    pub fn total(&self) -> usize {
        self.sent + self.received
    }
}

#[derive(Clone, Debug)]
pub struct MonthlyTopContact {
    pub date: NaiveDate,
    pub leaders: Vec<PersonStatistics>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum HighlightKind {
    BusiestMonth,
    TopPerson,
    TopGroup,
    ActiveDays,
}

#[derive(Clone, Debug)]
pub struct Highlight {
    pub kind: HighlightKind,
    pub date: Option<NaiveDate>,
    pub name: Option<String>,
    pub count: usize,
    pub is_tie: bool,
    pub target_id: Option<String>,
}

#[derive(Clone, Debug, Default)]
pub struct Report {
    pub total: usize,
    pub sent: usize,
    pub received: usize,
    pub active_days: usize,
    pub period_days: usize,
    pub both_sent_days: usize,
    pub reactions: usize,
    pub system_events: usize,
    pub edits: usize,
    pub direct_count: usize,
    pub group_count: usize,
    pub direct_share: Option<f64>,
    pub previous_total: Option<usize>,
    pub previous_range: Option<DateRange>,
    pub percent_change: Option<f64>,
    pub comparison_note: Option<String>,
    pub first_available: Option<DateTime<FixedOffset>>,
    pub latest_available: Option<DateTime<FixedOffset>>,
    pub busiest_day: Option<DateBucket>,
    pub most_active_month: Option<DateBucket>,
    pub daily_activity: Vec<DateBucket>,
    pub monthly_activity: Vec<DateBucket>,
    pub activity: Vec<DateBucket>,
    pub activity_granularity: ActivityGranularity,
    pub hourly_activity: Vec<PatternBucket>,
    pub weekday_activity: Vec<PatternBucket>,
    pub participants: Vec<ParticipantStatistics>,
    pub highlights: Vec<Highlight>,
    pub top_contacts_by_month: Vec<MonthlyTopContact>,
    pub emoji_analysis_enabled: bool,
    pub emojis: Vec<EmojiStatistics>,
    pub emoji_analyzed_messages: usize,
    pub emoji_unavailable_messages: usize,
}

pub struct Engine {
    dataset: Arc<Dataset>,
    people: HashMap<String, usize>,
    conversations: HashMap<String, usize>,
    records: Vec<(usize, usize)>,
    first_dataset_day: Option<NaiveDate>,
}

#[derive(Default)]
struct Counts {
    sent: usize,
    received: usize,
    days: usize,
    latest: Option<DateTime<FixedOffset>>,
}

impl Counts {
    fn include(&mut self, record: &MessageRecord) {
        if record.is_from_me {
            self.sent += 1
        } else {
            self.received += 1
        }
        if self
            .latest
            .is_none_or(|last| last.date_naive() != record.date.date_naive())
        {
            self.days += 1;
        }
        self.latest = Some(record.date);
    }

    fn person(&self, person: &Person) -> PersonStatistics {
        PersonStatistics {
            person: person.clone(),
            total: self.sent + self.received,
            sent: self.sent,
            received: self.received,
            active_days: self.days,
            latest_message: self.latest,
        }
    }

    fn group(&self, conversation: &Conversation) -> GroupStatistics {
        GroupStatistics {
            conversation: conversation.clone(),
            total: self.sent + self.received,
            sent: self.sent,
            received: self.received,
            active_days: self.days,
            latest_message: self.latest,
        }
    }
}

impl Scope {
    fn includes(&self, chat: &Conversation) -> bool {
        match self {
            Self::All => true,
            Self::Group(id) => chat.is_group && chat.id == *id,
            Self::Person(id) => {
                !chat.is_group && matches!(&chat.participant_ids[..], [person] if person == id)
            }
        }
    }
}

impl Engine {
    pub fn new(
        dataset: Arc<Dataset>,
        excluded_people: &HashSet<String>,
        excluded_conversations: &HashSet<String>,
    ) -> Self {
        let mut people = HashMap::new();
        for (i, person) in dataset.people.iter().enumerate() {
            people.entry(person.id.clone()).or_insert(i);
        }
        let mut conversations = HashMap::new();
        for (i, chat) in dataset.conversations.iter().enumerate() {
            conversations.entry(chat.id.clone()).or_insert(i);
        }

        let included: HashMap<_, _> = conversations
            .iter()
            .filter_map(|(id, &index)| {
                let chat = &dataset.conversations[index];
                let excluded = excluded_conversations.contains(id)
                    || (!chat.is_group
                        && chat
                            .participant_ids
                            .iter()
                            .any(|p| excluded_people.contains(p)));
                (!excluded).then_some((id.as_str(), index))
            })
            .collect();
        let mut first_dataset_day: Option<NaiveDate> = None;
        let mut seen = HashSet::with_capacity(dataset.messages.len());
        let mut records = Vec::with_capacity(dataset.messages.len());
        for (index, record) in dataset.messages.iter().enumerate() {
            if !seen.insert(record.id.as_str()) {
                continue;
            }
            if record.kind == MessageKind::Message {
                let day = record.date.date_naive();
                first_dataset_day = Some(first_dataset_day.map_or(day, |first| first.min(day)));
            }
            if let Some(&chat) = included.get(record.conversation_id.as_str()) {
                records.push((index, chat));
            }
        }
        records.sort_unstable_by(|&(a, _), &(b, _)| {
            let a = &dataset.messages[a];
            let b = &dataset.messages[b];
            a.date.cmp(&b.date).then_with(|| a.id.cmp(&b.id))
        });
        Self {
            dataset,
            people,
            conversations,
            records,
            first_dataset_day,
        }
    }

    fn direct_person(&self, chat: &Conversation) -> Option<&Person> {
        match &chat.participant_ids[..] {
            [id] if !chat.is_group => self
                .people
                .get(id.as_str())
                .map(|&i| &self.dataset.people[i]),
            _ => None,
        }
    }

    fn records(&self) -> impl Iterator<Item = (&MessageRecord, &Conversation)> {
        self.records.iter().map(|&(row, chat)| {
            (
                &self.dataset.messages[row],
                &self.dataset.conversations[chat],
            )
        })
    }

    fn selected(
        &self,
        range: DateRange,
    ) -> impl Iterator<Item = (&MessageRecord, &Conversation)> + '_ {
        self.records().filter(move |(record, _)| {
            record.kind == MessageKind::Message && range.contains(record.date.date_naive())
        })
    }

    pub fn searchable_messages(&self, scope: &Scope, range: &DateRange) -> Vec<&MessageRecord> {
        self.selected(*range)
            .filter(|(_, chat)| scope.includes(chat))
            .map(|(record, _)| record)
            .collect()
    }

    pub fn people(&self, range: &DateRange) -> Vec<PersonStatistics> {
        let mut counts = HashMap::<&str, Counts>::new();
        for (record, chat) in self.selected(*range) {
            if let Some(person) = self.direct_person(chat) {
                counts.entry(&person.id).or_default().include(record);
            }
        }
        let mut rows: Vec<_> = counts
            .into_iter()
            .map(|(id, counts)| counts.person(&self.dataset.people[self.people[id]]))
            .collect();
        sort_people(&mut rows);
        rows
    }

    pub fn groups(&self, range: &DateRange) -> Vec<GroupStatistics> {
        let mut counts = HashMap::<&str, Counts>::new();
        for (record, chat) in self.selected(*range) {
            if chat.is_group {
                counts.entry(&chat.id).or_default().include(record);
            }
        }
        let mut rows: Vec<_> = counts
            .into_iter()
            .map(|(id, counts)| counts.group(&self.dataset.conversations[self.conversations[id]]))
            .collect();
        rows.sort_by(|left, right| {
            right
                .total
                .cmp(&left.total)
                .then_with(|| compare_names(&left.conversation.name, &right.conversation.name))
                .then_with(|| left.conversation.id.cmp(&right.conversation.id))
        });
        rows
    }

    pub fn report(&self, scope: &Scope, range: &DateRange) -> Report {
        let mut report = Report {
            period_days: (range.end - range.start).num_days().max(0) as usize,
            emoji_analysis_enabled: self.dataset.emoji_analysis_enabled,
            ..Report::default()
        };
        let mut calendar = CalendarCounts::default();
        let mut emojis = EmojiCounts::default();
        let mut month_contacts = HashMap::<NaiveDate, HashMap<&str, Counts>>::new();
        let mut people = HashMap::<&str, usize>::new();
        let mut groups = HashMap::<&str, usize>::new();
        let mut participants = HashMap::<&str, usize>::new();
        let mut previous_count = 0;
        let mut all_direct = 0;
        for (record, chat) in self.records() {
            let day = record.date.date_naive();
            let included = range.contains(day);
            if included && !chat.is_group && record.kind == MessageKind::Message {
                all_direct += 1
            }
            if !scope.includes(chat) {
                continue;
            }
            if record.kind == MessageKind::Message {
                report.first_available.get_or_insert(record.date);
                report.latest_available = Some(record.date);
                if range
                    .previous
                    .is_some_and(|(start, end)| start <= day && day < end)
                {
                    previous_count += 1
                }
            }
            if !included {
                continue;
            }
            match record.kind {
                MessageKind::Reaction => {
                    report.reactions += 1;
                    continue;
                }
                MessageKind::Edit => {
                    report.edits += 1;
                    continue;
                }
                MessageKind::System => {
                    report.system_events += 1;
                    continue;
                }
                MessageKind::Message => {}
            }
            let (sent, received) = if record.is_from_me { (1, 0) } else { (0, 1) };
            report.total += 1;
            report.sent += sent;
            report.received += received;
            if chat.is_group {
                report.group_count += 1
            } else {
                report.direct_count += 1
            }
            calendar.include(record.date, sent, received);
            if report.emoji_analysis_enabled
                && let Some(counts) = &record.emoji_counts
            {
                report.emoji_analyzed_messages += 1;
                emojis.include(counts, sent, received);
            }
            match scope {
                Scope::Group(_) => {
                    let sender = if record.is_from_me {
                        ME
                    } else {
                        record.sender_id.as_deref().unwrap_or(UNKNOWN)
                    };
                    *participants.entry(sender).or_default() += 1;
                }
                Scope::All if chat.is_group => *groups.entry(&chat.id).or_default() += 1,
                Scope::All => {
                    if let Some(person) = self.direct_person(chat) {
                        *people.entry(&person.id).or_default() += 1;
                        month_contacts
                            .entry(day.with_day(1).unwrap())
                            .or_default()
                            .entry(&person.id)
                            .or_default()
                            .include(record);
                    }
                }
                Scope::Person(_) => {}
            }
        }
        report.direct_share = match scope {
            Scope::Person(_) if all_direct > 0 => Some(report.total as f64 / all_direct as f64),
            Scope::All if report.total > 0 => {
                Some(report.direct_count as f64 / report.total as f64)
            }
            _ => None,
        };
        self.compare(&mut report, *range, previous_count);
        emojis.finish(&mut report);
        calendar.finish(&mut report, range);
        if *scope == Scope::All {
            self.monthly_leaders(&mut report, month_contacts);
        }
        if let Scope::Group(id) = scope
            && let Some(&index) = self.conversations.get(id.as_str())
        {
            self.participant_ranking(&mut report, index, participants);
        }
        self.highlights(&mut report, people, groups);
        report
    }

    fn monthly_leaders(
        &self,
        report: &mut Report,
        mut counts_by_month: HashMap<NaiveDate, HashMap<&str, Counts>>,
    ) {
        for month in &report.monthly_activity {
            let counts = counts_by_month.remove(&month.date).unwrap_or_default();
            let maximum = counts.values().map(|c| c.sent + c.received).max();
            let mut leaders: Vec<_> = counts
                .into_iter()
                .filter(|(_, c)| Some(c.sent + c.received) == maximum)
                .map(|(id, c)| c.person(&self.dataset.people[self.people[id]]))
                .collect();
            sort_people(&mut leaders);
            report.top_contacts_by_month.push(MonthlyTopContact {
                date: month.date,
                leaders,
            });
        }
    }

    fn participant_ranking<'a>(
        &'a self,
        report: &mut Report,
        index: usize,
        mut participants: HashMap<&'a str, usize>,
    ) {
        for id in &self.dataset.conversations[index].participant_ids {
            participants.entry(id).or_default();
        }
        participants.entry(ME).or_default();
        report.participants = participants
            .into_iter()
            .map(|(id, count)| {
                let name = if id == ME {
                    "You"
                } else {
                    self.people
                        .get(id)
                        .map_or("Unknown participant", |&i| self.dataset.people[i].name())
                };
                ParticipantStatistics {
                    id: id.into(),
                    name: name.into(),
                    count,
                    is_me: id == ME,
                }
            })
            .collect();
        report.participants.sort_by(|a, b| {
            b.count
                .cmp(&a.count)
                .then_with(|| a.name.cmp(&b.name))
                .then_with(|| a.id.cmp(&b.id))
        });
    }

    fn highlights(
        &self,
        report: &mut Report,
        people: HashMap<&str, usize>,
        groups: HashMap<&str, usize>,
    ) {
        if let Some(month) = report.most_active_month {
            report.highlights.push(Highlight {
                kind: HighlightKind::BusiestMonth,
                date: Some(month.date),
                name: None,
                count: month.count,
                is_tie: report
                    .monthly_activity
                    .iter()
                    .filter(|m| m.count == month.count)
                    .count()
                    > 1,
                target_id: None,
            });
            for (kind, counts) in [
                (HighlightKind::TopPerson, people),
                (HighlightKind::TopGroup, groups),
            ] {
                if let Some((id, count)) = unique_leader(counts) {
                    let name = if kind == HighlightKind::TopPerson {
                        self.dataset.people[self.people[id]].name()
                    } else {
                        &self.dataset.conversations[self.conversations[id]].name
                    };
                    report.highlights.push(Highlight {
                        kind,
                        date: None,
                        name: Some(name.into()),
                        count,
                        is_tie: false,
                        target_id: Some(id.into()),
                    });
                }
            }
            report.highlights.push(Highlight {
                kind: HighlightKind::ActiveDays,
                date: None,
                name: None,
                count: report.active_days,
                is_tie: false,
                target_id: None,
            });
        }
    }

    fn compare(&self, report: &mut Report, range: DateRange, previous_count: usize) {
        let Some((start, end)) = range.previous else {
            report.comparison_note = Some("All available local history.".into());
            return;
        };
        if range
            .end
            .pred_opt()
            .is_some_and(|last| last > self.dataset.imported_at.date_naive())
        {
            report.comparison_note = Some("This period extends beyond the import date.".into());
        } else if self.first_dataset_day.is_none_or(|first| first > start) {
            report.comparison_note =
                Some("Not enough earlier local history for a comparison.".into());
        } else {
            report.previous_range = Some(DateRange {
                start,
                end,
                previous: None,
            });
            report.previous_total = Some(previous_count);
            if previous_count == 0 {
                report.comparison_note = Some("No messages in the previous period.".into());
            } else {
                report.percent_change = Some(
                    (report.total as f64 - previous_count as f64) / previous_count as f64 * 100.,
                );
            }
        }
    }
}

const ME: &str = "__recount_me__";
const UNKNOWN: &str = "__recount_unknown__";

fn sort_people(rows: &mut [PersonStatistics]) {
    rows.sort_by(|left, right| {
        right
            .total
            .cmp(&left.total)
            .then_with(|| compare_names(left.person.name(), right.person.name()))
            .then_with(|| left.person.id.cmp(&right.person.id))
    });
}

fn busiest(buckets: &[DateBucket]) -> Option<DateBucket> {
    buckets
        .iter()
        .filter(|b| b.count > 0)
        .max_by_key(|b| (b.count, Reverse(b.date)))
        .copied()
}

fn roll_up(days: &[DateBucket], beginning: impl Fn(NaiveDate) -> NaiveDate) -> Vec<DateBucket> {
    let mut result: Vec<DateBucket> = Vec::new();
    for day in days {
        let date = beginning(day.date);
        if let Some(last) = result.last_mut().filter(|b| b.date == date) {
            last.count += day.count;
            last.sent += day.sent;
            last.received += day.received;
        } else {
            result.push(DateBucket { date, ..*day });
        }
    }
    result
}

fn unique_leader(counts: HashMap<&str, usize>) -> Option<(&str, usize)> {
    let max = counts.values().max().copied()?;
    let mut winners = counts.into_iter().filter(|(_, n)| *n == max);
    let first = winners.next()?;
    winners.next().is_none().then_some(first)
}

#[derive(Default)]
struct CalendarCounts {
    days: HashMap<NaiveDate, (usize, usize)>,
    hours: [usize; 24],
    weekdays: [usize; 7],
}

impl CalendarCounts {
    fn include(&mut self, date: DateTime<FixedOffset>, sent: usize, received: usize) {
        let totals = self.days.entry(date.date_naive()).or_default();
        totals.0 += sent;
        totals.1 += received;
        self.hours[date.hour() as usize] += 1;
        self.weekdays[date.weekday().num_days_from_monday() as usize] += 1;
    }

    fn finish(self, report: &mut Report, range: &DateRange) {
        report.hourly_activity = self
            .hours
            .into_iter()
            .enumerate()
            .map(|(index, count)| PatternBucket {
                index,
                label: format!("{index:02}:00"),
                count,
            })
            .collect();
        report.weekday_activity = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
            .into_iter()
            .zip(self.weekdays)
            .enumerate()
            .map(|(i, (label, count))| PatternBucket {
                index: (i + 1) % 7 + 1,
                label: label.into(),
                count,
            })
            .collect();
        report.active_days = self.days.len();
        report.both_sent_days = self
            .days
            .values()
            .filter(|(sent, received)| *sent > 0 && *received > 0)
            .count();
        for date in range.start.iter_days().take_while(|date| *date < range.end) {
            let (sent, received) = self.days.get(&date).copied().unwrap_or_default();
            report.daily_activity.push(DateBucket {
                date,
                count: sent + received,
                sent,
                received,
            });
        }
        report.monthly_activity = roll_up(&report.daily_activity, |date| date.with_day(1).unwrap());
        report.activity_granularity = match report.period_days {
            0..=90 => ActivityGranularity::Day,
            91..=730 => ActivityGranularity::Week,
            _ => ActivityGranularity::Month,
        };
        report.activity = match report.activity_granularity {
            ActivityGranularity::Day => report.daily_activity.clone(),
            ActivityGranularity::Week => roll_up(&report.daily_activity, |day| {
                day - Duration::days(i64::from(day.weekday().num_days_from_monday()))
            }),
            ActivityGranularity::Month => report.monthly_activity.clone(),
        };
        report.busiest_day = busiest(&report.daily_activity);
        report.most_active_month = busiest(&report.monthly_activity);
    }
}

#[derive(Default)]
struct EmojiCounts<'a> {
    counts: HashMap<&'a str, (usize, usize)>,
}

impl<'a> EmojiCounts<'a> {
    fn include(&mut self, counts: &'a HashMap<String, usize>, sent: usize, received: usize) {
        for (emoji, &count) in counts {
            if count > 0 && !emoji.is_empty() {
                let totals = self.counts.entry(emoji).or_default();
                totals.0 += sent * count;
                totals.1 += received * count;
            }
        }
    }

    fn finish(self, report: &mut Report) {
        report.emoji_unavailable_messages = report.total - report.emoji_analyzed_messages;
        report.emojis = self
            .counts
            .into_iter()
            .map(|(emoji, (sent, received))| EmojiStatistics {
                emoji: emoji.into(),
                sent,
                received,
            })
            .collect();
        report.emojis.sort_by(|a, b| {
            b.total()
                .cmp(&a.total())
                .then_with(|| a.emoji.cmp(&b.emoji))
        });
    }
}
