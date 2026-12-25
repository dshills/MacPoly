import PolyCore
import PolyGeometry
@testable import PolyMCP
import XCTest
import simd

final class ReliefToolTests: XCTestCase {
    /// A dome with green pointing up, as in most downloads.
    private func dome() throws -> PolyCore.ImageResource {
        let pixels = (0..<4096).flatMap { i -> [UInt8] in
            let x = (Double(i % 64) + 0.5) / 32 - 1, y = 1 - (Double(i / 64) + 0.5) / 32, r = (x * x + y * y).squareRoot()
            let d: SIMD3<Double> = r < 0.7 ? [x, y, (1 - r * r).squareRoot()] : [0, 0, 1]
            return [d.x, d.y, d.z].map { UInt8((($0 + 1) / 2 * 255).rounded()) } + [255]
        }
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels), width: 64, height: 64, isSRGB: false, preserveAlpha: false).get()
        return .init(name: "Dome", format: .png, width: 64, height: 64, encodedBytes: png)
    }

    func testCheckTurnAndUndo() async throws {
        var scene = DocumentSnapshot.makeEmpty()
        let picture = try dome()
        scene.images[picture.id] = picture
        let shield = MaterialResource(name: "Shield", normalTexture: TextureBinding(imageID: picture.id)), helmet = MaterialResource(name: "Helmet", normalTexture: TextureBinding(imageID: picture.id))
        let plain = MaterialResource(name: "Plain")
        for material in [shield, helmet, plain] { scene.materials[material.id] = material }
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene), registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func insideOut() async -> [Bool] {
            let now = await host.readSnapshot()
            return [shield, helmet].map { now.materials[$0.id].map(now.reliefInsideOut) ?? false }
        }
        let looked = await registry.callTool(name: "material_relief", arguments: [:])
        XCTAssertFalse(looked.isError)
        let audit = await registry.callTool(name: "scene_audit_materials", arguments: [:])
        XCTAssertTrue(String(describing: audit).contains("inside out"))
        var now = await insideOut()
        XCTAssertEqual(now, [true, true], "Looking changes nothing.")

        let refusals: [[String: JSONValue]] = [["turn": .bool(true)], ["turn": .bool(true), "materials": .array([.string("Plain")])], ["materials": .array([])],
                                               ["materials": .array([.string("Nobody")])]]
        for arguments in refusals {
            let refused = await registry.callTool(name: "material_relief", arguments: arguments)
            XCTAssertTrue(refused.isError, "\(arguments)")
        }
        // Both use one picture, so naming both must not turn it twice.
        let turned = await registry.callTool(name: "material_relief", arguments: ["materials": .array([.string("Shield"), .string("Helmet")]), "turn": .bool(true)])
        XCTAssertFalse(turned.isError)
        now = await insideOut()
        XCTAssertEqual(now, [false, false])
        _ = try await host.undo()
        let back = await host.readSnapshot()
        XCTAssertEqual(back.semanticHash(), scene.semanticHash())
    }
}
