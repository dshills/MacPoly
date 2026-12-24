#if DEBUG
import AppKit
import PolyCore
import SwiftUI

/// "timeline-check" drives the three tabs together with made-up events: keys and curves of an open strip, markers above
/// them, the Selected Bones switch and the buttons of both panels. A failed check ends the run with an error.
@MainActor
extension InterfacePicture {
    private static func view<View: NSView>(_ type: View.Type, in view: NSView?) throws -> View {
        func find(_ view: NSView) -> View? { (view as? View) ?? view.subviews.lazy.compactMap(find).first }
        guard let found = view.flatMap(find) else { throw CheckFailure(description: "No \(type)") }
        return found
    }

    private static func pause(_ milliseconds: Int = 250) async throws { try await Task.sleep(for: .milliseconds(milliseconds)) }

    private static func drag(_ view: NSView, _ points: [CGPoint]) throws {
        for (i, p) in ([points[0]] + points + [points[points.count - 1]]).enumerated() {
            let type: NSEvent.EventType = i == 0 ? .leftMouseDown : i == points.count + 1 ? .leftMouseUp : .leftMouseDragged
            guard let event = NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 0, windowNumber: view.window?.windowNumber ?? 0,
                                                 context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { throw CheckFailure(description: "No event") }
            switch type { case .leftMouseDown: view.mouseDown(with: event); case .leftMouseDragged: view.mouseDragged(with: event); default: view.mouseUp(with: event) }
        }
    }

    /// Presses a SwiftUI control the way VoiceOver does. Its nodes answer these calls without declaring the protocol.
    private static func press(_ name: String, in root: NSView?) throws {
        var left = 20_000, seen = [String]()
        func find(_ item: AnyObject) -> AnyObject? {
            left -= 1
            guard left > 0 else { return nil }
            if let role = item.accessibilityRole?(), [.button, .checkBox, .radioButton].contains(role) {
                let names = [item.accessibilityIdentifier?(), item.accessibilityLabel?()].compactMap { $0 }
                if names.contains(name) { return item }
                seen += names
            }
            return (item.accessibilityChildren?() ?? []).lazy.compactMap { find($0 as AnyObject) }.first
        }
        guard let found = root.flatMap({ find($0) }) else { throw CheckFailure(description: "No control named \(name). There are: \(seen.joined(separator: ", "))") }
        try check(found.accessibilityPerformPress?() == true, "\(name) answers a press")
    }

    private static func panel(_ view: some View, _ state: DocumentEditorState) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: view.environment(\.studioColors, state.preferences.appearance.palette(scheme: .dark))))
        window.styleMask = [.borderless]
        window.isReleasedWhenClosed = false
        window.setFrameOrigin(InterfaceSnapshots.origin)
        window.orderFront(nil)
        return window
    }

    private static func openStrip(_ controller: StudioWindowController) throws -> (DocumentEditorState, shot: ClipID, source: ClipID) {
        let (state, shot, source) = try mixedForTimeline(controller)
        guard let strip = state.activeClip?.action?.layers[1].strips[0] else { throw CheckFailure(description: "No strip") }
        StripTool().editKeys(of: strip, editor: state)
        return (state, shot, source)
    }

    private static func drive(_ controller: StudioWindowController) async throws {
        let (state, shot, source) = try openStrip(controller), keys = state.keys, content = controller.window?.contentView
        state.undoManager = nil
        // SwiftUI makes its accessibility nodes only when somebody asks for them. This asks inside this process only.
        NSApp.accessibilitySetValue(true, forAttribute: .init(rawValue: "AXEnhancedUserInterface"))
        try await pause(500)

        // Both canvases show the source of the strip, at the mapped frame.
        let canvas = try view(KeyCanvasNSView.self, in: content)
        try check(keys.clip?.id == source && keys.curves.count == 1, "the canvas shows the keys of the strip")
        try check(abs((TimelineSource.keys(state)?.playhead ?? 0) - 10) < 0.01, "shot frame 30 is frame 10 of the strip")
        func frames() -> [Int] { keys.curves[0].keys.map { keys.clip!.nearestFrame(atTick: $0.tick) } }
        func points(_ frames: Double) -> CGFloat { CGFloat(frames / state.timeline.axis.framesPerPoint) }
        let shotBefore = state.snapshot.clips[shot]
        try check(frames() == [0, 20], "its own frames: \(frames())")
        var at = CGPoint(x: keys.x(keys.curves[0].keys[1].tick), y: keys.rowTop(1) + 12)
        try drag(canvas, [at, CGPoint(x: at.x - points(2), y: at.y), CGPoint(x: at.x - points(4), y: at.y)])
        try check(frames() == [0, 16] && state.snapshot.clips[shot] == shotBefore, "a drag changes the source clip only: \(frames())")
        state.performUndo()
        try await pause()
        try check(frames() == [0, 20], "undo")

        // Add Key lands in the source at the mapped frame.
        guard let box = state.snapshot.defaultInitialSelection.activeObjectID else { throw CheckFailure(description: "No box") }
        _ = state.commit(.selectObjects(ids: [box]))
        state.insertKeyframeForActiveSelection()
        try await pause()
        try check(state.snapshot.clips[source]?.tracks.first { $0.target == .objectTranslation(box) }?.keyframes.count == 3
                  && state.snapshot.clips[shot]?.tracks.isEmpty == true, "Add Key goes into the strip")

        // The curve editor on the same clip.
        state.timeline.tab = .curves
        try await pause()
        try check(keys.clip?.id == source, "Curves shows the strip")
        keys.choose([keys.curves[0].id])
        keys.fitAll()
        try await pause()
        let last = keys.curves[0].keys.count - 1
        at = CGPoint(x: keys.x(keys.curves[0].keys[last].tick), y: keys.y(keys.plot(0).shown(last, 1)))
        let value = keys.curves[0].keys[last].value.components[1]
        try drag(canvas, [at, CGPoint(x: at.x, y: at.y + 12), CGPoint(x: at.x, y: at.y + 30)])
        try check(keys.curves[0].keys[last].value.components[1] < value, "dragging a point down lowers the value")
        try check((canvas.accessibilityChildren() ?? []).contains { ($0 as? NSAccessibilityElement)?.accessibilityLabel()?.contains("Y, frame 20") == true }, "VoiceOver finds the points")

        // Markers above both tabs belong to the clip that shows.
        let lane = try view(MarkerLaneNSView.self, in: content)
        for tab in [TimelineViewState.Tab.curves, .keys] {
            state.timeline.tab = tab
            try await pause()
            guard let clip = state.snapshot.clips[source], let id = MarkerEdit.add(at: tab == .keys ? 5 : 12, clip: clip, editor: state) else { throw CheckFailure(description: "No marker") }
            try await pause()
            guard let r = lane.rect(of: id) else { throw CheckFailure(description: "The marker does not show above \(tab)") }
            at = CGPoint(x: r.minX + 4, y: r.midY)
            try drag(lane, [at, CGPoint(x: at.x + 8, y: at.y), CGPoint(x: at.x + points(3), y: at.y)])
            let marker = state.snapshot.clips[source]?.action?.markers.first { $0.id == id }
            try check(marker?.tick == clip.tick(atFrame: tab == .keys ? 8 : 15), "a marker drags above \(tab)")
        }
        try check(state.snapshot.clips[shot]?.action?.markers == shotBefore?.action?.markers, "the markers of the shot stay")
        TimelineSource.keys(state)?.seek(4)
        try check(state.currentFrame == 24, "the playhead maps back")
        try await pause()
        try press("macpoly.strips.done", in: content)
        try await pause()
        try check(state.activeClip?.openStrip == nil && state.timeline.tab == .strips, "Done plays everything again")

        try await panels(controller, state, box)
        try await escapes(controller, state)
        print("TIMELINE CHECK passed")
    }

    /// Selected Bones, Easing and Modifiers, pressed for real.
    private static func panels(_ controller: StudioWindowController, _ state: DocumentEditorState, _ box: ObjectID) async throws {
        let at = { (frame: Int) in TimeClock.frameToTicks(frame: frame, fps: 24) }, keys = state.keys
        let hip = JointNode(name: "Hip"), arm = JointNode(name: "Arm", parentJointID: hip.id), rig = SkeletonResource(name: "Rig", joints: [hip, arm])
        let turn: [Keyframe] = [.init(tick: 0, value: .quat(.identity)), .init(tick: at(24), value: .quat(Quatd(axis: [0, 0, 1], angleDegrees: 40)))]
        let clip = AnimationClip(name: "Bones", fps: 24, startFrame: 0, endFrame: 47, tracks: [
            .init(target: .jointRotation(rig.id, hip.id), keyframes: turn), .init(target: .jointRotation(rig.id, arm.id), keyframes: turn),
            .init(target: .objectTranslation(box), keyframes: [.init(tick: 0, value: .vec3(.zero)), .init(tick: at(24), value: .vec3([1, 2, 0]))])])
        var settings = state.snapshot.renderSettings
        settings.activeClipID = clip.id
        try check(state.commit(.batch(commands: [.createSkeleton(skeleton: rig), .createClip(clip: clip), .updateRenderSettings(settings)], label: "Set Up")), "a rig")
        state.timeline.tab = .keys
        state.rig.startPosing(rig.id, bones: [arm.id], editor: state)
        try await pause(400)
        try check(state.rig.isPosing(state), "posing")
        let content = controller.window?.contentView
        func shown() -> [String] { keys.rows.filter { !$0.isOwner }.map(\.title) }
        try check(shown().count == 3, "every row: \(shown())")
        try press("macpoly.timeline.onlySelected", in: content)
        try await pause()
        try check(shown().count == 1 && shown()[0].contains("Arm"), "Selected Bones keeps the chosen bone: \(shown())")
        try press("macpoly.timeline.onlySelected", in: content)
        try await pause()
        try check(shown().count == 3, "and lets go again")

        guard let i = keys.curves.firstIndex(where: { $0.target == .track(.objectTranslation(box)) }) else { throw CheckFailure(description: "No curve") }
        let id = keys.curves[i].id
        keys.choose([id])
        keys.select([.init(curve: id, key: keys.curves[i].keys[0].id)])
        let easing = panel(EasingPicker(editor: state), state)
        try await pause()
        for (name, speed) in [("Jump", KeyEditSession.Speed.step), ("Smooth", .smooth), ("Even", .linear)]
            + KeyEaseCurve.Shape.allCases.flatMap({ shape in KeyEaseCurve.Direction.allCases.map { let e = KeyEaseCurve(shape, $0); return (e.displayName, .eased(e)) } }) {
            try press(name, in: easing.contentView)
            try await pause(40)
            try check(keys.speed == speed, "\(name) sets the easing")
        }
        easing.close()

        func modifiers() -> [ActionModifier] { keys.focusCurve?.channel?.modifiers ?? [] }
        let first: [ActionModifier] = [.wave(amplitude: 1, hertz: 1), .affine(scale: 2, offset: 0), .noise(amplitude: 1, hertz: 2, seed: 7)]
        try check(keys.apply(.modifiers(id, first), to: [], host: state), "three modifiers")
        let window = panel(CurveModifierPanel(editor: state), state)
        try await pause()
        try press("Try Another Pattern", in: window.contentView)
        try await pause()
        if case .noise(1, 2, let seed) = modifiers()[2] { try check(seed != 7, "another pattern") } else { throw CheckFailure(description: "The noise changed: \(modifiers())") }
        try press("Remove", in: window.contentView)
        try await pause()
        try check(modifiers().count == 2 && modifiers()[0] == first[1], "Remove takes the first one")
        try press("Move Down", in: window.contentView)
        try await pause()
        try check(modifiers().last == first[1], "Move Down swaps them")
        window.close()
    }

    /// Every popover of the timeline closes on the first Escape while the keyboard is in the view behind it. The second one clears
    /// the selection. The key events go through the app, as they do from a keyboard.
    private static func escapes(_ controller: StudioWindowController, _ state: DocumentEditorState) async throws {
        guard let window = controller.window, let clip = state.activeClip else { throw CheckFailure(description: "No window") }
        let keys = state.keys
        func shown() -> Int { NSApp.windows.filter { $0.isVisible && $0.className.contains("Popover") }.count }
        func escape() async throws {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                               context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53) else { throw CheckFailure(description: "No event") }
            NSApp.postEvent(event, atStart: false)
            try await pause(700)
        }
        InterfaceSnapshots.usesStandInScreen = true
        defer { InterfaceSnapshots.usesStandInScreen = false }
        for tab in [TimelineViewState.Tab.keys, .curves] {
            state.timeline.tab = tab
            try await pause()
            guard let curve = keys.curves.first else { throw CheckFailure(description: "No curve") }
            for name in ["macpoly.timeline.easing", "macpoly.timeline.modifiers", "macpoly.timeline.trails", "New Animation"] {
                keys.choose([curve.id])
                keys.select([.init(curve: curve.id, key: curve.keys[0].id)])
                try await pause()
                let canvas = try view(KeyCanvasNSView.self, in: window.contentView)
                try press(name, in: window.contentView)
                try await pause(600)
                try check(shown() == 1, "\(name) opens its popover above \(tab)")
                window.makeFirstResponder(canvas)
                try await escape()
                try check(shown() == 0 && !keys.selection.isEmpty, "Escape closes only the popover of \(name)")
                try await escape()
                try check(keys.selection.isEmpty, "the second Escape clears the selection after \(name)")
            }
        }
        // The popover of a marker.
        guard let id = MarkerEdit.add(at: 10, clip: clip, editor: state) else { throw CheckFailure(description: "No marker") }
        try await pause()
        let lane = try view(MarkerLaneNSView.self, in: window.contentView)
        lane.edit(id)
        try await pause(600)
        try check(shown() == 1, "the popover of a marker")
        window.makeFirstResponder(lane)
        try await escape()
        try check(shown() == 0, "Escape closes the popover of a marker")
        // The details of a strip.
        state.timeline.tab = .strips
        guard let other = state.snapshot.clips.values.first(where: { $0.id != clip.id && !$0.tracks.isEmpty }) else { throw CheckFailure(description: "No clip") }
        let mix = ActionSettings(layers: [ActionLayer(name: "Body", strips: [ActionStrip(clip: other)])]), strip = mix.layers[0].strips[0]
        try check(state.commit(.setAction(clipID: clip.id, settings: mix)), "a strip")
        try await pause()
        let strips = try view(StripCanvasNSView.self, in: window.contentView)
        guard let r = strips.rect(of: strip.id) else { throw CheckFailure(description: "No strip on screen") }
        try drag(strips, [CGPoint(x: r.midX, y: r.midY)])
        try await pause()
        try press("macpoly.strips.details", in: window.contentView)
        try await pause(600)
        try check(shown() == 1, "Details opens its popover")
        window.makeFirstResponder(strips)
        try await escape()
        try check(shown() == 0, "Escape closes the details")
        try press("macpoly.strips.details", in: window.contentView)
        try await pause(600)
        try check(shown() == 1, "the strip is still selected")
        try await escape()
        print("ESCAPE CHECK passed")
    }

    static var timelineChecks: [InterfacePicture] {
        [InterfacePicture("timeline-check", size: NSSize(width: 1440, height: 900), stage: .animate, prepare: drive)] + [false, true].flatMap { light in
            let tail = light ? "-light" : "", look: StudioAppearance = light ? .light : .dark
            return [
                InterfacePicture("strips-curves" + tail, size: NSSize(width: 1440, height: 900), appearance: look, stage: .animate) { controller in
                    let (state, _, _) = try openStrip(controller)
                    state.preferences.timelineHeight = 380
                    state.timeline.tab = .curves
                },
                InterfacePicture("rate-and-bake" + tail, size: NSSize(width: 1024, height: 740), appearance: look, stage: .animate) { controller in
                    let (state, _, _) = try mixedForTimeline(controller)
                    guard let clip = state.activeClip else { return }
                    let colors = state.preferences.appearance.palette(scheme: light ? .light : .dark)
                    let window = panel(ActionEditor(editor: state, clip: clip).environment(\.studioColors, colors).background(colors.sidebar), state)
                    window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
                    window.setFrameOrigin(CGPoint(x: InterfaceSnapshots.origin.x + 30, y: InterfaceSnapshots.origin.y + 20))
                },
                InterfacePicture("strip-details" + tail, size: NSSize(width: 1024, height: 740), appearance: look, stage: .animate) { controller in
                    let (state, _, _) = try mixedForTimeline(controller)
                    guard let clip = state.activeClip, let strip = clip.action?.layers[1].strips[0] else { return }
                    let colors = state.preferences.appearance.palette(scheme: light ? .light : .dark)
                    let window = panel(StripDetails(strip: strip, clip: clip, editor: state, tool: StripTool()).environment(\.studioColors, colors).background(colors.sidebar), state)
                    window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
                    window.setFrameOrigin(CGPoint(x: InterfaceSnapshots.origin.x + 30, y: InterfaceSnapshots.origin.y + 20))
                }]
        }
    }
}
#endif
