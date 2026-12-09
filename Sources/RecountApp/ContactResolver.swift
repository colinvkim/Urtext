import Contacts
import Foundation

/// What Contacts knows about each imported address. Original addresses are the keys.
struct ContactResolution: Sendable {
    var names: [String: String]
    var thumbnails: [String: Data] = [:]
    /// The one contact card each address matched. Addresses on the same card are one person.
    var contactIdentifiers: [String: String] = [:]
    var matchedCount: Int { contactIdentifiers.count }
    var unmatchedCount: Int
    var ambiguousCount: Int
}

enum ContactLookupQuery: Hashable, Sendable {
    case phone(String)
    case email(String)

    init?(address: String) {
        var value = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.lowercased().hasPrefix("mailto:") {
            value = String(value.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if value.lowercased().hasPrefix("tel:") {
            value = String(value.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if value.contains("@") {
            let parts = value.split(separator: "@", omittingEmptySubsequences: false)
            guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty }),
                  !value.unicodeScalars.contains(where: CharacterSet.whitespacesAndNewlines.contains),
                  !value.contains(":") else { return nil }
            self = .email(value.lowercased())
        } else {
            let digits = CharacterSet(charactersIn: "0123456789")
            let allowed = digits.union(CharacterSet(charactersIn: "+()-."))
                .union(.whitespacesAndNewlines)
            guard !value.isEmpty, value.unicodeScalars.contains(where: digits.contains),
                  value.unicodeScalars.allSatisfy(allowed.contains),
                  !value.dropFirst().contains("+") else { return nil }
            // Keep the full country code and formatting for Contacts' native matcher.
            self = .phone(value)
        }
    }
}

struct ContactCandidate: Sendable {
    var identifier: String
    var name: String?
    var thumbnailData: Data? = nil
}

enum ContactResolver {
    static var isAuthorized: Bool {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized, .limited: true
        default: false
        }
    }

    static func names(for addresses: [String], requestAccess: Bool) async throws -> ContactResolution {
        if !isAuthorized {
            guard requestAccess else { throw CocoaError(.userCancelled) }
            let store = CNContactStore()
            guard try await store.requestAccess(for: .contacts) else { throw CocoaError(.userCancelled) }
        }

        return try await fetch(addresses)
    }

    /// Looks up every address off the main actor. Matching checks for cancellation between addresses.
    @concurrent private static func fetch(_ addresses: [String]) async throws -> ContactResolution {
        let store = CNContactStore()
        let keys: [CNKeyDescriptor] = [
            CNContactIdentifierKey as CNKeyDescriptor,
            // macOS evaluates phone/email predicates against fetched contacts.
            // Omitting these can make that filtering fail with CNErrorDomain 2
            // ("A property was not requested when contact was fetched").
            CNContactPhoneNumbersKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor,
            CNContactThumbnailImageDataKey as CNKeyDescriptor,
            CNContactFormatter.descriptorForRequiredKeys(for: .fullName)
        ]
        return try matching(addresses: addresses) { query in
            let predicate: NSPredicate
            switch query {
            case .phone(let number):
                predicate = CNContact.predicateForContacts(matching: CNPhoneNumber(stringValue: number))
            case .email(let address):
                predicate = CNContact.predicateForContacts(matchingEmailAddress: address)
            }
            return try store.unifiedContacts(matching: predicate, keysToFetch: keys).map {
                ContactCandidate(identifier: $0.identifier,
                                 name: CNContactFormatter.string(from: $0, style: .fullName),
                                 thumbnailData: $0.thumbnailImageData)
            }
        }
    }

    /// Separated from Contacts access so matching and ambiguity rules can use synthetic fixtures.
    static func matching(addresses: [String], using fetch: (ContactLookupQuery) throws -> [ContactCandidate]) throws -> ContactResolution {
        var result = ContactResolution(names: [:], unmatchedCount: 0, ambiguousCount: 0)
        var cached: [ContactLookupQuery: Match] = [:]
        for address in Set(addresses).sorted() {
            try Task.checkCancellation()
            guard let query = ContactLookupQuery(address: address) else {
                result.unmatchedCount += 1
                continue
            }
            let match: Match
            if let previous = cached[query] { match = previous }
            else {
                let candidates = try fetch(query)
                let identifiers = Set(candidates.map(\.identifier))
                if identifiers.count > 1 {
                    // Different cards can share a number or a name. Never pick an arbitrary one.
                    match = .ambiguous
                } else if let identifier = identifiers.first {
                    let name = candidates.compactMap { $0.name?.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .first(where: { !$0.isEmpty })
                    let thumbnail = candidates.compactMap(\.thumbnailData).first(where: { !$0.isEmpty })
                    match = .contact(identifier: identifier, name: name, thumbnail: thumbnail)
                } else {
                    match = .unmatched
                }
                cached[query] = match
            }
            switch match {
            case .contact(let identifier, let name, let thumbnail):
                result.contactIdentifiers[address] = identifier
                result.names[address] = name
                result.thumbnails[address] = thumbnail
            case .unmatched: result.unmatchedCount += 1
            case .ambiguous: result.ambiguousCount += 1
            }
        }
        return result
    }

    private enum Match {
        case contact(identifier: String, name: String?, thumbnail: Data?)
        case unmatched
        case ambiguous
    }
}
