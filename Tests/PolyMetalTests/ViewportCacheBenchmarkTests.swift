import Foundation
import Metal
import PolyCore
import PolyEvaluation
import XCTest
@testable import PolyMetal

/// Run the same test against each revision with MACPOLY_CACHE_BENCHMARK=1.
final class ViewportCacheBenchmarkTests: XCTestCase {
    private func milliseconds(_ start: UInt64) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    }

    func testViewportCache() throws {
        guard ProcessInfo.processInfo.environment["MACPOLY_CACHE_BENCHMARK"] == "1" else {
            throw XCTSkip("Set MACPOLY_CACHE_BENCHMARK=1 to measure viewport caching.")
        }
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let side = 512
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        var maps = [PolyCore.ImageResource]()
        for index in 0..<12 {
            for i in 0..<(side * side) {
                pixels[4 * i] = UInt8(truncatingIfNeeded: i * (index + 1))
                pixels[4 * i + 1] = UInt8(truncatingIfNeeded: i / side)
                pixels[4 * i + 2] = UInt8(index * 17)
            }
            let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels), width: side, height: side).get()
            maps.append(PolyCore.ImageResource(name: "Map \(index)", format: .png, width: side, height: side, encodedBytes: png))
        }

        var cold = [Double](), warm = [Double](), meshTimes = [Double]()
        var repeatUpload: UInt64 = 0
        for trial in 0...5 {
            try autoreleasepool {
                let cache = try GPUResourceCache(device: device)
                cache.maxTextureCacheBytes = 16 << 20 // Either array fits, both together do not.
                let start = DispatchTime.now().uptimeNanoseconds
                let color = try cache.mapArray(maps, srgb: true)
                let data = try cache.mapArray(maps, srgb: false)
                let coldTime = milliseconds(start)
                let first = cache.stats().textureUploadBytes
                XCTAssertEqual(first, 24 << 20)
                let warmTime = try withExtendedLifetime((color, data)) {
                    let start = DispatchTime.now().uptimeNanoseconds
                    _ = try cache.mapArray(maps, srgb: true)
                    _ = try cache.mapArray(maps, srgb: false)
                    return milliseconds(start)
                }
                let mesh = MeshHandle.plane(width: Double(2 + trial), segX: 384, segZ: 384)
                XCTAssertEqual(mesh.faceCount, 384 * 384)
                let meshStart = DispatchTime.now().uptimeNanoseconds
                let key = ModifierStackEvaluator.contentKey(baseMesh: mesh, modifiers: [], quality: .viewport)
                let meshTime = milliseconds(meshStart)
                XCTAssertFalse(key.isEmpty)
                if trial > 0 {
                    cold.append(coldTime)
                    warm.append(warmTime)
                    meshTimes.append(meshTime)
                    repeatUpload += cache.stats().textureUploadBytes - first
                }
            }
        }
        print("VIEWPORT_CACHE trials=5 coldMedianMS=\(cold.sorted()[2]) reuseMedianMS=\(warm.sorted()[2]) repeatUploadBytes=\(repeatUpload) meshKeyMedianMS=\(meshTimes.sorted()[2])")
    }
}
