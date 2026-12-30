// Mira's standing Wave only. All measurements are millimetres in Y-up space.
import Foundation
import simd
import PolyCore
@testable import PolyEvaluation
import PolyStorage
import PolyExchange

let steps = 8 // samples per authored frame
typealias V = SIMD3<Double>
typealias Matrix = simd_double4x4
struct Failure: Error { let reason: String }
func require(_ ok: Bool, _ reason: String) throws {
    if !ok { throw Failure(reason: reason) }
}

struct Pose {
    let rig: EvaluatedSkeleton
    let pose: EvaluatedPose
    let worlds: [ObjectID: Matrix]
    func joint(_ node: JointNode) -> Matrix { rig.jointWorldMatrices[node.id]! }
}

struct Wave {
    let scene: DocumentSnapshot
    let rig: SkeletonResource
    let clip: AnimationClip
    let hips: JointID
    let feet: [JointNode]
    let body: ObjectID
    let indices: [Int]
    let bind: [V]
    let influences: [[(bone: UInt16, share: Float)]]

    init(_ scene: DocumentSnapshot, fps: Int = 30) throws {
        guard let clip = scene.clips.values.first(where: { $0.name == "Mira Wave" }),
              [30, 60].contains(fps), clip.fps == fps, clip.startFrame == 0,
              (clip.terminalKeyFrame ?? clip.endFrame) * 30 == 80 * fps,
              scene.skeletons.count == 1, let rig = scene.skeletons.values.first,
              let hips = rig.joints.first(where: { $0.name == "Hips" }) else { throw Failure(reason: "Need Mira Wave") }
        self.scene = scene
        self.rig = rig
        self.clip = clip
        self.hips = hips.id
        feet = rig.joints.filter { ["Foot.L", "Foot.R"].contains($0.name) }
        try require(feet.count == 2, "Missing feet")
        for object in scene.objects.values {
            guard let data = object.kind.meshData, let skin = data.skinBinding, !skin.useDualQuaternion,
                  let mesh = scene.meshes[data.meshID],
                  let slot = data.materialSlots.firstIndex(where: { $0.flatMap { scene.materials[$0]?.name } == "Mira Shoes" }) else { continue }
            var ids = Set<UInt64>()
            for face in mesh.faces where face.materialSlot == slot {
                for j in face.cornerStart..<(face.cornerStart + face.cornerCount) { ids.insert(mesh.corners[Int(j)].vertexID) }
            }
            let vertices = mesh.vertices
            let rows = vertices.indices.filter { ids.contains(vertices[$0].id) && abs(vertices[$0].position.y) <= 0.0001 }
            body = object.id
            indices = rows
            bind = rows.map { V(pgVec3d: vertices[$0].position) }
            influences = try rows.map { i in
                guard let shares = skin.vertexWeights[vertices[i].id]?.shares,
                      shares.allSatisfy({ ["Foot.L", "Foot.R", "Toes.L", "Toes.R"].contains(rig.joints[Int($0.bone)].name) }),
                      abs(shares.reduce(0.0) { $0 + Double($1.share) } - 1) < 1e-5 else { throw Failure(reason: "Unexpected sole skin") }
                return shares
            }
            try require(rows.count == 238, "Changed sole fixture")
            return
        }
        throw Failure(reason: "No shoe mesh")
    }

    func sample(_ sourceIndex: Int, linearAxes: [Int] = [], disableIK: Bool = false) throws -> Pose {
        // The probe timeline always counts eighths of a 30 fps frame.
        let index = sourceIndex * (clip.fps / 30)
        let f = index / steps
        let start = clip.tick(atFrame: f)
        let tick = start + (clip.tick(atFrame: f + 1) - start) * Int64(index % steps) / Int64(steps)
        let evaluated = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, tick: tick)
        try require(!evaluated.hasErrors, "Motion evaluation")
        var pose = evaluated.pose
        if !linearAxes.isEmpty && index % steps != 0 {
            func hip(_ frame: Int) -> V {
                AnimationEvaluator.evaluate(snapshot: scene, clipID: clip.id, tick: clip.tick(atFrame: frame)).jointTranslations[hips]!
            }
            let p = hip(f), q = hip(f + 1)
            let straight = p + (q - p) * (Double(index % steps) / Double(steps))
            for axis in linearAxes { pose.jointTranslations[hips]![axis] = straight[axis] }
        }
        var skeleton = rig
        if disableIK { skeleton.ikConstraints.removeAll { goal in feet.contains { $0.id == goal.endEffectorJointID } } }
        let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
        let solved = SkinningEvaluator.evaluateSkeleton(skeleton, pose: pose, objectWorldMatrices: worlds, curves: scene.rigCurves)
        try require(solved.failure == nil, "Rig solve")
        return Pose(rig: solved, pose: pose, worlds: worlds)
    }

    // Independent linear blend on the sole only. Check against the native full mesh below.
    func sole(_ p: Pose) -> [V] {
        let transforms = rig.joints.map { p.joint($0) * $0.inverseBindMatrix }
        return bind.indices.map { i in
            var q = V.zero
            for (j, w) in influences[i] { q += transforms[Int(j)].transformPoint(bind[i]) * Double(w) }
            return q * 1000
        }
    }

    func nativeSole(_ p: Pose) throws -> [V] {
        guard let mesh = SceneEvaluator.posedMesh(body, snapshot: scene, pose: p.pose, quality: .full,
              matrices: p.worlds, skeletons: [rig.id: p.rig]), let m = p.worlds[body] else { throw Failure(reason: "Native pose") }
        defer { withExtendedLifetime(mesh) {} }
        let vertices = mesh.vertices
        return indices.map { m.transformPoint(V(pgVec3d: vertices[$0].position)) * 1000 }
    }

    func resampled() throws -> DocumentSnapshot {
        var result = scene, changed = clip
        let initial = try sample(0)
        for foot in feet {
            guard let index = clip.tracks.firstIndex(where: { $0.target == .jointRotation(rig.id, foot.id) }),
                  let parent = foot.parentJointID else { throw Failure(reason: "Missing ankle rotation") }
            let target = SkinningEvaluator.extractRotation(initial.joint(foot))
            var keys = clip.tracks[index].keyframes
            try require(keys.count == 81 && keys.allSatisfy { $0.interpolation == .linear }, "Unexpected key spacing")
            for frame in 0..<80 {
                let mid = try sample(frame * steps + steps / 2)
                let shin = SkinningEvaluator.extractRotation(mid.rig.jointWorldMatrices[parent]!)
                let local = shin.inverse * target
                let tick = (clip.tick(atFrame: frame) + clip.tick(atFrame: frame + 1)) / 2
                keys.append(Keyframe(tick: tick, value: .quat(local)))
            }
            changed.tracks[index].keyframes = keys.sorted { $0.tick < $1.tick }
        }
        result.clips[clip.id] = changed
        return result
    }
}

func distance(_ lhs: [V], _ rhs: [V]) -> Double {
    zip(lhs, rhs).map { simd_distance($0, $1) }.max()!
}

struct Stats: Codable {
    var peakSlip = 0.0, peakVertical = 0.0, lowest = Double.infinity
    var maxAnkleMotion = 0.0, maxToeMotion = 0.0, maxBakedError = 0.0, worstFrame = 0.0
    var samples = 0

    mutating func add(_ wave: Wave, pose: Pose, first: Pose, points: [V], base: [V], baked: [V], q: Int) throws {
        samples += 1
        for joint in wave.rig.joints where ["Foot.L", "Foot.R", "Toes.L", "Toes.R"].contains(joint.name) {
            let d = simd_distance(pose.joint(joint).transformPoint(.zero), first.joint(joint).transformPoint(.zero)) * 1000
            if joint.name.hasPrefix("Foot") { maxAnkleMotion = max(maxAnkleMotion, d) }
            else { maxToeMotion = max(maxToeMotion, d) }
        }
        for (point, start) in zip(points, base) {
            try require(point.isFinite, "Invalid sole")
            let d = point - start
            peakSlip = max(peakSlip, hypot(d.x, d.z))
            peakVertical = max(peakVertical, abs(d.y))
            lowest = min(lowest, point.y)
        }
        let error = distance(points, baked)
        if error > maxBakedError { maxBakedError = error; worstFrame = Double(q) / Double(steps) }
    }

    var passes: Bool { max(peakSlip, peakVertical, abs(lowest), maxBakedError) <= 0.1 }
}

struct Results: Codable {
    var trials: [String: Stats] = [:]
    var worstIndependentDifference = 0.0
    var worstUnchangedJointHead = 0.0
    var worstIntegerSoleChange = 0.0
    var feetWithAddedKeys = [String: Int]()
}

// Verify an existing disposable project. This entry point never rewrites the
// original experiment's report, or uses its measurements as the reference.
struct DeliveryReport: Codable {
    var native = Stats(), returned = Stats()
    var worstReopenedMeshError = 0.0, worstBakedDifference = 0.0
    var worstJointDifference = 0.0, worstWholeFrameSoleDifference = 0.0
    var shiftedHalfFrameMM = 0.0
    var halfFrameControlIgnored = false, wholeFrameControlDelivered = false
    var byteIdentical = false
}

func verifyReturn(_ input: URL, _ directory: URL, source: Wave, baseline: Wave, originalGLB: URL) throws {
    let copy = try Wave(PackageReader().read(at: input).snapshot)
    var restored = copy.scene
    var stripped = copy.clip
    for foot in copy.feet {
        let i = try keyIndex(foot, in: stripped)
        let keys = stripped.tracks[i].keyframes
        try require(keys.count == 161, "Expected the corrected project")
        for (n, key) in keys.enumerated() {
            try require(key.tick == stripped.tick(atFrame: 1) * Int64(n) / 2, "Unexpected foot timing")
        }
        stripped.tracks[i].keyframes = stride(from: 0, through: 160, by: 2).map { keys[$0] }
    }
    restored.clips[stripped.id] = stripped
    try require(restored.semanticHash() == source.scene.semanticHash(), "Project differs beyond the foot midpoints")

    let delivery = try StudioDelivery.export(copy.scene, bodyID: copy.body)
    let file = directory.appendingPathComponent("Wave-midpoints.glb")
    try delivery.data.write(to: file, options: .withoutOverwriting)
    try Data(delivery.report.utf8).write(to: directory.appendingPathComponent("delivery.txt"), options: .withoutOverwriting)
    let imported = try GLBImporter.importGLB(from: file)
    try require(!imported.isPartialPreview && imported.report.errors.isEmpty, "Partial reimport")
    let package = directory.appendingPathComponent("Reopened.macpoly")
    _ = try PackageWriter().write(snapshot: imported.snapshot, to: package)
    let reopened = try Wave(PackageReader().read(at: package).snapshot)
    try require(reopened.scene.semanticHash() == imported.snapshot.semanticHash(), "Reimport changed on reopen")
    let originalBytes = try Data(contentsOf: originalGLB)
    var report = DeliveryReport()
    report.byteIdentical = delivery.data == originalBytes
    let initial = try copy.sample(0), after = try reopened.sample(0)
    let base = copy.sole(initial), next = reopened.sole(after)
    let jointNames = baseline.rig.joints.map(\.name)
    try require(jointNames.count == 57 && jointNames == reopened.rig.joints.map(\.name)
                && baseline.bind == reopened.bind, "Baked rig or shoe identity changed")
    let order = try copy.bind.map { p -> Int in
        guard let i = reopened.bind.indices.min(by: { simd_distance_squared(p, reopened.bind[$0]) < simd_distance_squared(p, reopened.bind[$1]) }),
              simd_distance(p, reopened.bind[i]) < 1e-5 else { throw Failure(reason: "Missing sole point") }
        return i
    }
    for q in 0...(80 * steps) {
        let native = try copy.sample(q), result = try reopened.sample(q), reference = try baseline.sample(q)
        let authored = copy.sole(native), received = reopened.sole(result), expected = baseline.sole(reference)
        let matched = order.map { received[$0] }
        try report.native.add(copy, pose: native, first: initial, points: authored, base: base, baked: matched, q: q)
        try report.returned.add(reopened, pose: result, first: after, points: received, base: next, baked: expected, q: q)
        report.worstBakedDifference = max(report.worstBakedDifference, distance(received, expected))
        if q.isMultiple(of: steps) {
            report.worstWholeFrameSoleDifference = max(report.worstWholeFrameSoleDifference, distance(authored, matched))
        }
        for (a, b) in zip(baseline.rig.joints, reopened.rig.joints) {
            let d = simd_distance(reference.joint(a).transformPoint(.zero), result.joint(b).transformPoint(.zero))
            report.worstJointDifference = max(report.worstJointDifference, d * 1000)
        }
        if [0, 2, 4, 20, 28, 320, 640].contains(q) {
            report.worstReopenedMeshError = max(report.worstReopenedMeshError,
                distance(received, try reopened.nativeSole(result)), distance(authored, try copy.nativeSole(native)))
        }
    }

    // Same deliberate tilt, first between frames and then on the next frame.
    // The second control catches stale output or a disconnected rotation channel.
    func keyIndex(_ foot: JointNode, in clip: AnimationClip) throws -> Int {
        guard let i = clip.tracks.firstIndex(where: { $0.target == .jointRotation(copy.rig.id, foot.id) }) else {
            throw Failure(reason: "Missing foot rotation")
        }
        return i
    }
    let i = try keyIndex(copy.feet[0], in: copy.clip)
    for n in [1, 2] {
        var project = copy.scene, clip = copy.clip
        guard case .quat(let old) = clip.tracks[i].keyframes[n].value else { throw Failure(reason: "Expected quaternion") }
        clip.tracks[i].keyframes[n].value = .quat(old * Quatd(axis: [1, 0, 0], angleDegrees: 4))
        project.clips[clip.id] = clip
        let changed = try Wave(project)
        let bytes = try StudioDelivery.export(project, bodyID: copy.body).data
        if n == 1 {
            report.shiftedHalfFrameMM = distance(try changed.nativeSole(changed.sample(4)), try copy.nativeSole(copy.sample(4)))
            report.halfFrameControlIgnored = bytes == delivery.data
        } else {
            let altered = try Wave(GLBImporter.importGLB(data: bytes).snapshot)
            let diff = try distance(altered.sole(altered.sample(8)), reopened.sole(reopened.sample(8)))
            report.wholeFrameControlDelivered = bytes != delivery.data && diff > 1
        }
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(report).write(to: directory.appendingPathComponent("return.json"), options: .withoutOverwriting)
    try require(report.native.passes && report.returned.passes && report.worstJointDifference <= 0.1
                && report.worstReopenedMeshError < 0.001 && report.byteIdentical, "Return contact or identity failure")
    try require(report.shiftedHalfFrameMM > 1 && report.halfFrameControlIgnored && report.wholeFrameControlDelivered,
                "Recheck the exporter sampling policy")
}

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let output = URL(fileURLWithPath: CommandLine.arguments[2])
let original = try Wave(PackageReader().read(at: root.appendingPathComponent("Mira.macpoly")).snapshot)
let baked = try Wave(GLBImporter.importGLB(from: root.appendingPathComponent("Mira.glb")).snapshot)
if CommandLine.arguments.count == 5 && CommandLine.arguments[4] == "--double" {
    try verifyDouble(URL(fileURLWithPath: CommandLine.arguments[3]), output.deletingLastPathComponent(), source: original)
    exit(0)
}
if CommandLine.arguments.count == 4 {
    try verifyReturn(URL(fileURLWithPath: CommandLine.arguments[3]), output.deletingLastPathComponent(),
                     source: original, baseline: baked, originalGLB: root.appendingPathComponent("Mira.glb"))
    exit(0)
}
let proposed = try original.resampled()
let scratch = output.deletingLastPathComponent().appendingPathComponent("Wave-midpoints.macpoly")
_ = try PackageWriter().write(snapshot: proposed, to: scratch)
let candidate = try Wave(PackageReader().read(at: scratch).snapshot)
try require(proposed.semanticHash() == candidate.scene.semanticHash(), "Scratch reopen changed the project")
try require(candidate.bind == original.bind && baked.rig.ikConstraints.isEmpty, "Unexpected rig or sole")
let order = try original.bind.map { p -> Int in
    let index = baked.bind.indices.min { simd_distance_squared(p, baked.bind[$0]) < simd_distance_squared(p, baked.bind[$1]) }!
    try require(simd_distance(p, baked.bind[index]) < 1e-5, "Missing baked sole point")
    return index
}
let first = try original.sample(0)
let base = try original.nativeSole(first)
let bakedFirst = try baked.sample(0)
let bakedBase = baked.sole(bakedFirst)
var results = Results()
// Verify the reloaded clip preserves the original keys and every other track.
var stripped = candidate.clip
let originalIDs = Set(original.clip.tracks.flatMap { $0.keyframes.map(\.id) })
for i in stripped.tracks.indices {
    let before = stripped.tracks[i].keyframes.count
    stripped.tracks[i].keyframes.removeAll { !originalIDs.contains($0.id) }
    let extra = before - stripped.tracks[i].keyframes.count
    if extra == 0 { continue }
    guard let foot = original.feet.first(where: { stripped.tracks[i].target == .jointRotation(original.rig.id, $0.id) })
    else { throw Failure(reason: "Unexpected changed track") }
    results.feetWithAddedKeys[foot.name] = extra
}
try require(stripped == original.clip && results.feetWithAddedKeys == ["Foot.L": 80, "Foot.R": 80],
            "Original keys changed")
for q in 0...(80 * steps) {
    let src = try original.sample(q)
    let midpoint = try candidate.sample(q)
    let glb = try baked.sample(q)
    let raw = baked.sole(glb)
    let reference = order.map { raw[$0] }
    let sourceLBS = original.sole(src), candidateLBS = candidate.sole(midpoint)
    let points = try q.isMultiple(of: 2) ? original.nativeSole(src) : sourceLBS
    let corrected = try q.isMultiple(of: 2) ? candidate.nativeSole(midpoint) : candidateLBS
    var residual = max(distance(points, sourceLBS), distance(corrected, candidateLBS))
    if [0, 4, 20, 28, 320, 640].contains(q) {
        residual = max(residual, distance(raw, try baked.nativeSole(glb)))
    }
    results.worstIndependentDifference = max(results.worstIndependentDifference, residual)
    if q % steps == 0 { results.worstIntegerSoleChange = max(results.worstIntegerSoleChange, distance(points, corrected)) }
    for joint in original.rig.joints where !["Toes.L", "Toes.R"].contains(joint.name) {
        let change = simd_distance(src.joint(joint).transformPoint(.zero), midpoint.joint(joint).transformPoint(.zero))
        results.worstUnchangedJointHead = max(results.worstUnchangedJointHead, change * 1000)
    }
    try results.trials["original", default: Stats()].add(original, pose: src, first: first, points: points,
                                                       base: base, baked: reference, q: q)
    try results.trials["footMidpoints", default: Stats()].add(candidate, pose: midpoint, first: first,
                                                            points: corrected, base: base, baked: reference, q: q)
    try results.trials["baked", default: Stats()].add(baked, pose: glb, first: bakedFirst, points: raw,
                                                    base: bakedBase, baked: raw, q: q)
    if q % steps == steps / 2 {
        for (name, axes, disable) in [("linearX", [0], false), ("linearY", [1], false),
                                      ("linearXYZ", [0, 1, 2], false), ("withoutFootIK", [], true)] {
            let pose = try original.sample(q, linearAxes: axes, disableIK: disable)
            try results.trials[name, default: Stats()].add(original, pose: pose, first: first,
                                                          points: original.sole(pose), base: base, baked: reference, q: q)
        }
    }
}
let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
try encoder.encode(results).write(to: output, options: .withoutOverwriting)
for (name, stats) in results.trials.sorted(by: { $0.key < $1.key }) {
    print(name, stats.samples, "samples. Slip, vertical drift, error vs bake (mm)", stats.peakSlip, stats.peakVertical, stats.maxBakedError)
}
try require(results.worstIndependentDifference < 0.001 && results.worstUnchangedJointHead < 1e-6
            && results.worstIntegerSoleChange < 1e-6, "Independent skin or unchanged motion check failed")
if !results.trials["footMidpoints"]!.passes || !results.trials["baked"]!.passes {
    print("FAIL experimental contact or baked sole check exceeds 0.1 mm.")
    exit(1)
}
if !results.trials["original"]!.passes {
    print("FAIL original Wave contact or baked comparison exceeds 0.1 mm. The experimental copy is diagnostic only.")
    exit(1)
}
