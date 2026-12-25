import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMCP

/// A video in, a camera that moves with it out, the way an agent asks for it.
final class FootageToolTests: XCTestCase {
    private let host = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty())
    private lazy var tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
    private let walk = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("PolyMetalTests/Fixtures/Walk.mp4").path

    @discardableResult
    private func match(_ settings: String, fails: Bool = false, line: UInt = #line) async throws -> JSONValue {
        let given = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: Data(settings.utf8)).objectValue)
        let result = await tools.callTool(name: "match_video", arguments: given)
        XCTAssertEqual(result.isError, fails, "\(result.content)", line: line)
        guard case .text(let text) = result.content.first else { throw PolyCoreError.invalidOperation("No reply") }
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    func testOneCallAddsTheCamera() async throws {
        let before = await host.readSnapshot(), made = try await match(#"{"path":"\#(walk)"}"#)
        XCTAssertEqual(made["changed"]?.boolValue, true, "\(made)")
        XCTAssertEqual(made["frames"]?.intValue, 48)
        XCTAssertEqual(made["sizeIsGuessed"]?.boolValue, true)
        XCTAssertEqual(made["cameraHeight"]?.doubleValue ?? 0, 1.5, accuracy: 0.1)
        let after = await host.readSnapshot(), id = try XCTUnwrap(made["cameraID"]?.stringValue.flatMap(UUID.init(uuidString:)))
        guard case .camera? = after.objects[ObjectID(rawValue: id)]?.kind else { return XCTFail("No camera") }
        XCTAssertEqual(after.objects.count, before.objects.count + 1)
        _ = try await host.undo()
        let back = await host.readSnapshot()
        XCTAssertEqual(back.objects, before.objects)
        XCTAssertTrue(back.clips.isEmpty)
    }

    func testMeasuringChangesNothingAndAKnownLengthGivesTheSize() async throws {
        let before = await host.readSnapshot()
        let made = try await match(#"{"path":"\#(walk)","to":0.8,"dryRun":true,"floor":[240,190],"known":{"start":[150,200],"end":[330,200],"meters":3}}"#)
        XCTAssertEqual(made["changed"]?.boolValue, false)
        XCTAssertEqual(made["sizeIsGuessed"]?.boolValue, false)
        XCTAssertNil(made["cameraID"])
        let after = await host.readSnapshot()
        XCTAssertEqual(after.revision, before.revision)
    }

    func testWrongSettingsChangeNothing() async throws {
        let before = await host.readSnapshot()
        for wrong in [#""from":2,"to":1"#, #""from":-1"#, #""lens":"wide""#, #""lens":1"#, #""floor":[1]"#] { try await match(#"{"path":"\#(walk)",\#(wrong)}"#, fails: true) }
        try await match(#"{"path":"/nowhere/Clip.mp4"}"#, fails: true)
        try await match("{}", fails: true)
        let after = await host.readSnapshot()
        XCTAssertEqual(after.revision, before.revision)
    }

}
