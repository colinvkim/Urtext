# Privacy

**Everything Urtext does happens locally on your Mac. Urtext has no analytics or code that connects to the internet.**

- Urtext can’t change, send, or delete your messages.
- Your statistics aren’t saved. They stay in memory and are gone when you quit the app.

## What Urtext reads

Urtext opens `~/Library/Messages/chat.db`, or a database file you choose, read-only. It reads message dates, senders, and status, who is in each conversation, their phone numbers and email addresses, group titles, reactions, and attachment types. [Parsing](Parsing.md) lists every field.

Urtext reads message text for two features, and discards the text after counting:

- **Emoji counts**, during each import.
- **Word counts**, only when you use the feature. Urtext keeps the word and its counts in memory and saves no history.

To find edited and unsent messages, Urtext also reads a field that can hold earlier versions of a message. It uses only which parts were edited or unsent, and when. It never counts words or emoji from those earlier versions.

Urtext never opens attachments, and never reads their names or message subjects. It ignores voice transcripts.

Contacts access is optional, and you can turn it on later in Settings. With access, Urtext looks up each phone number and email address on your Mac to show names and photos, and counts the addresses on one contact card as one person. It never edits your contacts, and it doesn’t save their names or photos.

## What Urtext saves

Urtext saves these choices in its preferences on your Mac:

- People and groups you hid, stored as participant addresses and conversation identifiers.
- Names you set with **Rename…**, stored with the same addresses and identifiers.
- People whose addresses you show separately, stored as contact identifiers.
- Whether you’ve answered the Contacts question during setup.

**Forget All Data…** in Settings clears your statistics and everything on this list except the Contacts answer. It doesn’t change your messages, contacts, or permissions, so Urtext imports your messages again the next time you open it if it still has access.
