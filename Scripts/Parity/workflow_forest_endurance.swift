// CPU-only driver for workflow_forest_endurance.py. Keep the evaluator warm across reopens.
import Darwin
import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage

private enum Failure: Error {
    case fixture, memory, load, history(Int), geometry(Int, Int, Int), save, conflict
}

private struct Edit {
    let density, radius: Int // hundredths
    static let original = Edit(density: 98, radius: 43)
    init(density: Int, radius: Int) {
        self.density = density
        self.radius = radius
    }

    // Sweep through a fixed working set. Move the starting point so adjacent saves differ.
    init(_ index: Int) {
        density = 55 + index % 30
        radius = 43 + index / 2
    }

    func count(_ frame: Int) -> Int {
        min(860, (860 * (density + 2 + frame) + 50) / 100)
    }
}

private struct SeekStats: Encodable {
    let frame: Int
    let processMS, queueMS: Double
    let meshEvaluations, meshCacheHits, displayTriangulations, displayCacheHits: Int
    let cachedMeshCount, estimatedCacheBytes: Int

    init(frame: Int, cpu: UInt64, stats: EvaluationStats) {
        self.frame = frame
        processMS = Double(cpu) / 1e6
        queueMS = stats.queueWaitMilliseconds
        meshEvaluations = stats.meshEvaluations
        meshCacheHits = stats.meshCacheHits
        displayTriangulations = stats.displayTriangulations
        displayCacheHits = stats.displayCacheHits
        cachedMeshCount = stats.cachedMeshCount
        estimatedCacheBytes = stats.estimatedCacheBytes
    }
}

private struct Block: Encodable {
    var editMS: [Double] = []
    var undoMS: [Double] = []
    var redoMS: [Double] = []
    var seekMS: [Double] = []
    var seekStats: [SeekStats] = []
    var hostLoad1m = 0.0
    var counts: [Int] = []
    var generation: UInt64 = 0
    var footprintBytes: UInt64 = 0
    var peakBytes: UInt64 = 0
    var cacheBytes = 0
    var historyBytes = 0
    var saveMS = 0.0
    var reopenMS = 0.0
}

private func footprint() throws -> (UInt64, UInt64) {
    var vm = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<natural_t>.stride)
    let result = withUnsafeMutablePointer(to: &vm) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    guard result == KERN_SUCCESS, vm.phys_footprint > 0 else { throw Failure.memory }
    return (vm.phys_footprint, max(vm.phys_footprint, UInt64(max(0, vm.ledger_phys_footprint_peak))))
}

private func timed<T>(_ body: () throws -> T) rethrows -> (T, Double) {
    let start = DispatchTime.now().uptimeNanoseconds
    let result = try body()
    return (result, Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
}

@main private enum Endurance {
    static func main() {
        do { try run() } catch {
            FileHandle.standardError.write(Data("Forest endurance failed: \(error)\n".utf8))
            exit(1)
        }
    }

    static func run() throws {
        guard CommandLine.arguments.count == 3, let sessions = Int(CommandLine.arguments[2]),
              (12...240).contains(sessions) else { throw Failure.fixture }
        let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let target = out.appendingPathComponent("Working.macpoly")
        let manifest = target.appendingPathComponent("manifest.json")
        let source = URL(fileURLWithPath: "docs/milestones/P06-AutumnIsland.macpoly")
        var scene = try PackageReader().read(at: source).snapshot
        let reference = SceneEvaluator(mode: .reference, maxConcurrentBranches: 2)
        let initial = reference.evaluate(snapshot: scene, frame: 0, quality: .full)
        guard !FileManager.default.fileExists(atPath: target.path), !scene.isReadOnly, scene.generation > 0,
              !initial.hasBlockingErrors, initial.instanceBatches.count == 1,
              let original = initial.instanceBatches.first, original.placements.count == 860,
              Set(original.placements.map(\.stableID)).count == 860,
              let host = scene.objects[original.prototype.objectID], host.name == "Autumn Island",
              let graph = host.kind.meshData?.geometryGraph,
              let scatter = graph.nodes.firstIndex(where: { $0.name == "Scatter" }),
              let crown = graph.nodes.firstIndex(where: { $0.name == "Crown" }) else { throw Failure.fixture }

        let live = SceneEvaluator(maxConcurrentBranches: 2)
        func inspect(_ packet: RenderPacket, _ edit: Edit, _ frame: Int, _ cycle: Int) throws -> Int {
            let expected = edit.count(frame)
            guard !packet.hasBlockingErrors, packet.evaluatedTick == TimeClock.frameToTicks(frame: frame, fps: 24),
                  packet.instanceBatches.count == 1, let batch = packet.instanceBatches.first,
                  batch.prototype.objectID == host.id, batch.prototype.worldMatrix == original.prototype.worldMatrix,
                  batch.placements.count == expected, original.placements.starts(with: batch.placements),
                  let mesh = packet.meshes[batch.prototype.contentKey]?.meshHandle, mesh.faceCount == 26,
                  let radius = mesh.vertices.map({ hypot($0.position.x, $0.position.z) }).max(),
                  abs(radius - Double(edit.radius) / 100) < 1e-5 else {
                throw Failure.geometry(cycle, frame, expected)
            }
            return batch.placements.count
        }
        var prior = Edit.original
        var samples: [Block] = []
        samples.reserveCapacity(sessions)
        for block in 0..<sessions {
            var sample = Block()
            sample.seekStats.reserveCapacity(80)
            guard getloadavg(&sample.hostLoad1m, 1) == 1 else { throw Failure.load }
            try autoreleasepool {
                let history = TransactionHistory(initialSnapshot: scene)
                func evaluate(_ frame: Int) -> RenderPacket {
                    live.evaluate(snapshot: history.committedSnapshot, frame: frame, quality: .full)
                }
                for step in 0..<40 {
                    try autoreleasepool {
                        let cycle = 40 * block + step
                        let index = (step + block * 7) % 40
                        let frame = index * 7 % 11
                        let next = Edit(index)
                        let old = history.committedSnapshot
                        guard var graph = old.objects[host.id]?.kind.meshData?.geometryGraph else { throw Failure.fixture }
                        let (edited, editMS) = try timed {
                            try graph.nodes[scatter].fields?.editSocket(id: "density", value: .float(Double(next.density) / 100))
                            graph.nodes[crown].parameters["radius"] = .float(Double(next.radius) / 100)
                            guard history.commit(command: .setGeometryGraph(objectID: host.id, graph: graph)).isCommitted
                            else { throw Failure.history(cycle) }
                            return evaluate(frame)
                        }
                        sample.editMS.append(editMS)
                        sample.counts.append(try inspect(edited, next, frame, cycle))
                        let (undone, undoMS) = try timed {
                            _ = try history.undo().get()
                            return evaluate(frame)
                        }
                        guard history.committedSnapshot.revision == old.revision,
                              history.committedSnapshot.objects[host.id] == old.objects[host.id] else {
                            throw Failure.history(cycle)
                        }
                        sample.undoMS.append(undoMS)
                        sample.counts.append(try inspect(undone, prior, frame, cycle))
                        let (redone, redoMS) = try timed {
                            _ = try history.redo().get()
                            return evaluate(frame)
                        }
                        guard history.undoCount == step + 1, !history.canRedo, history.isDirty,
                              history.committedSnapshot.objects[host.id]?.kind.meshData?.geometryGraph == graph else {
                            throw Failure.history(cycle)
                        }
                        sample.redoMS.append(redoMS)
                        sample.counts.append(try inspect(redone, next, frame, cycle))
                        for seek in [(frame + 4) % 11, (frame + 9) % 11] {
                            let start = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
                            let (packet, ms) = timed { evaluate(seek) }
                            let cpu = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - start
                            sample.seekStats.append(SeekStats(frame: seek, cpu: cpu, stats: packet.stats))
                            sample.seekMS.append(ms)
                            sample.counts.append(try inspect(packet, next, seek, cycle))
                        }
                        prior = next
                    }
                }
                sample.historyBytes = history.totalHistoryBytes
                let committed = history.committedSnapshot
                let (saved, saveMS) = try timed { try PackageWriter().write(snapshot: committed, to: target) }
                sample.saveMS = saveMS
                guard saved.generation == scene.generation + 1 else { throw Failure.save }
                history.markSaved(revision: committed.revision, newGeneration: saved.generation)
                let priorManifest = try Data(contentsOf: manifest)
                do {
                    _ = try PackageWriter().write(snapshot: scene, to: target)
                    throw Failure.conflict
                } catch StorageError.externalConflict(let expected, let actual, _) {
                    guard expected == scene.generation, actual == saved.generation else { throw Failure.conflict }
                }
                let (loaded, reopenMS) = try timed { try PackageReader().read(at: target).snapshot }
                sample.reopenMS = reopenMS
                guard !history.isDirty, !loaded.isReadOnly, loaded.generation == saved.generation,
                      loaded.documentID == scene.documentID, loaded.semanticHash() == committed.semanticHash(),
                      try Data(contentsOf: manifest) == priorManifest else { throw Failure.save }
                scene = loaded
                sample.generation = loaded.generation
                let frame = block % 11
                let check = reference.evaluate(snapshot: loaded, frame: frame, quality: .full)
                sample.counts.append(try inspect(check, prior, frame, 40 * (block + 1)))
            }
            // Always sample at the same point after releasing this session's undo stack.
            sample.cacheBytes = live.cacheSummary().estimatedCacheBytes
            (sample.footprintBytes, sample.peakBytes) = try footprint()
            samples.append(sample)
            print("Session \(block + 1): \(sample.footprintBytes) bytes, cache estimate \(sample.cacheBytes)")
        }
        try JSONEncoder().encode(samples).write(to: out.appendingPathComponent("samples.json"), options: .withoutOverwriting)
    }
}
