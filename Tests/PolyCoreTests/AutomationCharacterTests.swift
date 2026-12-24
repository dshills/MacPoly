import XCTest
@testable import PolyCore

final class AutomationCharacterTests: XCTestCase {
    private func run(_ commands: [[String: Any]], on scene: DocumentSnapshot, services: AutomationServices = .init()) throws -> (scene: DocumentSnapshot, results: [[String: Any]]) {
        let data = try JSONSerialization.data(withJSONObject: ["version": 1, "commands": commands])
        let plan = try AutomationRegistry.prepare(data, snapshot: scene, services: services)
        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: plan.reply) as? [String: Any])
        let after = try plan.command.map { try DocumentReducer.apply(command: $0, to: scene, selection: .init()).get().snapshot } ?? scene
        return (after, try XCTUnwrap(reply["results"] as? [[String: Any]]))
    }

    func testAScriptAddsACharacterAndGivesItMoves() throws {
        let id = UUID().uuidString, rig = UUID().uuidString
        let made = try run([["op": "character.add", "id": id, "skeletonID": rig, "name": "Hero", "build": "tall", "top": [0.1, 0.4, 0.2, 1], "moves": ["idle"]],
                            ["op": "character.moves", "skeletonID": rig, "moves": ["walk", "run"], "style": "bouncy"]], on: .makeEmpty())
        XCTAssertEqual(made.scene.clips.values.map(\.name).sorted(), ["Hero Idle", "Hero Run", "Hero Walk"])
        XCTAssertEqual((made.results[1]["clips"] as? [[String: Any]])?.count, 2)
        XCTAssertNil(made.results[1]["grip"])
        let armed = try run([["op": "character.moves", "skeletonID": rig, "moves": ["frontFlip", "twoHandChop"]]], on: made.scene)
        XCTAssertEqual((armed.results[0]["grip"] as? [String: Any])?["bone"] as? String, "Hand.R")
        let detailed = try run([["op": "character.add", "id": UUID().uuidString, "skeletonID": UUID().uuidString, "name": "Fine", "detail": "medium", "belt": [0.5, 0.1, 0.1, 1], "moves": ["idle"]]], on: .makeEmpty())
        XCTAssertTrue(detailed.scene.materials.values.contains { $0.name == "Fine Belt" && abs($0.baseColorFactor.x - 0.5) < 1e-6 })
        XCTAssertGreaterThan(try XCTUnwrap(detailed.scene.meshes.values.map(\.vertexCount).max()), 7_000)
        for wrong: [String: Any] in [["op": "character.add", "id": UUID().uuidString, "skeletonID": UUID().uuidString, "name": "Two", "detail": "huge"], ["op": "character.moves", "skeletonID": rig, "moves": ["walk"]], ["op": "character.moves", "skeletonID": rig, "moves": ["fly"]], ["op": "motion.check", "skeletonID": rig], ["op": "motion.transfer", "skeletonID": rig, "sourceSkeletonID": rig, "clipID": UUID().uuidString],
                                     ["op": "character.add", "id": id, "skeletonID": UUID().uuidString, "name": "Two"], ["op": "character.add", "id": UUID().uuidString, "skeletonID": UUID().uuidString, "name": "Two", "head": 0.9]] {
            XCTAssertThrowsError(try run([wrong], on: made.scene), "\(wrong)")
        }
    }
}
