import UrtextCore
import SwiftUI

struct TapbackGlyph: View {
    let tapback: Tapback
    var size: CGFloat = 24

    var body: some View {
        Group {
            switch tapback {
            case .emoji(let emoji?):
                Text(emoji).font(.system(size: size * 0.85))
            case .laughed:
                laugh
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

    /// Messages draws this one as a word in the app's language: "HA" over a smaller "HA", a big 哈 with
    /// a small one at its lower right, or a single 笑.
    private var laugh: some View {
        let parts = String(localized: .reactionLaughSymbol).split(separator: "\n").map(String.init)
        return Group {
            if parts.count < 2 {
                laughText(parts.first ?? "", scale: 0.8)
            } else if parts[0].count > 1 {
                VStack(spacing: -size * 0.17) {
                    laughText(parts[0], scale: 0.5)
                    laughText(parts[1], scale: 0.4)
                }
            } else {
                HStack(alignment: .bottom, spacing: -size * 0.03) {
                    laughText(parts[0], scale: 0.62).padding(.bottom, size * 0.2)
                    laughText(parts[1], scale: 0.44)
                }
            }
        }
        .fixedSize()
    }

    private func laughText(_ text: String, scale: CGFloat) -> some View {
        Text(verbatim: text).font(.system(size: size * scale, weight: .heavy, design: .rounded))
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
                .help(.reactionTooltip(name: item.tapback.name, count: item.count))
                .accessibilityElement(children: .combine)
            }
        }
        .lineLimit(1)
    }
}

struct ReactionsCard: View {
    let store: AppStore
    let summary: ReactionSummary

    var body: some View {
        ReportSection(title: .reactions, subtitle: .includingGroups) {
            if summary.isEmpty {
                Text(.noReactions).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    if !summary.mine.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(.youReactWith).font(.subheadline).foregroundStyle(.secondary)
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
        PeopleCounts(store: store, title: .reactToYouMost, counts: summary.reactingToMe) { .reactionCount(count: $0) }
        PeopleCounts(store: store, title: .youReactToMost, counts: summary.reactedToByMe) { .reactionCount(count: $0) }
    }

    private func tile(_ item: TapbackCount) -> some View {
        VStack(spacing: 2) {
            TapbackGlyph(tapback: item.tapback, size: 28)
            Text(item.count.formatted(.number.notation(.compactName)))
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
        .help(.reactionTooltip(name: item.tapback.name, count: item.count))
        .accessibilityElement(children: .combine)
    }
}

struct ConversationReactions: View {
    let store: AppStore
    let summary: ReactionSummary
    let them: String

    var body: some View {
        ReportSection(title: .reactions) {
            if summary.isEmpty {
                Text(.noReactions).foregroundStyle(.secondary)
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
        side(String(localized: .you), summary.mine)
        side(them, summary.theirs)
    }

    private func side(_ title: String, _ counts: [TapbackCount]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            if counts.isEmpty {
                Text(.noneValue).foregroundStyle(.tertiary)
            } else {
                TapbackStrip(counts: counts)
            }
        }
        .frame(minWidth: 220, alignment: .leading)
    }

    private var reactors: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(.whoReactsMost).font(.subheadline).foregroundStyle(.secondary)
            ParticipantMeters(store: store, participants: Array(summary.reactors.prefix(5)))
        }
    }
}
