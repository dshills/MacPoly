import XCTest
@testable import PolyCore
import PolyAutomation

final class StrapScriptTests: XCTestCase {
    private func change(_ json: String) throws -> StrapEdit { try JSONDecoder().decode(StrapEdit.self, from: Data(json.utf8)) }

    private func figure() throws -> (scene: DocumentSnapshot, id: ObjectID, rig: SkeletonID) {
        let start = DocumentSnapshot.makeEmpty(name: "Gear"), id = ObjectID()
        let scene = try DocumentReducer.apply(command: start.characterCommand(CharacterBody(.hero), name: "Hero", objectID: id, at: .zero, turn: 0, moves: .init(moves: [])).command, to: start, selection: .init()).get().snapshot
        return (scene, id, try XCTUnwrap(scene.objects[id]?.kind.meshData?.skinBinding?.skeletonID))
    }

    private func run(_ actions: [[String: Any]], on scene: DocumentSnapshot) throws -> (scene: DocumentSnapshot, results: [[String: Any]]) {
        let plan = try AutomationRegistry.prepare(JSONSerialization.data(withJSONObject: ["version": 1, "commands": actions]), snapshot: scene, services: .init())
        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: plan.reply) as? [String: Any])
        let after = try plan.command.map { try DocumentReducer.apply(command: $0, to: scene, selection: .init()).get().snapshot } ?? scene
        return (after, try XCTUnwrap(reply["results"] as? [[String: Any]]))
    }

    func testAScriptAddsEverySetAndChangesOneStrap() throws {
        let (start, id, rig) = try figure()
        let sets = try run(StrapSet.allCases.map { ["op": "character.strap", "skeletonID": rig.uuidString, "strapSet": $0.rawValue] }, on: start).scene
        XCTAssertEqual(sets.straps(on: id).count, StrapSet.allCases.reduce(0) { $0 + $1.pieces.count })
        let strap = ObjectID().uuidString
        let one = try run([["op": "character.strap", "skeletonID": rig.uuidString, "id": strap, "strap": ["name": "Sash", "part": "chest", "width": 0.05, "fittings": [["kind": "buckle"], ["kind": "vial", "place": 0.3]]]],
                           ["op": "character.strap", "skeletonID": rig.uuidString, "id": strap, "strap": ["width": 0.03]]], on: start).scene
        let made = try XCTUnwrap(ObjectID(uuidString: strap).flatMap { one.objects[$0] })
        XCTAssertEqual(made.name, "Sash")
        XCTAssertEqual(made.strap?.width, 0.03)
        XCTAssertEqual(made.strap?.fittings.map(\.kind), [.buckle, .vial], "what is left out stays")
        XCTAssertEqual(one.strapReport([made.id]).first?.hooks.count, 1)
        XCTAssertTrue(try run([["op": "character.strap", "skeletonID": rig.uuidString, "remove": true]], on: one).scene.straps(on: id).isEmpty)
    }

    func testAMisspelledSettingIsRefused() {
        XCTAssertThrowsError(try change(#"{"part":"waist","widht":0.04}"#)) { XCTAssertTrue($0.localizedDescription.contains("widht"), $0.localizedDescription) }
        XCTAssertThrowsError(try change(#"{"part":"elbow"}"#).applied(to: nil)) { XCTAssertTrue($0.localizedDescription.contains("left_forearm")) }
        XCTAssertThrowsError(try change("{}").applied(to: nil)) { XCTAssertTrue($0.localizedDescription.contains("part")) }
        XCTAssertThrowsError(try change(#"{"part":"waist","fittings":[{"kind":"anchor"}]}"#).applied(to: nil)) { XCTAssertTrue($0.localizedDescription.contains("watch")) }
    }

    func testALacingGetsASpanByItself() throws {
        let lacing = try change(##"{"form":"lacing","part":"left_shin","leather":"#6b4a2f"}"##).applied(to: nil)
        XCTAssertGreaterThan(lacing.route.span, 0)
        XCTAssertFalse(lacing.route.isClosed)
    }
}
