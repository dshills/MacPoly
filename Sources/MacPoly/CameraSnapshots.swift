#if DEBUG
import AppKit
import PolyCore
import SwiftUI
import simd

/// Interface pictures of the camera view and panel: a portrait in front of a street of lights.
@MainActor
extension InterfacePicture {
    private static func portrait(_ state: DocumentEditorState, focused: Bool = true, guides: Set<CameraGuide> = [.thirds]) throws -> ObjectID {
        var commands: [DocumentCommand] = [.deleteObjects(objectIDs: state.snapshot.objectOrder.filter {
            state.snapshot.objects[$0]?.kind.meshData != nil || state.snapshot.objects[$0]?.kind.cameraData != nil }, keepChildren: false)]
        var ids: [String: ObjectID] = [:]
        func material(_ name: String, _ color: SIMD3<Double>, roughness: Double = 0.6, glow: Double = 0) -> MaterialID {
            var item = MaterialResource(name: name, baseColorFactor: SIMD4(color, 1))
            item.roughnessFactor = roughness
            item.metallicFactor = 0
            if glow > 0 { item.emissiveFactor = color * glow }
            commands.append(.createMaterial(material: item))
            return item.id
        }
        func add(_ name: String, _ mesh: MeshHandle, _ place: SIMD3<Double>, scale: SIMD3<Double> = .one, _ look: MaterialID) {
            let object = SceneObject(name: name, collectionID: state.snapshot.rootCollectionID, transform: Transform(translation: place, scale: scale),
                                     kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [look])))
            commands.append(.addObject(object: object, mesh: mesh))
            ids[name] = object.id
        }
        func ball(_ radius: Double) -> MeshHandle { .uvSphere(radius: radius, segments: 48, rings: 32) }
        let skin = material("Skin", [0.78, 0.5, 0.36], roughness: 0.5), coat = material("Coat", [0.08, 0.2, 0.34], roughness: 0.8)
        let hair = material("Hair", [0.05, 0.035, 0.03], roughness: 0.7), eye = material("Eye", [0.02, 0.02, 0.03], roughness: 0.1)
        add("Face", ball(0.12), [0, 1.62, 0], scale: [0.86, 1.12, 0.95], skin)
        add("Nose", ball(0.018), [0, 1.605, 0.117], scale: [0.8, 1.4, 1], skin)
        add("Hair", ball(0.13), [0, 1.665, -0.02], scale: [0.92, 1, 0.95], hair)
        add("Left Eye", ball(0.014), [-0.04, 1.64, 0.1], eye)
        add("Right Eye", ball(0.014), [0.04, 1.64, 0.1], eye)
        add("Neck", .cylinder(radius: 0.05, height: 0.2), [0, 1.44, -0.01], skin)
        add("Coat", ball(0.24), [0, 1.2, -0.02], scale: [1, 0.95, 0.6], coat)
        add("Ground", .plane(width: 40, depth: 40), [0, 0, -14], material("Street", [0.05, 0.05, 0.06], roughness: 0.35))
        let lamps = [material("Warm Light", [1, 0.62, 0.25], glow: 2.4), material("Cool Light", [0.3, 0.65, 1], glow: 2.2), material("Red Light", [1, 0.2, 0.22], glow: 2.2)]
        for row in 0..<7 {
            for side in [-1.0, 1] {
                add("Lamp \(row)\(side < 0 ? "L" : "R")", ball(0.09), [side * (0.75 + Double(row) * 0.42), 1.5 + Double((row * 5) % 4) * 0.24, -3 - Double(row) * 1.5],
                    lamps[(row + (side < 0 ? 0 : 1)) % 3])
            }
        }
        try state.setUp(.batch(commands: commands, label: "Set Up Picture"))
        var data = CameraData(projection: .perspective(focalLengthMM: 85))
        data.viewfinder.guides = guides
        if focused { data.optics.focus = CameraFocus(distance: 1.9, objectID: ids["Face"], localPoint: [0, 0, 0.1], fStop: 1.8) }
        let camera = SceneObject(name: "Portrait", collectionID: state.snapshot.rootCollectionID,
                                 transform: CameraMath.cameraWorldTransform(eye: [0.24, 1.6, 1.95], target: [0.13, 1.53, 0]), kind: .camera(data))
        try state.setUp(.batch(commands: [.addObject(object: camera), .setActiveCamera(camera.id), .selectObjects(ids: [camera.id])], label: "Set Up Picture"))
        state.shadingMode = .sceneLit
        state.lookThrough(camera.id)
        return camera.id
    }

    private static func view(_ name: String, _ appearance: StudioAppearance = .dark, size: NSSize = NSSize(width: 1728, height: 1080),
                             stage: WorkspaceKind? = nil, _ prepare: @escaping @MainActor (DocumentEditorState, ObjectID) throws -> Void = { _, _ in }) -> InterfacePicture {
        InterfacePicture("camera-\(name)", size: size, appearance: appearance, settle: 2500, stage: stage) { controller in
            let state = controller.macPolyDocument.editorState
            try prepare(state, try portrait(state))
        }
    }

    /// The camera sections in a window of their own, tall enough for all of them.
    private static func panel(_ name: String, light: Bool = false) -> InterfacePicture {
        InterfacePicture("camera-panel-\(name)", size: NSSize(width: 1024, height: 1100), appearance: light ? .light : .dark, settle: 1500) { controller in
            let state = controller.macPolyDocument.editorState, id = try portrait(state)
            UserPreferences.shared.defaults.set(true, forKey: "macpoly.section.open.Camera View")
            guard case .camera(var data)? = state.snapshot.objects[id]?.kind else { return }
            data.viewfinder.backdrops = [CameraBackdrop(name: "Street at night", source: .movie(path: "/Movies/Street at night.mov"), opacity: 0.8)]
            data.optics.shiftY = 0.2
            try state.setUp(.updateCamera(objectID: id, camera: data))
            let palette = state.preferences.appearance.palette(scheme: light ? .light : .dark)
            let host = NSHostingController(rootView: ScrollView {
                VStack(spacing: 0) { CameraInspector(editor: state, id: id, camera: data, showsSensor: true) }.padding(10)
            }
                .frame(width: 280, height: 1060).background(palette.sidebar).environment(\.studioColors, palette).tint(palette.accent))
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.borderless]
            window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 30, y: InterfaceSnapshots.origin.y + 20, width: 280, height: 1060), display: true)
            window.isReleasedWhenClosed = false
            window.orderFront(nil)
        }
    }

    /// A focus pull, whose keys show in the timeline.
    private static func keyFocus(_ state: DocumentEditorState, _ id: ObjectID) throws {
        state.cameraView.addFocusKey(id, in: state)
        state.currentFrame = 24
        state.cameraView.setDistance(5, for: id, in: state)
        guard state.cameraView.focusCurve(id, in: state)?.keys.count == 2 else { throw CheckFailure(description: "No focus keys") }
        state.currentFrame = 12
    }

    static let cameras: [InterfacePicture] = [
        view("view"), view("view-light", .light), view("view-small", size: NSSize(width: 1024, height: 700)),
        view("view-small-light", .light, size: NSSize(width: 1024, height: 700)),
        view("sharp") { state, id in
            guard case .camera(var data)? = state.snapshot.objects[id]?.kind else { return }
            data.optics.focus = nil
            data.viewfinder.guides = []
            try state.setUp(.updateCamera(objectID: id, camera: data))
        },
        view("render-quality", stage: .render) { state, _ in state.renderEngine = .pathTracer },
        view("render-quality-light", .light, size: NSSize(width: 1024, height: 700), stage: .render) { state, _ in state.renderEngine = .pathTracer },
        view("choosing") { state, id in state.cameraView.chooseFocus(for: id, in: state) },
        view("animate-small", size: NSSize(width: 1024, height: 703), stage: .animate) { state, id in try keyFocus(state, id) },
        view("animate-light", .light, stage: .animate) { state, id in try keyFocus(state, id) },
        panel("dark"), panel("light", light: true),
        InterfacePicture("camera-check", settle: 1500) { try await checkCamera($0) }
    ]

    /// Drives the real canvas with made-up events, so it needs no pointer, focus or visible window.
    private static func checkCamera(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState, tool = state.cameraView
        let id = try portrait(state, focused: false, guides: [])
        func pause() async throws {
            // The undo manager gathers the changes of one event, so each pause sends the app an empty one.
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                              context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(event, atStart: false) }
            try await Task.sleep(for: .milliseconds(300))
        }
        func data() throws -> CameraData {
            guard case .camera(let data)? = state.committedSnapshot.objects[id]?.kind else { throw CheckFailure(description: "No camera") }
            return data
        }
        func place() -> SIMD3<Double> { state.committedSnapshot.objects[id]?.transform.translation ?? .zero }
        let face = SIMD3(0, 1.62, 0.114)
        guard let subject = state.snapshot.objects.values.first(where: { $0.name == "Face" })?.id else { throw CheckFailure(description: "No face") }
        try await pause()

        // A soft background without typing a number.
        let steps = state.history.undoCount
        tool.chooseFocus(for: id, in: state)
        try await click(face + [0.045, -0.04, -0.01], controller)
        guard let focus = try data().optics.focus else { throw CheckFailure(description: "Check failed: a click sets the focus") }
        try check(focus.isEnabled && focus.objectID == subject, "the focus is on the face")
        try check(focus.fStop <= 2.8 && tool.focusing == nil, "the background is soft at once and the tool is done")
        try check(state.history.undoCount == steps + 1, "one click is one undo step")
        guard let near = tool.liveDistance(id, in: state) else { throw CheckFailure(description: "No distance") }
        try check(abs(near - 1.85) < 0.12, "the focus is as far as the face, not \(near)")
        try check(state.buildOverlayContext().showsCameraBlur, "the canvas shows the blur")

        try await pause()

        // The focus follows the object.
        guard let forward = state.currentPacket?.activeCamera.forward, var spot = state.snapshot.objects[subject]?.transform else { throw CheckFailure(description: "No face") }
        spot.translation -= forward * 0.4
        try state.setUp(.setTransform(objectID: subject, transform: spot))
        try check(abs((tool.liveDistance(id, in: state) ?? 0) - near + 0.4) < 1e-6, "the focus follows the face")
        try await pause()
        state.performUndo()
        try await pause()

        // Escape, and a click on nothing.
        tool.chooseFocus(for: id, in: state)
        guard let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: controller.window?.windowNumber ?? 0,
                                            context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53) else {
            throw CheckFailure(description: "No key")
        }
        try canvas(controller).keyDown(with: escape)
        try check(tool.focusing == nil && state.editorCamera.activeSceneCameraID == id, "Escape stops choosing and keeps the camera view")

        // A focus pull: a key here, then a click at another frame adds one more.
        tool.addFocusKey(id, in: state)
        try check(tool.focusCurve(id, in: state)?.keys.count == 1, "Key Focus adds a key, and a clip when there is none")
        state.currentFrame = 24
        tool.chooseFocus(for: id, in: state)
        guard let lamp = state.snapshot.objects.values.first(where: { $0.name == "Coat" })?.transform.translation else { throw CheckFailure(description: "No coat") }
        try await click(lamp + [0, 0.05, 0.14], controller)
        try check(tool.focusCurve(id, in: state)?.keys.count == 2, "setting focus at another frame adds a key")
        // The numbers above the picture follow playback, and tell the interface each time.
        try await pause()
        tool.setDistance(6, for: id, in: state)
        let bar = CameraViewfinderBar(editor: state, id: id, camera: try data())
        state.currentFrame = 0
        var seen: Set<String> = [], told = 0
        state.startPlayback()
        for _ in 0..<20 {
            let text = withObservationTracking { bar.readout } onChange: { MainActor.assumeIsolated { told += 1 } }
            seen.insert(text)
            try await Task.sleep(for: .milliseconds(80))
        }
        state.stopPlayback()
        print("CHECK readout while playing: \(seen.count) different, \(told) changes: \(seen.sorted().joined(separator: " | "))")
        try check(seen.count > 4 && told > 4, "the focus distance above the picture follows playback")
        state.currentFrame = 24
        try await pause()
        state.performUndo()
        try await pause()

        // Moving with the view.
        let still = place()
        state.runCameraCommand("moveWithView")
        try check(try data().lockedToView, "Move with View turns on")
        try await pause()
        let moves = state.history.undoCount
        for _ in 0..<4 { state.navigateCamera { $0.orbit(deltaX: 12, deltaY: 2) }; state.reevaluateScene() }
        let live = state.currentPacket?.activeCamera.position ?? .zero
        state.syncLockedCameraIfNeeded()
        try check(simd_distance(place(), still) > 0.02 && simd_distance(place(), live) < 1e-4, "orbiting moves the camera to where it was shown")
        try check(state.editorCamera.activeSceneCameraID == id && state.history.undoCount == moves + 1, "in one undo step, still in the camera view")
        state.runCameraCommand("moveWithView")
        let parked = place()
        state.navigateCamera { $0.orbit(deltaX: 12, deltaY: 2) }
        state.syncLockedCameraIfNeeded()
        try check(place() == parked && state.editorCamera.activeSceneCameraID == nil, "otherwise orbiting leaves the camera")

        // A camera from the current view, guides and a background.
        state.reevaluateScene()
        let eye = state.currentPacket?.activeCamera.position ?? .zero
        state.runCameraCommand("fromView")
        guard let fresh = state.editorCamera.activeSceneCameraID, fresh != id else { throw CheckFailure(description: "Check failed: a new camera is in view") }
        try check(simd_distance(state.snapshot.objects[fresh]?.transform.translation ?? .zero, eye) < 1e-6, "the new camera sees the same view")
        state.runCameraCommand("guides")
        try check(state.snapshot.objects[fresh]?.kind.cameraData?.viewfinder.guides == [.thirds], "guides turn on")
        state.setWorkspace(.render)
        try check(!state.buildOverlayContext().showsCameraBlur, "the Quick shot stays as sharp as it renders")
        state.setWorkspace(.model)

        // A drag shows every step at once and is one undo step.
        try await pause()
        if var data = state.snapshot.objects[fresh]?.kind.cameraData {
            let before = state.history.undoCount, spot = state.currentPacket?.activeCamera
            state.cameraView.drag(true, in: state)
            for step in 1...5 {
                data.optics.shiftX = Double(step) * 0.02
                state.cameraView.change(fresh, to: data, in: state)
            }
            try check(state.history.undoCount == before && state.currentPacket?.activeCamera != spot, "a drag shows in the picture before letting go")
            state.cameraView.drag(false, in: state)
            try check(state.history.undoCount == before + 1 && state.committedSnapshot.objects[fresh]?.kind.cameraData?.optics.shiftX == 0.1, "a drag is one undo step")
            try await pause()
            state.performUndo()
            try check(state.committedSnapshot.objects[fresh]?.kind.cameraData?.optics.shiftX == 0, "one undo takes the drag back")
        }

        // A level saved without changes is the one shown, also when a built-in one is the same.
        state.pathTracerSettings = RealisticPreset.builtIn[0].applied(to: state.pathTracerSettings)
        RealisticPresetStore.save("Mini", state.pathTracerSettings)
        func level() -> String? {
            RealisticPreset.shown(for: state.pathTracerSettings, in: RealisticPreset.builtIn + RealisticPresetStore.own,
                                  chosen: UserPreferences.shared.defaults.string(forKey: RealisticPresetStore.chosenKey) ?? "")?.name
        }
        try check(level() == "Mini", "a saved level stays chosen")
        RealisticPresetStore.own = RealisticPresetStore.own.filter { $0.name != "Mini" }
        try check(level() == "Draft", "deleting it goes back to the built-in level")

        // The menu bar leaves the final shot alone. The Render stage takes it. Both look through the new camera, in one undo step.
        for takesShot in [false, true] {
            try await pause()
            let before = state.committedSnapshot, steps = state.history.undoCount
            if takesShot { state.setWorkspace(.render); state.addCameraHere(takingShot: true) } else { controller.addCameraAction(nil) }
            let added = Set(state.committedSnapshot.objects.keys).subtracting(before.objects.keys)
            guard added.count == 1, let camera = added.first else { throw CheckFailure(description: "Check failed: one camera is added") }
            try check(state.editorCamera.activeSceneCameraID == camera, "the added camera is in view")
            try check(before.renderSettings.activeCameraID != nil, "a camera already takes the final shot")
            try check(state.committedSnapshot.renderSettings.activeCameraID == (takesShot ? camera : before.renderSettings.activeCameraID),
                      takesShot ? "the Render stage's camera takes the final shot" : "the menu bar keeps the final shot")
            try check(state.history.undoCount == steps + 1, "adding a camera is one undo step")
            try await pause()
            state.performUndo()
            try check(state.committedSnapshot.semanticHash() == before.semanticHash(), "one undo takes it back")
            try check(state.editorCamera.activeSceneCameraID == nil, "Shot View goes out together with the camera")
            state.setWorkspace(.model)
        }
        print("CAMERA CHECKS PASSED")
    }
}

@MainActor
private extension DocumentEditorState {
    func setUp(_ command: DocumentCommand) throws {
        guard commit(command) else { throw InterfacePicture.CheckFailure(description: "Could not set up the picture: \(statusBannerMessage ?? "")") }
    }
}
#endif
