import RecountCore
import SwiftUI

struct ContentView: View {
    @Bindable var store: AppStore
    let onboarding: OnboardingModel
    @State private var columnVisibility = NavigationSplitViewVisibility.automatic
    @FocusState private var isSearchFocused: Bool
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if onboarding.step == .finished, store.dataset != nil {
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    Sidebar(store: store, onboarding: onboarding)
                        .searchable(text: $store.search, placement: .sidebar, prompt: "Search")
                        .searchFocused($isSearchFocused)
                        .onSubmit(of: .search) {
                            store.openFirstSearchResult()
                            isSearchFocused = false
                        }
                        .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
                } detail: {
                    NavigationStack(path: path(for: store.section)) {
                        root
                            .toolbar { toolbar }
                            .navigationDestination(for: StatisticsScope.self) {
                                ConversationPage(store: store, scope: $0).toolbar { toolbar }
                            }
                    }
                    .id(store.section)
                }
                .focusedSceneValue(\.find, FindAction {
                    columnVisibility = .all
                    isSearchFocused = true
                })
            } else {
                OnboardingView(model: onboarding)
            }
        }
        .onChange(of: store.dataset != nil) { _, hasData in onboarding.datasetChanged(hasData: hasData) }
        .alert("Couldn’t Import Messages", isPresented: isShowingFailure) {
            Button("OK") { store.importState = .idle }
        } message: {
            if case .failed(let message) = store.importState { Text(message) }
        }
        .fileImporter(isPresented: $store.isChoosingDatabase, allowedContentTypes: [.data]) { result in
            guard case .success(let url) = result else { return }
            Task { await onboarding.openDatabase(url) }
        }
        .environment(\.calendar, store.calendar)
        .environment(\.timeZone, store.calendar.timeZone)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { store.refreshContactAccess() }
        }
        #if DEBUG
        .modifier(ScreenshotArguments(store: store))
        #endif
    }

    @ViewBuilder private var root: some View {
        switch store.section {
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
            Button("Refresh", systemImage: "arrow.clockwise", action: store.reload)
                .disabled(store.importState.isLoading)
                .help("Read \(store.source?.name ?? "messages") again")
        }
    }

    /// Each section's stack writes only its own path, even while another section's stack replaces it.
    private func path(for section: AppSection) -> Binding<[StatisticsScope]> {
        Binding { store.paths[section, default: []] } set: { store.paths[section] = $0 }
    }

    private var isShowingFailure: Binding<Bool> {
        Binding {
            if case .failed = store.importState { true } else { false }
        } set: { isShowing in
            if !isShowing { store.importState = .idle }
        }
    }
}

/// Shows the sidebar and focuses its search field.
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
    var title: String {
        switch self {
        case .overview: "Overview"
        case .people: "People"
        case .groups: "Groups"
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
    @Bindable var store: AppStore
    let onboarding: OnboardingModel

    var body: some View {
        let results = store.searchResults
        // Only sections are selectable. NavigationSplitView resets the detail stack whenever the sidebar
        // selection changes, so a person or group row that became selected would close the page it opened.
        List(selection: Binding<AppSection?> { store.section } set: { if let section = $0 { store.section = section } }) {
            if let results {
                if !results.people.isEmpty {
                    Section("People") {
                        ForEach(results.people) { row($0.person) }
                    }
                }
                if !results.groups.isEmpty {
                    Section("Groups") {
                        ForEach(results.groups) { group in
                            Button { store.show(.group(group.id)) } label: {
                                Label {
                                    Text(group.conversation.name)
                                } icon: {
                                    Avatar(name: group.conversation.name, size: 20, isGroup: true)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } else {
                ForEach(AppSection.allCases) { section in
                    Label(section.title, systemImage: section.symbol).tag(section)
                }
                if !store.topPeople.isEmpty {
                    Section("Top People") {
                        ForEach(store.topPeople) { row($0.person) }
                    }
                }
            }
        }
        .overlay {
            if let results, results.first == nil { ContentUnavailableView.search(text: store.search) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
    }

    private func row(_ person: Person) -> some View {
        Button { store.show(.person(person.id)) } label: {
            Label {
                Text(person.name)
            } icon: {
                Avatar(name: person.name, size: 20, photo: store.contactPhoto(for: person.id))
            }
        }
        .buttonStyle(.plain)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 2) {
            if case .loading(let source) = store.importState {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(source == .sample ? "Making sample data…" : "Reading messages…")
                    Spacer(minLength: 0)
                    Button("Stop", systemImage: "xmark.circle.fill", action: store.cancelLoading)
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                }
            } else if let source = store.source, let dataset = store.dataset {
                Text(source.name).lineLimit(1).truncationMode(.middle)
                if source == .sample {
                    Button("Use My Messages") { Task { await onboarding.importMessages() } }
                        .buttonStyle(.link)
                } else {
                    Text("Imported \(dataset.importedAt, format: .relative(presentation: .named))")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .font(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}

/// The period every number on screen covers.
private struct DateRangeMenu: View {
    @Bindable var store: AppStore
    @State private var isEditingCustom = false
    @State private var start = Date.now
    @State private var end = Date.now

    var body: some View {
        Menu {
            Picker("Period", selection: Binding { store.preset } set: { choose($0) }) {
                ForEach(DatePreset.allCases.filter { $0 != .custom }) { Text($0.title).tag($0) }
                if store.preset == .custom { Text(store.periodDescription ?? "Custom").tag(DatePreset.custom) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            Button("Custom Range…") { isEditingCustom = true }
        } label: {
            Label(store.preset == .custom ? "Custom" : store.preset.title, systemImage: "calendar")
                .labelStyle(.titleAndIcon)
        }
        .help("Choose the period")
        #if DEBUG
        .task { if UserDefaults.standard.bool(forKey: "RecountCustomRange") { isEditingCustom = true } }
        #endif
        .onChange(of: isEditingCustom) { _, isEditing in
            // Start from the period on screen.
            guard isEditing, let range = store.range else { return }
            start = range.start
            end = store.calendar.date(byAdding: .day, value: -1, to: range.end) ?? range.end
        }
        .popover(isPresented: $isEditingCustom, arrowEdge: .bottom) {
            VStack(alignment: .trailing, spacing: 0) {
                Form {
                    DatePicker("From", selection: $start, displayedComponents: .date)
                    DatePicker("To", selection: $end, in: start..., displayedComponents: .date)
                }
                .formStyle(.grouped)
                .scrollDisabled(true)
                HStack {
                    Button("Cancel", role: .cancel) { isEditingCustom = false }
                    Button("Apply") {
                        store.customStart = start
                        store.customEnd = end
                        isEditingCustom = false
                        choose(.custom)
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(end < start)
                }
                .padding([.horizontal, .bottom], 20)
            }
            .frame(width: 300)
        }
    }

    private func choose(_ preset: DatePreset) {
        guard preset != store.preset || preset == .custom else { return }
        store.preset = preset
        store.refreshStatistics()
    }
}

#if DEBUG
/// Launch arguments that set up a screen for screenshots:
/// `-RecountSection people`, `-RecountOpen person:<id>` or `group:<id>`, `-RecountHide person:<id>`, `-RecountSeparate <person id>`,
/// `-RecountSearch <text>`, `-RecountAppearance dark`, `-RecountSettings YES`, `-RecountCustomRange YES`, `-RecountWindowWidth 820`.
private struct ScreenshotArguments: ViewModifier {
    let store: AppStore
    @State private var isApplied = false
    @Environment(\.openSettings) private var openSettings

    private static func scope(_ argument: String) -> StatisticsScope? {
        let parts = argument.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        return parts[0] == "group" ? .group(parts[1]) : .person(parts[1])
    }

    func body(content: Content) -> some View {
        content
            .task {
                switch UserDefaults.standard.string(forKey: "RecountAppearance") {
                case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
                case "light": NSApp.appearance = NSAppearance(named: .aqua)
                default: break
                }
                if UserDefaults.standard.bool(forKey: "RecountSettings") { openSettings() }
                let width = UserDefaults.standard.double(forKey: "RecountWindowWidth")
                if width > 0, let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }) {
                    var frame = window.frame
                    frame.size.width = width
                    window.setFrame(frame, display: true)
                }
            }
            .onChange(of: store.overviewReport != nil) { _, ready in
                guard ready, !isApplied else { return }
                isApplied = true
                let defaults = UserDefaults.standard
                if let section = defaults.string(forKey: "RecountSection").flatMap(AppSection.init(rawValue:)) {
                    store.section = section
                }
                if let scope = defaults.string(forKey: "RecountHide").flatMap(Self.scope) { store.setHidden(true, scope) }
                if let id = defaults.string(forKey: "RecountSeparate") { store.setAddressesSeparate(true, for: id) }
                if let scope = defaults.string(forKey: "RecountOpen").flatMap(Self.scope) { store.open(scope) }
                if let search = defaults.string(forKey: "RecountSearch") { store.search = search }
            }
    }
}
#endif
