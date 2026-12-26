import XCTest
import PolyCore
import PolyEvaluation
import simd

final class VideoFootLockTests: XCTestCase {
    private func noisyStance() throws -> SkeletonMotion {
        let source = try CharacterBody(.realistic).make(name: "Source").skeleton
        let rest = SkeletonMotion.pose(source.restWorldMatrices(), of: source)
        let parts = ["Foot.L", "Toes.L", "Foot.R", "Toes.R"].map { name in
            source.joints.firstIndex { $0.name == name }!
        }
        let poses = (0...24).map { frame -> SkeletonMotion.Pose in
            var pose = rest
            let wave = sin(Double(frame) * .pi / 12)
            for i in pose.places.indices { pose.places[i].x += 0.045 * wave }
            for i in parts { pose.turns[i] = Quatd(axis: [0, 1, 0], angleDegrees: 13 * wave) * pose.turns[i] }
            for i in parts.suffix(2) { pose.places[i].y += max(0, 0.15 * wave) }
            return pose
        }
        return SkeletonMotion(name: "Stance", skeleton: source, rate: 24, poses: poses, loops: false)
    }

    func testLocksKeepTheSelectedSoleStillWithoutFreezingTheFreeLeg() throws {
        let source = try noisyStance()
        let target = try CharacterBody(.tall).make(name: "Dancer").skeleton
        let match = BoneMatch(from: source.skeleton, to: target)
        for lock in MotionTransferSettings.FootLock.allCases {
            let transfer = try MotionTransfer.transfer(source, to: target, match: match,
                                                       settings: .init(tempo: .recorded, footLock: lock))
            let samples = transfer.poses.map { SkinningEvaluator.evaluateSkeleton(target.applying($0.change)) }
            XCTAssertEqual(samples.count, 25)
            XCTAssertTrue(samples.allSatisfy { $0.failure == nil })
            func displacement(_ name: String) throws -> Double {
                let id = try XCTUnwrap(target.joints.first { $0.name == name }?.id)
                let points = try samples.map { try XCTUnwrap($0.jointWorldMatrices[id]).transformPoint(.zero) }
                return try XCTUnwrap(points.map { simd_distance($0, points[0]) }.max())
            }
            if lock == .left || lock == .both {
                XCTAssertLessThan(try displacement("Foot.L"), 0.0001)
                XCTAssertLessThan(try displacement("Toes.L"), 0.0001)
            } else {
                XCTAssertGreaterThan(try displacement("Toes.L"), 0.01)
            }
            if lock == .right || lock == .both {
                XCTAssertLessThan(try displacement("Foot.R"), 0.0001)
                XCTAssertLessThan(try displacement("Toes.R"), 0.0001)
            } else {
                XCTAssertGreaterThan(try displacement("Foot.R"), 0.10)
            }
        }
    }

    func testLoopRequiresAutomaticContactAndDisablingPlantDisablesLocks() throws {
        var source = try noisyStance()
        source.loops = true
        let target = try CharacterBody(.hero).make(name: "Target").skeleton
        let match = BoneMatch(from: source.skeleton, to: target)
        XCTAssertThrowsError(try MotionTransfer.transfer(source, to: target, match: match,
                                                         settings: .init(footLock: .left)))
        let free = try MotionTransfer.transfer(source, to: target, match: match,
                                               settings: .init(plantsFeet: false, footLock: .left))
        XCTAssertFalse(free.plantsFeet)
    }
}
