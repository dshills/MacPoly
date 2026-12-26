import XCTest
import simd
import PolyGeometry
@testable import PolyCore

final class QuadRemeshTests: XCTestCase {
    func testRemeshPreservesEightWeightsAndRefusesIncompleteBinding() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID, id = ObjectID(), mesh = MeshHandle.cube()
        var rig = SkeletonResource.makeTwoBoneRig()
        for i in 3..<8 {
            rig.joints.append(JointNode(name: "Extra \(i)", parentJointID: rig.joints[0].id,
                                        restLocalTransform: Transform(translation: [Double(i), 0, 0]), boneLength: 1))
        }
        scene.skeletons[rig.id] = rig
        scene.meshes[mesh.meshID] = mesh
        let weights = VertexSkinInfluence(exactly: [0, 1, 2, 3, 4, 5, 6, 7], weights: .init(repeating: 0.125))
        var skin = MeshSkinBinding(skeletonID: rig.id, vertexWeights: Dictionary(uniqueKeysWithValues:
            mesh.vertices.map { ($0.id, weights) }))
        let cage = try mesh.quadRemesh(.init(targetFaces: 120)).mesh
        func bind() throws -> MeshSkinBinding? {
            scene.objects[id] = SceneObject(id: id, name: "Arm", collectionID: root,
                kind: .mesh(.init(meshID: mesh.meshID, skinBinding: skin)))
            return try QuadRemeshDestination.newObject.publication(for: cage, objectID: id, in: scene).rig?.data.skinBinding
        }
        let transfer = try XCTUnwrap(bind())
        XCTAssertEqual(transfer.vertexWeights.count, cage.vertexCount)
        XCTAssertTrue(transfer.vertexWeights.values.allSatisfy { $0 == weights })
        skin.vertexWeights[mesh.vertices[0].id] = nil
        XCTAssertThrowsError(try bind())
    }

    private struct Quality {
        var open = 0, overloaded = 0, irregular = 0, interior = 0
        var maxDistance = 0.0
    }

    private func measure(_ mesh: MeshHandle, against source: MeshHandle) throws -> Quality {
        var out = Quality(), uses: [UInt64: Int] = [:], degree: [UInt64: Int] = [:], border = Set<UInt64>()
        for corner in mesh.corners { uses[corner.edgeID, default: 0] += 1 }
        for edge in mesh.edges {
            let count = uses[edge.id, default: 0]
            out.open += count == 1 ? 1 : 0
            out.overloaded += count > 2 ? 1 : 0
            for v in [edge.v0, edge.v1] {
                degree[v, default: 0] += 1
                if count == 1 { border.insert(v) }
            }
        }
        for (v, count) in degree where !border.contains(v) {
            out.interior += 1
            out.irregular += count == 4 ? 0 : 1
        }
        let index = try source.makeSurfaceIndex().get()
        for vertex in mesh.vertices {
            let hit = try XCTUnwrap(index.nearest(to: SIMD3(pgVec3d: vertex.position)))
            out.maxDistance = max(out.maxDistance, hit.distance)
        }
        return out
    }

    private func order(_ mesh: MeshHandle) -> [UInt64: Int] {
        Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
    }

    private func positions(_ mesh: MeshHandle) -> [SIMD3<Double>] { mesh.vertices.map { SIMD3(pgVec3d: $0.position) } }

    func testPaintAndCurveRedistributeTheSameQuadBudget() throws {
        let plane = MeshHandle.plane(segX: 64, segZ: 64)
        let mask: [Float] = plane.vertices.map { $0.position.x < 0 ? 1 : 0 }
        let source = try XCTUnwrap(plane.withMask(mask))
        var settings = QuadRemeshSettings(targetFaces: 800)
        settings.curvatureAlignment = 0
        let uniform = try source.quadRemesh(settings).mesh
        settings.maskStrength = 1
        settings.flowGuide = [[-0.85, 0, -0.85], [0.85, 0, 0.85]]
        let guided = try source.quadRemesh(settings).mesh
        XCTAssertTrue(guided.validate().isValid)
        XCTAssertTrue(guided.faces.allSatisfy { $0.cornerCount == 4 })
        XCTAssertEqual(Double(guided.faceCount), 800, accuracy: 120)
        func density(_ mesh: MeshHandle) -> Double {
            let left = mesh.vertices.count { $0.position.x < -0.25 }
            let right = mesh.vertices.count { $0.position.x > 0.25 }
            return Double(left) / Double(max(right, 1))
        }
        func diagonalFraction(_ mesh: MeshHandle) -> Double {
            let points = positions(mesh), lookup = order(mesh)
            var total = 0, aligned = 0
            for edge in mesh.edges {
                let a = points[lookup[edge.v0]!], b = points[lookup[edge.v1]!]
                guard abs(a.x) <= 0.65, abs(a.z) <= 0.65, abs(a.x - a.z) <= 0.24 else { continue }
                total += 1
                // Within 15 degrees of either the guide or its perpendicular.
                if abs(cos(2 * atan2(a.x - b.x, a.z - b.z))) < 0.5 { aligned += 1 }
            }
            XCTAssertGreaterThan(total, 100)
            return Double(aligned) / Double(max(total, 1))
        }
        XCTAssertEqual(density(uniform), 1, accuracy: 0.25)
        XCTAssertGreaterThan(density(guided), 1.8)
        XCTAssertGreaterThan(diagonalFraction(guided), diagonalFraction(uniform) + 0.5)
        XCTAssertEqual(source.vertices.map(\.mask), mask)
        XCTAssertEqual(try source.quadRemesh(settings).mesh.contentHashHex, guided.contentHashHex)
    }

    func testFlowGuideUsesBothObjectTransformsAndRejectsMisses() throws {
        let history = TransactionHistory(initialSnapshot: DocumentSnapshot.makeEmpty())
        let id = ObjectID(), path = ObjectID(), meshID = MeshID()
        _ = history.commit(command: .addPrimitive(name: "Surface", kind: .uvSphere(), objectID: id, meshID: MeshID()))
        _ = history.commit(command: .addPrimitive(name: "Guide", kind: .uvSphere(), objectID: path, meshID: meshID))
        var scene = history.committedSnapshot
        scene.objects[id]?.transform.translation = [2, 0, 0]
        scene.objects[path]?.transform.translation = [1, 0, 0]
        scene.geometrySources[meshID] = .curve(CurveSource(points: [CurvePoint([0, 0, 0]), CurvePoint([2, 0, 0])]))
        XCTAssertEqual(try QuadRemeshSettings.guide(path, for: id, in: scene), [[-1, 0, 0], [1, 0, 0]])
        XCTAssertThrowsError(try QuadRemeshSettings.guide(id, for: path, in: scene))
        var settings = QuadRemeshSettings(targetFaces: 400)
        settings.flowGuide = [[0, 20, 0], [1, 20, 0]]
        XCTAssertThrowsError(try MeshHandle.plane().quadRemesh(settings))
        settings.flowGuide = [.zero, .zero]
        XCTAssertThrowsError(try settings.validate())
        settings.flowGuide = []
        settings.maskStrength = .nan
        XCTAssertThrowsError(try settings.validate())
    }

    func testGuidedHousingKeepsItsCircularSilhouette() throws {
        let casing = MeshHandle.cylinder(radius: 1, height: 2, segments: 96)
        let painted = try XCTUnwrap(casing.withMask(casing.vertices.map { $0.position.y > 0 ? 1 : 0 }))
        var settings = QuadRemeshSettings(targetFaces: 1600)
        settings.maskStrength = 0.5
        settings.symmetry = [.x]
        settings.flowGuide = [[1, -0.8, 0], [1, 0.8, 0]]
        let mesh = try painted.quadRemesh(settings).mesh
        let quality = try measure(mesh, against: casing)
        XCTAssertEqual(quality.open, 0)
        XCTAssertEqual(quality.overloaded, 0)
        XCTAssertLessThan(quality.maxDistance, 0.005)
        let points = positions(mesh)
        for sign in [-1.0, 1.0] {
            let rim = points.filter { abs($0.y - sign) < 0.001 }
            XCTAssertFalse(rim.isEmpty)
            for i in 0..<64 {
                let angle = Double(i) * .pi / 32
                let extent = rim.reduce(0.0) { max($0, $1.x * cos(angle) + $1.z * sin(angle)) }
                XCTAssertEqual(extent, 1, accuracy: 0.015)
            }
        }
    }

    func testPureQuadsOnClosedSurface() throws {
        let source = MeshHandle.torus(majorRadius: 1, minorRadius: 0.35, majorSegments: 96, minorSegments: 48)
        let result = try source.quadRemesh(QuadRemeshSettings(targetFaces: 2_000))
        let quality = try measure(result.mesh, against: source)
        XCTAssertTrue(result.mesh.validate().isValid)
        XCTAssertEqual(result.triangleCount, 0)
        XCTAssertTrue(result.mesh.faces.allSatisfy { $0.cornerCount == 4 })
        XCTAssertEqual(quality.open, 0)
        XCTAssertEqual(quality.overloaded, 0)
        XCTAssertEqual(quality.irregular, result.irregularVertexCount)
        XCTAssertLessThan(Double(quality.irregular), 0.1 * Double(quality.interior))
        XCTAssertLessThan(quality.maxDistance, 0.01)
        XCTAssertEqual(Double(result.mesh.faceCount), 2_000, accuracy: 300)
        // One handle, as before.
        XCTAssertEqual(result.mesh.vertexCount - result.mesh.edgeCount + result.mesh.faceCount, 0)
    }

    func testDominantModeKeepsFewTriangles() throws {
        var settings = QuadRemeshSettings(targetFaces: 2_000)
        settings.faces = .dominant
        let result = try MeshHandle.uvSphere(radius: 1, segments: 96, rings: 48).quadRemesh(settings)
        XCTAssertTrue(result.mesh.validate().isValid)
        XCTAssertGreaterThan(Double(result.quadCount), 0.9 * Double(result.mesh.faceCount))
        XCTAssertTrue(result.mesh.faces.allSatisfy { $0.cornerCount == 3 || $0.cornerCount == 4 })
    }

    func testSharpEdgesStayExact() throws {
        let source = MeshHandle.cube(size: SIMD3(2, 1.4, 1))
        let result = try source.quadRemesh(QuadRemeshSettings(targetFaces: 1_200))
        XCTAssertLessThan(try measure(result.mesh, against: source).maxDistance, 1e-9)
        // Every corner survives, and each fold of the result runs along a cube edge.
        let half = SIMD3(1, 0.7, 0.5), points = positions(result.mesh)
        let corners = points.filter { simd_distance(simd_abs($0), half) < 1e-9 }
        XCTAssertEqual(corners.count, 8)
        let folded = points.filter { p in (0..<3).filter { abs(abs(p[$0]) - half[$0]) < 1e-9 }.count >= 2 }
        XCTAssertEqual(folded.count, result.featureEdgeCount - 4) // 12 lines meeting in 8 corners
        XCTAssertEqual(abs(result.mesh.signedVolume), 2.8, accuracy: 1e-9)
    }

    func testCreaseWeightsVaryAlongOneLine() throws {
        let plane = MeshHandle.plane(segX: 32, segZ: 32)
        let place = Dictionary(uniqueKeysWithValues: plane.vertices.map { ($0.id, SIMD3(pgVec3d: $0.position)) })
        let line = plane.edges.filter { abs(place[$0.v0]!.x) < 1e-9 && abs(place[$0.v1]!.x) < 1e-9 }
        XCTAssertEqual(line.count, 32)
        func weight(_ z: Double) -> Float { z < 0 ? 0.25 : 0.75 }
        let source = try plane.settingCreases(edgeIDs: line.map(\.id),
            weights: line.map { weight((place[$0.v0]!.z + place[$0.v1]!.z) / 2) })
        let mesh = try source.quadRemesh(QuadRemeshSettings(targetFaces: 400)).mesh
        let points = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3(pgVec3d: $0.position)) })
        var length: [Float: Double] = [:]
        for edge in mesh.edges where pg_edge_crease_weight(edge.flags) > 0 {
            let a = points[edge.v0]!, b = points[edge.v1]!
            XCTAssertEqual(max(abs(a.x), abs(b.x)), 0, accuracy: 1e-9)
            XCTAssertEqual(pg_edge_crease_weight(edge.flags), weight((a.z + b.z) / 2))
            length[pg_edge_crease_weight(edge.flags), default: 0] += simd_distance(a, b)
        }
        XCTAssertEqual(length.count, 2)
        XCTAssertEqual(length.values.reduce(0, +), 2, accuracy: 1e-9)
    }

    func testSymmetryIsExact() throws {
        let source = MeshHandle.uvSphere(radius: 1, segments: 64, rings: 33)
        var settings = QuadRemeshSettings(targetFaces: 1_500)
        settings.symmetry = [.x, .z]
        let mesh = try source.quadRemesh(settings).mesh
        let points = Set(positions(mesh))
        XCTAssertEqual(points.count, mesh.vertexCount)
        for p in points {
            XCTAssertTrue(points.contains(SIMD3(p.x == 0 ? 0 : -p.x, p.y, p.z)))
            XCTAssertTrue(points.contains(SIMD3(p.x, p.y, p.z == 0 ? 0 : -p.z)))
        }
        XCTAssertGreaterThan(points.filter { $0.x == 0 }.count, 20)
        XCTAssertTrue(mesh.validate().isValid)
    }

    func testOpenBorderKeepsItsOutline() throws {
        let source = MeshHandle.sinusoidGrid(quadsX: 60, quadsZ: 60, sizeX: 4, sizeZ: 4, amplitude: 0.3, seed: 7)
        let result = try source.quadRemesh(QuadRemeshSettings(targetFaces: 1_000))
        let quality = try measure(result.mesh, against: source)
        XCTAssertGreaterThan(quality.open, 80)
        XCTAssertEqual(quality.overloaded, 0)
        XCTAssertEqual(result.mesh.bounds.min.x, source.bounds.min.x, accuracy: 1e-6)
        XCTAssertEqual(result.mesh.bounds.max.z, source.bounds.max.z, accuracy: 1e-6)
    }

    func testDeterministicAndDisconnected() throws {
        let part = MeshHandle.uvSphere(radius: 1, segments: 48, rings: 24)
        let lookup = order(part)
        var points: [SIMD3<Double>] = [], counts: [UInt32] = [], indices: [UInt32] = []
        for i in 0..<3 {
            let base = UInt32(points.count)
            points += positions(part).map { $0 * SIMD3(1, i == 2 ? 0.02 : 1, 1) + SIMD3(Double(i) * 2.5, 0, 0) }
            counts += part.faces.map(\.cornerCount)
            indices += part.corners.map { UInt32(lookup[$0.vertexID]!) + base }
        }
        let source = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: counts, faceVertexIndices: indices).get().mesh
        let a = try source.quadRemesh(QuadRemeshSettings(targetFaces: 2_000)).mesh
        let b = try source.quadRemesh(QuadRemeshSettings(targetFaces: 2_000)).mesh
        XCTAssertEqual(a.contentHashHex, b.contentHashHex)
        XCTAssertEqual(positions(a), positions(b))
        XCTAssertEqual(a.vertexCount - a.edgeCount + a.faceCount, 6) // three spheres
    }

    func testNonManifoldInputIsCutOpen() throws {
        // Three walls sharing one edge.
        var points = [SIMD3<Double>(0, 0, 0), SIMD3(0, 1, 0)], indices: [UInt32] = []
        for i in 0..<3 {
            let angle = Double(i) * 2 * .pi / 3, out = SIMD3(cos(angle), 0, sin(angle)), n = UInt32(points.count)
            points += [out, out + SIMD3(0, 1, 0)]
            indices += [0, n, n + 1, 1]
        }
        let source = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: [4, 4, 4], faceVertexIndices: indices,
                                                 allowReadOnlyFallback: true).get().mesh
        XCTAssertTrue(source.isReadOnlyPreview)
        let result = try source.quadRemesh(QuadRemeshSettings(targetFaces: 300))
        XCTAssertEqual(result.cutEdgeCount, 1)
        XCTAssertFalse(result.mesh.isReadOnlyPreview)
        XCTAssertTrue(result.mesh.validate().isValid)
        XCTAssertTrue(result.summary.contains("cut open"))
    }

    func testMaterialsColorsAndUVs() throws {
        // A plane with two materials, a colour ramp and a planar UV map.
        let n = 24, side = n + 1
        var points: [SIMD3<Double>] = [], indices: [UInt32] = [], uvs: [SIMD2<Float>] = [], slots: [UInt32] = []
        for j in 0...n { for i in 0...n { points.append(SIMD3(Double(i) / Double(n), 0, Double(j) / Double(n))) } }
        for j in 0..<n { for i in 0..<n {
            for v in [j * side + i, (j + 1) * side + i, (j + 1) * side + i + 1, j * side + i + 1] {
                indices.append(UInt32(v)); uvs.append(SIMD2(Float(points[v].x), Float(points[v].z)))
            }
            slots.append(i < n / 2 ? 0 : 1)
        } }
        var source = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 4, count: n * n),
            faceVertexIndices: indices, cornerUVs: uvs, faceMaterialSlots: slots).get().mesh
        source = try source.addingColorLayer(name: "Paint", colors: uvs.map { SIMD4($0.x, $0.y, 0, 1) })
        var settings = QuadRemeshSettings(targetFaces: 400)
        let unmapped = PG_CORNER_UNMAPPED_UV.rawValue

        let cleared = try source.quadRemesh(settings).mesh
        XCTAssertTrue(cleared.corners.allSatisfy { $0.flags & unmapped != 0 })
        XCTAssertEqual(cleared.uvLayers.map(\.id), source.uvLayers.map(\.id))

        settings.transferUVs = true
        let mesh = try source.quadRemesh(settings).mesh
        XCTAssertEqual(mesh.colorLayers.map(\.name), source.colorLayers.map(\.name))
        let lookup = order(mesh)
        for corner in mesh.corners {
            let p = mesh.vertices[lookup[corner.vertexID]!].position
            XCTAssertEqual(corner.flags & unmapped, 0)
            XCTAssertEqual(Double(corner.uv.x), p.x, accuracy: 0.002)
            XCTAssertEqual(Double(corner.uv.y), p.z, accuracy: 0.002)
        }
        // No face straddles the material border.
        var seen = Set<UInt32>()
        for face in mesh.faces {
            let xs = (0..<face.cornerCount).map { mesh.vertices[lookup[mesh.corners[Int(face.cornerStart + $0)].vertexID]!].position.x }
            seen.insert(face.materialSlot)
            XCTAssertTrue(face.materialSlot == 0 ? xs.max()! <= 0.5 + 1e-9 : xs.min()! >= 0.5 - 1e-9)
        }
        XCTAssertEqual(seen, [0, 1])
    }

    func testProgressAndCancellation() async throws {
        let source = MeshHandle.uvSphere(radius: 1, segments: 128, rings: 64)
        let broker = ResourceBroker()
        var steps: [Double] = []
        _ = try source.quadRemesh(QuadRemeshSettings(targetFaces: 2_000), resourceBroker: broker) { steps.append($0); return true }
        XCTAssertEqual(steps, steps.sorted())
        XCTAssertGreaterThan(steps.count, 20)
        XCTAssertGreaterThan(steps.last ?? 0, 0.9)
        for limit in [0.0, 0.3, 0.8] {
            XCTAssertThrowsError(try source.quadRemesh(QuadRemeshSettings(targetFaces: 2_000), resourceBroker: broker) { $0 < limit }) {
                XCTAssertTrue($0 is CancellationError)
            }
        }
        let task = Task { try source.quadRemesh(QuadRemeshSettings(targetFaces: 200_000), resourceBroker: broker) }
        task.cancel()
        let result = await task.result
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
    }

    func testRefusesBadRequests() {
        let cube = MeshHandle.cube()
        XCTAssertThrowsError(try cube.quadRemesh(QuadRemeshSettings(targetFaces: 3)))
        XCTAssertThrowsError(try MeshHandle.empty().quadRemesh(QuadRemeshSettings()))
        var settings = QuadRemeshSettings()
        settings.sharpAngleDegrees = .nan
        XCTAssertThrowsError(try cube.quadRemesh(settings))
        settings = QuadRemeshSettings(targetFaces: 500_000)
        let small = ResourceBroker(limits: ResourceRequest(cpuScratchBytes: 1 << 20))
        XCTAssertThrowsError(try cube.quadRemesh(settings, resourceBroker: small)) { XCTAssertTrue($0 is ResourceRefusal) }
    }

    func testDestinationsPublishInOneUndoStep() throws {
        let history = TransactionHistory(initialSnapshot: DocumentSnapshot.makeEmpty())
        let id = ObjectID(), meshID = MeshID()
        guard case .committed = history.commit(command: .addPrimitive(name: "Sculpt", kind: .uvSphere(), objectID: id, meshID: meshID)) else {
            return XCTFail("setup")
        }
        let before = history.committedSnapshot, source = try XCTUnwrap(before.meshes[meshID])
        let mesh = try source.quadRemesh(QuadRemeshSettings(targetFaces: 400)).mesh

        guard case .committed = history.commit(command: try QuadRemeshDestination.newObject.command(for: mesh, objectID: id, in: before)) else {
            return XCTFail("new object")
        }
        var scene = history.committedSnapshot
        let copy = try XCTUnwrap(scene.objects.values.first { $0.name == "Sculpt Retopo" })
        XCTAssertEqual(scene.objects[id]?.viewportVisible, false)
        XCTAssertEqual(scene.meshes[meshID]?.contentHashHex, source.contentHashHex)
        XCTAssertEqual(copy.transform, scene.objects[id]?.transform)
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot.objects.count, before.objects.count)
        XCTAssertEqual(history.committedSnapshot.objects[id]?.viewportVisible, true)

        guard case .committed = history.commit(command: try QuadRemeshDestination.replace.command(for: mesh, objectID: id, in: history.committedSnapshot)) else {
            return XCTFail("replace")
        }
        XCTAssertEqual(history.committedSnapshot.meshes[meshID]?.faceCount, mesh.faceCount)

        guard case .committed = history.commit(command: .addShapeKey(objectID: id, shapeKey: ShapeKey(name: "Smile"))) else {
            return XCTFail("shape key")
        }
        scene = history.committedSnapshot
        XCTAssertThrowsError(try QuadRemeshDestination.replace.check(id, in: scene))
        XCTAssertNoThrow(try QuadRemeshDestination.newObject.check(id, in: scene))
    }
}
