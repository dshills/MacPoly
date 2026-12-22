import CryptoKit
import Darwin
import Foundation
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage

// Headless throughput only. No window, event delivery or display presentation.
// Each workload runs in a fresh process to isolate its footprint high-water mark.
struct Memory: Encodable {
    let footprint, peakFootprint, metalAllocated: UInt64

    init(_ device: any MTLDevice) {
        var vm = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<natural_t>.stride)
        let result = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        precondition(result == KERN_SUCCESS && vm.phys_footprint > 0)
        footprint = vm.phys_footprint
        peakFootprint = max(footprint, UInt64(max(0, vm.ledger_phys_footprint_peak)))
        metalAllocated = UInt64(device.currentAllocatedSize)
    }
}

struct Sample: Encodable {
    let frame: Int
    let evaluationMS, totalMS: Double
    let memory: Memory
    let pixelsSHA256: String?
}

struct Run: Encodable {
    let mode, device, os: String
    let ramBytes: UInt64
    let lowPowerMode: Bool
    let initialThermalState, finalThermalState: Int
    let resolution = [1920, 1080]
    let quality = "Full raster with RGBA8 readback"
    let warmupFrames: Int
    let initial: Memory
    let samples: [Sample]
}

func run() throws {
    let args = CommandLine.arguments
    guard args.count == 4, ["playback", "edit"].contains(args[1]),
          let count = Int(args[2]), (24...100_000).contains(count), count.isMultiple(of: 24) else {
        print("Expected playback|edit, a multiple of 24 from 24 to 100000, and a JSON output path.")
        exit(2)
    }
    let editing = args[1] == "edit"
    let path = "Examples/KineticOrreryTrackedCameraStudio.macpoly"
    let scene = try PackageReader().read(at: URL(fileURLWithPath: path)).snapshot
    let base = scene.objects.values.first { $0.name == "OrreryBase" }!
    let clip = scene.clips[scene.renderSettings.activeClipID!]!
    precondition(clip.startFrame == 0 && clip.endFrame == 95)
    let history = TransactionHistory(initialSnapshot: scene, budgetBytes: 32 << 20)
    let evaluator = SceneEvaluator()
    let renderer = try OffscreenRenderer()
    let system = ProcessInfo.processInfo
    let thermal = system.thermalState.rawValue
    var initial: Memory?
    var samples = [Sample]()
    samples.reserveCapacity(count)
    let warmup = 24
    for i in -warmup..<count {
        if i == 0 { initial = Memory(renderer.device) }
        let step = (i + warmup) % 24
        let frame = editing ? 0 : (i + 96) % 96
        var moved = base.transform
        let outbound = i < 0 || (i / 24).isMultiple(of: 2)
        moved.translation.x += Double(outbound ? step + 1 : 23 - step) / 48
        if editing && step == 0 { try history.beginPreview(label: "Move Orrery Base").get() }
        let before = history.currentSnapshot.objects[base.id]?.transform
        let (evaluation, total, digest) = try autoreleasepool { () -> (Double, Double, String?) in
            let start = DispatchTime.now().uptimeNanoseconds
            if editing {
                _ = try history.updatePreview(command: .setTransform(objectID: base.id, transform: moved)).get()
            }
            let packet = evaluator.evaluate(snapshot: history.effectiveSnapshot, frame: frame,
                                            quality: .full, aspectRatio: 16.0 / 9)
            let evaluated = DispatchTime.now().uptimeNanoseconds
            let rgba = try renderer.renderRGBA8SRGB(packet: packet, width: 1920, height: 1080)
            let end = DispatchTime.now().uptimeNanoseconds
            precondition(!packet.hasBlockingErrors && !packet.instances.isEmpty)
            precondition(packet.evaluatedTick == clip.tick(atFrame: frame) && rgba.count == 1920 * 1080 * 4)
            if editing { precondition(packet.worldMatrices[base.id] == moved.matrix) }
            // Hash first and last frames of each second outside the measured interval.
            var digest: String?
            if step == 0 || step == 23 {
                digest = SHA256.hash(data: Data(rgba)).map { String(format: "%02x", $0) }.joined()
            }
            return (Double(evaluated - start) / 1e6, Double(end - start) / 1e6, digest)
        }
        if editing && step == 23 {
            if i < 0 {
                history.cancelPreview()
                precondition(history.effectiveSnapshot.objects[base.id]?.transform == base.transform)
            } else {
                precondition(history.commitPreview().isCommitted)
                _ = try history.undo().get()
                precondition(history.currentSnapshot.objects[base.id]?.transform == before)
                _ = try history.redo().get()
                precondition(history.currentSnapshot.objects[base.id]?.transform == moved)
            }
        }
        if i >= 0 {
            samples.append(Sample(frame: frame, evaluationMS: evaluation, totalMS: total,
                                  memory: Memory(renderer.device), pixelsSHA256: digest))
        }
    }
    precondition(Set(samples.compactMap(\.pixelsSHA256)).count > 1, "The rendered image never changed.")
    let report = Run(mode: args[1], device: renderer.device.name, os: system.operatingSystemVersionString,
                     ramBytes: system.physicalMemory, lowPowerMode: system.isLowPowerModeEnabled,
                     initialThermalState: thermal, finalThermalState: system.thermalState.rawValue,
                     warmupFrames: warmup, initial: initial!, samples: samples)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(report).write(to: URL(fileURLWithPath: args[3]), options: .atomic)
}
try run()
