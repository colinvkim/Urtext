import Foundation

/// What `message_summary_info`, a property list, says about edits and Undo Send.
///
/// `ec` maps each edited part of a message to its versions, and `rp` lists the unsent parts.
/// Only the part IDs and version dates matter here. Never read a version's text.
struct EditSummary {
    /// Whether any part was edited and not then unsent.
    let isEdited: Bool
    let latestEdit: TimeInterval?
    let unsentParts: Set<String>
    var isUnsent: Bool { !unsentParts.isEmpty }
    let isFullyUnsent: Bool

    init?(_ data: Data) {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        let unsent = Set((plist["rp"] as? [Int] ?? []).map(String.init))
        var edited = false
        var latest: TimeInterval?
        for (part, history) in plist["ec"] as? [String: Any] ?? [:] where !unsent.contains(part) {
            guard let versions = history as? [Any], !versions.isEmpty else { continue }
            edited = true
            for case let version as [String: Any] in versions {
                guard let date = version["d"] as? NSNumber, CFGetTypeID(date) != CFBooleanGetTypeID() else { continue }
                // Fractional seconds since 2001, unlike date_edited which can be nanoseconds.
                let seconds = date.doubleValue
                if seconds > (latest ?? 0), seconds < 31_525_344_000 { latest = seconds }
            }
        }
        guard edited || !unsent.isEmpty else { return nil }
        isEdited = edited
        latestEdit = latest
        unsentParts = unsent
        let parts = plist["otr"] as? [String: Any] ?? [:]
        isFullyUnsent = !isEdited && !parts.isEmpty && parts.keys.allSatisfy(unsent.contains)
    }
}
