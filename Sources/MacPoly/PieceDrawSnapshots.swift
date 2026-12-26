#if DEBUG
import AppKit
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import simd

/// "draw-check" draws a rope, vines and a fence around a cottage with made-up drags on the real canvas and checks undo and editing.
/// "draw-cottage" is what comes out, "draw-things" has the bar and a stroke still in the hand.
@MainActor
extension InterfacePicture {
    private static func expect(_ condition: Bool, _ what: String) throws {
        guard condition else { throw CheckFailure(description: "Check failed: \(what)") }
    }

    static var drawnThings: [InterfacePicture] {
        var pictures = [picture("draw-check", .dark) { c in try await check(c) }]
        for look in [StudioAppearance.dark, .light] {
            let end = look == .light ? "-light" : ""
            pictures.append(picture("draw-cottage" + end, look) { c in
                try decorate(c)
                c.state.curve.pieces.stop(editor: c.state)
                c.state.setSelectionDirectly(SelectionState())
            })
            pictures.append(picture("draw-things" + end, look) { c in try decorate(c, holdsLast: true) })
            pictures.append(picture("draw-things-small" + end, look, size: NSSize(width: 1024, height: 700)) { c in try decorate(c, holdsLast: true) })
        }
        return pictures
    }

    private static func picture(_ name: String, _ look: StudioAppearance, size: NSSize = NSSize(width: 1728, height: 1080),
                                _ draw: @escaping @MainActor (DrivenCanvas) async throws -> Void) -> InterfacePicture {
        var picture = InterfacePicture(name, size: size, appearance: look, settle: 1500) { controller in
            let state = controller.macPolyDocument.editorState
            state.startBeautiful()
            let canvas = try await DrivenCanvas(controller)
            state.setSelectionDirectly(SelectionState())
            state.frameNewScene(margin: 0)
            state.editorCamera.yaw = 0.42
            state.editorCamera.pitch = 0.3
            state.editorCamera.target = SIMD3(0.1, 1.15, 1.4)
            state.editorCamera.distance *= 0.62
            state.reevaluateScene()
            try await draw(canvas)
            @MainActor func canvases(_ view: NSView) -> [ViewportMTKView] { ((view as? ViewportMTKView).map { [$0] } ?? []) + view.subviews.flatMap(canvases) }
            InterfaceSnapshots.isReady = { [weak controller] in
                let shown = controller?.window?.contentView.map(canvases) ?? []
                return !shown.isEmpty && shown.allSatisfy { canvas in canvas.renderer.isSettled || canvas.renderer.currentPacket.map { !canvas.renderer.refines($0) } == true }
            }
        }
        picture.scene = { cottage() }
        return picture
    }

    /// A plaster cottage in a garden, still without anything that was drawn.
    private static func cottage() -> DocumentSnapshot {
        shapes("Cottage") { paint, add in
            let grass = paint("Grass", SIMD3(0.16, 0.27, 0.07), 0.95), plaster = paint("Plaster", SIMD3(0.78, 0.68, 0.52), 0.9), stone = paint("Stone", SIMD3(0.36, 0.34, 0.31), 0.9)
            let slate = paint("Roof", SIMD3(0.42, 0.13, 0.07), 0.8), timber = paint("Timber", SIMD3(0.17, 0.09, 0.05), 0.8), door = paint("Door", SIMD3(0.05, 0.22, 0.24), 0.6)
            let glass = paint("Window", SIMD3(0.95, 0.62, 0.25), 0.2)
            add("Garden", .cylinder(radius: 6.6, height: 0.3, segments: 28), grass, SIMD3(0, -0.15, 0.9), .zero)
            add("Walls", .cube(size: SIMD3(5, 2.8, 3.6)), plaster, SIMD3(0, 1.4, 0), .zero)
            add("Footing", .cube(size: SIMD3(5.16, 0.36, 3.76)), stone, SIMD3(0, 0.18, 0), .zero)
            for row in 0..<6 {
                add("Gable", .cube(size: SIMD3(5 - Double(row) * 0.004, 0.236, 3.6 * (1 - (Double(row) + 0.9) / 6))), timber, SIMD3(0, 2.8 + (Double(row) + 0.5) * 0.234, 0), .zero)
            }
            for side in [-1.0, 1] { add("Roof", .cube(size: SIMD3(5.7, 0.16, 2.72)), slate, SIMD3(0, 3.53, side * 1.02), SIMD3(side * 38, 0, 0)) }
            add("Chimney", .cube(size: SIMD3(0.62, 1.7, 0.62)), stone, SIMD3(-1.5, 4.1, -0.7), .zero)
            add("Door Frame", .cube(size: SIMD3(1.2, 2.12, 0.1)), timber, SIMD3(1.25, 1.06, 1.83), .zero)
            add("Door", .cube(size: SIMD3(0.96, 1.96, 0.1)), door, SIMD3(1.25, 1.02, 1.87), .zero)
            add("Doorstep", .cube(size: SIMD3(1.5, 0.14, 0.7)), stone, SIMD3(1.25, 0.07, 2.2), .zero)
            add("Window Frame", .cube(size: SIMD3(1.2, 1.1, 0.1)), timber, SIMD3(-1.05, 1.4, 1.83), .zero)
            for x in [-1.31, -0.79] { for y in [1.165, 1.635] { add("Pane", .cube(size: SIMD3(0.46, 0.41, 0.06)), glass, SIMD3(x, y, 1.87), .zero) } }
            for (x, z, size) in [(1.3, 3.0, 0.46), (1.0, 3.8, 0.4), (1.25, 4.6, 0.5), (0.9, 5.4, 0.42)] {
                add("Step", .cylinder(radius: size, height: 0.08, segments: 7), stone, SIMD3(x, 0.03, z), SIMD3(0, x * 200, 0))
            }
            add("Barrel", .cylinder(radius: 0.36, height: 0.85, segments: 12), timber, SIMD3(3.2, 0.425, 1.5), .zero)
        }
    }

    // MARK: - Strokes

    /// A calm line through some places, with the shake of a hand.
    private static func drag(_ places: [SIMD3<Double>], on c: DrivenCanvas, stop: Bool = true) throws {
        let line = places.map { CurvePoint($0) }, curve = try CurveSource(points: line, basis: .bezier).applying(.handles(.smooth), to: .init(points: Set(places.indices))).0
        let full = curve.path(), path = full.enumerated().filter { $0.offset % 2 == 0 || $0.offset == full.count - 1 }.map(\.element)
        let spots = try path.enumerated().map { i, p in
            let at = try c.screen(p)
            return NSPoint(x: at.x + sin(Double(i) * 2.7) * 1.4, y: at.y + cos(Double(i) * 3.9) * 1.4)
        }
        try c.gesture(spots, stop: stop)
    }

    private static func choose(_ ready: GeometryReadyGroup, _ c: DrivenCanvas) throws {
        let tool = c.state.curve.pieces
        if !tool.isActive { c.state.curve.run("curve.drawPiece", editor: c.state) }
        try expect(tool.isActive, "Draw Things starts: \(c.state.statusBannerMessage ?? "no message")")
        tool.choose(ready.groupID, editor: c.state)
        try expect(tool.piece?.ready == ready, "\(ready) can be chosen")
    }

    private static let wall = 1.8
    private static let vines: [[SIMD3<Double>]] = [
        [[-2.25, 0.45, wall], [-2.1, 1.2, wall], [-2.2, 1.9, wall], [-1.6, 2.2, wall], [-0.8, 2.15, wall], [-0.1, 2.28, wall]],
        [[0.25, 0.45, wall], [0.35, 1.1, wall], [0.2, 1.7, wall], [0.4, 2.25, wall]],
        [[2.3, 0.45, wall], [2.15, 1.1, wall], [2.32, 1.7, wall], [2.1, 2.25, wall], [1.5, 2.3, wall]]
    ]
    private static let fences: [[SIMD3<Double>]] = [
        [[-5.2, 0, 1.6], [-4.8, 0, 3.6], [-3.2, 0, 5.2], [-0.2, 0, 6.0]], [[1.9, 0, 6.0], [3.9, 0, 5.2], [5.2, 0, 3.5], [5.6, 0, 1.6]]
    ]
    private static let rope: [SIMD3<Double>] = [[2.9, 0, 2.3], [3.6, 0, 2.6], [3.4, 0, 3.3], [2.6, 0, 3.1], [2.7, 0, 3.9], [3.7, 0, 4.1]]

    private static func decorate(_ c: DrivenCanvas, holdsLast: Bool = false) throws {
        try choose(.rope, c)
        try drag(rope, on: c)
        try choose(.woodFence, c)
        for line in fences { try drag(line, on: c) }
        try choose(.vine, c)
        for (i, line) in vines.enumerated().reversed() { try drag(line, on: c, stop: !(holdsLast && i == 0)) }
        try expect(!holdsLast || c.state.curve.pieces.isHolding, "the last vine is still in the hand")
    }

    // MARK: - Checks

    private static func check(_ c: DrivenCanvas) async throws {
        let state = c.state, tool = state.curve.pieces
        func made() -> [ObjectID] { state.committedSnapshot.objectOrder.filter { state.committedSnapshot.curveSource(for: $0) != nil } }
        let start = state.committedSnapshot.semanticHash()
        for (ready, line) in [(GeometryReadyGroup.rope, rope), (.vine, vines[0]), (.woodFence, fences[0])] {
            try choose(ready, c)
            let steps = state.history.undoCount, count = made().count, before = state.committedSnapshot.semanticHash()
            try drag(line, on: c)
            try expect(!state.hasActivePreview && made().count == count + 1, "\(ready) is there: \(state.statusBannerMessage ?? "no message")")
            try expect(state.history.undoCount == steps + 1, "\(ready) is one undo step, not \(state.history.undoCount - steps)")
            guard let id = made().last, let source = state.committedSnapshot.curveSource(for: id), let box = Optional(state.evaluatedBounds([id])), box.isValid else {
                throw CheckFailure(description: "\(ready) shows nothing")
            }
            let world = state.snapshot.worldMatrix(objectID: id)
            for end in [(source.points.first, line.first), (source.points.last, line.last)] {
                let gap = simd_distance(world.transformPoint(end.0!.position), end.1!)
                try expect(gap < 0.12, "\(ready) begins and ends where the hand did, not \(gap) m away")
            }
            print("DRAWN \(ready): \(source.points.count) points, \(tool.triangles ?? -1) triangles, \(box.extents)")
            state.performUndo()
            try expect(state.committedSnapshot.semanticHash() == before, "one undo takes \(ready) back")
            try expect(tool.isActive, "undo leaves the tool on")
            state.performRedo()
            try expect(made().count == count + 1, "redo brings \(ready) back")
        }
        // Escape in the middle of a stroke leaves nothing, a second one puts the tool away.
        let steps = state.history.undoCount, now = state.committedSnapshot.semanticHash()
        try drag(rope, on: c, stop: false)
        try expect(tool.isHolding && state.hasActivePreview, "a stroke is in the hand")
        try c.escape()
        try expect(tool.isActive && !tool.isHolding && !state.hasActivePreview, "Escape drops the stroke only")
        try c.send(.leftMouseUp, try c.screen(rope[0]))
        try expect(state.history.undoCount == steps && state.committedSnapshot.semanticHash() == now, "and stores nothing")
        try c.escape()
        try expect(!tool.isActive, "the next Escape puts the tool away")

        // The path stays a curve that can be edited, and the fence follows it.
        guard let fence = made().last else { throw CheckFailure(description: "No fence") }
        state.setSelectionDirectly(SelectionState(selectedObjectIDs: [fence], activeObjectID: fence))
        let old = state.evaluatedBounds([fence])
        try c.tab()
        try expect(state.selection.mode == .edit && state.curve.owns(state), "Tab edits the points of what was drawn")
        state.setActiveGizmoTool(.select)
        let first = try c.item(0)
        try c.gesture([first])
        try expect(state.curve.selection(in: state).points == [0], "a click takes the first point")
        try c.gesture([first, NSPoint(x: first.x - 30, y: first.y), NSPoint(x: first.x - 80, y: first.y)])
        let new = state.evaluatedBounds([fence])
        try expect(simd_distance(old.min, new.min) + simd_distance(old.max, new.max) > 0.05, "the fence follows its path: \(state.statusBannerMessage ?? "no message")")
        try c.tab()

        // The library starts the same tool. A group that takes no path leaves the canvas alone.
        let vine = GeometryReadyGroup.vine.groupID, roof = GeometryReadyGroup.roof.groupID
        for id in [vine, roof] { try expect(state.commit(try AssetMark.set(AssetMark(target: .group(id)), in: state.snapshot)), "the library takes a group") }
        let shelf = AssetCatalog.assets(in: state.snapshot, url: nil)
        func item(_ id: NodeGroupID) throws -> LibraryItem {
            guard let entry = shelf.first(where: { $0.target == .group(id) }) else { throw CheckFailure(description: "The library does not have it") }
            return LibraryItem(title: entry.name, kind: .group, origin: .asset(entry))
        }
        let drawsVine = await state.draw(with: try item(vine)).value
        try expect(drawsVine && tool.isActive && tool.pieceID == vine, "the library starts drawing: \(state.statusBannerMessage ?? "no message")")
        let drawn = made().count
        try drag(rope, on: c)
        try expect(made().count == drawn + 1, "what the library gave can be drawn")
        try c.escape()
        let drawsRoof = await state.draw(with: try item(roof)).value
        try expect(!drawsRoof && !tool.isActive, "a roof cannot be drawn")
        while state.history.undoCount > 0, state.committedSnapshot.semanticHash() != start { state.performUndo() }
        try expect(state.committedSnapshot.semanticHash() == start, "undo goes back to the empty garden")
        print("DRAW CHECKS PASSED")
        fflush(stdout)
    }
}
#endif
