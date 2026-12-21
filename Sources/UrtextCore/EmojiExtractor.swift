import Foundation

/// Counts complete emoji graphemes, preserving skin tones, flags, and joined sequences.
/// Never returns surrounding words or arbitrary combining characters as dictionary keys.
enum EmojiExtractor {
    private static let keycapBases: Set<UInt32> = [0x23, 0x2A, 0x30, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39]

    static func count(in text: String) throws -> [String: Int] {
        var counts: [String: Int] = [:]
        for (index, character) in text.enumerated() {
            if index.isMultiple(of: 1_024) { try Task.checkCancellation() }
            if let emoji = emoji(character) { counts[emoji, default: 0] += 1 }
        }
        return counts
    }

    /// A reaction is explicitly an emoji even if the glyph defaults to text (e.g. a bare heart).
    static func reaction(_ value: String) -> String {
        let glyph = value.replacingOccurrences(of: "\u{FE0E}", with: "")
        guard let character = glyph.first, glyph.count == 1 else { return value }
        return emoji(character, asReaction: true) ?? value
    }

    /// Some devices add an invisible U+FE0F and others leave it out.
    private static func emoji(_ character: Character, asReaction: Bool = false) -> String? {
        guard character.unicodeScalars.first?.properties.isEmoji == true else { return nil }
        let scalars = Array(character.unicodeScalars)
        guard let first = scalars.first, !scalars.contains(where: { $0.value == 0xFE0E }) else { return nil }

        // Digits, # and * have the Unicode Emoji property even when displayed as text.
        if keycapBases.contains(first.value) {
            let isKeycap = scalars.map(\.value) == [first.value, 0x20E3] || scalars.map(\.value) == [first.value, 0xFE0F, 0x20E3]
            return isKeycap ? "\(first)\u{FE0F}\u{20E3}" : nil
        }
        if (0x1F1E6...0x1F1FF).contains(first.value) {
            return scalars.count == 2 && scalars.allSatisfy { (0x1F1E6...0x1F1FF).contains($0.value) } ? String(character) : nil
        }
        // Subdivision flags use tag characters instead of regional indicators.
        if first.value == 0x1F3F4, scalars.count > 2, scalars.last?.value == 0xE007F {
            return scalars.dropFirst().dropLast().allSatisfy { (0xE0020...0xE007E).contains($0.value) } ? String(character) : nil
        }

        let components = scalars.split(separator: "\u{200D}", omittingEmptySubsequences: false)
        var hasEmojiPresentation = asReaction
        var standard = String.UnicodeScalarView()
        for component in components {
            guard let base = component.first, base.properties.isEmoji,
                  !base.properties.isEmojiModifier, !keycapBases.contains(base.value),
                  !(0x1F1E6...0x1F1FF).contains(base.value) else { return nil }
            var suffix = component.dropFirst()
            var explicitPresentation = false
            if suffix.first?.value == 0xFE0F {
                explicitPresentation = true
                suffix = suffix.dropFirst()
            }
            let hasModifier = suffix.count == 1 && suffix.first?.properties.isEmojiModifier == true
            guard suffix.isEmpty || (hasModifier && base.properties.isEmojiModifierBase) else { return nil }
            hasEmojiPresentation = hasEmojiPresentation || base.properties.isEmojiPresentation || explicitPresentation || hasModifier
            if !standard.isEmpty { standard.append("\u{200D}") }
            standard.append(base)
            if let modifier = suffix.first {
                standard.append(modifier)
            } else if !base.properties.isEmojiPresentation {
                standard.append("\u{FE0F}")
            }
        }
        return hasEmojiPresentation ? String(standard) : nil
    }
}
