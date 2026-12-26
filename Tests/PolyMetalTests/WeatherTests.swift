import Metal
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import simd
import XCTest

final class WeatherTests: XCTestCase {
    /// A wide floor and a wide roof three meters above it. The camera stands below the roof or outside.
    private func scene(_ weather: WeatherSettings?) -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeEmpty()
        let gray = MaterialResource(name: "Stone", baseColorFactor: [0.4, 0.4, 0.4, 1], roughnessFactor: 0.8)
        scene.materials[gray.id] = gray
        for (name, size, place) in [("Floor", SIMD3(120.0, 0.1, 120.0), SIMD3(0.0, -0.05, 0.0)), ("Roof", SIMD3(30, 0.1, 30), SIMD3(0, 3, 0))] {
            let mesh = MeshHandle.cube(size: size)
            scene.meshes[mesh.meshID] = mesh
            let object = SceneObject(name: name, collectionID: scene.rootCollectionID, transform: Transform(translation: place),
                                     kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [gray.id])))
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        }
        scene.environment.ambientIntensity = 1
        scene.environment.weather = weather
        return scene
    }

    private func packet(_ weather: WeatherSettings?, frame: Int64 = 12, below: Bool, x: Double = 0, height: Int = 120) -> RenderPacket {
        let view: CameraOverride = below ? .lookAt(eye: [x, 1.6, 3], target: [x, 0, 0], aspectRatio: 1.5) : .lookAt(eye: [x, 1.6, 40], target: [x, 1.5, 60], aspectRatio: 1.5)
        return SceneEvaluator().evaluate(snapshot: scene(weather), frame: Int(frame), quality: .full, cameraOverride: view, aspectRatio: 1.5)
    }

    private func live(_ packet: RenderPacket) throws -> [UInt8] {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        return try OffscreenRenderer(device: device).renderFrame(packet: packet, settings: RenderSettings(width: 180, height: 120)).rgba8SRGBBytes
    }

    private func traced(_ packet: RenderPacket) throws -> [UInt8] {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires Metal ray tracing.") }
        return try MetalPathTracer(device: device).renderFrame(packet: packet, width: 180, height: 120,
                                                               settings: .init(samplesPerPixel: 4, maxBounces: 2, enableDenoiser: true)).rgba8SRGBBytes
    }

    private func changed(_ a: [UInt8], _ b: [UInt8], by limit: Int = 3) -> Double {
        var count = 0
        for i in stride(from: 0, to: a.count, by: 4) where (0..<3).contains(where: { abs(Int(a[i + $0]) - Int(b[i + $0])) > limit }) { count += 1 }
        return Double(count) * 4 / Double(a.count)
    }

    func testTheSameFrameHasTheSameWeather() throws {
        for kind in WeatherSettings.Kind.allCases {
            let weather = WeatherSettings(kind: kind, amount: 0.9)
            for picture in [live, traced] {
                let fair = try picture(packet(nil, below: false)), first = try picture(packet(weather, below: false))
                XCTAssertGreaterThan(changed(fair, first), 0.02, "\(kind) shows")
                XCTAssertEqual(try picture(packet(weather, below: false)), first)
                XCTAssertGreaterThan(changed(first, try picture(packet(weather, frame: 13, below: false))), 0.01, "\(kind) moves")
            }
        }
    }

    /// Also in a storm, which leans the rain but not into the middle of a wide roof.
    func testItIsDryBelowARoof() throws {
        for weather in [WeatherSettings(kind: .rain, amount: 1, windSpeed: 13), WeatherSettings(kind: .snow, amount: 1, windSpeed: 13)] {
            XCTAssertEqual(changed(try live(packet(nil, below: true)), try live(packet(weather, below: true))), 0, "\(weather.kind)")
            var dry = weather
            dry.wetness = 0
            XCTAssertEqual(changed(try traced(packet(nil, below: true)), try traced(packet(dry, below: true))), 0, "\(weather.kind)")
        }
    }

    func testRainMakesOpenGroundWet() throws {
        var dry = WeatherSettings(kind: .rain, amount: 0)
        dry.wetness = 0
        var wet = dry
        wet.wetness = 1
        for picture in [live, traced] {
            XCTAssertGreaterThan(changed(try picture(packet(dry, below: false)), try picture(packet(wet, below: false)), by: 8), 0.2)
        }
    }

    /// Projects without weather go the way they always went, also after it has stopped.
    func testFairWeatherLeavesNoTrace() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer(device: device), settings = RenderSettings(width: 180, height: 120)
        func picture(_ weather: WeatherSettings?) throws -> [UInt8] { try renderer.renderFrame(packet: packet(weather, below: false), settings: settings).rgba8SRGBBytes }
        let before = try picture(nil)
        _ = try picture(WeatherSettings(kind: .rain, amount: 1))
        XCTAssertEqual(try picture(nil), before)
        guard device.supportsRaytracing else { return }
        let tracer = try MetalPathTracer(device: device)
        func finished(_ weather: WeatherSettings?) throws -> [UInt8] {
            try tracer.renderFrame(packet: packet(weather, below: false), width: 180, height: 120, settings: .init(samplesPerPixel: 2, maxBounces: 2)).rgba8SRGBBytes
        }
        let clean = try finished(nil)
        _ = try finished(WeatherSettings(kind: .rain, amount: 1))
        XCTAssertEqual(try finished(nil), clean)
    }

    /// Large pictures get their weather in strips. Where two meet there may be no seam.
    func testStripsMatchTheWholePicture() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires Metal ray tracing.") }
        let tracer = try MetalPathTracer(device: device), packet = packet(WeatherSettings(kind: .rain, amount: 1), below: false)
        func drawn(_ rows: [Int]) throws -> [SIMD4<Float>] {
            var top = 0, all: [SIMD4<Float>] = []
            for count in rows {
                var part = [SIMD4<Float>](repeating: SIMD4(0.1, 0.1, 0.1, 1), count: 180 * count)
                try tracer.drawWeather(on: &part, part: InkPart(left: 0, top: top, width: 180, height: count, fullWidth: 180, fullHeight: 120), packet: packet, forRender: true)
                all += part
                top += count
            }
            return all
        }
        let whole = try drawn([120]), strips = try drawn([37, 50, 33])
        XCTAssertGreaterThan(whole.count { abs($0.x - 0.1) > 0.01 }, 300)
        XCTAssertLessThan(zip(whole, strips).count { simd_reduce_max(simd_abs($0 - $1)) > 0.02 }, 22, "At most a pixel in a thousand may round the other way.")
    }

    /// Drops stay at their place in the world while the camera moves through them.
    func testDropsStayWhereTheyAreWhenTheCameraMoves() {
        for kind in WeatherSettings.Kind.allCases {
            let weather = WeatherSettings(kind: kind, amount: 0.7, windSpeed: 6, windDirection: 130)
            func places(_ eye: SIMD3<Double>, _ ahead: SIMD3<Double>) -> [(SIMD3<Double>, Double)] {
                WeatherField(weather, seconds: 7.3, camera: eye, forward: ahead).drops.map {
                    let side = Double($0.uniforms.box.x), start = SIMD3<Double>($0.uniforms.start.x.d, $0.uniforms.start.y.d, $0.uniforms.start.z.d)
                    let center = SIMD3<Double>($0.uniforms.center.x.d, $0.uniforms.center.y.d, $0.uniforms.center.z.d)
                    return (eye + center + (start - 0.5) * side, side)
                }
            }
            for (a, b) in zip(places([1, 2, 3], [0, 0, -1]), places([4.7, 2.4, -9], [0.6, 0, -0.8])) {
                let boxes = (a.0 - b.0) / a.1
                XCTAssertLessThan(simd_reduce_max(simd_abs(boxes - boxes.rounded(.toNearestOrAwayFromZero))), 1e-4, "\(kind)")
            }
        }
    }

    func testWeatherIsNoPartOfTheScene() {
        let fair = packet(nil, below: false), rain = packet(WeatherSettings(kind: .rain), below: false)
        XCTAssertEqual(rain.stats.visibleTriangleCount, fair.stats.visibleTriangleCount)
        XCTAssertEqual(rain.sceneBounds.min, fair.sceneBounds.min)
        XCTAssertEqual(rain.sceneBounds.max, fair.sceneBounds.max)
    }
}

private extension Float { var d: Double { Double(self) } }
