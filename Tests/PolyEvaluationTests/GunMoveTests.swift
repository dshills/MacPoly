import XCTest
import simd
@testable import PolyCore
@testable import PolyEvaluation

/// Moves with a rifle and a pistol: the hands stay on the gun, and its parts move with them.
final class GunMoveTests: XCTestCase {
    private let moves = HumanMove.allCases.filter { $0.gun != nil }

    private func figure(_ build: CharacterBody.Build) throws -> (scene: DocumentSnapshot, rig: SkeletonResource, body: HumanBones, size: BodyMeasure) {
        let empty = DocumentSnapshot.makeEmpty(), command = try empty.characterCommand(CharacterBody(build), name: "Hero", moves: .init(moves: []))
        let scene = try DocumentReducer.apply(command: command.command, to: empty, selection: .init()).get().snapshot
        let rig = try XCTUnwrap(scene.skeletons[command.skeletonID]), body = try HumanBones(rig)
        return (scene, rig, body, BodyMeasure(body, in: scene))
    }

    /// Where both hands are, as the gun sees them, and how far the trigger wrist bends.
    private func hands(_ change: PoseChange, _ f: (scene: DocumentSnapshot, rig: SkeletonResource, body: HumanBones, size: BodyMeasure)) throws -> (left: SIMD3<Double>, wrist: Double, barrel: SIMD3<Double>) {
        var rig = f.rig.applying(change)
        for i in rig.ikConstraints.indices { rig.ikConstraints[i].weight = 0 }
        let now = SkinningEvaluator.evaluateSkeleton(rig).jointWorldMatrices, rest = f.rig.restWorldMatrices()
        func carry(_ bone: JointID) throws -> simd_double4x4 { try XCTUnwrap(now[bone]) * XCTUnwrap(rest[bone]).inverse }
        let own = try f.body.handle(f.size), other = try f.body.handle(f.size, isLeft: true), hold = try carry(f.body.right.hand)
        let up = simd_normalize(hold.transformDirection(own.blade)), way = simd_normalize(hold.transformDirection(own.fingers))
        let off = try carry(f.body.left.hand).transformPoint(other.place) - hold.transformPoint(own.place)
        let arm = simd_normalize(try XCTUnwrap(now[f.body.right.hand]).transformPoint(.zero) - XCTUnwrap(now[f.body.right.forearm]).transformPoint(.zero))
        return ([simd_dot(off, simd_cross(up, way)), simd_dot(off, up), simd_dot(off, way)], acos(min(1, simd_dot(arm, way))) * 180 / .pi, way)
    }

    func testTheHandsStayOnTheGun() throws {
        for build in CharacterBody.Build.allCases {
            let f = try figure(build)
            for move in moves { for style in HumanMove.Style.allCases {
                let motion = try f.body.motion(move, style: style, size: f.size), gun = try XCTUnwrap(move.gun), at = gun.measure(f.size)
                XCTAssertEqual(motion.gun.count, motion.poses.count)
                for (index, pose) in motion.poses.enumerated() {
                    let now = try hands(pose.change, f), place = "\(build) \(style) \(move) frame \(pose.frame)"
                    XCTAssertLessThan(now.wrist, 75, place)
                    if move == .rifleAim || move == .pistolAim { XCTAssertGreaterThan(now.barrel.z, 0.998, place) }
                    let isWorking = move == .rifleReload || move == .pistolReload
                    if !isWorking, move != .pistolRun { XCTAssertLessThan(simd_distance(now.left, at.support), f.size.arm * 0.03, place) }
                    // While the hand carries the magazine, the two do not drift apart.
                    let parts = motion.gun[index]
                    if parts.isHeld { XCTAssertLessThan(simd_distance(now.left, at.magazine + parts.magazine), f.size.arm * 0.09, place) }
                }
            } }
        }
    }

    func testPartsMoveAndComeHome() throws {
        let f = try figure(.hero)
        for move in moves {
            let motion = try f.body.motion(move, size: f.size), first = try XCTUnwrap(motion.gun.first), last = try XCTUnwrap(motion.gun.last), name = "\(move)"
            for parts in [first, last] { XCTAssertEqual(parts.bolt, 0, name); XCTAssertEqual(simd_length(parts.magazine), 0, name) }
            let bolt = motion.gun.map(\.bolt).max() ?? 0, far = motion.gun.map { simd_length($0.magazine) }.max() ?? 0
            XCTAssertEqual(bolt > 0.6, [.rifleFire, .pistolFire, .rifleReload, .pistolReload].contains(move), name)
            XCTAssertEqual(far > f.size.arm * 0.5, [.rifleReload, .pistolReload].contains(move), name)
            XCTAssertEqual(motion.hitFrame != nil, move == .rifleFire || move == .pistolFire, name)
            // Nothing jumps. The magazine moves no faster than a quick hand.
            for (a, b) in zip(motion.gun, motion.gun.dropFirst()) { XCTAssertLessThan(simd_distance(a.magazine, b.magazine), f.size.arm * 0.22, name) }
        }
    }

    /// One step makes the gun, ties it to the hand and writes the moves. The gun then stays in the fist in every clip.
    func testAGunInTheHand() throws {
        let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID()
        let made = try empty.characterCommand(CharacterBody(.hero, detail: .lowPoly), name: "Hero", objectID: hero, at: [2, 0, 1], turn: 70)
        var scene = try DocumentReducer.apply(command: made.command, to: empty, selection: .init()).get().snapshot
        scene = try DocumentReducer.apply(command: .setTransform(objectID: hero, transform: Transform(translation: [2, 0, 1], rotation: Quatd(axis: [0, 1, 0], angleDegrees: 70), scale: [1.5, 1.5, 1.5])), to: scene, selection: .init()).get().snapshot
        let count = scene.objects.count
        func give(_ gun: HumanGun, replaces: Bool = false) throws -> MadeGun {
            let one = try scene.gunCommand(GunRequest(gun, skeletonID: made.skeletonID, settings: .init(moves: gun.moves, replaces: replaces)), attach: { try BoneAttachmentMotion.command(for: $0, in: $1) })
            scene = try DocumentReducer.apply(command: one.command, to: scene, selection: .init()).get().snapshot
            return one
        }
        func isShown(_ id: ObjectID) -> Bool { scene.objects[id]?.viewportVisible == true && scene.objects[id]?.renderVisible == true }
        let rifle = try give(.rifle)
        XCTAssertTrue(rifle.isNew && rifle.hidden.isEmpty)
        XCTAssertEqual(scene.objects.count, count + 3)
        XCTAssertEqual(rifle.moves.count, 5)
        XCTAssertEqual(scene.objects[rifle.gunID]?.name, "Hero Rifle")
        XCTAssertEqual(scene.heldGuns(skeletonID: made.skeletonID).map(\.pieces), [rifle.pieces])

        let rig = try XCTUnwrap(scene.skeletons[made.skeletonID]), hand = try HumanBones(rig).right.hand
        for clip in scene.clips.values {
            var first: simd_double4x4?
            for frame in stride(from: clip.startFrame, through: clip.endFrame, by: 3) {
                let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, frame: frame).pose
                let plan = try ConstraintEvaluator.resolve(snapshot: scene, pose: pose, previous: nil)
                let solved = try SkinningEvaluator.checkedSkeleton(rig, pose: pose, objectWorldMatrices: plan.matrices, curves: scene.rigCurves)
                let inHand = try XCTUnwrap(solved.jointWorldMatrices[hand]).inverse * XCTUnwrap(plan.matrices[rifle.gunID])
                if let first { for c in 0..<4 { XCTAssertLessThan(simd_distance(inHand[c], first[c]), 1e-5, "\(clip.name) frame \(frame)") } } else { first = inHand }
            }
        }

        // The other gun takes its place, and coming back to the first one makes nothing new.
        let pistol = try give(.pistol)
        XCTAssertEqual(pistol.hidden, [rifle.gunID])
        XCTAssertTrue(isShown(pistol.gunID) && !isShown(rifle.gunID))
        let again = try give(.rifle, replaces: true)
        XCTAssertFalse(again.isNew)
        XCTAssertEqual(again.gunID, rifle.gunID)
        XCTAssertTrue(isShown(rifle.gunID) && !isShown(pistol.gunID))
        XCTAssertEqual(scene.objects.count, count + 6)
        XCTAssertEqual(scene.heldGuns(skeletonID: made.skeletonID).count, 2)
        // Moves made on their own also move the pieces of the gun that is there.
        let more = try scene.humanMovesCommand(.init(moves: [.rifleReload], replaces: true), skeletonID: made.skeletonID)
        let done = try DocumentReducer.apply(command: more.command, to: scene, selection: .init()).get().snapshot
        XCTAssertTrue(done.clips[more.moves[0].clipID]?.tracks.contains { $0.target == .objectTranslation(rifle.pieces.magazine!) } == true)
        XCTAssertThrowsError(try scene.gunCommand(GunRequest(.rifle, skeletonID: made.skeletonID, settings: .init(moves: [.walk])), attach: { try BoneAttachmentMotion.command(for: $0, in: $1) }))
    }

    /// A shot and a reload begin and end as aiming does, so that a game can join them.
    func testShotsJoinTheAim() throws {
        let f = try figure(.hero)
        for (aim, others) in [(HumanMove.rifleAim, [HumanMove.rifleFire, .rifleReload]), (.pistolAim, [.pistolFire, .pistolReload])] {
            let start = try hands(XCTUnwrap(f.body.motion(aim, size: f.size).poses.first).change, f)
            for move in others {
                let poses = try f.body.motion(move, size: f.size).poses
                for pose in [try XCTUnwrap(poses.first), try XCTUnwrap(poses.last)] {
                    let now = try hands(pose.change, f)
                    XCTAssertLessThan(simd_distance(now.barrel, start.barrel), 0.03, "\(move)")
                    XCTAssertLessThan(simd_distance(now.left, start.left), f.size.arm * 0.02, "\(move)")
                }
            }
        }
    }

    func testTheGunIsClosedAndItsPiecesGetKeys() throws {
        let f = try figure(.hero)
        for gun in HumanGun.allCases {
            var scene = f.scene, ids = [HumanGun.Piece: ObjectID]()
            for piece in HumanGun.Piece.allCases {
                let mesh = try gun.model(piece, f.size)
                struct Edge: Hashable { let a, b: UInt64 }
                var uses = [Edge: Int]()
                for face in mesh.faces { let c = (0..<Int(face.cornerCount)).map { mesh.corners[Int(face.cornerStart) + $0].vertexID }; for i in c.indices { let a = c[i], b = c[(i + 1) % c.count]; uses[Edge(a: min(a, b), b: max(a, b)), default: 0] += 1 } }
                XCTAssertTrue(uses.values.allSatisfy { $0 == 2 }, "\(gun) \(piece)")
                let object = SceneObject(name: "\(gun) \(piece)", collectionID: scene.rootCollectionID, parentID: piece == .body ? nil : ids[.body],
                                         transform: Transform(translation: gun.home(piece, f.size)), kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [])))
                ids[piece] = object.id
                scene = try DocumentReducer.apply(command: .addObject(object: object, mesh: mesh, meshName: object.name), to: scene, selection: .init()).get().snapshot
            }
            let bolt = try XCTUnwrap(ids[.bolt]), magazine = try XCTUnwrap(ids[.magazine]), pieces = GunObjects(gun, bolt: bolt, magazine: magazine)
            var settings = HumanMoveSettings(moves: moves.filter { $0.gun == gun })
            let made = try scene.humanMovesCommand(settings, skeletonID: f.rig.id, name: "Hero", gun: pieces)
            scene = try DocumentReducer.apply(command: made.command, to: scene, selection: .init()).get().snapshot
            let reload = try XCTUnwrap(made.moves.first { $0.motion.move == .rifleReload || $0.motion.move == .pistolReload }), home = gun.home(.magazine, f.size)
            for (index, parts) in reload.motion.gun.enumerated() {
                let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: reload.clipID, frame: index).pose
                let place = try XCTUnwrap(pose.objectTransforms[magazine]).translation
                XCTAssertEqual(simd_distance(place, home + parts.magazine), 0, accuracy: 1e-6, "\(gun) frame \(index)")
            }
            // The same clips can be made anew, because everything in them belongs to the move.
            settings.replaces = true
            XCTAssertNoThrow(try scene.humanMovesCommand(settings, skeletonID: f.rig.id, name: "Hero", gun: pieces))
        }
    }
}
