import Foundation
import Metal
import simd
import PolyCore
import PolyEvaluation
import PolyStorage
import PolyMetal

/// Times the steps a person waits for in one real document. Every step runs
/// serially, so only one GPU command buffer is ever in flight.
enum SceneBenchmark {
    struct Report: Codable, Sendable {
        let scene: String
        let triangles: Int
        let instances: Int
        let timings: [String: BenchmarkSampleSummary]
    }

    static func run(_ path: String, _ options: BenchmarkOptions) -> CLIExitCode {
        let url = URL(fileURLWithPath: path)
        var timings: [String: BenchmarkSampleSummary] = [:]
        func measure<T>(_ name: String, count: Int, _ body: (Int) throws -> T) rethrows -> T? {
            var samples: [Double] = []
            var last: T?
            for i in 0..<count {
                try autoreleasepool {
                    let start = DispatchTime.now().uptimeNanoseconds
                    last = try body(i)
                    samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
                }
            }
            timings[name] = BenchmarkSampleSummary(samples: samples)
            return last
        }
        let count = options.quick ? 5 : 20
        do {
            guard let snapshot = try measure("open", count: options.quick ? 2 : 5, { _ in
                try PackageReader().read(at: url).snapshot
            }) else { return .invalidInput }
            _ = measure("evaluateCold", count: options.quick ? 2 : 5) { _ in
                SceneEvaluator().evaluate(snapshot: snapshot, frame: 0, quality: .viewport)
            }
            let evaluator = SceneEvaluator()
            let packet = evaluator.evaluate(snapshot: snapshot, frame: 0, quality: .viewport)
            _ = measure("evaluateUnchanged", count: count) { _ in
                evaluator.evaluate(snapshot: snapshot, frame: 0, quality: .viewport)
            }
            _ = measure("evaluatePlayback", count: count) { i in
                evaluator.evaluate(snapshot: snapshot, frame: i + 1, quality: .viewport)
            }
            let center = packet.sceneBounds.isValid ? packet.sceneBounds.center : .zero
            func orbit(_ i: Int) -> CameraOverride {
                let angle = Double(i) / Double(count) * 0.5
                let offset = packet.cameraPositionWorld - center
                let turned = SIMD3(offset.x * cos(angle) + offset.z * sin(angle), offset.y,
                                   offset.z * cos(angle) - offset.x * sin(angle))
                return .lookAt(eye: center + turned, target: center)
            }
            _ = measure("orbitReproject", count: count) { evaluator.reproject(packet, cameraOverride: orbit($0)) }

            if !RenderCommand.isForceNoMetalEnabled(), let device = MTLCreateSystemDefaultDevice() {
                let renderer = try measure("rendererSetup", count: 1) { _ in try OffscreenRenderer(device: device) }!
                renderer.ordersGlassLikeLiveView = true
                func draw(_ packet: RenderPacket, _ mode: ShadingMode) throws {
                    _ = try renderer.renderRGBA8SRGB(packet: packet, width: 1920, height: 1080,
                                                     shadingMode: mode, forRender: false)
                }
                _ = try measure("firstFrame", count: 1) { _ in try draw(packet, .sceneLit) }
                for (name, mode) in [("orbitSceneLit", ShadingMode.sceneLit), ("orbitMaterial", .materialPreview),
                                     ("orbitSolid", .solid)] {
                    try draw(packet, mode)
                    _ = try measure(name, count: count) { i in
                        try draw(evaluator.reproject(packet, cameraOverride: orbit(i)), mode)
                    }
                }
            }
            let report = Report(scene: url.deletingPathExtension().lastPathComponent,
                                triangles: packet.stats.visibleTriangleCount, instances: packet.instances.count,
                                timings: timings)
            let json = CLIIO.encodeJSON(report)
            if let output = options.outputPath {
                try ExportCommand.atomicWriteFile(data: Data(json.utf8), to: URL(fileURLWithPath: output), overwrite: true)
            }
            if options.json || options.outputPath == nil { CLIIO.writeStdout(json) }
            return .ok
        } catch {
            CLIIO.writeStderr("error [benchmark.scene]: \(error.localizedDescription)\n")
            return .invalidInput
        }
    }
}
