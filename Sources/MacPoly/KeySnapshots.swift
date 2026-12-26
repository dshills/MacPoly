#if DEBUG
import AppKit
import SwiftUI
import PolyCore
import PolyEvaluation

/// Pictures of the Keys and Curves tabs with a small animated scene.
extension InterfacePicture {
    private static func animated(_ controller: StudioWindowController) throws -> DocumentEditorState {
        let state = controller.macPolyDocument.editorState
        let scene = state.snapshot
        guard let box = scene.objectOrder.first(where: { scene.objects[$0]?.kind.meshData != nil }),
              let light = scene.objectOrder.first(where: { if case .light = scene.objects[$0]?.kind { true } else { false } }),
              let camera = scene.objects.values.first(where: { $0.kind.cameraData != nil })?.id else { throw CocoaError(.fileReadUnknown) }
        func tick(_ frame: Int) -> Int64 { TimeClock.frameToTicks(frame: frame, fps: 24) }
        func keys(_ frames: [Int], _ values: [KeyframeValue], _ mode: InterpolationMode = .linear) -> [Keyframe] {
            zip(frames, values).map { Keyframe(tick: tick($0), value: $1, interpolation: mode) }
        }
        let up = SIMD3<Double>(0, 1, 0)
        let clip = AnimationClip(name: "Bounce", fps: 24, startFrame: 0, endFrame: 95, terminalKeyFrame: 96, tracks: [
            .init(target: .objectTranslation(box), keyframes: keys([0, 18, 36, 54, 72, 95], [
                .vec3([-2, 0.5, 0]), .vec3([-0.8, 2.6, 0.4]), .vec3([0, 0.5, 0.9]), .vec3([0.9, 1.9, 0.6]), .vec3([1.6, 0.5, 0.1]), .vec3([2, 0.5, 0])])),
            .init(target: .objectRotation(box), keyframes: keys([0, 36, 72, 95], [0, 150, 300, 360].map { .quat(Quatd(axis: up, angleDegrees: $0)) })),
            .init(target: .objectScale(box), keyframes: keys([0, 32, 36, 42, 68, 72, 78], [
                .vec3(.one), .vec3([0.9, 1.15, 0.9]), .vec3([1.25, 0.7, 1.25]), .vec3(.one), .vec3([0.95, 1.1, 0.95]), .vec3([1.15, 0.8, 1.15]), .vec3(.one)])),
            .init(target: .lightIntensity(light), keyframes: keys([0, 24, 48, 80], [.scalar(1), .scalar(3), .scalar(2), .scalar(4)], .step)),
            .init(target: .cameraFocalLength(camera), keyframes: keys([0, 95], [.scalar(35), .scalar(60)]))
        ])
        guard state.commit(.createClip(clip: clip)) else { throw CocoaError(.fileWriteUnknown) }
        var settings = state.snapshot.renderSettings
        settings.activeClipID = clip.id
        _ = state.commit(.updateRenderSettings(settings))
        state.syncKeys()
        let all = state.keys.curves
        func refs(_ curve: AnimationCurve) -> Set<KeyRef> { Set(curve.keys.map { .init(curve: curve.id, key: $0.id) }) }
        for edit in [KeyCurveEdit.interpolation(refs(all[0]), .cubicHermite), .ease(refs(all[1]), .init(.back, .easeOut)), .ease(refs(all[2]), .init(.sine))] {
            guard state.commit(.editCurves(clipID: clip.id, edit: edit)) else { throw CocoaError(.fileWriteUnknown) }
        }
        state.syncKeys()
        state.currentFrame = 30
        return state
    }

    private static func pick(_ state: DocumentEditorState, _ curve: Int, _ keys: ClosedRange<Int>) -> Set<KeyRef> {
        let curve = state.keys.curves[curve]
        return Set(keys.map { KeyRef(curve: curve.id, key: curve.keys[$0].id) })
    }

    private static func floating(_ name: String, light: Bool, width: CGFloat, _ prepare: @escaping @MainActor (DocumentEditorState) -> Void,
                                 @ViewBuilder _ panel: @escaping @MainActor (DocumentEditorState) -> some View) -> InterfacePicture {
        InterfacePicture("keys-\(name)" + (light ? "-light" : ""), size: NSSize(width: 1024, height: 740), appearance: light ? .light : .dark, stage: .animate) { controller in
            let state = try animated(controller)
            prepare(state)
            let colors = state.preferences.appearance.palette(scheme: light ? .light : .dark)
            let host = NSHostingController(rootView: panel(state).environment(\.studioColors, colors).background(colors.sidebar))
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.borderless]
            window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            let size = host.sizeThatFits(in: NSSize(width: width, height: 700))
            window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 30, y: InterfaceSnapshots.origin.y + 20, width: size.width, height: size.height), display: true)
            window.isReleasedWhenClosed = false
            window.orderFront(nil)
        }
    }

    private struct KeyCheckFailure: Error, CustomStringConvertible { let description: String }

    /// Sends made-up events to the real canvas, so the wiring from the pointer to undo is checked without a visible window.
    private static func check(_ controller: StudioWindowController) async throws {
        func require(_ ok: Bool, _ what: String) throws { if !ok { throw KeyCheckFailure(description: "Key check failed: \(what)") } }
        func find(_ view: NSView) -> KeyCanvasNSView? { (view as? KeyCanvasNSView) ?? view.subviews.lazy.compactMap(find).first }
        let state = try animated(controller), keys = state.keys
        try await Task.sleep(for: .milliseconds(400))
        guard let view = controller.window?.contentView.flatMap(find) else { throw KeyCheckFailure(description: "No key canvas") }
        func mouse(_ type: NSEvent.EventType, _ p: CGPoint, _ flags: NSEvent.ModifierFlags = []) throws {
            guard let event = NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: flags, timestamp: 0,
                                                 windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            else { throw KeyCheckFailure(description: "No event") }
            switch type {
            case .leftMouseDown: view.mouseDown(with: event)
            case .leftMouseUp: view.mouseUp(with: event)
            default: view.mouseDragged(with: event)
            }
        }
        func press(_ code: UInt16, _ chars: String) throws {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: view.window?.windowNumber ?? 0,
                                               context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)
            else { throw KeyCheckFailure(description: "No event") }
            view.keyDown(with: event)
        }
        /// The undo manager gathers the changes of one event, so each pause sends the app an empty one.
        func pause() async throws {
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                              context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(event, atStart: false) }
            try await Task.sleep(for: .milliseconds(200))
        }
        try await pause()
        func frames() -> [Int] { keys.curves[0].keys.map { keys.clip!.nearestFrame(atTick: $0.tick) } }
        func place(_ k: Int) -> CGPoint { CGPoint(x: keys.x(keys.curves[0].keys[k].tick), y: keys.rowTop(1) + 12) }
        let before = frames(), clip = state.committedSnapshot.clips, step = CGFloat(4 / keys.timeline.axis.framesPerPoint), undo = state.history.undoCount

        var at = place(1)
        try mouse(.leftMouseDown, at)
        try mouse(.leftMouseDragged, CGPoint(x: at.x + step / 2, y: at.y))
        try mouse(.leftMouseDragged, CGPoint(x: at.x + step, y: at.y))
        try require(frames()[1] == before[1] + 4, "the canvas follows the pointer: \(frames())")
        try require(state.snapshot.clips != clip && state.committedSnapshot.clips == clip, "the 3D view follows, the document waits")
        try press(53, "\u{1B}")
        try mouse(.leftMouseUp, at)
        try require(frames() == before && state.committedSnapshot.clips == clip && state.history.undoCount == undo, "Escape restores")
        try await pause()

        try mouse(.leftMouseDown, at)
        try mouse(.leftMouseDragged, CGPoint(x: at.x + step, y: at.y))
        try mouse(.leftMouseUp, CGPoint(x: at.x + step, y: at.y))
        try require(state.history.undoCount == undo + 1 && frames()[1] == before[1] + 4, "one drag, one step")
        try await pause()
        state.performUndo()
        try await pause()
        try require(frames() == before, "undo reaches the canvas: \(frames())")

        // Copy and paste through a clipboard of its own.
        let board = NSPasteboard(name: .init("macpoly-key-check-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        at = place(0)
        try mouse(.leftMouseDown, at)
        try mouse(.leftMouseUp, at)
        try require(state.selectedKeyIDs.count == 1 && state.copyKeys(to: board), "copy")
        state.currentFrame = 25
        state.pasteKeys(from: board)
        try require(frames() == [0, 18, 25, 36, 54, 72, 95], "paste at the playhead: \(frames())")
        try press(51, "\u{7F}")
        try require(frames() == before, "Delete removes what was pasted")
        board.clearContents()
        board.setData(Data("not keys".utf8), forType: DocumentEditorState.keyboardType)
        state.pasteKeys(from: board)
        try require(frames() == before && state.statusBannerMessage?.contains("cannot be read") == true, "damaged keys are refused")
        try await pause()

        // A heavy scene still follows, from behind.
        state.followedTriangles = 0
        let shown = state.currentPacket?.evaluatedPose
        at = place(1)
        try mouse(.leftMouseDown, at)
        for part in 1...8 { try mouse(.leftMouseDragged, CGPoint(x: at.x + step * CGFloat(part), y: at.y)) }
        try await Task.sleep(for: .milliseconds(700))
        try require(state.currentPacket?.evaluatedPose != shown, "the 3D view catches up during the drag")
        try mouse(.leftMouseUp, at)
        try await pause()
        state.performUndo()
        try await pause()
        try require(frames() == before, "undo after a followed drag")
        try require(view.accessibilityChildren()?.isEmpty == false, "VoiceOver finds the keys")
        let first = (view.accessibilityChildren() ?? []).compactMap { ($0 as? AccessibilityPart)?.accessibilityLabel() }.first { $0.contains(", frame ") }
        guard let first else { throw KeyCheckFailure(description: "Key check failed: no key has a name") }
        let read = readable([first]) { _ = view.accessibilityChildren() }
        try require(read.found == [first] && read.kept == [first], "other programs find a key and can go on reading it")
    }

    static var keyPictures: [InterfacePicture] {
        [false, true].flatMap { light -> [InterfacePicture] in
            let look: StudioAppearance = light ? .light : .dark, end = light ? "-light" : "", size = NSSize(width: 1440, height: 900)
            return [
                InterfacePicture("keys" + end, size: size, appearance: look, stage: .animate) { controller in
                    let state = try animated(controller)
                    state.keys.select(pick(state, 0, 1...3).union(pick(state, 1, 1...2)))
                },
                InterfacePicture("keys-collision" + end, size: size, appearance: look, stage: .animate) { controller in
                    let state = try animated(controller), keys = state.keys
                    try await Task.sleep(for: .milliseconds(400))
                    keys.select(pick(state, 2, 1...2))
                    let at = CGPoint(x: keys.x(keys.curves[2].keys[2].tick), y: keys.rowTop(3) + 12)
                    keys.pointerDown(at, [], host: state)
                    keys.pointerMoved(CGPoint(x: at.x + CGFloat(6 / keys.timeline.axis.framesPerPoint), y: at.y), [], host: state)
                    state.followKeys()
                },
                InterfacePicture("curves" + end, size: size, appearance: look, stage: .animate) { controller in
                    let state = try animated(controller)
                    state.preferences.timelineHeight = 400
                    state.keys.timeline.tab = .curves
                    state.keys.choose([state.keys.curves[0].id])
                    state.keys.select(pick(state, 0, 1...2))
                },
                InterfacePicture("curves-all" + end, size: size, appearance: look, stage: .animate) { controller in
                    let state = try animated(controller)
                    state.preferences.timelineHeight = 400
                    state.keys.timeline.tab = .curves
                    state.keys.isNormalized = true
                },
                floating("easing", light: light, width: 292, { $0.keys.select(pick($0, 1, 0...1)) }) { EasingPicker(editor: $0) },
                floating("modifiers", light: light, width: 310, { state in
                    let curve = state.keys.curves[0], clip = state.keys.clip!
                    state.keys.choose([curve.id])
                    state.keys.apply(.modifiers(curve.id, [CurveModifierKind.noise.starter(for: curve, clip: clip, seed: 7), CurveModifierKind.stepped.starter(for: curve, clip: clip)]),
                                     to: pick(state, 0, 0...0), host: state)
                }) { CurveModifierPanel(editor: $0) }
            ]
        } + [InterfacePicture("keys-check", size: NSSize(width: 1280, height: 800), stage: .animate, prepare: check),
             InterfacePicture("keys-small", size: NSSize(width: 1024, height: 728), stage: .animate) { _ = try animated($0) },
             InterfacePicture("key-set-light", size: NSSize(width: 1024, height: 728), appearance: .light, stage: .animate) { controller in
                 // An own set is picked, and Record follows it.
                 let state = try animated(controller), scene = state.committedSnapshot
                 let set = try scene.keySet(named: "Hand and Lamp", from: .position, selection: KeySelection(objects: Array(scene.objectOrder.prefix(2))), clipID: scene.playingClip?.id)
                 guard state.commit(try scene.keySetCommand(saving: set)) else { return }
                 state.keyChoice = .own(set.id)
                 state.autoKeyEnabled = true
             }]
    }
}
#endif
