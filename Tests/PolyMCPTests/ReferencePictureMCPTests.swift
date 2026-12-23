import CoreGraphics
import Foundation
import ImageIO
import PolyCore
import UniformTypeIdentifiers
import XCTest
@testable import PolyMCP

final class ReferencePictureMCPTests: XCTestCase {
    private func file() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Side-\(UUID().uuidString).png")
        let context = try XCTUnwrap(CGContext(data: nil, width: 80, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testEveryActionAndItsUndo() async throws {
        let start = DocumentSnapshot.makeDefault(), host = InMemoryMCPDocumentHost(initialSnapshot: start)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func call(_ args: [String: JSONValue]) async -> Bool {
            await !registry.callTool(name: "scene_reference_picture", arguments: args).isError
        }
        func pictures() async -> [ReferencePicture] { await host.readSnapshot().referencePictures }

        let path = JSONValue.string(try file().path)
        var ok = await call(["action": .string("add"), "path": path, "name": .string("Side"), "facing": .string("right"),
                             "height": .double(1.5), "opacity": .double(0.4), "depth": .string("inScene")])
        XCTAssertTrue(ok)
        var all = await pictures()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all[0].facing, .right)
        XCTAssertEqual(all[0].size.x, 3, accuracy: 1e-9)
        XCTAssertEqual(all[0].depth, .inScene)

        let side = JSONValue.string("Side")
        ok = await call(["action": .string("calibrate"), "picture": side, "from": .array([.int(0), .double(0.5)]),
                         "to": .array([.int(1), .double(0.5)]), "distance": .double(4.2)])
        XCTAssertTrue(ok)
        all = await pictures()
        XCTAssertEqual(all[0].size.x, 4.2, accuracy: 1e-9)
        ok = await call(["action": .string("update"), "picture": side, "position": .array([.int(1), .int(2), .int(3)]),
                         "flipHorizontal": .bool(true), "onlyStraightOn": .bool(true), "locked": .bool(true)])
        XCTAssertTrue(ok)
        all = await pictures()
        XCTAssertEqual(all[0].position, SIMD3(1, 2, 3))
        XCTAssertTrue(all[0].flipHorizontal && all[0].onlyStraightOn && all[0].isLocked)

        // Refused without touching the document.
        let before = await host.readSnapshot().semanticHash()
        for bad: [String: JSONValue] in [
            ["action": .string("remove"), "picture": side],
            ["action": .string("update"), "picture": side, "opacity": .double(0.9)],
            ["action": .string("update"), "picture": .string("Nobody"), "visible": .bool(false)],
            ["action": .string("update"), "picture": side, "locked": .bool(false), "opacity": .double(3)],
            ["action": .string("update"), "picture": side, "locked": .bool(false), "depth": .string("front")],
            ["action": .string("update"), "picture": side, "locked": .bool(false), "facing": .string("top"), "rotationEuler": .array([.int(0), .int(0), .int(0)])],
            ["action": .string("calibrate"), "picture": side, "from": .array([.int(0)]), "to": .array([.int(1), .int(1)]), "distance": .int(1)],
            ["action": .string("add"), "path": .string("/nowhere/Side.png")], ["action": .string("add")], ["action": .string("paint")]
        ] {
            let accepted = await call(bad)
            XCTAssertFalse(accepted, "\(bad)")
        }
        let after = await host.readSnapshot().semanticHash()
        XCTAssertEqual(after, before)

        ok = await call(["action": .string("duplicate"), "picture": side])
        XCTAssertTrue(ok)
        all = await pictures()
        XCTAssertEqual(all.map(\.name), ["Side", "Side 2"])
        ok = await call(["action": .string("remove"), "picture": .string(all[1].id.uuidString)])
        XCTAssertTrue(ok)
        ok = await call(["action": .string("list")])
        XCTAssertTrue(ok)
        for _ in 0..<5 { _ = try await host.undo() }
        let end = await host.readSnapshot()
        XCTAssertEqual(end.semanticHash(), start.semanticHash(), "Each action is one undo step")
        XCTAssertTrue(end.images.isEmpty)
    }
}
