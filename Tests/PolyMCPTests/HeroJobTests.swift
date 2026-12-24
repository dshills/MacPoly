import XCTest
import PolyCore
import PolyEvaluation
import PolyExchange
import simd
@testable import PolyMCP

/// A small game character, made the way an agent does it: parts, a palette, bones, an idle and a walk, then one file.
final class HeroJobTests: XCTestCase {
    private var host: InMemoryMCPDocumentHost!
    private var tools: MCPToolRegistry!
    private var folder: URL!

    override func setUp() async throws {
        var scene = DocumentSnapshot.makeEmpty()
        func bone(_ name: String, _ parent: JointID?, _ place: SIMD3<Double>, _ length: Double) -> JointNode {
            JointNode(name: name, parentJointID: parent, restLocalTransform: Transform(translation: place), boneLength: length)
        }
        let hips = bone("Hips", nil, [0, 1, 0], 0.3), left = bone("Thigh.L", hips.id, [0.1, 0, 0], 0.4), right = bone("Thigh.R", hips.id, [-0.1, 0, 0], 0.4)
        var rig = SkeletonResource(name: "Hero Rig", joints: [hips, left, right])
        try rig.repairBindMatrices()
        scene.skeletons[rig.id] = rig
        host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("hero-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    @discardableResult
    private func call(_ tool: String, _ settings: String, fails: Bool = false, line: UInt = #line) async throws -> JSONValue {
        let given = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: Data(settings.utf8)).objectValue)
        let result = await tools.callTool(name: tool, arguments: given)
        XCTAssertEqual(result.isError, fails, "\(tool): \(result.content)", line: line)
        guard case .text(let text) = result.content.first else { throw PolyCoreError.invalidOperation("No reply") }
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    /// The turn of a bone from its rest pose about X, in degrees.
    private func turn(_ bone: String, clip: String, frame: Int) async throws -> Double {
        let scene = await host.readSnapshot(), rig = try XCTUnwrap(scene.skeletons.values.first), joint = try XCTUnwrap(rig.joints.first { $0.name == bone })
        let id = try XCTUnwrap(scene.clips.values.first { $0.name == clip }).id
        let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: id, frame: frame).pose
        let now = try XCTUnwrap(pose.jointRotations[joint.id]).normalized() ?? .identity
        return 2 * atan2(now.x, now.w) * 180 / .pi
    }

    func testWalkIsMeasuredFromRestAndLoops() async throws {
        let walk = #"""
        {"skeleton":"Hero Rig","clip":"Walk","loopFrame":24,"keys":[
          {"frame":0,"moves":[{"bone":"Thigh.L","axis":[1,0,0],"degrees":-25},{"bone":"Thigh.R","axis":[1,0,0],"degrees":25}]},
          {"frame":6},{"frame":12,"mirrorOf":0},{"frame":18,"copyOf":6,"moves":[{"bone":"Hips","offset":[0,0.05,0]}]}]}
        """#
        let made = try await call("rig_animate", walk)
        XCTAssertEqual(made["loops"]?.boolValue, true)
        XCTAssertEqual(made["endFrame"]?.intValue, 23)
        for _ in 0..<2 {
            for (frame, left, right) in [(0, -25.0, 25.0), (6, 0, 0), (12, 25, -25), (18, 0, 0), (24, -25, 25)] {
                let l = try await turn("Thigh.L", clip: "Walk", frame: frame), r = try await turn("Thigh.R", clip: "Walk", frame: frame)
                XCTAssertEqual(l, left, accuracy: 0.01, "left at \(frame)")
                XCTAssertEqual(r, right, accuracy: 0.01, "right at \(frame)")
            }
            // The leg slows down toward each end of its swing, as a curve does and an even turn does not.
            let early = try await turn("Thigh.L", clip: "Walk", frame: 1), start = try await turn("Thigh.L", clip: "Walk", frame: 0)
            let mid = try await turn("Thigh.L", clip: "Walk", frame: 6), later = try await turn("Thigh.L", clip: "Walk", frame: 7)
            XCTAssertLessThan(abs(early - start), abs(later - mid) * 0.6)
            // Sending the same poses again gives the same clip. Nothing piles up.
            try await call("rig_animate", walk)
        }
        let scene = await host.readSnapshot()
        XCTAssertEqual(scene.clips.count, 1)
        // Other poses leave nothing of the old ones behind.
        try await call("rig_animate", #"{"skeleton":"Hero Rig","clip":"Walk","smooth":false,"keys":[{"frame":0,"moves":[{"bone":"Thigh.L","axis":[1,0,0],"degrees":10}]},{"frame":24,"moves":[{"bone":"Thigh.L","axis":[1,0,0],"degrees":10}]}]}"#)
        for frame in [3, 12, 19] {
            let now = try await turn("Thigh.L", clip: "Walk", frame: frame)
            XCTAssertEqual(now, 10, accuracy: 0.01, "frame \(frame)")
        }
        _ = try await host.undo()
        _ = try await host.undo(); _ = try await host.undo(); _ = try await host.undo()
        let before = await host.readSnapshot()
        XCTAssertTrue(before.clips.isEmpty, "Each call is one undo step.")
    }

    func testFeetStayFlatWhileTheLegBendsAndTheFileNeedsNoApproval() async throws {
        var scene = DocumentSnapshot.makeEmpty()
        func bone(_ name: String, _ parent: JointID?, _ place: SIMD3<Double>, _ length: Double) -> JointNode {
            JointNode(name: name, parentJointID: parent, restLocalTransform: Transform(translation: place), boneLength: length)
        }
        let hips = bone("Hips", nil, [0, 1, 0], 0.2), thigh = bone("Thigh.L", hips.id, [0.1, 0, 0.02], 0.5), shin = bone("Shin.L", thigh.id, [0, -0.45, 0.04], 0.45)
        let foot = bone("Foot.L", shin.id, [0, -0.45, -0.04], 0.15)
        var rig = SkeletonResource(name: "Leg", joints: [hips, thigh, shin, foot])
        try rig.repairBindMatrices()
        rig.ikConstraints = [IKConstraint(name: "Foot IK", endEffectorJointID: foot.id, targetWorldPosition: [0.1, 0.1, 0.02])]
        scene.skeletons[rig.id] = rig
        let mesh = MeshHandle.cube(size: [0.2, 2, 0.2])
        scene.meshes[mesh.meshID] = mesh
        var body = MeshObjectData(meshID: mesh.meshID, materialSlots: [nil])
        body.skinBinding = MeshSkinBinding.computeAutomaticWeights(mesh: mesh, meshWorldMatrix: matrix_identity_double4x4, skeleton: rig)
        let object = SceneObject(name: "Hero", collectionID: scene.rootCollectionID, kind: .mesh(body))
        scene.objects[object.id] = object
        scene.objectOrder = [object.id]
        scene.collections[scene.rootCollectionID]?.objectIDs = [object.id]
        host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())

        try await call("rig_animate", #"""
        {"skeleton":"Leg","clip":"Step","keys":[
          {"frame":0,"moves":[{"bone":"Hips","offset":[0,-0.02,-0.15]},{"bone":"Foot.L","flat":true}]},
          {"frame":12,"moves":[{"bone":"Hips","offset":[0,-0.1,0.15]},{"bone":"Foot.L","flat":true}]},
          {"frame":20,"moves":[{"bone":"Foot.L","offset":[0,0.2,0.2]},{"bone":"Foot.L","flat":true,"axis":[1,0,0],"degrees":-20}]}]}
        """#)
        let done = await host.readSnapshot(), clip = try XCTUnwrap(done.clips.values.first), after = try XCTUnwrap(done.skeletons[rig.id])
        let still = rig.restWorldMatrices()
        func angles(at frame: Int) throws -> (turn: Double, bend: Double) {
            let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: done, clipID: clip.id, frame: frame).pose
            let worlds = SkinningEvaluator.evaluateSkeleton(after, pose: pose, objectWorldMatrices: try AnimationEvaluator.evaluatedWorldMatrices(snapshot: done, pose: pose)).jointWorldMatrices
            func angle(_ id: JointID) -> Double {
                let a = simd_normalize(worlds[id]!.columns.1), b = simd_normalize(still[id]!.columns.1)
                return acos(min(1, max(-1, simd_dot(a, b)))) * 180 / .pi
            }
            return (angle(foot.id), angle(shin.id))
        }
        var bend = 0.0
        for frame in 0...12 {
            let now = try angles(at: frame)
            XCTAssertEqual(now.turn, 0, accuracy: 0.1, "frame \(frame)")
            bend = max(bend, now.bend)
        }
        XCTAssertGreaterThan(bend, 5, "The leg above has to move, or this shows nothing.")
        let tilted = try angles(at: 20)
        XCTAssertEqual(tilted.turn, 20, accuracy: 0.1)

        // The same step as a loop, which only Godot can be told in the file.
        try await call("rig_animate", #"{"skeleton":"Leg","clip":"Sway","loopFrame":10,"keys":[{"frame":0},{"frame":5,"moves":[{"bone":"Hips","offset":[0,-0.05,0]}]}]}"#)
        for (engine, name) in [("godot", "Sway-loop"), ("unity", "Sway")] {
            let reply = try await call("game_asset_export", #"{"objects":["Hero"],"engine":"\#(engine)","format":"glb","outputPath":"\#(folder.path)/\#(engine).glb","clips":["Sway"]}"#)
            XCTAssertEqual(reply["loopingClips"]?.arrayValue?.compactMap(\.stringValue), [name], "\(reply)")
            let file = try Data(contentsOf: folder.appendingPathComponent("\(engine).glb"))
            XCTAssertEqual(file.range(of: Data("Sway-loop".utf8)) != nil, engine == "godot")
        }

        // Game engines play motion frame by frame, so writing it that way is no loss to approve.
        for (engine, format) in [("unreal", "fbx"), ("godot", "glb")] {
            let reply = try await call("game_asset_export", #"{"objects":["Hero"],"engine":"\#(engine)","outputPath":"\#(folder.path)/hero.\#(format)","clips":["Step"]}"#)
            XCTAssertEqual(reply["notes"]?.arrayValue?.count, 1, "\(reply)")
            XCTAssertEqual(reply["loopingClips"]?.arrayValue?.count, 0)
        }
    }

    func testFramingShowsEverythingAndGodotGetsNoGeneratedLevels() async throws {
        try await call("build_steps", #"""
        {"label":"Set","steps":[{"op":"object.add","name":"Pole","primitive":"cylinder"},{"op":"object.transform","id":"Pole","translation":[0,2,0],"scale":[0.3,2,0.3]},
          {"op":"object.add","name":"Rock","primitive":"sphere"},{"op":"object.transform","id":"Rock","translation":[4,0.5,1]}]}
        """#)
        for angle in [0, 32, 90] {
            let framed = try await call("camera_frame_subject", #"{"azimuthDegrees":\#(angle)}"#)
            XCTAssertEqual(framed["allInside"]?.boolValue, true)
            let near = try await call("camera_frame_subject", #"{"azimuthDegrees":\#(angle),"distanceScale":1}"#)
            XCTAssertEqual(near["allInside"]?.boolValue, false)
            XCTAssertNotNil(near["note"]?.stringValue)
        }
        try await call("game_asset_set", #"{"objects":["Rock"],"levels":[{"triangles":0.5}]}"#)
        let godot = try await call("game_asset_check", #"{"objects":["Rock"],"engine":"godot","format":"glb"}"#)
        XCTAssertTrue(godot["notes"]?.arrayValue?.contains { $0.stringValue?.contains("Godot") == true } == true, "\(godot)")
        XCTAssertFalse(godot["warnings"]?.arrayValue?.contains { $0.stringValue?.contains("LOD0") == true } == true, "\(godot)")
    }

    func testMistakesInKeysNameThePlaceAndChangeNothing() async throws {
        let bad: [(String, String)] = [
            (#"[{"frame":0,"moves":[{"bone":"Knee","axis":[1,0,0],"degrees":5}]}]"#, "Knee"),
            (#"[{"frame":0,"moves":[{"bone":"Hips","degrees":5}]}]"#, "Key 1, move 1"),
            (#"[{"frame":0},{"frame":8}]"#, "No key moves a bone"),
            (#"[{"frame":0,"moves":[{"bone":"Hips","offset":[0,1,0]}]},{"frame":8,"mirrorOf":4}]"#, "Key 2"),
            (#"[{"frame":0,"rotate":[{"bone":"Hips"}]}]"#, "rotate")
        ]
        let before = await host.readSnapshot()
        for (keys, words) in bad {
            let reply = try await call("rig_animate", #"{"skeleton":"Hero Rig","clip":"Walk","keys":\#(keys)}"#, fails: true)
            XCTAssertTrue(reply["message"]?.stringValue?.contains(words) == true, "\(reply)")
        }
        let after = await host.readSnapshot()
        XCTAssertEqual(before.revision, after.revision)
    }

    func testSinglePosesCanStartFromRestAndStandStraight() async throws {
        try await call("rig_animate", #"{"skeleton":"Hero Rig","clip":"Idle","keys":[{"frame":0,"moves":[{"bone":"Thigh.L","axis":[1,0,0],"degrees":10}]}]}"#)
        func turnLeft(_ degrees: Int, _ frame: Int, _ more: String = "") async throws -> JSONValue {
            try await call("rig_pose_edit", #"{"skeleton":"Hero Rig","action":"rotate","bones":["Thigh.L"],"axis":[1,0,0],"degrees":\#(degrees),"clip":"Idle","frame":\#(frame)\#(more)}"#)
        }
        let rested = try await turnLeft(30, 10, #","fromRest":true"#)
        XCTAssertNil(rested["note"])
        let a = try await turn("Thigh.L", clip: "Idle", frame: 10)
        XCTAssertEqual(a, 30, accuracy: 0.01)
        let added = try await turnLeft(5, 20)
        XCTAssertNotNil(added["note"], "Adding to a posed frame is said in the reply.")
        let b = try await turn("Thigh.L", clip: "Idle", frame: 20)
        XCTAssertEqual(b, 35, accuracy: 0.01)
        // Straight, although the bone is told to turn by nothing.
        _ = try await turnLeft(0, 30, #","fromRest":true"#)
        _ = try await turnLeft(30, 40, #","fromRest":true"#)
        let straight = try await turn("Thigh.L", clip: "Idle", frame: 30)
        XCTAssertEqual(straight, 0, accuracy: 0.01)
        // A pose that is already there is no mistake.
        let reset = try await call("rig_pose_edit", #"{"skeleton":"Hero Rig","action":"reset"}"#)
        XCTAssertEqual(reset["changed"]?.boolValue, false)
    }

    func testASetSharesOnePaletteThatGrowsAndRecolors() async throws {
        try await call("build_steps", #"""
        {"label":"Set","steps":[
          {"op":"material.add","name":"Wood","settings":{"baseColor":[0.5,0.2,0.1,1],"roughness":0.8,"metallic":0}},
          {"op":"material.add","name":"Iron","settings":{"baseColor":[0.3,0.3,0.3,1],"roughness":0.4,"metallic":1}},
          {"op":"material.add","name":"Leaf","settings":{"baseColor":[0.1,0.6,0.1,1],"roughness":0.8,"metallic":0}},
          {"op":"material.add","name":"Flame","settings":{"emissive":[2,1,0.2]}},
          {"op":"mesh.add","name":"Chest","positions":[[0,0,0],[1,0,0],[0,0,1],[0.3,1,0.3]],"faces":[[0,1,2],[0,3,1],[1,3,2],[2,3,0]],"materials":[0,1,0,2]},
          {"op":"material.assign","id":"Chest","slot":0,"materialID":"Wood"},
          {"op":"material.assign","id":"Chest","slot":1,"materialID":"Iron"},
          {"op":"material.assign","id":"Chest","slot":2,"materialID":"Flame"},
          {"op":"object.add","name":"Bush","primitive":"sphere"},
          {"op":"material.assign","id":"Bush","materialID":"Leaf"}]}
        """#)
        func faces(_ name: String) async throws -> [(material: String, uv: SIMD2<Float>)] {
            let scene = await host.readSnapshot(), data = try XCTUnwrap(scene.objects.values.first { $0.name == name }?.kind.meshData), mesh = try XCTUnwrap(scene.meshes[data.meshID])
            return mesh.faces.map { face in
                let corners = (0..<Int(face.cornerCount)).map { mesh.corners[Int(face.cornerStart) + $0].uv }
                XCTAssertTrue(corners.allSatisfy { $0.x == corners[0].x && $0.y == corners[0].y } || name == "Chest" && face.materialSlot == 2)
                return (data.materialSlots[Int(face.materialSlot)].flatMap { scene.materials[$0]?.name } ?? "", SIMD2(corners[0].x, corners[0].y))
            }
        }
        let first = try await call("game_asset_palette", #"{"objects":["Chest"],"palette":"Village"}"#)
        XCTAssertEqual(first["swatches"]?.arrayValue?.count, 2)
        XCTAssertEqual(first["kept"]?.arrayValue?.count, 1, "\(first)")
        let chest = try await faces("Chest")
        XCTAssertEqual(chest.map(\.material), ["Village", "Village", "Village", "Flame"])
        XCTAssertEqual(chest[0].uv, chest[2].uv)
        XCTAssertNotEqual(chest[0].uv, chest[1].uv)

        let second = try await call("game_asset_palette", #"{"objects":["Bush","Chest"],"palette":"Village"}"#)
        XCTAssertEqual(second["swatches"]?.arrayValue?.count, 3)
        XCTAssertEqual(second["swatches"]?.arrayValue?.prefix(2).map { $0 }, first["swatches"]?.arrayValue, "Old swatches stay where they are.")
        let still = try await faces("Chest")
        XCTAssertEqual(still.map(\.uv), chest.map(\.uv))
        let iron = try XCTUnwrap(second["swatches"]?.arrayValue?.first { $0["metallic"]?.doubleValue == 1 })
        XCTAssertEqual(iron["roughness"]?.doubleValue ?? 0, 0.4, accuracy: 0.01)

        let count = await host.readSnapshot().materials.count
        try await call("game_asset_palette", ##"{"palette":"Village","colors":[{"swatch":0,"color":"#224466","roughness":0.5}]}"##)
        let again = try await call("game_asset_palette", #"{"objects":["Chest"],"palette":"Village"}"#)
        XCTAssertEqual(again["changed"]?.boolValue, false)
        XCTAssertEqual(again["swatches"]?.arrayValue?.first?["color"]?.stringValue, "#224466")
        let scene = await host.readSnapshot()
        XCTAssertEqual([scene.materials.count, scene.images.count], [count, 2], "One material and its two pictures serve the whole set.")
        XCTAssertNotNil(scene.materials.values.first { $0.name == "Wood" })
        _ = try await host.undo()
        let undone = try await call("game_asset_palette", #"{"objects":["Chest"],"palette":"Village"}"#)
        XCTAssertEqual(undone["swatches"]?.arrayValue?.first, first["swatches"]?.arrayValue?.first, "A change of color is one undo step.")

        try await call("game_asset_palette", #"{"objects":["Chest"],"palette":"Wood"}"#, fails: true)
        try await call("game_asset_palette", ##"{"palette":"Village","colors":[{"swatch":9,"color":"#000000"}]}"##, fails: true)
        // A second palette would also recolor the copy that shares this shape.
        try await call("object_duplicate", #"{"object":"Bush","linked":true,"newName":"Bush 2"}"#)
        let shared = try await call("game_asset_palette", #"{"objects":["Bush"],"palette":"Forest"}"#, fails: true)
        XCTAssertTrue(shared["message"]?.stringValue?.contains("Bush 2") == true, "\(shared)")
    }

    func testPlainListsAndAPaletteMakeOneMaterial() async throws {
        let palette = try await call("image_add", ##"{"name":"Palette","cellSize":4,"colors":[["#ff0000","#00ff00"],["#0000ff","#ffffff"]]}"##)
        XCTAssertEqual(palette["width"]?.intValue, 8)
        let green = try XCTUnwrap(palette["cells"]?.arrayValue?[0].arrayValue?[1]["uv"]?.arrayValue).compactMap(\.doubleValue)
        XCTAssertEqual(green, [0.75, 0.25], "V points down.")
        try await call("build_steps", #"""
        {"label":"Hat","steps":[
          {"op":"material.add","name":"Hero"},
          {"op":"material.texture","materialID":"Hero","channel":"baseColor","imageID":"Palette"},
          {"op":"mesh.add","name":"Hat","positions":[[0,0,0],[1,0,0],[0,0,1],[0.3,1,0.3]],"faces":[[0,1,2],[0,3,1],[1,3,2],[2,3,0]],
           "uvs":[[0.75,0.25],[0.75,0.25],[0.75,0.25],[0.25,0.25],[0.25,0.25],[0.25,0.25],[0.25,0.75],[0.25,0.75],[0.25,0.75],[0.75,0.75],[0.75,0.75],[0.75,0.75]]},
          {"op":"material.assign","id":"Hat","materialID":"Hero"}]}
        """#)
        let scene = await host.readSnapshot(), hat = try XCTUnwrap(scene.objects.values.first { $0.name == "Hat" })
        let mesh = try XCTUnwrap(scene.meshes[try XCTUnwrap(hat.kind.meshData?.meshID)])
        XCTAssertEqual([mesh.vertexCount, mesh.faceCount], [4, 4])
        XCTAssertEqual(scene.materials.values.first { $0.name == "Hero" }?.baseColorTexture?.imageID, scene.images.values.first?.id)

        for (geometry, word) in [(#""positions":[[0,0],[1,0,0]],"faces":[[0,1,2]]"#, "positions"), (#""positions":[[0,0,0],[1,0,0],[0,0,1]],"faces":[[0,1]]"#, "face 0"),
                                 (#""positions":[[0,0,0],[1,0,0],[0,0,1]],"faces":[[0,1,-2]]"#, "faces"), (#""positions":"abc","faces":[[0,1,2]]"#, "")] {
            let reply = try await call("build_steps", #"{"label":"Bad","steps":[{"op":"mesh.add","name":"Bad",\#(geometry)}]}"#, fails: true)
            XCTAssertTrue(word.isEmpty || reply["message"]?.stringValue?.contains(word) == true, "\(reply)")
        }
        try await call("image_add", ##"{"name":"Odd","colors":[["#ff0000"],["#00ff00","#0000ff"]]}"##, fails: true)
        try await call("image_add", ##"{"name":"Odd","colors":[["red"]]}"##, fails: true)
        try await call("image_add", #"{"path":"/nowhere/at/all.png"}"#, fails: true)
        try await call("image_add", ##"{"name":"Palette","colors":[["#ff0000"]]}"##, fails: true)
        let after = await host.readSnapshot()
        XCTAssertEqual(after.revision, scene.revision)
    }
}
