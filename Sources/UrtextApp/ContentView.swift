import UrtextCore
import SwiftUI

struct ContentView: View {
    @Bindable var store: AppStore
    let onboarding: OnboardingModel
    @State private var columnVisibility = NavigationSplitViewVisibility.automatic
    @FocusState private var isSearchFocused: Bool
    /// The section whose stack shows its pages. It trails the current section for a moment after a switch.
    @State private var settledSection: AppSection?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if onboarding.step == .finished, store.dataset != nil {
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    Sidebar(store: store)
                        .searchable(text: Bindable(store.navigation).search, placement: .sidebar, prompt: Text(.search))
                        .searchFocused($isSearchFocused)
                        .onSubmit(of: .search) {
                            store.openFirstSearchResult()
                            isSearchFocused = false
                        }
                        .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
                } detail: {
                    NavigationStack(path: path(for: store.navigation.section)) {
                        root
                            .opacity(isOpeningPages ? 0 : 1)
                            .toolbar { toolbar }
                            .navigationDestination(for: StatisticsScope.self) {
                                // Each page needs its own identity, or it keeps the last one's state and never loads its report.
                                ConversationPage(store: store, scope: $0).id($0).toolbar { toolbar }
                            }
                    }
                    .task {
                        var transaction = Transaction()
                        transaction.disablesAnimations = true
                        withTransaction(transaction) { settledSection = store.navigation.section }
                    }
                    .id(store.navigation.section)
                }
                .focusedSceneValue(\.find, FindAction {
                    columnVisibility = .all
                    isSearchFocused = true
                })
            } else {
                OnboardingView(model: onboarding)
            }
        }
        .alert(.couldNotImport, isPresented: isShowingFailure) {
            Button(.ok, role: .cancel) {}
        } message: {
            if let message = store.importFailure { Text(message) }
        }
        .fileImporter(isPresented: $store.isChoosingDatabase, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url):
                Task { await onboarding.openDatabase(url) }
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled { store.importFailure = error.localizedDescription }
            }
        }
        .environment(\.calendar, store.calendar)
        .environment(\.timeZone, store.calendar.timeZone)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { store.refreshContactAccess() }
        }
    }

    @ViewBuilder private var root: some View {
        switch store.navigation.section {
        case .overview:
            OverviewPage(store: store)
        case .people:
            PeopleList(store: store)
        case .groups:
            GroupsList(store: store)
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) { DateRangeMenu(store: store) }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            Button(.refresh, systemImage: "arrow.clockwise", action: store.reload)
                .disabled(store.isImporting)
                .help(store.databaseURL.map { .readAgain(name: $0.databaseName) } ?? .readMessagesAgain)
        }
    }

    /// Each section's stack writes only its own path, even while another section's stack replaces it.
    private func path(for section: AppSection) -> Binding<[StatisticsScope]> {
        // NavigationSplitView empties the new section's stack whenever the sidebar selection changes. The stack gets
        // its pages after that, or it would close the ones the section kept and the one a Top People row just opened.
        Binding {
            settledSection == section ? store.navigation.paths[section, default: []] : []
        } set: {
            if settledSection == section { store.navigation.paths[section] = $0 }
        }
    }

    /// Hides a section's list for the moment before its stack shows the page on top of it.
    private var isOpeningPages: Bool {
        settledSection != store.navigation.section && !store.navigation.path.isEmpty
    }

    private var isShowingFailure: Binding<Bool> {
        Binding {
            store.importFailure != nil
        } set: { isShowing in
            if !isShowing { store.importFailure = nil }
        }
    }
}

struct FindAction: Equatable {
    let action: () -> Void

    func callAsFunction() { action() }

    /// Every action a window publishes does the same thing, so a new one never needs to update the Find command.
    static func == (lhs: Self, rhs: Self) -> Bool { true }
}

extension FocusedValues {
    @Entry var find: FindAction?
}

extension AppSection {
    var title: LocalizedStringResource {
        switch self {
        case .overview: .overview
        case .people: .people
        case .groups: .groups
        }
    }

    var symbol: String {
        switch self {
        case .overview: "chart.bar.xaxis"
        case .people: "person"
        case .groups: "person.2"
        }
    }
}

private struct Sidebar: View {
    let store: AppStore

    var body: some View {
        let results = store.searchResults
        VStack(spacing: 0) {
            list(results: results)
            if store.isImporting || results == nil {
                footer
            }
        }
    }

    private func list(results: SearchResults?) -> some View {
        // Only sections are selectable. NavigationSplitView resets the detail stack whenever the sidebar
        // selection changes, so a person or group row that became selected would close the page it opened.
        List(selection: Binding<AppSection?> { store.navigation.section } set: { if let section = $0 { store.navigation.section = section } }) {
            if let results {
                if !results.people.isEmpty {
                    Section(.people) {
                        ForEach(results.people) { row($0.person, notes: $0.notes) }
                    }
                }
                if !results.groups.isEmpty {
                    Section(.groups) {
                        ForEach(results.groups) { group in
                            row(.group(group.id), name: group.conversation.name, notes: group.notes) {
                                Avatar(name: group.conversation.name, size: 20, isGroup: true)
                            }
                        }
                    }
                }
            } else {
                ForEach(AppSection.allCases) { section in
                    Label(section.title, systemImage: section.symbol).tag(section)
                }
                if !store.topPeople.isEmpty {
                    Section(.topPeopleSection) {
                        ForEach(store.topPeople) { row($0.person) }
                    }
                }
            }
        }
        .overlay {
            if let results, results.first == nil {
                if store.isCalculating {
                    ProgressView().controlSize(.small)
                } else {
                    ContentUnavailableView.search(text: store.navigation.search)
                }
            }
        }
    }

    private func row(_ person: Person, notes: [String] = []) -> some View {
        row(.person(person.id), name: person.name, notes: notes) {
            Avatar(name: person.name, size: 20, photo: store.contactPhoto(for: person.id))
        }
    }

    private func row(_ scope: StatisticsScope, name: String, notes: [String], @ViewBuilder avatar: () -> Avatar) -> some View {
        Button { store.show(scope) } label: {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).lineLimit(1)
                    ForEach(notes, id: \.self) { note in
                        Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(note)
                    }
                }
            } icon: {
                avatar()
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            // Reaches into the row's side margins. The list would cut it off at the top and bottom ones, so the
            // label has those instead.
            .contentShape(.rect.inset(by: -20))
        }
        .buttonStyle(.plain)
        .listRowInsets(.vertical, 0)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 2) {
            if store.isImporting {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(.readingMessages).frame(maxWidth: .infinity, alignment: .leading)
                    Button(.stopReading, systemImage: "xmark.circle.fill", action: store.cancelLoading)
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                }
            } else if let url = store.databaseURL, let dataset = store.dataset {
                Text(url.databaseName).lineLimit(1).truncationMode(.middle)
                Text(.importedWhen(when: DateLabels.relative(dataset.importedAt, calendar: store.calendar)))
                    .foregroundStyle(.secondary)
                let warnings = dataset.notes.compactMap(ImportWarning.init)
                if !warnings.isEmpty {
                    ImportWarningsButton(warnings: warnings)
                }
            }
        }
        .font(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}

private struct ImportWarningsButton: View {
    let warnings: [ImportWarning]
    @State private var isShowingWarnings = false

    var body: some View {
        Button { isShowingWarnings = true } label: {
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                Text(.importWarningCount(count: warnings.count)).fontWeight(.medium)
                Image(systemName: "chevron.forward")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 2)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isShowingWarnings, arrowEdge: .leading) {
            VStack(alignment: .leading, spacing: 12) {
                Text(.importWarnings).font(.headline).accessibilityAddTraits(.isHeader)
                ForEach(warnings.indices, id: \.self) { index in
                    if index > 0 { Divider() }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(warnings[index].title).font(.body.weight(.medium))
                        Text(warnings[index].detail).font(.callout).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .textSelection(.enabled)
            .frame(width: 296, alignment: .leading)
            .padding(18)
        }
    }
}

private struct DateRangeMenu: View {
    @Bindable var store: AppStore
    @State private var isEditingCustom = false
    @State private var start = Date.now
    @State private var end = Date.now

    private var customTitle: String { store.periodDescription ?? String(localized: DatePreset.custom.title) }

    var body: some View {
        Menu {
            Picker(.periodPicker, selection: Binding { store.displayedPreset } set: { store.choose($0) }) {
                ForEach(DatePreset.allCases.filter { $0 != .custom }) { Text($0.title).tag($0) }
                if store.displayedPreset == .custom { Text(customTitle).tag(DatePreset.custom) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            Button(.customRange) { isEditingCustom = true }
        } label: {
            Label(store.displayedPreset == .custom ? customTitle : String(localized: store.displayedPreset.title), systemImage: "calendar")
                .labelStyle(.titleAndIcon)
        }
        .help(.choosePeriod)
        .onChange(of: isEditingCustom) { _, isEditing in
            // Start from the period on screen.
            guard isEditing, let range = store.range else { return }
            start = range.start
            end = store.calendar.date(byAdding: .day, value: -1, to: range.end) ?? range.end
        }
        .popover(isPresented: $isEditingCustom, arrowEdge: .bottom) {
            VStack(alignment: .trailing, spacing: 0) {
                Form {
                    let today = Date.now
                    DatePicker(.rangeFrom, selection: $start, in: ...today, displayedComponents: .date)
                    DatePicker(.rangeTo, selection: $end, in: min(start, today)...today, displayedComponents: .date)
                }
                .formStyle(.grouped)
                .scrollDisabled(true)
                HStack {
                    Button(.cancel, role: .cancel) { isEditingCustom = false }
                    Button(.apply) {
                        isEditingCustom = false
                        store.chooseCustomRange(from: start, through: end)
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(end < start)
                }
                .padding([.horizontal, .bottom], 20)
            }
            .frame(width: 300)
        }
    }
}
