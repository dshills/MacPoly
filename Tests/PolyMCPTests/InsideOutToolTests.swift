import Metal
import PolyCore
import PolyEvaluation
@testable import PolyMCP
import XCTest

final class InsideOutToolTests: XCTestCase {
    private let host = InMemoryMCPDocumentHost(initialSnapshot: .makeDefault())
    private lazy var tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())

    private func call(_ tool: String, _ settings: String, line: UInt = #line) async throws -> [String: JSONValue] {
        let given = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: Data(settings.utf8)).objectValue)
        let result = await tools.callTool(name: tool, arguments: given)
        guard case .text(let text)? = result.content.first else { return [:] }
        XCTAssertFalse(result.isError, text, line: line)
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)).objectValue ?? [:]
    }

    /// The cube of a new scene, the wrong way round, with another one as its simpler copy.
    private func turnInward() async throws -> String {
        let scene = await host.readSnapshot()
        let cube = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }), data = try XCTUnwrap(cube.kind.meshData)
        let inward = try XCTUnwrap(scene.meshes[data.meshID]).flipNormals().get().mesh, far = try MeshHandle.cube(size: [1, 1, 1]).flipNormals().get().mesh
        let copy = SceneObject(name: "Far", collectionID: cube.collectionID, transform: .identity, kind: .mesh(MeshObjectData(meshID: far.meshID)))
        _ = try await host.applyCommand(.batch(commands: [
            .replaceMesh(meshID: data.meshID, newMesh: inward, label: "Flip"), .addObject(object: copy, mesh: far, meshName: "Far"),
            .setGameAsset(objectID: cube.id, spec: GameAssetSpec(levels: [DetailLevel(source: .authored(copy.id), screenCoverage: 0.2)]))
        ], label: "Setup"), label: nil)
        return cube.name
    }

    func testOneStepTurnsTheObjectAndItsDetailLevel() async throws {
        let name = try await turnInward()
        let warned = try await call("game_asset_check", #"{"engine":"unreal"}"#)["warnings"]?.arrayValue?.compactMap(\.stringValue) ?? []
        XCTAssertTrue(warned.contains { $0.hasPrefix("‘\(name)’ is inside out") && $0.contains("mesh_turn_right_side_out") }, "\(warned)")
        XCTAssertTrue(warned.contains { $0.hasPrefix("‘Far’ is inside out") }, "\(warned)")

        let before = await host.readHistorySummary().undoCount
        let turned = try await call("mesh_turn_right_side_out", #"{"objects":["\#(name)"]}"#)
        XCTAssertEqual(turned["turned"]?.arrayValue?.count, 2)
        let after = await host.readHistorySummary().undoCount
        XCTAssertEqual(after, before + 1)
        let scene = await host.readSnapshot()
        XCTAssertTrue(scene.meshes.values.allSatisfy { $0.signedVolume > 0 })
        let calm = try await call("game_asset_check", #"{"engine":"unreal"}"#)["warnings"]?.arrayValue?.compactMap(\.stringValue) ?? []
        XCTAssertFalse(calm.contains { $0.contains("inside out") }, "\(calm)")
        let again = try await call("mesh_turn_right_side_out", "{}")
        XCTAssertEqual(again["changed"]?.boolValue, false)
    }

    func testTheSceneCheckNamesItOnce() async throws {
        let name = try await turnInward(), scene = await host.readSnapshot()
        for quality in [EvaluationQuality.full, .interactive] {
            let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: quality)
            XCTAssertEqual(packet.diagnostics.filter { $0.code == InsideOutCheck.code }.count { $0.message.contains("‘\(name)’") }, 1, "\(quality)")
        }
    }

    func testAFinalPictureSaysSo() async throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Metal unavailable.") }
        _ = try await turnInward()
        let settings = #"{"engine":"pathtracer","width":96,"height":64,"spp":2,"includeBase64Image":false}"#
        let told = try await call("render_frame", settings)["warnings"]?.arrayValue
        XCTAssertEqual(told?.isEmpty, false)
        _ = try await call("mesh_turn_right_side_out", "{}")
        let calm = try await call("render_frame", settings)["warnings"]
        XCTAssertNil(calm)
    }
}
