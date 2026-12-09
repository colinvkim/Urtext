use super::*;
use crate::stats::{ActivityGranularity, DateBucket, PatternBucket};
use chrono::Duration as DateDuration;
use gpui::{AccessibleAction, AnyElement, KeyDownEvent};
use gpui_component::{
    Sizable,
    button::Button,
    menu::{DropdownMenu, PopupMenuItem},
};

const CELL: f32 = 11.;
const STEP: f32 = 14.;
const INTENSITY: [u32; 5] = [0xe9ede7, 0xc8dfcb, 0x90bda1, 0x569578, GREEN];

pub(super) fn latest_day(days: &[DateBucket]) -> Option<NaiveDate> {
    let year = days.last()?.date.year();
    days.iter()
        .rev()
        .take_while(|b| b.date.year() == year)
        .find(|b| b.count > 0)
        .or_else(|| days.last())
        .map(|b| b.date)
}

fn bucket_label(date: NaiveDate, unit: ActivityGranularity) -> String {
    match unit {
        ActivityGranularity::Day => date_label(date),
        ActivityGranularity::Week => format!("Week of {}", date_label(date)),
        ActivityGranularity::Month => format::date(date, "yMMMM"),
    }
}

fn counts(day: DateBucket) -> String {
    format!(
        "{} messages · {} sent · {} received",
        number(day.count),
        number(day.sent),
        number(day.received)
    )
}

impl ReportView {
    pub(super) fn activity_panel(&self, cx: &mut Context<Self>) -> Div {
        let granularity = self.report.activity_granularity;
        let title = match (self.calendar, granularity) {
            (true, _) => "Daily activity",
            (_, ActivityGranularity::Day) => "Daily messages",
            (_, ActivityGranularity::Week) => "Weekly messages",
            (_, ActivityGranularity::Month) => "Monthly messages",
        };
        let controls = div()
            .flex()
            .items_center()
            .rounded_lg()
            .p(px(3.))
            .bg(rgb(PALE))
            .child(segment(
                "Chart",
                !self.calendar,
                cx.listener(|this, _, _, cx| {
                    this.calendar = false;
                    cx.notify();
                }),
            ))
            .child(segment(
                "Calendar",
                self.calendar,
                cx.listener(|this, _, window, cx| {
                    this.calendar = true;
                    window.focus(&this.calendar_focus, cx);
                    cx.notify();
                }),
            ));
        let panel = card_base().child(
            div()
                .flex()
                .justify_between()
                .items_center()
                .gap_2()
                .child(heading(title))
                .child(controls),
        );
        if self.report.total == 0 {
            return panel.child(
                div()
                    .h(px(160.))
                    .flex()
                    .items_center()
                    .justify_center()
                    .child(caption("No messages in this period.")),
            );
        }
        if self.calendar {
            panel.child(self.calendar_grid(cx))
        } else {
            panel.child(self.chart())
        }
    }

    fn chart(&self) -> Div {
        let buckets = &self.report.activity;
        let peak = buckets.iter().map(|b| b.count).max().unwrap_or(0).max(1);
        let unit = self.report.activity_granularity;
        let height = 145.;
        let mut bars = div()
            .absolute()
            .inset_0()
            .flex()
            .items_end()
            .gap(px(if buckets.len() > 72 { 1. } else { 3. }));
        for (i, b) in buckets.iter().enumerate() {
            let bar = div()
                .id(("activity-bar", i))
                .role(Role::Image)
                .flex_1()
                .h_full()
                .flex()
                .flex_col()
                .justify_end()
                .items_center()
                .hover(|s| s.bg(rgb(PALE)))
                .child(
                    div()
                        .w_full()
                        .max_w(px(50.))
                        .h(px(height * b.received as f32 / peak as f32))
                        .bg(rgb(MINT))
                        .rounded_t_sm(),
                )
                .child(
                    div()
                        .w_full()
                        .max_w(px(50.))
                        .h(px(height * b.sent as f32 / peak as f32))
                        .bg(rgb(GREEN)),
                );
            bars = bars.child(with_tip(
                bar,
                format!("{}\n{}", bucket_label(b.date, unit), counts(*b)),
            ));
        }
        let mut guides = div().h_full().flex().flex_col().justify_between();
        let mut ticks = div()
            .w(px(45.))
            .h(px(height))
            .flex_shrink_0()
            .flex()
            .flex_col()
            .justify_between();
        for n in (0..=2).rev() {
            guides = guides.child(div().w_full().h(px(1.)).bg(rgb(LINE)));
            ticks = ticks.child(caption(number((peak * n).div_ceil(2))).text_size(px(10.)));
        }
        let mut labels = div().flex().justify_between().ml(px(45.)).mt_1();
        let label_count = buckets.len().min(5);
        for i in 0..label_count {
            let b = buckets[i * (buckets.len() - 1) / label_count.saturating_sub(1).max(1)];
            labels = labels.child(
                caption(format::date(
                    b.date,
                    match unit {
                        ActivityGranularity::Month => "yMMM",
                        _ => "MMMd",
                    },
                ))
                .text_size(px(11.)),
            );
        }
        div()
            .flex()
            .flex_col()
            .gap_1()
            .child(
                div().flex().child(ticks).child(
                    div()
                        .relative()
                        .flex_1()
                        .h(px(height))
                        .child(guides)
                        .child(bars),
                ),
            )
            .child(labels)
            .child(
                div()
                    .flex()
                    .gap_4()
                    .mt_3()
                    .child(legend("Sent", GREEN))
                    .child(legend("Received", MINT)),
            )
    }

    fn select_day(&mut self, day: NaiveDate, window: &mut Window, cx: &mut Context<Self>) {
        self.selected_day = Some(day);
        window.focus(&self.calendar_focus, cx);
        cx.notify();
    }

    fn move_day(&mut self, delta: i64, window: &mut Window, cx: &mut Context<Self>) {
        let days = &self.report.daily_activity;
        if let (Some(current), Some(first), Some(last)) =
            (self.selected_day, days.first(), days.last())
        {
            let target = current
                .checked_add_signed(DateDuration::days(delta))
                .unwrap_or(current);
            self.select_day(target.clamp(first.date, last.date), window, cx);
        }
    }

    fn select_calendar_year(&mut self, year: i32, window: &mut Window, cx: &mut Context<Self>) {
        let days = &self.report.daily_activity;
        let start = days.partition_point(|b| b.date.year() < year);
        let end = days.partition_point(|b| b.date.year() <= year);
        if let Some(date) = latest_day(&days[start..end]) {
            self.select_day(date, window, cx);
        }
    }

    pub(super) fn year_menu(
        &self,
        id: &'static str,
        year: i32,
        years: std::ops::RangeInclusive<i32>,
        select: fn(&mut Self, i32, &mut Window, &mut Context<Self>),
        cx: &Context<Self>,
    ) -> AnyElement {
        if years.start() == years.end() {
            return caption(year.to_string()).into_any_element();
        }
        let entity = cx.weak_entity();
        Button::new(id)
            .small()
            .label(year.to_string())
            .dropdown_caret(true)
            .dropdown_menu(move |mut menu, _, _| {
                for y in years.clone().rev() {
                    let entity = entity.clone();
                    menu = menu.item(
                        PopupMenuItem::new(y.to_string())
                            .checked(year == y)
                            .on_click(move |_, window, cx| {
                                let _ = entity.update(cx, |this, cx| select(this, y, window, cx));
                            }),
                    );
                }
                menu
            })
            .into_any_element()
    }

    fn calendar_grid(&self, cx: &mut Context<Self>) -> Div {
        let all = &self.report.daily_activity;
        let (Some(first), Some(last), Some(selected)) =
            (all.first(), all.last(), self.selected_day)
        else {
            return div().child(caption("No days in this period."));
        };
        let year = selected.year();
        let start = all.partition_point(|b| b.date.year() < year);
        let end = all.partition_point(|b| b.date.year() <= year);
        let days = &all[start..end];
        let offset = days[0].date.weekday().num_days_from_monday() as usize;
        let peak = all.iter().map(|d| d.count).max().unwrap_or_default();
        let columns = (days.len() + offset).div_ceil(7);
        let mut months = vec![None; columns];
        let mut last_label_column = None;
        for (i, day) in days.iter().enumerate().rev() {
            if i == 0 || days[i - 1].date.month() != day.date.month() {
                let column = (offset + i) / 7;
                if last_label_column.is_none_or(|right| right >= column + 3) {
                    months[column] = Some(day.date);
                    last_label_column = Some(column);
                }
            }
        }
        let mut grid = div()
            .id("calendar-scroll")
            .overflow_x_scroll()
            .flex_1()
            .min_w_0()
            .flex()
            .gap(px(STEP - CELL))
            .pr_2();
        for (column, month) in months.into_iter().enumerate() {
            let marker = div()
                .relative()
                .h(px(20. - (STEP - CELL)))
                .children(month.map(|date| {
                    caption(format::date(date, "MMM"))
                        .absolute()
                        .left_0()
                        .whitespace_nowrap()
                        .text_size(px(10.))
                }));
            let mut week = div()
                .flex_1()
                .min_w(px(5.))
                .max_w(px(CELL))
                .flex()
                .flex_col()
                .gap(px(STEP - CELL))
                .child(marker);
            for row in 0..7 {
                let Some(index) = (column * 7 + row)
                    .checked_sub(offset)
                    .filter(|i| *i < days.len())
                else {
                    week = week.child(div().w_full().h(px(CELL)));
                    continue;
                };
                let day = days[index];
                let intensity = if day.count == 0 {
                    0
                } else {
                    (4. * (day.count as f64 / peak.max(1) as f64).sqrt()).ceil() as usize
                };
                week = week.child(with_tip(
                    div()
                        .id(("calendar-day", index))
                        .role(Role::Button)
                        .aria_selected(day.date == selected)
                        .cursor_pointer()
                        .w_full()
                        .h(px(CELL))
                        .rounded(px(2.))
                        .bg(rgb(INTENSITY[intensity]))
                        .when(day.date == selected, |el| {
                            el.border_2().border_color(rgb(INK))
                        })
                        .on_click(cx.listener(move |this, _, window, cx| {
                            this.select_day(day.date, window, cx)
                        })),
                    format!("{}\n{}", date_label(day.date), counts(day)),
                ));
            }
            grid = grid.child(week);
        }
        let mut weekdays = div()
            .pt(px(20.))
            .w(px(29.))
            .flex_shrink_0()
            .flex()
            .flex_col()
            .gap(px(STEP - CELL));
        for label in ["Mon", "", "Wed", "", "Fri", "", "Sun"] {
            weekdays = weekdays.child(
                caption(label)
                    .h(px(CELL))
                    .line_height(px(CELL))
                    .text_size(px(10.)),
            );
        }
        let selected_counts = all
            .binary_search_by_key(&selected, |b| b.date)
            .ok()
            .map(|i| counts(all[i]))
            .unwrap_or_default();
        let summary = format!("{} · {selected_counts}", date_label(selected));
        let controls = div()
            .flex()
            .items_center()
            .gap_2()
            .child(self.year_menu(
                "calendar-year",
                year,
                first.date.year()..=last.date.year(),
                Self::select_calendar_year,
                cx,
            ))
            .child(
                button("calendar-latest", "Latest day with messages")
                    .child("Latest")
                    .on_click(cx.listener(|this, _, window, cx| {
                        if let Some(date) = latest_day(&this.report.daily_activity) {
                            this.select_day(date, window, cx);
                        }
                    })),
            );
        let content = div()
            .id("heatmap")
            .track_focus(&self.calendar_focus)
            .tab_stop(true)
            .role(Role::Group)
            .aria_label("Daily message calendar")
            .aria_value(summary.clone())
            .aria_description("Up and down move by day. Left and right move by week.")
            .on_a11y_action(AccessibleAction::Increment, {
                let entity = cx.weak_entity();
                move |_, window, cx| {
                    let _ = entity.update(cx, |this, cx| this.move_day(1, window, cx));
                }
            })
            .on_a11y_action(AccessibleAction::Decrement, {
                let entity = cx.weak_entity();
                move |_, window, cx| {
                    let _ = entity.update(cx, |this, cx| this.move_day(-1, window, cx));
                }
            })
            .on_key_down(cx.listener(|this, ev: &KeyDownEvent, window, cx| {
                let delta = match ev.keystroke.key.as_str() {
                    "left" => -7,
                    "right" => 7,
                    "up" => -1,
                    "down" => 1,
                    _ => return,
                };
                cx.stop_propagation();
                this.move_day(delta, window, cx);
            }))
            .flex()
            .min_w_0()
            .child(weekdays)
            .child(grid);
        let mut scale = div().flex().items_center().gap_1().child(caption("Less"));
        for color in INTENSITY {
            scale = scale.child(div().size(px(CELL)).rounded(px(2.)).bg(rgb(color)));
        }
        div()
            .flex()
            .flex_col()
            .gap_3()
            .child(controls)
            .child(content)
            .child(caption(summary))
            .child(
                div()
                    .flex()
                    .justify_between()
                    .items_center()
                    .child(scale.child(caption("More")))
                    .child(caption(format!("Max {} / day", number(peak)))),
            )
    }

    pub(super) fn patterns(&self) -> Div {
        card("Activity patterns")
            .child(pattern("By hour", &self.report.hourly_activity, true))
            .child(pattern("By weekday", &self.report.weekday_activity, false))
    }
}

fn legend(label: &str, color: u32) -> Div {
    div()
        .flex()
        .items_center()
        .gap_2()
        .child(div().size(px(8.)).rounded_sm().bg(rgb(color)))
        .child(caption(label.to_string()))
}

fn pattern(title: &'static str, buckets: &[PatternBucket], hourly: bool) -> Div {
    let peak = buckets.iter().map(|b| b.count).max().unwrap_or(0);
    let label = |b: &PatternBucket| {
        if hourly {
            format::hour(b.index)
        } else {
            b.label.clone()
        }
    };
    let mut bars = div()
        .h(px(46.))
        .flex()
        .gap(px(if hourly { 2. } else { 6. }))
        .items_end();
    for b in buckets {
        bars = bars.child(with_tip(
            div()
                .id((title, b.index))
                .role(Role::Image)
                .flex_1()
                .h_full()
                .flex()
                .flex_col()
                .justify_end()
                .hover(|s| s.bg(rgb(PALE)))
                .child(
                    div()
                        .w_full()
                        .h(px(46. * b.count as f32 / peak.max(1) as f32))
                        .rounded_t_sm()
                        .bg(rgb(if b.count == peak { GREEN } else { MINT })),
                ),
            format!("{} · {} messages", label(b), number(b.count)),
        ));
    }
    let mut labels = div().flex().justify_between();
    for b in buckets {
        if !hourly || matches!(b.index, 0 | 6 | 12 | 18 | 23) {
            labels = labels.child(caption(label(b)).text_size(px(10.)));
        }
    }
    let peak_label = buckets
        .iter()
        .find(|b| b.count == peak && peak > 0)
        .map(|b| format!("Peak · {}", label(b)));
    div()
        .flex()
        .flex_col()
        .gap_1()
        .child(
            div()
                .flex()
                .justify_between()
                .child(caption(title))
                .children(peak_label.map(caption)),
        )
        .child(bars)
        .child(labels)
}
