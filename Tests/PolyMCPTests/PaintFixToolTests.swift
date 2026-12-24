@testable import PolyCore
import PolyEvaluation
@testable import PolyMCP
import XCTest

/// `object_paint` refuses input it would not follow, and says when a stroke is not whole.
final class PaintFixToolTests: XCTestCase {
    private let clay = MaterialResource(name: "Clay")
    private let red = JSONValue.array([.double(1), .double(0), .double(0)])
    private func point(_ x: Double, _ y: Double, _ more: JSONValue...) -> JSONValue { .array([.double(x), .double(y)] + more) }

    private func start(_ mesh: MeshHandle) -> (DocumentSnapshot, InMemoryMCPDocumentHost, MCPToolRegistry) {
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID, id = ObjectID()
        scene.objects = [id: SceneObject(id: id, name: "Crate", collectionID: root, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [clay.id])))]
        scene.objectOrder = [id]
        scene.collections[root]?.objectIDs = [id]
        scene.meshes = [mesh.meshID: mesh]
        scene.materials = [clay.id: clay]
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        return (scene, host, MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()))
    }
    private func call(_ registry: MCPToolRegistry, _ action: String, _ more: [String: JSONValue] = [:]) async -> MCPToolCallResult {
        await registry.callTool(name: "object_paint", arguments: more.merging(["object": .string("Crate"), "action": .string(action)]) { a, _ in a })
    }
    /// A square with a place in the map beside a narrower one without.
    private func halfMapped() throws -> MeshHandle {
        try MeshHandle.buildFromRaw(positions: [[-1, -0.5, 0], [0, -0.5, 0], [0, 0.5, 0], [-1, 0.5, 0], [0.5, -0.5, 0], [0.5, 0.5, 0]], faceCornerCounts: [4, 4],
                                    faceVertexIndices: [0, 1, 2, 3, 1, 4, 5, 2],
                                    cornerUVs: [[0.1, 0.1], [0.9, 0.1], [0.9, 0.9], [0.1, 0.9], [0.5, 0.5], [0.5, 0.5], [0.5, 0.5], [0.5, 0.5]]).get().mesh
    }

    func testWrongTypesAreRefusedBeforeAnythingChanges() async throws {
        let (_, host, registry) = start(try MeshHandle.cube().uvSmartUnwrap().get().mesh)
        let ready = await call(registry, "setup", ["size": .int(256)])
        XCTAssertFalse(ready.isError, "\(ready)")
        let before = await host.readSnapshot()
        let line = JSONValue.array([point(0.3, 0.5), point(0.7, 0.5)])
        func stroke(_ more: [String: JSONValue]) -> (String, String, [String: JSONValue]) { ("stroke", more.keys.first!, more.merging(["color": red, "points": line]) { a, _ in a }) }
        let wrong: [(action: String, key: String, more: [String: JSONValue])] = [
            ("change_layer", "visible", ["visible": .string("false")]), ("change_layer", "visible", ["visible": .int(0)]), ("change_layer", "name", ["name": .int(4)]),
            ("add_layer", "name", ["name": .bool(true)]), ("setup", "unwrap", ["unwrap": .string("true")]), ("setup", "separateTiles", ["separateTiles": .int(1)]),
            stroke(["view": .int(5)]), stroke(["mirror": .string("true")]), stroke(["followStroke": .int(1)]), stroke(["buildUp": .string("yes")]), stroke(["randomAngle": .int(1)]),
            stroke(["pressureSize": .string("no")]), stroke(["pressureStrength": .int(1)]), stroke(["points": .string("0.3, 0.5")]),
            stroke(["points": .array([point(0.3, 0.5, .string("0.4"))])]), stroke(["points": .array([point(0.3, 0.5, .null)])]),
            ("fill", "region", ["color": red, "region": .int(2)]), ("fill", "faces", ["color": red, "region": .string("faces"), "faces": .int(1)]),
            ("gradient", "radial", ["color": red, "points": line, "radial": .string("yes")])
        ]
        for (action, key, more) in wrong {
            let refused = await call(registry, action, more)
            XCTAssertTrue(refused.isError, "\(action) \(more)")
            XCTAssertTrue("\(refused)".contains(key), "\(key): \(refused)")
        }
        let after = await host.readSnapshot()
        XCTAssertEqual(after.revision, before.revision)
        XCTAssertEqual(after.semanticHash(), before.semanticHash())
        let hidden = await call(registry, "change_layer", ["visible": .bool(false)])
        XCTAssertFalse(hidden.isError)
        let last = await host.readSnapshot()
        XCTAssertEqual(last.paintStacks[clay.id]?.layers.first?.isVisible, false)
    }

    func testSetupRefusesWhatExistingLayersCannotFollow() async throws {
        let (_, host, registry) = start(try MeshHandle.cube().uvSmartUnwrap().get().mesh)
        let ready = await call(registry, "setup", ["size": .int(256), "separateTiles": .bool(false), "name": .string("Base")])
        XCTAssertFalse(ready.isError, "\(ready)")
        let before = await host.readSnapshot()
        for more in [["size": JSONValue.int(512)], ["separateTiles": .bool(true)], ["name": .string("Other")], ["opacity": .double(0.5)], ["blend": .string("multiply")]] {
            let refused = await call(registry, "setup", more)
            XCTAssertTrue(refused.isError, "\(more)")
        }
        let sized = await call(registry, "fill", ["color": red, "size": .int(1024)])
        XCTAssertTrue(sized.isError)
        let after = await host.readSnapshot()
        XCTAssertEqual(after.revision, before.revision)
        // Asking for what is there is fine.
        let same = await call(registry, "setup", ["size": .int(256), "separateTiles": .bool(false)])
        XCTAssertFalse(same.isError, "\(same)")
    }

    func testReportNamesFacesThatStayedUnpainted() async throws {
        let (_, host, registry) = start(try halfMapped())
        let whole = await call(registry, "stroke", ["size": .int(256), "color": red, "points": .array([point(0.2, 0.5), point(0.4, 0.5)])])
        XCTAssertFalse(whole.isError, "\(whole)")
        XCTAssertFalse("\(whole)".contains("warnings"), "\(whole)")
        let part = await call(registry, "stroke", ["color": red, "points": .array([point(0.2, 0.5), point(0.9, 0.5)])])
        XCTAssertFalse(part.isError, "\(part)")
        XCTAssertTrue("\(part)".contains("warnings") && "\(part)".contains("UV map"), "\(part)")
        let before = await host.readSnapshot()
        let none = await call(registry, "stroke", ["color": red, "points": .array([point(0.85, 0.5)])])
        XCTAssertTrue(none.isError)
        XCTAssertTrue("\(none)".contains("UV map"), "\(none)")
        let after = await host.readSnapshot()
        XCTAssertEqual(after.revision, before.revision)
    }

    func testWarningsNameEveryGap() {
        XCTAssertEqual(MCPToolRegistry.paintWarnings(isFull: false, missedUVs: false), [])
        let full = MCPToolRegistry.paintWarnings(isFull: true, missedUVs: false)
        XCTAssertEqual(full.count, 1)
        XCTAssertTrue(full[0].contains("memory limit"))
        XCTAssertEqual(MCPToolRegistry.paintWarnings(isFull: true, missedUVs: true).count, 2)
    }

    func testBrushSwitchesChangeTheStroke() async throws {
        func painted(_ more: [String: JSONValue], pressure: Double = 1) async throws -> [PaintPlace: PaintBlock]? {
            let (_, host, registry) = start(try halfMapped())
            let places = JSONValue.array([(0.2, 0.5), (0.35, 0.5), (0.2, 0.5)].map { point($0.0, $0.1, .double(pressure)) })
            let done = await call(registry, "stroke", more.merging(["size": .int(256), "color": red, "strength": .double(0.4), "radius": .double(0.15), "points": places]) { a, _ in a })
            XCTAssertFalse(done.isError, "\(done)")
            let made = await host.readSnapshot()
            return made.paintStacks[clay.id]?.layers.first?.planes[.color]
        }
        let plain = try await painted([:]), light = try await painted([:], pressure: 0.5)
        XCTAssertNotNil(plain)
        XCTAssertNotEqual(plain, light, "Pressure sizes the brush unless it is switched off.")
        let built = try await painted(["buildUp": .bool(true)]), fixed = try await painted(["pressureSize": .bool(false)], pressure: 0.5)
        XCTAssertNotEqual(plain, built)
        XCTAssertEqual(plain, fixed)
        let soft = try await painted(["pressureSize": .bool(false), "pressureStrength": .bool(true)], pressure: 0.5)
        XCTAssertNotEqual(fixed, soft)
        let square = try await painted(["tip": .string("square")]), turned = try await painted(["tip": .string("square"), "randomAngle": .bool(true)])
        XCTAssertNotEqual(square, turned)
        let off = try await painted(["buildUp": .bool(false), "randomAngle": .bool(false), "pressureSize": .bool(true), "pressureStrength": .bool(false)])
        XCTAssertEqual(plain, off)
    }

    /// Alpha of the paint in one map row, by column.
    private func row(_ y: Int, of snapshot: DocumentSnapshot) -> [UInt8] {
        let side = PaintBlock.side, planes = snapshot.paintStacks[clay.id]?.layers.last?.planes[.color] ?? [:]
        var alpha = [UInt8](repeating: 0, count: 256)
        for x in 0..<256 {
            guard let block = planes[PaintPlace(tile: 1001, x: x / side, y: y / side)] else { continue }
            let texel = (y % side) * side + x % side
            alpha[x] = block.pixels.bytes[texel * 4 + 3]
        }
        return alpha
    }

    func testFillKeepsToTheFacesItIsGiven() async throws {
        let mesh = try MeshHandle.buildFromRaw(positions: [[-1, -0.5, 0], [0, -0.5, 0], [0, 0.5, 0], [-1, 0.5, 0], [1, -0.5, 0], [1, 0.5, 0]], faceCornerCounts: [4, 4],
                                               faceVertexIndices: [0, 1, 2, 3, 1, 4, 5, 2],
                                               cornerUVs: [[0.1, 0.2], [0.4, 0.2], [0.4, 0.8], [0.1, 0.8], [0.6, 0.2], [0.9, 0.2], [0.9, 0.8], [0.6, 0.8]]).get().mesh
        let (_, host, registry) = start(mesh)
        let faces = JSONValue.array([.int(Int64(mesh.faces[0].id))])
        let filled = await call(registry, "fill", ["size": .int(256), "color": red, "faces": faces])
        XCTAssertFalse(filled.isError, "\(filled)")
        let after = await host.readSnapshot(), painted = row(128, of: after)
        XCTAssertEqual(painted[64], 255)
        XCTAssertEqual(painted[192], 0, "The other face stays as it was.")
        // Input that only makes sense for a part must not fill everything.
        let misplaced: [[String: JSONValue]] = [["faces": faces, "region": .string("object")], ["points": .array([point(0.3, 0.5)])], ["tolerance": .double(0.2)]]
        for more in misplaced {
            let refused = await call(registry, "fill", more.merging(["color": red]) { a, _ in a })
            XCTAssertTrue(refused.isError, "\(more)")
        }
        let last = await host.readSnapshot()
        XCTAssertEqual(last.revision, after.revision)
    }

    func testLongFineStrokeIsWholeOrRefused() async throws {
        let (_, host, registry) = start(try halfMapped())
        // About 20,000 dabs between two points. The stroke comes in from outside the canvas.
        let line = JSONValue.array([point(-9, 0.5), point(0.55, 0.5)])
        let done = await call(registry, "stroke", ["size": .int(256), "color": red, "points": line, "radius": .double(0.02), "spacing": .double(0.02)])
        XCTAssertFalse(done.isError, "\(done)")
        let after = await host.readSnapshot(), painted = row(128, of: after)
        XCTAssertEqual(painted[70], 255)
        XCTAssertEqual(painted[190], 255, "The stroke reaches its end.")
        let zigzag = (0..<24).map { point($0 % 2 == 0 ? -10 : 10, 0.5) }
        let refused = await call(registry, "stroke", ["color": red, "points": .array(zigzag), "radius": .double(0.02), "spacing": .double(0.02)])
        XCTAssertTrue(refused.isError, "\(refused)")
        XCTAssertTrue("\(refused)".contains("spacing"), "\(refused)")
        let last = await host.readSnapshot()
        XCTAssertEqual(last.revision, after.revision)
    }

    /// Faces are named on the shape that is edited. Levels and modifiers make new faces with IDs of their own.
    func testFacesAreFoundOnTheFinishedShape() async throws {
        let cube = try MeshHandle.cube().uvSmartUnwrap().get().mesh
        let top = try XCTUnwrap(cube.faces.first { face in
            let corners = cube.corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)].map(\.vertexID)
            return corners.allSatisfy { id in cube.vertices.contains { $0.id == id && $0.position.y > 0 } }
        })
        let split = ModifierKind.subdivide(levels: 2, viewportLevels: nil, preserveBoundaries: true, pinBoundaryCorners: true)
        let cases: [(name: String, levels: Int, modifiers: [ModifierKind])] = [
            ("plain", 0, []), ("levels", 2, []), ("subdivide", 0, [split]), ("solidify", 0, [.solidify(thickness: 0.05, offset: 0, createRim: true)]),
            ("array", 0, [.array(count: 2, offset: [3, 0, 0], rotationDegrees: .zero, scale: .one)]), ("bevel", 0, [.bevel(width: 0.1, segments: 2, filter: .all, angleDegrees: 30)]),
            ("mirror", 0, [.mirror(axis: .x, weldCenter: false, weldTolerance: 0.001, bisect: false)]), ("decimate", 0, [split, .decimate(ratio: 0.5, preserveBoundaries: true)])]
        // XCTest leaves out some failures of one line in an async test, so they are gathered.
        var wrong = [String]()
        for (name, levels, modifiers) in cases {
            for action in ["fill", "gradient", "mask"] {
                var (scene, _, _) = start(cube)
                let id = scene.objectOrder[0]
                guard var data = scene.objects[id]?.kind.meshData else { return XCTFail() }
                data.modifiers = modifiers.map { ModifierSpec(kind: $0) }
                scene.objects[id]?.kind = .mesh(data)
                if levels > 0 { scene.sculpts[cube.meshID] = try MultiresSculpt(cage: cube, levels: levels) }
                let host = InMemoryMCPDocumentHost(initialSnapshot: scene), registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
                var input: [String: JSONValue] = ["region": .string("faces"), "faces": .array([.int(Int64(top.id))]), "color": red]
                if action == "gradient" {
                    // The same color at both ends, so that the whole region has to show it.
                    input["points"] = .array([point(0.1, 0.5), point(0.9, 0.5)])
                    input["endColor"] = red
                }
                if action == "mask" {
                    let base = await call(registry, "fill", ["size": .int(256), "color": red]), masked = await call(registry, "mask", ["mask": .string("hide")])
                    XCTAssertFalse(base.isError || masked.isError, "\(name): \(base) \(masked)")
                    input["color"] = nil
                    input["maskValue"] = .double(1)
                } else { input["size"] = .int(256) }
                let done = await call(registry, action == "gradient" ? "gradient" : "fill", input)
                guard !done.isError else { wrong.append("\(name) \(action): \(done.content)"); continue }
                let made = await host.readSnapshot(), target = try PaintTarget(objectID: id, slot: 0, in: made), surface = try target.surface(in: made)
                let stack = try XCTUnwrap(made.paintStacks[target.materialID]), layer = try XCTUnwrap(stack.layers.last)
                func shows(_ origin: SIMD3<Double>, _ direction: SIMD3<Double>) throws -> Bool {
                    let hit = try XCTUnwrap(surface.hit(origin: origin, direction: direction), name), side = PaintBlock.side
                    let place = PaintPlace(tile: try XCTUnwrap(hit.tile), x: hit.x / side, y: hit.y / side), texel = (hit.y % side) * side + hit.x % side
                    let block = action == "mask" ? layer.planes[.mask]?[place] : layer.planes[.color]?[place]
                    return (block?.pixels.bytes[texel * 4 + (action == "mask" ? 0 : 3)] ?? 0) > 200
                }
                for (x, z) in [(0.1, 0.12), (-0.21, 0.17), (0.23, -0.19)] {
                    if try !shows([x, 5, z], [0, -1, 0]) { wrong.append("\(name) \(action) at \(x) \(z)") }
                    if try shows([x, z, 5], [0, 0, -1]) { wrong.append("\(name) \(action) front at \(x) \(z)") }
                    if try shows([x, -5, z], [0, 1, 0]) { wrong.append("\(name) \(action) bottom at \(x) \(z)") }
                }
            }
        }
        XCTAssertEqual(wrong, [])
    }

    func testUnknownFacesAreRefused() async throws {
        let (_, host, registry) = start(try MeshHandle.cube().uvSmartUnwrap().get().mesh)
        let refused = await call(registry, "fill", ["size": .int(256), "color": red, "faces": .array([.int(987_654)])])
        XCTAssertTrue(refused.isError, "\(refused)")
        let after = await host.readSnapshot()
        XCTAssertTrue(after.paintStacks.isEmpty)
    }
}
