import Metal
import PolyCore
import PolyEvaluation
import XCTest
@testable import PolyMetal

final class PathTracePartsTests: XCTestCase {
    func testPartsMakeTheSamePictureAsOneLongRender() throws {
        guard let device = MTLCreateSystemDefaultDevice(), MetalPathTracer.isSupported(device: device) else { throw XCTSkip("No ray tracing") }
        var scene = DocumentSnapshot.makeDefault()
        scene.environment.postProcess.anamorphicGlare = 0.4
        scene.environment.postProcess.vignetteIntensity = 0.3
        let width = 320, height = 180
        let packet = SceneEvaluator().evaluate(snapshot: scene, quality: .full, aspectRatio: Double(width) / Double(height))
        let tracer = try MetalPathTracer(device: device), settings = PathTracerSettings(samplesPerPixel: 24, maxBounces: 4, enableDenoiser: false)
        let whole = try tracer.renderFrame(packet: packet, width: width, height: height, settings: settings).rgba8SRGBBytes

        var parts = PathTraceParts(width: width, height: height)
        try parts.add(8, packet: packet, tracer: tracer, settings: settings)
        // Stop, and go on from the file.
        parts = try XCTUnwrap(PathTraceParts(width: width, height: height, data: parts.data))
        XCTAssertEqual(parts.samples, 8)
        try parts.add(16, packet: packet, tracer: MetalPathTracer(device: device), settings: settings)
        XCTAssertEqual(parts.samples, 24)
        let picture = try tracer.develop(parts, packet: packet)

        XCTAssertGreaterThan(Set(whole).count, 30)
        let off = zip(whole, picture).filter { abs(Int($0) - Int($1)) > 1 }.count
        XCTAssertLessThan(off, whole.count / 1000, "Only rounding may differ")
        XCTAssertNil(PathTraceParts(width: width, height: height, data: parts.data.dropLast(4)))
        XCTAssertNil(PathTraceParts(width: 100, height: height, data: parts.data))
    }
}
