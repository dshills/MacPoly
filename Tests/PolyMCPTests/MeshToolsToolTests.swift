import PolyCore
@testable import PolyMCP
import simd
import XCTest

final class MeshToolsToolTests: XCTestCase {
    private func scene(_ mesh: MeshHandle) -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID, id = ObjectID()
        scene.objects = [id: SceneObject(id: id, name: "Part", collectionID: root, kind: .mesh(.init(meshID: mesh.meshID)))]
        scene.objectOrder = [id]
        scene.collections[root]?.objectIDs = [id]
        scene.meshes = [mesh.meshID: mesh]
        return scene
    }

    private func numbers(_ ids: [UInt64]) -> JSONValue { .array(ids.map { .int(Int64($0)) }) }

    private func edges(_ mesh: MeshHandle, _ keep: (Double, Double, Double) -> Bool) -> [UInt64] {
        mesh.edges.filter { edge in
            [edge.v0, edge.v1].allSatisfy { id in mesh.findVertex(id: id).map { keep($0.position.x, $0.position.y, $0.position.z) } ?? false }
        }.map(\.id)
    }

    func testEveryToolIsListedRunsAndUndoesInOneStep() async throws {
        let sheet = MeshHandle.plane(segX: 4, segZ: 4), split = try sheet.commitTriangulate().get().mesh
        let floor = MeshHandle.plane(width: 4, depth: 4), known = Set(floor.faces.map(\.id))
        let crossed = try floor.join(secondary: .cube(size: [1, 1, 1]), secondaryToPrimary: matrix_identity_double4x4, materialSlotOffset: 0).get().mesh
        let line = edges(sheet) { x, _, z in abs(z) < 1e-9 && abs(x) < 0.6 }
        let all = numbers(sheet.faces.map(\.id))
        let cases: [MeshTool: (MeshHandle, [String: JSONValue])] = [
            .bevelVertices: (sheet, ["vertexIDs": numbers([sheet.vertices[12].id]), "segments": .int(3), "corner": .string("flat")]),
            .rip: (sheet, ["edgeIDs": numbers(line), "fill": .bool(true)]),
            .collapse: (sheet, ["edgeIDs": numbers(line)]),
            .dissolveFlat: (sheet, [:]),
            .trianglesToQuads: (split, [:]),
            .reduceSubdivision: (sheet, [:]),
            .pushPull: (sheet, ["faceIDs": all, "distance": .double(-0.1)]),
            .shear: (sheet, ["faceIDs": all, "axis": .string("x"), "across": .string("z")]),
            .offsetEdgeLoops: (sheet, ["edgeIDs": numbers(line), "width": .double(0.1)]),
            .solidifyFaces: (sheet, ["faceIDs": all]),
            .wireframeFaces: (sheet, ["faceIDs": all]),
            .deleteLoop: (sheet, ["edgeIDs": numbers([line[0]])]),
            .intersect: (crossed, ["faceIDs": numbers(crossed.faces.map(\.id).filter { !known.contains($0) })])
        ]
        for tool in MeshTool.allCases {
            let (mesh, arguments) = try XCTUnwrap(cases[tool]), before = scene(mesh)
            let family = try XCTUnwrap(MeshToolFamily.allCases.first { $0.tools.contains(tool) })
            XCTAssertEqual(MCPToolRegistry.allSchemas.filter { $0.name == family.rawValue }.count, 1, tool.snakeName)
            let host = InMemoryMCPDocumentHost(initialSnapshot: before), registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
            let result = await registry.callTool(name: family.rawValue, arguments: arguments.merging(["object": .string("Part"), "action": .string(tool.snakeName)]) { a, _ in a })
            XCTAssertFalse(result.isError, "\(tool.snakeName): \(result)")
            let after = await host.readSnapshot()
            XCTAssertNotEqual(after.semanticHash(), before.semanticHash(), tool.snakeName)
            let restored = try await host.undo()
            XCTAssertEqual(restored.snapshot.semanticHash(), before.semanticHash(), tool.snakeName)
        }
    }

    func testDescriptionsAreShortAndSettingsMeanOneKindOfThing() {
        for family in MeshToolFamily.allCases {
            XCTAssertLessThanOrEqual(family.schema.description.count, 200)
            var kinds: [String: MeshToolParameter.Kind] = [:]
            for parameter in family.tools.flatMap(\.parameters) {
                switch (kinds.updateValue(parameter.kind, forKey: parameter.id), parameter.kind) {
                case (nil, _), (.length, .length), (.degrees, .degrees), (.fraction, .fraction): break
                default: XCTFail("\(family.rawValue) uses \(parameter.id) twice")
                }
            }
        }
        XCTAssertEqual(MeshToolFamily.allCases.flatMap(\.tools).count, MeshTool.allCases.count)
    }

    func testEdgeValuesAreSetReportedAndUndoneInOneStep() async throws {
        let mesh = MeshHandle.cube(), before = scene(mesh), ids = Array(mesh.edges.map(\.id).prefix(1))
        let host = InMemoryMCPDocumentHost(initialSnapshot: before), registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let made = await registry.callTool(name: "edge_set_values", arguments: ["object": .string("Part"), "edgeIDs": numbers(ids), "length": .double(1.5), "crease": .double(0.4), "bevelWeight": .double(0.75)])
        XCTAssertFalse(made.isError, "\(made)")
        let after = await host.readSnapshot()
        let summary = try XCTUnwrap(after.meshes.values.first?.edgeSummary(Set(ids), world: matrix_identity_double4x4))
        XCTAssertEqual(summary.lengths.lowerBound, 1.5, accuracy: 1e-9)
        XCTAssertEqual(summary.creases.lowerBound, 0.4, accuracy: 1e-6)
        XCTAssertEqual(summary.bevelWeights.lowerBound, 0.75, accuracy: 1e-6)
        let undone = try await host.undo()
        XCTAssertEqual(undone.snapshot.semanticHash(), before.semanticHash())
        for bad: [String: JSONValue] in [["length": .double(-1)], ["crease": .double(2)], [:], ["weight": .double(1)]] {
            let refused = await registry.callTool(name: "edge_set_values", arguments: bad.merging(["object": .string("Part"), "edgeIDs": numbers(ids)]) { a, _ in a })
            XCTAssertTrue(refused.isError, "\(bad)")
        }
    }

    func testASurfaceIsMadeShapedAndConverted() async throws {
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene(.cube())), registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func edit(_ action: String, _ args: [String: JSONValue] = [:]) async -> MCPToolCallResult {
            await registry.callTool(name: "surface_edit", arguments: args.merging(["action": .string(action)]) { a, _ in a })
        }
        func source() async -> SurfaceSource? {
            for case .surface(let surface) in await host.readSnapshot().geometrySources.values { return surface }
            return nil
        }
        typealias Args = [String: JSONValue]
        func hood(_ more: Args = [:]) -> Args { more.merging(["object": .string("Hood")]) { a, _ in a } }
        func place(_ x: Double, _ y: Double, _ z: Double) -> JSONValue { .array([.double(x), .double(y), .double(z)]) }
        let grid: [JSONValue] = (0..<12).map { (k: Int) -> JSONValue in
            let height = k == 5 ? 1.0 : 0.0
            return place(Double(k % 4), height, -Double(k / 4))
        }
        let move: Args = ["points": .array([.int(6)]), "positions": .array([place(2, 2, -1)]), "weights": .array([.double(2)])]
        let steps: [(String, Args)] = [
            ("add", ["name": .string("Hood"), "positions": .array(grid), "acrossCount": .int(4)]), ("read", hood()), ("set_points", hood(move)),
            ("add_row", hood(["direction": .string("along"), "row": .int(1)])), ("adjust", hood(["acrossSmoothness": .int(2), "detail": .int(3)]))
        ]
        for (action, args) in steps {
            let result = await edit(action, args)
            XCTAssertFalse(result.isError, action)
        }
        let made = await source(), surface = try XCTUnwrap(made)
        XCTAssertEqual(surface.v.count, 4)
        XCTAssertEqual(surface.u.degree, 2)
        XCTAssertEqual(surface.detail, 3)
        _ = try await host.undo()
        let before = await source()
        XCTAssertEqual(before?.detail, 8)
        let wrong: [(String, Args)] = [
            ("add", ["shape": .string("blob")]), ("add", ["positions": .array(grid)]), ("add_row", hood()),
            ("remove_row", hood(["direction": .string("across"), "row": .int(9)])), ("set_points", hood(["points": .array([.int(99)]), "weights": .array([.double(1)])])),
            ("adjust", hood()), ("read", ["object": .string("Part")]), ("read", hood(["detail": .int(1)])), ("melt", hood())
        ]
        for (action, args) in wrong {
            let refused = await edit(action, args)
            XCTAssertTrue(refused.isError, "\(action) \(args)")
        }
        let converted = await edit("convert", hood())
        XCTAssertFalse(converted.isError)
        let after = await source()
        XCTAssertNil(after)
    }

    func testAShapeIsAdjustedAfterwardsInOneStep() async throws {
        let before = scene(.cylinder()), host = InMemoryMCPDocumentHost(initialSnapshot: before), registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func set(_ args: [String: JSONValue]) async -> MCPToolCallResult { await registry.callTool(name: "object_set_shape", arguments: args.merging(["object": .string("Part")]) { a, _ in a }) }
        let changed = await set(["height": .double(5), "segments": .int(12), "capEnds": .bool(false)])
        XCTAssertFalse(changed.isError)
        var now = await host.readSnapshot()
        XCTAssertEqual(now.shape(of: now.objectOrder[0]), .cylinder(height: 5, segments: 12, capEnds: false))
        _ = try await host.undo()
        now = await host.readSnapshot()
        XCTAssertEqual(now.shape(of: now.objectOrder[0]), .cylinder())
        let ball = await set(["kind": .string("geoSphere"), "divisions": .int(3)])
        XCTAssertFalse(ball.isError)
        for wrong: [String: JSONValue] in [[:], ["rings": .int(4)], ["divisions": .int(0)], ["radius": .string("big")], ["kind": .string("blob")]] {
            let refused = await set(wrong)
            XCTAssertTrue(refused.isError, "\(wrong)")
        }
    }

    func testBevelModifierTakesTheSameChoices() async throws {
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene(.cube())), registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let settings: [String: JSONValue] = ["object": .string("Part"), "kind": .string("bevel"), "width": .double(0.2), "segments": .int(12), "filter": .string("all"),
                                             "points": .bool(true), "profile": .double(0.7), "corner": .string("flat")]
        let made = await registry.callTool(name: "modifier_add", arguments: settings)
        XCTAssertFalse(made.isError, "\(made)")
        let kinds = await host.readSnapshot().objects.values.compactMap(\.kind.meshData).flatMap(\.modifiers).map(\.kind)
        XCTAssertEqual(kinds, [.bevel(width: 0.2, segments: 12, filter: .all, angleDegrees: 30, shape: .init(points: true, profile: 0.7, corner: .flat))])
        let refused = await registry.callTool(name: "modifier_add", arguments: settings.merging(["corner": .string("round")]) { _, b in b })
        XCTAssertTrue(refused.isError)
    }

    /// Agents cannot see the corners, so the answer says which ones differ from the choice.
    func testBevelTellsAgentsAboutCornersThatDiffer() async throws {
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene(.cone(segments: 3))), registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        for (profile, expected) in [(0.9, true), (0.5, false)] {
            let made = await registry.callTool(name: "mesh_bevel", arguments: ["object": .string("Part"), "width": .double(0.2), "segments": .int(8), "profile": .double(profile)])
            XCTAssertFalse(made.isError, "\(made)")
            XCTAssertEqual("\(made)".contains("cut straight"), expected, "\(made)")
            _ = try await host.undo()
        }
    }

    func testWrongInputIsRefusedWithAReason() async throws {
        let mesh = MeshHandle.cube(), before = scene(mesh)
        let host = InMemoryMCPDocumentHost(initialSnapshot: before), registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let edge = numbers([mesh.edges[0].id]), vertex = numbers([mesh.vertices[0].id])
        func rip(_ more: [String: JSONValue]) -> (String, [String: JSONValue]) { ("mesh_open", more.merging(["action": .string("rip")]) { a, _ in a }) }
        func round(_ more: [String: JSONValue]) -> (String, [String: JSONValue]) { ("mesh_reshape", more.merging(["action": .string("bevel_vertices"), "vertexIDs": vertex]) { a, _ in a }) }
        let refused: [(String, [String: JSONValue])] = [
            rip([:]), rip(["edgeIDs": edge, "vertexIDs": vertex]), rip(["edgeIDs": .string("all")]), rip(["edgeIDs": .array([])]), rip(["edgeIDs": numbers([999_999])]),
            rip(["edgeIDs": edge, "width": .double(1)]), rip(["edgeIDs": edge, "faceIDs": edge]),
            round(["segments": .int(.max)]), round(["profile": .double(2)]), round(["corner": .string("wavy")]), round(["width": .string("wide")]),
            ("mesh_simplify", ["action": .string("dissolve_flat"), "keepBorders": .int(3)]), ("mesh_simplify", ["action": .string("dissolve_flat")]),
            ("mesh_simplify", ["action": .string("reduce_subdivision"), "levels": .int(0)]), ("mesh_simplify", ["action": .string("rip")]), ("mesh_simplify", [:]),
            ("mesh_bevel", ["width": .double(0.1), "corner": .string("wavy")]), ("mesh_bevel", ["width": .double(0.1), "profile": .double(-1)])
        ]
        for (name, arguments) in refused {
            let result = await registry.callTool(name: name, arguments: arguments.merging(["object": .string("Part")]) { a, _ in a })
            XCTAssertTrue(result.isError, "\(name) \(arguments)")
        }
        let after = await host.readSnapshot()
        XCTAssertEqual(after.semanticHash(), before.semanticHash())
        for corner in ["smooth", "flat", "point"] {
            let result = await registry.callTool(name: "mesh_bevel", arguments: ["object": .string("Part"), "width": .double(0.1), "segments": .int(12),
                                                                              "profile": .double(0.7), "corner": .string(corner)])
            XCTAssertFalse(result.isError, "\(corner): \(result)")
            _ = try await host.undo()
        }
    }
}
