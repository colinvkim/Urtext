import Foundation

/// What `message_summary_info`, a property list, says about edits and Undo Send.
///
/// `ec` maps each edited part of a message to its versions, and `rp` lists the unsent parts.
/// The versions hold message text, so this looks only at which parts are listed.
struct EditSummary {
    /// Whether any part was edited and not then unsent.
    let isEdited: Bool
    /// Whether any part was unsent.
    let isUnsent: Bool
    /// Requires a complete list of original parts. A surviving caption must remain searchable.
    let isFullyUnsent: Bool

    init?(_ data: Data) {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        let unsent = Set((plist["rp"] as? [Int] ?? []).map(String.init))
        isUnsent = !unsent.isEmpty
        isEdited = (plist["ec"] as? [String: Any] ?? [:]).contains { part, versions in
            (versions as? [Any])?.isEmpty == false && !unsent.contains(part)
        }
        let parts = plist["otr"] as? [String: Any] ?? [:]
        isFullyUnsent = !isEdited && !parts.isEmpty && parts.keys.allSatisfy(unsent.contains)
    }
}
