@testable import PolyCore
import PolyAutomation
import XCTest
import simd

final class ProjectPaletteTests: XCTestCase {
    private let summer = SIMD3<Double>(0.1, 0.5, 0.05), winter = SIMD3<Double>(0.8, 0.85, 0.9), wood = SIMD3<Double>(0.2, 0.08, 0.03)

    private func palette() throws -> (palette: ProjectPalette, grass: Int, trunk: Int, winter: UUID) {
        var p = ProjectPalette(lookName: "Summer")
        let grass = try p.add("Grass", .init(color: summer)), trunk = try p.add("Trunk", .init(color: wood, roughness: 0.9))
        let cold = try p.addLook("Winter")
        p.set(slot: grass, .init(color: winter, roughness: 0.4, metallic: 0.1), look: cold)
        // Both colors are the same in this look, and must still come apart again.
        p.set(slot: trunk, .init(color: winter), look: cold)
        return (p, grass, trunk, cold)
    }

    private func scene() -> (scene: DocumentSnapshot, id: ObjectID, mesh: MeshID, material: MaterialID) {
        var scene = DocumentSnapshot.makeEmpty()
        let mesh = MeshID(), material = MaterialResource(name: "Rock", baseColorFactor: [0.3, 0.3, 0.32, 1], roughnessFactor: 0.7)
        scene.materials[material.id] = material
        scene.meshes[mesh] = .plane(id: mesh, width: 2, depth: 2, segX: 8, segZ: 8)
        let object = SceneObject(name: "Ground", collectionID: scene.rootCollectionID, kind: .mesh(MeshObjectData(meshID: mesh, materialSlots: [material.id])))
        scene.objects[object.id] = object
        scene.objectOrder = [object.id]
        return (scene, object.id, mesh, material.id)
    }

    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    func testEveryBlendOfTwoColorsHasOneReading() throws {
        var p = ProjectPalette()
        for i in 0..<ProjectPalette.maximumColors { try p.add("C\(i)", .init(color: .zero)) }
        let slots = [-1] + p.colors.map(\.slot)
        let keys = slots.map { SIMD4<Float>(PaletteKeys.place($0)) }
        XCTAssertEqual(PaletteKeys.outside, keys[0])
        let reader = PaletteReader(p, keys: keys)
        for (n, a) in slots.enumerated() {
            XCTAssertEqual(reader.mix(keys[n]).map(\.slot), [a])
            for (m, b) in slots.enumerated() where m > n {
                for t in [Float(0.03), 0.41, 0.5, 0.9] {
                    let mix = reader.mix(keys[n] + (keys[m] - keys[n]) * t).sorted { $0.slot < $1.slot }
                    XCTAssertEqual(mix.map(\.slot), [a, b])
                    XCTAssertEqual(mix.last?.share ?? 0, Double(t), accuracy: 1e-4)
                }
            }
        }
    }

    func testThreeColorsInAPointAreReadWhenTheMeshHasFew() throws {
        var p = ProjectPalette()
        for i in 0..<8 { try p.add("C\(i)", .init(color: .zero)) }
        let keys = [0, 3, 5, 7].map(PaletteKeys.key), reader = PaletteReader(p, keys: keys)
        let mix = reader.mix(keys[0] * 0.2 + keys[1] * 0.5 + keys[3] * 0.3).sorted { $0.slot < $1.slot }
        XCTAssertEqual(mix.map(\.slot), [0, 3, 7])
        for (got, want) in zip(mix, [0.2, 0.5, 0.3]) { XCTAssertEqual(got.share, want, accuracy: 1e-4) }
    }

    func testLooksChangePaintBlendsAndMaterialsAndComeBackExactly() throws {
        let made = try palette(), start = scene()
        var p = made.palette
        p.link(start.material, to: made.grass)
        var now = try run(start.scene.paletteCommand(p, label: "Make Palette"), start.scene)
        XCTAssertEqual(now.materials[start.material]?.baseColorFactor, SIMD4(summer, 1))
        now = try run(ColorPainting.fill([start.id], color: summer, faces: nil, paletteSlot: made.grass, in: now), now)
        var brush = ColorBrush(radius: 0.5, strength: 0.7, hardness: 0.2, color: wood, paletteSlot: made.trunk)
        now = try run(ColorPainting.stroke([start.id], through: [[-0.5, 0, 0], [0.5, 0, 0]], brush: brush, faces: nil, in: now).command, now)
        // Paint from outside the palette never changes, also where it lies over palette colors.
        brush = ColorBrush(radius: 0.3, strength: 1, hardness: 1, color: [1, 0, 0])
        now = try run(ColorPainting.stroke([start.id], through: [[0.75, 0, 0.75]], brush: brush, faces: nil, in: now).command, now)
        let before = try XCTUnwrap(now.meshes[start.mesh]?.cornerColors())
        XCTAssertGreaterThan(Set(before).count, 4)

        var cold = p
        cold.choose(look: made.winter)
        let command = try now.paletteCommand(cold, label: "Use Winter Look"), snow = try run(command, now)
        let white = try XCTUnwrap(snow.meshes[start.mesh]?.cornerColors())
        for (a, b) in zip(before, white) {
            if a == [1, 0, 0, 1] { XCTAssertEqual(b, a) } else { XCTAssertLessThan(simd_distance(b, SIMD4<Float>(SIMD4(winter, 1))), 1e-5) }
        }
        XCTAssertTrue(before.contains([1, 0, 0, 1]))
        XCTAssertEqual(snow.materials[start.material]?.baseColorFactor, SIMD4(winter, 1))
        XCTAssertEqual(snow.materials[start.material]?.roughnessFactor, 0.4)
        XCTAssertEqual(snow.materials[start.material]?.metallicFactor, 0.1)

        let back = try run(snow.paletteCommand(p, label: "Use Summer Look"), snow)
        for (a, b) in zip(before, try XCTUnwrap(back.meshes[start.mesh]?.cornerColors())) { XCTAssertLessThan(simd_distance(a, b), 3e-7) }
        XCTAssertEqual(back.materials[start.material]?.baseColorFactor, SIMD4(summer, 1))
        // Nothing drifts, however often the look changes.
        var again = back
        for _ in 0..<20 { again = try run(again.paletteCommand(cold, label: ""), again); again = try run(again.paletteCommand(p, label: ""), again) }
        XCTAssertEqual(again.meshes[start.mesh]?.cornerColors(), back.meshes[start.mesh]?.cornerColors())
    }

    func testOneUndoBringsEverythingBack() throws {
        let made = try palette(), start = scene()
        var p = made.palette
        p.link(start.material, to: made.trunk)
        var now = try run(start.scene.paletteCommand(p, label: ""), start.scene)
        now = try run(ColorPainting.fill([start.id], color: summer, faces: nil, paletteSlot: made.grass, in: now), now)
        let history = TransactionHistory(initialSnapshot: now)
        p.choose(look: made.winter)
        let command = try now.paletteCommand(p, label: "Use Winter Look")
        guard case .committed = history.commit(command: command) else { return XCTFail("The look was refused") }
        XCTAssertEqual(history.currentSnapshot.palette?.activeLook.name, "Winter")
        XCTAssertNotEqual(history.currentSnapshot.semanticHash(), now.semanticHash())
        _ = history.undo()
        XCTAssertEqual(history.currentSnapshot.palette, now.palette)
        XCTAssertEqual(history.currentSnapshot.materials, now.materials)
        XCTAssertEqual(history.currentSnapshot.meshes[start.mesh]?.cornerColors(), now.meshes[start.mesh]?.cornerColors())
    }

    func testACopyFollowsItsOwnPaletteAndKeepsItsColorsElsewhere() throws {
        let made = try palette(), start = scene()
        var now = try run(start.scene.paletteCommand(made.palette, label: ""), start.scene)
        now = try run(ColorPainting.fill([start.id], color: summer, faces: nil, paletteSlot: made.grass, in: now), now)
        let clip = try now.copyObjects([start.id])
        func pasted(into scene: DocumentSnapshot) throws -> MeshHandle {
            let paste = try scene.paste(clip), after = try run(paste.command, scene)
            return try XCTUnwrap(paste.objects.first.flatMap { after.objects[$0]?.kind.meshData }.flatMap { after.meshes[$0.meshID] })
        }
        XCTAssertTrue(try pasted(into: now).followsPalette)
        // The other project has a palette of its own, whose first color is another one.
        var other = ProjectPalette(lookName: "Night")
        _ = try other.add("Sky", .init(color: wood))
        let empty = DocumentSnapshot.makeEmpty()
        let copy = try pasted(into: run(empty.paletteCommand(other, label: ""), empty))
        XCTAssertFalse(copy.followsPalette)
        XCTAssertEqual(copy.cornerColors(), now.meshes[start.mesh]?.cornerColors())
    }

    func testADeletedColorStaysAsItLooksAndTheRestStillFollows() throws {
        let made = try palette(), start = scene()
        var now = try run(start.scene.paletteCommand(made.palette, label: ""), start.scene)
        now = try run(ColorPainting.fill([start.id], color: summer, faces: nil, paletteSlot: made.grass, in: now), now)
        let faces = Set(try XCTUnwrap(now.meshes[start.mesh]).faces.prefix(10).map(\.id))
        now = try run(ColorPainting.fill([start.id], color: wood, faces: faces, paletteSlot: made.trunk, in: now), now)
        var p = made.palette
        p.remove(slot: made.trunk)
        now = try run(now.paletteCommand(p, label: ""), now)
        p.choose(look: made.winter)
        now = try run(now.paletteCommand(p, label: ""), now)
        XCTAssertEqual(Set(try XCTUnwrap(now.meshes[start.mesh]?.cornerColors())), [SIMD4<Float>(SIMD4(wood, 1)), SIMD4<Float>(SIMD4(winter, 1))])
        // Without the palette, the colors stay and nothing hidden is left.
        now = try run(now.paletteCommand(nil, label: ""), now)
        XCTAssertNil(now.palette)
        XCTAssertEqual(now.meshes[start.mesh]?.followsPalette, false)
        XCTAssertEqual(Set(try XCTUnwrap(now.meshes[start.mesh]?.cornerColors())).count, 2)
    }

    func testTheKeysAreHiddenAndMoveWithTheirLayer() throws {
        let mesh = try MeshHandle.plane(width: 1, depth: 1, segX: 2, segZ: 2).fillingColor(summer, faces: nil, paletteSlot: 3)
        XCTAssertEqual(mesh.colorLayers.count, 1)
        XCTAssertTrue(mesh.followsPalette)
        let id = try XCTUnwrap(mesh.colorLayers.first?.id)
        let renamed = try mesh.renamingLayer(id, color: true, name: "Paint")
        XCTAssertEqual(Set(renamed.paletteKeys(layerID: id) ?? []), [PaletteKeys.key(slot: 3)])
        let removed = try renamed.removingLayer(id, color: true)
        XCTAssertFalse(removed.followsPalette)
        XCTAssertFalse(try mesh.withoutPaletteKeys().followsPalette)
        // Color that comes in from elsewhere is no palette color.
        let replaced = try mesh.replacingColorLayer(id, colors: Array(repeating: [0, 0, 1, 1], count: mesh.cornerCount))
        XCTAssertFalse(replaced.paletteKeys(layerID: id)?.contains(PaletteKeys.key(slot: 3)) ?? false)
    }

    func testSplittingAndCuttingKeepsTheTieToThePalette() throws {
        let made = try palette()
        var mesh = try MeshHandle.plane(width: 2, depth: 2, segX: 2, segZ: 2).fillingColor(summer, faces: nil, paletteSlot: made.grass)
        mesh = try mesh.fillingColor(wood, faces: [mesh.faces[0].id], paletteSlot: made.trunk)
        let finer = try mesh.applySubdivide(levels: 2, preserveBoundaries: true).get().mesh
        XCTAssertTrue(finer.followsPalette)
        var cold = made.palette
        cold.choose(look: made.winter)
        let snow = try XCTUnwrap(finer.following(cold, from: made.palette))
        for color in try XCTUnwrap(snow.cornerColors()) { XCTAssertLessThan(simd_distance(color, SIMD4<Float>(SIMD4(winter, 1))), 1e-4) }
        let back = try XCTUnwrap(snow.following(made.palette, from: cold))
        for (a, b) in zip(try XCTUnwrap(back.cornerColors()), try XCTUnwrap(finer.cornerColors())) { XCTAssertLessThan(simd_distance(a, b), 1e-4) }
    }

    func testCollectingNamesColorsSensiblyAndChangesNothing() throws {
        var scene = DocumentSnapshot.makeEmpty()
        func add(_ name: String, _ material: MaterialResource, _ mesh: MeshHandle = .cube(size: [1, 1, 1])) {
            let id = mesh.meshID, object = SceneObject(name: name, collectionID: scene.rootCollectionID, kind: .mesh(MeshObjectData(meshID: id, materialSlots: [material.id])))
            (scene.materials[material.id], scene.meshes[id], scene.objects[object.id]) = (material, mesh, object)
            scene.objectOrder.append(object.id)
        }
        add("Hero", MaterialResource(name: "Hero Skin", baseColorFactor: [0.6, 0.3, 0.2, 1]))
        add("Guard", MaterialResource(name: "Guard Skin", baseColorFactor: [0.6, 0.3, 0.2, 1]))
        add("Troll", MaterialResource(name: "Troll Skin", baseColorFactor: [0.1, 0.4, 0.1, 1]))
        add("Tree", MaterialResource(name: "Plain", baseColorFactor: .one), try MeshHandle.cube(size: [1, 1, 1]).fillingColor(wood, faces: nil))
        let made = try scene.collectingPalette(), after = try run(made.command, scene)
        XCTAssertEqual(made.palette.colors.map(\.name), ["Skin", "Troll Skin", "Brown"], "white under paint is no color of its own")
        XCTAssertEqual(made.palette.links.count, 3)
        XCTAssertEqual(after.materials, scene.materials)
        for (id, mesh) in scene.meshes { XCTAssertEqual(after.meshes[id]?.cornerColors(), mesh.cornerColors()) }
        XCTAssertThrowsError(try after.collectingPalette())
    }

    func testANewFigureTakesTheColorsOfThePalette() throws {
        var p = ProjectPalette()
        let skin = try p.add("Skin", .init(color: [0.05, 0.4, 0.1]))
        let empty = DocumentSnapshot.makeEmpty(), scene = try run(empty.paletteCommand(p, label: ""), empty)
        let report = try AutomationRegistry.prepare(Data(#"{"version":1,"commands":[{"op":"character.add","name":"Orc","skeletonID":"3F2504E0-4F89-41D3-9A0C-0305E82C3301","id":"3F2504E0-4F89-41D3-9A0C-0305E82C3302"}]}"#.utf8), snapshot: scene)
        let now = try run(XCTUnwrap(report.command), scene)
        let material = try XCTUnwrap(now.materials.values.first { $0.name.hasSuffix("Skin") })
        XCTAssertEqual(now.palette?.slot(of: material.id), skin)
        XCTAssertEqual(material.baseColorFactor, [0.05, 0.4, 0.1, 1])
        XCTAssertTrue(now.palette?.swatch(named: "Hair") != nil)
        XCTAssertTrue(now.objects.values.contains { $0.name == "Orc" } && now.skeletons.count == 1)
    }

    func testAScriptSetsEverythingInOneStep() throws {
        let start = scene()
        let text = """
        {"version":1,"commands":[{"op":"palette.edit","looks":[{"name":"Summer"},{"name":"Winter"}],"look":"Winter",
          "swatches":[{"name":"Grass","color":"#3a7d2c","looks":[{"look":"Winter","color":"#ffffff","roughness":0.3}]}],
          "links":[{"material":"Rock","color":"Grass"}],"fills":[{"object":"Ground","color":"Grass"}]}]}
        """
        let made = try AutomationRegistry.prepare(Data(text.utf8), snapshot: start.scene), now = try run(XCTUnwrap(made.command), start.scene)
        XCTAssertEqual(now.palette?.looks.map(\.name), ["Summer", "Winter"])
        XCTAssertEqual(now.materials[start.material]?.baseColorFactor, .one)
        XCTAssertEqual(now.materials[start.material]?.roughnessFactor, 0.3)
        XCTAssertEqual(Set(now.meshes[start.mesh]?.cornerColors() ?? []), [.one])
        XCTAssertEqual(now.meshes[start.mesh]?.followsPalette, true)
        XCTAssertEqual(now.paletteReport()["look"] as? String, "Winter")
        var edit = PaletteEdit()
        edit.look = "Summer"
        let warm = try run(edit.command(in: now).command, now), green = try PaletteEdit.color("#3a7d2c")
        XCTAssertEqual(warm.paletteColor(named: "grass"), green)
        XCTAssertEqual(Set(warm.meshes[start.mesh]?.cornerColors() ?? []), [SIMD4<Float>(SIMD4(green, 1))])
        for (bad, words) in [(#""look":"Autumn""#, "Summer, Winter"), (#""swatches":[{"name":"Sky"}]"#, "Give the new color"),
                             (##""swatches":[{"name":"Grass","colour":"#000000"}]"##, "colour"), (#""swatches":[{"name":"Grass","color":"green"}]"#, "#6b4a2f"),
                             (#""links":[{"material":"Lava","color":"Grass"}]"#, "Lava"), (#""fills":[{"object":"Ground","color":"Sky"}]"#, "Sky")] {
            XCTAssertThrowsError(try AutomationRegistry.prepare(Data("{\"version\":1,\"commands\":[{\"op\":\"palette.edit\",\(bad)}]}".utf8), snapshot: now)) {
                XCTAssertTrue("\($0) \($0.localizedDescription)".contains(words), "\($0)")
            }
        }
    }

    func testANewColorNeverTakesOverThePaintOfARemovedOne() throws {
        let start = scene(), made = try palette(), mesh = start.mesh, grass = made.grass
        var now = try run(start.scene.paletteCommand(made.palette, label: ""), start.scene)
        now = try run(ColorPainting.fill([start.id], color: summer, faces: nil, paletteSlot: grass, in: now), now)
        let painted = try XCTUnwrap(now.meshes[mesh]?.cornerColors())
        let edit = try JSONDecoder().decode(PaletteEdit.self, from: Data(##"{"colors":[{"name":"Grass","remove":true},{"name":"Rust","color":"#ff0000"}]}"##.utf8))
        let after = try run(edit.command(in: now).command, now)
        let rust = try XCTUnwrap(after.palette?.swatch(named: "Rust"))
        XCTAssertNotEqual(rust.slot, grass)
        XCTAssertEqual(after.meshes[mesh]?.cornerColors(), painted)
    }
}
