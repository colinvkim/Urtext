# Validation

The last full run passed 72 core tests and 106 app tests on December 19, 2026, with macOS 27.3 and Swift 6.4.4.

## Automated tests

`swift test` runs the Swift Testing suites in two targets.

`Tests/RecountCoreTests` covers the importer, the statistics, conversations and reply times, emoji extraction, and word counts. Importer and word-count tests build small synthetic `chat.db` files in a temporary folder. They cover attachment-only and multipart messages, repeated GUIDs and chat joins, direct and group separation, reactions, edits, group events, unknown event codes, poll updates, unsent rows, invalid dates, older schemas with missing columns, read-only files and folders, committed WAL records, and the authorizer's rules for message text and writes.

`Tests/RecountAppTests` covers app state with injected fakes. It tests onboarding and the Messages folder picker, SQLite access check and Settings fallback, navigation and cached statistics, hiding and undo, names you set, Contacts matching and photos, the **Count emoji** setting, word-count requests, chart dates, and **Forget All Data**. Tests that touch preferences use their own suite.

No test reads your Messages database, your Contacts, or your preferences. Contacts results come from injected fakes.

`Scripts/build-app.sh` checks the signed bundle with `codesign --verify --deep --strict`.

## Manual checks

Tests can't cover these, so check them by hand on a build from `Scripts/build-app.sh`:

- With a build that can’t read Messages, use **Get Started › Continue…**. Check that the picker opens in Messages with **Allow Access** enabled. Cancel, retry and click **Allow Access** without selecting anything inside. Verify that **Messages on this Mac** loads and quit and relaunch to check access again.
- On macOS 27.3 or later, confirm the fallback opens **Files & Folders**, including the helper’s app and folder paths. On earlier systems check the Full Disk Access link and draggable icon. In a debug build, `-RecountOnboardingStep messagesAccessSettings` previews the fallback without polling or importing.
- The Contacts prompt, and names and photos from a real address book.
- VoiceOver across the onboarding, the three sections, and Settings.
- Layout at the minimum window size of 760 by 540 points.

On macOS 27.3 build 26C62, the development-signed app passed the picker, cancellation, import and relaunch checks with Full Disk Access off. The picker grant did not list Recount in Files & Folders. Turning off Full Disk Access alone may therefore be insufficient to simulate a fresh install. Use a separate test identity or account for a first-run test.

See [Parsing](Parsing.md) for the limits of Apple's undocumented database schema.
