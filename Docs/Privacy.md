# Privacy in Recount

Recount runs entirely on your Mac. There is no server, account, telemetry, advertising SDK, upload, or network client in the app.

## Messages

Importing reads the database you select, or your local `~/Library/Messages/chat.db`, through a read-only SQLite connection. Recount reads message identifiers, timestamps, direction, conversation membership, participant addresses, service types, and event flags to compute statistics. By default, it does not read message bodies. It never decodes attachments, sends messages, or edits the source database.

The optional **Analyze emojis in message text** import setting allows reading the plain `message.text` field for emoji counting. Text is processed locally and discarded after each record; only per-message emoji counts are retained in the dataset. Formatted bodies, subjects, payloads, attachment content, and edit-history blobs remain unread. The setting is off by default, and coverage is displayed because formatted-body-only messages cannot be analyzed. Refresh uses the choice from the last successful import. Cancelling or failing an import does not change that choice; sample emoji data does not enable text analysis for real imports. Reimport with the setting off or choose **Forget All Data** to release the emoji counts.

**Word count** reads available plain `message.text` only after you submit a word in a conversation. It reopens the imported source read-only and searches the included original messages for that person or group during the selected dates. Only the query and aggregate counts stay in memory; text is discarded after each message. No search history is written to preferences or disk. This action does not enable emoji analysis. Formatted bodies, subjects, payloads, attachments, and edit history remain unread. Each result reports text coverage; unavailable or removed records are not treated as searched messages. Cancellation, clearing data, and changing the source abandon pending searches. Sample data does not read or search a real database.

The imported records and calculated statistics stay in memory for the current session. Recount does not create a copy of your Messages database or save a statistics archive. Quit the app to release the imported dataset. Reimporting is explicit; Recount does not watch Messages in the background.

macOS protects the local Messages database through Full Disk Access. On launch Recount tries to open the database for reading. If macOS refuses, onboarding explains the permission and opens the relevant System Settings page. While that step is on screen, Recount retries the open once a second so it can continue when access appears. Granting permission allows Recount to read the database; it does not change its read-only importer. You can instead select a database copy you already have access to. Once access exists, Recount reads Messages each time it launches. Emoji analysis stays off for that read.

## Names and preferences

Contacts access is optional and requested only when you choose **Enable Contacts**. Once authorized, Recount refreshes names and photos automatically on import and when you return after granting access in System Settings, without prompting again. It queries Contacts locally using imported phone numbers and email addresses, fetching contact identifiers, name-formatting fields, phone numbers, email addresses, and thumbnail images. Fetched contact records are released after the lookup; resolved names and thumbnails remain in memory for the session. Photos are not written to disk. Declining permission leaves the app usable with addresses and locally assigned labels. Ambiguous matches receive neither an arbitrary contact name nor a photo. Missing or unreadable photos use initials or a person icon instead.

Local person and group labels and exclusion choices are saved in the app's local preferences so they survive relaunch. These preferences may contain participant identifiers, contact labels, group labels, and conversation identifiers. **Forget All Data** clears the imported dataset, resolved names and photos, saved labels, and exclusions from Recount. It does not change Messages or Contacts.

## Statistics and available history

Message content is unnecessary for message totals, automatic highlights, and monthly leaders. Highlights use local templates and computed statistics, without AI. The importer distinguishes actual messages from reactions, edit events, and system events using available database metadata. Attachment-only messages are included without opening attachments. Multipart content does not create multiple messages merely because it has several parts. Optional emoji counts are separate from message totals and exclude reactions, system events, and separate edit events.

Only locally available records are included. Messages stored only in iCloud may be missing, so **First available message** describes the imported history. Messages databases are an Apple implementation detail and can change between macOS versions; import warnings call out unsupported or incomplete data when detected.

Generated demo data contains fictional people and conversations. It can be explored without accessing Messages or Contacts.
