import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMCP

/// A move on another skeleton in one call, the way an agent asks for it.
final class MoveTransferToolTests: XCTestCase {
    private let host = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty())
    private lazy var tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())

    @discardableResult
    private func call(_ tool: String, _ settings: String, fails: Bool = false, line: UInt = #line) async throws -> JSONValue {
        let given = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: Data(settings.utf8)).objectValue)
        let result = await tools.callTool(name: tool, arguments: given)
        XCTAssertEqual(result.isError, fails, "\(tool): \(result.content)", line: line)
        guard case .text(let text) = result.content.first else { throw PolyCoreError.invalidOperation("No reply") }
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    func testOneCallBringsAWalk() async throws {
        try await call("character_add", #"{"name":"Hero","moves":["walk"]}"#)
        try await call("character_add", #"{"name":"Friend","build":"small","translation":[2,0,0],"moves":[]}"#)
        let before = await host.readSnapshot()
        let dry = try await call("move_transfer", #"{"to":"Friend","clip":"Hero Walk","dryRun":true}"#)
        XCTAssertEqual(dry["changed"]?.boolValue, false)
        let same = await host.readSnapshot()
        XCTAssertEqual(same.revision, before.revision)
        let made = try await call("move_transfer", #"{"to":"Friend","from":"Hero"}"#)
        XCTAssertEqual(made["clip"]?.stringValue, "Friend Walk")
        XCTAssertEqual(made["ok"]?.boolValue, true, "\(made)")
        XCTAssertEqual(made["feetPlanted"]?.boolValue, true)
        XCTAssertEqual(made["unmatched"]?.arrayValue?.count, 0)
        XCTAssertGreaterThan(try XCTUnwrap(made["metersPerSecond"]?.doubleValue), 0.3)
        let after = await host.readSnapshot()
        XCTAssertEqual(after.clips.count, 2)
        _ = try await host.undo()
        let back = await host.readSnapshot()
        XCTAssertEqual(back.clips.count, 1)
        XCTAssertEqual(back.objects, before.objects)
        XCTAssertEqual(back.skeletons, before.skeletons)
    }

    func testAMoveFromAVideo() async throws {
        let movie = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("PolyExchangeTests/Fixtures/JumpingHero.mp4").path
        try await call("character_add", #"{"name":"Friend","moves":[]}"#)
        let before = await host.readSnapshot()
        for wrong in [#""clip":"Jump""#, #""startFrame":9,"endFrame":2"#, #""startFrame":-3"#, #""startFrame":5000"#] { try await call("move_transfer", #"{"to":"Friend","path":"\#(movie)",\#(wrong)}"#, fails: true) }
        let same = await host.readSnapshot()
        XCTAssertEqual(same.revision, before.revision)
        let made = try await call("move_transfer", #"{"to":"Friend","path":"\#(movie)","name":"Copied Jump"}"#)
        XCTAssertEqual(made["clip"]?.stringValue, "Copied Jump")
        XCTAssertGreaterThanOrEqual(made["matches"]?.arrayValue?.count ?? 0, 18, "\(made)")
        XCTAssertTrue(made["notes"]?.arrayValue?.contains { $0.stringValue?.contains("trial") == true } == true, "\(made)")
        let after = await host.readSnapshot()
        XCTAssertEqual(after.clips.count, 1)
        XCTAssertEqual(after.skeletons.count, 1)
        _ = try await host.undo()
        let back = await host.readSnapshot()
        XCTAssertTrue(back.clips.isEmpty)
    }

    func testCorrectionsAndWrongSettings() async throws {
        try await call("character_add", #"{"name":"Hero","moves":["walk","run"]}"#)
        try await call("character_add", #"{"name":"Friend","build":"tall","translation":[2,0,0],"moves":["idle"]}"#)
        let before = await host.readSnapshot()
        for wrong in [#"{"to":"Friend"}"#, #"{"to":"Friend","from":"Hero"}"#, #"{"to":"Friend","clip":"Hero Fly"}"#, #"{"to":"Friend","from":"Friend","clip":"Friend Idle"}"#, #"{"to":"Friend","clip":"Hero Walk","tempo":"quick"}"#,
                      #"{"to":"Friend","clip":"Hero Walk","matches":[{"bone":"Wing","follows":"Head"}]}"#, #"{"to":"Friend","path":"/nowhere/take.bvh"}"#, #"{"to":"Friend","clip":"Hero Walk","startFrame":9,"endFrame":2}"#, #"{"to":3}"#,
                      #"{"to":"Friend","clip":"Hero Walk","name":"Friend Idle"}"#] {
            try await call("move_transfer", wrong, fails: true)
        }
        let same = await host.readSnapshot()
        XCTAssertEqual(same.revision, before.revision)
        let made = try await call("move_transfer", #"{"to":"Friend","clip":"Hero Walk","matches":[{"bone":"Head"},{"bone":"Neck","follows":"Head"}]}"#)
        XCTAssertEqual(made["unmatched"]?.arrayValue, [.string("Head")])
    }
}
