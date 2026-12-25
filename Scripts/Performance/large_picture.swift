// Renders one large picture in tiles and measures its time and memory.
//
//   large_picture scene.macpoly output.png width height samples
//
// Link it with the Release build of PolyMetal, PolyStorage and what they need.
import Darwin
import Foundation
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage

func used() -> Int {
    var info = task_vm_info_data_t()
    var size = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    _ = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &size)
        }
    }
    return Int(info.phys_footprint)
}

final class Peak: @unchecked Sendable {
    private let lock = NSLock()
    private var most = 0
    private let timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInteractive))
    init() {
        timer.setEventHandler { [weak self] in self?.look() }
        timer.schedule(deadline: .now(), repeating: .milliseconds(10))
        timer.resume()
    }
    func look() { lock.withLock { most = max(most, used()) } }
    func take() -> Int { lock.withLock { defer { most = 0 }; return most } }
}

let words = CommandLine.arguments
guard words.count == 6, let width = Int(words[3]), let height = Int(words[4]), let samples = Int(words[5]) else {
    print("usage: large_picture scene.macpoly output.png width height samples")
    exit(2)
}
let scene = try PackageReader().read(at: URL(fileURLWithPath: words[1])).snapshot
let packet = SceneEvaluator().evaluate(snapshot: scene, clipID: scene.renderSettings.activeClipID, frame: 0, quality: .full,
                                       aspectRatio: Double(width) / Double(height))
let tracer = try MetalPathTracer()
let peak = Peak()
// A tiny picture first, so that loading the scene onto the graphics chip is not counted as part of the large one.
let settings = PathTracerSettings(samplesPerPixel: 2, enableDenoiser: false)
try tracer.renderLarge(packet: packet, plan: .init(width: 64, height: 36), settings: settings) { _ in }
let before = used()
_ = peak.take()
let start = Date()
let file = try TilePNG(url: URL(fileURLWithPath: words[2]), width: width, height: height)
let plan = LargePicturePlan(width: width, height: height)
try tracer.renderLarge(packet: packet, plan: plan, settings: PathTracerSettings(samplesPerPixel: samples, enableDenoiser: true)) {
    try file.append(x: 0, y: $0.row, width: width, height: $0.count, rgba: $0.rgba8)
}
try file.finish()
let seconds = Date().timeIntervalSince(start), most = peak.take()
print("\(width)x\(height), \(samples) samples, \(plan.rows) rows at a time: \(String(format: "%.1f", seconds)) s.",
      "Memory: \(before >> 20) MB with the scene, \(most >> 20) MB at most, so \((most - before) >> 20) MB for the picture.")
