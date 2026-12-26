import Foundation
import PolyCore
import PolyMetal
import PolyStorage
import XCTest
@testable import PolyJobs

final class OnlineSurfaceTests: XCTestCase {
    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    /// Publish and reopen the library entry, apply it, clear its entire cache,
    /// save the destination, then reopen it with no access to any source file.
    private func apply(_ prepared: (DocumentSnapshot, AssetTarget), cache: URL) throws -> DocumentSnapshot {
        var (source, target) = prepared
        source.assets = [AssetMark(target: target)]
        let entry = cache.appendingPathComponent("Model.macpoly")
        _ = try PackageWriter().publishImport(source, to: entry)
        let read = try PackageReader().read(at: entry).snapshot
        XCTAssertEqual(read.assets.first?.target, target)
        var start = DocumentSnapshot.makeDefault()
        start.environment.exposureStops = 0.75
        start.environment.hdriRotationDegrees = 35
        start.environment.hdriBackgroundBlur = 0.25
        let cube = try XCTUnwrap(start.objects.values.first { $0.kind.meshData != nil }?.id)
        let result = try AssetImport(target, from: read, path: entry.path, method: .reuse, into: start,
                                     slot: target.kind == .material ? .init(objectID: cube, index: 0) : nil,
                                     skyOnly: target.kind == .world)
        let history = TransactionHistory(initialSnapshot: start)
        XCTAssertTrue(history.commit(command: result.command).isCommitted)
        let applied = history.currentSnapshot
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), start.semanticHash())
        try FileManager.default.removeItem(at: cache)
        let saved = try temporaryFolder().appendingPathComponent("Scene.macpoly")
        _ = try PackageWriter().write(snapshot: applied, to: saved)
        let reopened = try PackageReader().read(at: saved).snapshot
        XCTAssertFalse(reopened.images.values.contains(where: \.isMissingOrCorrupt))
        XCTAssertTrue(reopened.libraryLinks.isEmpty)
        if target.kind == .material {
            XCTAssertEqual(reopened.objects[cube]?.kind.meshData?.materialSlots.first, try XCTUnwrap(result.materialID))
        }
        return reopened
    }

    private func png(_ rgba: [UInt8], to url: URL) throws {
        try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(rgba), width: 1, height: 1, isSRGB: false).get().write(to: url)
    }

    private func bytes(_ binding: TextureBinding?, in scene: DocumentSnapshot) throws -> [UInt8] {
        let image = try XCTUnwrap(scene.images[try XCTUnwrap(binding).imageID])
        return try XCTUnwrap(ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: false)).bytes
    }

    func testWorldRetainsHighDynamicRangeAndUndoes() throws {
        let folder = try temporaryFolder(), file = folder.appendingPathComponent("sky.hdr")
        let data = try HDRILoader.encodeRadianceHDR(width: 8, height: 4, float32RGBA: [Float](repeating: 4, count: 8 * 4 * 4))
        try data.write(to: file)
        let prepared = try OnlineSurfaces.environment(at: file, in: folder, name: "Daylight")
        XCTAssertEqual(prepared.1, .world)
        let reopened = try apply(prepared, cache: folder)
        XCTAssertTrue(reopened.environment.hdriVisibleInBackground)
        XCTAssertEqual(reopened.environment.exposureStops, 0.75)
        XCTAssertEqual(reopened.environment.hdriRotationDegrees, 35)
        XCTAssertEqual(reopened.environment.hdriBackgroundBlur, 0.25)
        let sky = try XCTUnwrap(reopened.images[try XCTUnwrap(reopened.environment.hdriImageID)])
        XCTAssertEqual(sky.format, .hdr)
        XCTAssertEqual(sky.encodedBytes, data)
        let light = try HDRILoader.decodeRadianceHDR(data: sky.encodedBytes)
        XCTAssertEqual(light.float32RGBA[0], 4, accuracy: 0.05)
    }

    func testMaterialPacksSeparateMapsConvertsOpenGLAndUndoes() throws {
        let folder = try temporaryFolder()
        try png([120, 130, 140, 255], to: folder.appendingPathComponent("base.png"))
        try png([128, 99, 255, 255], to: folder.appendingPathComponent("normal.png"))
        try png([11, 11, 11, 255], to: folder.appendingPathComponent("ao.png"))
        try png([22, 22, 22, 255], to: folder.appendingPathComponent("rough.png"))
        try png([33, 33, 33, 255], to: folder.appendingPathComponent("metal.png"))
        let maps = OnlineMaterialMaps(color: "base.png", normal: "normal.png", roughness: "rough.png",
                                      metallic: "metal.png", occlusion: "ao.png", tileSize: [2, 1])
        let prepared = try OnlineSurfaces.material(at: maps.write(to: folder), in: folder, name: "Brass")
        XCTAssertEqual(prepared.1.kind, .material)
        let reopened = try apply(prepared, cache: folder)
        let brass = try XCTUnwrap(reopened.materials.values.first { $0.name == "Brass" })
        XCTAssertEqual(brass.realSize, RealSize(meters: 2, heightToWidth: 0.5))
        XCTAssertEqual(brass.metallicFactor, 1)
        XCTAssertEqual(brass.roughnessFactor, 1)
        XCTAssertEqual(try bytes(brass.baseColorTexture, in: reopened), [120, 130, 140, 255])
        XCTAssertEqual(try bytes(brass.normalTexture, in: reopened), [128, 156, 255, 255])
        XCTAssertEqual(try bytes(brass.metallicRoughnessTexture, in: reopened), [11, 22, 33, 255])
        XCTAssertEqual(brass.occlusionTexture, brass.metallicRoughnessTexture)
    }

    func testAlreadyPackedMapIsSharedAndUnchanged() throws {
        let folder = try temporaryFolder()
        try png([4, 5, 6, 255], to: folder.appendingPathComponent("base.png"))
        try png([7, 8, 9, 255], to: folder.appendingPathComponent("orm.png"))
        let url = try OnlineMaterialMaps(color: "base.png", packed: "orm.png").write(to: folder)
        let scene = try OnlineSurfaces.material(at: url, in: folder, name: "Metal").0
        let metal = try XCTUnwrap(scene.materials.values.first { $0.name == "Metal" })
        XCTAssertEqual(scene.images.count, 2)
        XCTAssertEqual(try bytes(metal.metallicRoughnessTexture, in: scene), [7, 8, 9, 255])
        XCTAssertEqual(metal.occlusionTexture, metal.metallicRoughnessTexture)
        XCTAssertNil(metal.normalTexture)
        XCTAssertNil(metal.realSize)
    }

    func testCorruptAndEscapingInputsCannotBePublished() throws {
        let folder = try temporaryFolder(), file = folder.appendingPathComponent("sky.hdr")
        let data = try HDRILoader.encodeRadianceHDR(width: 8, height: 4, float32RGBA: [Float](repeating: 1, count: 8 * 4 * 4))
        try data.dropLast().write(to: file)
        XCTAssertThrowsError(try OnlineSurfaces.environment(at: file, in: folder, name: "Bad"))
        let manifest = folder.appendingPathComponent("material.json")
        try JSONEncoder().encode(OnlineMaterialMaps(color: "../outside.png")).write(to: manifest)
        XCTAssertThrowsError(try OnlineSurfaces.material(at: manifest, in: folder, name: "Escape"))
        let outside = try temporaryFolder().appendingPathComponent("outside.png")
        try png([1, 2, 3, 255], to: outside)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link.png"), withDestinationURL: outside)
        try JSONEncoder().encode(OnlineMaterialMaps(color: "link.png")).write(to: manifest)
        XCTAssertThrowsError(try OnlineSurfaces.material(at: manifest, in: folder, name: "Link"))
    }
}
