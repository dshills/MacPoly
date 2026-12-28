import CryptoKit
import XCTest
import simd
import PolyCore
@testable import PolyEvaluation

final class GeometrySceneNodeTests: XCTestCase {
    private var scene = DocumentSnapshot.makeEmpty()

    override func setUp() { scene = .makeEmpty() }

    @discardableResult
    private func apply(_ command: DocumentCommand) throws -> DocumentSnapshot {
        scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
        return scene
    }

    private func add(_ name: String, _ mesh: MeshHandle, at place: SIMD3<Double> = .zero, in group: CollectionID? = nil, material: MaterialID? = nil) throws -> ObjectID {
        let object = SceneObject(name: name, collectionID: group ?? scene.rootCollectionID, transform: Transform(translation: place),
                                 kind: .mesh(.init(meshID: mesh.meshID, materialSlots: material.map { [$0] } ?? [])))
        try apply(.addObject(object: object, mesh: mesh))
        return object.id
    }

    private func addCurve(_ name: String, _ points: [SIMD3<Double>], at place: SIMD3<Double> = .zero) throws -> ObjectID {
        let object = SceneObject(name: name, collectionID: scene.rootCollectionID, transform: Transform(translation: place), kind: .mesh(.init(meshID: MeshID())))
        try apply(.addGeometry(object: object, source: .curve(.init(points: points.map { CurvePoint($0) }, basis: .poly))))
        return object.id
    }

    private func reads(_ kind: GeometryNodeKind, _ settings: [String: NodeValue]) -> GeometryNodeGraph {
        GraphSketch(nodes: [("Read", kind, settings, nil), ("Out", .groupOutput, [:], nil)], links: ["Read.Geometry > Out.Geometry"]).graph()
    }

    private struct Shown {
        var key = "", errors: [String] = [], bounds = BoundingBox3d.empty, triangles = 0, copies = 0, slots: [MaterialID?] = [], base = 0
    }

    private func show(_ id: ObjectID, _ evaluator: SceneEvaluator, clip: ClipID? = nil, frame: Int = 0) -> Shown {
        let packet = evaluator.evaluate(snapshot: scene, clipID: clip, frame: frame)
        defer { withExtendedLifetime(packet) {} }
        var out = Shown()
        out.errors = packet.diagnostics.filter { $0.severity != .info }.map(\.message)
        for item in packet.instances where item.objectID == id {
            guard let mesh = packet.meshes[item.contentKey] else { continue }
            out.key = item.contentKey
            out.slots = item.materialSlots
            out.base = mesh.meshHandle.faceCount
            if mesh.meshHandle.faceCount > 0 { out.bounds = out.bounds.union(mesh.meshHandle.bounds) }
            out.triangles += mesh.triangleCount
        }
        for batch in packet.instanceBatches where batch.prototype.objectID == id {
            guard let mesh = packet.meshes[batch.prototype.contentKey] else { continue }
            out.slots = batch.prototype.materialSlots
            out.copies += batch.placements.count
            for p in batch.placements {
                let m = p.localMatrix.placementMatrix
                for v in mesh.meshHandle.places { let q = m * SIMD4(v, 1); out.bounds = out.bounds.union(BoundingBox3d(min: q.xyz, max: q.xyz)) }
                out.triangles += mesh.triangleCount
            }
        }
        return out
    }

    func testAnotherObjectComesInAndEveryChangeToItShows() throws {
        let source = try add("Source", .cube(size: .one), at: [5, 0, 0])
        let host = try add("Host", .cube(size: [0.1, 0.1, 0.1]), at: [1, 0, 0])
        let evaluator = SceneEvaluator()
        for shared in [true, false] {
            try apply(.setGeometryGraph(objectID: host, graph: reads(.objectInfo, ["object": .string(source.uuidString), "asInstance": .bool(shared)])))
            var seen = show(host, evaluator)
            XCTAssertEqual(seen.errors, [])
            XCTAssertEqual(seen.copies, shared ? 1 : 0)
            XCTAssertEqual(seen.bounds.min.x, 3.5, accuracy: 1e-6, "Relative to the reading object")

            // Move the source, then the reader, then edit, then give the source a modifier. One evaluator keeps its caches.
            try apply(.setTransform(objectID: source, transform: Transform(translation: [8, 0, 0])))
            seen = show(host, evaluator)
            XCTAssertEqual(seen.bounds.min.x, 6.5, accuracy: 1e-6)
            try apply(.setTransform(objectID: host, transform: Transform(translation: [0, 0, 0])))
            XCTAssertEqual(show(host, evaluator).bounds.min.x, 7.5, accuracy: 1e-6)
            let id = try XCTUnwrap(scene.objects[source]?.kind.meshData?.meshID)
            try apply(.replaceMesh(meshID: id, newMesh: .cube(id: id, size: [3, 1, 1]), label: "Widen"))
            XCTAssertEqual(show(host, evaluator).bounds.min.x, 6.5, accuracy: 1e-6)
            let array = ModifierSpec(kind: .array(count: 3, offset: [0, 5, 0], rotationDegrees: .zero, scale: .one))
            try apply(.addModifier(objectID: source, modifier: array))
            XCTAssertEqual(show(host, evaluator).bounds.max.y, 10.5, accuracy: 1e-6)
            XCTAssertEqual(show(host, evaluator).key, show(host, SceneEvaluator()).key)
            try apply(.removeModifier(objectID: source, modifierID: array.id))
            try apply(.replaceMesh(meshID: id, newMesh: .cube(id: id, size: .one), label: "Back"))
            try apply(.setTransform(objectID: source, transform: Transform(translation: [5, 0, 0])))
            try apply(.setTransform(objectID: host, transform: Transform(translation: [1, 0, 0])))
        }
        // Its own space ignores where the source stands, and moving it costs nothing.
        try apply(.setGeometryGraph(objectID: host, graph: reads(.objectInfo, ["object": .string(source.uuidString), "space": .string("original"), "asInstance": .bool(false)])))
        let still = show(host, evaluator)
        XCTAssertEqual(still.bounds.min.x, -0.5, accuracy: 1e-9)
        try apply(.setTransform(objectID: source, transform: Transform(translation: [0, 9, 0])))
        XCTAssertEqual(show(host, evaluator).key, still.key)
    }

    func testObjectInfoKeepsLooseVerticesInBothSpacesAndThroughRealization() throws {
        let vertices = [SIMD3<Double>(0, 0, 0), [1, 0, 0], [0, 2, 0], [0.25, 0.25, 3]]
        let mesh = try MeshHandle.buildFromRaw(positions: vertices, faceCornerCounts: [], faceVertexIndices: []).get().mesh
        let host = Transform(translation: [-1, 3, 2], rotation: .fromEulerXYZDegrees([12, 23, 34]),
                             scale: [0.5, 1.25, 1.5]).matrix
        let source = Transform(translation: [3, -2, 4], rotation: .fromEulerXYZDegrees([45, -33, 70]),
                               scale: [-1.5, 0.75, 2]).matrix
        let object = ObjectID()
        var given = GeometryNodeScene(hostWorld: host)
        given.objects[object] = .init(name: "Points", mesh: mesh, world: source)
        for space in ["original", "relative"] {
            for shared in [true, false] {
                let graph = reads(.objectInfo, ["object": .string(object.uuidString),
                                                "space": .string(space), "asInstance": .bool(shared)])
                let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: .cube(), scene: given).get()
                XCTAssertEqual(result.instanceSets.count, shared ? 1 : 0)
                let output: MeshHandle
                if shared {
                    XCTAssertEqual(result.mesh.vertexCount, 0)
                    let set = try XCTUnwrap(result.instanceSets.first)
                    XCTAssertEqual(set.placements.count, 1)
                    let realized = try GeometryInstanceSet.realize([set])
                    XCTAssertEqual(realized.sources.map(\.faces), [0..<0])
                    output = realized.mesh
                } else {
                    output = result.mesh
                }
                XCTAssertEqual(output.faceCount, 0)
                XCTAssertEqual(output.vertexCount, vertices.count)
                for (input, point) in zip(vertices, output.places) {
                    let expected = (space == "relative" ? source : host) * SIMD4(input, 1)
                    XCTAssertEqual(simd_distance(host * SIMD4(point, 1), expected), 0, accuracy: shared ? 1e-5 : 1e-10)
                }
            }
        }

        let read = reads(.objectInfo, ["object": .string(object.uuidString), "space": .string("relative")])
        given.hostWorld.columns.0 = .zero
        XCTAssertThrowsError(try GeometryNodeEvaluator.evaluate(graph: read, inputMesh: .cube(), scene: given).get())
        XCTAssertEqual(mesh.places, vertices)
    }

    func testReflectedObjectInfoPreservesCornerDataAndOrientsNormalsWithFaces() throws {
        let uv: [SIMD2<Float>] = [[0, 0], [1, 0], [1, 1], [0.1, 0], [0.9, 1], [0, 1]]
        let colors = uv.map { SIMD4<Float>($0.x, $0.y, 0, 1) }
        let mesh = try MeshHandle.buildFromRaw(
            positions: [[0, 0, 0], [1, 0, 0], [1, 1, 0], [0, 1, 0]],
            faceCornerCounts: [3, 3], faceVertexIndices: [0, 1, 2, 0, 2, 3],
            cornerUVs: uv, cornerNormals: Array(repeating: [0.6, 0, 0.8], count: 6),
            faceMaterialSlots: [2, 4]).get().mesh
            .addingUVLayer(name: "Detail", coordinates: Array(uv.reversed()))
            .addingColorLayer(name: "Tint", colors: colors)
        let original = mesh.contentHashHex
        let id = ObjectID()
        var given = GeometryNodeScene()
        given.objects[id] = .init(name: "Patch", mesh: mesh, world: Transform(scale: [-2, 1, 0.5]).matrix)
        for shared in [true, false] {
            let graph = reads(.objectInfo, ["object": .string(id.uuidString), "space": .string("relative"), "asInstance": .bool(shared)])
            let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: .cube(), scene: given).get()
            let output: MeshHandle
            if shared {
                let set = try XCTUnwrap(result.instanceSets.first)
                XCTAssertTrue(set.prototype === mesh)
                XCTAssertThrowsError(try GeometryInstanceSet.realize([set], maxTriangles: 1))
                output = try GeometryInstanceSet.realize([set], maxTriangles: 2).mesh
            } else {
                output = result.mesh
            }
            XCTAssertEqual(output.validate().status, .ok)
            XCTAssertEqual(output.places, [[0, 0, 0], [-2, 0, 0], [-2, 1, 0], [0, 1, 0]])
            XCTAssertEqual(output.corners.map(\.id), mesh.corners.map(\.id))
            XCTAssertEqual(output.corners.map(\.vertexID), mesh.corners.map(\.vertexID))
            XCTAssertEqual(output.corners.map(\.edgeID), mesh.corners.map(\.edgeID))
            XCTAssertEqual(output.faces.map(\.materialSlot), [2, 4])
            XCTAssertEqual(output.cornerColors(), colors)
            for layer in mesh.uvLayers {
                XCTAssertEqual(output.uvCoordinates(layerID: layer.id), mesh.uvCoordinates(layerID: layer.id))
            }
            // The oriented area is now -Z. The tilted custom normal stays
            // perpendicular to the reflected tangent (-1.6, 0, -0.3).
            for face in output.faces { XCTAssertEqual(output.faceNormal(faceID: face.id), [0, 0, -1]) }
            let expected = simd_normalize(SIMD3<Float>(0.3, 0, -1.6))
            for corner in output.corners {
                let n = corner.splitNormal
                XCTAssertEqual(simd_distance([n.x, n.y, n.z], expected), 0, accuracy: 1e-6)
            }
        }
        XCTAssertEqual(mesh.contentHashHex, original)
    }

    func testOnlyRelativeObjectInfoChangesReflectionWindingAcrossNestedCopies() throws {
        let cube = MeshHandle.cube(size: .one)
        let mirror = Transform(scale: [-1, 1, 1]).matrix
        let id = ObjectID(), group = CollectionID()
        var given = GeometryNodeScene()
        let source = GeometryNodeScene.Source(name: "Source", mesh: cube, world: mirror)
        given.objects[id] = source
        given.collections[group] = [source]
        let read: [String: NodeValue] = ["object": .string(id.uuidString), "asInstance": .bool(true), "space": .string("relative")]
        let copy = try GeometryNodeEvaluator.evaluate(graph: reads(.objectInfo, read), inputMesh: .cube(), scene: given).get()
        XCTAssertEqual(try GeometryInstanceSet.realize(copy.instanceSets).mesh.volume, -1, accuracy: 1e-9)

        // The generic transform and collection paths still correct winding.
        let collection = reads(.collectionInfo, ["collection": .string(group.uuidString), "asInstance": .bool(false), "space": .string("relative")])
        let collected = try GeometryNodeEvaluator.evaluate(graph: collection, inputMesh: .cube(), scene: given).get()
        XCTAssertEqual(collected.mesh.volume, 1, accuracy: 1e-9)
        let graph = GraphSketch(nodes: [
            ("Read", .objectInfo, read, nil), ("Move", .translateInstances, ["translation": .vec3([3, 0, 0]), "local": .bool(false)], nil),
            ("Mirror", .transform, ["scale": .vec3([-1, 1, 1])], nil),
            ("Realize", .realizeInstances, [:], nil), ("Out", .groupOutput, [:], nil)
        ], links: ["Read.Geometry > Move.Geometry", "Move.Geometry > Mirror.Geometry",
                   "Mirror.Geometry > Realize.Geometry", "Realize.Geometry > Out.Geometry"]).graph()
        let transformed = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: .cube(), scene: given).get()
        XCTAssertEqual(transformed.mesh.volume, -1, accuracy: 1e-9)
        XCTAssertEqual(transformed.mesh.bounds.center.x, -3, accuracy: 1e-9)

        // Two reflected Object Info boundaries cancel. An ordinary reflected
        // placement nested inside one such boundary still corrects its own sign.
        let ordinary = try GeometryInstanceSet(prototype: cube, placements: [.init(localMatrix: .init(placement: mirror), stableID: 1)])
        for (inner, volume) in [(copy.instanceSets, 1.0), ([ordinary], -1.0)] {
            given.objects[id] = .init(name: "Nested", mesh: .empty(), instanceSets: inner, world: mirror)
            let outer = try GeometryNodeEvaluator.evaluate(graph: reads(.objectInfo, read), inputMesh: .cube(), scene: given).get()
            XCTAssertEqual(try GeometryInstanceSet.realize(outer.instanceSets).mesh.volume, volume, accuracy: 1e-9)
        }
    }

    func testDirectObjectInfoRejectsOverBudgetMeshesAndSkipsEmptySources() throws {
        let id = ObjectID()
        var given = GeometryNodeScene()
        let graph = reads(.objectInfo, ["object": .string(id.uuidString), "asInstance": .bool(false)])
        given.objects[id] = .init(name: "Empty", mesh: .empty(), world: matrix_identity_double4x4)
        let empty = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: .cube(), scene: given).get()
        XCTAssertEqual(empty.mesh.vertexCount, 0)
        XCTAssertTrue(empty.instanceSets.isEmpty)
        given.objects[id] = .init(name: "Cube", mesh: .cube(), world: matrix_identity_double4x4)
        XCTAssertThrowsError(try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: .cube(), maxTriangles: 11, scene: given).get())
        let fits = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: .cube(), maxTriangles: 12, scene: given).get()
        XCTAssertEqual(fits.mesh.faceCount, 6)
    }

    func testNonMeshObjectStillRefusesAndMixedCollectionKeepsLooseVertices() throws {
        let host = try add("Reader", .cube(size: .one))
        let empty = SceneObject(name: "Anchor", collectionID: scene.rootCollectionID, kind: .empty)
        try apply(.addObject(object: empty))
        let read = reads(.objectInfo, ["object": .string(empty.id.uuidString)])
        let matrices = [host: matrix_identity_double4x4, empty.id: matrix_identity_double4x4]
        XCTAssertThrowsError(try GeometryNodeScene.resolve(graph: read, host: host, snapshot: scene, matrices: matrices,
                                                          finished: { _ in XCTFail("A non-mesh cannot supply geometry"); return nil },
                                                          remap: { mesh, _ in mesh })) { error in
            XCTAssertTrue(error.localizedDescription.contains("needs an object with geometry"))
        }

        let group = CollectionID()
        let points = try MeshHandle.buildFromRaw(positions: [[0, 0, 0], [0, 2, 1]],
                                                 faceCornerCounts: [], faceVertexIndices: []).get().mesh
        var given = GeometryNodeScene()
        given.collections[group] = [
            .init(name: "Cloud", mesh: points, world: Transform(translation: [5, 0, 1]).matrix),
            .init(name: "Solid", mesh: .cube(), world: matrix_identity_double4x4)
        ]
        let graph = reads(.collectionInfo, ["collection": .string(group.uuidString), "asInstance": .bool(false)])
        let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: .cube(), scene: given).get()
        XCTAssertEqual(result.mesh.faceCount, 6)
        XCTAssertEqual(result.mesh.vertexCount, 10)
        XCTAssertEqual(Array(result.mesh.places.prefix(2)), [[5, 0, 1], [5, 2, 2]])
    }

    func testPointOnlyRealizationChecksTheRangeAndMemoryBeforeCopying() throws {
        let points = (0..<4096).map { SIMD3<Double>(Double($0), 0, 0) }
        let mesh = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: [], faceVertexIndices: []).get().mesh
        let copies = (0..<8192).map { RenderPlacement(localMatrix: matrix_identity_float4x4, stableID: UInt64($0)) }
        let set = try GeometryInstanceSet(prototype: mesh, placements: copies)
        XCTAssertThrowsError(try GeometryInstanceSet.realize([set])) { error in
            XCTAssertTrue(error.localizedDescription.contains("memory limit"))
        }
        XCTAssertThrowsError(try GeometryInstanceSet.realize([set], count: 0))
        XCTAssertThrowsError(try GeometryInstanceSet.realize([set], count: 1, maxTriangles: 0))
        XCTAssertThrowsError(try GeometryInstanceSet.realize([]))
        let slice = try GeometryInstanceSet.realize([set], start: 3, count: 2)
        XCTAssertEqual(slice.mesh.vertexCount, 2 * points.count)
        XCTAssertEqual(slice.mesh.faceCount, 0)
        XCTAssertEqual(slice.sources.map(\.stableID), [3, 4])
    }

    func testAnAnimatedSourceUpdatesTheReader() throws {
        let source = try add("Source", .cube(size: .one)), host = try add("Host", .cube(size: .one))
        try apply(.setGeometryGraph(objectID: host, graph: reads(.objectInfo, ["object": .string(source.uuidString), "asInstance": .bool(false)])))
        let clip = AnimationClip(name: "Move", endFrame: 10)
        try apply(.createClip(clip: clip))
        try apply(.setPropertyAnimation(.init(curves: [.init(clipID: clip.id, target: .init(source.rawValue, .locationX), keys: [
            .init(tick: 0, value: .scalar(0), interpolation: .linear), .init(tick: clip.tick(atFrame: 10), value: .scalar(10), interpolation: .linear)])])))
        let evaluator = SceneEvaluator()
        XCTAssertEqual(show(host, evaluator, clip: clip.id, frame: 0).bounds.max.x, 0.5, accuracy: 1e-6)
        XCTAssertEqual(show(host, evaluator, clip: clip.id, frame: 5).bounds.max.x, 5.5, accuracy: 1e-6)
    }

    func testACollectionFollowsItsMembers() throws {
        let group = CollectionID()
        try apply(.createCollection(name: "Rocks", id: group))
        let host = try add("Host", .cube(size: .one))
        let graph = reads(.collectionInfo, ["collection": .string(group.uuidString)])
        try apply(.setGeometryGraph(objectID: host, graph: graph))
        let evaluator = SceneEvaluator()
        XCTAssertEqual(show(host, evaluator).copies, 0)
        XCTAssertEqual(show(host, evaluator).errors, [])
        let a = try add("A", .cube(size: .one), at: [3, 0, 0], in: group)
        _ = try add("B", .cube(size: .one), at: [0, 7, 0], in: group)
        let both = show(host, evaluator)
        XCTAssertEqual(both.copies, 2)
        XCTAssertEqual(both.bounds.max.y, 7.5, accuracy: 1e-6)
        try apply(.setTransform(objectID: a, transform: Transform(translation: [4, 0, 0])))
        XCTAssertEqual(show(host, evaluator).bounds.max.x, 4.5, accuracy: 1e-6)
        try apply(.deleteObjects(objectIDs: [a], keepChildren: false))
        XCTAssertEqual(show(host, evaluator).copies, 1)
    }

    func testMissingSourcesAndCirclesKeepTheMeshAndExplain() throws {
        let evaluator = SceneEvaluator()
        let a = try add("Lamp", .cube(size: .one)), b = try add("Table", .cube(size: .one)), c = try add("Room", .cube(size: .one))
        func reading(_ id: ObjectID) -> GeometryNodeGraph { reads(.objectInfo, ["object": .string(id.uuidString)]) }
        try apply(.setGeometryGraph(objectID: a, graph: reading(b)))
        XCTAssertEqual(show(a, evaluator).errors, [])
        try apply(.deleteObjects(objectIDs: [b], keepChildren: false))
        var seen = show(a, evaluator)
        XCTAssertEqual(seen.base, 6, "The mesh stays as it was")
        XCTAssertTrue(seen.errors.contains { $0.contains("Choose an object on “Read”") }, "\(seen.errors)")
        // A different problem on the same object gets its own message.
        try apply(.setGeometryGraph(objectID: a, graph: reads(.objectInfo, [:])))
        XCTAssertTrue(show(a, evaluator).errors.contains { $0.contains("Choose an object on “Read”") })

        try apply(.setGeometryGraph(objectID: a, graph: reading(c)))
        try apply(.setGeometryGraph(objectID: c, graph: reading(a)))
        seen = show(a, evaluator)
        XCTAssertEqual(seen.base, 6)
        XCTAssertTrue(seen.errors.contains { $0.contains("Lamp → Room → Lamp") }, "\(seen.errors)")
        XCTAssertEqual(show(c, evaluator).base, 6)
        try apply(.setGeometryGraph(objectID: a, graph: reading(a)))
        XCTAssertTrue(show(a, evaluator).errors.contains { $0.contains("Lamp → Lamp") })

        // An object inside the collection it reads.
        let group = CollectionID()
        try apply(.createCollection(name: "Set", id: group))
        let inside = try add("Inside", .cube(size: .one), in: group)
        try apply(.setGeometryGraph(objectID: inside, graph: reads(.collectionInfo, ["collection": .string(group.uuidString)])))
        XCTAssertTrue(show(inside, evaluator).errors.contains { $0.contains("Inside → Inside") })
        XCTAssertEqual(show(inside, evaluator).base, 6)
    }

    func testLongAndBranchingChainsStayBounded() throws {
        // Each object reads the previous one twice, so a careless walk doubles at every step.
        var last = try add("Seed", .cube(size: [0.1, 0.1, 0.1]))
        for i in 0..<60 {
            let next = try add("Step \(i)", .cube(size: .one))
            let graph = GraphSketch(nodes: [("A", .objectInfo, ["object": .string(last.uuidString), "asInstance": .bool(false)], nil),
                                            ("B", .objectInfo, ["object": .string(last.uuidString), "asInstance": .bool(false)], nil),
                                            ("Pick", .switchGeometry, [:], nil), ("Out", .groupOutput, [:], nil)],
                                    links: ["A.Geometry > Pick.GeometryA", "B.Geometry > Pick.GeometryB", "Pick.Geometry > Out.Geometry"]).graph()
            try apply(.setGeometryGraph(objectID: next, graph: graph))
            last = next
        }
        let start = Date()
        XCTAssertEqual(show(last, SceneEvaluator()).errors, [])
        XCTAssertLessThan(Date().timeIntervalSince(start), 20)
        for i in 60..<68 {
            let next = try add("Step \(i)", .cube(size: .one))
            try apply(.setGeometryGraph(objectID: next, graph: reads(.objectInfo, ["object": .string(last.uuidString)])))
            last = next
        }
        XCTAssertTrue(show(last, SceneEvaluator()).errors.contains { $0.contains("more than 64 objects") || $0.contains("until its own problem") })
    }

    func testCopiesOfCopiesRespectTheBudget() throws {
        let many = GraphSketch(nodes: [("In", .groupInput, [:], nil), ("Spots", .distributePointsOnFaces, ["count": .int(600_000)], nil),
                                       ("Shape", .primitiveCube, ["size": .float(0.01)], nil), ("Copies", .instanceOnPoints, [:], nil), ("Out", .groupOutput, [:], nil)],
                               links: ["In.Geometry > Spots.Geometry", "Spots.Points > Copies.Points", "Shape.Geometry > Copies.Instance", "Copies.Geometry > Out.Geometry"]).graph()
        let set = try GeometryInstanceSet(prototype: .cube(size: .one), placements: (0..<600_000).map { .init(localMatrix: matrix_identity_float4x4, stableID: UInt64($0 + 1)) })
        var given = GeometryNodeScene()
        let source = ObjectID()
        given.objects[source] = .init(name: "Crowd", mesh: .empty(), instanceSets: [set], world: matrix_identity_double4x4)
        let twice = GraphSketch(nodes: [("A", .objectInfo, ["object": .string(source.uuidString)], nil), ("B", .objectInfo, ["object": .string(source.uuidString)], nil),
                                        ("Both", .joinGeometry, [:], nil), ("Out", .groupOutput, [:], nil)],
                                links: ["A.Geometry > Both.GeometryA", "B.Geometry > Both.GeometryB", "Both.Geometry > Out.Geometry"]).graph()
        XCTAssertThrowsError(try GeometryNodeEvaluator.evaluate(graph: twice, inputMesh: .cube(size: .one), scene: given).get())
        XCTAssertNoThrow(try many.validateForEvaluation())
    }

    func testMaterialsComeAlong() throws {
        let red = MaterialResource(name: "Red"), blue = MaterialResource(name: "Blue")
        for item in [red, blue] { try apply(.createMaterial(material: item)) }
        let source = try add("Source", .cube(size: .one), material: red.id), host = try add("Host", .cube(size: .one), material: blue.id)
        for shared in [true, false] {
            let graph = GraphSketch(nodes: [("In", .groupInput, [:], nil), ("Read", .objectInfo, ["object": .string(source.uuidString), "asInstance": .bool(shared)], nil),
                                            ("Both", .joinGeometry, [:], nil), ("Out", .groupOutput, [:], nil)],
                                    links: ["In.Geometry > Both.GeometryA", "Read.Geometry > Both.GeometryB", "Both.Geometry > Out.Geometry"]).graph()
            try apply(.setGeometryGraph(objectID: host, graph: graph))
            let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0)
            XCTAssertEqual(packet.diagnostics.filter { $0.severity == .error }.map(\.message), [])
            var used: [MaterialID?] = []
            for item in packet.instances.filter({ $0.objectID == host }) + packet.instanceBatches.map(\.prototype).filter({ $0.objectID == host }) {
                let mesh = try XCTUnwrap(packet.meshes[item.contentKey]).meshHandle
                used += Set(mesh.faces.map(\.materialSlot)).sorted().map { item.materialSlots[Int($0)] }
            }
            XCTAssertEqual(Set(used), [red.id, blue.id], "shared: \(shared)")
            withExtendedLifetime(packet) {}
        }
    }

    func testObjectCurveFollowsTheCurveObject() throws {
        let path = try addCurve("Path", [[0, 0, 0], [0, 0, 4]], at: [2, 0, 0]), host = try add("Host", .cube(size: .one))
        let graph = GraphSketch(nodes: [("Curve", .objectCurve, ["object": .string(path.uuidString)], nil), ("Mesh", .curveToMesh, [:], nil), ("Out", .groupOutput, [:], nil)],
                                links: ["Curve.Curve > Mesh.Curve", "Mesh.Geometry > Out.Geometry"]).graph()
        try apply(.setGeometryGraph(objectID: host, graph: graph))
        let evaluator = SceneEvaluator()
        XCTAssertEqual(show(host, evaluator).bounds.max.z, 4, accuracy: 1e-6)
        XCTAssertEqual(show(host, evaluator).bounds.center.x, 2, accuracy: 1e-6)
        try apply(.setTransform(objectID: path, transform: Transform(translation: [3, 0, 0])))
        XCTAssertEqual(show(host, evaluator).bounds.center.x, 3, accuracy: 1e-6)
        try apply(.reviseGeometry(objectID: path, source: .curve(.init(points: [CurvePoint([0, 0, 0]), CurvePoint([0, 0, 9])], basis: .poly))))
        XCTAssertEqual(show(host, evaluator).bounds.max.z, 9, accuracy: 1e-6)
        try apply(.setGeometryGraph(objectID: host, graph: try graph.with("object", host)))
        XCTAssertTrue(show(host, evaluator).errors.contains { $0.contains("is not a curve") })
    }

    // MARK: Lookups

    func testNearestSurfaceRaycastAndSample() throws {
        var given = GeometryNodeScene()
        let floor = ObjectID()
        given.objects[floor] = .init(name: "Floor", mesh: .plane(width: 10, depth: 10, segX: 2, segZ: 2), world: Transform(translation: [0, 1, 0]).matrix)
        let key = floor.uuidString
        let program = GeometryFieldProgram(nodes: [
            .init("p", .position), .init("down", .constant, value: .vec3([0, -1, 0])), .init("up", .constant, value: .vec3([0, 1, 0])),
            .init("near", .nearestPosition, inputs: ["vector": "p"], key: key), .init("normal", .nearestNormal, inputs: ["vector": "p"], key: key),
            .init("gap", .nearestDistance, inputs: ["vector": "p"], key: key), .init("uv", .sampleNearest, inputs: ["vector": "p"], value: .string("uv"), key: key),
            .init("hit", .raycastHit, inputs: ["origin": "p", "direction": "down"], key: key), .init("miss", .raycastHit, inputs: ["origin": "p", "direction": "up"], key: key),
            .init("far", .raycastDistance, inputs: ["origin": "p", "direction": "down"], key: key), .init("spot", .raycastPosition, inputs: ["origin": "p", "direction": "down"], key: key),
            .init("short", .raycastHit, inputs: ["origin": "p", "direction": "down"], value: .float(1), key: key)
        ], outputs: Dictionary(uniqueKeysWithValues: ["near", "normal", "gap", "uv", "hit", "miss", "far", "spot", "short"].map { ($0, $0) }))
        let context = GeometryFieldContext(positions: [[1, 4, 2]], ids: [1])
        context.lookups = GeometrySurfaceLookups(given, maxTriangles: 1000)
        let r = try GeometryFieldInterpreter.evaluate(program, context: context, domain: .point, frame: 0)
        XCTAssertEqual(r.value("near", at: 0), NodeValue.vec3([1, 1, 2]))
        XCTAssertEqual(abs(r.value("normal", at: 0)?.vec3Value?.y ?? 0), 1, accuracy: 1e-9)
        XCTAssertEqual(r.value("gap", at: 0)?.floatValue ?? 0, 3, accuracy: 1e-9)
        XCTAssertEqual(r.value("hit", at: 0), .bool(true))
        XCTAssertEqual(r.value("miss", at: 0), .bool(false))
        XCTAssertEqual(r.value("short", at: 0), .bool(false))
        XCTAssertEqual(r.value("far", at: 0)?.floatValue ?? 0, 3, accuracy: 1e-9)
        XCTAssertEqual(r.value("spot", at: 0), .vec3([1, 1, 2]))
        let uv = try XCTUnwrap(r.value("uv", at: 0)?.vec3Value)
        XCTAssertEqual(uv.x, 0.6, accuracy: 1e-5)

        for (id, part) in [(nil, "Choose an object"), (ObjectID().uuidString, "not available here")] {
            let bad = GeometryFieldProgram(nodes: [.init("p", .position), .init("gap", .nearestDistance, inputs: ["vector": "p"], key: id)], outputs: ["r": "gap"])
            XCTAssertThrowsError(try GeometryFieldInterpreter.evaluate(bad, context: context, domain: .point, frame: 0)) {
                XCTAssertTrue($0.localizedDescription.contains(part), $0.localizedDescription)
            }
        }
    }

    // MARK: Starters

    func testStartersRunAndRespondToTheirInputs() throws {
        let ground = try add("Ground", .plane(width: 4, depth: 4, segX: 8, segZ: 8)), pond = try add("Pond", .cylinder(radius: 0.8, height: 0.2))
        let host = try add("Host", .cube(size: .one))
        let path = try addCurve("Path", [[0, 0, 0], [2, 0, 1], [4, 0, 0]])
        let evaluator = SceneEvaluator()
        for starter in GeometryStarter.allCases {
            let target = starter == .scatterAvoiding ? ground : host
            var graph = try scene.geometryStarter(starter, for: target, selected: [pond])
            try apply(.setGeometryGraph(objectID: target, graph: graph))
            let first = show(target, evaluator)
            XCTAssertEqual(first.errors, [], starter.title)
            XCTAssertGreaterThan(first.copies, 3, starter.title)
            for input in graph.inputs {
                guard case .float(let x) = input.value else { continue }
                graph.inputValues = [input.id: input.clamped(.float(x * 1.5 + 0.01))]
                try apply(.setGeometryGraph(objectID: target, graph: graph))
                let changed = show(target, evaluator)
                XCTAssertEqual(changed.errors, [], input.name)
                XCTAssertTrue(changed.key != first.key || changed.copies != first.copies || changed.bounds != first.bounds, "\(starter.title): \(input.name) does nothing")
            }
        }
        // Stones keep clear of the pond, also after it moves.
        let clearance = 0.3
        for x in [0.0, 1.0] {
            try apply(.setTransform(objectID: pond, transform: Transform(translation: [x, 0, 0])))
            try apply(.setGeometryGraph(objectID: ground, graph: try scene.geometryStarter(.scatterAvoiding, for: ground, selected: [pond])))
            let packet = evaluator.evaluate(snapshot: scene, frame: 0)
            let stones = packet.instanceBatches.filter { $0.prototype.objectID == ground }.flatMap(\.placements).map(\.localMatrix.columns.3)
            XCTAssertGreaterThan(stones.count, 50)
            for c in stones { XCTAssertGreaterThan(hypot(Double(c.x) - x, Double(c.z)), 0.8 * 0.95 + clearance - 0.02) }
        }
        // A curve object uses its own curve, and the vine can lose its leaves.
        var cable = try scene.geometryStarter(.vine, for: path)
        XCTAssertEqual(cable.references, [])
        cable.inputValues["leaves"] = .bool(false)
        try apply(.setGeometryGraph(objectID: path, graph: cable))
        let plain = show(path, evaluator)
        XCTAssertEqual(plain.errors, [])
        XCTAssertEqual(plain.copies, 0)
        XCTAssertGreaterThan(plain.base, 100)
        XCTAssertThrowsError(try DocumentSnapshot.makeEmpty().geometryStarter(.fence, for: host))
    }

    // MARK: Inputs

    private func bar() throws -> (GeometryNodeGraph, NodeID) {
        let line = GeometryNode.fresh(.curveLine), tube = GeometryNode.fresh(.curveToMesh), out = GeometryNode(name: "Out", kind: .groupOutput)
        var graph = GeometryNodeGraph(nodes: [line, tube, out], links: [
            NodeLink(fromNodeID: line.id, fromSocket: "Curve", toNodeID: tube.id, toSocket: "Curve"),
            NodeLink(fromNodeID: tube.id, fromSocket: "Geometry", toNodeID: out.id, toSocket: "Geometry")], formatVersion: 2)
        graph.nodes[0].parameters["start"] = .vec3(.zero)
        try graph.expose(.init(line.id, key: "end"), name: "End")
        return (graph, line.id)
    }

    func testObjectsWithOneGraphUseTheirOwnValuesAndKeysMoveOnlyTheirs() throws {
        let (graph, _) = try bar()
        let a = try add("A", .cube(size: .one)), b = try add("B", .cube(size: .one))
        var first = graph, second = graph
        first.inputValues["end"] = .vec3([0, 4, 0])
        second.inputValues["end"] = .vec3([0, 9, 0])
        try apply(.setGeometryGraph(objectID: a, graph: first))
        try apply(.setGeometryGraph(objectID: b, graph: second))
        let evaluator = SceneEvaluator()
        XCTAssertEqual(show(a, evaluator).bounds.max.y, 4, accuracy: 1e-6)
        XCTAssertEqual(show(b, evaluator).bounds.max.y, 9, accuracy: 1e-6)

        let clip = AnimationClip(name: "Grow", endFrame: 10)
        let path = AnimatedPath(a.rawValue, .geometryInput, element: graph.id.rawValue, key: "end/y")
        try apply(.createClip(clip: clip))
        try apply(.setPropertyAnimation(.init(curves: [.init(clipID: clip.id, target: path, keys: [
            .init(tick: 0, value: .scalar(1), interpolation: .linear), .init(tick: clip.tick(atFrame: 10), value: .scalar(3), interpolation: .linear)])])))
        XCTAssertEqual(show(a, evaluator, clip: clip.id, frame: 0).bounds.max.y, 1, accuracy: 1e-6)
        XCTAssertEqual(show(a, evaluator, clip: clip.id, frame: 5).bounds.max.y, 2, accuracy: 1e-6)
        XCTAssertEqual(show(b, evaluator, clip: clip.id, frame: 5).bounds.max.y, 9, accuracy: 1e-6)
        // Someone who reads the object sees the keyed shape as well.
        let reader = try add("Reader", .cube(size: .one))
        try apply(.setGeometryGraph(objectID: reader, graph: reads(.objectInfo, ["object": .string(a.uuidString), "asInstance": .bool(false)])))
        XCTAssertEqual(show(reader, evaluator, clip: clip.id, frame: 10).bounds.max.y, 3, accuracy: 1e-6)
    }

    func testTheSpreadsheetReadsNewNodes() throws {
        let wall = try add("Wall", .cube(size: .one), at: [0, 3, 0]), host = try add("Host", .cube(size: .one))
        let gap = GeometryFieldProgram(nodes: [.init("p", .position), .init("d", .nearestDistance, inputs: ["vector": "p"], key: wall.uuidString),
                                               .init("half", .constant, value: .float(2.5)), .init("near", .lessThan, inputs: ["a": "d", "b": "half"])],
                                       outputs: ["selection": "near", "distance": "d"])
        let graph = GraphSketch(nodes: [("In", .groupInput, [:], nil), ("Cut", .deleteGeometry, ["domain": .string("vertex")], gap), ("Out", .groupOutput, [:], nil)],
                                links: ["In.Geometry > Cut.Geometry", "Cut.Geometry > Out.Geometry"]).graph()
        try apply(.setGeometryGraph(objectID: host, graph: graph))
        let base = try XCTUnwrap(scene.objects[host]?.kind.meshData.flatMap { scene.meshes[$0.meshID] })
        let evaluator = SceneEvaluator()
        let cut = try XCTUnwrap(graph.nodes.first { $0.kind == .deleteGeometry })
        let page = try GeometrySpreadsheet.inspect(graph: graph, input: base, nodeID: cut.id, domain: .vertex,
                                                   scene: evaluator.geometryScene(for: host, graph: graph, snapshot: scene))
        XCTAssertEqual(page.total, 8)
        XCTAssertEqual(page.rows.filter { $0.values["selection"] == .bool(true) }.count, 4)
        XCTAssertEqual(page.rows.compactMap { $0.values["distance"]?.floatValue }.min() ?? 0, 2, accuracy: 1e-6)
        XCTAssertThrowsError(try GeometrySpreadsheet.inspect(graph: graph, input: base, nodeID: cut.id, domain: .vertex), "No scene, so the wall cannot be read")

        let points = GraphSketch(nodes: [("Line", .curveLine, ["start": .vec3(.zero), "end": .vec3([4, 0, 0])], nil), ("Points", .curveToPoints, ["count": .int(5)], nil),
                                         ("Cube", .primitiveCube, [:], nil), ("Copies", .instanceOnPoints, [:], nil), ("Out", .groupOutput, [:], nil)],
                                 links: ["Cube.Geometry > Copies.Instance", "Line.Curve > Points.Curve", "Points.Points > Copies.Points", "Copies.Geometry > Out.Geometry"]).graph()
        let along = try XCTUnwrap(points.nodes.first { $0.kind == .curveToPoints })
        let table = try GeometrySpreadsheet.inspect(graph: points, input: base, nodeID: along.id, domain: .point)
        XCTAssertEqual(table.total, 5)
        XCTAssertEqual(table.rows.compactMap { $0.values["position"]?.vec3Value?.x }.max() ?? 0, 4, accuracy: 1e-9)
    }

    func testCurveGrowthBakesAndScrubsInEitherDirection() throws {
        let host = try add("Plant", .cube())
        var graph = GeometryStarter.vine.graph(path: .line)
        let node = try XCTUnwrap(graph.nodes.first { $0.kind == .instanceOnPoints })
        let starter = try XCTUnwrap(node.kind.fieldStarters.first { $0.title == "Grow Along Curve" })
        graph = try graph.replacingFields(of: node.id, with: starter.program)
        try apply(.setGeometryGraph(objectID: host, graph: graph))
        let base = try XCTUnwrap(scene.objects[host]?.kind.meshData.flatMap { scene.meshes[$0.meshID] })
        let evaluator = SceneEvaluator()
        let surroundings = try evaluator.geometryScene(for: host, graph: graph, snapshot: scene)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = try SimulationCache(directory: folder)
        func page(_ frame: Int, _ cache: SimulationCache?) throws -> GeometrySpreadsheet {
            try .inspect(graph: graph, input: base, nodeID: node.id, domain: .point, frame: frame,
                         simulationCache: cache, scene: surroundings)
        }
        for frame in [12, 32, 49, 4, 12] {
            let live = try page(frame, nil)
            XCTAssertEqual(try page(frame, cache).rows, live.rows)
            let shown = show(host, evaluator, frame: frame)
            XCTAssertEqual(shown.errors, [], "Frame \(frame)")
            XCTAssertEqual(shown.copies, live.rows.filter { $0.values["field.selection"] == .bool(true) }.count)
            let sizes = live.rows.compactMap { $0.values["field.scale"]?.floatValue }
            XCTAssertEqual(sizes.count, 21)
            XCTAssertTrue(sizes.allSatisfy { (0...1).contains($0) })
            if frame == 49 {
                XCTAssertTrue(sizes.allSatisfy { $0 == 1 })
            } else {
                XCTAssertTrue(sizes.contains(0))
                XCTAssertTrue(sizes.contains { $0 > 0 && $0 < 1 })
            }
        }
    }

    func testASimulationBakeReadsOtherObjectsAndCurves() throws {
        let wall = try add("Wall", .cube(size: .one), at: [0, 3, 0]), host = try add("Host", .cube(size: .one))
        let grow = GeometryFieldGroup(id: "grow", name: "Grow", sockets: [.init(id: "state", name: "State", value: .float(0)), .init(id: "step", name: "Step", value: .int(0)),
                                                                          .init(id: "gap", name: "Gap", value: .float(0))],
                                      nodes: [.init("s", .input, key: "state"), .init("g", .input, key: "gap"), .init("sum", .add, inputs: ["a": "s", "b": "g"])], output: "sum")
        func program(_ reader: GeometryFieldNode) -> GeometryFieldProgram {
            .init(nodes: [.init("p", .position), reader, .init("start", .constant, value: .float(0.5)),
                          .init("zone", .simulationZone, inputs: ["initial": "start", "gap": "gap"], key: "grow")], groups: [grow], outputs: ["scale": "zone"])
        }
        func check(_ graph: GeometryNodeGraph, _ node: GeometryNodeKind, line: UInt = #line) throws {
            try apply(.setGeometryGraph(objectID: host, graph: graph))
            let base = try XCTUnwrap(scene.objects[host]?.kind.meshData.flatMap { scene.meshes[$0.meshID] })
            let surroundings = try SceneEvaluator().geometryScene(for: host, graph: graph, snapshot: scene)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            let id = try XCTUnwrap(graph.nodes.first { $0.kind == node }?.id)
            func page(_ cache: SimulationCache?) throws -> GeometrySpreadsheet {
                try .inspect(graph: graph, input: base, nodeID: id, domain: .point, frame: 4, simulationCache: cache, scene: surroundings)
            }
            let baked = try page(SimulationCache(directory: folder)), live = try page(nil)
            XCTAssertEqual(baked.rows, live.rows, line: line)
            XCTAssertTrue(live.rows.contains { ($0.values["field.scale"]?.floatValue ?? 0) > 0.5 }, line: line)
        }
        let near = program(.init("gap", .nearestDistance, inputs: ["vector": "p"], key: wall.uuidString))
        try check(GraphSketch(nodes: [("In", .groupInput, [:], nil), ("Points", .distributePointsOnFaces, ["count": .int(9)], nil), ("Cube", .primitiveCube, [:], nil),
                                      ("Copies", .instanceOnPoints, [:], near), ("Out", .groupOutput, [:], nil)],
                              links: ["In.Geometry > Points.Geometry", "Points.Points > Copies.Points", "Cube.Geometry > Copies.Instance", "Copies.Geometry > Out.Geometry"]).graph(), .instanceOnPoints)
        try check(GraphSketch(nodes: [("Line", .curveLine, [:], nil), ("Points", .curveToPoints, ["count": .int(5)], nil), ("Cube", .primitiveCube, [:], nil),
                                      ("Copies", .instanceOnPoints, [:], program(.init("gap", .curveParameter))), ("Out", .groupOutput, [:], nil)],
                              links: ["Line.Curve > Points.Curve", "Points.Points > Copies.Points", "Cube.Geometry > Copies.Instance", "Copies.Geometry > Out.Geometry"]).graph(), .instanceOnPoints)
    }

    /// Remembered lookups must match a search of the surface as it is now.
    func testRememberedLookupsFollowTheirSource() throws {
        let wall = try add("Wall", .cube(size: .one), at: [0, 3, 0]), host = try add("Host", .cube(size: .one))
        let reads = GeometryFieldProgram(nodes: [.init("p", .position), .init("d", .nearestDistance, inputs: ["vector": "p"], key: wall.uuidString),
                                                 .init("n", .nearestNormal, inputs: ["vector": "p"], key: wall.uuidString)], outputs: ["scale": "d", "normal": "n"])
        let graph = GraphSketch(nodes: [("In", .groupInput, [:], nil), ("Points", .distributePointsOnFaces, ["count": .int(300)], nil), ("Cube", .primitiveCube, [:], nil),
                                        ("Copies", .instanceOnPoints, [:], reads), ("Out", .groupOutput, [:], nil)],
                                links: ["In.Geometry > Points.Geometry", "Points.Points > Copies.Points", "Cube.Geometry > Copies.Instance", "Copies.Geometry > Out.Geometry"]).graph()
        try apply(.setGeometryGraph(objectID: host, graph: graph))
        let node = try XCTUnwrap(graph.nodes.first { $0.kind == .instanceOnPoints }?.id)
        let base = try XCTUnwrap(scene.objects[host]?.kind.meshData.flatMap { scene.meshes[$0.meshID] })
        func check(line: UInt = #line) throws {
            let object = try XCTUnwrap(scene.objects[wall]), mesh = try XCTUnwrap(object.kind.meshData.flatMap { scene.meshes[$0.meshID] })
            let index = try mesh.makeSurfaceIndex(targetToSource: object.transform.matrix).get()
            let surroundings = try SceneEvaluator().geometryScene(for: host, graph: graph, snapshot: scene)
            for _ in 0..<2 {
                let page = try GeometrySpreadsheet.inspect(graph: graph, input: base, nodeID: node, domain: .point, limit: 256, scene: surroundings)
                XCTAssertEqual(page.rows.count, 256, line: line)
                for row in page.rows {
                    let hit = try XCTUnwrap(index.nearest(to: XCTUnwrap(row.values["position"]?.vec3Value)))
                    XCTAssertEqual(row.values["field.scale"], .float(hit.distance), line: line)
                    XCTAssertEqual(row.values["field.normal"], .vec3(hit.normal), line: line)
                }
            }
        }
        try check()
        try apply(.setTransform(objectID: wall, transform: Transform(translation: [2, 3, 0])))
        try check()
        try apply(.setTransform(objectID: wall, transform: Transform(translation: [0, 3, 0])))
        try check()
        let mesh = try XCTUnwrap(scene.objects[wall]?.kind.meshData?.meshID)
        try apply(.replaceMesh(meshID: mesh, newMesh: .uvSphere(id: mesh, radius: 0.7), label: "Reshape"))
        try check()
    }

    func testLookupKeyFollowsTheResolvedSurfaceAndItsSlotMapping() throws {
        let red = MaterialResource(name: "Red"), blue = MaterialResource(name: "Blue")
        for item in [red, blue] { try apply(.createMaterial(material: item)) }
        let wall = try add("Wall", .plane(), material: red.id), host = try add("Host", .cube(), material: blue.id)
        let path = try addCurve("Path", [.zero, [1, 0, 0]])
        let graph = GraphSketch(nodes: [
            ("Wall", .objectInfo, ["object": .string(wall.uuidString)], nil),
            ("Path", .objectCurve, ["object": .string(path.uuidString)], nil), ("Out", .groupOutput, [:], nil)
        ], links: ["Wall.Geometry > Out.Geometry"]).graph()
        let reader = GeometryFieldNode("slot", .sampleNearest, inputs: ["vector": "p"], value: .string("materialIndex"), key: wall.uuidString)
        let program = GeometryFieldProgram(nodes: [.init("p", .position), reader], outputs: ["value": "slot"])
        let evaluator = SceneEvaluator()
        func sample(_ slot: Int) throws -> (digest: String, key: Data) {
            let resolved = try XCTUnwrap(evaluator.geometryScene(for: host, graph: graph, snapshot: scene))
            let context = GeometryFieldContext(positions: [[0, 2, 0]], ids: [1])
            let lookups = GeometrySurfaceLookups(resolved, maxTriangles: 1000)
            context.lookups = lookups
            let base = try XCTUnwrap(lookups.memoryBase(reader))
            let result = try GeometryFieldInterpreter.evaluate(program, context: context, domain: .point, frame: 0)
            XCTAssertEqual(result.value("value", at: 0), .int(slot))
            return (lookups.digest, Data(base.finalize()))
        }
        let first = try sample(1)
        try apply(.setTransform(objectID: path, transform: Transform(translation: [2, 0, 0])))
        let other = try sample(1)
        XCTAssertNotEqual(first.digest, other.digest, "Scene results and checkpoints still depend on the path")
        XCTAssertEqual(first.key, other.key, "The wall and query did not change")
        try apply(.assignMaterial(objectID: host, slotIndex: 0, materialID: red.id))
        let remapped = try sample(0)
        XCTAssertNotEqual(other.key, remapped.key)
    }

    func testPointLookupReuseAcrossSameFrameEdits() throws {
        let floor = MeshHandle.plane(), wall = MeshHandle.plane(width: 10, depth: 10)
        let host = try add("Host", floor), source = try add("Wall", wall, at: [0, 3, 0])
        let prototype = try add("Prototype", .plane(width: 10, depth: 10), at: [0, 5, 0])
        let path = try addCurve("Path", [.zero, [2, 0, 0]])
        func ray(_ reach: Double) -> GeometryFieldProgram {
            .init(nodes: [.init("p", .position), .init("up", .constant, value: .vec3([0, 1, 0])),
                          .init("d", .raycastDistance, inputs: ["origin": "p", "direction": "up"],
                                value: .float(reach), key: source.uuidString)], outputs: ["scale": "d"])
        }
        let graph = GraphSketch(nodes: [
            ("In", .groupInput, [:], nil), ("Points", .distributePointsOnFaces, ["count": .int(128)], nil),
            ("Box", .primitiveCube, [:], nil), ("Copies", .instanceOnPoints, [:], ray(10)),
            ("Path", .objectCurve, ["object": .string(path.uuidString)], nil), ("Out", .groupOutput, [:], nil)
        ], links: ["In.Geometry > Points.Geometry", "Points.Points > Copies.Points",
                   "Box.Geometry > Copies.Instance", "Copies.Geometry > Out.Geometry"]).graph()
        let node = try XCTUnwrap(graph.nodes.first { $0.kind == .instanceOnPoints }?.id)
        let history = TransactionHistory(initialSnapshot: scene)
        let evaluator = SceneEvaluator()
        func check(_ expected: Double, using variant: GeometryNodeGraph? = nil, line: UInt = #line) throws {
            let draft = variant ?? graph
            let snapshot = history.currentSnapshot
            let live = try XCTUnwrap(evaluator.geometryScene(for: host, graph: draft, snapshot: snapshot, frame: 4))
            var fresh = try XCTUnwrap(SceneEvaluator(mode: .reference).geometryScene(for: host, graph: draft, snapshot: snapshot, frame: 4))
            fresh.digest = "" // Bypass the shared lookup columns as well as the evaluator's own caches.
            func rows(_ scene: GeometryNodeScene) throws -> [GeometrySpreadsheet.Row] {
                try GeometrySpreadsheet.inspect(graph: draft, input: floor, nodeID: node, domain: .point,
                                                frame: 4, limit: 256, scene: scene).rows
            }
            let actual = try rows(live)
            XCTAssertEqual(actual.count, 128, line: line)
            XCTAssertEqual(actual, try rows(fresh), line: line)
            XCTAssertTrue(actual.allSatisfy { abs(($0.values["field.scale"]?.floatValue ?? -1) - expected) < 1e-8 }, line: line)
        }
        try check(3)
        var unavailable = try XCTUnwrap(evaluator.geometryScene(for: host, graph: graph, snapshot: scene, frame: 4))
        unavailable.objects[source] = nil
        XCTAssertThrowsError(try GeometrySpreadsheet.inspect(graph: graph, input: floor, nodeID: node, domain: .point,
                                                              frame: 4, scene: unavailable))
        let longer = CurveSource(points: [CurvePoint(.zero), CurvePoint([5, 0, 0])], basis: .poly)
        XCTAssertTrue(history.commit(command: .reviseGeometry(objectID: path, source: .curve(longer))).isCommitted)
        try check(3)
        try check(1, using: graph.replacingFields(of: node, with: ray(1)))
        XCTAssertTrue(history.commit(command: .setTransform(objectID: source, transform: Transform(translation: [0, 6, 0]))).isCommitted)
        try check(6)
        XCTAssertTrue(history.commit(command: .setTransform(objectID: host, transform: Transform(translation: [0, 1, 0]))).isCommitted)
        try check(5)
        let raised = try wall.applyTransform(Transform(translation: [0, 2, 0]).matrix).get().mesh
        XCTAssertTrue(history.commit(command: .replaceMesh(meshID: wall.meshID, newMesh: raised, label: "Raise")).isCommitted)
        try check(7)
        evaluator.clearCaches()
        try check(7)
        _ = try history.undo().get()
        try check(5)
        _ = try history.redo().get()
        try check(7)

        let copy = reads(.objectInfo, ["object": .string(prototype.uuidString), "asInstance": .bool(true)])
        XCTAssertTrue(history.commit(command: .setGeometryGraph(objectID: source, graph: copy)).isCommitted)
        try check(4)
        XCTAssertTrue(history.commit(command: .setTransform(objectID: prototype, transform: Transform(translation: [0, 4, 0]))).isCommitted)
        try check(3)
    }

    func testTheLookupMemoryStaysWithinItsLimit() {
        let memory = GeometryLookupMemory(maxBytes: 4096)
        func key(_ i: Int) -> Data { Data([UInt8(i)]) }
        for i in 0..<20 {
            memory.store(.floats(Array(repeating: Double(i), count: 100)), for: key(i))
            XCTAssertLessThanOrEqual(memory.bytes, 4096)
            XCTAssertNotNil(memory.column(key(0)))
        }
        XCTAssertEqual(memory.column(key(0)), .floats(Array(repeating: 0, count: 100)), "Used all along, so it stays")
        XCTAssertNil(memory.column(key(5)))
        XCTAssertEqual(memory.column(key(19)), .floats(Array(repeating: 19, count: 100)))
        let bytes = memory.bytes
        memory.store(.floats(Array(repeating: 1, count: 100)), for: key(19))
        XCTAssertEqual(memory.bytes, bytes)
        memory.store(.vectors(Array(repeating: .zero, count: 1000)), for: key(30))
        XCTAssertNil(memory.column(key(30)), "Too large to keep")
    }

    func testThePlacementHashReadsTheSameBytes() {
        let points = (0..<1300).map { i in EvaluatedPointInstance(position: [Double(i), -0.0, 0.1 * Double(i)], normal: [0, 1, 0], rotationY: Double(i) / 7, scale: 1 + Double(i)) }
        for count in [0, 1, 511, 512, 513, 1300] {
            var bytes = Data("macpoly.geo.points.v1".utf8)
            func add(_ bits: UInt64) { withUnsafeBytes(of: bits.littleEndian) { bytes.append(contentsOf: $0) } }
            add(UInt64(count))
            for p in points.prefix(count) {
                for x in [p.position.x, p.position.y, p.position.z, p.normal.x, p.normal.y, p.normal.z, p.rotationY, p.scale] { add((x == 0 ? 0 : x).bitPattern) }
            }
            XCTAssertEqual(GeometryNodeEvaluator.computePlacementHashHex(points: Array(points.prefix(count))), SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        }
    }
}

private extension GeometryNodeGraph {
    func with(_ key: String, _ id: ObjectID) throws -> Self {
        var copy = self
        for i in copy.nodes.indices where copy.nodes[i].kind.parameter(key) != nil { copy.nodes[i].parameters[key] = .string(id.uuidString) }
        return copy
    }
}

private extension SIMD4 where Scalar == Double {
    var xyz: SIMD3<Double> { SIMD3(x, y, z) }
}
