import PolyCore
@testable import PolyEvaluation
import XCTest
import simd

/// Force fields on bodies and fabric, and bonds between the pieces of a shattered object.
final class PhysicsForceTests: XCTestCase {
    private struct Scene {
        var doc = DocumentSnapshot.makeEmpty()

        init(_ world: PhysicsWorld = .init(endFrame: 24)) { doc.physics = ScenePhysics(world: world, joints: []) }

        @discardableResult
        mutating func add(_ mesh: MeshHandle?, _ physics: ObjectPhysics? = nil, at transform: Transform = .identity, parent: ObjectID? = nil,
                          force: ForceField? = nil) -> ObjectID {
            if let mesh { doc.meshes[mesh.meshID] = mesh }
            let object = SceneObject(name: "Object \(doc.objects.count)", collectionID: doc.rootCollectionID, parentID: parent, transform: transform,
                                     kind: mesh.map { .mesh(.init(meshID: $0.meshID)) } ?? .empty, physics: physics, forceField: force)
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

    private func moves(_ id: ObjectID, _ keys: [(Int, SIMD3<Double>)]) -> AnimationTrack {
        AnimationTrack(target: .objectTranslation(id), keyframes: keys.map { Keyframe(tick: TimeClock.frameToTicks(frame: $0.0, fps: 24), value: .vec3($0.1)) })
    }

    private func place(_ bake: PhysicsBake, _ id: ObjectID, _ frame: Int) throws -> SIMD3<Double> {
        let track = try XCTUnwrap(bake.clip.tracks.first { $0.target == .objectTranslation(id) }), tick = TimeClock.frameToTicks(frame: frame, fps: 24)
        let keys = track.keyframes.map { key -> (Int64, SIMD3<Double>) in if case .vec3(let v) = key.value { (key.tick, v) } else { (key.tick, .zero) } }
        guard let next = keys.firstIndex(where: { $0.0 >= tick }) else { return keys.last!.1 }
        guard next > 0, keys[next].0 > tick else { return keys[next].1 }
        let (a, b) = (keys[next - 1], keys[next])
        return a.1 + (b.1 - a.1) * (Double(tick - a.0) / Double(b.0 - a.0))
    }

    private func middle(_ bake: PhysicsBake, _ id: ObjectID, _ frame: Int) throws -> SIMD3<Double> {
        let points = try XCTUnwrap(bake.motions[id]).positions(at: Double(frame))
        return points.reduce(.zero, +) / Double(points.count)
    }

    private let calm = PhysicsWorld(gravity: .zero, groundHeight: nil, endFrame: 24)

    // MARK: Fields

    func testWindCarriesBodiesAndFabricAlong() throws {
        var scene = Scene(calm)
        let light = scene.add(.cube(size: .one), .init(mass: 1), at: at(0, 0, 0)), heavy = scene.add(.cube(size: .one), .init(mass: 100), at: at(0, 5, 0))
        // It faces the wind.
        let upright = Transform(translation: [0, 10, 0], rotation: .init(axis: [0, 0, 1], angleDegrees: 90), scale: .one)
        let sheet = scene.add(.plane(width: 1, depth: 1, segX: 4, segZ: 4), .init(kind: .cloth), at: upright)
        let soft = scene.add(.uvSphere(radius: 0.5, segments: 12, rings: 8), .init(kind: .soft), at: at(0, 15, 0))
        // Turned so that −Z points along X.
        let along = Transform(translation: [0, 0, 0], rotation: .init(axis: [0, 1, 0], angleDegrees: -90), scale: .one)
        scene.add(nil, at: along, force: .init(kind: .wind, strength: 4))
        let bake = try PhysicsRun.bake(scene.doc)
        let a = try place(bake, light, 24), b = try place(bake, heavy, 24)
        XCTAssertGreaterThan(a.x, 1.5)
        // Nothing outruns the air.
        XCTAssertLessThan(a.x, 4)
        XCTAssertLessThan(b.x, 0.2 * a.x)
        XCTAssertGreaterThan(b.x, 0.01)
        XCTAssertLessThan(abs(a.y) + abs(a.z), 1e-6)
        // Its motion is in its own space, where the wind blows along −Y.
        XCTAssertGreaterThan(upright.matrix.columns.0.y, 0.99)
        XCTAssertLessThan(try middle(bake, sheet, 24).y, -0.5)
        XCTAssertGreaterThan(try middle(bake, soft, 24).x, 0.05)
    }

    func testEachForcePullsItsOwnWay() throws {
        func end(_ force: ForceField, from start: Transform, field: Transform = .identity) throws -> SIMD3<Double> {
            var scene = Scene(calm)
            let id = scene.add(.cube(size: .one), .init(mass: 0.5, linearDamping: 0), at: start)
            scene.add(nil, at: field, force: force)
            return try place(PhysicsRun.bake(scene.doc), id, 24)
        }
        // Half a second squared times two.
        let near = try end(.init(kind: .attraction, strength: 2), from: at(5, 0, 0))
        XCTAssertLessThan(simd_distance(near, [4, 0, 0]), 0.02)
        XCTAssertGreaterThan(try end(.init(kind: .attraction, strength: -2), from: at(5, 0, 0)).x, 5.9)
        // Counterclockwise from above: from +X toward −Z.
        let turned = try end(.init(kind: .vortex, strength: 3), from: at(5, 0, 0))
        XCTAssertLessThan(turned.z, -0.5)
        XCTAssertGreaterThan(simd_distance(try end(.init(kind: .turbulence, strength: 5), from: at(5, 0, 0)), [5, 0, 0]), 0.1)
        // Out of reach nothing moves at all, and halfway in the pull is half as strong.
        XCTAssertEqual(try end(.init(kind: .attraction, strength: 2, radius: 4), from: at(5, 0, 0)), [5, 0, 0])
        let half = try end(.init(kind: .attraction, strength: 0.4, radius: 10), from: at(5, 0, 0))
        XCTAssertEqual(half.x, 4.9, accuracy: 0.005)
    }

    func testEveryTargetHasItsSwitch() throws {
        for target in [ForceField.Target.rigid, .cloth, .soft, .particles] {
            var scene = Scene(calm)
            let ids: [ForceField.Target: ObjectID] = [
                .rigid: scene.add(.cube(size: .one), .init(), at: at(0, 0, 0)),
                .cloth: scene.add(.plane(width: 1, depth: 1, segX: 3, segZ: 3), .init(kind: .cloth), at: at(5, 0, 0)),
                .soft: scene.add(.uvSphere(radius: 0.5, segments: 10, rings: 6), .init(kind: .soft), at: at(10, 0, 0))
            ]
            let without = try PhysicsRun.bake(scene.doc)
            scene.add(nil, at: at(0, 50, 0), force: .init(kind: .attraction, strength: 4, affects: [target]))
            let bake = try PhysicsRun.bake(scene.doc)
            for (kind, id) in ids {
                let y = kind == .rigid ? try place(bake, id, 24).y : try middle(bake, id, 24).y
                if kind == target { XCTAssertGreaterThan(y, 1, "\(kind)") } else { XCTAssertLessThan(abs(y), 1e-3, "\(kind) felt \(target)") }
            }
            // A field that nothing in the run feels is not part of it.
            XCTAssertEqual(bake.inputs == without.inputs, target == .particles)
        }
    }

    func testMovedAndCarriedFieldsPullFromWhereTheyAre() throws {
        var scene = Scene(calm)
        let body = scene.add(.cube(size: .one), .init(linearDamping: 0))
        let field = scene.add(nil, force: .init(kind: .attraction, strength: 4))
        scene.use(AnimationClip(name: "Sweep", endFrame: 24, tracks: [moves(field, [(0, [10, 0, 0]), (12, [10, 0, 0]), (13, [-10, 0, 0]), (24, [-10, 0, 0])])]))
        let bake = try PhysicsRun.bake(scene.doc)
        XCTAssertEqual(try place(bake, body, 12).x, 0.5, accuracy: 0.03)
        // Pulled back for as long, it stands still again.
        XCTAssertEqual(try place(bake, body, 24).x - place(bake, body, 23).x, 0, accuracy: 0.03)

        var riding = Scene(calm)
        let carrier = riding.add(.cube(size: .one), .init(linearDamping: 0, velocity: [0, 5, 0])), left = riding.add(.cube(size: .one), .init(linearDamping: 0), at: at(6, 0, 0))
        riding.add(nil, parent: carrier, force: .init(kind: .attraction, strength: 3, radius: 100, falloff: 0))
        let ride = try PhysicsRun.bake(riding.doc)
        XCTAssertGreaterThan(try place(ride, left, 24).y, 0.15)
        XCTAssertLessThan(try place(ride, left, 24).x, 5)
    }

    func testARestingBodyWakesWhenItsForceChanges() throws {
        var scene = Scene(.init(endFrame: 96))
        let resting = scene.add(.cube(size: .one), .init(friction: 0.1), at: at(0, 0.5, 0)), waiting = scene.add(.cube(size: .one), .init(friction: 0.6, startsAsleep: true), at: at(0, 0.5, 5))
        let field = scene.add(nil, force: .init(kind: .attraction, strength: 5, radius: 20, falloff: 0))
        scene.use(AnimationClip(name: "Arrive", endFrame: 96, tracks: [moves(field, [(0, [100, 0, 0]), (59, [100, 0, 0]), (60, [10, 0.5, 2.5]), (96, [10, 0.5, 2.5])])]))
        let bake = try PhysicsRun.bake(scene.doc)
        XCTAssertLessThan(simd_distance(try place(bake, resting, 58), [0, 0.5, 0]), 0.01)
        XCTAssertGreaterThan(try place(bake, resting, 96).x, 1)
        // Its friction holds 5.9 m/s², so only a touch or something stronger wakes this one.
        XCTAssertEqual(try place(bake, waiting, 96), [0, 0.5, 5])
    }

    func testASteadyForceLetsBodiesSleep() throws {
        var world = try RigidWorld.test([(.test(.box(.init(repeating: 0.5))), .at(0, 0.5)), (.test(.floor, mass: 0), .at(0, 0))])
        for _ in 0..<384 {
            world.feel { _ in (air: [1, 0, 0], push: [0.2, 0, 0]) }
            try world.step(1.0 / 192)
        }
        XCTAssertTrue(world.states[0].isAsleep)
        world.feel { _ in (air: [1, 0, 0], push: [0.2, 0, 0]) }
        XCTAssertTrue(world.states[0].isAsleep)
        world.feel { _ in (air: .zero, push: [9, 0, 0]) }
        XCTAssertFalse(world.states[0].isAsleep)
    }

    func testStrongAirAndLightBodiesStayStable() throws {
        var scene = Scene(.init(groundHeight: nil, endFrame: 24, substeps: 1, iterations: 1))
        let feather = scene.add(.cube(size: .one), .init(mass: 1e-4)), sheet = scene.add(.plane(width: 1, depth: 1, segX: 3, segZ: 3), .init(kind: .cloth), at: at(5, 0, 0))
        scene.add(nil, force: .init(kind: .wind, strength: 300))
        scene.add(nil, force: .init(kind: .turbulence, strength: 300, scale: 0.1))
        let bake = try PhysicsRun.bake(scene.doc)
        XCTAssertLessThan(simd_length(try place(bake, feather, 24)), 1500)
        XCTAssertLessThan(simd_length(try middle(bake, sheet, 24)), 1500)
    }

    // MARK: Digest

    func testNothingNewCountsWithoutFieldsAndBonds() throws {
        // Recorded from the build before fields and bonds existed.
        func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", n))! }
        var doc = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.cube(size: [1, 2, 3])
        doc.meshes[mesh.meshID] = mesh
        for n in 1...2 {
            let object = SceneObject(id: ObjectID(rawValue: id(n)), name: "Box", collectionID: doc.rootCollectionID, transform: at(Double(n), 4, 0),
                                     kind: .mesh(.init(meshID: mesh.meshID)), physics: .init(mass: Double(n)))
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        }
        doc.physics = ScenePhysics(world: .init(endFrame: 10), joints: [])
        XCTAssertEqual(try PhysicsSetup(doc, sourceClipID: nil).digest(), "2e7ccbd29267af018f15d61c43b1ca68411a0a2e55a3aa106af7ebc24ef30651")
        var clip = AnimationClip(id: ClipID(rawValue: id(3)), name: "Keys", endFrame: 10, tracks: [])
        doc.clips[clip.id] = clip
        XCTAssertEqual(try PhysicsSetup(doc, sourceClipID: clip.id).digest(), "45aac3d54f7f5c6545dd59495ec545463b5a15fc8306aa39f4a3d7c9ef7eaa81")
        clip.action = ActionSettings(frameRate: try RationalRate(30_000, 1001))
        doc.clips[clip.id] = clip
        XCTAssertEqual(try PhysicsSetup(doc, sourceClipID: clip.id).digest(), "98e109799906fd76f92f23df132b23815604496463c4ca6f2e2621a8ff9c15a9")
    }

    func testMarkersLeaveAResultCurrent() throws {
        for action in [nil, ActionSettings(frameRate: try RationalRate(24))] {
            var scene = Scene()
            scene.add(.cube(size: .one), .init(), at: at(0, 3, 0))
            var clip = AnimationClip(name: "Keys", endFrame: 24, tracks: [])
            clip.action = action
            scene.use(clip)
            let bake = try PhysicsRun.bake(scene.doc)
            var doc = try DocumentReducer.apply(command: .setPhysicsResult(bake), to: scene.doc, selection: SelectionState()).get().snapshot
            XCTAssertEqual(PhysicsRun.status(of: doc), .current)
            var marked = action ?? ActionSettings()
            marked.markers = [ActionMarker(name: "Hit", tick: 5)]
            doc.clips[clip.id]?.action = marked
            XCTAssertEqual(PhysicsRun.status(of: doc), .current)
            // Taking it away again leaves an empty action.
            marked.markers = []
            doc.clips[clip.id]?.action = marked
            XCTAssertEqual(PhysicsRun.status(of: doc), .current)
            marked.frameRate = try RationalRate(25)
            doc.clips[clip.id]?.action = marked
            XCTAssertEqual(PhysicsRun.status(of: doc), .outOfDate)
        }
    }

    func testFieldsAndStrengthMakeAResultOutOfDate() throws {
        var scene = Scene(calm)
        let id = scene.add(.cube()), field = scene.add(nil, at: at(0, 9, 0), force: .init())
        scene.doc = try DocumentReducer.apply(command: .shatter(Shatter.result(scene.doc, object: id, settings: .init(pieces: 4))), to: scene.doc, selection: SelectionState()).get().snapshot
        func digest(_ change: (inout DocumentSnapshot) -> Void) throws -> String {
            var doc = scene.doc
            change(&doc)
            return try PhysicsSetup(doc, sourceClipID: nil).digest()
        }
        let first = try digest { _ in }
        XCTAssertEqual(first, try digest { $0.objects[field]?.name = "Fan" })
        XCTAssertNotEqual(first, try digest { $0.objects[field]?.forceField?.strength = 6 })
        XCTAssertNotEqual(first, try digest { $0.objects[field]?.transform.translation.x = 1 })
        XCTAssertNotEqual(first, try digest { $0.objects[field]?.forceField = nil })
        XCTAssertNotEqual(first, try digest { $0.shatterGroups[0].strength = 1 })
        XCTAssertNotEqual(first, try digest { $0.shatterGroups[0].bonds.removeLast() })
        // Switched off, a field is no part of it.
        XCTAssertEqual(try digest { $0.objects[field]?.forceField?.strength = 0 }, try digest { $0.objects[field]?.forceField = nil })
    }

    // MARK: Bonds

    /// A shattered block with its middle at `height`. It weighs as much as water, and its bonds take the plain strength
    /// without the factor for its size, because these tests check newtons per square metre.
    private func block(_ size: SIMD3<Double> = [1, 1, 1], pieces: Int = 24, height: Double, strength: Double = 10_000, end: Int, isWaiting: Bool = true,
                       mesh: MeshHandle? = nil, seed: UInt64 = 1) throws -> (Scene, [ObjectID]) {
        var scene = Scene(.init(endFrame: end))
        let id = scene.add(mesh ?? .cube(size: size), at: at(0, height, 0)), volume = scene.doc.meshes.values.first!.signedVolume
        var result = try Shatter.result(scene.doc, object: id, settings: .init(pieces: pieces, seed: seed, strength: strength, mass: 1000 * volume))
        result.group?.sizeFactor = nil
        scene.doc = try DocumentReducer.apply(command: .shatter(result), to: scene.doc, selection: SelectionState()).get().snapshot
        if !isWaiting { for piece in result.pieces { scene.doc.objects[piece.id]?.physics?.startsAsleep = false } }
        return (scene, result.pieces.map(\.id))
    }

    /// How far the distances between pieces changed at most.
    private func distortion(_ bake: PhysicsBake, _ ids: [ObjectID], _ frame: Int) throws -> Double {
        let a = try ids.map { try place(bake, $0, 0) }, b = try ids.map { try place(bake, $0, frame) }
        var most = 0.0
        for i in ids.indices { for j in 0..<i { most = max(most, abs(simd_distance(a[i], a[j]) - simd_distance(b[i], b[j]))) } }
        return most
    }

    func testPiecesHoldStillUntilSomethingHitsThem() throws {
        var (scene, ids) = try block(height: 3, end: 36)
        let untouched = try PhysicsRun.bake(scene.doc)
        // Even in the air.
        for id in ids { XCTAssertLessThan(simd_distance(try place(untouched, id, 36), try place(untouched, id, 0)), 1e-12) }
        // The ball gets there after about ten frames.
        scene.add(.uvSphere(radius: 0.25, segments: 16, rings: 10), .init(mass: 60, linearDamping: 0, velocity: [12, 2, 0]), at: at(-5.2, 3, 0))
        let hit = try PhysicsRun.bake(scene.doc)
        XCTAssertLessThan(try distortion(hit, ids, 6), 1e-9)
        XCTAssertGreaterThan(try distortion(hit, ids, 36), 0.5)
    }

    func testBondedPiecesFallAsOne() throws {
        let (scene, ids) = try block(height: 4, strength: 1e9, end: 48, isWaiting: false)
        let bake = try PhysicsRun.bake(scene.doc)
        for frame in [12, 24, 48] { XCTAssertLessThan(try distortion(bake, ids, frame), 0.02, "\(frame)") }
        XCTAssertLessThan(try ids.map { try place(bake, $0, 48).y }.max()!, 1.3)
        let fallen = try place(bake, ids[0], 12).y - place(bake, ids[0], 0).y
        XCTAssertEqual(fallen, -9.81 / 8, accuracy: 0.05)
    }

    func testStrengthDecidesWhetherALandingBreaksIt() throws {
        func spread(_ strength: Double) throws -> Double {
            let (scene, ids) = try block(height: 3, strength: strength, end: 48, isWaiting: false)
            return try distortion(PhysicsRun.bake(scene.doc), ids, 48)
        }
        let weak = try spread(1000), strong = try spread(1e8)
        XCTAssertGreaterThan(weak, 0.2)
        XCTAssertLessThan(strong, 0.02)
    }

    func testBreakingRepeatsExactly() throws {
        var (scene, ids) = try block(height: 0.5, strength: 50_000, end: 24)
        scene.add(.uvSphere(radius: 0.25, segments: 16, rings: 10), .init(mass: 60, linearDamping: 0, velocity: [12, 0, 0]), at: at(-1, 0.5, 0))
        scene.add(nil, force: .init(kind: .turbulence, strength: 6))
        let one = try PhysicsRun.bake(scene.doc), two = try PhysicsRun.bake(scene.doc)
        XCTAssertGreaterThan(try distortion(one, ids, 24), 0.05)
        XCTAssertEqual(one.clip.tracks.map(\.keyframes), two.clip.tracks.map(\.keyframes))
        XCTAssertEqual(one.inputs, two.inputs)
    }

    func testABlowAtTheEndOfAStepIsNotLost() throws {
        // At 12 m/s and 192 steps a second the ball ends its eighth step exactly at the block, which still sleeps then.
        for speed in [11.0, 12, 13] {
            var (scene, ids) = try block(pieces: 30, height: 0.5, strength: 50_000, end: 48)
            scene.add(.uvSphere(radius: 0.2, segments: 16, rings: 10), .init(mass: 60, velocity: [speed, 0, 0]), at: at(-1.2, 0.6, 0))
            XCTAssertGreaterThan(try distortion(PhysicsRun.bake(scene.doc), ids, 48), 0.05, "\(speed)")
        }
    }

    func testATallColumnStandsUnderItsOwnWeight() throws {
        // Four metres press on the foot with 40 kPa.
        for seed in 1...3 {
            let (scene, ids) = try block([0.6, 4, 0.6], pieces: 30, height: 2, strength: ShatterGroup.defaultStrength, end: 36, isWaiting: false, seed: UInt64(seed))
            XCTAssertLessThan(try distortion(PhysicsRun.bake(scene.doc), ids, 36), 0.02, "\(seed)")
        }
    }

    func testBondsCarryTheWeightAboveThem() throws {
        let (scene, _) = try block([0.6, 4, 0.6], pieces: 30, height: 2, strength: 1e9, end: 36, isWaiting: false)
        for rate in [96.0, 192, 384] {
            let runner = try PhysicsRunner(PhysicsSetup(scene.doc, sourceClipID: nil))
            var bodies = runner.solids.map {
                PhysicsBody(object: $0.id, collider: $0.collider, inverseMass: 1 / $0.settings.mass, friction: 0.5, bounce: 0, linearDamping: 0, angularDamping: 0, groups: 1, startsAsleep: false)
            }
            bodies.append(PhysicsBody(object: nil, collider: PhysicsColliders.ground(height: 0), inverseMass: 0, friction: 0.5, bounce: 0, linearDamping: 0, angularDamping: 0, groups: .max, startsAsleep: false))
            var world = try RigidWorld(bodies: bodies, states: runner.states, joints: runner.joints, gravity: [0, -9.81, 0], wind: .zero, iterations: 8)
            // Pieces above these heights do not reach the ground, so the bonds across carry everything.
            var carried = [1.0: 0.0, 2: 0, 3: 0], weight = carried, area = carried, worst = carried
            let steps = Int(rate / 4)
            for step in 0..<steps {
                try world.step(1 / rate)
                guard step >= steps / 2 else { continue }
                func isAbove(_ body: Int, _ level: Double) -> Bool { world.states[body].pose.position.y > level }
                for level in carried.keys {
                    for (index, body) in world.bodies.enumerated() where body.inverseMass > 0 && isAbove(index, level) { weight[level]! += 9.81 / body.inverseMass }
                    var across = 0.0
                    for joint in world.joints where isAbove(joint.first, level) != isAbove(joint.second!, level) {
                        carried[level]! += joint.reaction.y * rate * (isAbove(joint.second!, level) ? 1 : -1)
                        across += joint.bond!
                        worst[level]! = max(worst[level]!, joint.load(world.states) * rate / joint.bond!)
                    }
                    area[level] = across
                }
            }
            let count = Double(steps - steps / 2)
            for level in carried.keys {
                XCTAssertEqual(carried[level]! / weight[level]!, 1, accuracy: 0.02, "\(rate) \(level)")
                XCTAssertLessThan(worst[level]!, 5 * weight[level]! / count / area[level]!, "\(rate) \(level)")
            }
        }
    }

    func testBreakingThrowsNothingAround() throws {
        // Hulls of the pieces of a ring and of a hollow ball overlap. With no strength at all, the first touch frees every one of them.
        let ring = MeshHandle.torus(majorRadius: 1, minorRadius: 0.3, majorSegments: 40, minorSegments: 14)
        for (name, mesh, height) in [("ring", ring, 1.5), ("block", MeshHandle.cube(size: [1, 1, 1]), 1.5)] {
            let (scene, ids) = try block(pieces: 40, height: height, strength: 0, end: 30, isWaiting: false, mesh: mesh)
            let bake = try PhysicsRun.bake(scene.doc)
            for id in ids {
                let start = try place(bake, id, 0)
                for frame in stride(from: 2, through: 10, by: 2) {
                    let now = try place(bake, id, frame), t = Double(frame) / 24
                    // They land after frame 10. Until then they only fall.
                    XCTAssertLessThan(simd_distance(now, start - [0, 9.81 / 2 * t * t, 0]), 0.12, "\(name) at \(frame)")
                }
                // Nothing leaves the heap faster than it fell.
                XCTAssertLessThan(try place(bake, id, 30).y, start.y, name)
            }
        }
    }

    func testAPieceTurnedIntoAnObstacleHoldsTheOthers() throws {
        var (scene, ids) = try block(height: 3, strength: 1e9, end: 24, isWaiting: false)
        scene.doc.objects[ids[0]]?.physics?.kind = .obstacle
        let bake = try PhysicsRun.bake(scene.doc)
        ids.removeFirst()
        for id in ids { XCTAssertLessThan(simd_distance(try place(bake, id, 24), try place(bake, id, 0)), 0.03) }
    }
}
