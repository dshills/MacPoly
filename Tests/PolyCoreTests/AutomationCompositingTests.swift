import XCTest
@testable import PolyCore
@testable import PolyAutomation

/// The script commands for the compositing graph.
final class AutomationCompositingTests: XCTestCase {
    private var scene = DocumentSnapshot.makeDefault()

    private func plan(_ commands: [[String: Any]]) throws -> (command: DocumentCommand?, results: [[String: Any]]) {
        let plan = try AutomationRegistry.prepare(JSONSerialization.data(withJSONObject: ["version": 1, "commands": commands]), snapshot: scene)
        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: plan.reply) as? [String: Any])
        return (plan.command, try XCTUnwrap(reply["results"] as? [[String: Any]]))
    }

    @discardableResult private func run(_ commands: [String: Any]...) throws -> CompositeGraph? {
        scene = try DocumentReducer.apply(command: XCTUnwrap(try plan(commands).command), to: scene, selection: scene.defaultInitialSelection).get().snapshot
        return scene.compositeGraph
    }

    private func refusal(_ command: [String: Any]) -> String {
        do { _ = try plan([command]); return "" } catch { return error.localizedDescription }
    }

    func testAScriptBuildsAndChangesAGraph() throws {
        let glow = NodeID().uuidString, mask = NodeID().uuidString, ramp = NodeID().uuidString, curves = NodeID().uuidString, copy = NodeID().uuidString
        let box = try XCTUnwrap(scene.defaultInitialSelection.activeObjectID).uuidString
        var graph = try XCTUnwrap(run(
            ["op": "composite.add", "nodeID": glow, "operation": "glare", "name": "Glow", "settings": ["type": "star", "points": 6, "tint": [1, 0.5, 0.2]]],
            ["op": "composite.add", "nodeID": mask, "operation": "objectMask", "objectIDs": [box], "afterID": glow],
            ["op": "composite.add", "nodeID": ramp, "operation": "colorRamp", "settings": ["ramp": [0, 0, 0, 0, 1, 1, 1, 0.5, 0.25, 1]]],
            ["op": "composite.add", "nodeID": curves, "operation": "curves", "settings": ["all": [0, 0.1, 1, 0.9]]],
            ["op": "composite.set", "nodeID": glow, "x": 500, "y": -20, "settings": ["strength": 2]],
            ["op": "composite.edit", "operation": "useInRenders"]))
        func node(_ id: String) throws -> CompositeNode { try XCTUnwrap(graph.node(XCTUnwrap(NodeID(uuidString: id)))) }
        XCTAssertEqual(try node(glow).name, "Glow")
        XCTAssertEqual(try node(glow).operation.value("points"), .int(6))
        XCTAssertEqual(try node(glow).operation.value("tint"), .color([1, 0.5, 0.2, 1]))
        XCTAssertEqual(try node(glow).operation.value("strength"), .float(2))
        XCTAssertEqual(graph.layout?[try node(glow).id], [500, -20])
        XCTAssertEqual(graph.links.first { $0.toNodeID.uuidString == glow && $0.toSocket == "Mask" }?.fromNodeID.uuidString, mask)
        guard case .effect(let colors) = try node(ramp).operation, case .effect(let shape) = try node(curves).operation else { return XCTFail("effects") }
        XCTAssertEqual(colors.stops, [.init(0, [0, 0, 0, 1]), .init(1, [1, 0.5, 0.25, 1])])
        XCTAssertEqual(shape[curve: .combined], [[0, 0.1], [1, 0.9]])
        XCTAssertEqual(graph.outputs[0].node.uuidString, curves, "Each step goes before the finished picture.")
        XCTAssertEqual(graph.isActive, true)

        let report = try XCTUnwrap(plan([["op": "composite.get"]]).results.first)
        XCTAssertEqual(report["outputID"] as? String, curves)
        XCTAssertEqual((report["nodes"] as? [[String: Any]])?.count, graph.nodes.count)
        // What a script reads it can write back.
        for item in try XCTUnwrap(report["nodes"] as? [[String: Any]]) where (item["settings"] as? [String: Any])?.isEmpty == false {
            XCTAssertEqual(refusal(["op": "composite.set", "nodeID": item["id"]!, "settings": item["settings"]!]), "")
        }

        graph = try XCTUnwrap(run(["op": "composite.edit", "operation": "duplicate", "nodeID": glow, "newNodeID": copy], ["op": "composite.edit", "operation": "mute", "nodeID": copy],
                                  ["op": "composite.edit", "operation": "disconnect", "nodeID": glow, "input": "Mask"], ["op": "composite.edit", "operation": "connect", "fromID": copy, "nodeID": ramp],
                                  ["op": "composite.edit", "operation": "output", "nodeID": ramp], ["op": "composite.edit", "operation": "remove", "nodeID": curves],
                                  ["op": "composite.edit", "operation": "skipInRenders"], ["op": "composite.edit", "operation": "tidy"]))
        XCTAssertEqual(graph.muted, [try node(copy).id])
        XCTAssertFalse(graph.linkedInputs(of: try node(glow).id).contains("Mask"))
        XCTAssertEqual(graph.outputs[0].node.uuidString, ramp)
        XCTAssertNil(graph.node(NodeID(uuidString: curves)!))
        XCTAssertEqual(graph.isActive, false)
        XCTAssertNil(try run(["op": "composite.edit", "operation": "clear"]))
    }

    func testLooksAndSources() throws {
        let camera = try XCTUnwrap(scene.objects.values.first { $0.kind.cameraData != nil }).id
        let graph = try XCTUnwrap(run(["op": "composite.look", "look": "shallowFocus", "distance": 7]))
        XCTAssertEqual(graph.nodes.first { $0.operation.typeName == "defocus" }?.operation.value("focus"), .float(7))
        let read = try XCTUnwrap(graph.original)
        let side = try XCTUnwrap(run(["op": "composite.source", "nodeID": read.uuidString, "cameraID": camera.uuidString, "name": "Side"]))
        XCTAssertEqual(side.sources?["Side"], .render(scene: nil, layer: nil, camera: camera))
    }

    func testRefusalsSayWhy() throws {
        let id = UUID().uuidString
        let graph = try XCTUnwrap(run(["op": "composite.add", "nodeID": id, "operation": "glare"])), before = scene.semanticHash()
        let render = try XCTUnwrap(graph.original).uuidString
        for (command, reason) in [
            (["op": "composite.add", "nodeID": id, "operation": "glare"], "Another node has the ID"), (["op": "composite.add", "nodeID": UUID().uuidString, "operation": "shine"], "There is no operation"),
            (["op": "composite.add", "nodeID": UUID().uuidString, "operation": "glare", "settings": ["strength": 99]], "goes from 0 to 10"),
            (["op": "composite.add", "nodeID": UUID().uuidString, "operation": "colorRamp", "settings": ["ramp": [0, 1, 1]]], "A ramp has"),
            (["op": "composite.set", "nodeID": id, "settings": ["strength": ["Cube", "Lamp"]]], "not a list of texts"),
            (["op": "composite.add", "nodeID": UUID().uuidString, "operation": "objectMask", "objectIDs": [UUID().uuidString]], "There is no object"),
            (["op": "composite.set", "nodeID": id], "Give 'name'"), (["op": "composite.set", "nodeID": id, "x": 3], "x and y"), (["op": "composite.set", "nodeID": id, "x": 1e300, "y": 0], "x and y"),
            (["op": "composite.set", "nodeID": UUID().uuidString, "name": "A"], "There is no node"), (["op": "composite.look", "look": "shiny"], "Looks are"),
            (["op": "composite.look", "look": "shallowFocus", "distance": -1], "distance goes from"),
            (["op": "composite.source", "nodeID": render, "imageID": UUID().uuidString], "has no image"), (["op": "composite.source", "nodeID": render, "cameraID": UUID().uuidString], "There is no camera"),
            (["op": "composite.edit", "operation": "connect", "fromID": id, "nodeID": id], "circle"), (["op": "composite.edit", "operation": "melt"], "for 'operation'"),
            (["op": "composite.edit", "operation": "disconnect", "nodeID": render], "Nothing is connected")
        ] as [([String: Any], String)] {
            let message = refusal(command)
            XCTAssertTrue(message.contains(reason), "\(command): \(message)")
        }
        XCTAssertEqual(scene.semanticHash(), before)
    }

    /// Every operation and setting in the description is one that the command takes.
    func testTheDescriptionFitsTheOperations() throws {
        for variant in AutomationCompositing.variants {
            let operation = try XCTUnwrap(CompositeOperation.named(variant.name, canvas: .init(width: 1920, height: 1080)), variant.name)
            for field in variant.settings {
                if ["ramp", "all", "red", "green", "blue"].contains(field.name), field.type == "numbers" { continue }
                XCTAssertTrue(operation.info.settings.contains { $0.key == field.name }, "\(variant.name).\(field.name)")
                if let values = field.values {
                    for value in values {
                        var next = operation
                        XCTAssertNoThrow(try next.set(field.name, .string(value)), "\(variant.name).\(field.name)")
                    }
                }
            }
            XCTAssertFalse(variant.summary.isEmpty, variant.name)
        }
    }
}
