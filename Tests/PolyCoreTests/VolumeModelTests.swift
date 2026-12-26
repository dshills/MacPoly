@testable import PolyCore
import XCTest
import simd

final class VolumeModelTests: XCTestCase {
    private func run(_ doc: DocumentSnapshot, _ command: DocumentCommand) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
    }

    /// New smoke and fire move more than before. What was saved keeps the values it was saved with, and so its bake stays valid.
    func testOnlyNewVolumesGetTheLivelierDefaults() throws {
        let smoke = GasSettings(for: .smoke), fire = GasSettings(for: .fire)
        XCTAssertEqual([smoke.swirl, smoke.turbulence], [0.8, 1])
        XCTAssertEqual([fire.swirl, fire.turbulence], [1.5, 2])
        XCTAssertEqual(SceneVolume.Kind.allCases.map { SceneVolume(kind: $0).size.x }, SceneVolume.Kind.allCases.map { $0 == .fog ? 2 : 2.5 })
        // As the first version wrote them.
        let old = """
        {"buoyancy":7,"burn":3,"cells":64,"cooling":1.2,"emitters":[],"endFrame":119,"fade":0.6,"obstacles":[],\
        "openSides":["left","right","top","back","front"],"seed":1,"startFrame":0,"swirl":0.5,"turbulence":0.3,"weight":0.2}
        """
        let gas = try JSONDecoder().decode(GasSettings.self, from: Data(old.utf8))
        XCTAssertEqual([gas.swirl, gas.turbulence, gas.buoyancy], [0.5, 0.3, 7])
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(try JSONSerialization.jsonObject(with: encoder.encode(gas)) as? NSDictionary, try JSONSerialization.jsonObject(with: Data(old.utf8)) as? NSDictionary)

        // Changing how it looks leaves its movement alone.
        var (doc, plume, _) = try scene(kind: .fire)
        var volume = try XCTUnwrap(doc.objects[plume]?.volume)
        volume.simulation = gas
        volume.look.glow = 12
        doc = try run(doc, .setVolume(objectID: plume, volume))
        XCTAssertEqual(doc.objects[plume]?.volume?.simulation, gas)

        // A project keeps the box it was saved with, also the one that used to be the default.
        let saved = SceneVolume(kind: .fire, size: [2, 3, 2])
        XCTAssertEqual(try JSONDecoder().decode(SceneVolume.self, from: JSONEncoder().encode(saved)).size, [2, 3, 2])
    }

    /// An empty object for the smoke and a cube that emits.
    private func scene(kind: SceneVolume.Kind = .smoke) throws -> (doc: DocumentSnapshot, smoke: ObjectID, cube: ObjectID) {
        var doc = DocumentSnapshot.makeEmpty()
        let smoke = ObjectID(), cube = ObjectID(), mesh = MeshHandle.cube()
        doc = try run(doc, .addObject(object: SceneObject(id: cube, name: "Coal", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID))), mesh: mesh))
        doc = try run(doc, .addObject(object: SceneObject(id: smoke, name: "Plume", collectionID: doc.rootCollectionID, kind: .empty)))
        var volume = SceneVolume(kind: kind)
        volume.simulation?.emitters = [GasEmitter(objectID: cube, for: kind)]
        return (try run(doc, .setVolume(objectID: smoke, volume)), smoke, cube)
    }

    private func bake(_ dimensions: SIMD3<Int32> = [9, 10, 11], frames: Int = 3) throws -> VolumeBake {
        try .synthetic(dimensions: dimensions, frameCount: frames, startFrame: 5) { frame, place in
            place.x < 0.5 ? (Double(frame) + place.y, place.z, 1) : (0, 0, 0)
        }
    }

    func testSettingsChangeTheHashAndBadOnesLeaveTheDocumentAlone() throws {
        let (doc, smoke, cube) = try scene()
        XCTAssertTrue(doc.usesVolumes)
        var volume = doc.objects[smoke]!.volume!
        volume.look.density = 9
        XCTAssertNotEqual(try run(doc, .setVolume(objectID: smoke, volume)).semanticHash(), doc.semanticHash())
        XCTAssertEqual(try JSONDecoder().decode(SceneVolume.self, from: JSONEncoder().encode(volume)), volume)

        let edits: [(inout SceneVolume) -> Void] = [
            { $0.size.x = 0.05 }, { $0.size.y = 101 }, { $0.size.z = .nan }, { $0.look.density = .infinity }, { $0.look.color.x = 2 },
            { $0.look.anisotropy = 1 }, { $0.simulation!.cells = 257 }, { $0.simulation!.cells = 7 },
            { $0.size = [1, 1, 1]; $0.simulation!.cells = 129 }, { $0.simulation!.endFrame = 2_000 }, { $0.simulation!.endFrame = -1 },
            { $0.simulation!.emitters = (0..<17).map { _ in GasEmitter(objectID: cube) } }, { $0.simulation!.emitters += $0.simulation!.emitters },
            { $0.simulation!.emitters = [GasEmitter(objectID: smoke)] }, { $0.simulation!.obstacles = [GasObstacle(objectID: cube)] },
            { $0.simulation!.emitters = [GasEmitter(objectID: ObjectID())] }, { $0.simulation!.emitters[0].smoke = -1 },
            { $0.kind = .fog }, { $0.fog = FogShape() }, { $0.simulation = nil },
        ]
        for (index, edit) in edits.enumerated() {
            var bad = doc.objects[smoke]!.volume!
            edit(&bad)
            XCTAssertThrowsError(try run(doc, .setVolume(objectID: smoke, bad)), "edit \(index)")
        }
        XCTAssertThrowsError(try run(doc, .setVolume(objectID: cube, SceneVolume(kind: .fog)))) {
            XCTAssertTrue($0.localizedDescription.contains("Coal"), $0.localizedDescription)
        }
    }

    func testBakesStayWithTheirSmoke() throws {
        var (doc, smoke, cube) = try scene()
        let baked = try bake()
        doc = try run(doc, .setVolumeBake(objectID: smoke, baked))
        XCTAssertEqual(doc.volumeBytes, baked.byteCount)
        XCTAssertThrowsError(try run(doc, .setVolumeBake(objectID: cube, baked)))

        // Looks and settings keep the bake. Fog, removing the volume and deleting the object drop it.
        var volume = doc.objects[smoke]!.volume!
        volume.look.glow = 3
        volume.simulation!.buoyancy = 1
        XCTAssertEqual(try run(doc, .setVolume(objectID: smoke, volume)).volumeBakes[smoke], baked)
        XCTAssertTrue(try run(doc, .setVolume(objectID: smoke, SceneVolume(kind: .fog))).volumeBakes.isEmpty)
        XCTAssertFalse(try run(doc, .setVolume(objectID: smoke, nil)).usesVolumes)
        XCTAssertFalse(try run(doc, .deleteObjects(objectIDs: [smoke], keepChildren: false)).usesVolumes)
        XCTAssertTrue(try run(doc, .setVolumeBake(objectID: smoke, nil)).volumeBakes.isEmpty)

        // A deleted emitter keeps its name, and the rest of the settings can still be edited.
        let without = try run(doc, .deleteObjects(objectIDs: [cube], keepChildren: false))
        XCTAssertEqual(without.objects[smoke]?.volume?.simulation?.emitters.first?.name, "Coal")
        var next = without.objects[smoke]!.volume!
        next.size.x = 4
        XCTAssertEqual(try run(without, .setVolume(objectID: smoke, next)).objects[smoke]?.volume?.simulation?.emitters.first?.name, "Coal")
    }

    func testFramesPackAndUnpackExactly() throws {
        let baked = try bake()
        XCTAssertEqual([baked.startFrame, baked.frameCount, baked.cellCount], [5, 3, 990])
        XCTAssertEqual(try VolumeBake(validating: baked.encoded), baked)
        var cells = [UInt32](repeating: 7, count: baked.cellCount)
        try cells.withUnsafeMutableBytes { try baked.decode(frame: 2, into: $0) }
        for z in 0..<11 {
            for y in 0..<10 {
                for x in 0..<9 {
                    let cell = cells[(z * 10 + y) * 9 + x], place = (SIMD3(Double(x), Double(y), Double(z)) + 0.5) / [9, 10, 11]
                    guard place.x < 0.5 else { XCTAssertEqual(cell, 0); continue }
                    XCTAssertEqual(Float16(bitPattern: UInt16(cell & 0xFFFF)), Float16(2 + place.y))
                    XCTAssertEqual(cell >> 16 & 255, UInt32(place.z * 255 + 0.5))
                    XCTAssertEqual(cell >> 24, 255)
                }
            }
        }
        XCTAssertThrowsError(try cells.withUnsafeMutableBytes { try baked.decode(frame: 3, into: $0) })
        XCTAssertThrowsError(try cells.withUnsafeMutableBytes { try baked.decode(frame: 0, into: .init(rebasing: $0[..<100])) })
        // Empty bricks take no room.
        let empty = try VolumeBake.synthetic(dimensions: [64, 64, 64]) { _, _ in (0, 0, 0) }
        XCTAssertLessThan(empty.byteCount, 200)
    }

    func testFractionalFramesBlendAndEndFramesHold() throws {
        let baked = try bake()
        XCTAssertTrue(baked.place(at: 5) == (0, 1, 0))
        XCTAssertTrue(baked.place(at: 6.25) == (1, 2, 0.25))
        XCTAssertTrue(baked.place(at: 7) == (2, 2, 0))
        XCTAssertTrue(baked.place(at: -40) == (0, 1, 0))
        XCTAssertTrue(baked.place(at: 400) == (2, 2, 0))
        XCTAssertTrue(baked.place(at: .nan) == (0, 1, 0))
    }

    func testDamagedDataIsRefused() throws {
        let good = try bake().encoded
        func refuses(_ message: String, _ change: (inout Data) -> Void) {
            var bad = good
            change(&bad)
            XCTAssertThrowsError(try VolumeBake(validating: bad), message)
        }
        refuses("empty") { $0 = Data() }
        refuses("cut short") { $0.removeLast() }
        refuses("extra") { $0.append(0) }
        refuses("magic") { $0[0] = 0 }
        refuses("version") { $0[4] = 9 }
        for at in Array(8..<24) + Array(40..<48) { refuses("header byte \(at)") { $0[at] ^= 0xFF } }
        refuses("start") { $0[30] = 1 }
        refuses("rate") { $0[39] = 0xFF }
        // Another start, rate or list of inputs can be valid in itself. The digest that the scene keeps tells them apart.
        for at in [24, 32, 50] {
            var other = good
            other[at] ^= 1
            XCTAssertNotEqual(try VolumeBake(validating: other).digest, try VolumeBake(validating: good).digest)
        }
        for at in 80..<128 { refuses("table byte \(at)") { $0[at] ^= 0x80 } }
        // One byte marks the 8 bricks. The first cell follows it, low byte first.
        refuses("NaN") { $0[130] = 0x7E }
        refuses("infinite") { $0[129] = 0; $0[130] = 0x7C }
        refuses("negative") { $0[130] |= 0x80 }
        refuses("mask") { $0[128] ^= 0x02 }
        XCTAssertNoThrow(try VolumeBake(validating: good + Data()))
    }

    /// Undo counts the larger of the old and the new bake, so one that is allowed can always be stored, replaced, cleared and undone.
    func testTheLargestBakeFitsIntoTheUndoHistory() throws {
        func bake(_ density: Double) throws -> VolumeBake { try .synthetic(dimensions: [64, 64, 64], frameCount: 2) { _, _ in (density, 0, 0) } }
        let first = try bake(1), second = try bake(2)
        XCTAssertEqual(first.byteCount, second.byteCount)
        // The smallest budget that allows it.
        var budget = first.byteCount
        while VolumeBake.maximumBytes(undoBudget: budget) < first.byteCount { budget += 1024 }
        XCTAssertLessThan(budget, first.byteCount * 2)
        var doc = DocumentSnapshot.makeEmpty()
        let plume = SceneObject(name: "Plume", collectionID: doc.rootCollectionID, kind: .empty, volume: SceneVolume(kind: .smoke))
        doc = try DocumentReducer.apply(command: .addObject(object: plume, mesh: nil), to: doc, selection: .init()).get().snapshot
        let history = TransactionHistory(initialSnapshot: doc, budgetBytes: budget)
        for (label, next) in [("store", first), ("replace", second), ("clear", nil)] as [(String, VolumeBake?)] {
            let before = history.committedSnapshot.volumeBakes[plume.id]
            XCTAssertTrue(history.commit(command: .setVolumeBake(objectID: plume.id, next)).isCommitted, label)
            XCTAssertEqual(history.committedSnapshot.volumeBakes[plume.id], next, label)
            _ = history.undo()
            XCTAssertEqual(history.committedSnapshot.volumeBakes[plume.id], before, "undo \(label)")
            _ = history.redo()
            XCTAssertEqual(history.committedSnapshot.volumeBakes[plume.id], next, "redo \(label)")
        }
        XCTAssertEqual(VolumeBake.maximumBytesPerBake, 480 << 20)
        XCTAssertLessThan(VolumeBake.maximumBytesPerBake, TransactionHistory.defaultBudgetBytes)
    }

    func testPlaybackWithoutAClipReachesEveryBakedFrame() throws {
        var doc = DocumentSnapshot.makeEmpty()
        XCTAssertEqual(doc.framesWithoutClip, 0..<48)
        XCTAssertEqual(doc.frameWithoutClip(50, from: 0), 2)
        doc.volumeBakes[ObjectID()] = try .synthetic(dimensions: [8, 8, 8], frameCount: 5, startFrame: -10) { _, _ in (1, 0, 0) }
        XCTAssertEqual(doc.framesWithoutClip, -10..<48)
        XCTAssertEqual((0..<58).map { doc.frameWithoutClip($0, from: -10) }, Array(-10..<48))
        XCTAssertEqual(doc.frameWithoutClip(1, from: 47), -10)
        XCTAssertEqual(doc.frameWithoutClip(0, from: -11), 47)
        doc.volumeBakes[ObjectID()] = try .synthetic(dimensions: [8, 8, 8], frameCount: 5, startFrame: 100) { _, _ in (1, 0, 0) }
        XCTAssertEqual(doc.framesWithoutClip, -10..<105)
        // A face that blinks needs more than two seconds to show it.
        let empty = DocumentSnapshot.makeEmpty(), hero = try empty.characterCommand(.init(), name: "Hero", moves: .init(moves: []))
        let scene = try DocumentReducer.apply(command: hero.command, to: empty, selection: .init()).get().snapshot
        XCTAssertEqual(scene.framesWithoutClip, 0..<240)
        var both = scene
        both.volumeBakes[ObjectID()] = try .synthetic(dimensions: [8, 8, 8], frameCount: 5, startFrame: 238) { _, _ in (1, 0, 0) }
        XCTAssertEqual(both.framesWithoutClip, 0..<243, "Smoke beside a blinking face plays to its end.")
    }

    /// The news for agents compares objects by hand, so a forgotten property would change without a word.
    func testAgentsHearAboutSmokeAndItsBakes() throws {
        var empty = DocumentSnapshot.makeEmpty()
        let object = SceneObject(name: "Plume", collectionID: empty.rootCollectionID, kind: .empty, volume: SceneVolume(kind: .smoke))
        empty.objects[object.id] = object
        empty.objectOrder.append(object.id)
        empty.collections[empty.rootCollectionID]!.objectIDs.append(object.id)
        var thicker = empty
        thicker.objects[object.id]!.volume!.look.density += 1
        let changed = SceneChanges(from: empty, to: thicker)
        XCTAssertEqual(changed.lines, ["Changed Plume"])
        XCTAssertFalse(changed.touched.isEmpty)
        var baked = empty
        baked.volumeBakes[object.id] = try .synthetic(dimensions: [8, 8, 8], frameCount: 2, startFrame: 0) { _, _ in (1, 0, 0) }
        XCTAssertEqual(SceneChanges(from: empty, to: baked).lines, ["Baked Plume"])
        XCTAssertFalse(SceneChanges(from: empty, to: baked).touched.isEmpty)
        XCTAssertEqual(SceneChanges(from: baked, to: empty).lines, ["Cleared the bake of Plume"])
    }

    /// Edits hold many objects on the stack, and background threads have little of it.
    func testVolumesAddOnlyAPointerToObjects() throws {
        // 384 bytes when this was written, plus room for six more pointers. Particles and force fields need two of them. At 1,156 an edit in a debug build ran out of the
        // 544 KB stack of a concurrency thread. Keep a large new property in an `Apart`, as `volume` is, instead of raising this.
        XCTAssertLessThanOrEqual(MemoryLayout<SceneObject>.size, 432)
        let doc = DocumentSnapshot.makeEmpty()
        var object = SceneObject(name: "Plume", collectionID: doc.rootCollectionID, kind: .empty)
        let plain = String(decoding: try JSONEncoder().encode(object), as: UTF8.self)
        for key in ["volume", "physics", "surfaceWear"] { XCTAssertFalse(plain.contains(key), key) }
        object.volume = SceneVolume(kind: .fire)
        var copy = object
        XCTAssertEqual(copy, object)
        XCTAssertEqual(copy.hashValue, object.hashValue)
        copy.volume!.size.x = 9
        XCTAssertNotEqual(copy, object)
        XCTAssertEqual(object.volume!.size.x, SceneVolume(kind: .fire).size.x)
        XCTAssertEqual(try JSONDecoder().decode(SceneObject.self, from: JSONEncoder().encode(copy)), copy)

        // Each value is saved as it would be on its own.
        copy.physics = ObjectPhysics(mass: 3.5, releaseFrame: 7)
        copy.surfaceWear = SurfaceWear(recipe: .init(), slots: [], slotCount: 1, uvLayerID: 0, source: "abc")
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let saved = String(decoding: try encoder.encode(copy), as: UTF8.self)
        for (key, value) in [("volume", try encoder.encode(copy.volume!)), ("physics", try encoder.encode(copy.physics!)),
                             ("surfaceWear", try encoder.encode(copy.surfaceWear!))] {
            XCTAssertTrue(saved.contains("\"\(key)\":" + String(decoding: value, as: UTF8.self)), key)
        }
        XCTAssertEqual(try JSONDecoder().decode(SceneObject.self, from: Data(saved.utf8)), copy)
    }

    /// Files from before the setting have none, and get the usual amount.
    func testFlameDetailIsOptionalInFiles() throws {
        var look = VolumeLook(for: .fire)
        look.flameDetail = 0.2
        let data = try JSONEncoder().encode(look)
        XCTAssertEqual(try JSONDecoder().decode(VolumeLook.self, from: data), look)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNotNil(fields.removeValue(forKey: "flameDetail"))
        XCTAssertEqual(try JSONDecoder().decode(VolumeLook.self, from: JSONSerialization.data(withJSONObject: fields)).flameDetail, 0.55)
        for wrong in [-0.1, 1.1, .nan] {
            look.flameDetail = wrong
            XCTAssertNotNil(look.problem, "\(wrong)")
        }
    }

    /// New fire lights its surroundings. Fire from an older file does not, because it would look different.
    func testOnlyNewFireHasFirelight() throws {
        XCTAssertEqual(SceneVolume.Kind.allCases.map { VolumeLook(for: $0).firelight }, [0, 1, 0])
        var look = VolumeLook(for: .fire)
        let data = try JSONEncoder().encode(look)
        XCTAssertEqual(try JSONDecoder().decode(VolumeLook.self, from: data), look)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNotNil(fields.removeValue(forKey: "firelight"))
        let old = try JSONDecoder().decode(VolumeLook.self, from: JSONSerialization.data(withJSONObject: fields))
        XCTAssertEqual(old.firelight, 0)
        let again = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
        XCTAssertEqual(Set(again.keys), Set(fields.keys), "Saving it adds nothing.")
        for wrong in [-0.1, 3.1, .nan] {
            look.firelight = wrong
            XCTAssertNotNil(look.problem, "\(wrong)")
        }
        XCTAssertEqual(SceneVolume(kind: .smoke).changed(to: .fire).look.firelight, 1)
        XCTAssertEqual(SceneVolume(kind: .fire).changed(to: .smoke).look.firelight, 0)
    }
}
