import Metal
import PolyCore
@testable import PolyMetal
import XCTest

final class GlareTests: XCTestCase {
    /// Pixels with nothing bright nearby leave the glare out. That must never show.
    func testSkippingGlareChangesNoPixel() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw XCTSkip("No Metal device") }
        let encoder = try SceneRenderEncoder(device: device, pipelines: PipelineCatalog(device: device), cache: GPUResourceCache(device: device))
        var random = SystemRandomNumberGenerator()
        for (width, height) in [(333, 207), (64, 48), (17, 5), (1280, 720)] {
            for bright in [0, 1, 12] {
                var pixels = (0..<width * height).map { _ in
                    SIMD4(Float16.random(in: 0...1.1, using: &random), .random(in: 0...1.1, using: &random), .random(in: 0...1.1, using: &random), 1)
                }
                // Some spots reach only the streaks, some also the rays, some are off the scale. The first sits in a corner.
                let levels: [Float16] = [40, 1.3, 2, 2.7, 2.9, 3.5, 900]
                for spot in 0..<bright { pixels[spot == 0 ? 0 : .random(in: pixels.indices, using: &random)][spot % 3] = levels[spot % levels.count] }
                let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
                descriptor.storageMode = .shared
                let picture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
                picture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: pixels, bytesPerRow: width * 8)
                descriptor.pixelFormat = .rgba8Unorm
                descriptor.usage = [.renderTarget, .shaderRead]
                for exposure in [-1.0, 0, 0.7] {
                    let shown = try [true, false].map { skips in
                        let target = try XCTUnwrap(device.makeTexture(descriptor: descriptor)), commands = try XCTUnwrap(queue.makeCommandBuffer())
                        encoder.encodeResolvePass(commandBuffer: commands, linearSource: picture, outputTarget: target, exposureStops: exposure,
                                                  transparentBackground: false, anamorphicGlare: 0.8, findsBrightTiles: skips)
                        commands.commit()
                        commands.waitUntilCompleted()
                        XCTAssertEqual(commands.status, .completed)
                        var bytes = [UInt8](repeating: 0, count: width * height * 4)
                        target.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
                        return bytes
                    }
                    XCTAssertTrue(shown[0] == shown[1], "\(width)x\(height), \(bright) bright spots, exposure \(exposure)")
                }
            }
        }
    }
}
