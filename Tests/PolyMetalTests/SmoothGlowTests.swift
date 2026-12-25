import Metal
import simd
import XCTest
@testable import PolyMetal

/// The glow around bright things has no stripes, because its blur reads every pixel.
final class SmoothGlowTests: XCTestCase {
    private let width = 64, height = 48

    /// Runs the blur across and then down over a half-size picture.
    private func blurred(_ light: (Int, Int) -> Float, scale: Float = 1) throws -> [Float] {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No graphics") }
        let pipelines = try PipelineCatalog(device: device), shape = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
        (shape.usage, shape.storageMode) = ([.shaderRead, .shaderWrite], .shared)
        let a = try XCTUnwrap(device.makeTexture(descriptor: shape)), b = try XCTUnwrap(device.makeTexture(descriptor: shape)), all = MTLRegionMake2D(0, 0, width, height)
        var pixels = [Float16](repeating: 1, count: width * height * 4)
        for y in 0..<height { for x in 0..<width { for c in 0..<3 { pixels[(y * width + x) * 4 + c] = Float16(light(x, y)) } } }
        a.replace(region: all, mipmapLevel: 0, withBytes: pixels, bytesPerRow: width * 8)
        let commands = try XCTUnwrap(device.makeCommandQueue()?.makeCommandBuffer())
        for (from, to, way) in [(a, b, SIMD2<Float>(scale, 0)), (b, a, SIMD2<Float>(0, scale))] {
            var uniforms = PostProcessUniforms(blurDir: way, width: UInt32(width * 2), height: UInt32(height * 2), flags: PostProcessUniforms.flagBloom)
            let encoder = try XCTUnwrap(commands.makeComputeCommandEncoder())
            encoder.setComputePipelineState(pipelines.postBloomBlurPipeline)
            encoder.setBytes(&uniforms, length: MemoryLayout<PostProcessUniforms>.stride, index: 0)
            encoder.setTexture(from, index: 0); encoder.setTexture(to, index: 1)
            encoder.dispatchThreads(MTLSize(width: width, height: height, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            encoder.endEncoding()
        }
        commands.commit(); commands.waitUntilCompleted()
        XCTAssertNil(commands.error)
        a.getBytes(&pixels, bytesPerRow: width * 8, from: all, mipmapLevel: 0)
        return stride(from: 0, to: pixels.count, by: 4).map { Float(pixels[$0]) }
    }

    func testFineBrightRowsMeltIntoAnEvenGlow() throws {
        for scale: Float in [1, 0.75, 0.5] {
            let glow = try blurred({ _, y in y % 2 == 0 ? 8 : 0 }, scale: scale)
            for y in 12..<height - 12 { XCTAssertEqual(glow[y * width + width / 2], 4, accuracy: 0.1, "row \(y), scale \(scale)") }
        }
    }

    func testTheGlowKeepsItsLightAndItsWidth() throws {
        let glow = try blurred { x, y in x == 32 && y == 24 ? 1000 : 0 }
        XCTAssertEqual(glow.reduce(0, +), 1000, accuracy: 10)
        // The spread of the blur before it read every pixel was 11.416 square pixels each way.
        var spread = Float(0)
        for y in 0..<height { for x in 0..<width { spread += glow[y * width + x] * Float((x - 32) * (x - 32)) / 1000 } }
        XCTAssertEqual(spread, 11.416, accuracy: 0.6)
    }

    func testAPictureWithNothingBrightStaysBlack() throws {
        XCTAssertTrue(try blurred { _, _ in 0 }.allSatisfy { $0 == 0 })
    }
}
