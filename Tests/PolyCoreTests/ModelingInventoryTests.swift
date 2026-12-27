import XCTest
import PolyCore
import PolyGeometry

/// Local behavior checks for individual inventory decisions. These are not
/// cross-tool comparisons or a substitute for the complete Q11 case.
final class ModelingInventoryTests: XCTestCase {
    func testSelectInvertAndClearFaceDomain() throws {
        let doc = DocumentSnapshot.makeDefault()
        var selection = doc.defaultInitialSelection
        selection.mode = .edit
        selection.domain = .face
        let mesh = try XCTUnwrap(doc.meshes.values.first)
        let ids = Set(mesh.faces.map(\.id))
        selection.selectAllComponents(in:doc)
        XCTAssertEqual(selection.selectedFaceIDs,ids)
        let first = mesh.faces[0].id
        selection.selectedFaceIDs = [first]
        selection.selectAllComponents(in:doc,invert:true)
        XCTAssertEqual(selection.selectedFaceIDs,ids.subtracting([first]))
        selection.clearComponentSelection()
        XCTAssertTrue(selection.selectedFaceIDs.isEmpty)
    }

    func testLoopAndRingOnInteriorQuadGrid() throws {
        let plane = MeshHandle.plane(width:4,depth:4,segX:4,segZ:4)
        let pos = Dictionary(uniqueKeysWithValues:plane.vertices.map { ($0.id,$0.position) })
        let horizontal = plane.edges.filter { pos[$0.v0]?.z == pos[$0.v1]?.z }
        let loop = horizontal.filter { pos[$0.v0]?.z == 0 }
        let first = try XCTUnwrap(loop.first)
        let endpoints = Set([pos[first.v0]?.x,pos[first.v1]?.x])
        let ring = horizontal.filter { Set([pos[$0.v0]?.x,pos[$0.v1]?.x]) == endpoints }
        XCTAssertEqual(loop.count,4)
        XCTAssertEqual(ring.count,5)
        XCTAssertEqual(Set(try plane.selectLoop(startEdgeID:first.id).get()),Set(loop.map(\.id)))
        XCTAssertEqual(Set(try plane.selectRing(startEdgeID:first.id).get()),Set(ring.map(\.id)))
        XCTAssertThrowsError(try plane.selectLoop(startEdgeID:UInt64.max).get())
        XCTAssertThrowsError(try plane.selectRing(startEdgeID:UInt64.max).get())
    }

    func testGrowAndShrinkOneVertexStep() throws {
        let plane = MeshHandle.plane(width:4,depth:4,segX:4,segZ:4)
        let seed = try XCTUnwrap(plane.vertices.first { $0.position.x == 0 && $0.position.z == 0 })
        let neighbors = plane.vertices.filter { abs($0.position.x) + abs($0.position.z) <= 1 }
        let expanded = try plane.selectGrow(domain:.vertex,ids:[seed.id]).get()
        XCTAssertEqual(expanded.count,5)
        XCTAssertEqual(Set(expanded),Set(neighbors.map(\.id)))
        XCTAssertEqual(try plane.selectShrink(domain:.vertex,ids:expanded).get(),[seed.id])
    }

    func testLinkedSelectionStaysInOneDisconnectedIsland() throws {
        let base = MeshHandle.plane(segX:2,segZ:2)
        let pair = try base.join(secondary:base,secondaryToPrimary:Transform(translation:[4,0,0]).matrix).get().mesh
        XCTAssertEqual(pair.faceCount,8)
        let a = Set(try pair.selectConnected(domain:.face,ids:[pair.faces[0].id]).get())
        let b = Set(try pair.selectConnected(domain:.face,ids:[pair.faces[7].id]).get())
        XCTAssertEqual(a.count,4)
        XCTAssertTrue(a.isDisjoint(with:b))
        XCTAssertEqual(a.union(b),Set(pair.faces.map(\.id)))
    }

    func testSharpAndSeamFlagsAreIndependent() throws {
        let plane = MeshHandle.plane()
        let edge = plane.edges[0].id
        let sharp = UInt32(PG_EDGE_SHARP.rawValue), seam = UInt32(PG_EDGE_SEAM.rawValue)
        let both = try plane.setEdgeFlags(edgeIDs:[edge],setFlags:sharp|seam).get().mesh
        XCTAssertEqual(both.edges[0].flags & (sharp|seam),sharp|seam)
        let onlySharp = try both.setEdgeFlags(edgeIDs:[edge],clearFlags:seam).get().mesh
        XCTAssertEqual(onlySharp.edges[0].flags & (sharp|seam),sharp)
        let onlySeam = try both.setEdgeFlags(edgeIDs:[edge],clearFlags:sharp).get().mesh
        XCTAssertEqual(onlySeam.edges[0].flags & (sharp|seam),seam)
    }

    func testFaceFlagsAndWindingAreDistinct() throws {
        let base = MeshHandle.cube()
        let face = base.faces[0].id, smooth = UInt32(PG_FACE_SMOOTH.rawValue)
        let shaded = try base.setFaceAttributes(faceIDs:[face],smooth:true).get().mesh
        XCTAssertEqual(shaded.faces[0].flags & smooth,smooth)
        XCTAssertEqual(shaded.faces[1].flags,base.faces[1].flags)
        let flat = try shaded.setFaceAttributes(faceIDs:[face],smooth:false).get().mesh
        XCTAssertEqual(flat.faces[0].flags & smooth,0)
        let flipped = try flat.flipNormals().get().mesh
        XCTAssertEqual(flipped.signedVolume,-flat.signedVolume,accuracy:1e-9)
        let outward = try flipped.recalculateNormals(outward:true).get().mesh
        XCTAssertGreaterThan(outward.signedVolume,0)
        XCTAssertEqual(outward.signedVolume,abs(base.signedVolume),accuracy:1e-9)
    }

    func testSpinCopiesDoNotRepeatFullCircleEndpoint() throws {
        let plane = MeshHandle.plane()
        let axis = SIMD3<Double>(4,0,0)
        let full = try plane.spinFaces(faceIDs:nil,axis:.y,center:axis,angleDegrees:360,steps:4).get()
        let half = try plane.spinFaces(faceIDs:nil,axis:.y,center:axis,angleDegrees:180,steps:4).get()
        XCTAssertEqual(full.faceCount,4)
        XCTAssertEqual(half.faceCount,5)
        XCTAssertEqual(full.vertexCount,16)
        XCTAssertEqual(try full.selectConnected(domain:.face,ids:[full.faces[0].id]).get().count,1)
    }
}

extension ModelingInventoryTests {
    func testRegionPerimeterNestedRimsAndOuterSheet() throws {
        let grid = MeshHandle.plane(width: 7, depth: 7, segX: 7, segZ: 7)
        let vertices = Dictionary(uniqueKeysWithValues: grid.vertices.map { ($0.id, $0.position) })
        let annulus = Set(grid.faces.filter { face in
            let v = (0..<4).map { vertices[grid.corners[Int(face.cornerStart) + $0].vertexID]! }
            let radius = v.map { max(abs($0.x), abs($0.z)) }.max()!
            return radius > 1 && radius < 2
        }.map(\.id))
        XCTAssertEqual(annulus.count, 8)
        let rim = try grid.boundaryLoop(faceIDs: annulus)
        XCTAssertEqual(rim.count, 16)
        XCTAssertEqual(try grid.loopRegion(edgeIDs: rim), annulus)
        let all = Set(grid.faces.map(\.id))
        XCTAssertEqual(try grid.loopRegion(edgeIDs: rim, larger: true), all.subtracting(annulus))
        let border = try grid.boundaryLoop(faceIDs: all)
        XCTAssertEqual(border, Set(try grid.selectTopology(.nonManifold(.edge))))
        XCTAssertEqual(try grid.loopRegion(edgeIDs: border), all)
        XCTAssertEqual(try grid.loopRegion(edgeIDs: border, larger: true), all)
    }

    func testRegionEqualSidesAndUnrelatedShells() throws {
        let base = MeshHandle.plane(segX: 2)
        let mesh = try base.join(secondary: base, secondaryToPrimary: Transform(translation: [4,0,0]).matrix).get().mesh
        let low = min(mesh.faces[0].id, mesh.faces[1].id)
        let high = max(mesh.faces[0].id, mesh.faces[1].id)
        let rim = try mesh.boundaryLoop(faceIDs: [high])
        XCTAssertEqual(try mesh.loopRegion(edgeIDs: rim), [low])
        XCTAssertEqual(try mesh.loopRegion(edgeIDs: rim, larger: true), [high])
        let both = rim.union(try mesh.boundaryLoop(faceIDs: [mesh.faces[3].id]))
        XCTAssertEqual(try mesh.loopRegion(edgeIDs: both), [low, min(mesh.faces[2].id, mesh.faces[3].id)])
    }

    func testRegionInvalidSelectionsNonSeparatingRingAndBudget() throws {
        let cube = MeshHandle.cube()
        XCTAssertThrowsError(try cube.boundaryLoop(faceIDs: []))
        XCTAssertThrowsError(try cube.boundaryLoop(faceIDs: [UInt64.max]))
        XCTAssertThrowsError(try cube.boundaryLoop(faceIDs: Set(cube.faces.map(\.id))))
        XCTAssertThrowsError(try cube.loopRegion(edgeIDs: [cube.edges[0].id]))
        XCTAssertThrowsError(try cube.loopRegion(edgeIDs: [UInt64.max]))
        XCTAssertThrowsError(try cube.loopRegion(edgeIDs: Set(cube.edges.map(\.id))))
        let broker = ResourceBroker(limits: .init(cpuScratchBytes: 1))
        XCTAssertThrowsError(try cube.boundaryLoop(faceIDs: [cube.faces[0].id], broker: broker))
        XCTAssertThrowsError(try cube.loopRegion(edgeIDs: [cube.edges[0].id], broker: broker))
        XCTAssertEqual(broker.snapshot.refusals, 2)
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
        let torus = MeshHandle.torus(majorSegments: 8, minorSegments: 8)
        let ring = Set(torus.vertices.prefix(8).map(\.id))
        let edges = Set(torus.edges.filter { ring.contains($0.v0) && ring.contains($0.v1) }.map(\.id))
        XCTAssertEqual(edges.count, 8)
        XCTAssertThrowsError(try torus.loopRegion(edgeIDs: edges))
    }

    func testRegionConversionAtomicAcrossCages() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let cubes = [MeshHandle.cube(), MeshHandle.cube()]
        for mesh in cubes {
            let obj = SceneObject(name: "Box", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
            scene.meshes[mesh.meshID] = mesh
            scene.objects[obj.id] = obj
            scene.objectOrder.append(obj.id)
        }
        var s = SelectionState(mode: .edit, domain: .face, selectedObjectIDs: scene.objectOrder,
                               activeObjectID: scene.objectOrder[0], selectedFaceIDs: [cubes[0].faces[0].id])
        var group = MeshComponentSelection()
        group.faces = [cubes[1].faces[1].id]
        s.setComponents(group, for: scene.objectOrder[1])
        try s.selectBoundaryLoop(in: scene)
        XCTAssertEqual(s.domain, .edge)
        XCTAssertEqual(s.totalComponentCount, 8)
        XCTAssertEqual(s.activeElementID, s.selectedEdgeIDs.min())
        XCTAssertTrue(s.selectedFaceIDs.isEmpty)
        let good = s
        group = s.components(for: scene.objectOrder[1])
        group.edges.removeFirst()
        s.setComponents(group, for: scene.objectOrder[1])
        let broken = s
        XCTAssertThrowsError(try s.selectLoopRegion(in: scene))
        XCTAssertEqual(s, broken)
        s = good
        try s.selectLoopRegion(in: scene)
        XCTAssertEqual(s.domain, .face)
        XCTAssertEqual(s.selectedFaceIDs, [cubes[0].faces[0].id])
        XCTAssertEqual(s.components(for: scene.objectOrder[1]).faces, [cubes[1].faces[1].id])
    }
}

final class SpinProfileTests: XCTestCase {
    private func strip(_ profile: [SIMD3<Double>]) throws -> (MeshHandle, [UInt64]) {
        let n = profile.count
        let corners = (0..<(n-1)).flatMap { i in [i,i+1,i+n+1,i+n].map(UInt32.init) }
        let mesh = try MeshHandle.buildFromRaw(positions: profile + profile.map { $0 + [0,0,0.2] },
            faceCornerCounts: Array(repeating: 4, count: n-1), faceVertexIndices: corners).get().mesh
        let ids = Set(mesh.vertices.prefix(n).map(\.id))
        return (mesh, mesh.edges.filter { ids.contains($0.v0) && ids.contains($0.v1) }.map(\.id))
    }

    func testFullTurnSharesTheSeamButSplitsUVs() throws {
        let (mesh, edges) = try strip([[1,-1,0], [1,0,0], [1,1,0]])
        for angle in [360.0,-360.0] {
            let tube = try mesh.spinProfile(edgeIDs: edges.reversed(), axis: .y, degrees: angle, steps: 8)
            XCTAssertTrue(tube.validate().isValid)
            XCTAssertEqual(tube.vertexCount, 24)
            XCTAssertEqual(tube.edgeCount, 40)
            XCTAssertEqual(tube.faceCount, 16)
            XCTAssertEqual(try tube.selectTopology(.nonManifold(.edge)).count, 16)
            let seam = tube.corners.filter { $0.vertexID == tube.vertices[1].id }
            XCTAssertEqual(Set(seam.map { $0.uv.x }), [0,1])
            XCTAssertEqual(Set(seam.map { $0.uv.y }), [0.5])
            XCTAssertGreaterThan(tube.faceNormal(faceID: tube.faces[0].id).x, 0.9)
        }
    }

    func testPartialTurnsAndPoles() throws {
        let (mesh, edges) = try strip([[0,-1,0], [1,0,0], [0,1,0]])
        let arc = try mesh.spinProfile(edgeIDs: edges, axis: .y, degrees: -90, steps: 4)
        XCTAssertEqual(arc.vertexCount, 7)
        XCTAssertEqual(arc.faceCount, 8)
        XCTAssertEqual(try XCTUnwrap(arc.vertices.last?.position.z), 1, accuracy: 1e-9)
        XCTAssertTrue(arc.faces.allSatisfy { $0.cornerCount == 3 })
        let closed = try mesh.spinProfile(edgeIDs: edges, axis: .y, degrees: 360, steps: 12)
        XCTAssertTrue(try closed.selectTopology(.nonManifold(.edge)).isEmpty)
        XCTAssertEqual(closed.vertexCount, 14)
    }

    func testInvalidProfilesAndBudgets() throws {
        let (mesh, edges) = try strip([[1,-1,0],[1,0,0],[1,1,0],[1,2,0]])
        for bad in [[],[edges[0],edges[0]],[edges[0],edges[2]],mesh.edges.map(\.id),[UInt64.max]] {
            XCTAssertThrowsError(try mesh.spinProfile(edgeIDs: bad, axis: .y, degrees: 360, steps: 32))
        }
        for angle in [0.0, .infinity, .nan, -361, 361] {
            XCTAssertThrowsError(try mesh.spinProfile(edgeIDs: edges, axis: .y, degrees: angle, steps: 32))
        }
        for count in [0,2,1025,Int.max] {
            XCTAssertThrowsError(try mesh.spinProfile(edgeIDs: edges, axis: .y, degrees: 360, steps: count))
        }
        XCTAssertThrowsError(try mesh.spinProfile(edgeIDs: edges, axis: .x, degrees: 360, steps: 32))
    }

    @MainActor func testUndoReturnsToTheSelectedProfile() throws {
        let (mesh, edges) = try strip([[1,-1,0],[1,0,0],[1,1,0]])
        var scene = DocumentSnapshot.makeEmpty()
        let item = SceneObject(name: "Profile", collectionID: scene.rootCollectionID,
            transform: Transform(translation: [2,3,4]), kind: .mesh(.init(meshID: mesh.meshID)))
        scene.meshes[mesh.meshID] = mesh
        scene.objects[item.id] = item
        scene.objectOrder.append(item.id)
        scene.collections[scene.rootCollectionID]?.objectIDs.append(item.id)
        var selection = SelectionState(mode: .edit, domain: .edge)
        selection.selectedObjectIDs = [item.id]
        selection.activeObjectID = item.id
        var parts = MeshComponentSelection()
        parts.edges = Set(edges)
        selection.setComponents(parts, for: item.id)
        let history = TransactionHistory(initialSnapshot: scene, initialSelection: selection)
        let command = try MeshEditOperation.spinProfile(snapshot: scene, selection: selection,
            axis: .y, degrees: 360, steps: 24)
        XCTAssertTrue(history.commit(command: command).isCommitted)
        let id = try XCTUnwrap(history.currentSelection.activeObjectID)
        XCTAssertNotEqual(id, item.id)
        XCTAssertEqual(history.committedSnapshot.objects[id]?.transform, item.transform)
        XCTAssertEqual(history.committedSnapshot.meshes[mesh.meshID], mesh)
        XCTAssertEqual(try history.undo().get(), "Spin Profile")
        XCTAssertEqual(history.currentSelection, selection)
        XCTAssertEqual(history.committedSnapshot, scene)
        XCTAssertEqual(try history.redo().get(), "Spin Profile")
        XCTAssertEqual(history.currentSelection.activeObjectID, id)
    }
}

extension ModelingInventoryTests {
    private func mirrorFixture(_ meshes: [MeshHandle], domain: ComponentDomain) -> (DocumentSnapshot, SelectionState) {
        var scene = DocumentSnapshot.makeEmpty()
        for mesh in meshes {
            let object = SceneObject(name: "Cage", collectionID: scene.rootCollectionID,
                                     transform: Transform(translation: [4, 5, 6]), kind: .mesh(.init(meshID: mesh.meshID)))
            scene.meshes[mesh.meshID] = mesh
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        }
        return (scene, SelectionState(mode: .edit, domain: domain, selectedObjectIDs: scene.objectOrder,
                                      activeObjectID: scene.objectOrder.first))
    }

    func testSelectMirrorLocalAxesExtendAndActiveVertex() throws {
        let cube = MeshHandle.cube()
        let (scene, initial) = mirrorFixture([cube], domain: .vertex)
        let seed = try XCTUnwrap(cube.vertices.first { SIMD3<Double>(pgVec3d: $0.position) == [1, 1, 1] })
        for axis in 0...2 {
            var target = SIMD3<Double>(repeating: 1)
            target[axis] = -1
            let other = try XCTUnwrap(cube.vertices.first { SIMD3<Double>(pgVec3d: $0.position) == target })
            var s = initial
            s.selectedVertexIDs = [seed.id]
            s.activeElementID = seed.id
            try s.selectMirror(in: scene, axis: axis, extend: false)
            XCTAssertEqual(s.selectedVertexIDs, [other.id])
            XCTAssertEqual(s.activeElementID, other.id)
            try s.selectMirror(in: scene, axis: axis, extend: true)
            XCTAssertEqual(s.selectedVertexIDs, [seed.id, other.id])
            XCTAssertEqual(s.activeElementID, other.id)
            try s.selectMirror(in: scene, axis: axis, extend: false)
            XCTAssertEqual(s.selectedVertexIDs, [seed.id, other.id])
            XCTAssertEqual(s.activeElementID, seed.id)
        }
    }

    func testSelectMirrorEdgesAndCenterline() throws {
        let grid = MeshHandle.plane(segX: 2)
        var (scene, s) = mirrorFixture([grid], domain: .edge)
        let x = Dictionary(uniqueKeysWithValues: grid.vertices.map { ($0.id, $0.position.x) })
        func edge(_ coordinate: Double) throws -> UInt64 {
            try XCTUnwrap(grid.edges.first { x[$0.v0] == coordinate && x[$0.v1] == coordinate }).id
        }
        let left = try edge(-1), center = try edge(0), right = try edge(1)
        s.selectedEdgeIDs = [left, center]
        s.activeElementID = left
        try s.selectMirror(in: scene, axis: 0, extend: false)
        XCTAssertEqual(s.selectedEdgeIDs, [right, center])
        XCTAssertEqual(s.activeElementID, right)
        s.domain = .vertex
        s.selectedVertexIDs = Set(x.filter { $0.value == 0 }.keys)
        let middle = s.selectedVertexIDs
        try s.selectMirror(in: scene, axis: 0, extend: false)
        XCTAssertEqual(s.selectedVertexIDs, middle)
        XCTAssertEqual(s.activeElementID, middle.min())
        XCTAssertTrue(s.selectedEdgeIDs.isEmpty)
    }

    func testSelectMirrorFacesRemainScopedToCages() throws {
        let a = MeshHandle.plane(segX: 2), b = MeshHandle.plane(segZ: 2)
        var (scene, s) = mirrorFixture([a, b], domain: .face)
        let secondary = scene.objectOrder[1]
        s.selectedFaceIDs = [a.faces[0].id]
        var other = MeshComponentSelection()
        other.faces = [b.faces[0].id]
        other.active = b.faces[0].id
        s.setComponents(other, for: secondary)
        try s.selectMirror(in: scene, axis: 0, extend: false)
        XCTAssertEqual(s.selectedFaceIDs, [a.faces[1].id])
        XCTAssertEqual(s.components(for: secondary), other) // Straddles X.
        try s.selectMirror(in: scene, axis: 2, extend: false)
        XCTAssertEqual(s.selectedFaceIDs, [a.faces[1].id])
        XCTAssertEqual(s.components(for: secondary).faces, [b.faces[1].id])
        XCTAssertEqual(s.components(for: secondary).active, b.faces[1].id)
        XCTAssertEqual(s.activeObjectID, scene.objectOrder.first)
        XCTAssertEqual(s.selectedObjectIDs, scene.objectOrder)
    }

    func testSelectMirrorMissingAmbiguousAndNearMatches() throws {
        let mesh = try MeshHandle.buildFromRaw(
            positions: [[-1,0,0], [-1,1,0], [-1,0,1], [1,0,0], [1.000001,1,0], [1,0,2],
                        [1,0,0], [2,0,0], [2,1,0]],
            faceCornerCounts: [3,3,3], faceVertexIndices: [0,1,2,3,4,5,6,7,8]).get().mesh
        var (scene, s) = mirrorFixture([mesh], domain: .vertex)
        let v = mesh.vertices.map(\.id)
        s.selectedVertexIDs = [v[0], v[1], v[2], v[3], v[6]]
        s.activeElementID = v[0]
        let original = s.selectedVertexIDs
        try s.selectMirror(in: scene, axis: 0, extend: true)
        XCTAssertEqual(s.selectedVertexIDs, original.union([v[4]]))
        try s.selectMirror(in: scene, axis: 0, extend: false)
        XCTAssertEqual(s.selectedVertexIDs, [v[1], v[4]])
        XCTAssertEqual(s.activeElementID, min(v[1], v[4]))
        s.domain = .face
        s.selectedFaceIDs = [mesh.faces[0].id]
        try s.selectMirror(in: scene, axis: 0, extend: false)
        XCTAssertTrue(s.selectedFaceIDs.isEmpty)
        XCTAssertNil(s.activeElementID)
    }

    func testSelectMirrorRequiresMatchingConnectivity() throws {
        // Both squares have the same diagonal, so the reflected diagonal is absent.
        let mesh = try MeshHandle.buildFromRaw(
            positions: [[-2,0,0], [-1,0,0], [-1,1,0], [-2,1,0],
                        [1,0,0], [2,0,0], [2,1,0], [1,1,0]],
            faceCornerCounts: [3,3,3,3], faceVertexIndices: [0,1,2,0,2,3,4,5,6,4,6,7]).get().mesh
        var (scene, s) = mirrorFixture([mesh], domain: .edge)
        let endpoints: Set<UInt64> = [mesh.vertices[0].id, mesh.vertices[2].id]
        let diagonal = try XCTUnwrap(mesh.edges.first { endpoints == [$0.v0, $0.v1] })
        s.selectedEdgeIDs = [diagonal.id]
        try s.selectMirror(in: scene, axis: 0, extend: false)
        XCTAssertTrue(s.selectedEdgeIDs.isEmpty)
        s.domain = .face
        s.selectedFaceIDs = [mesh.faces[0].id]
        try s.selectMirror(in: scene, axis: 0, extend: false)
        XCTAssertTrue(s.selectedFaceIDs.isEmpty)
    }

    func testSelectMirrorRejectsInvalidInputAtomically() throws {
        let a = MeshHandle.plane(segX: 2), b = MeshHandle.cube()
        var (scene, s) = mirrorFixture([a, b], domain: .face)
        s.selectedFaceIDs = [a.faces[0].id]
        let secondary = scene.objectOrder[1]
        func checkFailure(axis: Int = 0) {
            let before = s
            XCTAssertThrowsError(try s.selectMirror(in: scene, axis: axis, extend: false))
            XCTAssertEqual(s, before)
        }
        checkFailure(axis: -1)
        checkFailure(axis: 3)
        s.mode = .object
        checkFailure()
        s.mode = .edit
        var invalid = MeshComponentSelection()
        invalid.faces = [.max]
        s.setComponents(invalid, for: secondary)
        checkFailure()
        invalid.faces = [b.faces[0].id]
        s.setComponents(invalid, for: secondary)
        scene.objects[secondary]?.locked = true
        checkFailure()
        scene.objects[secondary]?.locked = false
        scene.objects[secondary]?.viewportVisible = false
        checkFailure()
        scene.objects[secondary]?.viewportVisible = true
        scene.meshes[b.meshID] = nil
        checkFailure()
    }
}
