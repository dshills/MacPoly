import PolyCore
import XCTest
@testable import PolyMCP

final class ShapeKeyToolTests: XCTestCase {
    func testAnAgentMakesMirrorsAndAnimatesASmile() async throws { try await makeASmile(sendsNulls: false) }
    func testAnAgentMaySendNullForWhatItLeavesOut() async throws { try await makeASmile(sendsNulls: true) }

    private func makeASmile(sendsNulls: Bool) async throws {
        var doc = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.cube(size: [2, 2, 2])
        doc.meshes[mesh.meshID] = mesh
        let object = SceneObject(name: "Head", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [nil])))
        doc.objects[object.id] = object
        doc.objectOrder = [object.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [object.id]
        let clip = AnimationClip(name: "Main", fps: 24, startFrame: 0, endFrame: 24)
        doc.clips[clip.id] = clip
        let host = InMemoryMCPDocumentHost(initialSnapshot: doc), registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func call(_ name: String, _ args: [String: JSONValue], fails: Bool = false, line: UInt = #line) async -> JSONValue {
            var args = args.merging(["object": .string("Head")]) { a, _ in a }
            if sendsNulls, let settings = MCPToolRegistry.shapeKeySchemas.first(where: { $0.name == name })?.inputSchema["properties"]?.objectValue {
                for setting in settings.keys where args[setting] == nil { args[setting] = .null }
            }
            let response = await registry.callTool(name: name, arguments: args)
            XCTAssertEqual(response.isError, fails, "\(response.content)", line: line)
            guard case .text(let text) = response.content.first else { return .null }
            return (try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))) ?? .null
        }
        func v(_ x: Double, _ y: Double, _ z: Double) -> JSONValue { .array([.double(x), .double(y), .double(z)]) }
        for schema in MCPToolRegistry.shapeKeySchemas { XCTAssertLessThanOrEqual(schema.description.count, 200, schema.name) }

        let left: JSONValue = .string("Smile Left")
        _ = await call("shape_key_add", ["name": left, "vertexDeltas": .object([:])])
        _ = await call("shape_key_edit", ["shapeKey": left, "action": .string("move_points"), "center": v(-1, 1, 1), "radius": .double(0.5), "offset": v(0, 0.3, 0)])
        let mirrored = await call("shape_key_edit", ["shapeKey": left, "action": .string("mirror")])
        XCTAssertEqual(mirrored["shapeKeys"]?.arrayValue?.first?["name"]?.stringValue, "Smile Right")
        _ = await call("shape_key_edit", ["shapeKey": left, "action": .string("range"), "maximum": .double(2)])
        let weight = await call("shape_key_set_weight", ["shapeKey": left, "weight": .double(1.5)])
        XCTAssertEqual(weight["weight"]?.doubleValue, 1.5)
        let added = await call("face_slider_edit", ["action": .string("add")])
        let slider = try XCTUnwrap(added["sliders"]?.arrayValue?.first?["name"])
        _ = await call("face_slider_edit", ["action": .string("move"), "slider": slider, "y": .double(1), "clip": .string("Main"), "frame": .int(12)])
        _ = await call("face_slider_edit", ["action": .string("move"), "slider": slider, "y": .double(0.5)])
        _ = await call("face_slider_edit", ["action": .string("rename"), "slider": slider, "name": .string("Grin")])
        // Blinking needs a shape that closes the eyes.
        _ = await call("face_slider_edit", ["action": .string("blink"), "on": .bool(true)], fails: true)
        _ = await call("shape_key_add", ["name": .string("Blink"), "vertexDeltas": .object([:])])
        for on in [true, false] {
            let reply = await call("face_slider_edit", ["action": .string("blink"), "on": .bool(on)])
            XCTAssertEqual(reply["blinksByItself"]?.boolValue, on)
            let blinking = await host.readSnapshot().hasBlinking
            XCTAssertEqual(blinking, on)
        }
        _ = await call("shape_key_edit", ["shapeKey": .string("Blink"), "action": .string("remove")])
        let grin = await call("shape_key_edit", ["shapeKey": left, "action": .string("range"), "minimum": .double(-1)])
        XCTAssertEqual(grin["shapeKeys"]?.arrayValue?.first?["maximum"]?.doubleValue, 2, "What is left out stays as it is.")
        // One area by place, softened, inverted by name, and taken away again.
        let limited = await call("shape_key_edit", ["shapeKey": left, "action": .string("limit"), "center": v(-1, 1, 1), "radius": .double(0.5)])
        XCTAssertEqual(limited["shapeKeys"]?.arrayValue?.first?["area"]?["group"]?.stringValue, "Smile Left")
        XCTAssertEqual(limited["shapeKeys"]?.arrayValue?.first?["area"]?["vertexCount"]?.intValue, 1)
        let softened = await call("group_edit", ["action": .string("soften"), "group": left, "width": .double(3)])
        XCTAssertGreaterThan(softened["groups"]?.arrayValue?.first?["vertexCount"]?.intValue ?? 0, 1)
        let outside = await call("shape_key_edit", ["shapeKey": left, "action": .string("limit"), "group": left, "inverted": .bool(true)])
        XCTAssertEqual(outside["shapeKeys"]?.arrayValue?.first?["area"]?["inverted"]?.boolValue, true)
        _ = await call("shape_key_edit", ["shapeKey": left, "action": .string("limit"), "on": .bool(false)])
        _ = await call("shape_key_edit", ["shapeKey": left, "action": .string("limit"), "group": left])
        _ = await call("group_edit", ["action": .string("remove"), "group": left])
        let freed = await host.readSnapshot().objects[object.id]?.kind.meshData
        XCTAssertEqual(freed?.vertexGroups.isEmpty, true)
        XCTAssertEqual(freed?.shapeKeys.allSatisfy { $0.area == nil }, true, "a key whose group is removed works everywhere again")
        // Mistakes change nothing and say what to do.
        let before = await host.readSnapshot().revision
        _ = await call("shape_key_edit", ["shapeKey": left, "action": .string("mirror"), "amount": .double(1)], fails: true)
        _ = await call("shape_key_edit", ["shapeKey": .string("Frown"), "action": .string("mirror")], fails: true)
        _ = await call("shape_key_edit", ["shapeKey": left, "action": .string("explode")], fails: true)
        _ = await call("shape_key_edit", ["shapeKey": left, "action": .string("limit")], fails: true)
        _ = await call("shape_key_edit", ["shapeKey": left, "action": .string("limit"), "group": .string("Nose")], fails: true)
        _ = await call("face_slider_edit", ["action": .string("move"), "slider": .string("Grin"), "y": .double(-1)], fails: true)
        let after = await host.readSnapshot()
        XCTAssertEqual(after.revision, before)
        XCTAssertEqual(after.meshes[mesh.meshID]?.vertices.map(\.position.y), mesh.vertices.map(\.position.y))
        XCTAssertEqual(after.objects[object.id]?.kind.meshData?.shapeKeys.map(\.vertexDeltas.count), [1, 1])
        XCTAssertEqual(after.propertyAnimation?.curves.isEmpty, false)
    }
}
