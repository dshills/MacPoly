import Foundation
import PolyCore
import PolyJobs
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
                                   author: "Builder", license: "Fixture", licenseURL: origin, revision: "v1")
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
