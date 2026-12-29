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
    static func room(glassPane: Bool) throws -> RenderPacket {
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
        if glassPane { box([0.6, 0.6, 0.01], [0, 0, 2.02], glass) }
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
        let glassPane: Bool
        let rows: [Measurement]
    }

    static func main() throws {
        let args = CommandLine.arguments
        // A matched pair of high-sample controls isolates the effect of the pane.
        let curve = args.count == 7 && args[6] == "curve"
        let control = args.count == 7 && !curve
        guard args.count == 6 || curve || (control && ["glass", "open"].contains(args[6])), ["cpu", "metal", "cpu2"].contains(args[1]),
              let side = Int(args[2]), [48, 256].contains(side),
              let budget = Double(args[3]), budget.isFinite, (0...10).contains(budget),
              let start = Int(args[4]), (0...500_000).contains(start) else { throw Failure.usage }
        if (control || curve) && (args[1] == "cpu2" || side != 48 || budget != 0) { throw Failure.usage }
        let glassPane = !control || args[6] == "glass"
        let fixedSamples = control ? 2048 : 64
        let engine = args[1], packet = try room(glassPane: glassPane), clock = ProcessInfo.processInfo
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
        func measure(_ first: Int, seconds: Double, count: Int = 64) throws -> Measurement {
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
            } while seconds > 0 || samples < count
            guard samples > 0 else { throw Failure.incomplete }
            let scale = Double(batch) / Double(samples)
            let rgb = sum.flatMap { v in [Float(v.x * scale), Float(v.y * scale), Float(v.z * scale)] }
            return Measurement(start: first, samples: samples, elapsed: elapsed,
                               preparation: preparation, next: next, rgb: rgb)
        }
        _ = try measure(start, seconds: 0)
        var rows: [Measurement] = []
        if curve {
            // Reuse a prefix within each trial, never across trials. Alternate sweep order.
            let levels = [64, 128, 256, 512, 1024, 2048, 4096]
            for trial in 0..<4 {
                for count in trial.isMultiple(of: 2) ? levels : levels.reversed() {
                    rows.append(try measure(start + trial * 8192, seconds: 0, count: count))
                }
            }
        } else {
            for index in 0..<(control ? 4 : budget == 0 ? 3 : 1) {
                rows.append(try measure(start + index * fixedSamples, seconds: budget, count: fixedSamples))
            }
        }
        let report = Report(engine: engine, device: name, side: side, batch: batch, budget: budget, glassPane: glassPane, rows: rows)
        try JSONEncoder().encode(report).write(to: URL(fileURLWithPath: args[5]), options: .withoutOverwriting)
        for row in rows {
            print(name, side, row.start, row.samples, row.elapsed, row.rgb.reduce(0.0) { $0 + Double($1) } / Double(row.rgb.count))
        }
    }
}
