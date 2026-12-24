import PolyCore
import PolyGeometry
@testable import PolyStorage
import XCTest

final class RealMaterialStorageTests: XCTestCase {
    private func temp() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    func testRealSizeSurvivesSavingAndOnlyItNeedsTheNewReader() throws {
        let root = try temp()
        for (n, size) in [RealSize(meters: 1.2, spread: .boards, count: 8, along: 3, followsLength: true, turn: 90),
                          RealSize(meters: 0.05, unwrapped: 1.8, covered: true), RealSize(meters: 2, spread: .rows, count: 26, along: 8)].enumerated() {
            var scene = DocumentSnapshot.makeDefault()
            let id = try XCTUnwrap(scene.materials.keys.first)
            scene.materials[id]?.realSize = size
            let url = root.appending(path: "\(n).macpoly"), manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
            XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
            XCTAssertTrue(manifest.requiredFeatures.contains("real-size.v1"))
            let back = try PackageReader().read(at: url).snapshot
            XCTAssertEqual(back.materials[id]?.realSize, size)
            XCTAssertEqual(back.semanticHash(), scene.semanticHash())
            scene.materials[id]?.realSize = nil
            XCTAssertNotEqual(back.semanticHash(), scene.semanticHash())
        }
        let plain = root.appending(path: "Plain.macpoly"), manifest = try PackageWriter().write(snapshot: .makeDefault(), to: plain).manifest
        XCTAssertFalse(manifest.requiredFeatures.contains("real-size.v1"))
        for file in try FileManager.default.contentsOfDirectory(at: plain.appending(path: "materials"), includingPropertiesForKeys: nil) {
            XCTAssertFalse(String(decoding: try Data(contentsOf: file), as: UTF8.self).contains("realSize"))
        }
    }

    func testImpossibleSizesAreRefused() throws {
        for size in [RealSize(meters: 0), RealSize(meters: .nan), RealSize(meters: 1, count: 0), RealSize(meters: 1, turn: 400),
                     RealSize(meters: 1, unwrapped: -1), RealSize(meters: 1, spread: .rows, count: 3), RealSize(meters: 1, along: 5000)] {
            XCTAssertThrowsError(try size.validate(), "\(size)")
        }
    }

    func testEveryMaterialHasItsOwnNamePlaceAndSurface() throws {
        let all = RealMaterial.all
        XCTAssertGreaterThanOrEqual(all.count, 60)
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        XCTAssertEqual(Set(all.map(\.name)).count, all.count)
        XCTAssertEqual(Set(all.map(\.materialID)).count, all.count)
        var surfaces = Set<String>()
        for index in 0..<pg_synth_count() {
            var info = PGSynthInfo()
            XCTAssertEqual(pg_synth_info(index, &info), PG_OK)
            surfaces.insert(String(cString: info.name))
        }
        XCTAssertEqual(all.map(\.id).filter { !surfaces.contains($0) }, [])
        XCTAssertTrue(all.allSatisfy { !$0.catalog.isEmpty && !$0.tags.isEmpty && !$0.summary.isEmpty })
    }

    func testALibraryIsDrawnTheSameEveryTimeAndOpens() throws {
        let root = try temp()
        XCTAssertThrowsError(try RealMaterialLibrary.project("Cheese"))
        XCTAssertEqual(RealMaterialLibrary.families.count, 13)
        let one = try RealMaterialLibrary.project("Ceramic", pixels: 128), two = try RealMaterialLibrary.project("Ceramic", pixels: 128)
        XCTAssertEqual(one.documentID, two.documentID)
        XCTAssertEqual(one.images.mapValues(\.sha256), two.images.mapValues(\.sha256))
        XCTAssertEqual(one.assets, two.assets)
        let url = root.appending(path: "Ceramic Materials.macpoly")
        _ = try PackageWriter().write(snapshot: one, to: url)
        let back = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(back.assets, one.assets)
        XCTAssertEqual(back.materials.count, RealMaterial.all.filter { $0.family == "Ceramic" }.count)
        XCTAssertTrue(back.materials.values.allSatisfy { $0.realSize != nil })
        XCTAssertTrue(back.assets.allSatisfy { $0.previewID.map { back.images[$0]?.width == 384 } == true })
    }

    func testWeatherIsKeptAndNeedsTheNewReader() throws {
        let root = try temp()
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id), original = scene.objects[id]?.kind.meshData?.materialSlots.first ?? nil
        for (recipe, reader) in [(SurfaceWearPreset.wood.recipe(size: 1), "1.13.0"), (SurfaceWear.Recipe(dust: 0.4, wetness: 0.7), "1.17.0")] {
            scene.objects[id]?.surfaceWear = SurfaceWear(recipe: recipe, slots: [.init(index: 0, original: original, worn: nil)],
                                                         slotCount: 1, uvLayerID: 0, source: "x")
            let url = root.appending(path: "\(reader).macpoly"), manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
            XCTAssertEqual(manifest.minimumReaderVersion, reader)
            XCTAssertEqual(manifest.requiredFeatures.contains("surface-aging.v1"), reader == "1.17.0")
            XCTAssertEqual(try PackageReader().read(at: url).snapshot.objects[id]?.surfaceWear?.recipe, recipe)
        }
    }
}
