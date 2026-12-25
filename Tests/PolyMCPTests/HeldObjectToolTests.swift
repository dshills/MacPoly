import XCTest
import PolyCore
import simd
@testable import PolyMCP

/// The whole way of an agent: a character, a sword in its hand, one file for each.
final class HeldObjectToolTests: XCTestCase {
    private let host = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty())
    private lazy var tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())

    private func call(_ tool: String, _ settings: String, line: UInt = #line) async throws -> JSONValue {
        let result = await tools.callTool(name: tool, arguments: try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: Data(settings.utf8)).objectValue))
        XCTAssertFalse(result.isError, "\(tool): \(result.content)", line: line)
        guard case .text(let text) = result.content.first else { throw PolyCoreError.invalidOperation("No reply") }
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    func testASwordInTheHandAndOneFileForEach() async throws {
        let made = try await call("character_add", #"{"name":"Mira","moves":["idle","walk","swordReady","swordSlash"]}"#)
        let grip = try XCTUnwrap(made["grip"]), note = try XCTUnwrap(grip["note"]?.stringValue), bone = try XCTUnwrap(grip["bone"]?.stringValue)
        XCTAssertTrue(note.contains("object_attach_to_bone") && note.contains("place hand"), note)
        _ = try await call("object_add_primitive", #"{"kind":"cube","name":"Sword","size":[0.04,0.75,0.012]}"#)
        let held = try await call("object_attach_to_bone", #"{"action":"attach","object":"Sword","character":"Mira","bone":"\#(bone)","place":"hand"}"#)
        // At the first frame of the idle the arm hangs down, so the sword is beside the body and not where the fist is at rest.
        let place = try XCTUnwrap(held["position"]?.vec3Value), rest = try XCTUnwrap(grip["position"]?.vec3Value)
        XCTAssertLessThan(abs(place.x), 0.45)
        XCTAssertGreaterThan(simd_distance(place, rest), 0.3)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("held-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let check = try await call("game_asset_check", #"{"objects":["Mira"],"engine":"godot"}"#)
        XCTAssertTrue(check["notes"]?.arrayValue?.contains { $0.stringValue?.hasPrefix("“Sword” comes along") == true } == true, "\(check)")
        let files = try await call("game_asset_export", #"{"objects":["Mira","Sword"],"engine":"godot","outputDirectory":"\#(folder.path)","allowLoss":["materials","animation"]}"#)
        XCTAssertEqual(files["refused"]?.arrayValue?.count, 0, "\(files)")
        XCTAssertEqual(files["files"]?.arrayValue?.count, 2)
        XCTAssertTrue(files["notes"]?.arrayValue?.contains { $0.stringValue?.contains("export “Mira”, which takes it along") == true } == true, "\(files)")
    }
}
