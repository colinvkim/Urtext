use std::collections::HashSet;

use chrono::{DateTime, FixedOffset};
use gpui::{prelude::*, *};
use gpui_component::{
    IconName,
    input::{Input, InputEvent, InputState},
    menu::{ContextMenuExt, PopupMenuItem},
};
use objc2_foundation::NSString;
use recount::stats::Scope;

use crate::app::{Recount, Section};
use crate::widgets::*;

#[derive(Clone, Copy, PartialEq, Eq)]
enum Sort {
    Name,
    Messages,
    Days,
    Latest,
}

struct Row {
    id: String,
    name: String,
    subtitle: String,
    total: usize,
    sent: usize,
    received: usize,
    days: usize,
    latest: Option<DateTime<FixedOffset>>,
}

pub struct Browser {
    section: Section,
    pub input: Entity<InputState>,
    pub word_input: Entity<InputState>,
    pub submitted_word: Option<String>,
    sort: Sort,
    descending: bool,
    rows: Vec<Row>,
    pub selected: Option<String>,
    pub detail: Option<String>,
    scroll: UniformListScrollHandle,
}

impl Browser {
    pub fn new(section: Section, window: &mut Window, cx: &mut Context<Recount>) -> Self {
        let prompt = match section {
            Section::People => "Search people",
            _ => "Search groups or participants",
        };
        let input = cx.new(|cx| InputState::new(window, cx).placeholder(prompt));
        cx.subscribe_in(&input, window, move |app, _, event, window, cx| {
            if app.panel.is_some() || app.section != section {
                return;
            }
            match event {
                InputEvent::Focus if app.scope() != Scope::All => {
                    app.browser_mut().detail = None;
                    app.searching = None;
                    app.word_result = None;
                    app.browser_mut().clear_word(window, cx);
                }
                InputEvent::Change => {
                    app.update_lists(cx);
                    app.browser_mut()
                        .scroll
                        .scroll_to_item(0, ScrollStrategy::Top);
                }
                InputEvent::PressEnter { .. } => {
                    if let Some(row) = app.browser().rows.first() {
                        let id = row.id.clone();
                        app.open_detail(app.list_scope(id), window, cx);
                    }
                }
                _ => return,
            }
            cx.notify();
        })
        .detach();
        let word_input = cx.new(|cx| InputState::new(window, cx).placeholder("Enter a word"));
        cx.subscribe_in(&word_input, window, move |app, _, event, _, cx| {
            if app.section != section || app.browser().detail.is_none() {
                return;
            }
            match event {
                InputEvent::Change => app.reset_word(false),
                InputEvent::PressEnter { .. } => app.submit_word(cx),
                _ => return,
            }
            cx.notify();
        })
        .detach();
        Self {
            section,
            word_input,
            submitted_word: None,
            input,
            sort: Sort::Messages,
            descending: true,
            rows: vec![],
            selected: None,
            detail: None,
            scroll: UniformListScrollHandle::new(),
        }
    }

    pub fn clear_word(&mut self, window: &mut Window, cx: &mut Context<Recount>) {
        self.submitted_word = None;
        self.word_input
            .update(cx, |input, cx| input.set_value("", window, cx));
    }

    pub fn reset(&mut self, window: &mut Window, cx: &mut Context<Recount>) {
        self.input
            .update(cx, |input, cx| input.set_value("", window, cx));
        self.clear_word(window, cx);
        self.selected = None;
        self.detail = None;
        self.rows.clear();
        self.sort = Sort::Messages;
        self.descending = true;
        self.scroll = UniformListScrollHandle::new();
    }

    pub fn reconcile(&mut self, exists: impl Fn(&str) -> bool) {
        if self.detail.as_deref().is_some_and(|id| !exists(id)) {
            self.detail = None;
        }
        if self.selected.as_deref().is_some_and(|id| !exists(id)) {
            self.selected = None;
        }
    }

    fn sort_rows(&mut self) {
        self.rows.sort_by(|a, b| {
            let by = match self.sort {
                Sort::Name => recount::model::compare_names(&a.name, &b.name),
                Sort::Messages => a.total.cmp(&b.total),
                Sort::Days => a.days.cmp(&b.days),
                Sort::Latest => a.latest.cmp(&b.latest),
            };
            (if self.descending { by.reverse() } else { by })
                .then_with(|| a.name.cmp(&b.name))
                .then_with(|| a.id.cmp(&b.id))
        });
    }
}

impl Recount {
    pub fn browser(&self) -> &Browser {
        if self.section == Section::Groups {
            &self.group_browser
        } else {
            &self.people_browser
        }
    }
    pub fn browser_mut(&mut self) -> &mut Browser {
        if self.section == Section::Groups {
            &mut self.group_browser
        } else {
            &mut self.people_browser
        }
    }
    fn list_scope(&self, id: String) -> Scope {
        if self.section == Section::Groups {
            Scope::Group(id)
        } else {
            Scope::Person(id)
        }
    }

    pub fn update_lists(&mut self, cx: &App) {
        let query = NSString::from_str(self.people_browser.input.read(cx).value().trim());
        self.people_browser.rows = self
            .people
            .iter()
            .filter(|p| {
                query.is_empty()
                    || NSString::from_str(p.person.name())
                        .localizedCaseInsensitiveContainsString(&query)
                    || NSString::from_str(&p.person.address)
                        .localizedCaseInsensitiveContainsString(&query)
            })
            .map(|p| Row {
                id: p.person.id.clone(),
                name: p.person.name().into(),
                subtitle: if p.person.name() != p.person.address {
                    p.person.address.clone()
                } else {
                    String::new()
                },
                total: p.total,
                sent: p.sent,
                received: p.received,
                days: p.active_days,
                latest: p.latest_message,
            })
            .collect();
        let query = NSString::from_str(self.group_browser.input.read(cx).value().trim());
        let matches: HashSet<_> = self
            .library
            .iter()
            .flat_map(|l| l.data.people.iter())
            .filter(|p| {
                !query.is_empty()
                    && (NSString::from_str(p.name()).localizedCaseInsensitiveContainsString(&query)
                        || NSString::from_str(&p.address)
                            .localizedCaseInsensitiveContainsString(&query))
            })
            .map(|p| &p.id)
            .collect();
        self.group_browser.rows = self
            .groups
            .iter()
            .filter(|g| {
                query.is_empty()
                    || NSString::from_str(&g.conversation.name)
                        .localizedCaseInsensitiveContainsString(&query)
                    || g.conversation
                        .participant_ids
                        .iter()
                        .any(|id| matches.contains(id))
            })
            .map(|g| Row {
                id: g.conversation.id.clone(),
                name: g.conversation.name.clone(),
                subtitle: format!(
                    "{} participants, including you",
                    g.conversation.participant_ids.len() + 1
                ),
                total: g.total,
                sent: g.sent,
                received: g.received,
                days: g.active_days,
                latest: g.latest_message,
            })
            .collect();
        self.people_browser.sort_rows();
        self.group_browser.sort_rows();
    }

    pub fn focus_search(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.panel.is_some() || self.section == Section::Overview || self.library.is_none() {
            return;
        }
        self.back(window, cx);
        self.browser()
            .input
            .update(cx, |input, cx| input.focus(window, cx));
    }

    pub fn search_field(&self) -> impl IntoElement {
        Input::new(&self.browser().input)
            .cleanable(true)
            .prefix(icon(IconName::Search, 14.))
            .w(px(208.))
            .aria_label(if self.section == Section::People {
                "Search people"
            } else {
                "Search groups or participants"
            })
    }

    fn table_header(&self, field: Sort, title: &'static str, cx: &Context<Self>) -> Stateful<Div> {
        let selected = self.browser().sort == field;
        row()
            .id(title)
            .role(Role::Button)
            .aria_label(format!("Sort by {title}"))
            .gap_1()
            .text_size(px(12.))
            .text_color(rgb(if selected { GREEN } else { MUTED }))
            .font_weight(FontWeight::SEMIBOLD)
            .cursor_pointer()
            .child(title)
            .when(selected, |el| {
                el.child(icon(
                    if self.browser().descending {
                        IconName::ArrowDown
                    } else {
                        IconName::ArrowUp
                    },
                    11.,
                ))
            })
            .on_click(cx.listener(move |app, _, _, cx| {
                let browser = app.browser_mut();
                browser.descending = if browser.sort == field {
                    !browser.descending
                } else {
                    field != Sort::Name
                };
                browser.sort = field;
                browser.sort_rows();
                cx.notify();
            }))
    }

    pub fn list(&self, window: &Window, cx: &Context<Self>) -> Div {
        let browser = self.browser();
        let people = browser.section == Section::People;
        let wide = window.viewport_size().width >= px(930.);
        let found = browser.rows.len();
        let total = if people {
            self.people.len()
        } else {
            self.groups.len()
        };
        let count = if browser.input.read(cx).value().trim().is_empty() {
            number(total)
        } else {
            format!("{} of {}", number(found), number(total))
        };
        let mut area = column().flex_1().min_h_0().p_5().gap_4().child(
            row()
                .justify_between()
                .items_end()
                .child(
                    column()
                        .gap_1()
                        .child(heading(browser.section.title()))
                        .child(small(self.period_label())),
                )
                .child(small(format!(
                    "{count} {}",
                    if people { "people" } else { "groups" }
                ))),
        );
        if people
            && self.real()
            && !self.contact_prompt_dismissed
            && self.access != recount::contacts::Access::Authorized
        {
            area = area.child(
                row()
                    .bg(rgb(PALE))
                    .rounded_lg()
                    .p_3()
                    .gap_2()
                    .child(icon(IconName::CircleUser, 18.))
                    .child(div().flex_1().child("Contact names & photos"))
                    .child(self.contacts_button(cx))
                    .child(
                        icon_button(
                            "hide-contacts",
                            "Dismiss Contacts suggestion",
                            IconName::Close,
                        )
                        .on_click(cx.listener(|app, _, _, cx| {
                            app.contact_prompt_dismissed = true;
                            cx.notify();
                        })),
                    ),
            );
        }
        let header = row()
            .px_3()
            .h(px(38.))
            .flex_shrink_0()
            .bg(rgb(0xf0f2ec))
            .border_b_1()
            .border_color(rgb(LINE))
            .child(
                self.table_header(Sort::Name, if people { "Name" } else { "Group" }, cx)
                    .flex_1(),
            )
            .child(
                self.table_header(Sort::Messages, "Messages", cx)
                    .w(px(76.))
                    .justify_end(),
            )
            .when(people && wide, |r| {
                r.child(small("Sent / received").w(px(114.)).text_right())
            })
            .child(
                self.table_header(Sort::Days, "Days", cx)
                    .w(px(63.))
                    .justify_end(),
            )
            .child(
                self.table_header(Sort::Latest, "Latest", cx)
                    .w(px(104.))
                    .justify_end(),
            );
        let mut table = column()
            .flex_1()
            .min_h_0()
            .bg(rgb(CARD))
            .border_1()
            .border_color(rgb(LINE))
            .rounded_lg()
            .overflow_hidden()
            .child(header);
        if found == 0 {
            let msg = if self.calculation.is_some() {
                "Calculating statistics…"
            } else if !browser.input.read(cx).value().trim().is_empty() {
                "No matches"
            } else if people {
                "No direct conversations in this period"
            } else {
                "No groups in this period"
            };
            table = table.child(row().flex_1().justify_center().child(small(msg)));
        } else {
            let list = uniform_list(
                "conversations",
                found,
                cx.processor(move |app, range: std::ops::Range<usize>, _, cx| {
                    range
                        .filter_map(|i| {
                            app.browser()
                                .rows
                                .get(i)
                                .map(|r| app.table_row(r, wide, cx))
                        })
                        .collect::<Vec<_>>()
                }),
            )
            .size_full()
            .track_scroll(&browser.scroll);
            table = table.child(list);
        }
        area.child(table)
    }

    fn table_row(&self, r: &Row, wide: bool, cx: &Context<Self>) -> AnyElement {
        let scope = self.list_scope(r.id.clone());
        let click_scope = scope.clone();
        let group = self.section == Section::Groups;
        let view = cx.weak_entity();
        let chosen = self.browser().selected.as_ref() == Some(&r.id);
        row()
            .id(SharedString::from(r.id.clone()))
            .role(Role::ListItem)
            .aria_label(format!(
                "{}, {} messages, {} sent, {} received, {} active days",
                r.name, r.total, r.sent, r.received, r.days
            ))
            .h(px(54.))
            .px_3()
            .border_b_1()
            .border_color(rgb(0xedeee8))
            .cursor_pointer()
            .when(chosen, |el| el.bg(rgb(PALE)))
            .hover(|el| el.bg(rgb(if chosen { PALE } else { 0xf4f5ee })))
            .child(
                row()
                    .min_w_0()
                    .flex_1()
                    .gap_2()
                    .pr_2()
                    .child(avatar(
                        &r.name,
                        group,
                        self.photos.get(&r.id).filter(|_| !group),
                        32.,
                    ))
                    .child(
                        column()
                            .min_w_0()
                            .child(
                                div()
                                    .truncate()
                                    .font_weight(FontWeight::MEDIUM)
                                    .child(r.name.clone()),
                            )
                            .when(!r.subtitle.is_empty(), |col| {
                                col.child(small(r.subtitle.clone()).text_size(px(11.)).truncate())
                            }),
                    ),
            )
            .child(
                div()
                    .w(px(76.))
                    .text_right()
                    .font_weight(FontWeight::SEMIBOLD)
                    .child(number(r.total)),
            )
            .when(!group && wide, |el| {
                el.child(
                    small(format!("{} / {}", number(r.sent), number(r.received)))
                        .w(px(114.))
                        .text_right(),
                )
            })
            .child(small(number(r.days)).w(px(63.)).text_right())
            .child(
                small(
                    r.latest
                        .map(|date| crate::reports::format::date_label(date.date_naive()))
                        .unwrap_or_else(|| "—".into()),
                )
                .w(px(104.))
                .text_right(),
            )
            .on_click(cx.listener(move |app, ev: &ClickEvent, window, cx| {
                if ev.click_count() >= 2 {
                    app.open_detail(click_scope.clone(), window, cx);
                } else {
                    if let Scope::Person(id) | Scope::Group(id) = &click_scope {
                        app.browser_mut().selected = Some(id.clone());
                    }
                    app.focus.focus(window, cx);
                    cx.notify();
                }
            }))
            .context_menu(move |menu, _, _| {
                let (open, exclude) = (scope.clone(), scope.clone());
                let (v1, v2) = (view.clone(), view.clone());
                menu.item(
                    PopupMenuItem::new("Open conversation").on_click(move |_, w, cx| {
                        let _ = v1.update(cx, |app, cx| app.open_detail(open.clone(), w, cx));
                    }),
                )
                .item(
                    PopupMenuItem::new("Exclude from statistics").on_click(move |_, w, cx| {
                        let _ = v2.update(cx, |app, cx| {
                            app.toggle_exclusion(exclude.clone(), false, w, cx)
                        });
                    }),
                )
            })
            .into_any_element()
    }

    pub fn list_key(&mut self, ev: &KeyDownEvent, window: &mut Window, cx: &mut Context<Self>) {
        if self.panel.is_some()
            || self.section == Section::Overview
            || self.scope() != Scope::All
            || !self.focus.is_focused(window)
        {
            return;
        }
        let b = self.browser();
        if b.rows.is_empty() {
            return;
        }
        let at = b
            .rows
            .iter()
            .position(|r| Some(&r.id) == b.selected.as_ref());
        let idx = match ev.keystroke.key.as_str() {
            "down" => at.map_or(0, |i| (i + 1).min(b.rows.len() - 1)),
            "up" => at.unwrap_or(1).saturating_sub(1),
            "enter" => {
                if let Some(i) = at {
                    self.open_detail(self.list_scope(b.rows[i].id.clone()), window, cx);
                }
                return;
            }
            _ => return,
        };
        let browser = self.browser_mut();
        browser.selected = Some(browser.rows[idx].id.clone());
        browser.scroll.scroll_to_item(idx, ScrollStrategy::Nearest);
        cx.stop_propagation();
        cx.notify();
    }
}
