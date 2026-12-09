use super::*;
use crate::stats::{EmojiStatistics, HighlightKind};
use crate::widgets::avatar;

#[derive(Clone, Copy, PartialEq, Eq)]
pub(super) enum Direction {
    All,
    Sent,
    Received,
}

impl Direction {
    fn count(self, emoji: &EmojiStatistics) -> usize {
        match self {
            Self::All => emoji.total(),
            Self::Sent => emoji.sent,
            Self::Received => emoji.received,
        }
    }

    fn ranked(self, emojis: &[EmojiStatistics]) -> Vec<&EmojiStatistics> {
        let mut ranked: Vec<_> = emojis.iter().filter(|e| self.count(e) > 0).collect();
        ranked.sort_unstable_by(|a, b| {
            self.count(b)
                .cmp(&self.count(a))
                .then_with(|| a.emoji.cmp(&b.emoji))
        });
        ranked
    }
}

impl ReportView {
    pub(super) fn highlights(&self, compact: bool, cx: &mut Context<Self>) -> Div {
        let mut grid = div().grid().grid_cols(if compact { 1 } else { 2 }).gap_2();
        for (i, h) in self.report.highlights.iter().enumerate() {
            let (label, value, suffix) = match h.kind {
                HighlightKind::BusiestMonth => (
                    "Busiest month",
                    h.date.map(|d| format::date(d, "yMMMM")),
                    "messages",
                ),
                HighlightKind::TopPerson => ("Top contact", h.name.clone(), "direct messages"),
                HighlightKind::TopGroup => ("Most active group", h.name.clone(), "group messages"),
                HighlightKind::ActiveDays => {
                    ("Active days", Some(format!("{} days", number(h.count))), "")
                }
            };
            let value = value.unwrap_or_else(|| "—".to_owned());
            let description = if suffix.is_empty() {
                format!("{label}, {value}")
            } else {
                let tie = if h.is_tie { ", tied" } else { "" };
                format!("{label}, {value}, {} {suffix}{tie}", number(h.count))
            };
            let mut tile = div()
                .id(("highlight", i))
                .role(Role::Group)
                .aria_label(description)
                .min_w_0()
                .flex()
                .flex_col()
                .gap_1()
                .py_2()
                .pl_3()
                .pr_2()
                .border_l_2()
                .border_color(rgb(if i == 0 { ORANGE } else { MINT }))
                .child(caption(if h.is_tie {
                    format!("{label} · tied")
                } else {
                    label.into()
                }))
                .child(
                    div()
                        .text_size(px(16.))
                        .font_weight(FontWeight::MEDIUM)
                        .child(value),
                );
            if !suffix.is_empty() {
                tile = tile.child(caption(format!("{} {suffix}", number(h.count))));
            }
            if let Some(event) = h.target_id.as_ref().and_then(|id| match h.kind {
                HighlightKind::TopPerson => Some(ReportEvent::Person(id.clone())),
                HighlightKind::TopGroup => Some(ReportEvent::Group(id.clone())),
                _ => None,
            }) {
                tile = tile
                    .role(Role::Button)
                    .tab_stop(true)
                    .focusable()
                    .cursor_pointer()
                    .hover(|s| s.bg(rgb(PALE)))
                    .on_click(cx.listener(move |_, _, _, cx| cx.emit(event.clone())));
            }
            grid = grid.child(tile);
        }
        card("Highlights").child(grid)
    }

    pub(super) fn top_people(&self, cx: &mut Context<Self>) -> Div {
        let mut panel = card_base().child(
            div()
                .flex()
                .items_center()
                .justify_between()
                .child(heading("Top people"))
                .child(
                    button("all-direct", "View all people")
                        .child("View all")
                        .on_click(cx.listener(|_, _, _, cx| cx.emit(ReportEvent::People))),
                ),
        );
        if self.people.is_empty() {
            return panel.child(caption("No direct messages in this period."));
        }
        let maximum = self
            .people
            .iter()
            .map(|p| p.total)
            .max()
            .unwrap_or_default();
        for (i, p) in self.people.iter().take(5).enumerate() {
            let id = p.person.id.clone();
            let row = button(("top-person", i), p.person.name().to_string())
                .flex()
                .items_center()
                .gap_3()
                .px_1()
                .py_1()
                .text_color(rgb(INK))
                .child(avatar(
                    p.person.name(),
                    false,
                    self.photos.get(&p.person.id),
                    32.,
                ))
                .child(
                    div()
                        .flex_1()
                        .min_w_0()
                        .flex()
                        .flex_col()
                        .gap_1()
                        .child(div().text_sm().truncate().child(p.person.name().to_owned()))
                        .child(div().flex().child(bar(p.total, maximum, GREEN))),
                )
                .child(div().text_sm().child(number(p.total)))
                .on_click(cx.listener(move |_, _, _, cx| cx.emit(ReportEvent::Person(id.clone()))));
            panel = panel.child(with_tip(
                row,
                format!(
                    "{} · {} direct messages\n{} sent · {} received",
                    p.person.name(),
                    number(p.total),
                    number(p.sent),
                    number(p.received)
                ),
            ));
        }
        panel
    }

    pub(super) fn monthly(&self, cx: &mut Context<Self>) -> Div {
        let months = &self.report.top_contacts_by_month;
        let (Some(first), Some(last)) = (months.first(), months.last()) else {
            return card("Top contact by month").child(caption("No months in this period."));
        };
        let years = first.date.year()..=last.date.year();
        let year = self
            .month_year
            .filter(|y| years.contains(y))
            .unwrap_or(last.date.year());
        let header = div()
            .flex()
            .items_center()
            .justify_between()
            .gap_2()
            .child(heading("Top contact by month"))
            .child(self.year_menu(
                "leaders-year",
                year,
                years,
                |this, year, _, cx| {
                    this.month_year = Some(year);
                    cx.notify();
                },
                cx,
            ));
        let mut panel = card_base().child(header);
        let mut rows = div().flex().flex_col();
        for m in months.iter().rev().filter(|m| m.date.year() == year) {
            let title = format::date(m.date, "MMMM");
            let mut leaders = div().min_w_0().flex_1().flex().flex_col().gap_1();
            for (i, p) in m.leaders.iter().enumerate() {
                let id = p.person.id.clone();
                let row = button(
                    format!("leader-{}-{i}", m.date),
                    p.person.name().to_string(),
                )
                .flex()
                .items_center()
                .gap_2()
                .px_1()
                .text_color(rgb(INK))
                .child(avatar(
                    p.person.name(),
                    false,
                    self.photos.get(&p.person.id),
                    24.,
                ))
                .child(
                    div()
                        .min_w_0()
                        .flex_1()
                        .truncate()
                        .child(p.person.name().to_owned()),
                )
                .child(number(p.total))
                .on_click(cx.listener(move |_, _, _, cx| cx.emit(ReportEvent::Person(id.clone()))));
                leaders = leaders.child(with_tip(
                    row,
                    format!(
                        "{} · {} direct messages\n{} sent · {} received",
                        p.person.name(),
                        number(p.total),
                        number(p.sent),
                        number(p.received)
                    ),
                ));
            }
            if m.leaders.is_empty() {
                leaders = leaders.child(caption("No direct messages"));
            }
            if m.leaders.len() > 1 {
                leaders = leaders.child(caption("Tied for most messages"));
            }
            rows = rows.child(
                div()
                    .flex()
                    .items_start()
                    .gap_2()
                    .py_2()
                    .border_b_1()
                    .border_color(rgb(PALE))
                    .child(caption(title).w(px(70.)).pt_1())
                    .child(leaders),
            );
        }
        panel = panel.child(rows);
        panel
    }

    pub(super) fn emoji(&self, cx: &mut Context<Self>) -> Div {
        let r = &self.report;
        let mut panel = card("Most-used emojis");
        if !r.emoji_analysis_enabled {
            return panel
                .child(caption(
                    "Enable emoji analysis during import to count emoji in available text.",
                ))
                .child(
                    button("emoji-import", "Set up emoji analysis")
                        .self_start()
                        .child("Set up emoji analysis")
                        .on_click(cx.listener(|_, _, _, cx| cx.emit(ReportEvent::Import))),
                );
        }
        let mut tabs = div()
            .self_start()
            .flex()
            .items_center()
            .bg(rgb(PALE))
            .rounded_lg()
            .p(px(3.));
        for (label, dir) in [
            ("All", Direction::All),
            ("Sent", Direction::Sent),
            ("Received", Direction::Received),
        ] {
            tabs = tabs.child(segment(
                label,
                dir == self.direction,
                cx.listener(move |this, _, _, cx| {
                    this.direction = dir;
                    cx.notify();
                }),
            ));
        }
        panel = panel.child(tabs);
        let ranked = self.direction.ranked(&r.emojis);
        let limit = if self.scope == Scope::All { 5 } else { 8 };
        if let Some(top) = ranked.first() {
            let max = self.direction.count(top);
            let total: usize = ranked.iter().map(|e| self.direction.count(e)).sum();
            for (i, e) in ranked.iter().take(limit).enumerate() {
                panel = panel.child(with_tip(
                    div()
                        .id(("emoji-row", i))
                        .role(Role::Group)
                        .flex()
                        .gap_3()
                        .items_center()
                        .child(div().w(px(36.)).text_size(px(23.)).child(e.emoji.clone()))
                        .child(bar(
                            self.direction.count(e),
                            max,
                            if self.direction == Direction::Received {
                                0x64967c
                            } else {
                                GREEN
                            },
                        ))
                        .child(div().text_sm().child(number(self.direction.count(e)))),
                    format!(
                        "{} · {} uses\n{} sent · {} received",
                        e.emoji,
                        number(e.total()),
                        number(e.sent),
                        number(e.received)
                    ),
                ));
            }
            panel = panel.child(caption(format!(
                "{} uses · Showing {} of {} emojis",
                number(total),
                ranked.len().min(limit),
                ranked.len()
            )));
        } else {
            panel = panel.child(caption(if r.total == 0 {
                "No messages in this period."
            } else if r.emoji_analyzed_messages == 0 {
                "No readable message text in this period."
            } else {
                match self.direction {
                    Direction::All => "No emojis in analyzed text.",
                    Direction::Sent => "No sent emojis in analyzed text.",
                    Direction::Received => "No received emojis in analyzed text.",
                }
            }));
        }
        let mut coverage = format!(
            "Analyzed text in {} of {} messages.",
            number(r.emoji_analyzed_messages),
            number(r.total)
        );
        if r.emoji_unavailable_messages > 0 {
            coverage.push_str(&format!(
                " Text unavailable in {}.",
                number(r.emoji_unavailable_messages)
            ));
        }
        panel.child(
            caption(coverage)
                .pt_2()
                .border_t_1()
                .border_color(rgb(PALE)),
        )
    }

    pub(super) fn participants(&self) -> Div {
        let r = &self.report;
        let mut panel = card("Messages by participant");
        if r.total == 0 {
            return panel.child(caption("No messages in this period."));
        }
        let max = r.participants.iter().map(|p| p.count).max().unwrap_or(0);
        for (i, p) in r.participants.iter().enumerate() {
            let name = if p.is_me { "You" } else { &p.name };
            let percentage = pct(p.count, r.total);
            let row = div()
                .id(("participant", i))
                .role(Role::Group)
                .flex()
                .items_center()
                .gap_3()
                .child(
                    div()
                        .w(px(134.))
                        .truncate()
                        .text_sm()
                        .child(name.to_owned()),
                )
                .child(bar(p.count, max, if p.is_me { ORANGE } else { GREEN }))
                .child(div().text_sm().child(number(p.count)))
                .child(caption(format!("{percentage}%")).w(px(38.)));
            panel = panel.child(with_tip(
                row,
                format!("{name} · {} messages · {percentage}%", number(p.count)),
            ));
        }
        panel
    }

    pub(super) fn split(&self) -> Div {
        let r = &self.report;
        let mut panel = card("Direct and group messages");
        let tip = format!(
            "{} direct messages · {}%\n{} group messages · {}%",
            number(r.direct_count),
            pct(r.direct_count, r.total),
            number(r.group_count),
            pct(r.group_count, r.total)
        );
        let strip = div()
            .id("conversation-split")
            .role(Role::Image)
            .h(px(14.))
            .w_full()
            .rounded_full()
            .overflow_hidden()
            .bg(rgb(PALE))
            .flex()
            .child(
                div()
                    .h_full()
                    .w(relative(r.direct_count as f32 / r.total.max(1) as f32))
                    .bg(rgb(GREEN)),
            )
            .child(
                div()
                    .h_full()
                    .w(relative(r.group_count as f32 / r.total.max(1) as f32))
                    .bg(rgb(MINT)),
            );
        panel = panel.child(with_tip(strip, tip));
        for (title, count) in [("Direct", r.direct_count), ("Groups", r.group_count)] {
            panel = panel.child(detail_row(
                title,
                format!("{} · {}%", number(count), pct(count, r.total)),
            ));
        }
        panel
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn emoji_rankings_follow_the_selected_direction() {
        let rows = [("❤️", 3, 1), ("🎉", 0, 8), ("😎", 3, 0)].map(|(emoji, sent, received)| {
            EmojiStatistics {
                emoji: emoji.into(),
                sent,
                received,
            }
        });
        let ranked = |direction: Direction| {
            direction
                .ranked(&rows)
                .into_iter()
                .map(|row| row.emoji.as_str())
                .collect::<Vec<_>>()
        };
        assert_eq!(ranked(Direction::All), ["🎉", "❤️", "😎"]);
        assert_eq!(ranked(Direction::Sent), ["❤️", "😎"]);
        assert_eq!(ranked(Direction::Received), ["🎉", "❤️"]);
    }
}
