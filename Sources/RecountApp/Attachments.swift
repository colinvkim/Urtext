import RecountCore
import SwiftUI

/// Photos, voice messages, and other attachments on each side, and on Overview, who sends the most.
struct AttachmentsCard: View {
    let store: AppStore
    let summary: AttachmentSummary
    var names = DirectionNames()
    var subtitle: String? = nil

    var body: some View {
        ReportSection(title: "Attachments", subtitle: subtitle) {
            if summary.counts.isEmpty {
                Text("No attachments in this period.").foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 32)], alignment: .leading, spacing: 16) {
                        ForEach(summary.counts) { row($0) }
                    }
                    if !summary.photoSenders.isEmpty || !summary.voiceMessageSenders.isEmpty {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .top, spacing: 32) { senders }
                            VStack(alignment: .leading, spacing: 20) { senders }
                        }
                    }
                }
            }
        }
    }

    private func row(_ count: AttachmentCount) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: count.kind.symbol)
                        .foregroundStyle(.tint)
                        .frame(width: 22, height: 18)
                        .accessibilityHidden(true)
                    Text(count.kind.name)
                }
                Spacer(minLength: 0)
                Text("\(names.sent) \(count.sent.formatted())")
                Text("\(names.received) \(count.received.formatted())").foregroundStyle(.secondary)
            }
            .monospacedDigit()
            .lineLimit(1)
            SplitBar(leading: count.sent, trailing: count.received, height: 6)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var senders: some View {
        if !summary.photoSenders.isEmpty {
            PeopleCounts(store: store, title: "Send you the most photos", counts: summary.photoSenders, noun: "photo")
        }
        if !summary.voiceMessageSenders.isEmpty {
            PeopleCounts(store: store, title: "Send you the most voice messages", counts: summary.voiceMessageSenders, noun: "voice message")
        }
    }
}
