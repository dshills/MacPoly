@testable import PolyCore
import simd
import XCTest

/// Buildings and other geometry nodes whose color settings follow the palette of the project.
final class PaletteInputsTests: XCTestCase {
    private let brick = SIMD3<Double>(0.5, 0.2, 0.1), snow = SIMD3<Double>(0.8, 0.9, 1)

    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    private func color(_ input: String, of id: ObjectID, _ scene: DocumentSnapshot) throws -> SIMD3<Double> {
        let graph = try XCTUnwrap(scene.objects[id]?.kind.meshData?.geometryGraph), found = try XCTUnwrap(graph.inputs.first { $0.id == input })
        guard case .color(let c) = graph.value(of: found) else { throw PolyCoreError.invalidOperation("Not a color") }
        return SIMD3(c.x, c.y, c.z)
    }

    private func slots(_ id: ObjectID, _ scene: DocumentSnapshot) -> [String: Int] { scene.objects[id]?.kind.meshData?.geometryGraph?.inputColors ?? [:] }

    /// Two houses, one of them with walls that follow a palette with a summer and a winter look.
    private func street() throws -> (scene: DocumentSnapshot, linked: ObjectID, free: ObjectID, palette: ProjectPalette, slot: Int, winter: UUID) {
        var scene = DocumentSnapshot.makeEmpty()
        let one = try scene.addingBuilding(named: "One")
        scene = try run(one.command, scene)
        let two = try scene.addingBuilding(named: "Two", at: [20, 0, 0])
        scene = try run(two.command, scene)
        var palette = ProjectPalette(lookName: "Summer")
        let slot = try palette.add("Brick", .init(color: brick)), winter = try palette.addLook("Winter")
        palette.set(slot: slot, .init(color: snow), look: winter)
        scene = try run(scene.paletteCommand(palette, label: ""), scene)
        scene = try run(scene.followingPaletteColor(slot, input: "wallColor", of: one.id), scene)
        return (scene, one.id, two.id, palette, slot, winter)
    }

    func testAnotherLookTurnsOnlyWhatFollows() throws {
        var (scene, linked, free, palette, _, winter) = try street()
        let other = try color("wallColor", of: free, scene), trim = try color("trimColor", of: linked, scene)
        XCTAssertEqual(try color("wallColor", of: linked, scene), brick)
        palette.choose(look: winter)
        let command = try scene.paletteCommand(palette, label: "")
        scene = try run(command, scene)
        XCTAssertEqual(try color("wallColor", of: linked, scene), snow)
        XCTAssertEqual(try color("trimColor", of: linked, scene), trim)
        XCTAssertEqual(try color("wallColor", of: free, scene), other)
    }

    func testAColorThatGoesAwayStaysOnTheHouse() throws {
        var (scene, linked, _, palette, slot, winter) = try street()
        palette.choose(look: winter)
        scene = try run(scene.paletteCommand(palette, label: ""), scene)
        palette.remove(slot: slot)
        let without = try run(scene.paletteCommand(palette, label: ""), scene)
        XCTAssertEqual(try color("wallColor", of: linked, without), snow)
        XCTAssertEqual(slots(linked, without), [:])
        let none = try run(scene.paletteCommand(nil, label: ""), scene)
        XCTAssertEqual(try color("wallColor", of: linked, none), snow)
        XCTAssertEqual(slots(linked, none), [:])
    }

    func testAColorChosenByHandLetsGo() throws {
        let (scene, linked, _, _, slot, _) = try street()
        var graph = try XCTUnwrap(scene.objects[linked]?.kind.meshData?.geometryGraph)
        XCTAssertEqual(graph.inputColors, ["wallColor": slot])
        graph.choose(.color([0, 0, 1, 1]), for: "wallColor")
        XCTAssertEqual(graph.inputColors, [:])
        XCTAssertEqual(graph.inputValues["wallColor"], .color([0, 0, 1, 1]))
        XCTAssertThrowsError(try scene.followingPaletteColor(slot, input: "floors", of: linked))
        XCTAssertThrowsError(try scene.followingPaletteColor(31, input: "wallColor", of: linked))
    }

    func testCopiesFollowAtHomeAndKeepTheirLookElsewhere() throws {
        let (scene, linked, _, _, slot, _) = try street()
        let clip = try scene.copyObjects([linked])
        func pasted(into target: DocumentSnapshot) throws -> (DocumentSnapshot, ObjectID) {
            let old = Set(target.objects.keys), next = try run(target.paste(clip).command, target)
            return (next, try XCTUnwrap(next.objects.keys.first { !old.contains($0) }))
        }
        let (home, twin) = try pasted(into: scene)
        XCTAssertEqual(slots(twin, home), ["wallColor": slot])
        var other = DocumentSnapshot.makeEmpty(), foreign = ProjectPalette()
        let green = try foreign.add("Green", .init(color: [0, 1, 0]))
        XCTAssertEqual(green, slot, "The other project uses the same number for another color")
        other = try run(other.paletteCommand(foreign, label: ""), other)
        var (away, guest) = try pasted(into: other)
        XCTAssertEqual(slots(guest, away), [:])
        XCTAssertEqual(away.objects[guest]?.kind.meshData?.materialSlots.compactMap { $0.flatMap { away.materials[$0]?.baseColorFactor } }, [.one],
                       "White under the colors of the house")
        foreign.set(slot: green, .init(color: [1, 0, 1]))
        away = try run(away.paletteCommand(foreign, label: ""), away)
        XCTAssertEqual(try color("wallColor", of: guest, away), brick)

    }

    func testMakingAPaletteCollectsTheColorsOfAStreet() throws {
        var scene = DocumentSnapshot.makeEmpty(), ids = [ObjectID]()
        for (i, walls) in [brick, SIMD3(0.1, 0.2, 0.3), brick].enumerated() {
            let made = try scene.addingBuilding(at: [Double(i) * 20, 0, 0], values: ["wallColor": .color(SIMD4(walls, 1))])
            scene = try run(made.command, scene)
            ids.append(made.id)
        }
        let before = try ids.map { try color("wallColor", of: $0, scene) }
        let after = try run(scene.collectingPalette().command, scene), palette = try XCTUnwrap(after.palette)
        XCTAssertEqual(try ids.map { try color("wallColor", of: $0, after) }, before)
        XCTAssertEqual(palette.colors.map(\.name).sorted(), ["Door", "Frames and Trim", "Glass", "Ground Floor", "Lit Windows", "Roof", "Walls", "Walls 2"])
        XCTAssertEqual(slots(ids[0], after), slots(ids[2], after))
        XCTAssertNotEqual(slots(ids[0], after)["wallColor"], slots(ids[1], after)["wallColor"])

        // The next house takes the colors by their names, unless it is given its own.
        let next = try after.addingBuilding(), built = try run(next.command, after)
        XCTAssertEqual(slots(next.id, built)["wallColor"], palette.swatch(named: "Walls")?.slot)
        let own = try after.addingBuilding(values: ["wallColor": .color([0, 0, 1, 1])])
        XCTAssertNil(slots(own.id, try run(own.command, after))["wallColor"])
    }

    /// Buildings made before roofs, doors and glass had settings keep their look and their settings beside a new one.
    func testAnEarlierBuildingStaysAsItWas() throws {
        let news: Set = ["roofColor", "doorColor", "glassColor", "litColor", "glass", "lit"]
        var scene = DocumentSnapshot.makeEmpty()
        let old = try scene.addingBuilding(named: "Old")
        scene = try run(old.command, scene)
        var graph = try XCTUnwrap(scene.objects[old.id]?.kind.meshData?.geometryGraph)
        graph.inputs.removeAll { news.contains($0.id) }
        graph.groups[0].inputs.removeAll { news.contains($0.id) }
        scene = try run(.setGeometryGraph(objectID: old.id, graph: graph), scene)
        let next = try scene.addingBuilding(named: "New", at: [20, 0, 0], values: ["roofColor": .color([1, 0, 0, 1])]), after = try run(next.command, scene)
        XCTAssertEqual(after.objects[old.id], scene.objects[old.id])
        XCTAssertEqual(try color("roofColor", of: next.id, after), [1, 0, 0])
        XCTAssertEqual(after.objects[next.id]?.kind.meshData?.geometryGraph?.groups.first?.inputs.filter { news.contains($0.id) }.count, 3)
    }

    func testANewColorNeverTakesOverWhatFollowedARemovedOne() throws {
        let (scene, linked, _, _, _, _) = try street()
        let edit = try JSONDecoder().decode(PaletteEdit.self, from: Data(##"{"colors":[{"name":"Brick","remove":true},{"name":"Moss","color":"#00ff00"}]}"##.utf8))
        let after = try run(edit.command(in: scene).command, scene)
        XCTAssertNotNil(after.palette?.swatch(named: "Moss"))
        XCTAssertEqual(try color("wallColor", of: linked, after), brick)
        XCTAssertEqual(slots(linked, after), [:])
    }
}
