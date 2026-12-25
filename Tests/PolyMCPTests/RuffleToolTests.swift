import PolyCore
import PolyEvaluation
@testable import PolyMCP
import simd
import XCTest

final class RuffleToolTests: XCTestCase {
    private let host = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty())
    private lazy var tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())

    @discardableResult
    private func call(_ tool: String, _ settings: String, fails: Bool = false, line: UInt = #line) async throws -> JSONValue {
        let given = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: Data(settings.utf8)).objectValue)
        let result = await tools.callTool(name: tool, arguments: given)
        XCTAssertEqual(result.isError, fails, "\(tool): \(result.content)", line: line)
        guard case .text(let text) = result.content.first else { throw PolyCoreError.invalidOperation("No reply") }
        return fails ? .string(text) : try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    func testAddChangeListRemoveAndUndo() async throws {
        try await call("character_add", #"{"name":"Hero","moves":["walk"]}"#)
        let bare = await host.readSnapshot()
        let made = try await call("character_ruffle", ##"{"character":"Hero","action":"add","place":"waist","layers":3,"rise":0.3,"swing":0.7,"color":"#ffffff"}"##)
        XCTAssertEqual(made["ruffle"]?.stringValue, "Hero Skirt")
        _ = try await host.undo()
        let undone = await host.readSnapshot()
        XCTAssertEqual(undone.semanticHash(), bare.semanticHash(), "one step takes it off")
        _ = try await host.redo()
        try await call("character_ruffle", #"{"character":"Hero","action":"add","place":"waist","layers":1,"opening":0.4}"#)
        let changed = try await call("character_ruffle", #"{"character":"Hero Rig","action":"change","ruffle":"Hero Skirt","fullness":3,"triangles":100000}"#)
        XCTAssertEqual(changed["layers"]?.intValue, 3, "what is left out stays")
        XCTAssertEqual(changed["fullness"]?.doubleValue, 3)
        XCTAssertEqual(changed["limit"]?.intValue, 100_000)
        XCTAssertEqual(made["bloomers"]?.boolValue, true, "hips and thighs are covered unless somebody turns it off")
        XCTAssertEqual(changed["bloomers"]?.boolValue, true)
        // The skirt swings in the clip, and symbols can have places of their own.
        let dressed = await host.readSnapshot()
        XCTAssertGreaterThan(dressed.clips.values.first?.tracks.count ?? 0, bare.clips.values.first?.tracks.count ?? 0)
        let placed = try await call("character_ruffle", #"{"character":"Hero","action":"change","ruffle":"Hero Skirt","symbols":["heart 1 -20 0.5 0.8","club 2"]}"#)
        XCTAssertEqual(placed["symbols"]?.arrayValue?.compactMap(\.stringValue), ["heart 1 -20 0.5 0.8", "club 2 0 0.5 1"])
        XCTAssertEqual(placed["print"]?.stringValue, "cardSuits")
        let slim = try await call("character_ruffle", #"{"character":"Hero","action":"change","ruffle":"Hero Skirt","symbols":["heart 1 -20 0.5 0.8 0.7"]}"#)
        XCTAssertEqual(slim["symbols"]?.arrayValue?.compactMap(\.stringValue), ["heart 1 -20 0.5 0.8 0.7"])
        let even = try await call("character_ruffle", #"{"character":"Hero","action":"change","ruffle":"Hero Skirt","symbols":[]}"#)
        XCTAssertEqual(even["symbols"]?.arrayValue?.count, 0)
        let listed = try await call("character_ruffle", #"{"character":"Hero","action":"list"}"#)
        XCTAssertEqual(listed["ruffles"]?.arrayValue?.compactMap { $0["ruffle"]?.stringValue }, ["Hero Skirt", "Hero Skirt 2"])
        let left = try await call("character_ruffle", #"{"character":"Hero","action":"remove","ruffle":"Hero Skirt 2"}"#)
        XCTAssertEqual(left["ruffles"]?.arrayValue?.count, 1)
    }

    /// Bones that were taken out for a game stay out when a skirt gets another color, symbols or fewer triangles. A new shape brings them back and says so.
    func testBonesThatWereTakenOutStayOut() async throws {
        try await call("character_add", #"{"name":"Hero","moves":["walk"]}"#)
        try await call("character_ruffle", #"{"character":"Hero","action":"add","place":"waist","swing":0.7}"#)
        try await call("character_ruffle", ##"{"character":"Hero","action":"add","place":"waist","layers":1,"opening":0.3,"length":0.8}"##)
        func state() async throws -> (rig: SkeletonResource, cloth: Int, pulls: [ObjectID: [VertexSkinInfluence]]) {
            let scene = await host.readSnapshot(), rig = try XCTUnwrap(scene.skeletons.values.first)
            let pulls = scene.objects.values.filter { $0.ruffle != nil }.map { object -> (ObjectID, [VertexSkinInfluence]) in
                let data = object.kind.meshData!
                return (object.id, scene.meshes[data.meshID]!.vertices.compactMap { data.skinBinding!.vertexWeights[$0.id] })
            }
            for (_, list) in pulls { XCTAssertTrue(list.allSatisfy { pull in abs((0..<4).reduce(Float(0)) { $0 + pull.weights[$1] } - 1) < 0.01 && (0..<4).allSatisfy { pull.weights[$0] == 0 || Int(pull.jointIndices[$0]) < rig.joints.count } }) }
            return (rig, rig.joints.count { $0.name.hasPrefix("Cloth ") }, Dictionary(uniqueKeysWithValues: pulls))
        }
        let whole = try await state()
        try await call("rig_reduce_bones", #"{"skeleton":"Hero Rig","limits":[{"bones":["Cloth *"],"atMost":6}]}"#)
        let light = try await state()
        XCTAssertGreaterThan(whole.cloth, 6)
        XCTAssertEqual(light.cloth, 6)
        for change in [##""color":"#aa3344""##, #""symbols":["heart 1 0 0.5 1"]"#, #""swing":0.5"#, #""print":"stripes""#, #""triangles":5000"#, #""edge":"plain""#] {
            let answer = try await call("character_ruffle", #"{"character":"Hero","action":"change","ruffle":"Hero Skirt",\#(change)}"#), now = try await state()
            XCTAssertNil(answer["note"], change)
            XCTAssertEqual(now.rig.joints, light.rig.joints, change)
            if change.contains("color") { XCTAssertEqual(now.pulls, light.pulls, "a color leaves every weight alone, also on what lies over the skirt") }
        }
        let longer = try await call("character_ruffle", #"{"character":"Hero","action":"change","ruffle":"Hero Skirt","length":1.3}"#), back = try await state()
        XCTAssertGreaterThan(back.cloth, 6)
        XCTAssertTrue(longer["note"]?.stringValue?.contains("not there before") == true, "\(longer)")
        _ = try await host.undo()
        let undone = try await state()
        XCTAssertEqual(undone.rig.joints, light.rig.joints, "one undo takes them out again")
    }

    /// A skirt lies over the legs whichever tool poses them: the goal of a foot can also be moved like any object.
    func testASkirtFollowsAGoalThatIsMovedAsAnObject() async throws {
        try await call("character_add", #"{"name":"Hero","moves":["walk"]}"#)
        try await call("character_ruffle", #"{"character":"Hero","action":"add","place":"waist","swing":0.7}"#)
        let before = await host.readSnapshot(), rig = try XCTUnwrap(before.skeletons.values.first), cloth = Set(rig.joints.filter { $0.name.hasPrefix("Cloth ") }.map(\.id))
        XCTAssertFalse(cloth.isEmpty)
        let foot = try XCTUnwrap(rig.ikConstraints.first { $0.name.contains("Foot") && $0.name.hasSuffix(".L") }), goal = try XCTUnwrap(foot.targetObjectID.flatMap { before.objects[$0] })
        var place = goal.transform
        place.translation += [0, 0.3, 0] + simd_normalize(try HumanBones(rig).forward) * 0.5
        _ = try await host.applyCommand(.setTransform(objectID: goal.id, transform: place), label: "Move")
        let after = await host.readSnapshot(), now = try XCTUnwrap(after.skeletons[rig.id])
        XCTAssertNotEqual(now.poseOverrides.filter { cloth.contains($0.key) }, rig.poseOverrides.filter { cloth.contains($0.key) }, "the skirt goes along")
        _ = try await host.undo()
        let undone = await host.readSnapshot()
        XCTAssertEqual(undone.semanticHash(), before.semanticHash(), "in the same step")
    }

    /// Whatever is changed on a skirt after the figure was posed in a clip, its top stays at the waist and it covers as much as before.
    func testAChangeAfterThePoseKeepsASkirtInPlace() async throws { try await change(from: 0.7) }
    /// The same when the skirts get bones only after the pose.
    func testSwingAfterThePoseKeepsASkirtInPlace() async throws { try await change(from: 0) }

    private func change(from swing: Double) async throws {
        try await call("character_add", #"{"name":"Hero","detail":"medium","moves":["idle"]}"#)
        try await call("character_dress", #"{"character":"Hero","pieces":["boots"]}"#)
        try await call("character_strap", #"{"character":"Hero","set":"belt"}"#)
        try await call("character_ruffle", #"{"character":"Hero","action":"add","place":"waist","layers":3,"swing":\#(swing)}"#)
        try await call("character_ruffle", #"{"character":"Hero","action":"add","place":"waist","layers":1,"length":1.5,"opening":0.3,"swing":\#(swing),"over":1}"#)
        var scene = await host.readSnapshot()
        let rig = try XCTUnwrap(scene.skeletons.values.first), body = try HumanBones(rig), rest = rig.restWorldMatrices(), up = simd_normalize(body.up)
        for (side, bone) in [("L", body.left), ("R", body.right)] {
            let goal = SceneObject(name: "Grip \(side)", collectionID: scene.rootCollectionID, transform: Transform(translation: rest[bone.hand]!.transformPoint(.zero) + up * 0.2), kind: .empty)
            _ = try await host.applyCommand(.addObject(object: goal, mesh: nil, meshName: nil), label: nil)
            try await call("rig_add_ik", #"{"skeleton":"Hero Rig","endEffectorJoint":"\#(bone.hand.uuidString)","targetObject":"Grip \#(side)"}"#)
        }
        let down = -up * 0.28, wide = simd_normalize(simd_cross(up, body.forward)) * 0.25
        func text(_ v: SIMD3<Double>) -> String { "[\(v.x),\(v.y),\(v.z)]" }
        let names = Dictionary(uniqueKeysWithValues: rig.joints.map { ($0.id, $0.name) }), root = try XCTUnwrap(rig.joints.first { $0.parentJointID == nil }).name
        print("BONES", root, names[body.hips] ?? "", rig.ikConstraints.map(\.name))
        try await call("rig_animate", #"{"skeleton":"Hero Rig","clip":"Match","keys":[{"frame":0,"moves":[{"bone":"\#(names[body.hips]!)","offset":\#(text(down))},{"bone":"Foot.L","offset":\#(text(wide))},{"bone":"Foot.R","offset":\#(text(-wide))}]}]}"#)
        /// The top and the hem of every skirt above the hips, as the clip shows them.
        func heights() async throws -> [String: SIMD2<Double>] {
            scene = await host.readSnapshot()
            let rig = try XCTUnwrap(scene.skeletons[rig.id]), clip = try XCTUnwrap(scene.clips.values.first { $0.name == "Match" }), pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, tick: 0).pose
            let worlds = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose), curves: scene.rigCurves, inOwnSpace: true).jointWorldMatrices
            let rest = rig.restWorldMatrices(), skin = rig.joints.map { worlds[$0.id]! * rest[$0.id]!.inverse }, hips = simd_dot(worlds[body.hips]!.transformPoint(.zero), up)
            return try Dictionary(uniqueKeysWithValues: scene.objectOrder.filter { scene.objects[$0]?.ruffle != nil }.map { id in
                let object = scene.objects[id]!, data = object.kind.meshData!, pulls = try XCTUnwrap(data.skinBinding).vertexWeights, world = scene.matrix(of: id, asSeenBy: rig)
                let all = scene.meshes[data.meshID]!.vertices.map { vertex -> Double in
                    let p = world.transformPoint(SIMD3<Double>(pgVec3d: vertex.position)), pull = pulls[vertex.id]!
                    return simd_dot((0..<4).reduce(SIMD3<Double>.zero) { $0 + skin[Int(pull.jointIndices[$1])].transformPoint(p) * Double(pull.weights[$1]) }, up) - hips
                }
                return (object.name, SIMD2(all.max()!, all.min()!))
            })
        }
        let first = try await heights()
        print("HEIGHTS posed", first)
        for name in first.keys.sorted() {
            for change in [#""swing":0"#, #""swing":0.7"#, #""stiffness":0.6"#, #""layers":2"#, #""flare":0.2"#, #""bloomers":false"#, #""bloomers":true"#, #""seed":4"#] {
                let before = await host.readSnapshot(), old = try await heights()
                try await call("character_ruffle", #"{"character":"Hero","action":"change","ruffle":"\#(name)",\#(change)}"#)
                let now = try await heights()
                print("HEIGHTS", name, change, now)
                for (piece, height) in now {
                    XCTAssertEqual(height.x, first[piece]!.x, accuracy: 0.03, "\(change) on \(name): the top of \(piece) stays at the waist")
                    XCTAssertEqual(height.y, old[piece]!.y, accuracy: 0.2, "\(change) on \(name): \(piece) hangs as before")
                }
                _ = try await host.undo()
                let undone = await host.readSnapshot()
                XCTAssertEqual(undone.semanticHash(), before.semanticHash(), "\(change) in one step")
                _ = try await host.redo()
            }
        }
    }

    /// Every look of the panel has a name for agents, which also tells the place.
    func testLooksHaveNames() async throws {
        try await call("character_add", #"{"name":"Hero"}"#)
        for style in RuffleStyle.allCases {
            let made = try await call("character_ruffle", #"{"character":"Hero","action":"add","style":"\#(style.rawValue)"}"#)
            XCTAssertEqual(made["place"]?.stringValue, style.ruffle.place.rawValue)
            XCTAssertEqual(made["length"]?.doubleValue, style.ruffle.length, style.rawValue)
            _ = try await host.undo()
        }
        let made = try await call("character_ruffle", #"{"character":"Hero","action":"add","style":"overskirt","swing":0.5,"triangles":90000}"#)
        let heavy = try await call("character_ruffle", #"{"character":"Hero","action":"change","ruffle":"Hero Skirt","style":"heavyCloth","length":1.2}"#)
        XCTAssertEqual(heavy["length"]?.doubleValue, 1.2)
        XCTAssertEqual(heavy["depth"]?.doubleValue, 1)
        XCTAssertEqual(heavy["seed"]?.intValue, 7)
        XCTAssertEqual(heavy["swing"]?.doubleValue, 0.5, "how it moves stays")
        XCTAssertEqual(heavy["limit"]?.intValue, 90_000)
        XCTAssertNotEqual(made["seed"]?.intValue, 7)
        let before = await host.readSnapshot()
        try await call("character_ruffle", #"{"character":"Hero","action":"change","ruffle":"Hero Skirt","style":"cuffs"}"#, fails: true)
        let after = await host.readSnapshot()
        XCTAssertEqual(before.semanticHash(), after.semanticHash())
    }

    /// The corners of the layers at an opening are round, and no layer rises past the seam for it.
    func testOpenSkirtsEndAtTheWaist() async throws {
        try await call("character_add", #"{"name":"Hero","detail":"medium"}"#)
        for (layers, opening, length) in [(1, 0.3, 1.5), (2, 0.3, 1.5), (2, 0.1, 1.5), (3, 0.3, 1), (5, 0.3, 1), (5, 0.05, 1)] {
            try await call("character_ruffle", #"{"character":"Hero","action":"add","place":"waist","layers":\#(layers),"length":\#(length),"opening":\#(opening)}"#)
            let scene = await host.readSnapshot(), rig = try XCTUnwrap(scene.skeletons.values.first), body = try HumanBones(rig), up = simd_normalize(body.up), hips = rig.restWorldMatrices()[body.hips]!.transformPoint(.zero)
            let object = try XCTUnwrap(scene.objects.values.first { $0.ruffle != nil }), mesh = try XCTUnwrap(scene.meshes[object.kind.meshData!.meshID]), world = scene.matrix(of: object.id, asSeenBy: rig)
            let top = mesh.vertices.map { simd_dot(world.transformPoint(SIMD3<Double>(pgVec3d: $0.position)) - hips, up) }.max() ?? 1
            XCTAssertLessThan(top, 0.1, "\(layers) layers open by \(opening)")
            _ = try await host.undo()
        }
    }

    func testWrongSettingsAreRefusedAndChangeNothing() async throws {
        try await call("character_add", #"{"name":"Hero","moves":[]}"#)
        let before = await host.readSnapshot()
        for settings in [#"{"character":"Hero","action":"add"}"#, #"{"character":"Hero","action":"add","place":"knee"}"#, #"{"character":"Hero","action":"add","place":"neck","volume":2}"#,
                         #"{"character":"Hero","action":"add","place":"neck","fullness":9}"#, #"{"character":"Hero","action":"add","place":"neck","layers":0}"#, #"{"character":"Hero","action":"change","ruffle":"Hero"}"#,
                         #"{"character":"Hero","action":"add","place":"waist","triangles":10}"#, #"{"character":"Hero","action":"add","place":"waist","color":"red"}"#, #"{"character":"Hero","action":"sew"}"#,
                         #"{"character":"Hero","action":"add","place":"waist","symbols":["star 1"]}"#, #"{"character":"Hero","action":"add","place":"waist","layers":2,"symbols":["heart 5"]}"#] {
            let reply = try await call("character_ruffle", settings, fails: true)
            XCTAssertTrue(reply.stringValue?.contains("Nothing was changed") == true, "\(settings) \(reply)")
        }
        let after = await host.readSnapshot()
        XCTAssertEqual(after.semanticHash(), before.semanticHash())
    }
}
