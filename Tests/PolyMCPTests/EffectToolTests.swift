import PolyCore
import PolyEvaluation
@testable import PolyMCP
import simd
import XCTest

/// The tools for particles, forces and shattering, with stand-ins for both engines.
final class EffectToolTests: XCTestCase {
    private struct Refused: LocalizedError { var errorDescription: String? { "The mesh is open. Repair it first." } }

    private static let fake = EffectsService(
        shatter: { doc, id, settings in
            guard settings.pieces != 13 else { throw Refused() }
            let meshes = (0..<settings.pieces).map { _ in MeshHandle.cube(size: [0.1, 0.1, 0.1]) }
            let pieces = meshes.enumerated().map { SceneObject(name: "Piece \($0)", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: $1.meshID)), physics: ObjectPhysics()) }
            let bonds = zip(pieces, pieces.dropFirst()).map { ShatterGroup.Bond(a: $0.id, b: $1.id, area: 1) }
            return ShatterResult(original: id, pieces: pieces, meshes: meshes, group: settings.holds ? ShatterGroup(original: id, bonds: bonds, strength: settings.strength) : nil)
        },
        particles: { doc, _, id, _ in
            guard doc.objects[id]?.particles?.origin != .volume else { throw Refused() }
            return ParticleFrame(groups: [])
        })

    private struct Stage {
        let host: InMemoryMCPDocumentHost, registry: MCPToolRegistry
        func call(_ tool: String, _ action: String, _ more: [String: JSONValue] = [:]) async -> MCPToolCallResult {
            await registry.callTool(name: tool, arguments: more.merging(["action": .string(action)]) { a, _ in a })
        }
        func object(_ name: String) async -> SceneObject? { await host.readSnapshot().objects.values.first { $0.name == name } }
    }

    private func stage() -> Stage {
        var doc = DocumentSnapshot.makeEmpty()
        for (name, x) in [("Box", 0.0), ("Ball", 4.0)] {
            let mesh = MeshHandle.cube(), object = SceneObject(name: name, collectionID: doc.rootCollectionID, transform: Transform(translation: [x, 1, 0]), kind: .mesh(.init(meshID: mesh.meshID)))
            doc.meshes[mesh.meshID] = mesh
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        }
        let host = InMemoryMCPDocumentHost(initialSnapshot: doc)
        var registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        registry.effects = Self.fake
        return Stage(host: host, registry: registry)
    }

    func testParticlesFromAStarterThenOneChange() async throws {
        let stage = stage()
        var result = await stage.call("object_particles", "apply", ["objects": .array([.string("Box"), .string("Ball")]), "starter": .string("sparks")])
        XCTAssertFalse(result.isError)
        var box = await stage.object("Box")
        XCTAssertEqual(box?.particles.flatMap(ParticleStarter.matching), .sparks)
        result = await stage.call("object_particles", "apply", ["objects": .array([.string("Box")]), "rate": .double(12), "spreadDegrees": .int(180), "speedVariation": .double(0.1),
            "lookObjects": .array([.string("Ball")]), "sizeOverLife": .array([.array([.int(0), .int(1)]), .array([.int(1), .int(0)])]),
            "colorOverLife": .array([.array([.int(0), .int(1), .int(0), .int(0)])])])
        XCTAssertFalse(result.isError)
        box = await stage.object("Box")
        let ball = await stage.object("Ball"), p = try XCTUnwrap(box?.particles)
        XCTAssertEqual([p.rate, p.spread, p.speed.variation], [12, .pi, 0.1])
        XCTAssertEqual(p.look, .objects([try XCTUnwrap(ball?.id)]))
        XCTAssertEqual(p.sizeOverLife, [[0, 1], [1, 0]])
        XCTAssertEqual(p.colorOverLife.first?.color, [1, 0, 0, 1])
        XCTAssertEqual(p.gravity, ParticleStarter.sparks.settings(scale: 1, frames: 0...1, fps: 24).gravity, "what was not passed stays")
        result = await stage.call("object_particles", "solve", ["objects": .array([.string("Box")]), "frame": .int(20)])
        XCTAssertFalse(result.isError)
        result = await stage.call("object_particles", "remove", ["objects": .array([.string("Box")])])
        box = await stage.object("Box")
        XCTAssertNil(box?.particles)
    }

    func testForcesAreAimedInTheWorld() async throws {
        let stage = stage()
        for (kind, way) in [("wind", SIMD3(0.0, 0, 1)), ("wind", [1, 0, 0]), ("vortex", [0, -1, 0]), ("vortex", [0, 0, 1])] {
            let result = await stage.call("force_field", "add", ["kind": .string(kind), "name": .string("Test"), "direction": .from(way), "position": .from(SIMD3<Double>(1, 2, 3))])
            XCTAssertFalse(result.isError)
            let object = await stage.object("Test"), force = try XCTUnwrap(object)
            let axis = force.transform.matrix * (kind == "wind" ? SIMD4(0, 0, -1, 0) : SIMD4(0, 1, 0, 0))
            XCTAssertLessThan(simd_distance(SIMD3(axis.x, axis.y, axis.z), way), 1e-9, "\(kind) \(way)")
            XCTAssertEqual(force.transform.translation, [1, 2, 3])
            let gone = await stage.call("force_field", "remove", ["force": .string("Test")])
            XCTAssertFalse(gone.isError)
        }
        _ = await stage.call("force_field", "add", ["kind": .string("attraction")])
        let update = await stage.call("force_field", "update", ["force": .string("Attraction"), "strength": .int(-8), "radius": .null, "affects": .array([.string("cloth")])])
        XCTAssertFalse(update.isError)
        let field = await stage.object("Attraction")?.forceField
        XCTAssertEqual(field?.strength, -8)
        XCTAssertNil(field?.radius)
        XCTAssertEqual(field?.affects, [.cloth])
    }

    func testShatterAndStrength() async throws {
        let stage = stage()
        let result = await stage.call("object_shatter", "run", ["object": .string("Box"), "pieces": .int(4), "strength": .int(500)])
        XCTAssertFalse(result.isError)
        var doc = await stage.host.readSnapshot()
        XCTAssertEqual(doc.objects.count, 6)
        XCTAssertEqual(doc.shatterGroups.first?.strength, 500)
        for name in ["Piece 2", "Box"] {
            let change = await stage.call("object_shatter", "strength", ["object": .string(name), "strength": .int(name == "Box" ? 7 : 8)])
            XCTAssertFalse(change.isError)
        }
        doc = await stage.host.readSnapshot()
        XCTAssertEqual(doc.shatterGroups.first?.strength, 7)
    }

    func testRefusalsChangeNothing() async throws {
        let stage = stage(), box = JSONValue.array([.string("Box")]), before = await stage.host.readSnapshot().revision
        let bad: [(String, String, [String: JSONValue])] = [
            ("object_particles", "apply", [:]), ("object_particles", "explode", [:]), ("object_particles", "apply", ["objects": box, "speeed": .int(1)]),
            ("object_particles", "apply", ["objects": box, "rate": .int(-1)]), ("object_particles", "apply", ["objects": box, "rate": .string("many")]),
            ("object_particles", "apply", ["objects": box, "lookObjects": .array([])]), ("object_particles", "apply", ["objects": box, "lookCollection": .string("None")]),
            ("object_particles", "apply", ["objects": box, "sizeOverLife": .array([.array([.int(1)])])]), ("object_particles", "remove", ["objects": box]),
            ("object_particles", "solve", ["objects": box]), ("force_field", "add", [:]), ("force_field", "add", ["kind": .string("magnet")]),
            ("force_field", "add", ["kind": .string("wind"), "direction": .from(SIMD3<Double>.zero)]), ("force_field", "add", ["kind": .string("wind"), "seed": .int(3)]),
            ("force_field", "update", ["force": .string("Box"), "strength": .int(1)]), ("force_field", "add", ["kind": .string("wind"), "affects": .array([.string("light")])]),
            ("object_shatter", "run", ["object": .string("Box"), "pieces": .int(1)]), ("object_shatter", "run", ["object": .string("Box"), "pieces": .int(13)]),
            ("object_shatter", "run", ["object": .string("Box"), "focusStrength": .int(2)]), ("object_shatter", "strength", ["object": .string("Box"), "strength": .int(5)])
        ]
        for (tool, action, more) in bad {
            let result = await stage.call(tool, action, more)
            XCTAssertTrue(result.isError, "\(tool) \(action) \(more)")
        }
        let after = await stage.host.readSnapshot().revision
        XCTAssertEqual(before, after)
        XCTAssertEqual(Set(MCPToolRegistry.allSchemas.map(\.name)).count, MCPToolRegistry.allSchemas.count)
    }
}
