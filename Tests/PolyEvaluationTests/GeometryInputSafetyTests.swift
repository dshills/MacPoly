import XCTest
import simd
import PolyCore
@testable import PolyEvaluation

/// Values that reach a node through an input, a key or a file must meet the node's own limits.
final class GeometryInputSafetyTests: XCTestCase {
    /// A graph in which `kind` has everything it needs and its result reaches the output.
    private func host(_ kind: GeometryNodeKind) -> (GeometryNodeGraph, NodeID) {
        var node = GeometryNode.fresh(kind)
        for setting in kind.parameterList where setting.reference == nil && node.parameters[setting.key] == nil { node.parameters[setting.key] = setting.value }
        let input = GeometryNode(name: "In", kind: .groupInput), out = GeometryNode(name: "Out", kind: .groupOutput)
        var nodes = [input, node, out], links: [NodeLink] = []
        func source(_ type: NodeSocketType) -> (NodeID, String) {
            var made: GeometryNode
            switch type {
            case .curve: made = .fresh(.curveLine)
            case .points: made = .fresh(.distributePointsOnFaces); made.parameters["count"] = .int(6)
            default: return (input.id, "Geometry")
            }
            nodes.append(made)
            if type == .points { links.append(NodeLink(fromNodeID: input.id, fromSocket: "Geometry", toNodeID: made.id, toSocket: "Geometry")) }
            return (made.id, made.kind.outputSockets.first { $0.value == type }!.key)
        }
        for (socket, type) in kind.inputSockets.sorted(by: { $0.key < $1.key }) where socket != "Profile" {
            let (id, name) = source(type)
            links.append(NodeLink(fromNodeID: id, fromSocket: name, toNodeID: node.id, toSocket: socket))
        }
        let (socket, type) = kind.outputSockets.sorted { $0.key < $1.key }.first!
        var last = (node.id, socket)
        if type == .curve {
            let tube = GeometryNode.fresh(.curveToMesh)
            nodes.append(tube)
            links.append(NodeLink(fromNodeID: last.0, fromSocket: last.1, toNodeID: tube.id, toSocket: "Curve"))
            last = (tube.id, "Geometry")
        } else if type == .points {
            let copies = GeometryNode.fresh(.instanceOnPoints), cube = GeometryNode.fresh(.primitiveCube)
            nodes += [copies, cube]
            links += [NodeLink(fromNodeID: last.0, fromSocket: last.1, toNodeID: copies.id, toSocket: "Points"),
                      NodeLink(fromNodeID: cube.id, fromSocket: "Geometry", toNodeID: copies.id, toSocket: "Instance")]
            last = (copies.id, "Geometry")
        }
        links.append(NodeLink(fromNodeID: last.0, fromSocket: last.1, toNodeID: out.id, toSocket: "Geometry"))
        return (GeometryNodeGraph(nodes: nodes, links: links, formatVersion: 2), node.id)
    }

    /// The tube of `host`, with one setting on the object and no limits on it.
    private func offered(_ kind: GeometryNodeKind, _ key: String, _ value: NodeValue) throws -> GeometryNodeGraph {
        var (graph, id) = host(kind)
        try graph.expose(.init(id, key: key), name: key)
        graph.inputs[0].minimum = nil
        graph.inputs[0].maximum = nil
        graph.inputValues[graph.inputs[0].id] = value
        return graph
    }

    private func refused(_ graph: GeometryNodeGraph, line: UInt = #line) {
        guard case .failure(let error) = GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: .cube(size: .one), maxTriangles: 200_000) else {
            return XCTFail("A value outside the node's limits was used", line: line)
        }
        XCTAssertFalse(error.localizedDescription.isEmpty, line: line)
    }

    func testTooFewSidesAreRefused() throws { refused(try offered(.curveToMesh, "sides", .int(-5))) }
    func testANegativeSlotIsRefused() throws { refused(try offered(.curveToMesh, "materialSlot", .int(-1))) }
    func testAHugeSlotIsRefused() throws { refused(try offered(.setMaterial, "materialSlot", .int(1 << 40))) }
    func testABillionSidesAreRefused() throws { refused(try offered(.curveToMesh, "sides", .int(1_000_000_000))) }

    func testEverySettingWorksAtBothEndsAndIsRefusedBeyond() throws {
        var checked = 0
        for kind in GeometryNodeKind.allCases where kind != .groupInput && kind != .groupOutput {
            for setting in kind.parameterList {
                let (plain, id) = host(kind)
                let target = GeometryGraphInput.Target(id, key: setting.key)
                guard setting.reference == nil, plain.accepted(by: target) != nil else { continue }
                func value(_ x: Double) -> NodeValue? {
                    switch setting.value {
                    case .int: .int(Int(max(-9e18, min(9e18, x))))
                    case .float: .float(x)
                    case .vec3: .vec3(SIMD3(repeating: x))
                    default: nil
                    }
                }
                var graph = plain
                try graph.expose(target, name: setting.label)
                let name = "\(kind.rawValue).\(setting.key)"
                checked += 1
                // In range, a result or a plain message. A million copies is a fair request, so the smallest budget is used.
                var inside: [NodeValue?] = [setting.range.flatMap { value($0.lowerBound) }, setting.range.flatMap { value($0.upperBound) }]
                if setting.range == nil { inside += [value(-9e18), value(9e18)] }
                if case .bool = setting.value { inside += [.bool(true), .bool(false)] }
                for case let value? in inside {
                    var run = graph
                    run.inputValues[run.inputs[0].id] = value
                    XCTAssertNoThrow(try run.validateForEvaluation(), "\(name) \(value)")
                    if case .failure(let error) = GeometryNodeEvaluator.evaluate(graph: run, inputMesh: .cube(size: .one), maxTriangles: 20_000) {
                        XCTAssertFalse(error.localizedDescription.isEmpty, name)
                    }
                }
                guard let range = setting.range else { continue }
                for limits in [(nil, nil), (-1e12, 1e12)] as [(Double?, Double?)] {
                    graph.inputs[0].minimum = limits.0
                    graph.inputs[0].maximum = limits.1
                    for x in [range.lowerBound - 1, range.upperBound + 1, -1e11, 1e11] {
                        var run = graph
                        run.inputValues[run.inputs[0].id] = value(x)
                        guard case .failure = GeometryNodeEvaluator.evaluate(graph: run, inputMesh: .cube(size: .one)) else { XCTFail("\(name) took \(x)"); continue }
                        // A key or a driver ends inside the range of both.
                        run.inputValues = [:]
                        for key in GeometryNodeGraph.animationKeys(of: run.inputs[0]) { run.animate(key, to: x) }
                        XCTAssertNoThrow(try run.resolvedForEvaluation(), "\(name) keyed to \(x)")
                        let used = run.applyingInputs().nodes.first { $0.id == id }?.parameters[setting.key]
                        if let x = used?.floatValue { XCTAssertTrue(range.contains(x), "\(name) \(x)") }
                    }
                }
            }
        }
        XCTAssertGreaterThan(checked, 70)
    }

    func testAKeyedNodeSettingThatOvershootsNeverStopsTheApp() throws {
        for kind in GeometryNodeKind.allCases {
            for setting in kind.parameterList {
                guard case .float = setting.value else { continue }
                let (graph, id) = host(kind)
                var doc = DocumentSnapshot.makeEmpty()
                let mesh = MeshHandle.cube(size: .one)
                let object = SceneObject(name: "Host", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
                let path = AnimatedPath(object.id.rawValue, .geometryInput, element: id.rawValue, key: setting.key)
                doc = try DocumentReducer.apply(command: .batch(commands: [.addObject(object: object, mesh: mesh), .setGeometryGraph(objectID: object.id, graph: graph)],
                                                                label: "Add"), to: doc, selection: .init()).get().snapshot
                for text in ["-1e300", "0", "1e300"] {
                    let driven = try DocumentReducer.apply(command: .setPropertyAnimation(.init(drivers: [.init(target: path, expression: text)])), to: doc, selection: .init()).get().snapshot
                    let packet = SceneEvaluator().evaluate(snapshot: driven, frame: 0)
                    if kind.needsSceneGraph, kind != .trimCurve {
                        XCTAssertFalse(packet.diagnostics.contains { $0.message.contains("must be from") }, "\(kind.rawValue).\(setting.key) at \(text)")
                    }
                }
            }
        }
    }

    func testAnInputMayOfferLessThanItsSettingButNotMore() throws {
        var (graph, id) = host(.curveToMesh)
        try graph.expose(.init(id, key: "sides"), name: "Sides")
        graph.inputs[0].minimum = -10
        graph.inputs[0].maximum = 6
        graph.inputs[0].value = .int(4)
        XCTAssertEqual(graph.narrowed(graph.inputs[0]).minimum, 3)
        XCTAssertEqual(graph.narrowed(graph.inputs[0]).maximum, 6)
        XCTAssertEqual(graph.clamped(.int(-5), for: graph.inputs[0]), .int(3))
        XCTAssertNoThrow(try graph.resolvedForEvaluation())
        graph.inputValues = ["sides": .int(-5)]
        XCTAssertThrowsError(try graph.validateForEvaluation()) { XCTAssertTrue($0.localizedDescription.contains("3 to 6"), $0.localizedDescription) }
        XCTAssertThrowsError(try GeometrySpreadsheet.inspect(graph: graph, input: .cube(size: .one), nodeID: id, domain: .instance))
        // A range entirely outside the setting's own.
        graph.inputValues = [:]
        graph.inputs[0].minimum = 200
        graph.inputs[0].maximum = 300
        graph.inputs[0].value = .int(250)
        XCTAssertThrowsError(try graph.validateForEvaluation())
    }

    func testACancelledEvaluationStopsWithoutAResult() async throws {
        let (graph, id) = host(.distributePointsOnFaces)
        var many = graph
        many.nodes[many.nodes.firstIndex { $0.id == id }!].parameters["count"] = .int(200_000)
        let task = Task { () -> Bool in
            while !Task.isCancelled { await Task.yield() }
            if case .success = GeometryNodeEvaluator.evaluate(graph: many, inputMesh: .cube(size: .one)) { return true }
            return false
        }
        task.cancel()
        let finished = await task.value
        XCTAssertFalse(finished)
        guard case .success = GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: .cube(size: .one)) else { return XCTFail("The next evaluation is unaffected") }
    }
}
