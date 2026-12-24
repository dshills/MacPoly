import PolyCore
@testable import PolyMCP
import XCTest

final class ModifierAreaToolTests: XCTestCase {
    private func registry() -> (MCPToolRegistry, InMemoryMCPDocumentHost, DocumentSnapshot) {
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID
        for name in ["Part", "Other"] {
            let mesh = MeshHandle.cube(), object = SceneObject(name: name, collectionID: root, kind: .mesh(.init(meshID: mesh.meshID)))
            scene.meshes[mesh.meshID] = mesh
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
        }
        for name in ["Start", "End"] {
            let object = SceneObject(name: name, collectionID: root, transform: Transform(translation: [name == "End" ? 4 : 0, 0, 0]), kind: .empty)
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
        }
        scene.collections[root]?.objectIDs = scene.objectOrder
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        return (MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()), host, scene)
    }

    private func data(_ name: String, _ host: InMemoryMCPDocumentHost) async -> MeshObjectData? {
        await host.readSnapshot().objects.values.first { $0.name == name }?.kind.meshData
    }

    func testDescriptionsAreShortAndListedOnce() {
        for schema in MCPToolRegistry.modifierAreaSchemas {
            XCTAssertLessThanOrEqual(schema.description.count, 200, schema.name)
            XCTAssertEqual(MCPToolRegistry.allSchemas.filter { $0.name == schema.name }.count, 1)
        }
    }

    func testAddsAndChangesAModifierInOneStepEach() async throws {
        let (tools, host, scene) = registry()
        let ends = ["Start", "End"].map { name in scene.objects.values.first { $0.name == name }!.id.uuidString }
        let added = await tools.callTool(name: "modifier_shape", arguments: ["object": .string("Part"), "kind": .string("span"),
            "settings": .object(["from": .string(ends[0]), "to": .string(ends[1]), "sag": .double(0.5)])])
        XCTAssertFalse(added.isError, "\(added)")
        let changed = await tools.callTool(name: "modifier_shape", arguments: ["object": .string("Part"), "kind": .string("span"), "modifier": .string("Bend Between"),
            "settings": .object(["roll": .double(10)])])
        XCTAssertFalse(changed.isError, "\(changed)")
        let part = await data("Part", host), bend = try XCTUnwrap(part?.modifiers.first).id.uuidString
        let again = await tools.callTool(name: "modifier_shape", arguments: ["object": .string("Part"), "kind": .string("span"), "modifier": .string(bend),
            "settings": .object(["roll": .double(30)])])
        XCTAssertFalse(again.isError, "\(again)")
        let now = await data("Part", host)
        guard case .span(let s)? = now?.modifiers.first?.kind.shaping else { return XCTFail("no modifier") }
        XCTAssertEqual(now?.modifiers.count, 1)
        XCTAssertEqual([s.sag, s.rollDegrees], [0.5, 30])
        XCTAssertEqual([s.from?.uuidString, s.to?.uuidString], ends)
        for _ in 0..<2 { _ = try await host.undo() }
        let restored = try await host.undo()
        XCTAssertEqual(restored.snapshot.semanticHash(), scene.semanticHash())
    }

    func testFollowIsFittedWhenAdded() async throws {
        let (tools, host, scene) = registry()
        let other = scene.objects.values.first { $0.name == "Other" }!.id
        let result = await tools.callTool(name: "modifier_shape", arguments: ["object": .string("Part"), "kind": .string("follow"), "settings": .object(["targetObject": .string(other.uuidString)])])
        XCTAssertFalse(result.isError, "\(result)")
        guard case .follow(let s)? = await data("Part", host)?.modifiers.first?.kind.shaping else { return XCTFail("no modifier") }
        XCTAssertEqual(s.fit.count, 12)
    }

    func testGroupsLimitCopyAndRemove() async throws {
        let (tools, host, _) = registry()
        func call(_ name: String, _ args: [String: JSONValue]) async throws {
            let result = await tools.callTool(name: name, arguments: args)
            XCTAssertFalse(result.isError, "\(name): \(result)")
        }
        try await call("group_edit", ["object": .string("Part"), "action": .string("fill"), "group": .string("Top"), "area": .string("height"), "from": .double(0), "to": .double(0)])
        let filled = await data("Part", host)
        XCTAssertEqual(filled?.vertexGroups.first?.weights.ids.count, 4)
        let first = try XCTUnwrap(filled?.vertexGroups.first?.weights.ids.first)
        try await call("group_edit", ["object": .string("Part"), "action": .string("assign"), "group": .string("Top"), "vertexIDs": .array([.int(Int64(first))]), "weight": .double(0)])
        let assigned = await data("Part", host)
        XCTAssertEqual(assigned?.vertexGroups.first?.weights.ids.count, 3)
        try await call("modifier_add", ["object": .string("Part"), "kind": .string("bevel"), "name": .string("Edge")])
        try await call("modifier_limit", ["object": .string("Part"), "modifier": .string("Edge"), "area": .string("group"), "group": .string("Top"), "hiddenIn": .array([.string("editMode")])])
        let limited = await data("Part", host)
        XCTAssertEqual(limited?.modifiers.first?.reach, limited?.vertexGroups.first.map { ModifierReach(.group($0.id)) })
        XCTAssertEqual(limited?.modifiers.first?.hiddenIn, .editMode)
        try await call("modifier_copy", ["from": .string("Part"), "to": .array([.string("Other")])])
        let copied = await data("Other", host)
        XCTAssertEqual(copied?.modifiers.first?.name, "Edge")
        try await call("group_edit", ["object": .string("Part"), "action": .string("remove"), "group": .string("Top")])
        let removed = await data("Part", host)
        XCTAssertEqual(removed?.vertexGroups, [])
        XCTAssertNil(removed?.modifiers.first?.reach)
    }

    func testRefusesUnknownSettingsAndMissingThings() async {
        let (tools, host, scene) = registry()
        let bad: [(String, [String: JSONValue])] = [
            ("modifier_shape", ["object": .string("Part"), "kind": .string("waves"), "settings": .object(["hieght": .double(1)])]),
            ("modifier_shape", ["object": .string("Part"), "kind": .string("waves"), "height": .double(1)]),
            ("modifier_shape", ["object": .string("Part"), "kind": .string("bevel")]),
            ("modifier_limit", ["object": .string("Part"), "modifier": .string("None"), "area": .string("mask")]),
            ("modifier_copy", ["from": .string("Part"), "to": .array([.string("Other")])]),
            ("group_edit", ["object": .string("Part"), "action": .string("assign"), "group": .string("A"), "vertexIDs": .array([.int(999_999)])]),
            ("group_edit", ["object": .string("Part"), "action": .string("paint")])
        ]
        for (name, args) in bad {
            let result = await tools.callTool(name: name, arguments: args)
            XCTAssertTrue(result.isError, "\(name) \(args)")
        }
        let after = await host.readSnapshot()
        XCTAssertEqual(after.semanticHash(), scene.semanticHash())
    }
}
