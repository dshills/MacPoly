import XCTest
import simd
@testable import PolyCore

/// Hair and the palette of a project: every finish changes along with the look, until somebody chooses another color.
final class HairPaletteTests: XCTestCase {
    private let summer = SIMD3<Double>(0.30, 0.12, 0.03), autumn = SIMD3<Double>(0.45, 0.10, 0.02)

    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    /// A project with a color named Hair in two looks, and a character that follows it.
    private func hero() throws -> (scene: DocumentSnapshot, hero: ObjectID, slot: Int) {
        var palette = ProjectPalette(lookName: "Summer")
        let slot = try palette.add("Hair", .init(color: summer, roughness: 0.7)), late = try palette.addLook("Autumn")
        palette.set(slot: slot, .init(color: autumn, roughness: 0.9), look: late)
        let empty = DocumentSnapshot.makeEmpty(), id = ObjectID(), painted = try run(empty.paletteCommand(palette, label: ""), empty)
        return (try run(painted.characterCommand(CharacterBody(.hero), name: "Hero", objectID: id, moves: .init(moves: [])).command, painted), id, slot)
    }

    private func look(_ name: String, _ scene: DocumentSnapshot) throws -> DocumentCommand {
        var palette = try XCTUnwrap(scene.palette)
        palette.choose(look: try XCTUnwrap(palette.look(named: name)).id)
        return try scene.paletteCommand(palette, label: "Use \(name) Look")
    }

    private func color(_ id: MaterialID?, _ scene: DocumentSnapshot) -> SIMD3<Double>? { id.flatMap { scene.materials[$0] }.map { [$0.baseColorFactor.x, $0.baseColorFactor.y, $0.baseColorFactor.z] } }
    private func slots(_ id: ObjectID, _ scene: DocumentSnapshot) -> [MaterialID?] { scene.objects[id]?.kind.meshData?.materialSlots ?? [] }

    private func check(_ hair: ObjectID, on hero: ObjectID, is wanted: SIMD3<Double>, _ scene: DocumentSnapshot, _ note: String) throws {
        XCTAssertEqual(color(slots(hair, scene).first ?? nil, scene), wanted, "hair \(note)")
        XCTAssertEqual(scene.paintedHair(of: hero).flatMap { color($0.id, scene) }, wanted, "scalp \(note)")
        XCTAssertEqual(scene.objects[hair]?.hair?.color, wanted, "settings \(note)")
        if scene.objects[hair]?.hair?.finish == .strands {
            let roots = try XCTUnwrap(color(slots(hair, scene)[2], scene))
            XCTAssertLessThan(simd_distance(roots, wanted * 0.4), 1e-9, "roots \(note)")
        }
    }

    func testEveryFinishChangesWithTheLookAndOneUndoBringsItBack() throws {
        for finish in HairStyle.Finish.allCases {
            let (plain, hero, slot) = try hero()
            XCTAssertEqual(plain.hairColor(of: hero), summer)
            let made = try plain.hairCommand(HairStyle(.bob, finish: finish, color: summer), on: hero), hair = made.objectID
            let history = TransactionHistory(initialSnapshot: plain)
            func commit(_ command: DocumentCommand) { guard case .committed = history.commit(command: command) else { return XCTFail("refused on \(finish)") } }
            commit(made.command)
            let dressed = history.currentSnapshot, first = slots(hair, dressed).first ?? nil
            XCTAssertEqual(first.flatMap { dressed.palette?.slot(of: $0) }, slot, "\(finish)")
            try check(hair, on: hero, is: summer, dressed, "\(finish) at first")

            commit(try look("Autumn", dressed))
            let late = history.currentSnapshot
            try check(hair, on: hero, is: autumn, late, "\(finish) in autumn")
            XCTAssertEqual(late.materials[first!]?.baseColorTexture != nil, finish == .cards)

            // Another setting leaves the color of the look alone, and its link.
            var style = try XCTUnwrap(late.objects[hair]?.hair)
            style.length = 1.3
            let longer = try run(late.hairCommand(style, on: hero, replacing: hair).command, late)
            try check(hair, on: hero, is: autumn, longer, "\(finish) longer")
            XCTAssertEqual(longer.palette, late.palette)
            try check(hair, on: hero, is: summer, try run(look("Summer", longer), longer), "\(finish) longer in summer")

            _ = history.undo()
            XCTAssertEqual(history.currentSnapshot.semanticHash(), dressed.semanticHash(), "one undo on \(finish)")
            _ = history.undo()
            XCTAssertEqual(history.currentSnapshot.semanticHash(), plain.semanticHash(), "the hair is one step on \(finish)")
        }
    }

    func testAnotherColorLetsGoAndTheHairColorComesBack() throws {
        let blue = SIMD3<Double>(0.02, 0.05, 0.5)
        for finish in HairStyle.Finish.allCases {
            let (plain, hero, slot) = try hero(), made = try plain.hairCommand(HairStyle(.short, finish: finish, color: summer), on: hero), hair = made.objectID
            var scene = try run(made.command, plain), style = try XCTUnwrap(scene.objects[hair]?.hair)
            style.color = blue
            scene = try run(scene.hairCommand(style, on: hero, replacing: hair).command, scene)
            XCTAssertFalse(scene.palette?.links.contains { $0.slot == slot } ?? true, "\(finish)")
            XCTAssertEqual(scene.palette?.paint(slot: slot)?.color, summer, "the palette keeps its own color")
            scene = try run(look("Autumn", scene), scene)
            try check(hair, on: hero, is: blue, scene, "\(finish) blue in autumn")
            // Choosing the color of the palette follows it again.
            style.color = autumn
            scene = try run(scene.hairCommand(style, on: hero, replacing: hair).command, scene)
            scene = try run(look("Summer", scene), scene)
            try check(hair, on: hero, is: summer, scene, "\(finish) follows again")
        }
    }

    func testAnotherFinishKeepsFollowing() throws {
        let (plain, hero, slot) = try hero(), made = try plain.hairCommand(HairStyle(.long, color: summer), on: hero), hair = made.objectID
        var scene = try run(look("Autumn", try run(made.command, plain)), try run(made.command, plain))
        for finish in [HairStyle.Finish.cards, .strands, .cards, .locks] {
            var style = try XCTUnwrap(scene.objects[hair]?.hair)
            style.finish = finish
            scene = try run(scene.hairCommand(style, on: hero, replacing: hair).command, scene)
            XCTAssertEqual((slots(hair, scene).first ?? nil).flatMap { scene.palette?.slot(of: $0) }, slot, "\(finish)")
            for name in ["Summer", "Autumn"] {
                scene = try run(look(name, scene), scene)
                try check(hair, on: hero, is: name == "Summer" ? summer : autumn, scene, "\(finish) in \(name)")
            }
        }
    }

    /// Projects whose hair came first get the same from Collect from Project.
    func testCollectingTakesCardsAlongAndLeavesRootsOut() throws {
        for finish in HairStyle.Finish.allCases {
            let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID()
            var scene = try run(empty.characterCommand(CharacterBody(.hero), name: "Hero", objectID: hero, moves: .init(moves: [])).command, empty)
            let made = try scene.hairCommand(HairStyle(.bob, finish: finish, color: summer), on: hero)
            scene = try run(made.command, scene)
            XCTAssertNil(scene.palette)
            scene = try run(scene.collectingPalette().command, scene)
            XCTAssertFalse(scene.palette?.colors.contains { $0.name.lowercased().contains("roots") } ?? true)
            var palette = try XCTUnwrap(scene.palette)
            let slot = try XCTUnwrap(palette.swatch(named: "Hair")).slot
            palette.set(slot: slot, .init(color: autumn))
            scene = try run(scene.paletteCommand(palette, label: ""), scene)
            try check(made.objectID, on: hero, is: autumn, scene, "\(finish) collected")
        }
    }
}
