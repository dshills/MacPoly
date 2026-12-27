import XCTest
import simd
@_spi(Automation) @testable import PolyCore
import PolyAutomation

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

    // MARK: Brows

    private let blond = SIMD3<Double>(0.55, 0.32, 0.10), green = SIMD3<Double>(0.02, 0.4, 0.05)

    private func brows(_ hero: ObjectID, _ scene: DocumentSnapshot) throws -> MaterialResource {
        try XCTUnwrap(slots(hero, scene).compactMap { $0.flatMap { scene.materials[$0] } }.first { $0.name.hasSuffix("Brows") })
    }

    private func check(brows hero: ObjectID, are wanted: SIMD3<Double>, follow: Bool, _ scene: DocumentSnapshot, _ note: String) throws {
        let found = try brows(hero, scene)
        XCTAssertLessThan(simd_distance(try XCTUnwrap(color(found.id, scene)), wanted), 1e-9, "brows \(note)")
        XCTAssertEqual(found.colorLink != nil, follow, "link \(note)")
    }

    private func paint(brows hero: ObjectID, _ color: SIMD3<Double>, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        var own = try brows(hero, scene)
        own.baseColorFactor = SIMD4(color, 1)
        return try run(.updateMaterial(material: own), scene)
    }

    func testBrowsFollowTheHairUntilTheyGetTheirOwnColor() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            for finish in HairStyle.Finish.allCases {
                let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID(), note = "\(finish) on \(detail)"
                let plain = try run(empty.characterCommand(CharacterBody(.hero, detail: detail), name: "Hero", objectID: hero, moves: .init(moves: [])).command, empty)
                try check(brows: hero, are: try XCTUnwrap(plain.hairColor(of: hero)) * ColorLink.brows, follow: true, plain, "at first, \(note)")
                let made = try plain.hairCommand(HairStyle(.bob, finish: finish, color: blond), on: hero), dressed = try run(made.command, plain)
                try check(brows: hero, are: blond * ColorLink.brows, follow: true, dressed, "blond, \(note)")

                // By hand after the hair: another hair color leaves them alone.
                var style = try XCTUnwrap(dressed.objects[made.objectID]?.hair)
                style.color = summer
                let own = try paint(brows: hero, green, dressed), later = try run(own.hairCommand(style, on: hero, replacing: made.objectID).command, own)
                try check(brows: hero, are: green, follow: false, later, "green, \(note)")
                try check(made.objectID, on: hero, is: summer, later, note)

                // By hand before the hair.
                let first = try paint(brows: hero, green, plain), then = try run(first.hairCommand(HairStyle(.bob, finish: finish, color: blond), on: hero).command, first)
                try check(brows: hero, are: green, follow: false, then, "green before the hair, \(note)")
            }
        }
    }

    func testAFigureJoinsAPaletteWithOnlySkinAndHair() throws {
        for finish in HairStyle.Finish.allCases {
            var palette = ProjectPalette(lookName: "Summer")
            _ = try palette.add("Skin", .init(color: [0.6, 0.4, 0.3]))
            let slot = try palette.add("Hair", .init(color: summer)), late = try palette.addLook("Autumn"), empty = DocumentSnapshot.makeEmpty(), hero = ObjectID()
            palette.set(slot: slot, .init(color: autumn), look: late)
            var scene = try run(empty.paletteCommand(palette, label: ""), empty)
            scene = try run(scene.characterCommand(CharacterBody(.hero), name: "Hero", objectID: hero, moves: .init(moves: [])).command, scene)
            XCTAssertNil(scene.palette?.swatch(named: "Brows"), "brows need no color of their own")
            try check(brows: hero, are: summer * ColorLink.brows, follow: true, scene, "\(finish) new")
            let made = try scene.hairCommand(HairStyle(.short, finish: finish, color: summer), on: hero)
            scene = try run(made.command, scene)

            let history = TransactionHistory(initialSnapshot: scene)
            guard case .committed = history.commit(command: try look("Autumn", scene)) else { return XCTFail("The look was refused") }
            try check(brows: hero, are: autumn * ColorLink.brows, follow: true, history.currentSnapshot, "\(finish) in autumn")
            try check(made.objectID, on: hero, is: autumn, history.currentSnapshot, "\(finish) in autumn")
            _ = history.undo()
            XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash(), "one undo on \(finish)")

            // A color by hand before the switch stays, and one after it stays on the way back.
            let own = try paint(brows: hero, green, scene)
            try check(brows: hero, are: green, follow: false, try run(look("Autumn", own), own), "\(finish) green before")
            let cold = try run(look("Autumn", scene), scene), after = try paint(brows: hero, green, cold)
            try check(brows: hero, are: green, follow: false, try run(look("Summer", after), after), "\(finish) green after")
        }
    }

    func testAPaletteWithBrowsAndBrowsGivenAtTheStart() throws {
        var palette = ProjectPalette()
        _ = try palette.add("Hair", .init(color: summer))
        let slot = try palette.add("Brows", .init(color: green)), empty = DocumentSnapshot.makeEmpty(), hero = ObjectID(), second = ObjectID()
        var scene = try run(empty.paletteCommand(palette, label: ""), empty)
        scene = try run(scene.characterCommand(CharacterBody(.hero), name: "Hero", objectID: hero, moves: .init(moves: [])).command, scene)
        try check(brows: hero, are: green, follow: false, scene, "from the palette")
        XCTAssertEqual(scene.palette?.slot(of: try brows(hero, scene).id), slot)

        // The same color as the shade of the hair, but chosen: it is a color of its own.
        let chosen = blond * ColorLink.brows
        var plain = try run(empty.characterCommand(CharacterBody(.hero, colors: [.hair: blond, .brows: chosen]), name: "Hero", objectID: second, moves: .init(moves: [])).command, empty)
        plain = try run(plain.hairCommand(HairStyle(.bob, color: summer), on: second).command, plain)
        try check(brows: second, are: chosen, follow: false, plain, "given at the start")
    }

    func testCopiesKeepTheirLinkAndALostSourceLeavesTheColor() throws {
        let (plain, hero, _) = try hero(), from = try XCTUnwrap(plain.paintedHair(of: hero)), kept = try brows(hero, plain)
        let ns = LibraryNamespace(UUID()), copy = try ns.remap(kept)
        XCTAssertEqual(copy.colorLink, ColorLink(ns.map(from.id), shade: ColorLink.brows))
        var alone = DocumentSnapshot.makeEmpty()
        alone = try run(.createMaterial(material: kept), alone)
        XCTAssertNil(alone.materials[kept.id]?.colorLink)
        XCTAssertEqual(alone.materials[kept.id]?.baseColorFactor, kept.baseColorFactor)
    }
}
