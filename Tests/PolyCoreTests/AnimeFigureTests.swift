import XCTest
@testable import PolyCore

final class AnimeFigureTests: XCTestCase {
    private func apply(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    func testEveryPartGetsItsOwnLook() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let made = try scene.characterCommand(CharacterBody(), name: "Mia")
        scene = try apply(made.command, scene)
        let mia = try XCTUnwrap(scene.objects.values.first { $0.name == "Mia" }?.id), bone = try XCTUnwrap(scene.skeletons[made.skeletonID]?.joints.last?.id)
        // A sword on a bone with a tassel below it, a second user of the skin, and a crate that has nothing to do with her.
        let steel = MaterialResource(name: "Shiny", metallicFactor: 1), glass = MaterialResource(name: "Visor", transmissionFactor: 1), red = MaterialResource(name: "Red"), wood = MaterialResource(name: "Wood")
        let skin = try XCTUnwrap(scene.materials.values.first { $0.name == "Mia Skin" })
        let mesh = MeshHandle.cube()
        func add(_ name: String, _ slots: [MaterialID], parent: ObjectID? = nil, bone: JointID? = nil) throws -> ObjectID {
            var object = SceneObject(name: name, collectionID: scene.rootCollectionID, kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: slots)))
            object.parentID = parent
            if let bone { object.constraints = [ObjectConstraint(kind: .attachToBone(BoneAttachment(bone: BoneLink(skeletonID: made.skeletonID, jointID: bone))))] }
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            return object.id
        }
        scene.meshes[mesh.meshID] = mesh
        for material in [steel, glass, red, wood] { scene.materials[material.id] = material }
        let sword = try add("Sword", [steel.id, glass.id], bone: bone)
        _ = try add("Tassel", [red.id], parent: sword)
        _ = try add("Crate", [wood.id, skin.id])

        let figure = AnimeFigure(of: [mia], in: scene)
        let fits = Dictionary(uniqueKeysWithValues: figure.parts.map { (scene.materials[$0.material]!.name, $0.preset) })
        XCTAssertEqual(fits["Mia Skin"], .skin)
        XCTAssertEqual(fits["Mia Hair"], .hair)
        XCTAssertEqual(fits["Mia Eyes"], .eyes)
        XCTAssertEqual(fits["Mia Top"], .cloth)
        XCTAssertEqual(fits["Mia Shoes"], .leather)
        XCTAssertEqual(fits["Shiny"], .metal)
        XCTAssertEqual(fits["Red"], .cloth)
        XCTAssertNil(fits["Visor"], "Clear glass stays clear.")
        XCTAssertNil(fits["Wood"])
        XCTAssertEqual(figure.shared, [skin.id])
        XCTAssertTrue(figure.summary.hasPrefix("Drew cloth, skin, "), figure.summary)
        XCTAssertTrue(figure.summary.hasSuffix("metal, and painted details. Other objects that share a material with it changed too. Command-Z takes it back."), figure.summary)

        var tuned = AnimeLook(.hair)
        tuned.line = 3
        let hair = try XCTUnwrap(scene.materials.values.first { $0.name == "Mia Hair" }?.id)
        scene.materials[hair]?.anime = tuned
        let drawn = try apply(XCTUnwrap(scene.animeFigureCommand(AnimeFigure(of: [mia], in: scene))), scene)
        XCTAssertEqual(drawn.materials[hair]?.anime, tuned, "A look that somebody tuned stays.")
        XCTAssertEqual(drawn.materials[skin.id]?.anime, AnimeLook(.skin))
        XCTAssertEqual(drawn.materials[skin.id]?.baseColorFactor, skin.baseColorFactor)
        XCTAssertNil(drawn.materials[wood.id]?.anime)
        XCTAssertNil(try drawn.animeFigureCommand(AnimeFigure(of: [mia], in: drawn)), "Nothing is left to change, so no undo step.")
        XCTAssertEqual(AnimeFigure(of: [mia], in: drawn).summary, "Everything here is drawn already.")
        let again = try apply(XCTUnwrap(drawn.animeFigureCommand(AnimeFigure(of: [mia], in: drawn), again: true)), drawn)
        XCTAssertEqual(again.materials[hair]?.anime, AnimeLook(.hair))
        let back = try apply(XCTUnwrap(again.animeFigureCommand(AnimeFigure(of: [mia], in: again), remove: true)), again)
        XCTAssertTrue(back.materials.values.allSatisfy { $0.anime == nil })
    }

    /// Eyes with painted lights want plain color, and clean skin around them.
    func testDrawnFaceStaysFlat() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let names = ["Skin", "Hair", "Top", "Eyes", "Eye Whites", "Pupils", "IrisRims", "Glints", "Lashes", "Lines", "Brows", "Lips", "Mouth"]
        let materials = names.map { MaterialResource(name: "Mia \($0)") }, mesh = MeshHandle.cube()
        for material in materials { scene.materials[material.id] = material }
        scene.meshes[mesh.meshID] = mesh
        let mia = SceneObject(name: "Mia", collectionID: scene.rootCollectionID, kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: materials.map(\.id))))
        scene.objects[mia.id] = mia
        scene.objectOrder.append(mia.id)
        let drawn = try apply(XCTUnwrap(scene.animeFigureCommand(AnimeFigure(of: [mia.id], in: scene))), scene)
        func look(_ name: String) throws -> AnimeLook { try XCTUnwrap(drawn.materials.values.first { $0.name == "Mia \(name)" }?.anime) }
        for name in names.dropFirst(3) { XCTAssertEqual(try look(name), AnimeLook(.flat), name) }
        XCTAssertEqual(try look("Hair"), AnimeLook(.hair))
        XCTAssertEqual(try look("Top"), AnimeLook(.cloth))
        let skin = try look("Skin")
        XCTAssertEqual([skin.rim, skin.bounce, skin.paper], [0, 0, 0])
        XCTAssertEqual(skin.receivedShadow, 0.35)
    }

    private func figure(_ body: CharacterBody) throws -> (DocumentSnapshot, ObjectID) {
        let id = ObjectID(), scene = DocumentSnapshot.makeEmpty()
        return (try apply(scene.characterCommand(body, name: "Mia", objectID: id, moves: .init(moves: [])).command, scene), id)
    }

    private func material(_ name: String, _ scene: DocumentSnapshot) throws -> MaterialResource { try XCTUnwrap(scene.materials.values.first { $0.name == name }, name) }

    /// A new anime figure looks the same as after Draw Whole Character.
    func testANewAnimeFigureIsDrawnFromTheStart() throws {
        let (scene, mia) = try figure(CharacterBody(detail: .medium, face: FaceShape.Preset.fighter.face))
        XCTAssertEqual(try material("Mia Skin", scene).anime?.paper, 0)
        let bare = try apply(XCTUnwrap(scene.animeFigureCommand(AnimeFigure(of: [mia], in: scene), remove: true)), scene)
        let drawn = try apply(XCTUnwrap(bare.animeFigureCommand(AnimeFigure(of: [mia], in: bare))), bare)
        for (id, made) in scene.materials { XCTAssertEqual(drawn.materials[id]?.anime, made.anime, made.name) }
    }

    func testClothesOnADrawnFigureAreDrawn() throws {
        var (scene, mia) = try figure(CharacterBody(detail: .medium, face: FaceShape.Preset.fighter.face))
        let red = SIMD3(0.5, 0.05, 0.04)
        scene = try apply(scene.dressCommand([Garment(.jacket, color: red), Garment(.boots), Garment(.hat)], on: mia).command, scene)
        for name in ["Mia Jacket", "Mia Jacket Trim", "Mia Hat"] { XCTAssertEqual(try material(name, scene).anime, AnimeLook(.cloth), name) }
        XCTAssertEqual(try material("Mia Boots", scene).anime, AnimeLook(.leather))
        XCTAssertEqual(try material("Mia Jacket", scene).baseColorFactor, SIMD4(red, 1), "The color stays its own.")
        XCTAssertNil(try scene.animeFigureCommand(AnimeFigure(of: [mia], in: scene)), "Draw Whole Character has nothing left to do.")
        // A figure that somebody took back to realistic light gets realistic clothes.
        let (made, eve) = try figure(CharacterBody(detail: .medium, face: FaceShape.Preset.fighter.face))
        let bare = try apply(XCTUnwrap(made.animeFigureCommand(AnimeFigure(of: [eve], in: made), remove: true)), made)
        XCTAssertNil(try material("Mia Shirt", apply(bare.dressCommand([Garment(.shirt)], on: eve).command, bare)).anime)
    }

    func testClothesOnARealisticFigureStayRealistic() throws {
        for body in [CharacterBody(), CharacterBody(detail: .medium)] {
            var (scene, mia) = try figure(body)
            scene = try apply(scene.dressCommand(Outfit.explorer.pieces, on: mia).command, scene)
            XCTAssertTrue(scene.materials.values.allSatisfy { $0.anime == nil })
        }
        // Drawn by hand, she counts as drawn.
        var (scene, mia) = try figure(CharacterBody())
        scene = try apply(XCTUnwrap(scene.animeFigureCommand(AnimeFigure(of: [mia], in: scene))), scene)
        XCTAssertEqual(try material("Mia Shirt", apply(scene.dressCommand([Garment(.shirt)], on: mia).command, scene)).anime, AnimeLook(.cloth))
    }

    func testALookSetByHandStaysOnClothes() throws {
        var (scene, mia) = try figure(CharacterBody(detail: .medium, face: FaceShape.Preset.fighter.face))
        scene = try apply(scene.dressCommand([Garment(.jacket), Garment(.hat)], on: mia).command, scene)
        var tuned = AnimeLook(.cloth)
        tuned.line = 3
        let jacket = try material("Mia Jacket", scene).id, hat = try material("Mia Hat", scene).id
        scene.materials[jacket]?.anime = tuned
        scene.materials[hat]?.anime = nil
        // Another size and another color are no reason to touch the look, and neither is a new piece.
        let done = try apply(scene.dressCommand([Garment(.jacket, looseness: 0.8, color: [0.1, 0.2, 0.3]), Garment(.hat, color: [0.3, 0.2, 0.1]), Garment(.shirt)], on: mia).command, scene)
        XCTAssertEqual(done.materials[jacket]?.anime, tuned)
        XCTAssertEqual(done.materials[jacket]?.baseColorFactor, SIMD4(0.1, 0.2, 0.3, 1))
        XCTAssertNotNil(done.materials[hat])
        XCTAssertNil(done.materials[hat]?.anime, "Realistic light that somebody chose stays as well.")
        XCTAssertEqual(try material("Mia Shirt", done).anime, AnimeLook(.cloth))
    }

    func testNamesAreReadAsWholeWords() {
        func fits(_ name: String, _ metal: Double = 0) -> AnimeLook.Preset? {
            AnimeFigure.preset(for: MaterialResource(name: name, metallicFactor: metal), on: SceneObject(name: "Thing", collectionID: CollectionID(), kind: .empty))
        }
        XCTAssertEqual(fits("Mia Hair Tie"), .cloth)
        XCTAssertEqual(fits("eyeWhites"), .eyes)
        XCTAssertEqual(fits("Mia Brows"), .flat)
        XCTAssertEqual(fits("Leather Belt Buckle"), .metal)
        XCTAssertEqual(fits("Chair"), .cloth)
        XCTAssertEqual(fits("Chair", 1), .metal)
    }

    /// Every setting has its place in one group of the panel, a short name and an explanation.
    func testEverySettingHasOnePlaceAndPlainWords() {
        let words = AnimeLook.settings.map { ($0.key, $0.title, $0.help) } + AnimeLook.tints.map { ($0.key, $0.title, $0.help) } + AnimeLook.switches.map { ($0.key, $0.title, $0.help) }
        XCTAssertEqual(AnimeLook.groups.flatMap(\.keys).sorted(), words.map(\.0).sorted())
        for (key, title, help) in words {
            XCTAssertFalse(title.isEmpty, key)
            XCTAssertTrue(help.count > 20 && help.hasSuffix("."), key)
        }
        for setting in AnimeLook.settings { XCTAssertLessThanOrEqual(setting.title.count, 15, "\(setting.key) has to fit beside its slider") }
        XCTAssertEqual(AnimeLook.settings.filter(\.meters).map(\.key).sorted(), ["contactSize", "fade", "foldSize", "speckleSize", "wearSize"])
        var look = AnimeLook(.leather)
        XCTAssertTrue(look.uses("wearSize"))
        look.wear = 0
        XCTAssertFalse(look.uses("wearSize"))
        for preset in AnimeLook.Preset.allCases { XCTAssertNoThrow(try AnimeLook(preset).validate(), preset.rawValue) }
    }

    func testSettingsCanBeTyped() throws {
        func setting(_ key: String) throws -> AnimeLook.Setting { try XCTUnwrap(AnimeLook.settings.first { $0.key == key }) }
        let wear = try setting("wearSize"), fade = try setting("fade"), edge = try setting("shadowEdge")
        for (text, meters) in [("0.3", 0.003), ("0,3 cm", 0.003), (" 3 mm ", 0.003), ("3mm", 0.003), ("0.5 m", 0.5), ("2 M", 2), ("0", 0.0001)] {
            XCTAssertEqual(try XCTUnwrap(wear.typed(text), text), meters, accuracy: 1e-12, text)
        }
        XCTAssertEqual(wear.shown(0.003), "0.3 cm")
        XCTAssertEqual(try XCTUnwrap(edge.typed("-52%")), -0.52, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(edge.typed("8")), 0.08, accuracy: 1e-12)
        XCTAssertEqual(edge.typed("300"), 1)
        XCTAssertEqual([fade.typed("12"), fade.typed("Never"), fade.typed("0")], [12, 0, 0])
        XCTAssertEqual([fade.shown(0), fade.shown(12)], ["Never", "12 m"])
        for text in ["", "abc", "nan", "3 kg", "never"] { XCTAssertNil(wear.typed(text), text) }
        for setting in AnimeLook.settings {
            for place in stride(from: 0.0, through: 1, by: 0.125) {
                let value = setting.value(at: place)
                XCTAssertTrue(setting.range.contains(value), "\(setting.key) \(value)")
                XCTAssertEqual(setting.position(value), place, accuracy: 1e-9, setting.key)
                let typed = try XCTUnwrap(setting.typed(setting.shown(value)), setting.key)
                XCTAssertEqual(typed, value, accuracy: setting.key == "fade" ? 0.051 : setting.meters ? 0.000051 : 0.0051, "\(setting.key) reads what it shows")
            }
        }
        XCTAssertGreaterThan(wear.position(0.003), 0.3, "Small sizes have room on the slider")
    }
}
