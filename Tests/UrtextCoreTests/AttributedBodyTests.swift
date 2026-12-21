import Foundation
import Testing
@testable import UrtextCore

/// Messages writes `attributedBody` with NSArchiver, so the fixtures use it too.
func typedstream(of root: Any) -> Data {
    NSArchiver.archivedData(withRootObject: root)
}

func archivedBody(_ string: String) -> Data {
    typedstream(of: NSAttributedString(string: string))
}

@Suite("Message body decoding")
struct AttributedBodyTests {
    @Test("Reads the string from an archived body", arguments: [
        "Hi", "Running late 🏃🏽‍♀️ be there at 8", "",
        String(repeating: "long line ", count: 30),       // 16-bit length
        String(repeating: "much longer line ", count: 3000) // 32-bit length
    ])
    func decodes(_ string: String) {
        #expect(AttributedBody.string(from: archivedBody(string)) == string)
    }

    @Test("A mutable string body decodes too")
    func mutable() {
        let body = typedstream(of: NSMutableAttributedString(string: "edited 👍"))
        #expect(AttributedBody.string(from: body) == "edited 👍")
    }

    @Test("Damaged bodies give no text instead of a guess")
    func damaged() throws {
        let body = archivedBody("Hello there")
        let text = try #require(body.range(of: Data("Hello there".utf8)))
        #expect(AttributedBody.string(from: Data([0xFF, 0x01, 0x02, 0x03])) == nil)
        #expect(AttributedBody.string(from: body.prefix(text.lowerBound + 5)) == nil)
        #expect(AttributedBody.string(from: body.prefix(text.upperBound)) == nil)
        #expect(AttributedBody.string(from: body.dropFirst(5)) == nil)
        #expect(AttributedBody.string(from: Data()) == nil)
    }

    @Test("A nested attributed string isn't the message body")
    func nestedArchive() {
        let nested = typedstream(of: [NSAttributedString(string: "metadata")])
        #expect(AttributedBody.string(from: nested) == nil)
    }

    @Test("The text column wins when it has text; otherwise the body is used")
    func preference() {
        #expect(AttributedBody.text(plain: "plain", body: archivedBody("body")) == "plain")
        #expect(AttributedBody.text(plain: nil, body: archivedBody("body")) == "body")
        #expect(AttributedBody.text(plain: "", body: archivedBody("body")) == "body")
        #expect(AttributedBody.text(plain: "", body: nil) == nil)
        #expect(AttributedBody.text(plain: " ", body: archivedBody("\n\t")) == nil)
        #expect(AttributedBody.text(plain: nil, body: Data([1, 2])) == nil)
    }

    @Test("Plain text avoids copying the attributed body")
    func lazyBody() {
        func readBody() -> Data? {
            Issue.record("Unexpected archive read")
            return nil
        }
        #expect(AttributedBody.text(plain: "plain", body: readBody()) == "plain")
    }
}
