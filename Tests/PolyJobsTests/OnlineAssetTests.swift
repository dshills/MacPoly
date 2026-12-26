import Foundation
import PolyCore
import PolyExchange
import PolyEvaluation
import PolyStorage
import XCTest
@testable import PolyJobs

final class OnlineAssetTests: XCTestCase {
    private struct Sample: OnlineAssetProvider {
        var id = "fixture"
        var name = "Test catalog"
        var revision = "1"
        var fail = false
        var catalog: [OnlineAsset] {
            let site = URL(string: "https://example.org")!
            return [OnlineAsset(id: "sample", name: "Wooden blocks", category: "Toys", dimensions: [1, 2, 1],
                                bytes: 512, thumbnail: nil, source: site, author: "Builder",
                                license: "Example", licenseURL: site, revision: revision)]
        }

        func download(_ asset: OnlineAsset, to folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
            let url = folder.appendingPathComponent("Blocks.usda")
            try Data("""
                #usda 1.0
                ( metersPerUnit = 1 )
                def Cube "A" { double size = 1 }
                def Cube "B" { double size = 2 }
                """.utf8).write(to: url)
            if fail { throw CancellationError() }
            return url
        }
    }

    func testSearchCachePlacementAndCredits() async throws {
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cache) }
        let store = OnlineAssetStore(root: cache)
        var provider = Sample()
        let asset = provider.catalog[0]
        XCTAssertEqual(OnlineAssets.search(provider, query: "builder wood", category: "Toys", maxSize: 2), [asset])
        XCTAssertTrue(OnlineAssets.search(provider, query: "wood", maxSize: 1.9).isEmpty)
        XCTAssertTrue(OnlineAssets.search(provider, query: "", category: "Furniture").isEmpty)
        let prepared = try await store.prepare(asset, from: provider)
        let package = try XCTUnwrap(prepared.entry.url)
        XCTAssertEqual(prepared.entry.target.kind, .collection)
        let source = try PackageReader().read(at: package).snapshot
        let blank = DocumentSnapshot.makeEmpty()
        let use = try AssetImport(prepared.entry.target, from: source, path: package.path, method: .reuse, into: blank)
        let placed = try DocumentReducer.apply(command: use.command, to: blank, selection: .init()).get().snapshot
        XCTAssertEqual(placed.meshes.count, 2)
        XCTAssertEqual(Set(placed.objects.values.compactMap { $0.importSource?.credit }), [asset.credit])
        let output = cache.appendingPathComponent("blocks.glb")
        let losses = ExchangeRegistry.preflight(.glb, snapshot: placed).requiredLossCodes
        try ExchangeRegistry.write(.glb, snapshot: placed, to: output, approved: losses)
        let credits = output.appendingPathExtension("credits.txt")
        XCTAssertEqual(try String(contentsOf: credits, encoding: .utf8), asset.credit + "\n")
        try Data("unrelated".utf8).write(to: credits)
        let report = try ExchangeRegistry.write(.glb, snapshot: placed, to: output, approved: losses, overwrite: true)
        XCTAssertTrue(report.warnings.contains { $0.code == "exchange.credits" })
        XCTAssertEqual(try String(contentsOf: credits, encoding: .utf8), "unrelated")

        provider.fail = true
        let reused = try await OnlineAssetStore(root: cache).prepare(asset, from: provider)
        XCTAssertEqual(prepared.entry, reused.entry)
        provider.id = "another"
        let cached = await store.cachedEntries(from: provider)
        XCTAssertTrue(cached.isEmpty)
        provider.id = "fixture"
        provider.revision = "2"
        do {
            _ = try await store.prepare(provider.catalog[0], from: provider)
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: cache.path).count, 3)
    }

    func testDetailLevelsKeepOriginalAndExportReducedMeshes() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.uvSphere(segments: 64, rings: 32)
        let sphere = SceneObject(name: "Sphere", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
        let small = MeshHandle.cube()
        let cube = SceneObject(name: "Small", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: small.meshID)))
        for (object, geometry) in [(sphere, mesh), (cube, small)] {
            scene = try DocumentReducer.apply(command: .addObject(object: object, mesh: geometry), to: scene, selection: .init()).get().snapshot
        }
        try OnlineAssetStore.addDetailLevels(to: &scene)
        XCTAssertNil(scene.objects[cube.id]?.gameAsset)
        XCTAssertEqual(scene.objects[sphere.id]?.gameAsset?.levels.count, 2)
        let realized = GameAssetRealization(scene, owners: [sphere.id])
        XCTAssertTrue(realized.errors.isEmpty, "\(realized.errors)")
        let levels = try XCTUnwrap(realized.assets[sphere.id]?.levels)
        XCTAssertEqual(levels.count, 2)
        var triangles = mesh.cornerCount - 2 * mesh.faceCount
        for level in levels {
            let id = try XCTUnwrap(realized.snapshot.objects[level.objectID]?.kind.meshData?.meshID)
            let geometry = try XCTUnwrap(realized.snapshot.meshes[id])
            let reduced = geometry.cornerCount - 2 * geometry.faceCount
            XCTAssertGreaterThan(reduced, 0)
            XCTAssertLessThan(reduced, triangles)
            triangles = reduced
        }
        let glb = try GLBExporter.exportGLB(snapshot: scene, options: .init(approvedLosses: Set(ExchangeLossCode.allCases)))
        XCTAssertNotNil(glb.data.range(of: Data("MSFT_lod".utf8)))
        XCTAssertEqual(scene.meshes[mesh.meshID]?.contentHashHex, mesh.contentHashHex)
    }


    func testSimReadyIntegration() async throws {
        let env = ProcessInfo.processInfo.environment
        let selection = env["MACPOLY_SIMREADY_LIVE"] ?? ""
        try XCTSkipIf(selection.isEmpty, "Set MACPOLY_SIMREADY_LIVE to comma-separated IDs to test downloads.")
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cache) }
        let store = OnlineAssetStore(root: cache), provider = SimReadyProvider()
        for id in selection.split(separator: ",") {
            let asset = try XCTUnwrap(provider.catalog.first { $0.id == id })
            let prepared = try await store.prepare(asset, from: provider)
            let url = try XCTUnwrap(prepared.entry.url)
            let model = try PackageReader().read(at: url).snapshot
            let room = DocumentSnapshot.makeEmpty()
            let use = try AssetImport(prepared.entry.target, from: model, path: url.path, method: .reuse, into: room)
            let scene = try DocumentReducer.apply(command: use.command, to: room, selection: .init()).get().snapshot
            XCTAssertTrue(scene.objects.values.contains { $0.kind.meshData != nil && scene.effectiveRenderVisible(objectID: $0.id) }, "\(asset.id) has no visible model")
            XCTAssertTrue(scene.objects.values.contains { $0.importSource?.credit == asset.credit })
            XCTAssertEqual(PhysicsRun.problems(in: scene).filter { !$0.isWarning }, [], asset.id)
            print("SimReady \(asset.id), meshes \(scene.meshes.count), images \(scene.images.count), warnings \(prepared.warnings)")
            if id == "storage_crate_plasticBlack_a01" {
                XCTAssertTrue(prepared.entry.summary.contains("/RootNode{PhysX}=Disabled"))
                XCTAssertEqual(scene.images.count, 3)
                let body = try XCTUnwrap(scene.objects.values.compactMap(\.physics).first)
                XCTAssertEqual(body.mass, 2.80534, accuracy: 1e-4)
                XCTAssertEqual(body.friction, 0.4, accuracy: 1e-4)
                XCTAssertEqual(body.bounce, 0.4, accuracy: 1e-4)
                XCTAssertTrue(scene.objects.values.contains { $0.gameAsset?.levels.count == 2 })
                XCTAssertFalse(prepared.warnings.contains { $0.contains("Texture offsets") })
            }
        }
    }
}
