import PolyCore
@testable import PolyMCP
import XCTest

final class HollowCollisionToolTests: XCTestCase {
    private let host = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty())
    private lazy var tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())

    private func call(_ tool: String, _ settings: String, fails: Bool = false, line: UInt = #line) async throws -> [String: JSONValue] {
        let given = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: Data(settings.utf8)).objectValue)
        let result = await tools.callTool(name: tool, arguments: given)
        guard case .text(let text)? = result.content.first else { return [:] }
        XCTAssertEqual(result.isError, fails, text, line: line)
        guard !fails else { return [:] }
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)).objectValue ?? [:]
    }

    private func collisions(_ name: String) async -> [CollisionShape] {
        await host.readSnapshot().objects.values.first { $0.name == name }?.gameAsset?.collisions ?? []
    }

    func testAnArchwayGetsHullsInOneStepAndChecksOut() async throws {
        _ = try await call("object_add_archway", #"{"name":"Gate"}"#)
        let scene = await host.readSnapshot(), gate = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }).name
        let before = await host.readHistorySummary().undoCount
        let made = try await call("game_asset_hollow", #"{"objects":["\#(gate)"]}"#)
        let after = await host.readHistorySummary().undoCount
        XCTAssertEqual(after, before + 1)
        let asset = try XCTUnwrap(made["assets"]?.arrayValue?.first?.objectValue)
        let hulls = try XCTUnwrap(asset["hulls"]?.intValue)
        XCTAssertGreaterThan(hulls, 2)
        XCTAssertLessThanOrEqual(hulls, 16)
        XCTAssertLessThan(try XCTUnwrap(asset["blockedShare"]?.doubleValue), 0.15)
        let stored = await collisions(gate)
        XCTAssertEqual(stored.count, hulls)

        let check = try await call("game_asset_check", #"{"engine":"unreal"}"#)
        XCTAssertEqual(check["ready"]?.boolValue, true)

        // Other shapes stay on request, and earlier hulls are replaced.
        _ = try await call("game_asset_set", #"{"objects":["\#(gate)"],"collision":[{"shape":"sphere","radius":0.1}]}"#)
        _ = try await call("game_asset_hollow", #"{"objects":["\#(gate)"],"keepOthers":true,"limit":4}"#)
        _ = try await call("game_asset_hollow", #"{"objects":["\#(gate)"],"keepOthers":true,"limit":4}"#)
        let mixed = await collisions(gate)
        XCTAssertEqual(mixed.filter { !$0.geometry.isFittedHull }.count, 1)
        XCTAssertLessThanOrEqual(mixed.count, 5)
        _ = try await call("game_asset_hollow", #"{"objects":[]}"#, fails: true)
        _ = try await call("game_asset_hollow", #"{"objects":["\#(gate)"],"limit":65}"#, fails: true)
    }
}
