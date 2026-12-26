import Foundation
import PolyCore
import PolyEvaluation
import simd

/// Measure actual FK endpoints of a rolled target against Blender's Copy Rotation constraint.
@main struct PoseAxes {
    struct Frame: Codable {
        let angles: [Double]
        let before, matched: [[Double]]
    }

    static func main() throws {
        let file = URL(fileURLWithPath: CommandLine.arguments[1])
        var source = SkeletonResource.makeTwoBoneRig()
        var target = SkeletonResource.makeTwoBoneRig(upperLength: 1.25, lowerLength: 0.75)
        var previous = 0.0
        for (i, roll) in [45.0, -55, 15].enumerated() {
            target.joints[i].restLocalTransform.rotation = Quatd(axis: [0, 1, 0], angleDegrees: roll - previous)
            previous = roll
        }
        target.recomputeInverseBindMatrices()
        func endpoints(_ rig: SkeletonResource) throws -> [[Double]] {
            let solved = SkinningEvaluator.evaluateSkeleton(rig)
            if let error = solved.failure { throw PolyCoreError.invalidOperation(error.message) }
            return solved.bones.map { [$0.tailWorld.x, $0.tailWorld.y, $0.tailWorld.z] }
        }
        var frames: [Frame] = []
        var legacyTimes = [Double](), newTimes = [Double]()
        for i in 0...120 {
            let phase = Double(i) * .pi / 60
            let angles = [20 + 25 * sin(phase), -60 - 30 * sin(phase), 12 * cos(phase)]
            for (joint, angle) in zip(source.joints, angles) {
                var pose = joint.restLocalTransform
                pose.rotation = Quatd(axis: [0, 0, 1], angleDegrees: angle)
                source.poseOverrides[joint.id] = pose
            }
            var old = target
            let start = ProcessInfo.processInfo.systemUptime
            try old.retargetPose(from: source)
            let before = try endpoints(old)
            let mid = ProcessInfo.processInfo.systemUptime
            let new = try target.matchingPoseAxes(from: source)
            let matched = try endpoints(new.rig)
            let end = ProcessInfo.processInfo.systemUptime
            if i > 0 {
                legacyTimes.append((mid - start) * 1000)
                newTimes.append((end - mid) * 1000)
            }
            frames.append(Frame(angles: angles, before: before, matched: matched))
        }
        try JSONEncoder().encode(frames).write(to: file, options: .withoutOverwriting)
        print("121 poses • median ms for retarget + FK   local \(legacyTimes.sorted()[60])   axes \(newTimes.sorted()[60])")
    }
}
