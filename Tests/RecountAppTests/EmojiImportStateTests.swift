import Foundation
import Testing
import RecountCore
@testable import RecountApp

@Suite("Emoji counting", .serialized)
@MainActor
struct EmojiImportStateTests {
    @Test("Emoji counting is on by default, persists, reloads the database when changed, and resets on Forget")
    func countsEmojiPersistsAndReloads() async throws {
        let suite = "com.colinkim.Recount.emoji-state.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let loader = EmojiImportLoader()
        let store = AppStore(defaults: defaults, contactAccess: { .denied }, messageLoader: { url, countsEmoji in
            await loader.load(url, enabled: countsEmoji)
        })
        #expect(store.countsEmoji)

        await store.load(.database(URL(fileURLWithPath: "/tmp/synthetic-emojis.db")))
        try await waitForStatistics(store)
        #expect(store.overviewReport?.emojis.first?.sent == 2)

        store.countsEmoji = false
        try await settleReload(store, loader: loader, expectedCalls: 2)
        #expect(store.overviewReport?.emojiAnalysisEnabled == false)
        #expect(store.overviewReport?.emojis.isEmpty == true)
        #expect(store.overviewReport?.total == 1)
        #expect(AppStore(defaults: defaults, contactAccess: { .denied }).countsEmoji == false)

        store.countsEmoji = true
        try await settleReload(store, loader: loader, expectedCalls: 3)
        #expect(store.overviewReport?.emojis.first?.sent == 2)
        #expect(await loader.choices == [true, false, true])

        store.countsEmoji = false
        try await settleReload(store, loader: loader, expectedCalls: 4)
        store.forgetData()
        #expect(store.countsEmoji)
        #expect(defaults.object(forKey: "countsEmoji") == nil)
    }

    private func settleReload(_ store: AppStore, loader: EmojiImportLoader, expectedCalls: Int) async throws {
        try await waitUntil { await loader.choices.count >= expectedCalls }
        try await waitForStatistics(store)
    }
}

private actor EmojiImportLoader {
    var choices: [Bool] = []

    func load(_ url: URL, enabled: Bool) -> MessageDataset {
        choices.append(enabled)
        return MessageDataset(messages: [
            MessageRecord(id: "message", date: .now, conversationID: "direct", senderID: nil,
                          isFromMe: true, emojiCounts: enabled ? ["🎉": 2] : nil)
        ], people: [Person(id: "person", addresses: ["sample@example.com"])], conversations: [
            Conversation(id: "direct", title: "Sample", participantIDs: ["person"], isGroup: false)
        ], emojiAnalysisEnabled: enabled)
    }
}
