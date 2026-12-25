import Metal
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import simd
import XCTest

/// A pool with a pale floor under a high sun. MACPOLY_WATER_PICTURES names a folder that keeps the pictures.
final class WaterLightTests: XCTestCase {
    private func pool(_ strength: Double, ior: Double = 1.33, frame: Int = 0) -> RenderPacket {
        var scene = DocumentSnapshot.makeEmpty()
        scene.realisticSurfaces = true
        func add(_ object: SceneObject) {
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        }
        func put(_ name: String, _ mesh: MeshHandle, _ material: MaterialResource, _ place: SIMD3<Double>) {
            scene.meshes[mesh.meshID] = mesh
            scene.materials[material.id] = material
            add(SceneObject(name: name, collectionID: scene.rootCollectionID, transform: Transform(translation: place),
                            kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id]))))
        }
        put("Floor", .cube(size: [6, 0.2, 6]), MaterialResource(name: "Floor", baseColorFactor: [0.6, 0.6, 0.6, 1], roughnessFactor: 1), [0, -0.9, 0])
        // A basin around it, as in a pond. A loose block of water shows its own walls from inside, and they mirror the lines.
        let rim = MaterialResource(name: "Rim", baseColorFactor: [0.6, 0.6, 0.6, 1], roughnessFactor: 1)
        for (n, side) in [-1.0, 1].enumerated() {
            put("Rim \(n)", .cube(size: [1.2, 0.74, 5.4]), rim, [side * 2.1, -0.43, 0])
            put("Rim \(n + 2)", .cube(size: [3, 0.74, 1.2]), rim, [0, -0.43, side * 2.1])
        }
        // It reaches a little into the floor and the rim, so that no two faces lie in one place.
        put("Water", .cube(size: [3.04, 0.72, 3.04]), MaterialResource(name: "Water", baseColorFactor: [1, 1, 1, 1], roughnessFactor: 0.02, transmissionFactor: 1, ior: ior), [0, -0.46, 0])
        add(SceneObject(name: "Sun", collectionID: scene.rootCollectionID, transform: Transform(translation: [0, 6, 0], rotation: .fromEulerXYZDegrees([-80, 0, 0])),
                        kind: .light(LightData(kind: .directional, intensity: 3))))
        scene.environment.ambientIntensity = 0.1
        scene.environment.waterLight = strength
        return SceneEvaluator().evaluate(snapshot: scene, frame: frame, quality: .full, cameraOverride: .lookAt(eye: [0, 5, 2.5], target: [0, -0.8, 0], aspectRatio: 1), aspectRatio: 1)
    }

    private struct Look { let bytes: [UInt8], mean: Double, spread: Double }
    /// Average and spread of green in the middle of the picture, where the pool is.
    private func look(_ bytes: [UInt8], _ size: Int) -> Look {
        var values = [Double]()
        for y in size * 2 / 5..<size * 3 / 5 { for x in size * 2 / 5..<size * 3 / 5 { values.append(Double(bytes[(y * size + x) * 4 + 1])) } }
        let mean = values.reduce(0, +) / Double(values.count)
        return Look(bytes: bytes, mean: mean, spread: (values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)).squareRoot())
    }

    private func check(_ name: String, _ size: Int, _ draw: (RenderPacket) throws -> (bytes: [UInt8], png: Data)) throws {
        func at(_ strength: Double, ior: Double = 1.33, frame: Int = 0) throws -> Look {
            let made = try draw(pool(strength, ior: ior, frame: frame))
            if let folder = ProcessInfo.processInfo.environment["MACPOLY_WATER_PICTURES"] {
                try made.png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("water-\(name)-\(strength)-\(ior)-\(frame).png"))
            }
            return look(made.bytes, size)
        }
        let off = try at(0), on = try at(1), later = try at(1, frame: 24), glass = try at(1, ior: 1.5), plainGlass = try at(0, ior: 1.5)
        print("WATER \(name): off \(off.mean) ± \(off.spread), on \(on.mean) ± \(on.spread)")
        XCTAssertGreaterThan(on.spread, off.spread + 6, "\(name) shows no lines")
        XCTAssertEqual(on.mean, off.mean, accuracy: off.mean * 0.2, "\(name) got lighter or darker")
        XCTAssertNotEqual(on.bytes, later.bytes, "\(name) stands still")
        XCTAssertEqual(glass.mean, plainGlass.mean, accuracy: 0.5, "\(name) draws lines under glass")
        XCTAssertEqual(glass.spread, plainGlass.spread, accuracy: 0.5, "\(name) draws lines under glass")
    }

    /// Water that people pick brings the light along in new scenes. Glass does not.
    func testReadyMadeWaterCounts() throws {
        for (id, water) in [("water-calm", true), ("glass-clear", false)] {
            let made = try XCTUnwrap(RealMaterial.all.first { $0.id == id }).make(pixels: 64)
            XCTAssertEqual(made.material.isWater, water, id)
        }
        XCTAssertEqual(DocumentSnapshot.makeEmpty().asNewScene().environment.waterLight, 1)
    }

    func testTheLiveViewDrawsLinesOfLight() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer(device: device)
        try check("live", 256) { packet in
            let picture = try renderer.renderFrame(packet: packet, settings: RenderSettings(width: 256, height: 256))
            return (picture.rgba8SRGBBytes, picture.pngData)
        }
    }

    func testRealisticDrawsLinesOfLight() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing") }
        let tracer = try MetalPathTracer(device: device)
        try check("realistic", 160) { packet in
            let picture = try tracer.renderFrame(packet: packet, width: 160, height: 160, settings: PathTracerSettings(samplesPerPixel: 64, maxBounces: 6, enableDenoiser: true))
            return (picture.rgba8SRGBBytes, picture.pngData)
        }
    }
}
