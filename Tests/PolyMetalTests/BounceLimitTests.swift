import Foundation
import Metal
import simd
import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMetal

/// "Tame bright dots" limits what one bounce of light may add.
final class BounceLimitTests: XCTestCase {
    private let side = 48

    /// A glowing panel on a white floor, without lamps or sky. The floor gets all its light from the panel by bounces.
    private func packet(units: Bool, stops: Double = 0) throws -> RenderPacket {
        var doc = DocumentSnapshot.makeDefault()
        for id in doc.objects.keys { doc.objects[id]?.renderVisible = false }
        doc.calibratedLighting = units
        doc.environment.ambientIntensity = 0
        doc.environment.exposureStops = stops
        var glow = MaterialResource(name: "Glow", baseColorFactor: [0, 0, 0, 1], roughnessFactor: 1)
        glow.emissiveFactor = [6, 6, 6]
        let white = MaterialResource(name: "White", baseColorFactor: [0.8, 0.8, 0.8, 1], roughnessFactor: 1)
        var commands: [DocumentCommand] = [.createMaterial(material: glow), .createMaterial(material: white)]
        for (name, mesh, material, place) in [("Floor", MeshHandle.plane(width: 4, depth: 4), white, SIMD3<Double>.zero), ("Panel", .cube(size: [1, 1, 0.1]), glow, [0, 0.5, -0.5])] {
            commands.append(.addObject(object: SceneObject(name: name, collectionID: doc.rootCollectionID, transform: Transform(translation: place),
                                                           kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material.id]))), mesh: mesh))
        }
        doc = try DocumentReducer.apply(command: .batch(commands: commands, label: "Panel"), to: doc, selection: SelectionState()).get().snapshot
        return SceneEvaluator().evaluate(snapshot: doc, quality: .full, cameraOverride:
            .lookAt(eye: [0, 1.2, 2.5], target: [0, 0.35, 0], projection: .perspective(focalLengthMM: 35), aspectRatio: 1))
    }

    private func linear(_ packet: RenderPacket, limit: Double) throws -> [SIMD4<Float>] {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        var pixels: [SIMD4<Float>] = []
        _ = try MetalPathTracer(device: device).renderTiles(packet: packet, settings: PathTracerSettings(samplesPerPixel: 256, maxBounces: 4, enableDenoiser: false, bounceLimit: limit),
                                                            plan: PathTraceTilePlan(width: side, height: side, tileSize: side, transparentBackground: true)) { pixels = $0.beauty }
        return pixels
    }

    private func level(_ pixels: [SIMD4<Float>], row: Int) -> Float { (20..<28).reduce(0) { $0 + pixels[row * side + $1].x } / 8 }

    func testALimitDimsBouncedLightOnly() throws {
        for units in [false, true] {
            let scene = try packet(units: units), free = try linear(scene, limit: 0), high = try linear(scene, limit: 1000), low = try linear(scene, limit: 0.5)
            let panel = 18, floor = 36
            print("LIMIT units \(units): panel \(level(free, row: panel)), \(level(low, row: panel)); floor \(level(free, row: floor)), \(level(high, row: floor)), \(level(low, row: floor))")
            XCTAssertGreaterThan(level(free, row: panel), 1)
            XCTAssertEqual(level(low, row: panel), level(free, row: panel), accuracy: level(free, row: panel) * 0.01, "What the camera sees directly stays as bright as it is")
            XCTAssertGreaterThan(level(free, row: floor), 0.01)
            XCTAssertEqual(level(high, row: floor), level(free, row: floor), accuracy: level(free, row: floor) * 0.03, "Nothing reaches a high limit")
            XCTAssertLessThan(level(low, row: floor), level(free, row: floor) * 0.6)
        }
    }

    /// The limit counts in multiples of white in the finished picture, so a longer exposure lowers it.
    func testTheLimitFollowsTheExposure() throws {
        let settings = PathTracerSettings(bounceLimit: 10)
        XCTAssertEqual(settings.bounceLimit(at: 0), 10)
        XCTAssertEqual(settings.bounceLimit(at: 2), 2.5)
        XCTAssertEqual(PathTracerSettings().bounceLimit(at: 2), 0)
        XCTAssertGreaterThan(settings.bounceLimit(at: 1000), 0, "Never becomes no limit")
        let floor = 36
        let plain = level(try linear(packet(units: false), limit: 0.5), row: floor), longer = level(try linear(packet(units: false, stops: 2), limit: 0.5), row: floor)
        XCTAssertLessThan(longer, plain * 0.6)
    }

    /// The wavefront renderer does not use the path for exporting render passes.
    /// Exercise both kernels on a plain scene, including the legacy lighting mode.
    func testLimitAlsoWorksWithoutPasses() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        let renderer = try MetalPathTracer(device: device)
        for quick in [false, true] {
            renderer.usesQuickKernels = quick
            let scene = try packet(units: false)
            func rows(_ limit: Double) throws -> (direct: Int, floor: Int) {
                let settings = PathTracerSettings(samplesPerPixel: 128, maxBounces: 4, enableDenoiser: false,
                                                  sceneGlow: false, bounceLimit: limit)
                let data = try renderer.renderFrame(packet: scene, width: side, height: side, settings: settings).rgba8SRGBBytes
                func row(_ y: Int) -> Int {
                    (20..<28).reduce(0) { $0 + Int(data[4 * (y * side + $1)]) }
                }
                return (row(18), row(36))
            }
            let free = try rows(0), low = try rows(0.1)
            XCTAssertGreaterThan(free.floor, 0)
            XCTAssertLessThan(low.floor, free.floor)
            XCTAssertEqual(low.direct, free.direct, accuracy: 8)
        }
    }
}
