import PolyCore
@testable import PolyExchange
import XCTest

/// Roughness, metal and occlusion leave with an FBX file, in the order that each engine reads, and come back.
final class FBXSurfacePictureTests: XCTestCase {
    private let all = Set(ExchangeLossCode.allCases)

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func image(_ name: String, side: Int, _ color: (Int) -> [UInt8]) throws -> PolyCore.ImageResource {
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data((0..<side * side).flatMap(color)), width: side, height: side, isSRGB: false, preserveAlpha: false).get()
        return .init(name: name, format: .png, width: side, height: side, encodedBytes: png)
    }

    private static func rough(_ i: Int) -> UInt8 { UInt8(10 + i * 12) }
    private static func metal(_ i: Int) -> UInt8 { i % 3 == 0 ? 255 : 0 }
    private static func shade(_ i: Int) -> UInt8 { UInt8(250 - i * 10) }

    /// A wooden crate with every pixel different. The red channel of its surface picture is no occlusion, so it must not get out.
    private func crate(_ change: (inout MaterialResource) -> Void = { _ in }) throws -> DocumentSnapshot {
        var doc = GameAssetFixtures.empty("Crate")
        let surface = try image("Surface", side: 4) { [77, Self.rough($0), Self.metal($0), 255] }, shadows = try image("Shadows", side: 4) { [Self.shade($0), 0, 0, 255] }
        for item in [surface, shadows] { doc.images[item.id] = item }
        var wood = MaterialResource(name: "Old/Wood", metallicFactor: 1, roughnessFactor: 0.5)
        wood.metallicRoughnessTexture = TextureBinding(imageID: surface.id)
        wood.occlusionTexture = TextureBinding(imageID: shadows.id)
        wood.occlusionStrength = 0.5
        change(&wood)
        doc.materials[wood.id] = wood
        let mesh = MeshHandle.cube(), first = try XCTUnwrap(mesh.uvCoordinates())
        GameAssetFixtures.add(try mesh.addingUVLayer(name: "Second", coordinates: first).settingRenderUVLayer(0), name: "Crate", to: &doc, slots: [wood.id])
        return doc
    }

    private func pixels(_ data: Data) throws -> [[Int]] {
        let found = try XCTUnwrap(ColorService.decodeRGBA8(data: data, isSRGB: false)).bytes
        return stride(from: 0, to: found.count, by: 4).map { found[$0..<$0 + 4].map(Int.init) }
    }

    private func pictures(beside url: URL) throws -> [String: Data] {
        let files = try XCTUnwrap(FileManager.default.enumerator(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
        return Dictionary(uniqueKeysWithValues: try files.filter { $0.pathExtension == "png" }.map { ($0.lastPathComponent, try Data(contentsOf: $0)) })
    }

    /// What every pixel stands for, with the factors of the material in it.
    private let wanted = (0..<16).map { i in (occlusion: 1 + 0.5 * (Double(shade(i)) / 255 - 1), roughness: Double(rough(i)) / 255 * 0.5, metal: Double(metal(i)) / 255) }

    func testEachEngineGetsItsOwnOrderAndMacPolyReadsItBack() throws {
        for engine in [GameAssetConvention.unreal, .unity, .godot] {
            let doc = try crate(), root = try folder(), url = root.appendingPathComponent("Crate.fbx")
            let check = ExchangeRegistry.preflight(.fbx, snapshot: doc, gameAssets: engine)
            let report = try ExchangeRegistry.write(.fbx, snapshot: doc, to: url, approved: all, gameAssets: engine)
            XCTAssertNotNil(report.engineStep)
            XCTAssertEqual(check.engineStep, report.engineStep)
            let name = engine == .unity ? "Old-Wood_MetalOcclusionSmoothness.png" : "Old-Wood_ORM.png", files = try pictures(beside: url)
            XCTAssertEqual(Array(files.keys), [name], engine.rawValue)
            XCTAssertEqual(report.filesBeside?.map { root.appendingPathComponent($0).lastPathComponent }, [name])
            for (found, want) in zip(try pixels(try XCTUnwrap(files[name])), wanted) {
                let expected = engine == .unity ? [want.metal, want.occlusion, 0, 1 - want.roughness] : [want.occlusion, want.roughness, want.metal, 1]
                for (a, b) in zip(found, expected) { XCTAssertEqual(Double(a), b * 255, accuracy: 1.01, "\(engine) \(found) \(expected)") }
            }

            // The file links the picture without holding it, and its plain values are the average.
            let bytes = try Data(contentsOf: url), link = try XCTUnwrap(report.filesBeside?.first)
            XCTAssertNotNil(bytes.range(of: Data(link.utf8)))
            XCTAssertNil(bytes.range(of: try XCTUnwrap(files[name])))
            let alone = try XCTUnwrap(FBXImporter.importFBX(data: bytes, name: "Crate").snapshot.materials.values.first)
            XCTAssertNil(alone.metallicRoughnessTexture)
            XCTAssertEqual(alone.metallicFactor, wanted.map(\.metal).reduce(0, +) / 16, accuracy: 0.01)
            XCTAssertEqual(alone.roughnessFactor, wanted.map(\.roughness).reduce(0, +) / 16, accuracy: 0.01)

            let copy = try ExchangeRegistry.read(.fbx, from: url, authorizedRoot: root).snapshot, back = try XCTUnwrap(copy.materials.values.first)
            XCTAssertEqual(copy.images.count, 1)
            XCTAssertEqual(back.metallicRoughnessTexture, back.occlusionTexture)
            XCTAssertEqual([back.metallicFactor, back.roughnessFactor, back.occlusionStrength], [1, 1, 1])
            let read = try pixels(try XCTUnwrap(back.metallicRoughnessTexture.flatMap { copy.images[$0.imageID] }).encodedBytes)
            for (found, want) in zip(read, wanted) {
                for (a, b) in zip(found, [want.occlusion, want.roughness, want.metal]) { XCTAssertEqual(Double(a), b * 255, accuracy: 1.01, "\(engine) back") }
            }
        }
    }

    func testOcclusionOnAnotherMapHasItsOwnPicture() throws {
        let doc = try crate { $0.occlusionTexture?.uvLayerID = 1 }, root = try folder(), url = root.appendingPathComponent("Crate.fbx")
        let report = try ExchangeRegistry.write(.fbx, snapshot: doc, to: url, approved: all, gameAssets: .unity), files = try pictures(beside: url)
        XCTAssertEqual(Set(files.keys), ["Old-Wood_MetalOcclusionSmoothness.png", "Old-Wood_Occlusion.png"])
        XCTAssertTrue(report.engineStep?.contains("_Occlusion") == true)
        XCTAssertTrue(try pixels(try XCTUnwrap(files["Old-Wood_MetalOcclusionSmoothness.png"])).allSatisfy { $0[1] == 255 })
        for (found, want) in zip(try pixels(try XCTUnwrap(files["Old-Wood_Occlusion.png"])), wanted) { XCTAssertEqual(Double(found[0]), want.occlusion * 255, accuracy: 1.01) }
        let copy = try ExchangeRegistry.read(.fbx, from: url, authorizedRoot: root).snapshot, back = try XCTUnwrap(copy.materials.values.first)
        XCTAssertNil(back.metallicRoughnessTexture?.uvLayerID)
        XCTAssertNotNil(back.occlusionTexture?.uvLayerID)
        XCTAssertNotEqual(back.occlusionTexture?.imageID, back.metallicRoughnessTexture?.imageID)
    }

    /// Occlusion alone still becomes a full picture, so the engine needs no second kind of step.
    func testOcclusionAloneTakesThePlainValuesAlong() throws {
        let doc = try crate { $0.metallicRoughnessTexture = nil; $0.metallicFactor = 0 }, url = try folder().appendingPathComponent("Crate.fbx")
        try ExchangeRegistry.write(.fbx, snapshot: doc, to: url, approved: all)
        for (found, want) in zip(try pixels(try XCTUnwrap(pictures(beside: url)["Old-Wood_ORM.png"])), wanted) {
            for (a, b) in zip(found, [want.occlusion, 0.5, 0]) { XCTAssertEqual(Double(a), b * 255, accuracy: 1.01) }
        }
    }

    func testMaterialsWithTheSamePictureShareTheFile() throws {
        var doc = try crate()
        let wood = try XCTUnwrap(doc.materials.values.first)
        var paint = MaterialResource(name: "Red", baseColorFactor: [1, 0, 0, 1], metallicFactor: wood.metallicFactor, roughnessFactor: wood.roughnessFactor)
        (paint.metallicRoughnessTexture, paint.occlusionTexture, paint.occlusionStrength) = (wood.metallicRoughnessTexture, wood.occlusionTexture, wood.occlusionStrength)
        doc.materials[paint.id] = paint
        GameAssetFixtures.add(.cube(), name: "Lid", to: &doc, slots: [paint.id])
        let root = try folder(), url = root.appendingPathComponent("Crate.fbx")
        try ExchangeRegistry.write(.fbx, snapshot: doc, to: url, approved: all, gameAssets: .unity)
        XCTAssertEqual(try pictures(beside: url).count, 1)
        let copy = try ExchangeRegistry.read(.fbx, from: url, authorizedRoot: root).snapshot
        XCTAssertEqual(copy.images.count, 1)
        XCTAssertEqual(copy.materials.values.filter { $0.metallicRoughnessTexture != nil }.count, 2)
    }

    func testPlainMaterialsNeedNoFolderAndNoStep() throws {
        let doc = try crate { $0.metallicRoughnessTexture = nil; $0.occlusionTexture = nil }, root = try folder()
        let report = try ExchangeRegistry.write(.fbx, snapshot: doc, to: root.appendingPathComponent("Crate.fbx"), approved: all)
        XCTAssertNil(report.engineStep)
        XCTAssertNil(report.filesBeside)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["Crate.fbx"])
    }

    func testAMissingPictureStopsTheExport() throws {
        let doc = try crate { $0.metallicRoughnessTexture = TextureBinding(imageID: ImageID()) }
        XCTAssertTrue(ExchangeRegistry.preflight(.fbx, snapshot: doc).isBlocked)
    }
}
