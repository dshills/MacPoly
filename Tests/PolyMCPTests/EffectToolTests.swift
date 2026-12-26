import PolyCore
import PolyEvaluation
@testable import PolyMCP
import os
import simd
import XCTest

/// The tools for particles, forces and shattering, with the real cutter and a stand-in for the solver.
final class EffectToolTests: XCTestCase {
    private struct Refused: LocalizedError { var errorDescription: String? { "The mesh is open. Repair it first." } }

    private static let fake = EffectsService(
        shatter: EffectsService.live.shatter,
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

    private func stage(_ change: (inout EffectsService) -> Void = { _ in }) -> Stage {
        var doc = DocumentSnapshot.makeEmpty()
        for (name, x) in [("Box", 0.0), ("Ball", 4.0)] {
            let mesh = MeshHandle.cube(), object = SceneObject(name: name, collectionID: doc.rootCollectionID, transform: Transform(translation: [x, 1, 0]), kind: .mesh(.init(meshID: mesh.meshID)))
            doc.meshes[mesh.meshID] = mesh
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        }
        let mesh = MeshHandle.plane(), sheet = SceneObject(name: "Sheet", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
        doc.meshes[mesh.meshID] = mesh
        doc.objects[sheet.id] = sheet
        doc.objectOrder.append(sheet.id)
        doc.collections[doc.rootCollectionID]?.objectIDs.append(sheet.id)
        let host = InMemoryMCPDocumentHost(initialSnapshot: doc)
        var registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        registry.effects = Self.fake
        change(&registry.effects)
        return Stage(host: host, registry: registry)
    }

    func testParticlesFromAStarterThenOneChange() async throws {
        let stage = stage()
        var result = await stage.call("object_particles", "apply", ["objects": .array([.string("Box"), .string("Ball")]), "starter": .string("sparks")])
        XCTAssertFalse(result.isError)
        var box = await stage.object("Box")
        XCTAssertEqual(box?.particles.flatMap(ParticleStarter.matching), .sparks)
        let shown = await stage.host.readSnapshot().shownFrames
        XCTAssertEqual(shown.upperBound, box?.particles?.endFrame, "Playback reaches the last birth.")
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
        XCTAssertGreaterThanOrEqual(doc.objects.count, 7)
        XCTAssertEqual(doc.shatterGroups.first?.strength, 500)
        for name in ["Box Piece 2", "Box"] {
            let change = await stage.call("object_shatter", "strength", ["object": .string(name), "strength": .int(name == "Box" ? 7 : 8)])
            XCTAssertFalse(change.isError)
        }
        doc = await stage.host.readSnapshot()
        XCTAssertEqual(doc.shatterGroups.first?.strength, 7)
    }

    /// Each trial takes time, and the agent waits for it.
    func testAnAgentWaitsForOneTrialOnly() async throws {
        let trials = OSAllocatedUnfairLock(initialState: 0), stage = stage { service in
            service.stand = { group, _ in
                trials.withLock { $0 += 1 }
                return ShatterFooting(strength: group.strength, enough: group.strength)
            }
        }
        _ = await stage.call("object_shatter", "run", ["object": .string("Box"), "pieces": .int(4)])
        XCTAssertEqual(trials.withLock { $0 }, 0, "breaking it already told")
        _ = await stage.call("object_shatter", "run", ["object": .string("Ball"), "pieces": .int(4), "strength": .int(500)])
        XCTAssertEqual(trials.withLock { $0 }, 1, "a chosen strength is tried once")
    }

    func testCancellingTheStandingCheckLeavesTheOriginalAlone() async throws {
        let started = OSAllocatedUnfairLock(initialState: false)
        let stage = stage { service in
            service.stand = { _, _ in
                started.withLock { $0 = true }
                for _ in 0..<5_000 {
                    try Task.checkCancellation()
                    usleep(1_000)
                }
                return nil
            }
        }
        let before = await stage.host.readSnapshot()
        let job = Task { await stage.call("object_shatter", "run", ["object": .string("Box"), "pieces": .int(4), "strength": .int(100)]) }
        for _ in 0..<1_000 {
            if started.withLock({ $0 }) { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        job.cancel()
        let result = await job.value
        XCTAssertTrue(started.withLock { $0 })
        XCTAssertTrue(result.isError, "\(result)")
        let after = await stage.host.readSnapshot()
        XCTAssertEqual(before.revision, after.revision)
        XCTAssertEqual(before.semanticHash(), after.semanticHash())
    }

    func testShatterWarnsWhenItIsTooWeakToStand() async throws {
        let stage = stage()
        var result = await stage.call("object_shatter", "run", ["object": .string("Box"), "pieces": .int(8), "strength": .int(1)])
        XCTAssertTrue(String(describing: result).contains("own weight"), "\(result)")
        XCTAssertTrue(String(describing: result).contains("neededStrength"))
        result = await stage.call("object_shatter", "strength", ["object": .string("Box"), "strength": .int(2)])
        XCTAssertTrue(String(describing: result).contains("own weight"), "\(result)")
        result = await stage.call("object_shatter", "strength", ["object": .string("Box"), "strength": .int(1_000_000)])
        XCTAssertFalse(result.isError)
        XCTAssertFalse(String(describing: result).contains("own weight"))
        result = await stage.call("object_shatter", "run", ["object": .string("Ball"), "pieces": .int(8)])
        XCTAssertFalse(result.isError || String(describing: result).contains("own weight"), "by default it stands")
    }

    func testShatterMass() async throws {
        let stage = stage()
        var result = await stage.call("object_shatter", "run", ["object": .string("Box"), "pieces": .int(4), "mass": .int(12)])
        XCTAssertFalse(result.isError)
        var doc = await stage.host.readSnapshot()
        XCTAssertEqual(try XCTUnwrap(doc.shatterGroups.first).mass(in: doc), 12, accuracy: 1e-9)
        result = await stage.call("object_shatter", "mass", ["object": .string("Box"), "mass": .int(30)])
        XCTAssertFalse(result.isError)
        doc = await stage.host.readSnapshot()
        XCTAssertEqual(try XCTUnwrap(doc.shatterGroups.first).mass(in: doc), 30, accuracy: 1e-9)
        for more in [[:], ["mass": .int(0)]] as [[String: JSONValue]] {
            let refused = await stage.call("object_shatter", "mass", ["object": .string("Box")].merging(more) { $1 })
            XCTAssertTrue(refused.isError)
        }
        let after = await stage.host.readSnapshot().revision
        XCTAssertEqual(after, doc.revision)
    }

    /// Exactly what the Put Back Together button does.
    func testRestorePutsTheOriginalBackInOneStep() async throws {
        let stage = stage(), before = await stage.host.readSnapshot(), box = try XCTUnwrap(before.objects.values.first { $0.name == "Box" })
        for name in ["Box", "Box Piece 2"] {
            var result = await stage.call("object_shatter", "run", ["object": .string("Box"), "pieces": .int(4)])
            XCTAssertFalse(result.isError)
            let broken = await stage.host.readSnapshot()
            XCTAssertEqual(broken.materials.count, before.materials.count + 1)
            result = await stage.call("object_shatter", "restore", ["object": .string(name)])
            XCTAssertFalse(result.isError)
            var now = await stage.host.readSnapshot()
            XCTAssertEqual(now.objects, before.objects)
            XCTAssertEqual(now.materials, before.materials, "the made material goes with the pieces")
            XCTAssertTrue(now.shatterGroups.isEmpty)
            let selection = await stage.host.readSelection()
            XCTAssertEqual(selection.selectedObjectIDs, [box.id])
            now = try await stage.host.undo().snapshot
            XCTAssertEqual(now.objects, broken.objects, "one undo step")
            XCTAssertEqual(now.materials, broken.materials)
            _ = try await stage.host.redo()
        }
    }

    func testRestoreKeepsAMaterialThatIsUsed() async throws {
        let stage = stage()
        _ = await stage.call("object_shatter", "run", ["object": .string("Box"), "pieces": .int(4)])
        let broken = await stage.host.readSnapshot(), inside = try XCTUnwrap(broken.shatterGroups.first?.before?.insideMaterial)
        let ball = try XCTUnwrap(broken.objects.values.first { $0.name == "Ball" })
        _ = try await stage.host.applyCommand(.assignMaterial(objectID: ball.id, slotIndex: 0, materialID: inside), label: nil)
        let result = await stage.call("object_shatter", "restore", ["object": .string("Box")])
        XCTAssertFalse(result.isError)
        let now = await stage.host.readSnapshot()
        XCTAssertNotNil(now.materials[inside])
        XCTAssertTrue(now.shatterGroups.isEmpty)
    }

    func testRestoreNeedsTheOriginal() async throws {
        let stage = stage()
        _ = await stage.call("object_shatter", "run", ["object": .string("Box"), "pieces": .int(4)])
        let select = await stage.call("object_shatter", "select", ["object": .string("Box")])
        XCTAssertFalse(select.isError)
        let doc = await stage.host.readSnapshot(), selection = await stage.host.readSelection()
        XCTAssertEqual(selection.selectedObjectIDs, doc.shatterGroups[0].pieces)
        _ = try await stage.host.applyCommand(.deleteObjects(objectIDs: [try XCTUnwrap(doc.shatterGroups[0].original)], keepChildren: true), label: nil)
        let before = await stage.host.readSnapshot().revision
        let result = await stage.call("object_shatter", "restore", ["object": .string("Box Piece 1")])
        XCTAssertTrue(result.isError)
        let after = await stage.host.readSnapshot().revision
        XCTAssertEqual(before, after)
    }

    /// The same objects as from the Add panel.
    func testAddingAStarterAndPlacingAForceBesideAnObject() async throws {
        let stage = stage()
        for starter in ParticleStarter.allCases {
            let result = await stage.call("object_particles", "add", ["starter": .string(starter.rawValue)])
            XCTAssertFalse(result.isError, starter.rawValue)
            let doc = await stage.host.readSnapshot(), object = await stage.object(starter.rawValue.capitalized)
            let made = EffectPlacement.emitter(starter, name: "", in: doc, frames: 0...1, fps: 24).object
            XCTAssertEqual(object?.particles.flatMap(ParticleStarter.matching), starter)
            XCTAssertEqual(object?.particles?.showsEmitter, made.particles?.showsEmitter)
            XCTAssertEqual(object?.transform, made.transform)
        }
        var result = await stage.call("object_particles", "add", ["starter": .string("sparks"), "position": .from(SIMD3<Double>(1, 2, 3)), "rate": .int(7)])
        XCTAssertFalse(result.isError)
        let second = await stage.object("Sparks.001")
        XCTAssertEqual(second?.transform.translation, [1, 2, 3])
        XCTAssertEqual(second?.particles?.rate, 7)
        result = await stage.call("force_field", "add", ["kind": .string("wind"), "near": .string("Ball")])
        XCTAssertFalse(result.isError)
        let doc = await stage.host.readSnapshot(), wind = await stage.object("Wind"), ball = await stage.object("Ball")
        XCTAssertEqual(wind?.transform, EffectPlacement.force(.wind, name: "", near: ball?.id, in: doc).transform)
    }

    func testAPlainEmptyBecomesAForceAndBack() async throws {
        let stage = stage(), doc = await stage.host.readSnapshot()
        _ = try await stage.host.applyCommand(.addObject(object: SceneObject(name: "Marker", collectionID: doc.rootCollectionID, kind: .empty)), label: nil)
        var result = await stage.call("force_field", "update", ["force": .string("Marker"), "strength": .int(3)])
        XCTAssertTrue(result.isError, "without a kind")
        result = await stage.call("force_field", "update", ["force": .string("Marker"), "kind": .string("vortex"), "strength": .int(3)])
        XCTAssertFalse(result.isError)
        var marker = await stage.object("Marker")
        XCTAssertEqual(marker?.forceField?.kind, .vortex)
        XCTAssertEqual(marker?.forceField?.strength, 3)
        result = await stage.call("force_field", "remove", ["force": .string("Marker"), "keepObject": .bool(true)])
        XCTAssertFalse(result.isError)
        marker = await stage.object("Marker")
        XCTAssertNotNil(marker)
        XCTAssertNil(marker?.forceField)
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
            ("object_shatter", "run", ["object": .string("Box"), "pieces": .int(1)]), ("object_shatter", "run", ["object": .string("Sheet")]),
            ("object_shatter", "run", ["object": .string("Box"), "focusStrength": .int(2)]), ("object_shatter", "strength", ["object": .string("Box"), "strength": .int(5)]),
            ("object_shatter", "restore", ["object": .string("Box")]), ("object_shatter", "select", ["object": .string("Box")]), ("object_shatter", "restore", [:]),
            ("object_particles", "add", [:]), ("object_particles", "add", ["starter": .string("sparks"), "objects": box]), ("object_particles", "add", ["starter": .string("sparks"), "rate": .int(-1)]),
            ("object_particles", "apply", ["objects": box, "name": .string("X")]), ("force_field", "add", ["kind": .string("wind"), "near": .string("Box"), "position": .from(SIMD3<Double>.zero)]),
            ("force_field", "add", ["kind": .string("wind"), "keepObject": .bool(true)]), ("force_field", "update", ["force": .string("Box"), "kind": .string("wind")])
        ]
        for (tool, action, more) in bad {
            let result = await stage.call(tool, action, more)
            XCTAssertTrue(result.isError, "\(tool) \(action) \(more)")
        }
        let after = await stage.host.readSnapshot().revision
        XCTAssertEqual(before, after)
        XCTAssertEqual(Set(MCPToolRegistry.allSchemas.map(\.name)).count, MCPToolRegistry.allSchemas.count)
    }

    /// Scripts have commands for the same settings, so a new one must arrive in both.
    func testScriptsKnowTheSameSettings() throws {
        func names(_ key: String) -> Set<String> { Set((BuildSteps.description[key]?.arrayValue ?? []).compactMap { $0["name"]?.stringValue }) }
        func fields(_ tool: String) throws -> Set<String> {
            Set(try XCTUnwrap(MCPToolRegistry.effectSchemas.first { $0.name == tool }?.inputSchema["properties"]?.objectValue).keys)
        }
        XCTAssertEqual(names("particleSettings"), try fields("object_particles").subtracting(["action", "objects", "name", "position", "starter", "frame"]))
        XCTAssertEqual(names("forceSettings"), try fields("force_field").subtracting(["action", "force", "name", "position", "direction", "near", "kind", "keepObject"]))
        XCTAssertEqual(names("shatterSettings"), try fields("object_shatter").subtracting(["action", "object"]))
    }
}
