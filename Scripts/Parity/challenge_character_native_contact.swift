import Foundation
import simd
import PolyCore
@testable import PolyEvaluation
import PolyStorage
import PolyExchange

typealias Point = SIMD3<Double>
let limit = 0.1 // millimetres
struct Failure: Error { let reason: String }
func check(_ condition: Bool, _ reason: String) throws {
    if !condition { throw Failure(reason: reason) }
}

struct Shoe {
    let id: ObjectID
    let rig: SkeletonResource
    let foot: JointNode
    let finger: JointID
    let indices: [Int]
    let ids: [UInt64]
    let bind: [Point]
    let sole: [Int]

    init(_ scene: DocumentSnapshot) throws {
        for o in scene.objects.values {
            guard let data = o.kind.meshData, let binding = data.skinBinding,
                  let mesh = scene.meshes[data.meshID], let skeleton = scene.skeletons[binding.skeletonID],
                  let left = skeleton.joints.first(where: { $0.name == "Foot.L" }),
                  let tip = skeleton.joints.first(where: { $0.name == "Fingertips.R" }) else { continue }
            let slots = data.materialSlots.map { $0.flatMap { scene.materials[$0]?.name } }
            guard let slot = slots.firstIndex(of: "Mira Shoes") else { continue }
            var selected = Set<UInt64>()
            for face in mesh.faces where face.materialSlot == slot {
                for n in face.cornerStart..<(face.cornerStart + face.cornerCount) {
                    selected.insert(mesh.corners[Int(n)].vertexID)
                }
            }
            let vertices = mesh.vertices
            let indices = vertices.indices.filter { selected.contains(vertices[$0].id) }
            let bind = indices.map { Point(pgVec3d: vertices[$0].position) * 1000 }
            let sole = bind.indices.filter { abs(bind[$0].y) <= limit }
            for sign in [-1.0, 1.0] {
                let side = sole.filter { sign * bind[$0].x > 0 }
                try check(side.contains { bind[$0].z <= 0 } && side.contains { bind[$0].z >= 107.4 },
                          "Missing heel or toe")
            }
            id = o.id
            rig = skeleton
            foot = left
            finger = tip.id
            self.indices = indices
            self.ids = indices.map { vertices[$0].id }
            self.bind = bind
            self.sole = sole
            return
        }
        throw Failure(reason: "No skinned shoe material")
    }

    func sample(_ scene: DocumentSnapshot, _ clip: AnimationClip, _ halfFrame: Int,
                slide: Bool = false, linearHip: Bool = false) throws -> (shoe: [Point], tip: Point) {
        let frame = halfFrame / 2
        var tick = clip.tick(atFrame: frame)
        if halfFrame % 2 == 1 { tick += (clip.tick(atFrame: frame + 1) - tick) / 2 }
        let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, tick: tick)
        try check(!result.hasErrors, "Pose evaluation")
        var pose = result.pose
        // Counterfactual only. Change one channel in a disposable pose, keeping
        // the original rotations, target objects and IK solve.
        if linearHip && halfFrame % 2 == 1 {
            guard let hips = rig.joints.first(where: { $0.name == "Hips" }) else { throw Failure(reason: "Hips") }
            func translation(_ f: Int) throws -> Point {
                let p = AnimationEvaluator.evaluate(snapshot: scene, clipID: clip.id, tick: clip.tick(atFrame: f))
                guard let v = p.jointTranslations[hips.id] else { throw Failure(reason: "Hip translation") }
                return v
            }
            pose.jointTranslations[hips.id] = try (translation(frame) + translation(frame + 1)) / 2
        }
        let world = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
        func solve(_ p: EvaluatedPose) -> EvaluatedSkeleton {
            SkinningEvaluator.evaluateSkeleton(rig, pose: p, objectWorldMatrices: world, curves: scene.rigCurves)
        }
        if slide {
            guard let parent = foot.parentJointID, let m = solve(pose).jointWorldMatrices[parent] else {
                throw Failure(reason: "Missing foot parent")
            }
            let delta = m.inverse * SIMD4<Double>(0.01, 0, 0, 0)
            let local = pose.jointTranslations[foot.id] ?? foot.restLocalTransform.translation
            pose.jointTranslations[foot.id] = local + Point(delta.x, delta.y, delta.z)
        }
        let solved = solve(pose)
        guard solved.failure == nil, let hand = solved.jointWorldMatrices[finger], let transform = world[id],
              let posed = SceneEvaluator.posedMesh(id, snapshot: scene, pose: pose, quality: .full,
                                                 matrices: world, skeletons: [rig.id: solved]) else {
            throw Failure(reason: "No deformed shoe mesh")
        }
        defer { withExtendedLifetime(posed) {} }
        let vertices = posed.vertices
        let positions = try indices.enumerated().map { n, i -> Point in
            try check(vertices.indices.contains(i) && vertices[i].id == ids[n], "Changed vertex order")
            let point = transform.transformPoint(Point(pgVec3d: vertices[i].position)) * 1000
            try check(point.isFinite, "Nonfinite shoe point")
            return point
        }
        return (positions, hand.transformPoint(.zero) * 1000)
    }
}

// All distances are millimetres, in Y-up world space. Use persistent identities
// within a clip and bind positions across the GLB seam splits.
struct Contact: Codable {
    var points = 0
    var slip = 0.0, verticalDrift = 0.0, lowest = Double.infinity, highestMinimum = -Double.infinity
    var lowestAt = 0.0, lowestWholeFrame = Double.infinity
    var planted: Bool { max(slip, verticalDrift, abs(lowest), abs(highestMinimum)) <= limit }

    mutating func observe(_ shoe: Shoe, side: Double, start: [Point], now: [Point], half: Int) {
        let sole = shoe.sole.filter { shoe.bind[$0].x * side > 0 }
        points = sole.count
        for i in sole {
            let d = now[i] - start[i]
            slip = max(slip, hypot(d.x, d.z))
            verticalDrift = max(verticalDrift, abs(d.y))
        }
        let floor = now.indices.lazy.filter { shoe.bind[$0].x * side > 0 }.map { now[$0].y }.min()!
        if floor < lowest {
            lowest = floor
            lowestAt = Double(half) / 2
        }
        highestMinimum = max(highestMinimum, floor)
        if half % 2 == 0 { lowestWholeFrame = min(lowestWholeFrame, floor) }
    }
}

struct ClipReport: Codable {
    var samples = 0, worstSoleError = 0.0, worstSoleFrame = 0.0, worstWholeFrameError = 0.0
    var wristEditDisplacement: Double?
    var original = ["L": Contact(), "R": Contact()]
    var reopened = ["L": Contact(), "R": Contact()]
    var originalWhole = ["L": Contact(), "R": Contact()]
    var reopenedWhole = ["L": Contact(), "R": Contact()]
    var negative, linearHip: [String: Contact]?
    var controlChecks = [String: Double]()
}

func match(_ a: Shoe, _ b: Shoe) throws -> [(Int, Int)] {
    try a.sole.map { index in
        let point = a.bind[index]
        guard let other = b.sole.min(by: { simd_distance_squared(b.bind[$0], point) < simd_distance_squared(b.bind[$1], point) }),
              simd_distance(point, b.bind[other]) <= 0.01 else { throw Failure(reason: "Unmatched bind position") }
        return (index, other)
    }
}

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let output = URL(fileURLWithPath: CommandLine.arguments[2])
let source = try PackageReader().read(at: root.appendingPathComponent("Mira.macpoly")).snapshot
let edited = try PackageReader().read(at: root.appendingPathComponent("Edited.macpoly")).snapshot
let control = try GLBImporter.importGLB(from: root.appendingPathComponent("Control.glb")).snapshot
let c = try Shoe(control)
let a = try Shoe(source), b = try Shoe(edited)
let pairs = try match(a, b) + match(b, a).map { ($1, $0) }
let controlPairs = try match(b, c) + match(c, b).map { ($1, $0) }
var report = [String: ClipReport]()
for (name, end) in [("Mira Idle", 72), ("Mira Wave", 80)] {
    func clip(_ s: DocumentSnapshot) throws -> AnimationClip {
        guard let c = s.clips.values.first(where: { $0.name == name }), c.fps == 30, c.startFrame == 0,
              (c.terminalKeyFrame ?? c.endFrame) == end else { throw Failure(reason: "Unexpected clip timing") }
        return c
    }
    let before = try clip(source), after = try clip(edited), unedited = try clip(control)
    var item = ClipReport()
    var firstA = [Point](), firstB = [Point]()
    for half in 0...(end * 2) {
        let lhs = try a.sample(source, before, half)
        let rhs = try b.sample(edited, after, half)
        if half == 0 { firstA = lhs.shoe; firstB = rhs.shoe }
        item.samples += 1
        for (i, j) in pairs {
            let error = simd_distance(lhs.shoe[i], rhs.shoe[j])
            if error > item.worstSoleError {
                item.worstSoleError = error
                item.worstSoleFrame = Double(half) / 2
            }
            if half % 2 == 0 { item.worstWholeFrameError = max(item.worstWholeFrameError, error) }
        }
        for (side, sign) in [("L", 1.0), ("R", -1.0)] {
            item.original[side]!.observe(a, side: sign, start: firstA, now: lhs.shoe, half: half)
            item.reopened[side]!.observe(b, side: sign, start: firstB, now: rhs.shoe, half: half)
        }
        if half % 2 == 0 {
            for (side, sign) in [("L", 1.0), ("R", -1.0)] {
                item.originalWhole[side]!.observe(a, side: sign, start: firstA, now: lhs.shoe, half: half)
                item.reopenedWhole[side]!.observe(b, side: sign, start: firstB, now: rhs.shoe, half: half)
            }
        }
        if name == "Mira Wave" {
            let linear = try a.sample(source, before, half, linearHip: true)
            if half == 0 { item.linearHip = ["L": Contact(), "R": Contact()] }
            for (side, sign) in [("L", 1.0), ("R", -1.0)] {
                item.linearHip![side]!.observe(a, side: sign, start: firstA, now: linear.shoe, half: half)
            }
            if [0, 1, 5, 7, 80].contains(half) {
                let check = try c.sample(control, unedited, half)
                item.controlChecks[String(Double(half) / 2)] = controlPairs.map {
                    simd_distance(rhs.shoe[$0.0], check.shoe[$0.1])
                }.max()
            }
        }
        if name == "Mira Wave" && half == 80 {
            item.wristEditDisplacement = simd_distance(lhs.tip, rhs.tip)
            let shifted = try b.sample(edited, after, half, slide: true)
            var negative = [String: Contact]()
            for (side, sign) in [("L", 1.0), ("R", -1.0)] {
                negative[side] = Contact()
                negative[side]!.observe(b, side: sign, start: firstB, now: shifted.shoe, half: half)
            }
            item.negative = negative
        }
    }
    report[name] = item
    print(name, item.samples, "poses per package, max sole difference (mm)", item.worstSoleError)
}
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
try encoder.encode(report).write(to: output, options: .withoutOverwriting)
var failures = [String]()
for (name, item) in report.sorted(by: { $0.key < $1.key }) {
    if !item.original.values.allSatisfy(\.planted) { failures.append(name + " original foot contact") }
    if !item.reopened.values.allSatisfy(\.planted) { failures.append(name + " returned foot contact") }
    if item.controlChecks.values.contains(where: { $0 > limit }) { failures.append(name + " wrist edit changed soles") }
    if item.worstSoleError > limit { failures.append(name + " source-to-return deformation") }
}
if let wave = report["Mira Wave"], let displacement = wave.wristEditDisplacement, displacement > 1,
   let left = wave.negative?["L"], let right = wave.negative?["R"], !left.planted, right.planted,
   abs(left.slip - 10) <= limit {
    print("Fingertip displacement (mm)", displacement, "negative control slide (mm)", left.slip)
} else {
    failures.append("Missing wrist turn or slide detection")
}
if !failures.isEmpty {
    for failure in failures { print("FAIL", failure) }
    exit(1)
}
