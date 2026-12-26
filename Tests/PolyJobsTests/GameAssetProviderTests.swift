import Foundation
import ImageIO
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyStorage
import XCTest
@testable import PolyJobs

final class GameAssetProviderTests: XCTestCase {
    func testKenneyKitsUsePinnedIndividualModels() throws {
        let catalog = KenneyProvider().catalog
        XCTAssertEqual(catalog.count, 858)
        XCTAssertEqual(Set(catalog.map(\.id)).count, catalog.count)
        XCTAssertEqual(Set(catalog.compactMap(\.pack)).count, 14)
        XCTAssertEqual(catalog.filter { $0.kind == .character }.count, 24)
        for record in KenneyProvider.records {
            let item = record.asset
            XCTAssertEqual(item.source.host, "kenney.nl")
            XCTAssertEqual(item.license, "CC0 1.0")
            XCTAssertNil(item.transferKey)
            XCTAssertTrue(record.model.path.contains("/\(item.revision)/packs/\(item.id).glb"))
            XCTAssertEqual(item.thumbnail?.host, "raw.githubusercontent.com")
            XCTAssertEqual(record.digest.count, 64)
            XCTAssertGreaterThan(item.bytes, 0)
            XCTAssertEqual(item.tags.contains("rigged"), item.kind == .character)
        }
        let first = try XCTUnwrap(KenneyProvider.records.first)
        XCTAssertThrowsError(try first.check(Data(count: Int(first.bytes))))
    }

    func testQuaterniusLibrariesGroupTransfersAndIncludePosePreviews() throws {
        let provider = QuaterniusProvider()
        let catalog = provider.catalog
        XCTAssertEqual(catalog.filter { $0.kind == .character }.count, 2)
        XCTAssertEqual(catalog.filter { $0.kind == .animation }.count, 86)
        XCTAssertEqual(Set(catalog.map(\.id)).count, catalog.count)
        XCTAssertEqual(Set(catalog.compactMap(\.transferKey)), Set(QuaterniusProvider.Pack.allCases.map(\.digest)))
        for pack in QuaterniusProvider.Pack.allCases {
            let library = catalog.filter { $0.transferKey == pack.digest }
            XCTAssertEqual(library.count, 44)
            XCTAssertEqual(Set(library.map(\.bytes)), [pack.bytes])
            XCTAssertEqual(Set(library.compactMap(\.pack)).count, 1)
            XCTAssertFalse(pack.accepts(Data(count: Int(pack.bytes))))
        }
        for asset in catalog {
            XCTAssertEqual(asset.source.host, "quaternius.com")
            XCTAssertEqual(asset.license, "CC0 1.0")
            let data = try XCTUnwrap(provider.previewData(asset), asset.id)
            let preview = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            XCTAssertNotNil(CGImageSourceCreateImageAtIndex(preview, 0, nil))
        }
    }

    func testExtractSingleMotionWithoutChangingBinaryOffsets() throws {
        var json = Data(#"{"animations":[{"name":"Idle"},{"name":"Walk"}],"skins":[{"joints":[0]}]}"#.utf8)
        while !json.count.isMultiple(of: 4) { json.append(0x20) }
        var glb = Data()
        for value in [0x46546C67, 2, 32 + json.count, json.count, 0x4E4F534A] {
            withUnsafeBytes(of: UInt32(value).littleEndian) { glb.append(contentsOf: $0) }
        }
        glb.append(json)
        let payload = Data([4, 0, 0, 0, 66, 73, 78, 0, 3, 1, 4, 1])
        glb.append(payload)
        for clip in ["Walk", nil] {
            let result = try QuaterniusProvider.select(clip, in: glb)
            XCTAssertEqual(result.suffix(12), payload)
            let size = result.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8, as: UInt32.self) }
            XCTAssertEqual(Int(UInt32(littleEndian: size)), result.count)
            let scene = try XCTUnwrap(JSONSerialization.jsonObject(with: result.dropFirst(20).dropLast(12)) as? [String: Any])
            XCTAssertEqual(scene["animations"] as? [[String: String]], clip.map { [["name": $0]] })
            XCTAssertNotNil(scene["skins"])
        }
        XCTAssertThrowsError(try QuaterniusProvider.select("Unknown", in: glb))
        XCTAssertThrowsError(try QuaterniusProvider.select(nil, in: glb.dropLast()))
        XCTAssertThrowsError(try QuaterniusProvider.select(nil, in: Data()))
    }

    func testGamePackIntegration() async throws {
        let env = ProcessInfo.processInfo.environment
        let fixtures = env["MACPOLY_GAME_PACK_FIXTURES"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        try XCTSkipUnless(fixtures != nil || env["MACPOLY_GAME_PACK_LIVE"] == "1",
                          "Set MACPOLY_GAME_PACK_FIXTURES or MACPOLY_GAME_PACK_LIVE to exercise the real downloads.")
        let temp = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        let cache = temp.appendingPathComponent("packs")
        let store = OnlineAssetStore(root: temp.appendingPathComponent("native"))
        let provider = QuaterniusProvider(cache: cache)
        let hero = try XCTUnwrap(KenneyProvider.records.first { $0.id == "animated-characters-protagonists/adventurer" })
        let character: DocumentSnapshot
        if let fixtures {
            try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            for pack in QuaterniusProvider.Pack.allCases {
                let data = try Data(contentsOf: fixtures.appendingPathComponent(pack == .first ? "ual.glb" : "ual2.zip"))
                guard pack.accepts(data) else { return XCTFail("Invalid fixture for \(pack)") }
                try data.write(to: cache.appendingPathComponent(pack.digest))
            }
            let model = fixtures.appending(path: "packs/\(hero.id).glb")
            try hero.check(Data(contentsOf: model))
            character = try ExchangeRegistry.read(.glb, from: model).snapshot
        } else {
            let result = try await store.prepare(hero.asset, from: KenneyProvider())
            character = try PackageReader().read(at: XCTUnwrap(result.entry.url)).snapshot
        }
        XCTAssertEqual(character.skeletons.count, 1)
        XCTAssertEqual(character.clips.count, 10)

        for id in ["ual1/Walk_Loop", "ual2/Farm_Harvest", "ual1/mannequin", "ual2/mannequin-female"] {
            let asset = try XCTUnwrap(provider.catalog.first { $0.id == id })
            let prepared = try await store.prepare(asset, from: provider)
            let package = try XCTUnwrap(prepared.entry.url)
            let model = try PackageReader().read(at: package).snapshot
            XCTAssertFalse(model.meshes.isEmpty, id)
            XCTAssertFalse(model.skeletons.isEmpty, id)
            XCTAssertEqual(model.clips.count, asset.kind == .animation ? 1 : 0, id)
            let blank = DocumentSnapshot.makeEmpty()
            let use = try AssetImport(prepared.entry.target, from: model, path: package.path, method: .reuse, into: blank)
            let placed = try DocumentReducer.apply(command: use.command, to: blank, selection: .init()).get().snapshot
            XCTAssertEqual(placed.skeletons.count, model.skeletons.count, id)
            XCTAssertEqual(placed.clips.count, model.clips.count, id)
            if asset.kind == .animation {
                let evaluator = SceneEvaluator()
                let clip = try XCTUnwrap(placed.clips.keys.first)
                let start = evaluator.evaluate(snapshot: placed, clipID: clip, frame: 0)
                let next = evaluator.evaluate(snapshot: placed, clipID: clip, frame: 10)
                XCTAssertFalse(start.hasBlockingErrors || next.hasBlockingErrors)
                XCTAssertNotEqual(start.sceneBounds, next.sceneBounds, id)
            }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: cache.path).count, 2)
    }
}
