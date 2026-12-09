use crate::app::{Panel, Recount, Source, local_database};
use crate::widgets::*;
use gpui::{prelude::*, *};
use gpui_component::{
    Disableable, IconName, Selectable,
    button::{Button, ButtonVariants},
    checkbox::Checkbox,
    date_picker::DatePicker,
    input::Input,
    scroll::ScrollableElement,
};
use recount::{
    contacts::Access,
    stats::{DatePreset, Scope},
};

impl Recount {
    pub fn contacts_button(&self, cx: &Context<Self>) -> Button {
        let title = match self.access {
            _ if self.resolving.is_some() => "Refreshing…",
            Access::Authorized => "Refresh names & photos",
            Access::Denied | Access::Restricted => "Open Contacts settings",
            Access::NotDetermined => "Enable Contacts",
        };
        button("contacts-action", title)
            .disabled(!self.real() || self.resolving.is_some() || self.importing.is_some())
            .on_click(cx.listener(|app, _, w, cx| app.resolve_contacts(true, w, cx)))
    }

    fn import_panel(&self, cx: &Context<Self>) -> Div {
        let busy = self.importing.is_some();
        let mut source_card = card().gap_4().child(subheading("Source")).child(
            row()
                .gap_1()
                .child(
                    button("import-local", "Messages on this Mac")
                        .selected(!self.import_copy)
                        .disabled(busy)
                        .on_click(cx.listener(|app, _, _, cx| {
                            app.import_copy = false;
                            cx.notify();
                        })),
                )
                .child(
                    button("import-copy", "Database copy")
                        .selected(self.import_copy)
                        .disabled(busy)
                        .on_click(cx.listener(|app, _, _, cx| {
                            app.import_copy = true;
                            cx.notify();
                        })),
                ),
        );
        if self.import_copy {
            source_card = source_card.child(small(
                "Choose chat.db. Keep its matching -wal and -shm files alongside it if present.",
            ));
        } else {
            let settings = button("disk-access", "Full Disk Access settings")
                .icon(IconName::ExternalLink)
                .ghost()
                .on_click(|_, _, cx| {
                    cx.open_url(
                        "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles",
                    );
                });
            source_card = source_card
                .child(small("Only local history is included. If access is denied, enable Full Disk Access, then reopen Recount."))
                .child(row().child(settings));
        }

        let emoji = Checkbox::new("emoji-import")
            .label("Analyze emojis in message text")
            .checked(self.analyze_emojis)
            .disabled(busy)
            .on_click(cx.listener(|app, enabled, _, cx| {
                app.analyze_emojis = *enabled;
                cx.notify();
            }));
        let title = if self.import_copy {
            "Choose database…"
        } else {
            "Import Messages"
        };
        let submit = primary("begin-import", title, cx)
            .disabled(busy)
            .on_click(cx.listener(|app, _, window, cx| {
                if app.import_copy {
                    app.choose_db(window, cx);
                } else {
                    app.start_import(
                        Source::Database(local_database()),
                        app.analyze_emojis,
                        window,
                        cx,
                    );
                }
            }));
        let cancel = button("cancel-import", "Cancel")
            .on_click(cx.listener(|app, _, window, cx| app.dismiss(window, cx)));
        column().gap_4().child(source_card)
            .child(card().child(emoji).child(small(
                "Keeps only emoji counts from available plain text. Formatted bodies and attachments are skipped."
            )))
            .child(small("The database opens read-only. Imported history stays in memory until you quit."))
            .child(row().gap_2().justify_end().child(cancel).child(submit))
    }

    fn settings_panel(&self, cx: &Context<Self>) -> Div {
        let mut body = column().gap_3().child(small(
            "Everything stays on this Mac. History, counts and contact photos stay in memory. Only local labels and exclusions are saved."
        ));
        if let Some(lib) = &self.library {
            let mut source = card()
                .child(subheading("Imported source"))
                .child(lib.source.name());
            if let Source::Database(path) = &lib.source {
                source = source.child(small(path.to_string_lossy().to_string()));
            } else {
                source = source.child(small("Sample data is generated locally."));
            }
            body = body.child(source);
        }
        let contacts_text = if self.sample() {
            "Sample data uses generated names. Import Messages to use Contacts."
        } else if self.library.is_none() {
            "Import Messages to match addresses with Contacts."
        } else {
            match self.access {
                Access::Authorized => "Names and photos refresh on import.",
                Access::Denied => {
                    "Access is denied. Allow Recount in Contacts settings to match addresses."
                }
                Access::Restricted => "Contacts access is restricted on this Mac.",
                Access::NotDetermined => {
                    "Allow Contacts to match phone numbers and email addresses with names and photos."
                }
            }
        };
        body = body.child(
            card()
                .child(subheading("Contact names & photos"))
                .child(small(contacts_text))
                .child(row().child(self.contacts_button(cx)))
                .when_some(self.contact_feedback.clone(), |el, text| {
                    el.child(small(text))
                }),
        );
        let emoji = if self.sample() {
            "Generated emoji counts are included in sample data."
        } else if self
            .library
            .as_ref()
            .is_some_and(|l| l.data.emoji_analysis_enabled)
        {
            "Enabled for this import. Reimport with emoji analysis off to clear its counts."
        } else {
            "Off. Enable emoji analysis when importing to see rankings."
        };
        body = body.child(card().child(subheading("Text analysis")).child(small(emoji))
            .child(small("Word counts run on request in a conversation. Each count includes its coverage of available plain text.")));
        let mut definitions = card().child(
            row()
                .justify_between()
                .child(subheading("How statistics are counted"))
                .child(
                    button(
                        "counting-details",
                        if self.definitions { "Hide" } else { "Show" },
                    )
                    .on_click(cx.listener(|app, _, _, cx| {
                        app.definitions = !app.definitions;
                        cx.notify();
                    })),
                ),
        );
        if self.definitions {
            for (title, text) in [
                (
                    "Messages",
                    "One sent or received message counts once, including attachment-only messages. Reactions, edits and system events have separate counts. Edits use the latest available edit time.",
                ),
                (
                    "People & groups",
                    "People includes direct conversations. Excluding someone removes their direct messages. Their group messages still count.",
                ),
                (
                    "Activity",
                    "An active day has at least one included message. A two-way day has a message in both directions.",
                ),
                (
                    "Monthly leaders",
                    "Leaders combine sent and received direct messages for each person. Ties are included. Partial months use only selected dates.",
                ),
                (
                    "Emojis",
                    "Each occurrence counts, including repeats. Joined emojis, flags and skin tones stay intact. Formatted bodies and event records are skipped.",
                ),
                (
                    "Comparisons",
                    "This year compares the same dates last year. Last year and Past 12 months compare the preceding year. Custom compares the same number of preceding days. A comparison needs earlier local history.",
                ),
                (
                    "History",
                    "First and latest dates describe the imported local history. Deletions and iCloud storage can leave gaps.",
                ),
            ] {
                definitions = definitions.child(
                    column()
                        .gap_1()
                        .child(div().font_weight(FontWeight::MEDIUM).child(title))
                        .child(small(text)),
                );
            }
            definitions =
                definitions.child(small(format!("Session time zone · {}", self.timezone)));
        }
        body = body.child(definitions);
        let notes = self.notes();
        if !notes.is_empty() {
            body = body.child(
                card()
                    .child(subheading("Import notes"))
                    .children(notes.into_iter().map(|note| small(note.to_owned()))),
            );
        }
        if !self.prefs.groups.is_empty() || !self.prefs.people.is_empty() {
            let mut excluded = card().child(subheading("Excluded from statistics"));
            let mut entries: Vec<_> = self
                .prefs
                .people
                .iter()
                .cloned()
                .map(Scope::Person)
                .chain(self.prefs.groups.iter().cloned().map(Scope::Group))
                .map(|scope| {
                    let label = self
                        .scope_name(&scope)
                        .or_else(|| self.prefs.label(&scope).cloned())
                        .unwrap_or_else(|| match &scope {
                            Scope::Person(id) | Scope::Group(id) => id.clone(),
                            Scope::All => String::new(),
                        });
                    (label, scope)
                })
                .collect();
            entries.sort_by(|a, b| a.0.cmp(&b.0));
            for (i, (label, scope)) in entries.into_iter().enumerate() {
                excluded = excluded.child(row().gap_2().child(div().flex_1().child(label)).child(
                    button(("restore", i), "Include").on_click(cx.listener(
                        move |app, _, w, cx| app.toggle_exclusion(scope.clone(), false, w, cx),
                    )),
                ));
            }
            body = body.child(excluded);
        }
        body.child(
            row().py_2().justify_end().child(
                button("forget-prompt", "Forget all data…")
                    .danger()
                    .on_click(cx.listener(|app, _, _, cx| {
                        app.panel = Some(Panel::Forget);
                        cx.notify();
                    })),
            ),
        )
    }

    fn date_panel(&self, cx: &Context<Self>) -> Div {
        let start = self.dates[0].read(cx).date().start();
        let end = self.dates[1].read(cx).date().start();
        card()
            .child(
                row()
                    .gap_4()
                    .child(
                        column()
                            .flex_1()
                            .gap_2()
                            .child(small("From"))
                            .child(DatePicker::new(&self.dates[0])),
                    )
                    .child(
                        column()
                            .flex_1()
                            .gap_2()
                            .child(small("Through"))
                            .child(DatePicker::new(&self.dates[1])),
                    ),
            )
            .child(small(format!("Includes both dates in {}.", self.timezone)))
            .child(
                row().justify_end().child(
                    primary("apply-period", "Apply", cx)
                        .disabled(start.zip(end).is_none_or(|(a, b)| b < a))
                        .on_click(cx.listener(|app, _, w, cx| {
                            if let (Some(a), Some(b)) = (
                                app.dates[0].read(cx).date().start(),
                                app.dates[1].read(cx).date().start(),
                            ) && a <= b
                            {
                                app.custom = (a, b);
                                app.preset = DatePreset::Custom;
                                app.dismiss(w, cx);
                                app.refresh_stats(w, cx);
                            }
                        })),
                ),
            )
    }

    pub fn panel_view(&self, panel: Panel, cx: &Context<Self>) -> Div {
        let (title, content) = match panel {
            Panel::Import => ("Import Messages", self.import_panel(cx)),
            Panel::Settings => ("Privacy & data", self.settings_panel(cx)),
            Panel::Notes => (
                "Import notes",
                card().children(self.notes().into_iter().map(|n| small(n.to_owned()))),
            ),
            Panel::Dates => ("Custom date range", self.date_panel(cx)),
            Panel::Label => {
                let save = primary("save-label", "Save", cx)
                    .on_click(cx.listener(|app, _, w, cx| app.save_label(w, cx)));
                let form = card()
                    .child(Input::new(&self.label_input).aria_label("Local label"))
                    .child(small("Leave blank to use the original name."))
                    .child(row().justify_end().child(save));
                ("Local label", form)
            }
            Panel::Forget => {
                let cancel = button("keep-data", "Cancel")
                    .on_click(cx.listener(|app, _, w, cx| app.dismiss(w, cx)));
                let forget = button("confirm-forget", "Forget all data")
                    .danger()
                    .on_click(cx.listener(|app, _, w, cx| app.forget(w, cx)));
                let form = card()
                    .child(small("Clear imported history, contact photos, local labels and exclusions from Recount."))
                    .child(row().gap_2().justify_end().child(cancel).child(forget));
                ("Forget all Recount data?", form)
            }
        };
        let contents = column()
            .w_full()
            .max_w(px(650.))
            .gap_5()
            .px_6()
            .pt_4()
            .pb_8()
            .child(
                row().gap_2().justify_between().child(heading(title)).child(
                    icon_button("close-panel", "Close", IconName::Close)
                        .on_click(cx.listener(|app, _, w, cx| app.dismiss(w, cx))),
                ),
            )
            .child(content);
        column()
            .size_full()
            .child(
                div()
                    .w_full()
                    .h(px(44.))
                    .flex_shrink_0()
                    .window_control_area(WindowControlArea::Drag),
            )
            .child(
                div()
                    .id("panel-body")
                    .flex_1()
                    .min_h_0()
                    .overflow_y_scrollbar()
                    .child(row().justify_center().items_start().child(contents)),
            )
    }

    pub fn word_panel(&self, cx: &Context<Self>) -> Div {
        let locked = self.sample() || self.importing.is_some() || self.calculation.is_some();
        let mut panel = card().gap_2().child(subheading("Word count"));
        if self.sample() {
            return panel.child(small(
                "Import Messages to count words. Sample data has no message text.",
            ));
        }
        panel = panel.child(
            row()
                .gap_2()
                .child(
                    div().flex_1().child(
                        Input::new(&self.browser().word_input)
                            .aria_label("Word to count")
                            .disabled(locked),
                    ),
                )
                .child(
                    button("count-word", "Count")
                        .disabled(
                            locked || self.browser().word_input.read(cx).value().trim().is_empty(),
                        )
                        .on_click(cx.listener(|app, _, _, cx| app.submit_word(cx))),
                )
                .when(self.searching.is_some(), |el| {
                    el.child(button("cancel-word", "Cancel").on_click(cx.listener(
                        |app, _, _, cx| {
                            app.reset_word(false);
                            cx.notify();
                        },
                    )))
                }),
        );
        if let Some(result) = &self.word_result {
            match result {
                Ok(r) => {
                    panel = panel
                        .child(div().font_weight(FontWeight::SEMIBOLD).child(text!(format!(
                            "“{}” · {} occurrences in {} messages",
                            r.word,
                            number(r.total_occurrences()),
                            number(r.matching_messages)
                        ))))
                        .child(small(format!(
                            "{} sent · {} received · {} of {} messages searchable",
                            number(r.sent_occurrences),
                            number(r.received_occurrences),
                            number(r.searched_messages),
                            number(r.total_messages)
                        )));
                    if r.unavailable_messages() > 0 {
                        panel = panel.child(small("Some messages have no searchable plain text."));
                    }
                }
                Err(err) => panel = panel.child(small(err.clone())),
            }
        } else {
            panel = panel.child(small(if self.searching.is_some() {
                "Counting…"
            } else {
                "Matches whole words in available plain text, ignoring case."
            }));
        }
        panel
    }
}
