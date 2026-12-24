import XCTest
import PolyCore
import simd
@testable import PolyMCP

final class EverydayCommandToolTests: XCTestCase {
    private func call(_ registry: MCPToolRegistry, _ name: String, _ arguments: [String: JSONValue]) async throws -> [String: JSONValue] {
        let result = await registry.callTool(name: name, arguments: arguments)
        XCTAssertFalse(result.isError ?? false, "\(result.content)")
        return try JSONDecoder().decode(JSONValue.self, from: Data(text(result).utf8)).objectValue ?? [:]
    }

    private func text(_ result: MCPToolCallResult) -> String {
        result.content.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined()
    }

    private func refusal(_ registry: MCPToolRegistry, _ name: String, _ arguments: [String: JSONValue]) async -> String {
        let result = await registry.callTool(name: name, arguments: arguments)
        XCTAssertTrue(result.isError ?? false, "\(name) accepted \(arguments)")
        return text(result)
    }

    func testVisibilityIsOneStepAndRefusesUnknownSettings() async throws {
        let host = InMemoryMCPDocumentHost(), registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let scene = await host.readSnapshot()
        let object = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil })
        let hidden = try await call(registry, "visibility_change", ["action": "hide", "objects": .array([.string(object.name)])])
        XCTAssertEqual(hidden["changed"]?.arrayValue?.count, 1)
        var now = await host.readSnapshot()
        XCTAssertFalse(now.effectiveViewportVisible(objectID: object.id))
        var summary = await host.readHistorySummary()
        XCTAssertEqual(summary.undoCount, 1)
        _ = try await call(registry, "visibility_change", ["action": "reveal"])
        let isolated = try await call(registry, "visibility_change", ["action": "isolate", "objects": .array([.string(object.name)])])
        XCTAssertEqual(isolated["isolated"], JSONValue.bool(true))
        _ = try await call(registry, "visibility_change", ["action": "endIsolation"])
        now = await host.readSnapshot()
        XCTAssertNil(now.isolatedObjectIDs)

        let mesh = try XCTUnwrap(now.meshes[object.kind.meshData!.meshID])
        let part = try await call(registry, "visibility_change", ["action": "hide", "objects": .array([.string(object.name)]), "domain": "face",
                                                                 "ids": .array([.int(Int64(mesh.faces[0].id))])])
        XCTAssertEqual(part["hiddenFaceCount"]?.doubleValue, 1)
        summary = await host.readHistorySummary()
        let steps = summary.undoCount
        let message = await refusal(registry, "visibility_change", ["action": "hide", "object": "Cube"])
        XCTAssertTrue(message.contains("object"), message)
        summary = await host.readHistorySummary()
        XCTAssertEqual(summary.undoCount, steps)
    }

    func testACopyOnTheOriginalSaysSo() async throws {
        let host = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty()), registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        _ = try await call(registry, "object_add_primitive", ["kind": "cube", "name": "Crate", "translation": .array([.int(1), .int(0), .int(0)])])
        let same = try await call(registry, "object_duplicate", ["object": "Crate"])
        XCTAssertTrue(same["note"]?.stringValue?.contains("offset") == true, "\(same)")
        XCTAssertEqual(same["translation"], .from(SIMD3<Double>(1, 0, 0)))
        let beside = try await call(registry, "object_duplicate", ["object": "Crate", "offset": .array([.int(2), .int(0), .int(0)])])
        XCTAssertNil(beside["note"])
    }

    func testJoinMakesOneMeshInOneStep() async throws {
        let host = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty()), registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        for (name, x) in [("Hull", 0.0), ("Mast", 2), ("Keel", 4)] {
            _ = try await call(registry, "object_add_primitive", ["kind": "cube", "name": .string(name), "translation": .array([.double(x), .int(0), .int(0)])])
        }
        _ = try await call(registry, "material_create", ["name": "Oak"])
        _ = try await call(registry, "material_assign", ["object": "Mast", "material": "Oak"])
        let before = await host.readSnapshot(), steps = await host.readHistorySummary().undoCount
        let hull = try XCTUnwrap(before.objects.values.first { $0.name == "Hull" })
        let faces = before.objects.values.compactMap { $0.kind.meshData.flatMap { before.meshes[$0.meshID]?.faceCount } }.reduce(0, +)

        let reply = try await call(registry, "objects_join", ["objects": .array(["Hull", "Mast", "Keel"]), "newName": "Ship"])
        let after = await host.readSnapshot(), now = await host.readHistorySummary().undoCount
        XCTAssertEqual(now, steps + 1)
        XCTAssertEqual(after.objects.values.map(\.name), ["Ship"])
        XCTAssertEqual(reply["faceCount"]?.intValue, faces)
        let ship = try XCTUnwrap(after.objects[hull.id]), data = try XCTUnwrap(ship.kind.meshData), mesh = try XCTUnwrap(after.meshes[data.meshID])
        XCTAssertEqual(mesh.bounds.max.x, 4.5, accuracy: 0.6, "The parts keep their places.")
        XCTAssertTrue(data.materialSlots.contains { $0.flatMap { after.materials[$0] }?.name == "Oak" })
        _ = try await host.undo()
        let undone = await host.readSnapshot()
        XCTAssertEqual(undone.semanticHash(), before.semanticHash())

        let alone = await refusal(registry, "objects_join", ["objects": .array(["Hull", "Hull"])])
        XCTAssertTrue(alone.contains("two different"), alone)
        _ = try await call(registry, "modifier_add", ["object": "Keel", "kind": "bevel"])
        let modified = await refusal(registry, "objects_join", ["objects": .array(["Hull", "Keel"])])
        XCTAssertTrue(modified.contains("Keel") && modified.contains("modifier_apply_through"), modified)
        XCTAssertEqual(MCPToolGuide.search("join meshes").first?.name, "objects_join")
        XCTAssertEqual(MCPToolGuide.search("merge objects into one mesh").first?.name, "objects_join")
    }

    func testCopyGoesFromOneProjectToAnother() async throws {
        let first = MCPToolRegistry(host: InMemoryMCPDocumentHost(), renderEngine: MCPRenderEngine()), host = InMemoryMCPDocumentHost(), second = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let names = await host.readSnapshot().objects.values.filter { $0.kind.meshData != nil }.map(\.name)
        let before = await host.readSnapshot().objects.count
        _ = try await call(first, "clipboard_use", ["action": "copy", "objects": .array([.string(names[0])])])
        let pasted = try await call(second, "clipboard_use", ["action": "paste", "offset": .array([.int(1), .int(0), .int(0)])])
        XCTAssertEqual(pasted["pasted"]?.arrayValue?.count, 1)
        let after = await host.readSnapshot().objects.count
        XCTAssertEqual(after, before + 1)
        _ = await refusal(second, "clipboard_use", ["action": "paste", "objects": .array([])])
        _ = await refusal(second, "clipboard_use", ["action": "paste", "offset": .array([.int(1), .string("far"), .int(0), .int(0)])])
    }

    func testTheNewestActionIsReadChangedAndRepeated() async throws {
        let host = InMemoryMCPDocumentHost(), registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        _ = await refusal(registry, "action_adjust", ["action": "read"])
        _ = try await host.applyCommand(.addPrimitive(kind: .cylinder()), label: nil)
        let read = try await call(registry, "action_adjust", ["action": "read"])
        XCTAssertEqual(read["canChange"], JSONValue.bool(true))
        _ = try await call(registry, "action_adjust", ["action": "change", "values": .object(["radius": .double(2), "capEnds": .bool(false)])])
        var steps = try await call(registry, "history_go", [:])
        XCTAssertEqual(steps["currentStep"]?.doubleValue, 1)
        let message = await refusal(registry, "action_adjust", ["action": "change", "values": .object(["radios": .double(2)])])
        XCTAssertTrue(message.contains("radius"), message)
        _ = try await call(registry, "action_adjust", ["action": "repeat"])
        steps = try await call(registry, "history_go", ["step": .int(0)])
        XCTAssertEqual(steps["steps"]?.arrayValue?.count, 2)
        XCTAssertEqual(steps["currentStep"]?.doubleValue, 0)
        steps = try await call(registry, "history_go", ["step": .int(2)])
        XCTAssertEqual(steps["currentStep"]?.doubleValue, 2)
        _ = await refusal(registry, "history_go", ["step": .int(3)])
    }

    func testTransformFollowsDirectionsAndPivot() async throws {
        let host = InMemoryMCPDocumentHost(), registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let before = await host.readSnapshot()
        let object = try XCTUnwrap(before.objects.values.first { $0.kind.meshData != nil })
        let name = JSONValue.array([.string(object.name)])
        _ = try await call(registry, "selection_transform", ["action": "turn", "amount": .array([.int(0), .int(90), .int(0)]), "around": "anchor", "anchor": .array([.int(1), .int(0), .int(0)]), "objects": name])
        _ = try await call(registry, "selection_transform", ["action": "move", "amount": .array([.int(1), .int(0), .int(0)]), "directions": "object", "objects": name])
        let after = await host.readSnapshot()
        let place = try XCTUnwrap(after.objects[object.id]).transform.translation
        let start = object.transform.translation - SIMD3(1, 0, 0)
        // A quarter turn takes X to -Z, for the place around the anchor and for the object's own X.
        XCTAssertLessThan(simd_distance(place, SIMD3(1 + start.z, start.y, -start.x - 1)), 1e-9)
        let steps = await host.readHistorySummary()
        XCTAssertEqual(steps.undoCount, 2)
        _ = await refusal(registry, "selection_transform", ["action": "turn", "amount": .array([.int(10), .int(10), .int(0)]), "objects": name])
        _ = await refusal(registry, "selection_transform", ["action": "resize", "amount": .array([.int(1), .int(0), .int(1)]), "objects": name])
        _ = await refusal(registry, "selection_transform", ["action": "move", "amount": .array([.int(1), .int(0), .int(1)]), "pivot": "each"])
    }

    func testRegionSelectsWhatTheCameraSees() async throws {
        let host = InMemoryMCPDocumentHost(), registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let all = JSONValue.array([[0, 0], [1, 0], [1, 1], [0, 1]].map { JSONValue.array($0.map { .int(Int64($0)) }) })
        let objects = try await call(registry, "selection_region", ["outline": all])
        XCTAssertFalse(try XCTUnwrap(objects["selected"]?.arrayValue).isEmpty)
        let scene = await host.readSnapshot()
        let object = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }), mesh = try XCTUnwrap(scene.meshes[object.kind.meshData!.meshID])
        let seen = try await call(registry, "selection_region", ["outline": all, "object": .string(object.name)])
        let count = try XCTUnwrap(seen["selected"]?.arrayValue).count
        XCTAssertGreaterThan(count, 0)
        XCTAssertLessThan(count, mesh.faceCount, "The back is covered")
        let through = try await call(registry, "selection_region", ["outline": all, "object": .string(object.name), "covered": .bool(true)])
        XCTAssertEqual(through["selected"]?.arrayValue?.count, mesh.faceCount)
        let none = try await call(registry, "selection_region", ["outline": all, "object": .string(object.name), "covered": .bool(true), "combine": "subtract"])
        XCTAssertEqual(none["selected"]?.arrayValue?.count, 0)
        _ = await refusal(registry, "selection_region", ["outline": .array([])])
    }

    func testDescriptionsAreShortEnough() {
        for schema in MCPToolRegistry.everydaySchemas { XCTAssertLessThanOrEqual(schema.description.count, 200, schema.name) }
    }
}
