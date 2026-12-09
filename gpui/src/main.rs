mod app;
mod lists;
mod panels;
mod preferences;
mod reports;
mod ui;
mod widgets;

use gpui::{prelude::*, *};
use gpui_component::{Theme, ThemeMode, input};
use recount::stats;

actions!(
    recount_app,
    [
        Quit,
        CloseWindow,
        Overview,
        People,
        Groups,
        Back,
        Find,
        Import,
        Refresh,
        Settings,
        Counting,
        Dismiss
    ]
);

fn main() {
    let demo = std::env::args().any(|arg| arg == "--demo");
    gpui_kit::application()
        .with_assets(gpui_kit::assets::Assets)
        .run(move |cx| {
            gpui_kit::init(cx);
            Theme::change(ThemeMode::Light, None, cx);
            bind_keys(cx);
            cx.on_action(|_: &Quit, cx| cx.quit());
            cx.on_window_closed(|cx, _| {
                if cx.windows().is_empty() {
                    cx.quit();
                }
            })
            .detach();
            cx.set_menus([
                Menu::new("Recount").items([
                    MenuItem::action("Settings…", Settings),
                    MenuItem::separator(),
                    MenuItem::action("Quit Recount", Quit),
                ]),
                Menu::new("File").items([
                    MenuItem::action("Import Messages…", Import),
                    MenuItem::action("Refresh Messages", Refresh),
                    MenuItem::separator(),
                    MenuItem::action("Close Window", CloseWindow),
                ]),
                Menu::new("Edit").items([
                    MenuItem::os_action("Undo", input::Undo, OsAction::Undo),
                    MenuItem::os_action("Redo", input::Redo, OsAction::Redo),
                    MenuItem::separator(),
                    MenuItem::os_action("Cut", input::Cut, OsAction::Cut),
                    MenuItem::os_action("Copy", input::Copy, OsAction::Copy),
                    MenuItem::os_action("Paste", input::Paste, OsAction::Paste),
                    MenuItem::os_action("Select All", input::SelectAll, OsAction::SelectAll),
                    MenuItem::separator(),
                    MenuItem::action("Find…", Find),
                ]),
                Menu::new("Navigate").items([
                    MenuItem::action("Overview", Overview),
                    MenuItem::action("People", People),
                    MenuItem::action("Groups", Groups),
                    MenuItem::separator(),
                    MenuItem::action("Back", Back),
                ]),
                Menu::new("Help")
                    .items([MenuItem::action("How Recount Counts Messages", Counting)]),
            ]);
            let bounds = Bounds::centered(None, size(px(1180.), px(800.)), cx);
            let options = WindowOptions {
                window_bounds: Some(WindowBounds::Windowed(bounds)),
                window_min_size: Some(size(px(720.), px(540.))),
                titlebar: Some(TitlebarOptions {
                    title: Some("Recount".into()),
                    appears_transparent: true,
                    traffic_light_position: Some(point(px(18.), px(17.))),
                }),
                ..Default::default()
            };
            gpui_kit::open_window(options, cx, |window, cx| {
                cx.new(|cx| app::Recount::new(demo, window, cx))
            })
            .expect("open Recount window");
            cx.activate(true);
        });
}

fn bind_keys(cx: &mut App) {
    cx.bind_keys([
        KeyBinding::new("cmd-q", Quit, None),
        KeyBinding::new("cmd-w", CloseWindow, None),
        KeyBinding::new("cmd-1", Overview, None),
        KeyBinding::new("cmd-2", People, None),
        KeyBinding::new("cmd-3", Groups, None),
        KeyBinding::new("cmd-[", Back, None),
        KeyBinding::new("cmd-f", Find, None),
        KeyBinding::new("cmd-o", Import, None),
        KeyBinding::new("cmd-r", Refresh, None),
        KeyBinding::new("cmd-,", Settings, None),
        KeyBinding::new("escape", Dismiss, Some("Recount")),
    ]);
}
