import PolyCore
import simd
import XCTest
@testable import PolyEvaluation

final class GeometryStoredValueTests: XCTestCase {
    /// A chain of nodes from a shape to the output.
    private struct Chain {
        var nodes: [GeometryNode] = []
        var links: [NodeLink] = []

        @discardableResult
        mutating func add(_ kind: GeometryNodeKind, _ parameters: [String: NodeValue] = [:], _ fields: GeometryFieldProgram? = nil,
                          from: [(NodeID, String, String)]? = nil) -> NodeID {
            var node = GeometryNode.fresh(kind)
            node.parameters.merge(parameters) { $1 }
            if let fields { node.fields = fields }
            let sources = from ?? nodes.last.map { last in
                [(last.id, last.kind.outputSockets.keys.sorted().first ?? "Geometry", kind.inputSockets.keys.sorted().first ?? "Geometry")]
            } ?? []
            for (id, output, input) in sources { links.append(NodeLink(fromNodeID: id, fromSocket: output, toNodeID: node.id, toSocket: input)) }
            nodes.append(node)
            return node.id
        }

        func run(groups: [GeometryNodeGroup] = [], maxTriangles: Int = MeshBudget.triangles) throws -> GeometryGraphEvaluationResult {
            var copy = self
            copy.add(.groupOutput)
            let graph = GeometryNodeGraph(name: "Test", nodes: copy.nodes, links: copy.links, formatVersion: 2, groups: groups)
            try graph.validateForEvaluation()
            return try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: .cube(size: SIMD3(repeating: 1.0)),
                                                      maxTriangles: maxTriangles).get()
        }
    }

    /// Stores the height of each face, so that a value tells where its face was.
    private let height = GeometryFieldProgram(nodes: [.init("p", .position), .init("y", .y, inputs: ["vector": "p"])], outputs: ["value": "y"])
    /// Chooses faces whose stored height is above a limit.
    private func above(_ limit: Double, _ name: String = "Height") -> GeometryFieldProgram {
        .init(nodes: [.stored("h", name, .float), .init("l", .constant, value: .float(limit)),
                      .init("s", .greaterThan, inputs: ["a": "h", "b": "l"])], outputs: ["selection": "s"])
    }

    func testAValueStaysWithItsFaceAfterMoving() throws {
        var chain = Chain()
        chain.add(.primitiveCube, ["size": .float(2)])
        chain.add(.storeValue, ["name": .string("Height")], height)
        chain.add(.transform, ["translation": .vec3(SIMD3(0, 100, 0))])
        chain.add(.deleteGeometry, ["domain": .string("face")], above(0.5))
        XCTAssertEqual(try chain.run().mesh.faceCount, 5, "Only the old top face goes, although all faces are high up now")
    }

    func testValuesFollowEveryShapeTool() throws {
        let tools: [(GeometryNodeKind, [String: NodeValue])] = [
            (.subdivide, ["levels": .int(1)]), (.triangulate, [:]), (.extrudeMesh, ["distance": .float(0.1), "individual": .bool(true)]),
            (.setPositionNoise, ["amplitude": .float(0.01)]), (.mergeByDistance, [:]), (.shadeSmooth, [:]), (.flipFaces, [:])
        ]
        for (tool, settings) in tools {
            var chain = Chain()
            chain.add(.primitiveCube, ["size": .float(2)])
            chain.add(.storeValue, ["name": .string("Height")], height)
            chain.add(tool, settings)
            let whole = try chain.run().mesh.faceCount
            chain.add(.deleteGeometry, ["domain": .string("face")], above(0.5))
            XCTAssertEqual(try chain.run().mesh.faceCount * 6, whole * 5, "\(tool.title) must keep the value of the top face on a sixth of the faces")
        }
    }

    func testSelectionCanReadAStoredValueAndKeepItOnBothOutputs() throws {
        var chain = Chain()
        let grid = chain.add(.primitiveGrid)
        let points = chain.add(.distributePointsOnFaces, ["count": .int(5)], from: [(grid, "Geometry", "Geometry")])
        let cube = chain.add(.primitiveCube, ["size": .float(0.1)], from: [])
        chain.add(.instanceOnPoints, from: [(points, "Points", "Points"), (cube, "Geometry", "Instance")])
        chain.add(.storeValue, ["name": .string("Number"), "on": .string("instance")],
                  .init(nodes: [.init("i", .index)], outputs: ["value": "i"]))
        chain.add(.realizeInstances, [:], above(1.5, "Number"))
        let split = try chain.run()
        XCTAssertEqual(split.mesh.faceCount, 18)
        XCTAssertEqual(split.instanceSets.flatMap(\.placements).count, 2)
        chain.add(.realizeInstances)
        chain.add(.deleteGeometry, ["domain": .string("face")], above(1.5, "Number"))
        XCTAssertEqual(try chain.run().mesh.faceCount, 12)
    }

    func testRealizationCompactsStoredRowsWithoutLosingFields() throws {
        var chain = Chain()
        let cube = chain.add(.primitiveCube, ["size": .float(1)])
        let line = chain.add(.curveLine, ["end": .vec3([12, 0, 0])], from: [])
        let points = chain.add(.curveToPoints, ["count": .int(7)], from: [(line, "Curve", "Curve")])
        chain.add(.instanceOnPoints, from: [(points, "Points", "Points"), (cube, "Geometry", "Instance")])
        chain.add(.storeValue, ["name": .string("Slot"), "on": .string("instance")],
                  .init(nodes: [.init("i", .index)], outputs: ["value": "i"]))
        chain.add(.storeValue, ["name": .string("Rate"), "on": .string("instance"), "value": .float(0.25)])
        let ids = try chain.run().instanceSets.flatMap { $0.placements.map(\.stableID) }
        var direct = chain
        direct.add(.realizeInstances)
        let all = try direct.run()

        // Keep the backing rows for a small step, then compact once most have been consumed.
        chain.add(.realizeInstances, ["start": .int(1), "count": .int(1)])
        let first = try chain.run()
        XCTAssertEqual(first.instanceSets.flatMap(\.placements).count, 6)
        XCTAssertEqual(first.held?.rows.layers["Slot"]?.rows.ids, ids)
        chain.add(.realizeInstances, ["start": .int(1), "count": .int(4)])
        let split = try chain.run()
        let remaining = split.instanceSets.flatMap { $0.placements.map(\.stableID) }
        XCTAssertEqual(remaining, Array(ids.prefix(1) + ids.suffix(1)))
        let layers = try XCTUnwrap(split.held?.rows.layers)
        XCTAssertEqual(layers["Slot"]?.rows.ids, remaining)
        XCTAssertEqual(layers["Slot"]?.column, .ints([0, 6]))
        XCTAssertEqual(layers["Rate"]?.rows.ids, remaining)
        XCTAssertEqual(layers["Rate"]?.column, .uniform(.float(0.25)))
        chain.add(.realizeInstances)
        for result in [all, try chain.run()] {
            let stored = try XCTUnwrap(result.held)
            XCTAssertEqual(stored.rows.layers["Slot"]?.rows.ids, [])
            XCTAssertEqual(stored.rows.layers["Slot"]?.column, .ints([]))
            XCTAssertEqual(stored.rows.layers["Rate"]?.rows.ids, [])
            XCTAssertEqual(stored.rows.layers["Rate"]?.column.type, .float)
            let vertices = result.mesh.vertices
            XCTAssertEqual(vertices.count, 56)
            XCTAssertEqual(stored.mesh?.layers["Slot"]?.column, .ints(vertices.map { Int(($0.position.x / 2).rounded()) }))
            XCTAssertEqual(stored.mesh?.layers["Rate"]?.column, .floats(Array(repeating: 0.25, count: 56)))
        }
    }

    func testCopiesGiveTheirValueToTheirFaces() throws {
        var chain = Chain()
        let grid = chain.add(.primitiveGrid)
        let points = chain.add(.distributePointsOnFaces, ["count": .int(5)], from: [(grid, "Geometry", "Geometry")])
        let cube = chain.add(.primitiveCube, ["size": .float(0.1)], from: [])
        chain.add(.instanceOnPoints, from: [(points, "Points", "Points"), (cube, "Geometry", "Instance")])
        chain.add(.storeValue, ["name": .string("Number"), "on": .string("instance")],
                  .init(nodes: [.init("i", .index)], outputs: ["value": "i"]))
        chain.add(.realizeInstances)
        chain.add(.deleteGeometry, ["domain": .string("face")], above(1.5, "Number"))
        XCTAssertEqual(try chain.run().mesh.faceCount, 12, "Copies 0 and 1 stay, with six faces each")
    }

    func testAStoredColorComesOutAsPointColors() throws {
        var chain = Chain()
        chain.add(.primitiveCube)
        let red = SIMD4(0.8, 0.1, 0.1, 1.0)
        chain.add(.storeValue, ["name": .string("Paint"), "pointColors": .bool(true)],
                  .init(nodes: [.init("c", .constant, value: .color(red))], outputs: ["value": "c"]))
        let mesh = try chain.run().mesh
        XCTAssertEqual(mesh.colorLayers.map(\.name), ["Paint"])
        XCTAssertEqual(mesh.renderColorLayerID, mesh.colorLayers.first?.id)
        let colors = try XCTUnwrap(mesh.cornerColors())
        XCTAssertEqual(colors.count, mesh.cornerCount)
        XCTAssertTrue(colors.allSatisfy { simd_distance(SIMD4<Double>($0), red) < 1e-6 })
    }

    func testAnUnknownNameSaysWhatIsStored() throws {
        var chain = Chain()
        chain.add(.primitiveCube)
        chain.add(.storeValue, ["name": .string("Height")], height)
        chain.add(.deleteGeometry, ["domain": .string("face")], above(0, "Hight"))
        XCTAssertThrowsError(try chain.run()) { error in
            XCTAssertTrue("\(error)".contains("Hight") && "\(error)".contains("Stored here: Height"), "\(error)")
        }
    }

    func testJoinAndRealizePreserveLooseVerticesAndTheirValues() throws {
        let loose: [SIMD3<Double>] = [[-4, 0, 0], [-5, 2, 1], [-6, -1, 3]]
        let input = try MeshHandle.buildFromRaw(positions: loose, faceCornerCounts: [], faceVertexIndices: []).get().mesh
        // A stored vertex layer must still refer to the same point after
        // combining the direct component and any copies, in either order.
        for copyPoints in [false, true] {
            for copySolid in [false, true] {
                for pointsFirst in [false, true] {
                    var chain = Chain()
                    let source = chain.add(.groupInput)
                    let tagged = chain.add(.storeValue, ["name": .string("Origin"), "on": .string("vertex")],
                        .init(nodes: [.init("p", .position), .init("x", .x, inputs: ["vector":"p"])], outputs: ["value":"x"]),
                        from: [(source, "Geometry", "Geometry")])
                    let box = chain.add(.primitiveCube, ["size": .vec3([1,2,4])], from: [])
                    let line = chain.add(.curveLine, ["end": .vec3([1,0,0])], from: [])
                    let origin = chain.add(.curveToPoints, ["count": .int(1)], from: [(line, "Curve", "Curve")])
                    func copy(_ id: NodeID) -> NodeID {
                        chain.add(.instanceOnPoints, from: [(origin, "Points", "Points"), (id, "Geometry", "Instance")])
                    }
                    let points = copyPoints ? copy(tagged) : tagged
                    let solid = copySolid ? copy(box) : box
                    chain.add(.joinGeometry, from: [(pointsFirst ? solid : points, "Geometry", "GeometryB"),
                                                   (pointsFirst ? points : solid, "Geometry", "GeometryA")])
                    chain.add(.realizeInstances)
                    chain.add(.groupOutput)
                    let graph = GeometryNodeGraph(nodes: chain.nodes, links: chain.links, formatVersion: 2)
                    try graph.validateForEvaluation()
                    let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: input).get()
                    let mesh = result.mesh
                    XCTAssertEqual(mesh.vertexCount, 11)
                    XCTAssertEqual(mesh.edgeCount, 12)
                    XCTAssertEqual(mesh.faceCount, 6)
                    XCTAssertEqual(mesh.volume, 8, accuracy: 1e-10)
                    XCTAssertTrue(result.instanceSets.isEmpty)
                    // Realize keeps direct geometry first. Within a component,
                    // Join follows the input sockets regardless of link order.
                    let first = copyPoints == copySolid ? pointsFirst : !copyPoints
                    let places = mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
                    XCTAssertEqual(Array(first ? places.prefix(3) : places.suffix(3)), loose)
                    let values = try XCTUnwrap(result.held?.mesh?.layers["Origin"]?.column)
                    for (i, point) in places.enumerated() {
                        XCTAssertEqual(values[i].floatValue, point.x < -1 ? point.x : 0)
                    }
                }
            }
        }
    }

    func testJoiningAndRealizingFaceColorsSkipsIsolatedVertices() throws {
        let input = try MeshHandle.buildFromRaw(positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0], [4, 0, 0]],
                                                faceCornerCounts: [3], faceVertexIndices: [0, 1, 2]).get().mesh
        let face = SIMD4<Double>(2, -1, 0.5, 0.625), vertex = SIMD4<Double>(0.5, 0.25, 0.125, 1)
        for copies in [false, true] {
            for reverse in [false, true] {
                var chain = Chain()
                let source = chain.add(.groupInput)
                let line = chain.add(.curveLine, ["end": .vec3([1, 0, 0])], from: [])
                let origin = chain.add(.curveToPoints, ["count": .int(1)], from: [(line, "Curve", "Curve")])
                func branch(_ domain: String, _ color: SIMD4<Double>, _ shift: Double) -> NodeID {
                    chain.add(.transform, ["translation": .vec3([shift, 0, 0])], from: [(source, "Geometry", "Geometry")])
                    let tagged = chain.add(.storeValue, ["name": .string("Tint"), "on": .string(domain)],
                                           .init(nodes: [.init("c", .constant, value: .color(color))], outputs: ["value": "c"]))
                    if !copies { return tagged }
                    return chain.add(.instanceOnPoints, ["alignNormal": .bool(false)],
                                     from: [(origin, "Points", "Points"), (tagged, "Geometry", "Instance")])
                }
                let a = branch("face", face, 0), b = branch("vertex", vertex, 10)
                chain.add(.joinGeometry, from: [(reverse ? b : a, "Geometry", "GeometryA"), (reverse ? a : b, "Geometry", "GeometryB")])
                if copies { chain.add(.realizeInstances) }
                chain.add(.groupOutput)
                let graph = GeometryNodeGraph(nodes: chain.nodes, links: chain.links, formatVersion: 2)
                try graph.validateForEvaluation()
                let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: input).get()
                let x = result.mesh.vertices.map { $0.position.x }
                XCTAssertEqual(x.sorted(), [0, 0, 1, 4, 10, 10, 11, 14])
                let layer = try XCTUnwrap(result.held?.mesh?.layers["Tint"])
                XCTAssertEqual(layer.domain, .vertex)
                XCTAssertEqual(layer.column, .colors(x.map { $0 >= 10 ? vertex : $0 == 4 ? .zero : face }))
            }
        }
    }

    func testStoresOnOneCubeKeepSeparateValuesWhenJoinedAndRealized() throws {
        for copyA in [false, true] {
            for copyB in [false, true] {
                for (a, b) in [(2.0, 5.0), (5.0, 2.0)] {
                    var chain = Chain()
                    let cube = chain.add(.primitiveCube)
                    let line = chain.add(.curveLine, ["end": .vec3([1, 0, 0])], from: [])
                    let origin = chain.add(.curveToPoints, ["count": .int(1)], from: [(line, "Curve", "Curve")])
                    func branch(_ tag: Double, copy: Bool) -> NodeID {
                        let stored = chain.add(.storeValue, ["name": .string("Tag"), "on": .string("face"), "value": .float(tag)],
                                               from: [(cube, "Geometry", "Geometry")])
                        return copy ? chain.add(.instanceOnPoints, from: [(origin, "Points", "Points"), (stored, "Geometry", "Instance")]) : stored
                    }
                    let first = branch(a, copy: copyA), second = branch(b, copy: copyB)
                    chain.add(.joinGeometry, from: [(second, "Geometry", "GeometryB"), (first, "Geometry", "GeometryA")])
                    if copyA && copyB {
                        let sets = try chain.run().instanceSets
                        XCTAssertEqual(sets.count, 2)
                        XCTAssertEqual(sets.first?.prototype.rawRef, sets.last?.prototype.rawRef, "Both stores share the cube storage")
                    }
                    if copyA || copyB { chain.add(.realizeInstances) }
                    let result = try chain.run()
                    XCTAssertEqual(result.mesh.faceCount, 12)
                    let layer = try XCTUnwrap(result.held?.mesh?.layers["Tag"])
                    XCTAssertEqual(layer.domain, .face)
                    // A direct B comes before an instanced A. Otherwise A is first.
                    let order = copyA && !copyB ? [b, a] : [a, b]
                    let expected = order.flatMap { Array(repeating: $0, count: 6) }
                    let actual = try (0..<12).map { try XCTUnwrap(layer.column[$0].floatValue) }
                    XCTAssertEqual(actual, expected, "Copy A: \(copyA), copy B: \(copyB)")
                }
            }
        }
    }

    func testRealizedInstanceNamesUseVerticesAndPreferPrototypeValues() throws {
        let loose = try MeshHandle.buildFromRaw(positions: [[-4, 0, 0], [-5, 2, 1], [-6, -1, 3]],
                                                faceCornerCounts: [], faceVertexIndices: []).get().mesh
        let box = MeshHandle.cube()
        let faceTags = [1.0, 2, 3, 4, 8, 16]
        // Compute incident face means directly from the source topology.
        let means = box.vertices.map { vertex -> Double in
            var tags = [Double]()
            for (i, face) in box.faces.enumerated() {
                let start = Int(face.cornerStart)
                if box.corners[start..<(start + Int(face.cornerCount))].contains(where: { $0.vertexID == vertex.id }) {
                    tags.append(faceTags[i])
                }
            }
            XCTAssertEqual(tags.count, 3)
            return tags.reduce(0, +) / 3
        }
        for input in [loose, box] {
            for tagged in [false, true] {
                let instanceTag = input === loose ? 77.25 : 99.5
                let tags = input === loose ? [3.25, 6.5, 9.75] : faceTags
                let domain = input === loose ? "vertex" : "face"
                let expected = tagged ? (input === loose ? tags : means) : Array(repeating: instanceTag, count: input.vertexCount)
                for copyFirst in [false, true] {
                    var chain = Chain()
                    var prototype = chain.add(.groupInput)
                    if tagged {
                        for (index, value) in tags.enumerated() {
                            let field = GeometryFieldProgram(nodes: [
                                .init("i", .index), .init("row", .constant, value: .int(index)),
                                .init("pick", .equal, inputs: ["a": "i", "b": "row"]),
                                .init("tag", .constant, value: .float(value))
                            ], outputs: ["selection": "pick", "value": "tag"])
                            prototype = chain.add(.storeValue, ["name": .string("Tag"), "on": .string(domain)], field,
                                                  from: [(prototype, "Geometry", "Geometry")])
                        }
                    }
                    let line = chain.add(.curveLine, ["end": .vec3([1, 0, 0])], from: [])
                    let origin = chain.add(.curveToPoints, ["count": .int(1)], from: [(line, "Curve", "Curve")])
                    chain.add(.instanceOnPoints, from: [(origin, "Points", "Points"), (prototype, "Geometry", "Instance")])
                    let copy = chain.add(.storeValue, ["name": .string("Tag"), "on": .string("instance"), "value": .float(instanceTag)])
                    let direct = chain.add(.primitiveCube, from: [])
                    chain.add(.joinGeometry, from: [(copyFirst ? direct : copy, "Geometry", "GeometryB"),
                                                   (copyFirst ? copy : direct, "Geometry", "GeometryA")])
                    chain.add(.realizeInstances)
                    chain.add(.groupOutput)
                    let graph = GeometryNodeGraph(nodes: chain.nodes, links: chain.links, formatVersion: 2)
                    try graph.validateForEvaluation()
                    let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: input).get()
                    let layer = try XCTUnwrap(result.held?.mesh?.layers["Tag"])
                    XCTAssertEqual(layer.domain, .vertex, "Prototype \(domain), tagged \(tagged), copy first \(copyFirst)")
                    let values = Array(repeating: 0.0, count: 8) + expected
                    XCTAssertEqual(result.mesh.vertexCount, values.count)
                    guard layer.domain == .vertex else { continue }
                    for (i, value) in values.enumerated() {
                        XCTAssertEqual(try XCTUnwrap(layer.column[i].floatValue), value, accuracy: 1e-12)
                    }
                }
            }
        }
    }

    func testFloatLayerDomainsOnJoinedMeshesAndRealizedCopies() throws {
        typealias Domain = GeometryFieldDomain
        let cube = MeshHandle.cube()
        let edges = cube.edges.map { [$0.v0, $0.v1] }
        let faces = cube.faces.map { face in
            (0..<face.cornerCount).map { cube.corners[Int(face.cornerStart + $0)].vertexID }
        }
        let sizes: [Domain: Int] = [.face: 6, .edge: 12, .vertex: 8, .corner: 24]

        // Reconstruct each expected sample from incidence alone. On this cube,
        // two faces meet at an edge and each vertex touches three of each kind.
        func samples(_ source: Domain, _ target: Domain, _ offset: Double) -> [Double] {
            func mean(_ indices: [Int], _ count: Int) -> Double {
                XCTAssertEqual(indices.count, count)
                return indices.map { offset + Double($0) }.reduce(0, +) / Double(count)
            }
            if source == target { return (0..<sizes[source]!).map { offset + Double($0) } }
            switch target {
            case .edge:
                return edges.map { edge in mean(faces.indices.filter { i in edge.allSatisfy(faces[i].contains) }, 2) }
            case .vertex:
                let parts = source == .face ? faces : edges
                return cube.vertices.map { v in mean(parts.indices.filter { parts[$0].contains(v.id) }, 3) }
            case .corner:
                return faces.enumerated().flatMap { i, face in
                    face.map { id -> Double in
                        if source == .face { return offset + Double(i) }
                        if source == .vertex { return offset + Double(cube.vertices.firstIndex { $0.id == id }!) }
                        return mean(edges.indices.filter { edges[$0].contains(id) && edges[$0].allSatisfy(face.contains) }, 2)
                    }
                }
            default: XCTFail("Unexpected destination domain"); return []
            }
        }

        func check(_ a: Domain, _ b: Domain?, target: Domain, copyFirst: Bool = false) throws {
            var chain = Chain()
            let source = chain.add(.groupInput)
            func tag(_ domain: Domain, _ offset: Double) -> NodeID {
                let field = GeometryFieldProgram(nodes: [
                    .init("i", .index), .init("offset", .constant, value: .float(offset)),
                    .init("tag", .add, inputs: ["a": "i", "b": "offset"])
                ], outputs: ["value": "tag"])
                return chain.add(.storeValue, ["name": .string("Tag"), "on": .string(domain.rawValue)], field,
                                 from: [(source, "Geometry", "Geometry")])
            }
            let first = tag(a, 10)
            var left = first, right = source
            var expected = samples(a, target, 10)
            if let b {
                right = tag(b, 100)
                expected += samples(b, target, 100)
            } else {
                let line = chain.add(.curveLine, ["end": .vec3([1, 0, 0])], from: [])
                let origin = chain.add(.curveToPoints, ["count": .int(1)], from: [(line, "Curve", "Curve")])
                chain.add(.instanceOnPoints, from: [(origin, "Points", "Points"), (first, "Geometry", "Instance")])
                left = chain.add(.storeValue, ["name": .string("Tag"), "on": .string("instance"), "value": .float(99.5)])
                if !copyFirst { swap(&left, &right) }
                expected = Array(repeating: 0, count: sizes[target]!) + expected
            }
            chain.add(.joinGeometry, from: [(right, "Geometry", "GeometryB"), (left, "Geometry", "GeometryA")])
            if b == nil { chain.add(.realizeInstances) }
            chain.add(.groupOutput)
            let graph = GeometryNodeGraph(nodes: chain.nodes, links: chain.links, formatVersion: 2)
            try graph.validateForEvaluation()
            let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: cube).get()
            let layer = try XCTUnwrap(result.held?.mesh?.layers["Tag"])
            let label = "\(a) and \(b?.rawValue ?? "instance"), copy first \(copyFirst)"
            XCTAssertEqual(layer.domain, target, label)
            guard layer.domain == target else { return }
            let count = try XCTUnwrap(layer.column.count)
            XCTAssertEqual(count, expected.count, label)
            for i in 0..<min(count, expected.count) {
                XCTAssertEqual(try XCTUnwrap(layer.column[i].floatValue), expected[i], accuracy: 1e-12, "\(label), row \(i)")
            }
        }

        let pairs: [(Domain, Domain)] = [(.face, .edge), (.face, .vertex), (.edge, .vertex),
                                        (.face, .corner), (.edge, .corner), (.vertex, .corner)]
        for (low, high) in pairs {
            try check(low, high, target: high)
            try check(high, low, target: high)
        }
        for domain in [Domain.face, .edge, .vertex, .corner] {
            for copyFirst in [false, true] {
                try check(domain, nil, target: domain == .corner ? .corner : .vertex, copyFirst: copyFirst)
            }
        }
    }

    func testReusedShelfCopiesKeepSeparateTagsInNestedAndPartialRealization() throws {
        for reversed in [false, true] {
            var chain = Chain()
            func points(_ end: Double) -> NodeID {
                let line = chain.add(.curveLine, ["end": .vec3([end, 0, 0])], from: [])
                return chain.add(.curveToPoints, ["count": .int(2)], from: [(line, "Curve", "Curve")])
            }
            func place(_ mesh: NodeID, _ sites: NodeID) -> NodeID {
                chain.add(.instanceOnPoints, ["alignNormal": .bool(false)], from: [(sites, "Points", "Points"), (mesh, "Geometry", "Instance")])
            }
            let index = GeometryFieldProgram(nodes: [.init("i", .index)], outputs: ["value": "i"])
            let cube = chain.add(.primitiveCube, ["size": .float(1)])
            _ = place(cube, points(3))
            let pair = chain.add(.storeValue, ["name": .string("Slot"), "on": .string("instance")], index)
            let original = try chain.run().instanceSets.flatMap { $0.placements.map(\.stableID) }
            func shelf(_ x: Double, _ tag: Double) -> NodeID {
                chain.add(.transform, ["translation": .vec3([x, 0, 0])], from: [(pair, "Geometry", "Geometry")])
                return chain.add(.storeValue, ["name": .string("Side"), "on": .string("instance"), "value": .float(tag)])
            }
            let left = shelf(-6, 2), right = shelf(6, 5)
            let joined = chain.add(.joinGeometry, from: [(reversed ? left : right, "Geometry", "GeometryB"),
                                                        (reversed ? right : left, "Geometry", "GeometryA")])
            let ids = try chain.run().instanceSets.flatMap { $0.placements.map(\.stableID) }
            XCTAssertEqual(Set(ids).count, 4)
            XCTAssertEqual(Array(ids.prefix(2)), original)
            let rows = points(24)
            let banks = chain.add(.storeOnPoints, ["name": .string("Bank")], index, from: [(rows, "Points", "Points")])
            _ = place(joined, banks)
            let copies = try chain.run()
            let nested = copies.instanceSets.flatMap { $0.placements.map(\.stableID) }
            XCTAssertEqual(Set(nested).count, 8)
            XCTAssertEqual(try chain.run().instanceSets.flatMap { $0.placements.map(\.stableID) }, nested)

            for partial in [false, true] {
                var output = chain
                if partial {
                    output.add(.realizeInstances, ["start": .int(1), "count": .int(2)])
                    let split = try output.run()
                    XCTAssertEqual(split.mesh.vertexCount, 16)
                    XCTAssertEqual(split.instanceSets.flatMap(\.placements).count, 6)
                    XCTAssertNotNil(split.held?.mesh?.layers["Side"])
                }
                output.add(.realizeInstances)
                let result = try output.run()
                XCTAssertEqual(result.mesh.faceCount, 48)
                XCTAssertEqual(result.mesh.volume, 8, accuracy: 1e-10)
                XCTAssertEqual(result.mesh.vertexCount, 64)
                XCTAssertEqual(Set(result.realizedSources.map(\.stableID)), Set(nested))
                let side = try XCTUnwrap(result.held?.mesh?.layers["Side"]?.column)
                let slot = try XCTUnwrap(result.held?.mesh?.layers["Slot"]?.column)
                let bank = try XCTUnwrap(result.held?.mesh?.layers["Bank"]?.column)
                for (i, vertex) in result.mesh.vertices.enumerated() {
                    let x = vertex.position.x
                    let row = x >= 15 ? 1.0 : 0.0
                    let local = x - row * 24
                    let position = local - (local < 0 ? -6.0 : 6.0)
                    XCTAssertEqual(side[i].floatValue, local < 0 ? 2 : 5)
                    XCTAssertEqual(slot[i].floatValue, position > 1 ? 1 : 0)
                    XCTAssertEqual(bank[i].floatValue, row)
                }
            }
        }
    }

    func testProductionSolarFieldPreservesNestedCopiesAndAttributes() throws {
        try checkSolarField(slotsPerWing: 32, rackCount: 64)
    }

    func testW05HundredThousandSharedPanelsWithBoundedRealization() throws {
        guard ProcessInfo.processInfo.environment["MACPOLY_W05_100K"] == "1" else {
            throw XCTSkip("Set MACPOLY_W05_100K=1 to check 100,000 nested placements.")
        }
        // The final seven reflected panels and the first nine ordinary panels.
        try checkSolarField(slotsPerWing: 250, rackCount: 200, subsetOnly: 49_993..<50_009)
    }

    func testW05MillionSharedPanelsWithBoundedRealization() throws {
        guard ProcessInfo.processInfo.environment["MACPOLY_W05_1M"] == "1" else {
            throw XCTSkip("Set MACPOLY_W05_1M=1 to check 1,000,000 nested placements.")
        }
        // One extra rack exceeds the production placement limit before expansion.
        let slice = 499_993..<500_009
        XCTAssertThrowsError(try checkSolarField(slotsPerWing: 500, rackCount: 1_001, subsetOnly: slice)) { error in
            guard case PolyCoreError.geometryFailure(.limitExceeded, let message, _) = error,
                  message.contains("Placement") else { return XCTFail("Unexpected placement refusal: \(error)") }
        }
        try checkSolarField(slotsPerWing: 500, rackCount: 1_000, subsetOnly: slice)
    }

    private func checkSolarField(slotsPerWing: Int, rackCount: Int, subsetOnly: Range<Int>? = nil) throws {
        var graph = Chain()
        let index = GeometryFieldProgram(nodes: [.init("i", .index)], outputs: ["value": "i"])
        func points(_ count: Int, end: SIMD3<Double>) -> NodeID {
            let line = graph.add(.curveLine, ["end": .vec3(end)], from: [])
            // Avoid the automatic yaw of upright curve points on the Z run.
            return graph.add(.curveToPoints, ["count": .int(count), "upright": .bool(false)], from: [(line, "Curve", "Curve")])
        }
        func place(_ source: NodeID, on points: NodeID) {
            graph.add(.instanceOnPoints, ["alignNormal": .bool(false)],
                      from: [(source, "Geometry", "Instance"), (points, "Points", "Points")])
        }
        let panel = graph.add(.primitiveCube, ["size": .float(1)])
        place(panel, on: points(slotsPerWing, end: [Double(2 * (slotsPerWing - 1)), 0, 0]))
        let slots = graph.add(.storeValue, ["name": .string("Slot"), "on": .string("instance")], index)
        func wing(_ sign: Double) -> NodeID {
            graph.add(.transform, ["scale": .vec3([2 * sign, 0.125, 1]), "translation": .vec3([2 * sign, 1, 0]),
                                   "rotationDegrees": .vec3([30, 0, 0])], from: [(slots, "Geometry", "Geometry")])
            return graph.add(.storeValue, ["name": .string("Side"), "on": .string("instance"), "value": .float(sign)])
        }
        let west = wing(-1)
        _ = wing(1)
        let east = graph.add(.storeValue, ["name": .string("Gain"), "on": .string("instance"), "value": .float(0.875)])
        let pair = graph.add(.joinGeometry, from: [(west, "Geometry", "GeometryA"), (east, "Geometry", "GeometryB")])
        let rows = points(rackCount, end: [0, 0, Double(3 * (rackCount - 1))])
        let racks = graph.add(.storeOnPoints, ["name": .string("Rack")], index, from: [(rows, "Points", "Points")])
        place(pair, on: racks)

        let limit = subsetOnly.map { $0.count * 12 } ?? MeshBudget.triangles
        let shared = try graph.run(maxTriangles: limit)
        let copies = shared.instanceSets.flatMap(\.placements)
        let perWing = slotsPerWing * rackCount
        guard copies.count == 2 * perWing else { return XCTFail("Expected \(2 * perWing) panels, got \(copies.count)") }
        XCTAssertEqual(shared.mesh.vertexCount, 0)
        XCTAssertTrue(shared.realizedSources.isEmpty)
        XCTAssertEqual(Set(copies.map(\.stableID)).count, copies.count)
        let c = sqrt(3.0) / 2
        func address(_ i: Int) -> (side: Double, rack: Int, slot: Int) {
            (i < perWing ? -1 : 1, (i / slotsPerWing) % rackCount, i % slotsPerWing)
        }
        func checkShared(_ result: GeometryGraphEvaluationResult, _ indices: [Int]) throws {
            XCTAssertTrue(result.instanceSets.allSatisfy { $0.depth == 2 })
            XCTAssertEqual(Set(result.instanceSets.map { ObjectIdentifier($0.prototype) }).count, 1)
            let layers = try XCTUnwrap(result.held?.rows.layers)
            // Iterate the batches directly. A second flattened million-panel array costs 112 MB.
            let count = result.instanceSets.reduce(0) { $0 + $1.placements.count }
            guard count == indices.count else { return XCTFail("Unexpected shared panel count \(count)") }
            for (p, i) in zip(result.instanceSets.lazy.flatMap(\.placements), indices) {
                let (side, rack, slot) = address(i)
                let m = p.localMatrix.columns
                guard p == copies[i], m.0 == [Float(2 * side), 0, 0, 0],
                      m.1 == [0, Float(c / 8), 0.0625, 0], m.2 == [0, -0.5, Float(c), 0],
                      m.3 == [Float(side * Double(2 + 4 * slot)), 1, Float(3 * rack), 1],
                      layers["Rack"]?.value(p.stableID) == .int(rack), layers["Slot"]?.value(p.stableID) == .int(slot),
                      layers["Side"]?.value(p.stableID) == .float(side), layers["Gain"]?.value(p.stableID) == .float(side > 0 ? 0.875 : 0)
                else { return XCTFail("Changed shared panel \(i) at \(m.3)") }
            }
        }
        let all = Array(copies.indices)
        try checkShared(shared, all)
        // Optional Blender comparison. Normal unit tests perform the same checks without writing files.
        let export = subsetOnly == nil ? ProcessInfo.processInfo.environment["MACPOLY_PRODUCTION_INSTANCES"] : nil
        var captures: [String: [[Double]]] = [:]
        func checkMesh(_ result: GeometryGraphEvaluationResult, _ order: [Int], _ phase: String) throws {
            let mesh = result.mesh, sources = result.realizedSources
            guard mesh.vertexCount == order.count * 8, mesh.edgeCount == order.count * 12,
                  mesh.faceCount == order.count * 6, sources.count == order.count else { return XCTFail("Wrong \(phase) counts") }
            let layers = try XCTUnwrap(result.held?.mesh?.layers)
            let attributes = try ["Side", "Rack", "Slot", "Gain"].map { try XCTUnwrap(layers[$0]?.column) }
            var maximum = 0.0
            for (j, i) in order.enumerated() {
                let (side, rack, slot) = address(i)
                let tags: [NodeValue] = [.float(side), .int(rack), .int(slot), .float(side > 0 ? 0.875 : 0)]
                guard sources[j].stableID == copies[i].stableID, sources[j].faces == (6*j)..<(6*j + 6) else {
                    return XCTFail("Lost source of panel \(i) in \(phase)")
                }
                var mask = 0
                for v in (8*j)..<(8*j + 8) {
                    let p = mesh.vertices[v].position
                    // Undo the tilt analytically. The eight local offsets must occur exactly once each.
                    let dy = p.y - 1, dz = p.z - Double(3 * rack)
                    let d = SIMD3(p.x - side * Double(2 + 4 * slot), c * dy + dz / 2, c * dz - dy / 2)
                    let error = simd_reduce_max(abs(abs(d) - SIMD3(1, 0.0625, 0.5)))
                    guard error.isFinite, attributes.indices.allSatisfy({ attributes[$0][v] == tags[$0] }) else {
                        return XCTFail("Bad position or tag on \(phase) panel \(i), vertex \(v)")
                    }
                    maximum = max(maximum, error)
                    mask |= 1 << ((d.x > 0 ? 1 : 0) + (d.y > 0 ? 2 : 0) + (d.z > 0 ? 4 : 0))
                    if export != nil { captures[phase, default: []].append([p.x, p.y, p.z] + attributes.map { $0[v].floatValue! }) }
                }
                guard mask == 255 else { return XCTFail("Missing corner on \(phase) panel \(i)") }
            }
            XCTAssertLessThan(maximum, 1e-6, phase)
            print("Solar field \(phase) panels \(order.count), max local coordinate error \(maximum)")
        }
        if let slice = subsetOnly {
            graph.add(.realizeInstances, ["start": .int(slice.lowerBound), "count": .int(slice.count)])
            let subset = try graph.run(maxTriangles: limit)
            let kept = all.filter { !slice.contains($0) }
            try checkShared(subset, kept)
            try checkMesh(subset, Array(slice), "W05")
            // Each 2 × 1/8 × 1 panel contributes positive volume even after reflection.
            XCTAssertEqual(subset.mesh.signedVolume, Double(slice.count) / 4, accuracy: 1e-6)
            let payload = shared.instanceSets.reduce(0) { $0 + $1.placementBytes }
            print("W05 shared \(copies.count), placement bytes \(payload), retained \(kept.count), triangle limit \(limit)")
            return
        }
        let selected = all.filter { address($0).rack >= 25 }, kept = all.filter { address($0).rack < 25 }
        var direct = graph
        direct.add(.realizeInstances)
        let full = try direct.run()
        XCTAssertTrue(full.instanceSets.isEmpty)
        try checkMesh(full, all, "direct")
        graph.add(.realizeInstances, [:], GraphSketch.selecting(.greaterThan, axis: .z, 72))
        let subset = try graph.run()
        try checkShared(subset, kept)
        try checkMesh(subset, selected, "subset")
        graph.add(.realizeInstances)
        let final = try graph.run()
        XCTAssertTrue(final.instanceSets.isEmpty)
        try checkMesh(final, selected + kept, "staged")
        if let export { try JSONEncoder().encode(captures).write(to: URL(fileURLWithPath: export), options: .withoutOverwriting) }
    }

    func testJoiningIndexAndFractionKeepsBothAcrossRealization() throws {
        for reverse in [false, true] {
            var chain = Chain()
            let cube = chain.add(.primitiveCube, ["size": .float(1)])
            let line = chain.add(.curveLine, ["end": .vec3([3, 0, 0])], from: [])
            let sites = chain.add(.curveToPoints, ["count": .int(2)], from: [(line, "Curve", "Curve")])
            let pair = chain.add(.instanceOnPoints, ["alignNormal": .bool(false)],
                                 from: [(sites, "Points", "Points"), (cube, "Geometry", "Instance")])
            chain.add(.transform, ["translation": .vec3([-6, 0, 0])], from: [(pair, "Geometry", "Geometry")])
            let left = chain.add(.storeValue, ["name": .string("Level"), "on": .string("instance")],
                                 .init(nodes: [.init("i", .index)], outputs: ["value": "i"]))
            chain.add(.transform, ["translation": .vec3([6, 0, 0])], from: [(pair, "Geometry", "Geometry")])
            let right = chain.add(.storeValue, ["name": .string("Level"), "on": .string("instance"), "value": .float(5.25)])
            chain.add(.joinGeometry, from: [(reverse ? left : right, "Geometry", "GeometryB"),
                                           (reverse ? right : left, "Geometry", "GeometryA")])
            let joined = try chain.run()
            let tags = try XCTUnwrap(joined.held?.rows.layers["Level"])
            XCTAssertEqual(tags.column, .floats(reverse ? [5.25, 5.25, 0, 1] : [0, 1, 5.25, 5.25]))
            for staged in [false, true] {
                var output = chain
                if staged { output.add(.realizeInstances, ["start": .int(1), "count": .int(2)]) }
                output.add(.realizeInstances)
                let result = try output.run()
                let layer = try XCTUnwrap(result.held?.mesh?.layers["Level"])
                XCTAssertEqual(result.mesh.vertexCount, 32)
                let expected = result.mesh.vertices.map { v -> Double in
                    v.position.x < -4.5 ? 0 : (v.position.x < 0 ? 1 : 5.25)
                }
                XCTAssertEqual(layer.column, .floats(expected))
            }
        }
    }

    func testJoiningLayersChoosesTypeAndDomainIndependently() throws {
        let cube = MeshHandle.cube(), other = MeshHandle.cube()
        let vector = NodeValue.vec3([0.25, 0.5, 0.75])
        let color = NodeValue.color([0.875, 0.25, 0.5, 0.625])
        let opaque = NodeValue.color([0.25, 0.5, 0.75, 1])
        // The more precise type and the more detailed domain may come from opposite inputs.
        let inputs: [(NodeValue, NodeValue, NodeValue, NodeValue)] = [
            (.bool(true), .int(7), .int(1), .int(7)),
            (.bool(false), .float(0.25), .float(0), .float(0.25)),
            (.int(-2), .float(5.25), .float(-2), .float(5.25)),
            (.float(5.25), .int(-2), .float(5.25), .float(-2)),
            (.int(-2), .int(7), .int(-2), .int(7)),
            (.bool(true), .bool(false), .bool(true), .bool(false)),
            (.bool(true), vector, .vec3(.one), vector),
            (.bool(false), color, .color([0, 0, 0, 1]), color),
            (.float(0.125), vector, .vec3([0.125, 0.125, 0.125]), vector),
            (.float(-0.25), color, .color([-0.25, -0.25, -0.25, 1]), color),
            (.int(3), vector, .vec3([3, 3, 3]), vector),
            (.int(3), color, .color([3, 3, 3, 1]), color),
            (vector, color, opaque, color),
            (color, vector, color, opaque),
            (vector, .vec3([-0.5, 2, 4]), vector, .vec3([-0.5, 2, 4])),
            (color, opaque, color, opaque)
        ]
        for (face, vertex, expectedFace, expectedVertex) in inputs {
            let a = StoredMeshValues(mesh: cube, layers: ["Tag": .init(domain: .face, column: .uniform(face))])
            let b = StoredMeshValues(mesh: other, layers: ["Tag": .init(domain: .vertex, column: .uniform(vertex))])
            // An instance tag should give the same result as a tag on all its vertices.
            for part in [(other, b, [:]), (other, nil, ["Tag": vertex])] as [StoredValueFlow.Part] {
                for reverse in [false, true] {
                    let parts: [StoredValueFlow.Part] = [(cube, a, [:]), part]
                    let values = try StoredValueFlow.combine(reverse ? parts.reversed() : parts)
                    let layer = try XCTUnwrap(values["Tag"])
                    XCTAssertEqual(layer.domain, .vertex)
                    let expected = (reverse ? [expectedVertex, expectedFace] : [expectedFace, expectedVertex])
                        .flatMap { Array(repeating: $0, count: 8) }
                    let count = try XCTUnwrap(layer.column.count)
                    XCTAssertEqual((0..<count).map { layer.column[$0] }, expected)
                }
            }
        }
    }

    func testTypedReadDoesNotPromoteAnUnjoinedLayer() throws {
        for (value, requested) in [(NodeValue.float(0.25), GeometryFieldType.vec3),
                                   (.int(3), .color), (.vec3([0.25, 0.5, 0.75]), .color),
                                   (.color([0.875, 0.25, 0.5, 0.625]), .vec3)] {
            var chain = Chain()
            chain.add(.primitiveCube)
            chain.add(.storeValue, ["name": .string("Tag")],
                      .init(nodes: [.init("tag", .constant, value: value)], outputs: ["value": "tag"]))
            chain.add(.storeValue, ["name": .string("Copy")],
                      .init(nodes: [.stored("read", "Tag", requested)], outputs: ["value": "read"]))
            XCTAssertThrowsError(try chain.run()) { error in
                XCTAssertTrue("\(error)".contains("Tag") && "\(error)".contains("on Stored Value"), "\(error)")
            }
        }
    }

    func testMixedInstanceTintKeepsVectorAndAuthoredAlpha() throws {
        let vector = SIMD3<Double>(0.25, 0.5, 0.75)
        let color = SIMD4<Double>(0.875, 0.25, 0.5, 0.625)
        for reverse in [false, true] {
            var chain = Chain()
            let cube = chain.add(.primitiveCube, ["size": .float(1)])
            let line = chain.add(.curveLine, ["end": .vec3([3, 0, 0])], from: [])
            let sites = chain.add(.curveToPoints, ["count": .int(2)], from: [(line, "Curve", "Curve")])
            let pair = chain.add(.instanceOnPoints, ["alignNormal": .bool(false)],
                                 from: [(sites, "Points", "Points"), (cube, "Geometry", "Instance")])
            func store(_ x: Double, _ value: NodeValue) -> NodeID {
                chain.add(.transform, ["translation": .vec3([x, 0, 0])], from: [(pair, "Geometry", "Geometry")])
                return chain.add(.storeValue, ["name": .string("Tint"), "on": .string("instance")],
                                 .init(nodes: [.init("tag", .constant, value: value)], outputs: ["value": "tag"]))
            }
            let left = store(-6, .vec3(vector)), right = store(6, .color(color))
            chain.add(.joinGeometry, from: [(reverse ? right : left, "Geometry", "GeometryA"),
                                           (reverse ? left : right, "Geometry", "GeometryB")])
            let joined = try chain.run()
            let opaque = SIMD4(vector, 1)
            XCTAssertEqual(joined.held?.rows.layers["Tint"]?.column,
                           .colors(reverse ? [color, color, opaque, opaque] : [opaque, opaque, color, color]))
            chain.add(.realizeInstances, ["start": .int(1), "count": .int(2)])
            chain.add(.realizeInstances)
            let result = try chain.run()
            let expected = result.mesh.vertices.map { $0.position.x < 0 ? opaque : color }
            XCTAssertEqual(expected.count, 32)
            XCTAssertEqual(result.held?.mesh?.layers["Tint"]?.column, .colors(expected))
        }
    }

    func testWideningSparseNumericZerosKeepsThemDistinctFromMissingColors() throws {
        let tint = SIMD4<Double>(0.25, 0.5, 0.75, 0.625)
        for reverse in [false, true] {
            for explicit in [false, true] {
                var chain = Chain()
                let cube = chain.add(.primitiveCube, ["size": .float(1)])
                let line = chain.add(.curveLine, ["end": .vec3([3, 0, 0])], from: [])
                let sites = chain.add(.curveToPoints, ["count": .int(2)], from: [(line, "Curve", "Curve")])
                let pair = chain.add(.instanceOnPoints, ["alignNormal": .bool(false)],
                                     from: [(sites, "Points", "Points"), (cube, "Geometry", "Instance")])
                func side(_ x: Double, _ value: NodeValue? = nil) -> NodeID {
                    let moved = chain.add(.transform, ["translation": .vec3([x, 0, 0])], from: [(pair, "Geometry", "Geometry")])
                    guard let value else { return moved }
                    return chain.add(.storeValue, ["name": .string("Coat"), "on": .string("instance")],
                                     .init(nodes: [.init("v", .constant, value: value)], outputs: ["value": "v"]))
                }
                func join(_ a: NodeID, _ b: NodeID) -> NodeID {
                    chain.add(.joinGeometry, from: [(a, "Geometry", "GeometryA"), (b, "Geometry", "GeometryB")])
                }
                // Both blank pairs reuse the same IDs. One is missing a number
                // before widening, the other is missing a color from the start.
                let numbers = join(side(-6, explicit ? .float(0) : nil), side(-12, .float(2)))
                let colors = join(side(9), side(3, .color(tint)))
                _ = join(reverse ? colors : numbers, reverse ? numbers : colors)
                func expected(_ x: Double) -> SIMD4<Double> {
                    if x < -7 { return [2, 2, 2, 1] }
                    if x < 0 { return [0, 0, 0, 1] }
                    return x < 7 ? tint : .zero
                }

                let joined = try chain.run()
                let layer = try XCTUnwrap(joined.held?.rows.layers["Coat"])
                XCTAssertEqual(layer.rows.ids.count, explicit ? 6 : 4)
                for item in joined.instanceSets.flatMap(\.placements) {
                    XCTAssertEqual(layer.value(item.stableID), .color(expected(Double(item.localMatrix.columns.3.x))))
                }
                chain.add(.realizeInstances, ["count": .int(4)])
                chain.add(.realizeInstances)
                let all = try chain.run()
                XCTAssertEqual(all.mesh.vertexCount, 64)
                XCTAssertEqual(all.held?.mesh?.layers["Coat"]?.column, .colors(all.mesh.vertices.map { expected($0.position.x) }))
            }
        }
    }

    func testWidenedZerosShareSparseMembershipAcrossRepeatedBranches() throws {
        var chain = Chain()
        let cube = chain.add(.primitiveCube)
        let line = chain.add(.curveLine, ["end": .vec3([4095, 0, 0])], from: [])
        func row(_ count: Int) -> NodeID {
            let sites = chain.add(.curveToPoints, ["count": .int(count)], from: [(line, "Curve", "Curve")])
            return chain.add(.instanceOnPoints, ["alignNormal": .bool(false)],
                             from: [(sites, "Points", "Points"), (cube, "Geometry", "Instance")])
        }
        let names = (0..<8).map { "Tint\($0)" }
        func tagged(_ value: NodeValue) -> NodeID {
            var id = row(1)
            for name in names {
                id = chain.add(.storeValue, ["name": .string(name), "on": .string("instance")],
                               .init(nodes: [.init("v", .constant, value: value)], outputs: ["value": "v"]))
            }
            return id
        }
        func join(_ a: NodeID, _ b: NodeID) -> NodeID {
            chain.add(.joinGeometry, from: [(a, "Geometry", "GeometryA"), (b, "Geometry", "GeometryB")])
        }
        let sparse = join(row(4096), tagged(.vec3([2, -1, 0.5])))
        let widened = join(sparse, tagged(.color([0.25, 0.5, 0.75, 0.625])))
        _ = join(widened, widened)
        let result = try chain.run()
        let ids = result.instanceSets.flatMap { $0.placements.map(\.stableID) }
        XCTAssertEqual(Set(ids).count, 8196)
        let layers = try XCTUnwrap(result.held?.rows.layers)
        let coverage = try XCTUnwrap(layers[names[0]]?.opaqueZeroRows)
        for name in names {
            let layer = try XCTUnwrap(layers[name])
            XCTAssertTrue(layer.opaqueZeroRows === coverage)
            XCTAssertEqual(layer.rows.ids.count, 4)
            XCTAssertEqual(layer.column.count, 4)
            for (index, id) in ids.enumerated() {
                let expected: SIMD4<Double> = switch index % 4098 {
                case 4096: [2, -1, 0.5, 1]
                case 4097: [0.25, 0.5, 0.75, 0.625]
                default: [0, 0, 0, 1]
                }
                XCTAssertEqual(layer.value(id), .color(expected))
            }
        }
    }

    func testSparseOuterSelectionKeepsNestedSlotsAndOriginalPointIndices() throws {
        let index = GeometryFieldProgram(nodes: [.init("i", .index)], outputs: ["value": "i"])
        let sparse = GeometryFieldProgram(nodes: [
            .init("i", .index), .init("step", .constant, value: .int(512)), .init("one", .constant, value: .int(1)),
            .init("r", .modulo, inputs: ["a": "i", "b": "step"]), .init("take", .lessThan, inputs: ["a": "r", "b": "one"])
        ], outputs: ["selection": "take"])
        let none = GeometryFieldProgram(nodes: [.init("off", .constant, value: .bool(false))], outputs: ["selection": "off"])
        for direct in [false, true] {
            var chain = Chain()
            func points(_ count: Int, _ end: SIMD3<Double>) -> NodeID {
                let line = chain.add(.curveLine, ["end": .vec3(end)], from: [])
                return chain.add(.curveToPoints, ["count": .int(count)], from: [(line, "Curve", "Curve")])
            }
            let cube = chain.add(.primitiveCube, ["size": .float(1)])
            let sites = points(513, [1024, 0, 0])
            chain.add(.instanceOnPoints, ["alignNormal": .bool(false)],
                      from: [(sites, "Points", "Points"), (cube, "Geometry", "Instance")])
            var source = chain.add(.storeValue, ["name": .string("Slot"), "on": .string("instance")], index)
            if direct {
                let box = chain.add(.transform, ["translation": .vec3([-2, 0, 0])], from: [(cube, "Geometry", "Geometry")])
                source = chain.add(.joinGeometry, from: [(box, "Geometry", "GeometryA"), (source, "Geometry", "GeometryB")])
            }
            let rows = points(1025, [0, 4096, 0])
            let bank = chain.add(.storeOnPoints, ["name": .string("Bank")], index, from: [(rows, "Points", "Points")])
            for (field, selected) in [(sparse, 3), (none, 0)] {
                var graph = chain
                graph.add(.instanceOnPoints, ["alignNormal": .bool(false)], field,
                          from: [(bank, "Points", "Points"), (source, "Geometry", "Instance")])
                let result = try graph.run()
                let copies = result.instanceSets.flatMap(\.placements)
                XCTAssertEqual(copies.count, selected * (direct ? 514 : 513))
                let tags = try XCTUnwrap(result.held?.rows.layers)
                let banks = try XCTUnwrap(tags["Bank"]), slots = try XCTUnwrap(tags["Slot"])
                XCTAssertEqual(banks.column.count, copies.count)
                XCTAssertEqual(slots.column.count, copies.count)
                XCTAssertEqual(slots.column.type, .int)
                XCTAssertEqual(Set(banks.rows.ids), Set(copies.map(\.stableID)))
                for copy in copies {
                    let p = copy.localMatrix.columns.3
                    XCTAssertTrue([0, 2048, 4096].contains(p.y))
                    XCTAssertEqual(banks.value(copy.stableID), .int(Int(p.y) / 4))
                    XCTAssertEqual(slots.value(copy.stableID), .int(max(0, Int(p.x) / 2)))
                }
            }
        }
    }

    func testEmptyCopyBranchDoesNotSupplyNamesOrMaskOuterValues() throws {
        let color = SIMD4<Double>(1.25, 0.125, 0.75, 0.375)
        for reverse in [false, true] {
            var chain = Chain()
            func sites(_ end: Double) -> NodeID {
                let line = chain.add(.curveLine, ["end": .vec3([end, 0, 0])], from: [])
                return chain.add(.curveToPoints, ["count": .int(2)], from: [(line, "Curve", "Curve")])
            }
            let cube = chain.add(.primitiveCube, ["size": .float(1)])
            let points = sites(3)
            let tinted = chain.add(.storeOnPoints, ["name": .string("Tag")],
                                   .init(nodes: [.init("c", .constant, value: .color(color))], outputs: ["value": "c"]),
                                   from: [(points, "Points", "Points")])
            let empty = chain.add(.instanceOnPoints, ["alignNormal": .bool(false)],
                                  .init(nodes: [.init("off", .constant, value: .bool(false))], outputs: ["selection": "off"]),
                                  from: [(tinted, "Points", "Points"), (cube, "Geometry", "Instance")])
            let preview = try chain.run()
            XCTAssertTrue(preview.instanceSets.isEmpty)
            XCTAssertEqual(preview.held?.rows.layers["Tag"]?.column, .colors([]))

            let pair = chain.add(.instanceOnPoints, ["alignNormal": .bool(false)],
                                 from: [(points, "Points", "Points"), (cube, "Geometry", "Instance")])
            let join = chain.add(.joinGeometry, from: [(reverse ? pair : empty, "Geometry", "GeometryA"),
                                                        (reverse ? empty : pair, "Geometry", "GeometryB")])
            let joined = try chain.run()
            XCTAssertEqual(joined.instanceSets.flatMap(\.placements).count, 2)
            XCTAssertNil(joined.held?.rows.layers["Tag"])
            var plain = chain
            plain.add(.realizeInstances)
            XCTAssertNil(try plain.run().held?.mesh?.layers["Tag"])

            let rows = sites(24)
            let outer = chain.add(.storeOnPoints, ["name": .string("Tag"), "value": .float(-5.625)],
                                  from: [(rows, "Points", "Points")])
            chain.add(.instanceOnPoints, ["alignNormal": .bool(false)],
                      from: [(outer, "Points", "Points"), (join, "Geometry", "Instance")])
            chain.add(.realizeInstances, ["depth": .int(1)])
            chain.add(.realizeInstances)
            let full = try chain.run()
            XCTAssertEqual(full.mesh.vertexCount, 32)
            XCTAssertEqual(full.held?.mesh?.layers["Tag"]?.column, .floats(Array(repeating: -5.625, count: 32)))
        }
    }

    func testNestedCopiesWidenSharedNamesAndKeepOuterValuesOnDirectMesh() throws {
        var chain = Chain()
        func points(_ end: Double) -> NodeID {
            let line = chain.add(.curveLine, ["end": .vec3([end, 0, 0])], from: [])
            return chain.add(.curveToPoints, ["count": .int(2)], from: [(line, "Curve", "Curve")])
        }
        func constant(_ value: NodeValue) -> GeometryFieldProgram {
            .init(nodes: [.init("v", .constant, value: value)], outputs: ["value": "v"])
        }
        let cube = chain.add(.primitiveCube, ["size": .float(1)])
        let sites = points(3)
        chain.add(.instanceOnPoints, ["alignNormal": .bool(false)],
                  from: [(sites, "Points", "Points"), (cube, "Geometry", "Instance")])
        chain.add(.storeValue, ["name": .string("Level"), "on": .string("instance")],
                  .init(nodes: [.init("i", .index)], outputs: ["value": "i"]))
        let vector = SIMD3<Double>(0.25, 0.5, 0.75)
        let tint = SIMD4<Double>(0.875, 0.25, 0.5, 0.625)
        chain.add(.storeValue, ["name": .string("Axis"), "on": .string("instance")], constant(.vec3(vector)))
        chain.add(.storeValue, ["name": .string("Coat"), "on": .string("instance")], constant(.vec3(vector)))
        let pair = chain.add(.storeValue, ["name": .string("InnerOnly"), "on": .string("instance")], constant(.color(tint)))
        let direct = chain.add(.transform, ["translation": .vec3([-6, 0, 0])], from: [(cube, "Geometry", "Geometry")])
        let join = chain.add(.joinGeometry, from: [(pair, "Geometry", "GeometryA"), (direct, "Geometry", "GeometryB")])
        var rows = points(24)
        for (name, value) in [("Level", NodeValue.float(5.25)), ("Axis", .float(2.5)), ("Coat", .color(tint))] {
            rows = chain.add(.storeOnPoints, ["name": .string(name)], constant(value), from: [(rows, "Points", "Points")])
        }
        chain.add(.instanceOnPoints, ["alignNormal": .bool(false)],
                  from: [(rows, "Points", "Points"), (join, "Geometry", "Instance")])
        let copies = try chain.run()
        let tags = try XCTUnwrap(copies.held?.rows.layers)
        XCTAssertEqual(tags["Level"]?.column.type, .float)
        XCTAssertEqual(tags["Coat"]?.column.type, .color)
        var partial = chain
        partial.add(.realizeInstances, ["depth": .int(1)])
        let first = try partial.run()
        XCTAssertEqual(first.mesh.vertexCount, 16)
        XCTAssertEqual(first.instanceSets.flatMap(\.placements).count, 4)
        XCTAssertEqual(first.held?.mesh?.layers["Level"]?.column, .floats(Array(repeating: 5.25, count: 16)))
        XCTAssertEqual(first.held?.mesh?.layers["Axis"]?.column, .vectors(Array(repeating: SIMD3(repeating: 2.5), count: 16)))
        XCTAssertEqual(first.held?.mesh?.layers["Coat"]?.column, .colors(Array(repeating: tint, count: 16)))
        XCTAssertEqual(first.held?.mesh?.layers["InnerOnly"]?.column, .colors(Array(repeating: .zero, count: 16)))
        for var graph in [chain, partial] {
            graph.add(.realizeInstances)
            let all = try graph.run()
            let x = all.mesh.vertices.map { $0.position.x - ($0.position.x > 12 ? 24 : 0) }
            XCTAssertEqual(x.count, 48)
            let layers = try XCTUnwrap(all.held?.mesh?.layers)
            XCTAssertEqual(layers["Level"]?.column, .floats(x.map { $0 < -3 ? 5.25 : ($0 < 1.5 ? 0 : 1) }))
            XCTAssertEqual(layers["Axis"]?.column, .vectors(x.map { $0 < -3 ? SIMD3(repeating: 2.5) : vector }))
            XCTAssertEqual(layers["Coat"]?.column, .colors(x.map { $0 < -3 ? tint : SIMD4(vector, 1) }))
            XCTAssertEqual(layers["InnerOnly"]?.column, .colors(x.map { $0 < -3 ? .zero : tint }))
        }
    }

    func testRejoiningPartlyRealizedSiblingsOnlyUsesLiveRows() throws {
        for reverse in [false, true] {
            var chain = Chain()
            let cube = chain.add(.primitiveCube, ["size": .float(1)])
            let line = chain.add(.curveLine, ["end": .vec3([6, 0, 0])], from: [])
            let sites = chain.add(.curveToPoints, ["count": .int(3)], from: [(line, "Curve", "Curve")])
            let row = chain.add(.instanceOnPoints, ["alignNormal": .bool(false)],
                                from: [(sites, "Points", "Points"), (cube, "Geometry", "Instance")])
            chain.add(.transform, ["translation": .vec3([-12, 0, 0])])
            chain.add(.storeValue, ["name": .string("Side"), "on": .string("instance"), "value": .float(-1)])
            chain.add(.storeValue, ["name": .string("Slot"), "on": .string("instance")],
                      .init(nodes: [.init("i", .index)], outputs: ["value": "i"]))
            let tint = SIMD4(0.25, 0.5, 0.75, 0.625)
            chain.add(.storeValue, ["name": .string("Tint"), "on": .string("instance")],
                      .init(nodes: [.init("c", .constant, value: .color(tint))], outputs: ["value": "c"]))
            // The left branch consumes the middle ID. The right still needs it.
            chain.add(.realizeInstances, ["start": .int(1), "count": .int(1)])
            let left = chain.add(.translateInstances, ["translation": .vec3([0, 1, 0]), "local": .bool(false)])
            chain.add(.transform, ["translation": .vec3([6, 0, 0])], from: [(row, "Geometry", "Geometry")])
            let right = chain.add(.storeValue, ["name": .string("Side"), "on": .string("instance"), "value": .float(1)])
            chain.add(.joinGeometry, from: [(reverse ? right : left, "Geometry", "GeometryA"),
                                            (reverse ? left : right, "Geometry", "GeometryB")])
            let joined = try chain.run()
            let placements = joined.instanceSets.flatMap(\.placements)
            XCTAssertEqual(placements.count, 5)
            for item in placements {
                let isLeft = item.localMatrix.columns.3.x < 0
                XCTAssertEqual(joined.held?.rows.layers["Side"]?.value(item.stableID), .float(isLeft ? -1 : 1))
                XCTAssertEqual(joined.held?.rows.layers["Tint"]?.value(item.stableID), .color(isLeft ? tint : .zero))
            }

            chain.add(.realizeInstances)
            let all = try chain.run()
            let layers = try XCTUnwrap(all.held?.mesh?.layers)
            let positions = all.mesh.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }
            var expected = Set<SIMD3<Double>>()
            for center in [SIMD3<Double>(-12, 1, 0), [-9, 0, 0], [-6, 1, 0], [6, 0, 0], [9, 0, 0], [12, 0, 0]] {
                for i in 0..<8 {
                    let offset = SIMD3<Double>(i & 1 == 0 ? -0.5 : 0.5, i & 2 == 0 ? -0.5 : 0.5, i & 4 == 0 ? -0.5 : 0.5)
                    expected.insert(center + offset)
                }
            }
            XCTAssertEqual(positions.count, 48)
            XCTAssertEqual(Set(positions), expected)
            let x = positions.map(\.x)
            XCTAssertEqual(layers["Slot"]?.column, .ints(x.map { $0 < 0 ? Int((($0 + 12) / 3).rounded()) : 0 }))
            XCTAssertEqual(layers["Side"]?.column, .floats(x.map { $0 < 0 ? -1 : 1 }))
            XCTAssertEqual(layers["Tint"]?.column, .colors(x.map { $0 < 0 ? tint : .zero }))
        }
    }

    private func boxGroup() -> GeometryNodeGroup {
        let box = GeometryNode.fresh(.primitiveCube)
        var out = GeometryNode(name: "Out", kind: .groupOutput)
        out.ports = [.init(id: "out", name: "Out", type: .geometry)]
        return GeometryNodeGroup(name: "Box", nodes: [box, out], links: [
            .init(fromNodeID: box.id, fromSocket: "Geometry", toNodeID: out.id, toSocket: "out")
        ])
    }

    func testFacePlacementsKeepMappedValuesAndSparseDefaultsThroughNesting() throws {
        let leftTint = SIMD4<Double>(0.2, 0.4, 0.6, 0.25), rightTint = SIMD4<Double>(0.4, 0.2, 0.8, 0.75)
        let faceTint = SIMD4<Double>(0.8, 0.6, 0.4, 0.5)
        func constant(_ value: NodeValue) -> GeometryFieldProgram {
            .init(nodes: [.init("v", .constant, value: value)], outputs: ["value": "v"])
        }
        for reverse in [false, true] {
            for dense in [false, true] {
                var chain = Chain()
                func points(_ end: Double) -> NodeID {
                    let line = chain.add(.curveLine, ["end": .vec3([end, 0, 0])], from: [])
                    return chain.add(.curveToPoints, ["count": .int(2)], from: [(line, "Curve", "Curve")])
                }
                let cube = chain.add(.primitiveCube, ["size": .float(1)])
                let sites = points(3)
                let pair = chain.add(.instanceOnPoints, ["alignNormal": .bool(false)],
                                     from: [(sites, "Points", "Points"), (cube, "Geometry", "Instance")])
                func side(_ offset: Double, tint: SIMD4<Double>?) -> NodeID {
                    let moved = chain.add(.transform, ["translation": .vec3([offset, 0, 0])], from: [(pair, "Geometry", "Geometry")])
                    guard let tint else { return moved }
                    chain.add(.storeValue, ["name": .string("Level"), "on": .string("instance")],
                              .init(nodes: [.init("i", .index)], outputs: ["value": "i"]))
                    chain.add(.storeValue, ["name": .string("Coat"), "on": .string("instance")], constant(.vec3([2, -1, 0.5])))
                    return chain.add(.storeValue, ["name": .string("Tint"), "on": .string("instance")], constant(.color(tint)))
                }
                let left = side(-12, tint: leftTint), right = side(9, tint: dense ? rightTint : nil)
                let row = chain.add(.joinGeometry, from: [(reverse ? right : left, "Geometry", "GeometryA"),
                                                         (reverse ? left : right, "Geometry", "GeometryB")])
                chain.add(.primitiveGrid, ["segX": .int(1), "segZ": .int(1)], from: [])
                chain.add(.storeValue, ["name": .string("Level"), "on": .string("face"), "value": .float(5.625)])
                chain.add(.storeValue, ["name": .string("Coat"), "on": .string("face")], constant(.color(faceTint)))
                let grid = chain.add(.storeValue, ["name": .string("Tint"), "on": .string("face")], constant(.color(faceTint)))
                let joined = chain.add(.joinGeometry, from: [(row, "Geometry", "GeometryA"), (grid, "Geometry", "GeometryB")])
                let group = boxGroup()
                var part = GeometryNode(name: group.name, kind: .group, group: group.id)
                part.each = .init(.face, placed: true)
                chain.nodes.append(part)
                chain.links.append(.init(fromNodeID: joined, fromSocket: "Geometry", toNodeID: part.id, toSocket: "Parts"))

                // Realize the original four first. Only the mapped face remains,
                // with an explicit row outside the original joined IDs.
                var staged = chain
                staged.add(.realizeInstances, ["count": .int(4)], from: [(part.id, "out", "Geometry")])
                let partial = try staged.run(groups: [group])
                let remaining = partial.instanceSets.flatMap(\.placements)
                XCTAssertEqual(remaining.count, 1)
                for item in remaining {
                    XCTAssertEqual(partial.held?.rows.layers["Level"]?.value(item.stableID), .float(5.625))
                    XCTAssertEqual(partial.held?.rows.layers["Tint"]?.value(item.stableID), .color(faceTint))
                }
                staged.add(.realizeInstances)
                let finished = try staged.run(groups: [group])
                XCTAssertEqual(finished.held?.rows.layers["Level"]?.rows.ids, [])
                XCTAssertEqual(finished.held?.rows.layers["Tint"]?.rows.ids, [])

                // Conflicting outer values must not leak onto the untagged pair.
                let banks = points(36)
                let levels = chain.add(.storeOnPoints, ["name": .string("Level"), "value": .float(99.5)], from: [(banks, "Points", "Points")])
                let tints = chain.add(.storeOnPoints, ["name": .string("Tint")], constant(.color(.one)), from: [(levels, "Points", "Points")])
                chain.add(.instanceOnPoints, ["alignNormal": .bool(false)], from: [(tints, "Points", "Points"), (part.id, "out", "Instance")])
                chain.add(.realizeInstances, ["start": .int(1), "count": .int(5)])
                chain.add(.realizeInstances)
                let output = try chain.run(groups: [group])
                let x = output.mesh.vertices.map { $0.position.x > 18 ? $0.position.x - 36 : $0.position.x }
                XCTAssertEqual(x.count, 80)
                let layers = try XCTUnwrap(output.held?.mesh?.layers)
                let levelsByX: [Double] = x.map { x in
                    if x < -6 { return x < -10.5 ? 0 : 1 }
                    if x > 6 { return dense && x > 10.5 ? 1 : 0 }
                    return 5.625
                }
                XCTAssertEqual(layers["Level"]?.column, .floats(levelsByX))
                let coats: [SIMD4<Double>] = x.map { x in
                    if abs(x) < 6 { return faceTint }
                    return x < 0 || dense ? [2, -1, 0.5, 1] : [0, 0, 0, 1]
                }
                XCTAssertEqual(layers["Coat"]?.column, .colors(coats))
                XCTAssertEqual(layers["Tint"]?.column, .colors(x.map { $0 < -6 ? leftTint : $0 > 6 ? (dense ? rightTint : .zero) : faceTint }))
            }
        }
    }

    func testRejoiningAfterReplacingDeletedCopiesWithUntaggedFacePlacements() throws {
        let group = boxGroup()
        for faces in [1, 2] {
            for reverse in [false, true] {
                var chain = Chain()
                let cube = chain.add(.primitiveCube, ["size": .float(1)])
                let line = chain.add(.curveLine, ["end": .vec3([6, 0, 0])], from: [])
                let sites = chain.add(.curveToPoints, ["count": .int(3)], from: [(line, "Curve", "Curve")])
                let inputs = [(sites, "Points", "Points"), (cube, "Geometry", "Instance")]
                let row = chain.add(.instanceOnPoints, ["alignNormal": .bool(false)], from: inputs)
                chain.add(.transform, ["translation": .vec3([-12, 0, 0])])
                let tagged = chain.add(.storeValue, ["name": .string("Slot"), "on": .string("instance")],
                                       .init(nodes: [.init("i", .index)], outputs: ["value": "i"]))
                let plain = chain.add(.instanceOnPoints, ["alignNormal": .bool(false)], from: inputs)
                let mixed = chain.add(.joinGeometry, from: [(tagged, "Geometry", "GeometryA"), (plain, "Geometry", "GeometryB")])
                let grid = chain.add(.primitiveGrid, ["segX": .int(faces), "segZ": .int(1)], from: [])
                chain.add(.joinGeometry, from: [(mixed, "Geometry", "GeometryA"), (grid, "Geometry", "GeometryB")])
                let deleted = chain.add(.deleteGeometry, ["domain": .string("instance")], .init(nodes: [
                    .init("i", .index), .init("one", .constant, value: .int(1)), .init("pick", .equal, inputs: ["a": "i", "b": "one"])
                ], outputs: ["selection": "pick"]))

                // Every Face adds untagged copies, masking the loss of the middle ID in the row count.
                var part = GeometryNode(name: group.name, kind: .group, group: group.id)
                part.each = .init(.face, placed: true)
                chain.nodes.append(part)
                chain.links.append(.init(fromNodeID: deleted, fromSocket: "Geometry", toNodeID: part.id, toSocket: "Parts"))
                let right = chain.add(.transform, ["translation": .vec3([12, 0, 0])], from: [(row, "Geometry", "Geometry")])
                chain.add(.joinGeometry, from: [(part.id, "out", reverse ? "GeometryB" : "GeometryA"),
                                               (right, "Geometry", reverse ? "GeometryA" : "GeometryB")])
                chain.add(.realizeInstances)
                let output = try chain.run(groups: [group])
                let x = output.mesh.vertices.map { $0.position.x }
                XCTAssertEqual(x.count, (8 + faces) * 8)
                // Slot 1 was deleted. Only the cube centered at -6 has a nonzero tag.
                XCTAssertEqual(x.filter { abs($0 + 6) < 1 }.count, 8)
                XCTAssertEqual(output.held?.mesh?.layers["Slot"]?.column, .ints(x.map { abs($0 + 6) < 1 ? 2 : 0 }))
            }
        }
    }

    func testMissingInstanceValuesStayZeroThroughNestedAndPartialRealization() throws {
        for reverse in [false, true] {
            for disjoint in [false, true] {
                var chain = Chain()
                func points(_ end: Double) -> NodeID {
                    let line = chain.add(.curveLine, ["end": .vec3([end, 0, 0])], from: [])
                    return chain.add(.curveToPoints, ["count": .int(2)], from: [(line, "Curve", "Curve")])
                }
                let cube = chain.add(.primitiveCube, ["size": .float(1)])
                let sites = points(3)
                let pair = chain.add(.instanceOnPoints, ["alignNormal": .bool(false)],
                                     from: [(sites, "Points", "Points"), (cube, "Geometry", "Instance")])
                chain.add(.transform, ["translation": .vec3([-6, 0, 0])], from: [(pair, "Geometry", "Geometry")])
                chain.add(.storeValue, ["name": .string("Left"), "on": .string("instance"), "value": .float(2)])
                let tint = SIMD4(0.25, 0.5, 0.75, 0.625)
                let left = chain.add(.storeValue, ["name": .string("Tint"), "on": .string("instance")],
                                     .init(nodes: [.init("c", .constant, value: .color(tint))], outputs: ["value": "c"]))
                var right = chain.add(.transform, ["translation": .vec3([6, 0, 0])], from: [(pair, "Geometry", "Geometry")])
                if disjoint {
                    right = chain.add(.storeValue, ["name": .string("Right"), "on": .string("instance"), "value": .float(5)])
                }
                let join = chain.add(.joinGeometry, from: [(reverse ? left : right, "Geometry", "GeometryB"),
                                                          (reverse ? right : left, "Geometry", "GeometryA")])
                var preview = chain
                preview.add(.groupOutput)
                let graph = GeometryNodeGraph(nodes: preview.nodes, links: preview.links, formatVersion: 2)
                let values = try GeometrySpreadsheet.inspect(graph: graph, input: .cube(), nodeID: join, domain: .instance).rows.map(\.values)
                XCTAssertEqual(values.count, 4)
                for row in values {
                    let isLeft = try XCTUnwrap(row["position"]?.vec3Value).x < 0
                    XCTAssertEqual(row["stored.Left"]?.floatValue, isLeft ? 2 : 0)
                    XCTAssertEqual(row["stored.Tint"]?.colorValue, isLeft ? tint : .zero)
                    if disjoint { XCTAssertEqual(row["stored.Right"]?.floatValue, isLeft ? 0 : 5) }
                    else { XCTAssertNil(row["stored.Right"]) }
                }

                // Realize just the right branch. Left exists on the joined
                // component even when none of the chosen copies authored it.
                var partial = chain
                partial.add(.realizeInstances, ["start": .int(reverse ? 0 : 2), "count": .int(2)])
                let split = try partial.run()
                XCTAssertEqual(split.mesh.vertexCount, 16)
                XCTAssertEqual(split.instanceSets.flatMap(\.placements).count, 2)
                if disjoint {
                    let right = try XCTUnwrap(split.held?.rows.layers["Right"])
                    XCTAssertTrue(right.rows.ids.isEmpty)
                    XCTAssertEqual(right.joinedRows?.ids, split.instanceSets.flatMap { $0.placements.map(\.stableID) })
                    for item in split.instanceSets.flatMap(\.placements) {
                        XCTAssertEqual(right.value(item.stableID), .float(0))
                    }
                }
                let blank = split.held?.mesh?.layers["Left"]
                XCTAssertEqual(blank?.domain, .vertex)
                XCTAssertEqual(blank?.column, .floats(Array(repeating: 0, count: 16)))
                XCTAssertEqual(split.held?.mesh?.layers["Tint"]?.column, .colors(Array(repeating: .zero, count: 16)))

                // The outer points provide conflicting values and a new name.
                // Only the new name can be inherited through the inner join.
                var rows = points(24)
                for (name, value) in [("Left", 99.5), ("Right", 44.5), ("Bank", 30.0)] {
                    rows = chain.add(.storeOnPoints, ["name": .string(name), "value": .float(value)],
                                     from: [(rows, "Points", "Points")])
                }
                chain.add(.instanceOnPoints, ["alignNormal": .bool(false)],
                          from: [(rows, "Points", "Points"), (join, "Geometry", "Instance")])
                chain.add(.realizeInstances, ["depth": .int(1)])
                chain.add(.realizeInstances)
                let nested = try chain.run()
                XCTAssertEqual(nested.mesh.vertexCount, 64)
                let layers = try XCTUnwrap(nested.held?.mesh?.layers)
                for (i, vertex) in nested.mesh.vertices.enumerated() {
                    let x = vertex.position.x
                    let isLeft = x < 0 || (x > 15 && x < 24)
                    XCTAssertEqual(layers["Left"]?.column[i].floatValue, isLeft ? 2 : 0)
                    XCTAssertEqual(layers["Tint"]?.column[i].colorValue, isLeft ? tint : .zero)
                    XCTAssertEqual(layers["Right"]?.column[i].floatValue, disjoint ? (isLeft ? 0 : 5) : 44.5)
                    XCTAssertEqual(layers["Bank"]?.column[i].floatValue, 30)
                }
            }
        }
    }

    func testJoinedShapesKeepTheirOwnValues() throws {
        var chain = Chain()
        let a = chain.add(.primitiveCube), one = chain.add(.storeValue, ["name": .string("Kind"), "value": .float(1)])
        let b = chain.add(.primitiveCube, from: []), two = chain.add(.storeValue, ["name": .string("Kind"), "value": .float(2)], from: [(b, "Geometry", "Geometry")])
        XCTAssertNotEqual(a, b)
        chain.add(.joinGeometry, from: [(one, "Geometry", "GeometryA"), (two, "Geometry", "GeometryB")])
        chain.add(.deleteGeometry, ["domain": .string("face")], above(1.5, "Kind"))
        XCTAssertEqual(try chain.run().mesh.faceCount, 6)
    }

    /// Stores the place along the curve, from 0 to 1.
    private let along = GeometryFieldProgram(nodes: [.init("t", .curveParameter)], outputs: ["value": "t"])

    private func sheet(_ chain: Chain, _ node: GeometryNode, _ domain: GeometryFieldDomain) throws -> [[String: NodeValue]] {
        var chain = chain
        chain.add(.groupOutput, from: [])
        let graph = GeometryNodeGraph(name: "Test", nodes: chain.nodes, links: chain.links, formatVersion: 2)
        return try GeometrySpreadsheet.inspect(graph: graph, input: .cube(size: SIMD3(repeating: 1.0)), nodeID: node.id, domain: domain, limit: 256).rows.map(\.values)
    }

    func testAValueAlongACurveReachesTheTubeAndItsPoints() throws {
        var tube = Chain()
        tube.add(.curveLine, ["start": .vec3(.zero), "end": .vec3(SIMD3(10, 0, 0))])
        tube.add(.storeOnCurve, ["name": .string("Along")], along)
        tube.add(.resampleCurve, ["mode": .string("count"), "count": .int(11)])
        tube.add(.setCurveRadius, ["radius": .float(0.1)])
        tube.add(.curveToMesh, ["sides": .int(4)])
        tube.add(.storeValue, ["name": .string("Read"), "on": .string("vertex")], .init(nodes: [.stored("v", "Along", .float)], outputs: ["value": "v"]))
        let held = try XCTUnwrap(try tube.run().held?.mesh), column = try XCTUnwrap(held.layers["Read"]?.column)
        XCTAssertEqual(held.mesh.vertexCount, 44)
        withExtendedLifetime(held.mesh) {
            for (i, vertex) in held.mesh.vertices.enumerated() {
                XCTAssertEqual(column[i].floatValue ?? -1, SIMD3<Double>(pgVec3d: vertex.position).x / 10, accuracy: 1e-5)
            }
        }

        var points = Chain()
        points.add(.curveLine, ["start": .vec3(.zero), "end": .vec3(SIMD3(10, 0, 0))])
        points.add(.storeOnCurve, ["name": .string("Along")], along)
        points.add(.trimCurve, ["start": .float(0.5), "end": .float(1)])
        points.add(.curveToPoints, ["mode": .string("count"), "count": .int(3)])
        let rows = try sheet(points, points.nodes.last!, .point)
        XCTAssertEqual(rows.compactMap { $0["stored.Along"]?.floatValue }.map { ($0 * 1000).rounded() / 1000 }.sorted(), [0.5, 0.75, 1], "Trimming keeps the value of each place")
    }

    func testAValueRunsAroundAClosedCurve() throws {
        let layer = StoredCurveValues.Layer(rows: [0..<4], parameters: [0, 0.25, 0.5, 0.75], closed: [true], column: .floats([0, 1, 2, 3]))
        let read = try layer.column(at: [0, 0.125, 0.75, 0.875, 1].map { CurveSpot(curve: 0, parameter: $0) })
        XCTAssertEqual((0..<5).compactMap { read[$0].floatValue }, [0, 0.5, 3, 1.5, 0])
        let whole = StoredCurveValues.Layer(rows: [0..<2, 2..<4], parameters: [0, 1, 0, 1], closed: [false, false], column: .bools([true, false, false, true]))
        let chosen = try whole.column(at: [CurveSpot(curve: 0, parameter: 0.4), CurveSpot(curve: 1, parameter: 0.6), CurveSpot(curve: 5, parameter: 0)])
        XCTAssertEqual((0..<3).map { chosen[$0] }, [.bool(true), .bool(true), .bool(false)])
    }

    func testAValueOnScatteredPointsReachesTheirCopies() throws {
        var chain = Chain()
        chain.add(.primitiveGrid, ["width": .float(4), "depth": .float(4)])
        chain.add(.distributePointsOnFaces, ["count": .int(12)])
        let number = chain.add(.storeOnPoints, ["name": .string("Number")], .init(nodes: [.init("i", .index)], outputs: ["value": "i"]))
        let store = chain.nodes.last!
        XCTAssertEqual(store.id, number)
        let stored = try sheet(chain, store, .point).compactMap { $0["stored.Number"]?.intValue }.sorted()
        XCTAssertEqual(stored, Array(0..<stored.count))
        XCTAssertGreaterThan(stored.count, 3)
        let cube = chain.add(.primitiveCube, ["size": .float(0.1)], from: [])
        var graph = GeometryNodeGraph(name: "Test", nodes: chain.nodes, links: chain.links, formatVersion: 2)
        let copies = GeometryNode(name: "Copies", kind: .instanceOnPoints), end = GeometryNode(name: "End", kind: .groupOutput)
        graph.nodes += [copies, end]
        graph.links += [NodeLink(fromNodeID: number, fromSocket: "Points", toNodeID: copies.id, toSocket: "Points"),
                        NodeLink(fromNodeID: cube, fromSocket: "Geometry", toNodeID: copies.id, toSocket: "Instance"),
                        NodeLink(fromNodeID: copies.id, fromSocket: "Geometry", toNodeID: end.id, toSocket: "Geometry")]
        let rows = try GeometrySpreadsheet.inspect(graph: graph, input: .cube(size: SIMD3(repeating: 1.0)), nodeID: copies.id, domain: .instance, limit: 256).rows
        XCTAssertEqual(Set(rows.compactMap { $0.values["stored.Number"]?.intValue }), Set(stored))
    }

    /// Read the increment inside the zone body so even the initial (zero-step)
    /// checkpoint has to identify the upstream layer.
    private func growth(_ domain: GeometryFieldDomain) -> GeometryFieldProgram {
        let step = GeometryFieldGroup(id: "grow", name: "Grow", sockets: [
            .init(id: "state", name: "Last", value: .float(0))
        ], nodes: [.init("last", .input, key: "state"), .stored("rate", "Rate", .float),
                   .init("next", .add, inputs: ["a": "last", "b": "rate"])], output: "next")
        var program = GeometryFieldProgram(nodes: [.init("zero", .constant, value: .float(0)),
            .init("sum", .simulationZone, inputs: ["initial": "zero"], key: "grow")],
            groups: [step], outputs: ["scale": "sum"])
        if domain == .vertex {
            program.nodes.append(.init("move", .combine, inputs: ["x": "zero", "y": "sum", "z": "zero"]))
            program.outputs = ["offset": "move"]
        }
        return program
    }

    func testStoredRatesInvalidateManualAndDiskCheckpoints() throws {
        for domain in [GeometryFieldDomain.vertex, .face, .point] {
            try checkRate(domain)
        }
    }

    private func checkRate(_ domain: GeometryFieldDomain) throws {
        var chain = Chain()
        let input = chain.add(.groupInput)
        let settings: [String: NodeValue] = ["count": .int(4), "minScale": .float(1), "maxScale": .float(1)]
        if domain == .point { chain.add(.distributePointsOnFaces, settings, from: [(input, "Geometry", "Geometry")]) }
        let store = chain.nodes.count
        var params: [String: NodeValue] = ["name": .string("Rate"), "value": .float(0.25)]
        if domain != .point { params["on"] = .string(domain.rawValue) }
        let source = chain.add(domain == .point ? .storeOnPoints : .storeValue, params)
        let reader: NodeID
        if domain == .vertex {
            reader = chain.add(.setPosition, [:], growth(domain))
        } else {
            let points = domain == .point ? source : chain.add(.distributePointsOnFaces, settings, growth(domain))
            let box = chain.add(.primitiveCube, from: [])
            let copies = chain.add(.instanceOnPoints, [:], domain == .point ? growth(domain) : nil,
                                   from: [(points, "Points", "Points"), (box, "Geometry", "Instance")])
            reader = domain == .point ? copies : points
        }
        chain.add(.groupOutput)
        var graph = GeometryNodeGraph(nodes: chain.nodes, links: chain.links)
        try graph.validateForEvaluation()
        let mesh = MeshHandle.plane(width: 2, depth: 2, segX: 1, segZ: 1)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        func page(_ frame: Int, resume: GeometryFieldCheckpoint? = nil, disk: Bool = false) throws -> GeometrySpreadsheet {
            try .inspect(graph: graph, input: mesh, nodeID: reader, domain: domain, frame: frame, resume: resume,
                         simulationCache: disk ? SimulationCache(directory: directory) : nil)
        }
        func check(_ page: GeometrySpreadsheet, _ value: Double, rate: Double) {
            XCTAssertFalse(page.rows.isEmpty)
            XCTAssertTrue(page.columns.contains("stored.Rate"))
            for row in page.rows {
                let scale = row.values[domain == .point ? "field.scale" : "scale"]?.floatValue
                XCTAssertEqual(scale ?? row.values["offset"]?.vec3Value?.y, value, domain.rawValue)
                XCTAssertEqual(row.values["stored.Rate"], .float(rate))
            }
        }
        let first = try page(4)
        check(first, 1, rate: 0.25)
        let saved = try XCTUnwrap(first.checkpoint)
        check(try page(6, resume: saved), 1.5, rate: 0.25)
        XCTAssertEqual(try page(4, disk: true).checkpoint, saved)
        XCTAssertEqual(try page(4, disk: true).rows, first.rows)

        graph.nodes[store].parameters["value"] = .float(0.5)
        let fresh = try page(6)
        check(fresh, 3, rate: 0.5)
        XCTAssertThrowsError(try page(6, resume: saved)) {
            XCTAssertTrue($0.localizedDescription.contains("checkpoint does not match"), "\($0)")
        }
        let rebaked = try page(6, disk: true)
        XCTAssertEqual(rebaked.rows, fresh.rows)
        XCTAssertEqual(rebaked.checkpoint, fresh.checkpoint)
        check(try page(4, disk: true), 2, rate: 0.5)
    }

    func testStoredInstanceScaleIsVisibleButItsOutputIsNotABakeDomain() throws {
        var chain = Chain()
        let plane = chain.add(.groupInput)
        let points = chain.add(.distributePointsOnFaces, ["count": .int(3), "minScale": .float(1), "maxScale": .float(1)],
                               from: [(plane, "Geometry", "Geometry")])
        let box = chain.add(.primitiveCube, from: [])
        chain.add(.instanceOnPoints, from: [(points, "Points", "Points"), (box, "Geometry", "Instance")])
        let store = chain.nodes.count
        chain.add(.storeValue, ["on": .string("instance"), "name": .string("Rate")])
        let scale = chain.add(.scaleInstances, [:], growth(.instance))
        chain.add(.groupOutput)
        let mesh = MeshHandle.plane()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        for (frame, rate) in [(4, 0.25), (6, 0.5)] {
            chain.nodes[store].parameters["value"] = .float(rate)
            let graph = GeometryNodeGraph(nodes: chain.nodes, links: chain.links)
            let page = try GeometrySpreadsheet.inspect(graph: graph, input: mesh, nodeID: scale, domain: .instance, frame: frame)
            XCTAssertNil(page.checkpoint)
            XCTAssertEqual(page.total, 3)
            for row in page.rows {
                XCTAssertEqual(row.values["stored.Rate"], .float(rate))
                XCTAssertEqual(try XCTUnwrap(row.values["scale"]?.vec3Value?.x), Double(frame) * rate, accuracy: 1e-6)
            }
            XCTAssertThrowsError(try GeometrySpreadsheet.inspect(graph: graph, input: mesh, nodeID: scale, domain: .instance,
                                                                  frame: frame, simulationCache: SimulationCache(directory: directory))) {
                XCTAssertTrue($0.localizedDescription.contains("field domain"))
            }
        }
    }

    func testSimulationTracksRateRowIDsButIgnoresUnrelatedColumns() throws {
        let program = growth(.instance)
        let plain = GeometryFieldProgram(nodes: [.stored("r", "Rate", .float)], outputs: ["scale": "r"])
        func evaluate(_ program: GeometryFieldProgram, _ rows: [UInt64], extra: Double,
                      resume: GeometryFieldCheckpoint? = nil) throws -> GeometryFieldResult {
            let context = GeometryFieldContext(positions: [.zero, .one], ids: [1, 2])
            let lookups = GeometrySurfaceLookups(nil, maxTriangles: 10)
            let order = StoredRowValues.Rows(rows)
            lookups.stored = {
                .init(rows: .init(layers: [
                    "Rate": .init(rows: order, column: .floats([0.25, 0.5])),
                    "Other": .init(rows: order, column: .uniform(.float(extra)))
                ]))
            }
            context.lookups = lookups
            return try GeometryFieldInterpreter.evaluate(program, context: context, domain: .instance, frame: 4, resume: resume)
        }
        let first = try evaluate(program, [1, 2], extra: 1)
        XCTAssertEqual(first.scale, [1, 2])
        XCTAssertEqual(try evaluate(program, [1, 2], extra: 2, resume: first.checkpoint).checkpoint, first.checkpoint)
        XCTAssertEqual(try evaluate(program, [2, 1], extra: 1).scale, [2, 1])
        XCTAssertThrowsError(try evaluate(program, [2, 1], extra: 1, resume: first.checkpoint))
        let stateless = try evaluate(plain, [1, 2], extra: 1)
        let reordered = try evaluate(plain, [2, 1], extra: 1)
        XCTAssertEqual(reordered.scale, [0.5, 0.25])
        XCTAssertEqual(stateless.checkpoint, reordered.checkpoint)
    }

    func testSimulationTracksOnlyEffectiveSparseColorDefaults() throws {
        let step = GeometryFieldGroup(id: "tint", name: "Tint", sockets: [
            .init(id: "state", name: "Last", value: .color(.zero))
        ], nodes: [.init("last", .input, key: "state"), .stored("coat", "Coat", .color),
                   .init("half", .constant, value: .float(0.5)),
                   .init("next", .mixColor, inputs: ["a": "last", "b": "coat", "factor": "half"])], output: "next")
        let program = GeometryFieldProgram(nodes: [.init("zero", .constant, value: .color(.zero)),
            .init("shade", .simulationZone, inputs: ["initial": "zero"], key: "tint")],
            groups: [step], outputs: ["color": "shade"])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        func run(opaque: [UInt64], joined: [UInt64] = [1, 2, 3], other: Double = 1,
                 disk: Bool = false, resume: GeometryFieldCheckpoint? = nil) throws -> GeometryFieldResult {
            let layer = StoredRowValues.Layer(rows: .init([1]), column: .colors([[0.5, 1, 0, 0.5]]),
                                              joinedRows: .init(joined), opaqueZeroRows: .init(opaque))
            let stored = StoredValueFlow.Held(rows: .init(layers: [
                "Coat": layer, "Other": .init(rows: .init([1]), column: .uniform(.float(other)))
            ]))
            return try GeometryZoneSolver.inspect(program, domain: .instance, frame: 2, resume: resume,
                                                   cache: disk ? SimulationCache(directory: directory) : nil,
                                                   scene: nil, stored: stored) {
                GeometryFieldContext(positions: [.zero, .one, .zero], ids: [2, 1, 3])
            }
        }

        // Blending halfway from clear twice gives 3/4 of the input at each ID.
        let clear = SIMD4<Double>.zero, black = SIMD4<Double>(0, 0, 0, 0.75), tagged = SIMD4<Double>(0.375, 0.75, 0, 0.375)
        let first = try run(opaque: [2])
        XCTAssertEqual(first.color, [black, tagged, clear])
        XCTAssertEqual(try run(opaque: [2], disk: true).checkpoint, first.checkpoint)
        let changed = try run(opaque: [3])
        XCTAssertEqual(changed.color, [clear, tagged, black])
        XCTAssertThrowsError(try run(opaque: [3], resume: first.checkpoint))
        XCTAssertEqual(try run(opaque: [3], disk: true).color, changed.color)
        // A row outside the joined component defaults to opaque black too.
        XCTAssertEqual(try run(opaque: [], joined: [1, 3], resume: first.checkpoint).checkpoint, first.checkpoint)
        XCTAssertThrowsError(try run(opaque: [], resume: first.checkpoint))
        // An explicit row, an absent ID and an unrelated name cannot affect the simulation.
        let same = try run(opaque: [99, 1, 2], joined: [99, 3, 1, 2], other: 2, resume: first.checkpoint)
        XCTAssertEqual(same.checkpoint, first.checkpoint)
    }

    func testSparseDefaultDigestReadsOnlyAffectedInputsAndIncludesLastBatch() throws {
        let ids = (1...16385).map(UInt64.init)
        let program = GeometryFieldProgram(nodes: [.stored("coat", "Coat", .color)], outputs: ["color": "coat"])
        let dense = StoredRowValues.Layer(rows: .init(ids), column: .uniform(.color(.one)))
        let numeric = StoredRowValues.Layer(rows: .init([]), column: .ints([]), joinedRows: .init(ids))
        func digest(_ layer: StoredRowValues.Layer, _ program: GeometryFieldProgram, needsIDs: Bool) throws -> Data {
            var calls = 0
            let result = try GeometryFieldInterpreter.storedInputDigest(program, domain: .instance, readerIDs: {
                calls += 1
                return ids
            }) { .init(rows: .init(layers: ["Coat": layer, "Rate": numeric])) }
            XCTAssertEqual(calls, needsIDs ? 1 : 0)
            return result
        }
        _ = try digest(dense, program, needsIDs: false)
        var sparse = StoredRowValues.Layer(rows: .init([]), column: .colors([]), joinedRows: .init(ids))
        _ = try digest(sparse, growth(.instance), needsIDs: false)
        let clear = try digest(sparse, program, needsIDs: true)
        sparse.opaqueZeroRows = .init([16385])
        XCTAssertNotEqual(try digest(sparse, program, needsIDs: true), clear)
    }

    func testStoredVectorCheckpointIncludesTheLastPartialBatch() throws {
        var program = growth(.instance)
        program.groups[0].nodes[1] = .stored("direction", "Direction", .vec3)
        program.groups[0].nodes.append(.init("rate", .y, inputs: ["vector": "direction"]))
        let ids = (0..<2049).map(UInt64.init)
        func run(_ last: Double, resume: GeometryFieldCheckpoint? = nil) throws -> GeometryFieldResult {
            let context = GeometryFieldContext(positions: Array(repeating: .zero, count: ids.count), ids: ids)
            let lookups = GeometrySurfaceLookups(nil, maxTriangles: 10)
            let values = Array(repeating: SIMD3<Double>.zero, count: ids.count - 1) + [SIMD3(0, last, 0)]
            lookups.stored = {
                .init(rows: .init(layers: ["Direction": .init(rows: .init(ids), column: .vectors(values))]))
            }
            context.lookups = lookups
            return try GeometryFieldInterpreter.evaluate(program, context: context, domain: .instance, frame: 4, resume: resume)
        }
        let first = try run(0.25)
        XCTAssertEqual(first.scale?.last, 1)
        XCTAssertEqual(try run(0.25, resume: first.checkpoint).checkpoint, first.checkpoint)
        XCTAssertEqual(try run(0.5).scale?.last, 2)
        XCTAssertThrowsError(try run(0.5, resume: first.checkpoint))
    }
}
