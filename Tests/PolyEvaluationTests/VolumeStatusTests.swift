@testable import PolyCore
@testable import PolyEvaluation
import XCTest
import simd

/// When a bake counts as current, and what stops one.
final class VolumeStatusTests: XCTestCase {
    private func run(_ doc: DocumentSnapshot, _ command: DocumentCommand) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
    }

    private func id(_ name: String, in doc: DocumentSnapshot) throws -> ObjectID {
        try XCTUnwrap(doc.objects.values.first { $0.name == name }?.id, name)
    }

    private func at(_ x: Double, _ y: Double, _ z: Double) -> Transform { Transform(translation: [x, y, z], rotation: .identity, scale: .one) }

    /// Smoke from a bent coal that slides along, around a wall that hangs on a carrier.
    private func scene(baked: Bool = true) throws -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty()
        doc = try run(doc, .addObject(object: SceneObject(name: "Carrier", collectionID: doc.rootCollectionID, transform: at(0.3, 0, 0), kind: .empty)))
        for (name, place, parent) in [("Coal", at(0.1, -1.2, 0.2), nil), ("Wall", at(0.4, 0.3, 0), try id("Carrier", in: doc)), ("Floor", at(0, -3, 0), nil)] as [(String, Transform, ObjectID?)] {
            let mesh = MeshHandle.cube(size: [0.4, 0.4, 0.4])
            let modifiers = name == "Coal" ? [ModifierSpec(kind: .simpleDeform(mode: .twist, axis: .y, angleDegrees: 20, factor: 1))] : []
            doc = try run(doc, .addObject(object: SceneObject(name: name, collectionID: doc.rootCollectionID, parentID: parent, transform: place,
                                                               kind: .mesh(.init(meshID: mesh.meshID, modifiers: modifiers))), mesh: mesh))
        }
        doc = try run(doc, .addObject(object: SceneObject(name: "Plume", collectionID: doc.rootCollectionID, transform: at(0.1, 1.5, 0), kind: .empty)))
        var volume = SceneVolume(kind: .smoke)
        volume.simulation = GasSettings(cells: 16, endFrame: 4, emitters: [GasEmitter(objectID: try id("Coal", in: doc))],
                                        obstacles: [GasObstacle(objectID: try id("Wall", in: doc))])
        doc = try run(doc, .setVolume(objectID: id("Plume", in: doc), volume))
        return baked ? try bake(doc) : doc
    }

    /// Only the digest of the inputs matters here, so the frames are made up.
    private func bake(_ doc: DocumentSnapshot) throws -> DocumentSnapshot {
        let plume = try id("Plume", in: doc)
        let made = try VolumeBake.synthetic(dimensions: [4, 4, 4], inputs: VolumeRun.digest(of: plume, in: doc)) { _, _ in (1, 0, 0) }
        return try run(doc, .setVolumeBake(objectID: plume, made))
    }

    private func status(_ doc: DocumentSnapshot, of name: String = "Plume") throws -> VolumeRun.Status { VolumeRun.status(of: try id(name, in: doc), in: doc) }

    private func moved(_ doc: DocumentSnapshot, _ name: String, by offset: SIMD3<Double>) throws -> DocumentSnapshot {
        var next = doc
        next.objects[try id(name, in: doc)]!.transform.translation += offset
        return next
    }

    private func changing(_ doc: DocumentSnapshot, _ edit: (inout SceneVolume) -> Void) throws -> DocumentSnapshot {
        let plume = try id("Plume", in: doc)
        var volume = doc.objects[plume]!.volume!
        edit(&volume)
        return try run(doc, .setVolume(objectID: plume, volume))
    }

    /// Only the cells at an open side count, measured against the densest gas of the same frame.
    func testGasAtTheEdgeIsFoundOnlyAtOpenSides() throws {
        let all = Set(GasSettings.Side.allCases), middle = SIMD3(2, 5, 3)
        let cells: [(GasSettings.Side, SIMD3<Int>)] = [(.left, [0, 5, 3]), (.right, [5, 5, 3]), (.bottom, [2, 0, 3]), (.top, [2, 9, 3]), (.back, [2, 5, 0]), (.front, [2, 5, 7])]
        func made(_ gas: (Int, SIMD3<Int>) -> Double) throws -> VolumeBake {
            try VolumeBake.synthetic(dimensions: [6, 10, 8], frameCount: 2) { frame, q in (gas(frame, SIMD3(Int(q.x * 6), Int(q.y * 10), Int(q.z * 8))), 0, 0) }
        }
        for (side, cell) in cells {
            // One cell at the side holds a quarter of the densest gas, in the second frame only.
            let bake = try made { frame, at in at == middle ? 2 : frame == 1 && at == cell ? 0.5 : 0 }
            XCTAssertEqual(bake.gasAtEdge(openSides: all), side == .bottom ? [0, 0] : [0, 0.25], "\(side)")
            XCTAssertEqual(bake.gasAtEdge(openSides: all.subtracting([side])), [0, 0], "\(side) is closed")
        }
        let air = try made { _, _ in 0 }
        XCTAssertEqual(air.gasAtEdge(openSides: all), [0, 0], "Clean air reaches nothing.")
    }

    /// A project from before the livelier defaults, saved and opened again.
    func testBakesWithTheOldDefaultsStayCurrent() throws {
        for (swirl, turbulence) in [(0.3, 0.3), (0.5, 0.3)] {
            let doc = try bake(changing(try scene(baked: false)) { ($0.simulation!.swirl, $0.simulation!.turbulence) = (swirl, turbulence) })
            var opened = doc
            let plume = try id("Plume", in: doc)
            opened.objects[plume] = try JSONDecoder().decode(SceneObject.self, from: JSONEncoder().encode(XCTUnwrap(doc.objects[plume])))
            XCTAssertEqual(opened.objects[plume]?.volume?.simulation?.swirl, swirl)
            XCTAssertEqual(try status(opened), .current)
            let fresh = GasSettings(for: .smoke)
            XCTAssertEqual(try status(changing(opened) { ($0.simulation!.swirl, $0.simulation!.turbulence) = (fresh.swirl, fresh.turbulence) }), .outOfDate)
        }
    }

    func testCopiesStayCurrent() throws {
        let doc = try scene()
        XCTAssertEqual(try status(doc), .current)

        // The copy has new objects, meshes and names, and stands somewhere else.
        let all = try ["Plume", "Coal", "Wall", "Carrier"].map { try id($0, in: doc) }
        let doubled = try run(doc, .duplicateObjects(objectIDs: all, linked: false, offset: [3.7, 0.123, -11.9]))
        let copies = doubled.objects.values.filter { $0.volume != nil && $0.id != all[0] }
        let copy = try XCTUnwrap(copies.first)
        XCTAssertTrue(Set(copy.volume!.sourceIDs).isDisjoint(with: all))
        XCTAssertNotNil(doubled.volumeBakes[copy.id])
        XCTAssertEqual(VolumeRun.status(of: copy.id, in: doubled), .current)
        XCTAssertEqual(try status(doubled), .current)

        // From a library, into a shot that has other things in it.
        var shot = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.cube()
        shot = try run(shot, .addObject(object: SceneObject(name: "Floor", collectionID: shot.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID))), mesh: mesh))
        shot = try run(shot, LibraryService.prepare(.append, source: doc, path: "/library.macpoly", destination: shot).command())
        let plume = try id("Plume", in: shot)
        XCTAssertNotEqual(plume, all[0])
        XCTAssertEqual(shot.objects[plume]?.volume?.sourceIDs, [try id("Coal", in: shot), try id("Wall", in: shot)])
        XCTAssertEqual(shot.volumeBakes[plume], doc.volumeBakes[all[0]])
        XCTAssertEqual(try status(shot), .current)
    }

    func testNamesAndLooksDoNotCount() throws {
        let doc = try scene()
        XCTAssertEqual(try status(run(doc, .renameObject(objectID: id("Plume", in: doc), newName: "Other name")), of: "Other name"), .current)
        XCTAssertEqual(try status(run(doc, .renameObject(objectID: id("Coal", in: doc), newName: "Ember"))), .current)
        XCTAssertEqual(try status(changing(doc) { $0.look = VolumeLook(density: 50, color: [1, 0, 0], anisotropy: 0.5, glow: 9, temperature: 3_000) }), .current)
        // An emitter that is switched off gives off nothing, whatever its settings.
        var idle = try changing(doc) { $0.simulation!.emitters[0].isEnabled = false }
        idle = try bake(idle)
        XCTAssertEqual(try status(changing(idle) { $0.simulation!.emitters[0].smoke = 99 }), .current)
    }

    /// Imported or recorded points move the emitter, so the smoke has to follow them.
    func testRecordedPointsOfAnEmitterCount() throws {
        var doc = try scene(baked: false)
        let coal = try id("Coal", in: doc)
        doc.objects[coal]!.kind = .mesh(.init(meshID: doc.objects[coal]!.kind.meshData!.meshID))
        let mesh = doc.meshes[doc.objects[coal]!.kind.meshData!.meshID]!, rest = mesh.vertices.map { SIMD3(pgVec3d: $0.position) }
        func points(_ step: Double) throws -> MeshCache {
            MeshCache(motion: try MeshMotion(mesh: mesh, fps: 24, startFrame: 0, frames: (0..<5).map { i in rest.map { $0 + SIMD3(0, step * Double(i), 0) } }), name: "Swing")
        }
        func caching(_ base: DocumentSnapshot, _ edit: (inout MeshCache) -> Void) throws -> DocumentSnapshot {
            var next = base
            edit(&next.meshCaches[coal]!)
            return next
        }
        let still = try bake(doc)
        var paused = still
        paused.meshCaches[coal] = try points(0.1)
        paused.meshCaches[coal]!.isPlaying = false
        XCTAssertEqual(try status(paused), .current, "Points that do not play change nothing.")
        XCTAssertEqual(try status(caching(paused) { $0.isPlaying = true }), .outOfDate)

        let playing = try bake(caching(paused) { $0.isPlaying = true })
        XCTAssertEqual(try status(playing), .current)
        XCTAssertEqual(try status(caching(playing) { $0.name = "Other" }), .current)
        XCTAssertEqual(try status(caching(playing) { $0.delay = 0.1 }), .outOfDate)
        XCTAssertEqual(try status(caching(playing) { $0.speed = 2 }), .outOfDate)
        XCTAssertEqual(try status(caching(playing) { $0.repeats = true }), .outOfDate)
        XCTAssertEqual(try status(caching(playing) { $0.isPlaying = false }), .outOfDate)
        let other = try points(0.2).motion
        XCTAssertEqual(try status(caching(playing) { $0.motion = other }), .outOfDate)
        // The copy in another project has the same points.
        let empty = DocumentSnapshot.makeEmpty()
        let shot = try run(empty, LibraryService.prepare(.append, source: playing, path: "/library.macpoly", destination: empty).command())
        XCTAssertEqual(try status(shot), .current)

        func heights(_ doc: DocumentSnapshot) throws -> [Double] {
            var shapes = try VolumeShapes(VolumeSetup(try id("Plume", in: doc), in: doc))
            // Points count in cells.
            return try [0, 4].map { number in
                let frame = try shapes.frame(number)
                return try XCTUnwrap(XCTUnwrap(frame.shapes.first).points.map(\.y).max()) * frame.cell.y
            }
        }
        let moving = try heights(playing), resting = try heights(paused)
        XCTAssertEqual(moving[1] - moving[0], 0.4, accuracy: 1e-5)
        XCTAssertEqual(resting[1], resting[0], accuracy: 1e-9)
    }

    func testWhatChangesTheSmokeMakesItOutOfDate() throws {
        let doc = try scene(), coal = try id("Coal", in: doc)
        XCTAssertEqual(try status(scene(baked: false)), .neverBaked)
        XCTAssertEqual(try status(changing(doc) { $0.simulation!.buoyancy = 5 }), .outOfDate)
        XCTAssertEqual(try status(changing(doc) { $0.simulation!.emitters[0].heat = 1 }), .outOfDate)
        XCTAssertEqual(try status(changing(doc) { $0.simulation!.obstacles = [] }), .outOfDate)
        XCTAssertEqual(try status(changing(doc) { $0.size.x += 0.1 }), .outOfDate)
        XCTAssertEqual(try status(moved(doc, "Coal", by: [0.01, 0, 0])), .outOfDate)
        XCTAssertEqual(try status(moved(doc, "Plume", by: [0, 0.01, 0])), .outOfDate)
        XCTAssertEqual(try status(moved(doc, "Carrier", by: [0, 0, 0.01])), .outOfDate, "The wall hangs on it.")

        var other = doc
        let mesh = MeshHandle.cube(size: [0.4, 0.5, 0.4])
        other.meshes[mesh.meshID] = mesh
        guard case .mesh(var data) = other.objects[coal]!.kind else { return XCTFail("Coal is a mesh.") }
        data.meshID = mesh.meshID
        other.objects[coal]!.kind = .mesh(data)
        XCTAssertEqual(try status(other), .outOfDate)
        data = doc.objects[coal]!.kind.meshData!
        data.modifiers[0].kind = .simpleDeform(mode: .twist, axis: .y, angleDegrees: 25, factor: 1)
        other.objects[coal]!.kind = .mesh(data)
        XCTAssertEqual(try status(other), .outOfDate)

        // A clip that moves the coal counts. One that moves something else, or runs on past the bake, does not.
        func playing(_ object: ObjectID, from frame: Int) -> DocumentSnapshot {
            var next = doc
            let start = doc.objects[object]!.transform.translation
            let keys = [(frame, start), (frame + 2, start + [0.2, 0, 0])].map { Keyframe(tick: TimeClock.frameToTicks(frame: $0.0, fps: 24), value: .vec3($0.1)) }
            let clip = AnimationClip(name: "Slide", fps: 24, startFrame: 0, endFrame: 60, tracks: [AnimationTrack(target: .objectTranslation(object), keyframes: keys)])
            next.clips[clip.id] = clip
            next.renderSettings.activeClipID = clip.id
            return next
        }
        XCTAssertEqual(try status(playing(coal, from: 1)), .outOfDate)
        XCTAssertEqual(try status(playing(coal, from: 30)), .current)
        XCTAssertEqual(try status(playing(try id("Carrier", in: doc), from: 1)), .outOfDate)
        XCTAssertEqual(try status(playing(try id("Floor", in: doc), from: 1)), .current)
    }

    func testMissingThingsAreNamed() throws {
        var doc = try scene()
        let plume = try id("Plume", in: doc)
        doc = try run(doc, .deleteObjects(objectIDs: [id("Coal", in: doc)], keepChildren: false))
        let problems = VolumeRun.problems(of: plume, in: doc)
        XCTAssertTrue(problems.contains { $0.message.contains("‘Coal’") && $0.message.contains("missing") && !$0.isWarning }, "\(problems)")
        XCTAssertEqual(try status(doc), .outOfDate)
        XCTAssertThrowsError(try VolumeRun.bake(plume, in: doc)) { XCTAssertTrue($0.localizedDescription.contains("‘Coal’"), $0.localizedDescription) }
        let idle = try changing(scene()) { $0.simulation!.emitters = [] }
        XCTAssertTrue(VolumeRun.problems(of: try id("Plume", in: idle), in: idle).contains { $0.message.contains("Pick a mesh as an emitter") })
    }
}
