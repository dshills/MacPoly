// Standalone executable for unmodified Release libraries. No XCTest or internal APIs.
import Foundation
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal

@main
struct WindowRun {
    enum Failure: Error { case usage, sky, device, tile, incomplete, pixels }

    // Same camera, materials, opening and uniform light as SkyAimTests.windowRoom.
    static func room() throws -> RenderPacket {
        var scene = DocumentSnapshot.makeEmpty()
        scene.calibratedLighting = true
        let light: Float = 204.0 / 512
        var values = [Float](repeating: light, count: 256 * 128 * 4)
        for i in stride(from: 3, to: values.count, by: 4) { values[i] = 1 }
        let hdr = try HDRILoader.encodeRadianceHDR(width: 256, height: 128, float32RGBA: values)
        guard try HDRILoader.decodeRadianceHDR(data: hdr).float32RGBA == values else { throw Failure.sky }
        let image = PolyCore.ImageResource(name: "Sun.hdr", format: .hdr, width: 256, height: 128, encodedBytes: hdr)
        scene.images[image.id] = image
        scene.environment = EnvironmentSettings(ambientIntensity: 1, hdriImageID: image.id, fullSkyLight: true)
        let root = scene.rootCollectionID
        let camera = SceneObject(name: "Camera", collectionID: root,
            transform: CameraMath.cameraWorldTransform(eye: [0, 0, 1], target: .zero),
            kind: .camera(CameraData(projection: .orthographic(width: 0.5))))
        scene.renderSettings.activeCameraID = camera.id
        let chalk = MaterialResource(name: "Chalk", baseColorFactor: [0.45, 0.45, 0.45, 1], metallicFactor: 1, roughnessFactor: 0.65)
        let black = MaterialResource(name: "Dark", baseColorFactor: [0, 0, 0, 1], metallicFactor: 0, roughnessFactor: 1)
        var glass = MaterialResource(name: "Window", baseColorFactor: [1, 1, 1, 1], metallicFactor: 0, roughnessFactor: 0.02)
        glass.transmissionFactor = 1
        var objects = [camera]
        func box(_ size: SIMD3<Double>, _ place: SIMD3<Double>, _ surface: MaterialResource) {
            let shape = MeshHandle.cube(size: size)
            scene.meshes[shape.meshID] = shape
            scene.materials[surface.id] = surface
            objects.append(SceneObject(name: surface.name, collectionID: root, transform: Transform(translation: place),
                                      kind: .mesh(.init(meshID: shape.meshID, materialSlots: [surface.id]))))
        }
        box([2, 2, 0.1], [0, 0, -0.05], chalk)
        for sign: Double in [-1, 1] {
            box([2, 0.1, 2], [0, 1.05 * sign, 1], black)
            box([0.1, 2, 2], [1.05 * sign, 0, 1], black)
            box([0.7, 2, 0.04], [0.65 * sign, 0, 2.02], black)
            box([0.6, 0.7, 0.04], [0, 0.65 * sign, 2.02], black)
        }
        box([0.6, 0.6, 0.01], [0, 0, 2.02], glass)
        scene.objects = Dictionary(uniqueKeysWithValues: objects.map { ($0.id, $0) })
        scene.objectOrder = objects.map(\.id)
        scene.collections[root]?.objectIDs = objects.map(\.id)
        return SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
    }

    struct Measurement: Encodable {
        let start, samples: Int
        let elapsed, preparation, next: Double
        let rgb: [Float]
    }

    struct Report: Encodable {
        let engine, device: String
        let side, batch: Int
        let budget: Double
        let rows: [Measurement]
    }

    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 6, ["cpu", "metal", "cpu2"].contains(args[1]),
              let side = Int(args[2]), [48, 256].contains(side),
              let budget = Double(args[3]), budget.isFinite, (0...10).contains(budget),
              let start = Int(args[4]), (0...500_000).contains(start) else { throw Failure.usage }
        let engine = args[1], packet = try room(), clock = ProcessInfo.processInfo
        let cpu = CPUPathTracer(), gpu: MetalPathTracer?
        let name: String
        if engine == "metal" {
            guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw Failure.device }
            name = device.name
            gpu = try MetalPathTracer(device: device)
        } else {
            name = "CPU"
            gpu = nil
        }
        let batch = engine == "cpu2" ? 64 : 16
        let settings = PathTracerSettings(samplesPerPixel: batch, maxBounces: 4, enableDenoiser: false)
        func measure(_ first: Int, seconds: Double) throws -> Measurement {
            var sum = [SIMD3<Double>](repeating: .zero, count: side * side)
            var latest = sum, samples = 0, elapsed = 0.0, preparation = 0.0, next = 0.0
            let begin = clock.systemUptime
            repeat {
                var offset = 0, prep = 0.0
                let height = engine == "cpu2" ? 2 : side
                for y in stride(from: 0, to: side, by: height) {
                    let plan = PathTraceTilePlan(width: side, height: side, tileSize: side,
                        cropY: y, cropHeight: height, sampleStart: first + samples)
                    func collect(_ tile: PathTraceTile) throws {
                        guard tile.x == 0, tile.y == 0, tile.width == side, tile.height == height,
                              tile.beauty.count == side * height, offset == y * side else { throw Failure.tile }
                        for c in tile.beauty {
                            guard c.x.isFinite, c.y.isFinite, c.z.isFinite, min(c.x,c.y,c.z) >= 0 else { throw Failure.pixels }
                            latest[offset] = sum[offset] + SIMD3(Double(c.x), Double(c.y), Double(c.z))
                            offset += 1
                        }
                    }
                    let metrics: PathTraceTileMetrics
                    if let gpu {
                        metrics = try gpu.renderTiles(packet: packet, settings: settings, plan: plan, consume: collect)
                    } else {
                        metrics = try cpu.renderTiles(packet: packet, settings: settings, plan: plan, consume: collect)
                    }
                    guard metrics.completedTiles == 1, metrics.resumedTiles == 0, metrics.retriedTiles == 0 else { throw Failure.incomplete }
                    prep += metrics.preparationMilliseconds / 1000
                }
                guard offset == sum.count else { throw Failure.incomplete }
                next = clock.systemUptime - begin
                if seconds > 0 && next > seconds { break }
                guard samples + batch <= 65536 else { throw Failure.incomplete }
                swap(&sum, &latest)
                samples += batch
                preparation += prep
                elapsed = next
            } while seconds > 0 || samples < 64
            guard samples > 0 else { throw Failure.incomplete }
            let scale = Double(batch) / Double(samples)
            let rgb = sum.flatMap { v in [Float(v.x * scale), Float(v.y * scale), Float(v.z * scale)] }
            return Measurement(start: first, samples: samples, elapsed: elapsed,
                               preparation: preparation, next: next, rgb: rgb)
        }
        _ = try measure(start, seconds: 0)
        let rows = try (0..<(budget == 0 ? 3 : 1)).map { try measure(start + $0 * 64, seconds: budget) }
        let report = Report(engine: engine, device: name, side: side, batch: batch, budget: budget, rows: rows)
        try JSONEncoder().encode(report).write(to: URL(fileURLWithPath: args[5]), options: .withoutOverwriting)
        for row in rows {
            print(name, side, row.start, row.samples, row.elapsed, row.rgb.reduce(0.0) { $0 + Double($1) } / Double(row.rgb.count))
        }
    }
}
