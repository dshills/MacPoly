#if DEBUG
import AppKit
import PolyCore
import PolyMetal
import SwiftUI

extension InterfacePicture {
    /// Five balls for the five that the fixture films show.
    private static func setUp(_ controller: StudioWindowController) -> [ObjectID] {
        let state = controller.macPolyDocument.editorState
        var commands: [DocumentCommand] = [.deleteObjects(objectIDs: state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }, keepChildren: false)]
        var made: [ObjectID] = []
        for (name, x) in [("Apple", 0.0), ("Marble", -2.3), ("Lantern", 2.4), ("Candle", 1.2), ("Hedge", -5)] {
            let mesh = MeshHandle.uvSphere(radius: 0.7, segments: 24, rings: 12), material = MaterialResource(name: "\(name) Finish")
            var object = SceneObject(name: name, collectionID: state.snapshot.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
            object.transform.translation = [x, 0.7, 0]
            commands += [.createMaterial(material: material), .addObject(object: object, mesh: mesh)]
            made.append(object.id)
        }
        var settings = state.snapshot.renderSettings
        (settings.width, settings.height) = (1920, 1080)
        _ = state.commit(.batch(commands: commands + [.updateRenderSettings(settings), .selectObjects(ids: [made[0]])], label: "Set Up Picture"))
        state.renderEngine = .pathTracer
        state.compositing.replaceFilms(FixtureFilms(), usesMetal: false)
        return made
    }

    private static func ready(_ state: DocumentEditorState, looks: Bool = false) -> @MainActor () -> Bool {
        { [weak state] in
            guard let session = state?.compositing else { return true }
            let isShown = session.graph == nil || (session.isSharp && !session.isWorking && !session.pictures.isEmpty)
            return session.problem != nil || (isShown && (!looks || session.looks.count == CompositeLook.allCases.count))
        }
    }

    private static func studio(_ name: String, light: Bool, size: NSSize = NSSize(width: 1728, height: 1080), looks: Bool = false,
                               _ prepare: @escaping @MainActor (DocumentEditorState, [ObjectID]) throws -> Void) -> InterfacePicture {
        InterfacePicture("comp-\(name)" + (light ? "-light" : ""), size: size, appearance: light ? .light : .dark, settle: 1500, stage: .render) { controller in
            let state = controller.macPolyDocument.editorState, objects = setUp(controller)
            try prepare(state, objects)
            controller.chrome.showsCompositing = true
            InterfaceSnapshots.isReady = ready(state, looks: looks)
        }
    }

    private static func use(_ look: CompositeLook, _ state: DocumentEditorState, _ objects: [ObjectID]) { state.compositing.use(look, objects: [objects[0]]) }

    /// One view in a window of its own.
    private static func alone(_ name: String, _ size: NSSize, light: Bool, looks: Bool = false, example: String? = nil,
                              _ view: @escaping @MainActor (DocumentEditorState, [ObjectID]) throws -> AnyView) -> InterfacePicture {
        InterfacePicture("comp-\(name)" + (light ? "-light" : ""), example: example, size: NSSize(width: max(1024, size.width + 60), height: max(760, size.height + 40)),
                         appearance: light ? .light : .dark, settle: 1500) { controller in
            let state = controller.macPolyDocument.editorState, objects = try example == nil ? setUp(controller) : alley(state)
            let content = try view(state, objects), palette = state.preferences.appearance.palette(scheme: light ? .light : .dark)
            let host = NSHostingController(rootView: content.frame(width: size.width, height: size.height, alignment: .top)
                .background(palette.sidebar).environment(\.studioColors, palette).tint(palette.accent))
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.borderless]
            window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            window.setFrame(NSRect(origin: NSPoint(x: InterfaceSnapshots.origin.x + 30, y: InterfaceSnapshots.origin.y + 20), size: size), display: true)
            window.isReleasedWhenClosed = false
            window.orderFront(nil)
            InterfaceSnapshots.subject = window
            InterfaceSnapshots.isReady = example == nil ? ready(state, looks: looks) : timed("comp-\(name)", state, ready(state, looks: looks))
        }
    }

    // MARK: - A real scene

    /// The neon alley from the library with its own camera, rendered by Quick and finished by the graphics chip as for an artist. Returns the hover bike.
    private static func alley(_ state: DocumentEditorState) throws -> [ObjectID] {
        guard let bike = state.snapshot.objects.values.first(where: { $0.name == "KanedaHoloHoverBike" })?.id else { throw CompositeError("The alley has no bike.") }
        var settings = state.snapshot.renderSettings
        (settings.width, settings.height) = (1920, 1080)
        _ = state.commit(.batch(commands: [.updateRenderSettings(settings), .selectObjects(ids: [bike])], label: "Set Up Picture"))
        state.renderEngine = .raster
        return [bike]
    }

    /// Prints how long the first and the finished picture took.
    private static func timed(_ name: String, _ state: DocumentEditorState, _ ready: @escaping @MainActor () -> Bool) -> @MainActor () -> Bool {
        let begin = ContinuousClock.now
        var first = false, sharp = false, all = false
        func note(_ what: String, _ done: inout Bool) {
            if !done { print("COMP TIME \(name) \(what) after \(begin.duration(to: .now))") }
            done = true
        }
        return { [weak state] in
            if state?.compositing.picture != nil { note("first picture", &first) }
            if state?.compositing.isSharp == true { note("finished picture", &sharp) }
            guard ready() else { return false }
            note(state?.compositing.problem.map { "problem: \($0.message)" } ?? "everything", &all)
            return true
        }
    }

    private static func inAlley(_ name: String, light: Bool, _ look: CompositeLook) -> InterfacePicture {
        InterfacePicture("comp-\(name)" + (light ? "-light" : ""), example: "NeoTokyoCyberAlley", size: NSSize(width: 1920, height: 1200),
                         appearance: light ? .light : .dark, settle: 200, stage: .render) { controller in
            let state = controller.macPolyDocument.editorState
            use(look, state, try alley(state))
            controller.chrome.showsCompositing = true
            InterfaceSnapshots.isReady = timed("comp-\(name)", state, ready(state))
        }
    }

    /// Every kind of control on the cards of one graph.
    private static func controls(_ state: DocumentEditorState, _ objects: [ObjectID]) throws {
        let canvas = CompositeCanvas(width: 1920, height: 1080)
        var graph = CompositeGraph.starter(canvas: canvas)
        graph.isActive = false
        let menu = CompositeOperation.menu(canvas: canvas)
        for name in ["curves", "colorRamp", "colorBalance", "hueSaturation", "objectMask", "blend"] {
            guard let operation = menu.first(where: { $0.typeName == name }) else { continue }
            let id = try graph.insert(operation, near: .zero, after: nil, pictures: true)
            if name == "objectMask" { for object in objects.prefix(2) { try graph.toggleTarget(object.rawValue, on: id) } }
        }
        graph.tidy(pictures: true)
        _ = state.store(graph)
    }

    static let compositing: [InterfacePicture] = [false, true].flatMap { light -> [InterfacePicture] in
        [
            studio("empty", light: light, looks: true) { _, _ in },
            studio("glow", light: light) { state, objects in
                // Glow this wide takes minutes on the processor of a Debug build.
                state.compositing.replaceFilms(FixtureFilms(), usesMetal: true)
                use(.softGlow, state, objects)
            },
            inAlley("alley-glow", light: light, .softGlow),
            inAlley("alley-color", light: light, .objectInColor),
            studio("color", light: light) { state, objects in use(.objectInColor, state, objects) },
            studio("haze", light: light, size: NSSize(width: 1280, height: 800)) { state, objects in use(.depthHaze, state, objects) },
            studio("mask", light: light) { state, objects in
                use(.objectInColor, state, objects)
                let mask = state.compositing.graph?.nodes.first { $0.operation.typeName == "objectMask" }?.id
                state.compositing.show(mask)
                state.compositing.picking = mask
            },
            studio("region", light: light) { state, objects in
                state.renderRegion = CGRect(x: 0.3, y: 0.25, width: 0.45, height: 0.5)
                state.pathTracerSettings.motionBlurShutter = 0.5
                use(.cinema, state, objects)
            },
            studio("problem", light: light) { state, objects in
                let films = FixtureFilms()
                films.refusal = "This part of the render needs Realistic."
                state.compositing.replaceFilms(films, usesMetal: false)
                state.renderEngine = .raster
                use(.cinema, state, objects)
            },
            studio("files", light: light) { state, _ in
                let session = state.compositing
                session.start(.twoScenes)
                guard let shot = state.compositeShot, let graph = session.graph else { return }
                // One of the three sources has its file, the others say what is missing.
                let file = try CompositeFile(name: "Harbor.exr", film: FixtureFilms().film(shot.scene) { false })
                if let hero = graph.nodes.first(where: { $0.name == "Scene A" })?.id {
                    session.use(file, on: hero)
                    session.show(hero)
                }
            },
            studio("depth", light: light) { state, objects in
                use(.cinema, state, objects)
                state.compositing.show(.depth)
            },
            alone("controls", NSSize(width: 1900, height: 1150), light: light) { state, objects in
                try controls(state, objects)
                return AnyView(CompositeEditor(editor: state) {})
            },
            alone("list", NSSize(width: 1100, height: 900), light: light) { state, objects in
                use(.dreamy, state, objects)
                return AnyView(CompositeEditor(editor: state, isList: true) {})
            },
            alone("menu", NSSize(width: 340, height: 440), light: light) { _, _ in AnyView(CompositeAddMenu(canvas: .init(width: 1920, height: 1080)) { _ in }) },
            alone("looks", NSSize(width: 760, height: 330), light: light, looks: true) { state, objects in
                state.compositing.open()
                state.compositing.drawLooks(objects: [objects[0]])
                return AnyView(CompositeLookMenu(session: state.compositing) { _ in })
            },
            alone("alley-looks", NSSize(width: 760, height: 330), light: light, looks: true, example: "NeoTokyoCyberAlley") { state, objects in
                state.compositing.open()
                state.compositing.drawLooks(objects: objects)
                return AnyView(CompositeLookMenu(session: state.compositing) { _ in })
            }
        ]
    }

    static let compositingMouse = InterfacePicture("comp-mouse", settle: 200) { controller in
        try await CompositeMouseCheck.run(controller.macPolyDocument.editorState, setUp(controller))
    }

    static let compositingTiming = InterfacePicture("comp-timing", settle: 200) { controller in
        try await CompositeMouseCheck.time(controller.macPolyDocument.editorState, setUp(controller))
    }
}

/// Sends mouse events through the window like a real pointer, off screen: MACPOLY_SNAPSHOT_ONLY=comp-mouse.
@MainActor final class CompositeMouseCheck {
    private let window: NSWindow, board: NodeBoardState, state: DocumentEditorState
    private var wrong = 0
    private var session: CompositeSession { state.compositing }

    private init(_ state: DocumentEditorState) {
        (self.state, board) = (state, NodeBoardState())
        let palette = state.preferences.appearance.palette(scheme: .dark), size = NSSize(width: 1500, height: 1000)
        let view = CompositeEditor(editor: state, board: board) {}.environment(\.studioColors, palette).tint(palette.accent).frame(width: size.width, height: size.height)
        window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.styleMask = [.titled]
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.setContentSize(size)
        window.setFrameOrigin(InterfaceSnapshots.origin)
        window.makeKeyAndOrderFront(nil)
    }

    private func pause(_ time: Int) async { try? await Task.sleep(for: .milliseconds(time)) }

    private func settled() async {
        for _ in 0..<600 where session.isWorking || !session.isSharp || session.pictures.isEmpty { await pause(50) }
        await pause(400)
    }

    /// The board fills the lower part of the window.
    private func send(_ type: NSEvent.EventType, _ point: CGPoint) {
        guard let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: point.x, y: board.canvas.height - point.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    /// `picture` is taken halfway, with the button still down.
    private func drag(_ a: CGPoint, _ b: CGPoint, picture: String? = nil) async throws {
        send(.leftMouseDown, a)
        await pause(80)
        for step in 1...12 {
            let part = CGFloat(step) / 12
            send(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part))
            await pause(16)
            if step == 6, let picture {
                await pause(250)
                try InterfaceSnapshots.save(window, as: picture)
            }
        }
        send(.leftMouseUp, b)
        await pause(350)
    }

    private func expect(_ good: Bool, _ what: String) {
        print("COMP MOUSE \(good ? "ok" : "WRONG"): \(what)")
        if !good { wrong += 1 }
    }

    private func card(_ id: NodeID) -> NodeBoardCard? {
        guard let graph = session.graph else { return nil }
        let place = graph.places(pictures: true, output: session.outputPlace)[id] ?? .zero
        return id == CompositeGraph.outputCard ? CompositeCardLayout(outputs: graph.outputs.map(\.name), picture: true).card(id, at: place)
            : graph.node(id).map { graph.cardLayout($0, pictures: true).card(id, at: place) }
    }

    private func spot(_ id: NodeID, _ socket: String, output: Bool) -> CGPoint {
        card(id).flatMap { card in card.socket(socket, output: output).map { board.onScreen(card, $0.point) } } ?? .zero
    }

    static func run(_ state: DocumentEditorState, _ objects: [ObjectID]) async throws {
        MaterialNodeKeyCheck.pretendActive()
        defer { MaterialNodeKeyCheck.pretendActive() }
        state.compositing.begin()
        let check = CompositeMouseCheck(state), session = state.compositing
        defer { check.window.orderOut(nil) }
        await check.settled()
        guard let source = session.graph?.original, let exposure = CompositeOperation.menu(canvas: .init(width: 1920, height: 1080)).first(where: { $0.typeName == "exposure" }) else { throw CompositeError("No graph") }
        var id = source
        session.edit { id = try $0.insert(exposure, near: .zero, after: nil, pictures: true) }
        check.board.fitted = nil
        await check.settled()
        func link() -> NodeLink? { session.graph?.links.first { $0.toNodeID == id } }
        guard let before = check.card(id) else { throw CompositeError("No card") }
        let zoom = check.board.zoom, header = check.board.onScreen(before, CGPoint(x: 90, y: 16))
        try await check.drag(header, CGPoint(x: header.x + 40, y: header.y + 60), picture: "comp-mouse-card")
        let after = check.card(id)?.position ?? .zero
        check.expect(abs(after.x - before.position.x - 40 / zoom) < 2 && abs(after.y - before.position.y - 60 / zoom) < 2, "a card follows the mouse: \(before.position) to \(after)")
        let again = CGPoint(x: header.x + 40, y: header.y + 60)
        try await check.drag(again, CGPoint(x: again.x - 24, y: again.y - 36))
        let last = check.card(id)?.position ?? .zero
        check.expect(abs(last.x - after.x + 24 / zoom) < 2 && abs(last.y - after.y + 36 / zoom) < 2, "a second drag starts where the first one ended: \(last)")

        try await check.drag(check.spot(id, "Image", output: false), CGPoint(x: 60, y: check.board.canvas.height - 90))
        check.expect(link() == nil, "a wire pulled off an input is cut")
        try await check.drag(check.spot(source, "Result", output: true), check.spot(id, "Image", output: false), picture: "comp-mouse-wire")
        check.expect(link()?.fromNodeID == source, "a wire drawn from dot to dot connects")

        let revision = state.snapshot.revision, wanted = exposure.info.settings.first { if case .float = $0.standard { true } else { false } }
        let old = wanted.flatMap { session.graph?.node(id)?.operation.value($0.key) }
        if let card = check.card(id), let graph = session.graph, let node = graph.node(id), let wanted, let row = graph.cardLayout(node, pictures: true).rows.first(where: { $0.id == wanted.key }) {
            let y = row.y + row.height / 2
            for x in stride(from: 100.0, through: 160, by: 10) where session.graph?.node(id)?.operation.value(wanted.key) == old {
                try await check.drag(check.board.onScreen(card, CGPoint(x: x, y: y)), check.board.onScreen(card, CGPoint(x: x + 24, y: y)))
            }
        }
        let new = wanted.flatMap { session.graph?.node(id)?.operation.value($0.key) }
        check.expect(new != old, "a slider follows the mouse: \(String(describing: old)) to \(String(describing: new))")
        check.expect(state.snapshot.revision == revision + 1 && !session.hasDraft, "a slider drag is one step")

        let pan = check.board.pan
        try await check.drag(CGPoint(x: 40, y: 60), CGPoint(x: 100, y: 90))
        check.expect(abs(check.board.pan.width - pan.width - 60) < 2, "dragging the ground moves the canvas")

        if let card = check.card(source) {
            let show = check.board.onScreen(card, CGPoint(x: 205, y: 95))
            check.send(.leftMouseDown, show)
            await check.pause(80)
            check.send(.leftMouseUp, show)
            await check.pause(400)
        }
        check.expect(session.shown == source, "Show on a card shows its result")
        // Last, because a menu opens.
        try await check.drag(check.spot(source, "Result", output: true), CGPoint(x: 300, y: check.board.canvas.height - 80))
        check.expect(check.board.drop?.source.node == source, "a wire dropped on empty space offers steps")
        print("COMP MOUSE \(check.wrong == 0 ? "PASSED" : "FAILED \(check.wrong)")")
    }

    /// COMP-04: ten cards at 960 × 540, one slider step at a time. The size of the shot is that of the draft.
    static func time(_ state: DocumentEditorState, _ objects: [ObjectID]) async throws {
        var settings = state.snapshot.renderSettings
        (settings.width, settings.height) = (960, 540)
        _ = state.commit(.updateRenderSettings(settings))
        let canvas = CompositeCanvas(width: 960, height: 540), menu = CompositeOperation.menu(canvas: canvas), session = state.compositing
        var graph = CompositeGraph.starter(canvas: canvas), first: NodeID?
        for name in ["exposure", "colorBalance", "curves", "hueSaturation", "glare", "vignette", "sharpen", "brightnessContrast", "filmGrain"] {
            guard let operation = menu.first(where: { $0.typeName == name }) else { throw CompositeError("No \(name)") }
            let id = try graph.insert(operation, near: .zero, after: nil, pictures: true)
            if first == nil { first = id }
        }
        graph.tidy(pictures: true)
        _ = state.store(graph)
        // Stored films stand for the render, and the graphics chip composites them as it does for an artist.
        session.replaceFilms(FixtureFilms(), usesMetal: true)
        session.rest = .seconds(30)
        let check = CompositeMouseCheck(state)
        defer { check.window.orderOut(nil) }
        for _ in 0..<600 where session.picture == nil { await check.pause(50) }
        await check.pause(2500)
        guard let first, let glare = graph.nodes.first(where: { $0.operation.typeName == "glare" })?.id, let last = graph.nodes.last?.id else { return }
        for (name, id) in [("first", first), ("glare", glare), ("last", last)] {
            guard let setting = graph.node(id)?.operation.info.settings.first(where: { if case .float = $0.standard { $0.range != nil } else { false } }), let range = setting.range else { continue }
            var failure: String?
            var whole: [Double] = [], main: [Double] = [], edits: [Double] = [], draws: [Double] = [], mainWork: [Double] = [], allWork: [Double] = []
            for step in 0..<120 {
                let shows = session.shows, value = range.lowerBound + (range.upperBound - range.lowerBound) * Double(step % 40 + 1) / 41
                let begin = ContinuousClock.now, all = work(CLOCK_PROCESS_CPUTIME_ID)
                var mine = work(CLOCK_THREAD_CPUTIME_ID)
                session.edit(.moving) { try $0.change(id) { try $0.set(setting.key, .float(value)) } }
                edits.append(ms(begin.duration(to: .now)))
                // SwiftUI works the change out here instead of at the end of the run loop, so that it can be measured.
                window(check.window)
                main.append(ms(begin.duration(to: .now)))
                let first = work(CLOCK_THREAD_CPUTIME_ID) - mine
                while session.shows == shows, session.problem == nil, begin.duration(to: .now) < .seconds(5) { try await Task.sleep(for: .microseconds(500)) }
                // A step without its picture says nothing about speed.
                if session.shows == shows { failure = session.problem?.message ?? "No picture came within five seconds."; break }
                let drawn = ContinuousClock.now
                mine = work(CLOCK_THREAD_CPUTIME_ID)
                window(check.window)
                draws.append(ms(drawn.duration(to: .now)))
                main[main.count - 1] = max(main[main.count - 1], draws[draws.count - 1])
                whole.append(ms(begin.duration(to: .now)))
                mainWork.append(max(first, work(CLOCK_THREAD_CPUTIME_ID) - mine))
                allWork.append(work(CLOCK_PROCESS_CPUTIME_ID) - all)
                await check.pause(8)
            }
            session.finish()
            if let failure { print("COMP TIMING \(name) DOES NOT COUNT after \(whole.count) steps: \(failure)"); continue }
            func at(_ values: [Double], _ part: Double) -> String { String(format: "%.1f", values.sorted()[Int(Double(values.count - 1) * part)]) }
            print("COMP TIMING \(name) \(setting.key), \(graph.nodes.count) nodes: step p50 \(at(whole, 0.5)) p95 \(at(whole, 0.95)) max \(at(whole, 1)) ms, main thread p50 \(at(main, 0.5)) p95 \(at(main, 0.95)) max \(at(main, 1)) ms (edit p50 \(at(edits, 0.5)), picture p50 \(at(draws, 0.5))), processor time main p50 \(at(mainWork, 0.5)) p95 \(at(mainWork, 0.95)), all threads p50 \(at(allWork, 0.5)) p95 \(at(allWork, 0.95)) ms")
        }
    }

    private static func window(_ window: NSWindow) {
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
    }

    /// Processor time in milliseconds. Unlike the clock, other programs do not add to it.
    private static func work(_ clock: clockid_t) -> Double { Double(clock_gettime_nsec_np(clock)) / 1e6 }

    private static func ms(_ time: Duration) -> Double { Double(time.components.seconds) * 1000 + Double(time.components.attoseconds) / 1e15 }
}
#endif
