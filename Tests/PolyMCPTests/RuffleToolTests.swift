import PolyCore
@testable import PolyMCP
import simd
import XCTest

final class RuffleToolTests: XCTestCase {
    private let host = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty())
    private lazy var tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())

    @discardableResult
    private func call(_ tool: String, _ settings: String, fails: Bool = false, line: UInt = #line) async throws -> JSONValue {
        let given = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: Data(settings.utf8)).objectValue)
        let result = await tools.callTool(name: tool, arguments: given)
        XCTAssertEqual(result.isError, fails, "\(tool): \(result.content)", line: line)
        guard case .text(let text) = result.content.first else { throw PolyCoreError.invalidOperation("No reply") }
        return fails ? .string(text) : try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    func testAddChangeListRemoveAndUndo() async throws {
        try await call("character_add", #"{"name":"Hero","moves":["walk"]}"#)
        let bare = await host.readSnapshot()
        let made = try await call("character_ruffle", ##"{"character":"Hero","action":"add","place":"waist","layers":3,"rise":0.3,"swing":0.7,"color":"#ffffff"}"##)
        XCTAssertEqual(made["ruffle"]?.stringValue, "Hero Skirt")
        _ = try await host.undo()
        let undone = await host.readSnapshot()
        XCTAssertEqual(undone.semanticHash(), bare.semanticHash(), "one step takes it off")
        _ = try await host.redo()
        try await call("character_ruffle", #"{"character":"Hero","action":"add","place":"waist","layers":1,"opening":0.4}"#)
        let changed = try await call("character_ruffle", #"{"character":"Hero Rig","action":"change","ruffle":"Hero Skirt","fullness":3,"triangles":100000}"#)
        XCTAssertEqual(changed["layers"]?.intValue, 3, "what is left out stays")
        XCTAssertEqual(changed["fullness"]?.doubleValue, 3)
        XCTAssertEqual(changed["limit"]?.intValue, 100_000)
        XCTAssertEqual(made["bloomers"]?.boolValue, true, "hips and thighs are covered unless somebody turns it off")
        XCTAssertEqual(changed["bloomers"]?.boolValue, true)
        // The skirt swings in the clip, and symbols can have places of their own.
        let dressed = await host.readSnapshot()
        XCTAssertGreaterThan(dressed.clips.values.first?.tracks.count ?? 0, bare.clips.values.first?.tracks.count ?? 0)
        let placed = try await call("character_ruffle", #"{"character":"Hero","action":"change","ruffle":"Hero Skirt","symbols":["heart 1 -20 0.5 0.8","club 2"]}"#)
        XCTAssertEqual(placed["symbols"]?.arrayValue?.compactMap(\.stringValue), ["heart 1 -20 0.5 0.8", "club 2 0 0.5 1"])
        XCTAssertEqual(placed["print"]?.stringValue, "cardSuits")
        let even = try await call("character_ruffle", #"{"character":"Hero","action":"change","ruffle":"Hero Skirt","symbols":[]}"#)
        XCTAssertEqual(even["symbols"]?.arrayValue?.count, 0)
        let listed = try await call("character_ruffle", #"{"character":"Hero","action":"list"}"#)
        XCTAssertEqual(listed["ruffles"]?.arrayValue?.compactMap { $0["ruffle"]?.stringValue }, ["Hero Skirt", "Hero Skirt 2"])
        let left = try await call("character_ruffle", #"{"character":"Hero","action":"remove","ruffle":"Hero Skirt 2"}"#)
        XCTAssertEqual(left["ruffles"]?.arrayValue?.count, 1)
    }

    /// A skirt lies over the legs whichever tool poses them: the goal of a foot can also be moved like any object.
    func testASkirtFollowsAGoalThatIsMovedAsAnObject() async throws {
        try await call("character_add", #"{"name":"Hero","moves":["walk"]}"#)
        try await call("character_ruffle", #"{"character":"Hero","action":"add","place":"waist","swing":0.7}"#)
        let before = await host.readSnapshot(), rig = try XCTUnwrap(before.skeletons.values.first), cloth = Set(rig.joints.filter { $0.name.hasPrefix("Cloth ") }.map(\.id))
        XCTAssertFalse(cloth.isEmpty)
        let foot = try XCTUnwrap(rig.ikConstraints.first { $0.name.contains("Foot") && $0.name.hasSuffix(".L") }), goal = try XCTUnwrap(foot.targetObjectID.flatMap { before.objects[$0] })
        var place = goal.transform
        place.translation += [0, 0.3, 0] + simd_normalize(try HumanBones(rig).forward) * 0.5
        _ = try await host.applyCommand(.setTransform(objectID: goal.id, transform: place), label: "Move")
        let after = await host.readSnapshot(), now = try XCTUnwrap(after.skeletons[rig.id])
        XCTAssertNotEqual(now.poseOverrides.filter { cloth.contains($0.key) }, rig.poseOverrides.filter { cloth.contains($0.key) }, "the skirt goes along")
        _ = try await host.undo()
        let undone = await host.readSnapshot()
        XCTAssertEqual(undone.semanticHash(), before.semanticHash(), "in the same step")
    }

    func testWrongSettingsAreRefusedAndChangeNothing() async throws {
        try await call("character_add", #"{"name":"Hero","moves":[]}"#)
        let before = await host.readSnapshot()
        for settings in [#"{"character":"Hero","action":"add"}"#, #"{"character":"Hero","action":"add","place":"knee"}"#, #"{"character":"Hero","action":"add","place":"neck","volume":2}"#,
                         #"{"character":"Hero","action":"add","place":"neck","fullness":9}"#, #"{"character":"Hero","action":"add","place":"neck","layers":0}"#, #"{"character":"Hero","action":"change","ruffle":"Hero"}"#,
                         #"{"character":"Hero","action":"add","place":"waist","triangles":10}"#, #"{"character":"Hero","action":"add","place":"waist","color":"red"}"#, #"{"character":"Hero","action":"sew"}"#,
                         #"{"character":"Hero","action":"add","place":"waist","symbols":["star 1"]}"#, #"{"character":"Hero","action":"add","place":"waist","layers":2,"symbols":["heart 5"]}"#] {
            let reply = try await call("character_ruffle", settings, fails: true)
            XCTAssertTrue(reply.stringValue?.contains("Nothing was changed") == true, "\(settings) \(reply)")
        }
        let after = await host.readSnapshot()
        XCTAssertEqual(after.semanticHash(), before.semanticHash())
    }
}
