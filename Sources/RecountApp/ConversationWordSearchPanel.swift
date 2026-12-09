import SwiftUI
import RecountCore

struct ConversationWordSearchPanel: View {
    let store: AppStore
    let scope: StatisticsScope
    @State private var query = ""
    @State private var submittedWord = ""
    @State private var result: WordSearchResult?
    @State private var error: String?
    @State private var isSearching = false
    @State private var activeSearch: UUID?
    @State private var attempt = 0

    private struct Request: Equatable {
        var word: String
        var revision: Int
        var isActive: Bool
        var isImporting: Bool
        var attempt: Int
    }

    var body: some View {
        let request = Request(word: submittedWord, revision: store.wordSearchRevision,
                              isActive: store.scope == scope, isImporting: store.isImporting, attempt: attempt)
        Panel {
            VStack(alignment: .leading, spacing: 16) {
                SectionHeading(title: "Word count", subtitle: "Count how often a word appears in this conversation during the selected dates.")
                if store.isDemo {
                    Text("Sample data has no message text. Import Messages to count words in a conversation.")
                        .font(.callout).foregroundStyle(.secondary)
                    Button("Import Messages…") { store.showImport = true }
                        .disabled(store.isImporting)
                } else {
                    HStack(spacing: 10) {
                        TextField("Enter a word, e.g. hello", text: $query)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel("Word to count")
                            .onSubmit(submit)
                        Button("Count", action: submit)
                            .buttonStyle(.borderedProminent)
                            .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        if isSearching {
                            ProgressView().controlSize(.small)
                            Button("Cancel") { submittedWord = "" }
                        }
                    }
                    .disabled(store.isImporting)
                    if let result {
                        let summary = "“\(result.word)” appears \(result.totalOccurrences.formatted()) \(result.totalOccurrences == 1 ? "time" : "times") in \(result.matchingMessages.formatted()) \(result.matchingMessages == 1 ? "message" : "messages")."
                        let coverage = "Searched plain text in \(result.searchedMessages.formatted()) of \(result.totalMessages.formatted()) messages.\(result.unavailableMessages > 0 ? " \(result.unavailableMessages.formatted()) \(result.unavailableMessages == 1 ? "message" : "messages") could not be searched; the count may be incomplete." : "")"
                        VStack(alignment: .leading, spacing: 12) {
                            Text(summary)
                                .font(.headline).textSelection(.enabled)
                            HStack(spacing: 24) {
                                Label("You: \(result.sentOccurrences.formatted())", systemImage: "arrow.up")
                                Label("Received: \(result.receivedOccurrences.formatted())", systemImage: "arrow.down")
                            }.font(.callout).monospacedDigit()
                            Text(coverage)
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(summary) You: \(result.sentOccurrences.formatted()). Received: \(result.receivedOccurrences.formatted()). \(coverage)")
                    } else if let error {
                        Text(error).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    } else if isSearching {
                        Text("Searching this conversation…").font(.callout).foregroundStyle(.secondary)
                    }
                    Text("Matches whole words, ignoring capitalization. Recount searches plain text on this Mac and discards it after counting. Attachments and formatted-only messages are excluded.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .onChange(of: query) { _, _ in submittedWord = ""; result = nil; error = nil }
        .task(id: request) { await search(request) }
    }

    private func submit() {
        guard !store.isDemo, !store.isImporting else { return }
        submittedWord = query.trimmingCharacters(in: .whitespacesAndNewlines)
        attempt += 1
    }

    @MainActor private func search(_ request: Request) async {
        let id = UUID()
        activeSearch = id
        result = nil; error = nil; isSearching = false
        guard !request.word.isEmpty, request.isActive, !request.isImporting, !store.isDemo else { return }
        isSearching = true
        defer { if activeSearch == id { isSearching = false } }
        do {
            let counted = try await store.countWord(request.word, for: scope)
            guard activeSearch == id, !Task.isCancelled else { return }
            result = counted
        } catch is CancellationError {
            // Navigation, changing dates, clearing data, and Cancel abandon this result.
        } catch {
            guard activeSearch == id, !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }
}
