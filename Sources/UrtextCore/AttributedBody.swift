import Foundation

/// Reads the plain string from a Messages `attributedBody` blob, an `NSAttributedString`
/// in Apple's typedstream archive format. Messages on recent macOS often leaves `text`
/// empty and stores the body only here.
///
/// This reads the string's bytes and nothing else. It never instantiates archived
/// objects, so it can't run code from the blob, and it ignores attributes and attachments.
enum AttributedBody {
    static func text(plain: String?, body: @autoclosure () -> Data?) -> String? {
        let plainIsPlaceholder = plain.map(onlyPlaceholders) == true
        if let plain, !plain.isEmpty, !plainIsPlaceholder { return plain }
        let archived = body().flatMap(string(from:))
        if let archived, !archived.isEmpty { return onlyPlaceholders(archived) ? nil : archived }
        return plainIsPlaceholder ? nil : archived ?? plain
    }

    // Messages uses U+FFFC for attachments and U+FFFD for older app messages.
    private static func onlyPlaceholders(_ text: String) -> Bool {
        var found = false
        for scalar in text.unicodeScalars {
            if scalar == "\u{FFFC}" || scalar == "\u{FFFD}" { found = true }
            else if !scalar.properties.isWhitespace { return false }
        }
        return found
    }

    static func string(from blob: Data) -> String? {
        blob.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            // The string's class name comes before its contents; its bytes follow the
            // first one-character type signature "+" (0x01 0x2B) after that name.
            guard let marker = find(Array("NSString".utf8), in: bytes, from: 0)
                    ?? find(Array("NSMutableString".utf8), in: bytes, from: 0),
                  let signature = find([0x01, 0x2B], in: bytes, from: marker) else { return nil }
            var index = signature + 2
            guard let length = readLength(bytes, at: &index), length <= bytes.count - index else { return nil }
            return String(bytes: UnsafeBufferPointer(rebasing: bytes[index..<index + length]), encoding: .utf8)
        }
    }

    /// Typedstream integers are one signed byte, or a tag (0x81, 0x82) and a little-endian
    /// 16- or 32-bit value. Lengths are never negative.
    private static func readLength(_ bytes: UnsafeBufferPointer<UInt8>, at index: inout Int) -> Int? {
        guard index < bytes.count else { return nil }
        let tag = bytes[index]
        index += 1
        let width: Int
        switch tag {
        case 0x00...0x7F: return Int(tag)
        case 0x81: width = 2
        case 0x82: width = 4
        default: return nil
        }
        guard bytes.count - index >= width else { return nil }
        var value = 0
        for offset in 0..<width { value |= Int(bytes[index + offset]) << (8 * offset) }
        index += width
        let signBit = 1 << (8 * width - 1)
        return value & signBit == 0 ? value : nil
    }

    private static func find(_ pattern: [UInt8], in bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int? {
        guard pattern.count <= bytes.count else { return nil }
        var index = start
        while index <= bytes.count - pattern.count {
            if bytes[index] == pattern[0], pattern.indices.allSatisfy({ bytes[index + $0] == pattern[$0] }) {
                return index
            }
            index += 1
        }
        return nil
    }
}
