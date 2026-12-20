# Messages import and counting

## Reading the database

`MessagesImporter` opens `chat.db`, or the file you choose, with `SQLITE_OPEN_READONLY`. It turns on `PRAGMA query_only` and runs every query inside one read transaction, so the import sees one snapshot. That snapshot includes committed records still in the write-ahead log. Recount does not use SQLite's `immutable` option. It never writes the database or its WAL, and it makes no copy. SQLite may still use the `-shm` file to coordinate readers.

An SQLite authorizer is a second guard. It allows reads, transactions, and the `query_only` and `table_info` pragmas, and it denies everything else, including every write. It denies reads of any column named `text`, `subject`, `attributedBody`, `payload_data`, `message_summary_info`, or `filename`. The exceptions are `message.text` and `message.attributedBody`, which a connection may read during an app import or a word count.

Columns are discovered with `PRAGMA table_info`. A missing optional column reads as `NULL`. The importer never uses `SELECT *`, never joins attachments, and never reads edit history. It reads these fields:

- The `message` row ID, `guid`, `date`, `is_from_me`, `handle_id`, `associated_message_type`, `item_type`, `group_action_type`, `date_edited`, `date_retracted`, `is_system_message`, `is_service_message`, `balloon_bundle_id`, `associated_message_guid`, `is_sent`, `date_delivered`, and `associated_message_emoji`, plus `text` and `attributedBody` for emoji counts.
- `chat_message_join`, which links each message to its chats.
- The `handle` row ID and `id`, which holds the address.
- The `chat` row ID, `style`, `chat_identifier`, `display_name`, and `guid`.
- `chat_handle_join`, which lists each chat's members.
- `chat_lookup`, when present, which links one conversation's chat rows across services.

Import errors are fixed messages. They never include database contents or SQL values.

## Counting rules

- An included message has a valid date and a conversation. It stands for one original message you sent or received. Attachment-only, app, poll-creation, and multipart messages each count once. Attachments and body parts do not multiply the total.
- A message row joined to several chats counts once. Rows that repeat a GUID count once. A row without a GUID uses its row ID. If the `guid` column is missing, an import note says repeated rows can't be merged.
- Tapbacks, sticker reactions, custom emoji reactions, and their removals are reaction events. They never count as messages. `associated_message_type` 2000–2005 add the six classic tapbacks and 3000–3005 remove them. 2006 and 3006 add and remove an emoji reaction, whose emoji is in `associated_message_emoji`. 1000, 2007, and 3007 are stickers. `associated_message_guid` names the message reacted to. Recount drops its `p:<part>/` or `bp:` prefix to get that message's GUID.
- A reaction counts while it stands. A removal cancels the earlier reaction with the same sender, target, and tapback, even when the removal comes after the selected dates. A removal with no earlier match counts nothing, and the same tapback added again while it stands counts once. Whoever sent the target message is the person reacted to. On one real database, all but one of 6,942 reaction targets matched an imported message.
- Group membership and title changes, location-sharing notices, kept-audio notices, SharePlay, stopped transcript sharing, emergency location notices, poll votes and updates, and rows flagged as system or service messages are system events. An unrecognized event code also becomes a system event, with an import note.
- An edited message stays one message at its original date. A separate edit event records its latest edit date. Recount counts edited messages, not edit revisions.
- An outgoing row marked as neither sent nor delivered is skipped. Incoming rows, and older databases without send-status columns, are unaffected.
- **Undo Send.** Import notes separately count original messages with a valid `date_retracted` at or after the send date. Each message counts once, even when a duplicate row supplies the date. The note covers the whole import and separates your messages from everyone else’s. The original message still counts toward the historical total. Recount never infers a retraction from an edit or an empty message.
- A row with no conversation is skipped and counted in an import note. Recount does not recover deleted conversations or guess a direct chat from the sender.
- A row with a missing or impossible date is skipped and counted in an import note.

These classifications were checked against [imessage-exporter's message model and classification code](https://github.com/ReagentX/imessage-exporter/blob/develop/imessage-database/src/tables/messages/message.rs). Recount has its own Swift implementation and uses none of that project's code or its body parser.

Import notes appear in Help › How Recount Counts.

## People and groups

People holds direct conversations only. Phone numbers that match once punctuation is removed are one person, and so are email addresses that match without regard to case. This holds across services. Recount does not infer country codes or treat matching contact names as the same person.

Recount does not read a service column. iMessage, SMS, MMS, and RCS messages all count the same way.

Names come from Contacts separately from these identities. Recount uses Apple's [phone-number matching predicate](https://developer.apple.com/documentation/contacts/cncontact/predicateforcontacts(matching:)), which tries to match numbers written with and without a country code, and its case-insensitive email predicate. It passes the full phone number and never matches on trailing digits alone. An address that matches more than one unified contact card gets no name or photo, even if the names agree. A name you set with **Rename…** comes first. Recount never changes or merges contact cards.

With Contacts access, addresses that match the same unified contact card are one person. Recount groups them by the card's identifier, and `MessageDataset.combiningPeople(_:)` combines them after the import. The combined person keeps the smallest member ID, so the same addresses get the same ID on every launch. Senders and group participants take that ID. The members' direct conversations become one conversation, so sessions and reply times run across all of them. No message is added or removed. An address that matches more than one card never combines. **Show Addresses Separately** in the person's ⋯ menu counts the addresses apart again, and Recount saves that choice by contact identifier. A combined person is hidden if any of their addresses was hidden, and a name set on any address names them. When two addresses have different names, the name on the smallest ID wins. Without Contacts access, nothing combines.

A group's name comes from, in order, a name you set with **Rename…**, the group's own title, and a title built from participant names. A nonblank `chat.display_name` is the group's title and stays literal, even when it looks like a phone number, an email address, or a list of addresses. A built title lists participant names, which update when Contacts or your names change. A participant without a name shows their address. A group with no known participants is "Unnamed group." When two chat rows share an identifier, their participants merge, and a title from either row wins over no title. Newer databases can split one group into chat rows for iMessage, SMS, and RCS, linked through `chat_lookup`. Recount counts linked group rows as one group, kept under the oldest row. Two groups that only share members are not merged.

A chat with style `43` is a group even if only one member remains. A chat with several distinct participant addresses is also a group, even when its metadata is inconsistent. Style `45` marks a direct conversation. Otherwise a `;+;` in the chat GUID marks a group. Each group is identified by its chat identifier, not its members, so two groups with the same people stay separate. A message linked to conflicting conversations counts once. Recount prefers the group so the message can't inflate People, and an import note reports it.

## Emoji

Recount counts emoji on every import. The app passes `analyzeEmojis: true` to `MessagesImporter.load`. Other callers of RecountCore get a metadata-only import by default.

The app reads each original message's text. It uses `message.text` when that field has text. Otherwise it reads the string inside `message.attributedBody`, an `NSAttributedString` archived in Apple's typedstream format. Recent versions of Messages often store the body only there. `AttributedBody` finds the archived `NSString` and reads exactly its length-prefixed UTF-8 bytes. It never unarchives objects, so the blob can't run code, and a damaged body gives no text rather than a guess. On a real database, it returned the same string as `NSUnarchiver` for all 165,529 bodies. The importer reduces the text to a dictionary of emoji counts and discards it. `MessageRecord` never stores text. An empty dictionary means the text had no emoji. `nil` means no text was available or the caller requested metadata only.

An attachment-only message, or one whose body can't be read, has no emoji count. An import note gives how many messages had no text.

Emoji are counted as extended grapheme clusters, so joined sequences, flags, keycaps, and skin-tone variants stay whole. Plain digits, `#`, `*`, and symbols with text presentation are not emoji. Each repeat in a message counts. Reactions, system events, edit events, and duplicate rows never add to the counts. Edits are not reconstructed. Counts come from the text available at import, at the message's original date.

## Word counts

Imported messages keep their source row IDs but no text. `MessageWordSearch.count(_:in:from:)` opens the source read-only in a transaction. It reads the text of the person's or group's messages in the selected dates, 500 row IDs at a time, by the same rule as emoji counting. It uses the same messages as the totals, so hidden conversations, reactions, events, duplicates, and edit events don't count. Before counting a row, it checks that the row's GUID, date, and direction still match the imported message. A changed or deleted row counts as unavailable. The text is whatever the database holds now, so new messages need a refresh.

A word is a run of letters, numbers, and underscores. Apostrophes and hyphens inside a word belong to it, so contractions and hyphenated words are one word. Matching ignores case and treats straight and curly apostrophes the same. Unicode text is compared after canonical composition. Accents still matter. `hello` does not match `shellow` or `hello123`. Each occurrence counts, and the result also gives how many messages matched.

The query must be one word, and it never enters SQL. Text is discarded after counting, and only the word and the counts stay in memory. A message with no text counts as unavailable, and an empty text field counts as searched with no match. Searches run off the main actor and stop when cancelled.

## Statistics

- **Dates.** Days follow a Gregorian calendar in the Mac's time zone when Recount started. Weeks start on Monday. Ranges include their start and exclude their end. A custom range includes its last day. The importer reads `message.date` as seconds or nanoseconds since 2001-01-01 UTC, as in imessage-exporter's [date conversion module](https://github.com/ReagentX/imessage-exporter/blob/develop/imessage-database/src/util/dates.rs), and does not shift it.
- **Comparisons.** This Year is compared with the same dates last year, Last Year with the year before, Past 12 Months with the 12 months before, and a custom range with the same number of days before it. All Time has no comparison. If the history starts after the previous period begins, nothing is compared. If the period ends after the day of the import, Recount asks for a refresh instead of showing a drop.
- **Active days** have at least one message. On a person's page, **Both wrote** counts days when each side sent something.
- **Conversations.** A message six hours or more after the previous one in the same chat starts a new conversation. Its sender started it.
- **Reply time** is the median wait, measured from the first message of the run being answered. It covers direct messages only.
- **Longest streak** is the longest run of consecutive days with a message. Ties go to the earliest run.
- **Changes** lists up to three people each way whose direct-message count rose or fell by at least 10 from the previous period.
- **Highlights** are sentences filled from computed numbers, with no network or AI. A person or group highlight appears only when no one ties. The streak highlight needs at least two days, and the quickest replier needs at least 20 replies.
- **Top person by month** counts direct messages, shows ties, and counts only the selected days of a partial month.
- **Reactions** counts standing reactions dated in the period. In the Overview, your tapbacks, who reacts to you, and whom you react to cover every chat, groups included. The two lists name only people you have direct messages with. A person's page covers your direct messages with them. A group's page ranks everyone who reacted in it, you included.
- **History** on a person's page covers every direct message with them, whatever period is selected. It runs from the first message through the import, by month. Each year's conversations and reply times follow the rules above, starting fresh on January 1, so a year matches what that year's dates show. A year appears only when each of you replied at least 10 times in it.
- **Drifted apart** is measured at the import, whatever period is selected. A person appears with at least 200 direct messages in the 12 months before the last 90 days, and fewer than a tenth of that year's 90-day pace in the last 90 days. Up to five people show, most earlier messages first.
- **Hiding** a person removes your direct messages with them from every number. Their messages in groups stay. Hiding a group removes it.

## Limits

Apple does not publish a stable schema for `chat.db`. Older databases without event or GUID columns produce import notes. Recount does not parse `message_summary_info`, which can hold original and edited content. Emoji and word counts use the latest text. The [imsg database notes](https://imsg.sh/json) describe why `date_retracted` often stays at zero after Undo Send. Recount can miss partial and full retractions. If the import notes show no retractions, the database may simply lack timestamps.

Recount sees only the history stored on the Mac. Messages kept only in iCloud are missing. Apple's [Messages in iCloud guide](https://support.apple.com/guide/icloud/set-up-messages-mm0de0d4528d/icloud) explains how cloud and local history relate.

SQLite's [read-only open flags](https://www.sqlite.org/c3ref/open.html), [isolation rules](https://www.sqlite.org/isolation.html), and [WAL read-only behavior](https://www.sqlite.org/wal.html#read_only_databases) shaped the snapshot design.
