import Foundation
import PolyCore
import PolyEvaluation
import simd
import Darwin
import ImageIO

// Run each side in its own process so peak resident memory has a fresh baseline.
let on = CommandLine.arguments.contains("--on")
let live = !CommandLine.arguments.contains("--no-render")
func stamp() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
func ms(_ start: UInt64) -> Double { Double(stamp() - start) / 1e6 }
func p95(_ row: [Double]) -> Double { row.sorted()[Int(ceil(Double(row.count)*0.95))-1] }
func footprint() -> Int {
    var size = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.stride)
    var info = mach_task_basic_info()
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
            task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &size)
        }
    }
    precondition(result == KERN_SUCCESS)
    return Int(info.resident_size)
}
// Additional M12 coverage. Keep the original two-helper timing fixture below
// separate from the full-preset, layered single- and two-character samples.
if let flag = CommandLine.arguments.firstIndex(of: "--natural") {
    let dir = URL(fileURLWithPath: CommandLine.arguments[flag+1], isDirectory: true)
    let side = on ? "on" : "off"
    func actor(_ first: Bool) throws -> StudioCharacter {
        var draft = first ? StudioCharacter(.theo) : StudioCharacter(.kai)
        draft.motion = .jump
        draft.fittings.outerwear = first ? .shirt : .jacket
        draft.fittings.gloves = true
        draft.fittings.boots = true
        draft.layers = .layered
        return try on ? draft.applyingDynamicsPreset(.naturalV1) : draft
    }
    for count in 1...2 {
        let a = try actor(true)
        let b = try actor(false)
        let start = stamp()
        let first = try a.make(at: [count == 1 ? 0 : -0.58, 0, 0])
        var snapshot = first.scene
        let id = first.clipID!
        var last = snapshot.clips[id]!.endFrame
        if count == 2 {
            let second = try b.make(in: snapshot, at: [0.58, 0, 0])
            snapshot = second.scene
            // Studio makes independent actions. Play both on one timebase
            // for this measurement without changing either saved recipe.
            let other = snapshot.clips[second.clipID!]!
            var clip = snapshot.clips[id]!
            // Different leg lengths produce different flight times.
            // Keep each take intact and sample only their shared duration.
            precondition(clip.fps == other.fps)
            print("Jump end frames", clip.endFrame, other.endFrame)
            last = min(last, other.endFrame)
            clip.tracks.append(contentsOf: other.tracks)
            snapshot.clips[id] = clip
        }
        let helpers = snapshot.skeletons.values.reduce(0) { $0 + ($1.bodyDynamics?.count ?? 0) }
        precondition(helpers == (on ? 12 * count : 0))
        print(side, count, "helpers", helpers, "make ms", ms(start))
        let evaluator = SceneEvaluator()
        for pass in 0...1 {
            var wall = [Double]()
            for i in 0...last {
                let t = stamp()
                _ = evaluator.evaluate(snapshot: snapshot, clipID: id, frame: (i * 17) % (last + 1), quality: .full)
                wall.append(ms(t))
            }
            print(side, count, "pass", pass, "scene seek p95 ms", p95(wall), "cache bytes",
                  evaluator.cacheSummary().estimatedCacheBytes, "rss", footprint())
        }
        if count == 1 { try a.encoded().write(to: dir.appendingPathComponent(side + ".mpcharacter")) }
        let region = BoundingBox3d(min: [-1.3, -0.1, -0.6], max: [1.3, 2.5, 0.6])
        var draws = [Double]()
        for frame in [0, 7, 8, 9, 15, 21, 28, 34, 38, last] {
            let t = stamp()
            let image = try StudioSoftwarePreview.draw(snapshot, frame: frame, azimuth: 20,
                                                       region: region, width: 720, height: 720)
            draws.append(ms(t))
            if count == 2 {
                let name = dir.appendingPathComponent("\(side)-\(frame).png")
                let dest = CGImageDestinationCreateWithURL(name as CFURL, "public.png" as CFString, 1, nil)!
                CGImageDestinationAddImage(dest, image, nil)
                precondition(CGImageDestinationFinalize(dest))
            }
        }
        print(side, count, "software 720 square 10 draws fps", 10000 / draws.reduce(0,+))
        fflush(nil)
    }
    exit(0)
}
var draft = StudioCharacter(.kai)
draft.name = "Morgan"
draft.height = 1.76
draft.top = [0.04,0.31,0.37]
draft.motion = .jump
draft.fittings.outerwear = .shirt
draft.fittings.sleeves = 0.25
draft.fittings.ease = 0.16
let made = try draft.make()
let id = made.clipID!
var opt = BreastDynamics()
opt.enabled = on
opt.shape.projection = 0.6
let setup = try opt.prepare(draft, in: made.scene, body: made.bodyID)
let prior = footprint()
let t = stamp()
let scene = try setup.animated([id])
let elapsed = ms(t), resident = footprint()
let rig = scene.skeletons[made.skeletonID]!
let human = try HumanBones(rig)
let clip = scene.clips[id]!
let region = BoundingBox3d(min: [-0.6,0.58,-0.48], max: [0.6,2.08,0.48])
if !live {
    let evaluator = SceneEvaluator()
    for frame in 0..<42 { _ = evaluator.evaluate(snapshot: scene, clipID: id, frame: frame, quality: .full) }
    print("full scene cache bytes", evaluator.cacheSummary().estimatedCacheBytes)
}
print("enabled",on,"cold solve & keys ms",elapsed,"retained RSS delta bytes",resident-prior)
// The paired pass alternates draw order at each frame. Compare process
// CPU time separately from elapsed latency, which includes scheduling.
if CommandLine.arguments.contains("--paired") {
    precondition(on && live)
    opt.enabled = false
    let off = try opt.prepare(draft, in: made.scene, body: made.bodyID).animated([id])
    var checksum = 0
    for round in 0...5 {
        var wall = [[Double](), [Double]()], cpu = wall
        for i in 0..<300 {
            for j in 0...1 {
                let side = (round + i + j) % 2
                let start = stamp()
                let c = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
                let image = try StudioSoftwarePreview.draw(side == 0 ? off : scene, frame: i % 41,
                                                           azimuth: 56, region: region, width: 400, height: 500)
                checksum += image.width
                cpu[side].append(Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - c) / 1e6)
                wall[side].append(ms(start))
            }
        }
        print("round", round, "cpu p95 ms", p95(cpu[0]), p95(cpu[1]), "added", p95(cpu[1])-p95(cpu[0]),
              "wall p95 ms", p95(wall[0]), p95(wall[1]), "fps", 300000/wall[0].reduce(0,+), 300000/wall[1].reduce(0,+))
        fflush(nil)
    }
    print("checksum", checksum)
    exit(0)
}
var checksum = 0.0
for round in 0...5 {
    var frameMS = [Double](), seekMS = [Double]()
    let start = stamp()
    for frame in 0..<300 {
        let f = frame % 41
        let at = stamp()
        if live {
            let img = try StudioSoftwarePreview.draw(scene, frame: f, azimuth: 56, region: region, width: 400, height: 500)
            checksum += Double(img.width)
        } else {
            let p = AnimationEvaluator.evaluate(snapshot: scene, clipID: id, frame: f)
            let world = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: p)
            let sk = SkinningEvaluator.evaluateSkeleton(rig, pose: p, objectWorldMatrices: world)
            checksum += sk.jointWorldMatrices[human.chest]!.columns.3.y
        }
        frameMS.append(ms(at))
    }
    let fps = 300000 / ms(start)
    for i in 0..<300 {
        let at = stamp()
        let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: id, frame: (i * 17) % 41)
        checksum += pose.jointTranslations[human.hips]?.y ?? 0
        seekMS.append(ms(at))
    }
    print("round",round,"p95 ms",p95(frameMS),"fps",fps,"random pose p95 ms",p95(seekMS))
    fflush(nil)
}
if on {
    var requested: UInt64?
    do {
        _ = try DynamicMotion(scene: setup.scene, rigID: setup.rigID, clipID: id, controls: setup.controls,
                              cancelled: { if requested == nil { requested = stamp() }; return true })
        fatalError("Cancellation ignored")
    } catch is CancellationError { print("cancel acknowledgement ms",ms(requested!)) }
}
var usage = rusage()
getrusage(RUSAGE_SELF, &usage)
print("peak resident bytes",usage.ru_maxrss,"checksum",checksum)
