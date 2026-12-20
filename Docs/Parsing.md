# How Recount reads and counts messages

## Reading the database

Recount opens `chat.db` (or the file you choose) read-only and runs the whole import in one transaction, so everything comes from the same snapshot, including records still in the write-ahead log. It never writes to the database or copies it. SQLite may still use the `-shm` file to coordinate readers.

As a second guard, an SQLite authorizer blocks every write and any column named `text`, `subject`, `attributedBody`, `payload_data`, `message_summary_info`, `filename`, or `transfer_name`. The only exceptions are in `message`: `text` and `attributedBody`, which emoji and word counts need, and `message_summary_info`, which says whether a message was edited or unsent.

These are the fields it reads. Optional columns that an older database lacks read as `NULL`.

| Table | Fields |
|---|---|
| `message` | row ID, `guid`, `date`, `is_from_me`, `handle_id`, `associated_message_type`, `associated_message_guid`, `associated_message_emoji`, `item_type`, `group_action_type`, `date_edited`, `date_delivered`, `is_sent`, `is_system_message`, `is_service_message`, `balloon_bundle_id`, `is_audio_message`, `text`, `attributedBody`, `message_summary_info` |
| `chat` | row ID, `style`, `chat_identifier`, `display_name`, `guid` |
| `handle` | row ID, `id` (the phone number or email address) |
| `attachment` | row ID, `mime_type`, `is_sticker`, `hide_attachment` |
| `message_attachment_join` | which message an attachment is in |
| `chat_message_join` | which chats a message is in |
| `chat_handle_join` | who is in each chat |
| `chat_lookup` | chat rows that belong to the same conversation, in newer databases |

Error messages never include database contents.

## What counts as a message

Each message you sent or received counts once, whether it’s text, a photo, an app message, a new poll, or several parts. So does a message that appears in several chats or in several rows with the same GUID.

These don’t count as messages:

- **Reactions**, including stickers, emoji, and removals.
- **System events**: group membership and title changes, location sharing, kept audio, SharePlay, transcript sharing, emergency location, poll votes and updates, and anything flagged as a system or service message. Unknown event codes go here too, with an import note.
- **Edits.** An edited message still counts once, on its original date.
- **Skipped rows**: outgoing messages marked as neither sent nor delivered, and rows with no conversation or no valid date. Import notes say how many were skipped.

**Undo Send.** An unsent message still counts. An import note says how many there are, with yours and everyone else’s separate. A message with only some parts unsent is included.

Import notes are in **Help › How Recount Counts**.

### Edited and unsent messages

Messages sets `date_edited` for both edits and Undo Send, so the date can’t tell them apart. For messages with that date or no text, Recount checks `message_summary_info`: `ec` lists the edited parts and `rp` lists the unsent ones. A message counts as edited if it has an edited part that wasn’t unsent.

### Reactions

`associated_message_type` says what kind of reaction a row is:

| Code | Meaning |
|---|---|
| 2000–2005 | Adds one of the six classic tapbacks |
| 3000–3005 | Removes one |
| 2006, 3006 | Adds or removes an emoji, stored in `associated_message_emoji` |
| 1000, 2007, 3007 | Stickers |

`associated_message_guid` is the message reacted to. A `p:<part>/` prefix says which part of it, such as one of several photos, and each part keeps its own reactions. A `bp:` prefix means the first part.

A reaction counts until the same person removes it, even if the removal comes after the selected dates. Adding the same one twice counts once. Emoji reactions match across text and emoji presentation variants. Skin tones and joined sequences stay distinct.

## People

People covers direct messages only. Phone numbers that match without punctuation are the same person, and so are email addresses that match without regard to case. iMessage, SMS, MMS, and RCS all count the same. Recount doesn’t guess country codes or merge people who share a name.

With Contacts access:

- Names come from Apple’s own [phone number](https://developer.apple.com/documentation/contacts/cncontact/predicateforcontacts(matching:)) and email matching, which handles numbers with and without a country code. Recount never matches on just the last digits.
- Addresses on the same contact card become one person, with one conversation. **Show Addresses Separately** splits them again.
- An address on more than one card gets no name or photo, and is never combined.

A name you set with **Rename…** always wins. If combined addresses have different names, the one with the smallest ID is used, so the result is the same every launch. A combined person is hidden if any of their addresses is hidden.

## Groups

A chat is a group if its `style` is `43` or it has more than one other person. Style `45` is direct. For anything else, `;+;` in the GUID means a group.

Two groups with the same people stay separate unless they share a chat identifier or Messages links them. Newer databases can split one group into iMessage, SMS, and RCS rows. Recount follows `chat_lookup` links between group rows, ignoring direct and missing chats.

If a message appears in several conversations, a group takes priority over a direct chat. This applies across all rows with the same GUID. An import note counts each affected message once.

A group’s name is the one you set, then its title in Messages, then a list of its members.

## Emoji

Recount reads each message’s text during import, counts the emoji, and throws the text away.

The text comes from `message.text`. If that’s empty, it comes from `message.attributedBody`, where recent versions of Messages often keep it, in Apple’s typedstream format. Recount reads only the string’s bytes and never unarchives anything, so a message can’t run code, and a damaged one gives no text.

Skin tones, flags, and joined emoji count as one emoji. Some devices add an invisible character to emoji such as ⭐, and both forms count as the same one. Plain digits, `#`, `*`, and text-style symbols don’t count. Repeats do. An import note says how many messages had no text.

## Attachments

Recount never opens attachments or reads their names. It sorts them by `mime_type` into photos, videos, GIFs, and files, which include documents, contacts, and audio files. Stickers have their own flag. Screenshots count as photos. Each attachment counts, so one message can add several.

Voice messages come from `is_audio_message`, because their recordings often have no type. Ones that expired may be missing from the database. Attachments that Messages hides, such as link previews, don’t count.

## Word counts

A word count reads the text of that person’s or group’s messages in the selected period, then discards it. Recount checks each imported row’s GUID, send date, direction, and edit timestamp. Missing rows, rows with changed metadata, and messages without readable text appear in the count of messages with no text to search. Refresh to include new or edited messages.

Recount keeps no copy or fingerprint of the text. A text change that leaves those fields untouched can go undetected, especially in older databases without an edit timestamp.

It matches whole words: `hello` doesn’t match `shellow` or `hello123`. Contractions and hyphenated words are one word. Case and curly apostrophes don’t matter, but accents do. Chinese, Japanese, Thai, Lao, Khmer, and Burmese are written without spaces, so their words count wherever they appear. The word you type never goes into an SQL query.

## Statistics

- **Dates** use the Mac’s time zone from when Recount started, and weeks start on Monday. Messages stores dates as seconds or nanoseconds since 2001-01-01 UTC.
- **All Time** runs from the first to the last included message or standing reaction. System events and removed reactions don’t extend it.
- **Comparisons** use the same dates last year for This Year, and the period just before for the others. All Time has none. There’s also none if your history doesn’t go back far enough. If the period runs past the import date, Recount asks you to refresh. A custom range never runs past today.
- **Active days** have at least one message. **Days you both texted** have one from each side.
- **Conversations** start after six hours of silence in a chat. Whoever sends the first message started it.
- **Reply time** is the median wait, from the first unanswered message to the reply. Direct messages only.
- **Messages edited** counts each edited message once, however many times it changed, on the date it was sent.
- **Longest streak** is the most days in a row with a message. The earliest wins a tie.
- **Changes** shows up to three people each way whose total rose or fell by at least 10.
- **Highlights** about a person or group only appear when there’s no tie. A streak needs at least two days, and the fastest replier at least 20 replies.
- **Top person by month** counts direct messages and shows ties. Partial months count only the selected days.
- **Reactions** on Overview cover every chat, but only list people you message directly. A person’s page covers your direct messages, and a group’s page ranks everyone in it.
- **Attachments** on Overview cover every chat, but only list people you message directly.
- **History** covers every direct message with a person, whatever period is selected. Each year starts fresh on January 1, and only appears in the table if you each replied at least 10 times.
- **Drifted apart** compares the 90 days before the import with the 12 months before that. It lists up to five people with at least 200 direct messages in those 12 months who are now at less than a tenth of that pace.
- **Hiding** a person removes your direct messages with them. Their group messages still count. Hiding a group removes all of it.

## Limits

- Apple doesn’t document `chat.db`, so a macOS update could change it. Older databases may lack columns, and import notes say so.
- Recount only sees messages stored on this Mac, not ones kept only in [iCloud](https://support.apple.com/guide/icloud/set-up-messages-mm0de0d4528d/icloud).
- Earlier versions of edited messages aren’t counted. Emoji and word counts use the latest text.
