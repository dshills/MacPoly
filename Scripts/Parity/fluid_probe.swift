import Darwin
import Foundation
import PolyCore
import PolyEvaluation
import PolyMetal
import simd

private struct Report: Codable {
    var name: String
    var resolution: Int
    var frames: Int
    var initial: FluidMetrics
    var final: FluidMetrics
    var maxDriftFraction, peakDivergence, surfaceVolumeM3: Double
    var meshVertices, activeVoxels, scratchForecastBytes, diskBytes, processPeakBytes: Int
    var solverSeconds, bakeSeconds, readSeconds: Double
}

@main enum FluidProbe {
    static func main() throws {
        let arguments = CommandLine.arguments
        guard arguments.count == 3 else { throw SimulationCacheError("Use write|verify and a destination directory.") }
        let root = URL(fileURLWithPath: arguments[2])
        let frames = 240
        var reports = [Report]()
        for n in [12,18] {
            for settings in [FluidSettings.tank(resolution: n), .plume(resolution: n)] {
                let name = settings.medium.rawValue + "-\(n)"
                let directory = root.appendingPathComponent(name)
                let source = directory.appendingPathComponent("fluid.mpvolume")
                if arguments[1] == "verify" {
                    let restored = try SparseVolume.read(from: directory.appendingPathComponent("reopened.mpvolume"))
                    let original = try SparseVolume.read(from: source)
                    guard original == restored else { throw SimulationCacheError("Volume samples changed in \(name).") }
                    continue
                }
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let broker = ResourceBroker()
                let solver = try FluidSimulation(settings: settings, resourceBroker: broker)
                var state = try solver.initialState()
                var drift = 0.0, divergence = 0.0
                let initial = state.metrics
                let begin = Date()
                for frame in 1...frames {
                    try solver.step(&state, clock: SimulationClock(frame: frame))
                    if settings.medium == .liquid {
                        drift = max(drift, abs(state.metrics.liquidVolumeM3 / initial.liquidVolumeM3 - 1))
                    }
                    divergence = max(divergence, state.metrics.maxDivergence)
                }
                let elapsed = Date().timeIntervalSince(begin)
                guard drift <= 0.02, settings.medium != .gas || state.metrics.smokeCentroidY > initial.smokeCentroidY else {
                    throw SimulationCacheError("Conservation or rise failed in \(name).")
                }
                let cache = try SimulationCache(directory: directory.appendingPathComponent("cache"), resourceBroker: broker)
                let baked = try cache.bake(solver, through: frames)
                let readBegan = Date()
                let replay = try cache.read(solver, frame: frames)
                let read = Date().timeIntervalSince(readBegan)
                let image = try state.preview(width: 256, height: 256)
                guard state == baked.state, replay == state, image == (try replay.preview(width: 256, height: 256)) else {
                    throw SimulationCacheError("Cache replay changed \(name).")
                }
                let mesh = try replay.surfaceMesh()
                for point in mesh.vertices {
                    let p = SIMD3(point.position.x, point.position.y, point.position.z)
                    guard (p - settings.origin).min() >= -settings.cellSize,
                          (p - settings.upperBound).max() <= settings.cellSize else {
                        throw SimulationCacheError("Exterior fluid exceeds one voxel.")
                    }
                }
                let volume = try replay.volume()
                try volume.write(to: source)
                try EXRFilmWriter.write(image, to: directory.appendingPathComponent("preview.exr"))
                var usage = rusage()
                guard getrusage(RUSAGE_SELF, &usage) == 0 else { throw SimulationCacheError("Could not read resident peak.") }
                let result = Report(name: name, resolution: n, frames: frames, initial: initial, final: state.metrics,
                    maxDriftFraction: drift, peakDivergence: divergence, surfaceVolumeM3: mesh.signedVolume,
                    meshVertices: mesh.vertexCount, activeVoxels: volume.grids["density"]!.indices.count,
                    scratchForecastBytes: solver.estimatedWorkingBytes, diskBytes: baked.statistics.diskBytes,
                    processPeakBytes: usage.ru_maxrss,
                    solverSeconds: elapsed, bakeSeconds: baked.statistics.elapsedSeconds, readSeconds: read)
                reports.append(result)
                print(name, "max drift", drift, "centroid", state.metrics.smokeCentroidY, "seconds", elapsed)
            }
        }
        if !reports.isEmpty {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(reports).write(to: root.appendingPathComponent("fluid-check.json"), options: .atomic)
        }
    }
}
