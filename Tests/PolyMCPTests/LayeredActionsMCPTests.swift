import XCTest
import PolyCore
@testable import PolyMCP

final class LayeredActionsMCPTests: XCTestCase {
    func testActionToolKeepsSourceAndRejectsInvalidEdits() async throws {
        var doc = DocumentSnapshot.makeDefault()
        let clip = AnimationClip(name: "Source", endFrame: 2)
        doc.clips[clip.id] = clip
        doc.renderSettings.activeClipID = clip.id
        let host = InMemoryMCPDocumentHost(initialSnapshot: doc)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let migrated = await registry.callTool(name: "clip_action", arguments: ["operation": .string("migrate")])
        XCTAssertFalse(migrated.isError)
        let current = await host.readSnapshot()
        XCTAssertEqual(current.clips[clip.id]?.action?.layers.count, 1)
        let invalid = await registry.callTool(name: "clip_action", arguments: [
            "operation": .string("set"), "settings": .object([:])])
        XCTAssertTrue(invalid.isError)
        let baked = await registry.callTool(name: "clip_action", arguments: ["operation": .string("bake")])
        XCTAssertFalse(baked.isError)
        let after = await host.readSnapshot()
        XCTAssertEqual(after.clips.count, 2)
        XCTAssertEqual(after.clips[clip.id], current.clips[clip.id])
    }
}
