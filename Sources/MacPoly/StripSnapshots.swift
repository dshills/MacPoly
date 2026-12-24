#if DEBUG
import AppKit
import ApplicationServices
import PolyCore
import PolyEvaluation
import simd
import SwiftUI

/// Interface pictures of the Strips tab and the marker lane. "strips-check" also drives both with made-up events,
/// so it needs no pointer, focus or visible window. A failed check ends the run with an error.
@MainActor
extension InterfacePicture {
    private static func find<View: NSView>(_ type: View.Type, in view: NSView?) -> View? {
        guard let view else { return nil }
        if let found = view as? View { return found }
        for child in view.subviews { if let found = find(type, in: child) { return found } }
        return nil
    }

    private static func pause(_ milliseconds: Int = 60) async throws { try await Task.sleep(for: .milliseconds(milliseconds)) }

    private static func play(_ id: ClipID, _ state: DocumentEditorState) {
        var settings = state.snapshot.renderSettings
        settings.activeClipID = id
        _ = state.commit(.updateRenderSettings(settings))
    }

    private struct Shot { let clip: ClipID, walk, wave: AnimationClip, wide, close: ObjectID }

    private static func mixed(_ controller: StudioWindowController) throws -> (DocumentEditorState, Shot) {
        let state = controller.macPolyDocument.editorState, scene = state.snapshot
        guard let box = scene.defaultInitialSelection.activeObjectID, let wide = scene.objectOrder.first(where: { scene.objects[$0]?.kind.cameraData != nil }),
              let camera = scene.objects[wide] else { throw CheckFailure(description: "No default scene") }
        func clip(_ name: String, _ last: Int, _ way: SIMD3<Double>) -> AnimationClip {
            AnimationClip(name: name, fps: 24, startFrame: 0, endFrame: last, tracks: [.init(target: .objectTranslation(box), keyframes: [
                .init(tick: 0, value: .vec3(.zero)), .init(tick: TimeClock.frameToTicks(frame: last, fps: 24), value: .vec3(way))])])
        }
        let walk = clip("Walk", 32, [1.5, 0, 0]), wave = clip("Wave", 20, [0, 1, 0]), turn = clip("Look Around", 24, [0, 0, 1])
        let close = SceneObject(name: "Close-Up", collectionID: camera.collectionID, transform: CameraMath.cameraWorldTransform(eye: [0, 1, 3], target: .zero), kind: camera.kind)
        var main = AnimationClip(name: "Opening Shot", fps: 24, startFrame: 0, endFrame: 96)
        let at = { (frame: Int) in TimeClock.frameToTicks(frame: frame, fps: 24) }
        var fast = ActionStrip(clip: walk, start: at(56), end: at(88)), low = ActionStrip(clip: wave, start: at(20), blendIn: at(6), blendOut: at(5))
        fast.repeats = 2
        low.influence = 0.8
        main.action = ActionSettings(layers: [
            ActionLayer(name: "Body", strips: [ActionStrip(clip: walk, start: at(0), end: at(40)), fast]),
            ActionLayer(name: "Arms", strips: [low, ActionStrip(clip: wave, start: at(52), reversed: true)]),
            ActionLayer(name: "Head", muted: true, strips: [ActionStrip(clip: turn, start: at(8))])],
            markers: [.init(name: "Hello", tick: at(20)), .init(name: "Step In", tick: at(44), camera: close.id), .init(name: "Back", tick: at(72), camera: wide)])
        _ = state.commit(.batch(commands: [.addObject(object: close, mesh: nil)] + [walk, wave, turn, main].map { .createClip(clip: $0) }, label: "Set Up Picture"))
        play(main.id, state)
        try check(state.activeClip?.id == main.id, "the shot is the active clip")
        state.timeline.tab = .strips
        state.currentFrame = 30
        return (state, Shot(clip: main.id, walk: walk, wave: wave, wide: wide, close: close.id))
    }

    /// ANIM-09. The shot after a physics run, with the reason and both ways to go on. Tries the actions behind the buttons too.
    private static func solved(_ controller: StudioWindowController) async throws {
        let (state, shot) = try mixed(controller)
        state.undoManager = nil
        var clip = AnimationClip(name: "Physics", fps: 24, startFrame: 0, endFrame: 96, action: state.snapshot.clips[shot.clip]?.action)
        let own = ActionStrip(clip: clip)
        clip.action?.layers.append(ActionLayer(name: "Physics", strips: [own]))
        try check(state.commit(.setPhysicsResult(PhysicsBake(clip: clip, sourceClipID: shot.clip, inputs: "x"))), "a physics result")
        try await pause(200)
        try check(state.activeClip?.id == clip.id, "the result plays")
        let strip = clip.action!.layers[0].strips[0].id
        try check(!StripTool().perform(.delete([strip]), editor: state), "strips of a result are read-only")
        try check(MarkerEdit.set([], clip: clip, editor: state) && state.snapshot.clips[shot.clip]?.action?.markers.isEmpty == true, "a marker edit reaches the source")
        state.performUndo()
        state.makeEditableCopy(of: clip.id)
        try check(state.activeClip?.name == "Physics Copy" && state.snapshot.keyEditRefusal(clipID: state.activeClip!.id) == nil, "the copy is open and editable")
        state.performUndo()
        state.editSourceAnimation(of: clip.id)
        try check(state.activeClip?.id == shot.clip, "the source is open")
        play(clip.id, state)
        state.statusBannerMessage = nil
        try await pause(200)
        let read = readable(["Edit Source Animation", "Make Editable Copy"]) {}
        try check(read.found.count == 2, "both buttons can be read")
    }

    /// The same shot for the checks of all tabs together: the state, the shot and the clip of its second layer.
    static func mixedForTimeline(_ controller: StudioWindowController) throws -> (DocumentEditorState, ClipID, ClipID) {
        let (state, shot) = try mixed(controller)
        return (state, shot.clip, shot.wave.id)
    }

    private static func click(_ view: NSView, _ points: [CGPoint], count: Int = 1, _ flags: NSEvent.ModifierFlags = [], release: Bool = true) throws {
        func send(_ type: NSEvent.EventType, _ p: CGPoint) throws {
            guard let event = NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: flags, timestamp: 0,
                                                 windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: count, pressure: 1)
            else { throw CheckFailure(description: "No event") }
            switch type { case .leftMouseDown: view.mouseDown(with: event); case .leftMouseDragged: view.mouseDragged(with: event); default: view.mouseUp(with: event) }
        }
        try send(.leftMouseDown, points[0])
        for p in points.dropFirst() { try send(.leftMouseDragged, p) }
        if release { try send(.leftMouseUp, points[points.count - 1]) }
    }

    private static func key(_ view: NSView, _ code: UInt16) {
        view.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: view.window?.windowNumber ?? 0,
                                            context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: code)!)
    }

    private static func selectFirst(_ controller: StudioWindowController) async throws {
        try await pause(400)
        guard let view = find(StripCanvasNSView.self, in: controller.window?.contentView), let id = controller.macPolyDocument.editorState.activeClip?.action?.layers[1].strips[0].id,
              let rect = view.rect(of: id) else { throw CheckFailure(description: "No strips on screen") }
        try click(view, [CGPoint(x: rect.midX, y: rect.midY)])
    }

    /// What another program, such as VoiceOver or an interface test, reads in this app. `after` runs before it
    /// reads the found parts a second time, through the references it already holds. Inside one app the answers come on the
    /// thread that asks, and SwiftUI answers only on the main one.
    static func readable(_ words: [String], after change: () -> Void) -> (found: Set<String>, kept: Set<String>) {
        func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
        func name(_ element: AXUIElement) -> String {
            [kAXDescriptionAttribute, kAXTitleAttribute].compactMap { value(element, $0) as? String }.joined(separator: " ")
        }
        var found = [String: AXUIElement](), open = [AXUIElementCreateApplication(getpid())], seen = 0
        while let element = open.popLast(), seen < 20_000, found.count < words.count {
            seen += 1
            let label = name(element)
            if let word = words.first(where: { label.contains($0) }), found[word] == nil { found[word] = element }
            open += value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
        }
        change()
        return (Set(found.keys), Set(found.filter { name($0.value).contains($0.key) }.keys))
    }

    private static func drive(_ controller: StudioWindowController) async throws {
        let (state, shot) = try mixed(controller)
        // Without real events the undo manager puts every step into one group. The history keeps them apart.
        state.undoManager = nil
        try await pause(500)
        guard let view = find(StripCanvasNSView.self, in: controller.window?.contentView) else { throw CheckFailure(description: "No strips on screen") }
        func clip() -> AnimationClip { state.snapshot.clips[shot.clip] ?? AnimationClip(name: "Gone") }
        func layers() -> [ActionLayer] { (clip().action ?? ActionSettings()).layers }
        let start = (clip().action ?? ActionSettings()), wave = start.layers[1].strips[0], one = clip().tick(atFrame: 1)
        func rect(_ id: UUID) throws -> CGRect { guard let r = view.rect(of: id) else { throw CheckFailure(description: "A strip is gone") }; return r }
        func points(_ frames: Double) -> CGFloat { CGFloat(frames / state.timeline.axis.framesPerPoint) }
        func undone(_ what: String) async throws { try await pause(); state.performUndo(); try await pause(); try check(clip().action == start, "\(what) is one undo step") }

        try check(layers().count == 3 && layers().allSatisfy { layer in layer.strips.allSatisfy { strip in view.rect(of: strip.id).map { view.visibleRect.minY <= $0.minY && $0.maxY <= view.visibleRect.maxY } ?? false } },
                  "three layers fit into the default height")
        try check(view.rect(of: start.layers[2].strips[0].id)?.minY == 3, "the top layer starts at the top")

        let words = ["Wave, Arms, frame 20 to 40", "Marker Hello, frame 20"]
        let read = readable(words) { view.refresh(); find(MarkerLaneNSView.self, in: controller.window?.contentView)?.refresh() }
        try check(read.found == Set(words), "other programs find strips and markers, not only \(read.found)")
        try check(read.kept == Set(words), "what they found stays readable when the canvas refreshes")

        // Moving in time, and Escape.
        let body = CGPoint(x: try rect(wave.id).midX, y: try rect(wave.id).midY)
        let far = CGPoint(x: body.x + points(3), y: body.y)
        try click(view, [body, CGPoint(x: body.x + 20, y: body.y), far], .command, release: false)
        view.mouseUp(with: NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!)
        try check(clip().action == start, "Command-click only selects")
        try click(view, [body, CGPoint(x: body.x + 20, y: body.y), far], release: false)
        try check((clip().strip(wave.id) ?? ActionStrip(clip: shot.walk)).start == wave.start + 3 * one, "a drag moves by whole frames")
        key(view, 53)
        try check(clip().action == start && !state.history.hasActivePreview, "Escape puts the strip back")
        try click(view, [body, CGPoint(x: body.x + 20, y: body.y), far])
        try check((clip().strip(wave.id) ?? ActionStrip(clip: shot.walk)).start == wave.start + 3 * one, "letting go keeps the move")
        try await undone("a move")

        // To another layer, and to a new one on top.
        try click(view, [body, CGPoint(x: body.x, y: body.y + 20), CGPoint(x: body.x, y: body.y + StripRows.height)])
        try check(layers()[0].strips.contains { $0.id == wave.id }, "a drag down moves to the layer below")
        try await undone("a move to another layer")
        try click(view, [body, CGPoint(x: body.x, y: body.y - 20), CGPoint(x: body.x, y: body.y - 2 * StripRows.height)])
        try check(layers().count == 4 && layers()[3].strips.map(\.id) == [wave.id], "a drag above the top makes a layer")
        try await undone("a new layer")

        // Trimming and fading.
        var r = try rect(wave.id)
        try click(view, [CGPoint(x: r.maxX - 2, y: r.midY + 8), CGPoint(x: r.maxX - 12, y: r.midY + 8), CGPoint(x: r.maxX - 2 - points(4), y: r.midY + 8)])
        try check((clip().strip(wave.id) ?? ActionStrip(clip: shot.walk)).end == wave.end - 4 * one, "the right end trims")
        try await undone("a trim")
        r = try rect(wave.id)
        let dot = r.minX + points(6)
        try click(view, [CGPoint(x: dot, y: r.minY + 6), CGPoint(x: dot + 8, y: r.minY + 6), CGPoint(x: dot + points(3), y: r.minY + 6)])
        try check((clip().strip(wave.id) ?? ActionStrip(clip: shot.walk)).blendIn == 9 * one, "the corner fades")
        try await undone("a fade")

        // Option copies, Delete removes.
        try click(view, [body, CGPoint(x: body.x + 20, y: body.y), CGPoint(x: body.x, y: body.y - StripRows.height * 0), CGPoint(x: body.x + points(60), y: body.y)], .option)
        try check(layers()[1].strips.count == 3 && clip().strip(wave.id) == wave, "Option-drag makes a copy")
        try await undone("a copy")
        try click(view, [body])
        key(view, 51)
        try check(clip().strip(wave.id) == nil, "Delete removes the strip")
        try await undone("Delete")

        // Keys of a strip.
        try click(view, [body], count: 2)
        try check(clip().openStrip?.id == wave.id && state.timeline.tab == .keys, "a double-click opens the keys")
        guard let source = TimelineSource.keys(state) else { throw CheckFailure(description: "No source") }
        try check(source.clip.id == shot.wave.id, "the key tabs show the clip of the strip")
        try check(abs(source.playhead - 10) < 0.01, "the playhead is mapped into the strip")
        source.seek(4)
        try check(state.currentFrame == 24, "seeking in the strip moves the shot")
        try await pause()
        state.performUndo()
        state.timeline.tab = .strips
        try await pause(400)

        // Markers.
        guard let lane = find(MarkerLaneNSView.self, in: controller.window?.contentView) else { throw CheckFailure(description: "No marker lane") }
        let hello = start.markers[0]
        func flag(_ id: UUID) throws -> CGPoint { guard let r = lane.rect(of: id) else { throw CheckFailure(description: "A marker is gone") }; return CGPoint(x: r.minX + 5, y: r.midY) }
        var from = try flag(hello.id)
        try click(lane, [from, CGPoint(x: from.x + 10, y: from.y), CGPoint(x: from.x + points(5), y: from.y)], release: false)
        try check((clip().action ?? ActionSettings()).markers.first { $0.id == hello.id }?.tick == hello.tick + 5 * one, "a drag moves a marker")
        key(lane, 53)
        try check(clip().action == start, "Escape puts the marker back")
        try click(lane, [from, CGPoint(x: from.x + 10, y: from.y), CGPoint(x: from.x + points(5), y: from.y)])
        try await undone("moving a marker")
        from = try flag(hello.id)
        try click(lane, [from])
        try check(state.currentFrame == 20, "a click goes to the marker")
        key(lane, 51)
        try check((clip().action ?? ActionSettings()).markers.count == 2, "Delete removes the marker")
        try await undone("deleting a marker")
        guard let new = MarkerEdit.add(at: 60, clip: clip(), editor: state) else { throw CheckFailure(description: "No marker") }
        try await pause()
        MarkerEdit.change(new, clip: clip(), editor: state) { $0.name = "Cut"; $0.camera = shot.wide }
        // AppKit places the popover, as it does on a display.
        InterfaceSnapshots.usesStandInScreen = true
        guard let second = start.markers.dropFirst().first else { throw CheckFailure(description: "No second marker") }
        try click(lane, [try flag(second.id)], count: 2)
        try await pause(600)
        func isAtFlag() throws -> Bool {
            guard let window = lane.window, let box = lane.popover?.contentViewController?.view.window?.frame, let r = lane.rect(of: second.id) else { return false }
            let place = window.convertToScreen(lane.convert(r, to: nil))
            print("POPOVER \(box) FLAG \(place)")
            return box.minX <= place.midX && place.midX <= box.maxX && abs(box.minY - place.maxY) < 24
        }
        try check(try isAtFlag(), "the popover opens above its marker")
        try await pause()
        MarkerEdit.change(second.id, clip: clip(), editor: state) { $0.tick += 10 * one }
        try await pause(600)
        try check(try isAtFlag(), "the popover follows its marker")
        MarkerEdit.change(second.id, clip: clip(), editor: state) { $0.tick += 2 * one }
        try await pause(400)
        try check(try isAtFlag(), "the popover follows a second move")
        state.performUndo()
        try await pause(400)
        try check(try isAtFlag(), "the popover follows an undo")
        state.performUndo()
        try await pause(400)
        try check(try isAtFlag(), "the popover follows back to the start")
        state.performRedo()
        try await pause(400)
        try check(try isAtFlag(), "the popover follows a redo")
        lane.popover?.close()
        let loose = MarkerLaneNSView(editor: state, source: lane.source)
        loose.frame = lane.frame
        loose.edit(second.id)
        try check(loose.popover == nil, "no popover opens from a view without a window")
        try await pause()
        state.performUndo()
        try await pause()
        InterfaceSnapshots.usesStandInScreen = false
        try check(state.snapshot.shotCamera(clipID: shot.clip, frame: 60) == shot.wide && state.snapshot.shotCamera(clipID: shot.clip, frame: 59) == shot.close, "a marker switches the camera")
        try await pause()
        state.performUndo()
        try await pause()
        state.performUndo()
        try check(clip().action == start, "adding and changing a marker are two undo steps")
    }

    /// While an agent has the project, dragging a strip, a marker or a key changes nothing and says why.
    /// The same drags work after Take Over, so they do reach their targets.
    private static func agentHasControl(_ controller: StudioWindowController) async throws {
        let (state, shot) = try mixed(controller)
        state.undoManager = nil
        try await pause(500)
        let agent = LiveAgent(id: getpid())
        defer { state.agent = nil }
        state.agent = agent
        func tryBothWays(_ what: String, _ drag: () throws -> Void) async throws {
            agent.handBack()
            agent.pause()
            try check(!agent.personMayEdit, "the agent has the project")
            let before = state.committedSnapshot.clips, steps = state.history.undoCount
            state.statusBannerMessage = nil
            try drag()
            try check(state.committedSnapshot.clips == before && state.snapshot.clips == before && state.history.undoCount == steps && !state.hasActivePreview,
                      "dragging \(what) changes nothing while an agent builds")
            try check(state.statusBannerMessage?.contains("Take Over") == true, "dragging \(what) says how to step in, not \(state.statusBannerMessage ?? "nothing")")
            agent.takeOver()
            try drag()
            try check(state.committedSnapshot.clips != before && state.history.undoCount == steps + 1, "dragging \(what) works after Take Over")
            try await pause()
            state.performUndo()
            try await pause()
            try check(state.committedSnapshot.clips == before, "dragging \(what) is one undo step")
        }
        guard let view = find(StripCanvasNSView.self, in: controller.window?.contentView), let lane = find(MarkerLaneNSView.self, in: controller.window?.contentView),
              let action = state.activeClip?.action, let strip = view.rect(of: action.layers[1].strips[0].id), let flag = lane.rect(of: action.markers[0].id) else {
            throw CheckFailure(description: "No strips or markers on screen")
        }
        func across(_ from: CGPoint) -> [CGPoint] { [from, CGPoint(x: from.x + 15, y: from.y), CGPoint(x: from.x + 40, y: from.y)] }
        try await tryBothWays("a strip") { try click(view, across(CGPoint(x: strip.midX, y: strip.midY))) }
        try await tryBothWays("a marker") { try click(lane, across(CGPoint(x: flag.minX + 5, y: flag.midY))) }
        play(shot.walk.id, state)
        state.timeline.tab = .keys
        try await pause(500)
        guard let canvas = find(KeyCanvasNSView.self, in: controller.window?.contentView), let curve = state.keys.curves.first, let key = curve.keys.last else {
            throw CheckFailure(description: "No keys on screen")
        }
        let at = CGPoint(x: state.keys.x(key.tick), y: state.keys.rowTop(1) + 12)
        try await tryBothWays("a key") { try click(canvas, across(at)) }
        agent.handBack()
        agent.pause()
        state.statusBannerMessage = nil
        deleteAll(canvas)
        try check(state.statusBannerMessage?.contains("Take Over") == true, "Delete says how to step in")
    }

    /// Selects every key and presses Delete.
    private static func deleteAll(_ canvas: KeyCanvasNSView) {
        canvas.selectAllAction(nil)
        key(canvas, 51)
    }

    /// The places that VoiceOver and interface tests read, against the places things are drawn at. It keeps the parts it got
    /// first, as other programs do, while the canvas grows, scrolls and moves with its window.
    private static func places(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState, keys = state.keys
        state.undoManager = nil
        guard let window = controller.window, let box = state.snapshot.defaultInitialSelection.activeObjectID else { throw CheckFailure(description: "No default scene") }
        let one = TimeClock.frameToTicks(frame: 1, fps: 24)
        let clip = AnimationClip(name: "Main", fps: 24, startFrame: 0, endFrame: 47, tracks: [.init(target: .objectTranslation(box), keyframes: [
            .init(tick: 4 * one, value: .vec3(.zero)), .init(tick: 24 * one, value: .vec3([1, 2, 0]))])])
        try check(state.commit(.createClip(clip: clip)), "a clip")
        play(clip.id, state)
        let height = state.preferences.timelineHeight, origin = window.frame.origin
        defer { state.preferences.timelineHeight = height }

        func compare(_ part: AccessibilityPart, _ view: NSView, _ drawn: () -> CGRect?, _ what: String) throws {
            guard let r = drawn(), view.window === window else { throw CheckFailure(description: "\(what) is not drawn") }
            let a = part.accessibilityFrame(), b = window.convertToScreen(view.convert(r.intersection(view.bounds).intersection(view.visibleRect), to: nil))
            try check(max(abs(a.minX - b.minX), abs(a.minY - b.minY), abs(a.maxX - b.maxX), abs(a.maxY - b.maxY)) < 0.6 && b.width > 1 && b.height > 1, "\(what): reported \(a), drawn \(b)")
        }
        func everywhere(_ part: AccessibilityPart, _ view: NSView, _ name: String, _ drawn: () -> CGRect?) async throws {
            try compare(part, view, drawn, "\(name) at first")
            for size in [height + 130, height - 20] {
                state.preferences.timelineHeight = size
                try await pause(400)
                try compare(part, view, drawn, "\(name) in a timeline of \(size)")
            }
            state.preferences.timelineHeight = height
            try await pause(400)
            state.timeline.pan(by: -25)
            try await pause(200)
            try compare(part, view, drawn, "\(name) after scrolling")
            state.timeline.zoom(by: 1.3, around: 40)
            try await pause(200)
            try compare(part, view, drawn, "\(name) after zooming")
            window.setFrameOrigin(NSPoint(x: origin.x + 70, y: origin.y + 45))
            try await pause(200)
            try compare(part, view, drawn, "\(name) after moving the window")
            window.setFrameOrigin(origin)
            try await pause(200)
            try compare(part, view, drawn, "\(name) back at the start")
        }
        func part(_ view: NSView, _ words: String) throws -> AccessibilityPart {
            let all = (view.accessibilityChildren() ?? []).compactMap { $0 as? AccessibilityPart }
            guard let found = all.first(where: { $0.accessibilityLabel()?.contains(words) == true }) else {
                throw CheckFailure(description: "No part named \(words). There are: \(all.compactMap { $0.accessibilityLabel() })")
            }
            return found
        }

        // The first strip, right after it replaces the empty message.
        state.timeline.tab = .strips
        try await pause(400)
        try check(StripTool().perform(.add(clip.id, layer: nil, at: 0), editor: state), "the first strip")
        try await pause(400)
        guard let strips = find(StripCanvasNSView.self, in: window.contentView), let id = state.activeClip?.action?.layers.last?.strips.first?.id else { throw CheckFailure(description: "No strips") }
        let strip = try part(strips, "Main, ")
        guard let real = state.activeClip?.action?.layers.flatMap(\.strips).first(where: { strips.rect(of: $0.id).map { r in
            strip.accessibilityFrame().contains(window.convertToScreen(strips.convert(CGRect(x: r.midX, y: r.midY, width: 1, height: 1), to: nil)).origin) } == true })?.id else {
            throw CheckFailure(description: "The reported place \(strip.accessibilityFrame()) shows no strip. The new one is at \(String(describing: strips.rect(of: id)))")
        }
        try await everywhere(strip, strips, "The strip") { strips.rect(of: real) }
        // A drag that starts where the strip says it is.
        func start() -> Int64? { state.activeClip?.action?.layers.flatMap(\.strips).first { $0.id == real }?.start }
        let place = strip.accessibilityFrame(), before = start()
        let at = strips.convert(window.convertPoint(fromScreen: NSPoint(x: place.midX, y: place.midY)), from: nil)
        try click(strips, [at, CGPoint(x: at.x + 20, y: at.y), CGPoint(x: at.x + 60, y: at.y)])
        try await pause()
        try check((start() ?? 0) > (before ?? 0), "dragging at the reported place moves the strip")

        guard let marker = MarkerEdit.add(at: 12, clip: state.activeClip ?? clip, editor: state), let lane = find(MarkerLaneNSView.self, in: window.contentView) else { throw CheckFailure(description: "No marker") }
        try await pause(200)
        try await everywhere(try part(lane, "Marker "), lane, "The marker") { lane.rect(of: marker) }

        state.performUndo()
        state.performUndo()
        state.performUndo()
        state.timeline.tab = .keys
        try await pause(400)
        guard let canvas = find(KeyCanvasNSView.self, in: window.contentView), let curve = keys.curves.first, let r = keys.rows.firstIndex(where: { !$0.isOwner }) else { throw CheckFailure(description: "No keys") }
        let key = try part(canvas, "frame 24")
        try await everywhere(key, canvas, "The key") { CGRect(x: keys.x(24 * one) - 8, y: keys.rowTop(r), width: 16, height: KeyEditSession.rowHeight) }
        state.timeline.tab = .curves
        keys.choose([curve.id])
        keys.fitAll()
        try await pause(400)
        guard let curves = find(KeyCanvasNSView.self, in: window.contentView) else { throw CheckFailure(description: "No curves") }
        try await everywhere(try part(curves, "Y, frame 24"), curves, "The point") {
            CGRect(x: keys.x(24 * one) - 6, y: keys.y(keys.plot(0).shown(1, 1)) - 6, width: 12, height: 12)
        }
        print("PLACES CHECK passed")
    }

    /// A ready character: its walk as a strip that repeats, and an attack fading in and out above it. The pose at the playhead
    /// has to be the walk before, the attack inside, and something between them while it fades.
    private static func character(_ controller: StudioWindowController, frame: Int) async throws {
        let state = controller.macPolyDocument.editorState, old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
        if !old.isEmpty { _ = state.commit(.deleteObjects(objectIDs: old, keepChildren: false)) }
        state.addCharacter(.hero)
        state.stopPlayback()
        func clip(_ ending: String) throws -> AnimationClip {
            guard let found = state.snapshot.clips.values.first(where: { $0.name.hasSuffix(ending) }) else { throw CheckFailure(description: "No \(ending) clip") }
            return found
        }
        let walk = try clip("Walk"), attack = try clip("Attack"), shot = AnimationClip(name: "Sneak Attack", fps: 30, startFrame: 0, endFrame: 119)
        try check(state.commit(.createClip(clip: shot)), "a clip")
        play(shot.id, state)
        state.timeline.tab = .strips
        let tool = StripTool()
        func strips() -> [ActionStrip] { state.activeClip?.action?.layers.flatMap(\.strips) ?? [] }
        try check(tool.perform(.add(walk.id, layer: nil, at: 0), editor: state), "the walk as a strip")
        guard var first = strips().first else { throw CheckFailure(description: "No walk") }
        let one = first.end - first.start
        (first.repeats, first.end) = (3, first.start + 3 * one)
        try check(tool.perform(.update(first), editor: state), "three rounds of the walk")
        let at = shot.tick(atFrame: 40), fade = shot.tick(atFrame: 6)
        try check(tool.perform(.add(attack.id, layer: nil, at: at), editor: state), "the attack above it")
        guard let top = strips().first(where: { $0.clipID == attack.id }) else { throw CheckFailure(description: "No attack") }
        try check(tool.perform(.fade(top.id, .start, length: fade), editor: state) && tool.perform(.fade(top.id, .end, length: fade), editor: state), "its fades")
        try check(state.activeClip?.action?.layers.count == 2, "two layers")

        func pose(_ clip: ClipID, _ tick: Int64) -> [JointID: Quatd] { AnimationEvaluator.evaluate(snapshot: state.snapshot, clipID: clip, tick: tick).jointRotations }
        /// The widest turn of any bone between two poses, in degrees.
        func apart(_ a: [JointID: Quatd], _ b: [JointID: Quatd]) -> Double {
            a.map { id, q in
                guard let other = b[id] else { return 180 }
                return 2 * acos(min(1, abs(simd_dot(simd_double4(q.x, q.y, q.z, q.w), simd_double4(other.x, other.y, other.z, other.w))))) * 180 / .pi
            }.max() ?? 180
        }
        let before = shot.tick(atFrame: 10), again = before + one, inside = at + 2 * fade, half = at + fade / 2
        let mixed = pose(shot.id, half), low = pose(walk.id, half.quotientAndRemainder(dividingBy: one).remainder), high = pose(attack.id, half - at)
        print("CHARACTER walk \(apart(pose(shot.id, before), pose(walk.id, before))) again \(apart(pose(shot.id, again), pose(walk.id, before))) attack \(apart(pose(shot.id, inside), pose(attack.id, inside - at))) half \(apart(mixed, low)) \(apart(mixed, high)) of \(apart(low, high))")
        try check(apart(pose(shot.id, before), pose(walk.id, before)) < 0.1 && apart(pose(shot.id, again), pose(walk.id, before)) < 0.1, "the walk plays, and again in its second round")
        try check(apart(pose(shot.id, inside), pose(attack.id, inside - at)) < 0.1, "the attack covers the walk")
        try check(apart(mixed, low) > 1 && apart(mixed, high) > 1, "halfway the fade mixes both")
        state.currentFrame = frame
        _ = state.commit(.selectObjects(ids: state.snapshot.objects.values.filter { $0.kind.meshData?.skinBinding != nil }.map(\.id)))
        state.frameSelection()
        try await pause(600)
    }

    static var strips: [InterfacePicture] {
        [InterfacePicture("strips-places", size: NSSize(width: 1440, height: 900), stage: .animate, prepare: places),
         InterfacePicture("strips-check", size: NSSize(width: 1440, height: 900), stage: .animate, prepare: drive),
         InterfacePicture("strips-character", size: NSSize(width: 1440, height: 900), settle: 2500, stage: .animate) { try await character($0, frame: 20) },
         InterfacePicture("strips-character-attack", size: NSSize(width: 1440, height: 900), settle: 2500, stage: .animate) { try await character($0, frame: 54) },
         InterfacePicture("strips-agent", size: NSSize(width: 1440, height: 900), stage: .animate, prepare: agentHasControl)] + [false, true].flatMap { light -> [InterfacePicture] in
            let tail = light ? "-light" : "", look: StudioAppearance = light ? .light : .dark
            @MainActor func picture(_ name: String, _ prepare: @escaping @MainActor (StudioWindowController) async throws -> Void) -> InterfacePicture {
                InterfacePicture(name + tail, size: NSSize(width: 1440, height: 900), appearance: look, stage: .animate, prepare: prepare)
            }
            return [
                picture("strips") { controller in _ = try mixed(controller); try await selectFirst(controller) },
                picture("strips-drag") { controller in
                    _ = try mixed(controller)
                    try await selectFirst(controller)
                    guard let view = find(StripCanvasNSView.self, in: controller.window?.contentView), let state = Optional(controller.macPolyDocument.editorState),
                          let id = state.activeClip?.action?.layers[1].strips[0].id, let r = view.rect(of: id) else { return }
                    let p = CGPoint(x: r.midX, y: r.midY)
                    try click(view, [p, CGPoint(x: p.x + 10, y: p.y), CGPoint(x: p.x + 60, y: p.y + 40)], release: false)
                },
                picture("strips-keys") { controller in
                    let (state, _) = try mixed(controller)
                    if let strip = state.activeClip?.action?.layers[1].strips[0] { StripTool().editKeys(of: strip, editor: state) }
                },
                picture("strips-empty") { controller in
                    let (state, shot) = try mixed(controller)
                    play(shot.walk.id, state)
                },
                picture("strips-solved") { controller in try await solved(controller) },
                picture("strips-marker") { controller in
                    let (state, _) = try mixed(controller)
                    try await pause(400)
                    guard let lane = find(MarkerLaneNSView.self, in: controller.window?.contentView), let id = state.activeClip?.action?.markers[1].id,
                          let r = lane.rect(of: id) else { throw CheckFailure(description: "No marker lane") }
                    InterfaceSnapshots.usesStandInScreen = true
                    try click(lane, [CGPoint(x: r.minX + 5, y: r.midY)], count: 2)
                }]
        }
    }
}
#endif
