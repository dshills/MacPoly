import XCTest
import simd
import PolyCore
import PolyStorage
@testable import PolyEvaluation

final class VertexGroupTests: XCTestCase {
    private func grid() throws -> MeshHandle {
        try MeshHandle.plane().applySubdivide(levels: 3, preserveBoundaries: true, pinBoundaryCorners: true).get().mesh
    }

    private func right(_ mesh: MeshHandle) -> VertexWeights {
        VertexWeights(Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, $0.position.x > 0.01 ? Float(1) : 0) }))
    }

    private func document(_ mesh: MeshHandle, groups: [VertexGroup], modifiers: [ModifierSpec] = []) throws -> (DocumentSnapshot, ObjectID) {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        scene.meshes[data.meshID] = mesh.clone(withNewID: data.meshID)
        data.vertexGroups = groups
        data.modifiers = modifiers
        scene.objects[id]?.kind = .mesh(data)
        return (scene, id)
    }

    private func evaluate(_ mesh: MeshHandle, _ groups: [VertexGroup], _ modifiers: [ModifierSpec]) throws -> EvaluatedStackResult {
        let (scene, id) = try document(mesh, groups: groups, modifiers: modifiers)
        let data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        let context = ModifierStackEvaluator.sceneContext(snapshot: scene, host: id, data: data, world: matrix_identity_double4x4,
                                                          matrices: [:], seconds: 0)
        return ModifierStackEvaluator.evaluate(baseMesh: mesh, modifiers: modifiers, sceneContext: context)
    }

    func testLimitedDisplaceLeavesTheRestAlone() throws {
        let mesh = try grid(), group = VertexGroup(name: "Right", weights: right(mesh))
        let kind = ModifierKind.displace(strength: 0.5, scale: 3, octaves: 2, seed: 7)
        let result = try evaluate(mesh, [group], [ModifierSpec(kind: kind, reach: .init(.group(group.id)))])
        XCTAssertTrue(result.isValid, "\(result.allDiagnostics)")
        var moved = 0
        for (before, after) in zip(mesh.vertices, result.mesh.vertices) {
            let distance = simd_distance(SIMD3(pgVec3d: before.position), SIMD3(pgVec3d: after.position))
            if before.position.x > 0.01 { if distance > 1e-6 { moved += 1 } } else { XCTAssertLessThan(distance, 1e-9) }
        }
        XCTAssertGreaterThan(moved, 5)
    }

    func testLimitFollowsCopiesMadeByAnEarlierModifier() throws {
        let mesh = try grid(), group = VertexGroup(name: "Right", weights: right(mesh))
        let copies = ModifierSpec(kind: .array(count: 3, offset: [10, 0, 0], rotationDegrees: .zero, scale: [1, 1, 1]))
        let bump = ModifierSpec(kind: .displace(strength: 0.5, scale: 3, octaves: 2, seed: 7), reach: .init(.group(group.id)))
        let plain = try evaluate(mesh, [group], [copies]), result = try evaluate(mesh, [group], [copies, bump])
        XCTAssertTrue(result.isValid, "\(result.allDiagnostics)")
        XCTAssertEqual(result.mesh.vertexCount, mesh.vertexCount * 3)
        for copy in 0..<3 {
            var moved = 0
            for (before, after) in zip(plain.mesh.vertices, result.mesh.vertices) {
                let x = before.position.x - Double(copy) * 10
                guard abs(x) < 5 else { continue }
                let distance = simd_distance(SIMD3(pgVec3d: before.position), SIMD3(pgVec3d: after.position))
                if x > 0.01 { if distance > 1e-6 { moved += 1 } } else { XCTAssertLessThan(distance, 1e-9) }
            }
            XCTAssertGreaterThan(moved, 5, "copy \(copy)")
        }
    }

    func testLimitedBevelCutsOnlyTheTop() throws {
        let cube = MeshHandle.cube()
        let top = VertexWeights(Dictionary(uniqueKeysWithValues: cube.vertices.filter { $0.position.y > 0 }.map { ($0.id, Float(1)) }))
        let group = VertexGroup(name: "Top", weights: top)
        let kind = ModifierKind.bevel(width: 0.2, segments: 2, filter: .all, angleDegrees: 30)
        let result = try evaluate(cube, [group], [ModifierSpec(kind: kind, reach: .init(.group(group.id)))])
        XCTAssertTrue(result.isValid, "\(result.allDiagnostics)")
        XCTAssertEqual(result.mesh.vertices.filter { $0.position.y < -0.99 }.count, 4)
        XCTAssertGreaterThan(result.mesh.vertexCount, 12)
        XCTAssertTrue(try result.mesh.inspect().get().isWatertight)
    }

    func testLimitedBevelFadesWithTheWeights() throws {
        let cube = MeshHandle.cube()
        // The top edges at x = 1 get the full width and those at x = -1 half of it.
        let weights = VertexWeights(Dictionary(uniqueKeysWithValues: cube.vertices.filter { $0.position.y > 0 }.map { ($0.id, $0.position.x > 0 ? Float(1) : 0.5) }))
        let group = VertexGroup(name: "Top", weights: weights)
        let kind = ModifierKind.bevel(width: 0.2, segments: 1, filter: .all, angleDegrees: 30)
        let result = try evaluate(cube, [group], [ModifierSpec(kind: kind, reach: .init(.group(group.id)))])
        XCTAssertTrue(result.isValid, "\(result.allDiagnostics)")
        XCTAssertTrue(try result.mesh.inspect().get().isWatertight)
        let size = cube.bounds.max.x, roof = result.mesh.vertices.filter { $0.position.y > size - 1e-6 }
        XCTAssertEqual(roof.map(\.position.x).max()!, size - 0.2, accuracy: 1e-6)
        XCTAssertEqual(roof.map(\.position.x).min()!, -size + 0.1, accuracy: 1e-6)
    }

    func testLimitedSolidifyThickensOnlyTheArea() throws {
        let mesh = try grid(), group = VertexGroup(name: "Right", weights: right(mesh))
        let kind = ModifierKind.solidify(thickness: 0.2, offset: 0, createRim: true)
        let result = try evaluate(mesh, [group], [ModifierSpec(kind: kind, reach: .init(.group(group.id)))])
        XCTAssertTrue(result.isValid, "\(result.allDiagnostics)")
        XCTAssertGreaterThan(result.mesh.faceCount, mesh.faceCount)
        XCTAssertLessThan(result.mesh.faceCount, mesh.faceCount * 2)
        for vertex in result.mesh.vertices where vertex.position.x < -0.01 { XCTAssertEqual(vertex.position.y, 0, accuracy: 1e-9) }
    }

    func testInvertedAndMissingAreas() throws {
        let mesh = try grid(), group = VertexGroup(name: "Right", weights: right(mesh))
        let kind = ModifierKind.displace(strength: 0.5, scale: 3, octaves: 2, seed: 7)
        let outside = try evaluate(mesh, [group], [ModifierSpec(kind: kind, reach: .init(.group(group.id), inverted: true))])
        for (before, after) in zip(mesh.vertices, outside.mesh.vertices) where before.position.x > 0.01 {
            XCTAssertEqual(simd_distance(SIMD3(pgVec3d: before.position), SIMD3(pgVec3d: after.position)), 0, accuracy: 1e-9)
        }
        let missing = try evaluate(mesh, [], [ModifierSpec(kind: kind, reach: .init(.group(group.id)))])
        XCTAssertFalse(missing.isValid)
        XCTAssertEqual(missing.allDiagnostics.first?.code, "MOD_REACH_MISSING")
    }

    func testGroupsFollowMeshEditsAndUndo() throws {
        let mesh = try grid(), group = VertexGroup(name: "Right", weights: right(mesh))
        let (scene, id) = try document(mesh, groups: [group])
        let meshID = try XCTUnwrap(scene.objects[id]?.kind.meshData?.meshID)
        let finer = try mesh.applySubdivide(levels: 1, preserveBoundaries: true, pinBoundaryCorners: true).get().mesh.clone(withNewID: meshID)
        let next = try DocumentReducer.apply(command: .replaceMesh(meshID: meshID, newMesh: finer, label: "Edit"), to: scene, selection: .init()).get().snapshot
        let weights = try XCTUnwrap(next.objects[id]?.kind.meshData?.vertexGroups.first?.weights)
        for vertex in finer.vertices {
            if vertex.position.x > 0.3 { XCTAssertEqual(weights[vertex.id], 1, accuracy: 0.01) }
            if vertex.position.x < -0.01 { XCTAssertEqual(weights[vertex.id], 0, accuracy: 0.01) }
        }
    }

    func testRenumberedMeshFollowsTheSurface() throws {
        let mesh = try grid(), weights = right(mesh)
        // The same surface, counted from one in the opposite order.
        let points = mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }, last = UInt32(points.count - 1)
        let order = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, UInt32($0)) })
        let other = try MeshHandle.buildFromRaw(id: MeshID(), positions: points.reversed(), faceCornerCounts: mesh.faces.map(\.cornerCount),
            faceVertexIndices: mesh.corners.map { last - order[$0.vertexID]! }, cornerUVs: mesh.corners.map { SIMD2($0.uv.x, $0.uv.y) },
            allowReadOnlyFallback: false).get().mesh
        let carried = try weights.carried(from: mesh, to: other)
        for vertex in other.vertices {
            XCTAssertEqual(carried[vertex.id], vertex.position.x > 0.01 ? 1 : 0, accuracy: 0.01)
        }
    }

    @MainActor
    func testSeparateFacesKeepsModifierReachAndCanvasVisibility() throws {
        let mesh = MeshHandle.plane(width: 3, depth: 2, segX: 3, segZ: 2)
        let weights = VertexWeights(Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map {
            ($1.id, Float($0 % 5) / 4)
        }))
        let group = VertexGroup(name: "Panel", weights: weights)
        let displace = ModifierSpec(name: "Relief", kind: .displace(strength: 0.45, scale: 2.7, octaves: 3, seed: 853),
                                    reach: .init(.group(group.id)), hiddenIn: [.canvas])
        let smooth = ModifierSpec(enabled: false, kind: .smooth(factor: 0.25, iterations: 1),
                                  reach: .init(.group(group.id), inverted: true), hiddenIn: [.editMode])
        let (initial, id) = try document(mesh, groups: [group], modifiers: [displace, smooth])
        let parent = SceneObject(name: "Frame", collectionID: initial.rootCollectionID,
            transform: Transform(translation: [4, 2, 1], rotation: Quatd(axis: [1, 0, 0], angleRadians: 0.5), scale: [1.5, 2, 1]), kind: .empty)
        var scene = try DocumentReducer.apply(command: .addObject(object: parent), to: initial, selection: SelectionState()).get().snapshot
        scene.objects[id]?.parentID = parent.id
        var selection = SelectionState(domain: .face, selectedObjectIDs: [id], activeObjectID: id)
        try selection.beginMeshEditing(in: scene)
        selection.selectedFaceIDs = Set(mesh.faces.prefix(2).map(\.id))

        func points(_ doc: DocumentSnapshot, _ object: ObjectID, _ quality: EvaluationQuality) throws -> [SIMD3<Double>] {
            let packet = SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: quality)
            let instance = try XCTUnwrap(packet.instances.first { $0.objectID == object })
            let evaluated = try XCTUnwrap(packet.meshes[instance.contentKey]?.meshHandle)
            return evaluated.vertices.map { instance.worldMatrix.transformPoint(.init(pgVec3d: $0.position)) }
        }
        let full = try points(scene, id, .full), canvas = try points(scene, id, .viewport)
        XCTAssertNotEqual(full, canvas)
        let history = TransactionHistory(initialSnapshot: scene, initialSelection: selection)
        XCTAssertTrue(history.commit(command: try MeshEditOperation.separate(snapshot: scene, selection: selection)).isCommitted)
        let parts = history.committedSnapshot
        let part = try XCTUnwrap(parts.objectOrder.first { scene.objects[$0] == nil })
        let copied = try XCTUnwrap(parts.objects[part]?.kind.meshData?.modifiers)
        XCTAssertEqual(Set((copied + [displace, smooth]).map(\.id)).count, 4)
        let expected = zip(copied, [displace, smooth]).map { copy, source in
            ModifierSpec(id: copy.id, name: source.name, enabled: source.enabled, kind: source.kind,
                         reach: source.reach, hiddenIn: source.hiddenIn)
        }
        func check(_ doc: DocumentSnapshot) throws {
            for item in [id, part] {
                XCTAssertEqual(doc.objects[item]?.kind.meshData?.modifiers, item == id ? [displace, smooth] : expected)
                let data = try XCTUnwrap(doc.objects[item]?.kind.meshData)
                let raw = try XCTUnwrap(doc.meshes[data.meshID])
                let ids = Set(raw.vertices.map(\.id))
                XCTAssertEqual(data.vertexGroups.first?.weights.dictionary, weights.dictionary.filter { ids.contains($0.key) })
                // Displace can renumber evaluated vertices. Match the distinct world positions on this flat grid.
                for (quality, reference) in [(EvaluationQuality.full, full), (.viewport, canvas)] {
                    let positions = try points(doc, item, quality)
                    XCTAssertEqual(positions.count, ids.count)
                    let error = positions.map { p in reference.map { simd_distance(p, $0) }.min() ?? .infinity }.max()
                    XCTAssertLessThan(try XCTUnwrap(error), 1e-10, "\(item) \(quality)")
                }
            }
        }
        try check(parts)
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot, scene)
        XCTAssertEqual(history.currentSelection, selection)
        _ = try history.redo().get()
        try check(history.committedSnapshot)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try PackageWriter().write(snapshot: history.committedSnapshot, to: url)
        try check(PackageReader().read(at: url).snapshot)
    }

    func testVisibilityPerPlace() throws {
        let kind = ModifierKind.subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true)
        let (scene, id) = try document(.cube(), groups: [], modifiers: [ModifierSpec(kind: kind, hiddenIn: [.canvas])])
        func count(_ quality: EvaluationQuality) throws -> Int {
            let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: quality)
            let instance = try XCTUnwrap(packet.instances.first { $0.objectID == id })
            return try XCTUnwrap(packet.meshes[instance.contentKey]).vertexCount
        }
        XCTAssertEqual(try count(.viewport), 8)
        XCTAssertEqual(try count(.full), 26)
    }
}
