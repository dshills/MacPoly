import XCTest
@testable import PolyCore
import PolyAutomation

final class AutomationCharacterTests: XCTestCase {
    private func run(_ commands: [[String: Any]], on scene: DocumentSnapshot, services: AutomationServices = .init()) throws -> (scene: DocumentSnapshot, results: [[String: Any]]) {
        let data = try JSONSerialization.data(withJSONObject: ["version": 1, "commands": commands])
        let plan = try AutomationRegistry.prepare(data, snapshot: scene, services: services)
        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: plan.reply) as? [String: Any])
        let after = try plan.command.map { try DocumentReducer.apply(command: $0, to: scene, selection: .init()).get().snapshot } ?? scene
        return (after, try XCTUnwrap(reply["results"] as? [[String: Any]]))
    }

    func testScriptReportsBlendedExpressionOnADrawnFace() throws {
        let scene = DocumentSnapshot.makeEmpty(), id = ObjectID()
        let body = CharacterBody(.hero, detail: .medium, face: FaceShape.Preset.defiant.face)
        let made = try scene.characterCommand(body, name: "Alice", objectID: id, moves: .init(moves: []))
        let start = try DocumentReducer.apply(command: made.command, to: scene, selection: .init()).get().snapshot
        let result = try run([["op": "character.face", "id": id.uuidString, "look": "fierce", "amount": 0.8]], on: start)
        XCTAssertEqual(result.results[0]["look"] as? String, "fierce")
        XCTAssertEqual(result.results[0]["amount"] as? Double, 0.8)
        XCTAssertEqual(result.scene.faceExpression(of: id)?.amount, 0.8)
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

    func testScriptBootChangesKeepShirtUntilDressWithOnlyTheRig() throws {
        let rig = UUID().uuidString
        let dress: [String: Any] = ["op": "character.dress", "skeletonID": rig]
        let start = try run([["op": "character.add", "id": UUID().uuidString, "skeletonID": rig, "name": "Hero", "moves": ["idle"]],
                             dress.merging(["pieces": ["shirt", "boots"]]) { a, _ in a }], on: .makeEmpty()).scene
        let key = try XCTUnwrap(start.objects.values.first { $0.garment?.kind == .shirt }?.kind.meshData?.meshID)
        let shirt = try XCTUnwrap(start.meshes[key])
        let wide = try shirt.applyTransform(Transform(scale: [1.03, 1, 1.03]).matrix).get().mesh
        var scene = try DocumentReducer.apply(command: .replaceMesh(meshID: key, newMesh: wide, label: "Widen"), to: start, selection: .init()).get().snapshot
        for edit: [String: Any] in [["pieces": ["boots"], "bootShape": "heeled"], ["takeOff": ["boots"]], ["pieces": []], ["replace": false]] {
            scene = try run([dress.merging(edit) { a, _ in a }], on: scene).scene
            XCTAssertEqual(try XCTUnwrap(scene.meshes[key]).bounds.max.x, wide.bounds.max.x, accuracy: 1e-8)
        }
        for bad: [String: Any] in [["pieces": ["boots"], "bootShape": "high"], ["takeOff": NSNull()], ["bootShapes": "soft"]] {
            XCTAssertThrowsError(try run([dress.merging(bad) { a, _ in a }], on: scene))
        }
        let fitted = try run([dress], on: scene).scene
        XCTAssertEqual(try XCTUnwrap(fitted.meshes[key]).bounds.max.x, shirt.bounds.max.x, accuracy: 1e-8)
    }

    func testAScriptDressesACharacter() throws {
        let id = UUID().uuidString, rig = UUID().uuidString
        var palette = ProjectPalette()
        try palette.add("Shirt", .init(color: [0.1, 0.2, 0.6]))
        let empty = DocumentSnapshot.makeEmpty(), colored = try DocumentReducer.apply(command: empty.paletteCommand(palette, label: "Palette"), to: empty, selection: .init()).get().snapshot
        for start in [empty, colored] {
            let made = try run([["op": "character.add", "id": id, "skeletonID": rig, "name": "Hero", "moves": ["idle"]],
                                ["op": "character.dress", "skeletonID": rig, "outfit": "everyday"],
                                ["op": "character.dress", "skeletonID": rig, "pieces": ["jacket", "hat"], "takeOff": ["boots"], "looseness": 0.7, "color": [0.2, 0.1, 0.05, 1]]], on: start)
            let wearer = try XCTUnwrap(made.scene.objects.values.first { $0.name == "Hero" }).id, worn = made.scene.wardrobe(on: wearer)
            XCTAssertEqual(worn.map(\.kind), [.trousers, .shirt, .jacket, .hat])
            XCTAssertEqual(worn.map(\.looseness), [0.35, 0.45, 0.7, 0.7])
            XCTAssertEqual(worn[1].color == [0.1, 0.2, 0.6], start.palette != nil, "the shirt takes the color of the palette")
            XCTAssertEqual(worn[2].color, [0.2, 0.1, 0.05])
            XCTAssertEqual((made.results[2]["pieces"] as? [[String: Any]])?.count, 4)
            for wrong: [String: Any] in [["outfit": "toga"], ["pieces": ["cape"]], ["pieces": ["hat"], "looseness": 2], ["pieces": ["hat"], "color": [1, 0]], ["pieces": ["hat"], "takeOff": ["hat"]], ["triangles": 1], ["replace": true]] {
                XCTAssertThrowsError(try run([["op": "character.dress", "skeletonID": rig].merging(wrong) { a, _ in a }], on: made.scene), "\(wrong)")
            }
        }
    }
}
