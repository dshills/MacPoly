import XCTest
import PolyCore
@testable import PolyMCP

final class GeometrySourceMCPTests: XCTestCase {
    func testTextToolRejectsMissingOutlinesBeforeAddingEitherMeshKind() async throws {
        let start = DocumentSnapshot.makeEmpty()
        let host = InMemoryMCPDocumentHost(initialSnapshot: start)
        let tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        for editable in [true, false] {
            let result = await tools.callTool(name: "object_add_3d_text", arguments: [
                "text": .string("HI\n😀\nTX"), "fontName": .string("HelveticaNeue-Bold"), "editable": .bool(editable)
            ])
            XCTAssertTrue(result.isError)
            guard case .text(let message)? = result.content.first else { return XCTFail("Expected a diagnostic") }
            XCTAssertTrue(message.contains("😀") && message.contains("line 2"), message)
            let after = await host.readSnapshot()
            XCTAssertEqual(after.semanticHash(), start.semanticHash())
        }
    }

    func testQ12EditableSweepAndCurvedTextAreUndoable() async throws {
        let host = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty())
        let tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let points: JSONValue = .array([
            .array([.int(1), .int(0), .int(0)]), .array([.int(0), .int(1), .int(0)]),
            .array([.int(-1), .int(0), .int(0)]), .array([.int(0), .int(-1), .int(0)])
        ])
        let pipe = await tools.callTool(name: "object_add_curve_sweep", arguments: [
            "name": .string("Ring"), "points": points, "basis": .string("nurbs"), "closed": .bool(true)
        ])
        XCTAssertFalse(pipe.isError)
        let added = await host.readSnapshot()
        let curve = try XCTUnwrap(added.geometrySources.values.first)
        guard case .curve(let path) = curve else { return XCTFail("Expected editable curve.") }
        XCTAssertTrue(path.closed)
        let text = await tools.callTool(name: "object_add_3d_text", arguments: [
            "text": .string("BOB"), "heightMeters": .double(0.2), "depth": .double(0.04), "bevelSize": .int(0),
            "baselineObject": .string("Ring"), "alignment": .string("end"), "offsetMeters": .double(0.125)
        ])
        XCTAssertFalse(text.isError)
        let snapshot = await host.readSnapshot()
        let label = try XCTUnwrap(snapshot.geometrySources.values.compactMap { value -> TextSource? in
            if case .text(let input) = value { return input }
            return nil
        }.first)
        XCTAssertEqual(label.baseline, path)
        XCTAssertEqual(label.alignment, .end)
        XCTAssertEqual(label.offsetMeters, 0.125)
        let invalid = await tools.callTool(name: "object_add_3d_text", arguments: [
            "text": .string("Bad"), "baselineObject": .string("missing")
        ])
        XCTAssertTrue(invalid.isError)
        let afterFailure = await host.readSnapshot()
        XCTAssertEqual(afterFailure.semanticHash(), snapshot.semanticHash())
        let undone = try await host.undo()
        XCTAssertEqual(undone.snapshot.geometrySources.count, 1)
        let baked = await tools.callTool(name: "object_add_curve_sweep", arguments: [
            "points": points, "editable": .bool(false)
        ])
        XCTAssertFalse(baked.isError)
        let edited = await host.readSnapshot()
        XCTAssertEqual(edited.geometrySources.count, 1)
        XCTAssertEqual(edited.meshes.count, 2)
        let follower = try XCTUnwrap(edited.objects.values.first { $0.name != "Ring" })
        let constraint = await tools.callTool(name: "constraint_add_follow_path", arguments: [
            "object": .string(follower.id.uuidString), "curveObject": .string("Ring")
        ])
        XCTAssertFalse(constraint.isError)
        let driven = await host.readSnapshot()
        guard case .followCurve(let target, _, _, _) = driven.objects[follower.id]?.constraints.first?.kind else {
            return XCTFail("Expected a live path target.")
        }
        XCTAssertEqual(driven.curveSource(for: target), path)
    }
}
