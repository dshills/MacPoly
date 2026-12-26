#if DEBUG
import AppKit
import PolyCore
import PolyEvaluation
import PolyMetal
import simd
import SwiftUI

/// Interface pictures of particles, forces and shattering, with held progress for the panels and the real engines on the canvas. "effects-check" also drives the real
/// canvas with made-up events, so it needs no pointer, focus or visible window. A failed check ends the run with an error.
@MainActor
extension InterfacePicture {
    private static var effectDocuments: [MacPolyDocument] = []

    private enum Panel { case particles, moreParticles, force, shatter }

    private static func service(_ progress: Double? = nil, solving: Bool = true, problem: String? = nil,
                                shatter: @escaping @Sendable (DocumentSnapshot, ObjectID, ShatterSettings) throws -> ShatterResult = EffectsService.live.shatter) -> EffectsService {
        EffectsService(shatter: shatter, particles: { _, _, _, _ in ParticleFrame() }, progress: { document in
            guard let progress else { return [] }
            return MainActor.assumeIsolated {
                let shown = effectDocuments.map(\.editorState).first { $0.snapshot.documentID == document }?.snapshot
                return (shown?.objectOrder ?? []).filter { shown?.objects[$0]?.particles != nil }
                    .map { .init(emitter: $0, fraction: progress, isSolving: solving, problem: problem) }
            }
        })
    }

    private static func effectsBoard(_ name: String, height: CGFloat = 1000, _ columns: [(Panel, @MainActor (DocumentEditorState) throws -> Void)]) -> [InterfacePicture] {
        [false, true].map { light in
            InterfacePicture("effects-\(name)" + (light ? "-light" : ""), size: NSSize(width: 1500, height: height + 60), appearance: light ? .light : .dark, settle: 2500) { _ in
                for key in ["particles", "force", "shatter"] { UserPreferences.shared.defaults.set(true, forKey: "macpoly.section.open.macpoly.inspector.\(key)") }
                effectDocuments = []
                let palette = UserPreferences.shared.appearance.palette(scheme: light ? .light : .dark)
                let views = try columns.map { panel, make in
                    let document = MacPolyDocument(template: .defaultScene), state = document.editorState
                    effectDocuments.append(document)
                    try addVase(state)
                    try make(state)
                    state.effects.follow(state)
                    return Group {
                        switch panel {
                        case .particles: ParticleSection(editor: state)
                        case .moreParticles: ParticleSection(editor: state, showsMore: true)
                        case .force: ForceSection(editor: state)
                        case .shatter: ShatterSection(editor: state, object: state.activeObject!)
                        }
                    }
                    .font(.system(size: 12)).frame(width: 320).padding(10)
                }
                let host = NSHostingController(rootView: HStack(alignment: .top, spacing: 10) { ForEach(views.indices, id: \.self) { views[$0] } }
                    .frame(maxHeight: .infinity, alignment: .top)
                    .environment(\.studioColors, palette).tint(palette.accent).background(palette.sidebar))
                let window = NSWindow(contentViewController: host)
                window.styleMask = [.borderless]
                window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
                window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 20, y: InterfaceSnapshots.origin.y + 10, width: CGFloat(columns.count) * 350, height: height), display: true)
                window.isReleasedWhenClosed = false
                window.orderFront(nil)
            }
        }
    }

    @discardableResult
    private static func addVase(_ state: DocumentEditorState) throws -> ObjectID {
        let mesh = MeshHandle.cylinder(radius: 0.6, height: 1.8)
        let vase = SceneObject(name: "Vase", collectionID: state.snapshot.rootCollectionID, transform: .init(translation: [0, 0.9, 0]), kind: .mesh(.init(meshID: mesh.meshID)))
        let old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
        try commit(.batch(commands: [.deleteObjects(objectIDs: old, keepChildren: false), .addObject(object: vase, mesh: mesh), .selectObjects(ids: [vase.id])], label: "Set Up Picture"), state)
        return vase.id
    }

    private static func commit(_ command: DocumentCommand, _ state: DocumentEditorState) throws {
        guard state.commit(command) else { throw CheckFailure(description: "Could not set up the picture: \(state.statusBannerMessage ?? "")") }
    }

    private static func emit(_ state: DocumentEditorState, _ starter: ParticleStarter, _ service: EffectsService = service()) {
        state.effects.service = service
        state.chooseParticles(starter)
        state.stopPlayback()
    }

    static var effects: [InterfacePicture] {
        effectsBoard("particles", [
            (.particles, { _ in }),
            (.particles, { emit($0, .sparks, service(0.42)) }),
            (.particles, { emit($0, .burst, service(1, solving: false)) }),
            (.particles, { state in
                emit(state, .snow, service(0, solving: false, problem: "The mesh is open, so particles cannot start inside. Choose Surface, or repair the mesh."))
                state.setParticles(state.particleSelection.changing { $0.origin = .volume; $0.rate = 90_000 })
            })
        ]) + effectsBoard("more", height: 1560, [(.moreParticles, { emit($0, .embers) }), (.moreParticles, { emit($0, .bubbles) })])
            + effectsBoard("forces", height: 800, [
                (.force, { state in
                    let plain = SceneObject(name: "Empty", collectionID: state.snapshot.rootCollectionID, kind: .empty)
                    try commit(.batch(commands: [.addObject(object: plain), .selectObjects(ids: [plain.id])], label: "Add"), state)
                }),
                (.force, { $0.addForce(.wind) }),
                (.force, { emit($0, .sparks); $0.addForce(.attraction); $0.setForces($0.forceSelection.changing { $0.strength = -12 }) }),
                (.force, { emit($0, .snow); $0.addForce(.turbulence) })
            ]) + effectsBoard("shatter", height: 640, [
                (.shatter, { _ in }),
                (.shatter, { $0.effects.aim(at: [0.6, 1.2, 0], on: $0.activeObject!.id) }),
                (.shatter, { state in
                    let sheet = MeshHandle.plane(), object = SceneObject(name: "Sheet", collectionID: state.snapshot.rootCollectionID, kind: .mesh(.init(meshID: sheet.meshID)))
                    try commit(.batch(commands: [.addObject(object: object, mesh: sheet), .selectObjects(ids: [object.id])], label: "Add"), state)
                    state.shatterSelected()
                }),
                (.shatter, { state in
                    try commit(.shatter(Shatter.result(state.snapshot, object: state.activeObject!.id)), state)
                })
            ]) + effectsBoard("stands", height: 760, [
                // Too weak for its own weight, and after the button.
                (.shatter, { state in
                    try commit(.shatter(Shatter.result(state.snapshot, object: state.activeObject!.id, settings: ShatterSettings(strength: 100))), state)
                }),
                (.shatter, { state in
                    try commit(.shatter(Shatter.result(state.snapshot, object: state.activeObject!.id, settings: ShatterSettings(strength: 100))), state)
                    let group = state.snapshot.shatterGroups[0]
                    guard let footing = try Shatter.footing(of: group, in: state.snapshot), !footing.stands, let enough = footing.enough else { throw CheckFailure(description: "100 N/m² should be too little") }
                    try commit(.setShatterStrength(group: group.id, strength: enough), state)
                })
            ]) + [StudioAppearance.dark, .light].flatMap { look -> [InterfacePicture] in
                let suffix = look == .light ? "-light" : ""
                return [
                    InterfacePicture("effects-canvas" + suffix, appearance: look) { controller in
                        let state = controller.macPolyDocument.editorState
                        _ = try forces(state)
                    },
                    InterfacePicture("effects-canvas-wind" + suffix, appearance: look) { controller in
                        let state = controller.macPolyDocument.editorState, ids = try forces(state)
                        state.updateSelection { $0.selectSingleObject(ids[.wind]!) }
                        state.activeGizmoTool = .rotate
                    }
                ]
            } + [StudioAppearance.dark, .light].flatMap { look -> [InterfacePicture] in
                let suffix = look == .light ? "-light" : ""
                return [InterfacePicture("effects-shattered-ball" + suffix, appearance: look, settle: 1500) { try shatteredBall($0) },
                        InterfacePicture("effects-sparks-wind" + suffix, appearance: look, settle: 1500) { try sparksInWind($0) }]
            } + [InterfacePicture("effects-check", settle: 600) { try await checkEffects($0) }]
    }

    /// A vase with one of each force around it.
    private static func forces(_ state: DocumentEditorState) throws -> [ForceField.Kind: ObjectID] {
        let vase = try addVase(state)
        state.effects.service = service(0.42)
        var ids = [ForceField.Kind: ObjectID](), commands = [DocumentCommand]()
        for (kind, place) in [(ForceField.Kind.wind, SIMD3(-2.6, 1.2, 0)), (.vortex, [2.6, 1.0, 0]), (.attraction, [-1.3, 3.0, 0]), (.turbulence, [1.5, 3.0, 0])] {
            var object = EffectPlacement.force(kind, name: kind.title, near: vase, in: state.snapshot)
            object.transform.translation = place
            if object.forceField?.radius != nil { object.forceField?.radius = 1.3 }
            ids[kind] = object.id
            commands.append(.addObject(object: object))
        }
        try commit(.batch(commands: commands + [.selectObjects(ids: [])], label: "Set Up Picture"), state)
        state.activeGizmoTool = .select
        state.editorCamera.yaw = 0.3
        state.editorCamera.pitch = 0.2
        state.editorCamera.frame(bounds: BoundingBox3d(points: [[-3.6, 0, -0.6], [3.8, 3.8, 0.6]]), marginFraction: 0.1, aspectRatio: state.viewportAspectRatio)
        state.reevaluateScene()
        return ids
    }

    /// Everything here is real: the cutter, the run and the bonds that break when the ball lands.
    private static func shatteredBall(_ controller: StudioWindowController) throws {
        let state = controller.macPolyDocument.editorState
        try addFloor(state)
        let mesh = MeshHandle.uvSphere(radius: 0.6, segments: 48, rings: 24)
        let clay = MaterialResource(name: "Clay", baseColorFactor: [0.72, 0.3, 0.18, 1], roughnessFactor: 0.6)
        let ball = SceneObject(name: "Ball", collectionID: state.snapshot.rootCollectionID, transform: .init(translation: [0, 2.6, 0]),
                               kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [clay.id])), physics: ObjectPhysics())
        try commit(.batch(commands: [.createMaterial(material: clay), .addObject(object: ball, mesh: mesh), .selectObjects(ids: [ball.id])], label: "Set Up Picture"), state)
        var settings = ShatterSettings(pieces: 40)
        settings.focus = [0, 2.0, 0]
        try commit(.shatter(Shatter.result(state.snapshot, object: ball.id, settings: settings)), state)
        state.physics.simulate(in: state)
        look(at: BoundingBox3d(points: [[-1.7, 0, -1.2], [1.7, 1.5, 1.2]]), state)
        var isShown = false
        InterfaceSnapshots.isReady = {
            guard !state.physics.isRunning, state.snapshot.physics?.result != nil else { return false }
            if !isShown {
                isShown = true
                state.stopPlayback()
                state.clearSelection()
                state.currentFrame = 34
                state.reevaluateScene()
            }
            return true
        }
    }

    private static func sparksInWind(_ controller: StudioWindowController) throws {
        let state = controller.macPolyDocument.editorState
        try addFloor(state)
        state.addEmitter(.embers)
        state.addForce(.wind)
        state.setForces(state.forceSelection.changing { $0.strength = 4 })
        look(at: BoundingBox3d(points: [[-2.4, 0, -0.8], [3.4, 2.6, 0.8]]), state)
        state.stopPlayback()
        state.currentFrame = 60
        state.reevaluateScene()
        InterfaceSnapshots.isReady = { state.currentPacket?.awaitsParticles == false }
    }

    private static func addFloor(_ state: DocumentEditorState) throws {
        let old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
        let mesh = MeshHandle.plane(width: 14, depth: 14), stone = MaterialResource(name: "Stone", baseColorFactor: [0.42, 0.44, 0.48, 1], roughnessFactor: 0.85)
        let floor = SceneObject(name: "Floor", collectionID: state.snapshot.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [stone.id])))
        try commit(.batch(commands: [.deleteObjects(objectIDs: old, keepChildren: false), .createMaterial(material: stone), .addObject(object: floor, mesh: mesh),
                                     .selectObjects(ids: [])], label: "Set Up Picture"), state)
        state.shadingMode = .materialPreview
    }

    private static func look(at bounds: BoundingBox3d, _ state: DocumentEditorState) {
        state.editorCamera.yaw = 0.35
        state.editorCamera.pitch = 0.28
        state.editorCamera.frame(bounds: bounds, marginFraction: 0.05, aspectRatio: state.viewportAspectRatio)
    }

    private static func checkEffects(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState, ids = try forces(state)
        func pause() async throws {
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                              context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(event, atStart: false) }
            try await Task.sleep(for: .milliseconds(300))
        }
        func place(_ kind: ForceField.Kind) -> SIMD3<Double> { state.snapshot.worldMatrix(objectID: ids[kind]!).transformPoint(.zero) }
        func drag(from start: SIMD3<Double>, by steps: [NSPoint]) async throws {
            let (view, at) = try await aim(start, controller)
            func send(_ type: NSEvent.EventType, _ by: NSPoint) {
                guard let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: at.x + by.x, y: at.y + by.y), modifierFlags: [], timestamp: 0,
                                                     windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
                switch type {
                case .leftMouseDown: view.mouseDown(with: event)
                case .leftMouseDragged: view.mouseDragged(with: event)
                default: view.mouseUp(with: event)
                }
            }
            send(.leftMouseDown, .zero)
            for step in steps { send(.leftMouseDragged, step) }
            send(.leftMouseUp, steps.last ?? .zero)
        }
        try await pause()
        for tool in [GizmoToolKind.select, .translate] {
            state.setActiveGizmoTool(tool)
            for kind in ForceField.Kind.allCases {
                state.clearSelection()
                try await click(place(kind), controller)
                try check(state.selection.selectedObjectIDs == [ids[kind]!], "a click selects \(kind.title) with \(tool)")
            }
        }
        state.setActiveGizmoTool(.select)
        state.clearSelection()
        state.overlayOptions.showPhysics = false
        try await click(place(.wind), controller)
        try check(state.selection.selectedObjectIDs.isEmpty, "a hidden force takes no click")
        state.overlayOptions.showPhysics = true

        // Moving and turning, each in one undo step.
        try await click(place(.wind), controller)
        guard let camera = state.currentPacket?.activeCamera else { throw CheckFailure(description: "No camera") }
        let size = SIMD2(Double(state.viewportSizePoints.width), Double(state.viewportSizePoints.height)), from = place(.wind)
        let reach = GizmoController.gizmoWorldScale(pivotWorld: from, camera: camera, viewportSizePoints: size)
        let before = state.snapshot.objects[ids[.wind]!]!.transform
        state.setActiveGizmoTool(.translate)
        try await pause()
        try await drag(from: from + [0, reach * 0.75, 0], by: [NSPoint(x: 0, y: 30), NSPoint(x: 0, y: 60)])
        try check(place(.wind).y > from.y + 0.05 && abs(place(.wind).x - from.x) < 1e-6, "the arrow moves a force along one axis")
        try await pause()
        state.performUndo()
        try await pause()
        try check(state.snapshot.objects[ids[.wind]!]!.transform == before, "in one undo step")
        state.setActiveGizmoTool(.rotate)
        try await pause()
        try await drag(from: from + simd_normalize([1, 1, 0]) * reach, by: [NSPoint(x: -20, y: 20), NSPoint(x: -45, y: 30)])
        let turned = state.snapshot.objects[ids[.wind]!]!.transform
        try check(turned.translation == before.translation && turned.rotation.angularDistanceDegrees(to: before.rotation) > 5, "a ring turns it in place")

        // The breaking point.
        guard let vase = state.snapshot.objects.values.first(where: { $0.name == "Vase" }) else { throw CheckFailure(description: "No vase") }
        state.updateSelection { $0.selectSingleObject(vase.id) }
        state.setActiveGizmoTool(.translate)
        state.effectsCanvas.choosePoint(on: vase.id, in: state)
        try await pause()
        let revision = state.snapshot.revision
        try await click([3.4, 3.6, 0], controller)
        try check(state.effectsCanvas.isChoosingPoint(in: state) && state.effects.settings(for: vase.id).focus == nil, "a click beside the object asks again")
        try await click([0, 1.3, 0], controller)
        guard let focus = state.effects.settings(for: vase.id).focus else { throw CheckFailure(description: "Check failed: a click sets the breaking point") }
        try check(abs(simd_length(SIMD2(focus.x, focus.z)) - 0.6) < 0.05, "on the surface that was clicked")
        try check(!state.effectsCanvas.isChoosingPoint(in: state) && state.selection.selectedObjectIDs == [vase.id] && state.snapshot.revision == revision, "and nothing else")
        let materials = state.snapshot.materials
        state.shatterSelected()
        for _ in 0..<1500 where state.effects.breaking != nil { try await Task.sleep(for: .milliseconds(20)) }
        try check(state.snapshot.shatterGroups.count == 1 && state.selection.selectedObjectIDs.count >= 20, "Shatter selects the pieces: \(state.effects.failure?.message ?? "")")
        state.putBackTogether(state.snapshot.shatterGroups[0])
        try check(state.snapshot.shatterGroups.isEmpty && state.snapshot.objects[vase.id] == vase && state.selection.selectedObjectIDs == [vase.id], "and they go back together, exactly as before")
        try check(state.snapshot.materials == materials, "without leaving the material of the broken faces behind")

        // The Add panel finds them by name, by what they do, and beside smoke.
        for (search, id) in [("sparks", "particles.sparks"), ("snow", "particles.snow"), ("emitter", "particles.droplets"), ("fountain", "particles.droplets"), ("wind", "force.wind"), ("vortex", "force.vortex"), ("force field", "force.turbulence")] {
            try check(AddPanel.effects(matching: search).contains(id), "a search for \(search) finds \(id)")
        }
        let all = AddPanel.effects(matching: ""), smoke = SceneVolume.Kind.allCases.map(\.rawValue)
        try check(Array(all.suffix(smoke.count)) == smoke && all.count == ParticleStarter.allCases.count + ForceField.Kind.allCases.count + smoke.count, "all of them are listed")

        // The shot shows none of it.
        state.setWorkspace(.render)
        try check(state.effectsCanvas.overlay(over: nil, in: state, backdrop: nil) == nil, "the shot shows no forces")
        state.setWorkspace(.model)
        print("EFFECTS CHECKS PASSED")
    }
}
#endif
