use std::{collections::HashSet, path::Path, process::Command, sync::Arc};

use chrono::NaiveDate;
use recount::model::calendar;
use recount::{
    demo,
    stats::{DateBucket, DatePreset, Engine, Report, Scope},
};

fn columns(report: &Report) -> Vec<String> {
    let r = report;
    let counts = [
        r.total,
        r.sent,
        r.received,
        r.active_days,
        r.period_days,
        r.both_sent_days,
        r.reactions,
        r.system_events,
        r.edits,
        r.direct_count,
        r.group_count,
    ];
    let totals = counts
        .map(|c| c.to_string())
        .into_iter()
        .chain([
            r.previous_total
                .map(|c| c.to_string())
                .unwrap_or_else(|| "-1".into()),
            r.emoji_analyzed_messages.to_string(),
            r.emoji_unavailable_messages.to_string(),
        ])
        .collect::<Vec<_>>()
        .join(",");
    fn buckets(values: &[DateBucket]) -> String {
        values
            .iter()
            .map(|b| format!("{}/{}/{}/{}", b.date, b.count, b.sent, b.received))
            .collect::<Vec<_>>()
            .join(",")
    }
    vec![
        totals,
        buckets(&r.activity),
        buckets(&r.daily_activity),
        buckets(&r.monthly_activity),
        r.hourly_activity
            .iter()
            .map(|b| b.count.to_string())
            .collect::<Vec<_>>()
            .join(","),
        r.weekday_activity
            .iter()
            .map(|b| b.count.to_string())
            .collect::<Vec<_>>()
            .join(","),
        r.emojis
            .iter()
            .map(|e| format!("{}/{}/{}", e.emoji, e.sent, e.received))
            .collect::<Vec<_>>()
            .join(","),
        r.top_contacts_by_month
            .iter()
            .map(|m| {
                let leaders = m
                    .leaders
                    .iter()
                    .map(|p| {
                        format!(
                            "{}/{}/{}/{}",
                            p.person.id, p.sent, p.received, p.active_days
                        )
                    })
                    .collect::<Vec<_>>()
                    .join("=");
                format!("{}:{leaders}", m.date)
            })
            .collect::<Vec<_>>()
            .join(","),
        r.participants
            .iter()
            .map(|p| format!("{}/{}/{}/{}", p.id, p.name, p.count, p.is_me))
            .collect::<Vec<_>>()
            .join(","),
        r.direct_share
            .map(|v| format!("{v:.8}"))
            .unwrap_or_default(),
        r.percent_change
            .map(|v| format!("{v:.8}"))
            .unwrap_or_default(),
        r.comparison_note.clone().unwrap_or_default(),
        r.previous_range
            .map(|v| v.start.to_string())
            .unwrap_or_default(),
        r.previous_range
            .map(|v| v.end.to_string())
            .unwrap_or_default(),
        r.first_available
            .map(|v| v.timestamp().to_string())
            .unwrap_or_default(),
        r.latest_available
            .map(|v| v.timestamp().to_string())
            .unwrap_or_default(),
        buckets(r.busiest_day.as_slice()),
        buckets(r.most_active_month.as_slice()),
        format!("{:?}", r.activity_granularity).to_lowercase(),
        r.emoji_analysis_enabled.to_string(),
        r.highlights
            .iter()
            .map(|h| {
                format!(
                    "{}/{}/{}/{}/{}/{}",
                    format!("{:?}", h.kind).to_lowercase(),
                    h.date.map(|v| v.to_string()).unwrap_or_default(),
                    h.name.as_deref().unwrap_or_default(),
                    h.count,
                    h.is_tie,
                    h.target_id.as_deref().unwrap_or_default()
                )
            })
            .collect::<Vec<_>>()
            .join(","),
    ]
}

#[test]
#[ignore = "requires the original Swift sources and a macOS Swift toolchain"]
fn compare_every_demo_scope_and_preset_with_swift() {
    let crate_dir = Path::new(env!("CARGO_MANIFEST_DIR"));
    let original = crate_dir.join("../Sources/RecountCore");
    let temp = tempfile::tempdir().unwrap();
    let executable = temp.path().join("reference");
    let build = Command::new("swiftc")
        .args(["-O", "-module-cache-path"])
        .arg(temp.path().join("modules"))
        .args(
            ["Models.swift", "Statistics.swift", "DemoData.swift"].map(|file| original.join(file)),
        )
        .arg(crate_dir.join("tests/reference/main.swift"))
        .arg("-o")
        .arg(&executable)
        .output()
        .expect("run swiftc");
    assert!(
        build.status.success(),
        "{}",
        String::from_utf8_lossy(&build.stderr)
    );
    let output = Command::new(executable)
        .output()
        .expect("run Swift reference");
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    let reference = String::from_utf8(output.stdout).unwrap();
    let mut lines = reference.lines();

    let now = calendar()
        .at_local_time(
            NaiveDate::from_ymd_opt(2025, 4, 3)
                .unwrap()
                .and_hms_opt(12, 0, 0)
                .unwrap(),
        )
        .unwrap();
    let data = Arc::new(demo::make(now));
    let scopes: Vec<_> = std::iter::once(Scope::All)
        .chain(data.people.iter().map(|p| Scope::Person(p.id.clone())))
        .chain(
            data.conversations
                .iter()
                .filter(|c| c.is_group)
                .map(|c| Scope::Group(c.id.clone())),
        )
        .collect();
    let custom = (
        NaiveDate::from_ymd_opt(2025, 3, 8).unwrap(),
        NaiveDate::from_ymd_opt(2025, 3, 10).unwrap(),
    );
    for excluded in [false, true] {
        let people = if excluded {
            HashSet::from(["demo-person-1".into()])
        } else {
            HashSet::new()
        };
        let groups = if excluded {
            HashSet::from(["demo-group-0".into()])
        } else {
            HashSet::new()
        };
        let engine = Engine::new(data.clone(), &people, &groups);
        for preset in DatePreset::ALL {
            let range = preset.resolve(now.date_naive(), &data, custom);
            for (index, scope) in scopes.iter().enumerate() {
                let case = format!("{excluded} {} {index}", preset.label());
                let mut expected = lines.next().expect("Swift emitted a report").split('\t');
                assert_eq!(expected.next(), Some(case.as_str()));
                for (field, value) in columns(&engine.report(scope, &range)).iter().enumerate() {
                    assert_eq!(
                        expected.next(),
                        Some(value.as_str()),
                        "{case}, column {field}"
                    );
                }
                assert!(expected.next().is_none());
            }
        }
    }
    assert!(lines.next().is_none());
}
