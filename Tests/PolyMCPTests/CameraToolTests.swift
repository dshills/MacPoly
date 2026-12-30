import Metal
import PolyCore
import PolyEvaluation
@testable import PolyMCP
import XCTest

final class CameraToolTests: XCTestCase {
    private func stage() throws -> (InMemoryMCPDocumentHost, MCPToolRegistry, SceneObject) {
        let scene = DocumentSnapshot.makeDefault()
        let camera = try XCTUnwrap(scene.objects.values.first { $0.kind.cameraData != nil })
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        return (host, MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()), camera)
    }

    func testAnAgentSetsLensFocusAndGuidesInOneStep() async throws {
        let (host, tools, camera) = try stage()
        let subject = try XCTUnwrap(DocumentSnapshot.makeDefault().objects.values.first { $0.kind.meshData != nil }).name
        let result = await tools.callTool(name: "camera_edit", arguments: [
            "action": .string("set"), "camera": .string(camera.name), "focalLength": .double(85), "sensorWidth": .double(24.89),
            "focusObject": .string(subject), "fStop": .double(1.8), "guides": .array([.string("thirds")]), "shiftUp": .double(0.1), "squeeze": .double(2)])
        XCTAssertNotEqual(result.isError, true)
        let scene = await host.readSnapshot()
        let data = try XCTUnwrap(scene.objects[camera.id]?.kind.cameraData)
        XCTAssertEqual(data.projection, .perspective(focalLengthMM: 85))
        XCTAssertEqual(data.optics.sensorWidthMM, 24.89)
        XCTAssertEqual(data.optics.shiftY, 0.1)
        XCTAssertEqual(data.optics.squeeze, 2)
        XCTAssertEqual(data.optics.focus?.fStop, 1.8)
        XCTAssertEqual(data.optics.focus?.objectID.flatMap { scene.objects[$0]?.name }, subject)
        XCTAssertEqual(data.viewfinder.guides, [.thirds])
        _ = try await host.undo()
        let undone = await host.readSnapshot()
        XCTAssertEqual(undone.objects[camera.id]?.kind.cameraData?.optics, .standard)
    }

    func testRenderReceiptUsesEvaluatedCameraAndPerFieldOverrides() async throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Metal unavailable.") }
        let (_, tools, camera) = try stage()
        let edited = await tools.callTool(name: "camera_edit", arguments: [
            "action": .string("set"), "camera": .string(camera.name), "blur": .bool(true),
            "fStop": .double(2.8), "focusDistance": .double(4.9)])
        XCTAssertNotEqual(edited.isError, true)
        func check(_ overrides: [String: JSONValue], aperture: Double, distance: Double) async throws {
            let args: [String: JSONValue] = ["camera": .string(camera.name), "engine": .string("pathtracer"),
                "width": .int(64), "height": .int(48), "spp": .int(1), "bounces": .int(1),
                "denoise": .bool(false), "includeBase64Image": .bool(false)]
            let result = await tools.callTool(name: "render_frame", arguments: args.merging(overrides) { $1 })
            XCTAssertNotEqual(result.isError, true)
            guard case .text(let text) = result.content.first else { return XCTFail("Missing receipt") }
            let reply = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
            XCTAssertEqual(try XCTUnwrap(reply["apertureFStop"]?.doubleValue), aperture, accuracy: 1e-6)
            XCTAssertEqual(try XCTUnwrap(reply["focusDistance"]?.doubleValue), distance, accuracy: 1e-6)
        }
        try await check([:], aperture: 2.8, distance: 4.9)
        try await check(["focusDistance": .double(2)], aperture: 2.8, distance: 2)
        try await check(["apertureFStop": .double(0)], aperture: 0, distance: 4.9)
    }

    func testMistakesSayWhatToDo() async throws {
        let (host, tools, camera) = try stage()
        for (more, words) in [(["zoom": JSONValue.double(2)], "has no setting"), ([:], "at least one setting"),
                              (["guides": .array([.string("spiral")])], "thirds"), (["focusPoint": .array([.double(1)])], "[x, y, z]"),
                              (["focusObject": .string(camera.name)], "another object")] as [([String: JSONValue], String)] {
            let result = await tools.callTool(name: "camera_edit",
                                              arguments: more.merging(["action": .string("set"), "camera": .string(camera.name)]) { a, _ in a })
            XCTAssertEqual(result.isError, true)
            XCTAssertTrue("\(result)".contains(words), "\(result)")
        }
        let scene = await host.readSnapshot()
        XCTAssertEqual(scene.objects[camera.id]?.kind.cameraData?.optics, .standard)
    }
}
