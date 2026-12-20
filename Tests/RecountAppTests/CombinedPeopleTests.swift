import Foundation
import Testing
import RecountCore
@testable import RecountApp

@Suite("Combined people in the store", .serialized)
@MainActor
struct CombinedPeopleTests {
    private let phone = "address:+14155550101"
    private let email = "address:sam@example.com"
    private let bob = "address:bob@example.com"
    private let source = URL(fileURLWithPath: "/tmp/recount-combined.db")

    /// Sam texts from a phone and an email, and Bob from an email. All three are in one group.
    private var data: MessageDataset {
        func message(_ id: String, in chat: String, from sender: String?) -> MessageRecord {
            MessageRecord(id: id, date: .now, conversationID: chat, senderID: sender, isFromMe: sender == nil)
        }
        return MessageDataset(messages: [
            message("sam-email-1", in: "direct:\(email)", from: email),
            message("sam-email-2", in: "direct:\(email)", from: nil),
            message("sam-phone", in: "direct:\(phone)", from: phone),
            message("bob", in: "direct:\(bob)", from: bob),
            message("group", in: "group:friends", from: email)
        ], people: [
            Person(id: phone, addresses: ["+1 (415) 555-0101"]),
            Person(id: bob, addresses: ["bob@example.com"]),
            Person(id: email, addresses: ["sam@example.com"])
        ], conversations: [
            Conversation(id: "direct:\(phone)", participantIDs: [phone], isGroup: false),
            Conversation(id: "direct:\(bob)", participantIDs: [bob], isGroup: false),
            Conversation(id: "direct:\(email)", participantIDs: [email], isGroup: false),
            Conversation(id: "group:friends", participantIDs: [phone, bob, email], isGroup: true)
        ])
    }

    /// Sam's phone and email are on one card, and Bob's email is on another.
    private static let cards: [ContactLookupQuery: [ContactCandidate]] = [
        .phone("+1 (415) 555-0101"): [ContactCandidate(identifier: "sam-card", name: "Sam")],
        .email("sam@example.com"): [ContactCandidate(identifier: "sam-card", name: "Sam")],
        .email("bob@example.com"): [ContactCandidate(identifier: "bob-card", name: "Bob")]
    ]

    /// Looks addresses up the way Contacts does: only with access, and through the app's matching rules.
    private func makeStore(_ defaults: UserDefaults, access: ContactAccessSwitch = ContactAccessSwitch(.authorized),
                           cards: [ContactLookupQuery: [ContactCandidate]] = cards) -> AppStore {
        AppStore(defaults: defaults, contactAccess: { access.value }, contactLookup: { addresses, _ in
            guard access.value == .authorized else { throw CocoaError(.userCancelled) }
            return try ContactResolver.matching(addresses: addresses) { cards[$0] ?? [] }
        })
    }

    private func load(_ store: AppStore) async throws {
        store.install(data, from: source)
        await store.resolveContacts(requestAccess: false)
        try await waitForStatistics(store)
    }

    @Test("Addresses on one contact card are one person with every message")
    func addressesOnOneCardCombine() async throws {
        let defaults = TestDefaults()
        let store = makeStore(defaults)
        try await load(store)

        #expect(Set(store.people.map(\.id)) == [phone, bob])
        #expect(store.people.first { $0.id == phone }?.total == 3)
        #expect(store.person(phone)?.addresses == ["+1 (415) 555-0101", "sam@example.com"])
        #expect(store.person(phone)?.name == "Sam")
        #expect(store.person(email) == nil)
        #expect(store.group("group:friends")?.name == "Sam, Bob")
        #expect(store.showsAddressesSeparately(phone) == false)
        #expect(store.showsAddressesSeparately(bob) == nil)
        #expect(store.overviewReport?.total == 5)
    }

    @Test("Under a name, a person shows their first address and a count of the rest")
    func addressSummary() {
        let both = ["+1 555 0100", "sam@example.com"]
        #expect(Person(id: "sam", addresses: both, displayName: "Sam").addressSummary == "+1 555 0100 and 1 more")
        #expect(Person(id: "sam", addresses: both).addressSummary == "sam@example.com")
        #expect(Person(id: "sam", addresses: ["sam@example.com"], displayName: "Sam").addressSummary == "sam@example.com")
        #expect(Person(id: "sam", addresses: ["sam@example.com"]).addressSummary == nil)
    }

    @Test("Show Addresses Separately splits a person, is saved, and Undo combines them again")
    func separationRoundTrip() async throws {
        let defaults = TestDefaults()
        let store = makeStore(defaults)
        try await load(store)
        let undoManager = UndoManager()
        store.navigation.section = .people
        store.open(.person(phone))

        store.setAddressesSeparate(true, for: phone, undoManager: undoManager)
        try await waitForStatistics(store)
        #expect(Set(store.people.map(\.id)) == [phone, email, bob])
        #expect(store.people.first { $0.id == phone }?.total == 1)
        #expect(store.person(email)?.name == "Sam")
        #expect(store.showsAddressesSeparately(email) == true)
        #expect(store.navigation.path == [.person(phone)])
        #expect(undoManager.undoActionName == "Show Addresses Separately")
        #expect(defaults.stringArray(forKey: "separatedContacts") == ["sam-card"])

        let nextLaunch = makeStore(defaults)
        try await load(nextLaunch)
        #expect(Set(nextLaunch.people.map(\.id)) == [phone, email, bob])

        undoManager.undo()
        try await waitForStatistics(store)
        #expect(Set(store.people.map(\.id)) == [phone, bob])
        #expect(store.people.first { $0.id == phone }?.total == 3)
        #expect(defaults.stringArray(forKey: "separatedContacts") == [])

        undoManager.redo()
        #expect(store.person(email) != nil)
        #expect(defaults.stringArray(forKey: "separatedContacts") == ["sam-card"])

        // Combining from the email's page follows it to the combined person.
        store.navigation.path = [.person(email)]
        store.navigation.peopleSelection = email
        store.setAddressesSeparate(false, for: email, undoManager: undoManager)
        #expect(store.navigation.path == [.person(phone)])
        #expect(store.navigation.peopleSelection == phone)
        #expect(undoManager.undoActionName == "Combine Addresses")
    }

    @Test("A hidden address hides the combined person, and hiding a combined person hides every address")
    func hidingAcrossCombining() async throws {
        let defaults = TestDefaults()
        let store = makeStore(defaults)
        store.install(data, from: source)
        store.setHidden(true, .person(email))
        try await waitForStatistics(store)
        #expect(store.overviewReport?.directCount == 2)

        await store.resolveContacts(requestAccess: false)
        try await waitForStatistics(store)
        #expect(store.isHidden(.person(phone)))
        #expect(store.hiddenPersonIDs == [phone])
        #expect(store.overviewReport?.directCount == 1)

        store.setHidden(false, .person(phone))
        #expect(store.choices.hiddenPeople.isEmpty)
        store.setHidden(true, .person(phone))
        #expect(store.choices.hiddenPeople == [phone, email])
        #expect(Set(defaults.stringArray(forKey: "excludedPeople") ?? []) == [phone, email])

        store.setAddressesSeparate(true, for: phone)
        try await waitForStatistics(store)
        #expect(store.isHidden(.person(phone)))
        #expect(store.isHidden(.person(email)))
        #expect(store.hiddenPersonIDs == [phone, email])
        #expect(store.overviewReport?.directCount == 1)
    }

    @Test("Undo and redo address separation target the original card even without Contacts access")
    func undoSplitWithoutAccess() async throws {
        let defaults = TestDefaults()
        let access = ContactAccessSwitch(.authorized)
        let store = makeStore(defaults, access: access)
        try await load(store)
        let undoManager = UndoManager()
        store.setAddressesSeparate(true, for: phone, undoManager: undoManager)
        access.value = .denied
        store.refreshContactAccess()
        #expect(store.showsAddressesSeparately(phone) == nil)
        undoManager.undo()
        #expect(SavedChoices(from: defaults).separatedCards.isEmpty)
        undoManager.redo()
        #expect(SavedChoices(from: defaults).separatedCards == ["sam-card"])
        undoManager.undo()
        access.value = .authorized
        store.refreshContactAccess()
        try await waitUntil { store.showsAddressesSeparately(phone) == false }
        #expect(store.person(email) == nil)
    }

    @Test("Undo puts back exactly the addresses that were hidden or shown, even after they combine or split")
    func undoHidingAcrossCombining() async throws {
        let access = ContactAccessSwitch(.authorized)
        let store = makeStore(TestDefaults(), access: access)
        store.install(data, from: source)
        store.setHidden(true, .person(email))
        await store.resolveContacts(requestAccess: false)
        let showing = UndoManager()
        store.setHidden(false, .person(phone), undoManager: showing)
        showing.undo()
        #expect(store.choices.hiddenPeople == [email])
        showing.redo()
        #expect(store.choices.hiddenPeople.isEmpty)

        let hiding = UndoManager()
        store.setHidden(true, .person(phone), undoManager: hiding)
        access.value = .denied
        store.refreshContactAccess()
        #expect(store.choices.hiddenPeople == [phone, email])
        hiding.undo()
        #expect(store.choices.hiddenPeople.isEmpty)
    }

    @Test("Settings lists a combined person once and can restore entries missing from a later import")
    func hiddenEntries() async throws {
        let defaults = TestDefaults()
        let store = makeStore(defaults)
        try await load(store)
        store.setHidden(true, .person(phone))
        store.setHidden(true, .group("group:friends"))
        #expect(store.hiddenPeople.map(\.name) == ["Sam"])
        #expect(store.hiddenGroups.map(\.name) == ["Sam, Bob"])

        store.setLabel("Friends", for: .group("group:friends"))
        store.install(.empty, from: URL(fileURLWithPath: "/tmp/other.db"))
        #expect(store.hiddenPeople.map(\.name) == ["+14155550101", "sam@example.com"])
        #expect(store.hiddenGroups.map(\.name) == ["Friends"])
        for person in store.hiddenPeople { store.setHidden(false, .person(person.id)) }
        for group in store.hiddenGroups { store.setHidden(false, .group(group.id)) }
        #expect(SavedChoices(from: defaults).hiddenPeople.isEmpty)
        #expect(SavedChoices(from: defaults).hiddenGroups.isEmpty)
    }

    @Test("A name set on any address names the combined person, and renaming it names every address")
    func renamingAcrossCombining() async throws {
        let defaults = TestDefaults()
        let store = makeStore(defaults)
        store.install(data, from: source)
        store.setLabel("Sammy", for: .person(email))
        await store.resolveContacts(requestAccess: false)
        #expect(store.person(phone)?.name == "Sammy")
        #expect(store.label(for: .person(phone)) == "Sammy")

        // With two names, the one on the smallest ID wins, so the phone's name shows.
        store.setAddressesSeparate(true, for: phone)
        store.setLabel("Samuel", for: .person(phone))
        store.setAddressesSeparate(false, for: phone)
        #expect(store.person(phone)?.name == "Samuel")

        store.setLabel("Sam R", for: .person(phone))
        #expect(store.choices.personLabels == [phone: "Sam R", email: "Sam R"])
        store.setAddressesSeparate(true, for: phone)
        #expect(store.person(phone)?.name == "Sam R")
        #expect(store.person(email)?.name == "Sam R")

        store.setAddressesSeparate(false, for: phone)
        store.setLabel("", for: .person(phone))
        #expect(store.choices.personLabels.isEmpty)
        #expect(store.person(phone)?.name == "Sam")
    }

    @Test("Without Contacts access nothing combines, and losing access shows addresses apart again")
    func contactsAccessGatesCombining() async throws {
        let defaults = TestDefaults()
        let access = ContactAccessSwitch(.denied)
        let store = makeStore(defaults, access: access)
        try await load(store)
        #expect(Set(store.people.map(\.id)) == [phone, email, bob])
        #expect(store.showsAddressesSeparately(phone) == nil)

        access.value = .authorized
        store.refreshContactAccess()
        try await waitUntil(timeout: .seconds(5)) { store.person(email) == nil }
        #expect(store.person(phone)?.name == "Sam")

        access.value = .denied
        store.refreshContactAccess()
        try await waitForStatistics(store)
        #expect(Set(store.people.map(\.id)) == [phone, email, bob])
        #expect(store.person(phone)?.name == "+1 (415) 555-0101")
        #expect(store.contactsLookup == .idle)
    }

    @Test("An address that matches more than one card stays its own person")
    func ambiguousMatchesDoNotCombine() async throws {
        let defaults = TestDefaults()
        var cards = Self.cards
        cards[.email("sam@example.com")]?.append(ContactCandidate(identifier: "kim-card", name: "Kim"))
        let store = makeStore(defaults, cards: cards)
        try await load(store)
        #expect(Set(store.people.map(\.id)) == [phone, email, bob])
        #expect(store.person(phone)?.name == "Sam")
        #expect(store.person(email)?.name == "sam@example.com")
        #expect(store.showsAddressesSeparately(phone) == nil)
    }
}
