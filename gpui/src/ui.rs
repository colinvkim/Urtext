use crate::app::{Panel, Recount, Section, Source};
use crate::widgets::*;
use crate::{
    Back, CloseWindow, Counting, Dismiss, Find, Groups, Import, Overview, People, Refresh, Settings,
};
use gpui::{prelude::*, *};
use gpui_component::{
    Disableable, IconName,
    button::ButtonVariants,
    menu::{DropdownMenu, PopupMenuItem},
    scroll::ScrollableElement,
};
use recount::stats::{DatePreset, Scope};

fn brand_mark(size: f32) -> Div {
    row()
        .items_end()
        .justify_center()
        .gap(px(size * 0.065))
        .size(px(size))
        .pb(px(size * 0.24))
        .rounded(px(size * 0.27))
        .bg(rgb(GREEN))
        .children(
            [0.22, 0.4, 0.29, 0.52]
                .into_iter()
                .enumerate()
                .map(|(i, h)| {
                    div()
                        .w(px(size * 0.105))
                        .h(px(size * h))
                        .rounded(px(2.))
                        .bg(rgb(if i == 2 { 0xc3dabb } else { 0xf9f7e6 }))
                }),
        )
}

impl Recount {
    fn welcome(&self, cx: &Context<Self>) -> Div {
        let busy = self.importing.is_some();
        column()
            .size_full()
            .items_center()
            .justify_center()
            .gap_5()
            .bg(rgb(PAPER))
            .child(brand_mark(82.))
            .child(
                column()
                    .items_center()
                    .gap_1()
                    .child(
                        div()
                            .font_family("Georgia")
                            .text_size(px(56.))
                            .line_height(px(68.))
                            .child("Recount"),
                    )
                    .child(small("Explore your Messages history on this Mac.").text_size(px(16.))),
            )
            .child(
                row()
                    .gap_2()
                    .mt_2()
                    .child(
                        primary("welcome-import", "Import Messages…", cx)
                            .icon(IconName::FolderOpen)
                            .disabled(busy)
                            .on_click(cx.listener(|app, _, _, cx| app.show_import(cx))),
                    )
                    .child(
                        button("welcome-sample", "View sample data")
                            .disabled(busy)
                            .on_click(cx.listener(|app, _, w, cx| {
                                app.start_import(Source::Sample, false, w, cx)
                            })),
                    ),
            )
            .child(
                button("welcome-privacy", "Privacy & data")
                    .ghost()
                    .on_click(cx.listener(|app, _, _, cx| {
                        app.panel = Some(Panel::Settings);
                        cx.notify();
                    })),
            )
    }

    fn sidebar(&self, compact: bool, cx: &Context<Self>) -> Div {
        let mut side = column()
            .w(px(if compact { 146. } else { 192. }))
            .flex_shrink_0()
            .h_full()
            .bg(rgb(0xecefe8))
            .border_r_1()
            .border_color(rgb(LINE));
        side = side
            .child(
                div()
                    .h(px(46.))
                    .flex_shrink_0()
                    .window_control_area(WindowControlArea::Drag),
            )
            .child(
                row().pl_4().pb_5().gap_2().child(brand_mark(30.)).child(
                    div()
                        .font_family("Georgia")
                        .text_size(px(24.))
                        .text_color(rgb(0x254c3c))
                        .child("Recount"),
                ),
            );
        let mut nav = column().px_2().gap_1();
        for (section, glyph) in [
            (Section::Overview, IconName::LayoutDashboard),
            (Section::People, IconName::User),
            (Section::Groups, IconName::Inbox),
        ] {
            let active = self.section == section;
            nav = nav.child(
                row()
                    .id(section.title())
                    .role(Role::Button)
                    .aria_label(section.title())
                    .tab_stop(true)
                    .focusable()
                    .cursor_pointer()
                    .rounded_md()
                    .px_3()
                    .h(px(38.))
                    .gap_3()
                    .text_color(rgb(if active { 0xfafff7 } else { 0x42574b }))
                    .when(active, |el| {
                        el.bg(rgb(GREEN)).font_weight(FontWeight::SEMIBOLD)
                    })
                    .when(!active, |el| el.hover(|el| el.bg(rgb(0xe0e7dd))))
                    .child(icon(glyph, 16.))
                    .child(section.title())
                    .on_click(cx.listener(move |app, _, w, cx| app.navigate(section, w, cx))),
            );
        }
        let lib = self.library.as_ref().unwrap();
        let mut bottom = column()
            .p_3()
            .gap_2()
            .border_t_1()
            .border_color(rgb(LINE))
            .child(
                row()
                    .gap_2()
                    .child(div().size(px(7.)).rounded_full().bg(rgb(if self.sample() {
                        0xbf8255
                    } else {
                        GREEN
                    })))
                    .child(
                        small(lib.source.name())
                            .font_weight(FontWeight::MEDIUM)
                            .truncate(),
                    ),
            );
        if !self.sample() {
            bottom = bottom.child(
                small(format!(
                    "Imported {}",
                    lib.data.imported_at.format("%b %-d, %H:%M")
                ))
                .text_size(px(11.)),
            );
        }
        if !self.notes().is_empty() {
            bottom = bottom.child(button("source-notes", "Import notes").ghost().on_click(
                cx.listener(|app, _, _, cx| {
                    app.panel = Some(Panel::Notes);
                    cx.notify();
                }),
            ));
        }
        bottom = bottom
            .child(
                button("sidebar-import", "Import Messages…")
                    .disabled(self.importing.is_some())
                    .on_click(cx.listener(|app, _, _, cx| app.show_import(cx))),
            )
            .child(
                button("sidebar-settings", "Settings")
                    .icon(IconName::Settings)
                    .ghost()
                    .on_click(cx.listener(|app, _, _, cx| {
                        app.panel = Some(Panel::Settings);
                        cx.notify();
                    })),
            );
        side.child(nav).child(div().flex_1()).child(bottom)
    }

    fn toolbar(&self, cx: &Context<Self>) -> Div {
        let weak = cx.weak_entity();
        let preset = self.preset;
        let range = button("date-range", preset.label())
            .icon(IconName::Calendar)
            .dropdown_menu_with_anchor(Anchor::TopRight, move |mut menu, _, _| {
                for option in DatePreset::ALL {
                    let weak = weak.clone();
                    menu = menu.item(
                        PopupMenuItem::new(option.label())
                            .checked(option == preset)
                            .on_click(move |_, w, cx| {
                                let _ = weak.update(cx, |app, cx| {
                                    if option == DatePreset::Custom {
                                        for (field, date) in
                                            app.dates.iter().zip([app.custom.0, app.custom.1])
                                        {
                                            field.update(cx, |picker, cx| {
                                                picker.set_date(date, w, cx)
                                            });
                                        }
                                        app.panel = Some(Panel::Dates);
                                        cx.notify();
                                    } else {
                                        app.preset = option;
                                        app.refresh_stats(w, cx);
                                    }
                                });
                            }),
                    );
                }
                menu
            });
        let mut bar = row()
            .px_4()
            .h(px(49.))
            .flex_shrink_0()
            .gap_2()
            .border_b_1()
            .border_color(rgb(LINE))
            .bg(rgb(CARD));
        if self.scope() != Scope::All {
            bar = bar.child(
                icon_button("back", "Back to list", IconName::ArrowLeft)
                    .on_click(cx.listener(|app, _, w, cx| app.back(w, cx))),
            );
        }
        bar.child(
            div()
                .flex_1()
                .h_full()
                .window_control_area(WindowControlArea::Drag),
        )
        .when(self.section != Section::Overview, |r| {
            r.child(self.search_field())
        })
        .child(range)
        .child(
            icon_button("refresh", "Refresh Messages", IconName::RefreshCw)
                .disabled(self.importing.is_some())
                .on_click(cx.listener(|app, _, w, cx| app.refresh_source(w, cx))),
        )
    }

    pub fn period_label(&self) -> String {
        self.range
            .map(|r| {
                format!(
                    "{} – {}",
                    crate::reports::format::date_label(r.start),
                    crate::reports::format::date_label(r.end.pred_opt().unwrap_or(r.start))
                )
            })
            .unwrap_or_default()
    }

    fn report_page(&mut self, cx: &Context<Self>) -> impl IntoElement {
        let scope = self.scope();
        let scroll = self.scrolls.entry(scope.clone()).or_default().clone();
        let mut body = column().w_full().p_5().gap_4();
        let period = self.period_label();
        if scope == Scope::All {
            body = body.child(
                column()
                    .gap_1()
                    .child(heading("Overview"))
                    .child(small(period)),
            );
        } else {
            let data = &self.library.as_ref().unwrap().data;
            let (title, subtitle, photo, group) = match &scope {
                Scope::Person(id) => {
                    let p = data.people.iter().find(|p| p.id == *id).unwrap();
                    (
                        p.name(),
                        if p.name() != p.address {
                            p.address.clone()
                        } else {
                            "Direct conversation".into()
                        },
                        self.photos.get(id),
                        false,
                    )
                }
                Scope::Group(id) => {
                    let g = data.conversations.iter().find(|g| g.id == *id).unwrap();
                    (
                        g.name.as_str(),
                        format!(
                            "{} participants, including you",
                            g.participant_ids.len() + 1
                        ),
                        None,
                        true,
                    )
                }
                Scope::All => unreachable!(),
            };
            let excluded = self.prefs.is_excluded(&scope);
            let exclude_scope = scope.clone();
            let weak = cx.weak_entity();
            let options = icon_button(
                "conversation-options",
                "Conversation options",
                IconName::Ellipsis,
            )
            .dropdown_menu_with_anchor(Anchor::TopRight, move |menu, _, _| {
                let label = weak.clone();
                let exclude = weak.clone();
                let scope = exclude_scope.clone();
                menu.item(
                    PopupMenuItem::new("Set local label…").on_click(move |_, w, cx| {
                        let _ = label.update(cx, |app, cx| app.edit_label(w, cx));
                    }),
                )
                .item(
                    PopupMenuItem::new(if excluded {
                        "Include in statistics"
                    } else if group {
                        "Exclude group from statistics"
                    } else {
                        "Exclude direct messages from statistics"
                    })
                    .on_click(move |_, w, cx| {
                        let _ = exclude.update(cx, |app, cx| {
                            app.toggle_exclusion(scope.clone(), false, w, cx)
                        });
                    }),
                )
            });
            body = body
                .child(
                    row()
                        .gap_3()
                        .child(avatar(title, group, photo, 46.))
                        .child(
                            column()
                                .flex_1()
                                .min_w_0()
                                .child(heading(title.to_owned()).truncate())
                                .child(small(subtitle).truncate()),
                        )
                        .child(options),
                )
                .child(small(period));
            if excluded {
                body = body.child(small(if group {
                    "Group excluded from statistics"
                } else {
                    "Direct messages excluded. Group messages are included."
                }));
            }
            body = body.child(self.word_panel(cx));
        }
        if let Some(view) = self.current_report(&scope) {
            body = body.child(view.clone());
        } else {
            body = body.child(small("Calculating statistics…"));
        }
        div()
            .id("report-scroll")
            .flex_1()
            .min_h_0()
            .overflow_y_scroll()
            .track_scroll(&scroll)
            .child(body)
            .vertical_scrollbar(&scroll)
    }

    fn status(&self, cx: &Context<Self>) -> Div {
        let mut area = column().flex_shrink_0();
        if let Some(err) = &self.error {
            area = area.child(
                row()
                    .px_4()
                    .py_2()
                    .bg(rgb(0xf6e6df))
                    .gap_2()
                    .child(icon(IconName::CircleAlert, 16.))
                    .child(div().flex_1().child(text!(err.clone())))
                    .child(
                        icon_button("dismiss-error", "Dismiss error", IconName::Close).on_click(
                            cx.listener(|app, _, _, cx| {
                                app.error = None;
                                cx.notify();
                            }),
                        ),
                    ),
            );
        }
        let busy = if self.importing.is_some() {
            Some("Reading messages…")
        } else if self.calculation.is_some() {
            Some("Calculating statistics…")
        } else if self.resolving.is_some() {
            Some("Refreshing contact names and photos…")
        } else {
            None
        };
        if let Some(label) = busy {
            area = area.child(
                row()
                    .px_4()
                    .py_2()
                    .gap_2()
                    .bg(rgb(CARD))
                    .border_t_1()
                    .border_color(rgb(LINE))
                    .child(small(label).flex_1())
                    .when(self.importing.is_some(), |r| {
                        r.child(button("cancel-job", "Cancel").on_click(cx.listener(
                            |app, _, _, cx| {
                                app.importing = None;
                                cx.notify();
                            },
                        )))
                    }),
            );
        }
        if let Some((scope, message)) = &self.undo {
            let target = scope.clone();
            area = area.child(
                row()
                    .px_4()
                    .py_2()
                    .gap_2()
                    .bg(rgb(PALE))
                    .child(div().flex_1().child(text!(message.clone())))
                    .child(button("undo-exclusion", "Undo").on_click(cx.listener(
                        move |app, _, w, cx| app.toggle_exclusion(target.clone(), true, w, cx),
                    )))
                    .child(
                        icon_button("cancel-undo", "Dismiss notification", IconName::Close)
                            .on_click(cx.listener(|app, _, _, cx| {
                                app.undo = None;
                                cx.notify();
                            })),
                    ),
            );
        }
        area
    }
}

impl Render for Recount {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let page = if let Some(panel) = self.panel {
            self.panel_view(panel, cx).into_any_element()
        } else if self.library.is_none() {
            self.welcome(cx).into_any_element()
        } else {
            let content = if self.scope() == Scope::All && self.section != Section::Overview {
                self.list(window, cx).into_any_element()
            } else {
                self.report_page(cx).into_any_element()
            };
            let mut right = column().flex_1().min_w_0().h_full().child(self.toolbar(cx));
            if !self.notes_dismissed && !self.notes().is_empty() {
                right = right.child(
                    row()
                        .px_4()
                        .py_1()
                        .gap_2()
                        .bg(rgb(PALE))
                        .child(small("Imported with notes").flex_1())
                        .child(button("review-notes", "Review notes").ghost().on_click(
                            cx.listener(|app, _, _, cx| {
                                app.panel = Some(Panel::Notes);
                                cx.notify();
                            }),
                        ))
                        .child(
                            icon_button("hide-notes", "Dismiss import notes", IconName::Close)
                                .on_click(cx.listener(|app, _, _, cx| {
                                    app.notes_dismissed = true;
                                    cx.notify();
                                })),
                        ),
                );
            }
            row()
                .size_full()
                .child(self.sidebar(window.viewport_size().width < px(850.), cx))
                .child(right.child(content))
                .into_any_element()
        };
        column()
            .id("recount")
            .key_context("Recount")
            .track_focus(&self.focus)
            .size_full()
            .min_h_0()
            .bg(rgb(PAPER))
            .font_family(".SystemUIFont")
            .text_color(rgb(INK))
            .text_size(px(14.))
            .on_action(
                cx.listener(|app, _: &Overview, w, cx| app.navigate(Section::Overview, w, cx)),
            )
            .on_action(cx.listener(|app, _: &People, w, cx| app.navigate(Section::People, w, cx)))
            .on_action(cx.listener(|app, _: &Groups, w, cx| app.navigate(Section::Groups, w, cx)))
            .on_action(cx.listener(|app, _: &Back, w, cx| app.back(w, cx)))
            .on_action(cx.listener(|app, _: &Find, w, cx| app.focus_search(w, cx)))
            .on_action(cx.listener(|app, _: &Import, _, cx| app.show_import(cx)))
            .on_action(cx.listener(|app, _: &Refresh, w, cx| app.refresh_source(w, cx)))
            .on_action(cx.listener(|app, _: &Settings, _, cx| {
                app.panel = Some(Panel::Settings);
                cx.notify();
            }))
            .on_action(cx.listener(|app, _: &Counting, _, cx| {
                app.definitions = true;
                app.panel = Some(Panel::Settings);
                cx.notify();
            }))
            .on_action(cx.listener(|app, _: &Dismiss, w, cx| app.dismiss(w, cx)))
            .on_action(cx.listener(|_, _: &CloseWindow, w, _| w.remove_window()))
            .on_key_down(cx.listener(Self::list_key))
            .child(div().flex_1().min_h_0().child(page))
            .child(self.status(cx))
    }
}
