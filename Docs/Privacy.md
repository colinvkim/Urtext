# Privacy

**Everything Recount does happens locally on your Mac. Recount has no analytics or code that connects to the internet.**

- Recount can’t change, send, or delete your messages.
- Your statistics aren’t saved. They stay in memory and are gone when you quit the app.

The rest of this page contains the technical details.

## What Recount reads

Recount reads `~/Library/Messages/chat.db`, or a database file you open, through a read-only SQLite connection. It reads message dates, identifiers, direction, senders, conversation membership, participant phone numbers and email addresses, group titles, attachment types, and event and status flags. [Parsing](Parsing.md) lists every field.

Recount reads message text for two features and doesn't save anything. The text comes from `message.text` or, when that field is empty, from the string inside `message.attributedBody`, where recent versions of Messages store most bodies. Recount never reads formatting, attachments, or other objects in the message. The two features:

- Emoji. During each import, Recount reads message text on this Mac, counts the emoji in each message and discards the text.
- The word count reads the text of messages, and only after you use the feature. Recount keeps only the word and the counts in memory, and saves no history.

To count edited and unsent messages, Recount also reads `message.message_summary_info` for messages that have an edit date or no text. That field can hold earlier versions of the message. Recount only checks which parts were edited or unsent, then discards it.

To count photos, voice messages, and other attachments, Recount reads each attachment’s type. It never opens attachments or reads their names.

(An SQLite authorizer always blocks `subject`, `payload_data`, and attachment `filename` and `transfer_name`, and every write.)

At launch, Recount checks for access to read your messages with a read-only SQLite query. If macOS refuses, the app asks you for access.

Contacts access is optional, and you can turn it on later in Settings. With access, Recount looks up each phone number and email address on your Mac to show names and photos, and counts the addresses on one contact card as one person. It never edits your contacts, and it doesn’t save their names or photos.

## What Recount saves

Recount saves these choices in its preferences on your Mac, so they survive a relaunch:

- People and groups you hid, stored as participant addresses and conversation identifiers.
- Names you set with **Rename…**, stored with the same addresses and identifiers.
- People whose addresses you show separately, stored as contact identifiers.