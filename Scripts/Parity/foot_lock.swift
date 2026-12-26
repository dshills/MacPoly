import Foundation
import PolyCore
import PolyEvaluation
import simd

// A fixed left stance with 45 mm camera sway, ±13° of inferred foot yaw
// and a clear right-foot lift. This starts after landmark detection.
let source = try CharacterBody(.realistic).make(name: "Source").skeleton
let target = try CharacterBody(.tall).make(name: "Target").skeleton
let rest = SkeletonMotion.pose(source.restWorldMatrices(), of: source)
let indices = ["Foot.L", "Toes.L", "Foot.R", "Toes.R", "Hips"].map { name in
    source.joints.firstIndex { $0.name == name }!
}
let poses = (0...48).map { frame -> SkeletonMotion.Pose in
    var pose = rest
    let wave = sin(Double(frame) * .pi / 12)
    for i in pose.places.indices { pose.places[i].x += 0.045 * wave }
    pose.places[indices[4]].y -= 0.06 * (1 - wave)
    for i in indices.prefix(4) {
        pose.turns[i] = Quatd(axis: [0, 1, 0], angleDegrees: 13 * wave) * pose.turns[i]
    }
    for i in indices.dropFirst(2).prefix(2) { pose.places[i].y += max(0, 0.15 * wave) }
    return pose
}
let motion = SkeletonMotion(name: "Stance", skeleton: source, rate: 24, poses: poses, loops: false)
var options = MotionTransferSettings(tempo: .recorded)
#if !BASELINE
options.footLock = .left
#endif
let transfer = try MotionTransfer.transfer(motion, to: target, match: BoneMatch(from: source, to: target),
                                           settings: options)
let samples = transfer.poses.map { SkinningEvaluator.evaluateSkeleton(target.applying($0.change)) }
precondition(samples.allSatisfy { $0.failure == nil })
var result = [String: [SIMD3<Double>]]()
for name in ["Thigh.L", "Shin.L", "Foot.L", "Toes.L", "Foot.R"] {
    let id = target.joints.first { $0.name == name }!.id
    result[name] = samples.map { $0.jointWorldMatrices[id]!.transformPoint(.zero) }
}
let encoder = JSONEncoder()
encoder.outputFormatting = .sortedKeys
try encoder.encode(result).write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
