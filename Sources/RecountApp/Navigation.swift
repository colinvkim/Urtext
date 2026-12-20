import Observation
import RecountCore

enum AppSection: String, CaseIterable, Identifiable {
    case overview, people, groups
    var id: Self { self }
}

/// Where the user is: the section, the pages open in each one, the sidebar search, the selected rows, and whose
/// emoji every page shows.
@MainActor @Observable
final class Navigation {
    var section: AppSection = .overview
    var paths: [AppSection: [StatisticsScope]] = [:]
    /// The sidebar search, which Find focuses from any page.
    var search = ""
    var peopleSelection: String?
    var groupSelection: String?
    var emojiSource: EmojiSource = .all

    /// The pages pushed onto the current section.
    var path: [StatisticsScope] {
        get { paths[section] ?? [] }
        set { paths[section] = newValue }
    }

    /// Pushes a page onto the current section's stack.
    func push(_ scope: StatisticsScope) {
        guard path.last != scope else { return }
        paths[section, default: []].append(scope)
    }

    /// Shows a person on People, or a group on Groups, as the one page on that stack with its row selected.
    func reveal(_ scope: StatisticsScope) {
        switch scope {
        case .all: return
        case .person(let id): section = .people; peopleSelection = id
        case .group(let id): section = .groups; groupSelection = id
        }
        path = [scope]
    }

    /// Replaces each page and selection with what `current` says it shows as now. Nil means the data no longer
    /// has it, which also closes the pages pushed after it.
    func reconcile(_ current: (StatisticsScope) -> StatisticsScope?) {
        for (section, path) in paths {
            var kept: [StatisticsScope] = []
            for scope in path {
                guard let scope = current(scope) else { break }
                if kept.last != scope { kept.append(scope) }
            }
            if kept != path { paths[section] = kept }
        }
        if let id = peopleSelection {
            if case .person(let shown) = current(.person(id)) { peopleSelection = shown } else { peopleSelection = nil }
        }
        if let id = groupSelection, current(.group(id)) == nil { groupSelection = nil }
    }

    func reset() {
        section = .overview
        paths = [:]
        search = ""
        peopleSelection = nil
        groupSelection = nil
        emojiSource = .all
    }
}
