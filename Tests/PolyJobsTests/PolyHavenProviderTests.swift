import Foundation
import XCTest
@testable import PolyJobs

final class PolyHavenProviderTests: XCTestCase {
    let provider = PolyHavenProvider()

    private func entry(_ id: String) throws -> OnlineAsset {
        try XCTUnwrap(provider.catalog.first { $0.id == id })
    }

    private func plan(_ id: String, _ text: String) throws -> PolyHavenProvider.Plan {
        try .init(asset: entry(id), resolution: 1, data: Data(text.utf8))
    }

    private let file = """
        {"url":"https://dl.polyhaven.org/file/ph-assets/item","size":3,"md5":"900150983cd24fb0d6963f7d28e17f72"}
        """

    func testOfflineCatalogHasAllKindsAndPhysicalSizes() throws {
        XCTAssertGreaterThan(provider.catalog.count, 2400)
        XCTAssertEqual(Set(provider.catalog.map(\.id)).count, provider.catalog.count)
        let model = try entry("dirty_football")
        XCTAssertEqual(model.kind, .model)
        XCTAssertEqual(model.dimensions, [0.221395, 0.220047, 0.220009])
        XCTAssertTrue(model.tags.contains("soccer"))
        let material = try entry("concrete_floor_01")
        XCTAssertEqual(material.kind, .material)
        XCTAssertEqual(material.tileSize, [2,2])
        XCTAssertTrue(try entry("byzantine_stone_wall").tileSize.isEmpty)
        XCTAssertEqual(try entry("sunset_jhbcentral").kind, .environment)
        XCTAssertTrue(provider.catalog.allSatisfy {
            $0.revision.count == 40 && $0.thumbnail?.host == "cdn.polyhaven.com" &&
            $0.source.host == "polyhaven.com" && $0.defaultResolution == 2
        })
        XCTAssertTrue(OnlineAssetTransfer.agent.hasPrefix("MacPoly/"))
    }

    func testPlanPreservesGLTFPathsAndRejectsUnsafeSidecars() throws {
        func model(_ name: String) -> String {
            """
            {"gltf":{"1k":{"gltf":{"include":{"\(name)":\(file),"ball.bin":\(file)},\(file.dropFirst())}}}
            """
        }
        let scene = try plan("dirty_football", model("textures/color.jpg"))
        XCTAssertEqual(scene.files.map(\.path), ["dirty_football.gltf", "ball.bin", "textures/color.jpg"])
        XCTAssertEqual(scene.size, 9)
        for path in ["../outside.jpg", "/abs.png", "a//b.png", "a/../b.png", "a/%2F.png", "a.script", "BALL.bin"] {
            XCTAssertThrowsError(try plan("dirty_football", model(path)), path)
        }
    }

    func testHDRSizeChecksumAndHostPolicy() throws {
        let text = "{\"hdri\":{\"1k\":{\"hdr\":\(file)}}}"
        let hdr = try plan("sunset_jhbcentral", text)
        XCTAssertEqual(hdr.main, "sunset_jhbcentral.hdr")
        try hdr.files[0].verify(Data("abc".utf8))
        XCTAssertThrowsError(try hdr.files[0].verify(Data("xyz".utf8)))
        for bad in ["http://dl.polyhaven.org", "https://dl.polyhaven.org.evil.org", "https://user@dl.polyhaven.org"] {
            XCTAssertThrowsError(try plan("sunset_jhbcentral", text.replacingOccurrences(of: "https://dl.polyhaven.org", with: bad)))
        }
        XCTAssertThrowsError(try plan("sunset_jhbcentral", text.replacingOccurrences(of: "\"size\":3", with: "\"size\":268435457")))
    }

    func testPreferredPackedMapAndSeparateMapFallback() throws {
        func maps(_ names: [String]) throws -> PolyHavenProvider.Plan {
            let fields = names.map { "\"\($0)\":{\"1k\":{\"jpg\":\(file)}}" }
            return try plan("concrete_floor_01", "{" + fields.joined(separator: ",") + "}")
        }
        let packed = try maps(["Diffuse","arm","nor_gl","nor_dx","Rough","Metallic","AO"])
        XCTAssertEqual(packed.files.map(\.path), ["Diffuse.jpg","nor_gl.jpg","arm.jpg"])
        XCTAssertEqual(packed.packed, "arm.jpg")
        XCTAssertNil(packed.roughness)
        let separate = try maps(["Diffuse","Rough","Metallic","AO"])
        XCTAssertNil(separate.packed)
        XCTAssertEqual(separate.metallic, "Metallic.jpg")
        XCTAssertEqual(separate.roughness, "Rough.jpg")
        XCTAssertEqual(separate.occlusion, "AO.jpg")
        XCTAssertThrowsError(try maps(["Rough"]))
    }
}
