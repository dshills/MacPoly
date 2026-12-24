#if DEBUG
import AppKit
import PolyCore
import PolyMetal
import simd

/// Interface pictures of physics on the canvas. "physics-check" also drives the real canvas with made-up events, so it needs
/// no pointer, focus or visible window. A failed check ends the run with an error.
@MainActor
extension InterfacePicture {
    /// A workshop with one of everything: a door on a hinge, a lamp on a ball joint, a drawer, a crate on a spring, a sign on a
    /// rod, a bolted shelf and a banner on pins.
    private struct Workshop {
        var ids: [String: ObjectID] = [:]
        var joints: [String: PhysicsJoint] = [:]
        subscript(_ name: String) -> ObjectID { ids[name]! }
    }

    private static func workshop(_ state: DocumentEditorState) throws -> Workshop {
        var shop = Workshop(), commands: [DocumentCommand] = [.deleteObjects(objectIDs: state.snapshot.objectOrder.filter {
            state.snapshot.objects[$0]?.kind.meshData != nil }, keepChildren: false)]
        var settings: [ObjectID: ObjectPhysics?] = [:]
        func add(_ name: String, _ mesh: MeshHandle, _ place: SIMD3<Double>, turn: Quatd = .identity, _ physics: ObjectPhysics?) {
            let object = SceneObject(name: name, collectionID: state.snapshot.rootCollectionID, transform: Transform(translation: place, rotation: turn),
                                     kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [state.snapshot.materials.keys.sorted().first])))
            commands.append(.addObject(object: object, mesh: mesh))
            shop.ids[name] = object.id
            if let physics { settings[object.id] = physics }
        }
        let still = ObjectPhysics(kind: .obstacle, shape: .box), upright = Quatd(axis: [0, 0, 1], angleRadians: .pi / 2)
        add("Wall", .cube(size: [7.4, 3, 0.12]), [0, 1.5, -0.5], still)
        add("Post", .cube(size: [0.16, 2.2, 0.16]), [-3.1, 1.1, 0], still)
        add("Door", .cube(size: [1.1, 2, 0.08]), [-2.42, 1.05, 0], .init(shape: .box, mass: 12))
        add("Bracket", .cube(size: [0.2, 0.12, 0.5]), [-0.7, 2.7, -0.2], still)
        add("Lamp", .cone(radiusBottom: 0.32, radiusTop: 0.08, height: 0.5), [-0.7, 1.75, 0], .init(shape: .hull))
        add("Cabinet", .cube(size: [1, 0.7, 0.6]), [-0.7, 0.35, 0], still)
        add("Drawer", .cube(size: [0.86, 0.3, 0.6]), [-0.7, 0.42, 0.35], .init(shape: .box))
        add("Crate", .cube(size: [0.55, 0.55, 0.55]), [0.75, 0.9, 0], .init())
        add("Hook", .torus(majorRadius: 0.14, minorRadius: 0.04), [0.75, 2.6, 0], .init(kind: .obstacle))
        add("Shelf", .cube(size: [1, 0.08, 0.4]), [2.0, 1.2, -0.1], .init(shape: .box))
        add("Ball", .uvSphere(radius: 0.24, segments: 24, rings: 16), [2.0, 1.48, -0.1], .init(shape: .sphere))
        add("Barrel", .cylinder(radius: 0.28, height: 0.8), [2.0, 0.4, 0.2], .init(shape: .cylinder))
        add("Pendulum", .uvSphere(radius: 0.18, segments: 24, rings: 16), [3.0, 0.8, 0.1], .init(shape: .sphere))
        add("Beam", .cube(size: [0.5, 0.12, 0.12]), [3.0, 2.7, 0.1], still)
        try state.checkedCommit(.batch(commands: commands, label: "Set Up Picture"))
        func join(_ name: String, _ kind: PhysicsJoint.Kind, _ a: String, _ b: String?, at place: SIMD3<Double>, turn: Quatd = .identity,
                  _ change: (inout PhysicsJoint) -> Void = { _ in }) {
            var joint = PhysicsJoint(name: name, kind: kind, first: shop[a], second: b.map { shop[$0] })
            joint.setPose(position: place, rotation: turn, on: state.snapshot.worldMatrix(objectID: shop[a]))
            change(&joint)
            shop.joints[name] = joint
        }
        join("Door Hinge", .hinge, "Door", "Post", at: [-2.99, 1.3, 0], turn: upright) { $0.lowerLimit = -.pi * 0.6; $0.upperLimit = 0 }
        join("Lamp Swivel", .ball, "Lamp", "Bracket", at: [-0.7, 2.45, 0], turn: upright.inverse) { $0.upperLimit = 0.5 }
        join("Drawer Slide", .slider, "Drawer", "Cabinet", at: [-0.7, 0.42, 0.66], turn: Quatd(axis: [0, 1, 0], angleRadians: -.pi / 2)) {
            $0.lowerLimit = 0; $0.upperLimit = 0.5
        }
        join("Crate Spring", .spring, "Hook", "Crate", at: [0.75, 2.46, 0]) { $0.secondPosition = [0, 0.275, 0] }
        join("Shelf Bolt", .fixed, "Shelf", "Wall", at: [2.0, 1.2, -0.35])
        join("Pendulum Rod", .distance, "Beam", "Pendulum", at: [3.0, 2.62, 0.1]) { $0.upperLimit = 2.1 }
        try state.checkedCommit(.setObjectPhysics(settings: settings))
        let order = ["Door Hinge", "Lamp Swivel", "Drawer Slide", "Crate Spring", "Shelf Bolt", "Pendulum Rod"]
        try state.checkedCommit(.setScenePhysics(world: .init(), joints: order.compactMap { shop.joints[$0] }))
        return shop
    }

    private static func look(_ state: DocumentEditorState, at names: [String]? = nil, _ shop: Workshop, yaw: Double = 0.32, pitch: Double = 0.2, margin: Double = 0.06) {
        state.editorCamera.yaw = yaw
        state.editorCamera.pitch = pitch
        let bounds = state.evaluatedBounds(names.map { $0.map { shop[$0] } } ?? Array(shop.ids.values))
        state.editorCamera.frame(bounds: bounds, marginFraction: margin, aspectRatio: state.viewportAspectRatio)
        state.reevaluateScene()
    }

    private static func choose(_ state: DocumentEditorState, _ ids: [ObjectID]) {
        state.updateSelection { $0.selectedObjectIDs = ids; $0.activeObjectID = ids.last }
    }

    private static func workshopPicture(_ name: String, _ appearance: StudioAppearance = .dark,
                                _ prepare: @escaping @MainActor (DocumentEditorState, Workshop) throws -> Void) -> InterfacePicture {
        InterfacePicture("physics-canvas-\(name)", appearance: appearance) { controller in
            let state = controller.macPolyDocument.editorState, shop = try workshop(state)
            state.activeGizmoTool = .select
            try prepare(state, shop)
        }
    }

    private static func banner(_ state: DocumentEditorState) throws {
        let base = try MeshHandle.plane(width: 2.4, depth: 1.5).applyTransform(
            Transform(translation: [0, 1.5, 0], rotation: Quatd(axis: [1, 0, 0], angleRadians: .pi / 2)).matrix).get().mesh
        let sheet = try base.applySubdivide(levels: 4, preserveBoundaries: true, pinBoundaryCorners: true).get().mesh
        let id = state.addForPicture("Banner", sheet)
        let top = sheet.vertices.map { $0.position.y }.max() ?? 0
        let pins = sheet.vertices.filter { $0.position.y > top - 1e-6 }.map(\.id).sorted()
        var fabric = PhysicsFabric()
        fabric.pinnedVertexIDs = pins
        try state.checkedCommit(.setObjectPhysics(settings: [id: ObjectPhysics(kind: .cloth, fabric: fabric)]))
        choose(state, [id])
        state.editorCamera.yaw = 0.4
        state.editorCamera.pitch = 0.2
        state.frameSelection()
    }

    static var physicsCanvas: [InterfacePicture] {
        [StudioAppearance.dark, .light].flatMap { look -> [InterfacePicture] in
            let suffix = look == .light ? "-light" : ""
            return [
                workshopPicture("scene" + suffix, look) { state, shop in Self.look(state, shop) },
                workshopPicture("all" + suffix, look) { state, shop in
                    choose(state, shop.ids.filter { $0.key != "Wall" }.map(\.value).sorted())
                    Self.look(state, shop)
                },
                workshopPicture("hinge" + suffix, look) { state, shop in
                    choose(state, [shop["Door"]])
                    state.selectedPhysicsJointID = shop.joints["Door Hinge"]?.id
                    state.activeGizmoTool = .rotate
                    Self.look(state, at: ["Door", "Post"], shop)
                },
                InterfacePicture("physics-canvas-pins" + suffix, appearance: look) { try banner($0.macPolyDocument.editorState) }
            ]
        } + [
            // A smaller window, where the joint starts below the visible part of the inspector.
            InterfacePicture("physics-canvas-reveal", size: NSSize(width: 1440, height: 760), settle: 1500) { controller in
                let state = controller.macPolyDocument.editorState, shop = try workshop(state)
                choose(state, [shop["Door"]])
                look(state, at: ["Door", "Post"], shop)
                try await Task.sleep(for: .milliseconds(600))
                state.selectedPhysicsJointID = shop.joints["Door Hinge"]?.id
            },
            workshopPicture("move") { state, shop in
                choose(state, [shop["Lamp"]])
                state.selectedPhysicsJointID = shop.joints["Lamp Swivel"]?.id
                state.activeGizmoTool = .translate
                look(state, at: ["Lamp", "Bracket"], shop)
            },
            workshopPicture("spring") { state, shop in
                choose(state, [shop["Crate"]])
                state.selectedPhysicsJointID = shop.joints["Crate Spring"]?.id
                state.activeGizmoTool = .translate
                look(state, at: ["Crate", "Hook"], shop)
            },
            InterfacePicture("physics-canvas-pins-edit") { controller in
                let state = controller.macPolyDocument.editorState
                try banner(state)
                state.setInteractionMode(.edit)
            },
            InterfacePicture("physics-canvas-check", settle: 600) { try await checkPhysics($0) }
        ]
    }

    // MARK: - Checks

    private static func checkPhysics(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState, shop = try workshop(state), tool = state.physicsCanvas
        func pause() async throws {
            // The undo manager gathers the changes of one event, so each pause sends the app an empty one.
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                              context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(event, atStart: false) }
            try await Task.sleep(for: .milliseconds(300))
        }
        func joint(_ name: String) -> PhysicsJoint? { state.committedSnapshot.physics?.joints.first { $0.id == shop.joints[name]?.id } }
        func world(_ name: String) -> SIMD3<Double> {
            guard let j = joint(name) else { return .zero }
            return j.pose(on: state.snapshot.worldMatrix(objectID: j.first))?.position ?? .zero
        }
        func key(_ code: UInt16, _ text: String) throws {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                               windowNumber: controller.window?.windowNumber ?? 0, context: nil, characters: text,
                                               charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) else {
                throw CheckFailure(description: "No key")
            }
            try canvas(controller).keyDown(with: event)
        }
        /// Presses, moves and lets go, in points from a place in the scene.
        func drag(from start: SIMD3<Double>, by steps: [NSPoint], release: Bool = true) async throws {
            let (view, place) = try await aim(start, controller)
            func send(_ type: NSEvent.EventType, _ at: NSPoint) {
                guard let event = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: 0, windowNumber: view.window?.windowNumber ?? 0,
                                                     context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
                switch type {
                case .leftMouseDown: view.mouseDown(with: event)
                case .leftMouseDragged: view.mouseDragged(with: event)
                default: view.mouseUp(with: event)
                }
            }
            send(.leftMouseDown, place)
            for step in steps { send(.leftMouseDragged, NSPoint(x: place.x + step.x, y: place.y + step.y)) }
            if release, let last = steps.last { send(.leftMouseUp, NSPoint(x: place.x + last.x, y: place.y + last.y)) }
        }
        state.activeGizmoTool = .select
        look(state, shop, yaw: 0, pitch: 0)
        try await pause()

        // Clicking.
        for name in ["Door Hinge", "Lamp Swivel", "Shelf Bolt", "Pendulum Rod", "Crate Spring", "Drawer Slide"] {
            state.clearSelection()
            try await click(world(name), controller)
            try check(tool.selected(in: state)?.name == name, "a click selects \(name)")
            try check(state.selection.selectedObjectIDs == [joint(name)!.first], "with the object it belongs to")
            try check(state.selectionSummaryText == "Joint: \(name)", "the guide line names it")
        }
        choose(state, [shop["Post"]])
        try check(state.selectedPhysicsJointID == nil, "choosing an object lets go of the joint")
        try await click(world("Door Hinge"), controller)
        try check(state.selection.selectedObjectIDs == [shop["Post"]], "a joint of the selected object keeps that object")
        try key(53, "\u{1B}")
        try check(state.selectedPhysicsJointID == nil && state.selection.selectedObjectIDs == [shop["Post"]], "Escape lets go of the joint")
        state.overlayOptions.showPhysics = false
        try await click(world("Shelf Bolt"), controller)
        try check(state.selectedPhysicsJointID == nil && state.physicsCanvas.overlay(in: state, backdrop: nil) == nil, "hidden joints take no clicks")
        state.overlayOptions.showPhysics = true

        // Moving with the handles.
        try await click(world("Door Hinge"), controller)
        state.setActiveGizmoTool(.translate)
        try await pause()
        let before = joint("Door Hinge")!, from = world("Door Hinge"), revision = state.snapshot.revision
        guard let camera = state.currentPacket?.activeCamera else { throw CheckFailure(description: "No camera") }
        let size = SIMD2(Double(state.viewportSizePoints.width), Double(state.viewportSizePoints.height))
        let reach = GizmoController.gizmoWorldScale(pivotWorld: from, camera: camera, viewportSizePoints: size)
        let door = state.snapshot.worldMatrix(objectID: shop["Door"])
        try await drag(from: from + [0, reach * 0.75, 0], by: [NSPoint(x: 0, y: 30), NSPoint(x: 0, y: 60)], release: false)
        try check(state.activeGizmoDrag != nil && tool.selected(in: state)!.position != before.position && joint("Door Hinge") == before, "a drag is only shown")
        try key(53, "\u{1B}")
        try check(state.activeGizmoDrag == nil && tool.selected(in: state) == before && state.snapshot.revision == revision, "Escape cancels it")
        try await drag(from: from + [0, reach * 0.75, 0], by: [NSPoint(x: 0, y: 30), NSPoint(x: 0, y: 60)])
        var moved = world("Door Hinge")
        try check(moved.y > from.y + 0.05 && abs(moved.x - from.x) < 1e-6 && abs(moved.z - from.z) < 1e-6, "the arrow moves it along one axis")
        try check(joint("Door Hinge")!.rotation == before.rotation, "and does not turn it")
        try check(state.snapshot.worldMatrix(objectID: shop["Door"]) == door, "the door stays where it is")
        try check(state.snapshot.revision == revision + 1, "in one change")
        try await pause()
        state.performUndo()
        try await pause()
        try check(joint("Door Hinge") == before, "and one undo step")

        // Snapping to the grid, then turning.
        let snaps = state.snapSettings
        state.snapSettings.enabled = true
        state.snapSettings.targets = [.grid]
        state.snapSettings.gridIncrementMeters = 0.25
        try await drag(from: from + [0, reach * 0.75, 0], by: [NSPoint(x: 0, y: 30), NSPoint(x: 0, y: 60)])
        moved = world("Door Hinge")
        let steps = [moved.y / 0.25, (moved.y - from.y) / 0.25]
        try check(moved.y > from.y && steps.contains { abs($0 - $0.rounded()) < 1e-6 }, "it snaps like an object")
        state.snapSettings = snaps
        state.setActiveGizmoTool(.rotate)
        try await pause()
        let place = joint("Door Hinge")!
        let ring = world("Door Hinge") + simd_normalize([1, 1, 0]) * GizmoController.gizmoWorldScale(pivotWorld: world("Door Hinge"), camera: camera, viewportSizePoints: size)
        try await drag(from: ring, by: [NSPoint(x: -20, y: 20), NSPoint(x: -45, y: 30)])
        try check(joint("Door Hinge")!.position == place.position && joint("Door Hinge")!.rotation.angularDistanceDegrees(to: place.rotation) > 5, "a ring turns it in place")

        // A spring has two ends to move and no direction to turn.
        func springEnd() -> SIMD3<Double> { state.snapshot.worldMatrix(objectID: shop["Crate"]).transformPoint(joint("Crate Spring")!.secondPosition!) }
        let spring = joint("Crate Spring")!, low = springEnd()
        state.setActiveGizmoTool(.select)
        try await click(low, controller)
        try check(tool.holdsEnd(in: state) && tool.selected(in: state)?.id == spring.id, "a click on the far end holds it")
        try key(14, "e")
        try check(state.activeGizmoTool == .rotate && state.computeCurrentPivotWorld() == nil, "a spring has no rings")
        state.setActiveGizmoTool(.translate)
        try await pause()
        try check(state.computeCurrentPivotWorld().map { simd_distance($0, low) < 1e-6 } == true, "the arrows stand on that end")
        try await drag(from: low + [0, reach * 0.75, 0], by: [NSPoint(x: 0, y: 20), NSPoint(x: 0, y: 40)])
        try check(springEnd().y > low.y + 0.03 && joint("Crate Spring")!.position == spring.position, "only that end moves")
        try await pause()
        state.performUndo()
        try await pause()
        try check(joint("Crate Spring") == spring, "in one undo step")
        state.setActiveGizmoTool(.select)
        try await click(world("Crate Spring"), controller)
        try check(tool.selected(in: state)?.id == spring.id && !tool.holdsEnd(in: state), "a click on the near end holds that one")
        try await click(world("Door Hinge"), controller)

        // Keys that would move the object behind the joint.
        try key(5, "g")
        try check(state.modalSession == nil && state.activeGizmoTool == .translate, "G brings up the arrows")
        try key(1, "s")
        try check(state.modalSession == nil, "S has nothing to resize")
        state.clearStatus()

        // Deleting.
        let count = state.snapshot.objects.count
        try key(51, "\u{7F}")
        try check(joint("Door Hinge") == nil && state.snapshot.objects.count == count && state.selectedPhysicsJointID == nil, "Delete removes only the joint")
        try await pause()
        state.performUndo()
        try await pause()
        try check(joint("Door Hinge") != nil, "and undo brings it back")

        // Stages and modes without joints.
        state.selectedPhysicsJointID = shop.joints["Shelf Bolt"]?.id
        choose(state, [shop["Shelf"]])
        state.setInteractionMode(.edit)
        try check(state.physicsCanvas.overlay(in: state, backdrop: nil) == nil, "Edit mode shows no joints or shapes")
        state.setInteractionMode(.object)
        state.setWorkspace(.render)
        try check(state.physicsCanvas.overlay(in: state, backdrop: nil) == nil && state.buildOverlayContext().physics == nil, "the shot shows none of it")
        state.setWorkspace(.model)
        print("PHYSICS CHECKS PASSED")
    }
}

@MainActor
private extension DocumentEditorState {
    func checkedCommit(_ command: DocumentCommand) throws {
        guard commit(command) else { throw InterfacePicture.CheckFailure(description: "Could not set up the picture: \(statusBannerMessage ?? "")") }
    }

    func clearStatus() { statusBannerMessage = nil }

    func addForPicture(_ name: String, _ mesh: MeshHandle) -> ObjectID {
        let old = snapshot.objectOrder.filter { snapshot.objects[$0]?.kind.meshData != nil }
        let object = SceneObject(name: name, collectionID: snapshot.rootCollectionID,
                                 kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [snapshot.materials.keys.sorted().first])))
        _ = commit(.batch(commands: [.deleteObjects(objectIDs: old, keepChildren: false), .addObject(object: object, mesh: mesh)], label: "Set Up Picture"))
        return object.id
    }
}
#endif
