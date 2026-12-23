#if DEBUG
import AppKit
import SwiftUI
import PolyCore
import PolyEvaluation
import PolyMetal
import simd

/// Interface pictures of the UV canvas. "uv-check" also drives the real canvas with made-up events, so it needs no pointer,
/// focus or visible window. A failed check ends the run with an error.
@MainActor
extension InterfacePicture {
    static let uvPictures: [InterfacePicture] = [
        uv("uv-pieces") { editor, _ in
            editor.uv.pickMode = .island
            pickUV(editor, pieces: 2)
            editor.setActiveGizmoTool(.translate)
        },
        uv("uv-edges-light", appearance: .light) { editor, _ in
            editor.uv.pickMode = .edge
            editor.uvOptions.showCheckerboard = false
            pickUV(editor, border: 12)
            editor.setActiveGizmoTool(.rotate)
        },
        uv("uv-stretch") { editor, _ in
            editor.uv.stretch = .angle
            editor.uv.usesBrush = true
        },
        uv("uv-stretch-light", appearance: .light) { editor, _ in editor.uv.stretch = .area; editor.uv.unfoldsLive = true },
        uv("uv-snap") { editor, _ in
            editor.snapSettings.enabled = true
            editor.uv.snapTarget = .grid
            editor.uv.isDrawingBox = true
            showWindow(UVSnapPanel(editor: editor), NSRect(x: 0, y: 500, width: 300, height: 190), editor)
        },
        uv("uv-panel") { showUVPanels($0, $1) },
        uv("uv-panel-light", appearance: .light) { showUVPanels($0, $1) },
        InterfacePicture("uv-paint-question", size: NSSize(width: 1440, height: 960), settle: 800, stage: .uvMaterials, surface: .unwrap) { try await checkPaintQuestion($0) },
        InterfacePicture("uv-check", size: NSSize(width: 1440, height: 960), settle: 800, stage: .uvMaterials, surface: .unwrap) { try await checkUVs($0) },
        InterfacePicture("uv-time", size: NSSize(width: 1440, height: 960), settle: 800, stage: .uvMaterials, surface: .unwrap) { try await checkUVs($0, timesOnly: true) }
    ]

    private static func uv(_ name: String, appearance: StudioAppearance = .dark,
                           prepare: @escaping @MainActor (DocumentEditorState, StudioWindowController) -> Void) -> InterfacePicture {
        InterfacePicture(name, example: "SculptedVaseStudio", size: NSSize(width: 1440, height: 960), appearance: appearance, settle: 4000,
                         stage: .uvMaterials, surface: .unwrap) { controller in
            let state = controller.macPolyDocument.editorState
            if let vase = state.snapshot.objects.values.first(where: { $0.name == "ArtisanVase" }) {
                state.updateSelection { $0.selectSingleObject(vase.id) }
            }
            state.uv.sync(state)
            prepare(state, controller)
        }
    }

    /// Selects the largest pieces, or points along the outline of the map.
    private static func pickUV(_ editor: DocumentEditorState, pieces: Int = 0, border: Int = 0) {
        guard let layout = editor.uv.layout else { return }
        var picked = MeshComponentSelection()
        if pieces > 0 {
            let sizes = Dictionary(grouping: layout.facePieces, by: { $0 }).mapValues(\.count)
            let chosen = Set(sizes.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(pieces).map(\.key))
            for (index, face) in layout.mesh.faces.enumerated() where chosen.contains(layout.facePieces[index]) { picked.faces.insert(face.id) }
            picked.corners = UVSelection.corners(of: picked.faces, on: layout.mesh)
        } else {
            var marks = [Bool](repeating: false, count: layout.points.count)
            for line in layout.lines.filter(\.border).prefix(border) { marks[Int(line.a)] = true; marks[Int(line.b)] = true }
            picked.corners = layout.cornerIDs(marks)
        }
        editor.updateSelection { $0.selectUV(picked, on: layout.mesh, additive: false) }
    }

    /// The panel with every section open, and the snapping choices, in windows of their own.
    private static func showUVPanels(_ editor: DocumentEditorState, _ controller: StudioWindowController) {
        editor.uv.pickMode = .island
        pickUV(editor, pieces: 3)
        showWindow(VStack(alignment: .leading, spacing: 10) { UVPiecePanel(editor: editor, isOpen: true) }, NSRect(x: 0, y: 60, width: 262, height: 800), editor)
    }

    private static func showWindow(_ view: some View, _ frame: NSRect, _ editor: DocumentEditorState) {
        let colors = editor.preferences.appearance.palette(scheme: editor.preferences.appearance == .light ? .light : .dark)
        do {
            let window = NSWindow(contentRect: frame.offsetBy(dx: InterfaceSnapshots.origin.x, dy: InterfaceSnapshots.origin.y), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: editor.preferences.appearance == .light ? .aqua : .darkAqua)
            let host = NSHostingView(rootView: view.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(colors.sidebar).environment(\.studioColors, colors).tint(colors.accent))
            host.sizingOptions = []
            window.contentView = host
            window.setContentSize(frame.size)
            window.orderFront(nil)
        }
    }

    // MARK: - Driving the canvas

    private static func check(_ condition: Bool, _ what: String) throws {
        guard condition else { throw CheckFailure(description: "Check failed: \(what)") }
    }

    /// The first change of a painted map asks, whatever makes it. After a yes nothing asks again.
    private static func checkPaintQuestion(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState, tool = state.uv
        guard let object = state.activeObject, let id = object.kind.meshData?.meshID else { throw CheckFailure(description: "No object") }
        let coat = MaterialResource(name: "Coat")
        try check(state.commit(.createMaterial(material: coat)) && state.commit(.assignMaterial(objectID: object.id, slotIndex: 0, materialID: coat.id)), "the object has a material")
        func mesh() -> MeshHandle { state.committedSnapshot.meshes[id]! }
        func done() async throws { for _ in 0..<200 where tool.isWorking || tool.isEditing { try await Task.sleep(for: .milliseconds(20)) } }
        func drag() -> Bool {
            guard tool.begin(.move, at: .zero, editor: state) else { return false }
            tool.update(to: SIMD2(0.1, 0.05), pointsPerUnit: 400, editor: state)
            tool.finish(state)
            return true
        }
        state.updateSelection { picked in
            var faces = MeshComponentSelection()
            faces.corners = Set(mesh().corners.map(\.id))
            picked.selectUV(faces, on: mesh(), additive: false)
        }
        try check(drag() && state.openPaintMoveQuestion == nil, "a map without paint does not ask")
        try await done()

        let target = try PaintTarget(objectID: object.id, slot: 0, in: state.committedSnapshot, size: 256), compositor = PaintCompositor(images: target.images)
        let layer = PaintLayer(name: "Base")
        let stack = try target.stack.applying(.add(layer)).filling(.object, layer: layer.id, values: .init(color: [1, 0, 0]),
                                                                   surface: target.surface(in: state.committedSnapshot), slot: 0, compositor: compositor)
        try check(state.commit(target.command("Paint", to: stack, compositor: compositor)), "the material is painted")
        tool.sync(state)
        let before = mesh()
        try check(!drag() && state.openPaintMoveQuestion != nil && mesh() === before, "a drag asks first")
        state.answerPaintMove(false)
        try check(state.openPaintMoveQuestion == nil && mesh() === before, "Cancel changes nothing")
        state.projectUVBox()
        try check(state.openPaintMoveQuestion != nil && mesh() === before, "a projection asks too")
        state.answerPaintMove(false)
        tool.run(.turnToLongestEdge, editor: state)
        try check(state.openPaintMoveQuestion != nil && !tool.isWorking, "and so does a command")
        state.setUVPins(pinned: true)
        try check(mesh() !== before, "pins move no paint and need no answer")
        tool.run(.transform(move: [0.2, 0], radians: 0, scale: .one, pivot: nil), editor: state)
        let pinned = mesh()
        state.answerPaintMove(true)
        try await done()
        try check(mesh() !== pinned, "a yes does what was asked")
        for _ in 0..<3 {
            let last = mesh()
            try check(drag() && state.openPaintMoveQuestion == nil, "later drags do not ask")
            try await done()
            try check(mesh() !== last, "and change the map")
        }
        // Shown in the picture, for a second painted object.
        try check(state.commit(.duplicateObjects(objectIDs: [object.id], linked: false, offset: SIMD3(3, 0, 0))), "a copy")
        state.projectUVBox()
        try check(state.openPaintMoveQuestion != nil, "another painted map asks for itself")
    }

    private static func checkUVs(_ controller: StudioWindowController, timesOnly: Bool = false) async throws {
        let state = controller.macPolyDocument.editorState, tool = state.uv
        func find(_ view: NSView) -> UVCanvasNSView? { (view as? UVCanvasNSView) ?? view.subviews.lazy.compactMap(find).first }
        guard let window = controller.window, let view = window.contentView.flatMap(find) else { throw CheckFailure(description: "No UV canvas") }
        guard let id = state.activeObject?.kind.meshData?.meshID else { throw CheckFailure(description: "No object") }
        // The undo manager gathers the changes of one event, so each pause sends the app an empty one.
        func pause(_ ms: Int = 150) async throws {
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                              context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(event, atStart: false) }
            try await Task.sleep(for: .milliseconds(ms))
        }
        if timesOnly { try await time(state, view, steps: 600) { mouse($0, $1) }; return }
        /// Four by four quads, laid flat over the middle of the tile.
        let plane = MeshHandle.plane(id: id, segX: 4, segZ: 4)
        let start = try plane.replacingActiveUVs(plane.corners.map { SIMD2($0.uv.x, $0.uv.y) * 0.5 + 0.25 })
        try check(state.commit(.replaceMesh(meshID: id, newMesh: start, label: "Test shape")), "the test shape is in place")
        try await pause(300)

        func mesh() -> MeshHandle { state.committedSnapshot.meshes[id]! }
        func uvs() -> [SIMD2<Float>] { mesh().corners.map { SIMD2($0.uv.x, $0.uv.y) } }
        func mouse(_ type: NSEvent.EventType, _ uv: SIMD2<Float>, _ flags: NSEvent.ModifierFlags = []) {
            let event = NSEvent.mouseEvent(with: type, location: view.convert(view.place(uv), to: nil), modifierFlags: flags, timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            switch type {
            case .leftMouseDown: view.mouseDown(with: event)
            case .leftMouseDragged: view.mouseDragged(with: event)
            case .leftMouseUp: view.mouseUp(with: event)
            default: view.mouseMoved(with: event)
            }
        }
        func click(_ uv: SIMD2<Float>, _ flags: NSEvent.ModifierFlags = []) { mouse(.leftMouseDown, uv, flags); mouse(.leftMouseUp, uv, flags) }
        func drag(_ path: [SIMD2<Float>], _ flags: NSEvent.ModifierFlags = [], release: Bool = true) {
            mouse(.leftMouseDown, path[0], flags)
            for p in path.dropFirst() { mouse(.leftMouseDragged, p, flags) }
            if release { mouse(.leftMouseUp, path.last!, flags) }
        }
        func key(_ text: String, code: UInt16 = 0, _ flags: NSEvent.ModifierFlags = []) {
            view.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                                                context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!)
        }
        func stepBack() async throws { try await pause(); state.performUndo(); try await pause(); view.refresh() }
        func undo(_ what: String) async throws { try await stepBack(); try check(uvs() == uvs0, "\(what) is one undo step") }
        func done() async throws { for _ in 0..<200 where tool.isWorking || tool.isEditing { try await pause(20) }; try await pause(); view.refresh() }
        var selected: Int { tool.marks.count { $0 } }
        let uvs0 = uvs()

        // Selecting.
        state.setActiveGizmoTool(.select)
        key("1")
        click(SIMD2(0.25, 0.25))
        try check(tool.pickMode == .point && selected == 1, "a click selects a point")
        click(SIMD2(0.375, 0.25), .shift)
        try check(selected == 2, "Shift adds a point")
        click(SIMD2(0.375, 0.25), .command)
        try check(selected == 1, "Command removes a point")
        drag([SIMD2(0.2, 0.2), SIMD2(0.3, 0.8)])
        try check(selected == 5, "a box selects a column of points")
        drag([SIMD2(0.2, 0.2), SIMD2(0.8, 0.3)], .shift)
        try check(selected == 9, "Shift adds a box")
        drag([SIMD2(0.2, 0.2), SIMD2(0.8, 0.3)], .command)
        try check(selected == 4, "Command removes a box")
        tool.usesLasso = true
        drag([SIMD2(0.2, 0.2), SIMD2(0.52, 0.2), SIMD2(0.2, 0.52)])
        try check(selected == 3, "a lasso selects what it surrounds")
        tool.usesLasso = false
        key("2")
        click(SIMD2(0.31, 0.25))
        try check(selected == 2, "a click selects an edge")
        key("3")
        click(SIMD2(0.31, 0.31))
        try check(selected == 4 && state.selection.selectedFaceIDs.count == 1, "a click selects a face")
        key("4")
        click(SIMD2(0.31, 0.31))
        try check(state.selection.selectedFaceIDs.count == 16, "a click selects a piece")
        click(SIMD2(0.9, 0.9))
        try check(selected == 0, "a click on nothing clears the selection")
        try check(uvs() == uvs0, "selecting changes nothing")

        // Zooming and panning. The events are made up and go to the view alone.
        func checkZoomAndPan() throws {
            func wheel(_ dx: Double, _ dy: Double, at uv: SIMD2<Float>, _ flags: CGEventFlags = [], precise: Bool = true) throws {
                guard let event = CGEvent(scrollWheelEvent2Source: nil, units: precise ? .pixel : .line, wheelCount: 2,
                                          wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0) else { throw CheckFailure(description: "No scroll event") }
                view.scrollWheel(with: try placed(event, at: uv, flags))
            }
            func placed(_ event: CGEvent, at uv: SIMD2<Float>, _ flags: CGEventFlags = []) throws -> NSEvent {
                // An event without a window counts from the bottom of the main screen. The view reads that as a place in the window.
                let goal = view.convert(view.place(uv), to: nil)
                event.flags = flags
                event.location = CGPoint(x: goal.x, y: CGDisplayBounds(CGMainDisplayID()).height - goal.y)
                guard let made = NSEvent(cgEvent: event) else { throw CheckFailure(description: "No event") }
                try check(hypot(made.locationInWindow.x - goal.x, made.locationInWindow.y - goal.y) < 1, "a made-up event lands where it should")
                return made
            }
            func near(_ a: CGPoint, _ b: CGPoint, _ limit: CGFloat = 1.5) -> Bool { hypot(a.x - b.x, a.y - b.y) < limit }
            func pointsUnderPointer(_ what: String) throws {
                key("1")
                for uv in [SIMD2<Float>(0.5, 0.5), SIMD2(0.625, 0.5)] {
                    click(uv)
                    try check(selected == 1 && simd_distance(tool.bounds!.min, uv) < 1e-6, "a click finds its point after \(what)")
                }
            }
            view.showTile()
            let still = SIMD2<Float>(0.6, 0.4)
            for precise in [true, false] {
                let place = view.place(still), size = view.unit
                try wheel(0, precise ? 60 : 6, at: still, precise ? .maskCommand : [], precise: precise)
                try check(view.unit > size * 1.2 && near(view.place(still), place), "zooming keeps the place under the pointer")
                try pointsUnderPointer("zooming in")
            }
            let zoomed = view.unit, before = view.place(still)
            try wheel(30, -20, at: still)
            try check(view.unit == zoomed && near(view.place(still), CGPoint(x: before.x + 30, y: before.y - 20)), "scrolling pans")
            try pointsUnderPointer("panning")
            guard let pull = CGEvent(mouseEventSource: nil, mouseType: .otherMouseDragged, mouseCursorPosition: .zero, mouseButton: .center) else { throw CheckFailure(description: "No drag event") }
            pull.setIntegerValueField(.mouseEventDeltaX, value: -12)
            pull.setIntegerValueField(.mouseEventDeltaY, value: 25)
            let held = view.place(still)
            view.otherMouseDragged(with: try placed(pull, at: still))
            try check(near(view.place(still), CGPoint(x: held.x - 12, y: held.y + 25)), "the middle button pans")
            try pointsUnderPointer("a pan with the middle button")
            try wheel(0, -90, at: still, .maskCommand)
            try pointsUnderPointer("zooming out")
            key("4")
            click(SIMD2(0.31, 0.31))
            key("f")
            try check(near(view.place(SIMD2(0.5, 0.5)), CGPoint(x: view.bounds.midX + 18, y: view.bounds.midY)) &&
                      view.bounds.contains(view.place(SIMD2(0.25, 0.25))) && view.bounds.contains(view.place(SIMD2(0.75, 0.75))), "F shows the selection")
            let close = view.unit
            key("F", .shift)
            try check(view.unit < close && view.bounds.contains(view.place(.zero)) && view.bounds.contains(view.place(SIMD2(1, 1))), "Shift-F shows the tile")
            try check(uvs() == uvs0, "zooming and panning change nothing")
        }
        try checkZoomAndPan()

        // Dragging.
        key("w")
        try check(state.activeGizmoTool == .translate, "W is the Move tool, as on the 3D canvas")
        let revision = state.committedSnapshot.revision
        drag([SIMD2(0.31, 0.31), SIMD2(0.4, 0.4), SIMD2(0.41, 0.31)], release: false)
        try await pause(300)
        try check(state.committedSnapshot.revision == revision && uvs() == uvs0, "a drag is only shown")
        try check(state.snapshot.meshes[id] !== mesh(), "and shown on the 3D canvas")
        mouse(.leftMouseUp, SIMD2(0.41, 0.31))
        try check(zip(uvs(), uvs0).allSatisfy { simd_distance($0, $1 + SIMD2(0.1, 0)) < 2e-3 }, "it moves the piece under the pointer")
        try check(state.snapshot.meshes[id] === mesh(), "the preview ends")
        try await undo("a drag")
        drag([SIMD2(0.31, 0.31), SIMD2(0.6, 0.6)], release: false)
        key("\u{1B}", code: 53)
        mouse(.leftMouseUp, SIMD2(0.6, 0.6))
        try check(uvs() == uvs0 && state.committedSnapshot.meshes[id] === state.snapshot.meshes[id], "Escape cancels a drag")
        for c in ["g", "x", "0", ".", "2", "5"] { key(c) }
        try check(tool.isModal && uvs() == uvs0, "G starts a move without a button")
        key("\r", code: 36)
        try check(zip(uvs(), uvs0).allSatisfy { $0 == $1 + SIMD2(0.25, 0) }, "a typed value is exact")
        try await undo("a typed move")
        for c in ["r", "9", "0"] { key(c, c == "r" ? .shift : []) }
        key("\r", code: 36)
        try check(simd_distance(uvs()[0], SIMD2(1 - uvs0[0].y, uvs0[0].x)) < 1e-5, "a typed turn is exact")
        try await undo("a turn")
        key("\t", code: 48, .shift)
        try check(state.snapSettings.enabled, "Shift-Tab turns snapping on")
        tool.snapTarget = .grid
        tool.gridDivisions = 8
        drag([SIMD2(0.31, 0.31), SIMD2(0.42, 0.33)])
        try check(zip(uvs(), uvs0).allSatisfy { simd_distance($0, $1 + SIMD2(0.125, 0)) < 1e-6 }, "a drag rests on the grid")
        try await undo("a snapped drag")
        key("\t", code: 48, .shift)
        tool.setBox(min: SIMD2(0.1, 0.2), size: SIMD2(0.5, 0.25), editor: state)
        try await done()
        try check(simd_distance(tool.bounds!.min, SIMD2(0.1, 0.2)) < 1e-6 && simd_distance(tool.bounds!.max, SIMD2(0.6, 0.45)) < 1e-6, "numbers place the selection")
        try await undo("a number")

        // Live unfold and the brush.
        key("1")
        state.setActiveGizmoTool(.select)
        click(SIMD2(0.25, 0.25))
        click(SIMD2(0.75, 0.75), .shift)
        state.setUVPins(pinned: true)
        view.refresh()
        key("w")
        try check(selected == 2, "both pins are selected")
        click(SIMD2(0.75, 0.75))
        try check(selected == 1, "a click on one of them selects only that one, also with the Move tool")
        tool.unfoldsLive = true
        let middle = uvs0.firstIndex(of: SIMD2(0.5, 0.5))!
        drag([SIMD2(0.75, 0.75), SIMD2(0.8, 0.7), SIMD2(0.85, 0.65)], release: false)
        try await pause(400)
        try check(uvs() == uvs0, "live unfolding is only shown")
        mouse(.leftMouseUp, SIMD2(0.85, 0.65))
        try await done()
        try check(simd_distance(uvs()[middle], SIMD2(0.55, 0.45)) < 0.01, "the piece follows its pins")
        try check(uvs()[0] == uvs0[0], "the other pin stays")
        try await undo("live unfolding")
        tool.unfoldsLive = false
        try await stepBack()
        tool.usesBrush = true
        tool.keepsBorders = false
        let bent = try mesh().replacingActiveUVs(uvs0.map { $0 + SIMD2(sin($0.y * 14), 0) * 0.04 })
        _ = state.commit(.replaceMesh(meshID: id, newMesh: bent, label: "Bend"))
        view.refresh()
        try await pause()
        let before = try UVLayout(mesh()).stretch(.angle).reduce(0, +)
        tool.brushSize = 120
        drag([0.3, 0.5, 0.7, 0.5, 0.3].flatMap { u in stride(from: Float(0.25), through: 0.75, by: 0.05).map { SIMD2(u, $0) } })
        try check(try UVLayout(mesh()).stretch(.angle).reduce(0, +) < before * 0.25, "the brush evens out stretch")
        try await stepBack()
        try check(mesh() == bent, "a stroke is one undo step")
        try await stepBack()
        tool.usesBrush = false
        tool.keepsBorders = true

        // Commands.
        state.setActiveGizmoTool(.select)
        click(SIMD2(0.95, 0.95))
        try check(tool.obstacle(to: .split, editor: state) != nil, "a command says what it needs")
        key("3")
        drag([SIMD2(0.2, 0.2), SIMD2(0.5, 0.8)])
        tool.run(.split, editor: state)
        try await done()
        try check(tool.layout?.pieceCount == 2 && state.selection.selectedFaceIDs.count == 8, "faces split off and stay selected")
        tool.run(.stitch, editor: state)
        try await done()
        try check(tool.layout?.pieceCount == 1, "and stitch back")
        try await stepBack()
        try await undo("each command")
        tool.isDrawingBox = true
        drag([SIMD2(0.1, 0.1), SIMD2(0.4, 0.3)])
        try check(tool.packBox != nil && !tool.isDrawingBox, "a drag sets the area to pack")
        tool.packPieces(state)
        try await done()
        try check(tool.bounds != nil && uvs().allSatisfy { $0.x > 0.09 && $0.x < 0.41 && $0.y > 0.09 && $0.y < 0.31 }, "pieces fill the drawn area")
        try await undo("packing")
        tool.packBox = nil
        let object = state.selection.activeObjectID!
        try check(state.commit(.duplicateObjects(objectIDs: [object], linked: true, offset: SIMD3(3, 0, 0))), "a linked copy")
        state.updateSelection { $0.selectSingleObject(object) }
        try check(state.activeMeshSharedCount == 2, "the canvas knows that the map is shared")
        // Each of these once damaged work. All of them run, so that one failure does not hide the next.
        var broken = [String]()
        func expect(_ condition: Bool, _ what: String) { if !condition { broken.append(what) } }
        /// The test shape as it was, with nothing open.
        func reset() async throws {
            tool.cancel(state)
            state.updateSelection { $0.selectSingleObject(object) }
            if mesh() != start { _ = state.commit(.replaceMesh(meshID: id, newMesh: start, label: "Reset")) }
            tool.unfoldsLive = false
            view.refresh()
            try await pause()
        }
        state.updateSelection { $0.selectSingleObject(object) }
        view.refresh()
        let other = state.committedSnapshot.objectOrder.last { $0 != object && state.committedSnapshot.objects[$0]?.kind.meshData != nil }!
        _ = state.commit(.makeMeshUnique(objectID: other))
        try await pause()
        let twin = state.committedSnapshot.objects[other]!.kind.meshData!.meshID
        _ = state.commit(.duplicateObjects(objectIDs: [other], linked: true, offset: SIMD3(3, 0, 0)))
        state.updateSelection { $0.selectSingleObject(object) }
        view.refresh()
        func fresh(_ what: String) async throws { try await done(); expect(!state.hasActivePreview && !tool.isEditing, "\(what) leaves nothing open") }

        // 6 and 7: buttons and Command during a drag.
        key("4")
        state.setActiveGizmoTool(.translate)
        click(SIMD2(0.31, 0.31))
        var steps = state.committedSnapshot.revision
        mouse(.leftMouseDown, SIMD2(0.31, 0.31))
        mouse(.leftMouseDragged, SIMD2(0.4, 0.4))
        let wheel = NSEvent.mouseEvent(with: .otherMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                       context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        view.otherMouseDown(with: wheel)
        view.otherMouseUp(with: wheel)
        mouse(.leftMouseUp, SIMD2(0.41, 0.4))
        try await fresh("a middle click during a drag")
        expect(state.committedSnapshot.revision == steps + 1, "the drag still ends in one step")
        try await reset()
        steps = state.committedSnapshot.revision
        key("3")
        drag([SIMD2(0.2, 0.2), SIMD2(0.8, 0.8)])
        expect(state.selection.selectedFaceIDs.count == 16, "all faces are selected")
        drag([SIMD2(0.31, 0.31), SIMD2(0.5, 0.31), SIMD2(0.8, 0.45)], .command)
        expect(state.committedSnapshot.revision == steps && uvs() == uvs0, "a drag with Command moves nothing")
        expect(state.selection.selectedFaceIDs.count < 16, "it takes away")

        try await reset()

        // 2: Live Unfold without a drag.
        key("1")
        click(SIMD2(0.25, 0.25))
        state.setUVPins(pinned: true)
        try await pause()
        _ = state.commit(.replaceMesh(meshID: id, newMesh: try mesh().replacingActiveUVs(uvs0.map { $0 + SIMD2(sin($0.y * 14), 0) * 0.04 }), label: "Bend"))
        view.refresh()
        try await pause()
        steps = state.committedSnapshot.revision
        tool.unfoldsLive = true
        key("g")
        key("\r", code: 36)
        try await fresh("G and Return")
        expect(state.committedSnapshot.revision == steps, "Live Unfold without a drag changes nothing")
        try await reset()

        // 5: selecting something else while a command runs.
        key("3")
        state.setActiveGizmoTool(.select)
        drag([SIMD2(0.2, 0.2), SIMD2(0.5, 0.8)])
        tool.run(.split, editor: state)
        state.updateSelection { $0.selectSingleObject(other) }
        try await done()
        expect(tool.layout?.mesh.meshID == twin && state.selection.selectedFaceIDs.isEmpty && state.selection.selectedCornerIDs.isEmpty, "a finished command leaves the new selection alone")
        try await reset()

        // 3: copying to an object that shares its mesh.
        _ = state.commit(.replaceMesh(meshID: id, newMesh: try mesh().replacingActiveUVs(uvs0.map { $0 * 0.5 }), label: "Shrink"))
        state.updateSelection { $0.selectedObjectIDs = [other, object]; $0.activeObjectID = object }
        view.refresh()
        try await pause()
        let kept = state.committedSnapshot.meshes[twin]
        tool.copyToSelected(state)
        try await done()
        expect(state.committedSnapshot.meshes[twin] === kept, "a copy that would change other objects asks first")
        try await reset()
        try check(broken.isEmpty, broken.joined(separator: "; "))

        try await time(state, view, mouse: { mouse($0, $1, []) })
        print("CHECKED uv")
    }

    /// Prints what one drag step costs the main thread, with a grid of 50,176 quads.
    private static func time(_ state: DocumentEditorState, _ view: UVCanvasNSView, steps: Int = 60, mouse: (NSEvent.EventType, SIMD2<Float>) -> Void) async throws {
        guard let id = state.activeObject?.kind.meshData?.meshID else { return }
        _ = state.commit(.replaceMesh(meshID: id, newMesh: MeshHandle.plane(id: id, segX: 224, segZ: 224), label: "Large shape"))
        try await Task.sleep(for: .seconds(2))
        view.refresh()
        func now() -> Double { var t = timespec(); clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t); return Double(t.tv_sec) * 1e3 + Double(t.tv_nsec) / 1e6 }
        func cpu(_ body: () -> Void) -> Double {
            let start = now()
            body()
            return now() - start
        }
        func report(_ name: String, _ times: [Double]) {
            let sorted = times.sorted()
            print("TIMED \(name) median \(sorted[sorted.count / 2]) p95 \(sorted[min(sorted.count - 1, sorted.count * 95 / 100)]) ms")
        }
        state.uv.pickMode = .island
        state.setActiveGizmoTool(.translate)
        for brush in [true, false] {
            state.uv.usesBrush = brush
            state.uv.brushSize = 40
            mouse(.leftMouseDown, SIMD2(0.31, 0.31))
            var events = [Double](), drawing = [Double](), whole = [Double]()
            for step in 1...steps {
                let start = now()
                events.append(cpu { mouse(.leftMouseDragged, SIMD2(0.31 + Float(step % 60) * 0.002, 0.31)) })
                drawing.append(cpu { view.display() })
                // Everything else on the main thread until the next step counts as well, such as the 3D canvas.
                try await Task.sleep(for: .milliseconds(20))
                whole.append(now() - start)
            }
            state.uv.cancel(state)
            mouse(.leftMouseUp, SIMD2(0.43, 0.31))
            let name = brush ? "brush" : "drag"
            report("\(name) event", events); report("\(name) canvas", drawing); report("\(name) with everything else", whole)
        }
        // One drag as an artist makes it, from the button going down to the committed edit.
        var presses = [Double](), releases = [Double]()
        for turn in 0..<8 {
            presses.append(cpu { mouse(.leftMouseDown, SIMD2(0.31, 0.31)); mouse(.leftMouseDragged, SIMD2(0.33, 0.31)) })
            try await Task.sleep(for: .milliseconds(300))
            releases.append(cpu { mouse(.leftMouseUp, SIMD2(0.33 + Float(turn) * 0.001, 0.31)) })
            try await Task.sleep(for: .milliseconds(300))
        }
        report("press", presses); report("release and commit", releases)
        report("analysis after an edit", (0..<5).map { _ in cpu { state.refreshUVAnalysis() } })
    }
}
#endif
