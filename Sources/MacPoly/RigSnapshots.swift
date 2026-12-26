#if DEBUG
import AppKit
import SwiftUI
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyMetal
import PolyStorage
import simd

/// Interface pictures of the rig tools. "rig-check" also drives the real canvas with made-up events,
/// so it needs no pointer, focus or visible window. A failed check ends the run with an error.
@MainActor
extension InterfacePicture {
    private static func expect(_ condition: Bool, _ what: String) throws {
        guard condition else { throw CheckFailure(description: "Check failed: \(what)") }
    }

    private static func firstCharacter(_ controller: StudioWindowController, light: Bool) throws {
        // A first figure beside the shape that is there. Below it, the buttons of the inspector at their usual width.
        let state = controller.macPolyDocument.editorState, before = state.snapshot.objects.count
        state.addCharacter(.hero)
        let scene = state.snapshot, quiet = scene.quietHelpers
        guard let hero = scene.objects.values.first(where: { $0.kind.meshData?.skinBinding != nil }) else { return try expect(false, "a figure in the scene") }
        try expect(hero.transform.translation != .zero, "the figure stands beside the cube")
        let quietRows = SceneTreeIndex(scene, filter: .init(), selected: [], showsHelpers: false), all = SceneTreeIndex(scene, filter: .init(), selected: [])
        let few: Int = quietRows.total, every: Int = all.total
        try expect(few == before + 1, "helpers stay out of the list until somebody poses")
        try expect(every == few && all.rows.count == quietRows.rows.count + quiet.count && !quiet.isEmpty, "posing lists them, and a figure still counts as one thing")
        try expect(few == scene.countedObjects, "the list and the status bar count the same")
        try expect(state.shadingMode != .solid, "a first figure shows its colors")
        state.selectAll()
        try expect(state.selection.selectedObjectIDs.count == few, "Select All takes \(state.selection.selectedObjectIDs.count) of \(few) things")
        // The window's undo manager joins everything that happens between two events, and here there are none.
        let manager = state.undoManager
        state.undoManager = nil
        defer { state.undoManager = manager }
        let first = state.boxes(of: [hero.id])[hero.id] ?? .empty
        state.duplicate([hero.id], linked: false)
        let copy = state.selection.activeObjectID, second = copy.flatMap { state.boxes(of: [$0])[$0] } ?? .empty
        try expect(second.isValid && second.min.x >= first.max.x, "a copy stands beside the first figure")
        try expect(copy.flatMap { state.snapshot.objects[$0]?.name } == "Hero.001", "the copy has a number")
        state.duplicate([hero.id], linked: false)
        let third = state.selection.activeObjectID.flatMap { state.boxes(of: [$0])[$0] } ?? .empty
        try expect(third.isValid && third.min.x >= second.max.x, "the next copy does not stand in the one before")
        state.performUndo()
        state.performUndo()
        try expect(state.snapshot.objects.count == scene.objects.count, "each copy is one step to undo")
        state.updateSelection { $0.selectedObjectIDs = [hero.id]; $0.activeObjectID = hero.id }
        let search = SceneTreeIndex(scene, filter: .init(query: "IK"), selected: [], showsHelpers: false)
        try expect(search.matched == quiet.count, "a search finds the helpers")
        let more = try scene.humanMovesCommand(.init(moves: [.idle, .frontFlip], replaces: true), skeletonID: scene.skeletons.keys.first!)
        let isAdded = state.addMoves(more), label = state.undoLabel ?? "", shown = state.snapshot.renderSettings.activeClipID
        try expect(isAdded && label == "Add Moves", "moves are added in one step, not \(label)")
        let flip = more.moves.first { $0.motion.move == .frontFlip }
        try expect(shown != nil && shown == flip?.clipID, "the move that is new is shown, not one that was there")
        try expect(state.isPlaying, "and it plays")
        let still = state.evaluatedBounds([hero.id]), moving = state.boundsInMotion([hero.id])
        try expect(moving.max.y > still.max.y + 0.2 && moving.max.y < still.max.y * 2.5, "framing leaves room for the top of the flip: \(moving.max.y) over \(still.max.y)")
        // Framed while it stood still. Then the move begins, and the timeline takes a part of the canvas.
        state.stopPlayback()
        state.frameSelection()
        state.startPlayback()
        let whole = state.viewportSizePoints, part = CGSize(width: whole.width, height: whole.height * 0.6)
        state.resizeCanvas(to: part, from: whole)
        try expect(state.isInView([hero.id], inMotion: true), "the top of the flip stays in view when the timeline opens")
        state.resizeCanvas(to: whole, from: nil)
        state.performUndo()
        let now = state.snapshot
        try expect(now.clips == scene.clips && now.renderSettings == scene.renderSettings,
                   "one undo takes them back: \(now.clips.count) of \(scene.clips.count) clips, next \(state.undoLabel ?? "nothing"), clip \(now.renderSettings.activeClipID == scene.renderSettings.activeClipID)")
        guard let run = scene.clips.values.first(where: { $0.name.hasSuffix("Run") }) else { return try expect(false, "a run") }
        state.showClip(run.id)
        try expect(state.undoLabel == "Show \(run.name)", "undo names the clip that was shown")
        state.frameVisibleScene()
        let shapes = state.boundsInMotion(state.snapshot.objects.values.filter { $0.kind.meshData != nil }.map(\.id))
        try expect(simd_distance(state.editorCamera.target, shapes.center) < 0.01, "Fit All frames the shapes, not the camera and the light")
        state.stopPlayback()
        state.frameSelection()
        let full = state.viewportSizePoints, low = CGSize(width: full.width, height: full.height * 0.55), was = state.editorCamera
        state.resizeCanvas(to: low, from: full)
        try expect(state.editorCamera.distance > was.distance && state.editorCamera.target == was.target && state.editorCamera.yaw == was.yaw, "a lower canvas keeps the figure in view")
        state.resizeCanvas(to: full, from: low)
        state.editorCamera = was
        state.editorCamera.distance *= 0.3
        let near = state.editorCamera.distance
        state.resizeCanvas(to: low, from: full)
        try expect(state.editorCamera.distance == near, "a close look stays close")
        state.editorCamera = was
        state.resizeCanvas(to: full, from: nil)
        let host = NSHostingController(rootView: RigToolsCard(editor: state, skeletonID: scene.skeletons.keys.first, dualQuaternion: false).padding(8).frame(width: 236)
            .background(state.preferences.appearance.palette(scheme: light ? .light : .dark).sidebar))
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.borderless]
        window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 762, y: InterfaceSnapshots.origin.y + 50, width: 236, height: 130), display: true)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
    }

    /// Clicks and boxes while figures walk, with the newest frames always a little behind, as on a real screen.
    private static func selectWhilePlaying(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState
        let old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
        if !old.isEmpty { _ = state.commit(.deleteObjects(objectIDs: old, keepChildren: false)) }
        // The window's undo manager would join the steps, since no events arrive here.
        state.undoManager = nil
        state.addCharacter(.hero)
        guard let first = state.selection.activeObjectID, state.isPlaying else { return try expect(false, "a first figure that moves") }
        state.duplicate([first], linked: false)
        guard let second = state.selection.activeObjectID, second != first else { return try expect(false, "a second figure") }
        state.addShape(.gear(), name: "Gear", title: "Gear")
        guard let gear = state.selection.activeObjectID, state.commit(.setTransform(objectID: gear, transform: Transform(translation: [0, 0, -30]))) else { return try expect(false, "a third thing far away") }
        state.updateSelection { $0.selectedObjectIDs = [first, second]; $0.activeObjectID = first }
        state.frameSelection()
        try await Task.sleep(for: .seconds(1))
        let view = try await view(controller)
        func send(_ type: NSEvent.EventType, _ p: NSPoint, _ flags: NSEvent.ModifierFlags) throws {
            guard let event = NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: flags, timestamp: 0, windowNumber: view.window?.windowNumber ?? 0,
                                                 context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { throw CheckFailure(description: "No event") }
            switch type {
            case .leftMouseDown: view.mouseDown(with: event)
            case .leftMouseUp: view.mouseUp(with: event)
            default: view.mouseDragged(with: event)
            }
        }
        /// The clip goes on while the button is down. The frame on screen is the one from before.
        func timePasses() async throws {
            let tick = state.currentPacket?.evaluatedTick
            try await wait("the clip to go on") { state.currentPacket?.evaluatedTick != tick }
        }
        func gesture(_ points: [NSPoint], _ flags: NSEvent.ModifierFlags = [], meanwhile: () -> Void = {}) async throws {
            view.renderer.treatCurrentFrameAsDisplayed()
            try await timePasses()
            try send(.leftMouseDown, points[0], flags)
            for p in points.dropFirst() { try send(.leftMouseDragged, p, flags); try await timePasses() }
            meanwhile()
            try send(.leftMouseUp, points[points.count - 1], flags)
        }
        func around(_ ids: [ObjectID]) throws -> (NSPoint, NSPoint) {
            let box = state.boundsInMotion(ids)
            var low = NSPoint(x: CGFloat.infinity, y: .infinity), high = NSPoint(x: -CGFloat.infinity, y: -.infinity)
            for i in 0..<8 {
                let p = try screen(SIMD3(i & 1 == 0 ? box.min.x : box.max.x, i & 2 == 0 ? box.min.y : box.max.y, i & 4 == 0 ? box.min.z : box.max.z), view, state)
                low = NSPoint(x: min(low.x, p.x), y: min(low.y, p.y)); high = NSPoint(x: max(high.x, p.x), y: max(high.y, p.y))
            }
            return (NSPoint(x: low.x - 6, y: low.y - 6), NSPoint(x: high.x + 6, y: high.y + 6))
        }
        func box(_ ids: [ObjectID]) throws -> [NSPoint] {
            let (a, b) = try around(ids)
            return [a, NSPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), b]
        }
        func chest(_ id: ObjectID) throws -> NSPoint {
            let bounds = state.evaluatedBounds([id])
            return try screen([bounds.center.x, bounds.min.y + (bounds.max.y - bounds.min.y) * 0.68, bounds.center.z], view, state)
        }
        var chosen: Set<ObjectID> { Set(state.selection.selectedObjectIDs) }
        for tool in [GizmoToolKind.select, .translate] {
            state.setActiveGizmoTool(tool)
            state.clearSelection()
            try await gesture(box([first, second]))
            try expect(chosen.isSuperset(of: [first, second]), "a box around two walking figures selects both with \(tool): \(chosen.count)")
            state.clearSelection()
            try await gesture([chest(first)])
            try expect(chosen == [first], "a click selects a walking figure with \(tool)")
            try await gesture([chest(second)], .shift)
            try expect(chosen == [first, second], "Shift adds the other one with \(tool)")
            try await gesture([chest(second)], .shift)
            try expect(chosen == [first], "and takes it out again with \(tool)")
            state.clearSelection()
            try await gesture(box([first, second]), .shift)
            try expect(chosen.isSuperset(of: [first, second]), "a box with Shift adds with \(tool)")
            state.clearSelection()
            state.updateSelection { $0.selectedObjectIDs = [gear]; $0.activeObjectID = gear }
            let before = state.snapshot.objects.count
            try await gesture(box([first, second])) {
                _ = state.commit(.deleteObjects(objectIDs: [second], keepChildren: false))
                view.renderer.treatCurrentFrameAsDisplayed()
            }
            try expect(state.snapshot.objects.count < before && chosen == [gear], "a box is dropped when something was deleted meanwhile with \(tool)")
            state.performUndo()
            state.clearSelection()
            try await gesture(box([first, second])) {
                _ = state.commit(.setTransform(objectID: gear, transform: Transform(translation: [0, 0, -31])))
                view.renderer.treatCurrentFrameAsDisplayed()
            }
            try expect(chosen.isSuperset(of: [first, second]), "a box counts when something else was only moved meanwhile with \(tool)")
            state.performUndo()
        }
        // Faces of a figure that plays.
        state.setActiveGizmoTool(.select)
        state.updateSelection { $0.selectedObjectIDs = [first]; $0.activeObjectID = first }
        state.setInteractionMode(.edit)
        state.setComponentDomain(.face)
        state.updateSelection { $0.clearComponentSelection() }
        if !state.isPlaying { state.startPlayback() }
        try await gesture(box([first]))
        let faces = state.selection.components(for: first)[.face].count
        try expect(faces > 10, "a box selects faces while the clip plays: \(faces)")
        state.stopPlayback()
        state.setInteractionMode(.object)
        state.updateSelection { $0.selectedObjectIDs = [first, second]; $0.activeObjectID = first }
    }

    /// Delete takes a character away at once, with its bones, moves and helpers, and one undo brings all of it back.
    private static func deletedCharacter(_ state: DocumentEditorState) throws {
        guard let hero = state.snapshot.objects.values.first(where: { $0.kind.meshData?.skinBinding != nil }) else { return try expect(false, "a figure to delete") }
        let manager = state.undoManager, before = state.snapshot, chosen = state.selection.selectedObjectIDs
        state.undoManager = nil
        defer { state.undoManager = manager }
        _ = state.commit(.selectObjects(ids: [hero.id]))
        state.deleteSelection()
        let left = state.snapshot
        try expect(state.deletionReview == nil, "a character goes without a question")
        try expect(left.objects[hero.id] == nil && left.skeletons.isEmpty && left.clips.isEmpty && left.quietHelpers.isEmpty,
                   "nothing of it is left: \(left.skeletons.count) armatures, \(left.clips.count) clips")
        try expect(state.undoLabel == "Delete \(hero.name)", "undo names it, not \(state.undoLabel ?? "nothing")")
        state.performUndo()
        try expect(state.snapshot.objects == before.objects && state.snapshot.skeletons == before.skeletons && state.snapshot.clips == before.clips, "one undo brings it back")
        _ = state.commit(.selectObjects(ids: chosen))
    }

    /// Two heroes with guns, stopped while they aim. The guns were made the way the panel makes them.
    private static func armed(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState
        let old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
        if !old.isEmpty { _ = state.commit(.deleteObjects(objectIDs: old, keepChildren: false)) }
        state.undoManager = nil
        var figures = [ObjectID]()
        for gun in [HumanGun.rifle, .pistol] {
            state.addCharacter(.hero)
            guard let id = state.selection.activeObjectID, let rig = state.snapshot.objects[id]?.kind.meshData?.skinBinding?.skeletonID else { return try expect(false, "a figure") }
            let made = try state.snapshot.gunCommand(GunRequest(gun, skeletonID: rig), attach: { try BoneAttachmentMotion.command(for: $0, in: $1) })
            try expect(state.addMoves((made.command, made.moves)), "a \(gun.rawValue) in the hand")
            guard let aim = made.moves.first(where: { $0.motion.move == (gun == .rifle ? .rifleAim : .pistolAim) }) else { return try expect(false, "an aim") }
            state.showClip(aim.clipID)
            try expect(state.snapshot.objects[made.gunID]?.viewportVisible == true && state.snapshot.heldGuns(skeletonID: rig).count == 1, "the hand holds the \(gun.rawValue)")
            figures.append(id)
        }
        state.stopPlayback()
        state.updateSelection { $0.selectedObjectIDs = figures; $0.activeObjectID = figures.last }
        state.frameSelection()
        state.clearSelection()
        try await Task.sleep(for: .seconds(1))
    }

    /// A smooth standing body in an A pose, made of round limbs.
    private static func body(cell: Double = 0.03) throws -> MeshHandle {
        let limbs: [(SIMD3<Double>, SIMD3<Double>, Double)] = [
            ([0, 0.98, 0], [0, 1.38, 0], 0.15), ([0, 1.45, 0], [0, 1.56, 0], 0.06), ([0, 1.68, 0], [0, 1.72, 0], 0.11),
            ([0.12, 1.42, 0], [0.42, 1.12, 0], 0.06), ([0.42, 1.12, 0], [0.64, 0.90, 0], 0.05),
            ([0.10, 0.92, 0], [0.12, 0.10, 0], 0.085), ([0.12, 0.07, 0], [0.12, 0.07, 0.14], 0.06)]
        func distance(_ point: SIMD3<Double>) -> Double {
            let p = SIMD3(abs(point.x), point.y, point.z)
            return limbs.map { a, b, r in
                let way = b - a, t = min(1, max(0, simd_dot(p - a, way) / simd_length_squared(way)))
                return simd_distance(p, a + way * t) - r
            }.min()!
        }
        let high = SIMD3<Int>(Int(0.75 / cell), Int(1.9 / cell), Int(0.3 / cell))
        func solid(_ c: SIMD3<Int>) -> Bool { distance((SIMD3(Double(c.x), Double(c.y), Double(c.z)) + 0.5) * cell) < 0 }
        var lookup = [SIMD3<Int>: UInt32](), positions = [SIMD3<Double>](), counts = [UInt32](), indices = [UInt32]()
        func vertex(_ p: SIMD3<Int>) -> UInt32 {
            if let known = lookup[p] { return known }
            lookup[p] = UInt32(positions.count)
            var place = SIMD3(Double(p.x), Double(p.y), Double(p.z)) * cell
            let corner = place
            for _ in 0..<3 {
                let e = cell * 0.05
                let slope = SIMD3(distance(place + [e, 0, 0]) - distance(place - [e, 0, 0]), distance(place + [0, e, 0]) - distance(place - [0, e, 0]),
                                  distance(place + [0, 0, e]) - distance(place - [0, 0, e]))
                place -= (slope.normalized() ?? .zero) * distance(place) * 0.8
            }
            let shift = place - corner, far = simd_length(shift)
            positions.append(far > cell * 0.4 ? corner + shift * (cell * 0.4 / far) : place)
            return lookup[p]!
        }
        for x in -high.x..<high.x { for y in 0..<high.y { for z in -high.z..<high.z where solid([x, y, z]) {
            for axis in 0..<3 { for side in [0, 1] {
                var n = SIMD3<Int>.zero, u = SIMD3<Int>.zero, v = SIMD3<Int>.zero, base = SIMD3(x, y, z)
                n[axis] = side == 1 ? 1 : -1
                if solid(base &+ n) { continue }
                u[(axis + 1) % 3] = 1; v[(axis + 2) % 3] = 1
                if side == 1 { base[axis] += 1 }
                let ring = [base, base &+ u, base &+ u &+ v, base &+ v]
                counts.append(4)
                indices += (side == 1 ? ring : ring.reversed()).map(vertex)
            } }
        } } }
        return try MeshHandle.buildFromRaw(positions: positions, faceCornerCounts: counts, faceVertexIndices: indices).get().mesh
    }

    static func wait(_ what: String, _ ready: () -> Bool) async throws {
        for _ in 0..<600 { if ready() { return }; try await Task.sleep(for: .milliseconds(100)) }
        throw CheckFailure(description: "Timed out: \(what)")
    }

    private static func placeBody(_ controller: StudioWindowController) throws -> (DocumentEditorState, ObjectID) {
        let state = controller.macPolyDocument.editorState, mesh = try body()
        let old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
        let data = MeshObjectData(meshID: mesh.meshID, materialSlots: [state.snapshot.materials.keys.sorted().first])
        let object = SceneObject(name: "Body", collectionID: state.snapshot.rootCollectionID, kind: .mesh(data))
        _ = state.commit(.batch(commands: [.deleteObjects(objectIDs: old, keepChildren: false), .addObject(object: object, mesh: mesh),
                                           .selectObjects(ids: [object.id])], label: "Set Up Picture"))
        state.alignCamera(to: .front)
        state.frameSelection()
        return (state, object.id)
    }

    static func rigged(_ controller: StudioWindowController) async throws -> (DocumentEditorState, ObjectID) {
        let (state, id) = try placeBody(controller)
        state.rig.startHuman(editor: state)
        try await wait("markers") { state.rig.human.markers != nil }
        state.rig.human.apply(editor: state)
        try await wait("the human rig") { state.rig.job == nil && state.rig.stage == .pose }
        return (state, id)
    }

    private static func bone(_ name: String, _ state: DocumentEditorState) throws -> EvaluatedBoneSegment {
        guard let found = state.currentPacket?.skeletons.first(where: { $0.id == state.rig.skeletonID })?.bones.first(where: { $0.name == name })
        else { throw CheckFailure(description: "No bone \(name)") }
        return found
    }

    /// Sends one gesture through the canvas. `stop` leaves the button down.
    static func gesture(_ points: [NSPoint], _ view: ViewportMTKView, flags: NSEvent.ModifierFlags = [], start: Bool = true, stop: Bool = true) async throws {
        // The canvas ignores a press until it shows the current scene, and off screen nothing reports that.
        view.renderer.treatCurrentFrameAsDisplayed()
        func send(_ type: NSEvent.EventType, _ local: NSPoint) throws {
            guard let event = NSEvent.mouseEvent(with: type, location: view.convert(local, to: nil), modifierFlags: flags, timestamp: 0,
                                                 windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            else { throw CheckFailure(description: "No event") }
            switch type { case .leftMouseDown: view.mouseDown(with: event); case .leftMouseDragged: view.mouseDragged(with: event); default: view.mouseUp(with: event) }
        }
        if start { try send(.leftMouseDown, points[0]) }
        for point in points.dropFirst() { try send(.leftMouseDragged, point) }
        if stop { try send(.leftMouseUp, points[points.count - 1]) }
    }

    private static func undo(_ state: DocumentEditorState) async throws {
        state.performUndo()
    }

    static func escape(_ view: ViewportMTKView) throws {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: view.window?.windowNumber ?? 0,
                                           context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)
        else { throw CheckFailure(description: "No key") }
        view.keyDown(with: event)
    }

    static func view(_ controller: StudioWindowController) async throws -> ViewportMTKView {
        func find(_ view: NSView) -> ViewportMTKView? { (view as? ViewportMTKView) ?? view.subviews.lazy.compactMap(find).first }
        guard let view = controller.window?.contentView.flatMap(find) else { throw CheckFailure(description: "No canvas") }
        try await Task.sleep(for: .milliseconds(200))
        view.renderer.treatCurrentFrameAsDisplayed()
        return view
    }

    static func screen(_ p: SIMD3<Double>, _ view: ViewportMTKView, _ state: DocumentEditorState) throws -> NSPoint {
        guard let camera = state.currentPacket?.activeCamera,
              let at = CameraMath.project(worldPoint: p, viewProjection: camera.viewProjMatrix, viewportSize: SIMD2(Double(view.bounds.width), Double(view.bounds.height)))
        else { throw CheckFailure(description: "No camera") }
        return NSPoint(x: at.x, y: at.y)
    }

    /// Finds where a gizmo handle can be grabbed.
    static func grip(_ handle: GizmoHandle, _ view: ViewportMTKView, _ state: DocumentEditorState) throws -> NSPoint {
        guard let pivot = state.computeCurrentPivotWorld(), let camera = state.currentPacket?.activeCamera else { throw CheckFailure(description: "No gizmo") }
        let middle = try screen(pivot, view, state)
        for dy in stride(from: -130.0, through: 130, by: 3) { for dx in stride(from: -130.0, through: 130, by: 3) {
            let hit = GizmoController.hitTest(screenPointTopLeft: SIMD2(middle.x + dx, middle.y + dy), viewportSizePoints: SIMD2(Double(view.bounds.width), Double(view.bounds.height)),
                                              camera: camera, tool: state.activeGizmoTool, pivotWorld: pivot, axisFrame: state.constraintBasisMatrix())
            if hit == handle { return NSPoint(x: middle.x + dx, y: middle.y + dy) }
        } }
        throw CheckFailure(description: "No handle")
    }

    private static func check(_ controller: StudioWindowController) async throws {
        let (state, id) = try placeBody(controller)
        // Off screen no events arrive, so the undo manager would join separate gestures. Test the document's own steps.
        state.undoManager = nil
        let canvas = try await view(controller)
        // Markers.
        let home = state.snapshot.objects[id]!.transform
        var aside = home
        aside.translation.x += 3
        try expect(state.commit(.setTransform(objectID: id, transform: aside)), "the body moves aside")
        state.executeCommand(id: "rig.human")
        try await wait("markers aside") { state.rig.human.markers != nil }
        let twins = state.rig.human.overlay(editor: state)!.points.filter { $0.positions.count == 2 }.map(\.positions)
        try expect(!twins.isEmpty && twins.allSatisfy { abs(($0[0].x + $0[1].x) / 2 - 3 - home.translation.x) < 0.02 && $0[0].x > $0[1].x }, "markers stand on both sides of a body away from zero")
        state.rig.stop(editor: state)
        try await undo(state)
        state.executeCommand(id: "rig.human")
        try await wait("markers") { state.rig.human.markers != nil }
        let first = state.rig.human.markers!
        let elbow = try screen(first[.elbow], canvas, state), moved = NSPoint(x: elbow.x + 9, y: elbow.y + 6)
        try await gesture([elbow, moved], canvas, stop: false)
        try expect(state.rig.human.markers != first, "a marker follows the pointer")
        try escape(canvas)
        try expect(state.rig.human.markers == first && state.rig.stage == .human, "Escape puts a held marker back")
        try await gesture([elbow, moved], canvas)
        try expect(state.rig.human.markers![.elbow].x > first[.elbow].x, "a marker stays where it is dropped")
        state.rig.human.apply(editor: state)
        try await wait("the human rig") { state.rig.job == nil && state.rig.stage == .pose }
        let rigID = state.rig.skeletonID!
        try expect(state.snapshot.objects[id]?.kind.meshData?.skinBinding?.skeletonID == rigID, "the mesh follows the rig")
        try await undo(state)
        try expect(state.snapshot.skeletons.isEmpty && state.snapshot.objects[id]?.kind.meshData?.skinBinding == nil, "one undo removes the whole rig")
        state.performRedo()
        try expect(state.rig.isPosing(state), "redo brings it back")

        // Bones: click, shift-click, box, empty click.
        let chest = try bone("Chest", state), head = try bone("Head", state)
        func middle(_ b: EvaluatedBoneSegment) throws -> NSPoint { try screen((b.headWorld + b.tailWorld) / 2, canvas, state) }
        state.setActiveGizmoTool(.select)
        _ = try await view(controller)
        try await gesture([middle(chest)], canvas)
        try expect(state.rig.bones == [chest.jointID], "a click selects a bone")
        try await gesture([middle(head)], canvas, flags: .shift)
        try expect(state.rig.bones == [chest.jointID, head.jointID], "Shift adds a bone")
        try await gesture([NSPoint(x: 30, y: 300)], canvas)
        try expect(state.rig.bones.isEmpty && state.selection.selectedObjectIDs == [id], "an empty click clears bones and keeps the object")
        // A press on the panel must reach its buttons and not the canvas behind them.
        let content = controller.window!.contentView!
        func reaches(_ x: Double, _ y: Double) -> NSView? { content.hitTest(content.superview!.convert(canvas.convert(NSPoint(x: x, y: y), to: nil), from: nil)) }
        try expect(reaches(300, 400) === canvas, "a press beside the panel reaches the canvas")
        // The panel moves down when the Select tool shows its own panel, so look for its top edge first.
        guard let top = stride(from: 60.0, through: 300, by: 1).first(where: { reaches(440, $0) !== canvas }) else { throw CheckFailure(description: "Check failed: the panel is on the canvas") }
        for y in [top + 20, top + 35, top + 50] { for x in [150.0, 250, 440] {
            try expect(reaches(x, y) != nil && reaches(x, y) !== canvas, "a press on the panel at \(x), \(y) reaches the panel")
        } }
        try await gesture([NSPoint(x: 30, y: 60), NSPoint(x: canvas.bounds.width - 30, y: canvas.bounds.height - 30)], canvas)
        try expect(state.rig.bones.count == state.snapshot.skeletons[rigID]!.joints.count, "a box selects bones")

        // Turning two bones is one undo step and leaves the bind matrices alone.
        let bind = state.snapshot.skeletons[rigID]!.joints
        state.rig.choose(chest.jointID, toggle: false, editor: state)
        state.rig.choose(head.jointID, toggle: true, editor: state)
        state.setActiveGizmoTool(.rotate)
        let ring = try grip(.zAxis, canvas, state)
        try await gesture([ring, NSPoint(x: ring.x + 20, y: ring.y + 30), NSPoint(x: ring.x + 40, y: ring.y + 60)], canvas, stop: false)
        try expect(state.snapshot.skeletons[rigID]!.poseOverrides.count == 2 && state.committedSnapshot.skeletons[rigID]!.poseOverrides.isEmpty, "the drag is shown before it is stored")
        try escape(canvas)
        try expect(state.snapshot.skeletons[rigID]!.poseOverrides.isEmpty && !state.hasActivePreview, "Escape cancels a pose drag")
        try await gesture([ring, NSPoint(x: ring.x + 20, y: ring.y + 30), NSPoint(x: ring.x + 40, y: ring.y + 60)], canvas)
        try expect(state.committedSnapshot.skeletons[rigID]!.poseOverrides.count == 2, "two bones turn together")
        try expect(state.committedSnapshot.skeletons[rigID]!.joints == bind, "posing keeps rest and bind")
        try await undo(state)
        try expect(state.committedSnapshot.skeletons[rigID]!.poseOverrides.isEmpty, "one undo takes back one drag")

        // A dense body is followed away from the main thread. What stays after the button is up is the exact pose.
        func shape(_ packet: RenderPacket?) -> [String] { packet?.instances.compactMap { packet?.meshes[$0.contentKey]?.meshHandle.contentHashHex } ?? [] }
        func exact() -> [String] { shape(SceneEvaluator().evaluate(snapshot: state.snapshot, clipID: state.activeClip?.id, frame: state.currentFrame)) }
        let usual = state.followedTriangles, still = shape(state.currentPacket)
        state.followedTriangles = 0
        let turn = (0...12).map { NSPoint(x: ring.x + Double($0) * 3, y: ring.y + Double($0) * 5) }
        try await gesture(turn, canvas, stop: false)
        try expect(shape(state.currentPacket) == still && state.hasActivePreview, "a drag step does not wait for the mesh")
        try await wait("the newest pose") { state.currentPacket?.documentRevision == state.snapshot.revision && shape(state.currentPacket) != still }
        let goal = exact()
        try await wait("the exact pose under a resting pointer") { shape(state.currentPacket) == goal }
        try await gesture(Array(turn.reversed()) + turn, canvas, start: false)
        let released = shape(state.currentPacket)
        try expect(!state.hasActivePreview, "releasing the mouse stores the followed pose")
        try expect(released == exact(), "releasing the mouse shows the exact pose at once")
        try expect(released == goal, "going back and forth ends on the same pose")
        try await Task.sleep(for: .milliseconds(500))
        try expect(shape(state.currentPacket) == released, "no older pose arrives after the release")
        try await undo(state)
        try expect(shape(state.currentPacket) == still, "one undo takes back a followed drag")
        try await gesture(turn, canvas, stop: false)
        try escape(canvas)
        try expect(shape(state.currentPacket) == still, "Escape shows the pose before the drag at once")
        try await Task.sleep(for: .milliseconds(500))
        try expect(shape(state.currentPacket) == still && !state.hasActivePreview, "no canceled pose arrives later")
        state.followedTriangles = usual

        // The end of an IK chain, with Auto Key.
        let hand = try bone("Hand.L", state), forearm = try bone("Forearm.L", state)
        state.rig.choose(forearm.jointID, toggle: false, editor: state)
        let held = try grip(.zAxis, canvas, state)
        try await gesture([held, NSPoint(x: held.x + 30, y: held.y + 30)], canvas)
        try expect(state.committedSnapshot.skeletons[rigID]!.poseOverrides.isEmpty && state.statusBannerMessage?.contains("Hand IK") == true, "a bone held by IK says so")
        state.rig.choose(hand.jointID, toggle: false, editor: state)
        state.setActiveGizmoTool(.translate)
        state.autoKeyEnabled = true
        let arrow = try grip(.yAxis, canvas, state), clips = state.snapshot.clips.count
        try await gesture([arrow, NSPoint(x: arrow.x, y: arrow.y - 30), NSPoint(x: arrow.x, y: arrow.y - 70)], canvas)
        let raised = try bone("Hand.L", state)
        try expect(raised.headWorld.y > hand.headWorld.y + 0.05, "dragging the hand solves the arm")
        try expect(state.snapshot.clips.values.contains { !$0.tracks.isEmpty }, "Auto Key stored the goal")
        try expect(state.selection.selectedObjectIDs == [id] && state.selection.activeObjectID == id, "Auto Key keeps the selection")
        let far = try bone("Hand.R", state).headWorld, near = try bone("Hand.L", state).headWorld
        // Paste has to redraw when something is copied, or it stays gray.
        var redraws = 0
        withObservationTracking { _ = state.rig.canPaste } onChange: { MainActor.assumeIsolated { redraws += 1 } }
        state.rig.copyPose(editor: state)
        try expect(redraws == 1 && state.rig.canPaste, "Copy turns on Paste")
        state.rig.pastePose(mirrored: true, editor: state)
        try expect(simd_distance(try bone("Hand.R", state).headWorld, [-near.x, near.y, near.z]) < 0.02 && simd_distance(far, [-near.x, near.y, near.z]) > 0.05, "a mirrored pose moves the IK hand")
        try await undo(state)
        state.currentFrame = 12
        _ = try await view(controller)
        let again = try grip(.yAxis, canvas, state)
        try await gesture([again, NSPoint(x: again.x, y: again.y + 60)], canvas)
        func output() throws -> ([UInt8], [Data]) {
            guard let packet = state.currentPacket else { throw CheckFailure(description: "Check failed: a scene to render") }
            let scene = state.committedSnapshot, losses = Set(ExchangeLossCode.allCases)
            let saved = FileManager.default.temporaryDirectory.appendingPathComponent("rig-check-\(UUID().uuidString).macpoly")
            defer { try? FileManager.default.removeItem(at: saved) }
            _ = try PackageWriter().write(snapshot: scene, to: saved, options: .init(includeSavedAtTimestamp: false))
            // Each file of the package after its name.
            var package = Data()
            for name in try FileManager.default.subpathsOfDirectory(atPath: saved.path).sorted() {
                package += Data(name.utf8)
                if let content = FileManager.default.contents(atPath: saved.appendingPathComponent(name).path) { package += content }
            }
            try expect(package.count > 10_000, "the scene is saved")
            return (try OffscreenRenderer().renderRGBA8SRGB(packet: packet, width: 320, height: 200),
                    [try exportGLB(snapshot: scene, options: .init(approvedLosses: losses)).data,
                     Data(try USDExporter.exportUSDA(snapshot: scene, options: .init(currentPoseFrame: state.currentFrame, approvedLosses: losses)).usdaString.utf8), package])
        }
        let plain = try output()
        state.rig.trails.isOn = true
        func lines() -> Int { state.buildOverlayContext().sketch?.lines.count ?? 0 }
        try await wait("the trail") { lines() >= 2 }
        let paths = lines(), trailed = try output()
        try expect(trailed == plain && plain.0.contains { $0 != plain.0[0] }, "a trail changes neither the render, the saved scene, the GLB nor the USD")
        state.rig.trails.ghostsPerSide = 2
        try await wait("the ghosts") { lines() == paths + 4 }
        let ghosted = try output()
        try expect(ghosted == plain, "ghosts change neither the render, the saved scene, the GLB nor the USD")
        state.setWorkspace(.render)
        try expect(state.buildOverlayContext().sketch == nil, "the render stage never shows them")
        state.setWorkspace(.model)
        state.rig.trails.isOn = false
        try await undo(state)
        try expect(state.snapshot.clips.count == clips + 1 && state.snapshot.objects[id] != nil, "one undo takes back the second keyed drag only")
        try await undo(state)
        try expect(state.snapshot.clips.count == clips && state.snapshot.objects[id] != nil && !state.snapshot.skeletons.isEmpty, "one more takes back the first, with its clip and goal")
        state.autoKeyEnabled = false

        // Weights.
        state.rig.startWeights(bone: head.jointID, editor: state)
        try expect(state.rig.stage == .weights, "weight painting starts: \(state.statusBannerMessage ?? "no message"), \(state.activeObject?.name ?? "nothing selected")")
        _ = state.buildOverlayContext()
        try await wait("the weights") { state.rig.weights.surface(in: state) != nil }
        let canvas2 = try await self.view(controller)
        let before = state.committedSnapshot.objects[id]!.kind.meshData!.skinBinding!
        let spot = try screen([0, 1.25, 0.15], canvas2, state)
        let path = (0..<6).map { NSPoint(x: spot.x, y: spot.y + CGFloat($0) * 6) }
        try await gesture(path, canvas2, stop: false)
        try expect(state.rig.weights.isPainting && state.committedSnapshot.objects[id]!.kind.meshData!.skinBinding == before, "a stroke is stored at its end")
        try escape(canvas2)
        _ = state.buildOverlayContext()
        try await wait("the weights again") { state.rig.weights.surface(in: state) != nil }
        try await gesture(path, canvas2)
        try expect(state.committedSnapshot.objects[id]!.kind.meshData!.skinBinding != before, "dragging paints weights")
        try await undo(state)
        try expect(state.committedSnapshot.objects[id]!.kind.meshData!.skinBinding == before, "one undo takes back one stroke")
        try escape(canvas2)
        try expect(state.rig.stage == nil, "Escape leaves the tool")
        print("RIG CHECK passed")
    }

    static func pose(_ state: DocumentEditorState) throws {
        for (name, turn) in [("Chest", -12.0), ("Head", 18)] {
            var rig = state.snapshot.skeletons[state.rig.skeletonID!]!
            let bone = rig.joints.first { $0.name == name }!
            var local = bone.restLocalTransform
            local.rotation = local.rotation * Quatd(axis: [0, 0, 1], angleDegrees: turn)
            rig.poseOverrides[bone.id] = local
            _ = state.commit(.updateSkeleton(skeleton: rig))
        }
        state.rig.choose(try bone("Chest", state).jointID, toggle: false, editor: state)
        state.rig.choose(try bone("Head", state).jointID, toggle: true, editor: state)
        state.setActiveGizmoTool(.rotate)
    }

    /// A new hero with the colors it comes with, one selected bone and the open list of groups. `hides` puts one arm away.
    private static func groups(_ controller: StudioWindowController, light: Bool, hides: Bool, size: NSSize) async throws {
        let state = controller.macPolyDocument.editorState, tool = state.rig
        let old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
        if !old.isEmpty { _ = state.commit(.deleteObjects(objectIDs: old, keepChildren: false)) }
        state.addCharacter(.hero, detail: .medium)
        try await wait("the hero") { !state.snapshot.skeletons.isEmpty }
        state.stopPlayback()
        guard let rig = state.snapshot.skeletons.values.first, let arm = rig.rigAuthoring?.collections.first(where: { $0.name == "Right Arm" }) else {
            return try expect(false, "a new character has groups")
        }
        try expect(rig.boneColors.count == rig.joints.count, "every bone has a color")
        _ = state.commit(.selectObjects(ids: state.snapshot.objects.values.filter { $0.kind.meshData?.skinBinding != nil }.map(\.id)))
        state.alignCamera(to: .front)
        state.frameSelection()
        tool.startPosing(rig.id, editor: state)
        try expect(tool.isPosing(state), "the pose tool is open")
        if hides {
            // The window's undo manager joins everything that happens between two events, and here there are none.
            let before = state.snapshot.skeletons[rig.id], manager = state.undoManager
            state.undoManager = nil
            defer { state.undoManager = manager }
            // The bones that turn the forearms are hidden from the start.
            let helpers = rig.hiddenBones, hidden = helpers.union(arm.joints)
            try expect(!helpers.isEmpty && rig.hiddenGroupCount == 1, "a new figure hides its helpers")
            tool.selectAll(editor: state)
            tool.changeGroups("Hide Bone Group", editor: state) { try $0.editBoneGroup(arm.id) { $0.isHidden = true } }
            try expect(tool.bones == Set(rig.joints.map(\.id)).subtracting(hidden), "hidden bones are no longer selected, the others are")
            try expect(state.buildOverlayContext().hiddenBones == hidden, "the canvas leaves them out")
            tool.clearBones(editor: state)
            tool.selectAll(editor: state)
            try expect(tool.bones.isDisjoint(with: hidden), "Select All leaves them alone")
            state.performUndo()
            try expect(state.snapshot.skeletons[rig.id] == before && state.buildOverlayContext().hiddenBones == helpers, "one undo shows them again")
            tool.changeGroups("Hide Bone Group", editor: state) { try $0.editBoneGroup(arm.id) { $0.isHidden = true } }
            tool.changeGroups("Show All Bones", editor: state) { $0.showAllBones() }
            try expect(state.snapshot.skeletons[rig.id]?.hiddenBones.isEmpty == true, "Show All shows them")
            state.performUndo()
            try expect(state.snapshot.skeletons[rig.id]?.hiddenGroupCount == 2, "the arm is hidden again, beside the helpers")
        }
        tool.choose(try bone("Shin.R", state).jointID, toggle: false, editor: state)
        // Beside the button that opens it.
        show(.groups, state, light: light, at: size.width < 1100 ? NSPoint(x: 626, y: 80) : NSPoint(x: 836, y: 30), hangs: size.height)
    }

    private static func animate(_ state: DocumentEditorState) throws {
        state.autoKeyEnabled = true
        let rig = state.snapshot.skeletons[state.rig.skeletonID!]!, goal = rig.ikConstraints.first { $0.name == "Hand IK.L" }!
        for (frame, offset) in [(0, SIMD3<Double>(0, 0, 0)), (16, [0.1, 0.45, 0.1]), (32, [-0.15, 0.2, 0.25]), (47, [0, 0, 0])] {
            state.currentFrame = frame
            let clip = state.activeClip ?? AnimationClip(name: "Main", fps: 24, startFrame: 0, endFrame: 47, terminalKeyFrame: 48)
            if state.activeClip == nil { _ = state.commit(.createClip(clip: clip)) }
            let start = goal.targetWorldPosition
            _ = state.commit(try state.committedSnapshot.poseCommand(.init(goals: [goal.id: start + offset + [0, 0.001, 0]]), skeletonID: rig.id,
                keys: .init(clipID: clip.id, tick: clip.tick(atFrame: frame)), label: "Key"))
        }
        state.autoKeyEnabled = false
        state.currentFrame = 20
        state.rig.choose(try bone("Hand.L", state).jointID, toggle: false, editor: state)
        state.rig.trails.isOn = true
        state.rig.trails.ghostsPerSide = 3
    }

    /// A project without a figure, and a file that was cut off.
    private static func emptyMoveTransfer(light: Bool) -> InterfacePicture {
        InterfacePicture("move-transfer-empty" + (light ? "-light" : ""), size: NSSize(width: 1024, height: 740), appearance: light ? .light : .dark, settle: 900) { controller in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("cut-\(UUID().uuidString).bvh")
            defer { try? FileManager.default.removeItem(at: file) }
            try Data("HIERARCHY\nROOT Hips\n{\n".utf8).write(to: file)
            // The button gives a figure to somebody who has none.
            let state = controller.macPolyDocument.editorState, model = MoveTransferModel(state)
            try expect(model.figures.isEmpty && model.targetRig == nil, "no figure at first")
            model.addCharacter()
            try expect(model.targetRig != nil, "a figure to bring the move to")
            if state.isPlaying { state.stopPlayback() }
            try await nextEvent()
            state.performUndo()
            // A file that is being read must survive the panel's first look at the project.
            model.read(file)
            model.refresh()
            try await wait("the file") { !model.isBusy }
            try expect(model.problem?.contains("incomplete") == true && model.detail != nil, "plain words for a broken file")
            controller.presentMoveTransfer(source: file)
            try await Task.sleep(for: .milliseconds(600))
        }
    }

    private static func nextEvent() async throws {
        if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                          context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(event, atStart: false) }
        try await Task.sleep(for: .milliseconds(300))
    }

    private static func show(_ model: MoveTransferModel, light: Bool, on controller: StudioWindowController) {
        let host = NSHostingController(rootView: MoveTransferView(model: model, showsBones: true, lit: model.targetRig.flatMap { BodyParts($0)[.leftUpperArm] }) {}), window = NSWindow(contentViewController: host)
        window.styleMask = [.borderless]
        window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        let size = host.sizeThatFits(in: NSSize(width: 700, height: 720))
        window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 30, y: InterfaceSnapshots.origin.y + 10, width: size.width, height: size.height), display: true)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
    }

    /// A detailed figure: the preview is there at once, and every frame is looked at while it plays. The words at the bottom are long.
    private static func detailedMoveTransfer(light: Bool) -> InterfacePicture {
        InterfacePicture("move-transfer-detail" + (light ? "-light" : ""), size: NSSize(width: 1024, height: 740), appearance: light ? .light : .dark, settle: 700) { controller in
            let state = controller.macPolyDocument.editorState
            for (build, detail, moves) in [(CharacterBody.Build.tall, CharacterBody.Detail.lowPoly, [HumanMove.walk]), (.hero, .high, [])] {
                let made = try state.snapshot.characterCommand(CharacterBody(build, detail: detail), name: build.title, at: [build == .tall ? 0 : 1.2, 0, 0], moves: .init(moves: moves))
                try expect(state.commit(made.command), "a figure")
            }
            let model = MoveTransferModel(state, target: state.snapshot.skeletons.values.first { $0.name.hasPrefix(CharacterBody.Build.hero.title) }?.id), clock = ContinuousClock(), start = clock.now
            model.refresh()
            try await wait("the preview") { model.result != nil }
            print("PREVIEW after", clock.now - start)
            try expect(clock.now - start < .seconds(2), "a preview within two seconds")
            try expect(model.isChecking && model.refusal == nil && model.result?.made.check == nil, "a move to bring while it is looked at")
            guard let rig = model.targetRig, let source = model.source else { return }
            // Another move takes the words of the last one away at once.
            model.source = nil
            try expect(model.result == nil && !model.isChecking, "no words about the move before")
            model.source = source
            try expect(model.result == nil && model.isBusy, "a new start")
            for part in [BodyPart.leftHand, .leftForearm, .head] { if let bone = BodyParts(rig)[part] { model.correct(bone, nil) } }
            try await wait("the corrected preview") { model.result != nil && !model.isBusy }
            try expect(model.isChecking && model.result?.made.concerns.count == 1, "what is missing, before the look at every frame")
            show(model, light: light, on: controller)
        }
    }

    /// The panel that brings a move, with a small figure that learns the walk of a tall one.
    private static func moveTransfer(light: Bool, bones: Bool) -> InterfacePicture {
        InterfacePicture("move-transfer" + (bones ? "-bones" : "") + (light ? "-light" : ""), size: NSSize(width: 1024, height: 740), appearance: light ? .light : .dark, settle: 1500) { controller in
            let state = controller.macPolyDocument.editorState
            for (build, moves) in [(CharacterBody.Build.tall, [HumanMove.walk]), (.small, [])] {
                let made = try state.snapshot.characterCommand(CharacterBody(build), name: build.title, at: [build == .tall ? 0 : 1.2, 0, 0], moves: .init(moves: moves))
                try expect(state.commit(made.command), "a figure")
            }
            if !bones {
                // The way a person opens it.
                controller.bringMoveAction(nil)
                try await wait("the sheet") { controller.window?.attachedSheet != nil }
                return
            }
            let model = MoveTransferModel(state, target: state.snapshot.skeletons.values.first { $0.name.hasPrefix(CharacterBody.Build.small.title) }?.id)
            model.refresh()
            try await wait("the move") { model.result != nil && !model.isBusy && !model.isChecking }
            try expect(model.result?.made.check?.findings.isEmpty == true, "a move that looks good")
            // Bringing it adds one clip and one undo step. Undo takes it away again.
            // Edits of one event are undone together, so the figures get an event of their own.
            try await nextEvent()
            let before = state.committedSnapshot
            try expect(model.bring() && state.committedSnapshot.clips.count == before.clips.count + 1, "a new clip")
            if state.isPlaying { state.stopPlayback() }
            try await nextEvent()
            state.performUndo()
            let after = state.committedSnapshot
            try expect(after.clips.count == before.clips.count && after.objects.count == before.objects.count, "one undo step, clips \(before.clips.count) to \(after.clips.count), objects \(before.objects.count) to \(after.objects.count)")
            // A corrected bone changes the match, and a file takes the place of the clip.
            guard let rig = model.targetRig, let head = BodyParts(rig)[.head] else { return }
            model.correct(head, nil)
            try await wait("the correction") { model.result != nil && !model.isBusy && !model.isChecking }
            try expect(model.match?.sources[head] == nil && model.isCorrected && model.result?.made.concerns.first?.contains("head") == true, "a corrected match that says what is missing")
            // The dark picture shows how a gap looks, the light one a good match.
            guard let arm = BodyParts(rig)[.leftUpperArm] else { return }
            model.forgetCorrections()
            if !light { model.correct(arm, nil) }
            try await wait("the move again") { model.result != nil && !model.isBusy && !model.isChecking }
            show(model, light: light, on: controller)
        }
    }

    /// A move out of a video that MACPOLY_VIDEO names. Without one there is no picture.
    private static func videoMoveTransfer(light: Bool) -> InterfacePicture {
        InterfacePicture("move-transfer-video" + (light ? "-light" : ""), size: NSSize(width: 1024, height: 780), appearance: light ? .light : .dark, settle: 900) { controller in
            guard let path = ProcessInfo.processInfo.environment["MACPOLY_VIDEO"] else { return }
            let state = controller.macPolyDocument.editorState, movie = URL(fileURLWithPath: path)
            let made = try state.snapshot.characterCommand(CharacterBody(.hero), name: "Hero", at: .zero, moves: .init(moves: []))
            try expect(state.commit(made.command), "a figure")
            let model = MoveTransferModel(state)
            // A video that is left changes nothing.
            model.read(movie)
            try expect(model.watching != nil && model.refusal != nil, "a video that is looked through")
            model.stopWatching()
            try expect(model.watching == nil && model.video == nil && !model.isBusy, "a video that was left")
            model.read(movie)
            if light {
                try await wait("the first pictures") { (model.watching?.share ?? 0) > 0.3 }
                let window = panel(MoveTransferView(model: model) {}, light: light)
                window.orderFront(nil)
                return
            }
            try await wait("the move") { model.result != nil && !model.isBusy && !model.isChecking }
            try expect(model.source == .video && model.match?.missing.isEmpty == true, "a move with all its bones")
            // Another part makes another move, and corrections stay.
            guard let whole = model.result?.target.seconds, let rig = model.targetRig, let hand = BodyParts(rig)[.leftHand] else { return }
            model.correct(hand, nil)
            model.trim = (model.trim.lowerBound + 0.2)...(model.trim.upperBound - 0.2)
            try await wait("the shorter move") { model.result != nil && !model.isBusy && !model.isChecking }
            try expect((model.result?.target.seconds ?? whole) < whole - 0.1 && model.isCorrected && model.match?.sources[hand] == nil, "a shorter move that keeps the correction")
            model.forgetCorrections()
            try await wait("the move again") { model.result != nil && !model.isBusy && !model.isChecking }
            try await nextEvent()
            let before = state.committedSnapshot
            try expect(model.bring() && state.committedSnapshot.clips.count == before.clips.count + 1, "a new clip")
            if state.isPlaying { state.stopPlayback() }
            try await nextEvent()
            state.performUndo()
            try expect(state.committedSnapshot.clips.count == before.clips.count && state.committedSnapshot.skeletons.count == before.skeletons.count, "one undo step")
            model.refresh()
            try await wait("the move to show") { model.result != nil && !model.isBusy && !model.isChecking }
            panel(MoveTransferView(model: model) {}, light: light).orderFront(nil)
        }
    }

    /// A figure with a tail of twelve bones, of which five are enough.
    private static func fewerBones(light: Bool) -> InterfacePicture {
        InterfacePicture("fewer-bones" + (light ? "-light" : ""), size: NSSize(width: 1024, height: 740), appearance: light ? .light : .dark, settle: 900) { controller in
            let state = controller.macPolyDocument.editorState
            state.addCharacter(.hero)
            if state.isPlaying { state.stopPlayback() }
            guard var rig = state.snapshot.skeletons.values.first, let hips = rig.joints.first(where: { $0.name == "Hips" })?.id else { return try expect(false, "a figure") }
            var last = hips
            for i in 1...12 { last = try rig.addBone(name: "Tail.\(i)", parent: last, rest: Transform(translation: i == 1 ? [0, 0, -0.1] : [0, 0.09, 0], rotation: Quatd(axis: [1, 0, 0], angleRadians: i == 1 ? -1.9 : 0.09)), length: 0.09) }
            try expect(state.commit(.updateSkeleton(skeleton: rig)), "a tail")
            let model = FewerBonesModel(state), before = rig.joints.count
            try expect(model.refusal != nil && model.groups.contains { $0.id == "Tail" }, "nothing to do yet")
            model.mark(hips)
            try expect(model.problem?.contains("Hips") == true && model.marked.isEmpty, "the reason why the hips stay")
            model.keep(5, of: "Tail")
            try await wait("the bones") { !model.isBusy }
            try expect(model.result?.after == before - 7 && model.gone.count == 7, "five bones of the tail")
            // Edits of one event would be undone together.
            try await nextEvent()
            try expect(model.apply() && state.committedSnapshot.skeletons[rig.id]?.joints.count == before - 7, "fewer bones")
            try await nextEvent()
            state.performUndo()
            try expect(state.committedSnapshot.skeletons[rig.id]?.joints.count == before, "one undo step")
            model.refresh()
            try await wait("the bones again") { !model.isBusy }
            panel(FewerBonesView(model: model) {}, light: light).orderFront(nil)
        }
    }

    private static func panel(_ view: some View, light: Bool) -> NSWindow {
        let host = NSHostingController(rootView: view), window = NSWindow(contentViewController: host)
        window.styleMask = [.borderless]
        window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        let size = host.sizeThatFits(in: NSSize(width: 700, height: 760))
        window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 30, y: InterfaceSnapshots.origin.y + 10, width: size.width, height: size.height), display: true)
        window.isReleasedWhenClosed = false
        return window
    }

    /// Three poses of one bone, with the playhead on the middle one.
    private static func keyedPose(_ state: DocumentEditorState) async throws {
        guard let rig = state.rig.rig(state), let bone = rig.joints.last else { throw CheckFailure(description: "No armature") }
        let clip = AnimationClip(name: "Wave", endFrame: 36), rest = bone.restLocalTransform.rotation
        let keys: [DocumentCommand] = [(0, 0.0), (12, 40), (24, 10)].map { frame, angle in
            .insertKeyframe(clipID: clip.id, target: .jointRotation(rig.id, bone.id), keyframe: Keyframe(tick: clip.tick(atFrame: frame), value: .quat(rest * Quatd(axis: [1, 0, 0], angleDegrees: angle))),
                            replaceExisting: true)
        }
        try expect(state.commit(.batch(commands: [.createClip(clip: clip)] + keys, label: "Key Pose")), "three poses")
        // What happens in one event is one undo step, so the poses and the drag need one each.
        try await nextEvent()
        state.currentFrame = 12
        state.reevaluateScene()

        // One drag back and forth: live on the way, one undo step at the end, and nothing at all when it ends in the middle.
        func shown() -> KeyframeValue? { state.snapshot.clips[clip.id]?.tracks.first?.keyframes.first { $0.tick == clip.tick(atFrame: 12) }?.value }
        let start = shown(), revision = state.committedSnapshot.semanticHash()
        state.rig.shape(0.8, editor: state)
        let pushed = shown()
        state.rig.shape(-0.8, editor: state)
        try expect(pushed != start && shown() != start && shown() != pushed && state.committedSnapshot.semanticHash() == revision, "the slider shows the result before it is stored")
        state.rig.shape(0.8, editor: state)
        try expect(shown() == pushed, "every step starts from the pose at the start of the drag")
        state.rig.endLive(editor: state)
        try expect(state.committedSnapshot.semanticHash() != revision, "the end of the drag is stored")
        try await nextEvent()
        state.performUndo()
        try expect(state.committedSnapshot.semanticHash() == revision, "one undo step for the whole drag")
        state.rig.shape(0.5, editor: state)
        state.rig.shape(0, editor: state)
        state.rig.endLive(editor: state)
        try expect(state.committedSnapshot.semanticHash() == revision && !state.hasActivePreview, "the middle changes nothing")
    }

    private static func rigPanel(_ name: String, _ kind: RigHUD.Panel, light: Bool, _ prepare: @escaping @MainActor (DocumentEditorState) async throws -> Void) -> InterfacePicture {
        InterfacePicture("rig-panel-\(name)" + (light ? "-light" : ""), size: NSSize(width: 1024, height: 740), appearance: light ? .light : .dark, settle: 1500) { controller in
            let (state, _) = try await rigged(controller)
            try await prepare(state)
            show(kind, state, light: light, at: NSPoint(x: 30, y: 20))
        }
    }

    /// What a button of the bar opens, as a window of its own. `y` counts from the bottom, or from the top with `hangs`.
    private static func show(_ kind: RigHUD.Panel, _ state: DocumentEditorState, light: Bool, at place: NSPoint, hangs height: CGFloat? = nil) {
        let colors = state.preferences.appearance.palette(scheme: light ? .light : .dark)
        let host = NSHostingController(rootView: RigPanel(kind: kind, editor: state).environment(\.studioColors, colors).background(colors.sidebar))
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.borderless]
        window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        let size = host.sizeThatFits(in: NSSize(width: 400, height: 700)), y = height.map { $0 - place.y - size.height } ?? place.y
        window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + place.x, y: InterfaceSnapshots.origin.y + y, width: size.width, height: size.height), display: true)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
    }

    /// A figure with full hands and face sliders in the smallest window, seen from the front, before anybody poses it.
    private static func roomFigure(_ controller: StudioWindowController) async throws -> (state: DocumentEditorState, rig: SkeletonID) {
        let state = controller.macPolyDocument.editorState
        let old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
        if !old.isEmpty { _ = state.commit(.deleteObjects(objectIDs: old, keepChildren: false)) }
        state.addCharacter(.hero, detail: .medium)
        try await wait("the hero") { !state.snapshot.skeletons.isEmpty }
        state.stopPlayback()
        _ = state.commit(.selectObjects(ids: state.snapshot.objects.values.filter { $0.kind.meshData?.skinBinding != nil }.map(\.id)))
        state.alignCamera(to: .front)
        state.frameSelection()
        guard let rig = state.snapshot.skeletons.keys.first else { throw CheckFailure(description: "No rig") }
        return (state, rig)
    }

    private static func startPosing(_ rig: SkeletonID, _ state: DocumentEditorState) async throws {
        state.rig.startPosing(rig, editor: state)
        try await wait("the pose bar") { !state.rig.barFrame.isEmpty && !state.rig.wantsHeadRoom }
        // Longer than the movement of the view takes.
        try await Task.sleep(for: .milliseconds(1500))
    }

    private static func roomCheck(_ controller: StudioWindowController) async throws {
        let (state, rig) = try await roomFigure(controller), tool = state.rig, before = state.editorCamera
        try await startPosing(rig, state)
        let made = state.editorCamera
        try expect(made != before, "the bar would cover the head, so the view moves")
        try expect(made.yaw == before.yaw && made.pitch == before.pitch, "but it looks from the same side")
        try expect(tool.viewWithHeadInSight(state) == nil, "the head is in sight now")

        func sliders() -> Int { state.shapes.onCanvas(state).count }
        let all = state.shapes.shown(state).count
        try expect(all > 0 && sliders() == all, "the face sliders show while no bone is selected")
        var found = ["not measured"]
        for _ in 0..<40 where !found.isEmpty { try await Task.sleep(for: .milliseconds(150)); found = FaceControlOverlay.problems(state) }
        try expect(found.isEmpty, "and keep clear of the bar: \(found.joined(separator: " "))")
        let shin = try bone("Shin.R", state).jointID, head = try bone("Head", state).jointID
        tool.choose(shin, toggle: false, editor: state)
        try expect(sliders() == 0, "they step aside for a leg")
        tool.choose(head, toggle: false, editor: state)
        try expect(sliders() == all, "and come back for the head")
        state.shapes.beginDrag()
        tool.choose(shin, toggle: false, editor: state)
        try expect(sliders() == all, "none leaves a hand that holds one")
        state.shapes.endDrag(state)
        try expect(sliders() == 0, "after that they do")

        // A view with a free head was set up on purpose.
        var own = made
        own.distance *= 1.6
        tool.stop(editor: state)
        state.editorCamera = own
        state.reevaluateScene()
        try await Task.sleep(for: .milliseconds(400))
        try await startPosing(rig, state)
        try expect(state.editorCamera == own, "a view that shows the head stays")
        for (name, frame) in [("Frame", { state.frameSelection() }), ("Fit All", { state.frameVisibleScene() })] {
            frame()
            try await Task.sleep(for: .milliseconds(400))
            try expect(tool.viewWithHeadInSight(state) == nil, "\(name) leaves the head in sight")
        }
        print("POSE ROOM CHECK passed, bar \(Int(tool.barFrame.width)) x \(Int(tool.barFrame.height))")
    }

    /// What every button of the pose bar opens, in the smallest window.
    static var poseRoom: [InterfacePicture] {
        let size = NSSize(width: 1024, height: 700), kinds: [(String, RigHUD.Panel)] = [("library", .library), ("between", .between), ("shape", .shape), ("constraints", .constraints), ("trails", .trails), ("groups", .groups)]
        return [InterfacePicture("pose-room-check", size: size, prepare: roomCheck)] + kinds.map { name, kind in
            InterfacePicture("pose-room-\(name)", size: size, settle: 1500) { controller in
                let (state, rig) = try await roomFigure(controller)
                try await startPosing(rig, state)
                state.rig.choose(try bone("Forearm.R", state).jointID, toggle: false, editor: state)
                show(kind, state, light: false, at: NSPoint(x: 626, y: 80), hangs: size.height)
            }
        }
    }

    static var boneGroups: [InterfacePicture] {
        [InterfacePicture("bone-groups-golden", size: NSSize(width: 1280, height: 800), settle: 1500) { controller in
            BeautifulView.shared.look = .goldenHour
            controller.macPolyDocument.editorState.startBeautiful()
            try await groups(controller, light: false, hides: false, size: NSSize(width: 1280, height: 800))
        }] + [false, true].flatMap { light in [false, true].flatMap { hides in [NSSize(width: 1280, height: 800), NSSize(width: 1024, height: 700)].map { size in
            InterfacePicture("bone-groups" + (hides ? "-hidden" : "") + (size.width < 1100 ? "-small" : "") + (light ? "-light" : ""), size: size, appearance: light ? .light : .dark, settle: 1500) {
                try await groups($0, light: light, hides: hides, size: size)
            }
        } } }
    }

    static var rigs: [InterfacePicture] {
        [InterfacePicture("rig-check", size: NSSize(width: 1280, height: 800), prepare: check)] + [false, true].flatMap { light -> [InterfacePicture] in
            let look: StudioAppearance = light ? .light : .dark, end = light ? "-light" : "", size = NSSize(width: 1280, height: 800)
            return [
                InterfacePicture("rig-human" + end, size: size, appearance: look) { controller in
                    let (state, _) = try placeBody(controller)
                    state.rig.startHuman(editor: state)
                    try await wait("markers") { state.rig.human.markers != nil }
                },
                InterfacePicture("rig-pose" + end, size: light ? NSSize(width: 1024, height: 728) : size, appearance: look) { try pose(await rigged($0).0) },
                InterfacePicture("rig-weights" + end, size: light ? NSSize(width: 1024, height: 728) : size, appearance: look, settle: 2500) { controller in
                    let (state, _) = try await rigged(controller)
                    try pose(state)
                    state.rig.startWeights(bone: try bone("Chest", state).jointID, editor: state)
                },
                InterfacePicture("rig-trails" + end, size: size, appearance: look, settle: 2000) { try animate(await rigged($0).0) },
                rigPanel("library", .library, light: light) { state in try pose(state); state.rig.savePose("Look Aside", editor: state) },
                rigPanel("constraints", .constraints, light: light) { state in
                    var rig = state.snapshot.skeletons[state.rig.skeletonID!]!
                    let head = rig.joints.first { $0.name == "Head" }!
                    try rig.setRelation(BoneRelation(jointID: head.id, kind: .dampedTrack(target: .point([0, 1.6, 2]), axis: .posZ)))
                    try rig.setRelation(BoneRelation(jointID: head.id, kind: .limitRotation(minDegrees: [-30, -60, -20], maxDegrees: [30, 60, 20])))
                    _ = state.commit(.updateSkeleton(skeleton: rig))
                    state.rig.choose(head.id, toggle: false, editor: state)
                },
                rigPanel("moves", .moves, light: light) { state in
                    let made = try state.snapshot.humanMovesCommand(.init(replaces: true), skeletonID: state.rig.skeletonID!)
                    _ = state.commit(made.command)
                },
                moveTransfer(light: light, bones: false),
                fewerBones(light: light),
                emptyMoveTransfer(light: light),
                detailedMoveTransfer(light: light),
                videoMoveTransfer(light: light),
                InterfacePicture("rig-section" + end, size: NSSize(width: 1024, height: 740), appearance: look) { controller in
                    let defaults = UserPreferences.shared.defaults, sections = ["Transform", "Modifiers", "Skeleton and Skin"]
                    for section in sections { defaults.set(section == sections[2], forKey: "macpoly.section.open.\(section)") }
                    controller.macPolyDocument.editorState.addCharacter(.hero)
                    if controller.macPolyDocument.editorState.isPlaying { controller.macPolyDocument.editorState.stopPlayback() }
                },
                moveTransfer(light: light, bones: true),
                InterfacePicture("characters" + end, size: size, appearance: look, settle: 2500) { controller in
                    let state = controller.macPolyDocument.editorState
                    let old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
                    if !old.isEmpty { _ = state.commit(.deleteObjects(objectIDs: old, keepChildren: false)) }
                    for build in CharacterBody.Build.allCases { state.addCharacter(build) }
                    try expect(state.snapshot.skeletons.count == 5 && state.snapshot.clips.count == 25, "five characters with five moves each")
                    state.stopPlayback()
                    state.currentFrame = 8
                    state.alignCamera(to: .front)
                    _ = state.commit(.selectObjects(ids: state.snapshot.objects.values.filter { $0.kind.meshData?.skinBinding != nil }.map(\.id)))
                    state.frameSelection()
                },
                InterfacePicture("character-drawn" + end, size: size, appearance: look, settle: 2500) { controller in
                    let state = controller.macPolyDocument.editorState
                    state.addCharacter(.hero)
                    state.stopPlayback()
                    state.frameSelection()
                    state.drawChosenFigure()
                    try expect(state.snapshot.materials.values.contains { $0.anime?.shine == .band }, "the hair is drawn")
                    try expect(state.statusBannerMessage?.hasPrefix("Drew ") == true, "a line says what was drawn")
                },
                InterfacePicture("character-first" + end, size: NSSize(width: 1024, height: 740), appearance: look, settle: 2500) { controller in
                    try firstCharacter(controller, light: light)
                    try deletedCharacter(controller.macPolyDocument.editorState)
                },
                InterfacePicture("character-select" + end, size: NSSize(width: 1024, height: 740), appearance: look, settle: 1500) { try await selectWhilePlaying($0) },
                InterfacePicture("character-guns" + end, size: size, appearance: look, settle: 2500) { try await armed($0) },
                InterfacePicture("characters-detailed" + end, size: size, appearance: look, settle: 4000) { controller in
                    let state = controller.macPolyDocument.editorState
                    let old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
                    if !old.isEmpty { _ = state.commit(.deleteObjects(objectIDs: old, keepChildren: false)) }
                    for (i, build) in CharacterBody.Build.allCases.enumerated() {
                        state.addCharacter(build, detail: .high)
                        for _ in 0..<600 where state.snapshot.skeletons.count <= i { try await Task.sleep(for: .milliseconds(50)) }
                    }
                    try expect(state.snapshot.skeletons.count == 5 && state.snapshot.clips.count == 25, "five detailed characters with five moves each")
                    state.stopPlayback()
                    state.currentFrame = 8
                    state.alignCamera(to: .front)
                    _ = state.commit(.selectObjects(ids: state.snapshot.objects.values.filter { $0.kind.meshData?.skinBinding != nil }.map(\.id)))
                    state.frameSelection()
                    _ = state.commit(.selectObjects(ids: []))
                },
                rigPanel("trails", .trails, light: light) { $0.rig.trails.isOn = true },
                rigPanel("between", .between, light: light) { _ in },
                rigPanel("shape", .shape, light: light, keyedPose),
                rigPanel("shape-empty", .shape, light: light) { _ in },
                rigPanel("tools", .tools, light: light) { $0.rig.startWeights(editor: $0) }
            ]
        }
    }

    // MARK: - Objects on bones

    /// A posed character beside a sword that lies near its hand.
    private static func armed(_ controller: StudioWindowController) async throws -> (state: DocumentEditorState, sword: ObjectID) {
        let (state, _) = try await rigged(controller)
        let hand = try bone("Hand.L", state)
        state.rig.stop(editor: state)
        let blade = MeshHandle.cube(size: [0.05, 0.7, 0.02])
        let sword = SceneObject(name: "Sword", collectionID: state.snapshot.rootCollectionID,
                                transform: Transform(translation: hand.tailWorld + [0.05, 0.25, 0.05], rotation: .fromEulerXYZDegrees([0, 0, -20])),
                                kind: .mesh(MeshObjectData(meshID: blade.meshID, materialSlots: [state.snapshot.materials.keys.sorted().first])))
        try expect(state.commit(.batch(commands: [.addObject(object: sword, mesh: blade), .selectObjects(ids: [sword.id])], label: "Add Sword")), "a sword")
        return (state, sword.id)
    }

    /// A low-poly character from the library with its walk, and a sword whose handle lies in its right fist.
    private static func knight(_ controller: StudioWindowController) throws -> (state: DocumentEditorState, sword: ObjectID, hand: BoneAttachTool.Choice, clip: AnimationClip) {
        let state = controller.macPolyDocument.editorState
        let old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
        if !old.isEmpty { _ = state.commit(.deleteObjects(objectIDs: old, keepChildren: false)) }
        let made = try state.snapshot.characterCommand(CharacterBody(.hero), name: "Hero", turn: 25, moves: .init(moves: [.walk]))
        try expect(state.commit(made.command), "a character that walks")
        state.stopPlayback()
        state.currentFrame = 0
        guard let clip = state.snapshot.clips[made.moves[0].clipID], let rig = state.snapshot.skeletons[made.skeletonID], let grip = try state.snapshot.weaponGrip(skeletonID: rig.id),
              let shown = state.currentPacket, let hand = rig.joints.first(where: { $0.name == grip.bone }), let solved = shown.skeletons.first(where: { $0.id == rig.id }),
              let now = solved.jointWorldMatrices[hand.id] else { throw CheckFailure(description: "No fist") }
        // The grip is given for the rest pose. The hand carries it to where the fist is at this frame.
        let carried = now * hand.inverseBindMatrix, middle = carried.transformPoint(grip.position), blade = simd_normalize(carried.transformDirection(grip.direction))
        let turn = simd_quatd(from: [0, 1, 0], to: blade)
        let parts: [(String, SIMD3<Double>, Double, SIMD4<Double>)] = [("Sword", [0.05, 0.62, 0.014], 0.43, [0.78, 0.82, 0.88, 1]), ("Guard", [0.2, 0.035, 0.05], 0.1, [0.85, 0.6, 0.2, 1]), ("Handle", [0.034, 0.2, 0.034], 0, [0.35, 0.2, 0.12, 1])]
        var commands = [DocumentCommand](), sword: ObjectID?
        for (name, size, up, color) in parts {
            let mesh = MeshHandle.cube(size: size), material = MaterialResource(name: name, baseColorFactor: color, metallicFactor: name == "Handle" ? 0 : 0.6, roughnessFactor: 0.4)
            let place = sword == nil ? Transform(translation: middle + blade * up, rotation: Quatd(x: turn.imag.x, y: turn.imag.y, z: turn.imag.z, w: turn.real)) : Transform(translation: [0, up - parts[0].2, 0])
            let object = SceneObject(name: name, collectionID: state.snapshot.rootCollectionID, parentID: sword, transform: place, kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material.id])))
            commands += [.createMaterial(material: material), .addObject(object: object, mesh: mesh)]
            sword = sword ?? object.id
        }
        guard let sword else { throw CheckFailure(description: "No sword") }
        try expect(state.commit(.batch(commands: commands + [.selectObjects(ids: state.snapshot.objects.values.filter { $0.kind.meshData?.skinBinding != nil }.map(\.id))], label: "Add Sword")), "a sword")
        state.frameSelection()
        _ = state.commit(.selectObjects(ids: [sword]))
        guard let choice = state.boneAttach.choices(state).flatMap(\.bones).first(where: { $0.jointID == hand.id }) else { throw CheckFailure(description: "No hand") }
        return (state, sword, choice, clip)
    }

    /// Picked up at the start of the walk.
    private static func carrying(_ controller: StudioWindowController) throws -> (state: DocumentEditorState, sword: ObjectID, hand: BoneAttachTool.Choice, clip: AnimationClip) {
        let made = try knight(controller), link = BoneLink(skeletonID: made.hand.skeletonID, jointID: made.hand.jointID, characterID: made.state.snapshot.character(of: made.hand.skeletonID))
        try expect(made.state.commit(.changeAttachments(BoneAttachmentMotion.pickUp([made.sword], with: link, in: made.state.snapshot, at: .init(clipID: made.clip.id, frame: 0)))), "picked up")
        return made
    }

    /// Both were duplicated together, and the copy walks with a sword of its own while the first hero rests.
    private static func copiedKnight(_ controller: StudioWindowController, pasted: Bool = false) throws {
        let made = try knight(controller), state = made.state
        state.executeCommand(id: "object.attachToBone")
        state.boneAttach.choose(made.hand, editor: state)
        guard let hero = state.snapshot.character(of: made.hand.skeletonID) else { throw CheckFailure(description: "No hero") }
        let known = Set(state.snapshot.clips.keys)
        let pieces = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.parentID == made.sword }
        if pasted {
            let copy = try BoneAttachmentMotion.copy([hero, made.sword], in: state.snapshot, at: state.attachmentMoment)
            let paste = try state.snapshot.paste(copy, offset: [1.4, 0, 0])
            try expect(state.commit(paste.command), "pasted")
            guard let sword = zip(copy.objects, paste.objects).first(where: { $0.0 == made.sword })?.1 else { throw CheckFailure(description: "No pasted sword") }
            _ = state.commit(.selectObjects(ids: [sword]))
        } else {
            try expect(state.commit(.duplicateObjects(objectIDs: [hero] + pieces + [made.sword], linked: false, offset: [1.4, 0, 0])), "duplicated")
        }
        guard let blade = state.selection.selectedObjectIDs.last, let clip = state.snapshot.clips.values.first(where: { !known.contains($0.id) }),
              let twin = state.snapshot.objects[blade]?.constraints.first?.kind.attachment?.bone.characterID, twin != hero else { throw CheckFailure(description: "The copy has empty hands") }
        _ = state.commit(.selectObjects(ids: [hero, twin]))
        state.frameSelection()
        _ = state.commit(.selectObjects(ids: [blade]))
        var settings = state.snapshot.renderSettings
        settings.activeClipID = clip.id
        try expect(state.commit(.updateRenderSettings(settings)), "the copy's walk")
        state.currentFrame = clip.startFrame + (clip.endFrame - clip.startFrame) / 2
    }

    /// The click, the highlight and the label follow a hero that was moved, turned and made smaller.
    private static func movedHeroCheck(_ controller: StudioWindowController) async throws {
        let made = try knight(controller), state = made.state
        guard let hero = state.snapshot.character(of: made.hand.skeletonID) else { throw CheckFailure(description: "No hero") }
        try expect(state.commit(.setTransform(objectID: hero, transform: Transform(translation: [1.2, 0, -0.6], rotation: Quatd(axis: [0, 1, 0], angleDegrees: -30), scale: SIMD3(repeating: 0.7)))), "moved")
        _ = state.commit(.selectObjects(ids: [hero]))
        state.frameSelection()
        _ = state.commit(.selectObjects(ids: [made.sword]))
        state.executeCommand(id: "object.attachToBone")
        let canvas = try await view(controller)
        guard let solved = state.currentPacket?.skeletons.first(where: { $0.id == made.hand.skeletonID }), let bone = solved.bones.first(where: { $0.jointID == made.hand.jointID }),
              let world = solved.jointWorldMatrices[bone.jointID] else { throw CheckFailure(description: "No hand") }
        try expect(simd_distance(bone.headWorld, world.transformPoint(.zero)) < 1e-9 && abs(bone.headWorld.x) > 0.5, "the bone stands where the hero went")
        let spot = try screen((bone.headWorld + bone.tailWorld) / 2, canvas, state)
        try expect(canvas.bounds.contains(spot), "the hand is in view")
        try await gesture([spot], canvas)
        try expect(state.boneAttach.holder(of: made.sword, state)?.jointID == made.hand.jointID, "a click where the hand is now attaches the sword")
        let ends = state.buildOverlayContext()
        try expect(ends.gizmo != nil, "the arrows are back")
    }

    private static func boneAttachCheck(_ controller: StudioWindowController) async throws {
        let (state, sword) = try await armed(controller)
        state.undoManager = nil
        let canvas = try await view(controller)
        func place() -> SIMD3<Double>? { state.currentPacket?.worldMatrices[sword]?.transformPoint(.zero) }
        let start = place()
        state.executeCommand(id: "object.attachToBone")
        try expect(state.boneAttach.owns(state), "the command asks for a bone")
        try escape(canvas)
        try expect(!state.boneAttach.owns(state) && state.snapshot.objects[sword]?.isAttachedToBone == false, "Escape changes nothing")
        state.executeCommand(id: "object.attachToBone")
        try await gesture([NSPoint(x: 30, y: canvas.bounds.height - 60)], canvas)
        try expect(state.boneAttach.owns(state) && state.selection.selectedObjectIDs == [sword], "a click beside every bone keeps asking")
        try expect(state.buildOverlayContext().gizmo == nil && state.hidesSkeletons, "nothing lies over the bones to choose from")
        guard let hand = state.currentPacket?.skeletons.first?.bones.first(where: { $0.name == "Hand.L" }) else { throw CheckFailure(description: "No hand") }
        try await gesture([screen((hand.headWorld + hand.tailWorld) / 2, canvas, state)], canvas)
        try expect(state.snapshot.objects[sword]?.constraints.last?.kind.attachment?.bone.jointID == hand.jointID, "a click on the hand attaches")
        try expect(!state.boneAttach.owns(state), "and the tool is done")
        if let a = start, let b = place() { try expect(simd_distance(a, b) < 1e-6, "the sword does not jump") } else { throw CheckFailure(description: "No sword") }
        try expect(state.boneAttach.holder(of: sword, state)?.jointID == hand.jointID, "the link is known")
        try expect(state.buildOverlayContext().gizmo != nil && state.hidesSkeletons, "the arrows are back, and only the holding bone shows")
        // With the arm turned, the handles still move the sword along the arrows, and turn it about its own place.
        guard var rig = state.snapshot.skeletons.values.first, let upper = rig.joints.first(where: { $0.name == "Upper Arm.L" }) ?? rig.joints.first(where: { $0.name.contains("Arm") && $0.name.hasSuffix(".L") })
        else { throw CheckFailure(description: "No arm") }
        var turned = upper.restLocalTransform
        turned.rotation = turned.rotation * Quatd(axis: [0, 0, 1], angleDegrees: 70)
        rig.poseOverrides[upper.id] = turned
        // Without its goal, or the hand would stay where the goal is.
        for index in rig.ikConstraints.indices { rig.ikConstraints[index].weight = 0 }
        let still = place()
        try expect(state.commit(.updateSkeleton(skeleton: rig)), "the arm turns")
        state.executeCommand(id: "viewport.frameSelection")
        state.setActiveGizmoTool(.translate)
        _ = try await view(controller)
        guard let before = place() else { throw CheckFailure(description: "No sword") }
        if let still { try expect(simd_distance(before, still) > 0.1, "the sword goes with the arm") }
        let arrow = try grip(.xAxis, canvas, state)
        try await gesture([arrow, NSPoint(x: arrow.x + 20, y: arrow.y), NSPoint(x: arrow.x + 50, y: arrow.y)], canvas)
        guard let after = place() else { throw CheckFailure(description: "No sword") }
        try expect(abs(after.x - before.x) > 0.01 && abs(after.y - before.y) < 1e-6 && abs(after.z - before.z) < 1e-6, "the arrow moves it along its own direction: \(after - before)")
        try expect(state.boneAttach.holder(of: sword, state)?.jointID == hand.jointID, "and the hand still holds it")
        try await undo(state)
        try await undo(state)
        state.executeCommand(id: "object.detachFromBone")
        try expect(state.snapshot.objects[sword]?.isAttachedToBone == false, "detach frees it")
        try await undo(state)
        try expect(state.snapshot.objects[sword]?.isAttachedToBone == true, "one undo puts it back")
        try await undo(state)
        try expect(state.snapshot.objects[sword]?.isAttachedToBone == false, "another undoes attaching")
        try await movedHeroCheck(controller)
        print("BONE ATTACH CHECK passed")
    }

    static var boneAttachments: [InterfacePicture] {
        [InterfacePicture("bone-attach-check", size: NSSize(width: 1280, height: 800), prepare: boneAttachCheck)] + [false, true].flatMap { light -> [InterfacePicture] in
            [NSSize(width: 1024, height: 700), NSSize(width: 1680, height: 1050)].flatMap { size -> [InterfacePicture] in
                let look: StudioAppearance = light ? .light : .dark, end = (size.width < 1100 ? "-small" : "") + (light ? "-light" : "")
                return [
                    InterfacePicture("bone-attach-pick" + end, size: size, appearance: look) { controller in
                        let made = try knight(controller)
                        made.state.executeCommand(id: "object.attachToBone")
                        made.state.boneAttach.hover(made.hand.jointID, made.state)
                    },
                    InterfacePicture("bone-attach-held" + end, size: size, appearance: look) { controller in
                        StudioSectionStore.defaults.set(true, forKey: "macpoly.section.open.Follow and Limit")
                        let made = try knight(controller)
                        made.state.executeCommand(id: "object.attachToBone")
                        made.state.boneAttach.choose(made.hand, editor: made.state)
                        try expect(made.state.snapshot.objects[made.sword]?.isAttachedToBone == true, "the hand holds the sword")
                    },
                    // In the middle of a step, with the sword still in the fist.
                    InterfacePicture("bone-attach-walk" + end, size: size, appearance: look) { controller in
                        let made = try carrying(controller)
                        made.state.currentFrame = made.clip.startFrame + (made.clip.endFrame - made.clip.startFrame) / 2
                    },
                    // The hero was moved, turned and made smaller after it took the sword.
                    InterfacePicture("bone-attach-moved" + end, size: size, appearance: look) { controller in
                        let made = try carrying(controller), state = made.state
                        guard let hero = state.snapshot.character(of: made.hand.skeletonID) else { throw CheckFailure(description: "No hero") }
                        try expect(state.commit(.setTransform(objectID: hero, transform: Transform(translation: [1.6, 0, -0.8], rotation: Quatd(axis: [0, 1, 0], angleDegrees: -50), scale: SIMD3(repeating: 0.7)))), "moved")
                        _ = state.commit(.selectObjects(ids: [hero]))
                        state.frameSelection()
                        _ = state.commit(.selectObjects(ids: [made.sword]))
                        state.currentFrame = made.clip.startFrame + (made.clip.endFrame - made.clip.startFrame) / 2
                    },
                    InterfacePicture("bone-attach-copy" + end, size: size, appearance: look) { try copiedKnight($0) },
                    InterfacePicture("bone-attach-paste" + end, size: size, appearance: look) { try copiedKnight($0, pasted: true) },
                    // Let go a few frames ago: the sword stays where the hand left it, and the hand goes on.
                    InterfacePicture("bone-attach-drop" + end, size: size, appearance: look) { controller in
                        let made = try carrying(controller), length = made.clip.endFrame - made.clip.startFrame, cue = made.clip.startFrame + length / 4
                        try expect(made.state.commit(.changeAttachments(BoneAttachmentMotion.letGo([made.sword], in: made.state.snapshot, at: .init(clipID: made.clip.id, frame: cue)))), "let go")
                        made.state.currentFrame = cue + length / 4
                        try expect(made.state.boneAttach.holder(of: made.sword, made.state) == nil, "nothing holds it now")
                    }
                ]
            }
        }
    }
}
#endif
