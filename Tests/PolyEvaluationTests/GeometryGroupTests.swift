import PolyCore
@testable import PolyEvaluation
import XCTest

/// Nodes that become a group give the same result, and a group is edited once for everything that uses it.
final class GeometryGroupTests: XCTestCase {
    func testRadialArrayEditsAClosedRingIntoAHelix() throws {
        var graph = GeometryStarter.radial.graph()
        graph.inputValues["count"] = .int(4)
        func copies() throws -> [RenderPlacement] {
            let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: .cube()).get()
            XCTAssertEqual(result.instanceSets.count, 1)
            return result.instanceSets.flatMap(\.placements)
        }
        let ring = try copies()
        XCTAssertEqual(ring.count, 4)
        let second = try XCTUnwrap(ring.dropFirst().first)
        XCTAssertEqual(second.localMatrix.columns.3.z, -2.5, accuracy: 0.00001)
        XCTAssertEqual(second.localMatrix.columns.0.z, -0.32, accuracy: 0.00001)
        graph.inputValues["sweep"] = .float(-720)
        graph.inputValues["start"] = .float(90)
        graph.inputValues["spread"] = .float(0.1)
        graph.inputValues["rise"] = .float(0.2)
        graph.inputValues["facing"] = .bool(false)
        graph.inputValues["size"] = .float(0.8)
        let helix = try copies()
        XCTAssertEqual(helix.map(\.stableID), ring.map(\.stableID))
        let last = try XCTUnwrap(helix.last)
        XCTAssertEqual(last.localMatrix.columns.3.y, 0.6, accuracy: 0.00001)
        XCTAssertEqual(last.localMatrix.columns.3.z, 2.8, accuracy: 0.00001)
        XCTAssertEqual(last.localMatrix.columns.0.x, 0.8, accuracy: 0.00001)
        graph.inputValues["count"] = .int(1)
        XCTAssertEqual(try copies().count, 1)
    }

    /// Everything visible about a result.
    private func look(_ graph: GeometryNodeGraph, on mesh: MeshHandle = .plane(segX: 4, segZ: 4)) throws -> [String] {
        let made = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: mesh).get()
        func points(_ m: MeshHandle) -> String { "\(m.vertices.map(\.position.x)) \(m.vertices.map(\.position.y)) \(m.vertices.map(\.position.z)) \(m.faces.map(\.cornerCount))" }
        return [points(made.mesh), made.placementHashHex] + made.instanceSets.map { points($0.prototype) + "\($0.placements)" }
    }

    private func graphs() -> [(String, GeometryNodeGraph)] {
        [("vine", GeometryStarter.vine.graph(path: .line)), ("fence", GeometryStarter.fence.graph(path: .line)),
         ("forest", .makeForestPreset(seed: 9, count: 40)), ("scatter", .makeScatterPreset())]
    }

    func testSpiralStepTurnsLeavesWithoutChangingStemOrCount() throws {
        var graph = GeometryStarter.vine.graph(path: .line)
        func leaves() throws -> [RenderPlacement] {
            try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: .plane()).get()
                .instanceSets.flatMap(\.placements)
        }
        let stem = try look(graph)[0]
        let first = try leaves()
        graph.inputValues["leaf-spiral"] = .float(137.5)
        let spiral = try leaves()
        XCTAssertEqual(stem, try look(graph)[0])
        XCTAssertEqual(spiral.count, 21)
        // Distribution hashes cover the source points before the rotation node.
        XCTAssertEqual(first.map { $0.localMatrix.columns.3 }, spiral.map { $0.localMatrix.columns.3 })
        XCTAssertNotEqual(first.map { $0.localMatrix.columns.0 }, spiral.map { $0.localMatrix.columns.0 })
        XCTAssertEqual(spiral.map { $0.localMatrix.columns.0 }, try leaves().map { $0.localMatrix.columns.0 })
        graph.inputValues["leaf-spiral"] = .float(0)
        XCTAssertEqual(first.map { $0.localMatrix.columns.0 }, try leaves().map { $0.localMatrix.columns.0 })
    }

    private struct Dice: RandomNumberGenerator {
        var state: UInt64 = 7
        mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return state ^ (state >> 31) }
    }

    func testMakingAndLeavingAGroupChangesNothing() throws {
        var dice = Dice()
        for (name, start) in graphs() {
            var graph = start
            graph.formatVersion = 2
            let before = try look(graph), inner = graph.nodes.filter { $0.kind != .groupInput && $0.kind != .groupOutput }.map(\.id)
            var made = 0
            for turn in 0..<40 {
                let picked = turn == 0 ? Set(inner) : Set(inner.filter { _ in Bool.random(using: &dice) })
                guard !picked.isEmpty else { continue }
                var grouped = graph
                let host = NodeID()
                do { try grouped.makeGroup(of: picked, name: "Part", as: host) } catch let error as PolyCoreError {
                    XCTAssertTrue("\(error.errorDescription ?? "")".contains("sits between"), "\(name): \(error)")
                    continue
                }
                made += 1
                try grouped.validateForEvaluation()
                XCTAssertEqual(grouped.nodes.count, graph.nodes.count - picked.count + 1)
                XCTAssertEqual(try look(grouped), before, "\(name) \(turn)")
                XCTAssertEqual(try GeometryNodeGraph(from: grouped), grouped)
                // A group inside a group.
                var nested = grouped
                try nested.makeGroup(of: Set(nested.nodes.map(\.id)), name: "Whole")
                XCTAssertEqual(try look(nested), before, "\(name) \(turn) nested")
                XCTAssertEqual(nested.groups.count, 2)
                let back = try grouped.ungroup(host)
                XCTAssertEqual(Set(back), picked)
                XCTAssertTrue(grouped.groups.isEmpty)
                XCTAssertEqual(Set(grouped.nodes.map(\.id)), Set(graph.nodes.map(\.id)))
                XCTAssertEqual(try look(grouped), before, "\(name) \(turn) back")
                XCTAssertEqual(grouped.inputs.map(\.id), graph.inputs.map(\.id))
            }
            XCTAssertGreaterThan(made, 3, name)
        }
    }

    /// Three posts, each a group with its own height, on one graph.
    private func post() throws -> (graph: GeometryNodeGraph, host: NodeID) {
        let shape = GeometryNode(name: "Post", kind: .primitiveCylinder, parameters: ["radius": .float(0.1), "height": .float(1), "segments": .int(8)])
        let out = GeometryNode(name: "Out", kind: .groupOutput), host = NodeID()
        var graph = GeometryNodeGraph(name: "Posts", nodes: [shape, out], links: [NodeLink(fromNodeID: shape.id, fromSocket: "Geometry", toNodeID: out.id, toSocket: "Geometry")])
        try graph.makeGroup(of: [shape.id], name: "Post", as: host)
        return (graph, host)
    }

    private func scene(_ graphs: [GeometryNodeGraph]) throws -> (DocumentSnapshot, [ObjectID]) {
        var doc = DocumentSnapshot.makeEmpty()
        for (i, graph) in graphs.enumerated() {
            let mesh = MeshHandle.cube(size: .one)
            let object = SceneObject(name: "Prop \(i + 1)", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
            doc = try DocumentReducer.apply(command: .addObject(object: object, mesh: mesh), to: doc, selection: .init()).get().snapshot
            doc = try DocumentReducer.apply(command: .setGeometryGraph(objectID: object.id, graph: graph), to: doc, selection: .init()).get().snapshot
        }
        return (doc, doc.objectOrder)
    }

    func testSimulationCacheFollowsFrameThroughGroups() throws {
        for depth in 0...2 {
            try checkFrameCache(depth: depth, simulation: true, animated: false)
            try checkFrameCache(depth: depth, simulation: true, animated: true)
        }
    }

    func testGroupsWithoutSimulationReuseEqualInputsAcrossFrames() throws {
        try checkFrameCache(depth: 2, simulation: false, animated: false)
        try checkFrameCache(depth: 2, simulation: false, animated: true)
    }

    private func checkFrameCache(depth: Int, simulation: Bool, animated: Bool) throws {
        // The field starts with the cube's vertices and lifts them one unit per step.
        var field = GeometryFieldProgram(nodes: [.init("p", .position)], outputs: ["position": "p"])
        if simulation {
            field.groups = [.init(id: "lift", name: "Lift", sockets: [
                .init(id: "state", name: "Last position", value: .vec3(.zero))
            ], nodes: [
                .init("last", .input, key: "state"), .init("up", .constant, value: .vec3([0, 1, 0])),
                .init("next", .addVectors, inputs: ["a": "last", "b": "up"])
            ], output: "next")]
            field.nodes.append(.init("rise", .simulationZone, inputs: ["initial": "p"], key: "lift"))
            field.outputs["position"] = "rise"
        }
        var graph = GraphSketch(nodes: [("Box", .primitiveCube, ["size": .float(2)], nil),
                                        ("Move", .setPosition, [:], field), ("Out", .groupOutput, [:], nil)],
                                links: ["Box.Geometry > Move.Geometry", "Move.Geometry > Out.Geometry"]).graph()
        let move = graph.nodes[1].id
        try graph.expose(.init(graph.nodes[0].id, key: "size"), name: "Size")
        for level in 0..<depth {
            try graph.makeGroup(of: Set(graph.nodes.map(\.id)), name: "Level \(level)")
        }
        try graph.validateForEvaluation()
        XCTAssertEqual(graph.groups.count, depth)
        XCTAssertEqual(graph.usesSimulation, simulation)
        var (doc, ids) = try scene([graph])
        let id = ids[0]
        let clip = AnimationClip(name: "Pulse", endFrame: 10)
        if animated {
            // Same sampled size at 2 and 10, with real motion in between.
            let path = AnimatedPath(id.rawValue, .geometryInput, element: graph.id.rawValue, key: "size")
            let curve = PropertyCurve(clipID: clip.id, target: path, keys: [
                .init(tick: clip.tick(atFrame: 2), value: .scalar(4), interpolation: .linear),
                .init(tick: clip.tick(atFrame: 6), value: .scalar(6), interpolation: .linear),
                .init(tick: clip.tick(atFrame: 10), value: .scalar(4), interpolation: .linear)
            ])
            doc = try DocumentReducer.apply(command: .batch(commands: [.createClip(clip: clip),
                .setPropertyAnimation(.init(curves: [curve]))], label: "Pulse"), to: doc, selection: .init()).get().snapshot
        }

        func vertices(_ packet: RenderPacket) throws -> [SIMD3<Double>] {
            XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics)")
            let instance = try XCTUnwrap(packet.instances.first { $0.objectID == id })
            return try XCTUnwrap(packet.meshes[instance.contentKey]).meshHandle.places
        }
        let clipID = animated ? clip.id : nil
        let evaluator = SceneEvaluator()
        // Scrub back, repeat the same frame, then check the distinct keyed size.
        let visits = [(2, 0), (10, simulation ? 0 : 1), (2, 1), (2, 1)] + (animated ? [(6, 0)] : [])
        for (frame, hits) in visits {
            let context = "depth \(depth), simulation \(simulation), animated \(animated), frame \(frame)"
            let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: clipID, frame: frame)
            let data = try XCTUnwrap(pose.projectedSnapshot(from: doc).objects[id]?.kind.meshData)
            let page = try GeometrySpreadsheet.inspect(graph: XCTUnwrap(data.geometryGraph), input: XCTUnwrap(doc.meshes[data.meshID]),
                                                        nodeID: move, domain: .vertex, frame: frame)
            let expected = try page.rows.map { try XCTUnwrap($0.values["position"]?.vec3Value) }
            let halfSize = animated ? (frame == 6 ? 3.0 : 2.0) : 1.0
            XCTAssertEqual(expected.count, 8, context)
            XCTAssertEqual(expected.map(\.y).max(), halfSize + (simulation ? Double(frame) : 0), context)

            let cold = try vertices(SceneEvaluator().evaluate(snapshot: doc, clipID: clipID, frame: frame))
            XCTAssertEqual(Set(cold), Set(expected), context)
            let reused = evaluator.evaluate(snapshot: doc, clipID: clipID, frame: frame)
            XCTAssertEqual(try vertices(reused), cold, context)
            XCTAssertEqual(reused.stats.meshCacheHits, hits, context)
        }
    }

    private func height(_ doc: DocumentSnapshot, _ id: ObjectID) throws -> Double {
        let graph = try XCTUnwrap(doc.objects[id]?.kind.meshData?.geometryGraph)
        let mesh = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: .cube(size: .one)).get().mesh
        return withExtendedLifetime(mesh) { mesh.vertices.map(\.position.y).max()! - mesh.vertices.map(\.position.y).min()! }
    }

    @MainActor
    func testOneEditChangesEveryObjectAndKeepsTheirValues() throws {
        let (graph, host) = try post()
        var other = graph
        other.nodes.removeAll { $0.id != host && $0.kind != .groupOutput }
        var (doc, ids) = try scene([graph, other, graph])
        let group = try XCTUnwrap(doc.geometryGroups.first)
        XCTAssertEqual(doc.objects(usingGeometryGroup: group.id), ids)
        let history = TransactionHistory(initialSnapshot: doc)
        // Offer the height with a range, then give two objects heights of their own.
        XCTAssertTrue(history.commit(command: try doc.editingGeometryGroup(group.id, label: "Offer Height") { body in
            let post = try XCTUnwrap(body.nodes.first { $0.kind == .primitiveCylinder })
            try body.expose(.init(post.id, key: "height"), name: "Height")
            body.inputs[0].minimum = 0.5
            body.inputs[0].maximum = 4
        }).isCommitted)
        doc = history.committedSnapshot
        for (id, value) in zip(ids, [2.0, 3.0]) {
            var graph = try XCTUnwrap(doc.objects[id]?.kind.meshData?.geometryGraph)
            let i = try XCTUnwrap(graph.nodes.firstIndex { $0.id == host })
            graph.nodes[i].parameters["height"] = .float(value)
            XCTAssertTrue(history.commit(command: .setGeometryGraph(objectID: id, graph: graph)).isCommitted)
        }
        doc = history.committedSnapshot
        XCTAssertEqual(try ids.map { try height(doc, $0) }, [2, 3, 1])
        // Rounder posts everywhere, and a range that leaves no room for the tallest.
        XCTAssertTrue(history.commit(command: try doc.editingGeometryGroup(group.id, label: "Edit Group") { body in
            let post = try XCTUnwrap(body.nodes.firstIndex { $0.kind == .primitiveCylinder })
            body.nodes[post].parameters["segments"] = .int(16)
            body.inputs[0].maximum = 2.5
        }).isCommitted)
        let after = history.committedSnapshot
        XCTAssertEqual(try ids.map { try height(after, $0) }, [2, 1, 1])
        XCTAssertEqual(Set(ids.compactMap { after.objects[$0]?.kind.meshData?.geometryGraph?.groups }).count, 1)
        for id in ids {
            let used = try XCTUnwrap(after.objects[id]?.kind.meshData?.geometryGraph)
            let mesh = try GeometryNodeEvaluator.evaluate(graph: used, inputMesh: .cube(size: .one)).get().mesh
            XCTAssertEqual(withExtendedLifetime(mesh) { mesh.faces.filter { $0.cornerCount == 4 }.count }, 16)
        }
        XCTAssertEqual(try history.undo().get(), "Edit Group")
        XCTAssertEqual(history.committedSnapshot.objects, doc.objects)
        // A locked object is not changed behind its back.
        doc.objects[ids[2]]?.locked = true
        XCTAssertThrowsError(try DocumentReducer.apply(command: doc.editingGeometryGroup(group.id, label: "Edit") { $0.nodes[0].name = "New" }, to: doc, selection: .init()).get()) {
            XCTAssertTrue("\($0)".contains("Prop 3"), "\($0)")
        }
    }

    func testKeysFollowASettingIntoAGroupAndOut() throws {
        let line = GeometryNode.fresh(.curveLine), tube = GeometryNode.fresh(.curveToMesh), out = GeometryNode(name: "Out", kind: .groupOutput)
        var graph = GeometryNodeGraph(nodes: [line, tube, out], links: [
            NodeLink(fromNodeID: line.id, fromSocket: "Curve", toNodeID: tube.id, toSocket: "Curve"),
            NodeLink(fromNodeID: tube.id, fromSocket: "Geometry", toNodeID: out.id, toSocket: "Geometry")])
        graph.nodes[0].parameters["radius"] = .float(0.2)
        var (doc, ids) = try scene([graph])
        let clip = AnimationClip(name: "Move", endFrame: 10)
        let path = AnimatedPath(ids[0].rawValue, .geometryInput, element: line.id.rawValue, key: "radius")
        let curve = PropertyCurve(clipID: clip.id, target: path, keys: [.init(tick: 0, value: .scalar(0.1)), .init(tick: 24_000, value: .scalar(0.4))])
        doc = try DocumentReducer.apply(command: .batch(commands: [.createClip(clip: clip), .setPropertyAnimation(.init(curves: [curve]))], label: "Key"), to: doc, selection: .init()).get().snapshot
        let host = NodeID()
        let made = try DocumentReducer.apply(command: doc.makingGeometryGroup(of: [line.id, tube.id], named: "Pipe", on: ids[0], as: host), to: doc, selection: .init()).get()
        XCTAssertEqual(made.label, "Make Group")
        let moved = try XCTUnwrap(made.snapshot.propertyAnimation?.curves.first)
        XCTAssertEqual(moved.target, AnimatedPath(ids[0].rawValue, .geometryInput, element: host.rawValue, key: "radius"))
        XCTAssertEqual(moved.keys, curve.keys)
        XCTAssertEqual(try moved.target.defaultValue(in: made.snapshot, custom: []), 0.2, accuracy: 1e-12)
        let back = try DocumentReducer.apply(command: made.snapshot.ungroupingGeometry(host, on: ids[0]), to: made.snapshot, selection: .init()).get().snapshot
        let last = try XCTUnwrap(back.objects[ids[0]]?.kind.meshData?.geometryGraph)
        XCTAssertEqual(last.inputs.first?.targets, [.init(line.id, key: "radius")])
        XCTAssertEqual(back.propertyAnimation?.curves.first?.target, AnimatedPath(ids[0].rawValue, .geometryInput, element: last.id.rawValue, key: "radius"))
        XCTAssertEqual(back.propertyAnimation?.curves.first?.keys, curve.keys)
    }

    func testAnotherVersionOfAGroupGetsItsOwnIdentity() throws {
        let (graph, _) = try post()
        var newer = graph
        newer.groups[0].nodes[0].name = "Thicker"
        let (doc, ids) = try scene([graph, newer])
        let groups = doc.geometryGroups
        XCTAssertEqual(groups.map(\.name), ["Post", "Post 2"])
        XCTAssertEqual(doc.objects[ids[0]]?.kind.meshData?.geometryGraph, graph)
        // Two objects that arrive together keep sharing what they brought.
        var source = try scene([newer, newer]).0
        source.name = "Library"
        let target = try scene([graph]).0
        let plan = try LibraryService.prepare(.append, source: source, path: "Posts.macpoly", destination: target)
        let shot = try DocumentReducer.apply(command: plan.command(), to: target, selection: .init()).get().snapshot
        XCTAssertEqual(shot.geometryGroups.count, 2)
        XCTAssertEqual(Set(shot.geometryGroups.map { shot.objects(usingGeometryGroup: $0.id).count }), [1, 2])
    }

    func testCirclesMissingGroupsAndHugeNestsAreRefused() throws {
        var (graph, host) = try post()
        let id = graph.groups[0].id
        XCTAssertThrowsError(try graph.groups[0].body(with: graph.groups).addingForTest(id, graph.groups))
        var circle = graph
        circle.groups[0].nodes.append(GeometryNode(name: "Me", kind: .group, group: id))
        XCTAssertThrowsError(try circle.validateForEvaluation()) { XCTAssertTrue("\($0)".contains("contain itself"), "\($0)") }
        var missing = graph
        missing.groups = []
        XCTAssertThrowsError(try missing.validateForEvaluation())
        XCTAssertThrowsError(try graph.ungroup(NodeID()))
        // Each level holds the one before ten times: a billion nodes from a few lines.
        for level in 0..<9 {
            let inner = try XCTUnwrap(graph.groups.last).id
            let out = GeometryNode(name: "Out", kind: .groupOutput, ports: [.init(id: "out1", name: "Geometry", type: .geometry)])
            graph.groups.append(.init(name: "Level \(level)", nodes: (0..<10).map { GeometryNode(name: "Copy \($0)", kind: .group, group: inner) } + [out], links: []))
        }
        graph.nodes[try XCTUnwrap(graph.nodes.firstIndex { $0.id == host })].group = graph.groups.last?.id
        XCTAssertThrowsError(try graph.validateForEvaluation()) { XCTAssertTrue("\($0)".contains("more than"), "\($0)") }
    }
}

private extension GeometryNodeGraph {
    init(from graph: GeometryNodeGraph) throws { self = try JSONDecoder().decode(Self.self, from: JSONEncoder().encode(graph)) }
    func addingForTest(_ id: NodeGroupID, _ groups: [GeometryNodeGroup]) throws { var copy = self; try copy.addGroup(id, from: groups, at: .zero) }
}
