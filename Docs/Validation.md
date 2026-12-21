# Validation

## Automated tests

⌘U in Xcode and `swift test` run the same two suites:

- `Tests/UrtextCoreTests` covers the importer, statistics, emoji, and word counts. Tests that need a database build a small synthetic `chat.db` in a temporary folder.
- `Tests/UrtextAppTests` covers app state: onboarding, navigation, hiding, custom names, Contacts matching, and **Forget All Data**.

No test reads your Messages database, your Contacts, or your preferences. Contacts results are faked, and preferences go in a separate suite.

## Manual checks

Check these by hand on a signed build from Xcode or `xcodebuild`:

- **Folder picker.** With a build that can’t read Messages, choose **Get Started › Continue…**. The picker should open in Messages with **Allow Access** enabled. Cancel, try again, and click **Allow Access** without selecting anything. Check that **Messages on this Mac** loads, and that access survives a relaunch.
- **Settings fallback.** On macOS 27.3 or later, it should open **Files & Folders**, and the helper should show the app and folder paths. On earlier versions, check the Full Disk Access link and draggable icon. In a debug build, `-UrtextOnboardingStep messagesAccessSettings` previews the fallback without polling or importing.
- **Contacts.** Check the prompt, and names and photos from a real address book.
- **VoiceOver** across onboarding, the three sections, and Settings.
- **Layout** at the minimum window size of 760 by 540 points.

To test a first run, use a separate test identity or account. Turning off Full Disk Access may not be enough, because access granted through the picker can remain without appearing in **Files & Folders**.

The folder picker checks last passed on macOS 27.3 (26C62), with a development-signed build and Full Disk Access off.
