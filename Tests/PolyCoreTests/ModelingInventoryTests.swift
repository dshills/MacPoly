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
