import Metal
import PolyCore
import XCTest
@testable import PolyMetal

/// Material pictures larger than the cache allows were once decoded again after every change, one core at a time.
final class MaterialPictureCacheTests: XCTestCase {
    private func pictures(_ count: Int, side: Int = 512, seed: Int) throws -> [PolyCore.ImageResource] {
        try (0..<count).map { index in
            var bytes = [UInt8](repeating: 255, count: side * side * 4)
            for i in 0..<side * side {
                bytes[i * 4] = UInt8(truncatingIfNeeded: i &* (index + seed))
                bytes[i * 4 + 1] = UInt8(truncatingIfNeeded: i / side)
                bytes[i * 4 + 2] = UInt8(truncatingIfNeeded: index * 9 + seed)
            }
            return PolyCore.ImageResource(name: "Picture \(index)", format: .png, width: side, height: side,
                                          encodedBytes: try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(bytes), width: side, height: side).get())
        }
    }

    private func cache(limit: Int) throws -> GPUResourceCache {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let cache = try GPUResourceCache(device: device)
        cache.maxTextureCacheBytes = limit
        return cache
    }

    func testPicturesInUseAreNotDecodedAgain() throws {
        let cache = try cache(limit: 1 << 20), color = try pictures(2, seed: 3), data = try pictures(2, seed: 5)
        let first = try cache.mapArray(color, srgb: true), second = try cache.mapArray(data, srgb: false)
        XCTAssertLessThan(cache.stats().residentTextureBytes, 4 << 20, "Both together exceed the limit, so one had to go")
        let uploaded = cache.stats().textureUploadBytes
        XCTAssertTrue(try cache.mapArray(color, srgb: true) === first)
        XCTAssertTrue(try cache.mapArray(data, srgb: false) === second)
        XCTAssertEqual(cache.stats().textureUploadBytes, uploaded)
    }

    func testPicturesNobodyUsesDoNotStay() throws {
        let cache = try cache(limit: 1 << 20), color = try pictures(2, seed: 3), data = try pictures(2, seed: 5)
        weak var gone: (any MTLTexture)?
        try autoreleasepool {
            gone = try cache.mapArray(color, srgb: true)
            _ = try cache.mapArray(data, srgb: false)
        }
        XCTAssertNil(gone, "Remembering a picture must not keep it in memory")
        let uploaded = cache.stats().textureUploadBytes
        _ = try cache.mapArray(color, srgb: true)
        XCTAssertGreaterThan(cache.stats().textureUploadBytes, uploaded)
    }

    func testLiveKeysDistinguishColorSpaceOrderAndMipmapsAndHonorClear() throws {
        let cache = try cache(limit: 1), list = try pictures(2, side: 32, seed: 2)
        let plain = try cache.mapArray(list, srgb: true)
        let linear = try cache.mapArray(list, srgb: false)
        let reversed = try cache.mapArray(Array(list.reversed()), srgb: true)
        let sized = try cache.mapArray(list, srgb: true, smaller: true)
        XCTAssertFalse(plain === linear)
        XCTAssertFalse(plain === reversed)
        XCTAssertEqual(plain.mipmapLevelCount, 1)
        XCTAssertGreaterThan(sized.mipmapLevelCount, 1)
        XCTAssertTrue(try cache.mapArray(list, srgb: true) === plain)
        cache.clearAll()
        XCTAssertFalse(try cache.mapArray(list, srgb: true) === plain)
    }

    func testEveryPictureLandsInItsOwnPlace() throws {
        let cache = try cache(limit: 256 << 20)
        // More pictures than cores, of two sizes, so that several groups are decoded and some are scaled.
        let list = try pictures(23, side: 64, seed: 1) + pictures(2, side: 96, seed: 40)
        for srgb in [true, false] {
            let array = try cache.mapArray(list, srgb: srgb)
            XCTAssertEqual(array.arrayLength, list.count)
            for (slice, image) in list.enumerated() {
                let expected = try XCTUnwrap(ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: srgb, width: 96, height: 96)).bytes
                var found = [UInt8](repeating: 0, count: expected.count)
                array.getBytes(&found, bytesPerRow: 96 * 4, bytesPerImage: expected.count, from: MTLRegionMake2D(0, 0, 96, 96), mipmapLevel: 0, slice: slice)
                XCTAssertEqual(found, expected, "Picture \(slice)")
            }
        }
    }

    func testABrokenPictureIsReported() throws {
        var list = try pictures(12, side: 32, seed: 2)
        list[7] = PolyCore.ImageResource(name: "Broken", format: .png, width: 32, height: 32, encodedBytes: Data([1, 2, 3]))
        XCTAssertThrowsError(try cache(limit: 1 << 20).mapArray(list, srgb: true)) { XCTAssertTrue("\($0)".contains("Broken")) }
    }
}
