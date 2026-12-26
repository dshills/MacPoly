@testable import PolyCore
@testable import PolyEvaluation
import XCTest
import simd

final class EightBoneBendingTests: XCTestCase {
    private func matrices(_ n: Int) -> [simd_double4x4] {
        (0..<n).map { i in
            let t = Double(i)
            return Transform(translation: [0.1 * sin(t), 0.02 * t, 0.1 * cos(t)], rotation: Quatd(axis: simd_normalize([1, sin(t), 0.5]), angleDegrees: 12 * t - 40), scale: [1, 1, 1]).matrix
        }
    }

    /// The loop as it was before points could follow more than four bones.
    private static func before(_ point: SIMD3<Double>, _ influence: VertexSkinInfluence, _ skinMatrices: [simd_double4x4]) -> SIMD3<Double> {
        let p4 = SIMD4<Double>(point.x, point.y, point.z, 1.0)
        var accum = SIMD3<Double>.zero
        var totalW = 0.0
        let count = skinMatrices.count

        for k in 0..<4 {
            let w = Double(influence.weights[k])
            guard w > 1e-7 else { continue }
            let jIdx = Int(influence.jointIndices[k])
            guard jIdx >= 0 && jIdx < count else { continue }
            let tp = skinMatrices[jIdx] * p4
            accum += SIMD3<Double>(tp.x, tp.y, tp.z) * w
            totalW += w
        }

        if totalW > 1e-7 {
            let res = accum / totalW
            return res.isFinite ? res : point
        }
        return point
    }

    func testEightBonesMoveAPointAsTheirSharesSay() throws {
        let skin = matrices(12), p = SIMD3<Double>(0.3, 1.2, -0.4)
        let point = try XCTUnwrap(VertexSkinInfluence(shares: (0..<8).map { (UInt16($0 + 2), Float($0 % 3 + 1)) }, limit: 8))
        let wanted = point.shares.reduce(SIMD3<Double>.zero) { $0 + skin[Int($1.bone)].transformPoint(p) * Double($1.share) } / point.shares.reduce(0) { $0 + Double($1.share) }
        let moved = SkinningEvaluator.applyLBS(point: p, influence: point, skinMatrices: skin)
        XCTAssertEqual(simd_distance(moved, wanted), 0, accuracy: 1e-14)
        XCTAssertGreaterThan(simd_distance(moved, SkinningEvaluator.applyLBS(point: p, influence: point.four, skinMatrices: skin)), 1e-3, "The last four bones count.")
    }

    /// Through the whole evaluation, with both ways of bending. Eight bones that move alike carry the skin without changing its shape.
    func testAFigureBendsWithEightBones() throws {
        let mesh = MeshHandle.cube()
        var rig = SkeletonResource(name: "Rig", joints: (0..<8).map { JointNode(name: "Bone \($0)", restLocalTransform: Transform(translation: [0, 0.1 * Double($0), 0], rotation: .identity, scale: [1, 1, 1])) })
        rig.recomputeInverseBindMatrices()
        let point = try XCTUnwrap(VertexSkinInfluence(shares: (0..<8).map { (UInt16($0), 1) }, limit: 8))
        for joint in rig.joints {
            rig.poseOverrides[joint.id] = Transform(translation: joint.restLocalTransform.translation + [2, 0, 0], rotation: .identity, scale: [1, 1, 1])
        }
        for dual in [false, true] {
            let binding = MeshSkinBinding(skeletonID: rig.id, vertexWeights: Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, point) }), useDualQuaternion: dual)
            let bones = SkinningEvaluator.evaluateSkeleton(rig), moved = SkinningEvaluator.deformForEvaluation(baseMesh: mesh, meshWorldMatrix: matrix_identity_double4x4, shapeKeys: [],
                skinBinding: binding, evaluatedSkeleton: bones, pose: EvaluatedPose(), skeleton: rig).mesh
            for (a, b) in zip(moved.vertices, mesh.vertices) { XCTAssertEqual(simd_distance(SIMD3(pgVec3d: a.position), SIMD3(pgVec3d: b.position) + [2, 0, 0]), 0, accuracy: 1e-6, "dual \(dual)") }
        }
    }

    /// The four weaker bones turn, the stronger ones rest. Dual quaternions must see the turn, and lie near the plain mix for a small one.
    func testDualQuaternionsUseTheSecondHalf() throws {
        let mesh = MeshHandle.cube()
        var rig = SkeletonResource(name: "Rig", joints: (0..<8).map { JointNode(name: "Bone \($0)") })
        rig.recomputeInverseBindMatrices()
        let point = try XCTUnwrap(VertexSkinInfluence(shares: (0..<8).map { (UInt16($0), $0 < 4 ? 1.5 : 1) }, limit: 8))
        for joint in rig.joints[4...] { rig.poseOverrides[joint.id] = Transform(translation: .zero, rotation: Quatd(axis: [0, 1, 0], angleDegrees: 10), scale: [1, 1, 1]) }
        let bones = SkinningEvaluator.evaluateSkeleton(rig)
        func bent(_ point: VertexSkinInfluence, dual: Bool) -> [SIMD3<Double>] {
            let binding = MeshSkinBinding(skeletonID: rig.id, vertexWeights: Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, point) }), useDualQuaternion: dual)
            let moved = SkinningEvaluator.deformForEvaluation(baseMesh: mesh, meshWorldMatrix: matrix_identity_double4x4, shapeKeys: [], skinBinding: binding, evaluatedSkeleton: bones,
                                                        pose: EvaluatedPose(), skeleton: rig).mesh
            // The vertex buffer borrows its storage from the deformed mesh.
            return withExtendedLifetime(moved) { moved.vertices.map { SIMD3(pgVec3d: $0.position) } }
        }
        let whole = bent(point, dual: true), four = bent(point.four, dual: true), plain = bent(point, dual: false)
        for i in whole.indices {
            XCTAssertGreaterThan(simd_distance(whole[i], four[i]), 0.02)
            XCTAssertEqual(simd_distance(whole[i], plain[i]), 0, accuracy: 0.01)
        }
    }

    /// Characters with four bones bend to the same bits as before, and as fast. Processor time, middle of several rounds, turn by turn with the old loop.
    func testFourBonesBendToTheSameBitsAndAsFast() throws {
        let count = 60_000, skin = matrices(60)
        var random = SystemRandomNumberGenerator()
        let points = (0..<count).map { _ in SIMD3<Double>(.random(in: -1...1, using: &random), .random(in: 0...2, using: &random), .random(in: -1...1, using: &random)) }
        let weights = (0..<count).map { _ in
            VertexSkinInfluence(jointIndices: [.random(in: 0..<60, using: &random), .random(in: 0..<60, using: &random), .random(in: 0..<60, using: &random), .random(in: 0..<60, using: &random)],
                                weights: [.random(in: 0.1...1, using: &random), .random(in: 0...1, using: &random), .random(in: 0...0.5, using: &random), .random(in: 0...0.2, using: &random)])
        }
        XCTAssertFalse(weights.contains(where: \.usesMore))
        func time(_ body: () -> Void) -> Double {
            let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            body()
            return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e6
        }
        var new = points, old = points, now = [Double](), then = [Double]()
        for round in 0..<11 {
            let runNew = { now.append(time { for i in 0..<count { new[i] = SkinningEvaluator.applyLBS(point: points[i], influence: weights[i], skinMatrices: skin) } }) }
            let runOld = { then.append(time { for i in 0..<count { old[i] = Self.before(points[i], weights[i], skin) } }) }
            if round % 2 == 0 { runNew(); runOld() } else { runOld(); runNew() }
        }
        XCTAssertEqual(new, old)
        let a = now.sorted()[5], b = then.sorted()[5]
        print(String(format: "Bending %d points with four bones: %.2f ms, before %.2f ms (%+.1f %%)", count, a, b, (a / b - 1) * 100))
        XCTAssertLessThan(a, b * 1.1, "Points with four bones must not pay for the others.")
    }
}
