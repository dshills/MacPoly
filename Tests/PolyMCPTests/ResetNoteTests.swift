import XCTest
@testable import PolyMCP

/// Agents and scripts read about a reset of the graphics chip in the answer of the tool that made the picture.
final class ResetNoteTests: XCTestCase {
    private func answer(_ result: MCPToolCallResult) throws -> [String: JSONValue] {
        guard case .text(let text)? = result.content.first else { throw XCTSkip("No text") }
        return try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)).objectValue)
    }

    func testANoteJoinsTheAnswer() throws {
        let plain = MCPToolCallResult.json(.object(["width": .int(64)]), extraContent: [.image(base64Data: "AA==", mimeType: "image/png")])
        let noted = plain.adding(note: "A reset")
        XCTAssertEqual(try answer(noted)["notes"], .array([.string("A reset")]))
        XCTAssertEqual(try answer(noted)["width"], .int(64))
        XCTAssertEqual(noted.content.count, 2, "The picture stays.")
        XCTAssertEqual(try answer(noted.adding(note: "Another"))["notes"], .array([.string("A reset"), .string("Another")]))
    }

    func testOtherAnswersStayAsTheyAre() throws {
        let list = MCPToolCallResult.json(.array([.int(1)])).adding(note: "A reset")
        guard case .text(let text)? = list.content.first else { return XCTFail("No text") }
        XCTAssertEqual(text, "[1]")
        let odd = MCPToolCallResult.json(.object(["notes": .string("own")])).adding(note: "A reset")
        XCTAssertEqual(try answer(odd)["notes"], .string("own"))
    }
}
