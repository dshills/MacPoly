#if DEBUG
import AppKit
import PolyCore
import PolyEvaluation
import PolyMetal
import simd

/// "curve-check" drives the real canvas with made-up events, so it needs no pointer, focus or visible window.
/// "curve-speed" times whole drag steps. A failed check ends the run with an error.
@MainActor
extension InterfacePicture {
    private static func expect(_ condition: Bool, _ what: String) throws {
        guard condition else { throw CheckFailure(description: "Check failed: \(what)") }
    }

    private typealias Canvas = DrivenCanvas

    /// One canvas and the document behind it. Presses and keys reach it as they do from an artist.
    @MainActor
    struct DrivenCanvas {
        let state: DocumentEditorState
        let view: ViewportMTKView
        /// Presses then count only when macOS has reported the frame, as for an artist.
        var waitsForFrames = false
        var curve: CurveTool { state.curve }

        init(_ controller: StudioWindowController) async throws {
            func find(_ view: NSView) -> ViewportMTKView? { (view as? ViewportMTKView) ?? view.subviews.lazy.compactMap(find).first }
            guard let view = controller.window?.contentView.flatMap(find) else { throw CheckFailure(description: "No canvas") }
            self.view = view
            state = controller.macPolyDocument.editorState
            // Off screen no events arrive, so the undo manager would join separate gestures. Test the document's own steps.
            state.undoManager = nil
            // The app is never active here, and AppKit keeps the first press on an inactive window to itself.
            let accepts: @convention(block) (NSView, NSEvent?) -> Bool = { _, _ in true }
            class_addMethod(ViewportMTKView.self, #selector(NSView.acceptsFirstMouse(for:)), imp_implementationWithBlock(accepts), "B@:@")
            try await Task.sleep(for: .milliseconds(200))
        }

        /// Replaces every mesh with one curve and looks at it from the front.
        func place(_ curve: CurveSource, name: String = "Curve") throws -> ObjectID {
            let old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
            let data = MeshObjectData(meshID: MeshID(), materialSlots: [state.snapshot.materials.keys.sorted().first])
            let object = SceneObject(name: name, collectionID: state.snapshot.rootCollectionID, kind: .mesh(data))
            guard state.commit(.batch(commands: [.deleteObjects(objectIDs: old, keepChildren: false), .addGeometry(object: object, source: .curve(curve)),
                                                 .selectObjects(ids: [object.id])], label: "Set Up")) else { throw CheckFailure(description: "No curve") }
            state.alignCamera(to: .front)
            state.frameSelection()
            return object.id
        }

        func screen(_ p: SIMD3<Double>) throws -> NSPoint {
            guard let camera = state.currentPacket?.activeCamera,
                  let at = CameraMath.project(worldPoint: p, viewProjection: camera.viewProjMatrix, viewportSize: SIMD2(Double(view.bounds.width), Double(view.bounds.height)))
            else { throw CheckFailure(description: "No camera") }
            return NSPoint(x: at.x, y: at.y)
        }

        func item(_ i: Int, _ part: CurveSelection.Part = .point) throws -> NSPoint {
            guard let curve = curve.source(in: state), let id = curve.points.indices.contains(i) ? self.curve.objectID(in: state) : nil,
                  let p = curve.position(of: .init(i, part)) else { throw CheckFailure(description: "No point \(i)") }
            return try screen(state.snapshot.worldMatrix(objectID: id).transformPoint(p))
        }

        func ring() throws -> CurveRing {
            guard let lens = state.canvasLens, let source = curve.source(in: state), let id = curve.objectID(in: state),
                  let ring = CurveRing(source, at: curve.selection(in: state).active ?? 0, world: state.snapshot.worldMatrix(objectID: id), lens: lens)
            else { throw CheckFailure(description: "No ring") }
            return ring
        }

        func send(_ type: NSEvent.EventType, _ p: NSPoint, flags: NSEvent.ModifierFlags = [], clicks: Int = 1) throws {
            // The canvas ignores a press until it shows the current scene, and off screen nothing reports that.
            if type == .leftMouseDown, !waitsForFrames { view.renderer.treatCurrentFrameAsDisplayed() }
            guard let event = NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: flags, timestamp: 0,
                                                 windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)
            else { throw CheckFailure(description: "No event") }
            // Through the window, so that views on top, gestures and hit testing count as they do for a real mouse.
            if type == .mouseMoved { view.mouseMoved(with: event) } else { view.window?.sendEvent(event) }
        }

        /// A place near the edge of the canvas with no control on top.
        func emptyPlace() throws -> NSPoint {
            guard let root = view.window?.contentView else { throw CheckFailure(description: "No window") }
            for y in stride(from: 40.0, through: 200, by: 20) {
                let p = NSPoint(x: 700, y: y), inWindow = view.convert(p, to: nil)
                if root.hitTest(root.superview?.convert(inWindow, from: nil) ?? inWindow) === view { return p }
            }
            throw CheckFailure(description: "Controls cover the edge of the canvas")
        }

        func gesture(_ points: [NSPoint], flags: NSEvent.ModifierFlags = [], clicks: Int = 1, stop: Bool = true) throws {
            try send(.leftMouseDown, points[0], flags: flags, clicks: clicks)
            for p in points.dropFirst() { try send(.leftMouseDragged, p, flags: flags) }
            if stop { try send(.leftMouseUp, points[points.count - 1], flags: flags, clicks: clicks) }
        }

        func key(_ characters: String, code: UInt16 = 0, flags: NSEvent.ModifierFlags = []) throws {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: view.window?.windowNumber ?? 0,
                                               context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)
            else { throw CheckFailure(description: "No key") }
            view.keyDown(with: event)
        }

        func type(_ text: String) throws { for c in text { try key(String(c)) } }
        func tab() throws { try key("\t", code: 48) }
        func enter() throws { try key("\r", code: 36) }
        func escape() throws { try key("\u{1B}", code: 53) }

        func stored(_ id: ObjectID) throws -> CurveSource {
            guard let curve = state.committedSnapshot.curveSource(for: id) else { throw CheckFailure(description: "No stored curve") }
            return curve
        }

        /// Finds where a gizmo handle can be grabbed.
        func grip(_ handle: GizmoHandle) throws -> NSPoint {
            guard let pivot = state.computeCurrentPivotWorld(), let camera = state.currentPacket?.activeCamera else { throw CheckFailure(description: "No gizmo") }
            let middle = try screen(pivot)
            for dy in stride(from: -130.0, through: 130, by: 3) { for dx in stride(from: -130.0, through: 130, by: 3) {
                let p = NSPoint(x: middle.x + dx, y: middle.y + dy)
                let hit = GizmoController.hitTest(screenPointTopLeft: SIMD2(p.x, p.y), viewportSizePoints: SIMD2(Double(view.bounds.width), Double(view.bounds.height)),
                                                  camera: camera, tool: state.activeGizmoTool, pivotWorld: pivot, axisFrame: state.constraintBasisMatrix())
                if hit == handle { return p }
            } }
            throw CheckFailure(description: "No handle")
        }
    }

    private static func wave(_ count: Int, width: Double = 4) -> CurveSource {
        let curve = CurveSource(points: (0..<count).map { i in
            let x = Double(i) / Double(count - 1)
            return CurvePoint([(x - 0.5) * width, sin(x * 9) * 0.5, 0])
        }, basis: .bezier, bevelRadius: 0.05)
        return (try? curve.applying(.handles(.smooth), to: .all(of: curve)).0) ?? curve
    }

    /// One gesture is one undo step, and one undo brings back exactly what was there.
    private static func isOneStep(_ canvas: Canvas, _ id: ObjectID, _ what: String, _ body: () throws -> Void) throws {
        let before = try canvas.stored(id), steps = canvas.state.history.undoCount
        try body()
        try expect(!canvas.state.hasActivePreview, "\(what) leaves no preview")
        try expect(try canvas.stored(id) != before, "\(what) changes the curve: \(canvas.state.statusBannerMessage ?? "no message")")
        try expect(canvas.state.history.undoCount == steps + 1, "\(what) is one undo step")
        canvas.state.performUndo()
        try expect(try canvas.stored(id) == before, "one undo takes back \(what)")
        canvas.state.performRedo()
    }

    private static func offset(_ p: NSPoint, _ dx: Double, _ dy: Double) -> NSPoint { NSPoint(x: p.x + dx, y: p.y + dy) }
    private static func point(_ p: SIMD2<Double>) -> NSPoint { NSPoint(x: p.x, y: p.y) }

    private static func check(_ controller: StudioWindowController) async throws {
        let c = try await Canvas(controller), state = c.state, tool = state.curve
        let id = try c.place(wave(5))
        try c.tab()
        try expect(state.selection.mode == .edit && tool.owns(state), "Tab edits the points of a curve")
        try expect(state.buildOverlayContext().hidesEditCage, "the tube cage is hidden")
        try selecting(c)
        try moving(c, id)
        try sizes(c, id)
        try editing(c, id)
        try meshCommands(c, id)
        try drawing(c)
        try users(c)
        try lattice(c)
    }

    private static func selecting(_ c: Canvas) throws {
        let state = c.state, tool = state.curve
        state.setActiveGizmoTool(.select)
        try c.gesture([try c.item(1)])
        try expect(tool.selection(in: state) == .init(points: [1], active: 1), "a click selects a point")
        try c.gesture([try c.item(3)], flags: .shift)
        try expect(tool.selection(in: state).points == [1, 3], "Shift adds a point")
        try c.gesture([try c.item(1)], flags: .shift)
        try expect(tool.selection(in: state).points == [3], "Shift takes a point away")
        try c.gesture([try c.item(3, .outgoing)])
        try expect(tool.selection(in: state).items == [.init(3, .outgoing)], "a click selects a handle")
        state.selectAll()
        try expect(tool.selection(in: state).points.count == 5, "Select All selects the points")
        try c.gesture([try c.item(2)])
        try expect(tool.selection(in: state).points == [2], "a click on one of several leaves that one")
        try c.gesture([try c.emptyPlace()])
        try expect(tool.selection(in: state).isEmpty && state.selection.mode == .edit, "an empty click clears the points")
        let a = try c.item(0), b = try c.item(1)
        let low = NSPoint(x: min(a.x, b.x) - 12, y: min(a.y, b.y) - 12), high = NSPoint(x: max(a.x, b.x) + 12, y: max(a.y, b.y) + 12)
        try c.gesture([low, high])
        try expect(tool.selection(in: state).points == [0, 1], "a box selects points")
        state.invertSelection()
        try expect(tool.selection(in: state).points == [2, 3, 4], "Invert selects the others")
        for shape in [SelectionShape.lasso, .brush] {
            state.select.choose(shape, editor: state)
            let path = shape == .brush ? [offset(a, 0, 14), offset(b, 0, 14)] : [low, NSPoint(x: high.x, y: low.y), high, NSPoint(x: low.x, y: high.y)]
            state.selectAll()
            try c.gesture(path, flags: .command)
            try expect(tool.selection(in: state).points == [2, 3, 4], "Command and a \(shape.rawValue) take points away: \(tool.selection(in: state).points)")
            try c.gesture(path)
            try expect(tool.selection(in: state).points == [0, 1], "a \(shape.rawValue) selects points: \(tool.selection(in: state).points)")
        }
        state.select.choose(.box, editor: state)
    }

    private static func moving(_ c: Canvas, _ id: ObjectID) throws {
        let state = c.state, tool = state.curve
        try c.gesture([try c.item(2)])
        state.setActiveGizmoTool(.translate)
        let start = try c.stored(id), x = try c.grip(.xAxis)
        let drag = [x, offset(x, 20, 0), offset(x, 60, 0)]
        try c.gesture(drag, stop: false)
        try expect(try c.stored(id) == start && tool.source(in: state) != start, "a drag is shown before it is stored")
        try c.escape()
        try expect(try c.stored(id) == start && tool.source(in: state) == start && !state.hasActivePreview, "Escape restores the exact curve")
        try c.send(.leftMouseUp, drag[2])
        try expect(state.history.canUndo && tool.selection(in: state).points == [2], "Escape keeps the selection")
        try isOneStep(c, id, "a gizmo move") { try c.gesture(drag) }
        let moved = try c.stored(id)
        try expect(moved.points[2].position.x > start.points[2].position.x && moved.points[2].position.y == start.points[2].position.y, "the X arrow moves along X")
        try expect(moved.points[1].position == start.points[1].position, "other points stay")

        // There and back again is no change.
        let steps = state.history.undoCount, again = try c.grip(.xAxis)
        try c.gesture([again, offset(again, 30, 0), again])
        try expect(try c.stored(id) == moved && state.history.undoCount == steps, "a drag back to the start stores nothing")

        // Points can be pulled without the gizmo.
        state.setActiveGizmoTool(.select)
        let p = try c.item(1)
        try isOneStep(c, id, "pulling a point") { try c.gesture([p, offset(p, 0, 15), offset(p, 0, 30)]) }
        try expect(hypot(try c.item(1).x - p.x, try c.item(1).y - p.y - 30) < 1, "a pulled point stays under the pointer")
        let h = try c.item(1, .outgoing)
        try isOneStep(c, id, "pulling a handle") { try c.gesture([h, offset(h, 10, 20)]) }
        try expect(try c.stored(id).points[1].outgoingKind == .aligned, "a pulled smooth handle becomes aligned")

        // Keys with typed numbers and axis locks.
        try c.gesture([try c.item(2)])
        let before = try c.stored(id).points[2].position
        try isOneStep(c, id, "G Y 0.5") { try c.key("g"); try c.key("y"); try c.type("0.5"); try c.enter() }
        try expect(simd_distance(try c.stored(id).points[2].position, before + [0, 0.5, 0]) < 1e-9, "G Y 0.5 moves half a meter up")
        state.selectAll()
        let wide = try c.stored(id).points.map(\.position.x)
        try isOneStep(c, id, "S 2") { try c.key("s"); try c.type("2"); try c.enter() }
        try expect(abs((try c.stored(id).points[4].position.x - (try c.stored(id).points[0].position.x)) / (wide[4] - wide[0]) - 2) < 1e-9, "S 2 doubles the width")
        try isOneStep(c, id, "R 90") { try c.key("r"); try c.type("90"); try c.enter() }
        let still = try c.stored(id)
        try c.key("g"); try c.type("3"); try c.escape()
        try expect(try c.stored(id) == still && !state.hasActivePreview, "Escape cancels G")
        for _ in 0..<3 { state.performUndo() }

        // Soft Select, snapping and pivots.
        try c.gesture([try c.item(2)])
        state.toggleProportionalEditing()
        state.proportionalRadius = 3
        let hard = try c.stored(id)
        try isOneStep(c, id, "a soft move") { try c.key("g"); try c.key("y"); try c.type("0.4"); try c.enter() }
        let soft = try c.stored(id), side = soft.points[1].position.y - hard.points[1].position.y
        try expect(side > 0.001 && side < 0.399, "Soft Select takes neighbours along")
        state.toggleProportionalEditing()
        state.selection.cursor3D == .zero ? () : state.updateSelection { $0.cursor3D = .zero }
        state.pivotMode = .cursor3D
        try expect(state.computeCurrentPivotWorld() == state.selection.cursor3D, "the pivot can be the 3D cursor")
        state.pivotMode = .median

        // Undo that changes the number of points must not leave old indices behind.
        try c.gesture([try c.item(4)])
        try isOneStep(c, id, "an extrusion") { try c.key("e"); try c.key("x"); try c.type("0.5"); try c.enter() }
        try expect(tool.selection(in: state).points == [5], "redo keeps the new end selected")
        state.performUndo()
        try expect(tool.selection(in: state).isEmpty && state.computeCurrentPivotWorld() == nil, "undo drops indices of points that are gone")
        try c.gesture([try c.item(4)])
        let five = try c.stored(id)
        try c.key("e"); try c.type("1"); try c.escape()
        try expect(try c.stored(id) == five && tool.selection(in: state).points == [4], "Escape cancels an extrusion")
        try c.key("e"); try c.enter()
        try expect(try c.stored(id) == five && !state.hasActivePreview, "an extrusion that has not moved adds nothing")
    }

    private static func sizes(_ c: Canvas, _ id: ObjectID) throws {
        let state = c.state
        state.setActiveGizmoTool(.select)
        try c.gesture([try c.item(1)])
        try c.gesture([try c.item(2)], flags: .shift)
        var ring = try c.ring()
        let edge = ring.center + SIMD2(ring.size, 0), before = try c.stored(id)
        try isOneStep(c, id, "the ring's edge") { try c.gesture([point(edge), offset(point(edge), 20, 0), offset(point(edge), 40, 0)]) }
        let thick = try c.stored(id)
        try expect(abs(thick.points[2].radius / before.points[2].radius - 2) < 0.01 && thick.points[1].radius == thick.points[2].radius && thick.points[0] == before.points[0],
                   "the ring scales every chosen point")
        ring = try c.ring()
        let knob = ring.knob - ring.center
        try isOneStep(c, id, "the ring's knob") {
            try c.gesture([point(ring.knob), point(ring.center + SIMD2(knob.x - knob.y, knob.y + knob.x) * 0.7071), point(ring.center + SIMD2(-knob.y, knob.x))])
        }
        try expect(abs(abs(try c.stored(id).points[1].tilt) - .pi / 2) < 1e-6, "a quarter turn of the knob tilts by 90°")
        try c.gesture([point(try c.ring().knob), offset(point(try c.ring().knob), 30, 30)], stop: false)
        let tilted = try c.stored(id)
        try c.escape()
        try c.send(.leftMouseUp, .zero)
        try expect(try c.stored(id) == tilted && !state.hasActivePreview, "Escape cancels the knob")

        try isOneStep(c, id, "Option-S") { try c.key("s", flags: .option); try c.type("1.5"); try c.enter() }
        try expect(abs(try c.stored(id).points[1].radius / tilted.points[1].radius - 1.5) < 1e-12, "Option-S takes typed factors")
        try isOneStep(c, id, "Control-T") { try c.key("t", flags: .control); try c.type("-30"); try c.enter() }
        try expect(abs(try c.stored(id).points[2].tilt - tilted.points[2].tilt + .pi / 6) < 1e-12, "Control-T takes typed degrees")
        try isOneStep(c, id, "Option-S with the pointer") {
            let middle = try c.ring().center
            try c.send(.mouseMoved, point(middle + SIMD2(80, 0)))
            try c.key("s", flags: .option)
            try c.send(.mouseMoved, point(middle + SIMD2(160, 0)))
            try c.gesture([point(middle + SIMD2(160, 0))])
        }
        let now = try c.stored(id)
        try c.key("s", flags: .option); try c.type("0"); try c.enter()
        try expect(state.hasActivePreview, "a radius of zero is refused and can be corrected")
        try c.escape()
        try expect(try c.stored(id) == now && !state.hasActivePreview, "Escape leaves a refused radius")

        guard let lens = state.canvasLens, let grip = CurveTaperGrip.all(now, world: state.snapshot.worldMatrix(objectID: id), lens: lens).last else { throw CheckFailure(description: "No taper grip") }
        try c.gesture([try c.emptyPlace()])
        let way = simd_normalize(grip.place - grip.center)
        try isOneStep(c, id, "the end taper") { try c.gesture([point(grip.place), point(grip.place + way * 10), point(grip.place + way * 20)]) }
        try expect(try c.stored(id).taperEnd > now.taperEnd && (try c.stored(id).taperStart) == now.taperStart, "the grip changes its own end")
        for value in [2.5, 0.2] {
            try c.gesture([try c.item(0)])
            state.curve.setRadius(value, editor: state)
            try expect(state.curve.activePoint(in: state)?.radius == value, "exact radius")
        }
        state.curve.setTilt(degrees: 45, editor: state)
        try expect(abs((state.curve.activePoint(in: state)?.tilt ?? 0) - .pi / 4) < 1e-12, "exact tilt")
    }

    private static func editing(_ c: Canvas, _ id: ObjectID) throws {
        let state = c.state, tool = state.curve
        try expect(tool.revise("Thin Tube", editor: state) {
            $0.taperStart = 1
            $0.taperEnd = 1
            $0.bevelRadius = 0.01
        }, "a thin tube without taper")
        let thin = try c.stored(id)
        try expect(!tool.revise("Bad Trim", editor: state) { $0.trimEnd = -1 } && (try c.stored(id)) == thin, "an impossible trim is refused")
        try expect(state.statusBannerMessage?.contains("trim range") == true, "the refusal names the cause: \(state.statusBannerMessage ?? "")")
        try isOneStep(c, id, "a tube wider than its bends") { tool.revise("Thick Tube", editor: state) { $0.bevelRadius = 0.6 } }
        state.performUndo()

        // Straight handles leave sharp corners, the sharpest where a closed curve comes back to its start.
        tool.revise("Tube", editor: state) { $0.bevelRadius = 0.05 }
        state.selectAll()
        state.curve.run("curve.handles.straight", editor: state)
        try isOneStep(c, id, "closing with straight handles") { state.curve.run("curve.toggleClosed", editor: state) }
        try expect(try c.stored(id).cyclic, "a curve with straight handles closes: \(state.statusBannerMessage ?? "")")
        for _ in 0..<3 { state.performUndo() }
        try expect(try c.stored(id) == thin, "back to the thin tube")
        func middle(_ segment: Int) throws -> NSPoint {
            let curve = try c.stored(id), path = CurveSource(points: curve.points, basis: curve.basis, cyclic: curve.cyclic, resolution: 8).path()
            return try c.screen(state.snapshot.worldMatrix(objectID: id).transformPoint(path[segment * 8 + 4]))
        }
        try c.gesture([try c.emptyPlace()])
        let count = try c.stored(id).points.count, spot = try middle(0)
        try isOneStep(c, id, "a double click") { try c.gesture([spot]); try c.gesture([spot], clicks: 2) }
        try expect(try c.stored(id).points.count == count + 1 && tool.selection(in: state).points == [1], "a double click adds a point there")
        try isOneStep(c, id, "Delete") { try c.key("\u{7F}", code: 51) }
        try expect(try c.stored(id).points.count == count && state.snapshot.objects[id] != nil, "Delete removes the point, not the object")
        state.selectAll()
        let all = try c.stored(id)
        try c.key("\u{7F}", code: 51)
        try expect(try c.stored(id) == all && state.snapshot.objects[id] != nil, "deleting every point is refused")
        for kind in CurveHandle.allCases {
            tool.setHandles(kind, editor: state)
            try expect(try c.stored(id).points.allSatisfy { $0.incomingKind == kind && $0.outgoingKind == kind }, "\(kind) handles: \(state.statusBannerMessage ?? "no message"), \(try c.stored(id))")
        }
        tool.setHandles(.smooth, editor: state)
        try isOneStep(c, id, "Reverse") { state.curve.run("curve.reverse", editor: state) }
        tool.select(.init(points: [0, count - 1]), editor: state)
        try isOneStep(c, id, "Join") { state.curve.run("curve.join", editor: state) }
        try expect(try c.stored(id).cyclic, "both ends of one curve close it")
        try c.gesture([try c.item(0)])
        try c.key("e")
        try expect(!state.hasActivePreview, "a closed curve has no end to extrude")
        try isOneStep(c, id, "Open") { state.curve.run("curve.toggleClosed", editor: state) }
        tool.select(.init(points: [2]), editor: state)
        let objects = state.snapshot.objects.count
        try isOneStep(c, id, "Split") { state.curve.run("curve.split", editor: state) }
        try expect(state.snapshot.objects.count == objects + 1, "a split makes a second object")
        guard let part = state.snapshot.objectOrder.last(where: { $0 != id && state.snapshot.curveSource(for: $0) != nil }) else { throw CheckFailure(description: "No second part") }
        state.updateSelection { $0.mode = .object; $0.clearComponentSelection(); $0.selectedObjectIDs = [part, id]; $0.activeObjectID = id }
        try isOneStep(c, id, "joining two curves") { state.curve.run("curve.join", editor: state) }
        try expect(state.snapshot.objects.count == objects && (try c.stored(id).points.count) == count, "joining the parts gives the whole curve again")
        state.updateSelection { $0.selectSingleObject(id) }
        if state.selection.mode != .edit { try c.tab() }
    }

    /// Every command that edits meshes must leave a curve and its tube alone.
    private static func meshCommands(_ c: Canvas, _ id: ObjectID) throws {
        let state = c.state, tool = state.curve
        try expect(tool.owns(state), "still editing the curve")
        let start = try c.stored(id), key = state.snapshot.objects[id]!.kind.meshData!.meshID, tube = state.snapshot.meshes[key]!.contentHashHex
        func same(_ what: String) throws {
            if state.modalSession != nil || state.hasActivePreview { state.cancelModalSession() }
            try expect(try c.stored(id) == start && state.committedSnapshot.meshes[key]?.contentHashHex == tube, "\(what) leaves the curve alone")
            try expect(state.selection.mode == .edit && state.selection.totalComponentCount == 0, "\(what) selects nothing on the tube")
        }
        for chosen in [CurveSelection(), .init(points: [1])] {
            var tried = 0
            for command in state.preferences.commandRegistry.allCommands where command.scope == .editMode || command.id.hasPrefix("model.") || command.id.hasPrefix("select.") {
                // Quad Draw is a tool of its own that leaves Edit mode.
                if command.id == "model.quadDraw" || CurveTool.commands.contains(command.id) { continue }
                tool.select(chosen, editor: state)
                state.executeCommand(id: command.id)
                try same(command.id)
                tried += 1
            }
            try expect(tried > 25, "the edit commands were tried")
            let direct: [(String, () -> Void)] = [
                ("Inset", { state.beginInsetPreview() }), ("Bevel", { state.beginBevelPreview() }), ("Knife", { state.beginKnifePreview() }),
                ("Loop Cut", { state.beginLoopCutPreview() }), ("Edge Slide", { state.beginEdgeSlidePreview() }), ("Vertex Slide", { state.beginVertexSlidePreview() }),
                ("Grid Fill", { state.showGridFill() }), ("Poke", { state.pokeSelectedFaces() }), ("Fatten", { state.shrinkFattenSelectedVertices() }),
                ("Smooth", { state.smoothSelectedVertices() }), ("To Sphere", { state.toSphereSelectedVertices() }), ("Symmetrize", { state.symmetrizeActiveMesh() }),
                ("Subdivide", { state.subdivideSelectedFaces() }), ("Spin", { state.spinSelectedFaces() }), ("Separate", { state.separateSelectedFaces() }),
                ("Triangulate", { state.triangulateActiveForSculpt() }), ("Crease", { state.creaseSelectedEdges(true) }), ("Seam", { state.markSelectedEdgesSeam(true) }),
                ("Unwrap", { state.unwrapUVLSCM() }), ("Box UV", { state.projectUVBox() }), ("Smart UV", { state.smartUnwrapActiveMesh() }),
                ("Repair", { state.autoRepairActiveMesh() }), ("Edge Loop", { state.selectEdgeLoop(startEdgeID: 1, additive: false) }),
                ("Edge Ring", { state.selectEdgeRing(startEdgeID: 1) }), ("Grow", { state.growOrShrinkSelection(grow: true) }),
                ("Connected", { state.selectConnectedComponents() }), ("Edges", { state.setComponentDomain(.edge) })]
            for (name, run) in direct { tool.select(chosen, editor: state); run(); try same(name) }
            for mesh in state.preferences.commandRegistry.allCommands.isEmpty ? [] : ["i", "m", "1", "2", "3"] { tool.select(chosen, editor: state); try c.key(mesh); try same("key \(mesh)") }
            for mesh in ["b", "r"] { tool.select(chosen, editor: state); try c.key(mesh, flags: .command); try same("Command-\(mesh)") }
        }
    }

    private static func drawing(_ c: Canvas) throws {
        let state = c.state, tool = state.curve
        func curves() -> [ObjectID] { state.snapshot.objectOrder.filter { state.snapshot.curveSource(for: $0) != nil } }
        if state.selection.mode == .edit { try c.tab() }
        state.updateSelection { $0.selectedObjectIDs = []; $0.activeObjectID = nil }
        tool.draw.settings.plane = .view
        let count = curves().count, steps = state.history.undoCount
        state.curve.run("curve.draw", editor: state)
        let spots = [NSPoint(x: 500, y: 300), NSPoint(x: 700, y: 250), NSPoint(x: 800, y: 450), NSPoint(x: 600, y: 500)]
        try c.gesture([spots[0]])
        try c.gesture([spots[1], offset(spots[1], 40, 10)])
        try c.gesture([spots[2]])
        try expect(tool.draw.pointCount == 3 && state.history.undoCount == steps, "drawing stores nothing yet")
        state.performUndo()
        try expect(tool.draw.pointCount == 2 && state.history.undoCount == steps, "undo takes back a drawn point first")
        try c.gesture([spots[2]])
        try c.enter()
        guard let made = curves().first(where: { $0 == state.selection.activeObjectID }) else { throw CheckFailure(description: "No drawn curve") }
        try expect(curves().count == count + 1 && state.history.undoCount == steps + 1 && !tool.draw.isActive, "Return stores one curve in one step")
        try expect(tool.owns(state) && (try c.stored(made).points.count) == 3, "the drawn points can be edited at once")
        for (i, spot) in spots.prefix(3).enumerated() { try expect(hypot(try c.item(i).x - spot.x, try c.item(i).y - spot.y) < 0.5, "point \(i) is where it was clicked") }

        // Continue the end, then close on the start.
        tool.select(.init(points: [2]), editor: state)
        try isOneStep(c, made, "continuing a curve") {
            state.curve.run("curve.draw", editor: state)
            try expect(tool.draw.continued?.end == true, "the chosen end is continued")
            try c.gesture([spots[3]])
            try c.gesture([try c.item(0)])
        }
        try expect(try c.stored(made).cyclic && (try c.stored(made).points.count) == 4, "clicking the other end closes the curve")
        try expect(curves().count == count + 1, "continuing makes no new object")

        // Escape, and freehand strokes one after the other.
        try c.tab()
        state.updateSelection { $0.selectedObjectIDs = []; $0.activeObjectID = nil }
        let before = state.history.undoCount
        state.curve.run("curve.draw", editor: state)
        try c.gesture([spots[0]]); try c.gesture([spots[1]])
        try c.escape()
        try expect(!tool.draw.isActive && state.history.undoCount == before, "Escape leaves nothing behind")
        tool.draw.settings.mode = .freehand
        state.curve.run("curve.draw", editor: state)
        let line = (0...60).map { NSPoint(x: 450 + Double($0) * 5, y: 380 + sin(Double($0) / 8) * 60) }
        try c.gesture(line)
        try expect(tool.draw.isActive && state.history.undoCount == before + 1, "a stroke is a curve at once, and drawing goes on")
        try c.gesture(Array(line.prefix(20)), stop: false)
        try c.escape()
        try c.send(.leftMouseUp, line[19])
        try expect(tool.draw.isActive && state.history.undoCount == before + 1, "Escape drops the stroke in hand")
        try c.escape()
        try expect(!tool.draw.isActive, "Escape again stops drawing")

        // On the surface of something else, with an offset.
        tool.draw.settings = .init()
        tool.draw.settings.offset = 0.1
        guard state.commit(.addPrimitive(kind: .cube(), materialID: nil)), let cube = state.selection.activeObjectID else { throw CheckFailure(description: "No cube") }
        state.alignCamera(to: .front)
        state.frameSelection()
        state.curve.run("curve.draw", editor: state)
        c.view.renderer.treatCurrentFrameAsDisplayed()
        let middle = try c.screen(state.evaluatedBounds([cube]).center), front = state.evaluatedBounds([cube]).max.z
        try c.gesture([middle]); try c.gesture([offset(middle, 40, 20)])
        try expect(tool.draw.drawing?.points.allSatisfy { abs($0.position.z - front - 0.1) < 1e-6 } == true, "points lie above the surface")
        try c.escape()
        tool.draw.settings = .init()
    }

    /// Whatever uses the curve follows during the drag, and comes back with Escape.
    private static func users(_ c: Canvas) throws {
        let state = c.state, id = try c.place(wave(5)), root = state.snapshot.rootCollectionID
        func ball(_ name: String, _ modifiers: [ModifierSpec], _ constraints: [ObjectConstraint] = []) throws -> (SceneObject, MeshHandle) {
            let mesh = try MeshHandle.uvSphere(radius: 0.2, segments: 16, rings: 12)
            return (SceneObject(name: name, collectionID: root, kind: .mesh(MeshObjectData(meshID: mesh.meshID, modifiers: modifiers)), constraints: constraints), mesh)
        }
        let bent = try ball("Bent", [ModifierSpec(kind: .surface(.curve(.init(target: id))))])
        let row = try ball("Row", [ModifierSpec(kind: .surface(.curveArray(.init(target: id, count: 4))))])
        let rider = try ball("Rider", [], [ObjectConstraint(kind: .followCurve(targetObjectID: id, speed: 0, phase: 0.3, alignToTangent: true))])
        var pipe = CurveSource(points: [CurvePoint([0, 2, 0]), CurvePoint([0, 2, 9]), CurvePoint([9, 2, 9])])
        pipe.profile = try state.snapshot.linkedProfile(from: id, tubeRadius: pipe.bevelRadius)
        let rail = SceneObject(name: "Rail", collectionID: root, kind: .mesh(MeshObjectData(meshID: MeshID())))
        try expect(state.commit(.batch(commands: [bent, row, rider].map { .addObject(object: $0.0, mesh: $0.1) }
            + [.addGeometry(object: rail, source: .curve(pipe)), .selectObjects(ids: [id])], label: "Set Up")), "things that use the curve: \(state.statusBannerMessage ?? "")")
        func shape(_ user: ObjectID) -> String {
            guard let packet = state.currentPacket else { return "" }
            let mine = packet.instances.filter { $0.objectID == user }
            return mine.map { "\(packet.meshes[$0.contentKey]?.meshHandle.contentHashHex ?? "")\($0.worldMatrix)" }.joined()
        }
        let all = [bent.0.id, row.0.id, rider.0.id, rail.id], before = all.map(shape)
        try expect(!before.contains(""), "every user is drawn")
        try c.tab()
        state.setActiveGizmoTool(.select)
        let p = try c.item(1)
        try c.gesture([p, offset(p, 0, 40)], stop: false)
        for (user, old) in zip(all, before) { try expect(shape(user) != old, "\(state.snapshot.objects[user]?.name ?? "") follows during the drag") }
        try c.escape()
        try c.send(.leftMouseUp, p)
        try expect(all.map(shape) == before, "Escape brings every user back")

        // A locked pipe cannot follow. It keeps its last good shape and is named.
        guard let key = state.snapshot.objects[rail.id]?.kind.meshData?.meshID, let old = state.snapshot.meshes[key]?.contentHashHex else { throw CheckFailure(description: "No rail") }
        try expect(state.commit(.setLocked(objectIDs: [rail.id], locked: true)), "locking the pipe")
        state.selectAll()
        try c.key("s"); try c.type("2")
        try expect(state.hasActivePreview && state.snapshot.meshes[key]?.contentHashHex == old, "a user that cannot follow keeps its shape")
        try expect(state.statusBannerMessage?.contains("Rail") == true, "the user that cannot follow is named: \(state.statusBannerMessage ?? "nothing")")
        try c.escape()
    }

    /// Lattice points use the same pointer, gizmo and keys, in Object mode.
    private static func lattice(_ c: Canvas) throws {
        let state = c.state, tool = state.lattice
        if state.selection.mode == .edit { try c.tab() }
        guard state.commit(.addPrimitive(kind: .cube(), materialID: nil)), let id = state.selection.activeObjectID,
              let mesh = state.snapshot.objects[id]?.kind.meshData.flatMap({ state.snapshot.meshes[$0.meshID] }) else { throw CheckFailure(description: "No cube") }
        let fit = try LatticeSource.fitting(mesh, resolutionU: 3, resolutionV: 2, resolutionW: 2)
        let spec = ModifierSpec(kind: .surface(.lattice(.init(source: fit.lattice, transform: fit.transform))))
        try expect(state.commit(.addModifier(objectID: id, modifier: spec)), "a lattice")
        func stored() -> LatticeSource? {
            guard case .surface(.lattice(let settings)) = state.committedSnapshot.objects[id]?.kind.meshData?.modifiers.first?.kind else { return nil }
            return settings.source
        }
        state.alignCamera(to: .front)
        state.frameSelection()
        tool.start(spec.id, of: id, editor: state)
        try expect(tool.owns(state) && state.pointTool === tool, "the row opens the lattice")
        state.setActiveGizmoTool(.select)
        let world = state.snapshot.worldMatrix(objectID: id), corner = 6 // The front layer, lower left.
        func at(_ i: Int) throws -> NSPoint { try c.screen(world.transformPoint(fit.transform.matrix.transformPoint(stored()?.place(at: i) ?? .zero))) }
        let p = try at(corner), start = stored(), steps = state.history.undoCount
        /// The deformed cube that the canvas draws, not the control points.
        func drawn() -> [SIMD3<Double>] {
            state.currentPacket.flatMap { packet in packet.instances.first { $0.objectID == id }.flatMap { packet.meshes[$0.contentKey]?.meshHandle.vertices.map(\.position) } }?
                .map { SIMD3($0.x, $0.y, $0.z) } ?? []
        }
        let rest = drawn()
        func farthest() -> Double { zip(drawn(), rest).map { simd_distance($0, $1) }.max() ?? 0 }
        func reach() -> Double { state.snapshot.objects[id]?.kind.meshData?.modifiers.first.flatMap { modifier in
            guard case .surface(.lattice(let settings)) = modifier.kind else { return nil }
            return simd_length(settings.transform.matrix.transformDirection(settings.source.offsets[corner]))
        } ?? 0 }
        try c.gesture([p, offset(p, -20, 0), offset(p, -40, 0)], stop: false)
        try expect(state.hasActivePreview && stored() == start, "a lattice drag is shown first")
        try expect(rest.count == 8 && reach() > 0.01 && abs(farthest() / reach() - 125.0 / 216.0) < 1e-6,
                   "the drawn cube follows during the drag: \(farthest()) of \(reach())")
        try expect(tool.activePoint(in: state) == corner, "the inspector shows the point under the pointer")
        try c.escape()
        try c.send(.leftMouseUp, p)
        try expect(stored() == start && tool.owns(state) && state.history.undoCount == steps, "Escape restores the lattice and stays in it")
        try expect(farthest() < 1e-12, "Escape restores the drawn cube")
        try c.gesture([p, offset(p, -20, 0), offset(p, -40, 0)])
        try expect(state.history.undoCount == steps + 1 && stored()?.offsets.filter { $0 != .zero }.count == 1, "one point, one step")
        try expect(reach() > 0.01 && abs(farthest() / reach() - 125.0 / 216.0) < 1e-6, "the drawn cube stays deformed")
        tool.choose(2, editor: state)
        try expect(tool.points(in: state) == [2] && tool.chosenPlaces(state).active != nil, "the inspector chooses the point on the canvas")
        state.selectAll()
        try expect(tool.points(in: state).count == 12, "Select All takes every lattice point")
        try c.key("s"); try c.type("2"); try c.enter()
        try expect(state.history.undoCount == steps + 2, "S 2 is one step")
        state.performUndo(); state.performUndo()
        try expect(stored() == start, "undo gives the lattice back")
        try c.gesture([try at(corner)])
        try c.key("g"); try c.key("y"); try c.type("0.5"); try c.enter()
        state.deleteSelection()
        try expect(stored() == start && state.snapshot.objects[id] != nil, "Delete resets points and keeps the object")
        try c.escape()
        try expect(!tool.owns(state) && state.pointTool == nil, "Escape closes the lattice")
    }

    /// Whole drag steps through the canvas: event, gizmo, curve, document, scene and overlay.
    private static func speed(_ controller: StudioWindowController) async throws {
        let c = try await Canvas(controller), state = c.state
        func ms(_ v: Double) -> String { String(format: "%.2f", v) }
        func sorted(_ v: [Double]) -> String { let s = v.sorted(); return "median \(ms(s[s.count / 2])), p95 \(ms(s[s.count * 95 / 100])), max \(ms(s[s.count - 1]))" }
        func cpu() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6 }
        /// Times whole steps: the pointer event, the curve, its followers, the scene and the overlay.
        func time(_ name: String, _ heavy: ObjectID, step: (Int) throws -> Void, release: () throws -> Void) async throws {
            var wall = [Double](), work = [Double]()
            for i in 1...220 {
                let start = CACurrentMediaTime(), busy = cpu()
                try step(i)
                c.view.syncRendererFromState()
                work.append(cpu() - busy)
                wall.append((CACurrentMediaTime() - start) * 1000)
                if i % 20 == 0 { try await Task.sleep(for: .milliseconds(5)) }
            }
            func vertices(_ scene: DocumentSnapshot) -> Int { scene.objects[heavy]?.kind.meshData.flatMap { scene.meshes[$0.meshID]?.vertexCount } ?? 0 }
            let shown = vertices(state.snapshot), start = CACurrentMediaTime()
            try release()
            let end = (CACurrentMediaTime() - start) * 1000
            print("CURVE-SPEED \(name): \(vertices(state.committedSnapshot)) vertices, \(shown) shown at the end, CPU ms \(sorted(Array(work.dropFirst(20)))), first \(work.prefix(4).map(ms)), wall ms \(sorted(Array(wall.dropFirst(20)))), release \(ms(end)) ms")
            fflush(stdout)
        }
        func dragPoint(_ name: String, _ index: Int, _ heavy: ObjectID, soft: Bool = false) async throws {
            if state.selection.mode != .edit { try c.tab() }
            if state.proportionalEditingEnabled != soft { state.toggleProportionalEditing() }
            state.proportionalRadius = 3
            state.curve.select(.init(points: [index]), editor: state)
            state.setActiveGizmoTool(.translate)
            let x = try c.grip(.yAxis)
            try c.gesture([x], stop: false)
            try await time(name, heavy, step: { try c.send(.leftMouseDragged, offset(x, 0, sin(Double($0) / 12) * 40 + 41)) },
                           release: { try c.send(.leftMouseUp, offset(x, 0, 41)) })
            try expect(!state.hasActivePreview, "the drag is stored: \(state.statusBannerMessage ?? "")")
            if state.proportionalEditingEnabled { state.toggleProportionalEditing() }
        }
        // Points far enough apart that moving one does not fold the tube.
        var slender = wave(200, width: 10)
        slender.bevelRadius = 0.005
        slender.profileSides = 12
        slender.resolution = 12
        let thin = try c.place(slender)
        try await dragPoint("200 points x12, 12 sides, thin, one point", 100, thin)
        try await dragPoint("200 points x12, 12 sides, thin, soft select", 100, thin, soft: true)
        try c.tab()
        // The same tube as wide as the points are apart, which folds as soon as one point moves.
        for count in [200, 400, 800] {
            var curve = wave(count, width: 10)
            curve.profileSides = 12
            curve.resolution = 12
            let id = try c.place(curve)
            try await dragPoint("\(count) points x12, 12 sides, one point", count / 2, id)
            try await dragPoint("\(count) points x12, 12 sides, soft select", count / 2, id, soft: true)
            try c.tab()
        }

        // Wider than every bend.
        var folded = CurveSource(points: (0..<200).map { CurvePoint([Double($0) * 0.05 - 5, $0 % 2 == 0 ? 0.1 : -0.1, 0]) }, basis: .bezier, bevelRadius: 0.1)
        folded.profileSides = 12
        folded.resolution = 12
        let zigzag = try c.place(try folded.applying(.handles(.smooth), to: .all(of: folded)).0)
        try await dragPoint("folding at 200 bends", 100, zigzag)
        try c.tab()

        // The slider of the inspector, on the same tube.
        try await time("folding at 200 bends, thickness slider", zigzag, step: { i in
            state.curves.revise("Change Thickness", moving: true, state) { $0.bevelRadius = 0.1 + Double(i % 50) * 0.001 }
        }, release: { state.curves.endDrag(state) })
        try expect(try c.stored(zigzag).resolution == 12, "the slider stores full detail")

        // A long tube follows the profile that is edited.
        var outline = CurveSource(points: (0..<8).map { CurvePoint([cos(Double($0) * .pi / 4) * 0.5, sin(Double($0) * .pi / 4) * 0.5, 0]) },
                                  basis: .bezier, cyclic: true, resolution: 12, bevelRadius: 0.02)
        outline = try outline.applying(.handles(.smooth), to: .all(of: outline)).0
        let shape = try c.place(outline)
        var pipe = wave(200, width: 10)
        pipe.resolution = 4
        pipe.profile = try state.snapshot.linkedProfile(from: shape, tubeRadius: 0.05)
        let long = SceneObject(name: "Long", collectionID: state.snapshot.rootCollectionID, transform: Transform(translation: [0, 0, -4]), kind: .mesh(MeshObjectData(meshID: MeshID())))
        try expect(state.commit(.batch(commands: [.addGeometry(object: long, source: .curve(pipe)), .selectObjects(ids: [shape])], label: "Set Up")), "a long tube: \(state.statusBannerMessage ?? "")")
        try await dragPoint("a tube that follows the edited profile", 2, long.id)
    }

    /// Where a press on the canvas really goes, in each way of working.
    private static func mousePath(_ controller: StudioWindowController) async throws {
        let c = try await Canvas(controller), state = c.state
        guard let id = state.snapshot.objectOrder.first(where: { state.snapshot.objects[$0]?.kind.meshData != nil }) else { throw CheckFailure(description: "No mesh") }
        state.updateSelection { $0.selectSingleObject(id) }
        state.alignCamera(to: .front)
        state.frameSelection()
        func report(_ name: String) async throws {
            // Overlays appear with the next layout.
            try await Task.sleep(for: .milliseconds(400))
            guard let content = c.view.window?.contentView else { throw CheckFailure(description: "No window") }
            var missed = 0, others = Set<String>()
            for x in stride(from: 0.1, through: 0.9, by: 0.1) { for y in stride(from: 0.1, through: 0.9, by: 0.1) {
                let p = c.view.convert(NSPoint(x: c.view.bounds.width * x, y: c.view.bounds.height * y), to: nil)
                let hit = content.hitTest(content.superview?.convert(p, from: nil) ?? p)
                if hit !== c.view { missed += 1; others.insert(hit.map { String(String(describing: Swift.type(of: $0)).prefix(60)) } ?? "nothing") }
            } }
            print("MOUSE-PATH \(name): \(81 - missed) of 81 places reach the canvas, others: \(others.sorted())")
        }
        func stroke(_ name: String, began: () -> Bool) throws {
            let middle = NSPoint(x: c.view.bounds.width / 2, y: c.view.bounds.height / 2)
            try c.send(.mouseMoved, middle)
            try c.send(.leftMouseDown, middle)
            let down = began()
            try c.send(.leftMouseDragged, offset(middle, 20, 5))
            try c.send(.leftMouseDragged, offset(middle, 40, 10))
            let held = began()
            try c.send(.leftMouseUp, offset(middle, 40, 10))
            print("MOUSE-PATH \(name): press \(down), drag \(held), after \(began()), message: \(state.statusBannerMessage ?? "none")")
        }
        print("MOUSE-PATH app active \(NSApp.isActive), key window \(NSApp.keyWindow === c.view.window), first responder \(c.view.window?.firstResponder === c.view)")
        try await report("object")
        state.setInteractionMode(.edit)
        try await report("edit")
        state.setInteractionMode(.sculpt)
        try await report("sculpt")
        try stroke("sculpt cube") { state.sculptStroke != nil }
        state.triangulateActiveForSculpt()
        try await report("sculpt triangulated")
        let before = state.history.undoCount
        try stroke("sculpt triangulated") { state.sculptStroke != nil }
        print("MOUSE-PATH sculpt steps: \(state.history.undoCount - before)")
        state.setInteractionMode(.object)
        state.setWorkspace(.uvMaterials)
        state.setTexturePaintMode(true)
        try await Task.sleep(for: .seconds(2))
        try await report("paint")
        try stroke("paint") { state.activePaintStroke != nil }
        state.setTexturePaintMode(false)
        state.setWorkspace(.model)
        state.curve.startDrawing(editor: state)
        try await report("draw curve")
        try stroke("draw curve") { state.curve.draw.isHolding }
        state.curve.draw.stop(editor: state)

        // Without help: the canvas must have learned by itself that the newest frame is on screen.
        var real = c
        real.waitsForFrames = true
        func shown(_ name: String) async throws -> Bool {
            let start = CACurrentMediaTime()
            while CACurrentMediaTime() - start < 3 {
                if c.view.renderer.selectableContext() != nil { return true }
                c.view.renderer.requestRedraw()
                try await Task.sleep(for: .milliseconds(20))
            }
            print("MOUSE-PATH \(name): macOS reported no frame, not checked")
            return false
        }
        let curve = try c.place(wave(5))
        if state.selection.mode != .edit { try c.tab() }
        state.setActiveGizmoTool(.select)
        if try await shown("curve point") {
            let p = try c.item(1), before = try c.stored(curve), timed = c.view.renderer.lastPresentation?.presentedTime
            try real.gesture([p, offset(p, 0, 20), offset(p, 0, 40)])
            try expect(try c.stored(curve).points[1] != before.points[1], "a real press moves a curve point")
            print("MOUSE-PATH curve point: moved, last frame time \(timed.map { "\($0)" } ?? "none")")
        }
        try c.tab()
        guard state.commit(.addPrimitive(kind: .cube(), materialID: nil)), let cube = state.selection.activeObjectID,
              let mesh = state.snapshot.objects[cube]?.kind.meshData.flatMap({ state.snapshot.meshes[$0.meshID] }) else { throw CheckFailure(description: "No cube") }
        let fit = try LatticeSource.fitting(mesh), spec = ModifierSpec(kind: .surface(.lattice(.init(source: fit.lattice, transform: fit.transform))))
        try expect(state.commit(.addModifier(objectID: cube, modifier: spec)), "a lattice")
        state.lattice.start(spec.id, of: cube, editor: state)
        if try await shown("lattice point") {
            let world = state.snapshot.worldMatrix(objectID: cube) * fit.transform.matrix, steps = state.history.undoCount
            let p = try c.screen(world.transformPoint(fit.lattice.restPoint(at: 7) ?? .zero))
            try real.gesture([p, offset(p, 0, 20), offset(p, 0, 40)])
            try expect(state.history.undoCount == steps + 1 && state.lattice.activePoint(in: state) == 7, "a real press moves a lattice point")
            print("MOUSE-PATH lattice point: moved")
        }
        fflush(stdout)
    }

    static let curveTools: [InterfacePicture] = [
        InterfacePicture("curve-mouse") { try await mousePath($0) },
        InterfacePicture("curve-check") { try await check($0) },
        InterfacePicture("curve-speed") { try await speed($0) }
    ] + [false, true].flatMap { light -> [InterfacePicture] in
        let suffix = light ? "-light" : "", look: StudioAppearance = light ? .light : .dark
        return [
            InterfacePicture("curve-edit" + suffix, appearance: look) { controller in
                let c = try await Canvas(controller)
                _ = try c.place(wave(5))
                try c.tab()
                c.state.setActiveGizmoTool(.select)
                c.state.curve.select(.init(points: [1, 2], active: 2), editor: c.state)
            },
            InterfacePicture("curve-draw" + suffix, appearance: look) { controller in
                let c = try await Canvas(controller)
                c.state.alignCamera(to: .front)
                c.state.curve.draw.settings.plane = .view
                c.state.curve.startDrawing(editor: c.state)
                try c.gesture([NSPoint(x: 350, y: 350)])
                try c.gesture([NSPoint(x: 550, y: 200), NSPoint(x: 640, y: 210)])
                try c.gesture([NSPoint(x: 750, y: 400), NSPoint(x: 760, y: 480)])
                try c.send(.mouseMoved, NSPoint(x: 850, y: 300))
            },
            InterfacePicture("curve-lattice" + suffix, appearance: look) { controller in
                let c = try await Canvas(controller), state = c.state
                guard let id = state.snapshot.objectOrder.first(where: { state.snapshot.objects[$0]?.kind.meshData != nil }),
                      let mesh = state.snapshot.objects[id]?.kind.meshData.flatMap({ state.snapshot.meshes[$0.meshID] }) else { throw CheckFailure(description: "No mesh") }
                let fit = try LatticeSource.fitting(mesh, resolutionU: 3, resolutionV: 3, resolutionW: 3)
                let spec = ModifierSpec(kind: .surface(.lattice(.init(source: fit.lattice, transform: fit.transform))))
                guard state.commit(.addModifier(objectID: id, modifier: spec)) else { throw CheckFailure(description: "No lattice") }
                state.lattice.start(spec.id, of: id, editor: state)
                state.setActiveGizmoTool(.translate)
                state.frameSelection()
                let p = try c.screen(state.snapshot.worldMatrix(objectID: id).transformPoint(fit.transform.matrix.transformPoint(fit.lattice.place(at: 26) ?? .zero)))
                // The upper right corner in front. A corner behind would stay hidden.
                try c.gesture([p, offset(p, 30, -30), offset(p, 60, -90)])
            }
        ]
    }
}
#endif
