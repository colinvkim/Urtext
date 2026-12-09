use super::{DatePreset, PreferenceFile, Recount, Scope};
use chrono::{Datelike, Local, Months};
use gpui::prelude::*;
use gpui::{
    App, Bounds, ElementId, Entity, Modifiers, MouseButton, MouseDownEvent, MouseUpEvent, Pixels,
    Point, TestAppContext, VisualTestContext, WindowBounds, WindowOptions, px, size,
};
use gpui::{KeyDownEvent, KeyUpEvent, Keystroke, ScrollDelta, ScrollWheelEvent, point};
use gpui_base::test_support::{self, ElementSnapshot};
use rusqlite::Connection;
use tempfile::tempdir;

struct Ui {
    context: VisualTestContext,
    app: Entity<Recount>,
}

impl Ui {
    fn frame(&mut self) {
        self.context.run_until_parked();
        self.context.update(|window, cx| {
            window.refresh();
            window.draw(cx).clear(cx);
        });
    }

    fn element(&mut self, id: &str) -> ElementSnapshot {
        self.frame();
        self.context.update(|window, _| {
            test_support::find(window, &[], &ElementId::Name(id.to_owned().into())).unwrap_or_else(
                || {
                    panic!(
                        "Missing {id}. Controls: {}",
                        test_support::registered_paths(window)
                    )
                },
            )
        })
    }

    fn click(&mut self, id: &str) {
        for _ in 0..8 {
            let target = self.element(id).bounds().center();
            let viewport = self.context.update(|w, _| w.viewport_size());
            if target.y > px(4.) && target.y < viewport.height - px(4.) {
                self.click_at(target, 1);
                return;
            }
            let delta = if target.y < px(4.) { 420. } else { -420. };
            self.context.simulate_event(ScrollWheelEvent {
                position: point(viewport.width / 2., viewport.height / 2.),
                delta: ScrollDelta::Pixels(point(px(0.), px(delta))),
                ..Default::default()
            });
            self.frame();
        }
        panic!("Could not scroll to {id}");
    }

    fn click_at(&mut self, position: Point<Pixels>, count: usize) {
        self.context
            .simulate_mouse_move(position, None, Modifiers::default());
        self.context.simulate_event(MouseDownEvent {
            position,
            button: MouseButton::Left,
            click_count: count,
            modifiers: Modifiers::default(),
            first_mouse: false,
        });
        self.context.simulate_event(MouseUpEvent {
            position,
            button: MouseButton::Left,
            click_count: count,
            modifiers: Modifiers::default(),
        });
        self.frame();
    }

    fn click_label(&mut self, label: &str) {
        self.frame();
        let pos = self.context.update(|window, _| {
            test_support::snapshots(window)
                .iter()
                .find(|e| e.visible() && e.label() == Some(label))
                .unwrap_or_else(|| panic!("Missing {label}"))
                .bounds()
                .center()
        });
        self.click_at(pos, 1);
    }

    fn menu(&mut self, button: &str, label: &str) {
        self.click(button);
        self.click_label(label);
    }

    fn key(&mut self, key: &str) {
        for token in key.split_whitespace() {
            let keystroke = Keystroke::parse(token).unwrap();
            self.context.simulate_event(KeyDownEvent {
                keystroke: keystroke.clone(),
                is_held: false,
                prefer_character_input: false,
            });
            self.context.simulate_event(KeyUpEvent { keystroke });
        }
        self.frame();
    }

    fn type_text(&mut self, text: &str) {
        self.context.simulate_input(text);
        self.frame();
    }

    fn read<T>(&mut self, f: impl FnOnce(&Recount, &App) -> T) -> T {
        self.context.update(|_, cx| f(self.app.read(cx), cx))
    }
}

#[gpui::test]
fn explore_sample_and_import_a_database(cx: &mut TestAppContext) {
    let folder = tempdir().unwrap();
    cx.update(|cx| {
        gpui_kit::init(cx);
        crate::bind_keys(cx);
        cx.set_reduce_motion(true);
    });
    let (window, app) = cx.update(|cx| {
        let options = WindowOptions {
            window_bounds: Some(WindowBounds::Windowed(Bounds {
                origin: Point::default(),
                size: size(px(1180.), px(900.)),
            })),
            ..Default::default()
        };
        gpui_kit::open_window(options, cx, |window, cx| {
            cx.new(|cx| {
                let mut app = Recount::new(true, window, cx);
                app.preference_file = PreferenceFile::new(folder.path());
                app
            })
        })
        .unwrap()
    });
    let mut ui = Ui {
        context: VisualTestContext::from_window(window, cx),
        app,
    };
    ui.frame();
    assert!(ui.read(|a, _| a.sample()));
    ui.menu("date-range", "Custom");
    let first_picker: ElementId =
        ui.read(|app, _| ("date-picker", app.dates[0].entity_id()).into());
    let picker = ui.context.update(|w, _| {
        test_support::find(w, &[], &first_picker)
            .unwrap()
            .bounds()
            .center()
    });
    ui.click_at(picker, 1);
    let today = Local::now().date_naive();
    let start = (today - Months::new(1)).with_day(1).unwrap();
    ui.click_label(&start.to_string());
    ui.click("apply-period");
    assert_eq!(
        ui.read(|a, _| a.range.map(|r| (r.start, r.end))),
        Some((start, today.succ_opt().unwrap()))
    );
    ui.menu("date-range", "All time");
    assert!(ui.read(|a, _| a.preset == DatePreset::AllTime));
    ui.key("cmd-2");
    ui.key("cmd-f");
    ui.type_text("Maya");
    let first_row = point(px(460.), px(210.));
    ui.click_at(first_row, 1);
    assert!(ui.read(|a, _| a.scope() == Scope::All && a.people_browser.selected.is_some()));
    ui.key("enter");
    assert_eq!(
        ui.read(|a, _| a.scope_name(&a.scope())),
        Some("Maya Chen".into())
    );

    ui.key("cmd-[");
    ui.click_at(first_row, 2);
    assert_eq!(
        ui.read(|a, _| a.scope_name(&a.scope())),
        Some("Maya Chen".into())
    );
    ui.menu("conversation-options", "Set local label…");
    ui.type_text("Sample Alias");
    ui.key("enter");
    assert_eq!(
        ui.read(|a, _| a.scope_name(&a.scope())),
        Some("Sample Alias".into())
    );
    ui.menu(
        "conversation-options",
        "Exclude direct messages from statistics",
    );
    assert!(ui.read(|a, _| a.prefs.is_excluded(&a.scope())));
    ui.click("undo-exclusion");
    assert!(!ui.read(|a, _| a.prefs.is_excluded(&a.scope())));
    ui.key("cmd-3");
    ui.key("cmd-f");
    ui.type_text("Sample Alias");
    ui.key("enter");
    assert!(ui.read(|a, _| matches!(a.scope(), Scope::Group(_))));
    ui.key("cmd-2");
    assert_eq!(
        ui.read(|a, _| a.scope_name(&a.scope())),
        Some("Sample Alias".into())
    );

    let path = folder.path().join("chat.db");
    let db = Connection::open(&path).unwrap();
    db.execute_batch("
        CREATE TABLE handle(id TEXT);
        CREATE TABLE chat(style INTEGER, chat_identifier TEXT);
        CREATE TABLE chat_handle_join(chat_id INTEGER, handle_id INTEGER);
        CREATE TABLE chat_message_join(chat_id INTEGER, message_id INTEGER);
        CREATE TABLE message(guid TEXT, date INTEGER, is_from_me INTEGER, handle_id INTEGER, text TEXT);
        INSERT INTO handle VALUES ('Synthetic Member');
        INSERT INTO chat VALUES (45, 'fixture');
        INSERT INTO chat_handle_join VALUES (1,1);
        INSERT INTO message VALUES ('first', 725850000, 0, 1, 'hello hello 🙂'), ('second', 725850010, 1, 1, 'Hello!');
        INSERT INTO chat_message_join VALUES (1, 1), (1, 2);
    ").unwrap();
    drop(db);
    ui.key("cmd-o");
    ui.click("import-copy");
    assert_eq!(ui.element("emoji-import").checked(), Some(false));
    ui.click("emoji-import");
    ui.click("begin-import");
    cx.simulate_path_prompt_response(|opts| {
        assert!(opts.files && !opts.multiple && !opts.directories);
        Some(vec![path.clone()])
    });
    ui.frame();
    assert!(ui.read(|a, _| a.real() && a.library.as_ref().unwrap().data.emoji_analysis_enabled));
    ui.key("cmd-2");
    ui.key("down enter");
    assert_eq!(
        ui.read(|a, _| a.scope_name(&a.scope())),
        Some("Synthetic Member".into())
    );
    let word = ui.context.update(|window, _| {
        test_support::snapshots(window)
            .into_iter()
            .find(|e| e.label() == Some("Word to count"))
            .expect("Word to count field")
            .bounds()
            .center()
    });
    ui.click_at(word, 1);
    ui.type_text("hello");
    assert_eq!(
        ui.read(|a, cx| a.browser().word_input.read(cx).value().to_string()),
        "hello"
    );
    ui.key("enter");
    assert_eq!(
        ui.read(|a, _| {
            let r = a.word_result.as_ref().unwrap().as_ref().unwrap();
            (
                r.total_occurrences(),
                r.sent_occurrences,
                r.received_occurrences,
                r.matching_messages,
                r.searched_messages,
            )
        }),
        (3, 1, 2, 2, 2)
    );
    ui.key("cmd-1");
    ui.key("cmd-2");
    assert_eq!(
        ui.read(|a, cx| a.browser().word_input.read(cx).value().to_string()),
        "hello"
    );
    assert_eq!(
        ui.read(|a, _| a
            .word_result
            .as_ref()
            .unwrap()
            .as_ref()
            .unwrap()
            .total_occurrences()),
        3
    );
    ui.menu("conversation-options", "Set local label…");
    ui.type_text("My fixture");
    ui.click("save-label");
    assert!(
        PreferenceFile::new(folder.path())
            .load()
            .unwrap()
            .labels
            .values()
            .any(|s| s == "My fixture")
    );

    ui.key("cmd-,");
    ui.click("forget-prompt");
    ui.click("keep-data");
    assert!(ui.read(|a, _| a.real()));
    ui.click("forget-prompt");
    ui.click("confirm-forget");
    assert!(ui.element("welcome-sample").visible());
    assert!(
        PreferenceFile::new(folder.path())
            .load()
            .unwrap()
            .labels
            .is_empty()
    );
    let db =
        Connection::open_with_flags(&path, rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY).unwrap();
    assert_eq!(
        db.query_row("SELECT COUNT(*) FROM message", [], |r| r.get::<_, i64>(0))
            .unwrap(),
        2
    );
}
