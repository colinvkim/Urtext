# Validation

The last full run passed 48 core tests and 81 app tests on December 9, 2026, with macOS 27.2 and Swift 6.4.

## Automated tests

`swift test` runs the Swift Testing suites in two targets.

`Tests/RecountCoreTests` covers the importer, the statistics, conversations and reply times, emoji extraction, and word counts. Importer and word-count tests build small synthetic `chat.db` files in a temporary folder. They cover attachment-only and multipart messages, repeated GUIDs and chat joins, direct and group separation, reactions, edits, group events, unknown event codes, poll updates, unsent rows, invalid dates, older schemas with missing columns, read-only files and folders, committed WAL records, and the authorizer's rules for message text and writes.

`Tests/RecountAppTests` covers app state with injected fakes. It tests onboarding and the Full Disk Access check, navigation and cached statistics, hiding and undo, names you set, Contacts matching and photos, the **Count emoji** setting, word-count requests, chart dates, and **Forget All Data**. Tests that touch preferences use their own suite.

No test reads your Messages database, your Contacts, or your preferences. Contacts results come from injected fakes.

`Scripts/build-app.sh` checks the signed bundle with `codesign --verify --deep --strict`.

## Manual checks

Tests can't cover these, so check them by hand on a build from `Scripts/build-app.sh`:

- The Full Disk Access walkthrough, including dragging the icon into System Settings.
- The Contacts prompt, and names and photos from a real address book.
- VoiceOver across the onboarding, the three sections, and Settings.
- Layout at the minimum window size of 760 by 540 points.

An ad hoc build that is rebuilt or moved can lose its Full Disk Access and Contacts permissions. Grant them again before a manual pass.

See [Parsing](Parsing.md) for the limits of Apple's undocumented database schema.
