#if DEBUG
import AppKit
import PolyCore
import PolyExchange
import SwiftUI
import simd

/// Pictures of the import window when a changed file comes back: a plain change, one that needs an answer, and a character.
@MainActor
extension InterfacePicture {
    private static var replacedDocuments: [MacPolyDocument] = []

    private static func crate(_ kinds: [(String, PrimitiveKind, SIMD3<Double>)], to file: URL) throws {
        var scene = DocumentSnapshot.makeEmpty(name: "Crate")
        for (name, kind, place) in kinds {
            scene = try DocumentReducer.apply(command: .addPrimitive(name: name, kind: kind, transform: Transform(translation: place)), to: scene, selection: SelectionState()).get().snapshot
        }
        try GLBExporter.exportGLB(snapshot: scene, options: .init(approvedLosses: GLBExporter.preflightGLBExport(snapshot: scene).requiredLossCodes)).data.write(to: file)
    }

    private static func turning(_ name: String, _ degrees: Double, _ rig: SkeletonResource) -> AnimationClip {
        let arm = rig.joints.first { $0.name.lowercased().contains("arm") } ?? rig.joints[0], rest = arm.restLocalTransform.rotation
        let keys = [(0, rest), (24, rest * Quatd(axis: [0, 0, 1], angleDegrees: degrees))].map { Keyframe(tick: TimeClock.frameToTicks(frame: $0.0, fps: 24), value: .quat($0.1)) }
        return AnimationClip(name: name, fps: 24, startFrame: 0, endFrame: 24, tracks: [AnimationTrack(target: .jointRotation(rig.id, arm.id), keyframes: keys)])
    }

    private static func hero(_ height: Double, _ moves: [(String, Double)], to file: URL) throws {
        let empty = DocumentSnapshot.makeEmpty(name: "Hero")
        var scene = try DocumentReducer.apply(command: empty.characterCommand(CharacterBody(.hero, height: height), name: "Hero", objectID: ObjectID(), moves: .init(moves: [])).command, to: empty, selection: SelectionState()).get().snapshot
        for id in scene.skeletons.keys { scene.skeletons[id]?.ikConstraints = [] }
        if let rig = scene.skeletons.values.first { for move in moves { let clip = turning(move.0, move.1, rig); scene.clips[clip.id] = clip } }
        try GLBExporter.exportGLB(snapshot: scene, options: .init(approvedLosses: GLBExporter.preflightGLBExport(snapshot: scene).requiredLossCodes)).data.write(to: file)
    }

    /// A character that comes back taller, in a scene where it wears a shirt and has a move of its own.
    private static func returningHero(_ name: String, light: Bool) -> InterfacePicture {
        InterfacePicture(name, size: NSSize(width: 1000, height: 820), appearance: light ? .light : .dark, settle: 4000) { controller in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), file = folder.appendingPathComponent("Hero.glb")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try hero(1.5, [("Wave", 30), ("Nod", 10)], to: file)
            var start = try SceneImportPlan.add([SceneImportSettings().read(file)], to: .makeEmpty(name: "Village")).snapshot
            if let rig = start.skeletons.values.first, let id = start.objectOrder.first(where: { start.objects[$0]?.kind.meshData?.skinBinding != nil }) {
                let greet = turning("Greet", 50, rig)
                start.clips[greet.id] = greet
                start = try DocumentReducer.apply(command: start.dressCommand([Garment(.shirt)], on: id).command, to: start, selection: SelectionState()).get().snapshot
            }
            try hero(1.8, [("Wave", 60), ("Nod", 10), ("Bow", 40)], to: file)
            try show(file, over: start, light: light, controller)
        }
    }

    private static func show(_ file: URL, over scene: DocumentSnapshot, light: Bool, interrupted: Bool = false, _ controller: StudioWindowController, prepare: (DocumentEditorState) throws -> Void = { _ in }) throws {
        let document = MacPolyDocument(imported: scene), state = document.editorState
        replacedDocuments.append(document)
        try prepare(state)
        let palette = state.preferences.appearance.palette(scheme: light ? .light : .dark)
        let session = SceneImportSession([file], projectRate: state.activeClip?.fps, scene: state.committedSnapshot)
        if interrupted { session.slowsReading = .milliseconds(700) }
        // The picture is taken once the file is read, compared and drawn, and, where that is the point, only after the reading was interrupted.
        InterfaceSnapshots.isReady = { (!interrupted || session.interruptions > 0) && !session.isReading && session.items.allSatisfy { $0.failure != nil || session.pictures.strips[$0.url]?.isComplete == true } }
        let host = NSHostingController(rootView: SceneImportView(editor: state, family: .any, files: [file], session: session, dismiss: {})
            .padding(20).frame(width: 760).background(palette.window).environment(\.studioColors, palette).tint(palette.accent))
        // Changing the style of a window that has its content already takes the content out for a moment.
        let window = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentViewController = host
        window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        window.isReleasedWhenClosed = false
        controller.window?.beginSheet(window) { _ in }
        guard interrupted else { return }
        // Takes the content out while the file is being read and puts it back. "READY" says false if it stays on “Reading…”.
        Task {
            while !session.isRunning { try await Task.sleep(for: .milliseconds(10)) }
            try await Task.sleep(for: .milliseconds(200))
            window.contentViewController = nil
            try await Task.sleep(for: .milliseconds(400))
            print("INTERRUPTED \(session.interruptions > 0 ? "while reading" : "after reading")")
            window.contentViewController = host
        }
    }

    private static func returning(_ name: String, light: Bool, edited: Bool, interrupted: Bool = false) -> InterfacePicture {
        InterfacePicture(name, size: NSSize(width: 1000, height: 720), appearance: light ? .light : .dark, settle: 4000) { controller in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), file = folder.appendingPathComponent("Market Stall.glb")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try crate([("Counter", .cube(), .zero), ("Barrel", .cylinder(), [2, 0, 0])], to: file)
            let start = try SceneImportPlan.add([SceneImportSettings().read(file)], to: .makeEmpty(name: "Village")).snapshot
            try show(file, over: start, light: light, interrupted: interrupted, controller) { state in
                if edited, let mesh = state.snapshot.objects.values.first(where: { $0.name == "Counter" })?.kind.meshData.flatMap({ state.snapshot.meshes[$0.meshID] }) {
                    let taller = try mesh.rebuildingWithPositions(mesh.vertices.map { SIMD3($0.position.x, $0.position.y * 1.5, $0.position.z) }).get().clone(withNewID: mesh.meshID)
                    _ = state.commit(.replaceMesh(meshID: mesh.meshID, newMesh: taller, label: "Taller"))
                }
                try crate([("Counter", .uvSphere(), .zero), ("Barrel", .cylinder(), [3, 0, 0]), ("Lantern", .cone(), [0, 2, 0])], to: file)
            }
        }
    }

    static var returningFiles: [InterfacePicture] {
        [returning("import-again", light: false, edited: false), returning("import-again-light", light: true, edited: false),
         returning("import-again-edited", light: false, edited: true), returning("import-again-edited-light", light: true, edited: true),
         returning("import-again-interrupted", light: false, edited: false, interrupted: true),
         returningHero("import-again-character", light: false), returningHero("import-again-character-light", light: true)]
    }
}
#endif
