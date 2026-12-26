import PolyCore
import PolyExchange
@testable import PolyMCP
import XCTest

/// The way an agent makes a small pack of props for a game engine.
final class GameAssetToolTests: XCTestCase {
    private let host = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty())
    private lazy var tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("game-assets-\(UUID().uuidString)")

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    @discardableResult
    private func call(_ tool: String, _ settings: String, fails: Bool = false, line: UInt = #line) async throws -> [String: JSONValue] {
        let given = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: Data(settings.utf8)).objectValue)
        let result = await tools.callTool(name: tool, arguments: given)
        guard case .text(let text)? = result.content.first else { return [:] }
        XCTAssertEqual(result.isError, fails, text, line: line)
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)).objectValue ?? [:]
    }

    private func pack() async throws {
        try await call("object_add_primitive", #"{"kind":"sphere","name":"Mossy Rock","translation":[3,1,0]}"#)
        try await call("object_add_primitive", #"{"kind":"cylinder","name":"Barrel","translation":[-3,1,0]}"#)
    }

    func testAPackGetsLevelsAndCollisionInOneStepAndBecomesOneFileEach() async throws {
        try await pack()
        let before = await host.readHistorySummary().undoCount
        let set = try await call("game_asset_set", """
        {"objects":["Mossy Rock","Barrel"],"levels":[{"triangles":0.5},{"triangles":0.2,"below":0.1}],"hideBelow":0.02,"collision":[{"shape":"convex"}]}
        """)
        let after = await host.readHistorySummary().undoCount
        XCTAssertEqual(after, before + 1)
        for asset in try XCTUnwrap(set["assets"]?.arrayValue).compactMap(\.objectValue) {
            let full = try XCTUnwrap(asset["triangles"]?.intValue), levels = (asset["levels"]?.arrayValue ?? []).compactMap(\.objectValue)
            let counts = levels.compactMap { $0["triangles"]?.intValue }
            XCTAssertEqual(counts.count, 2)
            XCTAssertLessThan(counts[0], full)
            XCTAssertLessThan(counts[1], counts[0])
            XCTAssertEqual(levels.map { $0["below"]?.doubleValue }, [0.5, 0.1])
        }

        let check = try await call("game_asset_check", #"{"engine":"unreal"}"#)
        XCTAssertEqual(check["format"]?.stringValue, "fbx")
        XCTAssertEqual(check["ready"]?.boolValue, true)
        XCTAssertTrue((check["warnings"]?.arrayValue ?? []).contains { $0.stringValue?.contains("atOrigin") == true })
        let codes = (check["losses"]?.arrayValue ?? []).compactMap { $0.objectValue?["code"]?.stringValue }
        let allow = String(decoding: try JSONEncoder().encode(codes), as: UTF8.self)

        let settings = #"{"objects":["Mossy Rock","Barrel"],"engine":"unreal","outputDirectory":"\#(folder.path)","atOrigin":true,"allowLoss":\#(allow)}"#
        let export = try await call("game_asset_export", settings)
        let files = try XCTUnwrap(export["files"]?.arrayValue).compactMap { $0.objectValue?["path"]?.stringValue }
        XCTAssertEqual(files.map { ($0 as NSString).lastPathComponent }, ["Mossy_Rock.fbx", "Barrel.fbx"])
        let back = try ExchangeRegistry.read(.fbx, from: URL(fileURLWithPath: files[0]))
        XCTAssertEqual(back.bounds.center.x, 0, accuracy: 0.05, "the pivot is at the origin of the file")
        // The rock in the project stays where it was.
        let rock = await host.readSnapshot().objects.values.first { $0.name == "Mossy Rock" }
        XCTAssertEqual(rock?.transform.translation, [3, 1, 0])

        let again = try await call("game_asset_export", settings, fails: true)
        XCTAssertEqual(again["code"]?.stringValue, "FILE_EXISTS")
    }

    func testImagesThatAreTooBigAreNamedAndBroughtDownInOneStep() async throws {
        let size = 256, pixels = Data((0..<size * size).flatMap { i in [UInt8(i % 256), UInt8(i / size), 80, 255] })
        let image = ImageResource(name: "Bark", format: .png, width: size, height: size,
                                  encodedBytes: try MeshHandle.encodeRGBA8ToPNG(rgba8: pixels, width: size, height: size).get())
        try await pack()
        let rock = try await { try XCTUnwrap($0.objects.values.first { $0.name == "Mossy Rock" }) }(host.readSnapshot())
        _ = try await host.applyCommand(.applyMaterialTexture(objectID: rock.id, channel: .baseColor, image: image), label: nil)
        let set = try await call("game_asset_set", #"{"objects":["Mossy Rock"],"screenPixels":16}"#)
        XCTAssertEqual(set["assets"]?.arrayValue?.first?.objectValue?["screenPixels"]?.intValue, 16)
        try await call("game_asset_set", #"{"objects":["Mossy Rock"],"screenPixels":5}"#, fails: true)

        let check = try await call("game_asset_check", "{}")
        let found = try XCTUnwrap(check["assets"]?.arrayValue?.first?.objectValue?["tooBig"]?.arrayValue?.first?.objectValue)
        XCTAssertEqual(found["image"]?.stringValue, "Bark")
        XCTAssertTrue((check["warnings"]?.arrayValue ?? []).contains { $0.stringValue?.contains("game_asset_textures") == true })
        XCTAssertEqual(check["ready"]?.boolValue, true, "it works, it is only heavy")

        let undo = await host.readHistorySummary().undoCount
        let fit = try await call("game_asset_textures", #"{"objects":["Mossy Rock"]}"#)
        XCTAssertEqual(fit["changed"]?.boolValue, true)
        let undoAfter = await host.readHistorySummary().undoCount
        XCTAssertEqual(undoAfter, undo + 1)
        let small = await host.readSnapshot().images[image.id]
        XCTAssertEqual(small.map { Int64($0.width) }, found["enough"]?.arrayValue?.first?.intValue.map(Int64.init))
        let again = try await call("game_asset_check", "{}")
        XCTAssertNil(again["assets"]?.arrayValue?.first?.objectValue?["tooBig"])
        let nothing = try await call("game_asset_textures", #"{"objects":["Mossy Rock"]}"#)
        XCTAssertEqual(nothing["changed"]?.boolValue, false)
    }

    func testAFarPictureIsDrawnInOneStepAndTravelsWithTheLevels() async throws {
        try await pack()
        let undo = await host.readHistorySummary().undoCount
        let made = try await call("game_asset_far_picture", #"{"objects":["Mossy Rock"],"fromAbove":true}"#)
        let rock = try XCTUnwrap(made["assets"]?.arrayValue?.first?.objectValue)
        XCTAssertEqual(rock["triangles"]?.intValue, 10)
        XCTAssertGreaterThanOrEqual(rock["images"]?.arrayValue?.count ?? 0, 2)
        let undoAfter = await host.readHistorySummary().undoCount
        XCTAssertEqual(undoAfter, undo + 1)
        let check = try await call("game_asset_check", #"{"objects":["Mossy Rock"]}"#)
        let asset = try XCTUnwrap(check["assets"]?.arrayValue?.first?.objectValue)
        XCTAssertEqual(asset["levels"]?.arrayValue?.last?.objectValue?["farPicture"]?.objectValue?["cards"]?.intValue, 2)
        XCTAssertNil(asset["outOfDate"])
        try await call("game_asset_far_picture", #"{"objects":["Mossy Rock"],"cards":9}"#, fails: true)

        let paint = MaterialResource(name: "Snow", baseColorFactor: [0.9, 0.95, 1, 1])
        let owner = try await { try XCTUnwrap($0.objects.values.first { $0.name == "Mossy Rock" }) }(host.readSnapshot())
        _ = try await host.applyCommand(.batch(commands: [.createMaterial(material: paint), .assignMaterial(objectID: owner.id, slotIndex: 0, materialID: paint.id)], label: "Snow"), label: nil)
        let late = try await call("game_asset_check", #"{"objects":["Mossy Rock"]}"#)
        XCTAssertEqual(late["assets"]?.arrayValue?.first?.objectValue?["outOfDate"]?.arrayValue?.compactMap(\.stringValue), ["farPicture"])
        XCTAssertEqual(late["ready"]?.boolValue, false)
        try await call("game_asset_far_picture", #"{"objects":["Mossy Rock"]}"#)
        let now = try await call("game_asset_check", #"{"objects":["Mossy Rock"]}"#)
        XCTAssertNil(now["assets"]?.arrayValue?.first?.objectValue?["outOfDate"])
        XCTAssertEqual(now["assets"]?.arrayValue?.first?.objectValue?["levels"]?.arrayValue?.last?.objectValue?["farPicture"]?.objectValue?["fromAbove"]?.boolValue, true)
    }

    func testPlainColorsShareOneMaterialOnlyInTheFile() async throws {
        try await call("character_add", #"{"name":"Hero"}"#)
        let before = await host.readSnapshot().semanticHash()
        let check = try await call("game_asset_check", #"{"engine":"godot","objects":["Hero"]}"#)
        let found = try XCTUnwrap(check["materials"]?.arrayValue?.first?.objectValue), count = try XCTUnwrap(found["materials"]?.intValue)
        XCTAssertGreaterThan(count, 3)
        XCTAssertEqual(found["withJoinColors"]?.objectValue?["materials"]?.intValue, 1)
        let made = try await call("game_asset_export", #"{"objects":["Hero"],"engine":"godot","outputDirectory":"\#(folder.path)","joinColors":true,"allowLoss":["materials","animation"]}"#)
        let file = try XCTUnwrap(made["files"]?.arrayValue?.first?.objectValue)
        XCTAssertEqual(file["materials"]?.objectValue?["joinedMaterials"]?.intValue, 1)
        XCTAssertEqual(try ExchangeRegistry.read(.glb, from: URL(fileURLWithPath: try XCTUnwrap(file["path"]?.stringValue))).snapshot.materials.count, 1)
        let after = await host.readSnapshot().semanticHash()
        XCTAssertEqual(after, before)
    }

    func testFilesKeepFourBonesUnlessEightAreChosen() async throws {
        try await call("character_add", #"{"name":"Hero"}"#)
        let scene = await host.readSnapshot()
        let hero = try XCTUnwrap(scene.objects.values.first { ($0.kind.meshData?.skinBinding?.vertexWeights.count ?? 0) > 8 }), binding = try XCTUnwrap(hero.kind.meshData?.skinBinding)
        let id = try XCTUnwrap(binding.vertexWeights.keys.min())
        let point = try XCTUnwrap(VertexSkinInfluence(shares: (0..<6).map { (UInt16($0), Float($0 + 1)) }, limit: 8))
        var changed = binding
        changed.vertexWeights[id] = point
        _ = try await host.applyCommand(.batch(commands: [.bindMeshToSkeleton(objectID: hero.id, binding: changed)], label: "Weights"), label: nil)
        for eight in [false, true] {
            let made = try await call("game_asset_export", #"{"objects":["Hero"],"engine":"godot","outputDirectory":"\#(folder.path)","eightBones":\#(eight),"overwrite":true,"allowLoss":["materials","animation"]}"#)
            let path = try XCTUnwrap(made["files"]?.arrayValue?.first?.objectValue?["path"]?.stringValue)
            XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)).range(of: Data("JOINTS_1".utf8)) != nil, eight)
            XCTAssertEqual(made["warnings"]?.arrayValue?.contains { $0.stringValue?.contains("keeps the four strongest") == true } ?? false, !eight, "\(made)")
        }
    }

    /// FBX has no slot for a picture of roughness and metal, so the reply names the file beside it and the step in the engine.
    func testPicturesBesideAnFBXAreNamedWithTheStepThatIsLeft() async throws {
        try await pack()
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data([255, 100, 200, 255]), width: 1, height: 1, isSRGB: false, preserveAlpha: false).get()
        var scene = await host.readSnapshot()
        let image = PolyCore.ImageResource(name: "Surface", format: .png, width: 1, height: 1, encodedBytes: png)
        var wood = MaterialResource(name: "Wood", metallicFactor: 1, roughnessFactor: 1)
        wood.metallicRoughnessTexture = TextureBinding(imageID: image.id)
        let id = try XCTUnwrap(scene.objects.values.first { $0.name == "Barrel" }?.id)
        guard case .mesh(var data)? = scene.objects[id]?.kind else { return XCTFail("no mesh") }
        data.materialSlots = [wood.id]
        scene.objects[id]?.kind = .mesh(data)
        scene.images[image.id] = image
        scene.materials[wood.id] = wood
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene), tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func reply(_ tool: String, _ settings: [String: JSONValue]) async throws -> [String: JSONValue] {
            let result = await tools.callTool(name: tool, arguments: settings)
            guard case .text(let text)? = result.content.first else { return [:] }
            XCTAssertFalse(result.isError, text)
            return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)).objectValue ?? [:]
        }
        for (engine, ending, word) in [("unreal", "Wood_ORM.png", "Masks"), ("unity", "Wood_MetalOcclusionSmoothness.png", "Metallic Map")] {
            let check = try await reply("game_asset_check", ["objects": .array([.string("Barrel")]), "engine": .string(engine), "format": .string("fbx")])
            let made = try await reply("game_asset_export", ["objects": .array([.string("Barrel")]), "engine": .string(engine), "format": .string("fbx"),
                                                             "outputPath": .string(folder.appendingPathComponent("\(engine).fbx").path), "allowLoss": .array([.string("materials")])])
            for reply in [check, made] { XCTAssertEqual(reply["notes"]?.arrayValue?.filter { $0.stringValue?.contains(word) == true }.count, 1, "\(engine): \(reply)") }
            let pictures = made["files"]?.arrayValue?.first?.objectValue?["pictures"]?.arrayValue?.compactMap(\.stringValue) ?? []
            XCTAssertEqual(pictures.map { ($0 as NSString).lastPathComponent }, [ending])
            XCTAssertTrue(pictures.allSatisfy { FileManager.default.fileExists(atPath: $0) }, "\(pictures)")
        }
    }

    func testOneRefusedObjectLeavesTheOtherFiles() async throws {
        try await pack()
        try await call("object_add_primitive", #"{"kind":"cube","name":"Lid"}"#)
        try await call("object_reparent", #"{"object":"Lid","parent":"Barrel"}"#)
        let check = try await call("game_asset_check", #"{"engine":"unreal","objects":["Mossy Rock","Barrel"]}"#)
        let codes = (check["losses"]?.arrayValue ?? []).compactMap { $0.objectValue?["code"]?.stringValue }
        let allow = String(decoding: try JSONEncoder().encode(codes), as: UTF8.self)
        func settings(_ more: String = "") -> String {
            #"{"objects":["Mossy Rock","Lid","Barrel"],"engine":"unreal","outputDirectory":"\#(folder.path)","atOrigin":true,"allowLoss":\#(allow)\#(more)}"#
        }
        func there() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

        // The lid hangs on the barrel, so it can't have an origin of its own.
        let nothing = try await call("game_asset_export", settings(#","allOrNothing":true"#), fails: true)
        XCTAssertTrue(nothing["message"]?.stringValue?.contains("Lid") == true, "\(nothing)")
        XCTAssertEqual(there(), [])

        let some = try await call("game_asset_export", settings())
        XCTAssertEqual(there(), ["Barrel.fbx", "Mossy_Rock.fbx"])
        XCTAssertEqual(some["files"]?.arrayValue?.count, 2)
        let refused = (some["refused"]?.arrayValue ?? []).compactMap(\.objectValue)
        XCTAssertEqual(refused.map { $0["objects"] }, [.array([.string("Lid")])])
        XCTAssertTrue(refused.first?["reason"]?.stringValue?.contains("belongs to another object") == true, "\(refused)")
        XCTAssertTrue(some["notes"]?.arrayValue?.first?.stringValue?.contains("1 of 3") == true, "\(some)")

        // With nothing left to write it is an error that names every object.
        let none = try await call("game_asset_export", settings(), fails: true)
        for name in ["Lid", "Barrel", "Mossy Rock"] { XCTAssertTrue(none["message"]?.stringValue?.contains(name) == true, "\(none)") }
    }

    func testOnlyTheChosenClipsGoIntoTheFile() async throws {
        try await pack()
        let scene = await host.readSnapshot(), barrel = try XCTUnwrap(scene.objects.values.first { $0.name == "Barrel" }).id
        func clip(_ name: String, to height: Double) -> AnimationClip {
            var clip = AnimationClip(name: name, startFrame: 0, endFrame: 12)
            clip.tracks = [AnimationTrack(target: .objectTranslation(barrel), keyframes: [
                Keyframe(tick: clip.tick(atFrame: 0), value: .vec3([0, 0, 0])), Keyframe(tick: clip.tick(atFrame: 12), value: .vec3([0, height, 0]))])]
            return clip
        }
        let idle = clip("Idle", to: 0.1), walk = clip("Walk", to: 1), draft = clip("Draft", to: 3)
        // Greeting is layered from Walk, which stays out of the file.
        var greeting = AnimationClip(name: "Greeting", startFrame: 0, endFrame: 12)
        greeting.action = ActionSettings(layers: [ActionLayer(name: "Base", strips: [ActionStrip(clip: walk)])])
        for made in [idle, walk, draft, greeting] { _ = try await host.applyCommand(.createClip(clip: made), label: nil) }

        func names(_ clips: String, _ file: String) async throws -> [String] {
            let path = folder.appendingPathComponent(file).path
            let reply = try await call("game_asset_export", #"{"objects":["Barrel"],"engine":"unreal","outputPath":"\#(path)","clips":\#(clips),"allowLoss":["animation","materials","hierarchy"]}"#)
            let told = (reply["clips"]?.arrayValue ?? []).compactMap(\.stringValue)
            let back = try ExchangeRegistry.read(.fbx, from: URL(fileURLWithPath: path)).snapshot.clips.values.map(\.name).sorted()
            XCTAssertEqual(told.sorted(), back)
            return back
        }
        let two = try await names(#"["Walk","Idle"]"#, "two.fbx"), layered = try await names(#"["Greeting"]"#, "layered.fbx"), none = try await names("[]", "none.fbx")
        XCTAssertEqual(two, ["Idle", "Walk"])
        XCTAssertEqual(layered, ["Greeting"])
        XCTAssertEqual(none, [])
        try await call("game_asset_export", #"{"objects":["Barrel"],"engine":"unreal","outputPath":"\#(folder.path)/x.fbx","clips":["Run"]}"#, fails: true)
        let after = await host.readSnapshot()
        XCTAssertEqual(after.clips.count, 4)
    }

    func testCollisionTakesSizesAndOnlyWhatIsPassedChanges() async throws {
        try await pack()
        try await call("game_asset_set", #"{"objects":["Barrel"],"levels":[{"triangles":0.5}],"collision":[{"shape":"box","size":[1,2,3],"center":[0,1,0]},{"shape":"capsule"},{"shape":"sphere","radius":0.5}]}"#)
        try await call("game_asset_set", #"{"objects":["Barrel"],"levels":[]}"#)
        let spec = await host.readSnapshot().objects.values.first { $0.name == "Barrel" }?.gameAsset
        XCTAssertEqual(spec?.levels, [])
        XCTAssertEqual(spec?.collisions.map(\.geometry.displayName), ["Box", "Capsule", "Sphere"])
        XCTAssertEqual(spec?.collisions.first?.geometry, .box(size: [1, 2, 3]))
        XCTAssertEqual(spec?.collisions.first?.transform.translation, [0, 1, 0])
        try await call("game_asset_set", #"{"objects":["Barrel"],"collision":[]}"#)
        let none = await host.readSnapshot().objects.values.first { $0.name == "Barrel" }?.gameAsset
        XCTAssertNil(none)
    }

    func testCollisionFollowsALateChange() async throws {
        try await call("object_add_primitive", #"{"kind":"cube","name":"Crate","size":[1.2,0.8,0.8]}"#)
        try await call("game_asset_set", #"{"objects":["Crate"],"collision":[{"shape":"box"},{"shape":"box","size":[1,1,1]}]}"#)
        try await call("object_transform", #"{"object":"Crate","scale":[1.5,1,1]}"#)
        try await call("object_apply_transform", #"{"object":"Crate"}"#)
        func shapes(_ check: [String: JSONValue]) -> [[String: JSONValue]] {
            (check["assets"]?.arrayValue?.first?.objectValue?["collision"]?.arrayValue ?? []).compactMap(\.objectValue)
        }
        let boxes = try await call("game_asset_check", #"{"engine":"godot"}"#)
        XCTAssertEqual(shapes(boxes).first?["size"]?.vec3Value?.x ?? 0, 1.8, accuracy: 1e-6)
        XCTAssertEqual(shapes(boxes).first?["followsMesh"]?.boolValue, true)
        XCTAssertEqual(shapes(boxes).last?["size"]?.vec3Value, [1, 1, 1])
        XCTAssertNil(shapes(boxes).last?["followsMesh"])
        XCTAssertEqual(boxes["ready"]?.boolValue, true)

        // Hulls stay as they were until they are fitted again, and the check says so.
        try await call("game_asset_hollow", #"{"objects":["Crate"]}"#)
        let fresh = try await call("game_asset_check", "{}")
        XCTAssertEqual(fresh["ready"]?.boolValue, true)
        try await call("mesh_extrude", #"{"object":"Crate","faceDirection":"right","distance":0.4}"#)
        let late = try await call("game_asset_check", "{}")
        XCTAssertEqual(late["ready"]?.boolValue, false)
        XCTAssertEqual(late["assets"]?.arrayValue?.first?.objectValue?["outOfDate"]?.arrayValue?.first?.stringValue, "collision")
        XCTAssertTrue((late["warnings"]?.arrayValue ?? []).contains { $0.stringValue?.contains("game_asset_hollow") == true })
        try await call("game_asset_hollow", #"{"objects":["Crate"]}"#)
        let again = try await call("game_asset_check", "{}")
        XCTAssertEqual(again["ready"]?.boolValue, true)
    }

    func testRefusalsSayWhatToDoAndChangeNothing() async throws {
        try await pack()
        let before = await host.readSnapshot().semanticHash()
        for (tool, settings, words) in [
            ("game_asset_set", #"{"objects":["Barrel"]}"#, "levels, collision, hideBelow or screenPixels"),
            ("game_asset_set", #"{"objects":["Barrel"],"levels":[{}]}"#, "Level 1"),
            ("game_asset_set", #"{"objects":["Barrel"],"levels":[{"triangles":0.5,"below":0.2},{"triangles":0.2,"below":0.4}]}"#, "LOD2"),
            ("game_asset_set", #"{"objects":["Barrel"],"collision":[{"shape":"sphere","height":2}]}"#, "no 'height'"),
            ("game_asset_check", "{}", "game_asset_set"),
            ("game_asset_export", #"{"objects":["Barrel"],"engine":"unreal"}"#, "outputDirectory or outputPath"),
            ("game_asset_export", #"{"objects":["Barrel"],"engine":"unreal","outputPath":"/tmp/barrel.glb"}"#, ".fbx")
        ] {
            let reply = try await call(tool, settings, fails: true)
            let said = [reply["message"], reply["suggestedAction"]].compactMap { $0?.stringValue }.joined(separator: " ")
            XCTAssertTrue(said.contains(words), said)
        }
        let after = await host.readSnapshot().semanticHash()
        XCTAssertEqual(after, before)
    }

    func testAnAgentFindsTheTools() {
        for words in ["LOD", "detail levels for Unity", "collision shape", "export FBX for Unreal", "game asset"] {
            XCTAssertTrue(MCPToolGuide.search(words).prefix(4).contains { $0.name.hasPrefix("game_asset_") }, "\(words): \(MCPToolGuide.search(words).prefix(4).map(\.name))")
        }
    }
}
