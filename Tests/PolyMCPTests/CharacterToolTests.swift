import PolyMetal
import XCTest
import PolyCore
@testable import PolyEvaluation
import PolyExchange
import simd
@testable import PolyMCP

/// A moving character in one call, the way an agent asks for it.
final class CharacterToolTests: XCTestCase {
    private let host = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty())
    private lazy var tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())

    @discardableResult
    private func call(_ tool: String, _ settings: String, fails: Bool = false, line: UInt = #line) async throws -> JSONValue {
        let given = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: Data(settings.utf8)).objectValue)
        let result = await tools.callTool(name: tool, arguments: given)
        XCTAssertEqual(result.isError, fails, "\(tool): \(result.content)", line: line)
        guard case .text(let text) = result.content.first else { throw PolyCoreError.invalidOperation("No reply") }
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    func testSkirtCanBeAddedInTheSameUndoStepWithoutHair() async throws {
        let before = await host.readSnapshot()
        try await call("character_add", #"{"name":"Mia","skirt":"wrong"}"#, fails: true)
        try await call("character_add", #"{"name":"Mia","detail":"medium","skirt":"layeredSkirt","moves":[]}"#)
        let dressed = await host.readSnapshot()
        XCTAssertEqual(dressed.objects.values.filter { $0.ruffle?.place == .waist }.count, 1)
        XCTAssertFalse(dressed.objects.values.contains { $0.hair != nil })
        _ = try await host.undo()
        let after = await host.readSnapshot()
        XCTAssertEqual(before.semanticHash(), after.semanticHash())
    }

    func testCreatingAMalletAndBothCarriesIsOneUndo() async throws {
        let before = await host.readSnapshot()
        try await call("character_add", #"{"mallet":"yes"}"#, fails: true)
        try await call("character_add", #"{"mallet":true,"detail":"lowPoly"}"#, fails: true)
        let result = try await call("character_add", #"{"name":"Alice","mallet":true,"moves":[]}"#)
        let scene = await host.readSnapshot()
        let prop = try XCTUnwrap(scene.objects.values.first { $0.name == "Alice Mallet" })
        XCTAssertEqual(result["malletID"]?.stringValue, prop.id.uuidString)
        XCTAssertEqual(scene.clips.values.map { $0.name }.sorted(), ["Alice Carry Walk", "Alice Shoulder Carry"])
        _ = try await host.undo()
        let after = await host.readSnapshot()
        XCTAssertEqual(after.semanticHash(), before.semanticHash())
    }

    func testCarryFitsThePropInBothLoopsAndLeavesOtherClipsAlone() async throws {
        try await call("character_add", #"{"name":"Alice","detail":"medium","moves":["idle"]}"#)
        try await call("object_add_primitive", #"{"kind":"cube","name":"Pole","size":[0.026,0.84,0.028],"translation":[2,0.42,0]}"#)
        let before = await host.readSnapshot()
        for extra in [#""carryObject":"Pole","moves":["walk"]"#, #""carryObject":"Missing","moves":["carryWalk"]"#, #""carryObject":"Alice","moves":["shoulderCarry"]"#] {
            try await call("character_moves", #"{"skeleton":"Alice Rig",\#(extra)}"#, fails: true)
        }
        let unchanged = await host.readSnapshot()
        XCTAssertEqual(unchanged.revision, before.revision)
        let reply = try await call("character_moves", #"{"skeleton":"Alice Rig","moves":["shoulderCarry","carryWalk","walk"],"carryObject":"Pole"}"#)
        let scene = await host.readSnapshot(), rig = try XCTUnwrap(scene.skeletons.values.first)
        let prop = try XCTUnwrap(scene.objects.values.first { $0.name == "Pole" })
        let right = try HumanBones(rig).right.hand
        let evaluator = SceneEvaluator()
        var grip: simd_double4x4?
        for clip in scene.clips.values {
            let carries = clip.name.contains("Carry")
            if carries {
                let contacts = try XCTUnwrap(reply["carry"]?["fingersTouching"]?[clip.name]?.intValue)
                XCTAssertGreaterThanOrEqual(contacts, 3)
            }
            for frame in [0, clip.endFrame / 2, clip.endFrame] {
                let packet = evaluator.evaluate(snapshot: scene, clipID: clip.id, frame: frame)
                XCTAssertFalse(packet.hasBlockingErrors)
                let world = try XCTUnwrap(packet.worldMatrices[prop.id])
                if carries {
                    let bone = try XCTUnwrap(packet.skeletons.first { $0.id == rig.id }?.jointWorldMatrices[right])
                    let local = bone.inverse * world
                    if let grip {
                        for i in 0..<4 { XCTAssertLessThan(simd_distance(local[i], grip[i]), 1e-6, clip.name) }
                    } else { grip = local }
                    XCTAssertGreaterThan(world.columns.3.y, 0.8)
                } else {
                    XCTAssertEqual(world, prop.transform.matrix, clip.name)
                }
            }
        }
        XCTAssertNotNil(grip)
        XCTAssertEqual(scene.clips.count, 4)
        _ = try await host.undo()
        let restored = await host.readSnapshot()
        XCTAssertEqual(restored.semanticHash(), before.semanticHash())
    }

    func testFacePresetIsEditableAndUndoableFromCreation() async throws {
        let before = await host.readSnapshot()
        for invalid in [#""facePreset":false"#, #""facePreset":"unknown""#, #""facePreset":"classic","faceStyle":"natural""#, #""facePreset":"gentle","detail":"lowPoly""#] {
            try await call("character_add", #"{"name":"Alice",\#(invalid)}"#, fails: true)
        }
        let reply = try await call("character_add", #"{"name":"Alice","facePreset":"resolute","detail":"medium","hair":"none","moves":[]}"#)
        XCTAssertEqual(reply["facePreset"]?.stringValue, "resolute")
        let scene = await host.readSnapshot()
        let alice = try XCTUnwrap(scene.objects.values.first { $0.name == "Alice" })
        XCTAssertEqual(alice.figure?.face, FaceShape.Preset.resolute.face)
        try await call("character_face", #"{"character":"Alice","browTilt":0.1}"#)
        let edited = await host.readSnapshot()
        var expected = FaceShape.Preset.resolute.face
        expected[.browTilt] = 0.1
        XCTAssertEqual(edited.objects[alice.id]?.figure?.face, expected)
        _ = try await host.undo()
        _ = try await host.undo()
        let restored = await host.readSnapshot()
        XCTAssertEqual(restored.semanticHash(), before.semanticHash())
    }

    func testPartialExpressionReportsItsStrengthAndSurvivesReshaping() async throws {
        try await call("character_add", #"{"name":"Alice","facePreset":"defiant","detail":"medium","hair":"none","moves":[]}"#)
        let smile = try await call("character_face", #"{"character":"Alice","look":"smirk","amount":0.48}"#)
        XCTAssertEqual(smile["look"]?.stringValue, "smirk")
        XCTAssertEqual(smile["amount"]?.doubleValue, 0.48)
        let before = await host.readSnapshot()
        let state = try await call("character_face", #"{"character":"Alice"}"#)
        XCTAssertEqual(state["look"]?.stringValue, "smirk")
        XCTAssertEqual(state["amount"]?.doubleValue, 0.48)
        XCTAssertEqual(state["preset"]?.stringValue, "defiant")
        try await call("character_face", #"{"character":"Alice","amount":0.7}"#, fails: true)
        let after = await host.readSnapshot()
        XCTAssertEqual(before.revision, after.revision)
        let edited = try await call("character_face", #"{"character":"Alice","eyeWidth":-0.5}"#)
        XCTAssertNil(edited["preset"]?.stringValue)
        XCTAssertEqual(edited["look"]?.stringValue, "smirk")
        XCTAssertEqual(edited["amount"]?.doubleValue, 0.48)
        let rest = try await call("character_face", #"{"character":"Alice","look":"calm"}"#)
        XCTAssertEqual(rest["look"]?.stringValue, "calm")
        XCTAssertEqual(rest["amount"]?.doubleValue, 0)
    }

    func testMissingPictureCannotSilentlyCreateAnUnfittedFigure() async throws {
        let before = await host.readSnapshot()
        try await call("character_add", #"{"name":"Figure","matchPose":true}"#, fails: true)
        try await call("character_add", #"{"name":"Figure","matchPose":"true"}"#, fails: true)
        try await call("character_add", #"{"name":"Figure","armMarks":{"leftWrist":[0.3,0.5]}}"#, fails: true)
        try await call("character_add", #"{"name":"Figure","matchPose":true,"armMarks":{"nose":[0.3,0.5]}}"#, fails: true)
        try await call("character_add", #"{"name":"Figure","matchPose":true,"armMarks":{"leftElbow":[1.2,0.5]}}"#, fails: true)
        try await call("character_add", #"{"name":"Figure","pictureHands":{"right":"hold"}}"#, fails: true)
        try await call("character_add", #"{"name":"Figure","matchPose":true,"pictureHands":{"side":"hip"}}"#, fails: true)
        try await call("character_add", #"{"name":"Figure","matchPose":true,"pictureHands":{"left":"wave"}}"#, fails: true)
        for key in ["Missing", "/tmp/illustration.png", UUID().uuidString] {
            try await call("character_add", #"{"name":"Figure","picture":"\#(key)"}"#, fails: true)
        }
        let after = await host.readSnapshot()
        XCTAssertEqual(after.semanticHash(), before.semanticHash())
        XCTAssertEqual(after.revision, before.revision)
    }

    func testAutomaticPlacementKeepsTheStarterCubeAndHonorsExplicitCoordinates() async throws {
        try await call("scene_new", #"{"template":"default"}"#)
        let before = await host.readSnapshot()
        let cube = try XCTUnwrap(before.objects.values.first { $0.name == "Cube" })
        let hero = try await call("character_add", #"{"name":"Hero","moves":["idle"]}"#)
        let place = try XCTUnwrap(hero["translation"]?.vec3Value)
        XCTAssertGreaterThan(abs(place.x), 1)
        XCTAssertEqual(place.y, 0)
        let pet = try await call("animal_add", #"{"name":"Scout","animal":"dog","moves":["idle"],"turnDegrees":90}"#)
        let petPlace = try XCTUnwrap(pet["translation"]?.vec3Value)
        // In the default camera the two additions stand on opposite sides,
        // at the same depth. A pet behind the cube is clear in 3D but invisible.
        XCTAssertLessThan(petPlace.x * place.x, 0)
        XCTAssertEqual(4 * petPlace.x + 6 * petPlace.z, 0, accuracy: 1e-8)
        XCTAssertGreaterThan(abs(petPlace.x), 1)
        let after = await host.readSnapshot()
        XCTAssertEqual(after.objects[cube.id], cube)
        XCTAssertEqual(after.objects.values.first { $0.name == "Hero" }?.transform.translation, place)
        XCTAssertEqual(after.objects.values.first { $0.name == "Scout" }?.transform.translation, petPlace)
        for _ in 0..<2 { _ = try await host.undo() }
        let undone = await host.readSnapshot()
        XCTAssertEqual(undone.semanticHash(), before.semanticHash())
        let exact = try await call("character_add", #"{"name":"Exact","translation":[0,0,0],"moves":[]}"#)
        XCTAssertEqual(exact["translation"]?.vec3Value, .zero)
    }

    func testAutomaticPlacementIgnoresHiddenMeshesAndFloors() {
        var scene = DocumentSnapshot.makeDefault()
        let id = scene.defaultInitialSelection.activeObjectID!
        scene.objects[id]?.viewportVisible = false
        XCTAssertEqual(MCPToolRegistry.figurePlace(in: scene, height: 1.5, turn: 0), .zero)
        scene.objects[id]?.viewportVisible = true
        scene.objects[id]?.transform.translation.y = -1
        XCTAssertEqual(MCPToolRegistry.figurePlace(in: scene, height: 1.5, turn: 0), .zero)
    }

    func testOneCallMakesACharacterThatMovesWell() async throws {
        let made = try await call("character_add", ##"{"name":"Mossy","build":"small","colors":{"top":"#3f7d4e"},"translation":[1,0,2],"turnDegrees":90,"style":"bouncy"}"##)
        XCTAssertEqual(made["skeleton"]?.stringValue, "Mossy Rig")
        XCTAssertEqual(made["clips"]?.arrayValue?.count, 5)
        let walk = try XCTUnwrap(made["clips"]?.arrayValue?.first { $0["move"]?.stringValue == "walk" }), pace = try XCTUnwrap(walk["metersPerSecond"]?.doubleValue)
        XCTAssertGreaterThan(pace, 0.3)
        let check = try await call("motion_check", #"{"skeleton":"Mossy","clips":["Mossy Walk"]}"#)
        XCTAssertEqual(check["ok"]?.boolValue, true)
        XCTAssertEqual(try XCTUnwrap(check["clips"]?.arrayValue?.first?["metersPerSecond"]?.doubleValue), pace, accuracy: 0.01)
        let wrong = try await call("motion_check", #"{"clips":["Mossy Walk"],"speed":3}"#)
        XCTAssertEqual(wrong["ok"]?.boolValue, false)
        let scene = await host.readSnapshot()
        let top = try XCTUnwrap(scene.materials.values.first { $0.name == "Mossy Top" }).baseColorFactor
        XCTAssertEqual(top.y, 0.205, accuracy: 0.005)
        _ = try await host.undo()
        let before = await host.readSnapshot()
        XCTAssertTrue(before.objects.isEmpty && before.skeletons.isEmpty && before.clips.isEmpty && before.materials.count == DocumentSnapshot.makeEmpty().materials.count, "one step back removes all of it")
    }

    func testAnAgentGivesACharacterAGun() async throws {
        try await call("character_add", #"{"name":"Hero","moves":["idle"]}"#)
        let before = await host.readSnapshot(), made = try await call("character_gun", #"{"skeleton":"Hero","gun":"pistol"}"#)
        XCTAssertEqual(made["gun"]?.stringValue, "Hero Pistol")
        XCTAssertEqual(made["pieces"]?["slide"]?.stringValue, "Hero Pistol Slide")
        XCTAssertEqual(made["clips"]?.arrayValue?.compactMap { $0["move"]?.stringValue }, ["pistolReady", "pistolAim", "pistolFire", "pistolReload", "pistolRun"])
        XCTAssertNotNil(made["clips"]?.arrayValue?.first { $0["move"]?.stringValue == "pistolFire" }?["hitFrame"]?.intValue)
        // The hero keeps its face, and still blinks by itself.
        let armed = await host.readSnapshot(), face = armed.objects.values.first { $0.name == "Hero" }?.kind.meshData, old = before.objects.values.first { $0.name == "Hero" }?.kind.meshData
        XCTAssertNotNil(face?.blinking)
        XCTAssertEqual(face?.blinking, old?.blinking)
        XCTAssertEqual(face?.shapeKeys.map(\.id), old?.shapeKeys.map(\.id))
        XCTAssertEqual(face?.faceControls.count, old?.faceControls.count)
        for wrong in [#"{"skeleton":"Hero","gun":"cannon"}"#, #"{"skeleton":"Hero"}"#, #"{"skeleton":"Hero","gun":"pistol","moves":["walk"],"replace":true}"#, #"{"skeleton":"Hero","gun":"pistol"}"#] {
            try await call("character_gun", wrong, fails: true)
        }
        _ = try await host.undo()
        let after = await host.readSnapshot()
        XCTAssertEqual(after.semanticHash(), before.semanticHash())
    }

    func testAnAgentDeletesACharacterWithItsBonesAndMoves() async throws {
        try await call("character_add", #"{"name":"Hero","moves":["walk","attack"]}"#)
        let whole = await host.readSnapshot()
        for settings in [#"{"object":"Hero"}"#, #"{"object":"Hero","keepChildren":true}"#] {
            let reply = try await call("object_delete", settings)
            XCTAssertEqual(reply["deletedSkeletons"]?.arrayValue?.compactMap(\.stringValue), ["Hero Rig"])
            XCTAssertEqual(reply["deletedClips"]?.arrayValue?.count, 2)
            let left = await host.readSnapshot()
            XCTAssertTrue(left.objects.isEmpty && left.skeletons.isEmpty && left.clips.isEmpty)
            _ = try await host.undo()
            let back = await host.readSnapshot()
            XCTAssertEqual(back.semanticHash(), whole.semanticHash())
        }
    }

    /// An agent places a figure, then moves, turns and resizes it. It keeps its shape and its moves, and a game gets it at the origin.
    func testAFigureKeepsItsMovesWhereverAnAgentPutsIt() async throws {
        try await call("character_add", #"{"name":"Hero","moves":["walk","attack"],"translation":[1,0,2],"turnDegrees":90}"#)
        let first = await host.readSnapshot(), id = try XCTUnwrap(first.objects.values.first { $0.name == "Hero" }).id
        func skin(_ scene: DocumentSnapshot, _ name: String, _ frame: Int) throws -> [SIMD3<Float>] {
            let packet = SceneEvaluator().evaluate(snapshot: scene, clipID: try XCTUnwrap(scene.clips.values.first { $0.name == name }).id, frame: frame, quality: .full)
            let mesh = try XCTUnwrap(packet.meshes[try XCTUnwrap(packet.instances.first { $0.objectID == id }).contentKey]).displayMesh
            return withExtendedLifetime(mesh) { mesh.vertices.map { [$0.position.x, $0.position.y, $0.position.z] } }
        }
        try await call("object_transform", #"{"object":"Hero","translation":[-3,1,5],"rotationDegrees":[0,200,0],"scale":1.5}"#)
        try await call("build_steps", #"{"label":"Step aside","steps":[{"op":"object.transform","id":"\#(id.uuidString)","translation":[-2,1,5]}]}"#)
        let moved = await host.readSnapshot()
        XCTAssertEqual(moved.objects[id]?.transform.translation, [-2, 1, 5])
        for name in ["Hero Walk", "Hero Attack"] { for frame in [0, 5, 12] {
            let a = try skin(moved, name, frame), b = try skin(first, name, frame)
            XCTAssertEqual(a.count, b.count)
            XCTAssertLessThan(zip(a, b).map { simd_distance($0, $1) }.max()!, 2e-5, "\(name) \(frame)")
        } }
        let check = try await call("motion_check", #"{"skeleton":"Hero"}"#)
        XCTAssertEqual(check["ok"]?.boolValue, true)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (engine, format) in [("godot", "glb"), ("unreal", "fbx")] {
            try await call("game_asset_export", #"{"objects":["Hero"],"engine":"\#(engine)","format":"\#(format)","outputDirectory":"\#(folder.path)","atOrigin":true,"allowLoss":\#(allLosses)}"#)
            let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first { $0.pathExtension == format })
            let packet = SceneEvaluator().evaluate(snapshot: try ExchangeRegistry.read(XCTUnwrap(ExchangeFormat(rawValue: format)), from: file).snapshot, clipID: nil, frame: 0, quality: .full)
            let part = try XCTUnwrap(packet.instances.first), mesh = try XCTUnwrap(packet.meshes[part.contentKey]).displayMesh
            let points = withExtendedLifetime(mesh) { mesh.vertices.map { part.worldMatrix.transformPoint([Double($0.position.x), Double($0.position.y), Double($0.position.z)]) } }
            XCTAssertEqual(points.map(\.y).min()!, 0, accuracy: 0.05, format)
            XCTAssertEqual(points.map(\.x).min()! + points.map(\.x).max()!, 0, accuracy: 0.4, format)
        }
        let second = try await call("object_duplicate", #"{"object":"Hero","linked":true,"offset":[2,0,0]}"#)
        XCTAssertEqual(second["skeleton"]?.stringValue, "Hero.001 Rig")
        XCTAssertEqual(second["clips"]?.arrayValue?.compactMap(\.stringValue), ["Hero.001 Attack", "Hero.001 Walk"])
        let checked = try await call("motion_check", #"{"skeleton":"Hero.001"}"#)
        XCTAssertEqual(checked["ok"]?.boolValue, true)
        for _ in 0..<3 { _ = try await host.undo() }
        let back = await host.readSnapshot()
        XCTAssertEqual(back.semanticHash(), first.semanticHash())
    }

    private var allLosses: String { "[" + ExchangeLossCode.allCases.map { "\"\($0.rawValue)\"" }.joined(separator: ",") + "]" }

    func testWeaponMovesTellWhereTheHandleGoesAndFlipsAreMeasured() async throws {
        let plain = try await call("character_add", #"{"name":"Hero","moves":["idle"]}"#)
        XCTAssertNil(plain["grip"]?.objectValue)
        let made = try await call("character_moves", #"{"skeleton":"Hero","moves":["swordSlash","backFlip"]}"#)
        XCTAssertEqual(made["clips"]?.arrayValue?.compactMap { $0["clip"]?.stringValue }, ["Hero Sword Slash", "Hero Back Flip"])
        XCTAssertEqual(made["grip"]?["bone"]?.stringValue, "Hand.R")
        let place = try XCTUnwrap(made["grip"]?["position"]?.vec3Value)
        XCTAssertLessThan(place.x, -0.3, "The right hand is on the figure's right.")
        let check = try await call("motion_check", #"{"skeleton":"Hero","clips":["Hero Back Flip"]}"#)
        XCTAssertEqual(check["ok"]?.boolValue, true)
        XCTAssertEqual(try XCTUnwrap(check["clips"]?.arrayValue?.first?["flight"]?["gravity"]?.doubleValue), 1, accuracy: 0.05)
    }

    func testBareLegsKeepTheirRigAndTaperBelowTheKnees() async throws {
        try await call("character_add", #"{"name":"Bad","bareLegs":true,"detail":"lowPoly"}"#, fails: true)
        try await call("character_add", #"{"name":"Bad","bareLegs":"yes","detail":"high"}"#, fails: true)
        try await call("character_add", #"{"name":"Alice","height":1.715,"head":0.10,"legs":0.59,"width":0.65,"detail":"high","bareLegs":true,"moves":["walk"]}"#)
        let scene = await host.readSnapshot()
        let mesh = try XCTUnwrap(scene.meshes.values.first)
        XCTAssertTrue(mesh.validate().isValid)
        let points = mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
        XCTAssertTrue(points.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
        let positions = Dictionary(uniqueKeysWithValues: zip(mesh.vertices.map(\.id), points))
        let corners = try mesh.corners.map { try XCTUnwrap(positions[$0.vertexID]) }
        let faces = mesh.faces
        // Slice the actual surface, even between horizontal rings of the cage.
        func section(_ y: Double) throws -> (width: Double, front: Double, back: Double) {
            var row = [SIMD3<Double>]()
            for face in faces {
                let start = Int(face.cornerStart), end = start + Int(face.cornerCount)
                var a = corners[end - 1]
                for b in corners[start..<end] {
                    if (a.y < y) != (b.y < y) {
                        let point = a + (b - a) * ((y - a.y) / (b.y - a.y))
                        if point.x > 0 { row.append(point) }
                    }
                    a = b
                }
            }
            let width = try XCTUnwrap(row.map(\.x).max()) - XCTUnwrap(row.map(\.x).min())
            return (width, try XCTUnwrap(row.map(\.z).max()), try XCTUnwrap(row.map(\.z).min()))
        }
        let thigh = try section(0.74), knee = try section(0.55), shin = try section(0.493)
        let calf = try section(0.39), ankle = try section(0.24)
        XCTAssertGreaterThan(thigh.width, knee.width)
        XCTAssertGreaterThan(knee.front, shin.front + 0.005)
        XCTAssertGreaterThan(calf.width, shin.width + 0.005)
        XCTAssertLessThan(calf.back, shin.back - 0.008)
        XCTAssertGreaterThan(calf.width, ankle.width + 0.015)
        let check = try await call("motion_check", #"{"skeleton":"Alice"}"#)
        XCTAssertEqual(check["ok"]?.boolValue, true)
    }

    func testADetailedCharacterTakesTheSameMoves() async throws {
        let made = try await call("character_add", ##"{"name":"Fine","build":"realistic","detail":"medium","moves":["walk","swordSlash"],"colors":{"eyes":"#3a6ea5","belt":"#7a1f1f"}}"##)
        XCTAssertGreaterThan(try XCTUnwrap(made["triangles"]?.intValue), 14_000)
        XCTAssertTrue(try XCTUnwrap(made["bones"]?.arrayValue).contains(.string("Thumb.L")))
        XCTAssertNotNil(made["grip"]?["position"])
        let check = try await call("motion_check", #"{"skeleton":"Fine"}"#)
        XCTAssertEqual(check["ok"]?.boolValue, true)
        try await call("character_add", #"{"name":"B","detail":"huge"}"#, fails: true)
    }

    func testMovesCanBeMadeAnewAndWrongSettingsChangeNothing() async throws {
        try await call("character_add", #"{"name":"Hero","moves":["idle"]}"#)
        try await call("character_moves", #"{"skeleton":"Hero Rig","moves":["walk","run"],"style":"heavy"}"#)
        let count = await host.readSnapshot().revision
        for (tool, settings) in [("character_add", #"{"name":"B","build":"giant"}"#), ("character_add", #"{"name":"B","height":"tall"}"#), ("character_add", #"{"name":"B","height":90}"#),
                                 ("character_add", ##"{"name":"B","colors":{"top":"green"}}"##), ("character_add", ##"{"name":"B","colors":{"hat":"#ffffff"}}"##), ("character_moves", #"{"skeleton":"Hero","moves":["unknown-dance-step"]}"#),
                                 ("character_moves", #"{"skeleton":"Hero","moves":[]}"#), ("character_moves", #"{"skeleton":"Hero","moves":["walk"]}"#), ("character_moves", #"{"skeleton":"Nobody"}"#), ("motion_check", #"{"clips":["Fly"]}"#)] {
            try await call(tool, settings, fails: true)
        }
        let after = await host.readSnapshot().revision
        XCTAssertEqual(after, count)
        try await call("character_moves", #"{"skeleton":"Hero","moves":["walk"],"replace":true}"#)

        try await call("character_moves", #"{"skeleton":"Hero","moves":["dance"]}"#)
        let dancing = await host.readSnapshot()
        XCTAssertTrue(dancing.clips.values.contains { $0.name == "Hero Dance" })

        // A second hero gets a name and moves of its own, and the first stays as it is.
        let first = await host.readSnapshot()
        let made = try await call("character_add", #"{"name":"Hero","moves":["idle","walk"]}"#)
        XCTAssertEqual(made["object"]?.stringValue, "Hero 2")
        let both = await host.readSnapshot()
        XCTAssertEqual(Set(both.clips.values.map(\.name)).subtracting(first.clips.values.map(\.name)), ["Hero 2 Idle", "Hero 2 Walk"])
        XCTAssertEqual(both.clips.count, first.clips.count + 2)
        XCTAssertEqual(both.skeletons.count, 2)
        for (id, clip) in first.clips { XCTAssertEqual(both.clips[id], clip) }
        for (id, rig) in first.skeletons { XCTAssertEqual(both.skeletons[id], rig) }
        for (id, object) in first.objects { XCTAssertEqual(both.objects[id], object) }
    }
}

// The Studio panel creates NewFigure directly. Exercise that path and MCP's normal tools_run dispatcher.
extension CharacterToolTests {
    func testStudioReportsAndEnforcesNaturalSettings() async throws {
        let scene = await host.readSnapshot()
        var recipe = StudioCharacter(.theo)
        recipe.wearsHair = false
        let graph = try recipe.make(in: scene, animated: false)
        _ = try await host.applyCommand(graph.command)
        let info = try await studio("inspect", ["character": .string("Theo")])
        let face = try XCTUnwrap(info["state"]?["face"])
        XCTAssertEqual(face["style"], .string("natural"))
        XCTAssertEqual(face["supportedSettings"]?.arrayValue?.count, 15)
        let before = await host.readSnapshot()
        try await studio("review", ["character": .string("Theo"), "face": .object(["lashes": .double(0.5)])], fails: true)
        let after = await host.readSnapshot()
        XCTAssertEqual(before.semanticHash(), after.semanticHash())
    }

    @discardableResult
    private func studio(_ action: String, _ settings: [String: JSONValue] = [:], fails: Bool = false, line: UInt = #line) async throws -> JSONValue {
        let result = await tools.serve("tools_run", ["tool": .string("character_studio_" + action), "settings": .object(settings)])
        XCTAssertEqual(result.isError, fails, "\(action): \(result.content)", line: line)
        guard case .text(let text)? = result.content.first else { throw PolyCoreError.invalidOperation("No Studio reply") }
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    func testStudioMeasuresPlacedMeshAndRigWithoutFigureSettings() async throws {
        let start = await host.readSnapshot(), id = ObjectID()
        let made = try NewFigure.add(CharacterBody(.realistic), name: "Ada", objectID: id, at: [2, 1, -3], turn: 37,
                                     moves: .init(moves: [.idle]), hair: nil, to: start)
        _ = try await host.applyCommand(made.command)
        try await call("object_transform", #"{"object":"Ada","translation":[-4,0.3,1],"scale":[1.2,1.4,0.9]}"#)
        let scene = await host.readSnapshot(), history = await host.readHistorySummary()
        let object = try XCTUnwrap(scene.objects[id]), data = try XCTUnwrap(object.kind.meshData)
        XCTAssertNil(object.figure)
        let mesh = try XCTUnwrap(scene.meshes[data.meshID]), rig = try XCTUnwrap(scene.skeletons[made.skeletonID])
        let all = try await studio("inspect")
        XCTAssertEqual(all["characters"]?.arrayValue?.compactMap { $0["characterID"]?.stringValue }, [id.uuidString])
        let info = try await studio("inspect", ["character": .string(rig.id.uuidString)])
        XCTAssertEqual(info["clips"]?.arrayValue?.first?["name"]?.stringValue, "Ada Idle")
        XCTAssertEqual(info["bones"]?.intValue, rig.joints.count)
        let measures = try XCTUnwrap(info["state"]?["measurements"])
        XCTAssertEqual(measures["vertices"]?.intValue, mesh.vertexCount)
        XCTAssertEqual(measures["weightedVertices"]?.intValue, mesh.vertexCount)
        let points = mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
        let bounds = BoundingBox3d(points: points)
        XCTAssertEqual(try XCTUnwrap(measures["height"]?.doubleValue), bounds.extents.y * 1.4, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(measures["span"]?.doubleValue), bounds.extents.x * 1.2, accuracy: 1e-8)
        let bones = try HumanBones(rig), rest = rig.restWorldMatrices()
        let position = scene.worldMatrix(objectID: id) * (try XCTUnwrap(rig.carrier)).inverse.matrix
        func point(_ joint: JointID) throws -> SIMD3<Double> {
            position.transformPoint(try XCTUnwrap(rest[joint]).transformPoint(.zero))
        }
        let a = try point(bones.right.thigh), b = try point(bones.right.shin), c = try point(bones.right.foot)
        let leg = try XCTUnwrap(measures["right"]?["legLength"]?.doubleValue)
        XCTAssertEqual(leg, simd_distance(a, b) + simd_distance(b, c), accuracy: 1e-8)
        XCTAssertLessThan(simd_distance(try XCTUnwrap(measures["right"]?["knee"]?.vec3Value), b), 1e-8)
        let current = await host.readSnapshot(), after = await host.readHistorySummary()
        XCTAssertEqual(current.revision, scene.revision)
        XCTAssertEqual(after, history)
    }

    func testStudioReviewMatchesAppliedFaceHeightAndMorphAndUndoesTogether() async throws {
        let created = try await call("character_add", #"{"name":"Ada","detail":"medium","facePreset":"gentle","hair":"none","moves":["idle"]}"#)
        let id = try XCTUnwrap(created["objectID"]?.stringValue)
        let before = await host.readSnapshot(), history = await host.readHistorySummary()
        let review = try await studio("review", [
            "character": .string("Ada Rig"), "heightMeters": .double(1.92),
            "face": .object(["eyeTilt": .double(0.65), "look": .string("smirk"), "amount": .double(0.45)]),
            "weights": .object(["jawOpen": .double(0.2)])
        ])
        let checkpoint = try XCTUnwrap(review["checkpoint"])
        XCTAssertEqual(review["applied"], .bool(false))
        XCTAssertEqual(review["characterID"], .string(id))
        XCTAssertEqual(review["semanticHash"]?.stringValue, before.comparisonHash())
        XCTAssertEqual(try XCTUnwrap(review["after"]?["measurements"]?["height"]?.doubleValue), 1.92, accuracy: 1e-8)
        XCTAssertEqual(review["after"]?["face"]?["settings"]?["eyeTilt"]?.doubleValue, 0.65)
        XCTAssertEqual(review["after"]?["face"]?["amount"]?.doubleValue, 0.45)
        for input in [["checkpoint": checkpoint], ["checkpoint": checkpoint, "accept": .bool(false)],
                      ["checkpoint": checkpoint, "accept": .string("true")],
                      ["checkpoint": checkpoint, "accept": .bool(true), "heightMeters": .double(2)],
                      ["checkpoint": .string("unreviewed"), "accept": .bool(true)]] {
            try await studio("apply", input, fails: true)
        }
        let unchanged = await host.readSnapshot(), steps = await host.readHistorySummary()
        XCTAssertEqual(unchanged.semanticHash(), before.semanticHash())
        XCTAssertEqual(unchanged.revision, before.revision)
        XCTAssertEqual(steps, history)

        let accepted: [String: JSONValue] = ["checkpoint": checkpoint, "accept": .bool(true)]
        let done = try await studio("apply", accepted)
        XCTAssertEqual(done["applied"], .bool(true))
        try await studio("apply", accepted, fails: true)
        let inspected = try await studio("inspect", ["character": .string(id)])
        XCTAssertEqual(inspected["state"], review["after"])
        let after = await host.readSnapshot(), applied = await host.readHistorySummary()
        XCTAssertEqual(applied.undoCount, history.undoCount + 1)
        XCTAssertEqual(done["semanticHash"]?.stringValue, after.comparisonHash())
        XCTAssertEqual(after.skeletons, before.skeletons)
        XCTAssertEqual(after.clips, before.clips)
        let objectID = try XCTUnwrap(ObjectID(uuidString: id))
        let data = try XCTUnwrap(after.objects[objectID]?.kind.meshData)
        XCTAssertEqual(data.skinBinding, before.objects[objectID]?.kind.meshData?.skinBinding)
        XCTAssertEqual(data.shapeKeys.first { $0.name == "jawOpen" }?.weight, 0.2)
        XCTAssertNotEqual(after.meshes[data.meshID]?.contentHashHex, before.meshes[data.meshID]?.contentHashHex)
        _ = try await host.undo()
        let restored = await host.readSnapshot()
        XCTAssertEqual(restored.semanticHash(), before.semanticHash())
    }

    func testStudioCheckpointsAreScopedAndRejectChangedDocuments() async throws {
        try await call("character_add", #"{"name":"Ada","moves":["idle"]}"#)
        func proposed(_ height: Double) async throws -> [String: JSONValue] {
            let proposal = try await studio("review", ["character": .string("Ada"), "heightMeters": .double(height)])
            return ["checkpoint": try XCTUnwrap(proposal["checkpoint"]), "accept": .bool(true)]
        }
        let first = try await proposed(1.8), latest = try await proposed(1.9)
        let other = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let foreign = await other.serve("character_studio_apply", latest)
        XCTAssertTrue(foreign.isError)
        try await studio("apply", first, fails: true)
        try await call("object_transform", #"{"object":"Ada","translation":[1,0,0]}"#)
        let moved = await host.readSnapshot()
        let stale = try await studio("apply", latest, fails: true)
        XCTAssertEqual(stale["code"]?.stringValue, "DOCUMENT_CHANGED")
        let after = await host.readSnapshot()
        XCTAssertEqual(after.semanticHash(), moved.semanticHash())

        let fresh = try await proposed(1.8)
        var replaced = moved
        replaced.documentID = DocumentID()
        try await host.replaceDocument(snapshot: replaced, selection: .init(), fileURL: nil)
        let wrongProject = try await studio("apply", fresh, fails: true)
        XCTAssertEqual(wrongProject["code"]?.stringValue, "DOCUMENT_CHANGED")
        let sameRevision = try await proposed(1.9)
        replaced.name = "Different content at this revision"
        try await host.replaceDocument(snapshot: replaced, selection: .init(), fileURL: nil)
        try await studio("apply", sameRevision, fails: true)
        let final = await host.readHistorySummary()
        XCTAssertFalse(final.canUndo)
    }

    func testStudioEnforcesLocksReadOnlyAndSettings() async throws {
        XCTAssertEqual(MCPToolGuide.search("character studio").first?.name, "character_studio_inspect")
        XCTAssertTrue(MCPToolGuide.onlyLooks("character_studio_inspect"))
        XCTAssertTrue(MCPToolGuide.onlyLooks("character_studio_review"))
        XCTAssertFalse(MCPToolGuide.onlyLooks("character_studio_apply", ["accept": .bool(true)]))
        let scripts = Set(MCPScriptTools.schemas.map(\.name))
        XCTAssertTrue(scripts.contains("character_studio_inspect"))
        XCTAssertTrue(scripts.isDisjoint(with: ["character_studio_review", "character_studio_review_add", "character_studio_apply"]))
        try await call("character_add", #"{"name":"Ada","moves":["idle"]}"#)
        let scene = await host.readSnapshot()
        let target: [String: JSONValue] = ["character": .string("Ada"), "heightMeters": .double(1.78)]
        let invalid: [[String: JSONValue]] = [
            ["character": .string("missing")], ["heightMeters": .double(99)], ["heightMeters": .string("tall")],
            ["weights": .object(["jawOpen": .double(3)])], ["weights": .object(["unknown": .double(0.2)])],
            ["face": .object(["character": .string("Other")])], ["face": .object(["eyeTiltt": .double(0.3)])],
            ["face": .object(["jaw": .double(0.3)])]
        ]
        for extra in invalid { try await studio("review", target.merging(extra) { $1 }, fails: true) }
        let unchanged = await host.readSnapshot()
        XCTAssertEqual(unchanged.revision, scene.revision)
        let wanted = try await studio("review", target)
        let accepted: [String: JSONValue] = ["checkpoint": try XCTUnwrap(wanted["checkpoint"]), "accept": .bool(true)]
        let stopped = ServedCall(), registry = tools
        stopped.giveUp(stops: true)
        let cancelled = await ServedCall.$current.withValue(stopped) {
            await registry.serve("character_studio_apply", accepted)
        }
        XCTAssertTrue(cancelled.isError)
        let still = await host.readSnapshot()
        XCTAssertEqual(still.revision, scene.revision)
        for readOnly in [true, false] {
            try await host.replaceDocument(snapshot: scene, selection: .init(), fileURL: nil)
            let proposal = try await studio("review", target)
            var protected = scene
            if readOnly { protected.isReadOnly = true } else { protected.collections[scene.rootCollectionID]?.locked = true }
            try await host.replaceDocument(snapshot: protected, selection: .init(), fileURL: nil)
            try await studio("inspect", ["character": .string("Ada")])
            try await studio("review", target, fails: true)
            try await studio("apply", ["checkpoint": try XCTUnwrap(proposal["checkpoint"]), "accept": .bool(true)], fails: true)
            let history = await host.readHistorySummary()
            XCTAssertFalse(history.canUndo)
        }
    }
}

extension CharacterToolTests {
    func testStudioDraftFileReviewAndInsertion() async throws {
        let start = await host.readSnapshot()
        let preset = try await studio("recipe", ["preset": .string("Theo")])
        let draft = try await studio("recipe", [
            "recipe": try XCTUnwrap(preset["recipe"]),
            "changes": .object(["name": .string("Aster"), "height": .double(1.86), "motion": .string("wave"),
                                "wearsHair": .bool(false), "smile": .double(0.42), "eyes": .array([.double(0.2), .double(0.3), .double(0.4)])])
        ])
        let recipe = try XCTUnwrap(draft["recipe"])
        let path = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".mpcharacter")
        defer { try? FileManager.default.removeItem(at: path) }
        try await studio("save", ["recipe": recipe, "outputPath": .string(path.path)])
        var expected = StudioCharacter(.theo)
        expected.name = "Aster"; expected.height = 1.86; expected.motion = .wave
        expected.wearsHair = false; expected.smile = 0.42; expected.eyes = [0.2, 0.3, 0.4]
        XCTAssertEqual(try Data(contentsOf: path), try expected.encoded())
        try await studio("save", ["recipe": try XCTUnwrap(preset["recipe"]), "outputPath": .string(path.path)], fails: true)
        let opened = try await studio("open", ["inputPath": .string(path.path)])
        XCTAssertEqual(opened["recipe"], recipe)
        let args: [String: JSONValue] = ["recipe": recipe, "translation": .from(SIMD3<Double>(2, 0, -1))]
        try await studio("add", args, fails: true)
        try await studio("edit", ["character": .string("Aster")], fails: true)
        let added = try await studio("review_add", args)
        let token = try XCTUnwrap(added["checkpoint"])
        try await studio("apply", ["checkpoint": token, "accept": .bool(false)], fails: true)
        let unchanged = await host.readSnapshot()
        XCTAssertEqual(start.semanticHash(), unchanged.semanticHash())
        let accepted: [String: JSONValue] = ["checkpoint": token, "accept": .bool(true)]
        let result = try await studio("apply", accepted)
        try await studio("apply", accepted, fails: true)
        XCTAssertEqual(result["characterID"], added["characterID"])
        let inspected = try await studio("inspect", ["character": .string("Aster")])
        XCTAssertEqual(added["after"], inspected["state"])
        let scene = await host.readSnapshot()
        XCTAssertEqual(scene.clips.values.map(\.name).sorted(), ["Aster Idle", "Aster Wave"])
        XCTAssertEqual(scene.skeletons.values.first?.joints.count, 57)
        let history = await host.readHistorySummary()
        XCTAssertEqual(history.undoCount, 1)
        _ = try await host.undo()
        let undone = await host.readSnapshot()
        XCTAssertEqual(start.semanticHash(), undone.semanticHash())
    }

    func testStudioPortraitAdditionRejectsUnsupportedAndLockedMeshesAcrossHosts() async throws {
        let live = try XCTUnwrap(MCPToolRegistry.studioSchemas.first { $0.name == "character_studio_review_add" })
        let copy = try XCTUnwrap(MCPScriptTools.schemas.first { $0.name == "character_studio_add" })
        XCTAssertEqual(live.inputSchema, copy.inputSchema)
        XCTAssertEqual(live.inputSchema["properties"]?["portrait"]?["type"], .string("string"))
        let script = MCPScriptTools(folder: nil, isConfined: true)
        let preset = try await studio("recipe", ["preset": .string("Theo")])
        let recipe = try XCTUnwrap(preset["recipe"])
        try await call("object_add_primitive", #"{"kind":"cube","name":"Head II"}"#)
        let original = await host.readSnapshot()
        let mesh = try XCTUnwrap(original.objects.values.first { $0.name == "Head II" })
        for locked in [false, true] {
            var base = original
            base.objects[mesh.id]?.locked = locked
            try await host.replaceDocument(snapshot: base, selection: .init(), fileURL: nil)
            let bad: [[String: JSONValue]] = [
                [:], ["portrait": .string("Missing")], ["portrait": .string(mesh.id.uuidString)],
                ["portrait": .bool(false), "recipe": recipe],
                ["portrait": .string(mesh.name), "recipe": recipe]
            ]
            for args in bad {
                try await studio("review_add", args, fails: true)
                let plan = try script.prepare("character_studio_add", settings: JSONEncoder().encode(args))
                XCTAssertTrue(plan.folders.isEmpty)
                XCTAssertThrowsError(try script.run("character_studio_add", settings: plan.settings,
                                                    scene: base, selection: .init(), cancelled: { false }))
            }
            let after = await host.readSnapshot()
            XCTAssertEqual(after.semanticHash(), base.semanticHash())
            let history = await host.readHistorySummary()
            XCTAssertFalse(history.canUndo)
        }
    }

    func testStudioReviewCapturesTheAppearanceCheckedAtApply() throws {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.materials.keys.first)
        scene.materials[id]?.transmissionFactor = 0.7
        let material = try XCTUnwrap(scene.materials[id])
        let review = MCPToolRegistry.StudioReview(scene: scene, character: nil, command: .updateMaterial(material: material))
        XCTAssertEqual(review.hash, scene.comparisonHash())
        scene.materials[id]?.transmissionFactor = 0.4
        XCTAssertNotEqual(review.hash, scene.comparisonHash())
    }

    func testStudioPhotoFitDiscoversRenamedHeadsAndRequiresPairedScenePicturesAcrossHosts() async throws {
        let live = try XCTUnwrap(MCPToolRegistry.studioSchemas.first { $0.name == "character_studio_review" })
        let copy = try XCTUnwrap(MCPScriptTools.schemas.first { $0.name == "character_studio_edit" })
        XCTAssertEqual(live.inputSchema, copy.inputSchema)
        let script = MCPScriptTools(folder: nil, isConfined: true)
        XCTAssertThrowsError(try script.prepare("scene_reference_picture",
                                               settings: Data(#"{"action":"add","path":"/unapproved/face.png"}"#.utf8)))

        // The visible name alone must not claim a prop. Recognize a renamed
        // study by its controls even without the private starter package.
        try await call("object_add_primitive", #"{"kind":"cube","name":"Head II"}"#)
        let empty = try await studio("inspect")
        XCTAssertEqual(empty["portraits"], .array([]))
        var scene = await host.readSnapshot()
        let id = try XCTUnwrap(scene.objectOrder.first { scene.objects[$0]?.name == "Head II" })
        var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        let signed = ["Skull depth", "Crown", "Temple width", "Cheek plane", "Jaw width", "Chin projection",
                      "Chin breadth", "Lower face length", "Nose projection", "Bridge arch", "Alar width",
                      "Brow ridge", "Eye spacing", "Eye size", "Lid opening", "Eye tilt", "Orbital depth",
                      "Mouth width", "Lip fullness", "Nasal length", "Malar volume", "Neck width", "Photo contours"]
        let extra = ["Brow contour", "Orbital shape", "Cheeks and folds", "Alar structure", "Lip contour",
                     "Jaw and pinna", "Profile relief", "Nose planes", "Ear anatomy", "Lid softness",
                     "Nostril rims", "Inner ear folds", "Cheekbone arc", "Midface volume", "Mouth surround",
                     "Lip anatomy", "Dental character", "Skin transitions", "Skin relief", "Lower lid roll",
                     "Cheek compression lines", "Helix span"]
        data.shapeKeys = signed.map { ShapeKey(name: $0, range: -1...1) } + extra.map { ShapeKey(name: $0) }
        let ids = StudioPhotoFit.ids(id)
        for (i, key) in ids.enumerated() {
            data.shapeKeys.append(ShapeKey(id: key, name: StudioPhotoFit.names[i], weight: 0.25 * Double(i)))
        }
        scene.objects[id]?.name = "Renamed"
        scene.objects[id]?.kind = .mesh(data)
        try await host.replaceDocument(snapshot: scene, selection: .init(), fileURL: nil)
        let listed = try await studio("inspect")
        XCTAssertEqual(listed["portraits"]?.arrayValue?.first?["portraitID"], .string(id.uuidString))
        let fit = try await studio("inspect", ["character": .string("Renamed")])
        let keys = try XCTUnwrap(fit["state"]?["face"]?["photoFit"]?.arrayValue)
        XCTAssertEqual(keys.compactMap { $0["id"]?.stringValue }, ids.map(\.uuidString))
        XCTAssertEqual(keys.compactMap { $0["weight"]?.doubleValue }, [0, 0.25, 0.5, 0.75])
        let pair: [String: JSONValue] = ["character": .string(id.uuidString), "frontPhoto": .string("Front"),
                                          "profilePhoto": .string("Side")]
        var partial = pair
        partial.removeValue(forKey: "profilePhoto")
        var mixed = pair
        mixed["age"] = .double(0.25)
        for bad in [partial, mixed, pair] {
            try await studio("review", bad, fails: true)
            let plan = try script.prepare("character_studio_edit", settings: JSONEncoder().encode(bad))
            XCTAssertTrue(plan.folders.isEmpty)
            XCTAssertThrowsError(try script.run("character_studio_edit", settings: plan.settings,
                                                scene: scene, selection: .init(), cancelled: { false }))
        }
        let after = await host.readSnapshot()
        XCTAssertEqual(after.semanticHash(), scene.semanticHash())
        let history = await host.readHistorySummary()
        XCTAssertFalse(history.canUndo)

        data.shapeKeys.removeLast()
        scene.objects[id]?.kind = .mesh(data)
        scene.objects[id]?.locked = true
        try await host.replaceDocument(snapshot: scene, selection: .init(), fileURL: nil)
        let conflict = try await studio("inspect", ["character": .string(id.uuidString)])
        XCTAssertEqual(conflict["locked"], .bool(true))
        XCTAssertNil(conflict["state"]?["face"]?["photoFit"])
        XCTAssertEqual(conflict["state"]?["shapeKeys"]?.arrayValue?.count, data.shapeKeys.count)
        try await studio("review", pair, fails: true)
    }

    func testStudioFittedPortraitControlsRequireAnAttachedHeadOnBothHosts() async throws {
        let live = try XCTUnwrap(MCPToolRegistry.studioSchemas.first { $0.name == "character_studio_review" })
        let copy = try XCTUnwrap(MCPScriptTools.schemas.first { $0.name == "character_studio_edit" })
        XCTAssertEqual(live.inputSchema, copy.inputSchema)
        let controls = try XCTUnwrap(live.inputSchema["properties"]?["portrait"]?["properties"]?.objectValue)
        XCTAssertEqual(Set(controls.keys), ["shoulders", "chest", "waist", "hips", "age", "skinTone"])
        for slider in controls.values {
            XCTAssertEqual(slider["minimum"]?.doubleValue, -1)
            XCTAssertEqual(slider["maximum"]?.doubleValue, 1)
        }

        // A human with the right display name must never be mistaken for the bound study.
        let actor = StudioCharacter.portraitBody
        let made = try actor.make(animated: false)
        try await host.replaceDocument(snapshot: made.scene, selection: .init(), fileURL: nil)
        let target: JSONValue = .string(made.bodyID.uuidString)
        let inspected = try await studio("inspect", ["character": target])
        XCTAssertNil(inspected["state"]?["portrait"])
        XCTAssertNil(inspected["state"]?["portraitID"])
        let script = MCPScriptTools(folder: nil, isConfined: true)
        let invalid: [JSONValue] = [
            .object([:]), .object(["waist": .double(-0.25)]), .object(["age": .double(0.4)]),
            .object(["age": .double(0.4), "hip": .double(-0.25)]), .object(["skinTone": .double(1.01)]),
            .object(["chest": .bool(true)])
        ]
        for patch in invalid {
            let settings: [String: JSONValue] = ["character": target, "portrait": patch, "heightMeters": .double(1.93)]
            try await studio("review", settings, fails: true)
            let plan = try script.prepare("character_studio_edit", settings: JSONEncoder().encode(settings))
            XCTAssertThrowsError(try script.run("character_studio_edit", settings: plan.settings,
                                                scene: made.scene, selection: .init(), cancelled: { false }))
        }
        let after = await host.readSnapshot()
        XCTAssertEqual(after.semanticHash(), made.scene.semanticHash())
        let history = await host.readHistorySummary()
        XCTAssertFalse(history.canUndo)
        let heightOnly = try await studio("review", ["character": target, "heightMeters": .double(1.93)])
        XCTAssertEqual(try XCTUnwrap(heightOnly["after"]?["measurements"]?["height"]?.doubleValue), 1.93, accuracy: 1e-8)
    }

    func testStudioPerformanceRequiresTheFittedTakeAcrossHosts() async throws {
        let live = try XCTUnwrap(MCPToolRegistry.studioSchemas.first { $0.name == "character_studio_review" })
        let copy = try XCTUnwrap(MCPScriptTools.schemas.first { $0.name == "character_studio_edit" })
        let field = try XCTUnwrap(live.inputSchema["properties"]?["performance"])
        XCTAssertEqual(field, copy.inputSchema["properties"]?["performance"])
        let controls = try XCTUnwrap(field["properties"]?.objectValue)
        XCTAssertEqual(Set(controls.keys), ["glance", "blink", "smile", "breath", "speech"])
        XCTAssertEqual(controls["speech"]?["type"]?.stringValue, "string")
        for (name, slider) in controls where name != "speech" {
            XCTAssertEqual(slider["minimum"]?.doubleValue, name == "glance" ? -1 : 0)
            XCTAssertEqual(slider["maximum"]?.doubleValue, 1)
        }

        // A walking carrier with no attached study must keep its original take.
        let made = try StudioCharacter.portraitBody.make(animated: true)
        try await host.replaceDocument(snapshot: made.scene, selection: .init(), fileURL: nil)
        let target: JSONValue = .string(made.bodyID.uuidString)
        let inspected = try await studio("inspect", ["character": target])
        XCTAssertNil(inspected["state"]?["performanceClipID"])
        let settings: [String: JSONValue] = ["character": target, "performance": .object([
            "glance": .double(0.625), "blink": .int(1), "breath": .double(0.75),
            "smile": .double(0.875), "speech": .string(SpeechCues.example)
        ])]
        try await studio("review", settings, fails: true)
        let script = MCPScriptTools(folder: nil, isConfined: true)
        let plan = try script.prepare("character_studio_edit", settings: JSONEncoder().encode(settings))
        XCTAssertThrowsError(try script.run("character_studio_edit", settings: plan.settings,
                                            scene: made.scene, selection: .init(), cancelled: { false }))
        let after = await host.readSnapshot()
        XCTAssertEqual(after.semanticHash(), made.scene.semanticHash())
        let history = await host.readHistorySummary()
        XCTAssertFalse(history.canUndo)
    }

    func testStudioFilmNeedsSceneLightingAndFittedHeadAcrossHosts() async throws {
        let live = try XCTUnwrap(MCPToolRegistry.allSchemas.first { $0.name == "render_frame" })
        let copy = try XCTUnwrap(MCPScriptTools.schemas.first { $0.name == "render_frame" })
        let mode = try XCTUnwrap(live.inputSchema["properties"]?["portraitMode"])
        XCTAssertEqual(mode, copy.inputSchema["properties"]?["portraitMode"])
        XCTAssertEqual(mode["enum"]?.arrayValue?.compactMap(\.stringValue), ["bare", "clay", "bareClay", "film", "traced"])

        // Give the carrier a real camera and take, but no attached Head II.
        let made = try StudioCharacter.portraitBody.make(animated: true)
        var scene = made.scene
        let root = scene.rootCollectionID
        let camera = SceneObject(name: "Test portrait", collectionID: root, childOrder: scene.objectOrder.count,
                                 kind: .camera(.init(projection: .perspective(focalLengthMM: 100))))
        scene.objects[camera.id] = camera
        scene.objectOrder.append(camera.id)
        scene.collections[root]?.objectIDs.append(camera.id)
        let take = try XCTUnwrap(scene.clips.keys.first)
        try await host.replaceDocument(snapshot: scene, selection: .init(), fileURL: nil)
        let base: [String: JSONValue] = [
            "portraitCharacter": .string(made.bodyID.uuidString), "portraitMode": .string("film"),
            "camera": .string(camera.id.uuidString), "clip": .string(take.uuidString)
        ]
        var traced = base
        traced["portraitMode"] = .string("traced")
        let conflicts: [[String: JSONValue]] = [
            ["engine": .string("raster")], ["shadingMode": .string("solid")],
            ["spp": .int(1)], ["denoise": .bool(false)], ["portraitFinish": .string("agx")],
            ["viewLight": .string("gallery")], ["width": .int(640)], ["height": .int(480)],
            ["samples": .int(4)], ["transparent": .bool(true)], ["estimateOnly": .bool(true)],
            ["region": .array([.double(0), .double(0), .double(1), .double(1)])]
        ]
        for patch in conflicts {
            let options = traced.merging(patch) { _, value in value }
            XCTAssertThrowsError(try tools.portraitInspection(options, in: scene)) { error in
                XCTAssertTrue((error as? MCPToolError)?.message.contains("Traced") == true, String(describing: error))
            }
        }
        XCTAssertThrowsError(try tools.portraitInspection(traced, in: scene)) { error in
            XCTAssertTrue((error as? MCPToolError)?.message.contains("Head II") == true)
        }
        let invalid: [([String: JSONValue], String)] = [
            (["engine": .string("pathtracer")], "sceneLit"),
            (["shadingMode": .string("materialPreview")], "sceneLit"),
            (["viewLight": .string("gallery")], "sceneLit"),
            (["portraitLighting": .string("studio")], "sceneLit"),
            (["portraitFinish": .string("oidn")], "sceneLit"),
            (["camera": .string(made.bodyID.uuidString)], "explicit camera"),
            (["clip": .string("")], "explicit camera"),
            ([:], "Head II")
        ]
        for (patch, reason) in invalid {
            let settings = base.merging(patch) { _, value in value }
            XCTAssertThrowsError(try tools.portraitInspection(settings, in: scene)) { error in
                XCTAssertTrue((error as? MCPToolError)?.message.contains(reason) == true, String(describing: error))
            }
        }
        let result = await tools.callTool(name: "render_frame", arguments: base)
        XCTAssertTrue(result.isError)
        let script = MCPScriptTools(folder: nil, isConfined: true)
        let plan = try script.prepare("render_frame", settings: JSONEncoder().encode(base))
        XCTAssertThrowsError(try script.run("render_frame", settings: plan.settings,
                                            scene: scene, selection: .init(), cancelled: { false }))
        let after = await host.readSnapshot()
        XCTAssertEqual(after.semanticHash(), scene.semanticHash())
        let history = await host.readHistorySummary()
        XCTAssertFalse(history.canUndo)
    }

    func testStudioGroomRequiresFittedHairOnBothHosts() async throws {
        let review = try XCTUnwrap(MCPToolRegistry.studioSchemas.first { $0.name == "character_studio_review" })
        let copy = try XCTUnwrap(MCPScriptTools.schemas.first { $0.name == "character_studio_edit" })
        let field = try XCTUnwrap(review.inputSchema["properties"]?["groom"])
        XCTAssertEqual(field, copy.inputSchema["properties"]?["groom"])
        let sliders = try XCTUnwrap(field["properties"]?.objectValue)
        XCTAssertEqual(Set(sliders.keys), ["children", "clump", "frizz", "luster", "breeze"])
        XCTAssertEqual(sliders["children"]?["type"]?.stringValue, "integer")
        for (name, slider) in sliders {
            XCTAssertEqual(slider["minimum"]?.doubleValue, name == "breeze" ? -1 : 0)
            XCTAssertEqual(slider["maximum"]?.doubleValue, name == "children" ? 4 : 1)
        }

        let made = try StudioCharacter.portraitBody.make(animated: false)
        try await host.replaceDocument(snapshot: made.scene, selection: .init(), fileURL: nil)
        let target = JSONValue.string(made.bodyID.uuidString)
        let inspected = try await studio("inspect", ["character": target])
        XCTAssertNil(inspected["state"]?["groom"])
        let script = MCPScriptTools(folder: nil, isConfined: true)
        for patch: JSONValue in [.object(["clump": .double(0.25), "children": .int(3)]),
                                 .object(["breeze": .double(-0.6)])] {
            let settings: [String: JSONValue] = ["character": target, "groom": patch]
            try await studio("review", settings, fails: true)
            let plan = try script.prepare("character_studio_edit", settings: JSONEncoder().encode(settings))
            XCTAssertThrowsError(try script.run("character_studio_edit", settings: plan.settings,
                                                scene: made.scene, selection: .init(), cancelled: { false }))
        }
        let after = await host.readSnapshot()
        XCTAssertEqual(after.semanticHash(), made.scene.semanticHash())
        let history = await host.readHistorySummary()
        XCTAssertFalse(history.canUndo)
    }

    func testStudioRejectsUnsupportedDraftsAndProtectedInsertions() async throws {
        let preset = try await studio("recipe")
        let recipe = try XCTUnwrap(preset["recipe"])
        let bad: [[String: JSONValue]] = [
            ["version": .int(1)], ["foo": .null], ["foo": .int(1)], ["face": .object(["typo": .int(0)])],
            ["height": .int(42)], ["name": .null], ["motion": .string("invalid")], ["face": .string("round")]
        ]
        for change in bad { try await studio("recipe", ["recipe": recipe, "changes": .object(change)], fails: true) }
        try await studio("recipe", ["recipe": recipe, "preset": .string("Kai")], fails: true)
        try await studio("recipe", ["preset": .string("stranger")], fails: true)
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".mpcharacter")
        defer { try? FileManager.default.removeItem(at: file) }
        var fields = try XCTUnwrap(recipe.objectValue)
        for (key, value) in ["version": JSONValue.int(99), "unknown": .object(["more": .bool(true)])] {
            let data = try JSONEncoder().encode(JSONValue.object(fields.merging([key: value]) { $1 }))
            try data.write(to: file)
            try await studio("open", ["inputPath": .string(file.path)], fails: true)
            XCTAssertEqual(try Data(contentsOf: file), data)
        }
        fields["version"] = .int(99)
        try await studio("review_add", ["recipe": .object(fields)], fails: true)
        try Data(repeating: 32, count: 256 * 1024 + 1).write(to: file)
        try await studio("open", ["inputPath": .string(file.path)], fails: true)
        let start = await host.readSnapshot()
        for readOnly in [true, false] {
            var protected = start
            if readOnly { protected.isReadOnly = true } else { protected.collections[start.rootCollectionID]?.locked = true }
            try await host.replaceDocument(snapshot: protected, selection: .init(), fileURL: nil)
            try await studio("review_add", ["recipe": recipe], fails: true)
        }
    }
}

extension CharacterToolTests {
    func testStudioPartialChangesSeedNativeDefaultsAndPreserveOtherSettings() async throws {
        let settings: JSONValue = .object([
            "customization": .object(["outerwear": .string("shirt"), "gloves": .bool(true), "shoulders": .double(0.42)]),
            "adjustments": .object(["upperArm": .double(1.12), "right": .object(["curl": .double(-0.2)])]),
            "profileSculpt": .object(["nose": .double(0.21)]),
            "contours": .object(["left": .object(["jaw": .double(-0.15)])]),
            "face": .object(["settings": .object(["eyeWidth": .int(0), "eyeTilt": .double(0.17)])]),
            "posture": .object(["tilt": .double(6), "offsets": .object([
                "headTurn": .int(-13), "left": .object(["wristRoll": .int(23)]),
                "right": .object(["pitch": .int(11), "step": .double(0.08)])
            ])]),
            "rightLook": .array([.double(0.2), .double(-0.1)])
        ])
        let result = try await studio("recipe", ["changes": settings])
        let value = try StudioCharacter.read(JSONEncoder().encode(XCTUnwrap(result["recipe"])))
        var expected = StudioCharacter(.mira)
        expected.fittings.outerwear = .shirt; expected.fittings.gloves = true; expected.fittings.shoulders = 0.42
        expected.controls.upperArm = 1.12; expected.controls.right.curl = -0.2
        expected.faceDepth.nose = 0.21; expected[contour: true].jaw = -0.15
        expected.face[.eyeWidth] = 0; expected.face[.eyeTilt] = 0.17
        expected.stance.tilt = 6; expected.look([0.2, -0.1], left: false)
        expected.stance.joints.headTurn = -13
        expected.stance.joints.left.wristRoll = 23
        expected.stance.joints.right.pitch = 11
        expected.stance.joints.right.step = 0.08
        XCTAssertEqual(value, expected)
        let offset: JSONValue = .object(["posture": .object(["offsets": .object([
            "left": .object(["wristBend": .int(16)])
        ])])])
        let updated = try await studio("recipe", ["recipe": try XCTUnwrap(result["recipe"]), "changes": offset])
        let malformed = try await studio("recipe", ["changes": .object([
            "posture": .object(["offsets": .object(["left": .object(["pitch": .string("wrong")])])])
        ])], fails: true)
        XCTAssertEqual(malformed["code"]?.stringValue, "INVALID_SETTING")
        XCTAssertTrue(malformed["message"]?.stringValue?.contains("posture.offsets.left.pitch") == true)
        expected.stance.joints.left.wristBend = 16
        XCTAssertEqual(try StudioCharacter.read(JSONEncoder().encode(XCTUnwrap(updated["recipe"]))), expected)
        for bad in ["wristTypo", "pitch"] {
            let invalid: JSONValue = .object(["posture": .object(["offsets": .object([
                "right": .object([bad: .int(bad == "pitch" ? 50 : 7)])
            ])])])
            try await studio("recipe", ["changes": invalid], fails: true)
        }
        let cleared = try await studio("recipe", ["recipe": try XCTUnwrap(result["recipe"]), "changes": .object(["posture": .null])])
        expected.posture = nil
        XCTAssertEqual(try StudioCharacter.read(JSONEncoder().encode(XCTUnwrap(cleared["recipe"]))), expected)
    }
}

extension CharacterToolTests {
    func testStudioPreviewAndScriptCaptureMatchNative() async throws {
        var draft = StudioCharacter(.theo)
        draft.wearsHair = false; draft.motion = .wave; draft.autoBlink = false
        draft.look([0.34, -0.21], left: false)
        draft.fittings.waist = -0.16
        let recipe = try JSONDecoder().decode(JSONValue.self, from: draft.encoded())
        let args: [String: JSONValue] = ["recipe": recipe, "frame": .int(11), "size": .int(96), "azimuth": .double(-15)]
        let response = await tools.serve("tools_run", ["tool": .string("character_studio_preview"), "settings": .object(args)])
        XCTAssertFalse(response.isError)
        guard case .text(let text)? = response.content.first,
              case .image(let data, let mime)? = response.content.last else { return XCTFail("Missing Studio preview") }
        XCTAssertEqual(mime, "image/png")
        let info = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        let native = try await StudioWork.run { [draft] in
            var model = StudioCharacter.Preview()
            return try model.prepare(draft, animated: true)
        }
        let last = try XCTUnwrap(native.clipID.flatMap { native.scene.clips[$0]?.endFrame })
        XCTAssertEqual(info["lastFrame"]?.intValue, last)
        XCTAssertEqual(info["dimensions"]?["Waist"]?.doubleValue, draft.bodyDimensions(in: native.scene, bodyID: native.bodyID)[.waist])
        XCTAssertEqual(info["rightEye"]?["gaze"]?.arrayValue?.first?.doubleValue, 0.34)
        let middle = SIMD3(0, 0.51, 0) * draft.height, radius = SIMD3(0.36, 0.51, 0.18) * draft.height
        let picture = try StudioSoftwarePreview.draw(native.scene, frame: 11, azimuth: -15,
                                 region: .init(min: middle - radius, max: middle + radius), width: 96, height: 96)
        XCTAssertEqual(try MCPRenderEngine.encodePNG(cgImage: picture), Data(base64Encoded: data))
        let script = MCPScriptTools(folder: nil, isConfined: true)
        let settings = try script.prepare("character_studio_preview", settings: JSONEncoder().encode(args))
        let copy = try script.run("character_studio_preview", settings: settings.settings, scene: .makeEmpty(), selection: .init(), cancelled: { false })
        let reply = try JSONDecoder().decode(JSONValue.self, from: copy.reply)
        XCTAssertEqual(reply["pictures"]?.arrayValue?.first?["data"]?.stringValue, data)
        XCTAssertEqual(reply["result"], info)
        for bad in [["frame": JSONValue.int(Int64(last + 1))], ["size": .int(1025)], ["view": .string("invalid")]] {
            try await studio("preview", args.merging(bad) { $1 }, fails: true)
        }
        let history = await host.readHistorySummary()
        XCTAssertFalse(history.canUndo)
    }

    private func portraitCapture(_ args: [String: JSONValue]) async throws -> (JSONValue, Data) {
        let response = await tools.serve("tools_run", ["tool": .string("character_studio_preview"), "settings": .object(args)])
        guard !response.isError, case .text(let text)? = response.content.first,
              case .image(let data, "image/png")? = response.content.last else {
            throw PolyCoreError.invalidOperation("No portrait image: \(response.content.first.debugDescription)")
        }
        return (try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)), try XCTUnwrap(Data(base64Encoded: data)))
    }

    private func portraitScript(_ args: [String: JSONValue]) throws -> JSONValue {
        let name = "character_studio_preview", script = MCPScriptTools(folder: nil, isConfined: true)
        let settings = try script.prepare(name, settings: JSONEncoder().encode(args))
        let before = DocumentSnapshot.makeEmpty()
        let result = try script.run(name, settings: settings.settings, scene: before, selection: .init(), cancelled: { false })
        XCTAssertFalse(result.changed)
        XCTAssertEqual(result.scene.semanticHash(), before.semanticHash())
        return try JSONDecoder().decode(JSONValue.self, from: result.reply)
    }

    func testPortraitStudyMatchesNativeContourAndScript() async throws {
        var native = StudioCharacter(.kai)
        native.wearsHair = false
        let original = try JSONDecoder().decode(JSONValue.self, from: native.encoded())
        let patch: JSONValue = .object(["portraitStudy": .bool(true),
            "contours": .object(["left": .object(["depth": .double(0.375)])])])
        let edited = try await studio("recipe", ["recipe": original, "changes": patch])
        let stored = try XCTUnwrap(edited["recipe"])
        native.portraitStudy = true
        native[contour: true].cheekDepth = 0.375
        XCTAssertEqual(native.version, 9)
        XCTAssertEqual(try StudioCharacter.read(JSONEncoder().encode(stored)), native)
        XCTAssertEqual(native[contour: false], .init())
        let settings: [String: JSONValue] = ["recipe": stored, "view": .string("editPortrait"),
            "azimuth": .int(35), "size": .int(192), "clay": .bool(true)]
        let (reply, picture) = try await portraitCapture(settings)
        let script = try portraitScript(settings)
        XCTAssertEqual(reply, script["result"])
        XCTAssertNotNil(reply["facePins"]?["leftCheek"])
        XCTAssertEqual(script["pictures"]?.arrayValue?.first?["data"]?.stringValue, picture.base64EncodedString())
        let bad = settings.merging(["azimuth": JSONValue.int(45)]) { $1 }
        _ = try await studio("preview", bad, fails: true)
        XCTAssertThrowsError(try portraitScript(bad))
        let clear = try await studio("recipe", ["recipe": stored, "changes": .object(["portraitStudy": .bool(false)])])
        XCTAssertEqual(clear["recipe"], original)
        var illustrated = StudioCharacter(.mira)
        illustrated.portraitStudy = true
        XCTAssertThrowsError(try illustrated.validate())
    }

    func testSavedPortraitMatchesScriptAndAllowsTemporaryPlainView() async throws {
        let draft = StudioCharacter(.theo)
        let original = try JSONDecoder().decode(JSONValue.self, from: draft.encoded())
        let edit: [String: JSONValue] = ["recipe": original, "changes": .object(["portraitMaterials": .bool(true)])]
        let updated = try await studio("recipe", edit)
        let stored = try XCTUnwrap(updated["recipe"])
        XCTAssertEqual(stored["version"]?.intValue, 7)
        let args: [String: JSONValue] = ["recipe": stored, "view": .string("portrait"), "size": .int(256), "frame": .int(8)]
        let (info, portrait) = try await portraitCapture(args)
        XCTAssertEqual(info["portraitMaterials"], .bool(true))
        XCTAssertEqual(try portraitScript(args)["pictures"]?.arrayValue?.first?["data"]?.stringValue, portrait.base64EncodedString())
        var temporary = args
        temporary["portraitMaterials"] = .bool(false)
        let (off, plain) = try await portraitCapture(temporary)
        XCTAssertNil(off["portraitMaterials"])
        XCTAssertNotEqual(plain, portrait)
        XCTAssertEqual(try portraitScript(temporary)["pictures"]?.arrayValue?.first?["data"]?.stringValue, plain.base64EncodedString())
        for clear in [JSONValue.bool(false), .null] {
            let restored = try await studio("recipe", ["recipe": stored, "changes": .object(["portraitMaterials": clear])])
            XCTAssertEqual(restored["recipe"], original)
        }
        let review = try await studio("review_add", ["recipe": stored])
        try await studio("apply", ["checkpoint": try XCTUnwrap(review["checkpoint"]), "accept": .bool(true)])
        let inserted = await host.readSnapshot()
        XCTAssertTrue(inserted.images.values.contains { $0.name == "Optical iris" })
        XCTAssertFalse(inserted.grooms.isEmpty)
        _ = try await host.undo()
    }

    func testStudioPortraitMaterialsMatchNativeAndPreserveInsertion() async throws {
        var draft = StudioCharacter(.kai)
        draft.wearsHair = false
        draft.look([0.22, -0.11], left: false)
        let recipe = try JSONDecoder().decode(JSONValue.self, from: draft.encoded())
        let start = await host.readSnapshot()
        let review = try await studio("review_add", ["recipe": recipe])
        let args: [String: JSONValue] = ["recipe": recipe, "view": .string("portrait"), "size": .int(256)]
        let (original, beforePNG) = try await portraitCapture(args)
        let enabled = args.merging(["portraitMaterials": .bool(true)]) { $1 }
        let (enhanced, afterPNG) = try await portraitCapture(enabled)
        let (disabled, restoredPNG) = try await portraitCapture(args.merging(["portraitMaterials": .bool(false)]) { $1 })
        XCTAssertEqual(disabled, original)
        XCTAssertEqual(restoredPNG, beforePNG)
        XCTAssertNotEqual(afterPNG, beforePNG)
        XCTAssertEqual(enhanced["portraitMaterials"], .bool(true))
        XCTAssertEqual(enhanced["facePins"]?.objectValue?.count, 4)
        for key in ["facePins", "dimensions", "leftEye", "rightEye"] {
            XCTAssertEqual(enhanced[key], original[key], key)
        }
        // The natural portrait adds 112 skinned lashes with six triangular rings
        // each. Every other measurement, including the head bounds, must match.
        var measurements = try XCTUnwrap(original["measurements"]?.objectValue)
        for (field, perLash) in [("vertices", 18), ("weightedVertices", 18), ("triangles", 30)] {
            let baseCount = try XCTUnwrap(measurements[field]?.intValue)
            measurements[field] = .int(Int64(baseCount) + Int64(112 * perLash))
        }
        XCTAssertEqual(enhanced["measurements"], .object(measurements))
        let script = try portraitScript(enabled)
        XCTAssertEqual(script["result"], enhanced)
        XCTAssertEqual(script["pictures"]?.arrayValue?.first?["data"]?.stringValue, afterPNG.base64EncodedString())
        let expected = try await nativePortrait(draft, frame: nil)
        XCTAssertEqual(beforePNG, expected.0)
        XCTAssertEqual(afterPNG, expected.1)
        let unchanged = await host.readSnapshot()
        XCTAssertEqual(unchanged.semanticHash(), start.semanticHash())
        let readback = try await studio("recipe", ["recipe": recipe])
        XCTAssertEqual(readback["recipe"], recipe)
        try await studio("apply", ["checkpoint": try XCTUnwrap(review["checkpoint"]), "accept": .bool(true)])
        let inserted = await host.readSnapshot()
        XCTAssertFalse(inserted.images.values.contains { $0.name == "Studio iris fibers" })
        XCTAssertFalse(inserted.materials.values.contains { $0.skinProfile != nil })
        XCTAssertEqual(inserted.skeletons.count, 1)
        _ = try await host.undo()
        let restored = await host.readSnapshot()
        XCTAssertEqual(restored.semanticHash(), start.semanticHash())
    }

    func testStudioPortraitMaterialsFollowHighDetailMotion() async throws {
        var draft = StudioCharacter(.theo)
        draft.detail = .high
        draft.wearsHair = false
        draft.motion = .wave
        draft.autoBlink = false
        let recipe = try JSONDecoder().decode(JSONValue.self, from: draft.encoded())
        let args: [String: JSONValue] = ["recipe": recipe, "view": .string("portrait"), "size": .int(256),
                                        "frame": .int(11), "portraitMaterials": .bool(true)]
        let (info, png) = try await portraitCapture(args)
        let expected = try await nativePortrait(draft, frame: 11)
        XCTAssertEqual(png, expected.1)
        XCTAssertNotEqual(png, expected.0)
        XCTAssertEqual(info["frame"]?.intValue, 11)
        XCTAssertNil(info["facePins"])
        let script = try portraitScript(args)
        XCTAssertEqual(script["result"], info)
        XCTAssertEqual(script["pictures"]?.arrayValue?.first?["data"]?.stringValue, png.base64EncodedString())
    }

    func testStudioPortraitFibersStayOnFittedHairAndOutOfDelivery() async throws {
        var draft = StudioCharacter(.theo)
        draft.motion = .wave
        draft.autoBlink = false
        let recipe = try JSONDecoder().decode(JSONValue.self, from: draft.encoded())
        let args: [String: JSONValue] = ["recipe": recipe, "view": .string("portrait"), "size": .int(256),
                                        "frame": .int(11)]
        let initial = await host.readSnapshot()
        let review = try await studio("review_add", ["recipe": recipe])
        let started = ContinuousClock.now
        let (plain, before) = try await portraitCapture(args)
        let defaultDone = ContinuousClock.now
        let enabled = args.merging(["portraitMaterials": .bool(true)]) { $1 }
        let (info, after) = try await portraitCapture(enabled)
        let fibersDone = ContinuousClock.now
        let (off, restored) = try await portraitCapture(args.merging(["portraitMaterials": .bool(false)]) { $1 })
        XCTAssertEqual(off, plain)
        XCTAssertEqual(restored, before)
        XCTAssertNotEqual(after, before)
        let scriptStart = ContinuousClock.now
        let script = try portraitScript(enabled)
        print("Theo preview default \(started.duration(to: defaultDone)), fibers \(defaultDone.duration(to: fibersDone)), " +
              "disabled \(fibersDone.duration(to: scriptStart)), script fibers \(scriptStart.duration(to: .now))")
        XCTAssertEqual(script["result"], info)
        XCTAssertEqual(script["pictures"]?.arrayValue?.first?["data"]?.stringValue, after.base64EncodedString())
        let expected = try await nativePortrait(draft, frame: 11) { source, scene in
            let ids = source.scene.hair(on: source.bodyID)
            XCTAssertEqual(ids.count, 1)
            let id = try XCTUnwrap(ids.first)
            let old = try XCTUnwrap(source.scene.objects[id]?.kind.meshData)
            let new = try XCTUnwrap(scene.objects[id]?.kind.meshData)
            XCTAssertEqual(new.meshID, old.meshID)
            let original = try XCTUnwrap(source.scene.meshes[old.meshID])
            let fitted = try XCTUnwrap(scene.meshes[new.meshID])
            let binding = try XCTUnwrap(old.skinBinding)
            XCTAssertEqual(binding.skeletonID, source.skeletonID)
            XCTAssertGreaterThan(original.vertexCount, 0)
            XCTAssertTrue(Set(binding.vertexWeights.keys) == Set(original.vertices.map(\.id)))
            let copy = try XCTUnwrap(new.skinBinding)
            XCTAssertEqual(copy.skeletonID, binding.skeletonID)
            XCTAssertEqual(copy.useDualQuaternion, binding.useDualQuaternion)
            let points = Dictionary(uniqueKeysWithValues: fitted.vertices.map { ($0.id, SIMD3<Double>(pgVec3d: $0.position)) })
            XCTAssertTrue(original.vertices.allSatisfy {
                points[$0.id] == SIMD3<Double>(pgVec3d: $0.position) &&
                    copy.vertexWeights[$0.id] == binding.vertexWeights[$0.id]
            })
            XCTAssertNil(source.scene.grooms[id])
            let fibers = try XCTUnwrap(scene.grooms[id])
            XCTAssertFalse(fibers.guides.isEmpty)
            let fiberSlot = try XCTUnwrap(new.materialSlots.compactMap { $0 }.last)
            XCTAssertEqual(scene.materials[fiberSlot]?.hairRoughness, 0.34)
            XCTAssertEqual(fibers.materialSlot, 1)
            XCTAssertTrue(fibers.guides.allSatisfy { guide in
                (0..<3).allSatisfy { binding.vertexWeights[guide.root.vertexIDs[$0]] != nil }
            })
            print("Theo fitted locks \(original.vertexCount) vertices, \(fibers.guides.count) preview guides")
        }
        XCTAssertEqual(before, expected.0)
        XCTAssertEqual(after, expected.1)
        let unchanged = await host.readSnapshot()
        XCTAssertEqual(unchanged.semanticHash(), initial.semanticHash())
        try await studio("apply", ["checkpoint": try XCTUnwrap(review["checkpoint"]), "accept": .bool(true)])
        let inserted = await host.readSnapshot()
        let hair = try XCTUnwrap(inserted.objects.values.first { $0.hair != nil })
        let actor = try XCTUnwrap(review["characterID"])
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".glb")
        defer { try? FileManager.default.removeItem(at: file) }
        let report = try await studio("export", ["character": actor])
        let saved = try await studio("export", ["character": actor, "outputPath": .string(file.path),
                                                "acceptReview": try XCTUnwrap(report["reviewID"])])
        XCTAssertEqual(saved["written"], .bool(true))
        let result = try GLBImporter.importGLB(data: Data(contentsOf: file))
        XCTAssertFalse(result.isPartialPreview)
        for scene in [inserted, result.snapshot] {
            XCTAssertTrue(scene.grooms.isEmpty)
            XCTAssertFalse(scene.materials.values.contains { $0.name == "Studio strand emitter" || $0.name == "Studio fibers" })
            let locks = try XCTUnwrap(scene.objects.values.first { $0.name == hair.name }?.kind.meshData)
            let binding = try XCTUnwrap(locks.skinBinding)
            let mesh = try XCTUnwrap(scene.meshes[locks.meshID])
            let rig = try XCTUnwrap(scene.skeletons[binding.skeletonID])
            XCTAssertTrue(binding.weightReport(mesh: mesh, skeleton: rig).isValid)
            XCTAssertEqual(locks.materialSlots.compactMap { $0 }.count, 1)
            let material = try XCTUnwrap(locks.materialSlots.compactMap { $0 }.first.flatMap { scene.materials[$0] })
            XCTAssertNil(material.baseColorTexture)
        }
        _ = try await host.undo()
        let undone = await host.readSnapshot()
        XCTAssertEqual(undone.semanticHash(), initial.semanticHash())
        if let output = ProcessInfo.processInfo.environment["MACPOLY_STUDIO_EVIDENCE"] {
            let folder = URL(fileURLWithPath: output, isDirectory: true)
            try before.write(to: folder.appending(path: "Theo-plain.png"))
            try after.write(to: folder.appending(path: "Theo-fibers.png"))
        }
    }

    // Render both snapshots directly with the camera following the animated head.
    private func nativePortrait(
        _ draft: StudioCharacter, frame: Int?,
        inspect: @escaping @Sendable (StudioCharacter.Preview.FrameSource, DocumentSnapshot) throws -> Void = { _, _ in }
    ) async throws -> (Data, Data) {
        try await StudioWork.run {
            var model = StudioCharacter.Preview()
            let source = try model.prepare(draft, animated: frame != nil)
            let before = source.scene.semanticHash()
            let scene = try source.portraitScene()
            try inspect(source, scene)
            XCTAssertEqual(source.scene.semanticHash(), before)
            let rig = try XCTUnwrap(scene.skeletons[source.skeletonID])
            let head = try HumanBones(rig).head
            let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: source.clipID, frame: frame ?? 0)
            let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, inOwnSpace: true)
            let shift = try XCTUnwrap(solved.jointWorldMatrices[head]) * XCTUnwrap(rig.restWorldMatrices()[head]).inverse
            let unit = draft.head * draft.height
            let center = shift.transformPoint(SIMD3(0, draft.height - 0.67 * unit, 0))
            let radius = SIMD3(0.68, 0.81, 0.4) * unit
            func capture(_ scene: DocumentSnapshot) throws -> Data {
                let image = try StudioSoftwarePreview.draw(scene, frame: frame ?? 0, azimuth: 0,
                    region: .init(min: center - radius, max: center + radius), width: 256, height: 256)
                return try MCPRenderEngine.encodePNG(cgImage: image)
            }
            return try (capture(source.scene), capture(scene))
        }
    }

    func testStudioPortraitMaterialsRejectInvalidSettingsAndDrawnFaces() async throws {
        let draft = try await studio("recipe", ["preset": .string("Mira")])
        let args: [String: JSONValue] = ["recipe": try XCTUnwrap(draft["recipe"]), "capture": .bool(false)]
        for value: JSONValue in [.string("true"), .int(1), .null, .bool(true)] {
            let invalid = args.merging(["portraitMaterials": value]) { $1 }
            let error = try await studio("preview", invalid, fails: true)
            XCTAssertTrue(error["message"]?.stringValue?.contains(value == .bool(true) ? "natural" : "portraitMaterials") == true)
            XCTAssertThrowsError(try portraitScript(invalid))
        }
        let control = try await studio("preview", args.merging(["portraitMaterials": .bool(false)]) { $1 })
        XCTAssertNil(control["portraitMaterials"])
        let history = await host.readHistorySummary()
        XCTAssertFalse(history.canUndo)
    }

    func testStudioExportRequiresReviewedSourceAndReopensOnlyThatCharacter() async throws {
        var draft = StudioCharacter(.theo)
        draft.name = "Sol"; draft.motion = .wave; draft.wearsHair = false
        let recipe = try JSONDecoder().decode(JSONValue.self, from: draft.encoded())
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Sol.glb")
        try await call("character_add", #"{"name":"Other","moves":["idle"]}"#)
        let before = await host.readSnapshot()
        try await studio("export", ["recipe": recipe, "outputPath": .string(url.path)], fails: true)
        try await studio("export", ["recipe": recipe, "character": .string("Other")], fails: true)
        let check = try await studio("export", ["recipe": recipe])
        XCTAssertEqual(check["written"], .bool(false))
        XCTAssertTrue(try XCTUnwrap(check["report"]?.stringValue).contains("57 joints"))
        let token = try XCTUnwrap(check["reviewID"])
        var args: [String: JSONValue] = ["recipe": recipe, "outputPath": .string(url.path), "acceptReview": token]
        draft.height += 0.05
        var wrong = args
        wrong["recipe"] = try JSONDecoder().decode(JSONValue.self, from: draft.encoded())
        try await studio("export", wrong, fails: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let saved = try await studio("export", args)
        XCTAssertEqual(saved["written"], .bool(true))
        let data = try Data(contentsOf: url)
        let result = try GLBImporter.importGLB(data: data)
        XCTAssertFalse(result.isPartialPreview)
        XCTAssertEqual(result.snapshot.skeletons.count, 1)
        XCTAssertEqual(result.snapshot.skeletons.values.first?.joints.count, 57)
        XCTAssertEqual(result.snapshot.clips.values.map(\.name).sorted(), ["Sol Idle", "Sol Wave"])
        XCTAssertFalse(result.snapshot.objects.values.contains { $0.name == "Other" })
        let after = await host.readSnapshot()
        XCTAssertEqual(before.semanticHash(), after.semanticHash())
        let scripts = MCPScriptTools(folder: folder)
        args["outputPath"] = .string("Sol.glb")
        let input = try scripts.prepare("character_studio_export", settings: JSONEncoder().encode(args))
        XCTAssertEqual(input.folders.map(\.path), [folder.standardizedFileURL.path])
        XCTAssertThrowsError(try scripts.run("character_studio_export", settings: input.settings, scene: before, selection: .init(), cancelled: { false }))
        XCTAssertEqual(try Data(contentsOf: url), data)
    }
}

extension CharacterToolTests {
    func testStudioHandViewUsesDegreesLikeBodyView() async throws {
        var draft = StudioCharacter(.theo)
        draft.wearsHair = false
        let recipe = try JSONDecoder().decode(JSONValue.self, from: draft.encoded())
        let reply = await tools.serve("character_studio_preview", [
            "recipe": recipe, "view": .string("leftHand"), "azimuth": .int(90), "size": .int(96)
        ])
        guard case .image(let data, _)? = reply.content.last else { return XCTFail("Missing hand image") }
        guard case .text(let text)? = reply.content.first else { return XCTFail("Missing finger pins") }
        let response = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        let (png, pins) = try await StudioWork.run { [draft] in
            var model = StudioCharacter.Preview()
            let source = try model.prepare(draft, animated: false)
            let hand = try StudioSoftwarePreview.hand(source, frame: 0, left: true, angle: .pi / 2, side: 96)
            return (try MCPRenderEngine.encodePNG(cgImage: hand.image), hand.pins)
        }
        XCTAssertEqual(png, Data(base64Encoded: data))
        let points = try JSONDecoder().decode([[SIMD2<Double>]].self, from: JSONEncoder().encode(XCTUnwrap(response["fingerPins"])))
        XCTAssertEqual(points, pins)
        XCTAssertEqual(points.map(\.count), [3, 3, 3, 3, 3])
    }

    func testStudioLockedViewsUseNeutralDraftAndNativeEditorFraming() async throws {
        var draft = StudioCharacter(.theo)
        draft.stance.leftArm = 93
        draft.stance.leftForearm = 148
        draft.stance.tilt = 12
        draft.stance.joints.headTurn = -13
        let recipe = try JSONDecoder().decode(JSONValue.self, from: draft.encoded())
        let base: [String: JSONValue] = ["recipe": recipe, "size": .int(160)]
        let name = "character_studio_preview"
        let hostCopy = MCPScriptTools(folder: nil, isConfined: true)
        let settings = base.merging(["view": .string("editFigure")]) { $1 }
        let input = try hostCopy.prepare(name, settings: JSONEncoder().encode(settings))
        let capture = try hostCopy.run(name, settings: input.settings, scene: .makeEmpty(), selection: .init(), cancelled: { false })
        let figure = try JSONDecoder().decode(JSONValue.self, from: capture.reply)
        let (widthPNG, widths, facePNG, faceMarks) = try await StudioWork.run { [draft] in
            // CharacterStudioSession.previewRecipe, editFigure and editPortrait
            // reset posture and use distinct camera regions on a neutral copy.
            var neutral = draft
            neutral.posture = nil
            var model = StudioCharacter.Preview()
            let source = try model.prepare(neutral, animated: false)
            let h = neutral.height, unit = neutral.head * h
            let focus = SIMD3(0, h * (neutral.legs + 0.42 * (1 - neutral.head - 0.022 - neutral.legs)), 0)
            let half = SIMD3(0.285, 0.285, 0.17) * h
            let body = try StudioSoftwarePreview.figure(source,
                measurements: neutral.bodyMeasurements(in: source.scene, bodyID: source.bodyID),
                region: .init(min: focus - half, max: focus + half), side: 160)
            let rig = try XCTUnwrap(source.scene.skeletons[source.skeletonID])
            let head = try HumanBones(rig).head
            let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: source.scene, clipID: source.clipID, frame: 0).pose
            let joints = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, inOwnSpace: true).jointWorldMatrices
            let shift = try XCTUnwrap(joints[head]) * XCTUnwrap(rig.restWorldMatrices()[head]).inverse
            let center = shift.transformPoint(SIMD3(0, h - 0.67 * unit, 0))
            let radius = SIMD3(0.68, 0.81, 0.4) * unit / 1.45
            let portrait = try StudioSoftwarePreview.portrait(source, candidates: model.contourVertices(profile: true),
                region: .init(min: center - radius, max: center + radius), side: 160, azimuth: -90, hideHair: true)
            return (try MCPRenderEngine.encodePNG(cgImage: body.image), body.widths,
                    try MCPRenderEngine.encodePNG(cgImage: portrait.image), portrait.marks)
        }
        let image = try XCTUnwrap(figure["pictures"]?.arrayValue?.first?["data"]?.stringValue)
        XCTAssertEqual(Data(base64Encoded: image), widthPNG)
        XCTAssertEqual(figure["result"]?["zoom"]?.doubleValue, 1)
        XCTAssertEqual(widths.count, 3)
        for (part, pair) in widths {
            let pins = try XCTUnwrap(figure["result"]?["widthPins"]?[part.rawValue])
            XCTAssertEqual(try JSONDecoder().decode([SIMD2<Double>].self, from: JSONEncoder().encode(pins)), [pair.negative, pair.positive])
        }
        let profile = base.merging(["view": .string("editProfile"), "hideHair": .bool(true)]) { $1 }
        let response = await tools.serve(name, profile)
        guard case .text(let text)? = response.content.first,
              case .image(let data, _)? = response.content.last else { return XCTFail("Missing profile capture") }
        let info = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        XCTAssertEqual(Data(base64Encoded: data), facePNG)
        XCTAssertEqual(info["hideHair"]?.boolValue, true)
        XCTAssertEqual(info["azimuth"]?.intValue, -90)
        XCTAssertEqual(info["zoom"]?.doubleValue, 1.45)
        XCTAssertEqual(faceMarks.count, 2)
        for (pin, mark) in faceMarks {
            let actual = try XCTUnwrap(info["facePins"]?[pin == .nose ? "nose" : "chin"])
            XCTAssertEqual(actual["point"]?.arrayValue?.compactMap(\.doubleValue), [mark.point.x, mark.point.y])
            XCTAssertEqual(actual["occluded"]?.boolValue, mark.occluded)
        }
        let front = try await studio("preview", base.merging(["view": .string("editPortrait")]) { $1 })
        XCTAssertEqual(front["azimuth"]?.intValue, 0)
        XCTAssertEqual(front["zoom"]?.doubleValue, 1.45)
        XCTAssertEqual(front["facePins"]?.objectValue?.count, 4)
        let ordinary = try await studio("preview", base.merging(["view": .string("portrait"), "zoom": .double(1.45)]) { $1 })
        XCTAssertNotEqual(ordinary["facePins"], front["facePins"])
        for fields: [String: JSONValue] in [
            ["view": .string("editFigure"), "frame": .int(0)],
            ["view": .string("editProfile"), "azimuth": .int(0)],
            ["view": .string("editPortrait"), "azimuth": .int(-90)],
            ["view": .string("portrait"), "hideHair": .bool(true)]
        ] { try await studio("preview", base.merging(fields) { $1 }, fails: true) }
        let history = await host.readHistorySummary()
        XCTAssertFalse(history.canUndo)
    }

    func testStudioPreviewProjectsBodyAndContourControlsOnTheReturnedFilm() async throws {
        var draft = StudioCharacter(.theo)
        draft.wearsHair = false
        draft[contour: true].jaw = 0.3
        draft.faceDepth.nose = 0.4
        let recipe = try JSONDecoder().decode(JSONValue.self, from: draft.encoded())
        let args: [String: JSONValue] = ["recipe": recipe, "size": .int(192)]
        let body = try await studio("preview", args)
        let widths = try XCTUnwrap(body["widthPins"]?.objectValue)
        XCTAssertEqual(Set(widths.keys), Set(StudioCharacter.BodyFeature.figure.map(\.rawValue)))
        for pair in widths.values {
            let endpoints = try JSONDecoder().decode([SIMD2<Double>].self, from: JSONEncoder().encode(pair))
            XCTAssertEqual(endpoints.count, 2)
            XCTAssertLessThan(try XCTUnwrap(endpoints.first).x, try XCTUnwrap(endpoints.last).x)
        }
        let front = args.merging(["view": .string("portrait")]) { $1 }
        let face = try await studio("preview", front)
        let marks = try XCTUnwrap(face["facePins"]?.objectValue)
        XCTAssertEqual(Set(marks.keys), ["leftJaw", "leftCheek", "rightJaw", "rightCheek"])
        for pin in marks.values { XCTAssertEqual(pin["occluded"]?.boolValue, false) }
        let script = MCPScriptTools(folder: nil, isConfined: true)
        let name = "character_studio_preview"
        let profile = front.merging(["azimuth": .int(-90)]) { $1 }
        let settings = try script.prepare(name, settings: JSONEncoder().encode(profile))
        let captured = try script.run(name, settings: settings.settings, scene: .makeEmpty(), selection: .init(), cancelled: { false })
        let reply = try JSONDecoder().decode(JSONValue.self, from: captured.reply)
        let pins = try XCTUnwrap(reply["result"]?["facePins"]?.objectValue)
        XCTAssertEqual(Set(pins.keys), ["nose", "chin"])
        let (png, nose) = try await StudioWork.run { [draft] in
            var model = StudioCharacter.Preview()
            let source = try model.prepare(draft, animated: false)
            let unit = draft.height * draft.head
            let rig = try XCTUnwrap(source.scene.skeletons[source.skeletonID])
            let head = try HumanBones(rig).head
            let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: source.scene, clipID: source.clipID, frame: 0).pose
            let joints = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, inOwnSpace: true).jointWorldMatrices
            let shift = try XCTUnwrap(joints[head]) * XCTUnwrap(rig.restWorldMatrices()[head]).inverse
            let center = shift.transformPoint(SIMD3(0, draft.height - 0.67 * unit, 0))
            let radius = SIMD3(0.68, 0.81, 0.4) * unit
            let picture = try StudioSoftwarePreview.portrait(source, candidates: model.contourVertices(profile: true),
                region: .init(min: center - radius, max: center + radius), side: 192, azimuth: -90)
            return (try MCPRenderEngine.encodePNG(cgImage: picture.image), picture.marks[.nose])
        }
        let image = try XCTUnwrap(reply["pictures"]?.arrayValue?.first?["data"]?.stringValue)
        XCTAssertEqual(Data(base64Encoded: image), png)
        let expected = try XCTUnwrap(nose)
        XCTAssertEqual(pins["nose"]?["vertexID"]?.stringValue, String(expected.vertexID))
        XCTAssertEqual(pins["nose"]?["point"]?.arrayValue?.compactMap(\.doubleValue), [expected.point.x, expected.point.y])
        XCTAssertEqual(pins["nose"]?["position"]?.arrayValue?.compactMap(\.doubleValue),
                       [expected.position.x, expected.position.y, expected.position.z])
        XCTAssertEqual(pins["nose"]?["occluded"]?.boolValue, expected.occluded)
        let motion = try await studio("preview", front.merging(["frame": .int(0)]) { $1 })
        XCTAssertNil(motion["facePins"])
        let numeric = try await studio("preview", front.merging(["capture": .bool(false)]) { $1 })
        XCTAssertNil(numeric["facePins"])
    }
}

extension CharacterToolTests {
    func testStudioDynamicsPatchesPreserveCompatibleFitsAcrossHosts() async throws {
        let draft = try await StudioWork.run {
            var value = StudioCharacter(.theo)
            value.wearsHair = false
            value.motion = .wave
            value.fittings.outerwear = .jacket
            value.fittings.boots = true
            value.fittings.gloves = true
            let scene = try value.make(animated: false).scene
            value.breastDynamics = .init()
            for (index, kind) in [Garment.Kind.boots, .gloves, .jacket].enumerated() {
                let piece = try XCTUnwrap(scene.objects.values.first { $0.garment?.kind == kind })
                let mesh = try XCTUnwrap(piece.kind.meshData.flatMap { scene.meshes[$0.meshID] })
                // Distinguishable corrections, stamped against Theo's actual cut.
                var offsets = Data(count: mesh.vertexCount * 6)
                offsets[0] = UInt8(10 * (index + 1))
                let fields: JSONValue = .object([
                    "surface": .string(StudioCharacter.MotionFit.stamp(mesh).base64EncodedString()),
                    "offsets": .string(offsets.base64EncodedString()), "limitMM": .int(8), "amount": .int(1)
                ])
                value[fit: kind] = try JSONDecoder().decode(StudioCharacter.MotionFit.self, from: JSONEncoder().encode(fields))
            }
            return try StudioCharacter.read(value.encoded())
        }
        let fixed = try JSONDecoder().decode(JSONValue.self, from: draft.encoded())
        var sampledFields = try XCTUnwrap(fixed.objectValue)
        var jacket = try XCTUnwrap(fixed["motionFit"]?.objectValue)
        jacket["clip"] = .string(draft.motion.rawValue)
        sampledFields["motionFit"] = .object(jacket)
        let sampled = JSONValue.object(sampledFields)
        let script = MCPScriptTools(folder: nil, isConfined: true)
        let name = "character_studio_recipe"
        let cases: [(JSONValue, JSONValue, Bool, Bool)] = [
            (fixed, .object(["enabled": .bool(false)]), true, true),
            (sampled, .object(["enabled": .bool(true)]), true, true),
            (fixed, .object(["left": .object(["frequency": .double(4)])]), true, true),
            (sampled, .object(["left": .object(["frequency": .double(4)])]), true, false),
            (sampled, .object(["shape": .object(["projection": .double(0.5)])]), false, false)
        ]
        for (recipe, patch, accessories, outerwear) in cases {
            let args: [String: JSONValue] = ["recipe": recipe, "changes": .object(["breastDynamics": patch])]
            let live = try await studio("recipe", args)
            let input = try script.prepare(name, settings: JSONEncoder().encode(args))
            let copy = try script.run(name, settings: input.settings, scene: .makeEmpty(), selection: .init(), cancelled: { false })
            XCTAssertFalse(copy.changed)
            let result = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: copy.reply)["result"])
            XCTAssertEqual(result, live)
            let actual = try XCTUnwrap(live["recipe"])
            for key in ["motionFit", "bootFit", "gloveFit"] {
                XCTAssertNotNil(recipe[key])
                let keep = key == "motionFit" ? outerwear : accessories
                XCTAssertEqual(actual[key], keep ? recipe[key] : nil, key)
            }
            if patch["enabled"]?.boolValue == true { XCTAssertEqual(actual, recipe) }
            if let enabled = patch["enabled"] { XCTAssertEqual(actual["breastDynamics"]?["enabled"], enabled) }
            if let frequency = patch["left"]?["frequency"]?.doubleValue {
                XCTAssertEqual(actual["breastDynamics"]?["left"]?["frequency"]?.doubleValue, frequency)
            }
            if !accessories { XCTAssertEqual(actual["breastDynamics"]?["shape"]?["projection"]?.doubleValue, 0.5) }
        }
    }

    func testStudioStrandHairAcrossHosts() async throws {
        XCTAssertEqual(MCPToolGuide.search("windblown hair").first?.name, "character_studio_recipe")

        func edit(_ recipe: JSONValue, _ strands: JSONValue) async throws -> JSONValue {
            let args = ["recipe": recipe, "changes": JSONValue.object(["strandHair": strands])]
            let reply = try await studio("recipe", args)
            XCTAssertEqual(try maskScript("recipe", args), reply)
            return try XCTUnwrap(reply["recipe"])
        }

        var native = StudioCharacter(.mira)
        native.face = FaceShape()
        native.portraitMaterials = true
        native[groom: "Side Locks"].setLocked(true, guides: [0])
        let original = try JSONDecoder().decode(JSONValue.self, from: native.encoded())
        XCTAssertEqual(original["version"]?.intValue, 7)
        let enabled = try await edit(original, .object([:]))
        native.strandHair = .init()
        XCTAssertEqual(enabled, try JSONDecoder().decode(JSONValue.self, from: native.encoded()))
        XCTAssertEqual(enabled["version"]?.intValue, 8)

        native.portraitStudy = true
        let combined = ["recipe": enabled, "changes": JSONValue.object(["portraitStudy": .bool(true)])]
        let study = try await studio("recipe", combined)
        XCTAssertEqual(try maskScript("recipe", combined), study)
        let both = try XCTUnwrap(study["recipe"])
        XCTAssertEqual(both, try JSONDecoder().decode(JSONValue.self, from: native.encoded()))
        XCTAssertEqual(both["version"]?.intValue, 10)
        let classic = try await edit(both, .null)
        XCTAssertEqual(classic["version"]?.intValue, 9)
        native.portraitStudy = nil

        let longer = try await edit(enabled, .object(["length": .double(0.95), "density": .double(0.75)]))
        let still = try await edit(longer, .object(["windResponse": .int(0), "scalpCoverage": .int(1)]))
        native.strandHair?.length = 0.95
        native.strandHair?.density = 0.75
        native.strandHair?.windResponse = 0
        native.strandHair?.scalpCoverage = 1
        XCTAssertEqual(still, try JSONDecoder().decode(JSONValue.self, from: native.encoded()))

        let path = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".mpcharacter")
        defer { try? FileManager.default.removeItem(at: path) }
        try await studio("save", ["recipe": still, "outputPath": .string(path.path)])
        let reopened = try maskScript("open", ["inputPath": .string(path.lastPathComponent)], folder: path.deletingLastPathComponent())
        XCTAssertEqual(reopened["recipe"], still)
        XCTAssertEqual(try StudioCharacter.read(Data(contentsOf: path)), native)
        // The underlying locked cut is dormant and must remain intact.
        let comb: [String: JSONValue] = ["recipe": still, "layer": .string("Side Locks"), "guides": .array([.int(1)]),
                                         "lengthDelta": .double(0.1)]
        try await studio("groom", comb, fails: true)
        XCTAssertThrowsError(try maskScript("groom", comb))
        for bad in [JSONValue.bool(true), .object(["density": .double(1.01)]), .object(["length": .double(-0.01)]),
                    .object(["windResponse": .bool(false)]), .object(["scalpCoverage": .string("wide")]),
                    .object(["strength": .int(1)])] {
            let args = ["recipe": still, "changes": JSONValue.object(["strandHair": bad])]
            try await studio("recipe", args, fails: true)
            XCTAssertThrowsError(try maskScript("recipe", args))
        }
        let restored = try await edit(still, .null)
        XCTAssertEqual(restored, original)
        let history = await host.readHistorySummary()
        XCTAssertFalse(history.canUndo)
    }

    func testStudioStrandHairInspectionAndUndo() async throws {
        let start = await host.readSnapshot()
        let draft = try await studio("recipe", ["preset": .string("Theo"), "changes": .object([
            "strandHair": .object(["density": .double(0.1)])
        ])])
        let review = try await studio("review_add", ["recipe": try XCTUnwrap(draft["recipe"])])
        try await studio("apply", ["checkpoint": try XCTUnwrap(review["checkpoint"]), "accept": .bool(true)])
        let info = try await studio("inspect", ["character": .string("Theo")])
        let parts = try XCTUnwrap(info["parts"]?.arrayValue)
        XCTAssertEqual(parts.filter { $0["kind"] == .string("hair") }.count, 1)
        _ = try await host.undo()
        let after = await host.readSnapshot()
        XCTAssertEqual(after.semanticHash(), start.semanticHash())
    }

    func testStudioNaturalV1AcrossHosts() async throws {
        let preset: JSONValue = .string("natural-v1")
        let add: [String: JSONValue] = ["dynamicsPreset": preset]
        func compare(_ args: [String: JSONValue]) async throws -> JSONValue {
            let reply = try await studio("recipe", args)
            XCTAssertEqual(try maskScript("recipe", args), reply)
            return try XCTUnwrap(reply["recipe"])
        }
        let created = try await compare(["preset": .string("Theo"), "changes": .object(add)])
        let native = try StudioCharacter(.theo).applyingDynamicsPreset(.naturalV1)
        XCTAssertEqual(created, try JSONDecoder().decode(JSONValue.self, from: native.encoded()))
        XCTAssertNil(created["dynamicsPreset"])
        let changed = try await compare(["recipe": created, "changes": .object([
            "dynamicsPreset": preset, "lowerBodyDynamics": .null,
            "upperBodyDynamics": .object(["breathAmount": .int(0)]),
            "breastDynamics": .object(["enabled": .bool(false), "right": .object(["inertia": .int(0)])])
        ])])
        XCTAssertNil(changed["lowerBodyDynamics"])
        let filled = try await compare(["recipe": changed, "changes": .object(add)])
        XCTAssertEqual(filled["lowerBodyDynamics"], created["lowerBodyDynamics"])
        XCTAssertEqual(filled["breastDynamics"]?["enabled"], .bool(false))
        XCTAssertEqual(filled["breastDynamics"]?["right"]?["inertia"]?.doubleValue, 0)
        XCTAssertEqual(filled["upperBodyDynamics"]?["breathAmount"]?.doubleValue, 0)
        let repeatEdit = try await compare(["recipe": filled, "changes": .object(add)])
        XCTAssertEqual(repeatEdit, filled)
        for bad in [JSONValue.string("natural-v2"), .bool(false), .null] {
            let args: [String: JSONValue] = ["recipe": filled, "changes": .object(["dynamicsPreset": bad])]
            try await studio("recipe", args, fails: true)
            XCTAssertThrowsError(try maskScript("recipe", args))
        }
        let history = await host.readHistorySummary()
        XCTAssertFalse(history.canUndo)
    }

    func testStudioDynamicsOptInRelinkClearAndRoundTrip() async throws {
        let preset = try await studio("recipe", ["preset": .string("Theo")])
        let original = try XCTUnwrap(preset["recipe"])
        XCTAssertEqual(original["version"]?.intValue, 1)
        let patch: JSONValue = .object([
            "shape": .object(["projection": .double(0.4), "spacing": .double(-0.24)]),
            "left": .object(["frequency": .double(3.25), "support": .double(0.1)]),
            "right": .object(["damping": .double(0.95)]), "garmentSupport": .double(0.47),
            "armContact": .bool(false)
        ])
        let args = ["recipe": original, "changes": JSONValue.object(["breastDynamics": patch])]
        let edited = try await studio("recipe", args)
        let recipe = try XCTUnwrap(edited["recipe"])
        let dynamics = try XCTUnwrap(recipe["breastDynamics"])
        XCTAssertEqual(recipe["version"]?.intValue, 2)
        XCTAssertEqual(dynamics["right"]?["frequency"]?.doubleValue, 3.25)
        XCTAssertEqual(dynamics["right"]?["damping"]?.doubleValue, 0.95)
        XCTAssertEqual(dynamics["left"]?["damping"]?.doubleValue, DynamicBone().damping)
        XCTAssertEqual(dynamics["armContact"]?.boolValue, false)

        let script = MCPScriptTools(folder: nil, isConfined: true)
        let settings = try script.prepare("character_studio_recipe", settings: JSONEncoder().encode(args))
        let copy = try script.run("character_studio_recipe", settings: settings.settings, scene: .makeEmpty(), selection: .init(), cancelled: { false })
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: copy.reply)["result"], edited)
        XCTAssertFalse(copy.changed)
        let path = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".mpcharacter")
        defer { try? FileManager.default.removeItem(at: path) }
        try await studio("save", ["recipe": recipe, "outputPath": .string(path.path)])
        let opened = try await studio("open", ["inputPath": .string(path.path)])
        XCTAssertEqual(opened["recipe"], recipe)
        let native = try StudioCharacter(.theo).applyingBreastDynamicsPatch(JSONEncoder().encode(patch))
        XCTAssertEqual(try Data(contentsOf: path), try native.encoded())

        let changed = try await studio("recipe", ["recipe": recipe, "changes": .object([
            "breastDynamics": .object(["right": .null, "enabled": .bool(false), "left": .object(["support": .double(0.3)])])
        ])])
        let relinked = try XCTUnwrap(changed["recipe"])
        XCTAssertEqual(relinked["version"]?.intValue, 2)
        XCTAssertNil(relinked["breastDynamics"]?["right"])
        XCTAssertEqual(relinked["breastDynamics"]?["enabled"]?.boolValue, false)
        XCTAssertEqual(relinked["breastDynamics"]?["left"]?["frequency"]?.doubleValue, 3.25)
        XCTAssertEqual(relinked["breastDynamics"]?["left"]?["support"]?.doubleValue, 0.3)
        let cleared = try await studio("recipe", ["recipe": relinked, "changes": .object(["breastDynamics": .null])])
        XCTAssertEqual(cleared["recipe"], original)

        let bad: [JSONValue] = [
            .bool(true), .object(["enable": .bool(true)]), .object(["garmentSupport": .double(1.01)]),
            .object(["left": .null]), .object(["right": .object(["tilt": .int(5)])]),
            .object(["shape": .object(["spacing": .double(-1.2)])]), .object(["shape": .object(["depth": .int(1)])]),
            .object(["left": .object(["travel": .array([.int(0), .int(0), .int(1)])])])
        ]
        for patch in bad {
            try await studio("recipe", ["recipe": recipe, "changes": .object(["breastDynamics": patch])], fails: true)
        }
        var mismatch = try XCTUnwrap(recipe.objectValue)
        mismatch["version"] = .int(1)
        try await studio("recipe", ["recipe": .object(mismatch)], fails: true)
        let history = await host.readHistorySummary()
        XCTAssertFalse(history.canUndo)
    }

    func testStudioBakeReviewScriptAndHandAuthoredProtection() async throws {
        var source = DocumentSnapshot.makeEmpty()
        let rig = SkeletonResource.makeTwoBoneRig(upperLength: 0.1, lowerLength: 0.08)
        let root = rig.joints[0], tip = rig.joints[2]
        source.skeletons[rig.id] = rig
        let keys = [Keyframe(tick: 0, value: .vec3(.zero), interpolation: .linear),
                    Keyframe(tick: TimeClock.secondsToTicks(0.5), value: .vec3([0.15,0,0]), interpolation: .linear)]
        let clip = AnimationClip(name: "Move", fps: 24, endFrame: 24, tracks: [
            AnimationTrack(target: .jointTranslation(rig.id, root.id), keyframes: keys)])
        source.clips[clip.id] = clip
        try await host.replaceDocument(snapshot: source, selection: .init(), fileURL: nil)
        let args: [String: JSONValue] = [
            "skeleton": .string(rig.id.uuidString), "joint": .string(tip.id.uuidString), "clip": .string(clip.name),
            "controls": .object(["frequency": .double(4.25), "tiltDegrees": .double(5.5)])
        ]
        XCTAssertTrue(MCPToolGuide.onlyLooks("character_studio_review_bake"))
        try await studio("bake", args, fails: true)
        for extra: [String: JSONValue] in [
            ["controls": .object(["travel": .array([.int(0), .int(1)])])],
            ["controls": .object(["damping": .int(0)])], ["controls": .object(["gravity": .double(1)])],
            ["controls": .object(["support": .null])], ["joint": .string(root.name)], ["clip": .string("missing")]
        ] { try await studio("review_bake", args.merging(extra) { $1 }, fails: true) }
        let review = try await studio("review_bake", args)
        XCTAssertEqual(review["before"]?["clipID"]?.stringValue, clip.id.uuidString)
        XCTAssertEqual(review["after"]?["controls"]?["frequency"]?.doubleValue, 4.25)
        let token = try XCTUnwrap(review["checkpoint"])
        try await studio("apply", ["checkpoint": token, "accept": .bool(false)], fails: true)
        let before = await host.readSnapshot()
        XCTAssertEqual(before.semanticHash(), source.semanticHash())
        let accept = ["checkpoint": token, "accept": JSONValue.bool(true)]
        try await studio("apply", accept)
        try await studio("apply", accept, fails: true)
        let after = await host.readSnapshot()
        XCTAssertEqual(after.clips[clip.id], clip)
        let take = try XCTUnwrap(after.renderSettings.activeClipID)
        XCTAssertEqual(review["after"]?["clipID"]?.stringValue, take.uuidString)
        XCTAssertEqual(after.clips[take]?.tracks.count, clip.tracks.count + 2)
        var native = DynamicBone()
        native.frequency = 4.25
        native.tiltDegrees = 5.5
        let solve = try DynamicMotion(scene: source, rigID: rig.id, clipID: clip.id, controls: [.init(tip.id, settings: native)])
        let script = MCPScriptTools(folder: nil, isConfined: true)
        let payload = try JSONEncoder().encode(args)
        XCTAssertThrowsError(try script.prepare("character_studio_review_bake", settings: payload))
        let settings = try script.prepare("character_studio_bake", settings: payload)
        let copy = try script.run("character_studio_bake", settings: settings.settings, scene: source, selection: .init(), cancelled: { false })
        XCTAssertTrue(copy.changed)
        for scene in [after, copy.scene] {
            let id = try XCTUnwrap(scene.renderSettings.activeClipID)
            XCTAssertEqual(scene.clips[clip.id], clip)
            XCTAssertEqual(scene.skeletons[rig.id]?.bodyDynamics?.first?.settings, native)
            for frame in 0...24 {
                let tick = clip.tick(atFrame: frame)
                let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: id, tick: tick)
                let actual = try XCTUnwrap(pose.jointTranslations[tip.id])
                let expected = try XCTUnwrap(solve.transforms(at: tick)[tip.id])
                XCTAssertLessThan(simd_distance(actual, expected.translation), 1e-7)
            }
        }
        _ = try await host.undo()
        let undone = await host.readSnapshot()
        XCTAssertEqual(undone.semanticHash(), source.semanticHash())

        var locked = source
        locked.skeletons[rig.id]?.rigAuthoring = RigAuthoring(lockedJoints: [tip.id])
        try await host.replaceDocument(snapshot: locked, selection: .init(), fileURL: nil)
        try await studio("review_bake", args, fails: true)
        var hand = after
        let index = try XCTUnwrap(hand.clips[take]?.tracks.firstIndex { $0.target == .jointTranslation(rig.id, tip.id) })
        hand.clips[take]?.tracks[index].keyframes[3].value = .vec3([0.01,0,0])
        try await host.replaceDocument(snapshot: hand, selection: .init(), fileURL: nil)
        try await studio("review_bake", args.merging(["clip": .string(take.uuidString)]) { $1 }, fails: true)
    }
}

extension CharacterToolTests {
    func testStudioDynamicsInspectionAndBoundRigLock() async throws {
        let edited = try await studio("recipe", ["preset": .string("Theo"), "changes": .object([
            "name": .string("Vale"), "motion": .string("wave"), "wearsHair": .bool(false),
            "breastDynamics": .object(["armContact": .bool(false), "shape": .object(["projection": .double(0.32)])])
        ])])
        let add = try await studio("review_add", ["recipe": try XCTUnwrap(edited["recipe"])])
        try await studio("apply", ["checkpoint": try XCTUnwrap(add["checkpoint"]), "accept": .bool(true)])
        let current = await host.readSnapshot()
        let inspect = try await studio("inspect", ["character": .string("Vale")])
        let rig = try XCTUnwrap(current.skeletons.values.first)
        XCTAssertEqual(inspect["bones"]?.intValue, rig.joints.count)
        XCTAssertEqual(inspect["bodyDynamics"]?.arrayValue?.count, 2)
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(rig.bodyDynamics)), inspect["bodyDynamics"])
        let clip = try XCTUnwrap(current.clips.values.first { $0.name.hasSuffix("Wave") })
        let args: [String: JSONValue] = [
            "skeleton": .string(rig.name), "joint": .string("Breast.L"), "clip": .string(clip.id.uuidString),
            "controls": .object(["support": .double(0.76)])
        ]
        let review = try await studio("review_bake", args)
        XCTAssertEqual(review["characterID"], add["characterID"])
        XCTAssertEqual(review["after"]?["controls"]?["support"]?.doubleValue, 0.76)
        XCTAssertEqual(review["after"]?["controls"]?["travel"], review["before"]?["controls"]?["travel"])
        var locked = current
        locked.collections[current.rootCollectionID]?.locked = true
        try await host.replaceDocument(snapshot: locked, selection: .init(), fileURL: nil)
        try await studio("review_bake", args, fails: true)
        try await studio("apply", ["checkpoint": try XCTUnwrap(review["checkpoint"]), "accept": .bool(true)], fails: true)
        let history = await host.readHistorySummary()
        XCTAssertFalse(history.canUndo)
    }
}

extension CharacterToolTests {
    func testStudioShapeLocksResetAndScript() async throws {
        var draft = StudioCharacter(.theo)
        draft.wearsHair = false
        draft.breastDynamics = .init()
        let recipe = try JSONDecoder().decode(JSONValue.self, from: draft.encoded())
        let args: [String: JSONValue] = [
            "recipe": recipe,
            "values": .object(["Waist": .double(-0.3), "Chest depth": .double(0.19), "Upper arm": .double(1.15)])
        ]
        let result = try await studio("shape", args)
        XCTAssertEqual(result["controls"]?.objectValue?.count, StudioCharacter.BodyFeature.allCases.count)
        XCTAssertEqual(result["controls"]?["Knee"]?["min"]?.doubleValue, 0.42)
        let shaped = try XCTUnwrap(result["recipe"])
        let script = MCPScriptTools(folder: nil, isConfined: true)
        let input = try script.prepare("character_studio_shape", settings: JSONEncoder().encode(args))
        let copy = try script.run("character_studio_shape", settings: input.settings, scene: .makeEmpty(), selection: .init(), cancelled: { false })
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: copy.reply)["result"], result)
        draft[shape: .waist] = -0.3
        draft[shape: .chestDepth] = 0.19
        draft[shape: .upperArm] = 1.15
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: draft.encoded()), shaped)
        let reset = try await studio("shape", ["recipe": shaped, "locked": .array([.string("Waist")]),
                                                "reset": .array([.string("Waist"), .string("Upper arm")])])
        XCTAssertEqual(reset["controls"]?["Waist"]?["value"]?.doubleValue, -0.3)
        XCTAssertEqual(reset["controls"]?["Waist"]?["locked"]?.boolValue, true)
        XCTAssertEqual(reset["controls"]?["Upper arm"]?["value"]?.doubleValue, 1)
        for bad: [String: JSONValue] in [
            ["values": .object(["Knee": .double(0.59)])], ["values": .object(["ChestDepth": .int(0)])],
            ["locked": .array([.string("Upper arm")])], ["reset": .array([.string("Waist"), .string("Waist")])]
        ] { try await studio("shape", args.merging(bad) { $1 }, fails: true) }
    }

    func testStudioFacePresetsReplaceOnlyShapeBeforeOverridesAcrossHosts() async throws {
        var draft = StudioCharacter(.mira)
        draft[contour: true].jaw = 0.2
        draft.faceDepth.nose = -0.1
        draft.fittings.outerwear = .jacket
        draft.fittings.gloves = true
        draft.fittings.boots = true
        draft.motion = .wave
        draft.look([0.4, -0.2], left: false)
        try draft.editFace(.add(draft.baseFacePose), frame: 9, last: 79)
        try draft.editHand(.add(.init(.point)), left: true, frame: 9, last: 79)
        XCTAssertNotEqual(draft.face[.definition], 0)
        XCTAssertNotEqual(draft.face[.lowerLashes], 0)
        let recipe = try JSONDecoder().decode(JSONValue.self, from: draft.encoded())
        let script = MCPScriptTools(folder: nil, isConfined: true)
        let name = "character_studio_recipe"
        func run(_ fields: [String: JSONValue], expected: StudioCharacter, line: UInt = #line) async throws {
            let args = fields.merging(["recipe": recipe]) { $1 }
            let live = try await studio("recipe", args)
            let input = try script.prepare(name, settings: JSONEncoder().encode(args))
            let result = try script.run(name, settings: input.settings, scene: .makeEmpty(), selection: .init(), cancelled: { false })
            XCTAssertFalse(result.changed, line: line)
            let copy = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: result.reply)["result"])
            XCTAssertEqual(live, copy, line: line)
            let reopened = try StudioCharacter.read(JSONEncoder().encode(XCTUnwrap(live["recipe"])))
            XCTAssertEqual(reopened, expected, line: line)
            if fields["facePreset"] == .string("classic") {
                XCTAssertEqual(reopened.face[.definition], 0, line: line)
                XCTAssertEqual(reopened.face[.lowerLashes], 0, line: line)
            }
        }
        let sliders: JSONValue = .object(["face": .object(["settings": .object(["eyeTilt": .double(0.2)])])])
        for preset in FaceShape.Preset.allCases {
            var expected = draft
            expected.face = preset.face
            try await run(["facePreset": .string(preset.rawValue)], expected: expected)
            expected.face[.eyeTilt] = 0.2
            try await run(["facePreset": .string(preset.rawValue), "changes": sliders], expected: expected)
        }
        var natural = draft
        natural.face = FaceShape()
        try await run(["facePreset": .string("natural")], expected: natural)
        var sparse = draft
        sparse.face[.eyeTilt] = 0.2
        try await run(["changes": sliders], expected: sparse)
        for bad: [String: JSONValue] in [
            ["facePreset": .string("unknown")],
            ["facePreset": .string("natural"), "changes": .object(["face": .object(["style": .string("anime")])])],
            ["facePreset": .string("natural"), "changes": .object(["face": .object(["settings": .object(["definition": .double(0.3)])])])]
        ] {
            try await studio("recipe", bad.merging(["recipe": recipe]) { $1 }, fails: true)
        }
        let history = await host.readHistorySummary()
        XCTAssertFalse(history.canUndo)
    }

    func testStudioDiscoversSupportedSlidersAndIndependentStandingEyes() async throws {
        for preset in [StudioCharacter.Preset.theo, .mira] {
            let native = StudioCharacter(preset)
            let start = try await studio("recipe", ["preset": .string(preset.rawValue)])
            let sliders = try XCTUnwrap(start["faceSettings"]?.objectValue)
            XCTAssertEqual(Set(sliders.keys), Set(native.face.supportedSettings.map(\.rawValue)))
            for setting in native.face.supportedSettings { XCTAssertEqual(sliders[setting.rawValue]?.doubleValue, native.face[setting]) }
            let savedRight = try XCTUnwrap(start["rightEye"]?["gaze"])
            let args: [String: JSONValue] = ["recipe": try XCTUnwrap(start["recipe"]), "changes": .object([
                "gaze": .double(0.15), "rightLook": savedRight,
                "customization": .object(["lookUp": .double(-0.2), "asymmetricSmile": .double(0.41)]),
                "contours": .object(["left": .object(["jaw": .double(0.25)])]),
                "profileSculpt": .object(["nose": .double(0.3)])
            ])]
            let script = MCPScriptTools(folder: nil, isConfined: true)
            let input = try script.prepare("character_studio_recipe", settings: JSONEncoder().encode(args))
            let copy = try script.run("character_studio_recipe", settings: input.settings, scene: .makeEmpty(), selection: .init(), cancelled: { false })
            let edited = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: copy.reply)["result"])
            let live = try await studio("recipe", args)
            XCTAssertEqual(live, edited)
            XCTAssertEqual(edited["leftEye"]?["gaze"]?.arrayValue?.compactMap(\.doubleValue), [0.15, -0.2])
            XCTAssertEqual(edited["rightEye"], start["rightEye"])
            XCTAssertEqual(edited["face"]?["smileR"], start["face"]?["smileR"])
            XCTAssertEqual(edited["face"]?["smileL"]?.doubleValue, native.smile + 0.41)
            let relinked = try await studio("recipe", ["recipe": try XCTUnwrap(edited["recipe"]), "changes": .object(["rightLook": .null])])
            XCTAssertEqual(relinked["leftEye"], relinked["rightEye"])
        }
    }

    func testStudioKeyGestureSelectionStartsFreshButSparseEditsKeepAngles() async throws {
        var original = StudioCharacter(.theo)
        original.wearsHair = false
        original.motion = .wave
        var tuned = StudioCharacter.Fingers()
        tuned.curl = 0.4; tuned.spread = -0.17; tuned.thumb = 0.22
        tuned[.index, axis: 1] = 37
        let fist = StudioCharacter.HandCue(.fist, fingers: tuned, only: .index)
        let last = try await StudioWork.run { [original] in
            var model = StudioCharacter.Preview()
            let source = try model.prepare(original, animated: true)
            return try XCTUnwrap(source.clipID.flatMap { source.scene.clips[$0]?.endFrame })
        }
        try original.editHand(.add(fist), left: true, frame: 7, last: last)
        try original.editHand(.add(.init(.hold)), left: true, frame: 16, last: last)
        try original.editHand(.add(.init(.point)), left: false, frame: 7, last: last)
        let args: [String: JSONValue] = [
            "recipe": try JSONDecoder().decode(JSONValue.self, from: original.encoded()),
            "track": .string("hand"), "side": .string("left"), "action": .string("replace"), "frame": .int(7)
        ]
        func check(_ cue: JSONValue, _ expected: StudioCharacter.HandCue, script: Bool = false,
                   line: UInt = #line) async throws {
            let fields = args.merging(["cue": cue]) { $1 }
            let reply: JSONValue
            if script {
                let copy = MCPScriptTools(folder: nil, isConfined: true)
                let name = "character_studio_keys"
                let input = try copy.prepare(name, settings: JSONEncoder().encode(fields))
                let result = try copy.run(name, settings: input.settings, scene: .makeEmpty(), selection: .init(), cancelled: { false })
                reply = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: result.reply)["result"])
            } else {
                reply = try await studio("keys", fields)
            }
            var native = original
            try native.editHand(.replace(frame: 7, with: expected), left: true, frame: 7, last: last)
            let reopened = try StudioCharacter.read(JSONEncoder().encode(XCTUnwrap(reply["recipe"])))
            XCTAssertEqual(reopened, native, line: line)
            XCTAssertEqual(reopened.handKeys(left: true, last: last).map(\.frame), [7, 16], line: line)
            XCTAssertEqual(reopened.handKeys(left: false, last: last), original.handKeys(left: false, last: last), line: line)
        }
        try await check(.object(["gesture": .string("open")]), .init(.open, only: .index))
        try await check(.object(["gesture": .string("source")]), .init(nil, only: .index), script: true)
        try await check(.object(["gesture": .null]), .init(nil, only: .index))
        let patch: JSONValue = .object(["angles": .object(["Index": .object(["0": .int(12)])])])
        var fresh = StudioCharacter.Fingers()
        fresh[.index, axis: 0] = 12
        try await check(.object(["gesture": .string("fist"), "fingers": patch]),
                        .init(.fist, fingers: fresh, only: .index), script: true)
        tuned[.index, axis: 0] = 12
        try await check(.object(["fingers": patch]), .init(.fist, fingers: tuned, only: .index))
        for bad: JSONValue in [.object(["gesture": .string("source"), "fingers": patch]), .object(["gesture": .string("hip")])] {
            try await studio("keys", args.merging(["cue": bad]) { $1 }, fails: true)
        }
    }

    func testStudioKeysFaceEyesHandsAndPose() async throws {
        var draft = StudioCharacter(.theo)
        draft.wearsHair = false
        draft.motion = .wave
        var recipe = try JSONDecoder().decode(JSONValue.self, from: draft.encoded())
        let face = try await studio("keys", ["recipe": recipe, "track": .string("face"), "action": .string("add"),
                                             "frame": .int(7), "cue": .object(["smileL": .double(0.65)])])
        let last = try XCTUnwrap(face["lastFrame"]?.intValue)
        XCTAssertEqual(face["sample"]?["smileL"]?.doubleValue, 0.65)
        recipe = try XCTUnwrap(face["recipe"])
        let eyeArgs: [String: JSONValue] = [
            "recipe": recipe, "track": .string("eye"), "side": .string("right"), "action": .string("add"),
            "frame": .int(7), "cue": .object(["gaze": .array([.double(-0.24), .double(0.11)])])
        ]
        let script = MCPScriptTools(folder: nil, isConfined: true)
        let input = try script.prepare("character_studio_keys", settings: JSONEncoder().encode(eyeArgs))
        let copy = try script.run("character_studio_keys", settings: input.settings, scene: .makeEmpty(), selection: .init(), cancelled: { false })
        recipe = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: copy.reply)["result"]?["recipe"])
        let path = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".mpcharacter")
        defer { try? FileManager.default.removeItem(at: path) }
        try await studio("save", ["recipe": recipe, "outputPath": .string(path.path)])
        let opened = try await studio("open", ["inputPath": .string(path.path)])
        XCTAssertEqual(opened["recipe"], recipe)
        let replay = try await studio("preview", ["recipe": try XCTUnwrap(opened["recipe"]), "frame": .int(7), "capture": .bool(false)])
        XCTAssertEqual(replay["face"]?["smileL"]?.doubleValue, 0.65)
        XCTAssertEqual(replay["face"]?["smileR"], opened["face"]?["smileR"])
        XCTAssertEqual(replay["rightEye"]?["gaze"], eyeArgs["cue"]?["gaze"])
        XCTAssertEqual(replay["leftEye"], opened["leftEye"])
        let arm = try await studio("keys", ["recipe": recipe, "track": .string("rightWrist"), "action": .string("add"),
                                            "frame": .int(7), "cue": .object(["degrees": .object(["bend": .int(23)])])])
        XCTAssertEqual(arm["axes"]?["bend"]?["max"]?.intValue, 55)
        let hand = try await studio("keys", [
            "recipe": try XCTUnwrap(arm["recipe"]), "track": .string("hand"), "side": .string("left"),
            "action": .string("add"), "frame": .int(9), "cue": .object(["gesture": .string("fist")])
        ])
        let digits = try XCTUnwrap(hand["digits"]?.arrayValue)
        XCTAssertEqual(digits.compactMap { $0["name"]?.stringValue }, HandModel.Finger.allCases.map(\.bone))
        XCTAssertEqual(digits.compactMap { $0["only"]?.intValue }, [0, 1, 2, 3, 4])
        XCTAssertEqual(digits.first?["degrees"]?.arrayValue?.last?["max"]?.intValue, 75)
        XCTAssertEqual(digits.last?["degrees"]?.arrayValue?.last?["min"]?.intValue, -30)
        XCTAssertEqual(hand["gestures"]?.arrayValue?.compactMap(\.stringValue), ["source"] + HandPose.Ready.allCases.filter { $0 != .hip }.map(\.rawValue))
        let moved = try await studio("keys", [
            "recipe": try XCTUnwrap(hand["recipe"]), "track": .string("face"), "action": .string("replace"),
            "frame": .int(14), "fromFrame": .int(7), "cue": .object(["jaw": .double(0.3)])
        ])
        let final = try StudioCharacter.read(JSONEncoder().encode(try XCTUnwrap(moved["recipe"])))
        XCTAssertEqual(final.faceKeys(last: last).map(\.frame), [14])
        XCTAssertEqual(final.facePose(frame: 14, last: last).smileL, 0.65)
        XCTAssertEqual(final.facePose(frame: 14, last: last).jaw, 0.3)
        XCTAssertEqual(final.eyeSample(left: false, frame: 7, last: last).gaze, [-0.24, 0.11])
        XCTAssertTrue(final.eyeKeys(left: true, last: last).isEmpty)
        XCTAssertEqual(final.poseOffset(.rightWrist, frame: 7, last: last)[.bend], 23)
        XCTAssertEqual(final.handKeys(left: true, last: last).first?.cue.gesture, .fist)
        let cleared = try await studio("keys", ["recipe": try XCTUnwrap(moved["recipe"]), "track": .string("face"), "action": .string("clear")])
        XCTAssertTrue(cleared["keys"]?.arrayValue?.isEmpty == true)
        let deleted = try await studio("keys", ["recipe": recipe, "track": .string("eye"), "side": .string("right"),
                                                "action": .string("delete"), "frame": .int(7)])
        XCTAssertEqual(deleted["recipe"], face["recipe"])
        for bad: [String: JSONValue] in [
            ["side": .string("other")], ["track": .string("head")], ["action": .string("clear")],
            ["frame": .int(Int64(last + 1))], ["cue": .object(["blink": .double(0.5)])], ["recipe": recipe]
        ] { try await studio("keys", eyeArgs.merging(bad) { $1 }, fails: true) }
        let history = await host.readHistorySummary()
        XCTAssertFalse(history.canUndo)
    }
}

extension CharacterToolTests {
    func testStudioGuideLockThroughRefitReopenAndScript() async throws {
        let name = "Side Locks"
        let script = MCPScriptTools(folder: nil, isConfined: true)
        func scripted(_ args: [String: JSONValue]) throws -> JSONValue {
            let tool = "character_studio_groom"
            let input = try script.prepare(tool, settings: JSONEncoder().encode(args))
            let copy = try script.run(tool, settings: input.settings, scene: .makeEmpty(), selection: .init(), cancelled: { false })
            XCTAssertFalse(copy.changed)
            return try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: copy.reply)["result"])
        }
        var draft = StudioCharacter(.mira)
        let recipe = try JSONDecoder().decode(JSONValue.self, from: draft.encoded())
        let stroke: [String: JSONValue] = ["recipe": recipe, "layer": .string(name), "guides": .array([.int(0)]),
            "side": .string("left"), "mirror": .bool(true), "sweep": .from(SIMD3<Double>(0.25, 0, 0.1))]
        let styled = try await studio("groom", stroke)
        XCTAssertEqual(try scripted(stroke), styled)
        let lock: [String: JSONValue] = ["recipe": try XCTUnwrap(styled["recipe"]), "layer": .string(name),
            "guides": .array([.int(0)]), "locked": .bool(true)]
        let locked = try await studio("groom", lock)
        XCTAssertEqual(try scripted(lock), locked)
        let held = try XCTUnwrap(locked["recipe"])
        XCTAssertEqual(held["version"]?.intValue, 6)
        let base: [String: JSONValue] = ["recipe": held, "layer": .string(name)]
        let both: JSONValue = .array([.int(1), .int(0)])
        let blocked: [[String: JSONValue]] = [
            ["guides": both, "tip": .from(SIMD3<Double>.zero)],
            ["guides": both, "side": .string("right"), "bend": .from(SIMD3<Double>.zero)],
            ["guides": both, "side": .string("right"), "mirror": .bool(true), "lengthDelta": .double(0.1)],
            ["guides": both, "side": .string("left"), "clearComb": .bool(true)],
            ["reset": .bool(true)], ["locked": .bool(false)], ["guides": both, "locked": .bool(false), "tip": .from(SIMD3<Double>.zero)]
        ]
        for change in blocked {
            let args = base.merging(change) { $1 }
            try await studio("groom", args, fails: true)
            XCTAssertThrowsError(try scripted(args))
        }
        let next = base.merging(["guides": .array([.int(1)]), "tip": .from(SIMD3<Double>(0.03, 0, 0))]) { $1 }
        let neighbor = try await studio("groom", next)
        XCTAssertEqual(try scripted(next), neighbor)
        let update = try await studio("recipe", ["recipe": try XCTUnwrap(neighbor["recipe"]), "changes": .object(["head": .double(0.185)])])
        let path = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".mpcharacter")
        defer { try? FileManager.default.removeItem(at: path) }
        try await studio("save", ["recipe": try XCTUnwrap(update["recipe"]), "outputPath": .string(path.path)])
        let opened = try await studio("open", ["inputPath": .string(path.path)])
        let restored = try XCTUnwrap(opened["recipe"])
        draft[groom: name].comb([0], side: .left, mirror: true, sweep: [0.25, 0, 0.1])
        draft[groom: name].setLocked(true, guides: [0])
        draft[groom: name][tip: 1] = [0.03, 0, 0]
        draft.head = 0.185
        XCTAssertEqual(restored, try JSONDecoder().decode(JSONValue.self, from: draft.encoded()))
        let layer = try await StudioWork.run { [draft] in
            var model = StudioCharacter.Preview()
            return try XCTUnwrap(model.prepare(draft, animated: false).fittedLayers.first { $0.name == name })
        }
        for side in [StudioCharacter.Groom.Side.left, .right] {
            let args: [String: JSONValue] = ["recipe": restored, "layer": .string(name), "side": .string(side.rawValue.lowercased())]
            let result = try await studio("groom", args)
            XCTAssertEqual(try scripted(args), result)
            let lines = try XCTUnwrap(result["guides"]?.arrayValue)
            XCTAssertEqual(lines.compactMap { $0["locked"]?.boolValue }, [true, false, false])
            XCTAssertEqual(lines.map { $0["points"]?.arrayValue?.compactMap(\.vec3Value) ?? [] }, draft[groom: name].lines(in: layer, side: side))
        }
        var unlock = lock
        unlock["recipe"] = held
        unlock["locked"] = .bool(false)
        let released = try await studio("groom", unlock)
        XCTAssertEqual(try scripted(unlock), released)
        XCTAssertEqual(released["recipe"], styled["recipe"])
    }

    func testStudioMirroredGroomEditsKeepRootsAndNativeOffsets() async throws {
        var draft = StudioCharacter(.mira)
        let recipe = try JSONDecoder().decode(JSONValue.self, from: draft.encoded())
        let name = "Side Locks"
        let list = try await studio("groom", ["recipe": recipe])
        XCTAssertTrue(list["layers"]?.arrayValue?.contains { $0["name"]?.stringValue == name } == true)
        let args: [String: JSONValue] = [
            "recipe": recipe, "layer": .string(name), "side": .string("left"),
            "numbers": .object(["curl": .double(0.33)]), "guides": .array([.int(0), .int(1)]),
            "tip": .from(SIMD3<Double>(0.01, 0.04, -0.02)), "sweep": .from(SIMD3<Double>(0.12, 0.03, 0.02)),
            "lengthDelta": .double(0.12), "mirror": .bool(true)
        ]
        let script = MCPScriptTools(folder: nil, isConfined: true)
        let input = try script.prepare("character_studio_groom", settings: JSONEncoder().encode(args))
        let copy = try script.run("character_studio_groom", settings: input.settings, scene: .makeEmpty(), selection: .init(), cancelled: { false })
        let result = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: copy.reply)["result"])
        let edited = try XCTUnwrap(result["recipe"])
        XCTAssertEqual(result["settings"]?["curl"]?["value"]?.doubleValue, 0.33)
        XCTAssertEqual(result["guides"]?.arrayValue?.first?["length"]?.doubleValue, 1.12)
        draft[groom: name].numbers["curl"] = 0.33
        for i in [0, 1] { draft[groom: name][guide: i, side: .left, bend: false] = [0.01, 0.04, -0.02] }
        draft[groom: name].comb([0, 1], side: .left, mirror: true, sweep: [0.12, 0.03, 0.02], length: 0.12)
        XCTAssertEqual(edited, try JSONDecoder().decode(JSONValue.self, from: draft.encoded()))
        let right = try await studio("groom", ["recipe": edited, "layer": .string(name), "side": .string("right")])
        let first = try XCTUnwrap(right["guides"]?.arrayValue?.first)
        XCTAssertEqual(first["combed"]?.boolValue, true)
        XCTAssertEqual(first["tip"]?.vec3Value, .zero)
        let leftRoot = try XCTUnwrap(result["guides"]?.arrayValue?.first?["points"]?.arrayValue?.first?.vec3Value)
        XCTAssertEqual(first["points"]?.arrayValue?.first?.vec3Value, SIMD3(-leftRoot.x, leftRoot.y, leftRoot.z))
        // Change the underlying head, then reopen. Preserve offsets while
        // comparing the resulting geometry with freshly fitted native guides.
        let updated = try await studio("recipe", ["recipe": edited, "changes": .object(["head": .double(0.185)])])
        draft.head = 0.185
        let path = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".mpcharacter")
        defer { try? FileManager.default.removeItem(at: path) }
        try await studio("save", ["recipe": try XCTUnwrap(updated["recipe"]), "outputPath": .string(path.path)])
        let reopened = try await studio("open", ["inputPath": .string(path.path)])
        XCTAssertEqual(reopened["recipe"], try JSONDecoder().decode(JSONValue.self, from: draft.encoded()))
        let fitted = try await StudioWork.run { [draft] in
            var model = StudioCharacter.Preview()
            let source = try model.prepare(draft, animated: false)
            return try XCTUnwrap(source.fittedLayers.first { $0.name == name })
        }
        for side in [StudioCharacter.Groom.Side.left, .right] {
            let refit = try await studio("groom", [
                "recipe": try XCTUnwrap(reopened["recipe"]), "layer": .string(name), "side": .string(side.rawValue.lowercased())
            ])
            let guides = try XCTUnwrap(refit["guides"]?.arrayValue)
            let points = guides.map { $0["points"]?.arrayValue?.compactMap(\.vec3Value) ?? [] }
            XCTAssertEqual(points, draft[groom: name].lines(in: fitted, side: side))
            XCTAssertEqual(guides.first?["combed"]?.boolValue, true)
            XCTAssertEqual(guides.first?["tip"]?.vec3Value, draft[groom: name][guide: 0, side: side, bend: false])
            XCTAssertEqual(guides.first?["length"]?.doubleValue, 1.12)
        }
        let reset = try await studio("groom", ["recipe": edited, "layer": .string(name), "reset": .bool(true)])
        XCTAssertEqual(reset["recipe"], recipe)
        for bad: [String: JSONValue] in [["guides": .array([.int(0), .int(0)])], ["side": .string("linked")],
                                         ["numbers": .object(["locks": .double(0.5)])], ["layer": .string("Missing")]] {
            try await studio("groom", args.merging(bad) { $1 }, fails: true)
        }
    }
}

extension CharacterToolTests {
    func testStudioFitPosePiecesAndHemAreDisposable() async throws {
        var draft = StudioCharacter(.theo)
        draft.motion = .wave
        draft.wearsHair = false
        draft.fittings.outerwear = .jacket
        draft.fittings.gloves = true
        draft.fittings.boots = true
        draft.fittings.leftHand = .fist
        let recipe = try JSONDecoder().decode(JSONValue.self, from: draft.encoded())
        let args: [String: JSONValue] = ["recipe": recipe, "frame": .int(36), "garment": .string("jacket"),
                                         "region": .string("Left sleeve"), "coverage": .string("keys")]
        let result = try await studio("fit", args)
        let pieces = try XCTUnwrap(result["pieces"]?.arrayValue)
        XCTAssertEqual(Set(pieces.compactMap { $0["kind"]?.stringValue }), ["boots", "jacket", "gloves"])
        let native = try await StudioWork.run { [draft] in
            var model = StudioCharacter.Preview()
            return try model.clothing(draft, frame: 36)
        }
        for item in native.pieces {
            let match = try XCTUnwrap(pieces.first { $0["kind"]?.stringValue == item.kind.rawValue })
            XCTAssertEqual(match["fabric"]?["inside"]?.intValue, item.fabric.inside)
            XCTAssertEqual(match["trim"]?["pairs"]?.intValue, item.trim.pairs)
            XCTAssertEqual(try XCTUnwrap(match["fabric"]?["minimumMM"]?.doubleValue), item.fabric.minimumMM, accuracy: 1e-6)
        }
        XCTAssertEqual(result["rows"]?.arrayValue?.map { $0["frame"]?.intValue }, [36])
        // Independent native optimizations may choose different eligible
        // offsets. Remeasure the exact returned proposal on a fresh model.
        XCTAssertGreaterThan(try XCTUnwrap(result["moved"]?.intValue), 0)
        XCTAssertLessThanOrEqual(try XCTUnwrap(result["maximumMM"]?.doubleValue), 6.02)
        let proposal = try XCTUnwrap(result["proposal"])
        let proposed = try await StudioWork.run { try StudioCharacter.read(JSONEncoder().encode(proposal)) }
        XCTAssertEqual(proposal, try JSONDecoder().decode(JSONValue.self, from: proposed.encoded()))
        let replay = try await StudioWork.run {
            var model = StudioCharacter.Preview()
            return try model.clothing(proposed, frame: 36)
        }
        for piece in replay.pieces {
            let original = try XCTUnwrap(native.pieces.first { $0.kind == piece.kind })
            if piece.kind == .jacket {
                XCTAssertLessThan(piece.crossed, original.crossed)
                XCTAssertLessThanOrEqual(piece.lengthMM, original.lengthMM)
                XCTAssertEqual(piece.fabric.crossed, result["trial"]?["fabric"]?["crossed"]?.intValue)
                XCTAssertEqual(piece.trim.crossed, result["trial"]?["trim"]?["crossed"]?.intValue)
                XCTAssertEqual(piece.fabric.inside, result["trial"]?["fabric"]?["inside"]?.intValue)
            } else {
                XCTAssertEqual(piece.fabric.inside, original.fabric.inside)
                XCTAssertEqual(piece.trim.crossed, original.trim.crossed)
            }
        }
        let reset = try await studio("fit", ["recipe": proposal, "action": .string("reset"), "garment": .string("jacket")])
        XCTAssertEqual(reset["proposal"], recipe)

        let script = MCPScriptTools(folder: nil, isConfined: true)
        let hem: [String: JSONValue] = ["action": .string("hem"), "recipe": recipe, "frame": .int(36), "hemRoomMM": .int(4)]
        let input = try script.prepare("character_studio_fit", settings: JSONEncoder().encode(hem))
        let copy = try script.run("character_studio_fit", settings: input.settings, scene: .makeEmpty(), selection: .init(), cancelled: { false })
        let report = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: copy.reply)["result"])
        XCTAssertEqual(report["comparison"]?["frame"]?.intValue, 36)
        draft.hemRoomMM = 4
        XCTAssertEqual(report["proposal"], try JSONDecoder().decode(JSONValue.self, from: draft.encoded()))
        XCTAssertFalse(copy.changed)
        for invalid: [String: JSONValue] in [
            ["action": .string("measure"), "frame": .int(0)], ["garment": .string("shirt")], ["region": .string("Torso")],
            ["action": .string("hem"), "hemRoomMM": .int(7)], ["action": .string("motion"), "limitMM": .double(20)],
            ["action": .string("refine")], ["action": .string("wear"), "limitMM": .double(-1)]
        ] { try await studio("fit", invalid.merging(["recipe": recipe]) { $1 }, fails: true) }
        let history = await host.readHistorySummary()
        XCTAssertFalse(history.canUndo)
    }
}

extension CharacterToolTests {
    func testStudioShirtMotionKeepsTheLowerAuthoredLimit() async throws {
        try await checkStudioMotionLimits("Kai", detail: "medium", outerwear: "shirt", leftDepth: 0.0044064384)
    }

    func testStudioBlouseMotionKeepsTheLowerAuthoredLimit() async throws {
        try await checkStudioMotionLimits("Theo", detail: "high", outerwear: "blouse", leftDepth: 0.0050448384)
    }

    private func checkStudioMotionLimits(_ preset: String, detail: String, outerwear: String, leftDepth: Double) async throws {
        let changes: JSONValue = .object([
            "detail": .string(detail), "motion": .string("jump"), "customization": .object(["outerwear": .string(outerwear)]),
            "breastDynamics": .object([
                "shape": .object(["projection": .double(0.6)]), "garmentSupport": .int(0),
                "left": .object(["travel": .array([.double(0.018), .double(0.028), .double(0.014)])]),
                "right": .object(["travel": .array([.double(0.018), .double(0.028), .double(0.001)])])
            ])
        ])
        let response = try await studio("recipe", ["preset": .string(preset), "changes": changes])
        let recipe = try XCTUnwrap(response["recipe"])
        let draft = try StudioCharacter.read(JSONEncoder().encode(recipe))
        let authored = try XCTUnwrap(draft.breastDynamics)
        XCTAssertEqual(authored.left.travel, [0.018, 0.028, 0.014])
        XCTAssertEqual(authored.right?.travel, [0.018, 0.028, 0.001])
        let preview = try await studio("preview", ["recipe": recipe, "frame": .int(10), "size": .int(96)])
        XCTAssertEqual(preview["size"]?.intValue, 96)
        let review = try await studio("review_add", ["recipe": recipe])
        let pending = await host.readSnapshot()
        XCTAssertTrue(pending.skeletons.isEmpty)
        try await studio("apply", ["checkpoint": try XCTUnwrap(review["checkpoint"]), "accept": .bool(true)])
        let inserted = await host.readSnapshot()
        let rig = try XCTUnwrap(inserted.skeletons.values.first)
        let controls = try XCTUnwrap(rig.bodyDynamics)
        let actor = try XCTUnwrap(review["characterID"])
        let inspection = try await studio("inspect", ["character": actor])
        XCTAssertEqual(inspection["bodyDynamics"], try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(controls)))
        XCTAssertEqual(controls.count, 2)
        let jump = try XCTUnwrap(inserted.clips.values.first { $0.name.hasSuffix("Jump") })
        for (name, depth) in [("Breast.L", leftDepth), ("Breast.R", 0.001)] {
            let joint = try XCTUnwrap(rig.joints.first { $0.name == name })
            let control = try XCTUnwrap(controls.first { $0.joint == joint.id })
            XCTAssertEqual(control.settings.travel.x, 0.018)
            XCTAssertEqual(control.settings.travel.y, 0.028)
            XCTAssertEqual(control.settings.travel.z, depth, accuracy: 1e-12)
            XCTAssertEqual(control.settings.support, 0)
        }
        let bake = try await studio("review_bake", [
            "skeleton": .string(rig.id.uuidString), "clip": .string(jump.id.uuidString),
            "joint": .string("Breast.R"), "controls": .object(["damping": .double(0.82)])
        ])
        XCTAssertEqual(bake["before"]?["controls"]?["travel"], bake["after"]?["controls"]?["travel"])
        let token = try XCTUnwrap(bake["checkpoint"])
        try await studio("apply", ["checkpoint": token, "accept": .bool(false)], fails: true)
        let unapproved = await host.readSnapshot()
        XCTAssertEqual(unapproved.semanticHash(), inserted.semanticHash())
        try await studio("apply", ["checkpoint": token, "accept": .bool(true)])
        let baked = await host.readSnapshot()
        XCTAssertEqual(baked.clips[jump.id], jump)
        let updated = try XCTUnwrap(baked.skeletons[rig.id]?.bodyDynamics)
        XCTAssertEqual(updated.map(\.settings.travel), controls.map(\.settings.travel))
        let take = try XCTUnwrap(baked.renderSettings.activeClipID.flatMap { baked.clips[$0] })
        XCTAssertNotEqual(take.id, jump.id)

        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: preset + ".glb")
        try await studio("export", ["character": actor, "outputPath": .string(url.path)], fails: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let report = try await studio("export", ["character": actor])
        XCTAssertTrue(try XCTUnwrap(report["report"]?.stringValue).contains("half frame"))
        let written = try await studio("export", ["character": actor, "outputPath": .string(url.path),
                                                  "acceptReview": try XCTUnwrap(report["reviewID"])])
        XCTAssertEqual(written["written"], .bool(true))
        let reopened = try GLBImporter.importGLB(data: Data(contentsOf: url)).snapshot
        let other = try XCTUnwrap(reopened.skeletons.values.first)
        XCTAssertNil(other.bodyDynamics)
        for clip in [jump, take] {
            let imported = try XCTUnwrap(reopened.clips.values.first { $0.name == clip.name })
            for control in controls {
                let joint = try XCTUnwrap(rig.joints.first { $0.id == control.joint })
                let twin = try XCTUnwrap(other.joints.first { $0.name == joint.name })
                let keys = try XCTUnwrap(clip.tracks.first { $0.target == .jointTranslation(rig.id, joint.id) }).keyframes
                let copy = try XCTUnwrap(imported.tracks.first { $0.target == .jointTranslation(other.id, twin.id) }).keyframes
                XCTAssertGreaterThanOrEqual(keys.count, 2 * (clip.endFrame - clip.startFrame) + 1)
                XCTAssertEqual(copy.count, keys.count)
                for (source, delivered) in zip(keys, copy) {
                    guard case .vec3(let local) = source.value, case .vec3(let output) = delivered.value else {
                        return XCTFail("Expected local helper translations")
                    }
                    XCTAssertLessThanOrEqual(abs(local.z - joint.restLocalTransform.translation.z), control.settings.travel.z + 1e-12)
                    XCTAssertLessThan(simd_distance(local, output), 1e-6)
                }
            }
        }
        _ = try await host.undo()
        let restored = await host.readSnapshot()
        XCTAssertEqual(restored.semanticHash(), inserted.semanticHash())
    }
}

extension CharacterToolTests {
    private func stamp(_ side: String, value: Int64 = 0, radius: Double = 0.8) -> JSONValue {
        .object(["side": .string(side), "x": .int(0), "y": .int(0), "radius": .double(radius), "value": .int(value)])
    }

    private func maskScript(_ action: String, _ args: [String: JSONValue], folder: URL? = nil) throws -> JSONValue {
        let script = MCPScriptTools(folder: folder, isConfined: folder == nil)
        let tool = "character_studio_" + action
        let input = try script.prepare(tool, settings: JSONEncoder().encode(args))
        let result = try script.run(tool, settings: input.settings, scene: .makeEmpty(), selection: .init(), cancelled: { false })
        XCTAssertFalse(result.changed)
        return try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: result.reply)["result"])
    }

    func testStudioMotionMaskVersionsAndExplicitClearAcrossHosts() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func edit(_ recipe: JSONValue, _ patch: JSONValue) async throws -> JSONValue {
            let args = ["recipe": recipe, "changes": JSONValue.object(["breastDynamics": patch])]
            let mcp = try await studio("recipe", args)
            XCTAssertEqual(mcp, try maskScript("recipe", args))
            return try XCTUnwrap(mcp["recipe"])
        }

        let first = try await studio("recipe", ["preset": .string("Kai")])
        let plain = try XCTUnwrap(first["recipe"])
        let dynamic = try await edit(plain, .object(["shape": .object(["projection": .double(0.6)])]))
        let stamps: JSONValue = .array([stamp("both"), stamp("left", value: 1)])
        let masked = try await edit(dynamic, .object(["mask": stamps]))
        XCTAssertEqual(masked["breastDynamics"]?["mask"], stamps)
        let disabled = try await edit(masked, .object(["enabled": .bool(false)]))
        XCTAssertEqual(disabled["breastDynamics"]?["mask"], stamps)
        XCTAssertEqual(disabled["version"]?.intValue, 3)
        let replaced = try await edit(masked, .object(["mask": .array([stamp("right")])]))
        XCTAssertEqual(replaced["breastDynamics"]?["mask"], .array([stamp("right")]))
        let cleared = try await edit(replaced, .object(["mask": .null]))
        XCTAssertEqual(cleared, dynamic)
        let removed = try await edit(masked, .null)
        XCTAssertEqual(removed, plain)
        for (index, draft) in [removed, cleared, masked].enumerated() {
            let version = index + 1
            XCTAssertEqual(draft["version"]?.intValue, version)
            let file = folder.appending(path: "v\(version).mpcharacter")
            try await studio("save", ["recipe": draft, "outputPath": .string(file.path)])
            let bytes = try Data(contentsOf: file)
            XCTAssertEqual(try StudioCharacter.read(bytes).encoded(), bytes)
            XCTAssertEqual(try maskScript("open", ["inputPath": .string(file.lastPathComponent)], folder: folder)["recipe"], draft)
            let copy = folder.appending(path: "copy\(version).mpcharacter")
            _ = try maskScript("save", ["recipe": draft, "outputPath": .string(copy.lastPathComponent)], folder: folder)
            let reopened = try await studio("open", ["inputPath": .string(copy.path)])
            XCTAssertEqual(reopened["recipe"], draft)
            XCTAssertEqual(try Data(contentsOf: copy), bytes)
            var invalid = try XCTUnwrap(draft.objectValue)
            invalid["version"] = .int(version == 3 ? 2 : 3)
            let wrong: [String: JSONValue] = ["recipe": .object(invalid)]
            try await studio("recipe", wrong, fails: true)
            XCTAssertThrowsError(try maskScript("recipe", wrong))
        }
        let history = await host.readHistorySummary()
        XCTAssertFalse(history.canUndo)
    }

    func testStudioMotionMaskSamplesFollowPaintOrderAndNativeFalloff() async throws {
        func point(_ side: String, _ x: Double, _ y: Double) -> JSONValue {
            .object(["side": .string(side), "x": .double(x), "y": .double(y)])
        }
        let samples: [JSONValue] = [point("left", 0, 0), point("right", 0, 0), point("left", 0.5, 0),
                                    point("right", 0, -0.6), point("left", 0.8, 0), point("left", 1, 0), point("right", 1, -1)]
        func check(_ stamps: [JSONValue], _ expected: [Double]) async throws {
            let patch: JSONValue = stamps.isEmpty ? .object([:]) : .object(["mask": .array(stamps)])
            let args = ["changes": JSONValue.object(["breastDynamics": patch]), "maskSamples": .array(samples)]
            let reply = try await studio("recipe", args)
            XCTAssertEqual(reply, try maskScript("recipe", args))
            let draft = try StudioCharacter.read(JSONEncoder().encode(try XCTUnwrap(reply["recipe"])))
            let native = try XCTUnwrap(draft.breastDynamics)
            let result = try XCTUnwrap(reply["maskSamples"]?.arrayValue)
            XCTAssertEqual(result.count, samples.count)
            for (index, sample) in result.enumerated() {
                let input = samples[index]
                XCTAssertEqual(sample["side"], input["side"])
                XCTAssertEqual(sample["x"]?.doubleValue, input["x"]?.doubleValue)
                XCTAssertEqual(sample["y"]?.doubleValue, input["y"]?.doubleValue)
                let fraction = try XCTUnwrap(sample["influence"]?.doubleValue)
                let left = input["side"] == .string("left")
                XCTAssertEqual(fraction, try native.maskInfluence(left: left, x: XCTUnwrap(input["x"]?.doubleValue),
                                                                  y: XCTUnwrap(input["y"]?.doubleValue)), accuracy: 1e-12)
                XCTAssertEqual(fraction, expected[index], accuracy: 1e-12)
            }
        }
        let mirror = stamp("both"), restore = stamp("left", value: 1)
        let quarter = 0.15625 // smoothstep(0.25) between the inner and outer radii
        try await check([], [1, 1, 1, 1, 1, 0, 0])
        try await check([stamp("left")], [0, 1, quarter, 1, 1, 0, 0])
        try await check([mirror, restore], [1, 0, quarter + (1 - quarter) * (1 - quarter), 0.5, 1, 0, 0])
        try await check([restore, mirror], [0, 0, quarter, 0.5, 1, 0, 0])
    }

    func testStudioMotionMaskRejectsInvalidStampsAndSamples() async throws {
        let stamp = self.stamp("left")
        let point: JSONValue = .object(["side": .string("left"), "x": .int(0), "y": .int(0)])
        func changes(_ mask: JSONValue) -> JSONValue {
            .object(["breastDynamics": .object(["mask": mask])])
        }
        func reject(_ args: [String: JSONValue]) async throws {
            try await studio("recipe", args, fails: true)
            XCTAssertThrowsError(try maskScript("recipe", args))
        }
        let first = try XCTUnwrap(stamp.objectValue)
        var invalid: [JSONValue] = [.array([]), .array(Array(repeating: stamp, count: 257)), stamp, .array([.null])]
        for key in first.keys {
            var missing = first
            missing.removeValue(forKey: key)
            invalid.append(.array([.object(missing)]))
        }
        for (key, value): (String, JSONValue) in [
            ("side", .string("either")), ("x", .double(-1.01)), ("y", .int(2)), ("x", .bool(false)),
            ("radius", .double(0.079)), ("radius", .double(2.01)), ("value", .double(-0.1)),
            ("value", .double(1.01)), ("extra", .null)
        ] {
            var fields = first
            fields[key] = value
            invalid.append(.array([stamp, .object(fields)]))
        }
        for mask in invalid { try await reject(["changes": changes(mask)]) }
        let valid = changes(.array(Array(repeating: stamp, count: 256)))
        let args: [String: JSONValue] = ["changes": valid, "maskSamples": .array(Array(repeating: point, count: 256))]
        let accepted = try await studio("recipe", args)
        XCTAssertEqual(accepted["maskSamples"]?.arrayValue?.count, 256)
        XCTAssertEqual(accepted, try maskScript("recipe", args))
        let plain = try await studio("recipe", ["maskSamples": .array([point])], fails: true)
        XCTAssertTrue(try XCTUnwrap(plain["message"]?.stringValue).contains("body dynamics setup"))
        for samples: JSONValue in [point, .array([]), .array(Array(repeating: point, count: 257)),
                                   .array([stamp]), .array([.object(["side": .string("both"), "x": .int(0), "y": .int(0)])]),
                                   .array([.object(["side": .string("left"), "x": .int(2), "y": .int(0)])])] {
            try await reject(["changes": changes(.array([stamp])), "maskSamples": samples])
        }
    }

    func testStudioMotionMaskChangesBoundSkinAndTopTogether() async throws {
        let start = await host.readSnapshot()
        let base = try await studio("recipe", ["preset": .string("Kai"), "changes": .object([
            "motion": .string("jump"), "wearsHair": .bool(false), "customization": .object(["outerwear": .string("shirt")]),
            "breastDynamics": .object(["shape": .object(["projection": .double(0.6)])])
        ])])
        let recipe = try XCTUnwrap(base["recipe"])
        let painted = try await studio("recipe", ["recipe": recipe, "changes": .object([
            "breastDynamics": .object(["mask": .array([stamp("left", radius: 0.9)])])
        ])])
        let masked = try XCTUnwrap(painted["recipe"])
        let preview = try await studio("preview", ["recipe": masked, "frame": .int(10), "size": .int(96)])
        XCTAssertEqual(preview["frame"]?.intValue, 10)
        let review = try await studio("review_add", ["recipe": masked])
        let checkpoint = try XCTUnwrap(review["checkpoint"])
        try await studio("apply", ["checkpoint": checkpoint, "accept": .bool(false)], fails: true)
        let pending = await host.readSnapshot()
        XCTAssertEqual(pending.semanticHash(), start.semanticHash())
        try await studio("apply", ["checkpoint": checkpoint, "accept": .bool(true)])
        let inserted = await host.readSnapshot()
        let actor = try XCTUnwrap(review["characterID"])
        let inspection = try await studio("inspect", ["character": actor])
        let part = try XCTUnwrap(inspection["parts"]?.arrayValue?.first { $0["kind"] == .string("garment") })
        let plain = try StudioCharacter.read(JSONEncoder().encode(recipe))
        let unpainted = try await StudioWork.run { try plain.make().scene }
        let script = MCPScriptTools(folder: nil, isConfined: true)
        let place = try script.prepare("character_studio_add", settings: JSONEncoder().encode(["recipe": masked]))
        let copy = try script.run("character_studio_add", settings: place.settings, scene: start, selection: .init(), cancelled: { false })
        XCTAssertTrue(copy.changed)
        for target in [actor, try XCTUnwrap(part["objectID"])] {
            let object = try XCTUnwrap(inserted.objects.values.first { $0.id.uuidString == target.stringValue })
            func shares(_ scene: DocumentSnapshot, _ name: String) throws -> [UInt64: Float] {
                let counterpart = try XCTUnwrap(scene.objects.values.first { $0.name == object.name })
                let skin = try XCTUnwrap(counterpart.kind.meshData?.skinBinding)
                let rig = try XCTUnwrap(scene.skeletons[skin.skeletonID])
                let index = try XCTUnwrap(rig.joints.firstIndex { $0.name == name })
                return skin.vertexWeights.mapValues { $0.total(of: UInt16(index)) }.filter { $0.value > 0 }
            }
            for bone in ["Breast.L", "Breast.R"] {
                let before = try shares(unpainted, bone)
                let after = try shares(inserted, bone)
                XCTAssertFalse(after.isEmpty)
                XCTAssertTrue(after == (try shares(copy.scene, bone)), "\(object.name) \(bone) differs on the script copy")
                if bone == "Breast.L" {
                    XCTAssertTrue(before.contains { id, weight in weight > after[id, default: 0] })
                    XCTAssertTrue(after.allSatisfy { id, weight in weight <= before[id, default: 0] + 1e-6 })
                } else {
                    XCTAssertTrue(before == after, "\(object.name) right side changed")
                }
                let args: [String: JSONValue] = ["object": target, "bone": .string(bone), "limit": .int(5000)]
                let response = await tools.serve("tools_run", ["tool": .string("rig_get_weights"), "settings": .object(args)])
                XCTAssertFalse(response.isError)
                guard case .text(let text)? = response.content.first else { return XCTFail("Missing weight reply") }
                let weights = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
                let points = try XCTUnwrap(weights["points"]?.arrayValue)
                XCTAssertEqual(points.count, after.count)
                for point in points {
                    let id = try XCTUnwrap(point["vertexID"]?.uint64Value)
                    XCTAssertEqual(try XCTUnwrap(point["bones"]?[bone]?.doubleValue), Double(try XCTUnwrap(after[id])))
                }
            }
        }
        _ = try await host.undo()
        let undone = await host.readSnapshot()
        XCTAssertEqual(undone.semanticHash(), start.semanticHash())
    }
}

extension CharacterToolTests {
    private func lowerRecipe(_ recipe: JSONValue, _ patch: JSONValue) async throws -> JSONValue {
        let args = ["recipe": recipe, "changes": JSONValue.object(["lowerBodyDynamics": patch])]
        let mcp = try await studio("recipe", args)
        XCTAssertEqual(mcp, try maskScript("recipe", args))
        return try XCTUnwrap(mcp["recipe"])
    }

    func testStudioLowerProfilesRoundTripAndRestoreEarlierVersions() async throws {
        let base = try await studio("recipe", ["preset": .string("Kai")])
        let plain = try XCTUnwrap(base["recipe"])
        let chest = try await studio("recipe", ["recipe": plain, "changes": .object(["breastDynamics": .object([:])])])
        let painted = try await studio("recipe", ["recipe": plain, "changes": .object([
            "breastDynamics": .object(["mask": .array([stamp("left")])])
        ])])
        let lower: JSONValue = .object([
            "enabled": .bool(true), "garmentSupport": .double(0.25), "seatHeight": .double(0.43),
            "glutes": .object(["left": .object(["frequency": .double(4.2)]), "right": .object(["support": .double(0.6)])]),
            "thighs": .object(["left": .object(["frequency": .int(5)]), "mask": .array([stamp("both")])])
        ])
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (index, original) in [plain, try XCTUnwrap(chest["recipe"]), try XCTUnwrap(painted["recipe"])].enumerated() {
            XCTAssertEqual(original["version"]?.intValue, index + 1)
            let draft = try await lowerRecipe(original, lower)
            XCTAssertEqual(draft["version"]?.intValue, 4)
            XCTAssertEqual(draft["breastDynamics"], original["breastDynamics"])
            let settings = try XCTUnwrap(draft["lowerBodyDynamics"])
            XCTAssertEqual(settings["glutes"]?["right"]?["frequency"]?.doubleValue, 4.2)
            XCTAssertEqual(settings["glutes"]?["right"]?["support"]?.doubleValue, 0.6)
            XCTAssertEqual(settings["thighs"]?["left"]?["frequency"]?.doubleValue, 5)
            let path = folder.appending(path: "lower\(index).mpcharacter")
            try await studio("save", ["recipe": draft, "outputPath": .string(path.path)])
            let reopened = try maskScript("open", ["inputPath": .string(path.lastPathComponent)], folder: folder)
            XCTAssertEqual(reopened["recipe"], draft)
            let native = try StudioCharacter.read(JSONEncoder().encode(original)).applyingLowerBodyDynamicsPatch(JSONEncoder().encode(lower))
            XCTAssertEqual(try Data(contentsOf: path), try native.encoded())
            let relinked = try await lowerRecipe(draft, .object([
                "enabled": .bool(false), "seatHeight": .null, "glutes": .object(["right": .null])
            ]))
            XCTAssertEqual(relinked["version"]?.intValue, 4)
            XCTAssertNil(relinked["lowerBodyDynamics"]?["seatHeight"])
            XCTAssertNil(relinked["lowerBodyDynamics"]?["glutes"]?["right"])
            XCTAssertEqual(relinked["lowerBodyDynamics"]?["thighs"], settings["thighs"])
            let cleared = try await lowerRecipe(relinked, .null)
            XCTAssertEqual(cleared, original)
            var wrong = try XCTUnwrap(draft.objectValue)
            wrong["version"] = .int(Int64(index + 1))
            try await studio("recipe", ["recipe": .object(wrong)], fails: true)
            XCTAssertThrowsError(try maskScript("recipe", ["recipe": .object(wrong)]))
        }
    }

    func testStudioLowerMaskSamplesAreIndependentOfChestAndOtherRegions() async throws {
        var points = [JSONValue]()
        for region in [nil, "chest", "glutes", "thighs"] {
            for side in ["left", "right"] {
                var point: [String: JSONValue] = ["side": .string(side), "x": .int(0), "y": .int(0)]
                if let region { point["region"] = .string(region) }
                points.append(.object(point))
            }
        }
        let changes: JSONValue = .object([
            "breastDynamics": .object(["mask": .array([stamp("right")])]),
            "lowerBodyDynamics": .object([
                "glutes": .object(["mask": .array([stamp("left")])]),
                "thighs": .object(["mask": .array([stamp("both")])])
            ])
        ])
        var args = ["changes": changes, "maskSamples": .array(points)]
        let reply = try await studio("recipe", args)
        XCTAssertEqual(reply, try maskScript("recipe", args))
        let observed = try XCTUnwrap(reply["maskSamples"]?.arrayValue)
        XCTAssertEqual(observed.compactMap { $0["influence"]?.doubleValue }, [1,0,1,0,0,1,0,0])
        XCTAssertNil(observed.first?["region"])
        let draft = try XCTUnwrap(reply["recipe"])
        let cleared = try await lowerRecipe(draft, .object(["thighs": .object(["mask": .null])]))
        args = ["recipe": cleared, "maskSamples": .array(points)]
        let inspected = try await studio("recipe", args)
        XCTAssertEqual(inspected, try maskScript("recipe", args))
        XCTAssertEqual(inspected["recipe"], cleared)
        XCTAssertEqual(inspected["maskSamples"]?.arrayValue?.compactMap { $0["influence"]?.doubleValue }, [1,0,1,0,0,1,1,1])
        let noChest = try await studio("recipe", ["recipe": draft, "changes": .object(["breastDynamics": .null])])
        XCTAssertEqual(noChest["recipe"]?["version"]?.intValue, 4)
        XCTAssertEqual(noChest["recipe"]?["lowerBodyDynamics"], draft["lowerBodyDynamics"])
        let both = try await studio("recipe", ["recipe": draft, "changes": .object(["breastDynamics": .null, "lowerBodyDynamics": .null])])
        XCTAssertEqual(both["recipe"]?["version"]?.intValue, 1)
        let unchanged = await host.readHistorySummary()
        XCTAssertFalse(unchanged.canUndo)
    }

    func testStudioLowerProfilesRejectInvalidInputBeforeEditing() async throws {
        func reject(_ args: [String: JSONValue]) async throws {
            try await studio("recipe", args, fails: true)
            XCTAssertThrowsError(try maskScript("recipe", args))
        }
        let bad: [JSONValue] = [
            .bool(true), .object(["glute": .object([:])]), .object(["garmentSupport": .double(1.01)]),
            .object(["seatHeight": .double(0.09)]), .object(["seatHeight": .double(1.51)]),
            .object(["glutes": .object(["left": .null])]),
            .object(["thighs": .object(["left": .object(["frequency": .int(17)])])]),
            .object(["glutes": .object(["right": .object(["gravity": .int(0)])])]),
            .object(["thighs": .object(["mask": .array([])])]),
            .object(["glutes": .object(["mask": .array([stamp("center")])])])
        ]
        for patch in bad { try await reject(["changes": .object(["lowerBodyDynamics": patch])]) }
        try await reject(["changes": .object(["lowerBodyDynamics": .object([:]), "detail": .string("lowPoly")])])
        for region in [JSONValue.string("glutes"), .string("thighs"), .string("abdomen"), .null] {
            let sample: JSONValue = .object(["side": .string("left"), "x": .int(0), "y": .int(0), "region": region])
            try await reject(["changes": .object(["breastDynamics": .object([:])]), "maskSamples": .array([sample])])
        }
        let history = await host.readHistorySummary()
        XCTAssertFalse(history.canUndo)
    }

    func testStudioLowerProfilesRespectPleatedWaistband() async throws {
        try await checkLowerMotion("pleated")
    }

    func testStudioLowerProfilesRespectLayeredWaistband() async throws {
        try await checkLowerMotion("layered")
    }

    private func checkLowerMotion(_ outfit: String) async throws {
        let start = await host.readSnapshot()
        let fields: [String: JSONValue] = [
            "preset": .string("Kai"), "changes": .object([
                "motion": .string("jump"), "outfit": .string(outfit), "wearsHair": .bool(false),
                "lowerBodyDynamics": .object([
                    "garmentSupport": .double(0.5),
                    "glutes": .object(["left": .object(["frequency": .double(4.2)]), "right": .object(["frequency": .double(5.6)])]),
                    "thighs": .object(["left": .object(["damping": .double(0.65)])])
                ])
            ])
        ]
        let draft = try await studio("recipe", fields)
        let recipe = try XCTUnwrap(draft["recipe"])
        let preview = try await studio("preview", ["recipe": recipe, "frame": .int(10), "size": .int(96)])
        XCTAssertEqual(preview["frame"]?.intValue, 10)
        let proposal = try await studio("review_add", ["recipe": recipe])
        let checkpoint = try XCTUnwrap(proposal["checkpoint"])
        try await studio("apply", ["checkpoint": checkpoint, "accept": .bool(false)], fails: true)
        let pending = await host.readSnapshot()
        XCTAssertEqual(pending.semanticHash(), start.semanticHash())
        try await studio("apply", ["checkpoint": checkpoint, "accept": .bool(true)])
        let scene = await host.readSnapshot()
        let actor = try XCTUnwrap(proposal["characterID"])
        let inspected = try await studio("inspect", ["character": actor])
        let rig = try XCTUnwrap(scene.skeletons.values.first)
        let controls = try XCTUnwrap(rig.bodyDynamics)
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(controls)), inspected["bodyDynamics"])
        let parts = try XCTUnwrap(inspected["parts"]?.arrayValue)
        let part = try XCTUnwrap(parts.first { $0["object"]?.stringValue?.hasSuffix("Skirt") == true })
        let id = try XCTUnwrap(part["objectID"])
        let skirt = try XCTUnwrap(scene.objects.values.first { $0.id.uuidString == id.stringValue })
        let data = try XCTUnwrap(skirt.kind.meshData)
        let mesh = try XCTUnwrap(scene.meshes[data.meshID])
        defer { withExtendedLifetime(mesh) {} }
        let waist: Set<UInt64>
        if outfit == "pleated" {
            waist = Set(try XCTUnwrap(data.vertexGroups.first { $0.name == "Studio Waistband" }).weights.ids)
        } else {
            let top = try XCTUnwrap(mesh.vertices.map { $0.position.y }.max())
            waist = Set(mesh.vertices.filter { $0.position.y >= top - 0.01 }.map(\.id))
        }
        XCTAssertFalse(waist.isEmpty)
        let names = ["Glute.L", "Glute.R", "UpperThigh.L", "UpperThigh.R"]
        XCTAssertEqual(controls.compactMap { control in rig.joints.first { $0.id == control.joint }?.name }, names)
        var carried = 0
        for (index, name) in names.enumerated() {
            let control = try XCTUnwrap(controls.first { id in rig.joints.first { $0.id == id.joint }?.name == name })
            XCTAssertEqual(control.settings.support, 0, "Free skirts add no fitted garment support")
            if index < 2 { XCTAssertEqual(control.settings.frequency, index == 0 ? 4.2 : 5.6) }
            else { XCTAssertEqual(control.settings.damping, 0.65) }
            let bone = try XCTUnwrap(rig.joints.firstIndex { $0.id == control.joint })
            for target in [actor, id] {
                let object = try XCTUnwrap(scene.objects.values.first { $0.id.uuidString == target.stringValue })
                let binding = try XCTUnwrap(object.kind.meshData?.skinBinding)
                let shares = binding.vertexWeights.filter { $0.value.total(of: UInt16(bone)) > 0 }
                let args: [String: JSONValue] = ["object": target, "bone": .string(name), "limit": .int(1)]
                let response = await tools.serve("tools_run", ["tool": .string("rig_get_weights"), "settings": .object(args)])
                XCTAssertFalse(response.isError)
                guard case .text(let text)? = response.content.first else { return XCTFail("Missing weights") }
                let weights = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
                XCTAssertEqual(weights["matching"]?.intValue, shares.count)
                if target == actor {
                    XCTAssertFalse(shares.isEmpty, name)
                } else {
                    carried += shares.count
                    XCTAssertTrue(waist.isDisjoint(with: shares.keys), name)
                }
            }
        }
        XCTAssertEqual(carried, 0, "Free skirts keep their own cloth rig")
        if outfit == "pleated" {
            let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".glb")
            defer { try? FileManager.default.removeItem(at: file) }
            try await studio("export", ["character": actor, "outputPath": .string(file.path)], fails: true)
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
            let delivery = try await studio("export", ["character": actor])
            try await studio("export", ["character": actor, "outputPath": .string(file.path),
                                        "acceptReview": try XCTUnwrap(delivery["reviewID"])])
            let glb = try GLBImporter.importGLB(data: Data(contentsOf: file)).snapshot
            let reopened = try XCTUnwrap(glb.skeletons.values.first)
            XCTAssertEqual(reopened.joints.map(\.name), rig.joints.map(\.name))
            let jump = try XCTUnwrap(glb.clips.values.first { $0.name.hasSuffix("Jump") })
            for name in names {
                let joint = try XCTUnwrap(reopened.joints.first { $0.name == name })
                let track = try XCTUnwrap(jump.tracks.first { $0.target == .jointTranslation(reopened.id, joint.id) })
                XCTAssertGreaterThanOrEqual(track.keyframes.count, 2 * (jump.endFrame - jump.startFrame) + 1)
            }
        }
        _ = try await host.undo()
        let undone = await host.readSnapshot()
        XCTAssertEqual(undone.semanticHash(), start.semanticHash())
    }
}

extension CharacterToolTests {
    private func upperRecipe(_ recipe: JSONValue, _ patch: JSONValue) async throws -> JSONValue {
        let args = ["recipe": recipe, "changes": JSONValue.object(["upperBodyDynamics": patch])]
        let mcp = try await studio("recipe", args)
        XCTAssertEqual(mcp, try maskScript("recipe", args))
        return try XCTUnwrap(mcp["recipe"])
    }

    func testStudioUpperProfilesPreserveEveryPriorRecipeAndReopen() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let fields: JSONValue = .object([
            "enabled": .bool(true), "armContact": .bool(false), "breathing": .string("followPose"),
            "breathAmount": .double(0.375), "garmentSupport": .double(0.25),
            "abdomen": .object(["left": .object(["frequency": .double(3.5)]), "right": .object(["damping": .double(0.72)])]),
            "waist": .object(["mask": .array([stamp("both")])]),
            "upperArms": .object(["enabled": .bool(false)])
        ])
        let chest: JSONValue = .object(["mask": .array([stamp("left")])])
        let lower: JSONValue = .object(["seatHeight": .double(0.41), "thighs": .object(["mask": .array([stamp("right")])])])
        let previous: [[String: JSONValue]] = [[:], ["breastDynamics": .object([:])], ["breastDynamics": chest],
                                               ["breastDynamics": chest, "lowerBodyDynamics": lower]]
        for (index, changes) in previous.enumerated() {
            let base = try await studio("recipe", ["preset": .string("Theo"), "changes": .object(changes)])
            let original = try XCTUnwrap(base["recipe"])
            XCTAssertEqual(original["version"]?.intValue, index + 1)
            let draft = try await upperRecipe(original, fields)
            XCTAssertEqual(draft["version"]?.intValue, 5)
            XCTAssertEqual(draft["breastDynamics"], original["breastDynamics"])
            XCTAssertEqual(draft["lowerBodyDynamics"], original["lowerBodyDynamics"])
            let settings = try XCTUnwrap(draft["upperBodyDynamics"])
            XCTAssertEqual(settings["abdomen"]?["right"]?["frequency"]?.doubleValue, 3.5)
            XCTAssertEqual(settings["abdomen"]?["right"]?["damping"]?.doubleValue, 0.72)
            XCTAssertEqual(settings["breathAmount"]?.doubleValue, 0.375)
            XCTAssertEqual(settings["upperArms"]?["enabled"], .bool(false))
            let path = folder.appending(path: "upper\(index).mpcharacter")
            try await studio("save", ["recipe": draft, "outputPath": .string(path.path)])
            let read = try maskScript("open", ["inputPath": .string(path.lastPathComponent)], folder: folder)
            XCTAssertEqual(read["recipe"], draft)
            let native = try StudioCharacter.read(JSONEncoder().encode(original)).applyingUpperBodyDynamicsPatch(JSONEncoder().encode(fields))
            XCTAssertEqual(try Data(contentsOf: path), try native.encoded())
            let held = try await upperRecipe(draft, .object([
                "enabled": .bool(false), "breathing": .string("hold"), "abdomen": .object(["right": .null])
            ]))
            XCTAssertEqual(held["version"]?.intValue, 5)
            XCTAssertNil(held["upperBodyDynamics"]?["abdomen"]?["right"])
            XCTAssertEqual(held["upperBodyDynamics"]?["breathing"], .string("hold"))
            XCTAssertEqual(held["upperBodyDynamics"]?["waist"], settings["waist"])
            let off = try await upperRecipe(held, .object(["breathing": .string("off")]))
            XCTAssertEqual(off["upperBodyDynamics"]?["breathAmount"], settings["breathAmount"])
            let cleared = try await upperRecipe(off, .null)
            XCTAssertEqual(cleared, original)
            var wrong = try XCTUnwrap(draft.objectValue)
            wrong["version"] = .int(Int64(index + 1))
            try await studio("recipe", ["recipe": .object(wrong)], fails: true)
            XCTAssertThrowsError(try maskScript("recipe", ["recipe": .object(wrong)]))
        }
    }

    func testStudioUpperMasksSampleAndClearIndependently() async throws {
        var samples = [JSONValue]()
        for region in [nil, "chest", "glutes", "thighs", "abdomen", "waist", "upperArms"] {
            for side in ["left", "right"] {
                var point: [String: JSONValue] = ["side": .string(side), "x": .int(0), "y": .int(0)]
                if let region { point["region"] = .string(region) }
                samples.append(.object(point))
            }
        }
        let changes: JSONValue = .object([
            "breastDynamics": .object(["mask": .array([stamp("right")])]),
            "lowerBodyDynamics": .object(["glutes": .object(["mask": .array([stamp("both")])])]),
            "upperBodyDynamics": .object([
                "abdomen": .object(["mask": .array([stamp("left")])]),
                "waist": .object(["mask": .array([stamp("right")])]),
                "upperArms": .object(["mask": .array([stamp("both")])])
            ])
        ])
        let args: [String: JSONValue] = ["changes": changes, "maskSamples": .array(samples)]
        let result = try await studio("recipe", args)
        XCTAssertEqual(result, try maskScript("recipe", args))
        let observed = try XCTUnwrap(result["maskSamples"]?.arrayValue)
        XCTAssertEqual(observed.compactMap { $0["influence"]?.intValue }, [1,0, 1,0, 0,0, 1,1, 0,1, 1,0, 0,0])
        XCTAssertNil(observed.first?["region"])
        let draft = try XCTUnwrap(result["recipe"])
        let edited = try await upperRecipe(draft, .object([
            "abdomen": .object(["mask": .null]),
            "upperArms": .object(["mask": .array([stamp("both"), stamp("right", value: 1)])])
        ]))
        let updated = ["recipe": edited, "maskSamples": JSONValue.array(samples)]
        let after = try await studio("recipe", updated)
        XCTAssertEqual(after, try maskScript("recipe", updated))
        XCTAssertEqual(after["maskSamples"]?.arrayValue?.compactMap { $0["influence"]?.intValue }, [1,0, 1,0, 0,0, 1,1, 1,1, 1,0, 0,1])
        let upperOnly = try await studio("recipe", ["recipe": edited, "changes": .object(["breastDynamics": .null, "lowerBodyDynamics": .null])])
        XCTAssertEqual(upperOnly["recipe"]?["version"]?.intValue, 5)
        XCTAssertEqual(upperOnly["recipe"]?["upperBodyDynamics"], edited["upperBodyDynamics"])
        let reset = ["recipe": edited, "changes": JSONValue.object(["breastDynamics": .null, "lowerBodyDynamics": .null, "upperBodyDynamics": .null])]
        let plain = try await studio("recipe", reset)
        XCTAssertEqual(plain, try maskScript("recipe", reset))
        XCTAssertEqual(plain["recipe"]?["version"]?.intValue, 1)
    }

    func testStudioUpperProfilesRejectInvalidPatchesAcrossHosts() async throws {
        func reject(_ args: [String: JSONValue]) async throws {
            try await studio("recipe", args, fails: true)
            XCTAssertThrowsError(try maskScript("recipe", args))
        }
        let invalid: [JSONValue] = [
            .bool(true), .object(["armContact": .int(1)]), .object(["garmentSupport": .double(1.01)]),
            .object(["breathAmount": .double(-0.01)]), .object(["breathAmount": .double(1.01)]),
            .object(["breathing": .string("auto")]), .object(["breath": .null]),
            .object(["abdomen": .object(["left": .null])]),
            .object(["waist": .object(["left": .object(["frequency": .int(17)])])]),
            .object(["upperArms": .object(["right": .object(["gravity": .int(0)])])]),
            .object(["waist": .object(["mask": .array([])])]),
            .object(["upperArms": .object(["mask": .array([stamp("center")])])])
        ]
        for patch in invalid { try await reject(["changes": .object(["upperBodyDynamics": patch])]) }
        try await reject(["changes": .object(["upperBodyDynamics": .object([:]), "detail": .string("lowPoly")])])
        for region in ["abdomen", "waist", "upperArms", "upperArm"] {
            let point: JSONValue = .object(["region": .string(region), "side": .string("left"), "x": .int(0), "y": .int(0)])
            let key = region == "upperArm" ? "upperBodyDynamics" : "lowerBodyDynamics"
            try await reject(["changes": .object([key: .object([:])]), "maskSamples": .array([point])])
        }
        let history = await host.readHistorySummary()
        XCTAssertFalse(history.canUndo)
    }

    func testStudioUpperProfilesPreviewInsertAndDeliverWithEarlierHelpers() async throws {
        let start = await host.readSnapshot()
        let upper: JSONValue = .object([
            "enabled": .bool(true), "armContact": .bool(true), "breathing": .string("followPose"),
            "breathAmount": .double(0.75), "garmentSupport": .double(0.5),
            "abdomen": .object(["enabled": .bool(true)]), "waist": .object(["enabled": .bool(true)]),
            "upperArms": .object(["enabled": .bool(true), "left": .object(["frequency": .int(5)]),
                                   "right": .object(["frequency": .int(6)])])
        ])
        let args: [String: JSONValue] = ["preset": .string("Kai"), "changes": .object([
            "wearsHair": .bool(false), "motion": .string("jump"), "customization": .object(["outerwear": .string("shirt")]),
            "breastDynamics": .object([:]), "lowerBodyDynamics": .object([:]), "upperBodyDynamics": upper
        ])]
        let result = try await studio("recipe", args)
        XCTAssertEqual(result, try maskScript("recipe", args))
        let recipe = try XCTUnwrap(result["recipe"])
        let preview: [String: JSONValue] = ["recipe": recipe, "frame": .int(10), "size": .int(96)]
        let (info, image) = try await portraitCapture(preview)
        let scripted = try portraitScript(preview)
        XCTAssertEqual(info["frame"]?.intValue, 10)
        XCTAssertEqual(scripted["result"], info)
        XCTAssertEqual(scripted["pictures"]?.arrayValue?.first?["data"]?.stringValue, image.base64EncodedString())
        let review = try await studio("review_add", ["recipe": recipe])
        let checkpoint = try XCTUnwrap(review["checkpoint"])
        try await studio("apply", ["checkpoint": checkpoint, "accept": .bool(false)], fails: true)
        let pending = await host.readSnapshot()
        XCTAssertEqual(pending.semanticHash(), start.semanticHash())
        try await studio("apply", ["checkpoint": checkpoint, "accept": .bool(true)])
        let scene = await host.readSnapshot()
        let actor = try XCTUnwrap(review["characterID"])
        let rig = try XCTUnwrap(scene.skeletons.values.first)
        let controls = try XCTUnwrap(rig.bodyDynamics)
        let inspection = try await studio("inspect", ["character": actor])
        XCTAssertEqual(inspection["bodyDynamics"], try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(controls)))
        let names = ["Breast", "Glute", "UpperThigh", "Abdomen", "Waist", "UpperArmSoft"].flatMap { [$0 + ".L", $0 + ".R"] }
        XCTAssertEqual(controls.compactMap { control in rig.joints.first { $0.id == control.joint }?.name }, names)
        XCTAssertEqual(controls.suffix(2).map { $0.settings.frequency }, [5, 6])
        let object = try XCTUnwrap(scene.objects.values.first { $0.id.uuidString == actor.stringValue })
        let weights = try XCTUnwrap(object.kind.meshData?.skinBinding?.vertexWeights)
        for name in names.suffix(6) {
            let joint = try XCTUnwrap(rig.joints.firstIndex { $0.name == name })
            let expected = weights.values.filter { $0.total(of: UInt16(joint)) > 0 }.count
            XCTAssertGreaterThan(expected, 0, name)
            let reply = await tools.serve("rig_get_weights", ["object": actor, "bone": .string(name), "limit": .int(1)])
            guard case .text(let text)? = reply.content.first else { return XCTFail("Missing weights for \(name)") }
            let payload = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
            XCTAssertEqual(payload["matching"]?.intValue, expected)
        }
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".glb")
        defer { try? FileManager.default.removeItem(at: file) }
        let report = try await studio("export", ["character": actor])
        try await studio("export", ["character": actor, "outputPath": .string(file.path),
                                    "acceptReview": try XCTUnwrap(report["reviewID"])])
        let glb = try GLBImporter.importGLB(data: Data(contentsOf: file)).snapshot
        let restored = try XCTUnwrap(glb.skeletons.values.first)
        XCTAssertEqual(restored.joints.map(\.name), rig.joints.map(\.name))
        let jump = try XCTUnwrap(glb.clips.values.first { $0.name.hasSuffix("Jump") })
        for name in names.suffix(6) {
            let joint = try XCTUnwrap(restored.joints.first { $0.name == name })
            let track = try XCTUnwrap(jump.tracks.first { $0.target == .jointTranslation(restored.id, joint.id) })
            XCTAssertGreaterThanOrEqual(track.keyframes.count, 2 * (jump.endFrame - jump.startFrame) + 1)
        }
        _ = try await host.undo()
        let undone = await host.readSnapshot()
        XCTAssertEqual(undone.semanticHash(), start.semanticHash())
    }
}
