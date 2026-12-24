import XCTest
import simd
import PolyCore
@testable import PolyEvaluation

final class RigFixEvaluationTests: XCTestCase {
    private func limited(_ turn: Quatd, _ low: SIMD3<Double>, _ high: SIMD3<Double>, rest: Quatd = .identity) throws -> Quatd {
        var rig = SkeletonResource.makeTwoBoneRig()
        rig.rigAuthoring = RigAuthoring(mode: .pose)
        rig.joints[0].restLocalTransform.rotation = rest
        rig.recomputeInverseBindMatrices()
        var pose = rig.joints[0].restLocalTransform
        pose.rotation = rest * turn
        rig.poseOverrides[rig.joints[0].id] = pose
        try rig.setRelations([.init(name: "Stop", jointID: rig.joints[0].id, kind: .limitRotation(minDegrees: low, maxDegrees: high))])
        let world = try XCTUnwrap(SkinningEvaluator.checkedSkeleton(rig, pose: .init(), objectWorldMatrices: [:]).jointWorldMatrices[rig.joints[0].id])
        return rest.inverse * SkinningEvaluator.extractRotation(world)
    }

    private func assertSame(_ a: Quatd, _ b: Quatd, _ text: String, line: UInt = #line) {
        XCTAssertLessThan(a.angularDistanceRadians(to: b) * 180 / .pi, 1e-4, text, line: line)
    }

    func testLimitRotationPastNinetyDegreesOnEachAxis() throws {
        let tilt = Quatd(axis: simd_normalize([1, 2, 3]), angleDegrees: 40)
        for rest in [Quatd.identity, tilt] {
            for axis in 0..<3 {
                for degrees in stride(from: -175.0, through: 175, by: 5) {
                    var turn = SIMD3<Double>.zero, wanted = SIMD3<Double>.zero
                    turn[axis] = degrees
                    wanted[axis] = min(45, max(-45, degrees))
                    assertSame(try limited(.fromEulerXYZDegrees(turn), [-45, -45, -45], [45, 45, 45], rest: rest), .fromEulerXYZDegrees(wanted), "axis \(axis) at \(degrees)")
                }
            }
        }
    }

    func testLimitRotationOfCombinedTurns() throws {
        let turns: [(SIMD3<Double>, SIMD3<Double>)] = [
            ([20, 120, 10], [20, 45, 10]), ([-30, -130, 60], [-30, -45, 45]), ([100, 20, -10], [45, 20, -10]),
            ([10, 95, -20], [10, 45, -20]), ([60, 30, 70], [45, 30, 45])]
        for (turn, wanted) in turns {
            assertSame(try limited(.fromEulerXYZDegrees(turn), [-45, -45, -45], [45, 45, 45]), .fromEulerXYZDegrees(wanted), "\(turn)")
        }
        // Only the twist is limited. The other axes stay free.
        assertSame(try limited(.fromEulerXYZDegrees([20, 150, 30]), [-180, -90, -180], [180, 100, 180]), .fromEulerXYZDegrees([20, 100, 30]), "free axes")
        assertSame(try limited(.fromEulerXYZDegrees([0, 150, 0]), [-180, -45, -180], [180, 45, 180]), .fromEulerXYZDegrees([0, 45, 0]), "twist only")
    }

    func testLimitRotationLeavesAllowedTurnsAlone() throws {
        for (turn, low, high) in [(SIMD3(0.0, 120, 0), SIMD3(-10.0, 90, -10), SIMD3(10.0, 150, 10)), ([0, 170, 0], [0, -180, 0], [0, 180, 0]),
                                  ([170, 0, 0], [-180, -10, -10], [180, 10, 10])] {
            assertSame(try limited(.fromEulerXYZDegrees(turn), low, high), .fromEulerXYZDegrees(turn), "\(turn)")
        }
    }

    // MARK: - Bake

    private func constrained(_ target: Transform, channel: BoneConstraint.Channel = .transform) throws -> (DocumentSnapshot, SkeletonResource, AnimationClip) {
        var doc = DocumentSnapshot.makeEmpty(), rig = SkeletonResource.makeTwoBoneRig()
        rig.rigAuthoring = RigAuthoring(mode: .pose, constraints: [BoneConstraint(jointID: rig.joints[1].id, channel: channel, space: .local, target: target, influence: 0.5)])
        doc.skeletons[rig.id] = rig
        var clip = AnimationClip(name: "Old", fps: 24, startFrame: 3, endFrame: 9)
        clip.tracks = [.init(target: .jointRotation(rig.id, rig.joints[0].id), keyframes: [
            .init(tick: clip.tick(atFrame: 3), value: .quat(.identity)), .init(tick: clip.tick(atFrame: 9), value: .quat(.init(axis: [0, 0, 1], angleDegrees: 50)))])]
        doc.clips[clip.id] = clip
        return (doc, rig, clip)
    }

    func testBakeAddsNoScaleWhereNothingChangesSize() throws {
        let (doc, _, clip) = try constrained(Transform(rotation: .init(axis: [1, 0, 0], angleDegrees: 30)))
        let baked = try AnimationEvaluator.bakedAction(snapshot: doc, clipID: clip.id)
        XCTAssertFalse(baked.tracks.isEmpty)
        XCTAssertFalse(baked.tracks.contains { if case .jointScale = $0.target { return true }; return false })
    }

    func testBakeKeepsRealScaleFromTheFirstFrame() throws {
        let (doc, rig, clip) = try constrained(Transform(scale: [1, 3, 1]))
        let baked = try AnimationEvaluator.bakedAction(snapshot: doc, clipID: clip.id)
        let track = try XCTUnwrap(baked.tracks.first { $0.target == .jointScale(rig.id, rig.joints[1].id) })
        XCTAssertEqual(track.keyframes.count, 7)
        for key in track.keyframes { guard case .vec3(let v) = key.value else { return XCTFail() }; XCTAssertEqual(v.y, 2, accuracy: 1e-6) }

        // A size that starts at rest and changes later still has a key on every frame.
        var (late, keyed, motion) = try constrained(.identity)
        motion.tracks.append(.init(target: .jointScale(keyed.id, keyed.joints[0].id), keyframes: [
            .init(tick: motion.tick(atFrame: 6), value: .vec3([1, 1, 1])), .init(tick: motion.tick(atFrame: 9), value: .vec3([1, 4, 1]))]))
        late.clips[motion.id] = motion
        let result = try XCTUnwrap(AnimationEvaluator.bakedAction(snapshot: late, clipID: motion.id).tracks.first { $0.target == .jointScale(keyed.id, keyed.joints[0].id) })
        XCTAssertEqual(result.keyframes.map(\.tick), (3...9).map { motion.tick(atFrame: $0) })
        let sizes = result.keyframes.compactMap { key -> Double? in if case .vec3(let v) = key.value { return v.y }; return nil }
        for (a, b) in zip(sizes, [1, 1, 1, 1, 2, 3, 4.0]) { XCTAssertEqual(a, b, accuracy: 1e-6) }
    }
}
