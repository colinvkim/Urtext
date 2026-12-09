import Foundation
import Testing
@testable import RecountApp

@Suite("Contact name resolution")
struct ContactResolverTests {
    @Test("Full phone representations reach the native matcher without country-code guessing")
    func preservesPhoneRepresentations() throws {
        let addresses = ["+1 (415) 555-0101", "(415) 555-0101", "+44 20 7946 0958", "020 7946 0958"]
        var queries: [ContactLookupQuery] = []
        let result = try ContactResolver.matching(addresses: addresses) { query in
            queries.append(query)
            return [ContactCandidate(identifier: "synthetic-contact", name: "Alice")]
        }
        #expect(Set(queries) == Set(addresses.map(ContactLookupQuery.phone)))
        #expect(result.names == Dictionary(uniqueKeysWithValues: addresses.map { ($0, "Alice") }))
        #expect(result.matchedCount == 4)
        #expect(result.unmatchedCount == 0)
        #expect(result.ambiguousCount == 0)
    }

    @Test("Different country codes remain separate lookups even with the same trailing digits")
    func neverMatchesBySuffix() throws {
        let known = "+1 212 555 0101"
        let other = "+44 212 555 0101"
        let result = try ContactResolver.matching(addresses: [known, other]) { query in
            query == .phone(known) ? [ContactCandidate(identifier: "known", name: "Alice")] : []
        }
        #expect(result.names == [known: "Alice"])
        #expect(result.unmatchedCount == 1)
    }

    @Test("Schemes and surrounding whitespace are removed while original keys are preserved")
    func schemesAndCase() throws {
        let phone = " \nTEL:+1 (415) 555-0101\t"
        let email = " MAILTO:Alice@Example.com\n"
        let thumbnail = Data([1, 2, 3])
        var queries: [ContactLookupQuery] = []
        let result = try ContactResolver.matching(addresses: [phone, email, "alice@example.com", email]) { query in
            queries.append(query)
            return [ContactCandidate(identifier: "alice", name: " Alice ", thumbnailData: thumbnail)]
        }
        #expect(Set(queries) == [.phone("+1 (415) 555-0101"), .email("alice@example.com")])
        #expect(queries.count == 2)
        #expect(result.names == [phone: "Alice", email: "Alice", "alice@example.com": "Alice"])
        #expect(result.thumbnails == [phone: thumbnail, email: thumbnail, "alice@example.com": thumbnail])
        #expect(result.matchedCount == 3)
    }

    @Test("Candidate matching handles ambiguity, unified cards, and missing names or photos", arguments: [
        CandidateCase(description: "Distinct cards with the same name", candidates: [
            ContactCandidate(identifier: "first", name: "Alex", thumbnailData: Data([1])),
            ContactCandidate(identifier: "second", name: "Alex", thumbnailData: Data([2]))
        ], ambiguous: 1),
        CandidateCase(description: "An unnamed card still makes a match ambiguous", candidates: [
            ContactCandidate(identifier: "first", name: "Alice"), ContactCandidate(identifier: "second", name: nil)
        ], ambiguous: 1),
        CandidateCase(description: "Unified cards combine a name and photo", candidates: [
            ContactCandidate(identifier: "unified", name: nil, thumbnailData: Data([1, 2, 3])),
            ContactCandidate(identifier: "unified", name: "Alice")
        ], name: "Alice", photo: Data([1, 2, 3]), matched: 1),
        CandidateCase(description: "A photo-only match", candidates: [
            ContactCandidate(identifier: "photo-only", name: " \n ", thumbnailData: Data([1, 2, 3]))
        ], photo: Data([1, 2, 3]), matched: 1),
        CandidateCase(description: "An empty photo with a name", candidates: [
            ContactCandidate(identifier: "named", name: "Alice", thumbnailData: Data())
        ], name: "Alice", matched: 1),
        CandidateCase(description: "An empty photo without a name", candidates: [
            ContactCandidate(identifier: "empty", name: nil, thumbnailData: Data())
        ], unmatched: 1),
        CandidateCase(description: "No matching card", candidates: [], unmatched: 1),
        CandidateCase(description: "A blank name without a photo", candidates: [
            ContactCandidate(identifier: "blank", name: " \n ")
        ], unmatched: 1)
    ])
    func candidateMatches(_ test: CandidateCase) throws {
        let address = "alice@example.com"
        let result = try ContactResolver.matching(addresses: [address, address]) { _ in test.candidates }
        #expect(result.names == (test.name.map { [address: $0] } ?? [:]))
        #expect(result.thumbnails == (test.photo.map { [address: $0] } ?? [:]))
        #expect(result.matchedCount == test.matched)
        #expect(result.unmatchedCount == test.unmatched)
        #expect(result.ambiguousCount == test.ambiguous)
    }

    struct CandidateCase: Sendable, CustomStringConvertible {
        let description: String
        let candidates: [ContactCandidate]
        var name: String? = nil
        var photo: Data? = nil
        var matched = 0
        var unmatched = 0
        var ambiguous = 0
    }

    @Test("Unknown sender placeholders and invalid addresses never query Contacts")
    func rejectsNonAddresses() throws {
        let addresses = ["", " \n", "Unknown sender (123)", "Unknown participant", "---", "+", "12+34", "@example.com", "alice@", "a@@b", "alice @example.com"]
        var queryCount = 0
        let result = try ContactResolver.matching(addresses: addresses) { _ in
            queryCount += 1
            return [ContactCandidate(identifier: "wrong", name: "Wrong person")]
        }
        #expect(queryCount == 0)
        #expect(result.names.isEmpty)
        #expect(result.unmatchedCount == addresses.count)
    }

    @Test("A Contacts query error is propagated rather than reported as a successful resolution")
    func propagatesFetchFailure() {
        #expect(throws: CocoaError.self) {
            try ContactResolver.matching(addresses: ["alice@example.com"]) { _ in
                throw CocoaError(.fileReadNoPermission)
            }
        }
    }
}
