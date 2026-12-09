import Foundation
import Testing
import RecountCore
@testable import RecountApp

@Suite("Emoji import choices", .serialized)
@MainActor
struct EmojiImportStateTests {
    @Test("Text analysis defaults off, survives refresh only after a successful opt-in, and can be removed")
    func completedImportControlsRefresh() async throws {
        let suite = "dev.recount.emoji-state.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let loader = EmojiImportLoader()
        let store = AppStore(defaults: defaults, contactsAuthorized: { false }, messageLoader: { url, enabled in
            try await loader.load(url, enabled: enabled)
        })
        let url = URL(fileURLWithPath: "/tmp/synthetic-emojis.db")

        await store.importMessages(from: url)
        try await waitForStatistics(store)
        #expect(store.report?.emojiAnalysisEnabled == false)
        #expect(store.report?.emojis.isEmpty == true)

        await store.importMessages(from: url, analyzeEmojis: true)
        try await waitForStatistics(store)
        #expect(store.report?.emojis.first?.sent == 2)
        store.reimport()
        try await settleRefresh(store, loader: loader, expectedCalls: 3)
        #expect(store.report?.emojiAnalysisEnabled == true)

        await store.importMessages(from: url, analyzeEmojis: false)
        try await waitForStatistics(store)
        #expect(store.dataset?.messages.allSatisfy { $0.emojiCounts == nil } == true)
        #expect(store.report?.emojis.isEmpty == true)
        #expect(store.report?.total == 1)
        store.reimport()
        try await settleRefresh(store, loader: loader, expectedCalls: 5)
        #expect(await loader.choices == [false, true, true, false, false])
        #expect(AppStore(defaults: defaults, contactsAuthorized: { false }).dataset == nil)
    }

    @Test("A failed opt-in import does not enable text analysis for later refreshes")
    func failedImportKeepsPriorChoice() async throws {
        let suite = "dev.recount.emoji-failure.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let loader = EmojiImportLoader()
        let store = AppStore(defaults: defaults, contactsAuthorized: { false }, messageLoader: { url, enabled in
            try await loader.load(url, enabled: enabled)
        })
        await store.importMessages(from: URL(fileURLWithPath: "/tmp/synthetic-emojis.db"))
        await store.importMessages(from: URL(fileURLWithPath: "/tmp/failure.db"), analyzeEmojis: true)
        #expect(store.errorMessage != nil)
        #expect(store.dataset?.emojiAnalysisEnabled == false)
        store.reimport()
        try await settleRefresh(store, loader: loader, expectedCalls: 3)
        #expect(await loader.choices == [false, true, false])
        #expect(store.report?.emojiAnalysisEnabled == false)
    }

    @Test("Demo emoji counts and forgotten imports never opt real messages into text analysis")
    func demoAndForgetDoNotEnableAnalysis() async throws {
        let suite = "dev.recount.emoji-demo.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let loader = EmojiImportLoader()
        let store = AppStore(defaults: defaults, contactsAuthorized: { false }, messageLoader: { url, enabled in
            try await loader.load(url, enabled: enabled)
        })
        // Exercise the completed demo state without generating another full history
        // alongside the dedicated demo-generation and lifecycle tests.
        store.dataset = MessageDataset(messages: [
            MessageRecord(id: "sample", date: .now, conversationID: "sample", senderID: nil,
                          isFromMe: true, emojiCounts: ["🎉": 1])
        ], people: [Person(id: "sample-person", address: "sample@example.com")], conversations: [
            Conversation(id: "sample", title: "Sample", participantIDs: ["sample-person"], isGroup: false)
        ], emojiAnalysisEnabled: true)
        store.isDemo = true
        store.refreshStatistics()
        try await waitForStatistics(store)
        #expect(store.dataset?.emojiAnalysisEnabled == true)
        #expect(store.report?.emojis.isEmpty == false)
        let url = URL(fileURLWithPath: "/tmp/synthetic-emojis.db")
        await store.importMessages(from: url)
        #expect(store.dataset?.emojiAnalysisEnabled == false)
        await store.importMessages(from: url, analyzeEmojis: true)
        store.forgetData()
        await store.importMessages(from: url)
        try await waitForStatistics(store)
        #expect(await loader.choices == [false, true, false])
        #expect(store.report?.emojiAnalysisEnabled == false)
    }

    private func settleRefresh(_ store: AppStore, loader: EmojiImportLoader, expectedCalls: Int) async throws {
        try await waitUntil { await loader.choices.count >= expectedCalls }
        try await waitForStatistics(store)
    }
}

private actor EmojiImportLoader {
    var choices: [Bool] = []

    func load(_ url: URL, enabled: Bool) throws -> MessageDataset {
        choices.append(enabled)
        if url.lastPathComponent == "failure.db" { throw CocoaError(.fileReadNoPermission) }
        return MessageDataset(messages: [
            MessageRecord(id: "message", date: .now, conversationID: "direct", senderID: nil,
                          isFromMe: true, emojiCounts: enabled ? ["🎉": 2] : nil)
        ], people: [Person(id: "person", address: "sample@example.com")], conversations: [
            Conversation(id: "direct", title: "Sample", participantIDs: ["person"], isGroup: false)
        ], emojiAnalysisEnabled: enabled)
    }
}
