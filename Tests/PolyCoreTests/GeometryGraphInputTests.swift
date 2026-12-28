import XCTest
@testable import PolyCore

final class GeometryGraphInputTests: XCTestCase {
    func testCubeSizeEditsRespectTheCatalogWithoutRewritingOldNodes() throws {
        let cube = GeometryNode.fresh(.primitiveCube)
        let target = GeometryGraphInput.Target(cube.id, key: "size")
        let graph = GeometryNodeGraph(nodes: [cube], links: [], formatVersion: 2)
        XCTAssertEqual(cube.setting("size"), .float(2))
        XCTAssertNil(cube.parameters["size"])
        func edited(_ value: NodeValue) -> NodeValue? {
            graph.setting(value, for: target).nodes[0].parameters["size"]
        }
        XCTAssertEqual(edited(.int(8)), .float(8))
        XCTAssertEqual(edited(.float(0)), .float(1e-5))
        XCTAssertEqual(edited(.float(2e6)), .float(1e6))
        XCTAssertEqual(edited(.vec3([-1, 3.5, 1e7])), .vec3([1e-5, 3.5, 1e6]))
        XCTAssertNil(edited(.bool(true)))
        XCTAssertNil(edited(.float(.nan)))
        XCTAssertNil(edited(.vec3([1, .infinity, 0])))
        var legacy = graph
        legacy.nodes[0].parameters = ["height": .float(1.4)]
        XCTAssertEqual(legacy.setting(.string("bad"), for: target), legacy)
        XCTAssertNil(legacy.nodes[0].parameters["size"])
    }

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
        XCTAssertNil(try doc.sharingGeometryGraph(from: a, to: []))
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
        // A group is added by its own name, from the groups of the project.
        for kind in GeometryNodeKind.allCases where ![.groupInput, .groupOutput, .group].contains(kind) {
            XCTAssertNotNil(kind.category, kind.rawValue)
            XCTAssertFalse(kind.title.isEmpty || kind.summary.isEmpty, kind.rawValue)
            for starter in kind.fieldStarters {
                XCTAssertNoThrow(try starter.program.validate(), "\(kind.rawValue) \(starter.title)")
                XCTAssertFalse(Set(starter.program.outputs.keys).isDisjoint(with: kind.fieldOutputs.keys), "\(kind.rawValue) \(starter.title)")
            }
        }
        XCTAssertEqual(Set(GeometryNodeKind.allCases.map(\.title)).count, GeometryNodeKind.allCases.count)
    }

    // MARK: Keys, drivers and sharing

    private func clip() -> AnimationClip { AnimationClip(name: "Move", endFrame: 10) }

    func testOfferingAKeyedSettingTakesItsKeysAndDriversAlong() throws {
        var (doc, a, b, _) = try pair(shared: false)
        var (graph, line, _) = graph()
        graph.nodes[1].parameters["radius"] = nil
        let clip = clip(), node = AnimatedPath(a.rawValue, .geometryInput, element: line.rawValue, key: "radius")
        let reader = AnimatedPath(b.rawValue, .locationX)
        let curve = PropertyCurve(clipID: clip.id, target: node, keys: [.init(tick: 0, value: .scalar(0.2), interpolation: .linear)])
        doc = try DocumentReducer.apply(command: .batch(commands: [
            .setGeometryGraph(objectID: a, graph: graph), .createClip(clip: clip),
            .setPropertyAnimation(.init(curves: [curve], drivers: [.init(target: reader, expression: "r * 2", variables: ["r": node])]))], label: "Key"),
            to: doc, selection: .init()).get().snapshot
        try graph.expose(.init(line, key: "radius"), name: "Thickness")
        let next = try DocumentReducer.apply(command: .setGeometryGraph(objectID: a, graph: graph), to: doc, selection: .init()).get().snapshot
        let input = AnimatedPath(a.rawValue, .geometryInput, element: graph.id.rawValue, key: "radius")
        XCTAssertEqual(next.propertyAnimation?.curves.map(\.target), [input])
        XCTAssertEqual(next.propertyAnimation?.curves.first?.id, curve.id)
        XCTAssertEqual(next.propertyAnimation?.curves.first?.keys, curve.keys)
        XCTAssertEqual(next.propertyAnimation?.drivers.first?.variables, ["r": input])
        // A key set on the node afterwards reaches the input too.
        let again = try DocumentReducer.apply(command: .setPropertyAnimation(.init(drivers: [.init(target: node, expression: "0.3")])), to: next, selection: .init()).get().snapshot
        XCTAssertEqual(again.propertyAnimation?.drivers.map(\.target), [input])
    }

    func testSharingRefusesALoop() throws {
        var (doc, a, b, _) = try pair(shared: false)
        doc = try DocumentReducer.apply(command: .setGeometryGraph(objectID: a, graph: GeometryStarter.scatterAvoiding.graph(avoiding: b)), to: doc, selection: .init()).get().snapshot
        XCTAssertThrowsError(try doc.sharingGeometryGraph(from: a, to: [b])) { XCTAssertTrue($0.localizedDescription.contains("Object 1"), $0.localizedDescription) }
    }

    func testTakingAwayAKeyedValueIsRefusedOrTakesItsKeysInTheSameStep() throws {
        var (doc, a, b, _) = try pair()
        let clip = clip()
        doc = try DocumentReducer.apply(command: .createClip(clip: clip), to: doc, selection: .init()).get().snapshot
        for id in [a, b] {
            doc = try DocumentReducer.apply(command: doc.keyingGeometryInput("radius", to: .float(0.3), of: id, clip: clip.id, tick: 0), to: doc, selection: .init()).get().snapshot
        }
        XCTAssertThrowsError(try doc.keyingGeometryInput("radius", to: .float(-3), of: a, clip: clip.id, tick: 0))
        XCTAssertThrowsError(try doc.keyingGeometryInput("ghost", to: .float(1), of: a, clip: clip.id, tick: 0))
        let keyed = try XCTUnwrap(doc.objects[a]?.kind.meshData?.geometryGraph)
        var hidden = keyed, gone = keyed
        hidden.removeInput("radius")
        gone.nodes.removeFirst()
        gone.links.removeAll { $0.fromNodeID == keyed.nodes[0].id }
        gone.pruneInputs()
        // Stop showing it, delete its node, clear the graph, or replace the graph.
        for next in [hidden, gone, nil, graph().0] {
            guard case .failure(let error) = DocumentReducer.apply(command: .setGeometryGraph(objectID: a, graph: next), to: doc, selection: .init()) else { XCTFail("Keys were lost"); continue }
            XCTAssertTrue(error.localizedDescription.contains("Thickness on Object 0"), error.localizedDescription)
            XCTAssertFalse(error.localizedDescription.contains(a.uuidString))
            XCTAssertEqual(doc.geometryKeysLost(to: [(a, next)])?.names, ["Thickness on Object 0"])
            let done = try DocumentReducer.apply(command: doc.settingGeometryGraphs([(a, next)], label: "Edit", removingKeys: true), to: doc, selection: .init()).get().snapshot
            XCTAssertEqual(done.objects[a]?.kind.meshData?.geometryGraph, next)
            XCTAssertEqual(done.propertyAnimation?.curves.map(\.target.owner), [b.rawValue], "Only the keys of this object go")
        }
        // A graph of its own that is shared onto a keyed object.
        var other = doc
        let plain = graph().0
        let c = SceneObject(name: "Plain", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: MeshHandle.cube(size: .one).meshID)))
        let mesh = MeshHandle.cube(id: c.kind.meshData!.meshID, size: .one)
        other = try DocumentReducer.apply(command: .batch(commands: [.addObject(object: c, mesh: mesh), .setGeometryGraph(objectID: c.id, graph: plain)], label: "Add"), to: other, selection: .init()).get().snapshot
        let refused = try XCTUnwrap(other.sharingGeometryGraph(from: c.id, to: [a, b]))
        guard case .failure = DocumentReducer.apply(command: refused, to: other, selection: .init()) else { return XCTFail("Keys were lost") }
        let allowed = try XCTUnwrap(other.sharingGeometryGraph(from: c.id, to: [a, b], removingKeys: true))
        XCTAssertNil(try DocumentReducer.apply(command: allowed, to: other, selection: .init()).get().snapshot.propertyAnimation)
        // Sharing a graph with the same input keeps the keys.
        let same = try XCTUnwrap(doc.sharingGeometryGraph(from: a, to: [b]))
        XCTAssertEqual(try DocumentReducer.apply(command: same, to: doc, selection: .init()).get().snapshot.propertyAnimation, doc.propertyAnimation)
    }
}

final class GeometryFieldValidationTests: XCTestCase {
    private static func chain(_ count: Int, startingAt source: GeometryFieldNode = .init("n0", .mask)) -> [GeometryFieldNode] {
        var nodes = [source]
        for i in 1..<count {
            nodes.append(.init("n\(i)", .absolute, inputs: ["value": "n\(i - 1)"]))
        }
        return nodes.reversed()
    }

    private static func failure(_ program: GeometryFieldProgram) -> String? {
        do {
            try program.validate()
            return nil
        } catch PolyCoreError.invalidOperation(let message) {
            return message
        } catch { return String(describing: error) }
    }

    func testFieldValidationOnWorkerStack() {
        let done = expectation(description: "Validate fields without running them")
        let worker = Thread {
            defer { done.fulfill() }
            do { try Self.checkWorkerPrograms() }
            catch { XCTFail("Unexpected field failure: \(error)") }
        }
        worker.stackSize = 512 << 10
        worker.start()
        wait(for: [done], timeout: 10)
    }

    private static func checkWorkerPrograms() throws {
        // Depth counts unresolved dependencies. Earlier producers are already typed.
        let full = GeometryFieldProgram(nodes: Self.chain(96), outputs: ["density": "n95"])
        XCTAssertEqual(try full.nodeTypes().count, 96)
        let ordered = GeometryFieldProgram(nodes: Self.chain(1024).reversed(), outputs: ["density": "n1023"])
        XCTAssertEqual(try ordered.nodeTypes().count, 1024)
        let deep = GeometryFieldProgram(nodes: Self.chain(97), outputs: ["density": "n96"])
        let path = (1...96).reversed().map { "root.n\($0).value" } + ["root.n0"]
        XCTAssertEqual(Self.failure(deep), "Field cycle or depth limit: \(path.joined(separator: " → ")).")

        let missing = GeometryFieldNode("n0", .absolute, inputs: ["value": "lost"])
        let invalid = GeometryFieldProgram(nodes: Self.chain(90, startingAt: missing), outputs: ["density": "n89"])
        XCTAssertEqual(Self.failure(invalid), "Missing field source 'lost' at root.n0.value.")

        // Twelve group bodies share the same 96-node budget until their results are cached.
        let groups = (0..<12).map { i in
            let source = i == 11 ? GeometryFieldNode("n0", .mask) : .init("n0", .group, key: "g\(i + 1)")
            return GeometryFieldGroup(id: "g\(i)", name: "Group", sockets: [],
                                      nodes: Self.chain(8, startingAt: source), output: "n7")
        }
        var nested = GeometryFieldProgram(nodes: [.init("call", .group, key: "g0")], groups: groups,
                                          outputs: ["density": "call"])
        XCTAssertEqual(try nested.nodeTypes(in: "g11")["n7"], .float)
        nested.groups[11].nodes.insert(.init("n8", .absolute, inputs: ["value": "n7"]), at: 0)
        nested.groups[11].output = "n8"
        XCTAssertTrue(Self.failure(nested)?.hasPrefix("Field cycle or depth limit: g11.n8.value → ") == true)
        nested.groups.reverse()
        XCTAssertEqual(try nested.nodeTypes()["call"], .float)
    }

    private static func nested(_ count: Int, root: GeometryFieldOperation, inner: GeometryFieldOperation) -> GeometryFieldProgram {
        func call(_ op: GeometryFieldOperation, _ target: Int) -> [GeometryFieldNode] {
            if op == .group { return [.init("out", .group, key: "g\(target)")] }
            return [.init("start", .constant, value: .float(0)),
                    .init("out", op, inputs: ["initial": "start"], key: "g\(target)", iterations: op == .repeatZone ? 1 : nil)]
        }
        let state = GeometryFieldSocket(id: "state", name: "State", value: .float(1))
        let groups = (1...count).map { i in
            GeometryFieldGroup(id: "g\(i)", name: "Group", sockets: [state],
                               nodes: i == count ? [.init("out", .input, key: "state")] : call(inner, i + 1),
                               output: "out")
        }
        return .init(nodes: call(root, 1), groups: groups, outputs: ["density": "out"])
    }

    func testGroupDepthIncludesCachedBodiesInEveryDeclarationOrder() throws {
        let path = (1...13).map { "g\($0)" }.joined(separator: " → ")
        let error = "Recursive or deeply nested group path: \(path)."
        let operations: [(GeometryFieldOperation, GeometryFieldOperation)] = [
            (.group, .group), (.repeatZone, .group), (.repeatZone, .repeatZone),
            (.simulationZone, .group), (.simulationZone, .repeatZone)
        ]
        for (root, inner) in operations {
            for count in [12, 13] {
                var program = Self.nested(count, root: root, inner: inner)
                let groups = program.groups
                for order in [groups, Array(groups.reversed()), [groups[count - 1]] + groups.dropLast()] {
                    program.groups = order
                    let context = "\(root) / \(inner), \(order.map(\.id))"
                    if count == 12 {
                        XCTAssertEqual(try program.nodeTypes()["out"], .float, context)
                    } else {
                        XCTAssertEqual(Self.failure(program), error, context)
                        XCTAssertThrowsError(try program.nodeTypes(in: "g13"), context)
                    }
                }
            }
        }
    }

    func testGroupDepthCountsTheLongestBranchAndBreaksTiesInNodeOrder() throws {
        var program = Self.nested(12, root: .group, inner: .group)
        let alternate = program.groups[1]
        let sibling = GeometryFieldGroup(id: "other", name: "Other", sockets: alternate.sockets,
                                         nodes: alternate.nodes, output: alternate.output)
        program.groups.append(sibling)
        program.groups[0].nodes.insert(.init("short", .group, key: "g12"), at: 0)
        program.groups[0].nodes.append(.init("second", .group, key: sibling.id))
        program.groups.reverse()
        // Thirteen declarations, two equally long branches sharing the same tail.
        XCTAssertEqual(try program.nodeTypes()["out"], .float)
        program.groups.insert(.init(id: "leaf", name: "Leaf", sockets: [], nodes: [.init("out", .mask)], output: "out"), at: 0)
        let index = try XCTUnwrap(program.groups.firstIndex { $0.id == "g12" })
        program.groups[index].nodes = [.init("out", .group, key: "leaf")]
        let path = ((1...12).map { "g\($0)" } + ["leaf"]).joined(separator: " → ")
        XCTAssertEqual(Self.failure(program), "Recursive or deeply nested group path: \(path).")
    }

    func testCachedGroupDepthPreservesEarlierDiagnostics() {
        var program = Self.nested(13, root: .repeatZone, inner: .group)
        program.groups.reverse()
        program.nodes[1].iterations = 4097
        XCTAssertEqual(Self.failure(program), "Invalid field 'root.out' (repeatZone). Expected 0–4096 iterations.")
        program.nodes[1].iterations = 1
        program.outputs = ["selection": "out"]
        XCTAssertEqual(Self.failure(program), "Wrong output type float for 'selection'.")
        program.outputs = ["density": "out"]
        XCTAssertThrowsError(try program.nodeTypes(in: "unknown")) { error in
            guard case PolyCoreError.invalidOperation(let message) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(message, "Unknown field group.")
        }
        let nestedSimulation = Self.nested(2, root: .group, inner: .simulationZone)
        XCTAssertEqual(Self.failure(nestedSimulation), "Invalid field 'g1.out' (simulationZone). Expected a top-level simulation zone.")
    }

    func testFieldDependencyDiagnosticsFollowSocketOrder() throws {
        let cycle = GeometryFieldProgram(nodes: [
            .init("read", .attribute, key: "saved"),
            .init("write", .capture, inputs: ["value": "read"], key: "saved")
        ], outputs: ["value": "read"])
        XCTAssertEqual(Self.failure(cycle), "Field cycle or depth limit: root.read.attribute → root.write.value → root.read.")

        var sum = GeometryFieldProgram(nodes: [
            .init("sum", .add, inputs: ["a": "first", "b": "missing"], muted: true),
            .init("first", .constant, value: .bool(true))
        ], outputs: ["density": "sum"])
        XCTAssertEqual(Self.failure(sum), "Invalid field 'root.sum' (add). Expected numeric a and b.")
        sum.nodes[1].value = .float(1)
        XCTAssertEqual(Self.failure(sum), "Missing field source 'missing' at root.sum.b.")
        sum.nodes[0].inputs["b"] = "first"
        XCTAssertEqual(try sum.nodeTypes()["sum"], .float)
    }
}
