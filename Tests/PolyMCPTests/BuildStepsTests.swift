import XCTest
import PolyCore
@testable import PolyMCP

final class BuildStepsTests: XCTestCase {
    private let host = InMemoryMCPDocumentHost(initialSnapshot: .makeDefault())
    private lazy var tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())

    private func build(_ steps: String, label: String = "Table") async throws -> (failed: Bool, reply: JSONValue) {
        let list = try JSONDecoder().decode(JSONValue.self, from: Data(steps.utf8))
        let result = await tools.callTool(name: "build_steps", arguments: ["steps": list, "label": .string(label)])
        guard case .text(let text)? = result.content.first else { throw XCTSkip("No answer") }
        return (result.isError, try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)))
    }

    private func object(_ name: String) async throws -> SceneObject {
        let scene = await host.readSnapshot()
        return try XCTUnwrap(scene.objects.values.first { $0.name == name })
    }

    func testNamesStandForThingsMadeInTheSameCall() async throws {
        let before = await host.readSnapshot()
        let answer = try await build("""
        [{"op":"material.add","name":"Oak","settings":{"roughness":0.6}},
         {"op":"object.add","name":"Top","primitive":"cube"},
         {"op":"object.add","id":"leg","name":"Leg 1","primitive":"cylinder"},
         {"op":"object.transform","id":"Top","translation":[0,0.7,0],"scale":[1.2,0.05,0.7]},
         {"op":"object.parent","id":"leg","parentID":"Top"},
         {"op":"material.assign","id":"Top","materialID":"Oak"},
         {"op":"modifier.add","id":"Top","modifierID":"soft","kind":"bevel","settings":{"width":0.01}},
         {"op":"modifier.set","id":"Top","modifierID":"soft","enabled":false}]
        """)
        XCTAssertFalse(answer.failed, "\(answer.reply)")
        let top = try await object("Top"), leg = try await object("Leg 1"), history = await host.readHistorySummary()
        XCTAssertEqual(top.transform.translation.y, 0.7)
        XCTAssertEqual(leg.parentID, top.id)
        XCTAssertEqual(top.kind.meshData?.modifiers.first?.enabled, false)
        XCTAssertEqual(history.undoCount, 1)
        XCTAssertEqual(history.undoActionName, "Table")
        let undone = try await host.undo()
        XCTAssertEqual(undone.snapshot.semanticHash(), before.semanticHash())
    }

    func testKeysAndMarkersWorkByName() async throws {
        _ = try await host.applyCommand(.createClip(clip: AnimationClip(name: "Shot", endFrame: 48)), label: nil)
        let answer = try await build("""
        [{"op":"object.add","name":"Ball","primitive":"sphere"},
         {"op":"curve.edit","clipID":"Shot","operation":"insert","ownerID":"Ball","channel":"position","frame":0,"vector":[0,0,0]},
         {"op":"curve.edit","clipID":"Shot","operation":"insert","ownerID":"Ball","channel":"position","frame":24,"vector":[0,2,0]},
         {"op":"key.move","clipID":"Shot","ownerID":"Ball","fromFrame":24,"frames":6},
         {"op":"marker.edit","clipID":"Shot","operation":"add","name":"Land","frame":30},
         {"op":"marker.edit","clipID":"Shot","operation":"update","markerID":"Land","frame":31}]
        """)
        XCTAssertFalse(answer.failed, "\(answer.reply)")
        let ball = try await object("Ball"), scene = await host.readSnapshot(), clip = try XCTUnwrap(scene.clips.values.first { $0.name == "Shot" })
        XCTAssertEqual(scene.animationCurves(clipID: clip.id).first { $0.owner == ball.id.rawValue }?.keys.map(\.tick), [0, clip.tick(atFrame: 30)])
        XCTAssertEqual(clip.action?.markers.map(\.tick), [clip.tick(atFrame: 31)])
        let later = try await build(#"[{"op":"marker.edit","clipID":"Shot","operation":"remove","markerID":"Land"},{"op":"clip.set","clipID":"Shot","name":"Bounce"}]"#)
        XCTAssertFalse(later.failed, "\(later.reply)")
    }

    func testCompositingWorksByName() async throws {
        let answer = try await build("""
        [{"op":"object.add","name":"Ball","primitive":"sphere"},
         {"op":"composite.add","operation":"glare","name":"Glow","settings":{"strength":1.5}},
         {"op":"composite.add","operation":"objectMask","name":"Only Ball","objectIDs":["Ball"],"afterID":"Glow"},
         {"op":"composite.edit","operation":"useInRenders"}]
        """)
        XCTAssertFalse(answer.failed, "\(answer.reply)")
        let ball = try await object("Ball"), scene = await host.readSnapshot(), graph = try XCTUnwrap(scene.compositeGraph)
        guard case .effect(let mask)? = graph.nodes.first(where: { $0.name == "Only Ball" })?.operation else { return XCTFail("mask") }
        XCTAssertEqual(mask.targets, [ball.id.rawValue])
        XCTAssertEqual(graph.isActive, true)
        let later = try await build(#"[{"op":"composite.edit","operation":"duplicate","nodeID":"Glow","newNodeID":"Second"},{"op":"composite.set","nodeID":"Second","name":"Soft"},{"op":"composite.edit","operation":"mute","nodeID":"Glow"}]"#)
        XCTAssertFalse(later.failed, "\(later.reply)")
        let after = await host.readSnapshot().compositeGraph
        XCTAssertEqual(after?.nodes.filter { $0.name == "Soft" }.count, 1)
        XCTAssertEqual(after?.muted?.count, 1)
    }

    func testCollectionsAndCopiesWorkByName() async throws {
        let answer = try await build("""
        [{"op":"collection.add","name":"House"},{"op":"collection.add","name":"Roof","parentCollectionID":"House"},
         {"op":"object.add","name":"Tile","primitive":"cube"},{"op":"object.collection","ids":["Tile"],"collectionID":"Roof"},
         {"op":"material.add","name":"Clay"},{"op":"material.copy","materialID":"Clay","name":"Dark Clay"},
         {"op":"material.assign","id":"Tile","materialID":"Dark Clay"},{"op":"object.lock","ids":["Tile"],"locked":true}]
        """)
        XCTAssertFalse(answer.failed, "\(answer.reply)")
        let scene = await host.readSnapshot(), tile = try await object("Tile")
        XCTAssertEqual(scene.collections[tile.collectionID]?.name, "Roof")
        XCTAssertEqual(scene.collections[tile.collectionID]?.parentID.flatMap { scene.collections[$0]?.name }, "House")
        XCTAssertEqual(tile.kind.meshData?.materialSlots.compactMap { $0 }.first.flatMap { scene.materials[$0]?.name }, "Dark Clay")
        XCTAssertTrue(tile.locked)
    }

    func testLaterCallsFindThingsByName() async throws {
        _ = try await build(#"[{"op":"object.add","name":"Wall","primitive":"cube"},{"op":"object.add","name":"Hole","primitive":"cube"}]"#)
        let answer = try await build(#"[{"op":"modifier.add","id":"Wall","kind":"boolean","settings":{"targetObject":"Hole","booleanOp":"difference"}}]"#)
        XCTAssertFalse(answer.failed, "\(answer.reply)")
        let hole = try await object("Hole"), wall = try await object("Wall")
        let modifier = try XCTUnwrap(wall.kind.meshData?.modifiers.first)
        XCTAssertTrue("\(modifier.kind)".contains(hole.id.uuidString), "\(modifier.kind)")
    }

    func testARefusedStepNamesItsObject() async throws {
        let made = try await build(#"[{"op":"object.add","name":"Mast","primitive":"cube"}]"#)
        XCTAssertFalse(made.failed)
        let scene = await host.readSnapshot(), mast = try XCTUnwrap(scene.objects.values.first { $0.name == "Mast" }).id.uuidString
        for (steps, words) in [
            (#"[{"op":"object.transform","id":"Mast","scale":[1,1]}]"#, "Step 1, object.transform of 'Mast'"),
            (#"[{"op":"object.transform","id":"\#(mast)","scale":[1,1]}]"#, "Step 1, object.transform of 'Mast'"),
            (#"[{"op":"object.transform","id":"\#(mast.uppercased())","scale":[1,1]}]"#, "Step 1, object.transform of 'Mast'"),
            (#"[{"op":"object.add","name":"Sail","primitive":"cube"},{"op":"object.transform","id":"Sail","scale":[1,1]}]"#, "Step 2, object.transform of 'Sail'"),
            (#"[{"op":"object.add","id":"sail","name":"Top Sail","primitive":"cube"},{"op":"object.transform","id":"sail","scale":[1,1]}]"#, "Step 2, object.transform of 'Top Sail'"),
            (#"[{"op":"object.rename","id":"Mast"}]"#, "Step 1, object.rename of 'Mast'"),
            (#"[{"op":"object.add","name":"Flag","primitive":"flag"}]"#, "Step 1, object.add of 'Flag'")
        ] {
            let answer = try await build(steps)
            XCTAssertTrue(answer.failed)
            XCTAssertTrue(answer.reply["message"]?.stringValue?.hasPrefix(words) == true, "\(answer.reply)")
            XCTAssertFalse(answer.reply["message"]?.stringValue?.contains("(command ") == true, "\(answer.reply)")
        }
    }

    func testOneUnknownCommandDoesNotHideTheOthers() async throws {
        func look(_ names: String) async throws -> (reply: [String: JSONValue], failed: Bool) {
            let given = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: Data(#"{"names":\#(names)}"#.utf8)).objectValue)
            let result = await tools.callTool(name: "build_commands", arguments: given)
            guard case .text(let text)? = result.content.first else { return ([:], result.isError) }
            return (try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)).objectValue ?? [:], result.isError)
        }
        let some = try await look(#"["object.add","object.tranform","mesh.transform","xyzzy"]"#)
        XCTAssertFalse(some.failed)
        XCTAssertEqual(some.reply["commands"]?.arrayValue?.compactMap { $0.objectValue?["name"]?.stringValue }, ["object.add"])
        let unknown = (some.reply["unknown"]?.arrayValue ?? []).compactMap(\.objectValue)
        XCTAssertEqual(unknown.map { $0["name"]?.stringValue }, ["object.tranform", "mesh.transform", "xyzzy"])
        XCTAssertEqual(unknown.first?["closest"], .array([.string("object.transform")]))
        XCTAssertTrue(unknown[1]["closest"]?.arrayValue?.contains(.string("object.transform")) == true, "\(unknown)")
        XCTAssertEqual(unknown.last?["closest"], .array([]))
        let none = try await look(#"["object.tranform"]"#)
        XCTAssertTrue(none.failed)
        XCTAssertTrue(none.reply["suggestedAction"]?.stringValue?.contains("object.transform") == true, "\(none.reply)")
    }

    func testARefusedStepChangesNothingAndSaysWhich() async throws {
        let before = await host.readSnapshot()
        for (steps, code) in [
            (#"[{"op":"object.add","name":"A","primitive":"cube"},{"op":"object.rename","id":"Nobody","name":"B"}]"#, "NOT_FOUND"),
            (#"[{"op":"object.add","name":"A","primitive":"cube"},{"op":"object.fly"}]"#, "UNKNOWN_COMMAND"),
            (#"[{"op":"object.add","name":"A","primitive":"cube"},{"op":"object.transform","id":"A","position":[0,1,0]}]"#, "UNKNOWN_SETTING"),
            (#"[{"op":"object.add","name":"A","primitive":"cube"},{"op":"object.rename","id":"A"}]"#, "MISSING_PARAM"),
            (#"[{"op":"object.add","name":"A","primitive":"cube"},{"op":"object.transform","id":"A","scale":[1,1]}]"#, "INVALID_COMMAND")
        ] {
            let answer = try await build(steps)
            XCTAssertTrue(answer.failed)
            XCTAssertEqual(answer.reply["code"]?.stringValue, code)
            XCTAssertTrue(answer.reply["message"]?.stringValue?.hasPrefix("Step 2") == true, "\(answer.reply)")
        }
        let after = await host.readSnapshot()
        XCTAssertEqual(after.semanticHash(), before.semanticHash())
    }

    func testTwoThingsWithOneNameAreNotGuessed() async throws {
        // New things count on, but a person or an agent can still give a name that is taken.
        let made = try await build(#"[{"op":"object.add","name":"Twin","primitive":"cube"},{"op":"object.add","name":"Other","primitive":"cube"},{"op":"object.rename","id":"Other","name":"Twin"}]"#)
        XCTAssertFalse(made.failed, "\(made.reply)")
        let scene = await host.readSnapshot()
        XCTAssertEqual(scene.objects.values.filter { $0.name == "Twin" }.count, 2)
        let answer = try await build(#"[{"op":"object.rename","id":"Twin","name":"One"}]"#)
        XCTAssertEqual(answer.reply["code"]?.stringValue, "AMBIGUOUS_NAME")
    }

    func testEveryCommandCanBeLookedUp() throws {
        XCTAssertFalse(BuildSteps.commands.isEmpty)
        for name in BuildSteps.commands.map(\.name) + ["bevel", "extrude", "mirror"] {
            XCTAssertFalse(try MCPToolRegistry.describeBuildCommands(["names": .array([.string(name)])]).isError)
        }
        XCTAssertThrowsError(try MCPToolRegistry.describeBuildCommands(["names": .array([.string("fly")])]))
    }
}
