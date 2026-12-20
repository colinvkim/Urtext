# Recount

Recount is a Mac app that shows who you text, when, and how that changes over time. It reads the Messages database on your Mac and sends nothing off it.

## Build and run

You need macOS 26 and Xcode 27 or later.

```sh
xcodebuild -project Recount.xcodeproj -scheme Recount -configuration Release -derivedDataPath build/DerivedData build
open build/DerivedData/Build/Products/Release/Recount.app
```

Release builds run on Apple silicon and Intel. Debug builds are only for the Mac that builds them. Both are signed with the development team's Apple Development certificate, so macOS can recognize Recount across builds. Without that certificate, add `CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=` to the command to sign ad hoc. You may then need to choose the folder and grant Contacts access again after each build.

To run from Xcode, open `Recount.xcodeproj`, choose the **Recount** scheme and **My Mac**, and run. To sign with your own team, change **Team** under Signing & Capabilities. The scheme’s Arguments tab includes the optional `-RecountOnboardingStep welcome` argument to preview the welcome screen. The app name, display name, category, copyright, Contacts message, bundle identifier, and version numbers live in `Resources/App.xcconfig`. Run the tests with ⌘U in Xcode or with `swift test`.

```sh
swift build
swift test
```

## Using Recount

If Recount can’t already read your history, click **Get Started** and **Continue…**. The picker opens in `~/Library/Messages`. Click **Allow Access** without selecting anything inside. Recount needs the folder because SQLite may also read `chat.db-wal` and `chat.db-shm` beside `chat.db`.

If the read still fails, Recount offers a System Settings guide. On macOS 27.3 or later, open **Privacy & Security › Files & Folders**, click ⓘ next to Recount (or add it with **+**), then enable Messages under **Access to Protected Folders**. If Messages is missing, click **+**, press ⇧⌘G, enter `~/Library/Messages`, press Return and click **Continue**. On older versions, the fallback is **Full Disk Access**. Recount continues when it can read the database.

If this Mac has no Messages history, Recount offers to open a database file. Before showing your messages for the first time, Recount asks whether to use Contacts for names and photos. If you copy `chat.db` from another Mac, copy its `chat.db-wal` and `chat.db-shm` files with it.

The sidebar has three sections, **Overview**, **People**, and **Groups**, on ⌘1 to ⌘3. Each keeps its own pages, and the back button or ⌘[ returns from one. Below them, **Top People** lists your five busiest people for the period. The search field at the top of the sidebar finds people and groups from any page, even ones without messages in the period, and says which member matched when a group’s name doesn’t. Press ⌘F, type a name, and press Return to open the top result. The sidebar footer names the data source and when it was read. The period menu in the toolbar sets the dates for every number. It offers This Year, Last Year, Past 12 Months, All Time, and a custom range.

- **Overview** has four parts. **Summary** has the total and its change from the previous period, sent and received, active days, messages per active day, the share of conversations you start, an activity chart or a calendar with a year menu, and highlights. **People** has top people, the people you talk to more or less, and the top person each month with their message count. **Habits** has a weekday by hour chart, reactions, and emoji, with a switch between everyone's and only the ones you sent. **All time** lists people you've drifted apart from, whatever the period. When the period has no messages, a **Show All Time** button replaces the empty charts.
- **People** and **Groups** are sortable tables with each total, the share you sent, and the last message. Double-click a row or press Return to open it. The context menu has **Open** and **Hide from Statistics**.
- A person or group page has its own totals and activity chart, who starts conversations, the longest streak, the busiest hour, reactions, a word count, and emoji with the same switch. A person's page also shows how long each of you usually takes to reply, and ends with an all-time history: when you started texting, every month since, and how starting and reply times changed by year. A group's page also shows who writes and a weekday by hour chart. When the period has no messages, the page gives the date of the last one and a **Show All Time** button instead.

Each section keeps its own stack of open pages, with a back button. On a person or group page, the ⋯ menu has **Rename…**, which sets a name shown only in Recount, and **Hide from Statistics**. With Contacts access, addresses on one contact card count as one person. That person's ⋯ menu has **Show Addresses Separately**. Edit › Undo reverses a hide. To restore someone later, open Settings, click **Manage…** next to **Hidden from statistics**, then click **Show**.

The File menu has **Import Messages** (⇧⌘I), **Open Database…** (⌘O), and **Refresh** (⌘R). Recount does not watch for new messages. Refresh reads the source again.

After you import a database, open **Settings** (⌘,) to enable Contacts or use **Refresh Names**. **Hidden from statistics** appears when you hide a person or group.

To repeat onboarding, click **Replay** next to **Onboarding** in Settings. Finishing it imports this Mac’s messages again.

To clear imported data and saved choices, click **Forget All Data…** next to **Privacy** in Settings.

**Help › How Recount Counts** opens a separate window with definitions and any notes from the last import.

## Docs

- [Parsing](Docs/Parsing.md) covers what counts as a message, how people and groups are formed, and the importer's limits.
- [Privacy](Docs/Privacy.md) covers what Recount reads, keeps, and saves, and how to forget it.
- [Validation](Docs/Validation.md) covers how the project is tested.

## Project layout

- `Sources/RecountCore` has the importer, statistics, and models.
- `Sources/RecountApp` has the SwiftUI app, onboarding, settings, and the Contacts lookup.
- `Sources/Recount` starts the app. Everything else is in libraries, so the tests can import it without launching Recount.
- `Tests/RecountCoreTests` and `Tests/RecountAppTests` hold the tests.
- `Resources` has the xcconfig, the entitlements, and `AppIcon.icon`.
- `Design/Icon Options` holds the other icon designs.

The icon is an Icon Composer file. Open `Resources/AppIcon.icon` in Icon Composer to edit it; the build compiles it with `actool`, so it gets the Liquid Glass, dark, clear, and tinted looks. To use another design, replace `Resources/AppIcon.icon` with one from `Design/Icon Options`.

## License

Recount is available under the [MIT License](LICENSE).
