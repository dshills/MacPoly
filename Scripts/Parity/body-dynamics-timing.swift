import Foundation
import PolyCore
import PolyEvaluation
import simd
import Darwin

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
