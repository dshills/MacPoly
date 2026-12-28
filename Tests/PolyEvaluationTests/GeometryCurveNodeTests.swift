import XCTest
import simd
import PolyCore
@testable import PolyEvaluation

/// Small graphs written as a list of nodes and "from.Socket > to.Socket" links.
struct GraphSketch {
    var nodes: [(String, GeometryNodeKind, [String: NodeValue], GeometryFieldProgram?)]
    var links: [String]

    func graph() -> GeometryNodeGraph {
        var ids: [String: NodeID] = [:]
        let made = nodes.map { name, kind, parameters, fields -> GeometryNode in
            let node = GeometryNode(name: name, kind: kind, parameters: parameters, fields: fields)
            ids[name] = node.id
            return node
        }
        return GeometryNodeGraph(nodes: made, links: links.map { text in
            let ends = text.components(separatedBy: " > ").map { $0.components(separatedBy: ".") }
            return NodeLink(fromNodeID: ids[ends[0][0]]!, fromSocket: ends[0][1], toNodeID: ids[ends[1][0]]!, toSocket: ends[1][1])
        })
    }

    static func selecting(_ op: GeometryFieldOperation, axis: GeometryFieldOperation, _ limit: Double, output: String = "selection") -> GeometryFieldProgram {
        .init(nodes: [.init("p", .position), .init("a", axis, inputs: ["vector": "p"]), .init("b", .constant, value: .float(limit)),
                      .init("keep", op, inputs: ["a": "a", "b": "b"])], outputs: [output: "keep"])
    }
}

extension MeshHandle {
    var places: [SIMD3<Double>] { vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) } }
    /// Every edge has two faces.
    var isClosed: Bool {
        var uses: [UInt64: Int] = [:]
        for corner in corners { uses[corner.edgeID, default: 0] += 1 }
        return !uses.isEmpty && uses.values.allSatisfy { $0 == 2 }
    }
    var volume: Double {
        let p = places, row = Dictionary(uniqueKeysWithValues: vertices.enumerated().map { ($1.id, $0) })
        return faces.reduce(0) { sum, face in
            let ring = (Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount)).map { p[row[corners[$0].vertexID]!] }
            return sum + (1..<ring.count - 1).reduce(0) { $0 + simd_dot(ring[0], simd_cross(ring[$1], ring[$1 + 1])) / 6 }
        }
    }
}

final class GeometryCurveNodeTests: XCTestCase {
    private func run(_ nodes: [(String, GeometryNodeKind, [String: NodeValue], GeometryFieldProgram?)], _ links: [String],
                     mesh: MeshHandle = .cube(size: .one)) throws -> GeometryGraphEvaluationResult {
        try GeometryNodeEvaluator.evaluate(graph: GraphSketch(nodes: nodes + [("Out", .groupOutput, [:], nil)], links: links).graph(), inputMesh: mesh).get()
    }

    private func message(_ work: @autoclosure () throws -> GeometryGraphEvaluationResult, _ part: String, line: UInt = #line) {
        XCTAssertThrowsError(try work(), line: line) { XCTAssertTrue($0.localizedDescription.contains(part), $0.localizedDescription, line: line) }
    }

    private let line: [String: NodeValue] = ["start": .vec3(.zero), "end": .vec3([0, 0, 4]), "radius": .float(0.5)]

    func testALineBecomesAClosedTubeOfTheRightSize() throws {
        let tube = try run([("Line", .curveLine, line, nil), ("Mesh", .curveToMesh, ["sides": .int(64)], nil)],
                           ["Line.Curve > Mesh.Curve", "Mesh.Geometry > Out.Geometry"]).mesh
        XCTAssertTrue(tube.isClosed)
        XCTAssertEqual(tube.volume, .pi * 0.25 * 4, accuracy: 0.02)
        XCTAssertEqual(tube.bounds.min.z, 0, accuracy: 1e-9)
        XCTAssertEqual(tube.bounds.max.z, 4, accuracy: 1e-9)
        let open = try run([("Line", .curveLine, line, nil), ("Mesh", .curveToMesh, ["sides": .int(8), "capEnds": .bool(false)], nil)],
                           ["Line.Curve > Mesh.Curve", "Mesh.Geometry > Out.Geometry"]).mesh
        XCTAssertFalse(open.isClosed)
        XCTAssertEqual(open.faceCount, 8)
    }

    func testAProfileCurveSetsTheCrossSection() throws {
        func sweep(_ options: [String: NodeValue], thickness: Double = 0.5) throws -> MeshHandle {
            var path = line
            path["radius"] = .float(thickness)
            return try run([("Line", .curveLine, path, nil),
                 ("Ring", .curveCircle, ["radius": .float(0.25), "plane": .string("upright")], nil), ("Even", .resampleCurve, ["count": .int(48)], nil),
                 ("Mesh", .curveToMesh, options, nil)],
                ["Line.Curve > Mesh.Curve", "Ring.Curve > Even.Curve", "Even.Curve > Mesh.Profile", "Mesh.Geometry > Out.Geometry"]).mesh
        }
        let plain = try sweep([:])
        XCTAssertTrue(plain.isClosed)
        XCTAssertEqual(plain.volume, .pi * 0.0625 * 4, accuracy: 0.02)
        XCTAssertEqual(try sweep(["scaleProfile": .bool(true)]).volume, plain.volume / 4, accuracy: 0.01)
        // A closed path joins its own start and needs no caps.
        let torus = try run([("Path", .curveCircle, ["radius": .float(2), "thickness": .float(0.2)], nil), ("Even", .resampleCurve, ["count": .int(64)], nil),
                             ("Mesh", .curveToMesh, ["sides": .int(32)], nil)],
                            ["Path.Curve > Even.Curve", "Even.Curve > Mesh.Curve", "Mesh.Geometry > Out.Geometry"]).mesh
        XCTAssertTrue(torus.isClosed)
        XCTAssertEqual(torus.faceCount, 64 * 32)
        XCTAssertEqual(torus.volume, 2 * .pi * .pi * 2 * 0.04, accuracy: 0.05)
    }

    func testResampleAndTrimMeasureAlongTheCurve() throws {
        func points(_ kind: GeometryNodeKind, _ options: [String: NodeValue], count: Int = 5) throws -> [SIMD3<Double>] {
            try run([("Line", .curveLine, line, nil), ("Change", kind, options, nil), ("Spots", .curveToPoints, ["count": .int(count)], nil),
                     ("Shape", .primitiveCube, ["size": .float(0.1)], nil), ("Copies", .instanceOnPoints, [:], nil)],
                    ["Line.Curve > Change.Curve", "Change.Curve > Spots.Curve", "Spots.Points > Copies.Points", "Shape.Geometry > Copies.Instance",
                     "Copies.Geometry > Out.Geometry"]).instanceSets.flatMap { $0.placements.map { let c = $0.localMatrix.columns.3; return SIMD3(Double(c.x), Double(c.y), Double(c.z)) } }
        }
        XCTAssertEqual(try points(.trimCurve, ["start": .float(0.25), "end": .float(0.75)]).map(\.z), [1, 1.5, 2, 2.5, 3])
        XCTAssertEqual(try points(.trimCurve, ["mode": .string("length"), "start": .float(1), "end": .float(2)], count: 3).map(\.z), [1, 1.5, 2])
        XCTAssertEqual(try points(.resampleCurve, ["count": .int(9)]).map(\.z), [0, 1, 2, 3, 4])

        let arc = CurveSource(points: [CurvePoint([0, 0, 0], outgoing: [3, 0, 0]), CurvePoint([3, 2, 1], incoming: [3, 1, 0])], basis: .bezier)
        let even = try GeometryCurveSet([arc]).resampled(count: 9, length: 0).splines[0].points.map(\.position)
        let steps = zip(even, even.dropFirst()).map { simd_distance($0, $1) }
        XCTAssertEqual(even.count, 9)
        XCTAssertEqual(steps.max()! / steps.min()!, 1, accuracy: 0.08, "\(steps)")
        XCTAssertEqual(simd_distance(even[0], [0, 0, 0]) + simd_distance(even[8], [3, 2, 1]), 0, accuracy: 1e-9)
        let byLength = try GeometryCurveSet([arc]).resampled(count: nil, length: 0.25).splines[0].points.count
        XCTAssertEqual(Double(byLength - 1), try arc.measuredLength() / 0.25, accuracy: 1)
        // Posts along a five meter line, about 2.4 meters apart, end where the line ends.
        var budget = 100
        let straight = CurveSource(points: [CurvePoint(.zero), CurvePoint([5, 0, 0])], basis: .poly)
        let posts = try GeometryCurveSet([straight]).points(count: nil, length: 2.4, upright: true, namespace: 1, budget: &budget)
        XCTAssertEqual(posts.map(\.position.x), [0, 2.5, 5])
    }

    func testDisplaySamplingKeepsHandlesAndAvoidsDuplicatingTheSeam() throws {
        let arc = CurveSource(points: [CurvePoint([0,0,0], outgoing:[0,2,0], radius:2, tilt:0.3),
                                       CurvePoint([3,0,0], incoming:[1,0,0], tilt:0.7)],
                              basis:.bezier, resolution:4, bevelRadius:0.2)
        let frames = try arc.frames()
        let sampled = try GeometryCurveSet([arc]).resampled(count:nil,length:1,mode:"evaluated")
        XCTAssertEqual(sampled.splines[0].points.map(\.position),frames.map(\.position))
        XCTAssertEqual(sampled.splines[0].points.map(\.radius),frames.map(\.radius))
        XCTAssertEqual(sampled.splines[0].points[2].tilt,0.5,accuracy:1e-8)
        let circle = try GeometryCurveSet([CurveSource.circle()])
        var budget = 96
        let points = try circle.points(count:nil,length:1,mode:"evaluated",upright:false,namespace:4,budget:&budget)
        XCTAssertEqual(points.count,96)
        XCTAssertEqual(budget,0)
        XCTAssertNotEqual(points.first?.position,points.last?.position)
        XCTAssertEqual(Set(points.map(\.stableID)).count,96)
        XCTAssertThrowsError(try circle.points(count:nil,length:1,mode:"evaluated",upright:false,namespace:4,budget:&budget))
        XCTAssertThrowsError(try circle.resampled(count:nil,length:18,mode:"blenderLength"))
        XCTAssertThrowsError(try circle.resampled(count:nil,length:0.0001,mode:"blenderLength"))
    }

    func testBlenderLengthCountsWholeIntervalsOnOpenAndClosedPaths() throws {
        func points(_ mode: String, _ spacing: Double) throws -> [Double] {
            let result = try run([("Line", .curveLine, line, nil),
                                 ("Spots", .curveToPoints, ["mode": .string(mode), "length": .float(spacing)], nil),
                                 ("Cube", .primitiveCube, [:], nil), ("Copies", .instanceOnPoints, [:], nil)],
                                ["Line.Curve > Spots.Curve", "Spots.Points > Copies.Points",
                                 "Cube.Geometry > Copies.Instance", "Copies.Geometry > Out.Geometry"])
            return result.instanceSets.flatMap { $0.placements.map { Double($0.localMatrix.columns.3.z) } }
        }
        XCTAssertEqual(try points("length", 1.5).count,4)
        XCTAssertEqual(try points("blenderLength", 1.5),[0,2,4])
        XCTAssertEqual(try points("blenderLength", 5),[0])
        XCTAssertEqual(try points("evaluated", 1.5),[0,4])
        let loop = CurveSource(points:[CurvePoint([0,0,0]),CurvePoint([3,0,0]),
                                       CurvePoint([3,2,0]),CurvePoint([0,2,0])],cyclic:true)
        let path = try GeometryCurveSet([loop])
        XCTAssertEqual(try path.resampled(count:nil,length:1).splines[0].points.count,10)
        XCTAssertEqual(try path.resampled(count:nil,length:1,mode:"blenderLength").splines[0].points.count,11)
    }

    func testPolySamplesUseBisectorsAndNormalizedLinearTangents() throws {
        let path = try GeometryCurveSet([CurveSource(points: [
            CurvePoint([0, 0, 0]), CurvePoint([1, 0, 0], tilt: 0.4), CurvePoint([1, 3, 0])
        ])])
        var budget = 100
        let corners = try path.points(count: nil, length: 1, mode: "evaluated", upright: false,
                                      namespace: 5, budget: &budget)
        let bisector = simd_normalize(SIMD3<Double>(1, 1, 0))
        XCTAssertEqual(corners.count, 3)
        let middle = try XCTUnwrap(corners[1].curve)
        XCTAssertEqual(simd_distance(middle.tangent, bisector), 0, accuracy: 1e-9)
        XCTAssertEqual(simd_dot(corners[1].normal, middle.tangent), 0, accuracy: 1e-9)
        XCTAssertEqual(simd_length(corners[1].normal), 1, accuracy: 1e-9)

        let byLength = try path.points(count: nil, length: 1, mode: "blenderLength", upright: true,
                                       namespace: 5, budget: &budget)
        let expected = simd_normalize(2 * bisector + SIMD3<Double>(0, 1, 0))
        XCTAssertEqual(byLength.count, 5)
        XCTAssertEqual(simd_distance(try XCTUnwrap(byLength[2].curve).tangent, expected), 0, accuracy: 1e-7)
        XCTAssertEqual(byLength[2].normal, [0, 1, 0])
    }

    func testPolyHairpinPreservesPlanarFrameAtOppositeTangents() throws {
        // At the middle of the short edge, weighted tangents interpolate to +X
        // but the two angle bisectors interpolate to -X in either plane.
        for xy in [true, false] {
            let bend = xy ? SIMD3<Double>(0, 3, 0) : SIMD3<Double>(0, 0, 3)
            let left = SIMD3<Double>(4, 0, 0) + bend
            let right = SIMD3<Double>(4, 0, 0) - bend
            let a = SIMD3<Double>(1, 0, 0), b = -a
            // Eight segments keep corner parameters exactly representable.
            // Rounding in a three-segment version can mask the midpoint flip.
            let vertices = [a - 3 * left, a - 2 * left, a - left, a, b,
                            b + right, b + 2 * right, b + 3 * right, b + 4 * right]
            for tilt in [0.0, 0.4] {
                let path = try GeometryCurveSet([CurveSource(points: vertices.map { CurvePoint($0, tilt: tilt) })])
                var budget = 297
                let points = try path.points(count: nil, length: 0.125, mode: "blenderLength",
                                             upright: false, namespace: 3, budget: &budget)
                XCTAssertEqual(points.count, 297)
                XCTAssertEqual(budget, 0)
                for (index, point) in points.enumerated() {
                    let tangent = try XCTUnwrap(point.curve).tangent
                    let untilted = xy ? SIMD3(-tangent.y, tangent.x, 0) : SIMD3(0, 1, 0)
                    let expected = simd_quatd(angle: tilt, axis: tangent).act(untilted)
                    XCTAssertEqual(simd_distance(point.normal, expected), 0, accuracy: 1e-8, "XY=\(xy) at \(index)")
                    if index == 128 {
                        XCTAssertEqual(simd_distance(tangent, [-1, 0, 0]), 0, accuracy: 1e-8)
                    }
                }
            }
        }
    }

    func testPolyDirectionsAreUnitAndScaleIndependent() throws {
        func directions(_ scale: Double, _ mode: String) throws -> [SIMD3<Double>] {
            let path = try GeometryCurveSet([CurveSource(points: [
                CurvePoint(.zero), CurvePoint([scale, 0, 0]), CurvePoint([scale, 3 * scale, 0])
            ])])
            var budget = 5
            let points = try path.points(count: nil, length: scale, mode: mode, upright: false,
                                         namespace: 4, budget: &budget)
            return try points.map { point in
                let tangent = try XCTUnwrap(point.curve).tangent
                XCTAssertEqual(simd_length(tangent), 1, accuracy: 1e-9)
                return tangent
            }
        }
        for mode in ["evaluated", "blenderLength"] {
            let reference = try directions(1, mode)
            for scale in [0.125, 100.0] {
                let scaled = try directions(scale, mode)
                XCTAssertEqual(reference.count, scaled.count)
                for (a, b) in zip(reference, scaled) {
                    XCTAssertEqual(simd_distance(a, b), 0, accuracy: 1e-9)
                }
            }
            let collapsed = try GeometryCurveSet([CurveSource(points: [
                CurvePoint(.zero), CurvePoint([1, 0, 0]), CurvePoint([1, 0, 0])
            ])])
            var budget = 5
            XCTAssertThrowsError(try collapsed.points(count: nil, length: 1, mode: mode, upright: false,
                                                       namespace: 4, budget: &budget))
            XCTAssertEqual(budget, 5)
        }
    }

    func testPolySamplesBisectAcrossClosingEdgeOnlyForLoops() throws {
        let vertices = [CurvePoint([0, 0, 0]), CurvePoint([3, 0, 0]),
                        CurvePoint([3, 2, 0]), CurvePoint([0, 2, 0])]
        for cyclic in [true, false] {
            let path = try GeometryCurveSet([CurveSource(points: vertices, cyclic: cyclic)])
            var budget = 4
            let points = try path.points(count: nil, length: 1, mode: "evaluated", upright: false,
                                         namespace: 5, budget: &budget)
            XCTAssertEqual(points.count, 4)
            let first = simd_normalize(SIMD3<Double>(1, cyclic ? -1 : 0, 0))
            let last = simd_normalize(SIMD3<Double>(-1, cyclic ? -1 : 0, 0))
            XCTAssertEqual(simd_distance(try XCTUnwrap(points[0].curve).tangent, first), 0, accuracy: 1e-9)
            XCTAssertEqual(simd_distance(try XCTUnwrap(points[3].curve).tangent, last), 0, accuracy: 1e-9)
        }
    }

    func testThicknessFollowsAFieldAlongTheCurve() throws {
        let taper = GeometryNodeKind.setCurveRadius.fieldStarters[0].program
        let cone = try run([("Line", .curveLine, line, nil), ("Even", .resampleCurve, ["count": .int(5)], nil), ("Thick", .setCurveRadius, [:], taper),
                            ("Mesh", .curveToMesh, ["sides": .int(16)], nil)],
                           ["Line.Curve > Even.Curve", "Even.Curve > Thick.Curve", "Thick.Curve > Mesh.Curve", "Mesh.Geometry > Out.Geometry"]).mesh
        func width(_ z: Double) -> Double { cone.places.filter { abs($0.z - z) < 1e-6 }.map { hypot($0.x, $0.y) }.max() ?? 0 }
        XCTAssertEqual(width(0), 0.1, accuracy: 1e-6)
        XCTAssertEqual(width(2), 0.055, accuracy: 1e-6)
        XCTAssertEqual(width(4), 0.01, accuracy: 1e-6)
    }

    func testMeshEdgesBecomeConnectedCurves() throws {
        let plane = MeshHandle.plane(width: 2, depth: 2, segX: 1, segZ: 1)
        let ring = try GeometryCurveSet.edges(of: plane, selection: nil, radius: 0.1)
        XCTAssertEqual(ring.splines.count, 1)
        XCTAssertTrue(ring.splines[0].cyclic)
        XCTAssertEqual(ring.splines[0].points.count, 4)
        let wire = try run([("In", .groupInput, [:], nil), ("Edges", .meshEdgesToCurve, ["radius": .float(0.05)], nil), ("Mesh", .curveToMesh, ["sides": .int(6)], nil)],
                           ["In.Geometry > Edges.Geometry", "Edges.Curve > Mesh.Curve", "Mesh.Geometry > Out.Geometry"]).mesh
        XCTAssertTrue(wire.isClosed)
        XCTAssertEqual(wire.bounds.max.x, 0.55, accuracy: 0.03)
    }

    func testCurveMistakesAreExplained() throws {
        message(try run([("Mesh", .curveToMesh, [:], nil)], ["Mesh.Geometry > Out.Geometry"]), "Connect a curve to “Mesh”")
        message(try run([("Line", .curveLine, ["start": .vec3(.zero), "end": .vec3(.zero)], nil), ("Mesh", .curveToMesh, [:], nil)],
                        ["Line.Curve > Mesh.Curve", "Mesh.Geometry > Out.Geometry"]), "start and end of a curve line are the same")
        message(try run([("Line", .curveLine, line, nil), ("Trim", .trimCurve, ["start": .float(0.8), "end": .float(0.2)], nil), ("Mesh", .curveToMesh, [:], nil)],
                        ["Line.Curve > Trim.Curve", "Trim.Curve > Mesh.Curve", "Mesh.Geometry > Out.Geometry"]), "must come after its start")
        message(try run([("Line", .curveLine, line, nil), ("Even", .resampleCurve, ["mode": .string("length"), "length": .float(1e-4)], nil), ("Mesh", .curveToMesh, ["sides": .int(128)], nil)],
                        ["Line.Curve > Even.Curve", "Even.Curve > Mesh.Curve", "Mesh.Geometry > Out.Geometry"]), "Use a longer spacing")
        message(try run([("Mesh", .curveToMesh, ["sides": .int(2)], nil)], ["Mesh.Geometry > Out.Geometry"]), "Tube Sides")
        message(try run([("Mesh", .curveToMesh, ["typo": .int(2)], nil)], ["Mesh.Geometry > Out.Geometry"]), "no setting named “typo”")
        // A curve cannot go where a mesh is expected.
        message(try run([("Line", .curveLine, line, nil)], ["Line.Curve > Out.Geometry"]), "Line.Curve → Out.Geometry")
    }

    // MARK: Editing nodes

    func testSetPositionMovesOnlyTheChosenPoints() throws {
        let top = GraphSketch.selecting(.greaterThan, axis: .y, 0)
        let raised = try run([("In", .groupInput, [:], nil), ("Move", .setPosition, ["offset": .vec3([0, 1, 0])], top)],
                             ["In.Geometry > Move.Geometry", "Move.Geometry > Out.Geometry"]).mesh
        XCTAssertEqual(raised.bounds.min.y, -0.5)
        XCTAssertEqual(raised.bounds.max.y, 1.5)
        XCTAssertEqual(raised.vertexCount, 8)
        let flat = GeometryFieldProgram(nodes: [.init("p", .position), .init("x", .x, inputs: ["vector": "p"]), .init("z", .z, inputs: ["vector": "p"]),
            .init("zero", .constant, value: .float(0)), .init("to", .combine, inputs: ["x": "x", "y": "zero", "z": "z"])], outputs: ["position": "to"])
        let grid = MeshHandle.plane(width: 2, depth: 2, segX: 8, segZ: 8)
        let bumpy = GeometryNodeKind.setPosition.fieldStarters[0].program
        let nodes: [(String, GeometryNodeKind, [String: NodeValue], GeometryFieldProgram?)] = [("In", .groupInput, [:], nil), ("Wave", .setPosition, [:], bumpy)]
        let waves = try run(nodes, ["In.Geometry > Wave.Geometry", "Wave.Geometry > Out.Geometry"], mesh: grid).mesh
        XCTAssertEqual(waves.bounds.max.y, 0.1, accuracy: 1e-6)
        let back = try run(nodes + [("Flat", .setPosition, [:], flat)],
                           ["In.Geometry > Wave.Geometry", "Wave.Geometry > Flat.Geometry", "Flat.Geometry > Out.Geometry"], mesh: grid).mesh
        XCTAssertEqual(back.places, grid.places)
        // A position that is a number, not a vector, is refused with the names involved.
        message(try run([("In", .groupInput, [:], nil), ("Move", .setPosition, [:], GraphSketch.selecting(.add, axis: .y, 1, output: "position"))],
                        ["In.Geometry > Move.Geometry", "Move.Geometry > Out.Geometry"]), "'position' field on 'Move'")
    }

    func testDeleteAndSeparateSplitTheSameFaces() throws {
        let grid = MeshHandle.plane(width: 4, depth: 4, segX: 4, segZ: 4)
        let right = GraphSketch.selecting(.greaterThan, axis: .x, 0)
        func faces(_ kind: GeometryNodeKind, _ socket: String, _ domain: String = "face", _ fields: GeometryFieldProgram? = nil) throws -> MeshHandle {
            try run([("In", .groupInput, [:], nil), ("Pick", kind, ["domain": .string(domain)], fields ?? right)],
                    ["In.Geometry > Pick.Geometry", "Pick.\(socket) > Out.Geometry"], mesh: grid).mesh
        }
        let left = try faces(.deleteGeometry, "Geometry")
        XCTAssertEqual(left.faceCount, 8)
        XCTAssertLessThanOrEqual(left.bounds.max.x, 0)
        XCTAssertEqual(try faces(.separateGeometry, "Selected").faceCount, 8)
        XCTAssertEqual(try faces(.separateGeometry, "Rest").bounds, left.bounds)
        XCTAssertEqual(try faces(.deleteGeometry, "Geometry", "vertex").faceCount, 8)
        // Everything or nothing is fine too.
        XCTAssertEqual(try faces(.deleteGeometry, "Geometry", "face", GraphSketch.selecting(.greaterThan, axis: .x, -9)).faceCount, 0)
        XCTAssertEqual(try faces(.deleteGeometry, "Geometry", "face", GraphSketch.selecting(.greaterThan, axis: .x, 9)).faceCount, 16)
        message(try run([("In", .groupInput, [:], nil), ("Pick", .deleteGeometry, [:], nil)], ["In.Geometry > Pick.Geometry", "Pick.Geometry > Out.Geometry"]),
                "needs a selection")
    }

    func testExtrudeByAFieldGivesEachFaceItsOwnHeight() throws {
        let grid = MeshHandle.plane(width: 4, depth: 1, segX: 4, segZ: 1)
        let ramp = GeometryFieldProgram(nodes: [.init("p", .position), .init("x", .x, inputs: ["vector": "p"]), .init("two", .constant, value: .float(2)),
            .init("h", .add, inputs: ["a": "x", "b": "two"])], outputs: ["distance": "h"])
        let steps = try run([("In", .groupInput, [:], nil), ("Pull", .extrudeMesh, [:], ramp)], ["In.Geometry > Pull.Geometry", "Pull.Geometry > Out.Geometry"], mesh: grid).mesh
        XCTAssertEqual(Set(steps.places.map { ($0.y * 1e6).rounded() / 1e6 }), [0, 0.5, 1.5, 2.5, 3.5])
        let few = GraphSketch.selecting(.greaterThan, axis: .x, 1)
        let one = try run([("In", .groupInput, [:], nil), ("Pull", .extrudeMesh, ["distance": .float(1)], few)], ["In.Geometry > Pull.Geometry", "Pull.Geometry > Out.Geometry"], mesh: grid).mesh
        XCTAssertEqual(one.places.filter { abs($0.y - 1) < 1e-9 }.count, 4)
        message(try run([("In", .groupInput, [:], nil), ("Pull", .extrudeMesh, [:], GeometryFieldProgram(nodes: [.init("p", .position)], outputs: ["distance": "p"]))],
                        ["In.Geometry > Pull.Geometry", "Pull.Geometry > Out.Geometry"]), "'distance' field on 'Pull'")
    }

    func testShapeNodes() throws {
        let sphere = MeshHandle.uvSphere(radius: 1, segments: 16, rings: 8)
        func apply(_ kind: GeometryNodeKind, _ options: [String: NodeValue] = [:], _ fields: GeometryFieldProgram? = nil, mesh: MeshHandle) throws -> MeshHandle {
            try run([("In", .groupInput, [:], nil), ("Do", kind, options, fields)], ["In.Geometry > Do.Geometry", "Do.Geometry > Out.Geometry"], mesh: mesh).mesh
        }
        let box = try apply(.boundingBox, mesh: sphere)
        XCTAssertEqual(box.faceCount, 6)
        XCTAssertEqual(simd_distance(box.bounds.min, sphere.bounds.min) + simd_distance(box.bounds.max, sphere.bounds.max), 0, accuracy: 1e-9)
        XCTAssertGreaterThan(box.volume, 0)
        let hollow = try MeshHandle.torus().commitTriangulate().get().mesh
        let hull = try apply(.convexHull, mesh: hollow)
        XCTAssertTrue(hull.isClosed)
        XCTAssertGreaterThan(hull.volume, hollow.volume)
        let triangles = try apply(.triangulate, mesh: sphere)
        XCTAssertTrue(triangles.faces.allSatisfy { $0.cornerCount == 3 })
        XCTAssertEqual(try apply(.flipFaces, mesh: sphere).volume, -sphere.volume, accuracy: 1e-9)
        let cube = MeshHandle.cube(size: .one)
        // The face view belongs to its mesh, so hold the mesh while counting.
        func smooth(_ mesh: MeshHandle) -> Int { mesh.faces.filter { $0.flags & 1 != 0 }.count }
        XCTAssertEqual(smooth(try apply(.shadeSmooth, ["smooth": .bool(false)], mesh: apply(.shadeSmooth, mesh: cube))), 0)
        XCTAssertEqual(smooth(try apply(.shadeSmooth, mesh: cube)), 6)
        XCTAssertEqual(smooth(try apply(.shadeSmooth, [:], GraphSketch.selecting(.greaterThan, axis: .y, 0.4), mesh: cube)), 1)
        // Nothing in, nothing out.
        for kind in [GeometryNodeKind.boundingBox, .convexHull, .triangulate, .flipFaces, .shadeSmooth, .setPosition] {
            XCTAssertEqual(try apply(kind, mesh: .empty()).faceCount, 0, kind.rawValue)
        }
    }

    func testSwitchChoosesOneSide() throws {
        for (on, count) in [(false, 6), (true, 1)] {
            let mesh = try run([("A", .primitiveCube, [:], nil), ("B", .primitiveGrid, ["segX": .int(1), "segZ": .int(1)], nil), ("Pick", .switchGeometry, ["switch": .bool(on)], nil)],
                               ["A.Geometry > Pick.GeometryA", "B.Geometry > Pick.GeometryB", "Pick.Geometry > Out.Geometry"]).mesh
            XCTAssertEqual(mesh.faceCount, count)
        }
    }

    func testSpaceFieldOverridesTheNodeSwitchPerCopy() throws {
        let nodes: [(String, GeometryNodeKind, [String: NodeValue], GeometryFieldProgram?)] = [
            ("Line", .curveLine, ["start": .vec3([1, 0, 0]), "end": .vec3([3, 0, 0])], nil),
            ("Spots", .curveToPoints, ["count": .int(3)], nil),
            ("Shape", .primitiveCube, ["size": .float(0.2)], nil),
            ("Copies", .instanceOnPoints, ["alignNormal": .bool(false)], nil),
            ("Lean", .rotateInstances, ["rotation": .vec3([0, 0, 90])], nil),
            ("Stretch", .scaleInstances, ["scale": .vec3([1, 2, 1])], nil)
        ]
        let links = ["Line.Curve > Spots.Curve", "Spots.Points > Copies.Points", "Shape.Geometry > Copies.Instance",
                     "Copies.Geometry > Lean.Geometry", "Lean.Geometry > Stretch.Geometry",
                     "Stretch.Geometry > Change.Geometry", "Change.Geometry > Out.Geometry"]
        func apply(_ kind: GeometryNodeKind, _ key: String, _ amount: SIMD3<Double>) throws -> [simd_double4x4] {
            let alternate = try XCTUnwrap(kind.fieldStarters.first { $0.title == "Alternate Local Space" })
            let result = try run(nodes + [("Change", kind, ["local": .bool(false), key: .vec3(amount)], alternate.program)], links)
            XCTAssertEqual(result.mesh.faceCount, 0)
            return result.instanceSets.flatMap { $0.placements.map { $0.localMatrix.placementMatrix } }
        }
        // Y points left at twice its original length on the first and last copies.
        let moved = try apply(.translateInstances, "translation", [0, 1, 0])
        for (m, x) in zip(moved, [-1.0, 2, 1]) { XCTAssertEqual(m.columns.3.x, x, accuracy: 1e-5) }
        for (m, y) in zip(moved, [0.0, 1, 0]) { XCTAssertEqual(m.columns.3.y, y, accuracy: 1e-5) }
        // Only the middle copy orbits the object origin and scales about that point.
        let rotated = try apply(.rotateInstances, "rotation", [0, 0, 90])
        for (m, x) in zip(rotated, [1.0, 0, 3]) { XCTAssertEqual(m.columns.3.x, x, accuracy: 1e-5) }
        XCTAssertEqual(rotated[1].columns.3.y, 2, accuracy: 1e-5)
        let scaled = try apply(.scaleInstances, "scale", [3, 1, 1])
        XCTAssertEqual(scaled.map(\.columns.3.x), [1, 6, 3])
    }

    func testCopiesMoveTurnAndScaleOneByOne() throws {
        let nodes: [(String, GeometryNodeKind, [String: NodeValue], GeometryFieldProgram?)] = [
            ("Line", .curveLine, ["start": .vec3([-1, 0, 0]), "end": .vec3([1, 0, 0])], nil), ("Spots", .curveToPoints, ["count": .int(3)], nil),
            ("Shape", .primitiveCube, ["size": .float(0.2)], nil), ("Copies", .instanceOnPoints, ["alignNormal": .bool(false), "minScale": .float(1), "maxScale": .float(1)], nil)]
        let links = ["Line.Curve > Spots.Curve", "Spots.Points > Copies.Points", "Shape.Geometry > Copies.Instance"]
        func placed(_ kind: GeometryNodeKind, _ options: [String: NodeValue], _ fields: GeometryFieldProgram? = nil) throws -> [simd_double4x4] {
            let result = try run(nodes + [("Do", kind, options, fields)], links + ["Copies.Geometry > Do.Geometry", "Do.Geometry > Out.Geometry"])
            XCTAssertEqual(result.mesh.faceCount, 0, "Copies stay shared")
            return result.instanceSets.flatMap { $0.placements.map { $0.localMatrix.placementMatrix } }
        }
        let right = GraphSketch.selecting(.greaterThan, axis: .x, 0.5)
        let moved = try placed(.translateInstances, ["translation": .vec3([0, 2, 0]), "local": .bool(false)], right)
        XCTAssertEqual(moved.map(\.columns.3.y), [0, 0, 2])
        let big = try placed(.scaleInstances, ["scale": .vec3([1, 3, 1])])
        for m in big { XCTAssertEqual(simd_length(m.columns.1), 3, accuracy: 1e-5) }
        let turned = try placed(.rotateInstances, ["rotation": .vec3([0, 0, 90]), "local": .bool(false)])
        for (m, x) in zip(turned, [-1.0, 0, 1]) {
            XCTAssertEqual(m.columns.3.x, x, accuracy: 1e-6)
            XCTAssertEqual(abs(m.columns.1.x), 1, accuracy: 1e-5)
        }
        XCTAssertThrowsError(try placed(.scaleInstances, ["scale": .vec3([1, 0, 1])])) { XCTAssertTrue($0.localizedDescription.contains("scales a copy to nothing")) }
        // Explicit host-space pivots orbit. Older graphs without a pivot still turn in place.
        let orbit = try placed(.rotateInstances, ["rotation": .vec3([0, 0, 90]), "local": .bool(false), "pivot": .vec3([1, 0, 0])])
        for (m, y) in zip(orbit, [-2.0, -1, 0]) {
            XCTAssertEqual(m.columns.3.y, y, accuracy: 1e-6)
            XCTAssertEqual(m.columns.3.x, 1, accuracy: 1e-6)
        }
        let local = try placed(.rotateInstances, ["rotation": .vec3([0, 0, 90]), "pivot": .vec3([1, 0, 0])], right)
        XCTAssertEqual(local[2].columns.3.y, -1, accuracy: 1e-6)
        XCTAssertEqual(local[2].columns.3.x, 2, accuracy: 1e-6)
        XCTAssertEqual(local[0].columns.3.x, -1, accuracy: 1e-6)
        let scaled = try placed(.scaleInstances, ["scale": .vec3([2, 1, 1]), "pivot": .vec3([1, 0, 0]), "local": .bool(false)])
        XCTAssertEqual(scaled.map(\.columns.3.x), [-3,-1,1])
        let stepped = try XCTUnwrap(GeometryNodeKind.scaleInstances.fieldStarters.first { $0.title == "Stepped Heights" })
        let heights = try placed(.scaleInstances, [:], stepped.program)
        XCTAssertEqual(heights.map(\.columns.1.y), [1,1.5,2])
        XCTAssertEqual(heights.map(\.columns.3.y), [0,0.25,0.5])
        XCTAssertEqual(heights.map(\.columns.0.x), [1,1,1])
        let fan = try XCTUnwrap(GeometryNodeKind.rotateInstances.fieldStarters.first { $0.title == "Fan at the Base" })
        let hinged = try placed(.rotateInstances, [:], fan.program)
        for (m, x) in zip(hinged, [-1.0, 0, 1]) {
            let foot = m * SIMD4<Double>(0,-0.5,0,1)
            XCTAssertEqual(foot.y, -0.5, accuracy: 1e-6)
            XCTAssertEqual(foot.x, x, accuracy: 1e-6)
        }
        let perCopy = GeometryFieldProgram(nodes: [
            .init("place", .position), .init("grow", .constant, value: .vec3([2,1,1])),
            .init("factor", .constant, value: .float(2))
        ], outputs: ["pivot": "place", "axes": "grow", "scale": "factor"])
        let atSelf = try placed(.scaleInstances, ["local": .bool(false)], perCopy)
        XCTAssertEqual(atSelf.map(\.columns.3.x), [-1,0,1])
        XCTAssertEqual(atSelf.map(\.columns.0.x), [4,4,4])
        XCTAssertEqual(atSelf.map(\.columns.1.y), [2,2,2])
        let flat = GeometryFieldProgram(nodes: [.init("bad", .constant, value: .vec3([1,0,1]))], outputs: ["axes":"bad"])
        XCTAssertThrowsError(try placed(.scaleInstances, [:], flat))
        let kept = try placed(.deleteGeometry, ["domain": .string("instance")], right)
        XCTAssertEqual(kept.count, 2)
    }

    // MARK: Field math

    func testFieldMathValues() throws {
        func value(_ op: GeometryFieldOperation, _ inputs: [String: NodeValue], key: String? = nil) throws -> NodeValue? {
            let program = GeometryFieldProgram(nodes: inputs.map { .init($0.key, .constant, value: $0.value) }
                + [.init("out", op, inputs: Dictionary(uniqueKeysWithValues: inputs.keys.map { ($0, $0) }), key: key)], outputs: ["r": "out"])
            return try GeometryFieldInterpreter.evaluate(program, positions: [[1, 2, 3]], ids: [1]).value("r", at: 0)
        }
        func number(_ op: GeometryFieldOperation, _ inputs: [String: Double], key: String? = nil) throws -> Double {
            try XCTUnwrap(try value(op, inputs.mapValues { .float($0) }, key: key)?.floatValue)
        }
        XCTAssertEqual(try number(.sine, ["value": .pi / 6]), 0.5, accuracy: 1e-12)
        XCTAssertEqual(try number(.cosine, ["value": .pi / 3]), 0.5, accuracy: 1e-12)
        XCTAssertEqual(try number(.power, ["a": 2, "b": 10]), 1024)
        XCTAssertEqual(try number(.modulo, ["a": -1, "b": 3]), 2, "A pattern repeats evenly through zero")
        XCTAssertEqual(try number(.floor, ["value": -1.5]), -2)
        XCTAssertEqual(try number(.absolute, ["value": -1.5]), 1.5)
        XCTAssertEqual(try number(.clamp, ["value": 9, "low": 0, "high": 4]), 4)
        let quarter = ["value": 0.25, "fromLow": 0, "fromHigh": 1, "toLow": 0, "toHigh": 1]
        XCTAssertEqual(try number(.mapRange, quarter), 0.25)
        XCTAssertEqual(try number(.mapRange, quarter, key: "smooth"), 0.15625, accuracy: 1e-12)
        XCTAssertEqual(try number(.mapRange, quarter, key: "smoother"), 0.103515625, accuracy: 1e-12)
        XCTAssertEqual(try value(.dot, ["a": .vec3([1, 2, 3]), "b": .vec3([4, 5, 6])]), .float(32))
        XCTAssertEqual(try value(.cross, ["a": .vec3([1, 0, 0]), "b": .vec3([0, 1, 0])]), .vec3([0, 0, 1]))
        XCTAssertEqual(try value(.normalize, ["vector": .vec3([0, 3, 4])]), .vec3([0, 0.6, 0.8]))
        XCTAssertEqual(try value(.normalize, ["vector": .vec3(.zero)]), .vec3(.zero))
        XCTAssertEqual(try value(.scaleVector, ["vector": .vec3([1, 2, 3]), "scale": .float(2)]), .vec3([2, 4, 6]))
        // Inputs without an answer are explained, so they never reach the mesh.
        for (op, inputs, part) in [(GeometryFieldOperation.power, ["a": -1.0, "b": 0.5], "no usable result"), (.modulo, ["a": 1, "b": 0], "Division by zero"),
                                   (.power, ["a": 1e300, "b": 9], "no usable result")] {
            XCTAssertThrowsError(try value(op, inputs.mapValues { .float($0) })) { XCTAssertTrue($0.localizedDescription.contains(part)) }
        }
        XCTAssertThrowsError(try value(.cross, ["a": .float(1), "b": .vec3(.one)]))
        XCTAssertThrowsError(try value(.mapRange, quarter.mapValues { .float($0) }, key: "wobbly"))
    }

    func testNoiseAndVoronoiDependOnPlaceAndSeed() throws {
        func sample(_ op: GeometryFieldOperation, seed: Int, _ points: [SIMD3<Double>]) throws -> [Double] {
            let program = GeometryFieldProgram(nodes: [.init("p", .position), .init("s", .constant, value: .float(1.7)), .init("seed", .constant, value: .int(seed)),
                .init("n", op, inputs: ["vector": "p", "scale": "s", "seed": "seed"])], outputs: ["r": "n"])
            let result = try GeometryFieldInterpreter.evaluate(program, positions: points, ids: points.indices.map { UInt64($0 + 1) })
            return points.indices.map { result.value("r", at: $0)?.floatValue ?? .nan }
        }
        let points = (0..<400).map { i -> SIMD3<Double> in
            let x = Double(i % 20) * 0.31 - 3, y = Double(i / 20) * 0.27 - 2, z = Double(i % 7) * 0.4
            return SIMD3(x, y, z)
        }
        for op in [GeometryFieldOperation.noise, .voronoi] {
            let a = try sample(op, seed: 1, points)
            XCTAssertEqual(a, try sample(op, seed: 1, points))
            XCTAssertEqual(a.reversed(), try sample(op, seed: 1, points.reversed()), "The value belongs to the place, not the order")
            XCTAssertNotEqual(a, try sample(op, seed: 2, points))
            XCTAssertTrue(a.allSatisfy(\.isFinite))
            XCTAssertGreaterThan(a.max()! - a.min()!, 0.3)
            let near = try sample(op, seed: 1, points.map { $0 + SIMD3(repeating: 1e-6) })
            for (x, y) in zip(a, near) { XCTAssertEqual(x, y, accuracy: 1e-4) }
        }
    }

    func testEveryStarterFieldRuns() throws {
        let grid = MeshHandle.plane(width: 2, depth: 2, segX: 4, segZ: 4)
        for kind in GeometryNodeKind.allCases {
            for starter in kind.fieldStarters where !starter.program.nodes.contains(where: { $0.op.looksUpObject || $0.op == .curveParameter }) {
                let types = try starter.program.nodeTypes()
                for (port, node) in starter.program.outputs where kind.fieldOutputs[port] != nil {
                    XCTAssertTrue(types[node] == kind.fieldOutputs[port], "\(kind) \(starter.title) \(port)")
                }
                XCTAssertNoThrow(try GeometryFieldInterpreter.evaluate(starter.program, mesh: grid, domain: .face), "\(kind) \(starter.title)")
            }
            if kind.needsSceneGraph { XCTAssertNoThrow(try GeometryNodeGraph(nodes: [.fresh(kind)]).validateForEvaluation(), kind.rawValue) }
            XCTAssertEqual(Set(kind.parameterList.map(\.key)).count, kind.parameterList.count)
        }
    }
}
