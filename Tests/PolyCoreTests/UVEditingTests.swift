import CoreGraphics
import ImageIO
import XCTest
import simd
@testable import PolyCore

final class UVEditingTests: XCTestCase {
    private let seam: UInt32 = 1 << 1

    private func uv(_ mesh: MeshHandle) -> [SIMD2<Float>] { mesh.corners.map { SIMD2($0.uv.x, $0.uv.y) } }
    private func all(_ mesh: MeshHandle) -> UVSelection { UVSelection(corners: Set(mesh.corners.map(\.id))) }
    private func faces(_ mesh: MeshHandle, _ indices: [Int]) -> UVSelection {
        UVSelection(corners: UVSelection.corners(of: Set(indices.map { mesh.faces[$0].id }), on: mesh), active: indices.first.map { mesh.faces[$0].id })
    }
    private func grid(_ x: UInt32 = 4, _ z: UInt32 = 4) -> MeshHandle { MeshHandle.plane(segX: x, segZ: z) }

    /// Moves every point by a smooth wave that folds nothing.
    private func bent(_ mesh: MeshHandle, by amount: Float = 0.06) throws -> MeshHandle {
        try mesh.replacingActiveUVs(uv(mesh).map { $0 + SIMD2(sin($0.y * 7), cos($0.x * 5)) * amount })
    }

    private func worst(_ mesh: MeshHandle, _ kind: UVStretch = .angle) throws -> Float {
        try UVLayout(mesh).stretch(kind).map(abs).max() ?? 0
    }

    private func assertFails(_ part: String, file: StaticString = #filePath, line: UInt = #line, _ body: () throws -> Void) {
        XCTAssertThrowsError(try body(), file: file, line: line) { error in
            XCTAssertTrue("\(error)".contains(part) || error.localizedDescription.contains(part), "\(error)", file: file, line: line)
        }
    }

    // MARK: UV-01

    func testLayoutWeldsCornersButKeepsSeamsApart() throws {
        let mesh = grid(2, 1), layout = try UVLayout(mesh)
        XCTAssertEqual(layout.points.count, 6)
        XCTAssertEqual(layout.pieceCount, 1)
        XCTAssertEqual(layout.lines.count, 7)
        XCTAssertEqual(layout.lines.filter(\.border).count, 6)
        let middle = try XCTUnwrap(mesh.edges.first { edge in mesh.corners.filter { $0.edgeID == edge.id }.count == 2 })
        let cut = try UVLayout(mesh.setEdgeFlags(edgeIDs: [middle.id], setFlags: seam).get().mesh)
        XCTAssertEqual(cut.points.count, 8)
        XCTAssertEqual(cut.pieceCount, 2)
        XCTAssertThrowsError(try mesh.replacingActiveUVs([.zero]))
        XCTAssertThrowsError(try mesh.replacingActiveUVs([SIMD2<Float>](repeating: SIMD2(.nan, 0), count: mesh.cornerCount)))
    }

    func testBoxLassoAndEdgePicks() throws {
        let mesh = grid(2, 2), layout = try UVLayout(mesh)
        func box(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> [SIMD2<Float>] { [a, SIMD2(b.x, a.y), b, SIMD2(a.x, b.y)] }
        let left = box(SIMD2(-0.1, -0.1), SIMD2(0.3, 1.1))
        XCTAssertEqual(layout.marks(layout.selection(inside: left, mode: .point).corners).filter { $0 }.count, 3)
        XCTAssertEqual(layout.selection(inside: left, mode: .face).faces.count, 2)
        XCTAssertEqual(layout.selection(inside: left, mode: .island).faces.count, 4)
        // One end inside is not enough for an edge.
        XCTAssertTrue(layout.selection(inside: box(SIMD2(-0.1, -0.1), SIMD2(0.1, 0.1)), mode: .edge).corners.isEmpty)
        XCTAssertEqual(layout.marks(layout.selection(inside: left, mode: .edge).corners).filter { $0 }.count, 3)
        let lasso: [SIMD2<Float>] = [SIMD2(-0.1, -0.1), SIMD2(0.7, -0.1), SIMD2(-0.1, 0.7)]
        XCTAssertEqual(layout.marks(layout.selection(inside: lasso, mode: .point).corners).filter { $0 }.count, 3)
        XCTAssertTrue(layout.selection(inside: [.zero, .one], mode: .point).corners.isEmpty)
        let edge = try XCTUnwrap(mesh.uvPick(at: SIMD2(0.25, 0.51), mode: .edge, radius: 0.03))
        XCTAssertEqual(layout.marks(edge.corners).filter { $0 }.count, 2)
        XCTAssertNil(try mesh.uvPick(at: SIMD2(0.25, 0.25), mode: .edge, radius: 0.03))

        var state = SelectionState()
        state.selectUVRegion(layout.selection(inside: left, mode: .face), on: mesh, adding: false, removing: false)
        XCTAssertEqual(state.selectedFaceIDs.count, 2)
        state.selectUVRegion(layout.selection(inside: box(SIMD2(-1, -1), SIMD2(2, 0.4)), mode: .face), on: mesh, adding: true, removing: false)
        XCTAssertEqual(state.selectedFaceIDs.count, 3)
        state.selectUVRegion(layout.selection(inside: box(SIMD2(-1, -1), SIMD2(2, 0.4)), mode: .face), on: mesh, adding: false, removing: true)
        XCTAssertEqual(state.selectedFaceIDs.count, 1)
        state.selectUVRegion(MeshComponentSelection(), on: mesh, adding: true, removing: false)
        XCTAssertEqual(state.selectedFaceIDs.count, 1)
        state.selectUVRegion(MeshComponentSelection(), on: mesh, adding: false, removing: false)
        XCTAssertTrue(state.selectedFaceIDs.isEmpty)
    }

    func testTransformMovesWeldedPointsTogether() throws {
        let mesh = grid(2, 1), before = uv(mesh)
        let edit = UVEdit.transform(move: SIMD2(0.25, 0), radians: 0, scale: .one, pivot: nil)
        // One corner of a shared point brings its neighbor along.
        let shared = try XCTUnwrap(mesh.corners.first { $0.uv.x == 0.5 && $0.uv.y == 0 })
        let after = uv(try edit.apply(to: mesh, selection: UVSelection(corners: [shared.id])).mesh)
        for (a, b) in zip(before, after) { XCTAssertEqual(b, a == SIMD2(0.5, 0) ? SIMD2(0.75, 0) : a) }
        let turned = uv(try UVEdit.transform(move: .zero, radians: .pi / 2, scale: SIMD2(2, 1), pivot: .zero).apply(to: mesh, selection: all(mesh)).mesh)
        for (a, b) in zip(before, turned) { XCTAssertLessThan(simd_distance(b, SIMD2(-a.y, a.x * 2)), 1e-5) }
        assertFails("Select") { _ = try edit.apply(to: mesh, selection: UVSelection()) }
    }

    func testPlacesThatAreNotNumbersAreRefused() throws {
        let mesh = MeshHandle.plane(segX: 2, segZ: 2)
        let all = UVSelection(corners: Set(mesh.corners.map(\.id)))
        for move in [SIMD2<Float>(.infinity, 0), SIMD2(0, .nan)] {
            XCTAssertThrowsError(try UVEdit.transform(move: move, radians: 0, scale: .one, pivot: nil).apply(to: mesh, selection: all))
        }
        XCTAssertThrowsError(try UVEdit.transform(move: .zero, radians: .infinity, scale: .one, pivot: nil).apply(to: mesh, selection: all))
    }

    func testDragSnapsConstrainsAndTakesTypedValues() throws {
        let points: [SIMD2<Float>] = [SIMD2(0.1, 0.1), SIMD2(0.3, 0.1), SIMD2(0.3, 0.3), SIMD2(0.8, 0.8)], marks = [true, true, true, false]
        XCTAssertNil(UVDrag(.move, points: points, marks: marks.map { _ in false }, start: .zero))
        var move = try XCTUnwrap(UVDrag(.move, points: points, marks: marks, start: SIMD2(0.29, 0.29)))
        XCTAssertEqual(move.change(at: SIMD2(0.39, 0.29), snap: nil).move.x, 0.1, accuracy: 1e-6)
        let grid = UVSnap(target: .grid, step: 0.25, reach: 0.05)
        XCTAssertEqual(move.places(at: SIMD2(0.45, 0.42), snap: grid)[0], SIMD2(0.25, 0.25))
        // The grabbed corner lands on the point near it.
        XCTAssertEqual(move.places(at: SIMD2(0.78, 0.8), snap: UVSnap(target: .points, step: 0, reach: 0.05))[2], points[3])
        XCTAssertNotEqual(move.places(at: SIMD2(0.6, 0.6), snap: UVSnap(target: .points, step: 0, reach: 0.05))[2], points[3])
        move.axis = .v
        XCTAssertEqual(move.change(at: SIMD2(0.9, 0.39), snap: nil).move.x, 0)
        for c in "0.5-" { XCTAssertTrue(move.type(c)) }
        XCTAssertFalse(move.type("q"))
        XCTAssertEqual(move.change(at: SIMD2(9, 9), snap: grid).move, SIMD2(0, -0.5))
        XCTAssertTrue(move.type("\u{7F}"))
        XCTAssertEqual(move.typed, "-0.")
        XCTAssertEqual(move.places(at: SIMD2(0.9, 0.9), snap: nil)[3], points[3], "Only the selection moves")
        let turn = try XCTUnwrap(UVDrag(.turn, points: points, marks: marks, start: SIMD2(0.4, 0.2)))
        XCTAssertEqual(turn.change(at: SIMD2(0.2, 0.4), snap: nil).radians, .pi / 2, accuracy: 1e-5)
        XCTAssertEqual(turn.change(at: SIMD2(0.4, 0.21), snap: UVSnap(target: .grid, step: 1, reach: 0)).radians, 0.0873, accuracy: 1e-3)
        let scale = try XCTUnwrap(UVDrag(.scale, points: points, marks: marks, start: SIMD2(0.3, 0.2), axis: .u))
        XCTAssertEqual(scale.change(at: SIMD2(0.4, 0.2), snap: nil).scale.x, 2, accuracy: 1e-5)
        XCTAssertEqual(scale.change(at: SIMD2(0.4, 0.2), snap: nil).scale.y, 1)
        XCTAssertGreaterThan(scale.change(at: SIMD2(0.2, 0.2), snap: nil).scale.x, 0, "Never collapses for good")
    }

    /// The layout finds pieces on its own for speed. They have to be the ones that packing and the report use.
    func testPiecesMatchTheAnalysis() throws {
        var mesh = MeshHandle.uvSphere()
        for seed in 0..<4 {
            let layout = try UVLayout(mesh), report = try mesh.uvAnalyze().get()
            XCTAssertEqual(layout.pieceCount, report.islandCount)
            var seen = 0
            for piece in layout.facePieces { // Numbered by their first face
                XCTAssertLessThanOrEqual(Int(piece), seen)
                seen = max(seen, Int(piece) + 1)
            }
            XCTAssertEqual(seen, layout.pieceCount)
            mesh = try UVEdit.split.apply(to: mesh, selection: faces(mesh, Array(seed * 7..<(seed * 7 + 5)))).mesh
        }
    }

    // MARK: UV-02

    func testSplitThenStitchBringsTheMapBack() throws {
        let mesh = grid(4, 1), before = uv(mesh)
        let split = try UVEdit.split.apply(to: mesh, selection: faces(mesh, [2, 3])).mesh
        var layout = try UVLayout(split)
        XCTAssertEqual(layout.pieceCount, 2)
        XCTAssertEqual(split.edges.map(\.flags), mesh.edges.map(\.flags), "No cut marks, so other maps are not affected")
        // Carry the loose half away, turned and smaller.
        let away = try UVEdit.transform(move: SIMD2(2, 1), radians: 1, scale: SIMD2(0.5, 0.5), pivot: nil).apply(to: split, selection: faces(split, [2, 3])).mesh
        layout = try UVLayout(away)
        let border = try XCTUnwrap(mesh.edges.first { edge in
            let sides = mesh.corners.indices.filter { mesh.corners[$0].edgeID == edge.id }
            return Set(sides.map { $0 / 4 }) == [1, 2]
        })
        let edges = UVSelection(corners: all(mesh).corners, edges: [border.id])
        XCTAssertEqual(layout.matchingLines(layout.marks(faces(away, [1]).corners)).count, 1)
        let both = layout.points.map { _ in true }
        XCTAssertEqual(layout.matchingLines(both).count, 0)
        XCTAssertEqual(layout.matchingLines(both, edges: [border.id]).count, 2, "Each side of a picked edge is the partner of the other")
        let joined = try UVEdit.stitch.apply(to: away, selection: edges).mesh
        XCTAssertEqual(try UVLayout(joined).pieceCount, 1)
        XCTAssertLessThan(try worst(joined), 0.01)
        XCTAssertEqual(uv(joined)[0], before[0], "The larger or first piece stays")
        assertFails("already joined") { _ = try UVEdit.stitch.apply(to: joined, selection: edges) }
        assertFails("already a piece") { _ = try UVEdit.split.apply(to: mesh, selection: all(mesh)) }
        assertFails("faces") { _ = try UVEdit.split.apply(to: mesh, selection: UVSelection()) }
    }

    func testStitchKeepsPinnedPieceAndWeldMeetsHalfway() throws {
        let mesh = grid(2, 1)
        let split = try UVEdit.split.apply(to: mesh, selection: faces(mesh, [1])).mesh
        let away = try UVEdit.transform(move: SIMD2(1, 0), radians: 0, scale: .one, pivot: nil).apply(to: split, selection: faces(split, [1])).mesh
        let selection = faces(away, [0])
        let pinned = try away.uvSetPins(cornerIDs: [away.corners[4].id], pinned: true).get().mesh
        let stitched = try UVEdit.stitch.apply(to: pinned, selection: selection).mesh
        XCTAssertEqual(Array(uv(stitched)[4...]), Array(uv(pinned)[4...]))
        XCTAssertEqual(try UVLayout(stitched).pieceCount, 1)
        let both = try pinned.uvSetPins(cornerIDs: [away.corners[0].id], pinned: true).get().mesh
        assertFails("pinned") { _ = try UVEdit.stitch.apply(to: both, selection: selection) }
        let welded = try UVEdit.weld.apply(to: away, selection: selection).mesh
        XCTAssertEqual(try UVLayout(welded).pieceCount, 1)
        XCTAssertEqual(uv(welded).map(\.x).max(), uv(away).map(\.x).max(), "The far side stays")
        assertFails("outline") { _ = try UVEdit.weld.apply(to: away, selection: UVSelection()) }
    }

    func testStitchOpensCutMarksOnlyOnItsEdges() throws {
        let mesh = grid(3, 1)
        let inner = mesh.edges.filter { edge in mesh.corners.filter { $0.edgeID == edge.id }.count == 2 }.map(\.id)
        let cut = try mesh.setEdgeFlags(edgeIDs: inner, setFlags: seam).get().mesh
        let joined = try UVEdit.stitch.apply(to: cut, selection: UVSelection(corners: all(cut).corners, edges: [inner[0]])).mesh
        XCTAssertEqual(joined.edges.filter { $0.flags & seam != 0 }.map(\.id), [inner[1]])
        XCTAssertEqual(try UVLayout(joined).pieceCount, 2)
    }

    func testRipOpensARowAndRefusesALoneInnerEdge() throws {
        let mesh = grid(4, 4), layout = try UVLayout(mesh)
        func edges(_ keep: (SIMD2<Float>, SIMD2<Float>) -> Bool) -> UVSelection {
            var ids = Set<UInt64>()
            let map = uv(mesh)
            for (f, face) in mesh.faces.enumerated() {
                for k in 0..<4 where keep(map[f * 4 + k], map[f * 4 + (k + 1) % 4]) { ids.insert(mesh.corners[Int(face.cornerStart) + k].edgeID) }
            }
            return UVSelection(corners: all(mesh).corners, edges: ids)
        }
        let half = try UVEdit.rip.apply(to: mesh, selection: edges { $0.x == 0.5 && $1.x == 0.5 && max($0.y, $1.y) <= 0.5 }).mesh
        var after = try UVLayout(half)
        XCTAssertEqual(after.pieceCount, 1)
        XCTAssertEqual(after.points.count, layout.points.count + 2, "The end inside the piece stays joined")
        let whole = try UVEdit.rip.apply(to: mesh, selection: edges { $0.x == 0.5 && $1.x == 0.5 }).mesh
        after = try UVLayout(whole)
        XCTAssertEqual(after.pieceCount, 2)
        XCTAssertLessThan(zip(uv(mesh), uv(whole)).map { simd_distance($0, $1) }.max()!, 0.002)
        assertFails("alone") { _ = try UVEdit.rip.apply(to: mesh, selection: edges { $0.x == 0.5 && $1.x == 0.5 && min($0.y, $1.y) == 0.25 && max($0.y, $1.y) == 0.5 }) }
        assertFails("already open") { _ = try UVEdit.rip.apply(to: mesh, selection: edges { $0.x == 0 && $1.x == 0 }) }
    }

    // MARK: UV-03

    func testRelaxReducesStretchAndKeepsPinsBordersAndTheRest() throws {
        let mesh = grid(8, 8)
        let bad = try bent(mesh)
        let layout = try UVLayout(bad)
        let inside = try UVEdit.relax(keepBorders: true).apply(to: bad, selection: UVSelection()).mesh
        for p in layout.points.indices where layout.isBorder(p) {
            let c = layout.cornerPoints.firstIndex(of: UInt32(p))!
            XCTAssertEqual(uv(inside)[c], layout.points[p])
        }
        let pinned = try bad.uvSetPins(cornerIDs: [bad.corners[0].id, bad.corners[bad.cornerCount - 1].id], pinned: true).get().mesh
        let free = try UVEdit.relax(keepBorders: false).apply(to: pinned, selection: UVSelection()).mesh
        XCTAssertEqual(uv(free)[0], uv(bad)[0])
        XCTAssertLessThan(try worst(free), try worst(bad) * 0.35)
        XCTAssertEqual(free.corners.map(\.flags), pinned.corners.map(\.flags))
        let part = faces(bad, [27, 28, 35, 36]), some = uv(try UVEdit.relax(keepBorders: true).apply(to: bad, selection: part).mesh)
        let marks = layout.marks(part.corners)
        for c in some.indices where !marks[Int(layout.cornerPoints[c])] { XCTAssertEqual(some[c], uv(bad)[c]) }
        assertFails("pinned") { _ = try UVEdit.relax(keepBorders: true).apply(to: bad, selection: UVSelection(corners: [bad.corners[0].id])) }
    }

    func testRelaxHandlesManySidedDegenerateFlippedAndCollapsedFaces() throws {
        // A seven-sided face next to a triangle without area.
        var positions = (0..<7).map { i in SIMD3<Double>(cos(Double(i) / 7 * 2 * .pi), 0, -sin(Double(i) / 7 * 2 * .pi)) }
        positions.append((positions[0] + positions[1]) / 2)
        var map = positions.prefix(7).map { SIMD2<Float>(Float($0.x) * 0.3 + 0.5, Float($0.z) * 0.1 + 0.5) }
        map += [map[1], map[0], (map[0] + map[1]) / 2]
        let mesh = try MeshHandle.buildFromRaw(positions: positions, faceCornerCounts: [7, 3], faceVertexIndices: [0, 1, 2, 3, 4, 5, 6, 1, 0, 7], cornerUVs: map).get().mesh
        let relaxed = try UVEdit.relax(keepBorders: false).apply(to: mesh, selection: UVSelection()).mesh
        XCTAssertTrue(uv(relaxed).allSatisfy { $0.x.isFinite && $0.y.isFinite })
        XCTAssertLessThan(try worst(relaxed), try worst(mesh) * 0.5)
        // A mirrored piece stays mirrored.
        let plane = try bent(grid(6, 6)), mirrored = try plane.replacingActiveUVs(uv(plane).map { SIMD2(1 - $0.x, $0.y) })
        XCTAssertLessThan(try worst(mirrored), 0.9)
        let result = try UVEdit.relax(keepBorders: false).apply(to: mirrored, selection: UVSelection()).mesh
        XCTAssertLessThan(try worst(result), 0.02)
        XCTAssertEqual(try result.uvAnalyze().get().flippedFaces.count, try mirrored.uvAnalyze().get().flippedFaces.count)
        let flat = try plane.replacingActiveUVs(uv(plane).map { _ in SIMD2(0.5, 0.5) })
        assertFails("collapsed") { _ = try UVEdit.relax(keepBorders: false).apply(to: flat, selection: UVSelection()) }
    }

    func testRelaxCanBeCancelled() throws {
        let mesh = try bent(grid(8, 8))
        XCTAssertThrowsError(try UVEdit.relax(keepBorders: false).apply(to: mesh, selection: UVSelection(), keepGoing: { false })) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertThrowsError(try UVEdit.pack(UVPackSettings()).apply(to: mesh, selection: UVSelection(), keepGoing: { false })) { XCTAssertTrue($0 is CancellationError) }
    }

    func testBrushWorksUnderItsCircleOnly() throws {
        let mesh = try bent(grid(12, 12)), layout = try UVLayout(mesh)
        let center = SIMD2<Float>(0.5, 0.5), none = [Bool](repeating: false, count: layout.points.count)
        var points = layout.points
        for _ in 0..<20 { points = layout.relaxing(points, at: center, radius: 0.3, strength: 1, kept: none) }
        XCTAssertNotEqual(points, layout.points)
        for i in points.indices where simd_distance(layout.points[i], center) > 0.4 { XCTAssertEqual(points[i], layout.points[i]) }
        func middle(_ values: [Float]) -> Float { [65, 66, 77, 78].map { values[$0] }.reduce(0, +) }
        XCTAssertLessThan(middle(layout.stretch(.angle, points: points)), middle(layout.stretch(.angle)))
        XCTAssertEqual(layout.relaxing(layout.points, at: center, radius: 0.3, strength: 1, kept: none.map { _ in true }), layout.points)
        XCTAssertEqual(layout.relaxing(layout.points, at: SIMD2(9, 9), radius: 0.3, strength: 1, kept: none), layout.points)
        XCTAssertEqual(layout.relaxing(layout.points, at: center, radius: 0, strength: 1, kept: none), layout.points)
    }

    func testStretchReportsAngleAndArea() throws {
        let mesh = grid(2, 1)
        XCTAssertLessThan(try worst(mesh, .angle), 1e-4)
        XCTAssertLessThan(try worst(mesh, .area), 1e-4)
        let wide = try mesh.replacingActiveUVs(uv(mesh).map { SIMD2($0.x * 2, $0.y) })
        for value in try UVLayout(wide).stretch(.angle) { XCTAssertEqual(value, 0.5, accuracy: 1e-4) }
        XCTAssertLessThan(try worst(wide, .area), 1e-4, "Even growth is not stretch")
        // One face four times as large as the other. The average lies at 2.5.
        let uneven = try mesh.replacingActiveUVs(uv(mesh).map { SIMD2($0.x > 0.5 ? 2.5 : $0.x, $0.y) })
        let area = try UVLayout(uneven).stretch(.area)
        XCTAssertEqual(area[1] - area[0], 2, accuracy: 1e-3)
        let folded = try mesh.replacingActiveUVs(uv(mesh).map { SIMD2($0.x > 0.5 ? 0.1 : $0.x, $0.y) })
        XCTAssertEqual(try UVLayout(folded).stretch(.angle).max(), 1)
        XCTAssertEqual(try UVLayout(mesh).stretch(.angle, points: []), [0, 0])
    }

    // MARK: UV-04

    func testMovedPinsUnfoldThePiece() throws {
        let mesh = grid(6, 6), map = uv(mesh)
        let a = try XCTUnwrap(map.firstIndex(of: SIMD2(0, 0))), b = try XCTUnwrap(map.firstIndex(of: SIMD2(1, 1)))
        let pinned = try mesh.uvSetPins(cornerIDs: [mesh.corners[a].id, mesh.corners[b].id], pinned: true).get().mesh
        // Drag one pin so that the diagonal turns and doubles. The whole square has to follow.
        let result = try UVEdit.movePins([mesh.corners[b].id: SIMD2(2, -2)]).apply(to: pinned, selection: UVSelection()).mesh
        XCTAssertEqual(uv(result)[a], .zero)
        XCTAssertEqual(uv(result)[b], SIMD2(2, -2))
        XCTAssertLessThan(try worst(result, .angle), 0.01)
        XCTAssertLessThan(try worst(result, .area), 0.02)
        let corner = try XCTUnwrap(map.firstIndex(of: SIMD2(1, 0)))
        XCTAssertLessThan(simd_distance(uv(result)[corner], SIMD2(0, -2)), 0.02)
        assertFails("Pin the points") { _ = try UVEdit.movePins([mesh.corners[a].id: .zero]).apply(to: mesh, selection: UVSelection()) }
        assertFails("at least one") { _ = try UVEdit.movePins([:]).apply(to: pinned, selection: UVSelection()) }
        assertFails("no longer") { _ = try UVEdit.movePins([.max: .zero]).apply(to: pinned, selection: UVSelection()) }
    }

    func testLiveStepsReachTheSameResultAsOneSolve() throws {
        let mesh = try bent(grid(8, 8)), map = uv(mesh)
        let ends = [0, map.count - 2].map { mesh.corners[$0].id }
        let pinned = try mesh.uvSetPins(cornerIDs: ends, pinned: true).get().mesh
        let layout = try UVLayout(pinned)
        let pin = layout.cornerPoints[map.count - 2], start = layout.points[Int(pin)], goal = start + SIMD2(0.3, 0.2)
        let solver = try UVSolver(layout, movable: layout.movableAroundPins(of: [pin]), scales: true)
        for i in 1...10 {
            try solver.move([pin], to: [start + (goal - start) * Float(i) / 10])
            try solver.step(rounds: 2, inner: 8)
        }
        try solver.move([pin], to: [goal])
        try solver.step(rounds: 80, inner: 60)
        let once = try UVEdit.movePins([ends[1]: goal]).apply(to: pinned, selection: UVSelection()).mesh
        let live = layout.points(from: once)
        for (x, y) in zip(solver.points(guarded: false), live) { XCTAssertLessThan(simd_distance(x, y), 0.01) }
        XCTAssertThrowsError(try solver.move([UInt32(layout.points.count)], to: [.zero]))
    }

    // MARK: UV-05

    func testStraightenGridFollowsAndKeepsProportions() throws {
        let mesh = try bent(MeshHandle.plane(width: 4, depth: 2, segX: 4, segZ: 2))
        let straight = try UVEdit.straighten(follow: true).apply(to: mesh, selection: faces(mesh, [0])).mesh
        let layout = try UVLayout(straight)
        XCTAssertEqual(layout.pieceCount, 1)
        XCTAssertEqual(layout.points.count, 15)
        for line in layout.lines {
            let d = simd_abs(layout.points[Int(line.a)] - layout.points[Int(line.b)])
            XCTAssertLessThan(min(d.x, d.y), 1e-5)
        }
        XCTAssertLessThan(try worst(straight), 1e-3)
        XCTAssertLessThan(try worst(straight, .area), 1e-3)
        XCTAssertEqual(try straight.uvAnalyze().get().flippedFaces.count, 0)
        // Without following, the neighbors only ease into place and nothing tears.
        let one = try UVEdit.straighten(follow: false).apply(to: mesh, selection: faces(mesh, [0, 1]))
        XCTAssertEqual(try UVLayout(one.mesh).pieceCount, 1)
        XCTAssertEqual(one.corners?.count, 8)
    }

    func testStraightenTubeRefusesPolesAndTriangles() throws {
        let tube = MeshHandle.cylinder(segments: 8, capEnds: false)
        let result = try UVEdit.straighten(follow: false).apply(to: tube, selection: all(tube)).mesh
        XCTAssertEqual(try UVLayout(result).pieceCount, 1)
        XCTAssertLessThan(try worst(result), 0.01)
        XCTAssertTrue(try result.uvAnalyze().get().overlappingFaces.isEmpty)
        let cube = MeshHandle.cube()
        assertFails("grid") { _ = try UVEdit.straighten(follow: false).apply(to: cube, selection: all(cube)) }
        let triangle = try MeshHandle.buildFromRaw(positions: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 0, -1)], faceCornerCounts: [3], faceVertexIndices: [0, 1, 2],
                                                   cornerUVs: [.zero, SIMD2(1, 0), SIMD2(0, -1)]).get().mesh
        assertFails("four-sided") { _ = try UVEdit.straighten(follow: true).apply(to: triangle, selection: all(triangle)) }
        assertFails("Select a strip") { _ = try UVEdit.straighten(follow: true).apply(to: cube, selection: UVSelection()) }
    }

    /// Four loose squares of different sizes.
    private func loose(turned: Float = 0) throws -> MeshHandle {
        var positions = [SIMD3<Double>](), map = [SIMD2<Float>]()
        for i in 0..<4 {
            let x = Double(i) * 3, size = 0.05 + 0.05 * Float(i), at = SIMD2(Float(i) * 0.25, Float(i % 2) * 0.3)
            positions += [SIMD3(x, 0, 0), SIMD3(x, 0, 1), SIMD3(x + 1, 0, 1), SIMD3(x + 1, 0, 0)]
            map += [SIMD2(0, 0), SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0)].map { (p: SIMD2<Float>) in
                let q = p * size
                return at + SIMD2(q.x * cos(turned) - q.y * sin(turned), q.x * sin(turned) + q.y * cos(turned))
            }
        }
        return try MeshHandle.buildFromRaw(positions: positions, faceCornerCounts: [4, 4, 4, 4], faceVertexIndices: Array(0..<16), cornerUVs: map).get().mesh
    }

    private func boxes(_ mesh: MeshHandle) -> [(min: SIMD2<Float>, max: SIMD2<Float>)] {
        let map = uv(mesh)
        return (0..<4).map { i in
            let part = map[(i * 4)..<(i * 4 + 4)]
            return (part.reduce(part.first!, simd_min), part.reduce(part.first!, simd_max))
        }
    }

    func testAlignAndDistributeKeepPinnedPieces() throws {
        let mesh = try loose()
        let top = boxes(try UVEdit.align(.top).apply(to: mesh, selection: all(mesh)).mesh)
        for box in top { XCTAssertEqual(box.min.y, 0, accuracy: 1e-6) }
        let right = boxes(try UVEdit.align(.right).apply(to: mesh, selection: all(mesh)).mesh)
        for box in right { XCTAssertEqual(box.max.x, 0.95, accuracy: 1e-6) }
        let even = boxes(try UVEdit.distribute(.u).apply(to: mesh, selection: all(mesh)).mesh)
        let gaps = (0..<3).map { even[$0 + 1].min.x - even[$0].max.x }
        XCTAssertEqual(gaps[0], gaps[1], accuracy: 1e-5)
        XCTAssertEqual(gaps[1], gaps[2], accuracy: 1e-5)
        XCTAssertEqual(even[0].min, boxes(mesh)[0].min)
        let pinned = try mesh.uvSetPins(cornerIDs: [mesh.corners[4].id], pinned: true).get().mesh
        XCTAssertEqual(boxes(try UVEdit.align(.top).apply(to: pinned, selection: all(mesh)).mesh)[1].min, boxes(mesh)[1].min)
        let around = boxes(try UVEdit.distribute(.u).apply(to: pinned, selection: all(mesh)).mesh)
        XCTAssertEqual(around[1].min, boxes(mesh)[1].min)
        XCTAssertEqual(around[2].min.x - around[1].max.x, around[3].min.x - around[2].max.x, accuracy: 1e-5)
        assertFails("two pieces") { _ = try UVEdit.align(.left).apply(to: mesh, selection: faces(mesh, [0])) }
        assertFails("three pieces") { _ = try UVEdit.distribute(.v).apply(to: mesh, selection: faces(mesh, [0, 1])) }
        let fixed = try mesh.uvSetPins(cornerIDs: Array(all(mesh).corners), pinned: true).get().mesh
        assertFails("pinned") { _ = try UVEdit.align(.left).apply(to: fixed, selection: all(mesh)) }
    }

    func testTurnToLongestEdgeAndUpright() throws {
        let mesh = try loose(turned: 0.4)
        let level = try UVLayout(UVEdit.turnToLongestEdge.apply(to: mesh, selection: all(mesh)).mesh)
        for line in level.lines {
            let d = simd_abs(level.points[Int(line.a)] - level.points[Int(line.b)])
            XCTAssertLessThan(min(d.x, d.y), 1e-5)
        }
        // On a standing wall, higher points come out nearer the top of the picture.
        let wall = try MeshHandle.buildFromRaw(positions: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 2, 0), SIMD3(0, 2, 0)], faceCornerCounts: [4], faceVertexIndices: [0, 1, 2, 3],
                                               cornerUVs: [SIMD2(0.2, 0.2), SIMD2(0.2, 0.4), SIMD2(0.6, 0.4), SIMD2(0.6, 0.2)]).get().mesh
        let upright = uv(try UVEdit.turnUpright(up: SIMD3(0, 1, 0)).apply(to: wall, selection: all(wall)).mesh)
        XCTAssertEqual(upright[0].x, upright[3].x, accuracy: 1e-5)
        XCTAssertLessThan(upright[3].y, upright[0].y - 0.3)
        assertFails("level") { _ = try UVEdit.turnUpright(up: SIMD3(0, 1, 0)).apply(to: mesh, selection: all(mesh)) }
        assertFails("valid") { _ = try UVEdit.turnUpright(up: .zero).apply(to: wall, selection: all(wall)) }
    }

    // MARK: UV-06

    func testPackSelectionTileBoxScaleAndStacks() throws {
        let mesh = try loose(turned: 0.3), before = uv(mesh)
        var settings = UVPackSettings()
        settings.fill(tile: 1012)
        let tile = uv(try UVEdit.pack(settings).apply(to: mesh, selection: UVSelection()).mesh)
        XCTAssertTrue(tile.allSatisfy { $0.x > 1 && $0.x < 2 && $0.y > 1 && $0.y < 2 })
        // Only the selection moves, and it avoids the rest.
        let some = try UVEdit.pack(UVPackSettings()).apply(to: mesh, selection: faces(mesh, [2, 3])).mesh
        XCTAssertEqual(Array(uv(some)[..<8]), Array(before[..<8]))
        XCTAssertTrue(try some.uvAnalyze().get().overlappingFaces.isEmpty)
        settings = UVPackSettings()
        settings.keepScale = true
        let same = uv(try UVEdit.pack(settings).apply(to: mesh, selection: UVSelection()).mesh)
        for i in 0..<4 { XCTAssertEqual(simd_distance(same[i * 4], same[i * 4 + 1]), 0.05 + 0.05 * Float(i), accuracy: 1e-4) }
        settings.max = SIMD2(0.1, 0.1)
        XCTAssertThrowsError(try UVEdit.pack(settings).apply(to: mesh, selection: UVSelection()))
        settings = UVPackSettings()
        settings.equalize = true
        let equal = uv(try UVEdit.pack(settings).apply(to: mesh, selection: UVSelection()).mesh)
        for i in 1..<4 { XCTAssertEqual(simd_distance(equal[i * 4], equal[i * 4 + 1]), simd_distance(equal[0], equal[1]), accuracy: 1e-4) }
        // Two pieces on one place stay together only when asked.
        var stackedMap = before
        for k in 0..<4 { stackedMap[4 + k] = before[k] }
        let stacked = try mesh.replacingActiveUVs(stackedMap)
        settings = UVPackSettings()
        settings.keepStacks = true
        let kept = uv(try UVEdit.pack(settings).apply(to: stacked, selection: UVSelection()).mesh)
        XCTAssertEqual(Array(kept[0..<4]), Array(kept[4..<8]))
        settings.keepStacks = false
        XCTAssertTrue(try UVEdit.pack(settings).apply(to: stacked, selection: UVSelection()).mesh.uvAnalyze().get().overlappingFaces.isEmpty)
        settings.textureSize = 0
        XCTAssertThrowsError(try UVEdit.pack(settings).apply(to: mesh, selection: UVSelection()))
    }

    func testPackLeavesPinnedPiecesAndTurnsTheOthers() throws {
        let mesh = try loose(turned: 0.6)
        let pinned = try mesh.uvSetPins(cornerIDs: [mesh.corners[0].id], pinned: true).get().mesh
        var settings = UVPackSettings()
        settings.rotation = .none
        let plain = try pinned.packingUVs(settings)
        settings.rotation = .any
        let turned = try pinned.packingUVs(settings)
        XCTAssertEqual(Array(uv(turned)[..<4]), Array(uv(mesh)[..<4]))
        XCTAssertGreaterThan(try turned.uvAnalyze().get().coverage, try plain.uvAnalyze().get().coverage)
        XCTAssertTrue(try turned.uvAnalyze().get().overlappingFaces.isEmpty)
    }

    // MARK: UV-07

    func testCopyUVsNeedsTheSameFaces() throws {
        let source = try bent(grid(3, 3)), target = grid(3, 3)
        let copy = try target.copyingUVs(from: source)
        XCTAssertEqual(uv(copy), uv(source))
        XCTAssertEqual(copy.meshID, target.meshID)
        assertFails("built differently") { _ = try target.copyingUVs(from: grid(9, 1)) }
        assertFails("built differently") { _ = try target.copyingUVs(from: grid(3, 4)) }
    }

    func testStackPutsMatchingPiecesOnEachOther() throws {
        let mesh = try loose(turned: 0.2)
        let result = try UVEdit.stack.apply(to: mesh, selection: faces(mesh, [2, 0, 1, 3]))
        let map = uv(result.mesh)
        for i in 0..<4 { XCTAssertEqual(Set(map[(i * 4)..<(i * 4 + 4)]), Set(uv(mesh)[8..<12])) }
        XCTAssertEqual(result.note, "Stacked 3 pieces.")
        // A strip of two faces does not fit a single face.
        let strip = grid(3, 1), split = try UVEdit.split.apply(to: strip, selection: faces(strip, [2])).mesh
        assertFails("same faces") { _ = try UVEdit.stack.apply(to: split, selection: all(split)) }
        assertFails("two pieces") { _ = try UVEdit.stack.apply(to: strip, selection: all(strip)) }
    }

    func testStackMatchesAMirroredHalf() throws {
        // An uneven strip and its mirror image, as an artist gets from a symmetric model.
        let half: [SIMD3<Double>] = [SIMD3(1, 0, 0), SIMD3(1, 0, 1), SIMD3(2, 0, 1), SIMD3(2, 0, 0), SIMD3(5, 0, 1.5), SIMD3(5, 0, 0)]
        let positions = half + half.map { SIMD3(-$0.x, $0.y, $0.z) }
        let indices: [UInt32] = [0, 1, 2, 3, 3, 2, 4, 5, 9, 8, 7, 6, 11, 10, 8, 9]
        let map = indices.map { SIMD2<Float>(Float(positions[Int($0)].x) * 0.1 + ($0 < 6 ? 0.5 : 0.6), Float(positions[Int($0)].z) * 0.1 + ($0 < 6 ? 0 : 0.4)) }
        let mesh = try MeshHandle.buildFromRaw(positions: positions, faceCornerCounts: [4, 4, 4, 4], faceVertexIndices: indices, cornerUVs: map).get().mesh
        XCTAssertEqual(try UVLayout(mesh).pieceCount, 2)
        let result = uv(try UVEdit.stack.apply(to: mesh, selection: faces(mesh, [0, 1, 2, 3])).mesh)
        for c in 8..<16 { XCTAssertEqual(result[c], map[indices.firstIndex(of: indices[c] - 6)!]) }
    }

    func testLayoutPicture() throws {
        let layout = try UVLayout(grid(2, 2))
        let data = try UVLayoutPicture.png(layout, size: 256)
        let image = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        XCTAssertEqual(image.width, 256)
        var pixels = [UInt8](repeating: 0, count: 256 * 256 * 4)
        let context = CGContext(data: &pixels, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 1024, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: 256, height: 256))
        XCTAssertGreaterThan(pixels[(128 * 256 + 64) * 4 + 3], 80, "A line crosses the middle")
        XCTAssertLessThan(pixels[(64 * 256 + 64) * 4 + 3], 60, "Faces are filled faintly")
        XCTAssertNotEqual(try UVLayoutPicture.png(layout, size: 256, tile: 1002), data)
        XCTAssertThrowsError(try UVLayoutPicture.png(layout, size: 10))
        XCTAssertThrowsError(try UVLayoutPicture.png(layout, size: 256, tile: 7))
    }

    // MARK: UV-08

    func testEveryEditKeepsOtherMapsPinsMarksAndMaterials() throws {
        let base = try loose(turned: 0.3)
        var mesh = try base.addingUVLayer(name: "Work").activatingUVLayer(1)
        mesh = try mesh.setEdgeFlags(edgeIDs: [mesh.edges[0].id], setFlags: seam).get().mesh
        mesh = try mesh.uvSetPins(cornerIDs: [mesh.corners[0].id], pinned: true).get().mesh
        mesh = try mesh.addingColorLayer(name: "Tint", colors: uv(mesh).map { [$0.x, $0.y, 0.1, 1] })
        let edits: [UVEdit] = [.transform(move: SIMD2(0.1, 0), radians: 0.2, scale: .one, pivot: nil), .relax(keepBorders: false), .movePins([mesh.corners[0].id: SIMD2(0.3, 0.3)]),
                               .straighten(follow: true), .align(.left), .distribute(.u), .turnToLongestEdge, .pack(UVPackSettings()), .stack]
        for edit in edits {
            let after = try edit.apply(to: mesh, selection: all(mesh)).mesh
            XCTAssertNotEqual(uv(after), uv(mesh), edit.label)
            XCTAssertEqual(after.uvCoordinates(layerID: 0), mesh.uvCoordinates(layerID: 0), edit.label)
            XCTAssertEqual(after.edges.map(\.flags), mesh.edges.map(\.flags), edit.label)
            XCTAssertEqual(after.corners.map(\.flags), mesh.corners.map(\.flags), edit.label)
            XCTAssertEqual(after.faces.map(\.materialSlot), mesh.faces.map(\.materialSlot), edit.label)
            XCTAssertEqual(after.vertices.map(\.position.x), mesh.vertices.map(\.position.x), edit.label)
        }
        XCTAssertFalse(try base.replacingActiveUVs(uv(base).map { $0 + 1 }).hasCustomLayers, "A plain map stays plain in the file")
    }

    // MARK: Review findings

    /// The two upright sides of the middle quad in a grid of 3 by 2, picked on the UV canvas.
    private func pickSides(_ mesh: MeshHandle, at places: [Float] = [0.3333, 0.6667]) throws -> SelectionState {
        var state = SelectionState()
        for x in places {
            let picked = try XCTUnwrap(try mesh.uvPick(at: SIMD2(x, 0.25), mode: .edge, radius: 0.01))
            state.selectUV(picked, on: mesh, additive: true)
        }
        return state
    }

    func testRipOpensOnlyThePickedEdges() throws {
        let mesh = grid(3, 2), layout = try UVLayout(mesh)
        let ripped = try UVEdit.rip.apply(to: mesh, selection: UVSelection(try pickSides(mesh), on: mesh)).mesh
        let after = try UVLayout(ripped)
        XCTAssertEqual(after.pieceCount, 1, "The edge between the two picks stays closed")
        XCTAssertEqual(after.points.count, layout.points.count + 2)
    }

    /// The index of the face under a place on the map.
    private func face(_ mesh: MeshHandle, at place: SIMD2<Float>) throws -> Int {
        let picked = try XCTUnwrap(try mesh.uvPick(at: place, mode: .face, radius: 0.01))
        return try XCTUnwrap(mesh.faces.firstIndex { $0.id == picked.active })
    }

    func testStitchAndWeldJoinOnlyThePickedEdges() throws {
        let mesh = grid(3, 2), quad = try face(mesh, at: SIMD2(0.5, 0.25)), layout = try UVLayout(mesh)
        let inner = layout.corners(of: quad).filter { layout.joined[$0] != 0 }.map { mesh.corners[$0].edgeID }
        XCTAssertEqual(inner.count, 3)
        let cut = try mesh.setEdgeFlags(edgeIDs: inner, setFlags: seam).get().mesh
        // A smaller quad, so that the picks are its own sides and not those of its neighbors.
        let small = try UVEdit.transform(move: .zero, radians: 0, scale: SIMD2(0.8, 0.8), pivot: nil).apply(to: cut, selection: faces(cut, [quad])).mesh
        let sides = UVSelection(try pickSides(small, at: [0.3667, 0.6333]), on: small)
        XCTAssertEqual(try UVLayout(small).marks(sides.corners).count { $0 }, 4)
        for edit in [UVEdit.stitch, .weld] {
            let joined = try edit.apply(to: small, selection: sides).mesh
            XCTAssertEqual(joined.edges.filter { $0.flags & seam != 0 }.count, 1, "\(edit.label) keeps the cut that was not picked")
        }
    }

    func testPickedEdgesToggleOneByOne() throws {
        let mesh = grid(3, 2)
        var state = try pickSides(mesh)
        XCTAssertEqual(state.selectedEdgeIDs.count, 2)
        let left = try XCTUnwrap(try mesh.uvPick(at: SIMD2(0.3333, 0.25), mode: .edge, radius: 0.02))
        state.selectUV(left, on: mesh, additive: true)
        XCTAssertEqual(state.selectedEdgeIDs.count, 1)
        XCTAssertEqual(try UVLayout(mesh).marks(state.selectedCornerIDs).count { $0 }, 2)
        // Both sides of an open edge are picked one by one, and let go one by one.
        let split = try UVEdit.split.apply(to: grid(2, 1), selection: faces(grid(2, 1), [1])).mesh
        let away = try UVEdit.transform(move: SIMD2(1, 0), radians: 0, scale: .one, pivot: nil).apply(to: split, selection: faces(split, [1])).mesh
        var sides = SelectionState()
        for x in [Float(0.5), 1.5] { sides.selectUV(try XCTUnwrap(try away.uvPick(at: SIMD2(x, 0.5), mode: .edge, radius: 0.02)), on: away, additive: true) }
        XCTAssertEqual(sides.selectedEdgeIDs.count, 1)
        XCTAssertEqual(sides.selectedCornerIDs.count, 4)
        sides.selectUV(try XCTUnwrap(try away.uvPick(at: SIMD2(1.5, 0.5), mode: .edge, radius: 0.02)), on: away, additive: true)
        XCTAssertEqual(sides.selectedEdgeIDs.count, 1)
        XCTAssertEqual(sides.selectedCornerIDs.count, 2, "The other side stays selected")
        let point = try XCTUnwrap(try mesh.uvPick(at: SIMD2(0, 0), mode: .point, radius: 0.02))
        state.selectUV(point, on: mesh, additive: true)
        XCTAssertTrue(state.selectedEdgeIDs.isEmpty, "Points replace edges")
    }

    func testRipWithFacesCutsOnlyTheirOutline() throws {
        let mesh = grid(4, 4)
        let after = try UVLayout(try UVEdit.rip.apply(to: mesh, selection: faces(mesh, [5, 6])).mesh)
        XCTAssertEqual(after.pieceCount, 2)
        XCTAssertEqual(after.facePieces[5], after.facePieces[6])
    }

    func testCutsLeaveDenseMapsAndPinsInPlace() throws {
        let plain = grid(200, 200), before = uv(plain)
        let chosen = plain.faces.indices.filter { before[$0 * 4].x < 0.499 && before[$0 * 4 + 2].x < 0.501 }
        let onCut = plain.corners.indices.filter { abs(before[$0].x - 0.5) < 1e-5 && abs(before[$0].y - 0.5) < 1e-5 }.map { plain.corners[$0].id }
        XCTAssertEqual(onCut.count, 4)
        let mesh = try plain.uvSetPins(cornerIDs: onCut, pinned: true).get().mesh
        let selection = faces(mesh, Array(chosen)), pins = Set(onCut)
        let split = try UVEdit.split.apply(to: mesh, selection: selection).mesh, after = uv(split)
        XCTAssertEqual(try UVLayout(split).pieceCount, 2)
        for c in before.indices {
            XCTAssertLessThan(simd_distance(before[c], after[c]), 0.0002)
            if pins.contains(mesh.corners[c].id) || !selection.corners.contains(mesh.corners[c].id) { XCTAssertEqual(before[c], after[c]) }
        }
        let back = uv(try UVEdit.stitch.apply(to: split, selection: selection).mesh)
        XCTAssertLessThan(zip(before, back).map { simd_distance($0, $1) }.max()!, 0.0002)
        // A pin on one side only: that side holds and the other one moves.
        let small = grid(2, 1), half = small.corners.filter { $0.uv.x == 0.5 }.map(\.id).filter { faces(small, [1]).corners.contains($0) }
        let held = try small.uvSetPins(cornerIDs: half, pinned: true).get().mesh
        let cut = uv(try UVEdit.split.apply(to: held, selection: faces(held, [1])).mesh)
        XCTAssertEqual(Array(cut[4...]), Array(uv(held)[4...]))
        let both = try small.uvSetPins(cornerIDs: small.corners.map(\.id), pinned: true).get().mesh
        assertFails("pin") { _ = try UVEdit.split.apply(to: both, selection: faces(both, [1])) }
    }

    func testRelaxLeavesACollapsedPieceAlone() throws {
        let mesh = try UVEdit.split.apply(to: grid(8, 4), selection: faces(grid(8, 4), [0, 1, 2, 3].flatMap { x in (0..<4).map { x + $0 * 8 } })).mesh
        let layout = try UVLayout(mesh), first = layout.facePieces[0]
        let map = try uv(bent(mesh)).enumerated().map { c, p in layout.facePieces[c / 4] == first ? SIMD2<Float>(0.1, 0.1) : p }
        let bad = try mesh.replacingActiveUVs(map)
        let result = try UVEdit.relax(keepBorders: false).apply(to: bad, selection: UVSelection()), after = uv(result.mesh)
        for c in after.indices where layout.facePieces[c / 4] == first { XCTAssertEqual(after[c], map[c]) }
        XCTAssertTrue(try XCTUnwrap(result.note).contains("collapsed"))
        let whole = try UVLayout(bad).stretch(.angle), better = try UVLayout(result.mesh).stretch(.angle)
        let good = layout.facePieces.indices.filter { layout.facePieces[$0] != first }
        XCTAssertLessThan(good.map { better[$0] }.max()!, good.map { whole[$0] }.max()! * 0.5)
        let flat = try mesh.replacingActiveUVs(map.map { _ in SIMD2(0.1, 0.1) })
        assertFails("collapsed") { _ = try UVEdit.relax(keepBorders: false).apply(to: flat, selection: UVSelection()) }
    }

    func testScaleToNothingIsRefused() throws {
        let mesh = grid(2, 2)
        for scale in [SIMD2<Float>(0, 1), SIMD2(1, 0), SIMD2(1e-9, 1)] {
            assertFails("scale") { _ = try UVEdit.transform(move: .zero, radians: 0, scale: scale, pivot: nil).apply(to: mesh, selection: all(mesh)) }
        }
    }

    func testCutsAndJoinsKeepOtherMapsPinsAndMaterials() throws {
        let base = grid(4, 2)
        var mesh = try base.addingUVLayer(name: "Work").activatingUVLayer(1)
        mesh = try mesh.setEdgeFlags(edgeIDs: [mesh.edges[0].id], setFlags: seam).get().mesh
        mesh = try mesh.uvSetPins(cornerIDs: [mesh.corners[0].id], pinned: true).get().mesh
        mesh = try mesh.addingColorLayer(name: "Tint", colors: uv(mesh).map { [$0.x, $0.y, 0.1, 1] })
        let half = faces(mesh, [2, 3, 6, 7])
        let split = try UVEdit.split.apply(to: mesh, selection: half).mesh
        let away = try UVEdit.transform(move: SIMD2(1, 0), radians: 0, scale: .one, pivot: nil).apply(to: split, selection: half).mesh
        for (name, before, edit) in [("split", mesh, UVEdit.split), ("rip", mesh, .rip), ("stitch", away, .stitch), ("weld", away, .weld)] {
            let after = try edit.apply(to: before, selection: half).mesh
            XCTAssertNotEqual(uv(after), uv(before), name)
            XCTAssertEqual(after.uvCoordinates(layerID: 0), mesh.uvCoordinates(layerID: 0), name)
            XCTAssertEqual(after.edges.map(\.flags), mesh.edges.map(\.flags), name)
            XCTAssertEqual(after.corners.map(\.flags), mesh.corners.map(\.flags), name)
            XCTAssertEqual(after.faces.map(\.materialSlot), mesh.faces.map(\.materialSlot), name)
            XCTAssertEqual(after.colorLayers.map(\.name), mesh.colorLayers.map(\.name), name)
            XCTAssertEqual(after.vertices.map(\.position.x), mesh.vertices.map(\.position.x), name)
        }
    }

    // MARK: Default packing

    /// Existing commands and bundled scenes rely on this exact result.
    func testDefaultPackIsUnchanged() throws {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for mesh in [try loose(turned: 0.3), MeshHandle.cube(), MeshHandle.cylinder(segments: 24)] {
            for value in uv(try mesh.uvPackIslands(textureSize: 1024, paddingPixels: 6).get().mesh) {
                for bits in [value.x.bitPattern, value.y.bitPattern] { hash = (hash ^ UInt64(bits)) &* 0x100_0000_01b3 }
            }
        }
        XCTAssertEqual(String(hash, radix: 16), "dfb2628a0420e96b")
    }
}

private extension UVLayout {
    func points(from mesh: MeshHandle) -> [SIMD2<Float>] {
        var result = points
        for (c, record) in mesh.corners.enumerated() { result[Int(cornerPoints[c])] = SIMD2(record.uv.x, record.uv.y) }
        return result
    }
}
