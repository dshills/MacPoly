import Foundation
import XCTest
@testable import PolyJobs

final class AmbientCGProviderTests: XCTestCase {
    func testMetadataAndResolutionSizesAreAvailableOffline() throws {
        let provider = AmbientCGProvider()
        XCTAssertGreaterThan(provider.catalog.count, 2000)
        XCTAssertEqual(Set(provider.catalog.map(\.id)).count, provider.catalog.count)
        let rubber = try XCTUnwrap(provider.catalog.first { $0.id == "Rubber001" })
        XCTAssertEqual(rubber.tileSize, [0.75, 0.75])
        XCTAssertEqual(rubber.byteCount(at: 1), 8_442_514)
        XCTAssertEqual(rubber.byteCount(at: nil), rubber.byteCount(at: 2))
        XCTAssertTrue(provider.catalog.allSatisfy { item in
            item.kind == .material && item.defaultResolution == 2 &&
            item.resolutions.allSatisfy { (1...OnlineAssetTransfer.maximum).contains(item.byteCount(at: $0)) }
        })
    }

    // Small single-disk test archives. Every member stores "abc", either
    // verbatim or as a raw DEFLATE stream. No platform ZIP executable needed.
    private func archive(_ names: [String], compressed: Bool = false, mode: UInt32 = 0) -> Data {
        let payload = Data(compressed ? [0x4b,0x4c,0x4a,0x06,0x00] : [97,98,99])
        let method: UInt16 = compressed ? 8 : 0
        func le<T: FixedWidthInteger>(_ number: T) -> Data {
            withUnsafeBytes(of: number.littleEndian) { Data($0) }
        }
        let zero = le(UInt16(0))
        var local = Data(), directory = Data()
        for name in names {
            let offset = local.count
            var info = le(UInt16(20))
            info += zero + le(method) + zero + zero
            info += le(UInt32(0x352441c2)) + le(UInt32(payload.count)) + le(UInt32(3))
            info += le(UInt16(name.utf8.count)) + zero
            local += le(UInt32(0x04034b50)) + info + Data(name.utf8) + payload
            directory += le(UInt32(0x02014b50)) + le(UInt16(0x0314)) + info
            directory += zero + zero + zero + le(mode) + le(UInt32(offset))
            directory += Data(name.utf8)
        }
        let count = le(UInt16(names.count))
        var end = le(UInt32(0x06054b50))
        end += zero + zero + count + count
        end += le(UInt32(directory.count)) + le(UInt32(local.count)) + zero
        return local + directory + end
    }

    func testMaterialSelectionIgnoresDXNormalsAndUnrelatedFiles() throws {
        let roles = ["Color", "NormalGL", "NormalDX", "Roughness", "Metalness", "AmbientOcclusion", "Displacement"]
        let data = archive(roles.map { "Test_1K-JPG_\($0).jpg" } + ["Test.blend", "other.png"])
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try AmbientCGProvider.unpack(data, prefix: "Test_1K-JPG", in: folder, tileSize: [1,2])
        let maps = try JSONDecoder().decode(OnlineMaterialMaps.self, from: Data(contentsOf: url))
        XCTAssertEqual(maps.normal, "NormalGL.jpg")
        XCTAssertEqual(maps.tileSize, [1,2])
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(Set(names), [url.lastPathComponent, "Color.jpg", "NormalGL.jpg", "Roughness.jpg", "Metalness.jpg", "AmbientOcclusion.jpg"])
    }

    func testZipBoundsPathsAndCRC() throws {
        let path = "Folder/ball.glb"
        for compressed in [true, false] {
            var data = archive([path], compressed: compressed)
            let zip = try OnlineAssetZIP(data)
            XCTAssertEqual(zip.paths, [path])
            XCTAssertEqual(try zip.read(path, limit: 3), Data("abc".utf8))
            XCTAssertThrowsError(try zip.read(path, limit: 2))
            XCTAssertThrowsError(try zip.read("missing", limit: 3))
            data[30 + path.utf8.count] ^= 7
            XCTAssertThrowsError(try OnlineAssetZIP(data).read(path, limit: 3))
            XCTAssertThrowsError(try OnlineAssetZIP(data.dropLast()))
        }
        for name in ["/etc/secret", "../bad", "a/../bad", "a//b", "a:b", "a\\b"] {
            XCTAssertThrowsError(try OnlineAssetZIP(archive([name])))
        }
        XCTAssertThrowsError(try OnlineAssetZIP(archive(["A.jpg", "a.jpg"])))
        XCTAssertThrowsError(try OnlineAssetZIP(archive(["link"], mode: 0xa0000000)))
        XCTAssertThrowsError(try OnlineAssetZIP(Data()))
    }
}
