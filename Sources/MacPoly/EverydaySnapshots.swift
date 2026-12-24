#if DEBUG
import AppKit
import PolyCore
import PolyMCP
import PolyMetal
import SwiftUI
import simd

/// Pictures of hiding, adjusting, the history and snapping. "everyday-check" also drives the real canvas, keys and menus
/// with made-up events, so it needs no pointer, focus or visible window. A failed check ends the run with an error.
@MainActor
extension InterfacePicture {
    private static func expect(_ condition: Bool, _ what: String) throws {
        guard condition else { throw CheckFailure(description: "Check failed: \(what)") }
        print("CHECKED \(what)")
    }

    private static func near(_ a: SIMD3<Double>?, _ b: SIMD3<Double>, _ accuracy: Double = 1e-6) -> Bool { a.map { simd_distance($0, b) < accuracy } ?? false }

    private static func press(_ key: String, code: UInt16 = 0, _ view: ViewportMTKView) throws { try press(key, [], code: code, view) }

    private static func press(_ key: String, _ flags: NSEvent.ModifierFlags, code: UInt16 = 0, _ view: ViewportMTKView) throws {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: view.window?.windowNumber ?? 0,
                                           context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code) else {
            throw CheckFailure(description: "No key event")
        }
        view.keyDown(with: event)
    }

    private static func mouse(_ type: NSEvent.EventType, _ place: NSPoint, _ view: ViewportMTKView) throws { try mouse(type, place, [], view) }

    private static func mouse(_ type: NSEvent.EventType, _ place: NSPoint, _ flags: NSEvent.ModifierFlags, _ view: ViewportMTKView) throws {
        guard let event = NSEvent.mouseEvent(with: type, location: view.convert(place, to: nil), modifierFlags: flags, timestamp: 0,
                                             windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else {
            throw CheckFailure(description: "No mouse event")
        }
        switch type {
        case .leftMouseDown:
            // The canvas ignores a press until it shows the current scene, and off screen nothing reports that.
            view.renderer.treatCurrentFrameAsDisplayed()
            view.mouseDown(with: event)
        case .leftMouseDragged: view.mouseDragged(with: event)
        case .leftMouseUp: view.mouseUp(with: event)
        default: view.mouseMoved(with: event)
        }
    }

    private static func drag(_ points: [NSPoint], _ view: ViewportMTKView) async throws { try await drag(points, [], view) }

    private static func drag(_ points: [NSPoint], _ flags: NSEvent.ModifierFlags, _ view: ViewportMTKView) async throws {
        try mouse(.mouseMoved, points[0], flags, view)
        try mouse(.leftMouseDown, points[0], flags, view)
        for point in points.dropFirst() {
            try mouse(.leftMouseDragged, point, flags, view)
            try await Task.sleep(for: .milliseconds(30))
        }
        try mouse(.leftMouseUp, points[points.count - 1], flags, view)
        try await Task.sleep(for: .milliseconds(400))
    }

    private static func place(_ world: SIMD3<Double>, _ view: ViewportMTKView, _ state: DocumentEditorState) throws -> NSPoint {
        guard let camera = state.currentPacket?.activeCamera,
              let point = CameraMath.project(worldPoint: world, viewProjection: camera.viewProjMatrix,
                                             viewportSize: SIMD2(Double(view.bounds.width), Double(view.bounds.height))) else {
            throw CheckFailure(description: "Not in view")
        }
        return NSPoint(x: point.x, y: point.y)
    }

    /// Chooses a real menu item, after asking whether it is available.
    private static func choose(_ title: String, _ controller: StudioWindowController) throws {
        func find(_ menu: NSMenu?) -> NSMenuItem? {
            menu?.items.lazy.compactMap { $0.title.hasPrefix(title) && $0.submenu == nil ? $0 : find($0.submenu) }.first
        }
        guard let item = find(NSApp.mainMenu), let action = item.action else { throw CheckFailure(description: "No menu item \(title)") }
        try expect(controller.validateMenuItem(item), "\(title) is available")
        _ = controller.perform(action, with: item)
    }

    private static func bevelled(_ state: DocumentEditorState) throws {
        try bevelling(state)
        try expect(state.commitModalSession(), "a bevel is applied")
    }

    private static func bevelling(_ state: DocumentEditorState) throws {
        state.setInteractionMode(.edit)
        state.setComponentDomain(.edge)
        guard let id = state.selection.activeObjectID, let mesh = state.snapshot.objects[id]?.kind.meshData.flatMap({ state.snapshot.meshes[$0.meshID] }) else {
            throw CheckFailure(description: "No mesh")
        }
        let top = mesh.edges.filter { edge in
            [edge.v0, edge.v1].allSatisfy { (mesh.findVertex(id: $0)?.position.y ?? 0) > mesh.bounds.max.y - 1e-6 }
        }
        var next = state.selection, parts = MeshComponentSelection()
        parts.edges = Set(top.map(\.id))
        next.setComponents(parts, for: id)
        state.setSelectionDirectly(next)
        state.beginBevelPreview()
    }

    private static func steps(_ state: DocumentEditorState) throws {
        state.addShape(.gear(), name: "Gear", title: "Gear")
        state.changeVisibility(.hide)
        state.changeVisibility(.reveal)
        state.goToHistory(step: 2)
    }

    static let everyday: [InterfacePicture] = [
        InterfacePicture("adjust") { try bevelled($0.macPolyDocument.editorState) },
        InterfacePicture("adjust-light", appearance: .light) { try bevelled($0.macPolyDocument.editorState) },
        InterfacePicture("adjust-small", size: NSSize(width: 1024, height: 728)) { try bevelled($0.macPolyDocument.editorState) },
        InterfacePicture("adjust-small-light", size: NSSize(width: 1024, height: 728), appearance: .light) { try bevelled($0.macPolyDocument.editorState) },
        InterfacePicture("adjust-running", size: NSSize(width: 1024, height: 728)) { try bevelling($0.macPolyDocument.editorState) },
        InterfacePicture("hidden-count", size: NSSize(width: 1024, height: 728)) { $0.macPolyDocument.editorState.changeVisibility(.hide) },
        panel(.history, name: "history-steps") { try steps($0) }, panel(.history, name: "history-steps-light", light: true) { try steps($0) },
        panel(.snapping, name: "snapping"), panel(.snapping, name: "snapping-light", light: true),
        InterfacePicture("everyday-check", prepare: check)
    ]

    private static func check(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState, view = try canvas(controller)
        guard let id = state.snapshot.objectOrder.first(where: { state.snapshot.objects[$0]?.kind.meshData != nil }),
              let key = state.snapshot.objects[id]?.kind.meshData?.meshID else { throw CheckFailure(description: "No mesh object") }
        state.setSelectionDirectly(SelectionState(selectedObjectIDs: [id], activeObjectID: id))
        state.frameSelection()
        try await Task.sleep(for: .seconds(1))
        func transform() -> Transform { state.snapshot.objects[id]!.transform }
        func mesh() -> MeshHandle { state.snapshot.meshes[key]! }

        // A modeling tool from the Mesh menu, corrected in its card.
        state.setInteractionMode(.edit)
        state.setComponentDomain(.face)
        state.selectAll()
        let steps = state.history.undoCount
        try choose("Push/Pull", controller)
        try expect(state.commitModalSession(), "Push/Pull is applied")
        try expect(state.adjustableAction?.fields.map(\.id) == ["distance"], "its distance can be corrected")
        state.adjustLastAction("distance", to: 0.4)
        try expect(state.history.undoCount == steps + 1 && state.adjustableAction?.fields.first?.value == 0.4, "the correction is the same step")
        controller.performStudioUndo(nil)
        try expect(state.history.undoCount == steps, "one undo takes it back")
        state.setInteractionMode(.object)
        state.setSelectionDirectly(SelectionState(selectedObjectIDs: [id], activeObjectID: id))

        // Hide and reveal, by key and menu.
        let first = state.history.undoCount
        try press("h", view)
        try expect(!state.snapshot.effectiveViewportVisible(objectID: id) && state.hiddenCountText == "1 object hidden", "H hides the object and the canvas counts it")
        try press("h", .option, view)
        try expect(state.snapshot.effectiveViewportVisible(objectID: id) && state.hiddenCountText == nil, "Option-H brings it back")
        try choose("Hide Selected", controller)
        try choose("Reveal Hidden", controller)
        try expect(state.history.undoCount == first + 4, "each is one step")
        try choose("Hide Unselected", controller)
        let hidden = state.hiddenCountText ?? "", others = state.snapshot.objects.values.filter { $0.id != id }
        func named(_ word: String) -> Bool { hidden.contains(word) }
        try expect(named("light") == others.contains { if case .light = $0.kind { true } else { false } } && named("camera") == others.contains { $0.kind.cameraData != nil }
            && !named("object") && !hidden.isEmpty, "lights and cameras are counted apart: \(hidden)")
        state.performUndo()
        let framed = state.editorCamera
        state.editorCamera.distance = 14
        state.reevaluateScene()
        let wide = state.editorCamera
        try press("/", view)
        try expect(state.snapshot.isolatedObjectIDs == [id] && state.editorCamera != wide, "/ isolates and goes closer")
        try press("/", view)
        try expect(state.snapshot.isolatedObjectIDs == nil && state.editorCamera == wide, "/ again shows everything, from where it was")
        try press("/", view)
        state.editorCamera.yaw += 0.3
        let turned = state.editorCamera
        try press("/", view)
        try expect(state.editorCamera == turned, "a view that was turned meanwhile stays")
        state.editorCamera = framed
        state.reevaluateScene()

        // Move with typed numbers, then adjust and repeat.
        let start = transform().translation
        try press("g", view)
        try press("x", view)
        try press("2", view)
        try press("\r", code: 36, view)
        try expect(near(transform().translation, start + SIMD3(2, 0, 0)), "G X 2 moves by 2 m: \(transform().translation)")
        let moved = state.history.undoCount
        state.adjustLastAction("moveX", to: 1)
        try expect(near(transform().translation, start + SIMD3(1, 0, 0)) && state.history.undoCount == moved, "the card changes the same step")
        try press(".", view)
        try expect(near(transform().translation, start + SIMD3(2, 0, 0)) && state.history.undoCount == moved + 1, ". repeats the move")
        state.goToHistory(step: moved - 1)
        try expect(near(transform().translation, start), "the history goes back")
        state.goToHistory(step: moved + 1)
        try expect(near(transform().translation, start + SIMD3(2, 0, 0)), "and forward again")
        state.goToHistory(step: moved - 1)
        // The menu goes on from there, one step at a time.
        state.performRedo()
        try expect(state.history.undoCount == moved, "Redo after a jump takes one step")
        state.performUndo()
        state.performUndo()
        try expect(state.history.undoCount == moved - 2, "Undo after a jump takes one step")
        state.performRedo()
        try expect(near(transform().translation, start) && state.history.undoCount == moved - 1, "and Redo returns")

        // Anchor, directions and turning point.
        let eye = state.currentPacket?.activeCamera.position ?? .zero
        let corner = mesh().vertices.map { state.snapshot.worldMatrix(objectID: id).transformPoint(SIMD3<Double>(pgVec3d: $0.position)) }
            .min { simd_distance($0, eye) < simd_distance($1, eye) }!
        try mouse(.mouseMoved, place(corner, view, state), view)
        try press("p", view)
        try expect(near(state.selection.cursor3D, corner, 1e-4), "P puts the anchor on the nearest corner: \(state.selection.cursor3D)")
        try choose("Turn Around the Anchor", controller)
        try expect(state.pivotMode == .cursor3D && near(state.computeCurrentPivotWorld(), corner, 1e-4), "the menu sets the turning point")
        try choose("Move Selection to Anchor", controller)
        try expect(near(transform().translation, corner, 1e-4), "the selection moves to the anchor")
        state.performUndo()
        try choose("Turn Around the Middle", controller)
        try choose("Follow the View", controller)
        try expect(near(state.constraintBasisMatrix().columns.0, state.editorCamera.rightVector), "the handles follow the view")
        try choose("Follow the World", controller)

        // Snapping with the Move handle's key and the pointer.
        try press("\t", .shift, code: 48, view)
        try expect(state.snapSettings.enabled, "Shift-Tab turns snapping on")
        state.snapSettings.targets = [.grid]
        state.snapSettings.gridIncrementMeters = 0.5
        state.snapSettings.stepsFromStart = true
        let center = try place(transform().translation, view, state)
        try mouse(.mouseMoved, center, view)
        try press("g", view)
        try press("x", view)
        for step in 1...6 { try mouse(.mouseMoved, NSPoint(x: center.x + CGFloat(step) * 15, y: center.y), view) }
        try press("\r", code: 36, view)
        let way = transform().translation - start
        try expect(abs(way.x) > 0.4 && abs(way.x / 0.5 - (way.x / 0.5).rounded()) < 1e-9, "a drag moves in steps of 0.5 m: \(way)")
        state.performUndo()
        state.snapSettings = SnapSettings()

        // Lasso over the parts, then hide them.
        state.setInteractionMode(.edit)
        state.setComponentDomain(.face)
        try await Task.sleep(for: .milliseconds(600))
        try press("l", view)
        let middle = try place(state.snapshot.worldMatrix(objectID: id).transformPoint(.zero), view, state)
        let around = (0...24).map { i in
            let angle = Double(i) / 24 * 2 * .pi
            return NSPoint(x: middle.x + CGFloat(cos(angle)) * view.bounds.height * 0.45, y: middle.y + CGFloat(sin(angle)) * view.bounds.height * 0.45)
        }
        try await drag(around, view)
        let seen = state.selection.components(for: id).faces
        try expect(!seen.isEmpty && seen.count < mesh().faceCount, "a lasso selects \(seen.count) of \(mesh().faceCount) faces, not the covered ones")
        try await drag(around, .command, view)
        try expect(state.selection.components(for: id).faces.isEmpty, "Command takes them away")
        try await drag(around, view)
        try press("h", view)
        try expect(mesh().hiddenFaceCount == seen.count && state.hiddenCountText != nil, "H hides them: \(state.hiddenCountText ?? "no note")")
        state.setInteractionMode(.object)
        state.setInteractionMode(.edit)
        try expect(mesh().hiddenFaceCount == seen.count, "they stay hidden after switching modes")
        try press("a", view)
        try expect(state.selection.components(for: id).faces.count == mesh().faceCount - seen.count, "A selects everything that is not hidden")
        try press("h", .option, view)
        try expect(mesh().hiddenFaceCount == 0, "Option-H reveals them")

        // Copy and paste objects.
        state.setInteractionMode(.object)
        let count = state.snapshot.objects.count
        try choose("Copy", controller)
        try choose("Paste", controller)
        try expect(state.snapshot.objects.count == count + 1, "a copied object is pasted")
        let there = state.editorCamera
        state.bringIntoView(state.selection.selectedObjectIDs)
        try expect(state.editorCamera == there, "what is in view leaves the view alone")
        state.editorCamera.target += SIMD3(60, 0, 0)
        state.reevaluateScene()
        let away = state.editorCamera
        try choose("Paste", controller)
        let pasted = state.evaluatedBounds(state.selection.selectedObjectIDs)
        try expect(near(state.editorCamera.target, pasted.center) && state.editorCamera.distance >= away.distance, "the view goes to what is pasted outside of it")
        state.performUndo()
        state.editorCamera = there
        state.reevaluateScene()
        try await checkAgent(state, controller)
        try press("a", .command, view)
        try choose("Snapping", controller)
    }

    /// An agent corrects and steps over its own work, never the person's.
    private static func checkAgent(_ state: DocumentEditorState, _ controller: StudioWindowController) async throws {
        let agent = LiveAgent(id: -1), history = state.history
        // An agent only works in projects that the app has open.
        guard let project = controller.document as? NSDocument else { throw CheckFailure(description: "No project") }
        NSDocumentController.shared.addDocument(project)
        defer { agent.disconnect(); NSDocumentController.shared.removeDocument(project) }
        func ask(_ tool: String, _ settings: [String: JSONValue]) async -> (refused: Bool, text: String) {
            let call = JSONValue.object(["jsonrpc": .string("2.0"), "id": .int(1), "method": .string("tools/call"),
                                         "params": .object(["name": .string(tool), "arguments": .object(settings)])])
            let text = await agent.answer(call.toCompactJSONString()) ?? "no answer"
            return (text.contains("\"isError\":true") || text == "no answer", text)
        }
        let added = await ask("object_add_primitive", ["kind": .string("cube"), "name": .string("Crate")])
        try expect(!added.refused && state.agent === agent, "an agent adds a crate here: \(added.text.prefix(300))")
        try expect(state.lastAction.closedStep == history.newestStep, "its step does not open the card")
        let count = history.undoCount, name = history.undoAuthor
        guard let field = state.adjustableAction?.fields.first else { throw CheckFailure(description: "The crate has no values") }
        let changed = await ask("action_adjust", ["action": .string("change"), "values": .object([field.id: .double(field.value + 0.5)])])
        try expect(!changed.refused && history.undoCount == count && state.adjustableAction?.fields.first?.value == field.value + 0.5,
                   "it corrects its own step: \(changed.text.prefix(300))")
        try expect(name != nil && history.undoAuthor == name, "the step is still the agent's")
        let again = await ask("action_adjust", ["action": .string("repeat")])
        try expect(!again.refused && history.undoCount == count + 1 && history.undoAuthor == name, "it repeats it: \(again.text.prefix(300))")
        let back = await ask("history_go", ["step": .int(Int64(count))])
        try expect(!back.refused && history.undoCount == count, "it goes back over its own step: \(back.text.prefix(300))")
        let far = await ask("history_go", ["step": .int(0)])
        try expect(far.refused && history.undoCount == count, "but not over the person's")

        state.addShape(.gear(), name: "Gear", title: "Gear")
        let mine = history.undoCount
        guard let teeth = state.adjustableAction?.fields.first else { throw CheckFailure(description: "The gear has no values") }
        let meddled = await ask("action_adjust", ["action": .string("change"), "values": .object([teeth.id: .double(teeth.value + 1)])])
        try expect(meddled.refused && state.adjustableAction?.fields.first?.value == teeth.value, "it leaves the person's gear alone")

        agent.pause()
        state.goToHistory(step: 0)
        state.adjustLastAction(teeth.id, to: teeth.value + 1)
        state.repeatLastAction()
        try expect(history.undoCount == mine && state.adjustableAction?.fields.first?.value == teeth.value, "nothing changes while the person only watches")
        agent.takeOver()
        state.adjustLastAction(teeth.id, to: teeth.value + 1)
        try expect(state.adjustableAction?.fields.first?.value == teeth.value + 1, "and the card works after Take Over")
    }
}
#endif
