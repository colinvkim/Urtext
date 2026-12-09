import AppKit
import CSQLite
import SwiftUI

/// What opening the Messages database for reading told us.
enum MessagesAccess: Equatable, Sendable {
    case granted
    /// macOS refused the read, so Recount lacks Full Disk Access.
    case denied
    /// No file at the path, so this Mac has no Messages history.
    case missing
}

extension URL {
    static let messagesDatabase = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Messages/chat.db")
    static let fullDiskAccessSettings =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
}

/// Everything onboarding asks of macOS to get Full Disk Access. The stored properties are the seams tests replace.
@MainActor
struct FullDiskAccess {
    var databaseURL = URL.messagesDatabase
    var appURL = Bundle.main.bundleURL
    var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
    var launchNewInstance: (URL) -> Void = { appURL in
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { app, _ in
            guard app != nil else { return }
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }

    /// System Settings holds the front while the user grants access, so Recount has to ask for it back.
    var bringToFront: () -> Void = {
        NSApp.activate()
        NSApp.windows.first { $0.canBecomeMain }?.orderFrontRegardless()
    }

    /// Reads the database through SQLite, the way the import does. Opening the file alone proves nothing.
    /// macOS can allow chat.db itself and still block the -wal and -shm files beside it.
    func check() -> MessagesAccess {
        let descriptor = Darwin.open(databaseURL.path, O_RDONLY)
        guard descriptor >= 0 else { return errno == ENOENT || errno == ENOTDIR ? .missing : .denied }
        close(descriptor)
        return canQueryMessages() ? .granted : .denied
    }

    private func canQueryMessages() -> Bool {
        var database: OpaquePointer?
        var statement: OpaquePointer?
        defer {
            sqlite3_finalize(statement)
            sqlite3_close(database)
        }
        guard sqlite3_open_v2(databaseURL.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_prepare_v2(database, "SELECT 1 FROM message LIMIT 1", -1, &statement, nil) == SQLITE_OK
        else { return false }
        let result = sqlite3_step(statement)
        return result == SQLITE_ROW || result == SQLITE_DONE
    }

    func openSettings() { open(.fullDiskAccessSettings) }

    /// A permission granted while Recount runs can need a fresh process before it applies.
    func relaunch() { launchNewInstance(appURL) }

    /// The icon the Dock and System Settings show for this app.
    func icon(size: CGFloat) -> some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    /// Carries the app bundle's file URL, so dropping it on the Full Disk Access list adds Recount.
    func dragProvider() -> NSItemProvider {
        let provider = NSItemProvider(object: appURL as NSURL)
        provider.suggestedName = appURL.deletingPathExtension().lastPathComponent
        return provider
    }
}

/// The app icon as something to pick up. It drags the real app bundle.
struct DraggableAppIcon: View {
    let access: FullDiskAccess
    let size: CGFloat
    @State private var isHovering = false

    var body: some View {
        access.icon(size: size)
            .scaleEffect(isHovering ? 1.06 : 1)
            .animation(.snappy(duration: 0.2), value: isHovering)
            .onHover { isHovering = $0 }
            .pointerStyle(.grabIdle)
            .onDrag { access.dragProvider() } preview: { access.icon(size: size) }
            .help("Drag into the Full Disk Access list")
            .accessibilityElement()
            .accessibilityLabel("Recount app icon")
            .accessibilityHint("Drag into the Full Disk Access list in System Settings")
    }
}

/// The floating helper that stays above System Settings while it covers Recount's window.
@MainActor
final class FullDiskAccessHelper {
    private var panel: NSPanel?
    private var followedFrame: CGRect?

    func show(access: FullDiskAccess) {
        guard panel == nil else { return }
        let content = FirstMouseHostingView(rootView: HelperContent(access: access) { [weak self] in self?.close() })
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: content.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = content
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovableByWindowBackground = true
        panel.animationBehavior = .utilityWindow
        self.panel = panel
        followedFrame = nil
        place(animated: false)
        panel.orderFrontRegardless()
    }

    /// Moves beside System Settings when its window appears or moves. A helper the user dragged stays put until then.
    func follow() {
        guard panel != nil, SystemSettings.windowFrame() != followedFrame else { return }
        place(animated: true)
    }

    func close() {
        panel?.close()
        panel = nil
    }

    private func place(animated: Bool) {
        guard let panel else { return }
        let settings = SystemSettings.windowFrame()
        followedFrame = settings
        let screen = settings.flatMap { frame in NSScreen.screens.first { $0.frame.intersects(frame) } } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let origin = HelperPlacement.origin(for: panel.frame.size, beside: settings, in: visible)
        let frame = CGRect(origin: origin, size: panel.frame.size)
        (animated ? panel.animator() : panel).setFrame(frame, display: true)
    }
}

enum HelperPlacement {
    /// Beside the System Settings window, right side first because that is where its list sits.
    /// Bottom center of the screen when the window is unknown or leaves no room on either side.
    static func origin(for size: CGSize, beside settings: CGRect?, in visible: CGRect) -> CGPoint {
        let bottomCenter = CGPoint(x: visible.midX - size.width / 2, y: visible.minY + 48)
        guard let settings else { return bottomCenter }
        let y = min(max(settings.midY - size.height / 2, visible.minY), visible.maxY - size.height)
        if settings.maxX + size.width <= visible.maxX { return CGPoint(x: settings.maxX, y: y) }
        if settings.minX - size.width >= visible.minX { return CGPoint(x: settings.minX - size.width, y: y) }
        return bottomCenter
    }
}

enum SystemSettings {
    /// The frame of the System Settings window in AppKit screen coordinates, when one is on screen.
    @MainActor static func windowFrame() -> CGRect? {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences")
        guard let pid = apps.first?.processIdentifier,
              let primaryHeight = NSScreen.screens.first?.frame.height,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        let frames = windows.compactMap { window -> CGRect? in
            guard window[kCGWindowOwnerPID as String] as? pid_t == pid, window[kCGWindowLayer as String] as? Int == 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
        // Sheets and popovers are windows too. The largest one is the Settings window itself.
        guard let frame = frames.max(by: { $0.width * $0.height < $1.width * $1.height }) else { return nil }
        // Quartz measures from the top of the primary display, AppKit from its bottom.
        return CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
    }
}

private struct HelperContent: View {
    let access: FullDiskAccess
    let close: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            DraggableAppIcon(access: access, size: 72)
            Text("Drag Recount into the list, then turn it on.")
                .font(.headline)
                .fixedSize()
            Button("Close", systemImage: "xmark", action: close)
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.small)
        }
        .padding(.leading, 14)
        .padding(.trailing, 14)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .rect(cornerRadius: 30, style: .continuous))
        .padding(HelperContent.shadowRoom)
    }

    /// The panel is borderless and clear, so the glass needs room inside it for its own shadow.
    /// The same margin keeps the glass off the System Settings window it sits beside.
    private static let shadowRoom: CGFloat = 20
}

/// Lets a drag start on the first click, while System Settings is still the active app.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
