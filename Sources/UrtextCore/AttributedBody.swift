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
            let new: UInt8 = 0x84
            let null: UInt8 = 0x85
            let endObject: UInt8 = 0x86
            var index = 0

            func consume(_ byte: UInt8) -> Bool {
                guard index < bytes.count, bytes[index] == byte else { return false }
                index += 1
                return true
            }

            func consumeName(_ value: String) -> Bool {
                guard readLength(bytes, at: &index) == value.utf8.count,
                      bytes[index...].starts(with: value.utf8) else { return false }
                index += value.utf8.count
                return true
            }

            // A mutable subclass, when present, precedes its superclass.
            func consumeClass(_ value: String, version: UInt8) -> Bool {
                let start = index
                if consume(new), consume(new), consumeName(value), consume(version) { return true }
                index = start
                return false
            }

            guard consume(4), consumeName("streamtyped"), readLength(bytes, at: &index) == 1000,
                  consume(new), consumeName("@"), consume(new) else { return nil }
            let mutable = consumeClass("NSMutableAttributedString", version: 0)
            guard consumeClass("NSAttributedString", version: 0),
                  consumeClass("NSObject", version: 0), consume(null) else { return nil }

            // The first field reuses the root's @ type (0x92). Its string class
            // refers back to NSObject, one slot later for a mutable root.
            guard consume(0x92), consume(new) else { return nil }
            _ = consumeClass("NSMutableString", version: 1)
            guard consumeClass("NSString", version: 1), consume(mutable ? 0x95 : 0x94),
                  consume(new), consumeName("+"), let length = readLength(bytes, at: &index),
                  length < bytes.count - index, bytes[index + length] == endObject else { return nil }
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
}
