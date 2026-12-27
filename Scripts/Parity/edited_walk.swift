// Check the Blender walk before and after saving through the public MacPoly package APIs.
import Foundation
import Darwin
import simd
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyStorage

private let names = ["Hand.L", "Hand.R", "Foot.L", "Foot.R"]
private let goalLimit = 1e-6, tipLimit = 0.0005, minMotion = 0.01

private struct Problem: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}
private func check(_ ok: Bool, _ why: String) throws {
    if !ok { throw Problem(why) }
}
private func need<T>(_ value: T?, _ why: String) throws -> T {
    guard let value else { throw Problem(why) }
    return value
}
private func one<T>(_ values: [T], _ label: String) throws -> T {
    try check(values.count == 1, "\(label) expected one, found \(values.count)")
    return values[0]
}
private func save<T: Encodable>(_ data: T, to url: URL) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(data).write(to: url, options: .withoutOverwriting)
}
private struct Point: Decodable { let frame, value: Double }
private struct Lane: Decodable { let axis: Int; let points: [Point] }
private struct Pair: Codable { let goal, tip: [Double] }
private struct Frame: Codable { let frame: Int; let bones: [String: Pair] }
private struct Reference: Decodable {
    let start, end, fps: Int
    let targets: [String: String]
    let keys: [String: [Lane]]
    let frames: [Frame]
}
private struct Edit: Codable {
    let bone: String
    let frame, nativeAxis: Int
    let step, goalMotion, tipMotion: Double
}
private struct Oracle: Decodable {
    let blender: String
    let edit: Edit
    let before, after: Reference
}
private func vector(_ a: [Double]) throws -> SIMD3<Double> {
    try check(a.count == 3 && a.allSatisfy { $0.isFinite }, "Invalid reference point")
    return SIMD3(a[0], a[1], a[2])
}
private func position(_ m: simd_double4x4?) throws -> [Double] {
    let matrix = try need(m, "Missing world matrix")
    let p = matrix.columns.3
    try check(p.x.isFinite && p.y.isFinite && p.z.isFinite && abs(p.w-1) < 1e-8, "Invalid world point")
    return [p.x, p.y, p.z]
}
private struct Metric: Encodable {
    let limit: Double
    var count = 0, failed = 0
    var maximum = 0.0
    var worstFrame: Int?
    var firstBadFrame: Int?
    mutating func record(_ error: Double, frame: Int) {
        if count == 0 || error > maximum { maximum = error; worstFrame = frame }
        count += 1
        if error >= limit {
            if firstBadFrame == nil { firstBadFrame = frame }
            failed += 1
        }
    }
}
private struct Summary: Encodable {
    let blender: String
    let edit: Edit
    let first, closing, fps: Int
    var hashes = [String: String]()
    var losses = [String: [String]]()
    var metrics = [String: Metric]()
    var editMeters = [String: [String: Double]]()
    var failures = [String]()
    mutating func measure(_ key: String, _ error: Double, _ limit: Double, _ frame: Int) throws {
        try check(error.isFinite, "Nonfinite error \(key) frame \(frame)")
        metrics[key, default: Metric(limit: limit)].record(error, frame: frame)
    }
}

private func evaluate(_ doc: DocumentSnapshot, _ ref: Reference, _ label: String, _ dir: URL,
                      _ report: inout Summary) throws -> [Frame] {
    let hero = try one(doc.objects.values.filter { $0.name == "Hero" && $0.kind.meshData != nil }, "Hero mesh")
    let skin = try need(hero.kind.meshData?.skinBinding, "Unbound Hero")
    let rig = try need(doc.skeletons[skin.skeletonID], "Hero skeleton")
    let active = try need(doc.renderSettings.activeClipID, "Active clip")
    let clip = try need(doc.clips[active], "Active clip data")
    try check(clip.startFrame == ref.start && clip.endFrame == ref.end && clip.fps == ref.fps,
              "\(label) timing \(clip.startFrame)...\(clip.endFrame) at \(clip.fps) fps")
    try check(rig.ikConstraints.count == 4 && Set(ref.targets.keys) == Set(names), "\(label) four IK owners")
    let curves = try need(doc.propertyAnimation?.curves, "\(label) no property animation")
    let axes: [AnimatedChannel] = [.locationX, .locationY, .locationZ]
    var links = [String: (ObjectID, JointID)]()
    var ids = Set<ObjectID>()
    for name in names {
        let joint = try one(rig.joints.filter { $0.name == name }, name)
        let ik = try one(rig.ikConstraints.filter { $0.endEffectorJointID == joint.id }, "IK \(name)")
        let id = try need(ik.targetObjectID, "\(label) fixed IK target \(name)")
        let target = try need(doc.objects[id], "Missing IK object for \(name)")
        try check(ik.weight == 1 && ik.chainLength == 2 && ids.insert(id).inserted &&
                  target.name == ref.targets[name], "\(label) incorrect IK binding \(name) -> \(target.name)")
        links[name] = (id, joint.id)
        let lanes = try need(ref.keys[name], "Reference keys for \(name)")
        try check(lanes.count == 3 && Set(lanes.map(\.axis)) == Set(0..<3), "\(name) location axes")
        for lane in lanes {
            let path = AnimatedPath(id.rawValue, axes[lane.axis])
            let curve = try one(curves.filter { $0.clipID == active && $0.target == path },
                                "\(label) \(name) \(path)")
            try check(curve.keys.count == lane.points.count && curve.keys.count > 2 &&
                      lane.points.first?.frame == Double(ref.start) && lane.points.last?.frame == Double(ref.end + 1),
                      "\(label) \(name) key count or closing key on axis \(lane.axis)")
            for (key, point) in zip(curve.keys, lane.points) {
                let tick = TimeClock.secondsToTicks(point.frame / Double(clip.fps))
                guard key.tick == tick, case .scalar(let value) = key.value else {
                    throw Problem("\(label) \(name) wrong location timing or value type at \(point.frame)")
                }
                try report.measure("\(label)/\(name)/key-\(lane.axis)", abs(value - point.value),
                                   goalLimit, Int(point.frame.rounded()))
            }
        }
    }
    var rows = [Frame]()
    for f in ref.start...(ref.end + 1) {
        let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot: doc, clipID: active, frame: f)
        try check(!result.hasErrors, "\(label) frame \(f) animation \(result.diagnostics)")
        let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: doc, pose: result.pose)
        let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: result.pose, objectWorldMatrices: worlds)
        if let failure = solved.failure { throw Problem("\(label) frame \(f) skeleton \(failure)") }
        var bones = [String: Pair]()
        for name in names {
            let (id, joint) = try need(links[name], name)
            let p = try position(worlds[id]), q = try position(solved.jointWorldMatrices[joint])
            bones[name] = Pair(goal: p, tip: q)
            try report.measure("\(label)/\(name)/reach", simd_distance(vector(p), vector(q)), tipLimit, f)
        }
        rows.append(Frame(frame: f, bones: bones))
    }
    try save(rows, to: dir.appendingPathComponent(label + ".json"))
    return rows
}

private func compare(_ a: [Frame], _ b: [Frame], _ label: String, _ report: inout Summary,
                     edit: Bool = false) throws {
    let first = report.first, closing = report.closing
    try check(a.count == closing-first+1 && b.count == a.count, "\(label) frame count")
    for index in a.indices {
        let f = first + index
        try check(a[index].frame == f && b[index].frame == f, "\(label) frame order at \(f)")
        for name in names {
            let left = try need(a[index].bones[name], name), right = try need(b[index].bones[name], name)
            let dg = try simd_distance(vector(left.goal), vector(right.goal))
            let dt = try simd_distance(vector(left.tip), vector(right.tip))
            if edit && name == report.edit.bone && f > first && f < closing {
                if f == report.edit.frame {
                    report.editMeters[label] = ["goal": dg, "tip": dt]
                    if dg <= minMotion || dt <= minMotion {
                        report.failures.append("\(label) insufficient hand motion at \(f): \(dg), \(dt)")
                    }
                    let targetError = abs(dg - report.edit.step)
                    try report.measure("\(label)/edit-size", targetError, 2 * goalLimit, f)
                }
                continue
            }
            try report.measure("\(label)/\(name)/goal", dg, goalLimit, f)
            try report.measure("\(label)/\(name)/head", dt, tipLimit, f)
        }
    }
}

private func roundTrip(_ file: String, _ ref: Reference, _ dir: URL,
                       _ report: inout Summary) throws -> (direct: [Frame], reopened: [Frame]) {
    let project = try BlendProject(from: dir.appendingPathComponent(file + ".blend"))
    report.hashes[file] = project.inventory.sourceSHA256
    report.losses[file] = project.inventory.conversionLosses
    let doc = try project.convert(acceptLosses: true)
    let direct = try evaluate(doc, ref, file + "-direct", dir, &report)
    try compare(direct, ref.frames, file + "-direct-vs-Blender", &report)
    let package = dir.appendingPathComponent(file + ".macpoly")
    try PackageWriter().publishImport(doc, to: package)
    let copy = try PackageReader().read(at: package).snapshot
    try check(!copy.isReadOnly, "\(file) read-only package")
    let reopened = try evaluate(copy, ref, file + "-reopened", dir, &report)
    try compare(reopened, ref.frames, file + "-reopened-vs-Blender", &report)
    try compare(direct, reopened, file + "-direct-vs-reopened", &report)
    return (direct, reopened)
}

@main
enum HeroWalk {
    static func main() {
        do {
            try check(CommandLine.arguments.count == 2, "usage: HeroWalk RUN_DIRECTORY")
            let dir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
            let oracle = try JSONDecoder().decode(Oracle.self, from: Data(contentsOf: dir.appendingPathComponent("blender.json")))
            let r = oracle.before, e = oracle.edit
            try check(r.start == oracle.after.start && r.end == oracle.after.end && r.fps == oracle.after.fps &&
                      r.targets == oracle.after.targets && r.start >= 0 && r.end <= 1_048_574 &&
                      (1...120).contains(r.fps) && e.frame > r.start && e.frame < r.end &&
                      e.bone == "Hand.L" && (0..<3).contains(e.nativeAxis) && e.step == 0.02, "Reference metadata")
            var report = Summary(blender: oracle.blender, edit: e, first: r.start, closing: r.end+1, fps: r.fps)
            let path = dir.appendingPathComponent("summary.json")
            do {
                let original = try roundTrip("Walk", r, dir, &report)
                let edited = try roundTrip("EditedWalk", oracle.after, dir, &report)
                try check(report.hashes["Walk"] != report.hashes["EditedWalk"], "Identical .blend inputs")
                try compare(r.frames, oracle.after.frames, "Blender-edit", &report, edit: true)
                try compare(original.direct, edited.direct, "direct-edit", &report, edit: true)
                try compare(original.reopened, edited.reopened, "reopened-edit", &report, edit: true)
            } catch {
                report.failures.append(String(describing: error))
            }
            for key in report.metrics.keys.sorted() {
                guard let metric = report.metrics[key], metric.failed > 0 else { continue }
                report.failures.append("\(key) first \(metric.firstBadFrame ?? -1) max \(metric.maximum) m at \(metric.worstFrame ?? -1)")
            }
            try save(report, to: path)
            print("Frames \(report.first)...\(report.closing) at \(report.fps) fps. Motion (m) \(report.editMeters)")
            for (key, metric) in report.metrics.sorted(by: { $0.key < $1.key }) where key.contains("-vs-Blender/") {
                print("\(key) max \(metric.maximum) m at \(metric.worstFrame ?? -1)")
            }
            try check(report.failures.isEmpty, report.failures.joined(separator: "\n"))
            print("PASS \(path.path)")
        } catch {
            FileHandle.standardError.write(Data("FAIL \(error)\n".utf8))
            exit(1)
        }
    }
}
