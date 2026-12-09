import SwiftUI
import UniformTypeIdentifiers

/// First run. Each screen asks for one thing and reads in a few seconds.
struct OnboardingView: View {
    let model: OnboardingModel
    @State private var isChoosingDatabase = false

    var body: some View {
        ZStack {
            switch model.step {
            case .launching, .finished:
                Color.clear
            case .welcome:
                welcome.transition(.blurReplace)
            case .fullDiskAccess(let settingsOpened):
                fullDiskAccess(settingsOpened: settingsOpened).transition(.blurReplace)
            case .missingDatabase:
                missingDatabase.transition(.blurReplace)
            case .accessGranted:
                AccessGranted().transition(.blurReplace)
            case .contacts:
                contacts.transition(.blurReplace)
            case .importing:
                importing.transition(.blurReplace)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.smooth(duration: 0.4), value: model.step)
        .toolbar {
            if model.flow.exit == .back {
                ToolbarItem(placement: .navigation) {
                    Button("Back", systemImage: "chevron.left", action: model.back)
                }
            } else if model.flow.exit == .cancel {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: model.back).keyboardShortcut(.cancelAction)
                }
            }
        }
        .fileImporter(isPresented: $isChoosingDatabase, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url):
                Task { await model.openDatabase(url) }
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled { model.store.errorMessage = error.localizedDescription }
            }
        }
    }

    private var welcome: some View {
        OnboardingPage(title: "Welcome to Recount") {
            model.access.icon(size: 128)
        } message: {
            Text("Who you text most, when, and how it changes over time.")
        } actions: {
            ActionButton(title: "Get Started", isPrimary: true, action: model.checkAccess)
            ActionButton(title: "Try with Sample Data", action: model.loadSample)
        } footnote: {
            Label("Recount reads your Messages database on this Mac. Nothing leaves it.", systemImage: "lock.fill")
        }
    }

    private func fullDiskAccess(settingsOpened: Bool) -> some View {
        OnboardingPage(title: "Allow Full Disk Access") {
            DragIllustration(access: model.access)
        } message: {
            FullDiskAccessSteps(settingsOpened: settingsOpened)
        } actions: {
            ActionButton(title: "Open System Settings", isPrimary: true, action: model.openSettings)
            if settingsOpened {
                ActionButton(title: "Reopen Recount", action: model.access.relaunch)
            }
        } footnote: {
            if settingsOpened {
                Label {
                    Text("Waiting for access. If it’s already on, reopen Recount.")
                } icon: {
                    ProgressView().controlSize(.small)
                }
            }
        }
    }

    private var missingDatabase: some View {
        ContentUnavailableView {
            Label("No Messages history on this Mac", systemImage: "bubble.left.and.bubble.right")
        } description: {
            Text("Open a copy from another Mac, or try sample data.")
        } actions: {
            ActionStack {
                ActionButton(title: "Open a Database File…", isPrimary: true) { isChoosingDatabase = true }
                ActionButton(title: "Try with Sample Data", action: model.loadSample)
            }
        }
    }

    private var contacts: some View {
        OnboardingPage(title: "Show names and photos?") {
            HeroSymbol(name: "person.crop.circle").foregroundStyle(.tint)
        } message: {
            Text("Recount can match phone numbers to people in Contacts. They stay on this Mac.")
        } actions: {
            Group {
                ActionButton(title: "Use Contacts", isPrimary: true) { Task { await model.answerContacts(use: true) } }
                ActionButton(title: "Not Now") { Task { await model.answerContacts(use: false) } }
            }
            .disabled(model.isAnsweringContacts)
        }
    }

    private var importing: some View {
        VStack(spacing: 18) {
            ProgressView().controlSize(.large)
            Text(model.store.importStatus ?? "Reading your messages…")
                .font(.title3)
                .foregroundStyle(.secondary)
        }
    }
}

private struct OnboardingPage<Hero: View, Message: View, Actions: View, Footnote: View>: View {
    let title: String
    @ViewBuilder var hero: Hero
    @ViewBuilder var message: Message
    @ViewBuilder var actions: Actions
    @ViewBuilder var footnote: Footnote

    var body: some View {
        VStack(spacing: 0) {
            hero.frame(height: 128)
            Text(title)
                .font(.largeTitle.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 26)
            message
                .font(.title3)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            ActionStack { actions }
                .padding(.top, 30)
            footnote
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.top, 18)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 440)
        .padding(.horizontal, 32)
        .padding(.vertical, 20)
    }
}

extension OnboardingPage where Footnote == EmptyView {
    init(title: String, @ViewBuilder hero: () -> Hero, @ViewBuilder message: () -> Message,
         @ViewBuilder actions: () -> Actions) {
        self.init(title: title, hero: hero, message: message, actions: actions) { EmptyView() }
    }
}

extension OnboardingPage where Actions == EmptyView, Footnote == EmptyView {
    init(title: String, @ViewBuilder hero: () -> Hero, @ViewBuilder message: () -> Message) {
        self.init(title: title, hero: hero, message: message, actions: { EmptyView() })
    }
}

private struct ActionStack<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            VStack(spacing: 10) { content }
        }
        .buttonBorderShape(.capsule)
        .controlSize(.extraLarge)
    }
}

/// Stacked actions share one width, and the primary one answers Return.
private struct ActionButton: View {
    let title: String
    var isPrimary = false
    let action: () -> Void

    var body: some View {
        let button = Button(action: action) { Text(title).frame(minWidth: 200) }
        if isPrimary {
            button.buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
        } else {
            button.buttonStyle(.glass)
        }
    }
}

private struct HeroSymbol: View {
    let name: String

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 76, weight: .light))
            .accessibilityHidden(true)
    }
}

private struct AccessGranted: View {
    @State private var landed = false

    var body: some View {
        OnboardingPage(title: "Access granted") {
            HeroSymbol(name: "checkmark.circle.fill")
                .foregroundStyle(.tint)
                .symbolEffect(.bounce, value: landed)
                .onAppear { landed = true }
        } message: {
            Text("Reading your messages…")
        }
    }
}

/// The three moves in System Settings. The first one checks off once Settings is open.
private struct FullDiskAccessSteps: View {
    let settingsOpened: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            row(1, "Open System Settings", isDone: settingsOpened)
            row(2, "Drag Recount into the list")
            row(3, "Turn it on")
        }
    }

    private func row(_ number: Int, _ text: String, isDone: Bool = false) -> some View {
        Label {
            Text(text).foregroundStyle(isDone ? .secondary : .primary)
        } icon: {
            Image(systemName: isDone ? "checkmark.circle.fill" : "\(number).circle.fill")
                .foregroundStyle(.tint)
                .contentTransition(.symbolEffect(.replace))
        }
        .accessibilityLabel(isDone ? "Done: \(text)" : "Step \(number): \(text)")
    }
}

/// Shows the one move the step asks for: the real, draggable icon going into the Full Disk Access list.
private struct DragIllustration: View {
    let access: FullDiskAccess

    var body: some View {
        HStack(spacing: 16) {
            DraggableAppIcon(access: access, size: 92)
                .padding(12)
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 30, style: .continuous))
            Image(systemName: "arrow.right")
                .font(.title2.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            settingsList
        }
    }

    private var settingsList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Full Disk Access", systemImage: "internaldrive.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            VStack(spacing: 0) {
                row(isOn: false) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.quaternary).frame(width: 20, height: 20)
                    Capsule().fill(.quaternary).frame(width: 54, height: 8)
                }
                Divider().padding(.leading, 38)
                row(isOn: true) {
                    access.icon(size: 20)
                    Text("Recount").font(.callout)
                }
            }
            .background(.background, in: .rect(cornerRadius: 10, style: .continuous))
        }
        .padding(12)
        .frame(width: 208)
        .background(.fill.quinary, in: .rect(cornerRadius: 18, style: .continuous))
        .accessibilityHidden(true)
    }

    private func row(isOn: Bool, @ViewBuilder label: () -> some View) -> some View {
        HStack(spacing: 8) {
            label()
            Spacer(minLength: 0)
            Toggle("", isOn: .constant(isOn))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                .allowsHitTesting(false)
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
    }
}
