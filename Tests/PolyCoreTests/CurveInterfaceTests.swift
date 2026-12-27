import XCTest
import PolyCore
import PolyAutomation
import simd

/// The drawing pad, the curve commands and the guide line, without a window.
final class CurveInterfaceTests: XCTestCase {
    // MARK: Drawing pad

    private func sweep(_ sketch: ProfileSketch) throws -> MeshHandle {
        try CurveSource(points: [CurvePoint([0, 0, 0]), CurvePoint([0, 0, 2])], bevelRadius: 0.1, profile: sketch.profile).generateMesh()
    }

    func testPadStartsFromTheRoundTube() throws {
        let sketch = ProfileSketch(nil)
        XCTAssertTrue(sketch.curve.cyclic)
        XCTAssertTrue(sketch.outline.allSatisfy { abs(simd_length($0) - 1) < 0.03 })
        XCTAssertTrue(sketch.curve.points.indices.allSatisfy(sketch.isSmooth))
        XCTAssertTrue(try sweep(sketch).validate().isValid)
    }

    /// Opening a ready-made shape on the pad must not change it.
    func testReadyMadeShapesSurviveThePad() throws {
        for shape in CurveProfile.Shape.allCases {
            var ready = CurveProfile(shape)
            ready.scale = 1.7
            let back = ProfileSketch(ready).profile
            XCTAssertEqual(back.scale, 1.7)
            XCTAssertEqual(back.cyclic, ready.cyclic, shape.title)
            XCTAssertEqual(back.basis, ready.basis, shape.title)
            let a = try ready.outline(), b = try back.outline()
            XCTAssertEqual(a.count, b.count, shape.title)
            for (p, q) in zip(a, b) { XCTAssertLessThan(simd_distance(p, q), 1e-12, shape.title) }
        }
    }

    func testPointsWinOverSides() throws {
        let sketch = ProfileSketch(CurveProfile(.square))
        XCTAssertEqual(sketch.hit([1.02, -1.01], within: 0.1), .item(.init(1)))
        guard case .segment(let side, let at)? = sketch.hit([0, -1.05], within: 0.1) else { return XCTFail("a side") }
        XCTAssertEqual(side, 0)
        XCTAssertEqual(at, 0.5, accuracy: 1e-9)
        XCTAssertNil(sketch.hit([0, 0], within: 0.1))
    }

    func testDraggingSnapsAndMovesEveryChosenPoint() throws {
        var sketch = ProfileSketch(CurveProfile(.square))
        sketch.choose(.init(1))
        sketch.choose(.init(2), adding: true)
        try sketch.move(.init(2), to: [1.43, 1.01], snapping: true)
        XCTAssertEqual(sketch.curve.points[2].position.x, 1.4, accuracy: 1e-12)
        XCTAssertEqual(sketch.curve.points[1].position.x, 1.4, accuracy: 1e-12)
        XCTAssertEqual(sketch.curve.points[1].position.y, -1, accuracy: 1e-12)
        XCTAssertEqual(sketch.curve.points[0].position.x, -1)
        XCTAssertEqual(sketch.profile.basis, .poly, "straight sides stay straight sides")
        try sketch.move(.init(0), to: [-100, 0], snapping: false)
        XCTAssertEqual(sketch.curve.points[0].position.x, -ProfileSketch.reach, "a point stays where it can be grabbed again")
    }

    func testAddingRoundingAndDeletingPoints() throws {
        var sketch = ProfileSketch(CurveProfile(.square))
        try sketch.insert(in: 0, at: 0.5)
        XCTAssertEqual(sketch.curve.points.count, 5)
        XCTAssertEqual(sketch.chosen.points, [1])
        XCTAssertFalse(sketch.isSmooth(1))
        XCTAssertTrue(sketch.shownHandles.isEmpty, "corners have no handles to drag")
        try sketch.setSmooth(true)
        XCTAssertTrue(sketch.isSmooth(1))
        XCTAssertEqual(sketch.shownHandles.count, 2)
        XCTAssertEqual(sketch.profile.basis, .bezier)
        XCTAssertGreaterThanOrEqual(sketch.profile.resolution, 4)
        XCTAssertTrue(try sweep(sketch).validate().isValid)
        try sketch.setSmooth(false)
        try sketch.delete()
        XCTAssertEqual(sketch.curve.points.count, 4)
        XCTAssertEqual(sketch.profile.basis, .poly)
        let before = sketch
        sketch.choose(.init(0)); sketch.choose(.init(1), adding: true)
        XCTAssertThrowsError(try sketch.delete(), "a closed shape keeps three points")
        XCTAssertEqual(sketch.curve, before.curve)
    }

    func testOneDrawnLineBecomesAShape() throws {
        var sketch = ProfileSketch(nil)
        let loop = (0...80).map { i -> SIMD2<Double> in
            let angle = 2 * Double.pi * Double(i) / 82
            return SIMD2(cos(angle) * 1.2, sin(angle) * 0.7)
        }
        try sketch.draw(loop, tolerance: 0.02)
        XCTAssertTrue(sketch.curve.cyclic, "a line that ends near its start closes")
        XCTAssertLessThan(sketch.curve.points.count, 14)
        XCTAssertTrue(sketch.outline.allSatisfy { p in
            abs(simd_length(SIMD2(p.x / 1.2, p.y / 0.7)) - 1) < 0.06
        })
        XCTAssertTrue(try sweep(sketch).validate().isValid)

        try sketch.draw((0...30).map { SIMD2(-1 + Double($0) / 15, sin(Double($0) / 5) * 0.3) }, tolerance: 0.02)
        XCTAssertFalse(sketch.curve.cyclic)
        XCTAssertTrue(try sweep(sketch).validate().isValid)

        let before = sketch
        XCTAssertThrowsError(try sketch.draw([[0, 0], [0.01, 0], [0.02, 0]], tolerance: 0.02))
        XCTAssertThrowsError(try sketch.draw([], tolerance: 0.02))
        XCTAssertEqual(sketch, before, "a refused line leaves the shape alone")
    }

    func testDetailedShapesStillFit() throws {
        let points = (0..<200).map { i -> CurvePoint in
            let angle = 2 * Double.pi * Double(i) / 200
            return CurvePoint([cos(angle), sin(angle), 0], incomingKind: .smooth, outgoingKind: .smooth)
        }
        let source = CurveSource(points: points, basis: .bezier, cyclic: true, resolution: 2)
        let sketch = ProfileSketch(CurveProfile(points: source.points, basis: .bezier, resolution: 2))
        XCTAssertLessThanOrEqual(sketch.profile.sideCount, CurveProfile.sideLimit)
        XCTAssertNoThrow(try sketch.profile.validate())
    }

    // MARK: Commands

    private func curve(_ points: Int, chosen: Set<Int> = [], closed: Bool = false, basis: CurveSource.Basis = .bezier) -> CurveSituation {
        var now = CurveSituation()
        now.pointCount = points
        now.chosen = chosen
        now.chosenPoints = chosen.count
        now.isClosed = closed
        now.basis = basis
        now.isEditing = true
        now.selectedCurves = 1
        return now
    }

    func testCurveCommandsSayWhyTheyCannotRun() {
        for command in CurveCommand.allCases where ![.draw, .drawPiece].contains(command) {
            let reason = command.obstacle(CurveSituation())
            XCTAssertNotNil(reason, command.title)
            XCTAssertTrue(reason?.hasSuffix(".") == true, command.title)
        }
        XCTAssertNil(CurveCommand.draw.obstacle(CurveSituation()))
        XCTAssertNil(CurveCommand.extend.obstacle(curve(4, chosen: [3])))
        XCTAssertTrue(CurveCommand.extend.obstacle(curve(4, chosen: [1]))!.contains("first or last"))
        XCTAssertTrue(CurveCommand.extend.obstacle(curve(4, chosen: [0], closed: true))!.contains("closed"))
        XCTAssertNil(CurveCommand.split.obstacle(curve(4, chosen: [1])))
        XCTAssertNotNil(CurveCommand.split.obstacle(curve(4, chosen: [0])))
        XCTAssertNil(CurveCommand.split.obstacle(curve(4, chosen: [0], closed: true)), "a closed curve opens anywhere")
        XCTAssertNil(CurveCommand.delete.obstacle(curve(4, chosen: [0, 1])))
        XCTAssertNotNil(CurveCommand.delete.obstacle(curve(4, chosen: [0, 1, 2])))
        XCTAssertNotNil(CurveCommand.delete.obstacle(curve(4, chosen: [0, 1], closed: true)))
        XCTAssertNil(CurveCommand.smooth.obstacle(curve(4, chosen: [0])))
        XCTAssertTrue(CurveCommand.smooth.obstacle(curve(4, chosen: [0], basis: .nurbs))!.contains("Bézier"))
        XCTAssertNil(CurveCommand.close.obstacle(curve(3)))
        XCTAssertNotNil(CurveCommand.close.obstacle(curve(2)))
        XCTAssertNil(CurveCommand.join.obstacle(curve(4, chosen: [0, 3])), "both ends of one curve")
        XCTAssertTrue(CurveCommand.join.obstacle(curve(4, chosen: [0]))!.contains("both ends"))
        var pair = curve(4)
        pair.isEditing = false
        XCTAssertNotNil(CurveCommand.join.obstacle(pair), "one curve alone")
        pair.selectedCurves = 2
        XCTAssertNil(CurveCommand.join.obstacle(pair))
        XCTAssertNil(CurveCommand.useAsProfile.obstacle(pair))
        pair.selectedCurves = 1
        pair.selectedTexts = 1
        XCTAssertNil(CurveCommand.textOnCurve.obstacle(pair))
        pair.isDrawing = true
        XCTAssertNotNil(CurveCommand.textOnCurve.obstacle(pair))
    }

    func testRegistryKeepsMeshCommandsOffCurves() {
        let registry = CommandRegistry.makeStandard()
        var context = CommandContext(mode: .edit, domain: .edge)
        context.curve = curve(4, chosen: [3])
        for command in CurveCommand.allCases { XCTAssertNotNil(registry.descriptor(for: command.rawValue), command.title) }
        for id in ["model.bevel", "model.loopCut", "model.inset", "model.knife", "edit.domain.face"] {
            let reason = registry.evaluateAvailability(commandID: id, context: context).disabledReason
            XCTAssertTrue(reason?.contains("curve") == true, "\(id): \(reason ?? "enabled")")
        }
        XCTAssertTrue(registry.evaluateAvailability(commandID: "model.extrude", context: context).isEnabled)
        XCTAssertTrue(registry.evaluateAvailability(commandID: "transform.move", context: context).isEnabled)
        context.curve.chosen = []
        XCTAssertFalse(registry.evaluateAvailability(commandID: "model.extrude", context: context).isEnabled)
        XCTAssertFalse(registry.evaluateAvailability(commandID: "transform.move", context: context).isEnabled)
        context.isReadOnly = true
        XCTAssertFalse(registry.evaluateAvailability(commandID: "curve.draw", context: context).isEnabled)
    }

    // MARK: Guide line

    private func guide(_ change: (inout StudioGuide.Situation) -> Void) -> [String] {
        var now = StudioGuide.Situation()
        change(&now)
        return StudioGuide(now).steps.map(\.text)
    }

    func testGuideLeadsThroughACurve() {
        XCTAssertTrue(guide { $0.subject = .curve }.contains("Edit Points"))
        XCTAssertTrue(guide { $0.curve = .drawing(points: 0, freehand: false) }[0].contains("starts"))
        XCTAssertFalse(guide { $0.curve = .drawing(points: 1, freehand: false) }.contains("Finish"), "one point is no curve")
        XCTAssertTrue(guide { $0.curve = .drawing(points: 3, freehand: false) }[0].contains("first point to close"))
        XCTAssertTrue(guide { $0.curve = .drawing(points: 0, freehand: true) }[0].contains("Drag"))
        XCTAssertTrue(guide { $0.mode = .edit; $0.curve = .adjusting }[0].contains("type a number"))
        XCTAssertTrue(guide { $0.mode = .edit; $0.curve = .editing(self.curve(4)) }[0].contains("Click a point of the curve"))
        XCTAssertTrue(guide { $0.mode = .edit; $0.curve = .editing(self.curve(4, chosen: [3])) }.contains("Extend"))
        XCTAssertTrue(guide { $0.mode = .edit; $0.curve = .editing(self.curve(4, chosen: [1])) }.contains("Insert Point"))
        XCTAssertTrue(guide { $0.curve = .editing(self.curve(4)); $0.toolPreview = "Move" }[0].contains("Move"), "a running tool comes first")
    }
}
