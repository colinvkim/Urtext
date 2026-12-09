# Recount

A small, native macOS app for exploring your Messages statistics. Built with SwiftUI, Swift Charts, and a local SQLite reader. No accounts, servers, analytics, or network dependencies.

## Build and run

Requires macOS 14 or later and Xcode 16 or later with Swift 6. `rtk` is used to keep build and test output concise.

```sh
Scripts/build-app.sh
open build/Recount.app
```

The script builds the release executable, assembles `build/Recount.app`, and signs it locally with an ad-hoc identity. The app bundle contains the icon and the Contacts permission explanation. Launch this bundle when using real Messages or Contacts data. An unsigned Swift Package executable is useful for compilation, but is not the recommended way to run the app with macOS privacy permissions.

Edit `Resources/App.xcconfig` to change the app name, bundle identifier, version (`MARKETING_VERSION`), or build number (`CURRENT_PROJECT_VERSION`). Both Xcode configurations inherit this file, and the bundling script reads Xcode's resolved settings to fill in `Resources/Info.plist` before signing. Keep those values in the xcconfig rather than adding target-level overrides in Xcode. The SwiftPM executable product remains named `Recount`; the script packages it under the configured app and executable names.

For Xcode, open `Recount.xcodeproj`, select the **Recount** scheme and **My Mac**, then run. This is the native app scheme. The workspace disables automatic scheme creation to keep the package executable and library schemes out of the picker. The project automatically includes Swift files in `Sources/RecountApp` and links `RecountCore` from the local package. No external packages need downloading. Run the package tests with `rtk swift test`.

```sh
rtk swift test
rtk xcodebuild -project Recount.xcodeproj -scheme Recount \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath build/Xcode build
```

For a stable permission entry, keep the app in one location, such as `/Applications/Recount.app`. Development builds are ad-hoc signed; rebuilding or moving them can require granting permissions again. Distribution would require Developer ID signing and notarization.

## Try it

Choose **Try with Sample Data** on the welcome screen to explore the complete interface with generated data. Sample data is clearly identified and never reads Messages or Contacts.

To explore your own data, choose **Get Started**. macOS protects the local Messages database, so Recount walks you through Full Disk Access: it opens the pane in System Settings and gives you its icon to drag into the list. Recount continues by itself once it can read the database. If macOS asks, or nothing happens, choose **Reopen Recount**. On later launches Recount reads Messages right away. On a Mac with no Messages history, Recount offers to open a database copy instead. From inside the app, **Import Messages** (⌘O) reads Messages again or opens a database copy.

If you make a copy of `chat.db`, keep its `chat.db-wal` and `chat.db-shm` files alongside it when they exist. A SQLite backup made with SQLite's backup facilities is preferable to independently copying files while Messages is writing to them. Recount opens its source read-only and does not repair or modify it.

Contacts access is optional. You can keep phone numbers and email addresses, or set your own local person and group labels. Choose **Enable Contacts** in People or Settings to show names and saved photos. They refresh automatically on import and when you return after granting Contacts access in System Settings; **Refresh names & photos** in Settings also refreshes them. Lookups fetch contact identifiers, name-formatting fields, phone numbers, email addresses, and photo thumbnails locally. Names and photos stay in memory until you quit. Phone matching uses macOS's best-effort support for differing country-code representations. Addresses matching multiple contact cards remain unresolved, with a summary in Settings. Missing photos use initials or a person icon. Reimport to refresh statistics after new messages arrive; there is no background monitoring.

The import dialog separates the local library from database copies. You can cancel a database read and keep the currently loaded data. The sidebar identifies the source. Reading and calculation progress appear below the report. Import notes appear in a dismissible summary and remain accessible from the status bar.

## Three places to explore

- **Overview:** headline counts, automatic highlights, activity chart or calendar heatmap, top direct contacts, monthly direct-contact leaders, emoji rankings, active days, busiest day, patterns, direct/group split, and a comparison with the previous period.
- **People:** searchable direct conversations, with sortable column headers, conversation details, emoji rankings, and activity that adapts to the selected date range.
- **Groups:** separate group rankings, search by title or participant, local group labels, activity history, and messages by participant, including you.

One date selector controls the statistics: This year, Last year, Past 12 months, All time, or Custom. Date boundaries use one Gregorian calendar and the Mac's timezone captured when Recount starts. Last year is the previous calendar year; Past 12 months is a rolling window.

Switch sections with the Overview, People, and Groups destinations in the sidebar or **⌘1–⌘3**. Each section remembers its search, selection, sorting, scroll position, and open conversation. Switching sections reuses the loaded statistics. Click a table row to select it; double-click or press **Return** to open its details. Use **Back** or **⌘[** to return to the list, and the toolbar search field or **⌘F** to search People or Groups. Starting a search from a detail view returns to its list. **⌘R** imports new messages from the current source and refreshes the statistics.

Hover over activity bars, daily calendar squares, hourly and weekday patterns, top people, participant bars, or the direct/group split to see exact counts. Calendar squares and the main activity chart also show sent and received totals.

The calendar has month labels, a year selector, and a **Latest** shortcut. Click a day, then use Up/Down to move by day or Left/Right to move by week; the selected date and counts stay visible. Click a period comparison beneath Total messages to see its previous dates and count. Search headers show the matched count, and excluding or restoring a person or group offers immediate **Undo**.

Tables fill the window, and statistics panels rearrange as the window narrows. Recount uses one main window.

Actual messages, including attachment-only messages, count once. Reactions, edit events, and system events are separate from message totals. People rankings include direct conversations only. An active day has at least one included message; days when both sides sent something are measured separately. Excluding a person affects their direct conversations; excluding a group affects that group.

Highlights use templates filled with computed statistics, with no AI or network requests. Monthly leaders combine sent and received direct messages across each person's conversations, show ties and empty months, and follow the selected dates and exclusions. Partial months count only the selected dates.

Open a person or group and use **Word count** to find how often a word appears during the selected dates. Enter a word and choose **Count** or press **Return**. Results show total occurrences, matching messages, and your sent/received counts. Matches ignore capitalization and use whole words, so `hello` does not match `shellow` or `hello123`; contractions and hyphenated words count as one word. Each repeated use counts separately. Searches read available plain text from the imported database locally, discard it after counting, and follow exclusions. Formatted-body-only messages and attachments aren’t searched, so results report coverage and may be incomplete. Counts use the text currently available in the source; refresh Messages to include new records. Word searches are independent of the emoji import option and are unavailable in sample data.

**Analyze emojis in message text** is an optional import setting, off by default. It reads available plain text locally, keeps only emoji counts, and shows sent and received rankings separately in Overview and conversation details. Repeated emoji count separately; joined emoji, flags, and skin-tone variants stay intact. Reactions and separate edit events do not contribute. This first text-analysis pass does not decode formatted message bodies, so rankings may cover only part of your history; each panel reports how many messages were analyzed. Refresh preserves the last successful import's setting. Reimport with analysis off to remove loaded emoji counts. Sample data includes generated emoji statistics without enabling analysis of your own messages.

Local Messages data may contain iMessage, SMS, MMS, and RCS. The app reports available Messages history, which may be incomplete when older content is stored in iCloud. Dates are labeled **First available message** and **Latest available message** without assuming the local database contains your entire history.

## Structure

- `Sources/RecountCore`: normalized data models, read-only importer, date ranges, statistics, and generated demo data.
- `Sources/RecountApp`: native window, navigation, reusable statistics views, import flow, and optional Contacts names.
- `Tests/RecountCoreTests`: synthetic fixtures for parsing and statistics; tests do not access your Messages database.
- `Tests/RecountAppTests`: navigation, cached statistics, chart dates, contact names, sample-data isolation, and clearing pending work.
- `Resources`: shared app identity/version configuration, Info.plist template, optional Contacts entitlement, and app icon.
- `Scripts`: app bundling and reproducible icon source.

See [Privacy](Docs/Privacy.md) for the exact data handling model. The app has no App Sandbox entitlement because importing the protected Messages database uses Full Disk Access. It uses the hardened runtime and requests Contacts permission only when you choose to resolve names.

To regenerate the icon:

```sh
swift Scripts/generate-icon.swift
iconutil -c icns Resources/AppIcon.iconset -o Resources/AppIcon.icns
```
