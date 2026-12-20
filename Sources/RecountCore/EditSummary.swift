import Foundation

/// Reads `message_summary_info`, the property list where Messages records edits and Undo Send.
///
/// `ec` maps each edited part of a message to its versions, and `rp` lists the unsent parts.
/// The versions hold message text, so this looks only at which parts are listed.
enum EditSummary {
    /// Whether any part was edited and not then unsent. Messages sets `date_edited` for Undo Send too,
    /// so the date alone can't tell.
    static func showsEdit(_ summary: Data) -> Bool {
        guard let plist = try? PropertyListSerialization.propertyList(from: summary, format: nil) as? [String: Any],
              let edits = plist["ec"] as? [String: Any] else { return false }
        let unsent = Set((plist["rp"] as? [Int] ?? []).map(String.init))
        return edits.contains { part, versions in
            (versions as? [Any])?.isEmpty == false && !unsent.contains(part)
        }
    }
}
