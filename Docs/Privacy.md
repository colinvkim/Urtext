# Privacy

Recount runs only on your Mac. It has no server, account, analytics, advertising code, or network client.

## What Recount reads

**Messages.** Recount reads `~/Library/Messages/chat.db`, or a database file you open, through a read-only SQLite connection. It reads message dates, identifiers, direction, senders, conversation membership, participant phone numbers and email addresses, group titles, and event and status flags. [Parsing](Parsing.md) lists every field. Recount never edits the database, makes a copy of it, sends messages, or opens attachments.

**Message text.** Recount reads message text for two features and nothing else. The text comes from `message.text` or, when that field is empty, from the string inside `message.attributedBody`, where recent versions of Messages store most bodies. Recount reads only that string, never the formatting, attachments, or other objects in the body:

- **Count emoji**, which is on by default, reads the text of each message during an import. Recount keeps only the emoji counts for each message and discards the text. You can turn it off in Settings › General. Changing it reads the database again.
- **Word count** reads the text of one person's or group's messages in the selected dates, and only after you submit a word. Recount keeps only the word and the counts in memory, and saves no search history.

An SQLite authorizer allows `message.text` and `message.attributedBody` only while one of those features is reading. It always blocks `subject`, `payload_data`, `message_summary_info`, and attachment `filename`, and every write.

**Full Disk Access.** macOS protects the Messages database, so Recount needs Full Disk Access. At launch, Recount tests access with one read-only query. If macOS refuses, Recount shows the welcome screen. **Get Started** leads to a page that explains the permission and opens System Settings. While that step is on screen, Recount checks again once a second and continues when access appears. Once Recount has access, it reads Messages at each launch. Instead of granting access, you can open a database copy you can already read.

**Contacts.** Contacts is optional. Recount asks once during onboarding, and you can turn it on later in Settings › General. With access, Recount looks up each imported phone number and email address on your Mac. It fetches contact identifiers, the fields needed to format a name, phone numbers, email addresses, and thumbnail photos. An address that matches more than one contact card gets no name or photo. Recount uses contact identifiers to count the addresses on one card as one person. It never edits your contacts. Names, photos, and identifiers refresh on each import and when you return to Recount after granting access in System Settings. If you turn access off, Recount drops them when you return. Without Contacts, Recount shows phone numbers, email addresses, and names you set, and counts each address as its own person.

Sample data is made up. It never reads Messages or Contacts.

## What Recount keeps in memory

The imported records, the statistics, and contact names, photos, and identifiers stay in memory until you quit or forget all data. Recount writes none of them to disk. It does not watch Messages for changes. It reads the database only at launch and when you import, refresh, change **Count emoji**, or run a word count.

## What Recount saves

Recount saves these choices in its preferences on your Mac, so they survive a relaunch:

- People and groups you hid, stored as participant addresses and conversation identifiers.
- Names you set with **Rename…**, stored with the same addresses and identifiers.
- People whose addresses you show separately, stored as contact identifiers.
- The **Count emoji** setting.
- Whether you answered the Contacts question, and which Settings tab was open last.

People you hide and names you set while viewing sample data are not saved.

## How to forget

Quit Recount to release the imported data. To clear everything else, choose **Forget All Data…** in Settings › Privacy. It clears the imported data, contact names and photos, hidden people and groups, names you set, and people whose addresses you show separately, and it turns **Count emoji** back on. It keeps the Contacts answer and the last Settings tab. It does not change Messages or Contacts.

To stop Recount from reading either one, turn it off under Full Disk Access and Contacts in System Settings › Privacy & Security.

Recount has no App Sandbox entitlement, because reading the Messages database requires Full Disk Access. It runs with the hardened runtime, and its only entitlement is Contacts access.
