import XCTest
import simd
@testable import PolyCore
@testable import PolyEvaluation

final class HeelHeightTests: XCTestCase {
    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }

    /// The lowest point of the feet in each pose, and where the wrists are from the hips, as the app shows the clip.
    private func look(_ scene: DocumentSnapshot, _ id: ObjectID, _ clip: ClipID) throws -> (soles: [Double], wrists: [SIMD3<Double>]) {
        let data = try XCTUnwrap(scene.objects[id]?.kind.meshData), skin = try XCTUnwrap(data.skinBinding), rig = try XCTUnwrap(scene.skeletons[skin.skeletonID]), mesh = try XCTUnwrap(scene.meshes[data.meshID])
        let motion = try SkeletonMotion(XCTUnwrap(scene.clips[clip]), of: rig.id, in: scene, loops: false), seen = scene.matrix(of: id, asSeenBy: rig)
        let feet = Set(rig.joints.indices.filter { rig.joints[$0].name.hasPrefix("Foot") || rig.joints[$0].name.hasPrefix("Toes") })
        let points = mesh.vertices.compactMap { vertex -> (SIMD3<Double>, VertexSkinInfluence)? in
            guard let pull = skin.vertexWeights[vertex.id], (0..<4).contains(where: { pull.weights[$0] > 0.3 && feet.contains(Int(pull.jointIndices[$0])) }) else { return nil }
            return (seen.transformPoint(SIMD3(pgVec3d: vertex.position)), pull)
        }
        func bone(_ name: String) throws -> Int { try XCTUnwrap(rig.joints.firstIndex { $0.name == name }) }
        let hips = try bone("Hips"), hands = try [bone("Hand.L"), bone("Hand.R")]
        let soles = try motion.poses.map { pose in
            let moved = rig.joints.indices.map { Transform(translation: pose.places[$0], rotation: pose.turns[$0]).matrix * rig.joints[$0].inverseBindMatrix }
            return try XCTUnwrap(points.map { p, pull in (0..<4).reduce(0.0) { $0 + (pull.weights[$1] > 0 ? Double(pull.weights[$1]) * moved[Int(pull.jointIndices[$1])].transformPoint(p).y : 0) } }.min())
        }
        return (soles, motion.poses.flatMap { pose in hands.map { pose.places[$0] - pose.places[hips] } })
    }

    /// A walk that a figure has already, and one that it gets from another, both stand on the heels.
    func testAWalkStaysOnTheFloorOnHeels() throws {
        let id = ObjectID(), body = CharacterBody(.hero), empty = DocumentSnapshot.makeEmpty()
        let flat = try run(empty.characterCommand(body, name: "Hero", objectID: id, moves: .init(moves: [.walk])).command, empty)
        let high = try run(flat.dressCommand([Garment(.boots, boot: .heeled)], on: id).command, flat), walk = try XCTUnwrap(flat.clips.keys.first), limit = body.height * 0.003
        XCTAssertGreaterThan(try high.heelHeight(of: id).height, body.height * 0.01)
        let before = try look(flat, id, walk), after = try look(high, id, walk)
        for (a, b) in zip(before.soles, after.soles) { XCTAssertEqual(a, b, accuracy: limit) }
        for (a, b) in zip(before.wrists, after.wrists) { XCTAssertLessThan(simd_distance(a, b), limit) }

        let giver = ObjectID(), both = try run(high.characterCommand(CharacterBody(.stocky), name: "Giver", objectID: giver, at: [3, 0, 0], moves: .init(moves: [.walk])).command, high)
        let source = try XCTUnwrap(both.objects[giver]?.kind.meshData?.skinBinding?.skeletonID), target = try XCTUnwrap(both.objects[id]?.kind.meshData?.skinBinding?.skeletonID)
        let clip = try XCTUnwrap(both.clips.values.first { $0.name == "Giver Walk" })
        let taken = try both.bringMove(SkeletonMotion(clip, of: source, in: both), to: target, name: "Taken")
        XCTAssertEqual(taken.findings.map(\.message), [])
        let done = try run(taken.command, both)
        for sole in try look(done, id, XCTUnwrap(done.clips.values.first { $0.name == "Taken" }).id).soles { XCTAssertEqual(sole, 0, accuracy: limit) }
    }

    /// While a foot is on the ground, a heeled boot neither sinks in nor drags: not while it rolls over the heel, not flat, and not over the ball.
    /// Measured in every frame of a walk that is made on heels.
    func testHeeledBootsRollOverTheGround() throws {
        let bodies = [CharacterBody(.hero), CharacterBody(.hero, detail: .medium), CharacterBody(.tall, detail: .medium), CharacterBody(.small, detail: .medium), CharacterBody(.stocky), CharacterBody(.realistic, detail: .medium)]
        for body in bodies {
            let id = ObjectID(), empty = DocumentSnapshot.makeEmpty(), limit = body.height * 0.001
            let bare = try run(empty.characterCommand(body, name: "Hero", objectID: id, moves: .init(moves: [])).command, empty)
            let made = try bare.dressCommand([Garment(.boots, boot: .heeled)], on: id)
            var scene = try run(made.command, bare)
            let rig = try XCTUnwrap(scene.skeletons.values.first), human = try HumanBones(rig), size = BodyMeasure(human, in: scene), walk = try human.motion(.walk, size: size)
            let clip = AnimationClip(name: "Walk", fps: walk.fps, startFrame: 0, endFrame: 0)
            scene = try run(scene.poseKeysCommand(PoseKeys(poses: walk.poses, isSmooth: true, loopFrame: walk.frames), skeletonID: rig.id, clip: clip, label: "Walk"), scene)
            let boots = made.pieces[0].id, data = try XCTUnwrap(scene.objects[boots]?.kind.meshData), mesh = try XCTUnwrap(scene.meshes[data.meshID]), pulls = try XCTUnwrap(data.skinBinding).vertexWeights
            let world = scene.matrix(of: boots, asSeenBy: rig)
            for (side, start) in [(1.0, 0.0), (-1.0, 0.5)] {
                let motion = try SkeletonMotion(XCTUnwrap(scene.clips[clip.id]), of: rig.id, in: scene, loops: false), frames = walk.frames, step = walk.speed / Double(walk.fps)
                XCTAssertGreaterThanOrEqual(motion.poses.count, frames)
                let sole = try mesh.vertices.map { (place: world.transformPoint(SIMD3(pgVec3d: $0.position)), pull: try XCTUnwrap(pulls[$0.id])) }.filter { $0.place.x * side > 0 && $0.place.y < size.floor + body.height * 0.02 }
                func places(_ frame: Int) -> [SIMD3<Double>] {
                    let pose = motion.poses[(frame + Int(start * Double(frames))) % frames], moved = rig.joints.indices.map { Transform(translation: pose.places[$0], rotation: pose.turns[$0]).matrix * rig.joints[$0].inverseBindMatrix }
                    return sole.map { point in point.pull.shares.reduce(SIMD3<Double>.zero) { $0 + moved[Int($1.bone)].transformPoint(point.place) * Double($1.share) } }
                }
                // From where the heel lands to where the toes leave, at 0.6 of the loop.
                let seen = (0...Int(0.6 * Double(frames))).map(places)
                for (phase, from, to) in [("heel", 0.0, 0.10), ("flat", 0.10, 0.34), ("ball", 0.34, 0.60)] {
                    let name = "\(body.height) m \(body.detail) \(side) \(phase)", span = seen.indices.filter { (from...to).contains(Double($0) / Double(frames)) }
                    for frame in span {
                        let low = try XCTUnwrap(seen[frame].map(\.y).min()) - size.floor
                        XCTAssertGreaterThan(low, -limit, "\(name) \(frame) sinks")
                        // The square heel of a simple figure lands a little early.
                        XCTAssertLessThan(low, limit * 2, "\(name) \(frame) floats")
                    }
                    // Each place on the sole passes back with the ground for as long as it touches.
                    var most = 0.0
                    for i in sole.indices {
                        var slip = 0.0
                        for (a, b) in zip(span, span.dropFirst()) {
                            guard seen[a][i].y < size.floor + limit * 0.3, seen[b][i].y < size.floor + limit * 0.3 else { slip = 0; continue }
                            slip += seen[b][i].z - seen[a][i].z + step
                            most = max(most, abs(slip))
                        }
                    }
                    XCTAssertLessThan(most, limit, name)
                }
            }
        }
    }

    /// A pose that was saved on flat feet turns the feet the same way on heels.
    func testASavedPoseFitsAfterwards() throws {
        let id = ObjectID(), empty = DocumentSnapshot.makeEmpty()
        var flat = try run(empty.characterCommand(CharacterBody(.hero), name: "Hero", objectID: id, moves: .init(moves: [])).command, empty)
        let rigID = try XCTUnwrap(flat.skeletons.keys.first)
        var rig = try XCTUnwrap(flat.skeletons[rigID])
        let foot = try XCTUnwrap(rig.joints.first { $0.name == "Foot.L" }), toes = try XCTUnwrap(rig.joints.first { $0.name == "Toes.L" })
        var bent = foot.restLocalTransform
        bent.rotation = bent.rotation * Quatd(axis: [0, 0, 1], angleDegrees: 25) * Quatd(axis: [1, 0, 0], angleDegrees: 10)
        rig.poseOverrides[foot.id] = bent
        let pose = try rig.capturePose(name: "Bent")
        rig.poseOverrides = [:]
        flat = try run(.updateSkeleton(skeleton: rig), flat)
        func toesTurn(_ scene: DocumentSnapshot) throws -> Quatd {
            var rig = try XCTUnwrap(scene.skeletons[rigID])
            try rig.applyPose(pose)
            rig.ikConstraints = []
            let world = try XCTUnwrap(SkinningEvaluator.evaluateSkeleton(rig, inOwnSpace: true).jointWorldMatrices[toes.id]), rest = try XCTUnwrap(rig.restWorldMatrices()[toes.id])
            return SkinningEvaluator.extractRotation(world) * SkinningEvaluator.extractRotation(rest).inverse
        }
        let high = try run(flat.dressCommand([Garment(.boots, boot: .heeled)], on: id).command, flat)
        XCTAssertLessThan(try toesTurn(flat).angularDistanceRadians(to: toesTurn(high)), 0.001)
        XCTAssertGreaterThan(try toesTurn(high).angularDistanceRadians(to: .identity), 0.3)
    }
}
