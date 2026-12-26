import MetalKit
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import XCTest

/// A foggy hall whose sunny side has three tall windows. MACPOLY_SHAFT_PICTURES names a folder that keeps the pictures, and
/// MACPOLY_SHAFT_TIMES=1 measures what the beams cost.
final class SunShaftTests: XCTestCase {
    private func hall(_ strength: Double, fog: Double = 0.09, glass: SIMD3<Double>? = nil, sun: Bool = true) -> RenderPacket {
        var scene = DocumentSnapshot.makeEmpty()
        scene.realisticSurfaces = true
        func add(_ object: SceneObject) {
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        }
        func put(_ name: String, _ size: SIMD3<Double>, _ place: SIMD3<Double>, _ material: MaterialResource) {
            let mesh = MeshHandle.cube(size: size)
            scene.meshes[mesh.meshID] = mesh
            scene.materials[material.id] = material
            add(SceneObject(name: name, collectionID: scene.rootCollectionID, transform: Transform(translation: place),
                            kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id]))))
        }
        let stone = MaterialResource(name: "Stone", baseColorFactor: [0.35, 0.33, 0.3, 1], roughnessFactor: 1)
        put("Floor", [8, 0.2, 12], [0, -0.1, 0], stone)
        put("Roof", [8, 0.2, 12], [0, 5.1, 0], stone)
        put("Back", [8, 5, 0.2], [0, 2.5, -6], stone)
        put("Shaded Side", [0.2, 5, 12], [-4, 2.5, 0], stone)
        put("Under Windows", [0.2, 2, 12], [4, 1, 0], stone)
        put("Over Windows", [0.2, 0.6, 12], [4, 4.7, 0], stone)
        for (n, z) in [-5.0, -2, 1, 4.5].enumerated() { put("Pillar \(n)", [0.2, 2.4, n == 3 ? 3 : 2], [4, 3.2, z], stone) }
        if let glass {
            put("Panes", [0.02, 2.4, 12], [4.05, 3.2, 0],
                MaterialResource(name: "Colored Glass", baseColorFactor: SIMD4(glass, 1), roughnessFactor: 0.05, transmissionFactor: 1, ior: 1.5))
        }
        if sun {
            add(SceneObject(name: "Sun", collectionID: scene.rootCollectionID, transform: CameraMath.cameraWorldTransform(eye: [10, 9, -1], target: [0, 0.5, 0]),
                            kind: .light(LightData(kind: .directional, intensity: 12))))
        }
        scene.environment.ambientIntensity = 0.15
        scene.environment.atmosphere = AtmosphereSettings(fogDensity: fog, fogColor: [0.10, 0.11, 0.13], fogHeightFalloff: 0, fogStartDistance: 0)
        scene.environment.sunShafts = strength
        return SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, cameraOverride: .lookAt(eye: [-2.4, 1.7, 5.4], target: [0.6, 2.1, -3], aspectRatio: 1.5), aspectRatio: 1.5)
    }

    private typealias Picture = (bytes: [UInt8], png: Data)
    private func check(_ name: String, _ width: Int, _ height: Int, _ draw: (RenderPacket) throws -> Picture) throws {
        func at(_ label: String, _ packet: RenderPacket) throws -> [SIMD3<Double>] {
            let made = try draw(packet)
            if let folder = ProcessInfo.processInfo.environment["MACPOLY_SHAFT_PICTURES"] {
                try made.png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("shafts-\(name)-\(label).png"))
            }
            return stride(from: 0, to: made.bytes.count, by: 4).map { SIMD3(Double(made.bytes[$0]), Double(made.bytes[$0 + 1]), Double(made.bytes[$0 + 2])) }
        }
        let off = try at("off", hall(0)), on = try at("on", hall(1))
        // Averages over 8 x 8 points, so that the grain of Realistic does not count as a beam.
        func change(_ a: [SIMD3<Double>], _ b: [SIMD3<Double>]) -> [SIMD3<Double>] {
            stride(from: 0, to: height - 7, by: 8).flatMap { y in
                stride(from: 0, to: width - 7, by: 8).map { x in
                    var sum = SIMD3<Double>.zero
                    for i in 0..<64 { let k = (y + i / 8) * width + x + i % 8; sum += b[k] - a[k] }
                    return sum / 64
                }
            }
        }
        let gain = change(off, on).map { ($0.x + $0.y + $0.z) / 3 }.sorted()
        let dark = gain[gain.count / 20], bright = gain[gain.count * 19 / 20]
        print("SHAFTS \(name): from \(dark) to \(bright) of 255")
        XCTAssertGreaterThan(bright, 10, "\(name) shows no beams")
        XCTAssertLessThan(dark, -1, "\(name) throws no shadows into the fog")

        let red = change(try at("clear", hall(0, glass: [0.95, 0.12, 0.08])), try at("colored", hall(1, glass: [0.95, 0.12, 0.08]))).map { $0.x - $0.z }.sorted()
        print("SHAFTS \(name): red over blue \(red[red.count * 19 / 20])")
        XCTAssertGreaterThan(red[red.count * 19 / 20], 3, "\(name) doesn't tint beams behind colored glass")

        func apart(_ a: RenderPacket, _ b: RenderPacket) throws -> Int { try zip(draw(a).bytes, draw(b).bytes).map { abs(Int($0) - Int($1)) }.max() ?? 0 }
        XCTAssertLessThanOrEqual(try apart(hall(1, fog: 0), hall(0, fog: 0)), 1, "\(name) changes a picture without fog")
        XCTAssertLessThanOrEqual(try apart(hall(1, sun: false), hall(0, sun: false)), 1, "\(name) changes a picture without a sun")
    }

    func testTheLiveViewDrawsSunbeams() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer(device: device)
        try check("live", 480, 320) { packet in
            let picture = try renderer.renderFrame(packet: packet, settings: RenderSettings(width: 480, height: 320))
            return (picture.rgba8SRGBBytes, picture.pngData)
        }
    }

    func testRealisticDrawsSunbeams() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing") }
        let tracer = try MetalPathTracer(device: device)
        try check("realistic", 240, 160) { packet in
            let picture = try tracer.renderFrame(packet: packet, width: 240, height: 160, settings: PathTracerSettings(samplesPerPixel: 64, maxBounces: 4, enableDenoiser: true))
            return (picture.rgba8SRGBBytes, picture.pngData)
        }
    }

    /// The time of the whole live picture at the size of a large window, with and without beams.
    @MainActor
    func testWhatBeamsCost() throws {
        guard ProcessInfo.processInfo.environment["MACPOLY_SHAFT_TIMES"] == "1" else { throw XCTSkip("Set MACPOLY_SHAFT_TIMES=1 to measure.") }
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        var times = [Double: [Double]]()
        // By turns, so that other work on this Mac meets both alike.
        for _ in 0..<5 {
            for strength in [0.0, 1] {
                let renderer = MetalViewportRenderer(device: device)
                let view = MTKView(frame: CGRect(x: 0, y: 0, width: 2560, height: 1440), device: device)
                renderer.attach(to: view)
                view.autoResizeDrawable = false
                view.drawableSize = view.bounds.size
                renderer.shadingMode = .sceneLit
                renderer.overlayContext = ViewportOverlayContext(options: .none, selection: SelectionState(), show3DCursor: false)
                renderer.currentPacket = hall(strength)
                for n in 0..<25 {
                    renderer.backingPropertiesChanged()
                    view.draw()
                    let commands = try XCTUnwrap(renderer.commandQueue?.makeCommandBuffer())
                    commands.commit()
                    commands.waitUntilCompleted()
                    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.004))
                    if n > 4 { times[strength, default: []].append(renderer.lastGPUDurationMs) }
                }
            }
        }
        let middle = times.mapValues { $0.sorted()[$0.count / 2] }, off = middle[0] ?? 0, on = middle[1] ?? 0
        print(String(format: "SHAFTS time: %.2f ms without, %.2f ms with, %+.2f ms", off, on, on - off))
    }
}
