# Messages import and counting

Recount imports a user-selected local `chat.db`. It opens SQLite with `SQLITE_OPEN_READONLY`, enables `query_only`, and reads all imported records inside one transaction. It does not make a copy of the database. This includes committed records still in the adjacent write-ahead log; it does not use SQLite's `immutable` option or ignore the WAL. The original database and WAL are never written. SQLite can use its shared-memory sidecar to coordinate readers. An SQLite authorizer also rejects SQL writes and reads of body/content columns, with a narrow exception for `message.text` when emoji analysis is explicitly enabled or a word count is submitted.

The default import queries message dates, identifiers, sender/direction, service and event flags; handle addresses; conversation names and identifiers; and conversation membership. It does not select text, subjects, attributed bodies, attachment content or filenames, payloads, or edit-history blobs. The dataset retains statistics metadata in memory. Import errors do not include database contents or SQL values.

## On-demand word counts

Imported records retain their source row ID without retaining text. `MessageWordSearch.count(_:in:from:)` opens the source read-only in a transaction and reads `message.text` for the selected canonical messages in bounded primary-key batches. The statistics engine supplies the same scope, half-open date range, and exclusions used by conversation totals. Reactions, system events, unsent drafts, duplicates, and synthetic edit events do not contribute. Row identifiers, GUIDs, original dates, and direction are checked against imported records before counting; missing or replaced rows reduce coverage. Text reflects the current source rather than a saved content snapshot, and new messages require reimport.

Counts match complete letter/number words without case sensitivity. Internal apostrophes and hyphens belong to the word, straight and curly apostrophes match, and canonically equivalent Unicode text matches. Accents remain significant. Repeated occurrences count separately, while matching messages count once. Queries are validated as one word and are never inserted into SQL. Text is discarded after counting, and only query and aggregate counts stay in memory. Formatted-body-only messages, attachment content, and edit history remain unread; missing text contributes to unavailable coverage. An empty text field counts as searched with zero matches. Searches run off the main actor and support cancellation.

## Optional emoji analysis

`load(from:analyzeEmojis:)` defaults to `false`. Enabling it allows the plain `message.text` field to be read. Only included original messages contribute emoji counts. Each analyzed text is reduced to a dictionary of emoji occurrence counts and discarded; raw text is never stored in `MessageRecord`. An empty dictionary means text was analyzed and contained no emoji; `nil` means text was not analyzed or was unavailable. Reports distinguish analyzed messages from unavailable text, within the selected dates, scope, and exclusions.

This pass does not read or decode `attributedBody`; messages stored only in that format remain unavailable for emoji analysis. A missing plain-text column or unavailable text produces an import note. Attachment-only messages with no available text also contribute to the unavailable count. Rankings therefore describe available plain text and may be incomplete, especially in databases relying on formatted bodies.

Emoji are counted as extended grapheme clusters, preserving joined sequences, flags, keycaps, and skin-tone variants. Plain digits, `#`, `*`, and explicit text-presentation symbols are not emoji. Repeats within a message count individually. Canonical-message deduplication also prevents duplicate emoji counts, and reaction, system, and separate edit events never contribute. Edits are not reconstructed: counts reflect the plain text available at import, grouped under the original message date.

## Counting rules

- An included message has an available timestamp and conversation and represents one original sent or received message, including attachment-only, app, poll-creation, and multipart messages. Attachment counts and body components do not multiply the total.
- Repeated chat joins and repeated message GUIDs count once. Missing GUIDs use row IDs, with a warning because duplicates across rows cannot then be recognized.
- Tapbacks, sticker reactions, custom emoji reactions, and removals count as reaction events. A removal is an event, not a negative message or a calculation of currently visible reactions.
- Group membership/title changes, location-sharing notices, audio-kept notices, SharePlay, poll votes/updates, and flagged system/service messages count as system events. Unrecognized event codes join this category with a warning.
- An edited original remains one message at its original date. A separate synthetic edit event records that message's latest available edit date. This counts edited messages, not every edit revision.
- An outgoing record explicitly marked as neither sent nor delivered is omitted. Incoming records and older schemas without send-status metadata are unaffected.
- Orphaned rows without an available conversation are omitted, with a count. Recount does not recover deleted conversations or assume that an orphan's sender proves it was a direct message.

These classifications were checked against the primary [imessage-exporter message model and classification code](https://github.com/ReagentX/imessage-exporter/blob/develop/imessage-database/src/tables/messages/message.rs). Recount has its own Swift implementation and does not incorporate that project's source code or body parser.

## People and groups

People contain direct conversations only. A phone number with the same punctuation-free spelling, or an email address with the same case-insensitive spelling, is one person across services. Recount does not infer country codes, merge a person's unrelated addresses, or assume that shared contact names identify the same person.

Display names are resolved independently of those statistics identities. Recount uses Apple's [native phone-number matching predicate](https://developer.apple.com/documentation/contacts/cncontact/predicateforcontacts(matching:)), which makes a best effort to match differences in country-code representation, and its case-insensitive email predicate. The full phone number is passed to Contacts; Recount does not match arbitrary trailing digits. Multiple distinct unified contact cards remain unresolved, even if their names agree. Local labels take precedence. Names refresh on each import once Contacts authorization exists and can be refreshed manually in Settings. No contact cards are modified or merged.

Group titles retain their source. A nonblank `chat.display_name` is an explicit title and stays literal, even if it is a phone number, email address, or comma-separated address list. Otherwise, Recount generates the title from participant names and updates it after Contacts or local labels change. Unmatched participants keep their addresses; a group without available participants is shown as “Unnamed group.” Merged chat rows combine participants, while an explicit title takes precedence over an unnamed row.

A chat with style `43` remains a group even if only one member is available. Multiple distinct participant addresses also keep a conversation in Groups, including when metadata is inconsistent. Style `45` identifies a direct conversation; participant counts and the group GUID marker provide fallback classification. Group identities use their conversation identifier, not their participant set: separate groups containing the same people remain separate. When a single message links to conflicting conversations it counts once; a group is preferred to avoid contaminating People rankings, and a warning reports the ambiguity.

Messages keep the service declared by the source row, with a chat-service fallback. iMessage, SMS, MMS, and RCS are included without a service filter. If Apple stores MMS under SMS, Recount preserves that source label instead of guessing from attachments.

## Date boundaries and limits

The importer supports seconds and nanoseconds since 2001-01-01 UTC, as described in the project's [date conversion module](https://github.com/ReagentX/imessage-exporter/blob/develop/imessage-database/src/util/dates.rs). Statistics apply the app's consistent analysis timezone when creating calendar-day boundaries; the importer does not shift timestamps.

Apple does not publish a stable schema for `chat.db`. Optional columns are discovered at import, and older schemas report limitations. The implementation deliberately does not parse `message_summary_info`, which can contain original/edited content. Consequently, it cannot reconstruct exact edit histories, distinguish all partially or fully unsent components, or reinterpret future body-only event formats. A fully unsent original with an available original row can remain counted as a historical sent message. It is not a claim about currently visible bubbles.

Local history may be incomplete. Dates are described in the UI as **first available message**, and imported datasets carry an incompleteness notice. Apple's [Messages in iCloud guide](https://support.apple.com/guide/icloud/set-up-messages-mm0de0d4528d/icloud) explains the relationship between cloud and local history.

SQLite's documented [read-only open flags](https://www.sqlite.org/c3ref/open.html), [isolation behavior](https://www.sqlite.org/isolation.html), and [WAL read-only behavior](https://www.sqlite.org/wal.html#read_only_databases) inform the snapshot design. Synthetic fixture tests cover attachment-only and multipart counting, duplicate GUIDs and joins, direct/group separation, reaction variants, edit metadata, unknown event types, optional older columns, missing handles, unsent rows, invalid dates, poll updates, read-only permissions, and committed/uncommitted WAL data. No test reads a real user's Messages library.
