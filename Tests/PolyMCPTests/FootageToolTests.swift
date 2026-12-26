import XCTest
import PolyCore
import PolyStorage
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

    func testSavedMatchKeepsItsCameraMotionAndSource() async throws {
        try await match(#"{"path":"\#(walk)"}"#)
        let original = await host.readSnapshot()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Walk.macpoly")
        _ = try PackageWriter().write(snapshot: original, to: file)
        let opened = try PackageReader().read(at: file).snapshot
        let id = try XCTUnwrap(original.renderSettings.activeCameraID)
        let clipID = try XCTUnwrap(original.renderSettings.activeClipID)
        XCTAssertEqual(opened.renderSettings.activeCameraID, id)
        XCTAssertEqual(opened.renderSettings.activeClipID, clipID)
        XCTAssertEqual(opened.objects[id]?.kind.cameraData, original.objects[id]?.kind.cameraData)
        XCTAssertEqual(opened.clips[clipID], original.clips[clipID])
        XCTAssertNotNil(original.tracking)
        XCTAssertEqual(opened.tracking, original.tracking)

        let url = URL(fileURLWithPath: walk), output = folder.appendingPathComponent("Test.mov")
        func plate(_ input: URL, _ destination: URL) throws -> MatchedPlate {
            try MatchedPlate(url: input, output: destination, scene: opened, camera: nil,
                             clip: opened.clips[clipID], start: 5, end: 12)
        }
        XCTAssertNoThrow(try plate(url, output))
        XCTAssertThrowsError(try plate(file, output))
        XCTAssertThrowsError(try plate(url, url))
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
