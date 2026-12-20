import RecountCore
import SwiftUI

struct CountingGuide: View {
    let store: AppStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let notes = store.dataset?.notes, !notes.isEmpty {
                    DisclosureGroup("Notes from this import (\(notes.count))") {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(notes, id: \.self) { Text($0.text) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 8)
                    }
                    Divider()
                }

                topic("Messages", "Each message counts once, even if it’s just a photo. Edits, reactions and changes to a group don’t add to the total. Recount can only see messages stored on this Mac.")
                topic("Undo Send", "Unsent messages still count. The import notes show how many there are.")
                topic("People and groups", "The People section includes only direct messages. If you hide someone, their messages in group chats still count.")
                topic("Multiple addresses", "Recount groups numbers and email addresses on the same contact card. To count them separately, choose Show Addresses Separately on the person’s page.")
                topic("Active days and streaks", "A day is active if anyone sent a message. A streak is a series of consecutive active days. Dates follow this Mac’s time zone.")
                topic("Conversation starts", "If six hours pass between messages in the same chat, the next one starts a new conversation.")
                topic("Reply time", "Recount shows the median time to reply in direct chats. If you send several messages in a row, the clock starts with the first. A new conversation doesn’t count as a reply. Only people with at least \(StatisticsHighlight.quickestReplierMinimumReplies) replies qualify for the fastest reply highlight.")
                topic("Comparisons", "Each period is compared with the one before it. “This Year” uses the same dates last year. “All Time” has no comparison.")
                topic("Emoji and reactions", "Recount reads message text on this Mac during import and keeps only the emoji counts. Repeated emoji count each time. Tapbacks, emoji reactions and sticker reactions count separately. Removed reactions don’t count.")
                topic("Attachments", "Recount reads each attachment’s type, not the attachment or its name. Each photo or file counts, even when several are in one message. Photos include screenshots. Link previews don’t count.")
                topic("Word count", "Each occurrence of a whole word counts, even if it appears twice in one message. Capitalization doesn’t matter. In languages written without spaces, such as Chinese, a word counts wherever it appears.")
                topic("All-time history", "The chart includes all your direct messages with that person. The yearly table shows years when you each replied at least \(YearTrend.minimumReplies) times.")
                topic("Drifted apart", "You exchanged at least \(DriftedPerson.minimumEarlierMessages) direct messages over \(DriftedPerson.earlierMonths) months. In the next \(DriftedPerson.recentDays) days, your daily average dropped below \((1.0 / Double(DriftedPerson.paceDivisor)).wholePercent) of that pace. This comparison ends on the import date, regardless of the selected period.")
            }
            .textSelection(.enabled)
            .padding(24)
        }
        .frame(minWidth: 380, minHeight: 320)
    }

    private func topic(_ title: String, _ explanation: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            Text(explanation).foregroundStyle(.secondary)
        }
    }
}
