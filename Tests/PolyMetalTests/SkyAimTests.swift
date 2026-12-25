import Foundation
import Metal
import simd
import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMetal

/// Rays aimed at the bright parts of a sky: less grain, the same picture.
final class SkyAimTests: XCTestCase {
    private static let sun = simd_normalize(SIMD3<Float>(0.5, 0.7, 0.35))

    /// A gray sky with a round sun.
    private func sky(sun strength: Float, degrees: Float, width: Int = 256) throws -> PolyCore.ImageResource {
        let height = width / 2
        var cells = [Float](repeating: 1, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let theta = (Float(y) + 0.5) / Float(height) * .pi, phi = ((Float(x) + 0.5) / Float(width) - 0.5) * 2 * .pi
                let way = SIMD3(sin(theta) * cos(phi), cos(theta), sin(theta) * sin(phi))
                guard simd_dot(way, Self.sun) > cos(degrees * .pi / 180) else { continue }
                for c in 0..<3 { cells[(y * width + x) * 4 + c] = strength }
            }
        }
        return PolyCore.ImageResource(name: "Sun.hdr", format: .hdr, width: width, height: height, encodedBytes: try HDRILoader.encodeRadianceHDR(width: width, height: height, float32RGBA: cells))
    }

    private func packet(_ image: PolyCore.ImageResource, turn: Double = 0, realistic: Bool) throws -> RenderPacket {
        var scene = DocumentSnapshot.makeDefault()
        for id in scene.objectOrder {
            if scene.objects[id]?.kind.cameraData == nil { scene.objects[id]?.renderVisible = false } else {
                scene.objects[id]?.transform = CameraMath.cameraWorldTransform(eye: [0, 1.6, 3.2], target: [0, 0.3, 0])
            }
        }
        scene.realisticSurfaces = realistic
        scene.images[image.id] = image
        scene.environment.hdriImageID = image.id
        scene.environment.hdriVisibleInBackground = true
        scene.environment.hdriRotationDegrees = turn
        scene.environment.ambientIntensity = 1
        let chalk = MaterialResource(name: "Chalk", baseColorFactor: [0.7, 0.7, 0.7, 1], roughnessFactor: 1)
        let metal = MaterialResource(name: "Metal", baseColorFactor: [0.8, 0.6, 0.4, 1], metallicFactor: 1, roughnessFactor: 0.35)
        let paint = MaterialResource(name: "Paint", baseColorFactor: [0.6, 0.1, 0.1, 1], roughnessFactor: 0.5, clearcoatFactor: 1)
        var commands: [DocumentCommand] = [chalk, metal, paint].map { .createMaterial(material: $0) }
        let floor = MeshHandle.plane(width: 8, depth: 8), ball = MeshHandle.uvSphere(radius: 0.4, segments: 32, rings: 16)
        for (name, mesh, material, place) in [("Floor", floor, chalk, SIMD3<Double>(0, 0, 0)), ("Metal", ball, metal, [-0.6, 0.4, 0]), ("Paint", ball, paint, [0.6, 0.4, 0])] {
            commands.append(.addObject(object: SceneObject(name: name, collectionID: scene.rootCollectionID, transform: Transform(translation: place),
                                                           kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material.id]))), mesh: mesh))
        }
        scene = try DocumentReducer.apply(command: .batch(commands: commands, label: "Balls"), to: scene, selection: SelectionState()).get().snapshot
        return SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
    }

    private func render(_ packet: RenderPacket, aims: Bool, samples: Int, side: Int = 48) throws -> [SIMD3<Double>] {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        let tracer = try MetalPathTracer(device: device)
        tracer.aimsAtSky = aims
        let settings = PathTracerSettings(samplesPerPixel: samples, maxBounces: 4, enableDenoiser: false)
        var result: PathTraceTile?
        _ = try tracer.renderTiles(packet: packet, settings: settings, plan: PathTraceTilePlan(width: side, height: side, tileSize: side, calibrated: false)) { result = $0 }
        return try XCTUnwrap(result).beauty.map { SIMD3(Double($0.x), Double($0.y), Double($0.z)) }
    }

    private func mean(_ picture: ArraySlice<SIMD3<Double>>) -> Double { picture.reduce(0) { $0 + $1.sum() / 3 } / Double(picture.count) }

    /// A sun that chance finds often enough, so that both ways end at the same picture.
    func testBrightnessStaysTheSame() throws {
        let image = try sky(sun: 25, degrees: 12)
        for (turn, realistic) in [(0.0, true), (0, false), (70, true)] {
            let scene = try packet(image, turn: turn, realistic: realistic)
            let aimed = try render(scene, aims: true, samples: 4096), chance = try render(scene, aims: false, samples: 4096)
            // The metal ball, the painted ball, and the floor in front of them.
            for (name, rows, columns) in [("metal", 14..<26, 8..<22), ("paint", 14..<26, 27..<41), ("floor", 34..<48, 0..<48)] {
                func part(_ picture: [SIMD3<Double>]) -> Double { mean(rows.flatMap { y in columns.map { picture[y * 48 + $0] } }[...]) }
                XCTAssertEqual(part(aimed) / part(chance), 1, accuracy: 0.01, "\(name), turned \(turn), realistic \(realistic)")
            }
        }
    }

    /// A small, strong sun, as in photographs of a clear day.
    func testGrainFalls() throws {
        for realistic in [true, false] {
            let scene = try packet(sky(sun: 4000, degrees: 1.5, width: 512), realistic: realistic)
            let right = try render(scene, aims: true, samples: 4096)
            func grain(_ aims: Bool) throws -> Double {
                let picture = try render(scene, aims: aims, samples: 32)
                return (zip(picture, right).reduce(0) { sum, pair in let d = pair.0 - pair.1; return sum + (d * d).sum() } / Double(right.count)).squareRoot()
            }
            let aimed = try grain(true), chance = try grain(false)
            print("grain, realistic \(realistic): aimed \(aimed), by chance \(chance)")
            XCTAssertLessThan(aimed * 3, chance)
        }
    }

    func testOnlySkiesWithBrightPartsAreAimedAt() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Requires Metal.") }
        let cache = try GPUResourceCache(device: device)
        func aim(_ image: PolyCore.ImageResource) throws -> SkyAim? { try SkyAim(XCTUnwrap(cache.hdriTexture(for: image)), device: device) }
        XCTAssertNil(try aim(sky(sun: 1, degrees: 5)))
        let made = try XCTUnwrap(aim(sky(sun: 4000, degrees: 1.5)))
        XCTAssertGreaterThan(made.share, 0.4)
        // The table points at the sun.
        let words = made.buffer.contents().bindMemory(to: Float.self, capacity: 8)
        XCTAssertGreaterThan(simd_dot(simd_normalize(SIMD3(words[4], words[5], words[6])), Self.sun), 0.999)
    }
}
