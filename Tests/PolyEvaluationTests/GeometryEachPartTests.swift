import PolyCore
import simd
import XCTest
@testable import PolyEvaluation

final class GeometryEachPartTests: XCTestCase {
    private typealias F = GeometryFieldNode
    private typealias Link = (NodeID, String, NodeID, String)

    private func node(_ kind: GeometryNodeKind, _ parameters: [String: NodeValue] = [:], _ fields: GeometryFieldProgram? = nil) -> GeometryNode {
        var node = GeometryNode.fresh(kind)
        node.parameters.merge(parameters) { $1 }
        if let fields { node.fields = fields }
        return node
    }

    /// A group that makes a cube as large as its setting. What comes in is replaced.
    private func cubes(_ kind: GeometryGraphInput.Kind = .float) -> GeometryNodeGroup {
        let cube = node(.primitiveCube, ["size": .float(1)])
        var end = GeometryNode(name: "Out", kind: .groupOutput)
        end.ports = [.init(id: "out", name: "Out", type: .geometry)]
        return .init(name: "Box", nodes: [cube, end], links: [.init(fromNodeID: cube.id, fromSocket: "Geometry", toNodeID: end.id, toSocket: "out")],
                     inputs: [.init(id: "size", name: "Size", kind: kind, value: .float(1), minimum: 0.01, maximum: 100, targets: [.init(cube.id, key: "size")])])
    }

    /// A group that moves what comes in.
    private func lift() -> GeometryNodeGroup {
        var start = GeometryNode(name: "In", kind: .groupInput), end = GeometryNode(name: "Out", kind: .groupOutput)
        start.ports = [.init(id: "in", name: "In", type: .geometry)]
        end.ports = [.init(id: "out", name: "Out", type: .geometry)]
        let move = node(.transform)
        return .init(name: "Lift", nodes: [start, move, end], links: [
            .init(fromNodeID: start.id, fromSocket: "in", toNodeID: move.id, toSocket: "Geometry"),
            .init(fromNodeID: move.id, fromSocket: "Geometry", toNodeID: end.id, toSocket: "out")
        ], inputs: [.init(id: "by", name: "By", kind: .vec3, value: .vec3(.zero), targets: [.init(move.id, key: "translation")])])
    }

    private func run(_ nodes: [GeometryNode], _ links: [Link], _ group: GeometryNodeGroup, _ each: GeometryEachPart,
                     after: [GeometryNode] = []) throws -> GeometryGraphEvaluationResult {
        var part = GeometryNode(name: group.name, kind: .group, group: group.id)
        part.each = each
        let end = node(.groupOutput)
        var all = links.map { NodeLink(fromNodeID: $0.0, fromSocket: $0.1, toNodeID: $0.2, toSocket: $0.3) }
        all.append(.init(fromNodeID: nodes.last!.id, fromSocket: "Geometry", toNodeID: part.id, toSocket: group.incoming.first?.id ?? "Parts"))
        var last = (part.id, group.outgoing[0].id)
        for next in after + [end] {
            all.append(.init(fromNodeID: last.0, fromSocket: last.1, toNodeID: next.id, toSocket: "Geometry"))
            last = (next.id, "Geometry")
        }
        let graph = GeometryNodeGraph(name: "Test", nodes: nodes + [part] + after + [end], links: all, formatVersion: 2, groups: [group])
        try graph.validateForEvaluation()
        XCTAssertTrue(graph.usesStoredValues, "Older versions must not open it")
        // What a project keeps is what it reads back.
        XCTAssertEqual(try JSONDecoder().decode(GeometryNodeGraph.self, from: JSONEncoder().encode(graph)), graph)
        return try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: .cube(size: SIMD3(repeating: 1.0))).get()
    }

    /// Five copies of a small cube on a grid.
    private func copies(_ count: Int = 5) -> ([GeometryNode], [Link]) {
        let grid = node(.primitiveGrid), points = node(.distributePointsOnFaces, ["count": .int(count)])
        let cube = node(.primitiveCube, ["size": .float(0.1)]), set = node(.instanceOnPoints)
        return ([grid, points, cube, set], [(grid.id, "Geometry", points.id, "Geometry"), (points.id, "Points", set.id, "Points"), (cube.id, "Geometry", set.id, "Instance")])
    }

    func testEveryCopyGetsItsOwnNumber() throws {
        let (nodes, links) = copies()
        let result = try run(nodes, links, cubes(), .init(.copy, settings: ["size": .init(.number, low: 1)]))
        XCTAssertEqual(result.instanceSets.count, 5)
        let sizes = result.instanceSets.map { $0.prototype.bounds.extents.x }
        for (i, size) in sizes.enumerated() { XCTAssertEqual(size, Double(i + 1), accuracy: 1e-6) }
        XCTAssertEqual(Set(result.instanceSets.flatMap(\.placements).map(\.stableID)).count, 5)
    }

    func testEqualCopiesShareOneResult() throws {
        let (nodes, links) = copies(40)
        let result = try run(nodes, links, cubes(), .init(.copy, settings: ["size": .init(.count)]))
        XCTAssertEqual(result.instanceSets.count, 1, "Forty equal copies are worked out once")
        XCTAssertEqual(result.instanceSets[0].placements.count, 40)
    }

    func testEveryCopyPreservesDepthAndMirroredMaterialFaces() throws {
        // A two-material pair at x = 0, 3. Reuse the very same mesh for two reflected pairs.
        let box = node(.primitiveCube, ["size": .float(1)])
        let a = node(.setMaterial, ["materialSlot": .int(2)]), b = node(.setMaterial, ["materialSlot": .int(5)])
        let move = node(.transform, ["translation": .vec3([3, 0, 0])]), pair = node(.joinGeometry)
        let row = node(.curveLine, ["end": .vec3([8, 0, 0])]), sites = node(.curveToPoints, ["count": .int(2)])
        let inner = node(.instanceOnPoints, ["alignNormal": .bool(false)])
        let mirror = node(.transform, ["translation": .vec3([-6, 0, 0]), "scale": .vec3([-1, 1, 1])])
        let cluster = node(.joinGeometry)
        let line = node(.curveLine, ["end": .vec3([40, 0, 0])]), banks = node(.curveToPoints, ["count": .int(2)])
        let outer = node(.instanceOnPoints, ["alignNormal": .bool(false)])
        let nodes = [box, a, b, move, pair, row, sites, inner, mirror, cluster, line, banks, outer]
        let links: [Link] = [
            (box.id, "Geometry", a.id, "Geometry"), (box.id, "Geometry", b.id, "Geometry"),
            (a.id, "Geometry", pair.id, "GeometryA"), (b.id, "Geometry", move.id, "Geometry"),
            (move.id, "Geometry", pair.id, "GeometryB"), (row.id, "Curve", sites.id, "Curve"),
            (sites.id, "Points", inner.id, "Points"), (pair.id, "Geometry", inner.id, "Instance"),
            (inner.id, "Geometry", mirror.id, "Geometry"), (pair.id, "Geometry", cluster.id, "GeometryA"),
            (mirror.id, "Geometry", cluster.id, "GeometryB"), (line.id, "Curve", banks.id, "Curve"),
            (banks.id, "Points", outer.id, "Points"), (cluster.id, "Geometry", outer.id, "Instance")
        ]
        let group = lift()
        func evaluate(_ after: [GeometryNode]) throws -> GeometryGraphEvaluationResult {
            try run(nodes, links, group, .init(.copy), after: after)
        }
        func level() -> GeometryNode { node(.realizeInstances, ["depth": .int(1)]) }
        let shared = try evaluate([])
        XCTAssertEqual(shared.instanceSets.map(\.depth), [1, 2])
        XCTAssertEqual(shared.instanceSets.map { $0.placements.count }, [2, 4])
        XCTAssertEqual(Set(shared.instanceSets.map { ObjectIdentifier($0.prototype) }).count, 1)
        let split = try evaluate([level()])
        XCTAssertEqual(split.instanceSets.map(\.depth), [1])
        XCTAssertEqual(split.instanceSets.flatMap(\.placements).count, 4)
        XCTAssertTrue(split.instanceSets.flatMap(\.placements).allSatisfy { simd_determinant($0.localMatrix) < 0 })

        // Each center owns six faces. Recover it from the outward normal of the unit cube.
        func check(_ mesh: MeshHandle, nested: Bool) {
            var expected: [Int: UInt32] = [:], counts: [Int: Int] = [:]
            for bank in [0, 40] {
                expected[bank] = 2
                expected[bank + 3] = 5
                if nested {
                    for slot in [0, 8] {
                        expected[bank - 6 - slot] = 2
                        expected[bank - 9 - slot] = 5
                    }
                }
            }
            XCTAssertEqual(mesh.faceCount, expected.count * 6)
            XCTAssertEqual(mesh.volume, Double(expected.count), accuracy: 1e-6)
            guard mesh.faceCount == expected.count * 6 else { return }
            for face in mesh.faces {
                let center = mesh.faceCenter(faceID: face.id) - 0.5 * mesh.faceNormal(faceID: face.id)
                let x = Int(center.x.rounded())
                XCTAssertEqual(simd_distance(center, [Double(x), 0, 0]), 0, accuracy: 1e-6)
                XCTAssertEqual(expected[x], face.materialSlot)
                counts[x, default: 0] += 1
            }
            XCTAssertEqual(counts, expected.mapValues { _ in 6 })
        }
        check(split.mesh, nested: false)
        check(try evaluate([level(), level()]).mesh, nested: true)
        check(try evaluate([node(.realizeInstances)]).mesh, nested: true)

        // A range spanning both depths only realizes the second direct pair.
        let range = try evaluate([node(.realizeInstances, ["depth": .int(1), "start": .int(1), "count": .int(2)])])
        XCTAssertEqual(range.mesh.faceCount, 12)
        XCTAssertEqual(range.mesh.bounds.center.x, 41.5, accuracy: 1e-6)
        XCTAssertEqual(range.instanceSets.flatMap { Array(repeating: $0.depth, count: $0.placements.count) }, [1, 1, 2, 2, 2])

        // Copies emitted inside the group add their own levels to those of their parent.
        var input = node(.groupInput), output = node(.groupOutput)
        input.ports = [.init(id: "in", name: "In", type: .geometry)]
        output.ports = [.init(id: "out", name: "Out", type: .geometry)]
        let path = node(.curveLine, ["end": .vec3([0, 4, 0])]), points = node(.curveToPoints, ["count": .int(2)])
        let copies = node(.instanceOnPoints)
        let repeatPair = GeometryNodeGroup(name: "Repeat", nodes: [input, path, points, copies, output], links: [
            .init(fromNodeID: input.id, fromSocket: "in", toNodeID: copies.id, toSocket: "Instance"),
            .init(fromNodeID: path.id, fromSocket: "Curve", toNodeID: points.id, toSocket: "Curve"),
            .init(fromNodeID: points.id, fromSocket: "Points", toNodeID: copies.id, toSocket: "Points"),
            .init(fromNodeID: copies.id, fromSocket: "Geometry", toNodeID: output.id, toSocket: "out")
        ])
        let nested = try run(nodes, links, repeatPair, .init(.copy))
        XCTAssertEqual(nested.instanceSets.map(\.depth), [2, 3])
        XCTAssertEqual(nested.instanceSets.map { $0.placements.count }, [4, 8])
        let twice = try run(nodes, links, repeatPair, .init(.copy), after: [level(), level()])
        XCTAssertEqual(twice.mesh.faceCount, 48)
        XCTAssertEqual(twice.instanceSets.flatMap(\.placements).count, 8)
    }

    func testRandomIsTheSameEveryTimeAndChangesWithTheSeed() throws {
        let (nodes, links) = copies(12)
        func sizes(_ seed: Int) throws -> [Double] {
            try run(nodes, links, cubes(), .init(.copy, settings: ["size": .init(.random, low: 1, high: 3, seed: seed)])).instanceSets.map { $0.prototype.bounds.extents.x }
        }
        let first = try sizes(1)
        XCTAssertEqual(first, try sizes(1))
        XCTAssertNotEqual(first, try sizes(2))
        XCTAssertTrue(first.allSatisfy { (1...3).contains($0) } && Set(first).count == 12)
    }

    func testAValueStoredOnCopiesSetsTheirResult() throws {
        var (nodes, links) = copies()
        let store = node(.storeValue, ["name": .string("Floor"), "on": .string("instance")], .init(nodes: [F("i", .index)], outputs: ["value": "i"]))
        links.append((nodes.last!.id, "Geometry", store.id, "Geometry"))
        nodes.append(store)
        let result = try run(nodes, links, cubes(), .init(.copy, settings: ["size": .init(.stored, name: "Floor")]))
        XCTAssertEqual(result.instanceSets.map { $0.prototype.bounds.extents.x }.max() ?? 0, 4, accuracy: 1e-6)
        XCTAssertThrowsError(try run(nodes, links, cubes(), .init(.copy, settings: ["size": .init(.stored, name: "Flor")]))) {
            XCTAssertTrue("\($0)".contains("Stored here: Floor"), "\($0)")
        }
    }

    func testEveryFaceGoesInAloneAndKeepsItsValues() throws {
        let cube = node(.primitiveCube, ["size": .float(2)])
        let store = node(.storeValue, ["name": .string("Number")], .init(nodes: [F("i", .index)], outputs: ["value": "i"]))
        let remove = node(.deleteGeometry, ["domain": .string("face")], .init(nodes: [
            .stored("n", "Number", .float), F("l", .constant, value: .float(3.5)), F("s", .greaterThan, inputs: ["a": "n", "b": "l"])
        ], outputs: ["selection": "s"]))
        let links: [Link] = [(cube.id, "Geometry", store.id, "Geometry")]
        let whole = try run([cube, store], links, lift(), .init(.face, settings: ["by": .init(.place)]))
        XCTAssertEqual(whole.mesh.faceCount, 6)
        XCTAssertEqual(whole.mesh.vertexCount, 24, "Faces come apart")
        XCTAssertEqual(whole.mesh.bounds.extents.x, 4, accuracy: 1e-6, "Each face moved out by its own place")
        XCTAssertEqual(try run([cube, store], links, lift(), .init(.face, settings: ["by": .init(.place)]), after: [remove]).mesh.faceCount, 4)
    }

    func testSeparatePiecesAndStoredValues() throws {
        let a = node(.primitiveCube, ["size": .float(1)]), b = node(.primitiveCube, ["size": .float(1)])
        let away = node(.transform, ["translation": .vec3(SIMD3(5, 0, 0))]), both = node(.joinGeometry)
        let links: [Link] = [(b.id, "Geometry", away.id, "Geometry"), (a.id, "Geometry", both.id, "GeometryA"), (away.id, "Geometry", both.id, "GeometryB")]
        let nodes = [a, b, away, both]
        let pieces = try run(nodes, links, cubes(), .init(.piece, settings: ["size": .init(.number, low: 1)]))
        XCTAssertEqual(pieces.mesh.faceCount, 12)
        XCTAssertEqual(pieces.mesh.bounds.extents.x, 2, accuracy: 1e-6)

        let store = node(.storeValue, ["name": .string("Side")], .init(nodes: [
            F("p", .position), F("x", .x, inputs: ["vector": "p"]), F("l", .constant, value: .float(2)), F("s", .greaterThan, inputs: ["a": "x", "b": "l"])
        ], outputs: ["value": "s"]))
        let sides = try run(nodes + [store], links + [(both.id, "Geometry", store.id, "Geometry")], lift(), .init(.value, name: "Side", settings: ["by": .init(.place)]))
        XCTAssertEqual(sides.mesh.faceCount, 12)
        XCTAssertEqual(sides.mesh.bounds.max.x, 10.5, accuracy: 1e-6, "The far side moved by its own place, the near one stayed")
    }

    func testWrongChoicesAreExplained() throws {
        let cube = node(.primitiveCube)
        func problem(_ each: GeometryEachPart) -> String {
            do { _ = try run([cube], [], cubes(), each); return "" } catch { return "\(error)" }
        }
        XCTAssertTrue(problem(.init(.copy)).contains("Choose Every Face") || problem(.init(.copy)).contains("choose Every Face"), problem(.init(.copy)))
        XCTAssertTrue(problem(.init(.value)).contains("Choose the stored value"))
        XCTAssertTrue(problem(.init(.face, settings: ["nothing": .init(.number)])).contains("no setting named"))
        XCTAssertTrue(problem(.init(.face, settings: ["size": .init(.place)])).contains("cannot take"))
    }
}

final class GeometryBuildingTests: XCTestCase {
    private func build(_ values: [String: NodeValue] = [:]) throws -> GeometryGraphEvaluationResult {
        var graph = GeometryStarter.building.graph()
        graph.inputValues = values
        try graph.validateForEvaluation()
        return try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: .cube(size: SIMD3(repeating: 1.0)), maxTriangles: 2_000_000).get()
    }

    private func bounds(_ result: GeometryGraphEvaluationResult) -> BoundingBox3d {
        result.instanceSets.reduce(result.mesh.bounds) { $0.union($1.bounds) }
    }

    func testTheBuildingStandsOnTheGroundAndFollowsItsSliders() throws {
        let result = try build(), box = bounds(result)
        XCTAssertEqual(box.min.y, 0, accuracy: 0.15)
        XCTAssertEqual(box.max.y, 16, accuracy: 0.4)
        XCTAssertEqual(box.extents.x, 12, accuracy: 2.5, "Balconies may stand out")
        XCTAssertEqual(result.instanceSets.reduce(0) { $0 + $1.placements.count }, 80, "One result for each cell of the walls")
        XCTAssertTrue(([result.mesh] + result.instanceSets.map(\.prototype)).allSatisfy { $0.renderColorLayerID != nil })
        XCTAssertEqual(bounds(try build(["floors": .int(9)])).max.y, 28.8, accuracy: 0.4)
    }

    func testRoofDoorGlassAndLightTakeTheirColors() throws {
        let wanted: [String: SIMD4<Float>] = ["roofColor": [1, 0, 0, 1], "doorColor": [0, 1, 0, 1], "glassColor": [0, 0, 1, 1], "litColor": [1, 0, 1, 1]]
        func shown(_ values: [String: NodeValue]) throws -> Set<SIMD4<Float>> {
            let result = try build(values)
            return try ([result.mesh] + result.instanceSets.map(\.prototype)).reduce(into: []) { all, mesh in
                try all.formUnion(XCTUnwrap(mesh.cornerColors(layerID: mesh.renderColorLayerID)))
            }
        }
        let values = wanted.mapValues { NodeValue.color(SIMD4<Double>($0)) }
        XCTAssertTrue(try shown([:]).isDisjoint(with: wanted.values))
        for simple in [false, true] {
            let colors = try shown(values.merging(["simple": .bool(simple)]) { $1 })
            for (name, color) in wanted { XCTAssertTrue(colors.contains(color), "\(name), low detail \(simple)") }
        }
    }

    func testItStaysLightEnoughForGames() throws {
        let result = try build()
        func triangles(_ mesh: MeshHandle) -> Int { ModifierStackEvaluator.derivedTriangleCount(of: mesh) }
        let shown = triangles(result.mesh) + result.instanceSets.reduce(0) { $0 + triangles($1.prototype) * $1.placements.count }
        let kept = triangles(result.mesh) + result.instanceSets.reduce(0) { $0 + triangles($1.prototype) }
        XCTAssertLessThan(shown, 14_000, "\(shown)")
        XCTAssertLessThan(kept, 2_500, "Equal windows share a mesh: \(kept)")
        let plain = try build(["simple": .bool(true)])
        let few = triangles(plain.mesh) + plain.instanceSets.reduce(0) { $0 + triangles($1.prototype) * $1.placements.count }
        XCTAssertTrue((500..<2_000).contains(few), "\(few)")
        XCTAssertEqual(plain.instanceSets.reduce(0) { $0 + $1.placements.count }, 80, "Every cell still has its window")
        print("building triangles shown \(shown) kept \(kept) low \(few)")
    }

    func testEveryWindowCanBeDifferentAndEqualOnesAreShared() throws {
        // With or without a balcony, lit or dark, on front or side, and one door.
        XCTAssertTrue((6...9).contains(try build().instanceSets.count))
        let plain = try build(["balconies": .float(0), "lights": .float(0)]).instanceSets
        XCTAssertEqual(plain.map(\.placements.count).sorted(), [1, 30, 49], "One door, 30 equal windows on the sides and 49 on front and back, whose cells are narrower")
        let door = try XCTUnwrap(plain.first { $0.placements.count == 1 }?.placements.first?.localMatrix.columns.3)
        XCTAssertEqual(door.x, 0, accuracy: 1e-4, "The door is in the middle")
        XCTAssertEqual(door.y, 1.6, accuracy: 1e-4, "on the ground floor")
        XCTAssertEqual(door.z, 4, accuracy: 1e-4, "at the front")
        func places(_ seed: Int) throws -> [[SIMD4<Float>]] { try build(["seed": .int(seed)]).instanceSets.map { $0.placements.map(\.localMatrix.columns.3) } }
        XCTAssertEqual(try places(1), try places(1))
        XCTAssertNotEqual(try places(1), try places(2))
    }

    func testTheSpreadsheetListsStoredValues() throws {
        let graph = GeometryStarter.building.graph(), cube = MeshHandle.cube(size: SIMD3(repeating: 1.0))
        let light = try XCTUnwrap(graph.nodes.first { $0.name == "Store Light" })
        let faces = try GeometrySpreadsheet.inspect(graph: graph, input: cube, nodeID: light.id, domain: .face)
        XCTAssertEqual(faces.total, 80)
        XCTAssertTrue(["stored.Balcony", "stored.Door", "stored.Floor"].allSatisfy(faces.columns.contains), "\(faces.columns)")
        XCTAssertEqual(try GeometrySpreadsheet.inspect(graph: graph, input: cube, nodeID: light.id, domain: .face, limit: 256).rows.filter { $0.values["stored.Door"]?.boolValue == true }.count, 1)
        let copies = try GeometrySpreadsheet.inspect(graph: graph, input: cube, nodeID: light.id, domain: .instance)
        XCTAssertEqual(copies.total, 80)
        XCTAssertTrue(copies.columns.contains("stored.Floor"), "A copy keeps the values of its face")
    }

    func testAnEmptyForEachPartChangesNothing() throws {
        var graph = GeometryStarter.fence.graph(path: .line)
        func faces(_ graph: GeometryNodeGraph) throws -> Int {
            let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: .cube(size: SIMD3(repeating: 1.0))).get()
            return result.mesh.faceCount + result.instanceSets.reduce(0) { $0 + $1.prototype.faceCount * $1.placements.count }
        }
        let before = try faces(graph)
        let id = try graph.addForEachPart(at: .zero)
        XCTAssertEqual(try faces(graph), before, "\(graph.nodes.first { $0.id == id }!.each!.part)")
    }
}
