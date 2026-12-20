import Foundation
import Synchronization
import Testing
import RecountCore
@testable import RecountApp

@MainActor
func waitUntil(timeout: Duration = .seconds(20), sourceLocation: SourceLocation = #_sourceLocation,
               _ condition: () async -> Bool) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    while !(await condition()) {
        try Task.checkCancellation()
        try #require(clock.now < deadline, "Timed out waiting for app state", sourceLocation: sourceLocation)
        try await Task.sleep(for: .milliseconds(10))
    }
}

@MainActor
func waitForStatistics(_ store: AppStore, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    try await waitUntil(sourceLocation: sourceLocation) {
        !store.isImporting && !store.isCalculating && store.overviewReport != nil
    }
}

/// Contacts access that a test can change, the way System Settings can.
final class ContactAccessSwitch: Sendable {
    private let state: Mutex<ContactAccessState>
    init(_ value: ContactAccessState = .denied) { state = Mutex(value) }
    var value: ContactAccessState {
        get { state.withLock { $0 } }
        set { state.withLock { $0 = newValue } }
    }
}

/// Preferences that stay in memory. Even an emptied suite leaves a file in ~/Library/Preferences.
final class TestDefaults: UserDefaults {
    private(set) var values: [String: Any] = [:]

    init() { super.init(suiteName: "com.colinkim.Recount.tests")! }

    override func object(forKey key: String) -> Any? { values[key] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values[key] = nil }
}

/// Holds a Contacts lookup until a test finishes it.
actor LookupGate {
    var continuation: CheckedContinuation<ContactResolution, Never>?
    var isWaiting: Bool { continuation != nil }
    func resolve() async -> ContactResolution {
        await withCheckedContinuation { continuation = $0 }
    }
    func finish(_ result: ContactResolution) {
        continuation?.resume(returning: result)
        continuation = nil
    }
}

actor ImportGate {
    private var continuations: [String: CheckedContinuation<MessageDataset, Never>] = [:]
    func load(_ name: String) async -> MessageDataset {
        await withCheckedContinuation { continuations[name] = $0 }
    }
    func hasStarted(_ name: String) -> Bool { continuations[name] != nil }
    func finish(_ name: String, with dataset: MessageDataset) {
        continuations.removeValue(forKey: name)?.resume(returning: dataset)
    }
}
