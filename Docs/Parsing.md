# How Urtext reads and counts messages

## Reading the database

Urtext opens `chat.db` (or the file you choose) read-only and imports it in one transaction, so everything comes from the same snapshot, including records still in the write-ahead log. It never writes to the database or copies it, though SQLite may use the `-shm` file to coordinate readers.

As a second guard, an SQLite authorizer blocks every write and the `subject`, `payload_data`, `filename`, and `transfer_name` columns. It allows `text`, `attributedBody`, and `message_summary_info` only in the `message` table.

These are the fields Urtext reads. If an older database lacks an optional column, it reads as `NULL`.

| Table | Fields |
|---|---|
| `message` | row ID, `guid`, `date`, `is_from_me`, `handle_id`, `associated_message_type`, `associated_message_guid`, `associated_message_emoji`, `item_type`, `group_action_type`, `date_edited`, `date_delivered`, `is_delivered`, `is_sent`, `is_system_message`, `is_service_message`, `balloon_bundle_id`, `is_audio_message`, `text`, `attributedBody`, `message_summary_info` |
| `chat` | row ID, `style`, `chat_identifier`, `display_name`, `guid` |
| `handle` | row ID, `id` (the phone number or email address) |
| `attachment` | row ID, `guid`, `mime_type`, `uti`, `is_sticker`, `hide_attachment` |
| `message_attachment_join` | which message an attachment is in |
| `chat_message_join` | which chats a message is in |
| `chat_handle_join` | who is in each chat |
| `chat_lookup` | chat rows that belong to the same conversation, in newer databases |

Error messages never include database contents.

## What counts as a message

Each message you sent or received counts once, whether it’s text, a photo, an app message, a new poll, or several parts. It still counts once if it appears in several chats or in several rows with the same GUID.

A message taken back with Undo Send still counts, whether all or only part of it was unsent.

These don’t count:

- **Reactions**, including stickers, emoji, and removals.
- **System events**: group membership and title changes, location sharing, kept audio, SharePlay, transcript sharing, emergency location, poll votes and updates, and anything flagged as a system or service message. Unknown event codes go here too.
- **Edits.** An edited message counts once, on its original date.
- **Messages that never went out**: outgoing rows with `is_sent` set to zero and no delivery flag or delivery date.
- **Rows without a conversation or a valid date.**

**Help › How Urtext Counts** has notes from the import, including how many rows were skipped and how many messages were unsent.

### Edited and unsent messages

Messages can record an edit or Undo Send without a date, so Urtext checks `message_summary_info` on every message. Its `ec` field lists the edited parts, `rp` the unsent parts, and `otr` the original parts. A message counts as edited if it has an edited part that wasn’t unsent.

When several rows share a GUID, the first sets the date and the latest edit supplies the text.

If every part was unsent, Urtext leaves out the message’s text and attachments. If only some were, the rest still count. When copies disagree about what was unsent and none covers it all, the message counts but its content doesn’t.

An unsent attachment is recognized by its GUID, `at_<part>_<message GUID>`. One with a different GUID can still count if Messages leaves it linked to the message.

### Reactions

`associated_message_type` says what kind of reaction a row is:

| Code | Meaning |
|---|---|
| 2000–2005 | Adds one of the six classic Tapbacks |
| 3000–3005 | Removes one |
| 2006, 3006 | Adds or removes an emoji, stored in `associated_message_emoji` |
| 1000 | Places a sticker on a message |
| 2007, 3007 | Adds or removes a sticker Tapback |

`associated_message_guid` is the message reacted to. A `p:<part>/` prefix says which part of it, such as one of several photos, and each part keeps its own reactions. A `bp:` prefix means the first part.

Each person has one Tapback per part. A different one replaces it, and repeating the same one keeps the first date. Replacements and removals apply even if they come after the selected dates.

Stickers placed on a message each count separately, and removing a sticker Tapback doesn’t affect them.

Emoji reactions match across text and emoji presentation variants. Skin tones and joined sequences stay distinct.

## People

People covers direct messages only. Phone numbers that match without punctuation are the same person, and so are email addresses that match without regard to case. iMessage, SMS, MMS, and RCS all count the same. Urtext doesn’t guess country codes or merge people who share a name.

With Contacts access:

- Names come from Apple’s own [phone number](https://developer.apple.com/documentation/contacts/cncontact/predicateforcontacts(matching:)) and email matching, which handles numbers with and without a country code. Urtext never matches on just the last digits.
- Addresses on the same contact card become one person, with one conversation. **Show Addresses Separately** splits them again.
- An address on more than one card gets no name or photo, and is never combined.

A name you set with **Rename…** always wins. If combined addresses have different names, the one with the smallest ID is used. A combined person is hidden if any of their addresses is hidden.

## Groups

A chat is a group if its `style` is `43` or it has more than one other person. Style `45` is direct. For anything else, `;+;` in the GUID means a group.

Two groups with the same people stay separate unless they share a chat identifier or Messages links them. Newer databases can split one group into iMessage, SMS, and RCS rows. Urtext follows `chat_lookup` links between group rows, ignoring direct and missing chats.

If a message appears in several conversations, a group takes priority over a direct chat.

A group’s name is the one you set, then its title in Messages, then a list of its members.

## Message text

Urtext reads `message.text` first. If that has nothing but whitespace and attachment placeholders, Urtext reads the string in `message.attributedBody`, where recent versions of Messages often store the body in Apple’s typedstream format. It ignores everything else in the archive, including voice transcripts, and never creates objects from it. If it can’t decode the archive, the message counts as having no text.

Emoji and word counts both include captions.

## Emoji

Urtext counts the emoji in each message during import, then throws the text away.

A flag, a joined emoji, or an emoji with a skin tone counts as one. Some devices add an invisible character to emoji such as ⭐, and both forms count as the same one. Repeats count each time. Plain digits, `#`, `*`, and text-style symbols don’t count.

## Attachments

Urtext never opens attachments or reads their names. Each visible attachment counts once per message, even when several copies of the message refer to it. Hidden ones, such as link previews, don’t count.

Stickers are identified by their flag. Everything else goes by MIME type, or by uniform type identifier (`uti`) if the MIME type is missing or generic. Screenshots count as photos. Documents, contacts, ordinary audio files, and unrecognized types count as files.

A message with `is_audio_message` set counts as one voice message, even if the recording expired, unless the recording was unsent. Keeping a recording doesn’t add another.

So that the recording doesn’t also count as a file, Urtext picks out the likeliest audio or untyped attachment, preferring CAF. If the recording expired but another such attachment remains, Urtext can mistake it for the recording and count one file too few.

## Word counts

A word count reads the text of that person’s or group’s messages in the selected period, then discards it. Messages that were deleted, edited, or unsent since the import are skipped, and appear in the count of messages with no text to search. Refresh to pick up new and changed messages.

Urtext detects changes from a message’s metadata, not its text, so it can miss an edit that Messages recorded without a date.

Only whole words match: `hello` doesn’t match `shellow` or `hello123`. Contractions and hyphenated words are one word. Case and curly apostrophes don’t matter, but accents do. Chinese, Japanese, Thai, Lao, Khmer, and Burmese are written without spaces, so their words count wherever they appear.

## Statistics

### Dates

- **Days** use the Mac’s time zone from when Urtext started, and weeks start on Monday. Messages stores dates as seconds or nanoseconds since 2001-01-01 UTC.
- **All Time** runs from the first to the last included message or standing reaction. System events and removed reactions don’t extend it.
- **Comparisons** use the same dates last year for This Year, and the period just before for the others. All Time has none. There’s also none if your history doesn’t go back far enough. If the period runs past the import date, Urtext asks you to refresh. A custom range never runs past today.

### Definitions

- **Active days** have at least one message. **Days you both texted** have one from each side.
- **Conversations** start after six hours of silence in a chat. Whoever sends the first message started it.
- **Reply time** is the median wait, from the first unanswered message to the reply. Direct messages only.
- **Messages edited** counts each edited message once, however many times it changed, on the date it was sent.
- **Longest streak** is the most days in a row with a message. The earliest wins a tie.

### What appears where

- **Changes** shows up to three people each way whose total rose or fell by at least 10.
- **Highlights** about a person or group only appear when there’s no tie. A streak needs at least two days, and the fastest replier at least 20 replies.
- **Top person by month** counts direct messages and shows ties. Partial months count only the selected days.
- **Reactions and attachments** on Overview cover every chat, but only list people you message directly. On a person’s page they cover your direct messages. A group’s page ranks everyone in it by reactions.
- **History** covers every direct message with a person, whatever period is selected. Each year starts fresh on January 1, and only appears in the table if you each replied at least 10 times.
- **Drifted apart** compares the 90 days before the import with the 12 months before that. It lists up to five people with at least 200 direct messages in those 12 months who are now at less than a tenth of that pace.
- **Hiding** a person removes your direct messages with them. Their group messages still count. Hiding a group removes all of it.

## Limits

- Apple doesn’t document `chat.db`, so a macOS update could change it. Older databases may lack columns, and import notes say so.
- Urtext only sees messages stored on this Mac, not deleted ones or ones kept only in [iCloud](https://support.apple.com/guide/icloud/set-up-messages-mm0de0d4528d/icloud).
