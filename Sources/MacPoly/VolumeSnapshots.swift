#if DEBUG
import AppKit
import PolyCore
import PolyEvaluation
import PolyStorage
import SwiftUI
import simd

/// Pictures of smoke, fire and fog: the inspector in every state, the Add panel and the box on the canvas. A stand-in for the
/// solver holds each state still. "volumes-check" also drives the real canvas with made-up events, so it needs no pointer, focus
/// or visible window. A failed check ends the run with an error.
@MainActor
extension InterfacePicture {
    /// Documents behind the columns of a board. They have to outlive the view that shows them.
    private static var volumeDocuments: [MacPolyDocument] = []

    private struct VolumeColumn {
        let kind: SceneVolume.Kind
        var showsMore = false
        let make: @MainActor (DocumentEditorState, ObjectID) throws -> Void
        init(_ kind: SceneVolume.Kind, more: Bool = false, _ make: @escaping @MainActor (DocumentEditorState, ObjectID) throws -> Void = { _, _ in }) {
            self.kind = kind
            showsMore = more
            self.make = make
        }
    }

    private static func volumeBoard(_ name: String, height: CGFloat, _ columns: [VolumeColumn]) -> [InterfacePicture] {
        [false, true].map { light in
            InterfacePicture("volumes-\(name)" + (light ? "-light" : ""), size: NSSize(width: 1500, height: height + 60),
                             appearance: light ? .light : .dark, settle: 2500) { _ in
                UserPreferences.shared.defaults.set(true, forKey: "macpoly.section.open.macpoly.inspector.volume")
                volumeDocuments = []
                let palette = UserPreferences.shared.appearance.palette(scheme: light ? .light : .dark)
                let parts = try columns.map { column in
                    let document = MacPolyDocument(template: .defaultScene), state = document.editorState
                    volumeDocuments.append(document)
                    state.volumes.engine = engine(.neverBaked)
                    let id = try setUp(column.kind, state)
                    try column.make(state, id)
                    return VolumeColumnView(editor: state, id: id, showsMore: column.showsMore)
                }
                let host = NSHostingController(rootView: HStack(alignment: .top, spacing: 10) { ForEach(parts.indices, id: \.self) { parts[$0] } }
                    .frame(maxHeight: .infinity, alignment: .top)
                    .environment(\.studioColors, palette).tint(palette.accent)
                    .background(palette.sidebar))
                let window = NSWindow(contentViewController: host)
                window.styleMask = [.borderless]
                window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
                window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 20, y: InterfaceSnapshots.origin.y + 10,
                                       width: CGFloat(columns.count) * 350, height: height), display: true)
                window.isReleasedWhenClosed = false
                window.orderFront(nil)
            }
        }
    }

    private struct VolumeColumnView: View {
        let editor: DocumentEditorState
        let id: ObjectID
        let showsMore: Bool
        var body: some View {
            if let volume = editor.snapshot.objects[id]?.volume {
                VolumeSection(editor: editor, id: id, volume: volume, showsMore: showsMore).font(.system(size: 12)).frame(width: 320).padding(10)
            }
        }
    }

    // MARK: - Scenes

    private struct Trouble: Error, CustomStringConvertible { let description: String }

    private static func require(_ condition: Bool, _ what: String) throws {
        guard condition else { throw Trouble(description: "Volumes: \(what)") }
    }

    private static func engine(_ status: VolumeRun.Status, problems: [PhysicsProblem] = [],
                               bake: @escaping VolumeService.Bake = { id, doc, _ in try plume(id, doc) }) -> VolumeService {
        VolumeService(status: { $1.volumeBakes[$0] == nil ? .neverBaked : status }, problems: { _, _ in problems }, bake: bake)
    }

    /// A column that widens and drifts.
    nonisolated private static func plume(_ id: ObjectID, _ snapshot: DocumentSnapshot) throws -> VolumeBake {
        let isFire = snapshot.objects[id]?.volume?.kind == .fire
        return try .synthetic(dimensions: [24, 36, 24], frameCount: 24) { frame, p in
            let sway = 0.1 * sin(p.y * 9 + Double(frame) * 0.3), away = hypot(p.x - 0.5 - sway * p.y, p.z - 0.5), wide = 0.09 + 0.26 * p.y
            let thick = max(0, 1 - away / wide) * min(1, (1 - p.y) * 3)
            return (thick, isFire ? max(0, 1 - p.y * 1.4) * thick : 0, isFire ? max(0, 1 - p.y * 2) * thick : 0)
        }
    }

    private static let slow: VolumeService.Bake = { _, _, report in
        report(0.42)
        while !Task.isCancelled { Thread.sleep(forTimeInterval: 0.05) }
        throw CancellationError()
    }

    /// A pot that gives it off and a shelf in the way.
    private static func setUp(_ kind: SceneVolume.Kind, _ state: DocumentEditorState) throws -> ObjectID {
        let old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
        var commands = [DocumentCommand.deleteObjects(objectIDs: old, keepChildren: false)], ids = [ObjectID]()
        for (name, mesh, place) in [("Pot", MeshHandle.cylinder(radius: 0.45, height: 0.6), SIMD3(0.0, 0.3, 0)),
                                    ("Shelf", MeshHandle.cube(size: [0.9, 0.08, 0.7]), SIMD3(-0.55, 1.7, 0))] {
            let object = SceneObject(name: name, collectionID: state.snapshot.rootCollectionID, transform: .init(translation: place),
                                     kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [state.snapshot.materials.keys.sorted().first])))
            commands.append(.addObject(object: object, mesh: mesh))
            ids.append(object.id)
        }
        try require(state.commit(.batch(commands: commands, label: "Set Up Picture")), "set up")
        state.updateSelection { $0.selectSingleObject(ids[0]) }
        state.addVolume(kind)
        guard let id = state.activeVolume?.id else { throw Trouble(description: "Volumes: add") }
        if kind != .fog { state.editVolume(id) { $0.simulation?.obstacles = [GasObstacle(objectID: ids[1])] } }
        state.statusBannerMessage = nil
        return id
    }

    private static func store(_ state: DocumentEditorState, _ id: ObjectID, _ status: VolumeRun.Status) throws {
        state.volumes.engine = engine(status)
        try require(state.applyVolume(.setVolumeBake(objectID: id, plume(id, state.snapshot))), "store")
    }

    private static func volumeWindow(_ name: String, _ look: StudioAppearance, _ kind: SceneVolume.Kind, size: NSSize = NSSize(width: 1500, height: 940),
                                     _ make: @escaping @MainActor (DocumentEditorState, ObjectID) throws -> Void = { _, _ in }) -> InterfacePicture {
        InterfacePicture("volumes-" + name + (look == .light ? "-light" : ""), size: size, appearance: look, settle: 2000) { controller in
            let state = controller.macPolyDocument.editorState
            state.volumes.engine = engine(.neverBaked)
            let id = try setUp(kind, state)
            state.editorCamera.yaw = 0.6
            state.editorCamera.pitch = 0.25
            state.frameSelection()
            try make(state, id)
        }
    }

    static var volumes: [InterfacePicture] {
        volumeBoard("kinds", height: 1180, [VolumeColumn(.smoke), VolumeColumn(.fire), VolumeColumn(.fog), VolumeColumn(.fog) { state, id in
            state.editVolume(id) { $0.fog?.falloff = .height; $0.fog?.noise = 0.5; $0.fog?.drift = [0.3, 0, 0] }
        }]) + volumeBoard("bake", height: 1180, [
            VolumeColumn(.smoke) { try store($0, $1, .current) },
            VolumeColumn(.smoke) { try store($0, $1, .outOfDate) },
            VolumeColumn(.fire) { state, id in state.volumes.engine = engine(.neverBaked, bake: slow); state.volumes.bake(id, in: state) },
            VolumeColumn(.smoke) { state, id in
                let pot = state.snapshot.objects[id]!.volume!.sourceIDs[0]
                try require(state.commit(.deleteObjects(objectIDs: [pot], keepChildren: true)), "delete")
                state.volumes.engine = .live
                state.volumes.bake(id, in: state)
            }
        ]) + volumeBoard("more", height: 1420, [
            VolumeColumn(.fire, more: true), VolumeColumn(.smoke, more: true) { state, id in
                state.editVolume(id) { $0 = $0.resized(to: [3, 9, 3]); $0.simulation?.cells = 170; $0.simulation?.endFrame = 1_999 }
            },
            VolumeColumn(.smoke) { state, id in _ = state.commit(.setLocked(objectIDs: [id], locked: true)) }
        ]) + [StudioAppearance.dark, .light].flatMap { look in [
            volumeWindow("window", look, .smoke) { try store($0, $1, .current) },
            volumeWindow("fire", look, .fire) { try store($0, $1, .outOfDate) },
            volumeWindow("pick", look, .smoke) { state, id in state.volumeCanvas.startPicking(.obstacles, for: id) },
            InterfacePicture("volumes-add" + (look == .light ? "-light" : ""), size: NSSize(width: 1024, height: 900), appearance: look, settle: 5000) { controller in
                let state = controller.macPolyDocument.editorState
                let host = NSHostingController(rootView: StudioPanelContent(panel: .add, editor: state, chrome: StudioChrome(editor: state))
                    .background(state.preferences.appearance.palette(scheme: look == .light ? .light : .dark).sidebar))
                let window = NSWindow(contentViewController: host)
                window.styleMask = [.borderless]
                window.appearance = NSAppearance(named: look == .light ? .aqua : .darkAqua)
                window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 30, y: InterfaceSnapshots.origin.y + 20, width: 432, height: 620), display: true)
                window.isReleasedWhenClosed = false
                window.orderFront(nil)
            }
        ] } + [InterfacePicture("volumes-check", size: NSSize(width: 1500, height: 940), settle: 600) { try await checkVolumes($0) }]
    }

    // MARK: - Checks

    private static func checkVolumes(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState
        state.volumes.engine = engine(.current)
        let id = try setUp(.smoke, state)
        func pause(_ time: Int = 300) async throws {
            // The undo manager gathers the changes of one event, so each pause sends the app an empty one.
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                              context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(event, atStart: false) }
            try await Task.sleep(for: .milliseconds(time))
        }
        func box() throws -> VolumeBox {
            guard let found = state.volumeBoxes.first(where: { $0.id == id }) else { throw Trouble(description: "Volumes: no box") }
            return found.box
        }
        /// A place in the scene, in the window's points.
        func aim(_ place: SIMD3<Double>) throws -> NSPoint {
            let view = try canvas(controller)
            guard let camera = state.currentPacket?.activeCamera,
                  let at = VolumeView(viewProjection: camera.viewProjMatrix, size: [view.bounds.width, view.bounds.height]).point(place) else {
                throw Trouble(description: "Volumes: out of sight")
            }
            return view.convert(NSPoint(x: at.x, y: at.y), to: nil)
        }
        func send(_ type: NSEvent.EventType, _ at: NSPoint) throws {
            let view = try canvas(controller)
            guard let event = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: 0, windowNumber: view.window?.windowNumber ?? 0,
                                                 context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            switch type {
            case .leftMouseDown: view.mouseDown(with: event)
            case .leftMouseDragged: view.mouseDragged(with: event)
            default: view.mouseUp(with: event)
            }
        }
        /// Presses need a drawn picture of the present document.
        func ready() async throws {
            try await pause()
            try canvas(controller).renderer.treatCurrentFrameAsDisplayed()
        }
        func escape() throws {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: controller.window?.windowNumber ?? 0,
                                               context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53) else { return }
            try canvas(controller).keyDown(with: event)
        }
        state.activeGizmoTool = .translate
        state.editorCamera.yaw = 0.6
        state.editorCamera.pitch = 0.25
        state.frameSelection()

        // One drag of a handle, first given up and then applied.
        try await ready()
        let before = try box(), revision = state.snapshot.revision, grip = try aim(before.handle(.right)), goal = try aim(before.handle(.right) + [0.5, 0, 0])
        try send(.leftMouseDown, grip)
        try require(state.volumeCanvas.isDragging, "a press on a handle takes hold of it")
        try send(.leftMouseDragged, goal)
        try require(try box().size.x > before.size.x + 0.4 && state.committedSnapshot.revision == revision, "a drag is only shown")
        try escape()
        try send(.leftMouseUp, goal)
        try require(try box() == before && state.committedSnapshot.revision == revision && !state.hasActivePreview, "Escape puts it back")
        try await ready()
        try send(.leftMouseDown, grip)
        try send(.leftMouseDragged, NSPoint(x: (grip.x + goal.x) / 2, y: (grip.y + goal.y) / 2))
        try send(.leftMouseDragged, goal)
        try send(.leftMouseUp, goal)
        let after = try box()
        try require(abs(after.size.x - before.size.x - 0.5) < 0.02 && simd_distance(after.handle(.left), before.handle(.left)) < 1e-6, "one side moves, the other stays")
        try await pause()
        state.performUndo()
        try await pause()
        try require(try box() == before, "one undo step")

        // Selecting by the outline, away from every handle.
        state.clearSelection()
        try await ready()
        guard let edge = try box().edges.first(where: { $0.sides == [.right, .front] }) else { throw Trouble(description: "Volumes: no edge") }
        let line = try aim(edge.a + (edge.b - edge.a) * 0.8)
        try send(.leftMouseDown, line)
        try send(.leftMouseUp, line)
        try require(state.selection.selectedObjectIDs == [id] && state.activeVolume?.id == id, "a click on the outline selects it")

        // Picking an obstacle by clicking it.
        state.editVolume(id) { $0.simulation?.obstacles = [] }
        state.volumeCanvas.startPicking(.obstacles, for: id)
        try await ready()
        guard let shelf = state.snapshot.objects.values.first(where: { $0.name == "Shelf" }) else { throw Trouble(description: "Volumes: no shelf") }
        let click = try aim(state.snapshot.worldMatrix(objectID: shelf.id).transformPoint([-0.3, 0, 0.35]))
        try send(.leftMouseDown, click)
        try send(.leftMouseUp, click)
        try require(state.snapshot.objects[id]?.volume?.simulation?.obstacles.map(\.objectID) == [shelf.id], "a click on a shape adds it")
        try require(state.volumeCanvas.picking == nil && state.activeVolume?.id == id, "and the smoke stays selected")
        state.volumeCanvas.startPicking(.emitters, for: id)
        try escape()
        try require(state.volumeCanvas.picking == nil, "Escape stops picking")

        // One bake, from the palette's command to the timeline.
        state.runVolumeCommand("bake")
        for _ in 0..<100 where state.volumes.isRunning { try await pause(50) }
        try require(state.snapshot.volumeBakes[id] != nil && state.isPlaying, "a bake is stored and plays")
        state.stopPlayback()
        state.setWorkspace(.render)
        try require(state.buildOverlayContext().sketch == nil, "the shot shows no boxes")
        state.setWorkspace(.model)

        // A project whose bake was damaged opens, and says what is gone.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MacPolyVolumes-" + UUID().uuidString), url = folder.appendingPathComponent("Smoke.macpoly")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try PackageWriter().write(snapshot: state.committedSnapshot, to: url)
        let good = MacPolyDocument()
        try good.read(from: url, ofType: "com.macpoly.document")
        try require(good.editorState.snapshot.volumeBakes[id] != nil && good.editorState.statusBannerMessage?.contains("baked smoke") != true, "a bake is there after opening")
        let member = url.appendingPathComponent("volumes/\(id.uuidString).mpvolumes")
        var bytes = try Data(contentsOf: member)
        bytes[bytes.count - 1] ^= 1
        try bytes.write(to: member)
        let damaged = MacPolyDocument()
        try damaged.read(from: url, ofType: "com.macpoly.document")
        try require(damaged.editorState.snapshot.objects == state.committedSnapshot.objects && damaged.editorState.snapshot.volumeBakes.isEmpty, "the scene opens without it")
        try require(damaged.editorState.statusBannerMessage?.contains("‘Smoke’ could not be read") == true, "and the banner names it")
        print("VOLUME CHECKS PASSED")
    }
}
#endif
