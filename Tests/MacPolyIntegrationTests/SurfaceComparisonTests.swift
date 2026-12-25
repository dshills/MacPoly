import Foundation
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import XCTest

/// Final pictures of projects as they are and with realistic surfaces, with the time each takes.
/// Set MACPOLY_SURFACE_PROJECTS to paths of projects with ":" between them and MACPOLY_SURFACE_PICTURES to a folder.
/// MACPOLY_SURFACE_SAMPLES sets the samples for each pixel.
final class SurfaceComparisonTests: XCTestCase {
    func testPicturesWithAndWithoutRealisticSurfaces() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let list = environment["MACPOLY_SURFACE_PROJECTS"], let folder = environment["MACPOLY_SURFACE_PICTURES"] else {
            throw XCTSkip("Set MACPOLY_SURFACE_PROJECTS and MACPOLY_SURFACE_PICTURES.")
        }
        let tracer = try MetalPathTracer(device: XCTUnwrap(MTLCreateSystemDefaultDevice()))
        let samples = environment["MACPOLY_SURFACE_SAMPLES"].flatMap(Int.init) ?? 128
        for path in list.split(separator: ":").map(String.init) {
            let file = URL(fileURLWithPath: path), name = file.deletingPathExtension().lastPathComponent
            var scene = try PackageReader().read(at: file).snapshot
            for round in 0..<3 {
                for realistic in [false, true] {
                    scene.realisticSurfaces = realistic
                    let packet = SceneEvaluator().evaluate(snapshot: scene, quality: .full, aspectRatio: 16.0 / 9), start = Date()
                    let picture = try tracer.renderFrame(packet: packet, width: 960, height: 540,
                                                         settings: PathTracerSettings(samplesPerPixel: samples, maxBounces: 8, enableDenoiser: true))
                    // The first round also prepares the scene.
                    print(String(format: "SURFACES %@ %@ round %d: %.2f s", name, realistic ? "realistic" : "as it is", round, Date().timeIntervalSince(start)))
                    if round == 0 {
                        try picture.pngData.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(realistic ? "realistic" : "before").png"))
                    }
                }
            }
        }
    }
}
