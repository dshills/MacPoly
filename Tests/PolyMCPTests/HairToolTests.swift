import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMCP

final class HairToolTests: XCTestCase {
    private let host = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty())
    private lazy var tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())

    @discardableResult
    private func call(_ tool: String, _ settings: String, fails: Bool = false, line: UInt = #line) async throws -> JSONValue {
        let given = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: Data(settings.utf8)).objectValue)
        let result = await tools.callTool(name: tool, arguments: given)
        XCTAssertEqual(result.isError, fails, "\(tool): \(result.content)", line: line)
        guard case .text(let text) = result.content.first else { throw PolyCoreError.invalidOperation("No reply") }
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    func testReadingDrawnHairKeepsTheArtistsTonesAndMesh() async throws {
        try await call("character_add", #"{"name":"Hero","moves":["idle"]}"#)
        let made = try await call("character_hair", #"{"character":"Hero","style":"layered","shineHeight":0.4,"shineStrength":0.61,"darkness":0.37}"#)
        let before = await host.readSnapshot()
        let read = try await call("character_hair", #"{"character":"Hero"}"#)
        XCTAssertEqual(read["shineHeight"]?.doubleValue, 0.4)
        XCTAssertEqual(read["shineStrength"]?.doubleValue, 0.61)
        XCTAssertEqual(read["darkness"]?.doubleValue, 0.37)
        XCTAssertEqual(read["layers"], made["layers"])
        try await call("character_hair", #"{"character":"Hero","shineHeight":1.1}"#, fails: true)
        let after = await host.readSnapshot()
        XCTAssertEqual(before.revision, after.revision)
        XCTAssertEqual(before.objects, after.objects)
    }

    func testHairInOneCallThenChangedAndTheMotionStaysGood() async throws {
        try await call("character_add", #"{"name":"Hero","moves":["walk","run"]}"#)
        let before = try await call("motion_check", #"{"skeleton":"Hero"}"#)
        let made = try await call("character_hair", ##"{"character":"Hero","style":"ponytail","color":"#a0522d"}"##)
        XCTAssertEqual(made["object"]?.stringValue, "Hero Hair")
        XCTAssertGreaterThan(try XCTUnwrap(made["triangles"]?.intValue), 900)
        let after = try await call("motion_check", #"{"skeleton":"Hero Rig"}"#)
        XCTAssertEqual(after["ok"], before["ok"])
        let again = try await call("character_hair", #"{"character":"Hero Rig","length":1.5}"#)
        XCTAssertEqual(again["objectID"], made["objectID"])
        var scene = await host.readSnapshot()
        let hair = try XCTUnwrap(scene.objects.values.first { $0.hair != nil })
        XCTAssertEqual(hair.hair?.cut, .ponytail)
        XCTAssertEqual(hair.hair?.length, 1.5)
        XCTAssertEqual(scene.objects.values.filter { $0.hair != nil }.count, 1)
        _ = try await host.undo()
        scene = await host.readSnapshot()
        XCTAssertEqual(scene.objects.values.first { $0.hair != nil }?.hair?.length, 1)
        let fine = try await call("character_hair", #"{"character":"Hero Hair","finish":"strands"}"#)
        XCTAssertNotNil(fine["note"]?.stringValue)
    }

    func testRefusalsChangeNothing() async throws {
        try await call("character_add", #"{"name":"Hero","moves":["idle"]}"#)
        let before = await host.readSnapshot().semanticHash()
        for settings in [#"{"character":"Hero","style":"mullet"}"#, #"{"character":"Hero","length":12}"#, #"{"character":"Nobody"}"#, #"{"character":"Hero","color":"brown"}"#, #"{"character":"Hero","seed":-1}"#, #"{"style":"bob"}"#] {
            try await call("character_hair", settings, fails: true)
        }
        let after = await host.readSnapshot().semanticHash()
        XCTAssertEqual(after, before)
    }

    func testTwoFiguresOrTwoHairsWithOneNameAreNotGuessed() async throws {
        try await call("character_add", #"{"name":"Ann","moves":["idle"]}"#)
        try await call("character_add", #"{"name":"Bea","moves":["idle"]}"#)
        let first = try await call("character_hair", #"{"character":"Ann"}"#), second = try await call("character_hair", #"{"character":"Bea"}"#)
        try await call("object_rename", #"{"object":"Bea","newName":"Ann"}"#)
        try await call("object_rename", #"{"object":"Bea Hair","newName":"Ann Hair"}"#)
        var scene = await host.readSnapshot()
        // Tools cannot rename an armature, but the app can.
        for rig in scene.skeletons.values { scene.skeletons[rig.id]?.name = "Bones" }
        let twins = MCPToolRegistry(host: InMemoryMCPDocumentHost(initialSnapshot: scene), renderEngine: MCPRenderEngine())
        func change(_ name: String) async throws -> (failed: Bool, reply: JSONValue) {
            let result = await twins.callTool(name: "character_hair", arguments: ["character": .string(name), "length": .double(1.5)])
            guard case .text(let text) = result.content.first else { throw PolyCoreError.invalidOperation("No reply") }
            return (result.isError, try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)))
        }
        for name in ["Ann", "ann", "Ann Hair", "Bones"] {
            let answer = try await change(name)
            XCTAssertTrue(answer.failed, name)
            XCTAssertEqual(answer.reply["code"]?.stringValue, "SEVERAL_WITH_THIS_NAME", name)
        }
        // An ID is always one of them, also in small letters.
        for made in [first, second] {
            let hair = try XCTUnwrap(made["objectID"]?.stringValue), object = try XCTUnwrap(ObjectID(uuidString: hair).flatMap { scene.objects[$0] })
            let rig = try XCTUnwrap(object.kind.meshData?.skinBinding?.skeletonID), wearer = try XCTUnwrap(object.parentID)
            for id in [hair, rig.uuidString, wearer.uuidString] {
                for text in [id.lowercased(), id.uppercased()] {
                    let answer = try await change(text)
                    XCTAssertFalse(answer.failed, "\(answer.reply)")
                    XCTAssertEqual(answer.reply["objectID"]?.stringValue, hair)
                }
            }
        }
    }

    func testANewColorTakesTheBrowsAlong() async throws {
        try await call("character_add", #"{"name":"Hero","moves":["idle"]}"#)
        try await call("character_hair", ##"{"character":"Hero","color":"#d9b06a"}"##)
        let scene = await host.readSnapshot(), hair = try XCTUnwrap(scene.materials.values.first { $0.name == "Hero Hair" }), brows = try XCTUnwrap(scene.materials.values.first { $0.name == "Hero Brows" })
        XCTAssertEqual(brows.baseColorFactor.x, hair.baseColorFactor.x * 0.65, accuracy: 1e-9)
        XCTAssertGreaterThan(brows.baseColorFactor.x, 0.3)
    }
}
