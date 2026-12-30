import XCTest
import simd
import PolyCore
@testable import PolyEvaluation

final class GeometryInstanceTests: XCTestCase {
    private let terrain = MeshHandle.plane(width: 10, depth: 10, segX: 8, segZ: 8)

    private func forest(_ count: Int = 32, _ density: Double = 1) -> GeometryNodeGraph {
        .makeForestPreset(seed: 421, count: count, coverage: 1, density: density)
    }

    func testJoiningSharedBoxesUsesSocketOrderWhenBWasWiredFirst() throws {
        let sketch = GraphSketch(nodes: [
            ("Line", .curveLine, ["end": .vec3([1, 0, 0])], nil),
            ("Origin", .curveToPoints, ["count": .int(1)], nil),
            ("Small", .primitiveCube, ["size": .vec3([1, 2, 4])], nil),
            ("Big", .primitiveCube, ["size": .vec3([2, 4, 8])], nil),
            ("One", .instanceOnPoints, [:], nil), ("Two", .instanceOnPoints, [:], nil),
            ("Join", .joinGeometry, [:], nil), ("First", .realizeInstances, ["count": .int(1)], nil),
            ("Out", .groupOutput, [:], nil)
        ], links: [
            "Line.Curve > Origin.Curve", "Origin.Points > One.Points", "Origin.Points > Two.Points",
            "Small.Geometry > One.Instance", "Big.Geometry > Two.Instance",
            "Two.Geometry > Join.GeometryB", "One.Geometry > Join.GeometryA",
            "Join.Geometry > First.Geometry", "First.Geometry > Out.Geometry"
        ])
        var graph = sketch.graph()
        for _ in 0..<2 {
            let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get()
            XCTAssertEqual(result.mesh.volume, 8, accuracy: 1e-10)
            XCTAssertEqual(result.instanceSets.count, 1)
            let remaining = try XCTUnwrap(result.instanceSets.first)
            XCTAssertEqual(remaining.prototype.volume, 64, accuracy: 1e-10)
            XCTAssertEqual(remaining.placements.count, 1)
            graph.links.reverse()
        }
    }

    func testJoinSocketValidationPreservesLegacyMeshAliases() throws {
        let sketch = GraphSketch(nodes: [
            ("Small", .primitiveCube, ["size": .float(1)], nil), ("Big", .primitiveCube, [:], nil),
            ("Both", .joinGeometry, [:], nil), ("Out", .groupOutput, [:], nil)
        ], links: ["Big.Geometry > Both.B", "Small.Geometry > Both.A", "Both.Geometry > Out.Geometry"])
        var graph = sketch.graph()
        XCTAssertThrowsError(try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get())
        graph.formatVersion = 1
        let merged = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get().mesh
        XCTAssertEqual(merged.volume, 9, accuracy: 1e-10)
        XCTAssertEqual(merged.faceCount, 12)
        graph.formatVersion = 2
        graph.links[0].toSocket = "GeometryA"
        graph.links[1].toSocket = "GeometryA"
        XCTAssertThrowsError(try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get())
    }

    func testPointAxesComposeWithSeededScaleAndLocalRotationBeforeFiltering() throws {
        var graph = forest(8)
        let index = try XCTUnwrap(graph.nodes.firstIndex { $0.kind == .instanceOnPoints })
        let id = graph.nodes[index].id
        func placements() throws -> [RenderPlacement] {
            let evaluated = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get()
            return try XCTUnwrap(evaluated.instanceSets.first).placements
        }
        let original = try placements()
        var field = try XCTUnwrap(GeometryNodeKind.instanceOnPoints.fieldStarters.first { $0.title == "Twisting Blades" }).program
        try field.editSocket(id: "angle", value: .float(30))
        try field.editSocket(id: "axes", value: .vec3([2, -1, 0.5]))
        field.nodes += [
            .init("threshold", .constant, value: .float(2)),
            .init("take", .greaterThan, inputs: ["a": "index", "b": "threshold"]),
            .init("factor", .constant, value: .float(0.5))
        ]
        field.outputs["selection"] = "take"
        field.outputs["scale"] = "factor"
        graph.nodes[index].fields = field
        let kept = try placements()
        XCTAssertEqual(kept.map(\.stableID), original.dropFirst(3).map(\.stableID))
        for (i, p) in kept.enumerated() {
            let turn = Quatd.fromEulerXYZDegrees([Double(i + 3) * 30, 0, 0])
            let change = Transform(rotation: turn, scale: [1, -0.5, 0.25])
            let expected = original[i + 3].localMatrix.placementMatrix * change.matrix
            let actual = p.localMatrix.placementMatrix
            for c in 0..<4 { XCTAssertLessThan(simd_distance(expected[c], actual[c]), 1e-5) }
        }
        let sheet = try GeometrySpreadsheet.inspect(graph: graph, input: terrain, nodeID: id, domain: .point)
        XCTAssertEqual(sheet.total, 8)
        XCTAssertTrue(sheet.columns.contains("field.rotation") && sheet.columns.contains("field.axes"))
        try field.editSocket(id: "axes", value: .vec3([0, 1, 1]))
        graph.nodes[index].fields = field
        XCTAssertThrowsError(try placements())
    }

    func testPointReedsRepeatAndAffectWholeNestedPrototypes() throws {
        var graph = forest(6)
        let inner = try XCTUnwrap(graph.nodes.first { $0.kind == .instanceOnPoints })
        let points = try XCTUnwrap(graph.nodes.first { $0.kind == .distributePointsOnFaces })
        let starter = try XCTUnwrap(GeometryNodeKind.instanceOnPoints.fieldStarters.first { $0.title == "Swaying Reeds" })
        let outer = GeometryNode(name: "Reeds", kind: .instanceOnPoints, fields: starter.program)
        let link = try XCTUnwrap(graph.links.firstIndex { $0.fromNodeID == inner.id })
        graph.links[link].fromNodeID = outer.id
        graph.nodes.append(outer)
        graph.links += [
            NodeLink(fromNodeID: inner.id, fromSocket: "Geometry", toNodeID: outer.id, toSocket: "Instance"),
            NodeLink(fromNodeID: points.id, fromSocket: "Points", toNodeID: outer.id, toSocket: "Points")
        ]
        func evaluate() throws -> GeometryInstanceSet {
            let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get()
            return try XCTUnwrap(result.instanceSets.first)
        }
        let reeds = try evaluate()
        XCTAssertEqual(reeds.depth, 2)
        XCTAssertEqual(reeds.placements.count, 36)
        XCTAssertEqual(reeds.placements, try evaluate().placements)
        try graph.editNode(outer.id) { $0.fields = nil }
        let plain = try evaluate()
        XCTAssertEqual(reeds.placements.map(\.stableID), plain.placements.map(\.stableID))
        XCTAssertNotEqual(reeds.placements.first?.localMatrix, plain.placements.first?.localMatrix)
    }

    func testSeedReplayDensityAndBoundedRealization() throws {
        let a = try GeometryNodeEvaluator.evaluate(graph: forest(), inputMesh: terrain).get()
        let b = try GeometryNodeEvaluator.evaluate(graph: forest(32, 0.5), inputMesh: terrain).get()
        let set = try XCTUnwrap(a.instanceSets.first)
        XCTAssertEqual(set.placements.count, 32)
        XCTAssertEqual(b.instanceSets.first?.placements.count, 16)
        XCTAssertEqual(Array(set.placements.prefix(16)), b.instanceSets.first?.placements)
        XCTAssertEqual(a.mesh.faceCount, terrain.faceCount)
        XCTAssertEqual(Set(set.placements.map(\.stableID)).count, 32)
        XCTAssertThrowsError(try GeometryInstanceSet.realize([set], count: 1, maxTriangles: 2))
        XCTAssertThrowsError(try GeometryInstanceSet.realize([set], start: 30, count: Int.max))
        var graph = forest()
        try graph.insertRealization(start: 4, count: 3)
        let partial = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get()
        XCTAssertEqual(partial.mesh.faceCount, terrain.faceCount + 3 * set.prototype.faceCount)
        XCTAssertEqual(partial.realizedSources.map(\.stableID), set.placements[4..<7].map(\.stableID))
        XCTAssertEqual(partial.instanceSets.first?.placements, Array(set.placements[..<4] + set.placements[7...]))
        XCTAssertEqual(partial.realizedSources.first?.faces.lowerBound, terrain.faceCount)
    }

    func testNestedReflectedInstancesShareOnePrototype() throws {
        var graph = forest(10)
        let inner = try XCTUnwrap(graph.nodes.first { $0.kind == .instanceOnPoints })
        let source = try XCTUnwrap(graph.nodes.first { $0.kind == .distributePointsOnFaces })
        let outer = GeometryNode(name: "Grove", kind: .instanceOnPoints)
        let mirror = GeometryNode(name: "Reflection", kind: .transform, parameters: ["scale": .vec3(SIMD3(-1,1,1))])
        graph.nodes += [outer, mirror]
        let edge = try XCTUnwrap(graph.links.firstIndex(where: { $0.fromNodeID == inner.id }))
        graph.links[edge].fromNodeID = outer.id
        graph.links += [
            NodeLink(fromNodeID: inner.id, fromSocket: "Geometry", toNodeID: mirror.id, toSocket: "Geometry"),
            NodeLink(fromNodeID: mirror.id, fromSocket: "Geometry", toNodeID: outer.id, toSocket: "Instance"),
            NodeLink(fromNodeID: source.id, fromSocket: "Points", toNodeID: outer.id, toSocket: "Points")
        ]
        let a = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get()
        XCTAssertEqual(a.instanceSets.count, 1)
        let set = try XCTUnwrap(a.instanceSets.first)
        XCTAssertEqual(set.placements.count, 100)
        XCTAssertEqual(Set(set.placements.map(\.stableID)).count, 100)
        XCTAssertTrue(set.placements.allSatisfy { simd_determinant($0.localMatrix) < 0 })
        let one = try GeometryInstanceSet.realize([set], start: 4, count: 1)
        let matrix = set.placements[4].localMatrix.placementMatrix
        for (raw, baked) in zip(set.prototype.vertices, one.mesh.vertices) {
            let expected = matrix.transformPoint(SIMD3<Double>(pgVec3d: raw.position))
            XCTAssertLessThan(simd_distance(expected, SIMD3<Double>(pgVec3d: baked.position)), 1e-8)
        }
        try graph.editNode(source.id) { $0.parameters["count"] = .int(1001) }
        XCTAssertThrowsError(try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get())
    }

    func testPacketPlacementRangesAndStableSelection() throws {
        var doc = DocumentSnapshot.makeEmpty()
        let oid = ObjectID(), root = doc.rootCollectionID
        let data = MeshObjectData(meshID: terrain.meshID, geometryGraph: forest())
        doc.objects[oid] = SceneObject(id: oid, name: "Pines", collectionID: root, kind: .mesh(data))
        doc.objectOrder = [oid]
        doc.collections[root]?.objectIDs = [oid]
        doc.meshes[terrain.meshID] = terrain
        let evaluator = SceneEvaluator(mode: .differential)
        let packet = evaluator.evaluate(snapshot: doc, frame: 0)
        XCTAssertFalse(packet.hasBlockingErrors)
        XCTAssertEqual(packet.stats.replayDifferences, [])
        XCTAssertEqual(packet.stats.placementCount, 32)
        XCTAssertEqual(packet.meshes.count, 2)
        let batch = try XCTUnwrap(packet.instanceBatches.first)
        let last = try XCTUnwrap(batch.placements.last)
        XCTAssertEqual(packet.objectID(forPickID: last.pickID), oid)
        XCTAssertEqual(packet.placement(forPickID: last.pickID), last)
        XCTAssertNil(packet.placement(forPickID: 0))
        let selection = SelectionState(selectedObjectIDs: [oid], activeObjectID: oid, activePlacementID: last.stableID)
        let selected = evaluator.evaluate(snapshot: doc, frame: 0, selection: selection)
        let next = try XCTUnwrap(selected.instanceBatches.first)
        XCTAssertNotEqual(next.generation, batch.generation)
        XCTAssertEqual(next.placements.filter(\.isSelected).map(\.stableID), [last.stableID])
        XCTAssertEqual(selected.stats.meshEvaluations, 0)
        XCTAssertEqual(selected.stats.replayDifferences, [])
    }
}

extension GeometryInstanceTests {
    func testPoissonReplayMatchesIndependentGreedyFilterAcrossCloseSurfaces() throws {
        let moved = try terrain.applyTransform(Transform(translation: [0, 0.045, 0]).matrix).get().mesh
        let layers = try terrain.join(secondary: moved).get().mesh
        let input = try XCTUnwrap(forest().nodes.first { $0.kind == .distributePointsOnFaces })
        func sample(_ distance: Double?, count: Int = 1500, seed: Int = 421,
                    density: Double = 1) throws -> [EvaluatedPointInstance] {
            var graph = GeometryNodeGraph.makeForestPreset(seed: seed, count: count, coverage: 1, density: density)
            try graph.editNode(input.id) { $0.parameters["distanceMin"] = distance.map(NodeValue.float) }
            return try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: layers).get().distributedPoints
        }
        let candidates = try sample(1e-8)
        XCTAssertEqual(candidates.count, 1500)
        var accepted = [EvaluatedPointInstance]()
        for point in candidates where !accepted.contains(where: { simd_distance($0.position, point.position) < 0.55 }) {
            accepted.append(point)
        }
        let filtered = try sample(0.55)
        XCTAssertEqual(filtered, accepted)
        XCTAssertEqual(filtered, try sample(0.55))
        XCTAssertNotEqual(filtered, try sample(0.55, seed: 422))
        XCTAssertEqual(try sample(0.55, density: 0.5), try sample(0.55, count: 750))
        XCTAssertEqual(try sample(0.55, density: 0).count, 0)
        XCTAssertEqual(try sample(0, count: 50), try sample(nil, count: 50))
        XCTAssertLessThan(filtered.count, candidates.count)
        XCTAssertEqual(Set(filtered.map(\.stableID)).count, filtered.count)
        XCTAssertEqual(try sample(50).count, 1)
        XCTAssertThrowsError(try sample(1e-30))
    }

    private func mixedDepth() throws -> GeometryNodeGraph {
        var graph = forest(2)
        let inner = try XCTUnwrap(graph.nodes.first { $0.kind == .instanceOnPoints })
        let original = try XCTUnwrap(graph.nodes.first { $0.kind == .distributePointsOnFaces })
        let cube = GeometryNode(name: "Outer cube", kind: .primitiveCube)
        let parents = GeometryNode(name: "Origins", kind: .distributePointsOnFaces, parameters: ["count": .int(2)])
        let mixed = GeometryNode(name: "Outer and inner", kind: .joinGeometry)
        let outer = GeometryNode(name: "Group", kind: .instanceOnPoints)
        let mirror = GeometryNode(name: "Reflect", kind: .transform, parameters: ["scale": .vec3([-1,1,1])])
        let edge = try XCTUnwrap(graph.links.firstIndex(where: { $0.fromNodeID == inner.id }))
        graph.links[edge].fromNodeID = mirror.id
        graph.nodes += [cube, parents, mixed, outer, mirror]
        func add(_ a: GeometryNode, _ b: GeometryNode, _ port: String = "Geometry") {
            graph.links.append(.init(fromNodeID: a.id, fromSocket: port == "Points" ? "Points" : "Geometry",
                                     toNodeID: b.id, toSocket: port))
        }
        add(cube, mixed, "GeometryA")
        add(inner, mixed, "GeometryB")
        add(parents, outer, "Points")
        add(mixed, outer, "Instance")
        add(outer, mirror)
        try graph.editNode(original.id) { $0.parameters["count"] = .int(3) }
        return graph
    }

    func testRealizationDepthComposesAndPreservesReflectedLeaves() throws {
        var graph = try mixedDepth()
        func evaluate(_ graph: GeometryNodeGraph) throws -> GeometryGraphEvaluationResult {
            try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get()
        }
        let shared = try evaluate(graph)
        XCTAssertEqual(shared.instanceSets.map(\.depth), [1,2])
        XCTAssertEqual(shared.instanceSets.map { $0.placements.count }, [2,6])
        var all = graph
        try all.insertRealization()
        let baseline = try evaluate(all)
        try graph.insertRealization(depth: 0)
        let pass = try evaluate(graph)
        XCTAssertEqual(pass.instanceSets.map(\.depth), [1,2])
        XCTAssertEqual(pass.mesh.faceCount, terrain.faceCount)
        try graph.insertRealization(depth: 1)
        let stage = try evaluate(graph)
        XCTAssertEqual(stage.mesh.faceCount, terrain.faceCount + 12)
        XCTAssertEqual(stage.instanceSets.map(\.depth), [1])
        XCTAssertEqual(stage.instanceSets.first?.placements, shared.instanceSets.last?.placements)
        XCTAssertEqual(stage.realizedSources.map(\.stableID), shared.instanceSets[0].placements.map(\.stableID))
        let page = try GeometrySpreadsheet.inspect(graph: graph, input: terrain, nodeID: graph.nodes[1].id,
                                                   domain: .instance)
        XCTAssertEqual(page.total, 6)
        XCTAssertTrue(page.rows.allSatisfy { $0.values["depth"] == .int(1) })
        try graph.insertRealization(depth: 1)
        let result = try evaluate(graph)
        XCTAssertTrue(result.instanceSets.isEmpty)
        XCTAssertEqual(result.realizedSources, baseline.realizedSources)
        XCTAssertEqual(result.mesh.faceCount, baseline.mesh.faceCount)
        XCTAssertEqual(result.mesh.vertexCount, baseline.mesh.vertexCount)
        for (a,b) in zip(result.mesh.vertices, baseline.mesh.vertices) {
            XCTAssertEqual(SIMD3<Double>(pgVec3d: a.position), SIMD3<Double>(pgVec3d: b.position))
        }
        XCTAssertThrowsError(try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain,
                                                                 maxTriangles: 200).get())
    }

    func testPartialDepthDoesNotConsumeUnselectedLeaves() throws {
        var graph = try mixedDepth()
        let prior = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get()
        let placements = prior.instanceSets.flatMap(\.placements)
        try graph.insertRealization(start: 1, count: 3, depth: 1)
        let first = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get()
        XCTAssertEqual(first.realizedSources.map(\.stableID), [placements[1].stableID])
        XCTAssertEqual(first.instanceSets.map(\.depth), [1,1,2])
        XCTAssertEqual(first.instanceSets.flatMap(\.placements), [placements[0]] + Array(placements.dropFirst(2)))
        try graph.insertRealization(depth: 1)
        let second = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get()
        XCTAssertEqual(second.realizedSources.map(\.stableID), [1,0,2,3].map { placements[$0].stableID })
        XCTAssertEqual(second.instanceSets.map(\.depth), [1])
        XCTAssertEqual(second.instanceSets.first?.placements, Array(placements.dropFirst(4)))
        try graph.insertRealization(depth: 1)
        let last = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get()
        XCTAssertTrue(last.instanceSets.isEmpty)
        XCTAssertEqual(Set(last.realizedSources.map(\.stableID)), Set(placements.map(\.stableID)))
    }
}

extension GeometryInstanceTests {
    func testCameraMotionReusesSelectedPlacementsAndMatchesAnimatedScene() throws {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.defaultInitialSelection.activeObjectID)
        scene.meshes[terrain.meshID] = terrain
        scene.objects[id]?.kind = .mesh(MeshObjectData(meshID: terrain.meshID, geometryGraph: forest()))
        let clip = AnimationClip(name: "Orbit", tracks: [
            AnimationTrack(target: .objectTranslation(id), keyframes: [
                Keyframe(tick: 0, value: .vec3(.zero), interpolation: .linear),
                Keyframe(tick: TimeClock.frameToTicks(frame: 24, fps: 24), value: .vec3([1, 2, 3]), interpolation: .linear)
            ])
        ])
        scene.clips[clip.id] = clip
        let evaluator = SceneEvaluator()
        let first = evaluator.evaluate(snapshot: scene, clipID: clip.id, frame: 12)
        let placement = try XCTUnwrap(first.instanceBatches.first?.placements.last)
        let selection = SelectionState(selectedObjectIDs: [id], activeObjectID: id, activePlacementID: placement.stableID)
        var packet = evaluator.evaluate(snapshot: scene, clipID: clip.id, frame: 12, selection: selection)
        XCTAssertFalse(packet.lights.isEmpty)
        for camera in [
            CameraOverride.lookAt(eye: [1e8, -3, 9], target: .zero),
            CameraOverride.lookAt(eye: [1.125, 5, 0], target: .zero, projection: .orthographic(width: 4), aspectRatio: 1.5)
        ] {
            let moved = evaluator.reproject(packet, cameraOverride: camera)
            let clean = SceneEvaluator(mode: .reference).evaluate(snapshot: scene, clipID: clip.id, frame: 12,
                selection: selection, cameraOverride: camera)
            XCTAssertTrue(moved.differences(from: clean).isEmpty)
            XCTAssertNotEqual(moved.packetIdentity, packet.packetIdentity)
            XCTAssertGreaterThan(moved.packetSerial, packet.packetSerial)
            XCTAssertEqual(moved.stats.scheduledBranches, 0)
            XCTAssertEqual(moved.stats.visibleTriangleCount, clean.stats.visibleTriangleCount)
            XCTAssertEqual(moved.stats.placementCount, clean.stats.placementCount)
            XCTAssertEqual(moved.placement(forPickID: placement.pickID)?.isSelected, true)
            packet = moved
        }
    }

    func testPlainLinksShareWorkWithoutMergingDifferentDeformations() throws {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.defaultInitialSelection.activeObjectID)
        var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        let vertex = try XCTUnwrap(scene.meshes[data.meshID]?.vertices.first?.id)
        let plain = SceneObject(name: "Locked", collectionID: scene.rootCollectionID,
            transform: Transform(translation: [3, 2, 1]), locked: true, kind: .mesh(data))
        data.shapeKeys = [ShapeKey(name: "Lift", weight: 1, vertexDeltas: [vertex: [0, 1, 0]])]
        let deformed = SceneObject(name: "Lifted", collectionID: scene.rootCollectionID, kind: .mesh(data))
        for object in [plain, deformed] {
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        }
        let packet = SceneEvaluator().evaluate(snapshot: scene)
        XCTAssertTrue(packet.differences(from: SceneEvaluator(mode: .reference).evaluate(snapshot: scene)).isEmpty)
        XCTAssertEqual(packet.stats.scheduledBranches, 2)
        XCTAssertEqual(packet.stats.deformationEvaluations, 1)
        XCTAssertEqual(packet.instances.map(\.objectID), [id, plain.id, deformed.id])
        XCTAssertEqual(packet.instances.map(\.locked), [false, true, false])
        XCTAssertEqual(packet.meshes.count, 2)
    }
}

extension GeometryInstanceTests {
    func testSelectionUsesIncomingIndicesAndPreservesUnselectedCopies() throws {
        var graph = forest(16)
        let original = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get()
        let placements = original.instanceSets.flatMap(\.placements)
        let step = try XCTUnwrap(GeometryNodeKind.realizeInstances.fieldStarters.first?.program)
        try graph.insertRealization(start: 3, count: 8, fields: step)
        let saved = try JSONDecoder().decode(GeometryNodeGraph.self, from: JSONEncoder().encode(graph))
        let result = try GeometryNodeEvaluator.evaluate(graph: saved, inputMesh: terrain).get()
        let chosen = [4, 6, 8, 10]
        XCTAssertEqual(result.realizedSources.map(\.stableID), chosen.map { placements[$0].stableID })
        XCTAssertEqual(result.instanceSets.flatMap(\.placements), placements.indices.filter { !chosen.contains($0) }.map { placements[$0] })
        XCTAssertEqual(result.mesh.faceCount, terrain.faceCount + 4 * original.instanceSets[0].prototype.faceCount)
        let node = try XCTUnwrap(saved.nodes.first { $0.kind == .realizeInstances })
        let preview = try GeometrySpreadsheet.inspect(graph: saved, input: terrain, nodeID: node.id, domain: .instance)
        XCTAssertEqual(preview.total, 16)
        XCTAssertEqual(Set(preview.rows.filter { $0.values["realized"] == .bool(true) }.map(\.id)),
                       Set(result.realizedSources.map(\.stableID)))
        XCTAssertThrowsError(try GeometryNodeEvaluator.evaluate(graph: saved, inputMesh: terrain,
                                                                maxTriangles: terrain.faceCount * 2).get())
    }

    func testTwoRealizationPassesPreserveLooseVerticesAndFaceRanges() throws {
        let group = CollectionID()
        var sources = [GeometryNodeScene.Source]()
        for (index, count) in [6, 7, 7, 8, 8, 8, 8, 7].enumerated() {
            let vertices = (0..<count).map { SIMD3<Double>(Double($0), 1, -1) }
            let points = try MeshHandle.buildFromRaw(positions: vertices, faceCornerCounts: [], faceVertexIndices: []).get().mesh
            let move = Transform(translation: [Double(index * 10), 2, 3])
            sources.append(.init(name: "Points \(index)", mesh: points, world: move.matrix))
        }
        let solid = try MeshHandle.buildFromRaw(
            positions: [[1,0,0], [0,1,0], [-1,0,0], [0,-1,0], [0,0,1], [0,0,-1]],
            faceCornerCounts: Array(repeating: 3, count: 8),
            faceVertexIndices: [0,1,4, 1,2,4, 2,3,4, 3,0,4, 1,0,5, 2,1,5, 3,2,5, 0,3,5]).get().mesh
        let step = try XCTUnwrap(GeometryNodeKind.realizeInstances.fieldStarters.first?.program)
        // The last case realizes the solid first, so later loose vertices
        // have empty face ranges starting after all eight solid faces.
        for (includeSolid, solidFirst) in [(false, false), (true, false), (true, true)] {
            var members = sources
            if includeSolid { members.append(.init(name: "Solid", mesh: solid, world: matrix_identity_double4x4)) }
            var scene = GeometryNodeScene()
            scene.collections[group] = members
            let settings: [String: NodeValue] = ["collection": .string(group.uuidString), "asInstance": .bool(true)]
            var graph = GraphSketch(nodes: [("Read", .collectionInfo, settings, nil), ("Out", .groupOutput, [:], nil)],
                                    links: ["Read.Geometry > Out.Geometry"]).graph()
            func evaluate(_ graph: GeometryNodeGraph, limit: Int = 8) throws -> GeometryGraphEvaluationResult {
                try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain, maxTriangles: limit, scene: scene).get()
            }
            let placements = try evaluate(graph).instanceSets.flatMap(\.placements)
            let selected = solidFirst ? [2, 4, 6, 8] : [2, 4, 6]
            let rest = members.indices.filter { !selected.contains($0) }
            try graph.insertRealization(start: 1, count: solidFirst ? 8 : 6, fields: step)
            let first = try evaluate(graph)
            XCTAssertEqual(first.mesh.vertexCount, solidFirst ? 29 : 23)
            XCTAssertEqual(first.instanceSets.flatMap(\.placements), rest.map { placements[$0] })
            try graph.insertRealization()
            let result = try evaluate(graph)
            let order = selected + rest
            let expected = order.flatMap { index in
                members[index].mesh.places.map { members[index].world.transformPoint($0) }
            }
            XCTAssertTrue(result.instanceSets.isEmpty)
            XCTAssertEqual(result.mesh.vertexCount, includeSolid ? 65 : 59)
            XCTAssertEqual(result.mesh.places, expected)
            XCTAssertEqual(result.realizedSources.map(\.stableID), order.map { placements[$0].stableID })
            var face = 0
            let ranges = order.map { index -> Range<Int> in
                let start = face
                face += members[index].mesh.faceCount
                return start..<face
            }
            XCTAssertEqual(result.realizedSources.map(\.faces), ranges)
            XCTAssertEqual(result.mesh.faceCount, face)
            if includeSolid { XCTAssertThrowsError(try evaluate(graph, limit: 7)) }
        }
    }

    func testRealizationWithOnlyAPointBaseAndNoCopies() throws {
        let points = try MeshHandle.buildFromRaw(positions: [[0, 1, 2], [3, 4, 5]],
                                                 faceCornerCounts: [], faceVertexIndices: []).get().mesh
        let result = try GeometryInstanceSet.realize([], base: points)
        XCTAssertTrue(result.mesh === points)
        XCTAssertTrue(result.sources.isEmpty)
        XCTAssertThrowsError(try GeometryInstanceSet.realize([], base: .empty()))
        XCTAssertThrowsError(try GeometryInstanceSet.realize([], base: points, maxTriangles: 0))
        XCTAssertThrowsError(try GeometryInstanceSet.realize([], base: .cube(), maxTriangles: 11))
    }

    func testDepthFieldAdvancesOnlySelectedNestingLevels() throws {
        var graph = try mixedDepth()
        let original = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get()
        let placements = original.instanceSets.flatMap(\.placements)
        let depths = try XCTUnwrap(GeometryNodeKind.realizeInstances.fieldStarters.first { $0.program.outputs["depth"] != nil }?.program)
        try graph.insertRealization(start: 1, count: 6, depth: 0, fields: depths)
        let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get()
        XCTAssertEqual(result.realizedSources.map(\.stableID), [1, 3, 5].map { placements[$0].stableID })
        XCTAssertEqual(result.instanceSets.flatMap(\.placements), [0, 2, 4, 6, 7].map { placements[$0] })
        XCTAssertEqual(result.instanceSets.map(\.depth), [1, 1, 2])
        try graph.insertRealization()
        let final = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get()
        XCTAssertTrue(final.instanceSets.isEmpty)
        XCTAssertEqual(final.realizedSources.map(\.stableID), [1, 3, 5, 0, 2, 4, 6, 7].map { placements[$0].stableID })
    }

    func testBadDepthAndSelectionFieldsCannotRealizeAnything() throws {
        for depth in [-1.0, 0.5, 16_385, 1e30] {
            var graph = forest()
            try graph.insertRealization(fields: .init(nodes: [.init("levels", .constant, value: .float(depth))],
                                                      outputs: ["depth": "levels"]))
            XCTAssertThrowsError(try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: terrain).get())
        }
        var graph = forest()
        let prior = graph
        XCTAssertThrowsError(try graph.insertRealization(fields: .init(nodes: [.init("i", .index)], outputs: ["selection": "i"])))
        XCTAssertEqual(graph.nodes, prior.nodes)
    }
}
