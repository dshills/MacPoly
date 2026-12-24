#if DEBUG
import AppKit
import PolyCore
import PolyEvaluation
import PolyMetal
import simd

/// Pictures and checks for faults that only showed on a real screen.
extension InterfacePicture {
    static let screenFaults: [InterfacePicture] = [
        InterfacePicture("unwrap-small", example: "SculptedVaseStudio", size: NSSize(width: 1024, height: 700), appearance: .light, settle: 4000,
                         stage: .uvMaterials, surface: .unwrap) { controller in
            let state = controller.macPolyDocument.editorState
            if let vase = state.snapshot.objects.values.first(where: { $0.name == "ArtisanVase" }) {
                state.updateSelection { $0.selectSingleObject(vase.id) }
            }
            state.uv.sync(state)
        },
        InterfacePicture("unwrap-edit", example: "SculptedVaseStudio", size: NSSize(width: 1440, height: 900), appearance: .light, settle: 4000,
                         stage: .uvMaterials, surface: .unwrap) { controller in
            let state = controller.macPolyDocument.editorState
            if let vase = state.snapshot.objects.values.first(where: { $0.name == "ArtisanVase" }) {
                state.updateSelection { $0.selectSingleObject(vase.id) }
            }
            state.setInteractionMode(.edit)
        },
        InterfacePicture("tracing-stopped", size: NSSize(width: 1440, height: 900), appearance: .light) { try await stopTracing($0) },
        InterfacePicture("tracing-stopped-small", size: NSSize(width: 1024, height: 700), appearance: .dark) { try await stopTracing($0) },
        InterfacePicture("tracing-stopped-render", size: NSSize(width: 1440, height: 900), appearance: .dark, stage: .render) { try await stopTracing($0) },
        InterfacePicture("tracing-stopped-agent", size: NSSize(width: 1024, height: 700), appearance: .dark) { try await stopTracingWhileAnAgentBuilds($0) },
        InterfacePicture("record-check", size: NSSize(width: 1440, height: 900), appearance: .light, stage: .animate) { try await record($0) },
    ]

    private struct FaultFailure: Error, CustomStringConvertible { let description: String }
    private static func expectFault(_ holds: Bool, _ what: String) throws {
        guard holds else { throw FaultFailure(description: "Check failed: \(what)") }
        print("CHECK \(what)")
    }

    private static func expectQuiet(_ holds: Bool, _ what: String) throws {
        if !holds { throw FaultFailure(description: "Check failed: \(what)") }
    }

    /// Every attempt is lost, so nothing is ever traced at the size of the window.
    @MainActor private static func stopTracing(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState
        func canvases(_ view: NSView) -> [ViewportMTKView] { ((view as? ViewportMTKView).map { [$0] } ?? []) + view.subviews.flatMap(canvases) }
        guard let canvas = controller.window?.contentView.map(canvases)?.first else { throw FaultFailure(description: "no canvas") }
        canvas.renderer.loseEveryTrace()
        func stops() async throws -> Bool {
            for _ in 0..<150 where !state.tracingStopped { try await Task.sleep(for: .milliseconds(100)) }
            return state.tracingStopped
        }
        if state.workspace == .render { state.renderEngine = .pathTracer } else { state.shadingMode = .pathTraced }
        state.reevaluateScene()
        try expectQuiet(!state.tracingStopped, "it tries first")
        try expectFault(try await stops(), "ray tracing stops after the last attempt and the view says so")
        state.onRetryTracing?()
        try await Task.sleep(for: .milliseconds(100))
        try expectFault(!state.tracingStopped, "a click tries again")
        try expectFault(try await stops(), "it stops again when nothing got better")
    }

    /// Everything in the window that a screen reader finds under one of these names.
    @MainActor private static func elements(_ names: [String], in window: NSWindow) -> [String: AnyObject] {
        var found: [String: AnyObject] = [:], seen = Set<ObjectIdentifier>(), open: [AnyObject] = window.contentView.map { [$0] } ?? []
        while let element = open.popLast() {
            guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
            if let name = element.accessibilityIdentifier?(), names.contains(name) { found[name] = element }
            open += (element.accessibilityChildren?() ?? []).map { $0 as AnyObject }
            open += (element as? NSView)?.subviews ?? []
        }
        return found
    }

    /// Only what the person can fix shows while an agent builds. The picture is taken then.
    @MainActor private static func stopTracingWhileAnAgentBuilds(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState
        guard let window = controller.window else { throw FaultFailure(description: "no window") }
        let message = "macpoly.viewport.tracingStoppedBadge", other = "macpoly.viewport.turntableBadge", status = "macpoly.agent.status"
        func shown(_ names: Set<String>) async throws -> Bool {
            for _ in 0..<30 {
                if Set(elements([message, other, status], in: window).keys) == names { return true }
                try await Task.sleep(for: .milliseconds(100))
            }
            print("FOUND", elements([message, other, status], in: window).keys.sorted())
            return false
        }
        // SwiftUI describes its views only when somebody listens, as a screen reader does.
        let listening = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        NSApp.accessibilitySetValue(true, forAttribute: listening)
        defer { NSApp.accessibilitySetValue(false, forAttribute: listening) }
        let agent = LiveAgent(id: 1)
        _ = agent.status()
        try expectFault(agent.isQuiet && state.agent === agent, "an agent builds in quiet mode")
        try await stopTracing(controller)
        state.isTurntableActive = true
        try expectFault(try await shown([message, status]), "quiet mode shows the message and no other badge")
        agent.takeOver()
        try expectFault(try await shown([message, other, status]), "both badges show when the person takes over")
        agent.handBack()
        try expectFault(try await shown([message, status]), "only the message stays when the agent goes on")
        let button = elements([message], in: window)[message]
        try expectFault(button?.accessibilityPerformPress?() == true, "the message can be pressed in quiet mode")
        for _ in 0..<20 where state.tracingStopped { try await Task.sleep(for: .milliseconds(20)) }
        try expectFault(!state.tracingStopped, "pressing it tries again")
        for _ in 0..<150 where !state.tracingStopped { try await Task.sleep(for: .milliseconds(100)) }
        try expectFault(try await shown([message, status]), "the message comes back when nothing got better")
        state.isTurntableActive = false
    }

    @MainActor private static func record(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState
        guard let id = state.snapshot.objects.values.first(where: { $0.kind.meshData != nil })?.id else { throw FaultFailure(description: "no mesh") }
        state.updateSelection { $0.selectSingleObject(id) }
        let start = state.snapshot.objects[id]!.transform.translation
        func shown() -> SIMD3<Double> { state.currentPacket?.evaluatedPose.objectTransforms[id]?.translation ?? state.snapshot.objects[id]!.transform.translation }
        func keys() -> Int {
            state.committedSnapshot.playingClip?.tracks.first { $0.target == .objectTranslation(id) }?.keyframes.count ?? 0
        }
        func near(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Bool { simd_distance(a, b) < 1e-9 }
        /// Undo joins everything that happens before the next event. Waiting alone does not end a step, so each one gets an event.
        func pause() async throws {
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                              context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(event, atStart: false) }
            try await Task.sleep(for: .milliseconds(60))
            try expectQuiet(state.undoManager?.groupingLevel ?? 0 == 0, "each step ends before the next")
        }
        func drag(_ steps: [SIMD3<Double>], commit: Bool = true) async throws {
            let session = GizmoDragSession(tool: .translate, handle: .xAxis, space: .world, pivotWorld: shown(), axisFrame: matrix_identity_double3x3,
                                           startRayOrigin: .zero, startRayDirection: [0, 0, -1], startHitPoint: .zero, startScreenPoint: .zero)
            guard state.beginGizmoPreview(session: session) else { throw FaultFailure(description: "the drag did not start") }
            for step in steps { state.updateGizmoPreview(delta: GizmoDragDelta(translationDelta: step)) }
            if commit { _ = state.commitGizmoPreview() } else { state.cancelGizmoPreview() }
            try await pause()
        }
        state.snapSettings.enabled = false
        state.currentFrame = 0
        try await drag([[1, 0, 0]])
        try expectFault(state.committedSnapshot.clips.isEmpty, "a move without Record adds no key")
        // The fields as the panel filled them at the first step of a drag. Typing in another one must keep the drag.
        var early = try TransformFields(snapshot: state.sceneToMove, object: state.sceneToMove.objects[id]!, world: false)
        try await drag([[0.01, 0, 0], [2, 0, 0]])
        early.position.y = "1.5"
        try expectFault(try early.commit(to: state) && near(shown(), [start.x + 3, 1.5, start.z]), "typing after a drag keeps the drag")
        try await pause()
        state.performUndo()
        try await pause()
        state.performUndo()
        try await pause()
        try expectFault(near(shown(), start + [1, 0, 0]), "the drag and the typed value are two steps")
        state.autoKeyEnabled = true
        try await drag([[1, 0, 0], [2, 0, 0]])
        try expectFault(keys() == 1 && state.committedSnapshot.clips.count == 1, "the first recorded move adds a key")
        try expectFault(near(shown(), start + [3, 0, 0]), "the object stays where the drag left it")
        state.currentFrame = 24
        state.reevaluateScene()
        try await drag([[0, 1, 0]], commit: false)
        try expectFault(keys() == 1 && near(shown(), start + [3, 0, 0]), "a canceled drag adds no key")
        try await drag([[0, 1, 0], [0, 2, 0]])
        try expectFault(keys() == 2 && near(shown(), start + [3, 2, 0]), "a later move is keyed where it ends")
        state.currentFrame = 12
        state.reevaluateScene()
        try expectFault(near(shown(), start + [3, 1, 0]), "the object moves between the keys")
        try await drag([[0, 0, 1]])
        try expectFault(keys() == 3 && near(shown(), start + [3, 1, 1]), "a move between keys starts from the shown pose")
        state.beginModalTransform(.move)
        state.setModalAxisConstraint(.axis(.x))
        state.appendModalNumericCharacter("4")
        let typed = state.commitModalSession()
        try await pause()
        try expectFault(typed && keys() == 3 && near(shown(), start + [7, 1, 1]), "a typed move is keyed as well")
        state.performUndo()
        try await pause()
        try expectFault(near(shown(), start + [3, 1, 1]) && keys() == 3, "one undo takes back the typed move")
        state.performUndo()
        try await pause()
        try expectFault(keys() == 2, "one undo takes back a move with its key")
        state.performUndo(); try await pause(); state.performUndo()
        try await pause()
        try expectFault(state.committedSnapshot.clips.isEmpty && near(state.snapshot.objects[id]!.transform.translation, start + [1, 0, 0]), "one undo takes back the first recorded move with its clip")
        state.performRedo()
        try await pause()
        try expectFault(keys() == 1, "redo brings it back")

        // Moves of keyed objects, with K afterwards instead of Record. The object is keyed at start + 3 now.
        func type(_ x: String) async throws {
            var fields = try TransformFields(snapshot: state.sceneToMove, object: state.sceneToMove.objects[id]!, world: false)
            fields.position.x = x
            guard try fields.commit(to: state) else { throw FaultFailure(description: "the typed move was refused") }
            state.noteMove(of: [id])
            try await pause()
        }
        state.autoKeyEnabled = false
        state.currentFrame = 24
        state.reevaluateScene()
        try await drag([[0, 1, 0]])
        try expectFault(keys() == 1 && state.pendingTemporaryPoseWarning != nil, "a move of a keyed object asks for a key")
        try expectFault(near(shown(), start + [3, 1, 0]), "the move stays visible without a key")
        state.currentFrame = 25
        try expectFault(near(shown(), start + [3, 0, 0]) && state.pendingTemporaryPoseWarning == nil, "it goes back when the playhead moves on")
        state.currentFrame = 24
        try await drag([[0, 1, 0]])
        state.insertKeyframeForActiveSelection()
        try await pause()
        try expectFault(keys() == 2 && near(shown(), start + [3, 1, 0]), "K keeps a dragged move")
        state.currentFrame = 36
        state.reevaluateScene()
        try await type("2")
        try expectFault(near(shown(), [2, start.y + 1, start.z]) && state.sceneToMove.objects[id]!.transform.translation.x == 2, "a typed move shows in the view and in the fields")
        state.insertKeyframeForActiveSelection()
        try await pause()
        try expectFault(keys() == 3 && near(shown(), [2, start.y + 1, start.z]), "K keeps a typed move")
        state.currentFrame = 40
        state.reevaluateScene()
        try await type("8")
        state.performUndo()
        try await pause()
        state.insertKeyframeForActiveSelection()
        try await pause()
        try expectFault(keys() == 4 && near(shown(), [2, start.y + 1, start.z]), "K after an undo keys what the canvas shows")
        state.autoKeyEnabled = true
        state.currentFrame = 44
        state.reevaluateScene()
        try await type("5")
        try expectFault(keys() == 5 && near(shown(), [5, start.y + 1, start.z]), "Record keys a typed move")

        // The brush stays behind when the stage changes.
        state.setWorkspace(.sculpt)
        try expectFault(state.selection.mode == .sculpt, "Sculpt starts the brush")
        state.setWorkspace(.animate)
        try expectFault(state.selection.mode == .object && state.activeTool != .sculpt, "Animate moves whole objects")
    }
}
#endif
