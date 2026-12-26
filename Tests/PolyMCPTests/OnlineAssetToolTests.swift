import Foundation
import PolyCore
import PolyJobs
import PolyStorage
import XCTest
@testable import PolyMCP

final class OnlineAssetToolTests: XCTestCase {
    private struct Fixtures: OnlineAssetProvider {
        let id = "fixtures"
        let name = "Studio"
        var duringTransfer: (@Sendable () async throws -> Void)?
        var catalog: [OnlineAsset] {
            let origin = URL(string: "https://example.org")!
            return ["small", "large", "broken", "oversized"].map { key in
                let size: Double = key == "small" ? 1 : 2
                return OnlineAsset(id: key, name: "\(key) box", category: "Props", dimensions: [size, size, size],
                                   bytes: key == "oversized" ? 512 << 20 : 1024, thumbnail: nil, source: origin,
                                   author: "Builder", license: "Fixture", licenseURL: origin, revision: "v1",
                                   pack: ["small", "large"].contains(key) ? "Props" : nil)
            }
        }

        func download(_ asset: OnlineAsset, to folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
            guard asset.id != "broken" else { throw LibraryError("Missing box.") }
            try await duringTransfer?()
            let file = folder.appending(path: "Box.usda")
            try Data("""
                #usda 1.0
                ( metersPerUnit = 1 )
                def Cube "Box" (apiSchemas = ["PhysicsRigidBodyAPI", "PhysicsCollisionAPI", "PhysicsMassAPI"]) {
                    double size = \(asset.dimensions[0])
                    float physics:mass = 2.4
                }
                """.utf8).write(to: file)
            return file
        }
    }

    private func read(_ result: MCPToolCallResult) throws -> JSONValue {
        XCTAssertFalse(result.isError, "\(result)")
        guard case .text(let text)? = result.content.first else { throw CocoaError(.coderInvalidValue) }
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    func testDiscoverAndSearchOnlineCatalogWithoutDownloading() async throws {
        let host = InMemoryMCPDocumentHost(), tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        XCTAssertTrue(MCPToolGuide.onlyLooks("asset_library", ["action": .string("onlineSearch")]))
        XCTAssertFalse(MCPToolGuide.onlyLooks("asset_library", ["action": .string("onlineUse")]))
        XCTAssertEqual(MCPToolGuide.annotations(for: "asset_library")["openWorldHint"], .bool(true))
        XCTAssertEqual(MCPToolGuide.search("SimReady").first?.name, "asset_library")
        let report = try read(await tools.callTool(name: "asset_library", arguments: [
            "action": .string("onlineSearch"), "provider": .string("simready"), "search": .string("plastic crate"),
            "category": .string("Storage"), "maxSize": .double(0.7), "limit": .int(1)
        ]))
        let first = try XCTUnwrap(report["assets"]?.arrayValue?.first)
        XCTAssertEqual(first["asset"], .string("storage_crate_plasticBlack_a01"))
        XCTAssertEqual(first["license"], .string("CC BY 4.0"))
        XCTAssertGreaterThan(first["bytes"]?.intValue ?? 0, 0)
        XCTAssertEqual(report["nextOffset"], .int(1))
        let history = await host.readHistorySummary()
        XCTAssertEqual(history.undoCount, 0)
    }

    func testCatalogKindsAndResolutionGuards() async throws {
        let host = InMemoryMCPDocumentHost()
        let tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let report = try read(await tools.callTool(name: "asset_library", arguments: [
            "action": .string("onlineSearch"), "provider": .string("polyhaven"), "assetType": .string("material"),
            "resolutionK": .int(1), "search": .string("concrete_floor_01")
        ]))
        let match = try XCTUnwrap(report["assets"]?.arrayValue?.first)
        XCTAssertEqual(match["assetType"], .string("material"))
        XCTAssertEqual(match["resolutionK"], .int(1))
        XCTAssertEqual(match["tileSizeMeters"]?.arrayValue?.first?.doubleValue, 2)
        for extra: [String: JSONValue] in [
            ["asset": .string("concrete_floor_01")],
            ["asset": .string("sunset_jhbcentral"), "position": .array([])],
            ["asset": .string("dirty_football"), "resolutionK": .int(13)],
            ["placements": .array([.object(["asset": .string("concrete_floor_01")])])]
        ] {
            var input = extra
            input["provider"] = .string("polyhaven")
            input["action"] = .string("onlineUse")
            let result = await tools.callTool(name: "asset_library", arguments: input)
            XCTAssertTrue(result.isError)
        }
        let history = await host.readHistorySummary()
        XCTAssertEqual(history.undoCount, 0)
    }

    func testPackInstallationResumesAfterCancellation() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = OnlineAssetStore(root: folder), source = Fixtures()
        let plan = try XCTUnwrap(OnlineAssetPack(provider: source, name: "Props"))
        XCTAssertEqual(plan.assets.count, 2)
        let worker = Task {
            try await plan.install(from: source, store: store, progress: { _, _ in }, completed: { _, _ in
                withUnsafeCurrentTask { $0?.cancel() }
            })
        }
        do {
            try await worker.value
            XCTFail("Cancellation should stop installation between items.")
        } catch is CancellationError {}
        let done = await store.cachedEntries(from: source)
        XCTAssertEqual(Set(done.keys), ["small"])
        let rest = try XCTUnwrap(OnlineAssetPack(provider: source, name: plan.name, excluding: Set(done.keys)))
        XCTAssertEqual(rest.assets.map(\.id), ["large"])
        try await rest.install(from: source, store: store, progress: { _, _ in }, completed: { _, _ in })
        let all = await store.cachedEntries(from: source)
        XCTAssertEqual(Set(all.keys), ["small", "large"])
    }

    func testPlanReviewAssemblyPersistenceAndUndo() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OnlineAssetStore(root: root)
        let online = MCPOnlineAssets(providers: [Fixtures()], store: store)
        let start = DocumentSnapshot.makeEmpty()
        let host = InMemoryMCPDocumentHost(initialSnapshot: start)
        let tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func request(_ action: String, _ extra: [String: JSONValue] = [:]) async throws -> JSONValue {
            let args: [String: JSONValue] = ["action": .string(action), "search": .string("two small boxes")]
            return try read(await tools.handleAssetLibrary(args.merging(extra) { _, v in v }, online: online))
        }
        for action in ["discover", "planScene", "buildScene"] {
            XCTAssertEqual(MCPToolGuide.onlyLooks("asset_library", ["action": .string(action)]), action != "buildScene")
        }
        let results = try await request("discover")
        XCTAssertEqual(results["assets"]?.arrayValue?.first?["asset"], .string("small"))
        let preview = try await request("planScene")
        XCTAssertEqual(preview["placements"]?.arrayValue?.count, 2)
        let id = try XCTUnwrap(preview["planID"])
        for args: [String: JSONValue] in [["planID": .string("wrong"), "download": .bool(true)], ["planID": id]] {
            do { _ = try await request("buildScene", args); XCTFail("Unreviewed or uncached assembly succeeded.") }
            catch { XCTAssertFalse(FileManager.default.fileExists(atPath: root.path)) }
        }
        let before = await host.readSnapshot()
        XCTAssertEqual(before.semanticHash(), start.semanticHash())
        let built = try await request("buildScene", ["planID": id, "download": .bool(true)])
        let result = await host.readSnapshot()
        let models = try XCTUnwrap(built["objectIDs"]?.arrayValue)
        XCTAssertEqual(models.count, 2)
        XCTAssertEqual(Set(models.compactMap(\.stringValue)).count, 2)
        XCTAssertEqual(result.objects.count, 3)
        XCTAssertEqual(result.meshes.count, 1)
        XCTAssertNotNil(result.renderSettings.activeCameraID)
        XCTAssertEqual(ModelCredits.inScene(result).count, 1)
        let file = root.appending(path: "Example.macpoly")
        try PackageWriter().publishImport(result, to: file)
        let reopened = try PackageReader().read(at: file).snapshot
        XCTAssertEqual(result.semanticHash(), reopened.semanticHash())
        let history = await host.readHistorySummary()
        XCTAssertEqual(history.undoCount, 1)
        let undone = try await host.undo()
        XCTAssertEqual(undone.snapshot.semanticHash(), start.semanticHash())
        _ = try await request("buildScene", ["planID": id, "frameScene": .bool(false)])
        let cached = await host.readSnapshot()
        XCTAssertNil(cached.renderSettings.activeCameraID)
        XCTAssertEqual(cached.objects.count, 2)
    }

    func testProviderLicensesAndLiveOptIn() async throws {
        let host = InMemoryMCPDocumentHost(), tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let input: [String: JSONValue] = ["action": .string("onlineSearch"), "provider": .string("simready")]
        func find(_ overrides: [String: JSONValue]) async -> MCPToolCallResult {
            await tools.callTool(name: "asset_library", arguments: input.merging(overrides) { _, value in value })
        }
        let publicDomain = try read(await find(["license": .string("cc0")]))
        XCTAssertEqual(publicDomain["count"], .int(0))
        let commercial = try read(await find(["license": .string("commercial")]))
        XCTAssertEqual(commercial["count"], .int(88))
        XCTAssertEqual(commercial["assets"]?.arrayValue?.first?["requiresAttribution"], .bool(true))
        let museum = try read(await find(["provider": .string("smithsonian"), "license": .string("cc0")]))
        XCTAssertGreaterThan(museum["count"]?.intValue ?? 0, 0)
        XCTAssertEqual(museum["assets"]?.arrayValue?.first?["requiresAttribution"], .bool(false))
        let local = try read(await find(["provider": .string("sketchfab")]))
        XCTAssertEqual(local["nextCursor"], .null)
        for args: [String: JSONValue] in [["live": .bool(true)], ["cursor": .string("x")], ["license": .string("unknown")]] {
            let error = await find(args)
            XCTAssertTrue(error.isError)
        }
        let cache = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cache) }
        do {
            _ = try await tools.handleAssetLibrary([
                "action": .string("onlineUse"), "download": .bool(true), "license": .string("commercial"),
                "placements": .array([.object(["asset": .string("small")])])
            ], online: MCPOnlineAssets(providers: [Fixtures()], store: OnlineAssetStore(root: cache)))
            XCTFail("Unknown licenses must not pass the commercial filter.")
        } catch { XCTAssertTrue(String(describing: error).contains("license")) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
    }

    func testGamePacksCountSharedDownloadsOnce() throws {
        let source = QuaterniusProvider()
        let pack = try XCTUnwrap(OnlineAssetPack(provider: source, name: "Universal Animation Library 1"))
        XCTAssertEqual(pack.assets.count, 44)
        XCTAssertEqual(pack.bytes, 7_618_436)
        XCTAssertNil(OnlineAssetPack(provider: source, name: "Other"))
        let done = Set(pack.assets.map(\.id))
        let empty = try XCTUnwrap(OnlineAssetPack(provider: source, name: pack.name, excluding: done))
        XCTAssertEqual(empty.bytes, 0)
        XCTAssertTrue(empty.assets.isEmpty)
    }

    func testLiveMotionTransfersWithoutAddingAMannequin() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MACPOLY_GAME_PACK_LIVE"] == "1", "Opt in to game pack downloads.")
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = OnlineAssetStore(root: folder)
        let online = MCPOnlineAssets(providers: [QuaterniusProvider(), KenneyProvider()], store: store)
        let host = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty())
        let tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let find = try read(await tools.handleAssetLibrary([
            "action": .string("onlineSearch"), "provider": .string("quaternius"), "pack": .string("Universal Animation Library 1"),
            "assetType": .string("animation")
        ], online: online))
        XCTAssertEqual(find["count"]?.intValue, 43)
        _ = try read(await tools.handleAssetLibrary([
            "action": .string("onlineUse"), "provider": .string("quaternius"), "asset": .string("ual2/mannequin-female"),
            "download": .bool(true)
        ], online: online))
        let start = await host.readSnapshot()
        let id = try XCTUnwrap(start.skeletons.keys.first)
        let move = try read(await tools.handleAssetLibrary([
            "action": .string("onlineUse"), "provider": .string("quaternius"), "asset": .string("ual1/Walk_Loop"),
            "download": .bool(true), "skeleton": .string(id.uuidString)
        ], online: online))
        XCTAssertNotNil(move["placements"]?.arrayValue?.first?["clipID"])
        let after = await host.readSnapshot()
        XCTAssertEqual(after.objects.count, start.objects.count)
        XCTAssertEqual(after.skeletons.count, 1)
        XCTAssertGreaterThan(after.clips.count, start.clips.count)
        let saved = folder.appending(path: "Motion.macpoly")
        try PackageWriter().publishImport(after, to: saved)
        let reopened = try PackageReader().read(at: saved).snapshot
        XCTAssertEqual(reopened.clips.count, after.clips.count)
        let undone = try await host.undo()
        XCTAssertEqual(undone.snapshot.semanticHash(), start.semanticHash())
        _ = try read(await tools.handleAssetLibrary([
            "action": .string("onlineUse"), "provider": .string("quaternius"), "asset": .string("ual1/Walk_Loop")
        ], online: online))
        let withFigure = await host.readSnapshot()
        XCTAssertGreaterThan(withFigure.clips.count, start.clips.count)
        XCTAssertGreaterThan(withFigure.objects.count, start.objects.count)
    }

    func testLiveAmbientMaterials() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MACPOLY_LIVE_PROVIDERS"] == "1", "Opt in to live asset downloads.")
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let provider = AmbientCGProvider(), store = OnlineAssetStore(root: folder)
        let online = MCPOnlineAssets(providers: [provider], store: store)
        let start = DocumentSnapshot.makeDefault()
        let mesh = try XCTUnwrap(start.objects.values.first { $0.kind.meshData != nil }?.id)
        let host = InMemoryMCPDocumentHost(initialSnapshot: start)
        let tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        for key in ["Rubber001", "Metal001", "PavingStones036"] {
            let args: [String: JSONValue] = ["action": .string("onlineUse"), "asset": .string(key),
                                            "resolutionK": .int(1), "object": .string(mesh.uuidString), "download": .bool(true)]
            _ = try read(await tools.handleAssetLibrary(args, online: online))
            let snapshot = await host.readSnapshot()
            let id = try XCTUnwrap(snapshot.objects[mesh]?.kind.meshData?.materialSlots.first ?? nil)
            let material = try XCTUnwrap(snapshot.materials[id])
            XCTAssertNotNil(material.baseColorTexture)
            XCTAssertNotNil(material.normalTexture)
            XCTAssertNotNil(material.metallicRoughnessTexture)
            if key == "Rubber001" { XCTAssertEqual(material.realSize?.meters, 0.75) }
            if key == "Metal001" { XCTAssertEqual(material.metallicFactor, 1) }
            if key == "PavingStones036" { XCTAssertNotNil(material.occlusionTexture) }
            _ = try await host.undo()
        }
        let scene = await host.readSnapshot()
        XCTAssertEqual(scene.semanticHash(), start.semanticHash())
    }

    func testLivePolyHaven() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MACPOLY_LIVE_PROVIDERS"] == "1", "Opt in to live asset downloads.")
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let provider = PolyHavenProvider(), store = OnlineAssetStore(root: folder)
        let online = MCPOnlineAssets(providers: [provider], store: store)
        let start = DocumentSnapshot.makeDefault()
        let mesh = try XCTUnwrap(start.objects.values.first { $0.kind.meshData != nil }?.id)
        let host = InMemoryMCPDocumentHost(initialSnapshot: start)
        let tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        for key in ["dirty_football", "concrete_floor_01", "sunset_jhbcentral"] {
            let asset = try XCTUnwrap(provider.catalog.first { $0.id == key })
            var args: [String: JSONValue] = ["action": .string("onlineUse"), "asset": .string(key), "resolutionK": .int(1), "download": .bool(true)]
            if asset.kind == .material { args["object"] = .string(mesh.uuidString) }
            let result = try read(await tools.handleAssetLibrary(args, online: online))
            XCTAssertEqual(result["placements"]?.arrayValue?.count, 1)
            let cached = await store.cached(asset, from: provider, resolution: 1)
            XCTAssertNotNil(cached)
            let separate = await store.cached(asset, from: provider, resolution: 2)
            XCTAssertNil(separate)
        }
        let scene = await host.readSnapshot()
        XCTAssertGreaterThan(scene.meshes.count, start.meshes.count)
        XCTAssertNotNil(scene.environment.hdriImageID)
        let material = try XCTUnwrap(scene.objects[mesh]?.kind.meshData?.materialSlots.first ?? nil)
        XCTAssertNotNil(scene.materials[material]?.baseColorTexture)
        XCTAssertNotNil(scene.materials[material]?.normalTexture)
        XCTAssertFalse(scene.images.values.contains(where: \.isMissingOrCorrupt))
        for _ in 0..<3 { _ = try await host.undo() }
        let undone = await host.readSnapshot()
        XCTAssertEqual(start.semanticHash(), undone.semanticHash())
    }

    func testBatchReusesMeshesAndUndoesAsOneEdit() async throws {
        let cache = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cache) }
        let online = MCPOnlineAssets(providers: [Fixtures()], store: OnlineAssetStore(root: cache))
        let host = InMemoryMCPDocumentHost(), tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let before = await host.readSnapshot()
        let report = try read(await tools.handleAssetLibrary([
            "action": .string("onlineUse"), "provider": .string("fixtures"), "download": .bool(true),
            "placements": .array([
                .object(["asset": .string("small"), "position": .array([.int(2), .int(1), .int(0)])]),
                .object(["asset": .string("small"), "normal": .array([.int(2), .int(0), .int(0)])]),
                .object(["asset": .string("large"), "position": .array([.int(-4), .int(0), .int(0)])])
            ])
        ], online: online))
        let after = await host.readSnapshot()
        let ids = try XCTUnwrap(report["placements"]?.arrayValue?.compactMap { $0["objectID"]?.stringValue.flatMap(ObjectID.init(uuidString:)) })
        guard ids.count == 3 else { return XCTFail("Expected three placed models, got \(ids.count)") }
        XCTAssertEqual(report["placements"]?.arrayValue?.first?["physicsCount"], .int(1))
        XCTAssertEqual(after.objects[ids[0]]?.physics?.mass ?? 0, 2.4, accuracy: 1e-5)
        XCTAssertEqual(after.libraryLinks.count, before.libraryLinks.count)
        XCTAssertEqual(after.meshes.count, before.meshes.count + 2)
        XCTAssertTrue(ids.allSatisfy { after.objects[$0]?.importSource?.credit?.contains("Builder") == true })
        let credits = try read(await tools.callTool(name: "asset_library", arguments: ["action": .string("credits")]))
        XCTAssertEqual(credits["count"], .int(2))
        let package = cache.appending(path: "Credit.macpoly")
        try PackageWriter().publishImport(after, to: package)
        let reopened = try PackageReader().read(at: package).snapshot
        XCTAssertEqual(ModelCredits.inScene(reopened), ModelCredits.inScene(after))
        XCTAssertEqual(after.worldMatrix(objectID: ids[0]).columns.3.y, 1.5, accuracy: 1e-6)
        XCTAssertEqual(after.worldMatrix(objectID: ids[1]).columns.3.x, 0.5, accuracy: 1e-6)
        XCTAssertEqual(after.worldMatrix(objectID: ids[2]).columns.3.x, -4, accuracy: 1e-6)
        let history = await host.readHistorySummary()
        XCTAssertEqual(history.undoCount, 1)
        let undone = try await host.undo()
        XCTAssertEqual(undone.snapshot.semanticHash(), before.semanticHash())
        let local = try read(await tools.handleAssetLibrary([
            "action": .string("onlineSearch"), "downloadedOnly": .bool(true), "maxSize": .int(1)
        ], online: online))
        XCTAssertEqual(local["count"], .int(1))
        let cached = try read(await tools.handleAssetLibrary(["action": .string("onlineUse"), "asset": .string("small")], online: online))
        XCTAssertEqual(cached["placements"]?.arrayValue?.count, 1)
    }

    func testInvalidRequestsNeverDownloadOrChangeTheScene() async throws {
        let cache = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cache) }
        let online = MCPOnlineAssets(providers: [Fixtures()], store: OnlineAssetStore(root: cache))
        let host = InMemoryMCPDocumentHost(), tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let before = await host.readSnapshot()
        let valid = JSONValue.object(["asset": .string("small")])
        let invalid: [[String: JSONValue]] = [
            ["asset": .string("small")],
            ["asset": .string("small"), "download": .string("true")],
            ["asset": .string("https://example.org/model.usda"), "download": .bool(true)],
            ["asset": .string("small"), "library": .string("/tmp"), "download": .bool(true)],
            ["placements": .array([]), "download": .bool(true)],
            ["placements": .array(Array(repeating: valid, count: 17)), "download": .bool(true)],
            ["placements": .array([valid, .object(["asset": .string("oversized")])]), "download": .bool(true)],
            ["placements": .array([valid, .object(["asset": .string("small"), "normal": .array([.int(0), .int(0), .int(0)])])]), "download": .bool(true)]
        ]
        for row in invalid {
            do {
                _ = try await tools.handleAssetLibrary(row.merging(["action": .string("onlineUse")]) { $1 }, online: online)
                XCTFail("Accepted \(row)")
            } catch is MCPToolError {}
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
        // A failure in the second transfer can leave a valid cache entry, but no partial scene edits.
        do {
            _ = try await tools.handleAssetLibrary([
                "action": .string("onlineUse"), "download": .bool(true),
                "placements": .array([valid, .object(["asset": .string("broken")])])
            ], online: online)
            XCTFail("Placed an incomplete batch")
        } catch is LibraryError {}
        let after = await host.readSnapshot()
        XCTAssertEqual(after.semanticHash(), before.semanticHash())
        let history = await host.readHistorySummary()
        XCTAssertEqual(history.undoCount, 0)
    }

    func testAnArtistEditDuringDownloadIsPreserved() async throws {
        let cache = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cache) }
        let host = InMemoryMCPDocumentHost(), tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let before = await host.readSnapshot()
        let cube = try XCTUnwrap(before.objects.values.first { $0.name == "Cube" }?.id)
        let provider = Fixtures {
            _ = try await host.applyCommand(.renameObject(objectID: cube, newName: "Artist edit"))
        }
        let online = MCPOnlineAssets(providers: [provider], store: OnlineAssetStore(root: cache))
        do {
            _ = try await tools.handleAssetLibrary(["action": .string("onlineUse"), "asset": .string("small"), "download": .bool(true)], online: online)
            XCTFail("Applied a stale placement")
        } catch let error as MCPToolError {
            XCTAssertEqual(error.code, "PROJECT_CHANGED")
        }
        let after = await host.readSnapshot()
        XCTAssertEqual(after.objects[cube]?.name, "Artist edit")
        XCTAssertEqual(after.objects.count, before.objects.count)
        let history = await host.readHistorySummary()
        XCTAssertEqual(history.undoCount, 1)
    }
}
