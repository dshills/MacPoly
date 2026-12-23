import PolyCore
import PolyEvaluation
@testable import PolyMCP
import XCTest

final class UVEditingToolTests: XCTestCase {
    private func scene(sharedBy count: Int = 1) -> (DocumentSnapshot, MeshHandle) {
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID, mesh = MeshHandle.plane(segX: 4, segZ: 2), other = MeshHandle.plane(segX: 4, segZ: 2)
        for i in 0..<count {
            let id = ObjectID()
            scene.objects[id] = SceneObject(id: id, name: i == 0 ? "Sheet" : "Copy \(i)", collectionID: root, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [])))
            scene.objectOrder.append(id)
        }
        let id = ObjectID()
        scene.objects[id] = SceneObject(id: id, name: "Twin", collectionID: root, kind: .mesh(.init(meshID: other.meshID, materialSlots: [])))
        scene.objectOrder.append(id)
        scene.collections[root]?.objectIDs = scene.objectOrder
        scene.meshes = [mesh.meshID: mesh, other.meshID: other]
        return (scene, mesh)
    }

    /// Paint stays where it is on the image, so a new map moves it on the surface. Each tool that makes one says so.
    func testChangingAPaintedMapWarns() async throws {
        var (scene, mesh) = scene()
        let coat = MaterialResource(name: "Coat"), sheet = scene.objectOrder[0]
        scene.materials[coat.id] = coat
        scene.objects[sheet]?.kind = .mesh(.init(meshID: mesh.meshID, materialSlots: [coat.id]))
        func run(_ scene: DocumentSnapshot, _ name: String, _ args: [String: JSONValue]) async -> MCPToolCallResult {
            let registry = MCPToolRegistry(host: InMemoryMCPDocumentHost(initialSnapshot: scene), renderEngine: MCPRenderEngine())
            return await registry.callTool(name: name, arguments: args.merging(["object": .string("Sheet")]) { a, _ in a })
        }
        let moves: [(String, [String: JSONValue])] = [
            ("uv_edit", ["action": .string("transform"), "faces": .array([.int(Int64(mesh.faces[0].id))]), "move": .array([.double(0.3), .double(0)])]),
            ("uv_edit", ["action": .string("pack"), "tile": .int(1002)]), ("uv_project", ["method": .string("box"), "scale": .double(2)]),
            ("uv_unwrap_and_pack", [:]), ("uv_smart_unwrap", [:])
        ]
        for (name, args) in moves {
            let result = await run(scene, name, args)
            XCTAssertFalse(result.isError, "\(name) \(result)")
            XCTAssertFalse("\(result)".contains("PAINT_MOVED"), "\(name) without paint")
        }
        let target = try PaintTarget(objectID: sheet, slot: 0, in: scene, size: 256), compositor = PaintCompositor(images: target.images)
        let layer = PaintLayer(name: "Base")
        let stack = try target.stack.applying(.add(layer)).filling(.object, layer: layer.id, values: .init(color: [1, 0, 0]),
                                                                   surface: target.surface(in: scene), slot: 0, compositor: compositor)
        let painted = try DocumentReducer.apply(command: target.command("Paint", to: stack, compositor: compositor), to: scene, selection: .init()).get().snapshot
        for (name, args) in moves {
            let result = await run(painted, name, args)
            XCTAssertFalse(result.isError, "\(name) \(result)")
            XCTAssertTrue("\(result)".contains("PAINT_MOVED") && "\(result)".contains("Coat"), "\(name) \(result)")
        }
        for action in ["pin", "inspect"] {
            let result = await run(painted, "uv_edit", ["action": .string(action), "faces": .array([.int(Int64(mesh.faces[0].id))])])
            XCTAssertFalse(result.isError || "\(result)".contains("PAINT_MOVED"), action)
        }
    }

    func testEditInspectUndoAndRefusals() async throws {
        let (scene, mesh) = scene()
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func call(_ action: String, _ more: [String: JSONValue] = [:]) async -> MCPToolCallResult {
            await registry.callTool(name: "uv_edit", arguments: more.merging(["object": .string("Sheet"), "action": .string(action)]) { a, _ in a })
        }
        func list(_ ids: [UInt64]) -> JSONValue { .array(ids.map { .int(Int64($0)) }) }
        let half = list([0, 1, 4, 5].map { mesh.faces[$0].id }), corner = Int64(mesh.corners[0].id)
        let refusals: [(String, [String: JSONValue])] = [
            ("paint", [:]), ("transform", ["faces": half]), ("transform", ["move": .array([.double(1), .double(0)])]), ("split", ["faces": list([.max >> 2])]),
            ("split", ["faces": half, "edges": list([mesh.edges[0].id])]), ("align", ["faces": half]), ("align", ["faces": half, "side": .string("north")]),
            ("movePins", ["positions": .array([.array([.int(corner), .double(0), .double(0)])])]), ("set", [:]), ("pack", ["tile": .int(5)]),
            ("pack", ["boxMin": .array([.double(0), .double(0)])]), ("copy", [:]), ("stitch", ["faces": half]), ("stack", ["faces": half])
        ]
        for (action, more) in refusals {
            let refused = await call(action, more)
            XCTAssertTrue(refused.isError, "\(action) \(more)")
        }
        let untouched = await host.readSnapshot()
        XCTAssertEqual(untouched.semanticHash(), scene.semanticHash())

        let steps: [(String, [String: JSONValue])] = [
            ("split", ["faces": half]), ("transform", ["faces": half, "move": .array([.double(0.3), .double(-0.2)]), "degrees": .double(30)]),
            ("turnToEdge", ["faces": half]), ("relax", ["keepBorders": .bool(false)]), ("pack", ["tile": .int(1002), "rotation": .string("quarter")]), ("stitch", ["faces": half]),
            ("set", ["positions": .array([.array([.int(corner), .double(0.1), .double(0.1)])])]), ("straighten", ["faces": half, "follow": .bool(true)]), ("copy", ["source": .string("Twin")])
        ]
        for (action, more) in steps {
            let result = await call(action, more)
            XCTAssertFalse(result.isError, "\(action) \(result)")
        }
        let last = await host.readSnapshot()
        XCTAssertEqual(last.meshes[mesh.meshID]?.corners.map(\.uv.x), mesh.corners.map(\.uv.x))
        for _ in steps { _ = try await host.undo() }
        let undone = await host.readSnapshot()
        XCTAssertEqual(undone.semanticHash(), scene.semanticHash(), "Each action is one step.")
        let inspected = await call("inspect")
        XCTAssertFalse(inspected.isError)
    }

    func testPinsBrushAndPickedEdges() async throws {
        let (scene, mesh) = scene()
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func call(_ action: String, _ more: [String: JSONValue]) async -> MCPToolCallResult {
            await registry.callTool(name: "uv_edit", arguments: more.merging(["object": .string("Sheet"), "action": .string(action)]) { a, _ in a })
        }
        func now() async -> MeshHandle { await host.readSnapshot().meshes[mesh.meshID]! }
        let corner = Int64(mesh.corners[0].id), corners: [String: JSONValue] = ["corners": .array([.int(corner)])]
        let target: [String: JSONValue] = ["positions": .array([.array([.int(corner), .double(-0.2), .double(-0.1)])])]
        let place = JSONValue.array([.double(0.5), .double(0.5)])
        for (action, more) in [("pin", [:]), ("movePins", target), ("relaxBrush", [:]), ("relaxBrush", ["path": .array([place]), "radius": .double(0)]),
                               ("relaxBrush", ["path": .array([.double(1)])]), ("transform", corners.merging(["scale": .array([.double(0), .double(1)])]) { a, _ in a })] as [(String, [String: JSONValue])] {
            let refused = await call(action, more)
            XCTAssertTrue(refused.isError, action)
        }
        let pinned = await call("pin", corners)
        XCTAssertFalse(pinned.isError, "\(pinned)")
        let moved = await call("movePins", target)
        XCTAssertFalse(moved.isError, "\(moved)")
        let bent = await now()
        XCTAssertEqual(bent.corners[0].uv.x, -0.2)
        // The pin leads and the brush keeps it.
        let brushed = await call("relaxBrush", ["path": .array([place, place]), "radius": .double(2), "strength": .double(1), "keepBorders": .bool(false)])
        XCTAssertFalse(brushed.isError, "\(brushed)")
        let after = await now()
        XCTAssertEqual(after.corners[0].uv.x, -0.2)
        let unpinned = await call("unpin", corners)
        XCTAssertFalse(unpinned.isError)
        let free = await now()
        XCTAssertEqual(free.corners.map(\.flags), mesh.corners.map(\.flags))
    }

    func testSharedMeshHasToBeAllowed() async throws {
        let (scene, _) = scene(sharedBy: 2)
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        var args: [String: JSONValue] = ["object": .string("Sheet"), "action": .string("pack"), "tile": .int(1002)]
        let refused = await registry.callTool(name: "uv_edit", arguments: args)
        XCTAssertTrue(refused.isError)
        XCTAssertTrue("\(refused)".contains("Copy 1"), "Names the others")
        args["allowShared"] = .bool(true)
        let allowed = await registry.callTool(name: "uv_edit", arguments: args)
        XCTAssertFalse(allowed.isError)
    }

    func testLayoutImage() async throws {
        let (scene, _) = scene()
        let registry = MCPToolRegistry(host: InMemoryMCPDocumentHost(initialSnapshot: scene), renderEngine: MCPRenderEngine())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let made = await registry.callTool(name: "uv_layout_image", arguments: ["object": .string("Sheet"), "outputPath": .string(url.path), "size": .int(128)])
        XCTAssertFalse(made.isError, "\(made)")
        XCTAssertEqual(try Data(contentsOf: url).prefix(4), Data([0x89, 0x50, 0x4e, 0x47]))
        for more: [String: JSONValue] in [["size": .int(1)], ["tile": .int(1)], ["outputPath": .string("/tmp/a.jpg")]] {
            let refused = await registry.callTool(name: "uv_layout_image", arguments: more.merging(["object": .string("Sheet"), "outputPath": .string(url.path)]) { a, _ in a })
            XCTAssertTrue(refused.isError)
        }
    }
}
