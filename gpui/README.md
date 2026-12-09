# Recount for macOS

Explore your Messages history with a native GPUI dashboard. Open **Overview** for activity and comparisons, **People** for direct conversations, or **Groups** for participant counts.

## Build and run

Use a Mac with Rust and the Xcode development tools. The app targets macOS 14 and later. The release build was tested on Apple Silicon with Rust 1.97.1.

Build the app and open the demo from the repository root.

```sh
cd gpui
./scripts/build-app.sh
open dist/Recount.app --args --demo
```

The demo opens with generated conversations. To see the welcome screen, launch the app without `--demo`. The build script signs the app locally. Its bundle identifier, `dev.recount.gpui`, lets macOS distinguish it from the Swift version.

## Import Messages

Choose **Import Messages** to open the Messages database on this Mac or select a database copy. For the local database, macOS may require Full Disk Access for the GPUI app. Quit and reopen Recount after granting access. For a copy of an active database, use a consistent SQLite backup or keep its matching WAL and SHM files alongside it.

Recount opens the database read-only and keeps imported history in memory. Enable emoji analysis during import to count emoji in available plain text. Word counts read text on demand within the selected conversation and dates. Both report coverage. **Refresh Messages** picks up new records.

Contacts access is optional. Enable it in **People** or **Settings** to match addresses with local names and photos. You can also label people and groups yourself. Recount reads existing Swift labels and exclusions until its first preference save. It then uses `~/Library/Application Support/Recount GPUI/preferences.json`. Sample labels and exclusions last for the session. **Forget all data** clears the GPUI app's saved preferences.

## Keyboard shortcuts

| Action | Shortcut |
| --- | --- |
| Overview, People, Groups | ⌘1, ⌘2, ⌘3 |
| Search people or groups | ⌘F |
| Open the selected conversation | Return |
| Return to the list | ⌘[ |
| Import or refresh Messages | ⌘O, ⌘R |
| Open Settings | ⌘, |

Click a date in the activity calendar. Move by day with Up and Down or by week with Left and Right.

## Run the checks

Run these commands from this folder. The last command compiles the original Swift statistics engine and compares its reports with Rust across the sample conversations, date presets, and exclusions.

```sh
cargo fmt --all -- --check
cargo clippy --locked --all-targets -- -D warnings
cargo test --locked
cargo test --locked --test report_parity -- --ignored
```

The database and GPUI workflow tests use synthetic input. The application uses Rust for the UI, reports, and SQLite import. A small Objective-C bridge calls the macOS Contacts framework.
