import Foundation
import Metal
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import XCTest

/// Compare paths behind diffuse and polished surfaces against the same high-sample reference.
/// Enable explicitly to avoid runtime shader compilation in the ordinary suite.
final class NeonPathTests: XCTestCase {
    private func corridor(wet: Bool) -> RenderPacket {
        var scene = DocumentSnapshot.makeEmpty(name: "Neon")
        scene.environment.ambientIntensity = 0.01
        func box(_ name: String, _ size: SIMD3<Double>, _ place: SIMD3<Double>, glow: SIMD3<Double> = .zero, polished: Bool = false) {
            let mesh = MeshHandle.cube(size: size)
            let surface = MaterialResource(name: name, baseColorFactor: [0.33, 0.3, 0.31, 1], metallicFactor: polished ? 0.55 : 0,
                                           roughnessFactor: polished ? 0.09 : 0.85, emissiveFactor: glow)
            scene.meshes[mesh.meshID] = mesh
            scene.materials[surface.id] = surface
            let object = SceneObject(name: name, collectionID: scene.rootCollectionID, transform: Transform(translation: place),
                                     kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [surface.id])))
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        }
        box("Floor", [5, 0.1, 12], [0, -0.05, 0], polished: wet)
        box("Ceiling", [5, 0.1, 12], [0, 3.8, 0])
        box("End", [5, 4, 0.1], [0, 1.95, -5.95])
        for side in [-1.0, 1.0] {
            box("Wall", [0.1, 4, 12], [side * 2.45, 1.95, 0])
            box("Sign", [0.1, 1, 5], [side * 2.35, 1.8, 0], glow: side < 0 ? [4, 0.2, 0.8] : [0.1, 1.1, 4])
        }
        box("Pillar", [0.48, 3, 0.6], [0.65, 1.5, -1.6])
        return SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full,
            cameraOverride: .lookAt(eye: [0, 1.2, 5], target: [0, 0.95, -4], aspectRatio: 1.5), aspectRatio: 1.5)
    }

    func testEarlyExitQualityAndCost() throws {
        guard ProcessInfo.processInfo.environment["MACPOLY_NEON_PATHS"] == "1" else { throw XCTSkip("Set MACPOLY_NEON_PATHS=1") }
        guard let gpu = MTLCreateSystemDefaultDevice(), gpu.supportsRaytracing else { throw XCTSkip("No Metal ray tracing") }
        let main = PathTracerShaderSources.pathTracerMSL
        let marker = "if (bounce >= rouletteStart && (transmissionMask == 0u || indirectLimit == 0.0f))"
        XCTAssertEqual(main.components(separatedBy: marker).count, 3, "Check both the row and wavefront shaders")
        let candidate = main.replacingOccurrences(of: marker, with: """
            const bool early = !calibrated && bounce == 1u && primaryLobe == 0u;
            if ((early || bounce >= rouletteStart) && (transmissionMask == 0u || indirectLimit == 0.0f))
            """).replacingOccurrences(of: "float pSurvive = clamp(calibrated ? sqrt(peak) : peak, 0.05f, 0.95f", with: "float pSurvive = clamp(calibrated ? sqrt(peak) : peak, early ? 0.5f : 0.05f, 0.95f")
        XCTAssertEqual(candidate.components(separatedBy: "early ? 0.5f").count, 3)
        let options = MTLCompileOptions()
        options.languageVersion = .version3_1
        options.mathMode = .safe
        let tracers = try [main, candidate].map { try MetalPathTracer(device: gpu, library: gpu.makeLibrary(source: $0, options: options)) }
        for wet in [false, true] {
            let packet = corridor(wet: wet)
            func render(_ index: Int, _ samples: Int) throws -> PathTraceOutput {
                try tracers[index].renderFrame(packet: packet, width: 192, height: 128, settings: .init(
                    samplesPerPixel: samples, maxBounces: 6, enableDenoiser: false, sceneGlow: false, bounceLimit: PathTracerSettings.usualBounceLimit))
            }
            let target = try render(0, 256).rgba8SRGBBytes
            let trials = [(shader: 0, samples: 16), (shader: 1, samples: 16), (shader: 1, samples: 20)]
            var times = Array(repeating: [Double](), count: trials.count)
            var images = Array(repeating: [UInt8](), count: trials.count)
            for round in 0...9 {
                for index in round.isMultiple(of: 2) ? [0, 1, 2] : [2, 1, 0] {
                    let frame = try render(trials[index].shader, trials[index].samples)
                    if round > 0 { times[index].append(frame.renderTimeMilliseconds) }
                    images[index] = frame.rgba8SRGBBytes
                }
            }
            XCTAssertNotEqual(images[0], images[1], "The experiment must exercise diffuse secondary paths")
            for index in trials.indices {
                var error = 0.0, brightness = 0.0, floor = 0.0
                for i in target.indices where i % 4 != 3 {
                    let delta = Double(images[index][i]) - Double(target[i])
                    error += delta * delta
                    brightness += delta
                    if i >= target.count / 2 { floor += delta }
                }
                let count = Double(target.count / 4 * 3)
                print("NEON wet=\(wet) early=\(trials[index].shader == 1) spp=\(trials[index].samples) medianMS=\(times[index].sorted()[4]) RGB_RMSE=\(sqrt(error / count)) bias=\(brightness / count) lowerHalfBias=\(floor * 2 / count)")
            }
        }
    }
}
