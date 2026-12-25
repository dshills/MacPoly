import XCTest
import simd
@testable import PolyCore

final class HairLayerTests: XCTestCase {
    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }

    private func hero(_ body: CharacterBody = CharacterBody(.hero)) throws -> (scene: DocumentSnapshot, id: ObjectID) {
        let empty = DocumentSnapshot.makeEmpty(), id = ObjectID()
        return (try run(empty.characterCommand(body, name: "Hero", objectID: id, moves: .init(moves: [.idle])).command, empty), id)
    }

    private func material(_ name: String, _ scene: DocumentSnapshot) throws -> MaterialResource { try XCTUnwrap(scene.materials.values.first { $0.name == name }, name) }

    func testEveryDrawnStyleIsSoundOnSimpleDetailedAndAnimeHeads() throws {
        var anime = CharacterBody(.realistic, detail: .medium)
        anime.face = FaceShape(.anime)
        for body in [CharacterBody(.hero), CharacterBody(.realistic, detail: .medium), anime] {
            let (start, id) = try hero(body)
            for cut in LayeredCut.allCases {
                let made = try start.drawnHairCommand(cut, on: id), scene = try run(made.command, start), data = try XCTUnwrap(scene.objects[made.objectID]?.kind.meshData)
                let mesh = try XCTUnwrap(scene.meshes[data.meshID])
                XCTAssertTrue(mesh.validate().isValid, "\(cut)")
                XCTAssertGreaterThan(made.triangles, 2_000, "\(cut)")
                XCTAssertLessThan(made.triangles, 40_000, "\(cut)")
                XCTAssertEqual(scene.objects[made.objectID]?.hair?.drawn, cut)
                // Every face has a material.
                for slot in Set(mesh.faces.map(\.materialSlot)) { XCTAssertNotNil(data.materialSlots.indices.contains(Int(slot)) ? data.materialSlots[Int(slot)] : nil, "\(cut) slot \(slot)") }
                XCTAssertEqual(data.skinBinding?.vertexWeights.count, mesh.vertexCount)
            }
        }
    }

    func testTonesFollowTheHairAndBlackHairShinesClearly() throws {
        let (start, id) = try hero(), made = try start.drawnHairCommand(.twinBraids, on: id)
        var scene = try run(made.command, start)
        for color in [SIMD3(0.012, 0.010, 0.010), [0.13, 0.055, 0.03], [0.42, 0.11, 0.025], [0.90, 0.60, 0.22]] as [SIMD3<Double>] {
            var style = try XCTUnwrap(scene.objects[made.objectID]?.hair)
            style.color = color
            scene = try run(scene.hairCommand(style, on: id, replacing: made.objectID).command, scene)
            let hair = try material("Hero Hair", scene).baseColorFactor, shine = try material("Hero Hair Shine", scene).baseColorFactor, shade = try material("Hero Hair Shade", scene).baseColorFactor
            for i in 0..<3 {
                XCTAssertGreaterThan(shine[i], hair[i])
                XCTAssertLessThan(shade[i], hair[i])
                XCTAssertLessThanOrEqual(shine[i], 1)
            }
            if color.x < 0.02 { XCTAssertGreaterThan(shine.x, 0.1) }
        }
        // A color of its own stays.
        var shine = try material("Hero Hair Shine", scene)
        shine.baseColorFactor = [0, 0, 1, 1]
        scene = try run(.updateMaterial(material: shine), scene)
        var style = try XCTUnwrap(scene.objects[made.objectID]?.hair)
        style.color = [0.2, 0.1, 0.05]
        scene = try run(scene.hairCommand(style, on: id, replacing: made.objectID).command, scene)
        XCTAssertEqual(try material("Hero Hair Shine", scene).baseColorFactor, [0, 0, 1, 1])
    }

    func testLayersChangeByNameAndNothingIsGuessed() throws {
        let (start, id) = try hero(), style = try start.drawnStyle(.twinBraids, on: id), layers = try XCTUnwrap(style.layers), first = try XCTUnwrap(layers.first).name
        var thinner = HairLayerEdit(first.uppercased())
        (thinner.numbers, thinner.rename) = (["width": 0.02, "locks": 5], "Thin")
        var second = HairLayerEdit("Second")
        second.like = "Thin"
        let changed = try XCTUnwrap(style.applying([thinner, second]).layers)
        XCTAssertEqual(changed.count, layers.count + 1)
        XCTAssertEqual(changed[0].name, "Thin")
        XCTAssertEqual(changed[0].width, 0.02)
        XCTAssertEqual(changed.last?.locks, 5)
        XCTAssertNotEqual(changed.last?.id, changed[0].id)
        XCTAssertEqual(changed[1...(layers.count - 1)], layers[1...])
        var gone = HairLayerEdit("Second")
        gone.remove = true
        XCTAssertEqual(try style.applying([thinner, second, gone]).layers?.count, layers.count)
        func refused(_ change: (inout HairLayerEdit) -> Void, _ name: String? = nil, line: UInt = #line) {
            var edit = HairLayerEdit(name ?? first)
            change(&edit)
            XCTAssertThrowsError(try style.applying([edit]), line: line)
        }
        refused { $0.numbers = ["width": 9] }
        refused { $0.numbers = ["locks": 2.5] }
        refused { $0.numbers = ["plaits": 4] }
        refused { $0.rename = layers[1].name }
        refused { $0.guides = [[[0, 0, 0]]] }
        refused { $0.guides = [[[0, 0, 0], [0, .nan, 0]]] }
        refused({ _ in }, "Nobody")
        refused({ $0.remove = true }, "Nobody")
        XCTAssertThrowsError(try HairStyle(.bob).applying([thinner]))
        var cards = style
        cards.finish = .cards
        XCTAssertNotNil(cards.problem)
        var empty = style
        empty.layers = []
        XCTAssertNotNil(empty.problem)
    }

    func testEverySettingHasLimitsThatTheStartingValuesKeep() {
        for kind in HairLayer.Kind.allCases {
            let layer = HairLayer("Test", kind: kind, guides: [[[0, 0.5, 0], [0, 0, 0.6]]])
            XCTAssertNil(layer.problem)
            for setting in HairLayerSetting.all {
                var other = layer
                XCTAssertNoThrow(try setting.set(setting.range.upperBound, on: &other), setting.key)
                XCTAssertEqual(setting.get(other), setting.range.upperBound, setting.key)
                XCTAssertThrowsError(try setting.set(setting.range.upperBound + 1, on: &other), setting.key)
            }
        }
        // A new number of a layer needs a row in HairLayerSetting.all.
        let stored = Set(Mirror(reflecting: HairLayer("Test", guides: [])).children.compactMap(\.label)), other: Set = ["id", "name", "kind", "guides", "isMirrored", "hasRibbon", "seed"]
        XCTAssertEqual(stored.subtracting(other), Set(HairLayerSetting.all.map(\.key)))
    }

    func testOneUndoStepAndBackToAnOrdinaryStyle() throws {
        let (start, id) = try hero(), made = try start.drawnHairCommand(.flowing, on: id)
        guard case .batch = made.command else { return XCTFail("One command") }
        let scene = try run(made.command, start), plain = HairStyle.changing(scene.objects[made.objectID]?.hair, to: .bob)
        XCTAssertNil(plain.layers)
        let after = try run(scene.hairCommand(plain, on: id, replacing: made.objectID).command, scene)
        XCTAssertEqual(after.objects.values.filter { $0.hair != nil }.count, 1)
        XCTAssertEqual(after.objects[made.objectID]?.hair, plain)
    }

    func testAStyleWithoutLayersIsWrittenAsBefore() throws {
        let text = String(decoding: try JSONEncoder().encode(HairStyle(.bob)), as: UTF8.self)
        XCTAssertFalse(text.contains("layers"))
        XCTAssertFalse(text.contains("drawn"))
    }

    func testScriptsDrawListAndChangeLayers() throws {
        let (start, id) = try hero(), rig = try XCTUnwrap(start.objects[id]?.kind.meshData?.skinBinding?.skeletonID), hair = UUID().uuidString
        func call(_ fields: String, _ scene: DocumentSnapshot) throws -> (output: [String: Any], scene: DocumentSnapshot) {
            let action = try JSONDecoder().decode(AutomationRegistry.Action.self, from: Data("{\"op\":\"character.hair\",\"id\":\"\(hair)\",\"skeletonID\":\"\(rig.uuidString)\"\(fields)}".utf8))
            let outcome = try AutomationHair.perform(action, scene: scene)
            return (outcome.output, try outcome.command.map { try run($0, scene) } ?? scene)
        }
        let made = try call(#","style":"twin_braids""#, start), listed = try call("", made.scene)
        XCTAssertEqual(listed.scene.semanticHash(), made.scene.semanticHash())
        let layers = try XCTUnwrap(listed.output["layers"] as? [[String: Any]]), braid = try XCTUnwrap(layers.first { $0["kind"] as? String == "braid" }), name = try XCTUnwrap(braid["name"] as? String)
        let changed = try call(",\"layers\":[{\"name\":\"\(name)\",\"plaits\":9,\"ribbon\":false}]", made.scene)
        XCTAssertEqual(changed.scene.objects.values.compactMap(\.hair).first?.layers?.first { $0.name == name }?.plaits, 9)
        for wrong in [#","length":2"#, #","layers":[{"name":"\#(name)","sparkle":1}]"#, #","style":"mullet""#, #","finish":"cards""#] { XCTAssertThrowsError(try call(wrong, made.scene), wrong) }
    }
}
