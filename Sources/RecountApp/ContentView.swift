import SwiftUI
import RecountCore

struct ContentView: View {
    @Bindable var store: AppStore
    let onboarding: OnboardingModel
    @State private var handledSearchFocusRequest = 0
    @State private var visitedSections: Set<AppSection> = []
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        Group {
            if onboarding.step == .finished, let dataset = store.dataset {
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    sidebar(for: dataset)
                        .navigationSplitViewColumnWidth(min: 164, ideal: 196, max: 240)
                } detail: {
                    ZStack {
                        ForEach(AppSection.allCases) { section in
                            if section == store.section || visitedSections.contains(section) {
                                pane(for: section)
                                    .activePane(section == store.section)
                            }
                        }
                    }
                    .onChange(of: store.section, initial: true) { _, section in
                        visitedSections.insert(section)
                    }
                    .background(RecountStyle.background)
                    .safeAreaInset(edge: .top, spacing: 0) { importNotice }
                    .safeAreaInset(edge: .bottom, spacing: 0) { statusBar(for: dataset) }
                    .navigationTitle(windowTitle)
                    .toolbar { reportToolbar }
                }
            } else {
                OnboardingView(model: onboarding)
                    .onAppear { visitedSections.removeAll() }
            }
        }
        .navigationTitle(windowTitle)
        .onChange(of: store.dataset != nil) { _, hasData in onboarding.datasetChanged(hasData: hasData) }
        .sheet(isPresented: $store.showImport) { ImportView(store: store, onboarding: onboarding) }
        .sheet(isPresented: $store.showImportNotes) { ImportNotesView(store: store) }
        .sheet(isPresented: $store.showPrivacy) {
            VStack(alignment: .trailing, spacing: 0) {
                PrivacyView(store: store, showCountingDetails: true)
                Button("Done") { store.showPrivacy = false }.keyboardShortcut(.defaultAction).padding(.top, 20)
            }.padding(28).frame(width: 630)
        }
        .alert("Recount couldn’t import this database", isPresented: Binding(get: { store.errorMessage != nil && !store.showImport }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("OK", role: .cancel) { store.errorMessage = nil }
        } message: { Text(store.errorMessage ?? "") }
        .environment(\.calendar, store.calendar)
        .environment(\.timeZone, store.calendar.timeZone)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { store.refreshContactsAccess() }
        }
    }

    @ToolbarContentBuilder private var reportToolbar: some ToolbarContent {
        if store.canGoBack {
            ToolbarItem(placement: .navigation) {
                Button { store.goBack() } label: { Label("Back", systemImage: "chevron.left") }
                    .help("Back to the list (⌘[)")
            }
        }
        if #available(macOS 26, *) {
            ToolbarSpacer(.flexible, placement: .primaryAction)
        }
        ToolbarItem(placement: .primaryAction) { DateRangeSelector(store: store) }
        ToolbarItem(placement: .primaryAction) {
            Button { store.reimport() } label: {
                if store.isImporting { ProgressView().controlSize(.small) }
                else { Image(systemName: "arrow.clockwise") }
            }
            .accessibilityLabel(store.isImporting ? "Refreshing Messages" : "Refresh Messages")
            .help("Refresh \(store.sourceDescription ?? "Messages") (⌘R)").disabled(store.isImporting)
        }
        if store.section != .overview {
            ToolbarItem(placement: .primaryAction) {
                NativeSearchField(text: $store.search,
                                  placeholder: store.section == .people ? "Search people" : "Search groups",
                                  focusRequest: store.searchFocusRequest,
                                  handledFocusRequest: $handledSearchFocusRequest,
                                  allowsRequestedFocus: store.searchFocusSection == store.section,
                                  onBeginEditing: { store.goBack() })
                    .frame(minWidth: 140, idealWidth: 200, maxWidth: 240)
                    .fixedSize(horizontal: false, vertical: true)
                    .help("Search \(store.section.rawValue.lowercased()) (⌘F)")
            }
        }
    }

    private func sidebar(for dataset: MessageDataset) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                RecountMark(size: 32)
                Text("Recount")
                    .font(.system(size: 24, weight: .medium, design: .serif))
            }
            .accessibilityElement(children: .combine)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 18)

            List(selection: Binding<AppSection?>(
                get: { store.section },
                set: { if let section = $0 { store.navigate(to: section) } }
            )) {
                ForEach(AppSection.allCases) { section in
                    Label(section.rawValue, systemImage: section.symbol)
                        .tag(section)
                }
            }
            .listStyle(.sidebar)
            .accessibilityLabel("Sections")

            VStack(alignment: .leading, spacing: 12) {
                Divider()
                sourceLabel(for: dataset)
                if !store.isDemo {
                    Text("Imported \(dataset.importedAt.formatted(.relative(presentation: .named)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button { store.showImport = true } label: {
                        Label("Import…", systemImage: "square.and.arrow.down")
                    }
                    .help("Import Messages (⌘O)")
                    .accessibilityLabel("Import Messages")
                    .disabled(store.isImporting)
                    Spacer()
                    SettingsLink { Image(systemName: "gearshape") }
                        .help("Settings")
                        .accessibilityLabel("Settings")
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
    }

    private func sourceLabel(for dataset: MessageDataset) -> some View {
        Label(store.sourceDescription ?? dataset.sourceName,
              systemImage: store.isDemo ? "square.stack.3d.up" : "externaldrive")
            .font(.callout.weight(.medium))
            .lineLimit(1)
            .help(store.sourcePath ?? dataset.sourceName)
    }

    @ViewBuilder private func pane(for section: AppSection) -> some View {
        switch section {
        case .overview:
            StatisticsScrollView {
                if let report = store.overviewReport {
                    OverviewView(store: store, report: report)
                } else {
                    ProgressView("Calculating statistics…").frame(maxWidth: .infinity, minHeight: 220)
                }
            }
        case .people:
            ZStack {
                PeopleView(store: store)
                    .activePane(store.selectedPersonID == nil)
                if let person = store.selectedPerson {
                    StatisticsScrollView {
                        if let report = store.report(for: .person(person.id)) {
                            PersonDetailView(store: store, person: person, report: report)
                        } else {
                            ProgressView("Loading statistics…").frame(maxWidth: .infinity, minHeight: 220)
                        }
                    }.id(person.id)
                }
            }
        case .groups:
            ZStack {
                GroupsView(store: store)
                    .activePane(store.selectedGroupID == nil)
                if let group = store.selectedGroup {
                    StatisticsScrollView {
                        if let report = store.report(for: .group(group.id)) {
                            GroupDetailView(store: store, group: group, report: report)
                        } else {
                            ProgressView("Loading statistics…").frame(maxWidth: .infinity, minHeight: 220)
                        }
                    }.id(group.id)
                }
            }
        }
    }

    @ViewBuilder private func statusBar(for dataset: MessageDataset) -> some View {
        if columnVisibility == .detailOnly || !store.importNotes.isEmpty || store.isImporting ||
            store.isCalculating || store.isResolvingContacts || store.exclusionChange != nil {
            VStack(alignment: .leading, spacing: 8) {
                if columnVisibility == .detailOnly || !store.importNotes.isEmpty {
                    HStack {
                        if columnVisibility == .detailOnly { sourceLabel(for: dataset) }
                        Spacer()
                        if !store.importNotes.isEmpty {
                            Button("Import notes (\(store.importNotes.count))") { store.showImportNotes = true }
                                .buttonStyle(.link)
                        }
                    }
                }
                if store.isImporting || store.isCalculating || store.isResolvingContacts {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(store.importStatus ?? (store.isCalculating ? "Calculating statistics…" : "Refreshing names & photos…"))
                        Spacer()
                        if store.isImporting { Button("Cancel", action: store.cancelImport) }
                    }
                }
                if let change = store.exclusionChange {
                    HStack(spacing: 12) {
                        Label(change.message, systemImage: change.wasExcluded ? "eye" : "eye.slash")
                            .lineLimit(2)
                        Spacer()
                        Button("Undo", action: store.undoExclusion)
                        Button { store.exclusionChange = nil } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain).accessibilityLabel("Dismiss exclusion notification")
                    }
                }
            }
            .font(.callout).padding(.horizontal, 20).padding(.vertical, 7)
            .background(.regularMaterial)
            .overlay(alignment: .top) { Divider() }
        }
    }

    @ViewBuilder private var importNotice: some View {
        if !store.importNotes.isEmpty && !store.importNotesDismissed {
            HStack(spacing: 10) {
                Image(systemName: "info.circle").foregroundStyle(.secondary)
                Text("Imported with \(store.importNotes.count) \(store.importNotes.count == 1 ? "note" : "notes") about the available statistics.")
                Spacer()
                Button("Review notes") { store.showImportNotes = true }
                Button { store.importNotesDismissed = true } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).accessibilityLabel("Dismiss import summary")
            }
            .font(.callout).padding(.horizontal, 20).padding(.vertical, 10)
            .background(.regularMaterial)
            .overlay(alignment: .bottom) { Divider() }
        }
    }

    private var windowTitle: String {
        guard onboarding.step == .finished, store.dataset != nil else { return "Recount" }
        if store.section == .people, let person = store.selectedPerson { return person.name }
        if store.section == .groups, let group = store.selectedGroup { return group.name }
        return store.section.rawValue
    }
}

private extension View {
    func activePane(_ active: Bool) -> some View {
        opacity(active ? 1 : 0)
            .allowsHitTesting(active)
            .disabled(!active)
            .accessibilityHidden(!active)
            .zIndex(active ? 1 : 0)
    }
}

private struct StatisticsScrollView<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) { content }
                .padding(24)
                .frame(maxWidth: 1280, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
    }
}

struct DateRangeSelector: View {
    @Bindable var store: AppStore
    @State private var showCustom = false
    @State private var start = Date.now
    @State private var end = Date.now
    var body: some View {
        Menu {
            Picker("Date range", selection: Binding(
                get: { store.preset },
                set: { preset in
                    guard preset != store.preset else { return }
                    store.preset = preset
                    store.refreshStatistics()
                }
            )) {
                ForEach(DatePreset.allCases.filter { $0 != .custom }) { preset in
                    Text(preset.rawValue).tag(preset)
                }
                if store.preset == .custom {
                    Text(store.periodDescription ?? "Custom").tag(DatePreset.custom)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Button(store.preset == .custom ? "Edit Custom Range…" : "Custom…") {
                start = store.customStart
                end = store.customEnd
                showCustom = true
            }
        } label: {
            Label(store.preset == .custom ? store.periodDescription ?? "Custom" : store.preset.rawValue,
                  systemImage: "calendar")
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
        }
        .help("\(store.periodDescription ?? store.preset.rawValue). Date range for all statistics, using \(store.timezoneLabel).")
        .popover(isPresented: $showCustom) {
            VStack(alignment: .leading, spacing: 17) {
                Text("Custom date range").font(.headline)
                DatePicker("From", selection: $start, displayedComponents: .date)
                DatePicker("Through", selection: $end, in: start..., displayedComponents: .date)
                Text("Includes both dates, using \(store.timezoneLabel).")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Cancel") { showCustom = false }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Apply") {
                        store.customStart = start; store.customEnd = end; store.preset = .custom
                        showCustom = false; store.refreshStatistics()
                    }.buttonStyle(.borderedProminent).disabled(end < start).keyboardShortcut(.defaultAction)
                }
            }.padding(20).frame(width: 340)
        }
    }
}

struct PageHeader: View {
    let title: String
    var subtitle: String? = nil
    var accessory: String? = nil
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 20) {
                heading.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                if let accessory { Text(accessory).font(.callout).foregroundStyle(.secondary).fixedSize() }
            }
            VStack(alignment: .leading, spacing: 8) {
                heading
                if let accessory { Text(accessory).font(.callout).foregroundStyle(.secondary) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.largeTitle.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .textSelection(.enabled)
            if let subtitle { Text(subtitle).font(.callout).foregroundStyle(.secondary) }
        }
    }
}
