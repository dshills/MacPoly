import PolyCore
import XCTest
@testable import PolyMCP

/// New things get a free name, and two things with one name are never mixed up without a word.
final class NameToolTests: XCTestCase {
    private var host = InMemoryMCPDocumentHost()

    private func call(_ name: String, _ arguments: [String: JSONValue], fails: Bool = false, line: UInt = #line) async throws -> (reply: [String: JSONValue], text: String) {
        let result = await MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()).callTool(name: name, arguments: arguments)
        XCTAssertEqual(result.isError ?? false, fails, "\(result.content)", line: line)
        let text = result.content.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined()
        return ((try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)))?.objectValue ?? [:], text)
    }

    override func setUp() async throws { host = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty()) }

    func testEverythingNewGetsTheNextFreeNameAndSaysIt() async throws {
        for (tool, more) in [("object_add_camera", [:]), ("object_add_light", ["kind": .string("point")]), ("object_add_empty", [:]), ("add_area_light", [:]),
                             ("material_create", [:]), ("clip_create", [:])] as [(String, [String: JSONValue])] {
            var arguments = more
            arguments["name"] = .string("Mine " + tool)
            for wanted in ["Mine " + tool, "Mine \(tool).001", "Mine \(tool).002"] {
                let made = try await call(tool, arguments)
                XCTAssertEqual(made.reply["name"]?.stringValue, wanted, "\(tool): \(made.text)")
            }
        }
        let names = await host.readSnapshot().objects.values.map(\.name)
        XCTAssertEqual(names.count, Set(names).count, "\(names.sorted())")
    }

    func testTwoThingsWithOneNameAreRefusedWithTheirIDs() async throws {
        var scene = DocumentSnapshot.makeEmpty()
        var twins = [SceneObject]()
        for name in ["Crate", "Crate", "Lamp"] {
            let object = SceneObject(name: name, collectionID: scene.rootCollectionID, kind: .empty)
            if name == "Crate" { twins.append(object) }
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        }
        host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        for name in ["Crate", "crate"] {
            let refused = try await call("object_rename", ["object": .string(name), "newName": .string("Box")], fails: true)
            for twin in twins { XCTAssertTrue(refused.text.contains(twin.id.uuidString), refused.text) }
        }
        let after = await host.readSnapshot()
        XCTAssertEqual(after.semanticHash(), scene.semanticHash())
        _ = try await call("object_rename", ["object": .string(twins[1].id.uuidString), "newName": .string("Box")])
        let named = await host.readSnapshot()
        XCTAssertEqual(named.objects[twins[1].id]?.name, "Box")
        // Now there is only one, so its name is enough again.
        _ = try await call("object_rename", ["object": .string("crate"), "newName": .string("Chest")])
    }
}
