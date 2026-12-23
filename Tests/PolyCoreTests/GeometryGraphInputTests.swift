import XCTest
@testable import PolyCore

final class GeometryGraphInputTests: XCTestCase {
    private func graph() -> (GeometryNodeGraph, line: NodeID, turn: NodeID) {
        let line = GeometryNode.fresh(.curveLine), tube = GeometryNode.fresh(.curveToMesh)
        var turn = GeometryNode.fresh(.translateInstances)
        turn.fields = .init(sockets: [.init(id: "lift", name: "Lift", value: .float(0.5))], nodes: [
            .init("lift", .input, key: "lift"), .init("up", .combine, inputs: ["x": "lift", "y": "lift", "z": "lift"])], outputs: ["translation": "up"])
        let out = GeometryNode(name: "Out", kind: .groupOutput)
        return (GeometryNodeGraph(nodes: [line, tube, turn, out], links: [
            NodeLink(fromNodeID: line.id, fromSocket: "Curve", toNodeID: tube.id, toSocket: "Curve"),
            NodeLink(fromNodeID: tube.id, fromSocket: "Geometry", toNodeID: turn.id, toSocket: "Geometry"),
            NodeLink(fromNodeID: turn.id, fromSocket: "Geometry", toNodeID: out.id, toSocket: "Geometry")
        ], formatVersion: 2), line.id, turn.id)
    }

    func testAnOfferedSettingDrivesItsNodeAndTakingItBackKeepsTheValue() throws {
        var (graph, line, turn) = graph()
        try graph.expose(.init(line, key: "radius"), name: "Thickness")
        try graph.expose(.init(turn, .field, key: "lift"), name: "Lift")
        XCTAssertEqual(graph.inputs.map(\.id), ["radius", "lift"])
        XCTAssertEqual(graph.inputs[0].kind, .float)
        graph = graph.setting(.float(0.25), for: .init(line, key: "radius")).setting(.float(3), for: .init(turn, .field, key: "lift"))
        XCTAssertEqual(graph.inputValues, ["radius": .float(0.25), "lift": .float(3)])
        let run = graph.applyingInputs()
        XCTAssertEqual(run.nodes.first { $0.id == line }?.parameters["radius"], .float(0.25))
        XCTAssertEqual(run.nodes.first { $0.id == turn }?.fields?.sockets.first?.value, .float(3))
        graph.removeInput("radius")
        XCTAssertEqual(graph.inputs.map(\.id), ["lift"])
        XCTAssertEqual(graph.nodes.first { $0.id == line }?.parameters["radius"], .float(0.25))
        graph.nodes.removeAll { $0.id == turn }
        graph.links.removeAll { $0.fromNodeID == turn || $0.toNodeID == turn }
        graph.pruneInputs()
        XCTAssertEqual(graph.inputs, [])
        XCTAssertEqual(graph.inputValues, [:])
    }

    func testRangesTypesAndTargetsAreChecked() throws {
        var (graph, line, _) = graph()
        try graph.expose(.init(line, key: "radius"), name: "Thickness")
        XCTAssertThrowsError(try graph.expose(.init(line, key: "nothing"), name: "No"))
        XCTAssertThrowsError(try graph.expose(.init(NodeID(), key: "radius"), name: "No"))
        graph.inputs[0].minimum = 0.1
        graph.inputs[0].maximum = 1
        graph.inputs[0].value = .float(0.5)
        XCTAssertEqual(graph.inputs[0].clamped(.float(9)), .float(1))
        XCTAssertNoThrow(try graph.validateForEvaluation())
        func refused(_ change: (inout GeometryNodeGraph) -> Void, line: UInt = #line) {
            var bad = graph
            change(&bad)
            XCTAssertThrowsError(try bad.validateForEvaluation(), line: line)
        }
        refused { $0.inputValues["radius"] = .float(9) }
        refused { $0.inputValues["radius"] = .bool(true) }
        refused { $0.inputValues["radius"] = .float(.nan) }
        refused { $0.inputValues["ghost"] = .float(0.5) }
        refused { $0.inputs[0].minimum = 2 }
        refused { $0.inputs[0].targets[0].key = "ghost" }
        refused { $0.inputs.append($0.inputs[0]) }
        refused { $0.formatVersion = 1 }
        // A refused graph leaves the document as it was.
        let start = DocumentSnapshot.makeDefault()
        let host = try XCTUnwrap(start.objectOrder.first { start.objects[$0]?.kind.meshData != nil })
        var bad = graph
        bad.inputValues["radius"] = .float(9)
        guard case .failure = DocumentReducer.apply(command: .setGeometryGraph(objectID: host, graph: bad), to: start, selection: .init()) else {
            return XCTFail("A value outside its range was stored")
        }
    }

    func testKeyedNumbersReachEveryKindAndStayInRange() {
        var graph = GeometryNodeGraph(nodes: [], links: [], formatVersion: 2, inputs: [
            .init(id: "f", name: "F", kind: .float, value: .float(1), minimum: 0, maximum: 2), .init(id: "n", name: "N", kind: .int, value: .int(1)),
            .init(id: "b", name: "B", kind: .bool, value: .bool(false)), .init(id: "v", name: "V", kind: .vec3, value: .vec3([1, 2, 3])),
            .init(id: "c", name: "C", kind: .color, value: .color([0, 0, 0, 1])), .init(id: "o", name: "O", kind: .object, value: .string(""))])
        for (key, number) in [("f", 5.0), ("n", 2.6), ("b", 1), ("v/y", 9), ("c/r", 0.5), ("o", 1), ("v", 1), ("f", .nan)] { graph.animate(key, to: number) }
        XCTAssertEqual(graph.inputValues, ["f": .float(2), "n": .int(3), "b": .bool(true), "v": .vec3([1, 9, 3]), "c": .color([0.5, 0, 0, 1])])
        XCTAssertEqual(graph.animatedValue("v/z"), 3)
        let whole = GeometryGraphInput(id: "w", name: "W", kind: .int, value: .int(1), minimum: 0.5, maximum: 2.5)
        XCTAssertEqual(whole.clamped(.int(9)), .int(2))
        XCTAssertEqual(whole.clamped(.int(-9)), .int(1))
        XCTAssertNil(graph.animatedValue("o"))
    }

    private func pair(shared: Bool = true) throws -> (DocumentSnapshot, a: ObjectID, b: ObjectID, GeometryNodeGraph) {
        var doc = DocumentSnapshot.makeEmpty()
        var (graph, line, _) = graph()
        try graph.expose(.init(line, key: "radius"), name: "Thickness")
        var ids: [ObjectID] = []
        for i in 0..<2 {
            let mesh = MeshHandle.cube(size: .one)
            let object = SceneObject(name: "Object \(i)", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
            ids.append(object.id)
            var own = graph
            own.inputValues["radius"] = .float(0.1 * Double(i + 1))
            doc = try DocumentReducer.apply(command: .batch(commands: [.addObject(object: object, mesh: mesh)]
                + (shared || i == 0 ? [.setGeometryGraph(objectID: object.id, graph: own)] : []), label: "Add"), to: doc, selection: .init()).get().snapshot
        }
        return (doc, ids[0], ids[1], graph)
    }

    func testSharingKeepsEachObjectsValues() throws {
        var (doc, a, b, _) = try pair()
        XCTAssertEqual(doc.objectsSharingGeometryGraph(with: a), [b])
        var changed = try XCTUnwrap(doc.objects[a]?.kind.meshData?.geometryGraph)
        changed.nodes[0].parameters["end"] = .vec3([0, 7, 0])
        doc = try DocumentReducer.apply(command: .setGeometryGraph(objectID: a, graph: changed), to: doc, selection: .init()).get().snapshot
        let command = try XCTUnwrap(doc.sharingGeometryGraph(from: a, to: [b]))
        doc = try DocumentReducer.apply(command: command, to: doc, selection: .init()).get().snapshot
        let other = try XCTUnwrap(doc.objects[b]?.kind.meshData?.geometryGraph)
        XCTAssertEqual(other.nodes, changed.nodes)
        XCTAssertEqual(other.inputValues, ["radius": .float(0.2)])
        XCTAssertNil(doc.sharingGeometryGraph(from: a, to: []))
    }

    func testCopiesFollowCopiedSourcesAndJoiningASourceIsRefused() throws {
        var (doc, a, b, _) = try pair(shared: false)
        var info = GeometryNode.fresh(.objectInfo)
        info.parameters["object"] = .string(b.uuidString)
        let out = GeometryNode(name: "Out", kind: .groupOutput)
        let reads = GeometryNodeGraph(nodes: [info, out], links: [NodeLink(fromNodeID: info.id, fromSocket: "Geometry", toNodeID: out.id, toSocket: "Geometry")], formatVersion: 2)
        doc = try DocumentReducer.apply(command: .setGeometryGraph(objectID: a, graph: reads), to: doc, selection: .init()).get().snapshot
        func source(_ id: ObjectID, _ doc: DocumentSnapshot) -> Set<ObjectID> { doc.objects[id]?.kind.meshData?.geometryGraph?.referencedObjects ?? [] }
        let both = try DocumentReducer.apply(command: .duplicateObjects(objectIDs: [a, b], linked: false, offset: .zero), to: doc, selection: .init()).get().snapshot
        let fresh = both.objectOrder.filter { doc.objects[$0] == nil }
        let reader = try XCTUnwrap(fresh.first { both.objects[$0]?.kind.meshData?.geometryGraph != nil })
        XCTAssertEqual(source(reader, both), Set(fresh.filter { $0 != reader }))
        XCTAssertEqual(source(a, both), [b])
        let one = try DocumentReducer.apply(command: .duplicateObjects(objectIDs: [a], linked: false, offset: .zero), to: doc, selection: .init()).get().snapshot
        XCTAssertEqual(source(try XCTUnwrap(one.objectOrder.first { doc.objects[$0] == nil }), one), [b])
    }

    func testEveryNodeIsDescribedAndStartsValid() throws {
        for kind in GeometryNodeKind.allCases where kind != .groupInput && kind != .groupOutput {
            XCTAssertNotNil(kind.category, kind.rawValue)
            XCTAssertFalse(kind.title.isEmpty || kind.summary.isEmpty, kind.rawValue)
            for starter in kind.fieldStarters {
                XCTAssertNoThrow(try starter.program.validate(), "\(kind.rawValue) \(starter.title)")
                XCTAssertFalse(Set(starter.program.outputs.keys).isDisjoint(with: kind.fieldOutputs.keys), "\(kind.rawValue) \(starter.title)")
            }
        }
        XCTAssertEqual(Set(GeometryNodeKind.allCases.map(\.title)).count, GeometryNodeKind.allCases.count)
    }
}
