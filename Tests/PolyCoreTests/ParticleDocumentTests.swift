@testable import PolyCore
import XCTest
import os
import simd

final class ParticleDocumentTests: XCTestCase {
    private func apply(_ command: DocumentCommand, _ doc: DocumentSnapshot) throws -> TransactionOutcome {
        try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get()
    }

    private func boxes(_ names: [String]) throws -> (DocumentSnapshot, [ObjectID]) {
        var doc = DocumentSnapshot.makeEmpty(), ids = [ObjectID]()
        for name in names {
            let mesh = MeshHandle.cube(), object = SceneObject(name: name, collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
            doc = try apply(.addObject(object: object, mesh: mesh), doc).snapshot
            ids.append(object.id)
        }
        return (doc, ids)
    }

    private func refuses(_ command: DocumentCommand, _ doc: DocumentSnapshot, _ text: String, line: UInt = #line) {
        XCTAssertThrowsError(try apply(command, doc), line: line) {
            XCTAssertTrue($0.localizedDescription.contains(text), $0.localizedDescription, line: line)
        }
    }

    func testSettingsChangeTheDigestAndRefuseNonsense() throws {
        let (doc, ids) = try boxes(["Tap", "Drop"])
        let changed = try apply(.setParticles(settings: [ids[0]: .init(look: .objects([ids[1]]))]), doc)
        XCTAssertNotEqual(changed.snapshot.semanticHash(), doc.semanticHash())
        XCTAssertEqual(try apply(.setParticles(settings: [ids[0]: nil]), changed.snapshot).snapshot.semanticHash(), doc.semanticHash())
        XCTAssertEqual(changed.label, "Edit Particles")
        func bad(_ change: (inout ParticleEmitter) -> Void) -> DocumentCommand {
            var emitter = ParticleEmitter()
            change(&emitter)
            return .setParticles(settings: [ids[0]: emitter])
        }
        for command in [bad { $0.rate = .nan }, bad { $0.life.value = 0 }, bad { $0.size.variation = 2 }, bad { $0.burst = .max }, bad { $0.endFrame = .max },
                        bad { $0.startFrame = .min }, bad { $0.look = .objects([]) }, bad { $0.look = .objects([ObjectID()]) },
                        bad { $0.look = .collection(CollectionID()) }, bad { $0.sizeOverLife = [[1, 1], [0, 1]] }, bad { $0.substeps = 0 },
                        bad { $0.colorOverLife = [.init(position: 0, color: [2, 0, 0, 1])] }, bad { $0.speed.value = .infinity }] {
            refuses(command, doc, "‘Tap’")
        }
        refuses(.setForceField(settings: [ids[0]: .init()]), doc, "empty object")
    }

    func testDeletingWhatParticlesLookLikeFallsBackToTheBall() throws {
        var (doc, ids) = try boxes(["Tap", "Drop", "Leaf"])
        doc = try apply(.setParticles(settings: [ids[0]: .init(look: .objects([ids[1], ids[2]]))]), doc).snapshot
        doc = try apply(.deleteObjects(objectIDs: [ids[1]], keepChildren: false), doc).snapshot
        XCTAssertEqual(doc.objects[ids[0]]?.particles?.look, .objects([ids[2]]))
        doc = try apply(.deleteObjects(objectIDs: [ids[2]], keepChildren: false), doc).snapshot
        XCTAssertEqual(doc.objects[ids[0]]?.particles?.look, .ball)
    }

    private func shattered() throws -> (DocumentSnapshot, ObjectID, [ObjectID], ShatterResult) {
        let (doc, ids) = try boxes(["Vase"])
        let meshes = (0..<3).map { _ in MeshHandle.cube() }
        let pieces = meshes.map { SceneObject(name: "Piece", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: $0.meshID)), physics: .init(startsAsleep: true)) }
        let group = ShatterGroup(original: ids[0], bonds: [.init(a: pieces[0].id, b: pieces[1].id, area: 1), .init(a: pieces[1].id, b: pieces[2].id, area: 2)])
        let result = ShatterResult(original: ids[0], pieces: pieces, meshes: meshes, group: group, insideMaterial: MaterialResource(name: "Inside"))
        return (try apply(.shatter(result), doc).snapshot, ids[0], pieces.map(\.id), result)
    }

    func testShatterHidesTheOriginalInOneStep() throws {
        let (doc, original, pieces, result) = try shattered()
        XCTAssertEqual(doc.objects.count, 4)
        XCTAssertFalse(doc.objects[original]!.viewportVisible)
        XCTAssertFalse(doc.objects[original]!.renderVisible)
        XCTAssertEqual(doc.shatterGroup(of: pieces[1])?.bonds.count, 2)
        // The same pieces cannot arrive twice, and a refused command leaves nothing behind.
        XCTAssertThrowsError(try apply(.shatter(result), doc))
        let id = doc.shatterGroups[0].id
        XCTAssertEqual(try apply(.setShatterStrength(group: id, strength: 5), doc).snapshot.shatterGroups[0].strength, 5)
        refuses(.setShatterStrength(group: id, strength: .nan), doc, "Strength")
        let locked = try apply(.setLocked(objectIDs: [pieces[0]], locked: true), doc).snapshot
        for command in [DocumentCommand.setShatterStrength(group: id, strength: 5), .setShatterMass(group: id, mass: 5)] { XCTAssertThrowsError(try apply(command, locked)) }
        refuses(.setShatterStrength(group: UUID(), strength: 1), doc, "no longer")
        for mass in [0, -1, .nan, .infinity, 1e10] { refuses(.setShatterMass(group: id, mass: mass), doc, "Mass") }
        refuses(.setShatterMass(group: UUID(), mass: 1), doc, "no longer")
    }

    func testAShatteredGroupRemembersThePhysicsOfTheOriginal() throws {
        let (first, _, _, result) = try shattered()
        XCTAssertEqual(first.shatterGroups[0].before, ShatterGroup.Before(physics: nil, insideMaterial: try XCTUnwrap(result.insideMaterial).id))
        let (doc, ids) = try boxes(["Vase"]), meshes = [MeshHandle.cube(), .cube()]
        for physics in [ObjectPhysics(mass: 7, velocity: [1, 2, 3]), ObjectPhysics(kind: .obstacle, isEnabled: false, shape: .mesh)] {
            var doc = doc
            doc.objects[ids[0]]?.physics = physics
            let pieces = meshes.map { SceneObject(name: "Piece", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: $0.meshID)), physics: .init()) }
            let group = ShatterGroup(original: ids[0], bonds: [.init(a: pieces[0].id, b: pieces[1].id, area: 1)])
            doc = try apply(.shatter(.init(original: ids[0], pieces: pieces, meshes: meshes, group: group)), doc).snapshot
            XCTAssertEqual(doc.objects[ids[0]]?.physics?.isEnabled, false)
            XCTAssertEqual(doc.shatterGroups[0].before?.physics, physics)
            XCTAssertNil(doc.shatterGroups[0].before?.insideMaterial, "no new material came with it")
            var broken = doc
            broken.shatterGroups[0].before?.physics?.mass = .nan
            XCTAssertThrowsError(try broken.validateEffects()) { XCTAssertTrue($0.localizedDescription.contains("Mass"), $0.localizedDescription) }
        }
        // Files from before this was noted still open.
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(try shattered().0.shatterGroups[0])) as? [String: Any])
        XCTAssertNotNil(fields.removeValue(forKey: "before"))
        XCTAssertNil(try JSONDecoder().decode(ShatterGroup.self, from: JSONSerialization.data(withJSONObject: fields)).before)
    }

    func testBondsFollowCopiesAndDeletions() throws {
        let (doc, original, pieces, _) = try shattered()
        let copied = try apply(.duplicateObjects(objectIDs: pieces, linked: false, offset: .zero), doc)
        XCTAssertEqual(copied.snapshot.shatterGroups.count, 2)
        XCTAssertEqual(copied.snapshot.shatterGroups[1].bonds.map(\.area), [1, 2])
        XCTAssertTrue(copied.snapshot.shatterGroups[1].bonds.allSatisfy { copied.createdObjectIDs.contains($0.a) && copied.createdObjectIDs.contains($0.b) })
        let fewer = try apply(.deleteObjects(objectIDs: [pieces[0]], keepChildren: false), doc).snapshot
        XCTAssertEqual(fewer.shatterGroups[0].bonds.map(\.area), [2])
        XCTAssertTrue(try apply(.deleteObjects(objectIDs: [pieces[1]], keepChildren: false), doc).snapshot.shatterGroups.isEmpty)
        // Without the original the pieces still hold, but nothing can be put back.
        let orphans = try apply(.deleteObjects(objectIDs: [original], keepChildren: false), doc).snapshot.shatterGroups
        XCTAssertEqual(orphans.map(\.bonds), doc.shatterGroups.map(\.bonds))
        XCTAssertNil(orphans[0].original)
        XCTAssertNil(orphans[0].before)
    }

    /// Commands hold several objects on the stack at once, so rare settings stay behind a pointer.
    func testRareSettingsDoNotMakeEveryObjectLarger() throws {
        XCTAssertLessThanOrEqual(MemoryLayout<SceneObject>.stride, 512)
        let (start, ids) = try boxes(["A", "B"])
        let failure = OSAllocatedUnfairLock<String?>(initialState: "It never ran.")
        let thread = Thread {
            do {
                var doc = start
                for rate in 1...20 {
                    doc = try DocumentReducer.apply(command: .setParticles(settings: Dictionary(uniqueKeysWithValues: ids.map { ($0, ParticleEmitter(rate: Double(rate))) })),
                                                    to: doc, selection: SelectionState()).get().snapshot
                }
                let last = doc
                failure.withLock { $0 = last.objects[ids[1]]?.particles?.rate == 20 ? nil : "The last change is missing." }
            } catch { failure.withLock { $0 = error.localizedDescription } }
        }
        // What a background thread gets.
        thread.stackSize = 512 << 10
        thread.start()
        while !thread.isFinished { usleep(1000) }
        XCTAssertNil(failure.withLock { $0 })
    }

    func testBoxedSettingsAreSavedLikeAnyOptionalAndCopied() throws {
        struct Plain: Encodable { var particles: ParticleEmitter?; var forceField: ForceField? }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let emitter = ParticleEmitter(rate: 1.0 / 3, burst: 4, colorOverLife: [.init(position: 0, color: .one)]), force = ForceField(kind: .turbulence, strength: 1.0 / 7)
        let bare = SceneObject(name: "A", collectionID: CollectionID(), kind: .empty)
        func members(_ object: SceneObject) throws -> [String: Any] { try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(object)) as? [String: Any]) }
        XCTAssertNil(try members(bare)["particles"])
        XCTAssertNil(try members(bare)["forceField"])
        var full = bare
        (full.particles, full.forceField) = (emitter, force)
        let text = String(decoding: try encoder.encode(full), as: UTF8.self), plain = String(decoding: try encoder.encode(Plain(particles: emitter, forceField: force)), as: UTF8.self)
        // Sorted keys put "forceField" and "particles" apart, so each is looked for by itself.
        for part in [String(decoding: try encoder.encode(Plain(particles: emitter)), as: UTF8.self), String(decoding: try encoder.encode(Plain(forceField: force)), as: UTF8.self)] {
            XCTAssertTrue(text.contains(part.dropFirst().dropLast()), part)
            XCTAssertTrue(plain.contains(part.dropFirst().dropLast()), part)
        }
        XCTAssertEqual(try JSONDecoder().decode(SceneObject.self, from: encoder.encode(full)), full)
        var copy = full
        copy.particles?.rate = 9
        XCTAssertEqual(full.particles, emitter)
        XCTAssertNotEqual(copy, full)
        copy.particles?.rate = emitter.rate
        XCTAssertEqual(copy, full)
        XCTAssertEqual(copy.hashValue, full.hashValue)
        copy.particles = nil
        copy.forceField = nil
        XCTAssertEqual(copy, bare)
    }
}
