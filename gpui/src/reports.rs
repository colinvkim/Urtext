mod activity;
pub(crate) mod format;
use format::{date_label, number};
mod insights;

use std::collections::HashMap;
use std::rc::Rc;
use std::sync::Arc;
use std::time::Duration;

use chrono::{Datelike, NaiveDate};
use gpui::prelude::*;
use gpui::{
    App, ClickEvent, Context, Div, ElementId, EventEmitter, FocusHandle, FontWeight, ImageSource,
    Role, SharedString, Stateful, Window, div, px, relative, rgb,
};
use gpui_component::tooltip::Tooltip;

use crate::stats::{PersonStatistics, Report, Scope};
use insights::Direction;

use crate::widgets::{CARD as PAPER, GREEN, INK, LINE, MUTED};
const MINT: u32 = 0xb9d8c7;
const PALE: u32 = 0xeff3ed;
const ORANGE: u32 = 0xbc663c;

#[derive(Clone)]
pub enum ReportEvent {
    People,
    Person(String),
    Group(String),
    Import,
}

pub struct ReportView {
    scope: Scope,
    report: Arc<Report>,
    people: Arc<Vec<PersonStatistics>>,
    photos: Rc<HashMap<String, ImageSource>>,
    calendar: bool,
    selected_day: Option<NaiveDate>,
    calendar_focus: FocusHandle,
    month_year: Option<i32>,
    direction: Direction,
    expanded_comparison: bool,
}

impl EventEmitter<ReportEvent> for ReportView {}

impl ReportView {
    pub fn new(
        scope: Scope,
        report: Arc<Report>,
        people: Arc<Vec<PersonStatistics>>,
        cx: &mut Context<Self>,
    ) -> Self {
        Self {
            scope,
            selected_day: activity::latest_day(&report.daily_activity),
            report,
            people,
            photos: Rc::default(),
            calendar: false,
            calendar_focus: cx.focus_handle(),
            month_year: None,
            direction: Direction::All,
            expanded_comparison: false,
        }
    }

    pub fn set_data(
        &mut self,
        scope: Scope,
        report: Arc<Report>,
        people: Arc<Vec<PersonStatistics>>,
        cx: &mut Context<Self>,
    ) {
        let scope_changed = self.scope != scope;
        self.scope = scope;
        self.report = report;
        self.people = people;
        if scope_changed
            || !self.selected_day.is_some_and(|date| {
                self.report
                    .daily_activity
                    .binary_search_by_key(&date, |day| day.date)
                    .is_ok()
            })
        {
            self.selected_day = activity::latest_day(&self.report.daily_activity);
        }
        if scope_changed {
            self.calendar = false;
            self.direction = Direction::All;
            self.month_year = None;
        }
        self.expanded_comparison = false;
        cx.notify();
    }

    pub fn set_photos(&mut self, photos: Rc<HashMap<String, ImageSource>>, cx: &mut Context<Self>) {
        self.photos = photos;
        cx.notify();
    }

    fn metrics(&self, compact: bool, cx: &mut Context<Self>) -> Div {
        let r = &self.report;
        let mut grid = div().grid().grid_cols(if compact { 2 } else { 4 }).gap_2();
        let mut total = metric("Total messages", r.total, true);
        if let (Some(previous), Some(range)) = (r.previous_total, r.previous_range) {
            let change = match r.percent_change {
                Some(p) if p.abs() < 0.05 => "No change".into(),
                Some(p) => format!("{p:+.1}%"),
                None => format!("{} previously", number(previous)),
            };
            total = total.child(
                button("comparison", "Show period comparison")
                    .px_0()
                    .self_start()
                    .text_color(rgb(0xd7e7d5))
                    .child(format!("{change}  ·  Previous period"))
                    .on_click(cx.listener(|this, _, _, cx| {
                        this.expanded_comparison = !this.expanded_comparison;
                        cx.notify();
                    })),
            );
            if self.expanded_comparison {
                let last = range.end.pred_opt().unwrap_or(range.start);
                total = total.child(div().text_xs().text_color(rgb(0xe2eee3)).child(gpui::text!(
                    format!(
                        "{} to {}\n{} messages",
                        date_label(range.start),
                        date_label(last),
                        number(previous)
                    )
                )));
            }
        } else if let Some(note) = &r.comparison_note {
            total = total.child(
                div()
                    .text_xs()
                    .text_color(rgb(0xd7e7d5))
                    .child(gpui::text!(note.clone())),
            );
        }
        grid = grid.child(total);
        for (title, value, note) in [
            (
                "Sent",
                r.sent,
                format!("{}% of messages", pct(r.sent, r.total)),
            ),
            (
                "Received",
                r.received,
                format!("{}% of messages", pct(r.received, r.total)),
            ),
            (
                "Active days",
                r.active_days,
                format!("of {} days", number(r.period_days)),
            ),
        ] {
            grid = grid.child(metric(title, value, false).child(caption(note)));
        }
        grid
    }

    fn details(&self) -> Div {
        let r = &self.report;
        let mut rows = div().flex().flex_col();
        if matches!(self.scope, Scope::Person(_)) {
            rows = rows
                .child(detail_row(
                    "Days you both sent messages",
                    number(r.both_sent_days),
                ))
                .child(detail_row(
                    "Most active month",
                    r.most_active_month.map_or_else(
                        || "—".into(),
                        |b| format!("{} · {}", format::date(b.date, "yMMM"), number(b.count)),
                    ),
                ))
                .child(detail_row(
                    "Share of included direct messages",
                    r.direct_share
                        .map_or_else(|| "—".into(), |s| format!("{:.1}%", 100. * s)),
                ));
        } else {
            rows = rows.child(detail_row(
                "Busiest day",
                r.busiest_day.map_or_else(
                    || "—".into(),
                    |b| format!("{} · {} messages", date_label(b.date), number(b.count)),
                ),
            ));
        }
        if self.scope != Scope::All {
            for (label, date) in [
                ("First available message", r.first_available),
                ("Latest available message", r.latest_available),
            ] {
                rows = rows.child(detail_row(
                    label,
                    date.map_or_else(|| "—".into(), |d| date_label(d.date_naive())),
                ));
            }
        }
        for (label, count) in [
            ("Reactions", r.reactions),
            ("Edited messages", r.edits),
            ("System events", r.system_events),
        ] {
            rows = rows.child(detail_row(label, number(count)));
        }
        card("Details").child(rows)
    }
}

impl Render for ReportView {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let compact = window.viewport_size().width < px(1000.);
        let mut body = div()
            .w_full()
            .min_w_0()
            .flex()
            .flex_col()
            .gap_4()
            .text_color(rgb(INK))
            .child(self.metrics(compact, cx))
            .child(self.activity_panel(cx));
        match &self.scope {
            Scope::All => {
                if !self.report.highlights.is_empty() {
                    body = body.child(self.highlights(compact, cx));
                }
                body = body
                    .child(pair(compact, self.top_people(cx), self.patterns()))
                    .child(pair(compact, self.monthly(cx), self.emoji(cx)))
                    .child(pair(compact, self.split(), self.details()));
            }
            Scope::Person(_) => body = body.child(pair(compact, self.emoji(cx), self.details())),
            Scope::Group(_) => {
                body = body.child(self.participants()).child(pair(
                    compact,
                    self.emoji(cx),
                    self.details(),
                ))
            }
        }
        body
    }
}

fn pair(compact: bool, left: Div, right: Div) -> Div {
    div()
        .w_full()
        .min_w_0()
        .grid()
        .grid_cols(if compact { 1 } else { 2 })
        .gap_4()
        .child(left)
        .child(right)
}

fn card_base() -> Div {
    div()
        .min_w_0()
        .flex()
        .flex_col()
        .gap_4()
        .p_5()
        .rounded_xl()
        .bg(rgb(PAPER))
        .border_1()
        .border_color(rgb(LINE))
}

fn card(title: &'static str) -> Div {
    card_base().child(heading(title))
}

fn heading(title: impl Into<SharedString>) -> Div {
    let title = title.into();
    div()
        .text_size(px(17.))
        .font_weight(FontWeight::SEMIBOLD)
        .child(gpui::text!(id = title.clone(), title))
}

fn caption(text: impl Into<SharedString>) -> Div {
    let text = text.into();
    div()
        .text_size(px(12.))
        .text_color(rgb(MUTED))
        .child(gpui::text!(id = text.clone(), text))
}

fn metric(title: &'static str, count: usize, primary: bool) -> Stateful<Div> {
    let text = if primary { PAPER } else { INK };
    div()
        .id(title)
        .role(Role::Group)
        .aria_label(format!("{title}, {}", number(count)))
        .min_w_0()
        .flex()
        .flex_col()
        .gap_1()
        .p_4()
        .rounded_lg()
        .border_1()
        .border_color(rgb(if primary { GREEN } else { LINE }))
        .bg(rgb(if primary { GREEN } else { PAPER }))
        .child(
            div()
                .text_size(px(13.))
                .text_color(rgb(if primary { 0xdae8de } else { MUTED }))
                .child(title),
        )
        .child(
            div()
                .text_size(px(35.))
                .line_height(px(43.))
                .font_family("Georgia")
                .text_color(rgb(text))
                .child(number(count)),
        )
}

fn detail_row(label: &str, value: String) -> Stateful<Div> {
    div()
        .id(label.to_owned())
        .role(Role::Group)
        .aria_label(format!("{label}, {value}"))
        .flex()
        .justify_between()
        .items_center()
        .gap_3()
        .py_2()
        .border_b_1()
        .border_color(rgb(PALE))
        .child(caption(label.to_owned()))
        .child(
            div()
                .text_size(px(13.))
                .font_weight(FontWeight::MEDIUM)
                .child(value),
        )
}

fn button(id: impl Into<ElementId>, label: impl Into<SharedString>) -> Stateful<Div> {
    div()
        .id(id)
        .role(Role::Button)
        .aria_label(label)
        .tab_stop(true)
        .focusable()
        .cursor_pointer()
        .text_size(px(12.))
        .font_weight(FontWeight::MEDIUM)
        .text_color(rgb(GREEN))
        .rounded_md()
        .px_2()
        .py_1()
        .hover(|s| s.bg(rgb(PALE)).text_color(rgb(GREEN)))
        .focus_visible(|s| s.bg(rgb(MINT)).text_color(rgb(INK)))
}

fn segment(
    label: &'static str,
    selected: bool,
    listener: impl Fn(&ClickEvent, &mut Window, &mut App) + 'static,
) -> Stateful<Div> {
    button(label, label)
        .aria_selected(selected)
        .when(selected, |s| {
            s.bg(rgb(PAPER)).text_color(rgb(INK)).shadow_sm()
        })
        .child(label)
        .on_click(listener)
}

fn with_tip(element: Stateful<Div>, tip: String) -> Stateful<Div> {
    element
        .aria_label(tip.clone())
        .tooltip_show_delay(Duration::from_millis(120))
        .tooltip(move |window, cx| Tooltip::new(tip.clone()).build(window, cx))
}

fn pct(value: usize, total: usize) -> i64 {
    (100. * value as f64 / total.max(1) as f64).round() as i64
}

fn bar(value: usize, max: usize, color: u32) -> Div {
    div()
        .h(px(5.))
        .flex_1()
        .min_w_0()
        .rounded_full()
        .bg(rgb(PALE))
        .child(
            div()
                .rounded_full()
                .h_full()
                .w(relative(value as f32 / max.max(1) as f32))
                .bg(rgb(color)),
        )
}
