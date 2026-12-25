#if DEBUG
import AppKit
import ApplicationServices
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import SwiftUI
import simd

/// Pictures of smoke, fire and fog: the inspector in every state, the Add panel and the box on the canvas. The
/// bakes are real. "volumes-check" also drives the real canvas with made-up events, so it needs no pointer, focus
/// or visible window. A failed check ends the run with an error.
@MainActor
extension InterfacePicture {
    /// Documents behind the columns of a board. They have to outlive the view that shows them.
    private static var volumeDocuments: [MacPolyDocument] = []

    /// A picture of a running bake leaves it running, and it would slow down everything after it.
    private static func endBakes() {
        for document in volumeDocuments { document.editorState.volumes.close() }
        volumeDocuments = []
    }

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
                endBakes()
                let palette = UserPreferences.shared.appearance.palette(scheme: light ? .light : .dark)
                let parts = try columns.map { column in
                    let document = MacPolyDocument(template: .defaultScene), state = document.editorState
                    volumeDocuments.append(document)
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

    /// Bakes one second for real.
    private static func store(_ state: DocumentEditorState, _ id: ObjectID, outOfDate: Bool = false) throws {
        state.editVolume(id) { $0.simulation?.endFrame = 23 }
        try require(state.applyVolume(.setVolumeBake(objectID: id, VolumeRun.bake(id, in: state.snapshot))), "store")
        if outOfDate { state.editVolume(id) { $0.simulation?.swirl += 1 } }
        state.volumes.refresh(from: state)
    }

    private static func volumeWindow(_ name: String, _ look: StudioAppearance, _ kind: SceneVolume.Kind, size: NSSize = NSSize(width: 1500, height: 940),
                                     _ make: @escaping @MainActor (DocumentEditorState, ObjectID) throws -> Void = { _, _ in }) -> InterfacePicture {
        InterfacePicture("volumes-" + name + (look == .light ? "-light" : ""), size: size, appearance: look, settle: 2000) { controller in
            let state = controller.macPolyDocument.editorState
            let id = try setUp(kind, state)
            state.editorCamera.yaw = 0.6
            state.editorCamera.pitch = 0.25
            state.frameSelection()
            try make(state, id)
        }
    }

    /// One moment of a real bake while it becomes a mesh, and the mesh afterwards.
    private static func meshWindow(_ kind: SceneVolume.Kind, _ look: StudioAppearance, applied: Bool = false, size: NSSize = NSSize(width: 1500, height: 940)) -> InterfacePicture {
        let name = "volumes-mesh-\(kind.rawValue)" + (applied ? "-applied" : "") + (size.width < 1100 ? "-small" : "") + (look == .light ? "-light" : "")
        return InterfacePicture(name, size: size, appearance: look, settle: 2000) { controller in
            endBakes()
            let state = controller.macPolyDocument.editorState, id = try setUp(kind, state)
            try store(state, id)
            state.editorCamera.yaw = 0.6
            state.editorCamera.pitch = 0.25
            state.frameSelection()
            state.currentFrame = 20
            for _ in 0..<100 where state.currentPacket?.volumes.first?.frame != 20 { try await Task.sleep(for: .milliseconds(50)) }
            state.runVolumeCommand("mesh")
            guard case .volumeMesh(let session) = state.modalSession else { throw Trouble(description: "Volumes: no mesh panel") }
            try require(session.frame == 20, "the frame on screen becomes the mesh")
            for _ in 0..<200 {
                guard case .volumeMesh(let now) = state.modalSession, now.isWorking else { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            guard case .volumeMesh(let done) = state.modalSession, let count = done.triangles, count > 200 else { throw Trouble(description: "Volumes: no mesh, \(state.editPreviewError ?? "")") }
            guard applied else { return }
            try require(state.commitModalSession(), "the mesh is applied")
            try require(state.activeObject?.name.hasSuffix("Mesh") == true && state.snapshot.objects[id]?.viewportVisible == false, "the mesh is selected and the smoke hidden")
        }
    }

    /// A character that turns into fog, in the panel and afterwards.
    private static func fogShapeWindow(_ look: StudioAppearance, applied: Bool = false, pair: Bool = false) -> InterfacePicture {
        InterfacePicture("volumes-fogshape" + (pair ? "-pair" : applied ? "-applied" : "") + (look == .light ? "-light" : ""), size: NSSize(width: 1500, height: 940), appearance: look, settle: 2500) { controller in
            let state = controller.macPolyDocument.editorState
            let made = try state.snapshot.characterCommand(CharacterBody(), name: "Hero", at: .zero, turn: 0, moves: .init())
            let others = state.snapshot.objects.values.filter { $0.kind.meshData != nil }.map(\.id)
            try require(state.commit(.batch(commands: [.deleteObjects(objectIDs: others, keepChildren: false), made.command], label: "Set Up Picture")), "set up")
            let body = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil && state.snapshot.effectiveViewportVisible(objectID: $0) }
            state.updateSelection { $0.selectedObjectIDs = body; $0.activeObjectID = body.first }
            state.frameSelection()
            for _ in 0..<100 where state.evaluatedBounds(body).isValid == false { try await Task.sleep(for: .milliseconds(50)) }
            if pair {
                // Both side by side: the mesh stays, and its fog steps aside.
                for _ in 0..<100 where state.currentPacket == nil { try await Task.sleep(for: .milliseconds(50)) }
                guard let packet = state.currentPacket else { throw Trouble(description: "Volumes: no scene for the fog") }
                let made = try state.snapshot.meshToFog(body, in: packet, MeshToFog(hidesSource: false))
                try require(state.commit(made.command), "fog beside the mesh")
                guard var place = state.snapshot.objects[made.objectID]?.transform else { throw Trouble(description: "Volumes: no fog") }
                place.translation.x += 1.1
                try require(state.commit(.setTransform(objectID: made.objectID, transform: place)), "it steps aside")
                state.updateSelection { $0.selectedObjectIDs = body + [made.objectID]; $0.activeObjectID = made.objectID }
                state.frameSelection()
                state.updateSelection { $0.selectedObjectIDs = []; $0.activeObjectID = nil }
                return
            }
            state.executeCommand(id: "volume.fromMesh")
            for _ in 0..<300 {
                guard case .volumeMesh(let now) = state.modalSession, now.isWorking else { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            guard case .volumeMesh(let done) = state.modalSession, state.editPreviewError == nil else { throw Trouble(description: "Volumes: no fog, \(state.editPreviewError ?? "no session")") }
            guard applied else { return }
            try require(state.commitModalSession(), "the fog is applied")
            try require(state.activeVolume?.volume.fog?.isShaped == true && state.snapshot.volumeBakes[done.newObject] != nil, "the fog is selected and holds its shape")
        }
    }

    /// The Add panel over the smallest window, from the top or scrolled to smoke, fire and fog.
    private static func addPanel(_ name: String, _ look: StudioAppearance, scrolled: Bool = false) -> InterfacePicture {
        InterfacePicture("volumes-" + name + (look == .light ? "-light" : ""), size: NSSize(width: 1024, height: 700), appearance: look, settle: 5000) { controller in
            let state = controller.macPolyDocument.editorState
            let host = NSHostingController(rootView: StudioPanelContent(panel: .add, editor: state, chrome: StudioChrome(editor: state))
                .background(state.preferences.appearance.palette(scheme: look == .light ? .light : .dark).sidebar))
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.borderless]
            window.appearance = NSAppearance(named: look == .light ? .aqua : .darkAqua)
            window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 30, y: InterfaceSnapshots.origin.y + 20, width: 432, height: 620), display: true)
            window.isReleasedWhenClosed = false
            window.orderFront(nil)
            guard scrolled else { return }
            func lists(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(lists) }
            try await Task.sleep(for: .milliseconds(1500))
            guard let list = lists(host.view).max(by: { $0.frame.height < $1.frame.height }) else { throw Trouble(description: "Volumes: no list in the Add panel") }
            let clip = list.contentView, lowest = clip.documentRect.maxY - clip.bounds.height
            clip.scroll(to: NSPoint(x: 0, y: max(0, lowest - 300)))
            list.reflectScrolledClipView(clip)
        }
    }

    static var volumes: [InterfacePicture] {
        volumeBoard("kinds", height: 1180, [VolumeColumn(.smoke), VolumeColumn(.fire), VolumeColumn(.fog), VolumeColumn(.fog) { state, id in
            state.editVolume(id) { $0.fog?.falloff = .height; $0.fog?.noise = 0.5; $0.fog?.drift = [0.3, 0, 0] }
        }]) + volumeBoard("bake", height: 1180, [
            VolumeColumn(.smoke) { try store($0, $1) },
            VolumeColumn(.smoke) { try store($0, $1, outOfDate: true) },
            VolumeColumn(.fire) { state, id in state.editVolume(id) { $0.simulation?.cells = VolumeDetail.finest.cells(for: $0.size) }; state.volumes.bake(id, in: state) },
            VolumeColumn(.smoke) { state, id in
                let pot = state.snapshot.objects[id]!.volume!.sourceIDs[0]
                try require(state.commit(.deleteObjects(objectIDs: [pot], keepChildren: true)), "delete")
                state.volumes.bake(id, in: state)
            }
        ]) + volumeBoard("more", height: 1420, [
            VolumeColumn(.fire, more: true), VolumeColumn(.smoke, more: true) { state, id in
                state.editVolume(id) { $0 = $0.resized(to: [3, 9, 3]); $0.simulation?.cells = 170; $0.simulation?.endFrame = 1_999 }
            },
            VolumeColumn(.smoke) { state, id in _ = state.commit(.setLocked(objectIDs: [id], locked: true)) }
        ]) + [StudioAppearance.dark, .light].flatMap { look in [
            fogShapeWindow(look), fogShapeWindow(look, applied: true), fogShapeWindow(look, pair: true), meshWindow(.smoke, look), meshWindow(.fire, look), meshWindow(.smoke, look, applied: true), meshWindow(.smoke, look, size: NSSize(width: 1024, height: 700)),
            volumeWindow("window", look, .smoke) { state, id in try store(state, id); state.currentFrame = 20 },
            volumeWindow("fire", look, .fire) { state, id in try store(state, id, outOfDate: true); state.currentFrame = 20 },
            volumeWindow("offer", look, .fire) { state, id in
                state.editVolume(id) { $0.simulation?.endFrame = 23 }
                try state.volumes.leaveOffer(VolumeRun.bake(id, in: state.snapshot), of: id, by: "Claude", in: state)
            },
            volumeWindow("edge", look, .fire) { state, id in
                // This short bake does not get as far as the sides.
                state.volumes.engine.atEdge = { _, _ in true }
                try store(state, id)
                state.currentFrame = 20
            },
            volumeWindow("pick", look, .smoke) { state, id in state.volumeCanvas.startPicking(.obstacles, for: id) },
            addPanel("add", look), addPanel("add-smoke", look, scrolled: true)
        ] } + styles + [InterfacePicture("volumes-check", size: NSSize(width: 1500, height: 940), settle: 600) { try await checkVolumes($0) },
                      InterfacePicture("volumes-close", size: NSSize(width: 1500, height: 940), settle: 600) { _ in try await checkClosing() }]
    }

    // MARK: - Closing a project with smoke that is not in it yet

    /// Hears whether a document may close, as a window or a quitting app would.
    private final class CloseListener: NSObject {
        var answer: Bool?
        @objc func document(_ document: NSDocument, shouldClose: Bool, contextInfo: UnsafeMutableRawPointer?) { answer = shouldClose }
        @objc func controller(_ controller: NSDocumentController, didReviewAll: Bool, contextInfo: UnsafeMutableRawPointer?) { answer = didReviewAll }
    }

    /// Drives real documents through closing and quitting. The questions are answered here and never shown.
    private static func checkClosing() async throws {
        endBakes()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("macpoly-close-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func close(_ document: MacPolyDocument, _ answer: NSApplication.ModalResponse, quits: Bool = false) async throws -> (closes: Bool, asked: [NSAlert]) {
            var asked = [NSAlert]()
            document.ask = { asked.append($0); return answer }
            let listener = CloseListener()
            if quits {
                let controller = NSDocumentController.shared
                // With more than one, AppKit would show a question of its own.
                try require(controller.hasEditedDocuments && controller.documents.filter(\.isDocumentEdited).count == 1, "quitting sees one unsaved project")
                controller.reviewUnsavedDocuments(withAlertTitle: nil, cancellable: true, delegate: listener,
                                                  didReviewAllSelector: #selector(CloseListener.controller(_:didReviewAll:contextInfo:)), contextInfo: nil)
            } else {
                document.canClose(withDelegate: listener, shouldClose: #selector(CloseListener.document(_:shouldClose:contextInfo:)), contextInfo: nil)
            }
            for _ in 0..<200 where listener.answer == nil { try await Task.sleep(for: .milliseconds(50)) }
            guard let closes = listener.answer else { throw Trouble(description: "Closing: no answer") }
            return (closes, asked)
        }
        /// A saved project with a pot and smoke or fire over it, without a window.
        func project(_ kind: SceneVolume.Kind, _ name: String) async throws -> (MacPolyDocument, ObjectID, URL) {
            let document = MacPolyDocument(template: .defaultScene), url = folder.appendingPathComponent(name + ".macpoly")
            let id = try setUp(kind, document.editorState)
            document.editorState.editVolume(id) { $0.simulation?.endFrame = 5 }
            NSDocumentController.shared.addDocument(document)
            volumeDocuments.append(document)
            try await save(document, url)
            try require(!document.isDocumentEdited, "a saved project is unchanged")
            return (document, id, url)
        }
        func save(_ document: MacPolyDocument, _ url: URL) async throws {
            var result: Result<Void, any Error>?
            document.save(to: url, ofType: MacPolyDocument.sceneTypeIdentifier, for: .saveAsOperation) { result = $0.map(Result.failure) ?? .success(()) }
            for _ in 0..<400 where result == nil { try await Task.sleep(for: .milliseconds(25)) }
            guard let result else { throw Trouble(description: "Closing: the save did not end") }
            try result.get()
        }
        func written(_ url: URL) throws -> [String: Date] {
            var dates = [String: Date]()
            for path in try FileManager.default.subpathsOfDirectory(atPath: url.path) + [""] {
                dates[path] = try FileManager.default.attributesOfItem(atPath: url.appendingPathComponent(path).path)[.modificationDate] as? Date
            }
            return dates
        }
        func offer(_ document: MacPolyDocument, _ id: ObjectID) throws {
            let state = document.editorState
            try state.volumes.leaveOffer(VolumeRun.bake(id, in: state.snapshot), of: id, by: "Claude", in: state)
        }

        let (fire, fireID, url) = try await project(.fire, "Fire"), volumes = fire.editorState.volumes, before = try written(url)
        try offer(fire, fireID)
        try require(fire.isDocumentEdited && !fire.editorState.isDirty && !fire.hasUnautosavedChanges, "an offer counts for closing and not for saving")
        var result = try await close(fire, .alertFirstButtonReturn)
        try require(!result.closes && result.asked.count == 1 && result.asked[0].informativeText == "Claude finished a fire that is not in the project yet. Closing now loses it."
            && result.asked[0].buttons.map(\.title) == ["Keep Open", "Close Without It"], "one question about the offer")
        result = try await close(fire, .alertFirstButtonReturn, quits: true)
        try require(!result.closes && result.asked.count == 1, "quitting asks the same once")
        try require(volumes.offer(of: fireID, in: fire.editorState.snapshot) != nil, "Keep Open keeps the offer")
        try await Task.sleep(for: .seconds(1))
        try require(try written(url) == before, "an offer writes nothing")
        volumes.discardOffer(of: fireID)
        try require(!fire.isDocumentEdited, "Discard leaves the project unchanged")
        try offer(fire, fireID)
        volumes.useOffer(of: fireID, in: fire.editorState)
        try require(fire.isDocumentEdited && fire.editorState.isDirty, "Use It is a change to save")
        try await save(fire, url)
        try require(!fire.isDocumentEdited, "and nothing is left after the save")

        // Something else is unsaved as well.
        try offer(fire, fireID)
        fire.editorState.editVolume(fireID) { $0.look.density += 1 }
        let revision = fire.editorState.committedSnapshot.revision
        result = try await close(fire, .alertSecondButtonReturn)
        try require(!result.closes && result.asked.count == 1 && fire.editorState.isDirty && volumes.offer(of: fireID, in: fire.editorState.snapshot) != nil, "one question for both, and Keep Open changes nothing")
        result = try await close(fire, .alertFirstButtonReturn)
        try require(result.closes && result.asked.count == 1 && !fire.isDocumentEdited && fire.editorState.committedSnapshot.revision == revision, "Save and Close saves and asks nothing more")
        try offer(fire, fireID)
        fire.editorState.editVolume(fireID) { $0.look.density += 1 }
        result = try await close(fire, .alertThirdButtonReturn)
        try require(result.closes && result.asked.count == 1 && volumes.offer(of: fireID, in: fire.editorState.snapshot) == nil, "Close Without Saving closes")
        fire.updateChangeCount(.changeCleared)
        fire.close()

        // A bake of the person, too long to end by itself here.
        let (smoke, smokeID, _) = try await project(.smoke, "Smoke"), state = smoke.editorState
        state.editVolume(smokeID) { $0.simulation?.endFrame = 1_500; $0.simulation?.cells = VolumeDetail.finest.cells(for: $0.size) }
        try await save(smoke, folder.appendingPathComponent("Smoke.macpoly"))
        state.volumes.bake(smokeID, in: state)
        result = try await close(smoke, .alertFirstButtonReturn)
        try require(!result.closes && result.asked.count == 1 && result.asked[0].informativeText == "The smoke is still being worked out. Closing now stops it.", "one question about the running bake")
        try require(state.volumes.isRunning, "Keep Open lets it go on")
        result = try await close(smoke, .alertFirstButtonReturn, quits: true)
        try require(!result.closes && result.asked.count == 1, "quitting asks about a running bake")
        result = try await close(smoke, .alertSecondButtonReturn)
        try require(result.closes && result.asked.count == 1 && !state.volumes.isRunning && !smoke.isDocumentEdited, "Close Without It stops the bake and closes")
        smoke.close()

        let (plain, plainID, _) = try await project(.fog, "Fog")
        try require(plain.editorState.volumes.loss(in: plain.editorState.snapshot) == nil && plain.editorState.snapshot.objects[plainID] != nil, "fog has nothing to lose")
        result = try await close(plain, .alertFirstButtonReturn)
        try require(result.closes && result.asked.isEmpty, "nothing is asked without a bake")
        plain.close()
        volumeDocuments = []
        print("VOLUME CLOSING PASSED")
    }

    // MARK: - Smoke, fire and fog together

    /// Smoke, fire and fog side by side, baked for real, in the middle of their second.
    private static func setUpAll(_ state: DocumentEditorState) throws {
        endBakes()
        let old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
        let material = state.snapshot.materials.keys.sorted().first
        var commands = [DocumentCommand.deleteObjects(objectIDs: old, keepChildren: false)], ids = [ObjectID]()
        for (name, mesh, place) in [("Smoke Pot", MeshHandle.cylinder(radius: 0.45, height: 0.6), SIMD3(-4.0, 0.3, 0)),
                                    ("Fire Pot", MeshHandle.cylinder(radius: 0.45, height: 0.6), SIMD3(0, 0.3, 0)),
                                    ("Stone", MeshHandle.cube(size: [1, 1, 1]), SIMD3(4, 0.5, 0)),
                                    ("Floor", MeshHandle.cube(size: [14, 0.1, 6]), SIMD3(0, -0.05, 0))] {
            let object = SceneObject(name: name, collectionID: state.snapshot.rootCollectionID, transform: .init(translation: place),
                                     kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material])))
            commands.append(.addObject(object: object, mesh: mesh))
            ids.append(object.id)
        }
        try require(state.commit(.batch(commands: commands, label: "Set Up Picture")), "set up")
        for (kind, pot) in zip([SceneVolume.Kind.smoke, .fire, .fog], ids) {
            state.updateSelection { $0.selectSingleObject(pot) }
            state.addVolume(kind)
            guard let id = state.activeVolume?.id else { throw Trouble(description: "Volumes: add") }
            if kind != .fog { try store(state, id) }
        }
        state.statusBannerMessage = nil
        state.currentFrame = 20
        state.updateSelection { $0.selectedObjectIDs = ids }
        state.editorCamera.yaw = 0.3
        state.editorCamera.pitch = 0.25
        state.frameSelection()
        state.clearSelection()
    }

    private static var styles: [InterfacePicture] {
        [("wireframe", ShadingMode.wireframe), ("solid", .solid), ("material", .materialPreview), ("scene", .sceneLit)].flatMap { name, mode in
            [StudioAppearance.dark, .light].map { look in
                InterfacePicture("volumes-style-" + name + (look == .light ? "-light" : ""), size: NSSize(width: 1500, height: 940), appearance: look, settle: 2000) {
                    try setUpAll($0.macPolyDocument.editorState)
                    $0.macPolyDocument.editorState.shadingMode = mode
                }
            }
        } + [
            InterfacePicture("volumes-style-traced-plain", size: NSSize(width: 1500, height: 940), settle: 12_000) { try await showTraced($0, hasSmoke: false) },
            InterfacePicture("volumes-style-traced", size: NSSize(width: 1500, height: 940), settle: 12_000) { try await showTraced($0) },
            InterfacePicture("volumes-style-traced-light", size: NSSize(width: 1500, height: 940), appearance: .light, settle: 12_000) { try await showTraced($0) },
            InterfacePicture("volumes-play", size: NSSize(width: 1500, height: 940), settle: 1500) { try await checkPlayback($0) },
            InterfacePicture("volumes-render", size: NSSize(width: 1500, height: 940), settle: 600) { try renderAll($0.macPolyDocument.editorState) }
        ]
    }

    /// The real window with a coarse canvas, because a traced one of full size keeps the graphics chip busy for too long.
    private static func showTraced(_ controller: StudioWindowController, hasSmoke: Bool = true) async throws {
        let state = controller.macPolyDocument.editorState
        try setUpAll(state)
        if !hasSmoke {
            let volumes = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.volume != nil }
            try require(state.commit(.deleteObjects(objectIDs: volumes, keepChildren: false)), "a scene without smoke")
        }
        // The picture keeps the shape of the canvas and stays within 480 x 270.
        let view = try canvas(controller)
        view.autoResizeDrawable = false
        let fit = min(480 / view.drawableSize.width, 270 / view.drawableSize.height, 1)
        view.drawableSize = CGSize(width: (view.drawableSize.width * fit).rounded(.down), height: (view.drawableSize.height * fit).rounded(.down))
        let size = view.drawableSize
        try require(size.width * size.height <= 480 * 270, "the traced canvas is small, not \(size)")
        view.renderer.maxViewportPathTraceSamples = 32
        state.shadingMode = .pathTraced
        Task {
            try? await Task.sleep(for: .seconds(11))
            print("VOLUME TRACED CANVAS \(Int(size.width))x\(Int(size.height)), \(view.renderer.pathTraceSampleCount) samples")
        }
    }

    /// Plays the bakes on the real canvas for three seconds and leaves them playing for the picture.
    private static func checkPlayback(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState
        try setUpAll(state)
        state.shadingMode = .materialPreview
        try await Task.sleep(for: .seconds(1))
        let renderer = try canvas(controller).renderer
        var presented = 0, longest = 0.0, frames = Set<Int>()
        let old = renderer.onPresentation
        renderer.onPresentation = { sample in
            presented += 1
            longest = max(longest, sample.intervalMilliseconds ?? 0)
            old?(sample)
        }
        state.startPlayback()
        let clock = ContinuousClock(), start = clock.now
        while clock.now - start < .seconds(3) {
            frames.insert(state.currentFrame)
            try await Task.sleep(for: .milliseconds(5))
        }
        renderer.onPresentation = old
        print("VOLUME PLAYBACK \(frames.count) different frames, \(presented) pictures shown in 3 s, longest gap \(longest) ms, \(state.actualFPS) fps")
        try require(state.isPlaying && frames.count > 12, "the bake plays")
    }

    /// Quick and Realistic pictures of one moment, and a second moment to show that the bake moves.
    private static func renderAll(_ state: DocumentEditorState) throws {
        try setUpAll(state)
        guard let folder = ProcessInfo.processInfo.environment["MACPOLY_SNAPSHOT_DIR"].map(URL.init(fileURLWithPath:)) else { return }
        func packet(_ frame: Int, aspect: Double = 480.0 / 270) -> RenderPacket {
            SceneEvaluator().evaluate(snapshot: state.snapshot, frame: frame, quality: .full, cameraOverride: state.editorCamera.cameraOverride(aspectRatio: aspect), aspectRatio: aspect)
        }
        let quick = try OffscreenRenderer(), settings = RenderSettings(width: 480, height: 270)
        let shot = try quick.renderFrame(packet: packet(20), settings: settings), early = try quick.renderFrame(packet: packet(6), settings: settings)
        try shot.pngData.write(to: folder.appendingPathComponent("volumes-quick.png"))
        try early.pngData.write(to: folder.appendingPathComponent("volumes-quick-early.png"))
        try require(shot.rgba8SRGBBytes != early.rgba8SRGBBytes, "the bake moves")
        print("VOLUME QUICK 480x270 \(shot.renderTimeMilliseconds) ms")
        guard let device = MTLCreateSystemDefaultDevice(), MetalPathTracer.isSupported(device: device) else { return print("VOLUME REALISTIC not supported here") }
        let clock = ContinuousClock(), start = clock.now
        let traced = try MetalPathTracer(device: device).renderFrame(packet: packet(20), width: 480, height: 270, settings: PathTracerSettings(samplesPerPixel: 32))
        print("VOLUME REALISTIC 480x270, 32 samples, \(clock.now - start)")
        try traced.pngData.write(to: folder.appendingPathComponent("volumes-realistic.png"))
    }

    // MARK: - Checks

    /// What another program, such as VoiceOver or an interface test, finds in this app by that name. Calls to the own process run right
    /// here, so they have to come from the main thread. Each one ends what it made, as it would for another program.
    private static func reachableHandles() -> Set<String> {
        func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            autoreleasepool {
                var value: CFTypeRef?
                return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
            }
        }
        var found = Set<String>(), open = [AXUIElementCreateApplication(getpid())], seen = 0
        while let element = open.popLast(), seen < 20_000 {
            seen += 1
            if let name = value(element, kAXIdentifierAttribute) as? String, name.hasPrefix("macpoly.volume.handle.") { found.insert(name) }
            open += value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
        }
        return found
    }

    /// Everything a new box needs is in view, can be read by other programs and can be dragged, in a large and in the smallest window.
    private static func checkNewBoxes() async throws {
        for size in [NSSize(width: 1440, height: 952), NSSize(width: 1024, height: 732)] {
            for kind in [SceneVolume.Kind.smoke, .fire, .fog] {
                let document = MacPolyDocument(template: .defaultScene), other = StudioWindowController(document: document), state = document.editorState
                document.addWindowController(other)
                volumeDocuments.append(document)
                guard let shown = other.window else { throw Trouble(description: "Volumes: no window") }
                shown.setFrame(NSRect(origin: InterfaceSnapshots.origin, size: size), display: true)
                shown.orderFront(nil)
                defer { shown.orderOut(nil); document.updateChangeCount(.changeCleared); document.close() }
                try await Task.sleep(for: .milliseconds(900))
                state.activeGizmoTool = .translate
                state.addVolume(kind)
                try await Task.sleep(for: .milliseconds(900))
                let view = try canvas(other), what = "\(kind.title) in \(Int(size.width))x\(Int(size.height))"
                guard let camera = state.currentPacket?.activeCamera, let id = state.activeVolume?.id, let box = state.volumeBoxes.first(where: { $0.id == id })?.box else {
                    throw Trouble(description: "Volumes: no new box, \(what)")
                }
                let look = VolumeView(viewProjection: camera.viewProjMatrix, size: [view.bounds.width, view.bounds.height])
                let dots = GasSettings.Side.allCases.map(box.handle)
                for place in box.corners + dots {
                    guard let at = look.point(place), view.bounds.contains(NSPoint(x: at.x, y: at.y)) else { throw Trouble(description: "Volumes: \(what) is not wholly in view") }
                }
                for side in GasSettings.Side.allCases {
                    guard let at = look.point(box.handle(side)) else { continue }
                    let hit = shown.contentView?.hitTest(view.convert(NSPoint(x: at.x, y: at.y), to: shown.contentView?.superview))
                    if hit !== view { print("VOLUME DOT \(what): \(side) lies under \(hit.map { String(describing: type(of: $0)) } ?? "nothing")") }
                }
                try require(reachableHandles().count == 6, "six dots to read, \(what)")
                state.clearSelection()
                try await Task.sleep(for: .milliseconds(300))
                try require(reachableHandles().isEmpty, "no dots without a selection, \(what)")
                state.updateSelection { $0.selectSingleObject(id) }
                try await Task.sleep(for: .milliseconds(300))
                try require(reachableHandles().count == 6, "six dots after selecting it again, \(what)")

                // The top dot, which the Move arrow may cross.
                view.renderer.treatCurrentFrameAsDisplayed()
                guard let top = look.point(box.handle(.top)), let press = NSEvent.mouseEvent(with: .leftMouseDown,
                    location: view.convert(NSPoint(x: top.x, y: top.y), to: nil), modifierFlags: [], timestamp: 0, windowNumber: shown.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { throw Trouble(description: "Volumes: no press") }
                view.mouseDown(with: press)
                try require(state.volumeCanvas.draggedSide == .top, "a press on the top dot takes hold of it, \(what)")
                state.volumeCanvas.cancel(in: state)
                view.mouseUp(with: press)
            }
        }
        print("VOLUME DOTS PASSED")
    }

    private static func checkVolumes(_ controller: StudioWindowController) async throws {
        endBakes()
        let state = controller.macPolyDocument.editorState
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

        // Selecting by the outline, away from every handle, whatever tool is chosen.
        guard let edge = try box().edges.first(where: { $0.sides == [.right, .front] }) else { throw Trouble(description: "Volumes: no edge") }
        for tool in [GizmoToolKind.select, .translate] {
            state.setActiveGizmoTool(tool)
            state.clearSelection()
            try await ready()
            let line = try aim(edge.a + (edge.b - edge.a) * 0.8)
            try send(.leftMouseDown, line)
            try send(.leftMouseUp, line)
            try require(state.selection.selectedObjectIDs == [id] && state.activeVolume?.id == id, "a click on the outline selects it with \(tool)")
        }

        // The same with a real bake in every look, and with a block in front of the outline, which takes the click.
        state.setActiveGizmoTool(.select)
        try store(state, id)
        let look = BeautifulView.shared.look, shading = state.shadingMode, corner = edge.a + (edge.b - edge.a) * 0.8
        for (name, mode, stage) in [("Solid", ShadingMode.solid, StageLook?.none), ("Material", .materialPreview, nil), ("Golden Hour", .materialPreview, .goldenHour)] {
            (state.shadingMode, BeautifulView.shared.look) = (mode, stage)
            state.clearSelection()
            try await ready()
            // `showsStage` alone is also true in Material without a stage look.
            try require(state.shadingMode == mode && (state.showsStage && BeautifulView.shared.look != nil) == (stage != nil), "the canvas shows \(name)")
            let line = try aim(corner)
            try send(.leftMouseDown, line)
            try send(.leftMouseUp, line)
            try require(state.selection.selectedObjectIDs == [id], "a click on the outline of baked smoke selects it in \(name)")
        }
        (state.shadingMode, BeautifulView.shared.look) = (shading, look)
        guard let camera = state.currentPacket?.activeCamera else { throw Trouble(description: "Volumes: no camera") }
        let cube = MeshHandle.cube(size: [0.3, 0.3, 0.3])
        let block = SceneObject(name: "Block", collectionID: state.snapshot.rootCollectionID, transform: .init(translation: corner + (camera.position - corner) * 0.2),
                                kind: .mesh(.init(meshID: cube.meshID, materialSlots: [nil])))
        try require(state.commit(.addObject(object: block, mesh: cube)), "a block in front")
        state.clearSelection()
        try await ready()
        let covered = try aim(corner)
        try send(.leftMouseDown, covered)
        try send(.leftMouseUp, covered)
        try require(state.selection.selectedObjectIDs == [block.id], "a block in front of the outline takes the click")
        try require(state.commit(.batch(commands: [.deleteObjects(objectIDs: [block.id], keepChildren: false), .setVolumeBake(objectID: id, nil)], label: "Clear")), "clear")
        state.updateSelection { $0.selectSingleObject(id) }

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

        // This window must not answer for the new ones.
        state.clearSelection()
        try await pause()
        try require(reachableHandles().isEmpty, "no dots before a new box")
        try await checkNewBoxes()
        state.updateSelection { $0.selectSingleObject(id) }

        // One bake, from the palette's command to the timeline.
        state.editVolume(id) { $0.simulation?.endFrame = 23 }
        let clock = ContinuousClock(), start = clock.now
        state.runVolumeCommand("bake")
        for _ in 0..<2400 where state.volumes.isRunning { try await pause(50) }
        try require(!state.volumes.isRunning, "the bake ends in time")
        print("VOLUME BAKE \(clock.now - start), \(state.snapshot.volumeBakes[id]?.byteCount ?? 0) bytes")
        try require(VolumeRun.status(of: id, in: state.committedSnapshot) == .current, "the bake is current")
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
        try require(VolumeRun.status(of: id, in: good.editorState.snapshot) == .current && good.editorState.statusBannerMessage?.contains("baked smoke") != true, "a bake is there after opening")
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
