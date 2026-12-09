import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct RecountMark: View {
    let size: CGFloat

    var body: some View {
        let heights: [CGFloat] = [0.22, 0.40, 0.29, 0.52]
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .fill(RecountStyle.forestFill)
            HStack(alignment: .bottom, spacing: size * 0.065) {
                ForEach(heights.indices, id: \.self) { index in
                    RoundedRectangle(cornerRadius: size * 0.025)
                        .fill(index == 2 ? Color(red: 0.76, green: 0.85, blue: 0.73)
                                         : Color(red: 0.98, green: 0.97, blue: 0.90))
                        .frame(width: size * 0.105, height: size * heights[index])
                }
            }
            .padding(.bottom, size * 0.24)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct WelcomeView: View {
    let store: AppStore

    var body: some View {
        VStack(spacing: 24) {
            RecountMark(size: 82)
            VStack(spacing: 8) {
                Text("Recount")
                    .font(.system(size: 54, design: .serif))
                    .accessibilityAddTraits(.isHeader)
                Text("Explore your Messages history privately on this Mac.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: 10) {
                Button { store.showImport = true } label: {
                    Label("Import Messages…", systemImage: "folder")
                }
                .buttonStyle(.borderedProminent)
                .tint(RecountStyle.forestFill)
                Button("View Sample Data", action: store.loadDemo)
                    .buttonStyle(.bordered)
            }
            .controlSize(.large)
            .disabled(store.isImporting)
            if store.isImporting {
                ProgressView(store.importStatus ?? "Preparing sample data…")
                    .controlSize(.small)
            } else {
                Button { store.showPrivacy = true } label: {
                    Label("Privacy & Data", systemImage: "lock")
                }
                .buttonStyle(.link)
                .help("Learn how Recount keeps your data on this Mac")
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RecountStyle.background)
    }
}

struct ImportView: View {
    @Bindable var store: AppStore
    @State private var source = ImportSource.local
    @State private var analyzeEmojis = false

    private enum ImportSource: String, CaseIterable, Identifiable {
        case local = "Messages on this Mac", copy = "Database copy"
        var id: Self { self }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                Text("Import Messages").font(.title2.weight(.semibold))
                Spacer()
                Button(action: cancelImport) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Cancel import").help("Cancel import (Esc)")
            }
            VStack(alignment: .leading, spacing: 9) {
                Text("Recount reads dates, senders, and conversation details without changing the database. Import reads message text only if you enable emoji analysis below. You can also count words later in a conversation. Attachment contents aren’t read.")
                    .font(.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).lineSpacing(3)
                Text("Imported data stays in memory until you quit. Nothing is uploaded.")
                    .font(.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).lineSpacing(3)
            }
            Picker("Import source", selection: $source) {
                ForEach(ImportSource.allCases) { source in Text(source.rawValue).tag(source) }
            }.pickerStyle(.segmented).disabled(store.isImporting)
            VStack(alignment: .leading, spacing: 7) {
                Toggle("Analyze emojis in message text", isOn: $analyzeEmojis)
                    .disabled(store.isImporting)
                Text("Processes available plain text on this Mac and keeps only emoji counts. Messages stored only as formatted text aren’t analyzed, so rankings may be incomplete.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if source == .local {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Import the history available in Messages on this Mac.")
                        .font(.body).fixedSize(horizontal: false, vertical: true)
                    DisclosureGroup("Allow access to Messages") {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("To read your local Messages database, enable Recount in System Settings → Privacy & Security → Full Disk Access. If you change this permission, quit and reopen Recount before importing.")
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).lineSpacing(3)
                            Link("Open Full Disk Access Settings",
                                 destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                        }.padding(.top, 8)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Choose a copy of the Messages database, usually named chat.db.")
                        .font(.body).fixedSize(horizontal: false, vertical: true)
                    Text("Keep matching chat.db-wal and chat.db-shm files in the same folder if they came with your copy. They can contain recent history.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).lineSpacing(3)
                }
            }
            Text("Only local history is included. Messages stored only in iCloud may be missing.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                if store.isImporting {
                    ProgressView().controlSize(.small)
                    Text(store.importStatus ?? "Importing…").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel Import", action: cancelImport)
                } else {
                    Spacer()
                    Button(source == .local ? "Import Messages" : "Choose Database…") {
                        if source == .local { Task { await store.importDefaultMessages(analyzeEmojis: analyzeEmojis) } }
                        else { store.chooseDatabase() }
                    }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
            }
        }.padding(30).frame(width: 560).interactiveDismissDisabled(store.isImporting)
            .onAppear { analyzeEmojis = !store.isDemo && store.dataset?.emojiAnalysisEnabled == true }
            .fileImporter(isPresented: $store.showDatabasePicker, allowedContentTypes: [.item]) { result in
                switch result {
                case .success(let url):
                    Task { @MainActor in
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        await store.importMessages(from: url, analyzeEmojis: analyzeEmojis)
                    }
                case .failure(let error):
                    if (error as? CocoaError)?.code != .userCancelled { store.errorMessage = error.localizedDescription }
                }
            }
            .alert("Recount couldn’t import this database", isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
                Button("OK", role: .cancel) { store.errorMessage = nil }
            } message: { Text(store.errorMessage ?? "") }
    }

    private func cancelImport() {
        store.cancelImport()
        store.showImport = false
    }
}

struct ContactsSetupPrompt: View {
    @Bindable var store: AppStore

    var body: some View {
        if store.canOfferContactsSetup {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "person.crop.circle.badge.checkmark")
                    .font(.title2).foregroundStyle(RecountStyle.forest)
                VStack(alignment: .leading, spacing: 5) {
                    Text("Show contact names and photos").font(.headline)
                    Text("Optionally match phone numbers and email addresses using Contacts on this Mac.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    ContactsAccessAction(store: store).padding(.top, 4)
                }
                Spacer(minLength: 0)
                Button { store.contactsSetupDismissed = true } label: {
                    Image(systemName: "xmark").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain).accessibilityLabel("Dismiss Contacts suggestion")
                .help("You can enable Contacts later in Settings")
            }
            .padding(14)
            .background(RecountStyle.forest.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
            .onAppear { store.refreshContactsAccess() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                store.refreshContactsAccess()
            }
        }
    }
}

private struct ContactsAccessAction: View {
    let store: AppStore

    var body: some View {
        HStack(spacing: 8) {
            switch store.contactsAccess {
            case .denied, .restricted:
                Link(store.contactsActionTitle,
                     destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts")!)
            case .notDetermined, .authorized:
                Button(store.isResolvingContacts ? "Loading names & photos…" : store.contactsActionTitle) {
                    Task { await store.resolveContacts() }
                }
            }
            if store.isResolvingContacts { ProgressView().controlSize(.small) }
        }
        .disabled(store.isResolvingContacts || store.isImporting || store.isDemo || store.dataset == nil)
    }
}

struct ImportNotesView: View {
    @Bindable var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Import notes").font(.title2.weight(.semibold))
            Text("Some source records need extra context when interpreting your statistics.")
                .font(.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let source = store.sourceDescription {
                Label(source, systemImage: "externaldrive").font(.callout).textSelection(.enabled)
            }
            ScrollView {
                ImportNotesList(notes: store.importNotes)
            }.frame(maxHeight: 360)
            HStack {
                Spacer()
                Button("Done") { store.showImportNotes = false }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(28).frame(width: 560)
    }
}

private struct ImportNotesList: View {
    let notes: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(notes.enumerated()), id: \.offset) { _, note in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle").foregroundStyle(.secondary)
                    Text(note).font(.callout).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

struct PrivacyView: View {
    @Bindable var store: AppStore
    @State var showCountingDetails = false
    @State private var confirmForget = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 21) {
                Text("Privacy & Data").font(.title2.weight(.semibold))
                Text("Recount reads message metadata and, if you choose, counts words or analyzes emojis in available plain text without changing the database. It has no network features or analytics. Imported data, word and emoji counts, contact names, and photos are cleared when you quit; local person and group labels and exclusions are saved on this Mac.")
                    .font(.body).foregroundStyle(.secondary).lineSpacing(3)
                if let source = store.sourceDescription {
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Imported source").font(.headline)
                        Text(source).font(.body).textSelection(.enabled)
                        if let path = store.sourcePath {
                            Text(path).font(.caption.monospaced()).foregroundStyle(.secondary)
                                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                        Text(store.isDemo ? "Sample data is generated locally and never reads Messages or Contacts." : "Refresh Messages reads this source again to include new history.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    Text("Contact names & photos").font(.headline)
                    Text("Use Contacts to show names and saved photos for phone numbers and email addresses. Names and photos refresh on import. You can also set a local label in a person’s detail view.")
                        .font(.body).foregroundStyle(.secondary)
                    ContactsAccessAction(store: store)
                    Text(contactsAccessDescription).font(.caption).foregroundStyle(.secondary)
                    if let message = store.contactsMessage { Text(message).font(.caption).foregroundStyle(.secondary) }
                }
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    Text("Emoji analysis").font(.headline)
                    Text(store.isDemo ? "Sample emoji counts are generated locally." : (store.dataset?.emojiAnalysisEnabled == true ? "Enabled for the current import. Refresh Messages keeps this choice." : "Off. Enable it in Import Messages to see emoji rankings."))
                        .font(.body)
                    Text("Only emoji counts are kept; message text is discarded after counting. Formatted message bodies, subjects, and attachments aren’t read. Coverage appears beside the rankings. Reimport with analysis off to remove emoji counts from the loaded data.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    Text("Word counts").font(.headline)
                    Text("Choose Count in a person or group conversation to search available plain text for the selected dates. Searches ignore capitalization and match whole words, including repeated uses in one message. Text is discarded after counting; search words and results stay in memory. Formatted-only messages and attachments aren’t searched, and each result reports its coverage.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                DisclosureGroup("How statistics are counted", isExpanded: $showCountingDetails) {
                    VStack(alignment: .leading, spacing: 12) {
                        definition("One message", "One sent or received message, including attachment-only messages. Multiple parts or attachments still count as one.")
                        definition("Other activity", "Reactions and system events have separate counts. Edits keep the message’s original date and count. The separate edit count uses its latest available edit time, not a full edit history.")
                        definition("People & groups", "People includes direct conversations only. A group message counts once in its group. Excluding a person removes their direct messages; their group messages remain included.")
                        definition("Active days", "A calendar day with at least one included message. “Days you both sent messages” counts days with at least one message in each direction.")
                        definition("Highlights & monthly leaders", "Highlights use computed statistics for the selected period. Monthly leaders count direct messages sent and received, combine a person’s direct conversations, and show ties. Partial months include only the selected dates.")
                        definition("Emojis", "Each emoji occurrence in available plain text counts, including repeats within a message. Sent and received rankings are separate. Joined emoji, flags, and skin-tone variants stay intact. Reactions, system events, and separate edit events don’t contribute.")
                        definition("Dates & comparisons", "Date boundaries use \(store.timezoneLabel) for this session. This year compares the same calendar dates last year. Last year compares the previous two calendar years; Past 12 months compares two rolling 12-month periods. Custom compares the preceding equal number of calendar days. Comparisons require enough earlier local history. All time has no comparison.")
                        definition("Available history", "First and latest available dates refer to imported local history. iCloud storage, deletions, and the source database can leave gaps. Local history can include iMessage, SMS, MMS, and RCS.")
                    }.padding(.top, 10)
                }
                if !store.importNotes.isEmpty {
                    DisclosureGroup("Import notes (\(store.importNotes.count))") {
                        ImportNotesList(notes: store.importNotes).padding(.top, 10)
                    }
                }
                if store.excludedCount > 0 {
                    Divider()
                    DisclosureGroup("Excluded from statistics (\(store.excludedCount))") {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(excludedPeople) { entry in
                                excludedRow(entry) { store.toggleExclusion(personID: entry.id) }
                            }
                            ForEach(excludedGroups) { entry in
                                excludedRow(entry) { store.toggleExclusion(conversationID: entry.id) }
                            }
                        }.padding(.top, 10)
                    }
                }
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Clear Recount data").font(.headline)
                        Text("Remove imported data, contact names and photos, person and group labels, and exclusions.").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Forget All Data…", role: .destructive) { confirmForget = true }
                }
            }
        }
        .frame(maxHeight: 660)
        .onAppear { store.refreshContactsAccess() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.refreshContactsAccess()
        }
        .confirmationDialog("Forget Recount’s imported data and preferences?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Forget All Data", role: .destructive) { store.forgetData(); store.showPrivacy = false }
        } message: { Text("This clears Recount’s imported data, contact names and photos, person and group labels, and exclusions. Your Messages and Contacts are not changed.") }
    }

    private var contactsAccessDescription: String {
        if store.isDemo { return "Contact access isn’t used with sample data." }
        if store.dataset == nil { return "Import your Messages history to enable contact names and photos." }
        switch store.contactsAccess {
        case .notDetermined: return "Contacts access is optional. You choose whether to allow it."
        case .authorized: return "Contacts access is enabled. Names and photos also refresh when you import."
        case .denied: return "Contacts access is off. Enable Recount in System Settings, then refresh names and photos."
        case .restricted: return "Contacts access is restricted by this Mac’s settings. You can still use local labels."
        }
    }
    private func definition(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.body.weight(.medium))
            Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).lineSpacing(2)
        }
    }
    private struct SavedExclusion: Identifiable {
        let id: String
        let name: String
        let isPresent: Bool
    }

    private var excludedPeople: [SavedExclusion] {
        let names = Dictionary((store.dataset?.people ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return store.excludedPersonIDs.map { id in
            let address = id.hasPrefix("address:") ? String(id.dropFirst("address:".count)) : id
            return SavedExclusion(id: id, name: names[id] ?? store.localLabels[id] ?? address, isPresent: names[id] != nil)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var excludedGroups: [SavedExclusion] {
        let names = Dictionary((store.dataset?.conversations ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return store.excludedConversationIDs.map { id in
            SavedExclusion(id: id, name: names[id] ?? store.localGroupLabels[id] ?? id, isPresent: names[id] != nil)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func excludedRow(_ entry: SavedExclusion, restore: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name).font(.body).textSelection(.enabled)
                if !entry.isPresent {
                    Text(store.dataset == nil ? "Saved exclusion · no history imported" : "Not in the current import")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("Include", action: restore).controlSize(.small)
                .accessibilityLabel("Include \(entry.name) in statistics")
        }
    }
}
