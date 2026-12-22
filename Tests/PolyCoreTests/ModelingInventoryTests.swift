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
