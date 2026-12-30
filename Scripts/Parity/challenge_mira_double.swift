import Foundation
import simd
import PolyCore
import PolyStorage
import PolyExchange

struct DoubleReport: Codable {
    var native = Stats(), returned = Stats()
    var largestIndependentError = 0.0, largestWholeFrameError = 0.0
    var largestHeadErrorAtKeys = 0.0, maximumRetimingChange = 0.0
    var controls = [String: [String: Double]]()
    var refusedRate = 0
}

func verifyDouble(_ input: URL, _ directory: URL, source: Wave) throws {
    let copy = try Wave(PackageReader().read(at: input).snapshot)
    let untouched = copy.scene.semanticHash()
    let id = copy.clip.id
    var restored = copy.scene
    var clip = copy.clip
    guard let foot = copy.feet.first(where: { $0.name == "Foot.L" }),
          let track = clip.tracks.firstIndex(where: { $0.target == .jointRotation(copy.rig.id, foot.id) }) else {
        throw Failure(reason: "Expected left foot")
    }
    for joint in copy.feet {
        guard let i = clip.tracks.firstIndex(where: { $0.target == .jointRotation(copy.rig.id, joint.id) }) else {
            throw Failure(reason: "Missing foot rotation")
        }
        let keys = clip.tracks[i].keyframes
        try require(keys.count == 161 && keys.enumerated().allSatisfy {
            $0.element.tick == TimeClock.frameToTicks(frame: $0.offset, fps: 60)
        }, "Expected midpoint copy")
        clip.tracks[i].keyframes = stride(from: 0, through: 160, by: 2).map { keys[$0] }
    }
    restored.clips[id] = clip
    try require(restored.semanticHash() == source.scene.semanticHash(), "Different source")
    var report = DoubleReport()
    func edit(_ fps: Int, _ end: Int) -> Result<TransactionOutcome, PolyCoreError> {
        DocumentReducer.apply(command: .updateClipRange(clipID: id, fps: fps, endFrame: end),
                              to: copy.scene, selection: SelectionState())
    }
    guard case .failure(.invalidAnimationParameter) = edit(121, 160) else {
        throw Failure(reason: "Expected unsupported fps refusal")
    }
    report.refusedRate = 121
    let doubled = try edit(60, 160).get().snapshot
    guard let next = doubled.clips[id], next.tracks == copy.clip.tracks, next.endTick == copy.clip.endTick,
          next.terminalKeyFrame == nil, copy.scene.semanticHash() == untouched else {
        throw Failure(reason: "Changing sample rate moved keys or changed duration")
    }
    func reopen(_ scene: DocumentSnapshot, _ name: String) throws -> Wave {
        let package = directory.appendingPathComponent(name + ".macpoly")
        _ = try PackageWriter().write(snapshot: scene, to: package)
        let file = try PackageReader().read(at: package).snapshot
        try require(file.semanticHash() == scene.semanticHash(), "Changed on reopen")
        return try Wave(file, fps: 60)
    }
    func deliver(_ wave: Wave, _ name: String) throws -> DocumentSnapshot {
        let file = directory.appendingPathComponent(name + ".glb")
        let bytes = try StudioDelivery.export(wave.scene, bodyID: wave.body).data
        try bytes.write(to: file, options: .withoutOverwriting)
        let read = try GLBImporter.importGLB(from: file)
        try require(!read.isPartialPreview && read.report.errors.isEmpty, "Incomplete GLB")
        return read.snapshot
    }
    let native = try reopen(doubled, "Wave60")
    let returned = try reopen(deliver(native, "Wave60"), "Returned60")
    try require(returned.clip.endTick == copy.clip.endTick && returned.clip.terminalKeyFrame == nil
                && returned.rig.joints.count == 57 && native.bind == copy.bind, "Clip or rig identity changed")
    let joints = Dictionary(uniqueKeysWithValues: returned.rig.joints.map { ($0.name, $0) })
    let order = try native.bind.map { p -> Int in
        guard let i = returned.bind.indices.min(by: { simd_distance_squared(p, returned.bind[$0]) < simd_distance_squared(p, returned.bind[$1]) }),
              simd_distance(p, returned.bind[i]) < 1e-5 else { throw Failure(reason: "Missing sole") }
        return i
    }
    let first = try native.sample(0), back = try returned.sample(0)
    let start = native.sole(first), initial = returned.sole(back)
    for q in 0...(80 * steps) {
        let lhs = try native.sample(q), rhs = try returned.sample(q)
        let points = native.sole(lhs), received = returned.sole(rhs)
        let matched = order.map { received[$0] }
        let before = try copy.sole(copy.sample(q))
        report.maximumRetimingChange = max(report.maximumRetimingChange, distance(points, before))
        try report.native.add(native, pose: lhs, first: first, points: points, base: start, baked: matched, q: q)
        try report.returned.add(returned, pose: rhs, first: back, points: received, base: initial, baked: received, q: q)
        if q % steps == 0 { report.largestWholeFrameError = max(report.largestWholeFrameError, distance(points, matched)) }
        if q % (steps / 2) == 0 {
            for joint in native.rig.joints {
                guard let other = joints[joint.name] else { throw Failure(reason: "Lost joint") }
                let d = simd_distance(lhs.joint(joint).transformPoint(.zero), rhs.joint(other).transformPoint(.zero))
                report.largestHeadErrorAtKeys = max(report.largestHeadErrorAtKeys, d * 1000)
            }
        }
        if [0, 2, 4, 8, 20, 28, 320, 640].contains(q) {
            report.largestIndependentError = max(report.largestIndependentError,
                distance(try native.nativeSole(lhs), points), distance(try returned.nativeSole(rhs), received))
        }
    }
    for (n, name) in [(1, "Half"), (2, "Whole")] {
        var test = doubled, motion = next
        guard case .quat(let rotation) = motion.tracks[track].keyframes[n].value else { throw Failure(reason: "Missing key") }
        motion.tracks[track].keyframes[n].value = .quat(rotation * Quatd(axis: [1, 0, 0], angleDegrees: 4))
        test.clips[id] = motion
        let tilted = try Wave(test, fps: 60)
        let state = try Wave(deliver(tilted, name), fps: 60)
        let q = n * steps / 2
        let expected = try tilted.nativeSole(tilted.sample(q))
        let actual = try state.nativeSole(state.sample(q))
        let displacement = try distance(actual, returned.nativeSole(returned.sample(q)))
        let error = distance(expected, order.map { actual[$0] })
        report.controls[name] = ["displacementMM": displacement, "errorMM": error]
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
    try encoder.encode(report).write(to: directory.appendingPathComponent("double.json"), options: .withoutOverwriting)
    try require(report.native.passes && report.returned.passes && report.maximumRetimingChange < 1e-6
                && report.largestIndependentError < 0.001 && report.largestHeadErrorAtKeys <= 0.1, "60 fps contact or timing failure")
    try require(report.controls.values.allSatisfy { $0["displacementMM"]! > 1 && $0["errorMM"]! <= 0.1 },
                "Subframe tilt lost")
}
