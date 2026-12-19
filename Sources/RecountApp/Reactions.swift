import RecountCore
import SwiftUI

/// A tapback as Messages draws it: a symbol, "HA HA", or the emoji itself.
struct TapbackGlyph: View {
    let tapback: Tapback
    var size: CGFloat = 24

    var body: some View {
        Group {
            switch tapback {
            case .emoji(let emoji?):
                Text(emoji).font(.system(size: size * 0.85))
            case .laughed:
                VStack(spacing: -size * 0.14) { Text("HA"); Text("HA") }
                    .font(.system(size: max(size * 0.38, 8.5), weight: .heavy, design: .rounded))
                    .foregroundStyle(.tint)
            default:
                Image(systemName: symbol)
                    .font(.system(size: size * 0.72, weight: .semibold))
                    .foregroundStyle(.tint)
            }
        }
        .frame(width: size * 1.2, height: size * 1.2)
        .accessibilityLabel(tapback.name)
    }

    private var symbol: String {
        switch tapback {
        case .loved: "heart.fill"
        case .liked: "hand.thumbsup.fill"
        case .disliked: "hand.thumbsdown.fill"
        case .emphasized: "exclamationmark.2"
        case .questioned: "questionmark"
        case .laughed, .emoji: "face.smiling"
        case .sticker: "seal.fill"
        }
    }
}

/// The most used tapbacks in a row, each with its count.
struct TapbackStrip: View {
    let counts: [TapbackCount]
    var limit = 5

    var body: some View {
        HStack(spacing: 12) {
            ForEach(counts.prefix(limit)) { item in
                HStack(spacing: 3) {
                    TapbackGlyph(tapback: item.tapback, size: 18)
                    Text(item.count.formatted()).monospacedDigit().foregroundStyle(.secondary)
                }
                .help("\(item.tapback.name), \(item.count.formatted())")
                .accessibilityElement(children: .combine)
            }
        }
        .lineLimit(1)
    }
}

/// Overview: my favorite tapbacks, who reacts to me most, and whom I react to most.
struct ReactionsCard: View {
    let store: AppStore
    let summary: ReactionSummary

    var body: some View {
        ReportSection(title: "Reactions", subtitle: "In all chats, groups included") {
            if summary.isEmpty {
                Text("No reactions in this period.").foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    if !summary.mine.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("You react with").font(.subheadline).foregroundStyle(.secondary)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 56), spacing: 6)], alignment: .leading, spacing: 10) {
                                ForEach(summary.mine.prefix(8)) { tile($0) }
                            }
                        }
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 32) { lists }
                        VStack(alignment: .leading, spacing: 20) { lists }
                    }
                }
            }
        }
    }

    @ViewBuilder private var lists: some View {
        people("React to you most", summary.reactingToMe)
        people("You react to most", summary.reactedToByMe)
    }

    private func tile(_ item: TapbackCount) -> some View {
        VStack(spacing: 2) {
            TapbackGlyph(tapback: item.tapback, size: 28)
            Text(item.count.formatted(.number.notation(.compactName)))
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
        .help("\(item.tapback.name), \(item.count.formatted())")
        .accessibilityElement(children: .combine)
    }

    private func people(_ title: String, _ counts: [PersonCount]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            if counts.isEmpty {
                Text("No one yet").foregroundStyle(.tertiary).padding(.vertical, 3)
            }
            ForEach(counts.prefix(5)) { count in
                PersonButton(store: store, personID: count.personID, avatarSize: 26, spacing: 10, verticalPadding: 3) { name in
                    Text(name).lineLimit(1)
                    Spacer()
                    Text(count.count.formatted()).monospacedDigit().foregroundStyle(.secondary)
                }
                .accessibilityLabel(store.personName(count.personID))
                .accessibilityValue(plural(count.count, "reaction"))
            }
        }
        .frame(minWidth: 240, maxWidth: .infinity, alignment: .leading)
    }
}

/// A person's or group's tapbacks on each side, and in a group, who reacts most.
struct ConversationReactions: View {
    let store: AppStore
    let summary: ReactionSummary
    /// The other side: the person's first name, or "Others" in a group.
    let them: String

    var body: some View {
        ReportSection(title: "Reactions") {
            if summary.isEmpty {
                Text("No reactions in this period.").foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 18) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 32) { sides }
                        VStack(alignment: .leading, spacing: 14) { sides }
                    }
                    if !summary.reactors.isEmpty { reactors }
                }
            }
        }
    }

    @ViewBuilder private var sides: some View {
        side("You", summary.mine)
        side(them, summary.theirs)
    }

    private func side(_ title: String, _ counts: [TapbackCount]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            if counts.isEmpty {
                Text("None").foregroundStyle(.tertiary)
            } else {
                TapbackStrip(counts: counts)
            }
        }
        .frame(minWidth: 220, alignment: .leading)
    }

    private var reactors: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Who reacts most").font(.subheadline).foregroundStyle(.secondary)
            ParticipantMeters(store: store, participants: Array(summary.reactors.prefix(5)))
        }
    }
}
