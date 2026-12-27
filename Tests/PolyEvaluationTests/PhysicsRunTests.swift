import PolyCore
import PolyGeometry
@testable import PolyEvaluation
import PolyStorage
import XCTest
import simd

/// What a run reads from a document and writes back. The solvers have tests of their own, so these scenes only need falling and a floor.
final class PhysicsRunTests: XCTestCase {
    private struct Scene {
        var doc = DocumentSnapshot.makeEmpty()

        init(_ world: PhysicsWorld = .init(endFrame: 24), joints: [PhysicsJoint] = []) { doc.physics = ScenePhysics(world: world, joints: joints) }

        @discardableResult
        mutating func add(_ name: String, _ mesh: MeshHandle? = .cube(size: .one), _ physics: ObjectPhysics? = nil, at transform: Transform = .identity,
                          parent: ObjectID? = nil, constraints: [ObjectConstraint] = [], modifiers: [ModifierSpec] = []) -> ObjectID {
            if let mesh { doc.meshes[mesh.meshID] = mesh }
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, parentID: parent, transform: transform,
                                     kind: mesh.map { .mesh(.init(meshID: $0.meshID, modifiers: modifiers)) } ?? .empty,
                                     constraints: constraints, physics: physics)
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
            return object.id
        }

        mutating func use(_ clip: AnimationClip) {
            doc.clips[clip.id] = clip
            doc.renderSettings.activeClipID = clip.id
        }
    }

    private func at(_ x: Double, _ y: Double, _ z: Double) -> Transform { Transform(translation: [x, y, z], rotation: .identity, scale: .one) }

    private func moves(_ id: ObjectID, _ keys: [(Int, SIMD3<Double>)], fps: Int = 24) -> AnimationTrack {
        AnimationTrack(target: .objectTranslation(id), keyframes: keys.map { Keyframe(tick: TimeClock.frameToTicks(frame: $0.0, fps: fps), value: .vec3($0.1)) })
    }

    private func applying(_ bake: PhysicsBake, to doc: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: .setPhysicsResult(bake), to: doc, selection: SelectionState()).get().snapshot
    }

    private func world(_ doc: DocumentSnapshot, _ clip: ClipID?, _ frame: Int) throws -> [ObjectID: simd_double4x4] {
        try AnimationEvaluator.evaluatedWorldMatrices(snapshot: doc, pose: AnimationEvaluator.evaluate(snapshot: doc, clipID: clip, frame: frame))
    }

    private func place(_ doc: DocumentSnapshot, _ clip: ClipID?, _ id: ObjectID, _ frame: Int) throws -> SIMD3<Double> {
        let c = try XCTUnwrap(world(doc, clip, frame)[id]).columns.3
        return [c.x, c.y, c.z]
    }

    private func assertClose(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ limit: Double, _ note: String = "", line: UInt = #line) {
        XCTAssertLessThan(simd_distance(a, b), limit, "\(a) is not \(b) \(note)", line: line)
    }

    private func problem(_ doc: DocumentSnapshot, _ text: String, warning: Bool = false, line: UInt = #line) {
        let all = PhysicsRun.problems(in: doc)
        XCTAssertTrue(all.contains { $0.message.contains(text) && $0.isWarning == warning }, "\(all.map(\.message))", line: line)
        if !warning { XCTAssertThrowsError(try PhysicsRun.bake(doc), line: line) }
    }

    // MARK: Rigid bodies

    func testReopenedBoxAt45DegreesTipsWhenOneSupportLeavesUnderSteadyPull() throws {
        enum Support: String, CaseIterable { case stays, keyed, released }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Support-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        // A 1 mm gap above both thin plates. Gravity alone falls inside the remaining
        // 80 mm lip. With the pull, the load crosses the shelf at 0.5 * 3 / 9.81 = 153 mm.
        let yaw = Quatd(axis: [0, 1, 0], angleDegrees: 45)
        func pose(_ x: Double, _ y: Double) -> Transform {
            Transform(translation: yaw.rotate([x, y, 0]), rotation: yaw, scale: .one)
        }
        var fixture = Scene(.init(endFrame: 36, substeps: 8, iterations: 8))
        let body = ObjectPhysics(shape: .box, friction: 0.75, bounce: 0, linearDamping: 0, angularDamping: 0)
        var obstacle = body
        obstacle.kind = .obstacle
        let box = fixture.add("Box", .cube(size: .one), body, at: pose(0, 2.5))
        fixture.add("Fixed", .cube(size: [1.08, 0.01, 2]), obstacle, at: pose(-0.46, 1.994))
        let start = pose(0.55, 1.994)
        let plate = fixture.add("Plate", .cube(size: [0.9, 0.01, 2]), obstacle, at: start)
        let field = fixture.add("Pull", nil, at: pose(50, 2.5))
        // Hold through frame 3, then lower the plate at 4 m/s from solver step 25.
        let track = moves(plate, [(0, start.translation), (3, start.translation), (36, start.translation - [0, 5.5, 0])])
        let source = AnimationClip(name: "Lower", fps: 24, startFrame: 0, endFrame: 36, tracks: [track])

        func replay(_ support: Support, pull: Bool, asleep: Bool) throws -> [Double] {
            let label = "\(support.rawValue)-pull\(pull)-sleep\(asleep)"
            var scene = fixture
            scene.doc.objects[box]?.physics?.startsAsleep = asleep
            if pull { scene.doc.objects[field]?.forceField = ForceField(kind: .attraction, strength: 3, affects: [.rigid]) }
            switch support {
            case .stays: break
            case .keyed: scene.use(source)
            case .released:
                var held = body
                held.releaseFrame = 3
                scene.doc.objects[plate]?.physics = held
            }
            func roundTrip(_ doc: DocumentSnapshot, _ stage: String) throws -> DocumentSnapshot {
                let url = folder.appendingPathComponent("\(label)-\(stage).macpoly")
                _ = try PackageWriter().write(snapshot: doc, to: url)
                let opened = try PackageReader().read(at: url).snapshot
                XCTAssertFalse(opened.isReadOnly, label)
                XCTAssertEqual(opened.semanticHash(), doc.semanticHash(), label)
                return opened
            }
            let input = try roundTrip(scene.doc, "source")
            XCTAssertEqual(PhysicsRun.status(of: input), .neverRun, label)
            XCTAssertEqual(input.objects[box]?.physics?.startsAsleep, asleep, label)
            XCTAssertEqual(input.objects[field]?.forceField, scene.doc.objects[field]?.forceField, label)
            let bake = try PhysicsRun.bake(input)
            let saved = try applying(bake, to: input)
            let opened = try roundTrip(saved, "baked")
            let result = try XCTUnwrap(opened.physics?.result, label)
            XCTAssertEqual(PhysicsRun.status(of: opened), .current, label)
            XCTAssertEqual(result.sourceClipID, support == .keyed ? source.id : nil, label)
            XCTAssertEqual(result.clipID, bake.clip.id, label)
            XCTAssertEqual(opened.renderSettings.activeClipID, result.clipID, label)
            XCTAssertEqual(opened.clips[result.clipID], saved.clips[bake.clip.id], label)

            // Sample only the reopened clip. Confirm the support actually left before judging the box.
            let clip = result.clipID
            let axis = try XCTUnwrap(world(opened, clip, 0)[box], label).columns.0
            assertClose([axis.x, axis.y, axis.z], yaw.rotate([1, 0, 0]), 1e-6, label)
            assertClose(try place(opened, clip, plate, 3), start.translation, 0.0002, label)
            let end = try place(opened, clip, plate, 36)
            if support == .stays { assertClose(end, start.translation, 0.0002, label) }
            else { XCTAssertLessThan(end.y, start.translation.y - 1, label) }
            let frames = try (0...36).map { try place(opened, clip, box, $0) }
            let tips = pull && support != .stays
            for i in 0...(tips ? 3 : 36) {
                assertClose(frames[i], [0, 2.5, 0], asleep ? 0.0002 : 0.005, "\(label) frame \(i)")
            }
            if tips {
                XCTAssertLessThan(frames[36].y, 2.1, label)
                XCTAssertGreaterThan(yaw.inverse.rotate(frames[36]).x, 0.4, label)
            }
            return frames.map(\.y)
        }

        for support in Support.allCases {
            for pull in [false, true] {
                let awake = try replay(support, pull: pull, asleep: false)
                let waited = try replay(support, pull: pull, asleep: true)
                if pull && support != .stays {
                    // Compare the onset of the fall, allowing for initial settling in the awake control.
                    guard let a = awake.firstIndex(where: { $0 < 2.4 }), let b = waited.firstIndex(where: { $0 < 2.4 }) else {
                        XCTFail("Expected both boxes to fall for \(support.rawValue)")
                        continue
                    }
                    XCTAssertLessThanOrEqual(abs(a - b), 3, support.rawValue)
                }
            }
        }
    }

    func testABodyFallsInWorldSpaceUnderATurnedAndScaledParent() throws {
        var scene = Scene(.init(endFrame: 40))
        let parent = scene.add("Rig", nil, at: Transform(translation: [3, 2, 1], rotation: .init(axis: [0, 0, 1], angleDegrees: 90), scale: .init(repeating: 2)))
        let box = scene.add("Box", .cube(size: .one), .init(linearDamping: 0), at: at(1.5, 0, 0), parent: parent)
        let bake = try PhysicsRun.bake(scene.doc), doc = try applying(bake, to: scene.doc)
        // Local X points up, and one local metre is two in the world.
        assertClose(try place(doc, bake.clip.id, box, 0), [3, 5, 1], 1e-9)
        assertClose(try place(doc, bake.clip.id, box, 12), [3, 5 - 9.81 / 8, 1], 0.05)
        assertClose(try place(doc, bake.clip.id, box, 40), [3, 1, 1], 0.03, "resting on the floor")
        for frame in 0...40 {
            let scale = AnimationEvaluator.evaluate(snapshot: doc, clipID: bake.clip.id, frame: frame).objectTransforms[box]!.scale
            assertClose(scale, .one, 1e-12)
        }
        XCTAssertNil(bake.sourceClipID)
        XCTAssertEqual(bake.clip.fps, 24)
        XCTAssertEqual(Set(bake.clip.tracks.map(\.target)), [.objectTranslation(box), .objectRotation(box)])
    }

    func testMirroredAndUnevenScaleSurviveARun() throws {
        for scale in [SIMD3<Double>(-1, 1, 1), [1, -2, 0.5], [1, 1, -1], [-1, -1, -3]] {
            var scene = Scene(.init(groundHeight: nil, endFrame: 6))
            let turn = Quatd(axis: simd_normalize([1, 2, 3]), angleDegrees: 50)
            let id = scene.add("Box", .cube(size: [1, 2, 3]), .init(), at: Transform(translation: [0, 9, 0], rotation: turn, scale: scale))
            let bake = try PhysicsRun.bake(scene.doc), doc = try applying(bake, to: scene.doc)
            let first = try world(scene.doc, nil, 0)[id]!, last = try world(doc, bake.clip.id, 6)[id]!
            for column in 0..<3 {
                XCTAssertLessThan(simd_distance(first[column], last[column]), 1e-6, "\(scale)")
            }
            let runner = try PhysicsRunner(PhysicsSetup(scene.doc, sourceClipID: nil)), solid = try XCTUnwrap(runner.solids.first)
            XCTAssertLessThan(simd_distance(solid.world(runner.states[0].pose).columns.1, first.columns.1), 1e-12)
        }
    }

    func testReleaseKeepsTheSpeedOfTheKeysAndAddsItsOwn() throws {
        for release in [12, 0] {
            var scene = Scene(.init(groundHeight: nil, endFrame: 24))
            let id = scene.add("Ball", .cube(size: .one), .init(linearDamping: 0, velocity: [0, 3, 0], releaseFrame: release))
            scene.use(AnimationClip(name: "Throw", startFrame: -24, endFrame: 24, tracks: [moves(id, [(-24, [-2, 0, 0]), (24, [2, 0, 0])])]))
            let bake = try PhysicsRun.bake(scene.doc), doc = try applying(bake, to: scene.doc)
            // Two metres a second along X.
            for frame in stride(from: -24, through: release, by: 4) {
                assertClose(try place(doc, bake.clip.id, id, frame), [Double(frame) / 12, 0, 0], 1e-4, "held at \(frame)")
            }
            let t = Double(24 - release) / 24
            assertClose(try place(doc, bake.clip.id, id, 24), [2, 3 * t - 9.81 / 2 * t * t, 0], 0.08, "released at \(release)")
        }
    }

    func testStartFrameTimeScaleAndFrameRate() throws {
        func fall(_ world: PhysicsWorld, at frame: Int, fps: Int? = nil) throws -> Double {
            var scene = Scene(world)
            let id = scene.add("Box", .cube(size: .one), .init(linearDamping: 0), at: at(0, 50, 0))
            if let fps { scene.use(AnimationClip(name: "Rate", fps: fps, endFrame: 10)) }
            let bake = try PhysicsRun.bake(scene.doc)
            if let fps { XCTAssertEqual(bake.clip.fps, fps); XCTAssertEqual(bake.clip.startFrame, 0) }
            XCTAssertEqual(bake.clip.endFrame, max(world.endFrame, fps == nil ? 0 : 10))
            return 50 - (try place(applying(bake, to: scene.doc), bake.clip.id, id, frame).y)
        }
        XCTAssertEqual(try fall(.init(endFrame: 24), at: 24), 4.905, accuracy: 0.1)
        XCTAssertEqual(try fall(.init(startFrame: 100, endFrame: 124), at: 124), 4.905, accuracy: 0.1)
        XCTAssertEqual(try fall(.init(startFrame: 100, endFrame: 124), at: 90), 0, accuracy: 1e-9)
        XCTAssertEqual(try fall(.init(endFrame: 24, timeScale: 0.5), at: 24), 4.905 / 4, accuracy: 0.05)
        XCTAssertEqual(try fall(.init(endFrame: 60), at: 60, fps: 60), 4.905, accuracy: 0.1)
    }

    func testOtherTracksKeepPlayingAndTheSourceStays() throws {
        var scene = Scene()
        let box = scene.add("Box", .cube(size: .one), .init(), at: at(0, 5, 0)), wall = scene.add("Wall", .cube(size: .one), .init(kind: .obstacle))
        let extra = scene.add("Extra")
        let source = AnimationClip(name: "Source", fps: 30, startFrame: -5, endFrame: 90,
                                   tracks: [moves(wall, [(0, .zero), (30, [9, 0, 0])], fps: 30), moves(extra, [(0, .zero), (30, [0, 0, 4])], fps: 30),
                                            moves(box, [(0, [0, 5, 0])], fps: 30)])
        scene.use(source)
        let bake = try PhysicsRun.bake(scene.doc), doc = try applying(bake, to: scene.doc)
        XCTAssertEqual(bake.sourceClipID, source.id)
        XCTAssertEqual(bake.clip.fps, 30)
        XCTAssertEqual([bake.clip.startFrame, bake.clip.endFrame], [-5, 90])
        XCTAssertEqual(bake.clip.tracks.filter { $0.target == .objectTranslation(box) }.count, 1)
        assertClose(try place(doc, bake.clip.id, wall, 15), [4.5, 0, 0], 1e-9)
        assertClose(try place(doc, bake.clip.id, extra, 15), [0, 0, 2], 1e-9)
        XCTAssertEqual(doc.clips[source.id], source)

        // A new run starts from the same source and takes the place of the old result.
        let again = try PhysicsRun.bake(doc)
        XCTAssertEqual(again.sourceClipID, source.id)
        XCTAssertEqual(again.clip.id, bake.clip.id)
        XCTAssertEqual(try applying(again, to: doc).clips.count, 2)
        XCTAssertEqual(try PhysicsRun.bake(doc, sourceClipID: bake.clip.id).sourceClipID, source.id)
        XCTAssertThrowsError(try PhysicsRun.bake(doc, sourceClipID: ClipID()))
    }

    /// ANIM-09. Markers name times and cameras and move nothing.
    func testMarkersNeverMakeARunOutOfDate() throws {
        for (isLayered, settings) in [(false, nil), (false, ActionSettings()), (false, ActionSettings(frameRate: try RationalRate(24, 1))), (true, nil)] {
            var scene = Scene()
            let box = scene.add("Box", .cube(size: .one), .init(), at: at(0, 5, 0)), wall = scene.add("Wall")
            var source = AnimationClip(name: "Walk", tracks: [moves(wall, [(0, [3, 0, 0]), (20, [5, 0, 0])])], action: settings)
            if isLayered {
                // The clip that a strip plays has markers of its own.
                let inner = AnimationClip(name: "Inner", tracks: source.tracks, action: ActionSettings(markers: [.init(name: "Step", tick: 5)]))
                scene.doc.clips[inner.id] = inner
                source.tracks = []
                source.action = ActionSettings(layers: [ActionLayer(name: "Walk", strips: [ActionStrip(clip: inner, start: 0, end: inner.endTick)])])
            }
            scene.use(source)
            let bake = try PhysicsRun.bake(scene.doc)
            var doc = try applying(bake, to: scene.doc)
            func mark(_ clip: ClipID, _ markers: [ActionMarker]) throws {
                doc = try DocumentReducer.apply(command: .setMarkers(clipID: clip, markers: markers), to: doc, selection: SelectionState()).get().snapshot
                XCTAssertEqual(PhysicsRun.status(of: doc), .current)
                XCTAssertEqual(doc.clips[source.id]?.action?.markers ?? [], markers)
                XCTAssertEqual(doc.clips[bake.clip.id]?.action?.markers ?? [], markers)
            }
            try mark(bake.clip.id, [.init(name: "Cut", tick: 100)])
            // A new run gives the same motion and keeps the markers.
            let again = try PhysicsRun.bake(doc)
            XCTAssertEqual(again.inputs, bake.inputs)
            XCTAssertEqual(again.clip, doc.clips[bake.clip.id])
            try mark(source.id, [.init(name: "Cut", tick: 100), .init(name: "End", tick: 900)])
            try mark(bake.clip.id, [])
            for id in doc.clips.keys where id != bake.clip.id { doc.clips[id]?.action?.markers = [] }
            XCTAssertEqual(PhysicsRun.status(of: doc), .current)

            // The copy plays what the result plays.
            let copy = try doc.editableCopyCommand(of: bake.clip.id)
            doc = try DocumentReducer.apply(command: copy.command, to: doc, selection: SelectionState()).get().snapshot
            for frame in stride(from: 0, through: 40, by: 8) {
                for id in [box, wall] { assertClose(try place(doc, copy.clip.id, id, frame), try place(doc, bake.clip.id, id, frame), 1e-12) }
            }
        }
    }

    func testANewRunKeepsTheIdentityAndNameOfTheResultClip() throws {
        var scene = Scene()
        let id = scene.add("Box", .cube(size: .one), .init(), at: at(0, 5, 0))
        let first = try PhysicsRun.bake(scene.doc)
        var doc = try applying(first, to: scene.doc)
        // Linked libraries follow the clip by its ID, so a run after any change has to update it.
        doc.clips[first.clip.id]?.name = "Crash"
        doc.physics?.world.endFrame = 30
        doc.objects[id]?.transform.translation.y = 7
        for source in [nil, AnimationClip(name: "Late", fps: 30)] {
            if let source { doc.clips[source.id] = source }
            let next = try PhysicsRun.bake(doc, sourceClipID: source?.id)
            XCTAssertNotEqual(next.inputs, first.inputs)
            XCTAssertEqual(next.clip.id, first.clip.id)
            XCTAssertEqual(next.clip.name, "Crash")
            doc = try applying(next, to: doc)
            XCTAssertEqual(doc.physics?.result?.clipID, first.clip.id)
            XCTAssertEqual(doc.clips[first.clip.id], next.clip)
            XCTAssertEqual(PhysicsRun.status(of: doc), .current)
        }
    }

    func testStripsAndPropertyCurvesOfTheSourceKeepPlaying() throws {
        for usesStrips in [true, false] {
            var scene = Scene()
            let box = scene.add("Box", .cube(size: .one), .init(linearDamping: 0), at: at(0, 9, 0)), extra = scene.add("Extra")
            let action = AnimationClip(name: "Action", endFrame: 24, tracks: [moves(extra, [(0, .zero), (24, [0, 0, 4])]), moves(box, [(0, [0, 9, 0]), (24, [7, 9, 0])])])
            scene.use(action)
            var source = action
            if usesStrips {
                source = AnimationClip(name: "Layers", endFrame: 24)
                source.action = ActionSettings(layers: [ActionLayer(name: "Base", solo: true, strips: [ActionStrip(clip: action)])])
                scene.use(source)
            } else {
                let path = AnimatedPath(extra.rawValue, .locationX)
                scene.doc.propertyAnimation = PropertyAnimation(curves: [PropertyCurve(clipID: action.id, target: path, keys: [
                    Keyframe(tick: 0, value: .scalar(0)), Keyframe(tick: TimeClock.ticksPerSecond, value: .scalar(2))])])
            }
            let bake = try PhysicsRun.bake(scene.doc), doc = try applying(bake, to: scene.doc)
            XCTAssertNoThrow(try doc.validateActions())
            assertClose(try place(doc, bake.clip.id, extra, 12), [usesStrips ? 0 : 1, 0, 2], 1e-6)
            assertClose(try place(doc, bake.clip.id, box, 12), [0, 9 - 9.81 / 8, 0], 0.05)
            assertClose(try place(doc, bake.clip.id, box, 24), [0, 9 - 9.81 / 2, 0], 0.1)
        }
    }

    // MARK: Shapes and joints

    func testShapesFollowModifiersAndScaleAtTheFirstFrame() throws {
        var scene = Scene()
        let array = ModifierSpec(name: "Array", kind: .array(count: 3, offset: [2, 0, 0], rotationDegrees: .zero, scale: .one))
        let row = scene.add("Row", .cube(size: .one), .init(kind: .obstacle), modifiers: [array])
        scene.add("Mirror", .cube(size: [1, 2, 3]), .init(), at: Transform(translation: [0, 9, 0], rotation: .identity, scale: [-2, 1, 1]))
        let setup = PhysicsSetup(scene.doc, sourceClipID: nil), reader = try PhysicsShapeReader(setup)
        let wide = try reader.shape(of: row, scaledBy: matrix_identity_double3x3, name: "Row")
        XCTAssertEqual(wide.points.map(\.x).max()!, 4.5, accuracy: 1e-9)
        for solid in try PhysicsRunner(setup).solids {
            // Triangles stay as in the mesh. The collision shape turns those of a mirrored object.
            let shape = try reader.shape(of: solid.id, scaledBy: solid.basis, name: "")
            let volume = shape.triangles.reduce(0.0) {
                $0 + simd_dot(shape.points[Int($1.x)], simd_cross(shape.points[Int($1.y)], shape.points[Int($1.z)])) / 6
            }
            XCTAssertEqual(volume, solid.id == row ? 3 : -12, accuracy: 1e-9)
        }
    }

    func testGameAssetCollisionBorrowsTheMeshOfAnotherObject() throws {
        var scene = Scene(.init(groundHeight: nil, endFrame: 4))
        let rig = scene.add("Rig", nil, at: at(0, 1, 0))
        let proxy = scene.add("Proxy", .cube(size: .one), at: Transform(translation: [2, 0, 0], rotation: .identity, scale: [-1, 1, 1]), parent: rig)
        let box = scene.add("Box", .cube(size: .one), .init(shape: .gameAsset), at: Transform(translation: [0, 1, 0], rotation: .identity, scale: .init(repeating: 2)))
        var asset = GameAssetSpec()
        asset.collisions = [CollisionShape(geometry: .convexHull(source: proxy))]
        scene.doc.objects[box]?.gameAsset = asset
        let setup = PhysicsSetup(scene.doc, sourceClipID: nil), places = try setup.borrowedPlaces()
        let mesh = try PhysicsShapeReader(setup).source(proxy, in: scene.doc.worldMatrix(objectID: box).inverse * XCTUnwrap(places[proxy]), name: "Proxy")
        XCTAssertEqual(mesh.points.map(\.x).min()!, 0.75, accuracy: 1e-12)
        XCTAssertEqual(mesh.points.map(\.x).max()!, 1.25, accuracy: 1e-12)
        XCTAssertEqual(mesh.points.map(\.y).max()!, 0.25, accuracy: 1e-12)
        let volume = mesh.triangles.reduce(0.0) { $0 + simd_dot(mesh.points[Int($1.x)], simd_cross(mesh.points[Int($1.y)], mesh.points[Int($1.z)])) / 6 }
        XCTAssertEqual(volume, 0.125, accuracy: 1e-12)

        var doc = try applying(PhysicsRun.bake(scene.doc), to: scene.doc)
        XCTAssertEqual(PhysicsRun.status(of: doc), .current)
        doc.objects[rig]?.transform.translation.x = 1
        XCTAssertEqual(PhysicsRun.status(of: doc), .outOfDate)
    }

    func testJointEndsMeetWhereTheFirstObjectPutsThem() throws {
        var scene = Scene()
        let turn = Quatd(axis: [0, 0, 1], angleDegrees: 90)
        let door = scene.add("Door", .cube(size: .one), .init(), at: Transform(translation: [1, 2, 3], rotation: turn, scale: [2, 4, 1]))
        // Its mesh is off centre, so its origin and its centre of mass differ.
        let shifted = MeshHandle.cube(size: .one)
        defer { withExtendedLifetime(shifted) {} }
        let mesh = try shifted.rebuildingWithPositions(shifted.vertices.map { SIMD3<Double>(pgVec3d: $0.position) + [0, 1, 0] }).get()
        let post = scene.add("Post", mesh, .init(kind: .obstacle), at: Transform(translation: [-5, 0, 0], rotation: .identity, scale: [1, 3, 1]))
        scene.doc.physics?.joints = [
            PhysicsJoint(name: "Hinge", kind: .hinge, first: door, second: post, position: [0.5, 0, 0], rotation: .init(axis: [0, 1, 0], angleDegrees: 90)),
            PhysicsJoint(name: "Nail", kind: .ball, first: door, position: [0.5, 0, 0]),
            PhysicsJoint(name: "Rope", kind: .distance, first: door, second: post, position: [0.5, 0, 0]),
            PhysicsJoint(name: "Swing", kind: .distance, first: door, position: [0.5, 0, 0]),
            PhysicsJoint(name: "Hook", kind: .spring, first: door, second: post, position: [0.5, 0, 0], secondPosition: [0.5, 1, 0]),
            PhysicsJoint(name: "Ceiling", kind: .spring, first: door, position: [0.5, 0, 0], secondPosition: [7, 8, 9]),
            PhysicsJoint(name: "Off", kind: .fixed, isEnabled: false, first: door)
        ]
        let runner = try PhysicsRunner(PhysicsSetup(scene.doc, sourceClipID: nil))
        XCTAssertEqual(runner.joints.map(\.settings.name), ["Hinge", "Nail", "Rope", "Swing", "Hook", "Ceiling"])
        // Half a metre along the door's X, scaled by two and turned upward.
        let anchor = SIMD3<Double>(1, 3, 3)
        func ends(_ joint: RigidJoint) -> (SIMD3<Double>, SIMD3<Double>) {
            (runner.states[joint.first].pose.point(joint.frameA.position), joint.second.map { runner.states[$0].pose.point(joint.frameB.position) } ?? joint.frameB.position)
        }
        let wanted: [(SIMD3<Double>, SIMD3<Double>)] = [(anchor, anchor), (anchor, anchor), (anchor, [-5, 3, 0]), (anchor, anchor), (anchor, [-4.5, 3, 0]), (anchor, [7, 8, 9])]
        for (joint, wanted) in zip(runner.joints, wanted) {
            assertClose(ends(joint).0, wanted.0, 1e-9, joint.settings.name)
            assertClose(ends(joint).1, wanted.1, 1e-9, joint.settings.name)
        }
        let hinge = runner.joints[0], a = runner.states[hinge.first].pose.rotation * hinge.frameA.rotation, b = runner.states[hinge.second!].pose.rotation * hinge.frameB.rotation
        assertClose(a.act([1, 0, 0]), [0, 0, -1], 1e-9)
        assertClose(a.act([1, 0, 0]), b.act([1, 0, 0]), 1e-9)
        assertClose(a.act([0, 1, 0]), b.act([0, 1, 0]), 1e-9)
    }

    func testJointDirectionFollowsTheRotationOfAMirroredObject() throws {
        for scale in [SIMD3<Double>(-1, 1, 1), [1, -2, 0.5], [1, 1, -1], [-1, -1, -3], [2, 2, 2]] {
            var scene = Scene()
            let turn = Quatd(axis: simd_normalize([1, 2, 3]), angleDegrees: 50), local = Quatd(axis: [0, 0, 1], angleDegrees: 30)
            let id = scene.add("Box", .cube(size: .one), .init(), at: Transform(translation: [0, 9, 0], rotation: turn, scale: scale))
            scene.doc.physics?.joints = [PhysicsJoint(name: "Hinge", kind: .hinge, first: id, rotation: local)]
            let joint = try XCTUnwrap(PhysicsRunner(PhysicsSetup(scene.doc, sourceClipID: nil)).joints.first)
            let wanted = try Transform.decompose(matrix: scene.doc.worldMatrix(objectID: id)).rotation
            for axis in [SIMD3<Double>(1, 0, 0), [0, 1, 0]] {
                let q = simd_quatd(ix: wanted.x, iy: wanted.y, iz: wanted.z, r: wanted.w) * simd_quatd(ix: local.x, iy: local.y, iz: local.z, r: local.w)
                assertClose(joint.frameB.rotation.act(axis), q.act(axis), 1e-9, "\(scale)")
            }
        }
    }

    // MARK: Cloth

    private func points(_ doc: DocumentSnapshot, _ bake: PhysicsBake, _ id: ObjectID, _ frame: Int) throws -> [SIMD3<Double>] {
        let matrix = try world(doc, bake.clip.id, frame)[id]!
        return try XCTUnwrap(bake.motions[id]).positions(at: Double(frame)).map { let p = matrix * SIMD4($0, 1); return [p.x, p.y, p.z] }
    }

    func testCrossedRibbonsStopWithoutAVertexAboveTheSupport() throws {
        // Both pieces are single quads. No point can be caught by a face.
        var scene = Scene(.init(gravity: .zero, groundHeight: nil, endFrame: 2, substeps: 1))
        let base = MeshHandle.plane(width: 2.4, depth: 0.28)
        let support = scene.add("Support", base, .init(kind: .cloth, fabric: .init(thickness: 0.01, selfCollision: false,
                                        pinnedVertexIDs: base.vertices.map(\.id).sorted())))
        let ribbon = scene.add("Falling", .plane(width: 0.48, depth: 1.8),
                               .init(kind: .cloth, velocity: [0, -24, 0], fabric: .init(thickness: 0.01, selfCollision: false, airDrag: 0)),
                               at: at(0, 0.34, 0))
        let bake = try PhysicsRun.bake(scene.doc), doc = try applying(bake, to: scene.doc)
        let moved = try points(doc, bake, ribbon, 2)
        for point in moved { XCTAssertEqual(point.y, 0.02, accuracy: 0.003) }
        for point in try points(doc, bake, support, 2) { XCTAssertEqual(point.y, 0, accuracy: 1e-8) }
        XCTAssertEqual(try PhysicsRun.bake(scene.doc), bake)
        // At impact the moving strip is still over the support. At the end
        // both of its long edges have passed beyond the support's ends.
        scene.doc.objects[ribbon]?.physics?.velocity = [48, -24, 0]
        let fast = try PhysicsRun.bake(scene.doc)
        for point in try points(applying(fast, to: scene.doc), fast, ribbon, 2) {
            XCTAssertGreaterThan(point.x, 1.2)
            XCTAssertEqual(point.y, 0.02, accuracy: 0.003)
        }
        scene.doc.objects[ribbon]?.physics?.collisionGroups = 2
        let fall = try PhysicsRun.bake(scene.doc)
        for point in try points(applying(fall, to: scene.doc), fall, ribbon, 2) { XCTAssertLessThan(point.y, -0.5) }
    }

    func testMovingRibbonsShareTheImpulseAndClearAnOffsetMiss() throws {
        for offset in [0.0, 1.8] {
            var scene = Scene(.init(gravity: .zero, groundHeight: nil, endFrame: 2, substeps: 1))
            func ribbon(_ vertical: Double) -> ObjectPhysics {
                .init(kind: .cloth, velocity: [0, vertical, 0], fabric: .init(thickness: 0.01, selfCollision: false, airDrag: 0))
            }
            let lower = scene.add("Rising", .plane(width: 2.4, depth: 0.28), ribbon(12), at: at(0,-0.17,0))
            let upper = scene.add("Falling", .plane(width: 0.48, depth: 1.8), ribbon(-12), at: at(offset,0.17,0))
            let bake = try PhysicsRun.bake(scene.doc), doc = try applying(bake, to: scene.doc)
            let a = try points(doc, bake, lower, 2).map(\.y).reduce(0,+) / 4
            let b = try points(doc, bake, upper, 2).map(\.y).reduce(0,+) / 4
            if offset == 0 {
                XCTAssertEqual(b - a, 0.02, accuracy: 0.003)
                XCTAssertEqual(a + b, 0, accuracy: 1e-5)
            } else { XCTAssertLessThan(b - a, -0.5) }
        }
    }

    func testSweptClothContactsRespectPinsGroupsAndThickness() throws {
        // The four falling vertices travel right through one large face in a single step.
        var scene = Scene(.init(gravity: .zero, groundHeight: nil, endFrame: 2, substeps: 1))
        let mesh = MeshHandle.plane(width: 3, depth: 2)
        let base = scene.add("Support", mesh, .init(kind: .cloth, fabric: .init(thickness: 0.02, selfCollision: false,
                                                                               pinnedVertexIDs: mesh.vertices.map(\.id).sorted())))
        let load = scene.add("Load", .plane(width: 0.7, depth: 0.5), .init(kind: .cloth, velocity: [0, -24, 0],
                                                                         fabric: .init(selfCollision: false, airDrag: 0)), at: at(0, 0.3, 0))
        let bake = try PhysicsRun.bake(scene.doc), doc = try applying(bake, to: scene.doc)
        for point in try points(doc, bake, load, 2) { XCTAssertEqual(point.y, 0.03, accuracy: 1e-3) }
        for point in try points(doc, bake, base, 2) { XCTAssertEqual(point.y, 0, accuracy: 1e-6) }
        XCTAssertEqual(PhysicsRun.status(of: doc), .current)

        scene.doc.objects[load]?.physics?.collisionGroups = 2
        let free = try PhysicsRun.bake(scene.doc)
        XCTAssertLessThan(try points(applying(free, to: scene.doc), free, load, 2)[0].y, -1)
    }

    func testSoftBodyLoadsASuspendedCloth() throws {
        var scene = Scene(.init(groundHeight: nil, endFrame: 12))
        let mesh = MeshHandle.plane(width: 2, depth: 2, segX: 8, segZ: 8)
        let pins = mesh.vertices.filter { abs($0.position.x) > 0.99 }.map(\.id).sorted()
        let base = scene.add("Sling", mesh, .init(kind: .cloth, fabric: .init(selfCollision: false, pinnedVertexIDs: pins)))
        let load = scene.add("Cushion", .cube(size: [0.5, 0.5, 0.5]), .init(kind: .soft, mass: 0.6), at: at(0, 0.5, 0))
        let bake = try PhysicsRun.bake(scene.doc), doc = try applying(bake, to: scene.doc)
        let bottom = try points(doc, bake, base, 12).map(\.y).min()!
        XCTAssertGreaterThan(try points(doc, bake, load, 12).map(\.y).min()!, bottom)
        scene.doc.objects[load]?.physics?.collisionGroups = 2
        let empty = try PhysicsRun.bake(scene.doc)
        // Compare the two trajectories through impact. A single sample can catch a rebound.
        let extraSag = (1...12).map { frame in
            empty.motions[base]!.positions(at: Double(frame)).map(\.y).min()! -
            bake.motions[base]!.positions(at: Double(frame)).map(\.y).min()!
        }
        XCTAssertGreaterThan(extraSag.max()!, 0.01)
    }

    func testStackSettlesInLayerOrderAndReplaysExactly() throws {
        var scene = Scene(.init(groundHeight: nil, endFrame: 14))
        let mesh = MeshHandle.plane(width: 2, depth: 2)
        let pins = mesh.vertices.map(\.id).sorted()
        scene.add("Floor cloth", mesh, .init(kind: .cloth, fabric: .init(pinnedVertexIDs: pins)))
        let settings = ObjectPhysics(kind: .cloth, fabric: .init(selfCollision: false))
        let top = scene.add("Top", .plane(width: 0.6, depth: 0.6, segX: 4, segZ: 4), settings, at: at(0, 0.4, 0))
        let middle = scene.add("Middle", .plane(width: 1.2, depth: 1.2, segX: 6, segZ: 6), settings, at: at(0, 0.15, 0))
        let bake = try PhysicsRun.bake(scene.doc), doc = try applying(bake, to: scene.doc)
        XCTAssertEqual(try PhysicsRun.bake(scene.doc), bake)
        for point in try points(doc, bake, middle, 14) { XCTAssertEqual(point.y, 0.02, accuracy: 0.003) }
        for point in try points(doc, bake, top, 14) { XCTAssertEqual(point.y, 0.04, accuracy: 0.003) }
    }

    func testPinnedPointsHoldFollowTheClothOrAnotherObject() throws {
        let mesh = MeshHandle.plane(width: 2, depth: 2, segX: 2, segZ: 2)
        defer { withExtendedLifetime(mesh) {} }
        let corner = mesh.vertices[0].id, rest = SIMD3<Double>(pgVec3d: mesh.vertices[0].position)
        enum Hold: CaseIterable { case still, own, other }
        for hold in Hold.allCases {
            var scene = Scene(.init(groundHeight: nil, endFrame: 12))
            let target = scene.add("Target", nil)
            let mover = scene.add("Hook", nil, at: at(0, 5, 0), constraints: [ObjectConstraint(kind: .copyLocation(targetObjectID: target, useX: true, useY: true, useZ: true, offset: [0, 5, 0]))])
            let parent = scene.add("Rig", nil, at: Transform(translation: [0, 5, 0], rotation: .init(axis: [0, 1, 0], angleDegrees: 30), scale: .init(repeating: 2)))
            var fabric = PhysicsFabric(pinnedVertexIDs: [corner])
            if hold == .other { fabric.pinTarget = mover }
            // Modifiers come after the motion and do not reach the solver.
            let cloth = scene.add("Cloth", mesh, .init(kind: .cloth, fabric: fabric), parent: parent,
                                  modifiers: [ModifierSpec(name: "Smooth", kind: .subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true))])
            if hold != .still { scene.use(AnimationClip(name: "Move", endFrame: 12, tracks: [moves(hold == .own ? parent : target, [(0, hold == .own ? [0, 5, 0] : .zero), (12, hold == .own ? [3, 5, 0] : [3, 0, 0])])])) }
            let bake = try PhysicsRun.bake(scene.doc), doc = try applying(bake, to: scene.doc)
            let start = simd_quatd(angle: .pi / 6, axis: [0, 1, 0]).act(rest * 2) + [0, 5, 0]
            XCTAssertEqual(bake.motions[cloth]?.vertexCount, 9)
            XCTAssertEqual(bake.motions[cloth]?.frameCount, 13)
            for frame in [0, 6, 12] {
                let now = try points(doc, bake, cloth, frame)
                assertClose(now[0], start + (hold == .still ? .zero : [Double(frame) / 4, 0, 0]), 2e-3, "\(hold) at \(frame)")
            }
            XCTAssertLessThan(try points(doc, bake, cloth, 12).map(\.y).min()!, 4.7)
            XCTAssertFalse(bake.clip.tracks.contains { $0.target.objectID == cloth })
            // What the evaluator shows is what was solved.
            let packet = SceneEvaluator().evaluate(snapshot: doc, clipID: bake.clip.id, frame: 12)
            XCTAssertFalse(packet.diagnostics.contains { $0.code == "PHYSICS_MESH_CHANGED" })
            XCTAssertEqual(PhysicsRun.status(of: doc), .current)
        }
    }

    func testClothFollowsItsKeysUntilItsReleaseAndKeepsTheirSpeed() throws {
        let mesh = MeshHandle.plane(width: 1, depth: 1, segX: 2, segZ: 2)
        defer { withExtendedLifetime(mesh) {} }
        for release in [12, 0] {
            var scene = Scene(.init(groundHeight: nil, endFrame: 24)), fabric = PhysicsFabric()
            (fabric.airDrag, fabric.damping) = (0, 0)
            let cloth = scene.add("Cloth", mesh, .init(kind: .cloth, linearDamping: 0, velocity: [0, 3, 0], releaseFrame: release, fabric: fabric))
            scene.use(AnimationClip(name: "Throw", startFrame: -24, endFrame: 24, tracks: [moves(cloth, [(-24, [-2, 0, 0]), (24, [2, 0, 0])])]))
            let bake = try PhysicsRun.bake(scene.doc), doc = try applying(bake, to: scene.doc)
            for frame in stride(from: 0, through: release, by: 4) {
                let now = try points(doc, bake, cloth, frame)
                for (point, vertex) in zip(now, mesh.vertices) { assertClose(point, SIMD3<Double>(pgVec3d: vertex.position) + [Double(frame) / 12, 0, 0], 1e-4, "held at \(frame)") }
            }
            let t = Double(24 - release) / 24, now = try points(doc, bake, cloth, 24)
            assertClose(now.reduce(.zero, +) / Double(now.count), [2, 3 * t - 9.81 / 2 * t * t, 0], 0.1, "released at \(release)")
        }
    }

    func testLongStepsAreSplitForCloth() throws {
        var scene = Scene(.init(gravity: .zero, groundHeight: nil, endFrame: 4, substeps: 1, timeScale: 100))
        let mesh = MeshHandle.plane(width: 1, depth: 1, segX: 2, segZ: 2)
        defer { withExtendedLifetime(mesh) {} }
        let cloth = scene.add("Cloth", mesh, .init(kind: .cloth, fabric: .init(pinnedVertexIDs: mesh.vertices.map(\.id).sorted())))
        scene.use(AnimationClip(name: "Move", endFrame: 4, tracks: [moves(cloth, [(0, .zero), (4, [4, 0, 0])])]))
        let bake = try PhysicsRun.bake(scene.doc), doc = try applying(bake, to: scene.doc)
        assertClose(try points(doc, bake, cloth, 3)[0], SIMD3<Double>(pgVec3d: mesh.vertices[0].position) + [3, 0, 0], 1e-3)
    }

    func testClothPinnedToAFallingBodyFallsWithIt() throws {
        var scene = Scene(.init(groundHeight: nil, endFrame: 12))
        let box = scene.add("Box", .cube(size: .one), .init(linearDamping: 0))
        let mesh = MeshHandle.plane(width: 1, depth: 1, segX: 1, segZ: 1)
        defer { withExtendedLifetime(mesh) {} }
        let cloth = scene.add("Cape", mesh, .init(kind: .cloth, fabric: .init(pinnedVertexIDs: mesh.vertices.map(\.id).sorted(), pinTarget: box)), at: at(4, 0, 0))
        let bake = try PhysicsRun.bake(scene.doc), doc = try applying(bake, to: scene.doc)
        for frame in [0, 6, 12] {
            let drop = try place(doc, bake.clip.id, box, frame).y
            for point in try points(doc, bake, cloth, frame) { XCTAssertEqual(point.y, drop, accuracy: 1e-3) }
        }
    }

    // MARK: Keys, status and repeatability

    func testRestingAndStraightStretchesNeedFewKeys() throws {
        var scene = Scene(.init(endFrame: 400))
        let id = scene.add("Box", .cube(size: .one), .init(bounce: 0), at: at(0, 3, 0))
        let bake = try PhysicsRun.bake(scene.doc)
        let track = try XCTUnwrap(bake.clip.tracks.first { $0.target == .objectTranslation(id) })
        XCTAssertLessThan(track.keyframes.count, 60)
        XCTAssertGreaterThan(track.keyframes.count, 10)

        let ticks = (0..<200).map { Int64($0 * 10) }, values = (0..<200).map { i in SIMD3(sin(Double(i) / 60), i < 100 ? 0 : 1, 0) }
        let kept = PhysicsClipWriter.thinned(ticks, values, limit: 1e-3, blend: { $0 + ($1 - $0) * $2 }, distance: { simd_distance($0, $1) })
        XCTAssertLessThan(kept.count, 120)
        for (a, b) in zip(kept, kept.dropFirst()) {
            for i in a...b { assertClose(values[a] + (values[b] - values[a]) * Double(i - a) / Double(b - a), values[i], 1e-3 + 1e-12) }
        }
    }

    func testStatusFollowsOnlyWhatTheRunReads() throws {
        var scene = Scene()
        XCTAssertEqual(PhysicsRun.status(of: scene.doc), .empty)
        let rig = scene.add("Rig", nil), box = scene.add("Box", .cube(size: .one), .init(), at: at(0, 3, 0), parent: rig)
        let wall = scene.add("Wall", .cube(size: .one), .init(kind: .obstacle)), extra = scene.add("Extra")
        let cape = scene.add("Cape", .plane(width: 1, depth: 1, segX: 2, segZ: 2), .init(kind: .cloth), at: at(5, 3, 0))
        let source = AnimationClip(name: "Source", tracks: [moves(wall, [(0, .zero), (30, [9, 0, 0])])])
        scene.use(source)
        XCTAssertEqual(PhysicsRun.status(of: scene.doc), .neverRun)
        let doc = try applying(PhysicsRun.bake(scene.doc), to: scene.doc), result = doc.physics!.result!.clipID
        XCTAssertEqual(PhysicsRun.status(of: doc), .current)

        let material = MaterialResource(name: "Red")
        let harmless: [(String, (inout DocumentSnapshot) -> Void)] = [
            ("material", { doc in
                doc.materials[material.id] = material
                var data = doc.objects[box]!.kind.meshData!
                data.materialSlots = [material.id]
                doc.objects[box]?.kind = .mesh(data)
            }),
            ("names", { doc in doc.objects[box]?.name = "Crate"; doc.clips[result]?.name = "Fall"; doc.clips[source.id]?.name = "Before" }),
            ("other object", { $0.objects[extra]?.transform.translation = [1, 2, 3] }),
            ("order", { $0.objectOrder.reverse() }),
            ("visibility", { $0.objects[wall]?.renderVisible = false }),
            ("cloth settings of a solid", { $0.objects[box]?.physics?.fabric.bend = 0.9 }),
            ("mass of an obstacle", { $0.objects[wall]?.physics?.mass = 9 }),
            ("physics that is off", { $0.objects[extra]?.physics = ObjectPhysics(isEnabled: false) }),
            ("active clip", { $0.renderSettings.activeClipID = source.id })
        ]
        for (name, change) in harmless {
            var next = doc
            change(&next)
            XCTAssertEqual(PhysicsRun.status(of: next), .current, name)
        }
        let harmful: [(String, (inout DocumentSnapshot) -> Void)] = [
            ("parent", { $0.objects[rig]?.transform.translation = [0, 1, 0] }),
            ("settings", { $0.objects[box]?.physics?.friction = 0.9 }),
            ("starting speed of a cloth", { $0.objects[cape]?.physics?.velocity = [0, 1, 0] }),
            ("release of a cloth", { $0.objects[cape]?.physics?.releaseFrame = 9 }),
            ("gravity", { $0.physics?.world.gravity = [0, -1, 0] }),
            ("joint", { $0.physics?.joints = [PhysicsJoint(name: "Nail", kind: .ball, first: box)] }),
            ("another body", { $0.objects[extra]?.physics = ObjectPhysics() }),
            ("keys", { $0.clips[source.id]?.tracks[0].keyframes[1].value = .vec3([8, 0, 0]) }),
            ("mesh", { doc in
                let id = doc.objects[wall]!.kind.meshData!.meshID, mesh = doc.meshes[id]!
                defer { withExtendedLifetime(mesh) {} }
                doc.meshes[id] = try! mesh.rebuildingWithPositions(mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) * 2 }).get()
            }),
            ("modifier", { doc in
                var data = doc.objects[wall]!.kind.meshData!
                data.modifiers = [ModifierSpec(name: "Array", kind: .array(count: 2, offset: [2, 0, 0], rotationDegrees: .zero, scale: .one))]
                doc.objects[wall]?.kind = .mesh(data)
            })
        ]
        for (name, change) in harmful {
            var next = doc
            change(&next)
            XCTAssertEqual(PhysicsRun.status(of: next), .outOfDate, name)
        }
    }

    func testTheSameDocumentGivesTheSameResult() throws {
        var scene = Scene()
        for i in 0..<5 { scene.add("Box \(i)", .cube(size: .one), .init(angularVelocity: [1, Double(i), 0]), at: at(Double(i) * 3, 4, 0)) }
        scene.add("Cloth", .plane(width: 2, depth: 2, segX: 4, segZ: 4), .init(kind: .cloth), at: at(0, 9, 0))
        let bake = try PhysicsRun.bake(scene.doc)
        XCTAssertEqual(try PhysicsRun.bake(scene.doc), bake)
        scene.doc.objectOrder.reverse()
        XCTAssertEqual(try PhysicsRun.bake(scene.doc), bake)
        let ids = bake.clip.tracks.flatMap { $0.keyframes.map(\.id) }
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func testProgressAndCancellation() async throws {
        var scene = Scene(.init(endFrame: 5000))
        scene.add("Box", .cube(size: .one), .init(), at: at(0, 9, 0))
        var short = scene.doc, seen = [Double]()
        short.physics?.world.endFrame = 20
        _ = try PhysicsRun.bake(short) { seen.append($0) }
        XCTAssertEqual(seen, seen.sorted())
        XCTAssertEqual([seen.first, seen.last], [0, 1])

        let doc = scene.doc, begun = expectation(description: "begun")
        let task = Task.detached { () -> Date in
            var isFirst = true
            do {
                _ = try PhysicsRun.bake(doc) { value in if isFirst, value > 0 { isFirst = false; begun.fulfill(); Thread.sleep(forTimeInterval: 0.05) } }
                XCTFail("The run ignored its cancellation.")
            } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
            return Date()
        }
        await fulfillment(of: [begun], timeout: 60)
        let asked = Date()
        task.cancel()
        let stopped = await task.value
        XCTAssertLessThan(stopped.timeIntervalSince(asked), 0.5)
    }

    // MARK: Problems

    func testProblemsNameTheObjectAndTheRemedy() throws {
        XCTAssertTrue(PhysicsRun.problems(in: Scene().doc).isEmpty)
        XCTAssertThrowsError(try PhysicsRun.bake(Scene().doc))
        func scene(_ kind: ObjectPhysics.Kind = .rigid, _ mesh: MeshHandle = .cube(size: .one), change: (inout Scene, ObjectID) -> Void = { _, _ in }) -> DocumentSnapshot {
            var scene = Scene()
            let id = scene.add("Prop", mesh, ObjectPhysics(kind: kind), at: at(0, 4, 0))
            change(&scene, id)
            return scene.doc
        }
        XCTAssertTrue(PhysicsRun.problems(in: scene()).isEmpty)
        problem(scene { $0.doc.objects[$1]?.locked = true }, "‘Prop’ is locked")
        problem(scene(.rigid, .empty()), "‘Prop’ has no faces")
        problem(scene { $0.doc.objects[$1]?.transform.scale = .init(repeating: 1e-7) }, "‘Prop’ has no size")
        XCTAssertEqual(PhysicsRun.problems(in: scene(.rigid, .cube(size: .init(repeating: 5e-7))) { s, id in
            let rig = s.add("Rig", nil, at: Transform(translation: .zero, rotation: .identity, scale: .init(repeating: 1e4)))
            s.doc.objects[id]?.parentID = rig
        }).map(\.message), [])
        problem(scene { $0.add("Child", .cube(size: .one), .init(), parent: $1) }, "‘Child’ is parented to ‘Prop’")
        problem(scene { s, id in
            let rig = s.add("Rig", nil, at: Transform(translation: .zero, rotation: .identity, scale: [1, 2, 1]))
            s.doc.objects[id]?.parentID = rig
        }, "uneven scale")
        problem(scene { $0.doc.objects[$1]?.constraints = [ObjectConstraint(kind: .limitLocation(min: .zero, max: nil))] }, "‘Prop’ has constraints")
        problem(scene { $0.doc.propertyAnimation = PropertyAnimation(drivers: [PropertyDriver(target: .init($1.rawValue, .locationX), expression: "time")]) }, "has a driver")
        XCTAssertThrowsError(try PhysicsRun.bake(scene { $0.doc.objects[$1]?.physics?.shape = .mesh })) {
            XCTAssertTrue($0.localizedDescription.contains("‘Prop’"), $0.localizedDescription)
        }
        let sheet = MeshHandle.plane(width: 1, depth: 1, segX: 2, segZ: 2)
        XCTAssertTrue(PhysicsRun.problems(in: scene(.cloth, sheet)).isEmpty)
        problem(scene(.cloth, sheet) { s, _ in s.add("Copy", sheet) }, "‘Prop’ shares its mesh with ‘Copy’")
        func deforming(_ change: @escaping (inout MeshObjectData) -> Void) -> DocumentSnapshot {
            scene(.cloth, sheet) { s, id in
                var data = s.doc.objects[id]!.kind.meshData!
                change(&data)
                s.doc.objects[id]?.kind = .mesh(data)
            }
        }
        problem(deforming { $0.shapeKeys = [ShapeKey(name: "Smile")] }, "‘Prop’ has shape keys")
        problem(deforming { $0.skinBinding = MeshSkinBinding(skeletonID: SkeletonID()) }, "‘Prop’ follows a skeleton")
        problem(scene(.cloth, sheet) { $0.doc.objects[$1]?.physics?.fabric.pinnedVertexIDs = [999_999] }, "has lost its pinned points", warning: true)
        problem(scene { s, id in
            let post = s.add("Post")
            s.doc.physics?.joints = [PhysicsJoint(name: "Hinge", kind: .hinge, first: id, second: post)]
        }, "‘Post’, which has no physics")
        problem(scene { s, id in
            let rag = s.add("Rag", sheet, .init(kind: .cloth))
            s.doc.physics?.joints = [PhysicsJoint(name: "Hinge", kind: .hinge, first: id, second: rag)]
        }, "‘Rag’, which is not rigid")
        problem(scene { s, _ in
            let a = s.add("A", .cube(size: .one), .init(kind: .obstacle)), b = s.add("B", .cube(size: .one), .init(kind: .obstacle))
            s.doc.physics?.joints = [PhysicsJoint(name: "Idle", kind: .ball, first: a, second: b)]
        }, "neither end can move", warning: true)
    }
}
