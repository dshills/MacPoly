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
            // Sending the same poses again gives the same clip. Nothing piles up.
            try await call("rig_animate", walk)
        }
        let scene = await host.readSnapshot()
        XCTAssertEqual(scene.clips.count, 1)
        _ = try await host.undo(); _ = try await host.undo(); _ = try await host.undo()
        let before = await host.readSnapshot()
        XCTAssertTrue(before.clips.isEmpty, "Each call is one undo step.")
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
