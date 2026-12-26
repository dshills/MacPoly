import Foundation
import PolyCore
import XCTest
@testable import PolyJobs

final class SimReadyProviderTests: XCTestCase {
    func testBrowseIsOfflineWithPinnedMetadata() throws {
        let provider = SimReadyProvider()
        let assets = provider.catalog
        XCTAssertGreaterThanOrEqual(assets.count, 50)
        XCTAssertEqual(Set(assets.map(\.id)).count, assets.count)
        for asset in assets {
            XCTAssertEqual(asset.revision.count, 40)
            XCTAssertEqual(asset.dimensions.count, 3)
            XCTAssertTrue(asset.dimensions.allSatisfy { $0.isFinite && $0 > 0 })
            XCTAssertTrue((1...(512 << 20)).contains(asset.bytes))
            XCTAssertEqual(asset.author, "NVIDIA")
            XCTAssertEqual(asset.license, "CC BY 4.0")
            let preview = try XCTUnwrap(asset.thumbnail)
            XCTAssertEqual(preview.scheme, "https")
            XCTAssertEqual(preview.host, "huggingface.co")
            XCTAssertTrue(preview.path.contains("/resolve/\(asset.revision)/\(asset.id)/"))
            XCTAssertTrue(asset.source.path.contains("/tree/\(asset.revision)/\(asset.id)/"))
        }
        let crate = try XCTUnwrap(assets.first { $0.id == "storage_crate_plasticBlack_a01" })
        XCTAssertEqual(crate.dimensions, [0.40175614, 0.22689691, 0.6014501])
        XCTAssertEqual(crate.bytes, 37_818_455)
    }

    func testOnlyApprovedFilesInThePinnedManifestCanBeWritten() throws {
        let hash = ImageResource.computeSHA256Hex(Data("abc".utf8))
        let layer = "sm_sample_01.usda"
        let texture = "Textures/Color.png"
        func plan(texture: String) -> SimReadyProvider.Record {
            let manifest = "\(texture)\t3\t\(hash)\n\(layer)\t3\t\(hash)\n"
            return .init("sample", "Sample", "Tests", "usda", 1, 1, 1, 6,
                         ImageResource.computeSHA256Hex(Data(manifest.utf8)))
        }
        func tree(_ paths: [String], size: Int64 = 3) throws -> Data {
            let files: [[String: Any]] = paths.map {
                ["type":"file", "path":"sample/simready_usd/\($0)", "size":size, "lfs":["oid":hash]]
            }
            return try JSONSerialization.data(withJSONObject: files)
        }

        let record = plan(texture: texture)
        let files = try record.files(in: tree([layer, "source_assets/source.png", "materials/shader.mdl",
                                               "Textures/.thumbs/256x256/image.png", texture]))
        XCTAssertEqual(files.map(\.path), [texture, layer])
        try files[0].check(Data("abc".utf8))
        XCTAssertThrowsError(try files[0].check(Data("abd".utf8)))
        XCTAssertThrowsError(try record.files(in: tree([layer])))
        XCTAssertThrowsError(try record.files(in: tree([layer, "Textures/Other.png"])))
        XCTAssertThrowsError(try record.files(in: tree([layer, texture], size: .max)))
        for bad in ["../Color.png", "/Color.png", "Textures/../Color.png", "Textures//Color.png",
                    "Textures/%2E%2E/Color.png", "Textures\\Color.png"] {
            XCTAssertThrowsError(try plan(texture: bad).files(in: tree([layer, bad])))
        }
    }
}
