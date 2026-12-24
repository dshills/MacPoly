import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMCP

/// A moving character in one call, the way an agent asks for it.
final class CharacterToolTests: XCTestCase {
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

    func testOneCallMakesACharacterThatMovesWell() async throws {
        let made = try await call("character_add", ##"{"name":"Mossy","build":"small","colors":{"top":"#3f7d4e"},"translation":[1,0,2],"turnDegrees":90,"style":"bouncy"}"##)
        XCTAssertEqual(made["skeleton"]?.stringValue, "Mossy Rig")
        XCTAssertEqual(made["clips"]?.arrayValue?.count, 5)
        let walk = try XCTUnwrap(made["clips"]?.arrayValue?.first { $0["move"]?.stringValue == "walk" }), pace = try XCTUnwrap(walk["metersPerSecond"]?.doubleValue)
        XCTAssertGreaterThan(pace, 0.3)
        let check = try await call("motion_check", #"{"skeleton":"Mossy","clips":["Mossy Walk"]}"#)
        XCTAssertEqual(check["ok"]?.boolValue, true)
        XCTAssertEqual(try XCTUnwrap(check["clips"]?.arrayValue?.first?["metersPerSecond"]?.doubleValue), pace, accuracy: 0.01)
        let wrong = try await call("motion_check", #"{"clips":["Mossy Walk"],"speed":3}"#)
        XCTAssertEqual(wrong["ok"]?.boolValue, false)
        let scene = await host.readSnapshot()
        let top = try XCTUnwrap(scene.materials.values.first { $0.name == "Mossy Top" }).baseColorFactor
        XCTAssertEqual(top.y, 0.205, accuracy: 0.005)
        _ = try await host.undo()
        let before = await host.readSnapshot()
        XCTAssertTrue(before.objects.isEmpty && before.skeletons.isEmpty && before.clips.isEmpty && before.materials.count == DocumentSnapshot.makeEmpty().materials.count, "one step back removes all of it")
    }

    func testWeaponMovesTellWhereTheHandleGoesAndFlipsAreMeasured() async throws {
        let plain = try await call("character_add", #"{"name":"Hero","moves":["idle"]}"#)
        XCTAssertNil(plain["grip"]?.objectValue)
        let made = try await call("character_moves", #"{"skeleton":"Hero","moves":["swordSlash","backFlip"]}"#)
        XCTAssertEqual(made["clips"]?.arrayValue?.compactMap { $0["clip"]?.stringValue }, ["Hero Sword Slash", "Hero Back Flip"])
        XCTAssertEqual(made["grip"]?["bone"]?.stringValue, "Hand.R")
        let place = try XCTUnwrap(made["grip"]?["position"]?.vec3Value)
        XCTAssertLessThan(place.x, -0.3, "The right hand is on the figure's right.")
        let check = try await call("motion_check", #"{"skeleton":"Hero","clips":["Hero Back Flip"]}"#)
        XCTAssertEqual(check["ok"]?.boolValue, true)
        XCTAssertEqual(try XCTUnwrap(check["clips"]?.arrayValue?.first?["flight"]?["gravity"]?.doubleValue), 1, accuracy: 0.05)
    }

    func testADetailedCharacterTakesTheSameMoves() async throws {
        let made = try await call("character_add", ##"{"name":"Fine","build":"realistic","detail":"medium","moves":["walk","swordSlash"],"colors":{"eyes":"#3a6ea5","belt":"#7a1f1f"}}"##)
        XCTAssertGreaterThan(try XCTUnwrap(made["triangles"]?.intValue), 14_000)
        XCTAssertTrue(try XCTUnwrap(made["bones"]?.arrayValue).contains(.string("Thumb.L")))
        XCTAssertNotNil(made["grip"]?["position"])
        let check = try await call("motion_check", #"{"skeleton":"Fine"}"#)
        XCTAssertEqual(check["ok"]?.boolValue, true)
        try await call("character_add", #"{"name":"B","detail":"huge"}"#, fails: true)
    }

    func testMovesCanBeMadeAnewAndWrongSettingsChangeNothing() async throws {
        try await call("character_add", #"{"name":"Hero","moves":["idle"]}"#)
        try await call("character_moves", #"{"skeleton":"Hero Rig","moves":["walk","run"],"style":"heavy"}"#)
        let count = await host.readSnapshot().revision
        for (tool, settings) in [("character_add", #"{"name":"Hero"}"#), ("character_add", #"{"name":"B","build":"giant"}"#), ("character_add", #"{"name":"B","height":"tall"}"#), ("character_add", #"{"name":"B","height":90}"#),
                                 ("character_add", ##"{"name":"B","colors":{"top":"green"}}"##), ("character_add", ##"{"name":"B","colors":{"hat":"#ffffff"}}"##), ("character_moves", #"{"skeleton":"Hero","moves":["dance"]}"#),
                                 ("character_moves", #"{"skeleton":"Hero","moves":[]}"#), ("character_moves", #"{"skeleton":"Hero","moves":["walk"]}"#), ("character_moves", #"{"skeleton":"Nobody"}"#), ("motion_check", #"{"clips":["Fly"]}"#)] {
            try await call(tool, settings, fails: true)
        }
        let after = await host.readSnapshot().revision
        XCTAssertEqual(after, count)
        try await call("character_moves", #"{"skeleton":"Hero","moves":["walk"],"replace":true}"#)
    }
}
