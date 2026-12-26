import Foundation
import XCTest
@testable import PolyJobs

final class SmithsonianProviderTests: XCTestCase {
    func testOfflineCatalogHasPhysicalSizesAndMuseumProvenance() throws {
        let provider = SmithsonianProvider()
        XCTAssertEqual(provider.id, "smithsonian")
        let entries = provider.catalog
        XCTAssertGreaterThan(entries.count, 300)
        XCTAssertEqual(Set(entries.map(\.id)).count, entries.count)
        XCTAssertGreaterThanOrEqual(Set(entries.map(\.category)).count, 18)
        for record in SmithsonianProvider.records {
            let asset = record.asset
            XCTAssertNotNil(UUID(uuidString: asset.id))
            XCTAssertEqual(asset.kind, .model)
            XCTAssertEqual(asset.license, "CC0 1.0")
            XCTAssertFalse(try XCTUnwrap(asset.pack).isEmpty)
            XCTAssertTrue(asset.source.absoluteString.hasSuffix("3d_package:\(asset.id)"))
            XCTAssertEqual(asset.source.host, "3d-api.si.edu")
            XCTAssertTrue(OnlineAssetTransfer.accepts(record.model, hosts: ["3d-api.si.edu"]))
            XCTAssertTrue(OnlineAssetTransfer.accepts(record.thumbnail, hosts: [
                "3d-api.si.edu", "smithsonian-open-access.s3.us-west-2.amazonaws.com"
            ]))
            XCTAssertEqual(asset.dimensions.count, 3)
            XCTAssertTrue(asset.dimensions.allSatisfy { $0 > 0 && $0 <= 50 })
            XCTAssertTrue((1...41943040).contains(asset.bytes))
            XCTAssertEqual(record.digest.count, 64)
            XCTAssertTrue(record.digest.allSatisfy(\.isHexDigit))
        }
        let key = try XCTUnwrap(SmithsonianProvider.records.first { $0.id.hasPrefix("ed99f44d") })
        XCTAssertEqual(key.units, .millimetres)
        XCTAssertEqual(key.dimensions, [0.169078, 0.07655, 0.050837])
        XCTAssertThrowsError(try key.verifiedModel(Data(count: Int(key.bytes))))
        let flyer = try XCTUnwrap(entries.first { $0.id.hasPrefix("d8c62e5e") })
        XCTAssertEqual(flyer.dimensions[0], 12.289368, accuracy: 0.000001)
    }

    private func scene(_ glb: Data) throws -> [String: Any] {
        let size = glb.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 12, as: UInt32.self))) }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: glb.subdata(in: 20..<(20 + size))) as? [String: Any])
    }

    func testUnitConversionWrapsRootsWithoutChangingBinaryPayload() throws {
        var text = Data(#"{"asset":{"version":"2.0"},"scenes":[{"nodes":[0]}],"nodes":[{"translation":[1,2,3]}]}"#.utf8)
        while !text.count.isMultiple(of: 4) { text.append(0x20) }
        var original = Data()
        for value in [0x46546c67, 2, 32 + text.count, text.count, 0x4e4f534a] {
            withUnsafeBytes(of: UInt32(value).littleEndian) { original.append(contentsOf: $0) }
        }
        original.append(text)
        original.append(contentsOf: [4, 0, 0, 0, 66, 73, 78, 0, 10, 20, 30, 40])
        XCTAssertEqual(try SmithsonianProvider.inMetres(original, units: .metres), original)
        XCTAssertThrowsError(try SmithsonianProvider.inMetres(original.dropLast(), units: .centimetres))
        let converted = try SmithsonianProvider.inMetres(original, units: .inches)
        XCTAssertEqual(converted.suffix(12), original.suffix(12))
        let json = try scene(converted)
        let nodes = try XCTUnwrap(json["nodes"] as? [[String: Any]])
        let scenes = try XCTUnwrap(json["scenes"] as? [[String: Any]])
        XCTAssertEqual(scenes.first?["nodes"] as? [Int], [1])
        XCTAssertEqual(nodes.last?["children"] as? [Int], [0])
        XCTAssertEqual(nodes.last?["scale"] as? [Double], [0.0254, 0.0254, 0.0254])
        XCTAssertEqual(nodes.first?["translation"] as? [Int], [1, 2, 3])
    }

    func testLiveTelegraphKeyConvertsMillimetresToMetres() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MACPOLY_SMITHSONIAN_LIVE"] == "1")
        let provider = SmithsonianProvider()
        let key = try XCTUnwrap(provider.catalog.first { $0.id.hasPrefix("ed99f44d") })
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try await provider.download(key, to: folder) { _ in }
        let json = try scene(Data(contentsOf: file))
        let nodes = try XCTUnwrap(json["nodes"] as? [[String: Any]])
        XCTAssertEqual(nodes.last?["scale"] as? [Double], [0.001, 0.001, 0.001])
    }
}
