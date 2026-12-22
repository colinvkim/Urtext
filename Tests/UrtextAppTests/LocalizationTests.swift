import Foundation
import Testing
@testable import UrtextApp

@Suite("Localization")
struct LocalizationTests {
    /// The plural forms each language needs, as Foundation picks them.
    static let pluralForms: [String: Set<String>] = [
        "en": ["one", "other"], "de": ["one", "other"],
        "es": ["one", "many", "other"], "fr": ["one", "many", "other"],
        "ja": ["other"], "ko": ["other"], "zh-Hans": ["other"], "zh-Hant": ["other"],
    ]

    static let catalogs = ["Sources/UrtextApp/Resources/Localizable.xcstrings", "Sources/Urtext/Localizable.xcstrings",
                           "Resources/InfoPlist.xcstrings"]

    @Test("Every string is translated into every language, with all its plural forms", arguments: catalogs)
    func catalogIsComplete(path: String) throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: root.appending(path: path)))
        #expect(!catalog.strings.isEmpty)
        for (key, entry) in catalog.strings {
            for (language, forms) in Self.pluralForms {
                guard let translation = entry.localizations?[language] else {
                    Issue.record("\(key) has no \(language) translation")
                    continue
                }
                #expect(translation.units.allSatisfy { $0.state == "translated" && !$0.value.isEmpty }, "\(key), \(language)")
                for plural in translation.plurals {
                    #expect(Set(plural.keys) == forms, "\(key), \(language)")
                }
            }
        }
    }

    @Test("Weekday names follow the app's language")
    @MainActor func calendarHasLocale() {
        #expect(AppStore(contactAccess: { .denied }).calendar.locale == .autoupdatingCurrent)
    }
}

private struct Catalog: Decodable {
    struct Entry: Decodable { var localizations: [String: Translation]? }
    struct Unit: Decodable { var state: String; var value: String }

    struct Translation: Decodable {
        struct Variations: Decodable { var plural: [String: Translation]? }
        var stringUnit: Unit?
        var variations: Variations?
        var substitutions: [String: Translation]?

        var plurals: [[String: Translation]] {
            [variations?.plural].compactMap { $0 } + (substitutions?.values.flatMap(\.plurals) ?? [])
        }
        var units: [Unit] {
            let nested = plurals.flatMap(\.values) + (substitutions.map { Array($0.values) } ?? [])
            return [stringUnit].compactMap { $0 } + nested.flatMap(\.units)
        }
    }

    var strings: [String: Entry]
}
