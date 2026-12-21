# Privacy

**Everything Urtext does happens locally on your Mac. Urtext has no analytics or code that connects to the internet.**

- Urtext can’t change, send, or delete your messages.
- Your statistics aren’t saved. They stay in memory and are gone when you quit the app.

The rest of this page contains the technical details.

## What Urtext reads

Urtext reads `~/Library/Messages/chat.db`, or a database file you open, through a read-only SQLite connection. It reads message dates, identifiers, direction, senders, conversation membership, participant phone numbers and email addresses, group titles, attachment types, and event and status flags. [Parsing](Parsing.md) lists every field.

Urtext reads message text for two features. It first checks `message.text`. If that field is blank or holds only whitespace and attachment placeholders, Urtext looks for the string in `message.attributedBody`. It skips the formatting and attachment attributes, including voice transcripts.

- Emoji. During each import, Urtext reads message text on this Mac, counts the emoji in each message and discards the text.
- The word count reads the text of messages, and only after you use the feature. Urtext keeps only the word and the counts in memory, and saves no history.

To count edits and Undo Send, Urtext reads `message.message_summary_info` when available, even for messages with text and no edit date. That field can hold earlier versions of the message. Urtext checks the original, edited, and unsent part lists and edit timestamps, then discards the summary. For word counts, Urtext keeps the row IDs of imported copies and checks their withdrawn parts against the ones recorded at import. It never uses text from the edit history for word or emoji counts.

Urtext uses attachment row IDs, GUIDs, MIME types, uniform type identifiers, and flags to count attachments. It never opens attachments or reads their names.

(An SQLite authorizer always blocks `subject`, `payload_data`, and attachment `filename` and `transfer_name`, and every write.)

At launch, Urtext checks for access to read your messages with a read-only SQLite query. If macOS refuses, the app asks you for access.

Contacts access is optional, and you can turn it on later in Settings. With access, Urtext looks up each phone number and email address on your Mac to show names and photos, and counts the addresses on one contact card as one person. It never edits your contacts, and it doesn’t save their names or photos.

## What Urtext saves

Urtext saves these choices in its preferences on your Mac, so they survive a relaunch:

- People and groups you hid, stored as participant addresses and conversation identifiers.
- Names you set with **Rename…**, stored with the same addresses and identifiers.
- People whose addresses you show separately, stored as contact identifiers.
