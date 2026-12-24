import XCTest
import PolyCore
@testable import PolyMCP

final class SculptToolsToolTests: XCTestCase {
    private var host: InMemoryMCPDocumentHost!
    private var registry: MCPToolRegistry!

    private func call(_ name: String, _ args: [String: JSONValue]) async throws -> JSONValue? {
        var args = args
        args["object"] = args["object"] ?? .string("Ball")
        let result = await registry.callTool(name: name, arguments: args)
        guard case .text(let body) = result.content.first else { XCTFail("No text"); return nil }
        if result.isError { return nil }
        return try JSONDecoder().decode(JSONValue.self, from: Data(body.utf8))
    }
    private func points(_ p: [[Double]]) -> JSONValue { .array(p.map { .array($0.map { .double($0) }) }) }
    private func ballMesh() async -> MeshHandle {
        let scene = await host.readSnapshot()
        let ball = scene.objects.values.first { $0.name == "Ball" }!
        return scene.meshes[ball.kind.meshData!.meshID]!
    }

    override func setUp() async throws {
        host = InMemoryMCPDocumentHost()
        registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let made = await registry.callTool(name: "object_add_primitive", arguments: [
            "kind": .string("uvSphere"), "name": .string("Ball"), "radius": .double(1), "segments": .int(48), "rings": .int(32)
        ])
        XCTAssertFalse(made.isError)
    }

    func testStrokesWithStampsAndProtection() async throws {
        let path = points([[0, 0, 1], [0.3, 0, 0.95]])
        for brush in SculptBrushKind.allCases where !brush.isOriginal {
            let before = await ballMesh().contentHashHex
            let done = try await call("mesh_sculpt_stroke", ["brush": .string(brush.rawValue), "points": path, "radius": .double(0.4), "strength": .double(0.8)])
            XCTAssertNotNil(done, brush.rawValue)
            let after = await ballMesh().contentHashHex
            XCTAssertNotEqual(after, before, brush.rawValue)
        }
        let stamped = try await call("mesh_sculpt_stroke", ["brush": .string("draw"), "points": path, "radius": .double(0.4), "stamp": .string("scales"),
            "stampPlacement": .string("rolled"), "protect": .array([.string("faceSet"), .string("cavities")]), "protectAmount": .double(0.5), "detailSize": .double(0.05)])
        XCTAssertNotNil(stamped)
        let before = await host.readSnapshot().revision
        for bad: [String: JSONValue] in [["stamp": .string("wood")], ["protect": .array([.string("all")])], ["stampPath": .string("/no/such/picture.png")],
                                         ["stamp": .string("pores"), "stampScale": .double(99)], ["faceSet": .int(3)], ["viewDirection": .array([.int(0), .int(0), .int(0)])]] {
            let refused = try await call("mesh_sculpt_stroke", bad.merging(["brush": .string("draw"), "points": path]) { a, _ in a })
            XCTAssertNil(refused, "\(bad)")
        }
        let after = await host.readSnapshot().revision
        XCTAssertEqual(before, after)
    }

    func testFaceSetsMasksExtractionAndTrim() async throws {
        let square = points([[-0.4, -0.4, 1], [0.4, -0.4, 1], [0.4, 0.4, 1], [-0.4, 0.4, 1]])
        let look = JSONValue.array([.int(0), .int(0), .int(-1)])
        let masked = try await call("mesh_sculpt_mask", ["action": .string("outline"), "points": square, "viewDirection": look, "frontOnly": .bool(true)])
        XCTAssertGreaterThan(try XCTUnwrap(masked?["maskedVertices"]?.intValue), 10)
        let made = try await call("mesh_face_sets", ["action": .string("fromMask")])
        XCTAssertEqual(made?["sets"]?.arrayValue?.count, 1)
        let grown = try await call("mesh_face_sets", ["action": .string("grow"), "set": .int(1)])
        XCTAssertGreaterThan(try XCTUnwrap(grown?["sets"]?.arrayValue?.first?["faceCount"]?.intValue), try XCTUnwrap(made?["sets"]?.arrayValue?.first?["faceCount"]?.intValue))
        let shell = try await call("mesh_sculpt_mask", ["action": .string("extract"), "thickness": .double(0.05)])
        XCTAssertEqual(shell?["name"]?.stringValue, "Ball Extract")
        let hidden = try await call("mesh_face_sets", ["action": .string("hide"), "set": .int(1)])
        XCTAssertEqual(hidden?["hasHiddenFaces"]?.boolValue, true)

        let args: [String: JSONValue] = ["points": square, "eye": .array([.int(0), .int(0), .int(5)])]
        let refused = try await call("mesh_sculpt_trim", args)
        XCTAssertNil(refused, "Hidden faces")
        _ = try await call("mesh_face_sets", ["action": .string("showAll")])
        let missing = try await call("mesh_sculpt_trim", ["points": square])
        XCTAssertNil(missing, "No view")
        let volume = try await ballMesh().inspect().get().signedVolume
        let cut = try await call("mesh_sculpt_trim", args)
        XCTAssertEqual(cut?["isWatertight"]?.boolValue, true)
        XCTAssertLessThan(try XCTUnwrap(cut?["signedVolume"]?.doubleValue), volume)
        // One step back brings the whole ball back.
        _ = try await host.undo()
        let restored = try await ballMesh().inspect().get().signedVolume
        XCTAssertEqual(restored, volume)
        let unknown = try await call("mesh_face_sets", ["action": .string("hide"), "set": .int(99)])
        XCTAssertNil(unknown)
    }

    func testDetailLevels() async throws {
        let scene = await host.readSnapshot()
        let cube = await registry.callTool(name: "object_add_primitive", arguments: ["kind": .string("cube"), "name": .string("Box")])
        XCTAssertFalse(cube.isError)
        XCTAssertGreaterThan(scene.objects.count, 0)
        _ = try await call("mesh_multires", ["object": .string("Box"), "action": .string("create"), "levels": .int(3)])
        let sets = try await call("mesh_face_sets", ["object": .string("Box"), "action": .string("fromSharpEdges"), "angle": .double(80)])
        XCTAssertNotNil(sets)
        let masked = try await call("mesh_sculpt_mask", ["object": .string("Box"), "action": .string("invert")])
        XCTAssertGreaterThan(try XCTUnwrap(masked?["maskedVertices"]?.intValue), 0)
        let trimmed = try await call("mesh_sculpt_trim", ["object": .string("Box"), "points": points([[-0.1, -0.1, 1], [0.1, -0.1, 1], [0, 0.1, 1]]),
                                                          "viewDirection": .array([.int(0), .int(0), .int(-1)])])
        XCTAssertNil(trimmed)
    }
}
