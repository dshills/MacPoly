import CoreGraphics
import Foundation
import simd
import XCTest
@testable import PolyCore

final class CurveCanvasTests: XCTestCase {
    /// Looks along -Z from 10 m, 1000 x 800 points.
    private let lens: CanvasLens = {
        let view = Transform(translation: [0, 0, -10]).matrix
        let projection = CameraData(projection: .perspective(focalLengthMM: 50)).projectionMatrix(aspectRatio: 1.25)
        return CanvasLens(viewProjection: projection * view, size: [1000, 800])
    }()

    private func bezier(_ places: [SIMD3<Double>], cyclic: Bool = false) -> CurveSource {
        CurveSource(points: places.map { CurvePoint($0) }, basis: .bezier, cyclic: cyclic)
    }

    private func at(_ p: SIMD3<Double>) throws -> SIMD2<Double> { try XCTUnwrap(lens.screen(p)) }

    // MARK: Lens

    func testLensGoesThereAndBack() throws {
        let p = SIMD3<Double>(1.2, -0.7, 2), seen = try XCTUnwrap(lens.seen(p))
        XCTAssertLessThan(simd_distance(try XCTUnwrap(lens.world([seen.x, seen.y], depth: seen.z)), p), 1e-9)
        XCTAssertLessThan(simd_distance(try XCTUnwrap(lens.hit(at: [seen.x, seen.y], plane: [0, 0, 2], normal: [0, 0, 1])), p), 1e-9)
        XCTAssertNil(lens.hit(at: [500, 400], plane: .zero, normal: [0, 1, 0]), "a plane seen edge on")
        XCTAssertNil(lens.seen([0, 0, 20]), "behind the eye")
        let near = try XCTUnwrap(lens.pointLength(at: [0, 0, 5])), far = try XCTUnwrap(lens.pointLength(at: [0, 0, -10]))
        XCTAssertEqual(far / near, 4, accuracy: 1e-6)
    }

    // MARK: Picking

    func testPickingFindsPointsHandlesAndSegments() throws {
        let curve = bezier([[-2, 0, 0], [0, 1, 0], [2, 0, 0]])
        let picker = CurvePicker(source: curve, world: matrix_identity_double4x4, viewProjection: lens.viewProjection, viewport: lens.size, handles: [1])
        XCTAssertEqual(picker.item(at: try at([0, 1, 0]) + [5, 3]), .init(1))
        let handle = try XCTUnwrap(curve.position(of: .init(1, .outgoing)))
        XCTAssertEqual(picker.item(at: try at(handle)), .init(1, .outgoing))
        let hidden = try XCTUnwrap(curve.position(of: .init(0, .outgoing)))
        XCTAssertNil(picker.item(at: try at(hidden)), "handles that are not shown cannot be picked")
        XCTAssertNil(picker.item(at: [5, 5]))
        let (segment, f) = try XCTUnwrap(picker.segment(at: try at(curve.location(at: 0.75))))
        XCTAssertEqual(segment, 1)
        XCTAssertEqual(f, 0.5, accuracy: 0.02)
        let a = try at([-2, 0, 0]), b = try at([0, 1, 0])
        let box = CGRect(x: a.x - 5, y: b.y - 5, width: b.x - a.x + 10, height: a.y - b.y + 10)
        XCTAssertEqual(picker.items(in: box).points, [0, 1])
    }

    func testPickingFollowsAMovedObject() throws {
        let world = Transform(translation: [1, 0, 0], scale: [2, 2, 2]).matrix
        let picker = CurvePicker(source: bezier([[0, 0, 0], [1, 0, 0]]), world: world, viewProjection: lens.viewProjection, viewport: lens.size)
        XCTAssertEqual(picker.item(at: try at([3, 0, 0])), .init(1))
    }

    // MARK: Ring and taper

    func testRingScalesRadiusAndTurnsTilt() throws {
        let curve = bezier([[0, 0, -1], [0, 0, 1]])
        let ring = try XCTUnwrap(CurveRing(curve, at: 1, world: matrix_identity_double4x4, lens: lens))
        XCTAssertEqual(ring.part(at: ring.knob), .tilt)
        XCTAssertEqual(ring.part(at: ring.center + [ring.size, 0]), .radius)
        XCTAssertNil(ring.part(at: ring.center))
        XCTAssertEqual(CurveGrip.factor(from: 80, to: 160), 2, accuracy: 1e-12)
        XCTAssertEqual(CurveGrip.factor(from: 30, to: 30), 1)
        XCTAssertGreaterThan(CurveGrip.factor(from: 30, to: -1e9), 0)
        // The path comes toward the eye, so a quarter turn against the clock is a positive tilt.
        XCTAssertEqual(ring.turn(from: ring.center + [50, 0], to: ring.center + [0, -50]), .pi / 2, accuracy: 1e-9)
        // The knob stays under the pointer after the turn.
        var turned = curve
        turned.points[1].tilt = 0.7
        let next = try XCTUnwrap(CurveRing(turned, at: 1, world: matrix_identity_double4x4, lens: lens))
        XCTAssertEqual(ring.turn(from: ring.knob, to: next.knob), 0.7, accuracy: 1e-9)
        // The tube really turns that way: compare the frame's own direction on screen.
        let a = try XCTUnwrap(curve.frames().last), b = try XCTUnwrap(turned.frames().last)
        let middle = try at(a.position), u = try at(a.position + a.normal) - middle, v = try at(b.position + b.normal) - middle
        XCTAssertEqual(ring.turn(from: ring.center + u, to: ring.center + v), 0.7, accuracy: 1e-6)
    }

    func testTiltTurnsWithAMirroredObjectAndFromBehind() throws {
        for (world, points) in [(Transform(scale: [-1, 1, 1]).matrix, [SIMD3<Double>(0, 0, -1), [0, 0, 1]]), (matrix_identity_double4x4, [[0, 0, 1], [0, 0, -1]])] {
            let curve = bezier(points)
            var turned = curve
            for i in 0...1 { turned.points[i].tilt = 0.6 }
            let ring = try XCTUnwrap(CurveRing(curve, at: 0, world: world, lens: lens))
            let a = try XCTUnwrap(curve.frames().first), b = try XCTUnwrap(turned.frames().first)
            let middle = try at(world.transformPoint(a.position))
            let u = try at(world.transformPoint(a.position + a.normal)) - middle, v = try at(world.transformPoint(b.position + b.normal)) - middle
            XCTAssertEqual(ring.turn(from: ring.center + u, to: ring.center + v), 0.6, accuracy: 1e-6)
        }
    }

    func testTaperGripsStandBesideOpenEndsOnly() throws {
        let curve = bezier([[-2, 0, 0], [0, 0, 0], [2, 0, 0]])
        let grips = CurveTaperGrip.all(curve, world: matrix_identity_double4x4, lens: lens)
        XCTAssertEqual(grips.map(\.isEnd), [false, true])
        for grip in grips {
            XCTAssertTrue(grip.contains(grip.place))
            XCTAssertEqual(grip.reach(grip.place), simd_distance(grip.place, grip.center), accuracy: 1e-9)
            XCTAssertEqual(grip.place.x, grip.center.x, accuracy: 1e-6, "beside the path, not on it")
        }
        XCTAssertTrue(CurveTaperGrip.all(bezier([[-2, 0, 0], [0, 1, 0], [2, 0, 0]], cyclic: true), world: matrix_identity_double4x4, lens: lens).isEmpty)
    }

    func testAnEmptyCurveHasNothingToHold() {
        let empty = CurveSource(points: [])
        XCTAssertTrue(CurveTaperGrip.all(empty, world: matrix_identity_double4x4, lens: lens).isEmpty)
        XCTAssertNil(CurveRing(empty, at: 0, world: matrix_identity_double4x4, lens: lens))
        XCTAssertTrue(empty.path().isEmpty)
        XCTAssertNil(empty.segment(for: .init(points: [0])))
        XCTAssertNil(empty.chosenEnd(.init(points: [0])))
    }

    // MARK: Extrude and helpers

    func testExtrudeWaitsForMotionAndUsesTheObjectsSpace() throws {
        let curve = bezier([[0, 0, 0], [1, 0, 0]]), world = Transform(translation: [5, 0, 0], scale: [2, 2, 2]).matrix
        let still = MeshEditTransform(.move(.zero), pivot: .zero)
        XCTAssertNil(try curve.extruded(by: still, world: world, .init(points: [1])))
        let (next, items) = try XCTUnwrap(curve.extruded(by: .init(.move([0, 4, 0]), pivot: .zero), world: world, .init(points: [1])))
        XCTAssertEqual(next.points[2].position, [1, 2, 0])
        XCTAssertEqual(items.points, [2])
        let typed = MeshEditTransform(.move(.zero), pivot: .zero, constraint: .axis(.y), numericOverride: 1)
        XCTAssertEqual(try XCTUnwrap(curve.extruded(by: typed, world: world, .init(points: [1]))).0.points[2].position, [1, 0.5, 0])
        XCTAssertThrowsError(try curve.extruded(by: .init(.move([0, 1, 0]), pivot: .zero), world: simd_double4x4(0), .init(points: [1])))
    }

    func testChosenEndAndSegment() {
        let open = bezier([[0, 0, 0], [1, 0, 0], [2, 0, 0]]), ring = bezier([[0, 0, 0], [1, 0, 0], [2, 1, 0]], cyclic: true)
        XCTAssertEqual(open.chosenEnd(.init(points: [2])), true)
        XCTAssertEqual(open.chosenEnd(.init(points: [0])), false)
        XCTAssertNil(open.chosenEnd(.init(points: [1])))
        XCTAssertNil(open.chosenEnd(.init(points: [0, 2])))
        XCTAssertNil(ring.chosenEnd(.init(points: [0])))
        XCTAssertEqual(open.segment(for: .init(points: [1, 2])), 1)
        XCTAssertEqual(open.segment(for: .init(points: [2], active: 2)), 1)
        XCTAssertEqual(ring.segment(for: .init(points: [0, 2])), 2)
        XCTAssertNil(open.segment(for: .init()))
    }

    func testPathStaysSmallForBigCurves() {
        let big = CurveSource(points: (0..<4096).map { CurvePoint([Double($0), 0, 0]) }, basis: .bezier, resolution: 128)
        XCTAssertLessThanOrEqual(big.path().count, 8193)
        XCTAssertEqual(bezier([[0, 0, 0], [1, 0, 0], [1, 1, 0]], cyclic: true).path().first, bezier([[0, 0, 0], [1, 0, 0], [1, 1, 0]], cyclic: true).path().last)
    }

    // MARK: Drawing

    private func drawing(_ change: (inout CurveDrawing.Settings) -> Void = { _ in }) -> CurveDrawing {
        var settings = CurveDrawing.Settings()
        settings.plane = .z
        change(&settings)
        return CurveDrawing(settings: settings, anchor: .zero)
    }

    private func click(_ drawing: inout CurveDrawing, _ p: SIMD3<Double>, pull: SIMD3<Double>? = nil) throws -> Bool {
        let place = try at(p)
        if try drawing.press(at: place, lens: lens, hit: nil) { return true }
        if let pull { drawing.drag(to: try at(pull), lens: lens, hit: nil) }
        return try drawing.release(at: place, lens: lens)
    }

    func testClicksMakeCornersAndPullsMakeHandles() throws {
        var drawing = drawing()
        XCTAssertFalse(try click(&drawing, [-2, 0, 0]))
        XCTAssertFalse(try click(&drawing, [0, 1, 0], pull: [1, 1, 0]))
        XCTAssertFalse(try click(&drawing, [2, 0, 0]))
        let curve = try drawing.curve()
        XCTAssertEqual(curve.basis, .bezier)
        XCTAssertEqual(curve.points.map(\.outgoingKind), [.straight, .aligned, .straight])
        XCTAssertLessThan(simd_distance(curve.points[1].position, [0, 1, 0]), 1e-9)
        XCTAssertLessThan(simd_distance(try XCTUnwrap(curve.points[1].outgoing), [1, 1, 0]), 1e-9)
        XCTAssertLessThan(simd_distance(try XCTUnwrap(curve.points[1].incoming), [-1, 1, 0]), 1e-9)
        XCTAssertNoThrow(try curve.generateMesh())
    }

    func testClickingTheFirstPointClosesAndTwoPointsDoNot() throws {
        var drawing = drawing()
        for p in [SIMD3<Double>(-2, 0, 0), [0, 2, 0]] { XCTAssertFalse(try click(&drawing, p)) }
        XCTAssertFalse(try click(&drawing, [2, 0, 0]))
        XCTAssertTrue(try click(&drawing, [-2, 0, 0]))
        let curve = try drawing.curve()
        XCTAssertTrue(curve.cyclic)
        XCTAssertEqual(curve.points.count, 3)
        drawing.reopen()
        XCTAssertFalse(try drawing.curve().cyclic)
    }

    func testDoubleClickAddsNothingAndUndoTakesPointsBack() throws {
        var drawing = drawing()
        for p in [SIMD3<Double>(-2, 0, 0), [0, 1, 0], [0, 1, 0]] { _ = try click(&drawing, p) }
        XCTAssertEqual(drawing.points.count, 2)
        XCTAssertTrue(drawing.removeLast())
        XCTAssertThrowsError(try drawing.curve())
        XCTAssertTrue(drawing.removeLast())
        XCTAssertFalse(drawing.removeLast())
        XCTAssertFalse(drawing.hasInput)
    }

    func testEscapeDropsThePointInHand() throws {
        var drawing = drawing()
        _ = try click(&drawing, [-2, 0, 0])
        _ = try drawing.press(at: try at([1, 0, 0]), lens: lens, hit: nil)
        XCTAssertTrue(drawing.cancelHold())
        XCTAssertEqual(drawing.points.count, 1)
        XCTAssertFalse(drawing.cancelHold())
    }

    func testPlanesOffsetsAndSurfaces() throws {
        var view = drawing { $0.plane = .view; $0.offset = 1 }
        _ = try view.press(at: [500, 400], lens: lens, hit: nil)
        XCTAssertLessThan(simd_distance(view.points[0].position, [0, 0, 1]), 1e-9, "toward the eye")
        var surface = drawing { $0.plane = .surface; $0.offset = 0.25 }
        _ = try surface.press(at: [500, 400], lens: lens, hit: .init(point: [0, 0, 3], normal: [0, 0, 2]))
        XCTAssertEqual(surface.points[0].position, [0, 0, 3.25])
        _ = try surface.release(at: [500, 400], lens: lens)
        // Beside the surface it goes on at the same depth.
        _ = try surface.press(at: [700, 400], lens: lens, hit: nil)
        XCTAssertEqual(surface.points[1].position.z, 3.25, accuracy: 1e-9)
        var edge = drawing { $0.plane = .y }
        XCTAssertThrowsError(try edge.press(at: [500, 400], lens: lens, hit: nil)) { XCTAssertTrue($0.localizedDescription.contains("edge on")) }
        XCTAssertFalse(edge.hasInput)
        var broken = drawing { $0.plane = .surface }
        XCTAssertNoThrow(try broken.press(at: [500, 300], lens: lens, hit: .init(point: [.nan, 0, 0], normal: [0, 0, 1])))
        XCTAssertTrue(broken.points.allSatisfy { $0.position.isFinite })
    }

    private func stroke(_ drawing: inout CurveDrawing, _ places: [SIMD2<Double>], pressure: (Double) -> Double = { _ in 1 }) throws -> Bool {
        XCTAssertFalse(try drawing.press(at: places[0], pressure: pressure(0), lens: lens, hit: nil))
        for (i, p) in places.enumerated().dropFirst() { drawing.drag(to: p, pressure: pressure(Double(i) / Double(places.count - 1)), lens: lens, hit: nil) }
        return try drawing.release(at: places[places.count - 1], lens: lens)
    }

    func testFreehandStaysWithinFourViewPointsAndKeepsPressure() throws {
        var drawing = drawing { $0.mode = .freehand }
        let places = (0...200).map { i -> SIMD2<Double> in
            let x = Double(i), y = sin(x / 25) * 120
            return SIMD2<Double>(200 + x * 3, 400 + y)
        }
        XCTAssertTrue(try stroke(&drawing, places) { 0.2 + 0.8 * $0 })
        let curve = try drawing.curve()
        XCTAssertLessThan(curve.points.count, 20)
        let path = try CurveSource(points: curve.points, basis: .bezier, resolution: 64).path().map(at)
        for p in places {
            let nearest = zip(path, path.dropFirst()).map { a, b -> Double in
                let ab = b - a, t = min(1, max(0, simd_dot(p - a, ab) / max(simd_length_squared(ab), 1e-12)))
                return simd_distance(a + ab * t, p)
            }.min()!
            XCTAssertLessThanOrEqual(nearest, 4.01)
        }
        XCTAssertEqual(curve.points[0].radius, 0.2, accuracy: 1e-9)
        XCTAssertEqual(curve.points[curve.points.count - 1].radius, 1, accuracy: 1e-9)
    }

    func testFreehandLoopCloses() throws {
        var drawing = drawing { $0.mode = .freehand }
        let places = (0...120).map { i -> SIMD2<Double> in
            let a = Double(i) / 120 * 2 * .pi
            return SIMD2(500 + cos(a) * 150, 400 + sin(a) * 150)
        }
        XCTAssertTrue(try stroke(&drawing, places))
        let curve = try drawing.curve()
        XCTAssertTrue(curve.cyclic)
        XCTAssertNoThrow(try curve.generateMesh())
    }

    func testAClickInFreehandIsRefusedAndLeavesNothing() throws {
        var drawing = drawing { $0.mode = .freehand }
        _ = try drawing.press(at: [500, 400], lens: lens, hit: nil)
        XCTAssertThrowsError(try drawing.release(at: [500, 400], lens: lens))
        XCTAssertFalse(drawing.hasInput)
    }

    // MARK: Continuing

    func testContinuingBothEndsInAScaledObject() throws {
        let world = Transform(translation: [0, 1, 0], scale: [2, 2, 2]).matrix
        var base = bezier([[-1, 0, 0], [0, 0, 0]])
        base.points[1].radius = 0.5
        base.points[1].tilt = 0.3
        for end in [true, false] {
            let from = world.transformPoint(base.points[end ? 1 : 0].position), other = world.transformPoint(base.points[end ? 0 : 1].position)
            var settings = CurveDrawing.Settings()
            settings.plane = .z
            var drawing = CurveDrawing(settings: settings, from: from, otherEnd: other)
            XCTAssertFalse(drawing.hasInput)
            let goal = SIMD3<Double>(end ? 2 : -3, 2, 0)
            _ = try click(&drawing, goal)
            let next = try drawing.finished(continuing: base, end: end, world: world)
            XCTAssertEqual(next.points.count, 3)
            let added = next.points[end ? 2 : 0], tip = base.points[end ? 1 : 0]
            XCTAssertLessThan(simd_distance(world.transformPoint(added.position), goal), 1e-9)
            XCTAssertEqual(added.radius, tip.radius, accuracy: 1e-9)
            XCTAssertEqual(added.tilt, tip.tilt, accuracy: 1e-9)
            XCTAssertEqual(next.bevelRadius, base.bevelRadius)
            XCTAssertEqual(next.points[1].position, tip.position, "the old end stays exactly where it was")
        }
    }

    func testContinuingToTheOtherEndClosesAndPolyStaysPoly() throws {
        let base = CurveSource(points: [CurvePoint([-1, 0, 0]), CurvePoint([0, 1, 0])])
        var settings = CurveDrawing.Settings()
        settings.plane = .z
        var drawing = CurveDrawing(settings: settings, from: [0, 1, 0], otherEnd: [-1, 0, 0])
        XCTAssertFalse(try click(&drawing, [1, 0, 0]))
        let open = try drawing.finished(continuing: base, end: true, world: matrix_identity_double4x4)
        XCTAssertEqual(open.basis, .poly)
        XCTAssertTrue(try click(&drawing, [-1, 0, 0]))
        let closed = try drawing.finished(continuing: base, end: true, world: matrix_identity_double4x4)
        XCTAssertTrue(closed.cyclic)
        XCTAssertEqual(closed.points.count, 3)
        let nurbs = CurveSource(points: (0..<4).map { CurvePoint([Double($0), 0, 0]) }, basis: .nurbs)
        drawing.reopen()
        XCTAssertThrowsError(try drawing.finished(continuing: nurbs, end: true, world: matrix_identity_double4x4))
    }

    // MARK: Document

    func testCurveEditModeTakesOnlyTheCurve() throws {
        var scene = DocumentSnapshot.makeDefault()
        let cube = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        let object = SceneObject(name: "Curve", collectionID: scene.rootCollectionID, kind: .mesh(MeshObjectData(meshID: MeshID())))
        scene = try DocumentReducer.apply(command: .addGeometry(object: object, source: .curve(bezier([[0, 0, 0], [1, 0, 0]]))), to: scene,
                                          selection: SelectionState(), nextRevision: scene.revision + 1).get().snapshot
        var selection = SelectionState(selectedObjectIDs: [cube, object.id], activeObjectID: object.id)
        XCTAssertThrowsError(try selection.beginMeshEditing(in: scene))
        try selection.beginCurveEditing(in: scene)
        XCTAssertEqual(selection.mode, .edit)
        XCTAssertEqual(selection.selectedObjectIDs, [object.id])
        XCTAssertThrowsError(try selection.selectTopology(.loose(.vertex), in: scene), "the tube has no vertices to select")
        var other = SelectionState(selectedObjectIDs: [cube], activeObjectID: cube)
        XCTAssertThrowsError(try other.beginCurveEditing(in: scene))
        scene.objects[object.id]?.locked = true
        XCTAssertThrowsError(try selection.beginCurveEditing(in: scene))
    }

    // MARK: - Preview detail

    private func heavy(resolution: Int = 12) -> CurveSource {
        CurveSource(points: (0..<20).map { CurvePoint([Double($0), sin(Double($0)), 0]) }, basis: .bezier, resolution: resolution, bevelRadius: 0.05)
    }

    func testSlowStepsUseFewerSamplesAndQuickStepsDoNot() {
        var detail = CurvePreviewDetail()
        let curve = heavy()
        for _ in 0..<10 { detail.record(CurvePreviewDetail.budget, showing: detail.shown(curve)) }
        XCTAssertEqual(detail.shown(curve), curve)
        detail.record(60, showing: curve)
        detail.record(2, showing: curve)
        detail.record(60, showing: curve)
        XCTAssertEqual(detail.shown(curve), curve, "Single slow steps are accidents.")
        detail.record(54, showing: curve)
        let shown = detail.shown(curve)
        XCTAssertLessThan(shown.sweepVertices * 5, curve.sweepVertices)
        XCTAssertGreaterThanOrEqual(shown.resolution, 2)
        XCTAssertEqual(shown.points, curve.points)
        detail.record(8, showing: shown)
        XCTAssertEqual(detail.shown(curve), shown, "The detail does not go back and forth during a drag.")
    }

    func testFullDetailReturnsWhenFewerSamplesDoNotHelp() {
        var detail = CurvePreviewDetail()
        let curve = heavy()
        for _ in 0..<2 { detail.record(54, showing: curve) }
        XCTAssertNotEqual(detail.shown(curve), curve)
        for _ in 0..<2 { detail.record(52, showing: detail.shown(curve)) }
        XCTAssertEqual(detail.shown(curve), curve)
        for _ in 0..<9 { detail.record(52, showing: curve) }
        XCTAssertEqual(detail.shown(curve), curve)
    }

    func testMeasuringRunsTheStepOnceAndPassesErrorsOn() {
        var detail = CurvePreviewDetail(), runs = 0
        XCTAssertEqual(detail.measuring(heavy()) { runs += 1; return 7 }, 7)
        XCTAssertEqual(runs, 1)
        XCTAssertThrowsError(try detail.measuring(heavy()) { throw PolyCoreError.invalidOperation("No") })
    }
}
