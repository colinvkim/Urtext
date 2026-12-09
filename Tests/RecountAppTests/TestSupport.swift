import Testing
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
        !store.importState.isLoading && !store.isCalculating && store.overviewReport != nil
    }
}
