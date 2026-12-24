#if DEBUG
import AppKit
import PolyCore
import PolyMetal
import SwiftUI
import simd

/// Pictures of changing several objects at once and of dragging in the scene list. "edit-many-check" also makes the changes and counts undo steps.
@MainActor
extension InterfacePicture {
    private static func must(_ condition: Bool, _ what: String) throws {
        guard condition else { throw CheckFailure(description: "Check failed: \(what)") }
        print("CHECKED \(what)")
    }

    private struct Room {
        var objects: [String: ObjectID] = [:], collections: [String: CollectionID] = [:]
        func ids(_ names: String...) -> [ObjectID] { names.compactMap { objects[$0] } }
    }

    /// A small room with a table, four stools, three lamps and two cameras.
    private static func roomScene() -> DocumentSnapshot {
        var room = Room(), scene = DocumentSnapshot.makeEmpty(name: "Breakfast Room")
        for name in ["Furniture", "Lights", "Cameras"] {
            let node = CollectionNode(name: name, parentID: scene.rootCollectionID)
            scene.collections[node.id] = node
            scene.collections[scene.rootCollectionID]?.childCollectionIDs.append(node.id)
            room.collections[name] = node.id
        }
        func add(_ name: String, _ kind: ObjectKind, in folder: String, at place: SIMD3<Double>, size: SIMD3<Double> = .one, turn: SIMD3<Double> = .zero) {
            var object = SceneObject(name: name, collectionID: room.collections[folder]!, kind: kind)
            object.transform = Transform(translation: place, rotation: Quatd.fromEulerXYZDegrees(turn), scale: size)
            room.objects[name] = object.id
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[object.collectionID]?.objectIDs.append(object.id)
        }
        func mesh(_ color: SIMD4<Double>, _ name: String, roughness: Double, bevel: Double) -> ObjectKind {
            let handle = MeshHandle.cube()
            scene.meshes[handle.meshID] = handle
            var material = MaterialResource(name: name, roughnessFactor: roughness)
            material.baseColorFactor = color
            scene.materials[material.id] = material
            var data = MeshObjectData(meshID: handle.meshID)
            data.materialSlots = [material.id]
            data.modifiers = [ModifierSpec(kind: .bevel(width: bevel, segments: 3, filter: .angle, angleDegrees: 30))]
            return .mesh(data)
        }
        add("Table", mesh([0.45, 0.26, 0.13, 1], "Oak", roughness: 0.5, bevel: 0.04), in: "Furniture", at: [0, 0.75, 0], size: [1.8, 0.08, 1])
        for (index, place) in [SIMD3<Double>(-0.6, 0.23, 0.9), [0.6, 0.23, 0.9], [-0.6, 0.23, -0.9], [0.6, 0.23, -0.9]].enumerated() {
            add("Stool \(index + 1)", mesh([0.1 + Double(index) * 0.2, 0.35, 0.45, 1], "Paint \(index + 1)", roughness: 0.3 + Double(index) * 0.1, bevel: 0.05 + Double(index) * 0.02),
                in: "Furniture", at: place, size: [0.4, 0.46, 0.4])
        }
        for (index, x) in [-0.6, 0, 0.6].enumerated() {
            add("Lamp \(index + 1)", .light(.init(kind: .spot(innerConeDegrees: 20, outerConeDegrees: index == 1 ? 55 : 40), color: [1, 0.86, 0.68], intensity: [18, 30, 18][index])),
                in: "Lights", at: [x, 2.2, 0], turn: [-90, 0, 0])
        }
        add("Wide Shot", .camera(CameraData()), in: "Cameras", at: [3, 2, 4], turn: [-15, 37, 0])
        return scene
    }

    private static func room(_ state: DocumentEditorState) throws -> Room {
        let scene = state.snapshot
        guard scene.name == "Breakfast Room" else { throw CheckFailure(description: "The room did not open") }
        return Room(objects: Dictionary(uniqueKeysWithValues: scene.objects.values.map { ($0.name, $0.id) }),
                    collections: Dictionary(uniqueKeysWithValues: scene.collections.values.map { ($0.name, $0.id) }))
    }

    private static func select(_ ids: [ObjectID], _ state: DocumentEditorState) {
        state.updateSelection { $0.selectedObjectIDs = ids; $0.activeObjectID = ids.last }
    }

    private static func lamps(_ state: DocumentEditorState) throws { let room = try room(state); select(room.ids("Lamp 1", "Lamp 2", "Lamp 3"), state) }

    private static func stools(_ state: DocumentEditorState) throws { let room = try room(state); select(room.ids("Lamp 1", "Stool 1", "Stool 2", "Stool 3"), state) }

    private static func dragging(_ state: DocumentEditorState) throws {
        let room = try room(state)
        select(room.ids("Stool 1", "Stool 2"), state)
        state.sceneDrag.show(room.ids("Stool 1", "Stool 2").map(SceneListItem.object), at: .before(.object(room.objects["Lamp 2"]!)), in: state.snapshot)
    }

    private static func parenting(_ state: DocumentEditorState) throws {
        let room = try room(state)
        state.sceneDrag.show(room.ids("Stool 4").map(SceneListItem.object), at: .inside(.object(room.objects["Table"]!)), in: state.snapshot)
    }

    private static func refused(_ state: DocumentEditorState) throws {
        let room = try room(state)
        state.sceneDrag.show([.collection(room.collections["Lights"]!)], at: .inside(.object(room.objects["Table"]!)), in: state.snapshot)
    }

    private static func both(_ name: String, _ prepare: @escaping @MainActor (DocumentEditorState) throws -> Void) -> [InterfacePicture] {
        [(NSSize(width: 1728, height: 1080), ""), (NSSize(width: 1024, height: 728), "-small")].flatMap { size, end in
            [(StudioAppearance.dark, ""), (.light, "-light")].map { look, light in
                InterfacePicture("\(name)\(end)\(light)", size: size, appearance: look, settle: 1500) { try prepare($0.macPolyDocument.editorState) }
            }
        }
    }

    /// The inspector on its own, tall enough for all of it.
    private static func tall(_ name: String, _ tab: InspectorView.InspectorTab, light: Bool = false, _ prepare: @escaping @MainActor (DocumentEditorState) throws -> Void) -> InterfacePicture {
        InterfacePicture("\(name)\(light ? "-light" : "")", size: NSSize(width: 1024, height: 1300), appearance: light ? .light : .dark, settle: 1500) { controller in
            let state = controller.macPolyDocument.editorState
            try prepare(state)
            let palette = state.preferences.appearance.palette(scheme: light ? .light : .dark)
            let host = NSHostingController(rootView: InspectorView(editorState: state, tab: tab).frame(width: 278, height: 1260)
                .background(palette.sidebar).environment(\.studioColors, palette).tint(palette.accent))
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.borderless]
            window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 30, y: InterfaceSnapshots.origin.y + 20, width: 278, height: 1260), display: true)
            window.isReleasedWhenClosed = false
            window.orderFront(nil)
        }
    }

    private static func mixedLights(_ state: DocumentEditorState) throws {
        let room = try room(state)
        guard let id = room.objects["Lamp 1"], case .light(var light)? = state.snapshot.objects[id]?.kind else { return }
        light.kind = .point
        guard state.commit(.updateLight(objectID: id, light: light)) else { throw CheckFailure(description: "No point light") }
        select(room.ids("Lamp 1", "Lamp 2", "Lamp 3"), state)
    }

    /// Two stools with Waves of different heights, one of them limited to a group.
    private static func waves(_ state: DocumentEditorState) throws {
        let stools = try room(state).ids("Stool 1", "Stool 2")
        for (id, height) in zip(stools, [0.02, 0.05]) {
            guard state.commit(.addModifier(objectID: id, modifier: ModifierSpec(kind: .shape(.waves(.init(height: height, length: 0.4)))))) else { throw CheckFailure(description: "No waves") }
        }
        select(stools, state)
        guard let own = state.snapshot.objects[stools[1]]?.kind.meshData?.modifiers.last,
              state.addGroup(to: stools[1], name: "Seat", weights: .empty, limiting: own) != nil else { throw CheckFailure(description: "No group") }
        func read(_ id: ObjectID) -> ModifierSpec? { state.snapshot.objects[id]?.kind.meshData?.modifiers.last }
        guard let mine = read(stools[1]) else { return }
        state.changeModifier(mine, on: stools[1]) { $0[number: "length"] = 0.3 }
        try must(read(stools[0])?[number: "length"] == 0.3 && read(stools[0])?[number: "height"] == 0.02, "a typed length reaches both and the heights stay")
        try must(read(stools[0])?.reach == nil && read(stools[1])?.reach != nil, "the group stays with its object")
    }

    static let editMany: [InterfacePicture] = pictures.map { var picture = $0; picture.scene = roomScene; return picture }

    private static let pictures: [InterfacePicture] = both("many-lights", lamps) + both("many-meshes", stools) + [tall("many-materials", .material, stools), tall("many-materials", .material, light: true, stools),
        tall("many-objects", .object, stools), tall("many-types", .object, mixedLights),
        tall("many-modifiers", .object, waves), tall("many-modifiers", .object, light: true, waves)] + both("list-order", dragging)
        + both("list-parent", parenting) + [InterfacePicture("list-refused", size: NSSize(width: 1024, height: 728), settle: 1500) { try refused($0.macPolyDocument.editorState) },
                                            InterfacePicture("edit-many-check", settle: 1500, prepare: checkMany),
                                            InterfacePicture("list-drag-check", settle: 1500, prepare: checkPresses)]

    /// Presses go through the window like those of a mouse. Only the last step, the drag of the system, is left out.
    private static func checkPresses(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState, room = try room(state)
        guard let window = controller.window else { throw CheckFailure(description: "No window") }
        var started = [[SceneListItem]]()
        SceneListHandleView.rehearsal = { started.append($0) }
        defer { SceneListHandleView.rehearsal = nil; state.sceneDrag.dropOnNewCollection = nil }
        func handles(in view: NSView) -> [SceneListHandleView] { (view as? SceneListHandleView).map { [$0] } ?? view.subviews.flatMap(handles) }
        /// The wide handle over the name, or the narrow one left of it.
        func row(_ name: String, margin: Bool = false) throws -> SceneListHandleView {
            let found = window.contentView.map(handles)?.filter { $0.handle?.title == name }.sorted { $0.bounds.width > $1.bounds.width } ?? []
            guard found.count == 2 || (found.count == 1 && !margin) else { throw CheckFailure(description: "No \(margin ? "margin of the " : "")row \(name) (\(found.count))") }
            return found[margin ? 1 : 0]
        }
        func send(_ type: NSEvent.EventType, _ place: NSPoint, _ keys: NSEvent.ModifierFlags = []) throws {
            guard let event = NSEvent.mouseEvent(with: type, location: place, modifierFlags: keys, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                 context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { throw CheckFailure(description: "No event") }
            NSApp.postEvent(event, atStart: false)
        }
        /// Moves `count` times by `step` points down with `pause` between, after resting on the row for `rest`.
        func pull(from place: NSPoint, rest: Int = 0, step: CGFloat = 0, pause: Int = 8, count: Int = 0, keys: NSEvent.ModifierFlags = []) async throws {
            try send(.leftMouseDown, place, keys)
            try await Task.sleep(for: .milliseconds(rest + 30))
            for index in 0..<count {
                try send(.leftMouseDragged, NSPoint(x: place.x, y: place.y - step * CGFloat(index + 1)))
                try await Task.sleep(for: .milliseconds(pause))
            }
            try send(.leftMouseUp, NSPoint(x: place.x, y: place.y - step * CGFloat(count)), keys)
            try await Task.sleep(for: .milliseconds(250))
        }
        func middle(_ name: String) throws -> NSPoint {
            let view = try row(name)
            return view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        }
        let lamp = room.objects["Lamp 1"]!, stools = room.ids("Stool 1", "Stool 2")
        for rest in [0, 300, 1200] {
            for (step, pause) in [(6.0, 10), (2, 16), (0.5, 16)] {
                started = []
                try await pull(from: middle("Lamp 1"), rest: rest, step: step, pause: pause, count: Int(24 / step))
                try must(started == [[.object(lamp)]], "a pull starts one drag, at \(Int(step / Double(pause) * 1000)) points a second after \(rest) ms (started \(started.count))")
            }
        }
        started = []
        select(stools, state)
        try await pull(from: middle("Stool 2"), step: 1, count: 12)
        try must(started == [stools.map(SceneListItem.object)] && state.selection.selectedObjectIDs == stools, "a selected row takes the others along, and the selection stays (started \(started.count), rows \(started.first?.count ?? 0))")
        started = []
        try await pull(from: middle("Lights"), step: 1, count: 12)
        try must(started == [[.collection(room.collections["Lights"]!)]], "a collection can be pulled (started \(started.count))")
        started = []
        let scene = state.snapshot.semanticHash()
        try await pull(from: middle("Lamp 1"), step: 1, count: 2)
        try must(state.snapshot.semanticHash() == scene, "a click leaves the scene as it is")
        try must(started.isEmpty && state.selection.selectedObjectIDs == [lamp], "a click with a slight shake only selects (started \(started.count), selected \(state.selection.selectedObjectIDs.count))")
        // Each press counts once, all along the row. Twice would add an object and take it away again.
        let other = stools[0]
        for (key, keys) in [("Shift", NSEvent.ModifierFlags.shift), ("Command", .command)] {
            for (margin, part) in [(true, 0.1), (true, 0.9), (false, 0.02), (false, 0.1), (false, 0.25), (false, 0.5), (false, 0.75), (false, 0.98)] {
                select([lamp], state)
                try await Task.sleep(for: .milliseconds(100))
                for (step, wanted) in [("adds", [lamp, other]), ("removes", [lamp])] {
                    let view = try row("Stool 1", margin: margin)
                    try await pull(from: view.convert(NSPoint(x: view.bounds.width * part, y: view.bounds.midY), to: nil), keys: keys)
                    try must(state.selection.selectedObjectIDs == wanted, "a \(key) click \(step) once at \(Int(part * 100))% of the \(margin ? "margin" : "row") (selected \(state.selection.selectedObjectIDs.count))")
                }
            }
        }
        select([lamp], state)
        // The eye of the selected row lies right of what can be pulled.
        try await Task.sleep(for: .milliseconds(300))
        let edge = try row("Lamp 1"), eye = edge.convert(NSPoint(x: edge.bounds.maxX + 13, y: edge.bounds.midY), to: nil)
        // The app is never active here, and AppKit keeps the first press on an inactive window from SwiftUI's buttons.
        guard let content = window.contentView, let pressed = content.hitTest(content.superview?.convert(eye, from: nil) ?? eye) else { throw CheckFailure(description: "Nothing at the eye") }
        let accepts: @convention(block) (NSView, NSEvent?) -> Bool = { _, _ in true }
        class_replaceMethod(object_getClass(pressed), #selector(NSView.acceptsFirstMouse(for:)), imp_implementationWithBlock(accepts), "B@:@")
        try await pull(from: eye)
        try must(state.snapshot.objects[lamp]?.viewportVisible == false && state.selection.selectedObjectIDs == [lamp], "the eye still hides the object (the press went to \(Swift.type(of: pressed)))")
        select([lamp, other], state)
        try await Task.sleep(for: .milliseconds(300))
        let side = try row("Lamp 1")
        try await pull(from: side.convert(NSPoint(x: side.bounds.maxX + 2, y: side.bounds.midY), to: nil))
        try must(state.selection.selectedObjectIDs == [lamp], "the space beside the buttons selects too (selected \(state.selection.selectedObjectIDs.count))")
        try must(edge.hitTest(edge.convert(NSPoint(x: edge.bounds.midX, y: edge.bounds.midY), to: edge.superview)) == nil, "everything but a press goes on to the row")

        // A drop on New Collection opens the name with the keyboard in it, also after a press on the canvas.
        // How the button finds the pointer is left to the tests with a real one.
        state.workspaceSplit.focusViewport()
        try await Task.sleep(for: .milliseconds(200))
        let folders = Set(state.snapshot.collections.keys)
        started = []
        try await pull(from: middle("Lamp 2"), step: 1, count: 12)
        try must(started.count == 1 && !(window.firstResponder is NSText), "a pull leaves the keyboard alone (started \(started.count))")
        state.sceneDrag.moveOverNewCollection()
        try must(state.sceneDrag.dropOnNewCollection?() == true, "the button takes the row")
        try await Task.sleep(for: .milliseconds(700))
        guard let made = state.snapshot.collections.keys.first(where: { !folders.contains($0) }) else { throw CheckFailure(description: "No new collection") }
        guard let editor = window.firstResponder as? NSTextView else { throw CheckFailure(description: "The keyboard is with \(String(describing: window.firstResponder)), not the name") }
        try must(editor.selectedRange().length == (editor.string as NSString).length && !editor.string.isEmpty, "the whole name is selected, so typing replaces it")
        editor.insertText("Props", replacementRange: editor.selectedRange())
        editor.insertNewline(nil)
        try await Task.sleep(for: .milliseconds(400))
        try must(state.snapshot.collections[made]?.name == "Props", "the typed name arrives")
        try must(!(window.firstResponder is NSText), "and the field closes")
        print("LIST DRAG CHECKS PASSED")
    }

    private static func checkMany(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState, room = try room(state), sharing = state.sharing
        func steps() -> Int { state.history.undoCount }
        func light(_ name: String) throws -> LightData {
            guard let id = room.objects[name], case .light(let light)? = state.snapshot.objects[id]?.kind else { throw CheckFailure(description: "No light \(name)") }
            return light
        }
        let lamps = room.ids("Lamp 1", "Lamp 2", "Lamp 3")
        select(lamps, state)
        var before = steps()

        // A slider that is dragged.
        sharing.drag(true, in: state)
        for value in [20.0, 35, 42] {
            var next = try light("Lamp 3")
            next.intensity = value
            sharing.change(.updateLight(objectID: lamps[2], light: next), in: state)
        }
        try must(try light("Lamp 1").intensity == 42 && steps() == before, "every step of a drag shows on all lights")
        sharing.drag(false, in: state)
        try must(try ["Lamp 1", "Lamp 2", "Lamp 3"].allSatisfy { try light($0).intensity == 42 } && steps() == before + 1, "a drag on three lights is one undo step")
        try must(try light("Lamp 2").kind == .spot(innerConeDegrees: 20, outerConeDegrees: 55), "what was not changed stays different")
        try must(sharing.context(.settings, in: state).mixed.contains("kind.spot.outerConeDegrees") && !sharing.context(.settings, in: state).mixed.contains("intensity"), "only the cone is mixed")
        sharing.match("kind.spot.outerConeDegrees", of: .settings, in: state)
        try must(try light("Lamp 2").kind == .spot(innerConeDegrees: 20, outerConeDegrees: 40) && !sharing.context(.settings, in: state).mixed.contains("kind"), "a click on Mixed gives all the same cone")
        state.performUndo()
        state.performUndo()
        try must(try light("Lamp 1").intensity == 18 && light("Lamp 2").intensity == 30 && steps() == before, "undo brings the different values back")

        sharing.setAlone(true, in: state)
        var next = try light("Lamp 3")
        next.castsShadows = false
        sharing.change(.updateLight(objectID: lamps[2], light: next), in: state)
        try must(try light("Lamp 1").castsShadows && !light("Lamp 3").castsShadows, "with the switch off only the active light changes")
        select([lamps[0], lamps[2]], state)
        try must(!sharing.isAlone(in: state), "another selection starts with all again")

        // Looks and modifiers.
        let stools = room.ids("Stool 1", "Stool 2", "Stool 3")
        select([lamps[0]] + stools, state)
        before = steps()
        sharing.apply(.clearcoatRed, slot: 0, in: state)
        let looks = Set(stools.compactMap { state.snapshot.objects[$0]?.kind.meshData?.materialSlots.first.flatMap { $0 }.flatMap { state.snapshot.materials[$0]?.baseColorFactor } })
        try must(looks.count == 1 && steps() == before + 1, "one click gives three materials the same look")
        guard var bevel = state.snapshot.objects[stools[2]]?.kind.meshData?.modifiers.first, case .bevel(let width, _, let filter, let angle, let shape) = bevel.kind else { throw CheckFailure(description: "No bevel") }
        bevel.kind = .bevel(width: width, segments: 6, filter: filter, angleDegrees: angle, shape: shape)
        sharing.change(.updateModifier(objectID: stools[2], modifier: bevel), in: state)
        let bevels = stools.compactMap { id -> (Double, Int)? in
            guard case .bevel(let width, let segments, _, _, _)? = state.snapshot.objects[id]?.kind.meshData?.modifiers.first?.kind else { return nil }
            return (width, segments)
        }
        try must(bevels.map(\.1) == [6, 6, 6] && Set(bevels.map(\.0)).count == 3, "three bevels get the segments and keep their widths")
        try must(sharing.context(.modifier(bevel.id), in: state).mixed.contains("bevel.width"), "the bevel width is mixed")

        // The scene list, with the rows and heights that a pointer would report.
        let drag = state.sceneDrag, table = SceneListItem.object(room.objects["Table"]!), lamp = SceneListItem.object(lamps[1])
        before = steps()
        drag.begin(stools.prefix(2).map(SceneListItem.object))
        drag.move(over: .init(item: lamp), at: 3, height: 26, in: state) {}
        try must(drag.place == .before(lamp) && drag.problem == nil && drag.hint(in: state.snapshot) == "Put 2 rows before “Lamp 2”", "the top of a row means before it")
        try must(drag.drop(in: state) && steps() == before + 1, "two rows move in one undo step")
        try must(state.snapshot.collections[room.collections["Lights"]!]?.objectIDs == [lamps[0], stools[0], stools[1], lamps[1], lamps[2]], "they are in their new place")
        drag.begin([.object(stools[2])])
        drag.move(over: .init(item: table), at: 13, height: 26, in: state) {}
        try must(drag.drop(in: state) && state.snapshot.objects[stools[2]]?.parentID == room.objects["Table"], "the middle of a row makes it the parent")
        drag.begin([table])
        drag.move(over: .init(item: .object(stools[2])), at: 13, height: 26, in: state) {}
        try must(drag.problem != nil, "a parent cannot go under its child")
        drag.leave(.object(stools[2]))
        try must(drag.place == nil && !drag.drop(in: state), "leaving the list changes nothing")
        var opened = false
        drag.begin([.object(stools[1])])
        drag.move(over: .init(item: .collection(room.collections["Cameras"]!), isClosed: true), at: 13, height: 26, in: state) { opened = true }
        try await Task.sleep(for: .milliseconds(1000))
        try must(opened, "a closed collection opens after a moment")
        before = steps()
        drag.moveOverNewCollection()
        let made = drag.dropIntoNewCollection(in: state)
        try must(made.flatMap { state.snapshot.collections[$0]?.objectIDs } == [stools[1]] && steps() == before + 1, "the New Collection button groups in one undo step")
        try must(SceneListDrag.step(table, up: true, in: state.snapshot) == nil && SceneListDrag.step(lamp, up: true, in: state.snapshot) != nil, "the menu knows the ends of a list")
    }
}
#endif
