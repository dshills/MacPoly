import XCTest
import simd
import PolyCore
@testable import PolyEvaluation

/// Object Curve and Object Info against what the source itself shows, with parents that scale, turn and mirror.
final class NodesFixObjectCurveTests: XCTestCase {
    private var scene = DocumentSnapshot.makeEmpty()

    override func setUp() { scene = .makeEmpty() }

    private func apply(_ command: DocumentCommand) throws {
        scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    private func place(_ translation: SIMD3<Double> = .zero, turn: Double = 0, about axis: SIMD3<Double> = [0, 0, 1], scale: SIMD3<Double> = .one) -> Transform {
        Transform(translation: translation, rotation: Quatd(axis: simd_normalize(axis), angleDegrees: turn), scale: scale)
    }

    private func add(_ name: String, _ transform: Transform, parent: ObjectID? = nil, size: SIMD3<Double> = .one) throws -> ObjectID {
        let mesh = MeshHandle.cube(size: size)
        let object = SceneObject(name: name, collectionID: scene.rootCollectionID, parentID: parent, transform: transform, kind: .mesh(.init(meshID: mesh.meshID)))
        try apply(.addObject(object: object, mesh: mesh))
        return object.id
    }

    /// Four sides, a bend, a tilt and uneven radii, so every wrong turn or size shows.
    private var bent: CurveSource {
        .init(points: [CurvePoint([0, 0, 0], tilt: 0.3), CurvePoint([1, 0.4, 0.2], radius: 1.5, tilt: 0.7), CurvePoint([2, 0, 1], tilt: 1.2)],
              basis: .poly, bevelRadius: 0.08, profileSides: 4)
    }

    private func addCurve(_ source: CurveSource, _ transform: Transform, parent: ObjectID? = nil) throws -> ObjectID {
        let object = SceneObject(name: "Path", collectionID: scene.rootCollectionID, parentID: parent, transform: transform, kind: .mesh(.init(meshID: MeshID())))
        try apply(.addGeometry(object: object, source: .curve(source)))
        return object.id
    }

    private func world(_ id: ObjectID) throws -> [SIMD3<Double>] {
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full)
        XCTAssertEqual(packet.diagnostics.filter { $0.severity == .error }.map(\.message), [])
        let item = try XCTUnwrap(packet.instances.first { $0.objectID == id })
        let mesh = try XCTUnwrap(packet.meshes[item.contentKey]).meshHandle, matrix = try XCTUnwrap(packet.worldMatrices[id])
        return mesh.places.map(matrix.transformPoint)
    }

    private func same(_ a: [SIMD3<Double>], _ b: [SIMD3<Double>], _ note: String, line: UInt = #line) {
        XCTAssertEqual(a.count, b.count, note, line: line)
        let far = a.map { p in b.map { simd_distance(p, $0) }.min() ?? .infinity }.max() ?? .infinity
        XCTAssertLessThan(far, 1e-5, note, line: line)
    }

    private func sweep(_ curve: ObjectID, space: String) -> GeometryNodeGraph {
        GraphSketch(nodes: [("Curve", .objectCurve, ["object": .string(curve.uuidString), "space": .string(space)], nil),
                            ("Mesh", .curveToMesh, ["sides": .int(4)], nil), ("Out", .groupOutput, [:], nil)],
                    links: ["Curve.Curve > Mesh.Curve", "Mesh.Geometry > Out.Geometry"]).graph()
    }

    private var places: [(String, Transform)] {
        [("plain", place()), ("scaled", place([1, 2, 3], scale: .init(repeating: 3))), ("turned", place([1, 0, 0], turn: 70, about: [1, 2, 0.5])),
         ("upright", place(turn: 90)), ("mirrored", place(scale: [-1, 1, 1])),
         ("mirrored, turned and scaled", place([0, 1, 0], turn: 40, about: [1, 1, 0], scale: [2, 2, -2]))]
    }

    func testAnObjectCurveMatchesTheCurveInTheScene() throws {
        for (hostName, hostPlace) in places {
            for (parentName, parentPlace) in places {
                scene = .makeEmpty()
                let parent = try add("Parent", parentPlace), path = try addCurve(bent, place([0.5, 0, 0], turn: 20), parent: parent)
                let host = try add("Host", hostPlace)
                try apply(.setGeometryGraph(objectID: host, graph: sweep(path, space: "relative")))
                same(try world(host), try world(path), "host \(hostName), parent \(parentName)")
            }
        }
    }

    func testAnObjectCurveInItsOwnSpaceIgnoresBothPlaces() throws {
        for (name, transform) in places {
            scene = .makeEmpty()
            let parent = try add("Parent", transform), path = try addCurve(bent, place([4, 0, 0]), parent: parent)
            let host = try add("Host", .identity)
            try apply(.setGeometryGraph(objectID: host, graph: sweep(path, space: "original")))
            same(try world(host), try bent.generateMesh().places, name)
        }
    }

    func testObjectInfoUnderScaledTurnedAndMirroredParents() throws {
        for (hostName, hostPlace) in places {
            for (parentName, parentPlace) in places {
                scene = .makeEmpty()
                let parent = try add("Parent", parentPlace), source = try add("Source", place([0.5, 0, 0], turn: 20), parent: parent, size: [1, 2, 3])
                let hostParent = try add("Host parent", hostPlace), host = try add("Host", place([0, 1, 0]), parent: hostParent)
                for space in ["relative", "original"] {
                    try apply(.setGeometryGraph(objectID: host, graph: GraphSketch(
                        nodes: [("Read", .objectInfo, ["object": .string(source.uuidString), "asInstance": .bool(false), "space": .string(space)], nil), ("Out", .groupOutput, [:], nil)],
                        links: ["Read.Geometry > Out.Geometry"]).graph()))
                    let matrix = scene.worldMatrix(objectID: host)
                    let wanted = space == "relative" ? try world(source) : MeshHandle.cube(size: [1, 2, 3]).places.map(matrix.transformPoint)
                    same(try world(host), wanted, "\(space), host \(hostName), parent \(parentName)")
                }
            }
        }
    }

    func testThicknessFollowsScaleAndTiltFollowsMirroring() throws {
        XCTAssertEqual(try bent.transformed(by: place(scale: .init(repeating: 3)).matrix).bevelRadius, 0.24, accuracy: 1e-12)
        XCTAssertEqual(try bent.transformed(by: place(scale: [1, 2, 4]).matrix).bevelRadius, 0.16, accuracy: 1e-12)
        // Moving changes nothing else.
        var moved = bent
        for i in moved.points.indices { moved.points[i].position += [1, 2, 3] }
        XCTAssertEqual(try bent.transformed(by: place([1, 2, 3]).matrix), moved)
        // The flat circle node lies down without turning its profile, as before.
        let flat = try GeometryCurveSet.circle(radius: 1, thickness: 0.1, flat: true).splines[0]
        XCTAssertEqual(flat.bevelRadius, 0.1)
        XCTAssertTrue(flat.points.allSatisfy { $0.tilt == 0 })
        XCTAssertEqual(abs(try flat.frames()[0].normal.y), 1, accuracy: 1e-6)
    }
}
