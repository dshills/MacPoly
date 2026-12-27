#if DEBUG
import AppKit
import PolyCore
import PolyAutomation
import SwiftUI
import simd

/// Pictures of hair on characters and of its panel. "hair-check" works the panel's commands and counts undo steps.
@MainActor
extension InterfacePicture {
    private static func must(_ condition: Bool, _ what: String) throws {
        guard condition else { throw CheckFailure(description: "Check failed: \(what)") }
        print("CHECKED \(what)")
    }

    private static func figure(_ build: CharacterBody.Build, _ style: HairStyle?, at place: SIMD3<Double>, turn: Double = 0, name: String, in scene: inout DocumentSnapshot, moves: [HumanMove] = []) throws {
        func run(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        let id = ObjectID()
        try run(scene.characterCommand(CharacterBody(build), name: name, objectID: id, at: place, turn: turn, moves: .init(moves: moves)).command)
        if let style { try run(scene.hairCommand(style, on: id).command) }
    }

    private static func gallery(_ finish: HairStyle.Finish, _ build: CharacterBody.Build = .hero, turn: Double) -> @MainActor () -> DocumentSnapshot {
        {
            var scene = DocumentSnapshot.makeEmpty(name: "Hair Salon")
            for (i, cut) in HairStyle.Cut.allCases.enumerated() {
                let tone = HairSample.colors[(i * 2 + 2) % HairSample.colors.count].color
                try? figure(build, HairStyle(cut, finish: finish, color: tone), at: [Double(i % 5) * 0.95 + (i > 4 ? 0.47 : 0), i > 4 ? 0 : 0.72, i > 4 ? 0 : -1.1], turn: turn, name: cut.title, in: &scene)
            }
            return scene
        }
    }

    /// Everybody with a fringe, side by side, with the brows up.
    private static func surprised(_ finish: HairStyle.Finish, _ build: CharacterBody.Build) -> @MainActor () -> DocumentSnapshot {
        {
            var scene = DocumentSnapshot.makeEmpty(name: "Surprise")
            for (i, cut) in [HairStyle.Cut.short, .swept, .curly, .bob, .long].enumerated() {
                try? figure(build, HairStyle(cut, finish: finish, color: HairSample.colors[(i * 2 + 2) % HairSample.colors.count].color), at: [Double(i) * 0.55, 0, 0], name: cut.title, in: &scene)
            }
            let raised = scene.objects.flatMap { id, object in
                (object.kind.meshData?.shapeKeys ?? []).filter { ["browInnerUp", "browOuterUpLeft", "browOuterUpRight"].contains($0.name) }
                    .map { DocumentCommand.setShapeKeyWeight(objectID: id, shapeKeyID: $0.id, weight: 1) }
            }
            return (try? DocumentReducer.apply(command: .batch(commands: raised, label: "Raise Brows"), to: scene, selection: .init()).get().snapshot) ?? scene
        }
    }

    private static func one(_ style: HairStyle?, moves: [HumanMove] = []) -> @MainActor () -> DocumentSnapshot {
        {
            var scene = DocumentSnapshot.makeEmpty(name: "Hero")
            try? figure(.hero, style, at: .zero, name: "Hero", in: &scene, moves: moves)
            return scene
        }
    }

    /// The styles that are drawn in layers, on figures with an anime face.
    private static func drawn(_ cuts: [LayeredCut], turn: Double, color: SIMD3<Double>? = nil, wearing pieces: [Garment.Kind] = []) -> @MainActor () -> DocumentSnapshot {
        {
            var scene = DocumentSnapshot.makeEmpty(name: "Drawn Hair")
            func run(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
            for (i, cut) in cuts.enumerated() {
                do {
                    let id = ObjectID()
                    try run(scene.characterCommand(CharacterBody(detail: .high, face: FaceShape(.anime)), name: cut.title, objectID: id, at: [Double(i) * 1.7, 0, 0], turn: turn, moves: .init(moves: [])).command)
                    var style = try scene.drawnStyle(cut, on: id)
                    if let color { style.color = color }
                    try run(scene.hairCommand(style, on: id).command)
                    if !pieces.isEmpty { try run(scene.dressCommand(pieces.map { Garment($0) }, on: id).command) }
                } catch { print("failed: \(cut.rawValue) \(error)") }
            }
            return scene
        }
    }

    private static var drawnPictures: [InterfacePicture] {
        LayeredCut.allCases.flatMap { cut in
            [("", 20.0), ("-side", 80), ("-back", 200)].map { view in
                picture("hair-drawn-\(cut.rawValue)\(view.0)", drawn([cut], turn: view.1)) { look($0, selecting: nil, at: [0, 1.45, 0], distance: 1.35, yaw: 0) }
            }
        } + LayeredCut.allCases.flatMap { cut in
            [("", 20.0), ("-side", 80), ("-back", 200)].map { view in
                picture("hair-worn-\(cut.rawValue)\(view.0)", drawn([cut], turn: view.1, wearing: [.shirt, .jacket, .hat])) { look($0, selecting: nil, at: [0, 1.45, 0], distance: 1.35, yaw: 0) }
            }
        } + [picture("hair-drawn-black", drawn([.twinBraids], turn: 20, color: [0.012, 0.010, 0.012])) { look($0, selecting: nil, at: [0, 1.45, 0], distance: 1.35, yaw: 0) },
             picture("hair-draw-check", drawn([.layered], turn: 0), size: NSSize(width: 1280, height: 900)) { try await drawCheck($0) },
             picture("hair-match-check", drawn([.layered], turn: 25), size: NSSize(width: 1280, height: 900), prepare: matchCheck),
             picture("hair-shape-check", drawn([.layered], turn: 0), size: NSSize(width: 1280, height: 900)) { try await drawCheck($0, bending: true) },
             picture("hair-drawn-panel", drawn([.twinBraids], turn: 20), size: NSSize(width: 1280, height: 1500)) { 
                 let store = StudioSectionStore.defaults
                 store.set(true, forKey: "macpoly.section.open.macpoly.inspector.hair")
                 store.set(false, forKey: "macpoly.section.open.Transform")
                 look($0, selecting: LayeredCut.twinBraids.title, at: [0, 1.4, 0], distance: 1.6, yaw: 0)
             }]
    }

    /// Lays a picture over the head with two clicks, brows and chin in the wrong order.
    private static func matchCheck(_ controller: StudioWindowController) async throws {
        look(controller, selecting: nil, at: [0, 1.45, 0], distance: 1.35, yaw: 0)
        let state = controller.macPolyDocument.editorState, tool = state.references
        await tool.add([try drawing("Front view.png")], in: state)?.value
        guard let id = tool.selected(in: state)?.id else { throw CheckFailure(description: "No picture") }
        tool.matchView(id, in: state)
        tool.startMarking(in: state)
        try must(tool.canMatchHead(in: state), "a figure with a head can be matched")
        guard let before = tool.selected(in: state) else { throw CheckFailure(description: "No picture") }
        let brows = SIMD2(0.5, 0.35), chin = SIMD2(0.47, 0.6)
        for mark in [chin, brows] { try await click(before.worldPoint(mark), controller) }
        try must(tool.points?.count == 2, "both marks are set")
        tool.matchHead(in: state)
        try await Task.sleep(for: .milliseconds(500))
        guard let after = tool.selected(in: state), let wearer = state.snapshot.objects.values.first(where: { $0.hair != nil }).flatMap({ state.snapshot.wearer(ofHair: $0.id) }),
              let rig = state.snapshot.objects[wearer]?.kind.meshData?.skinBinding?.skeletonID, let packet = state.currentPacket else { throw CheckFailure(description: "No figure") }
        let canvas = try state.snapshot.hairCanvas(of: wearer) { bone in packet.skeletons.first { $0.id == rig }?.jointWorldMatrices[bone] }, face = canvas.head.faceMarks, view = packet.activeCamera.viewProjMatrix
        func seen(_ p: SIMD3<Double>) -> SIMD2<Double> { let q = view * SIMD4(p, 1); return [q.x / q.w, q.y / q.w] }
        try must(simd_distance(seen(after.worldPoint(brows)), seen(canvas.world.transformPoint(face.brows))) < 0.01, "the painted brows lie over the brows")
        try must(simd_distance(seen(after.worldPoint(chin)), seen(canvas.world.transformPoint(face.chin))) < 0.01, "the painted chin lies over the chin")
        try must(tool.points == nil, "marking ends")
    }

    /// Drags a lock down beside the face with made-up events, so it needs no pointer or visible window.
    private static func drawCheck(_ controller: StudioWindowController, bending: Bool = false) async throws {
        look(controller, selecting: LayeredCut.layered.title, at: [0, 1.45, 0], distance: 1.35, yaw: 0)
        let state = controller.macPolyDocument.editorState
        try await Task.sleep(for: .milliseconds(1500))
        guard let hair = state.snapshot.objects.values.first(where: { $0.hair?.layers != nil })?.id, let count = state.snapshot.objects[hair]?.hair?.layers?.count else { throw CheckFailure(description: "No drawn hair") }
        func find(_ view: NSView) -> ViewportMTKView? { (view as? ViewportMTKView) ?? view.subviews.lazy.compactMap(find).first }
        guard let view = controller.window?.contentView.flatMap(find) else { throw CheckFailure(description: "No canvas") }
        func send(_ type: NSEvent.EventType, _ p: SIMD2<Double>) throws {
            let place = view.convert(NSPoint(x: p.x * view.bounds.width, y: (view.isFlipped ? p.y : 1 - p.y) * view.bounds.height), to: nil)
            guard let event = NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: 0, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { throw CheckFailure(description: "No event") }
            switch type {
            case .leftMouseDown: view.mouseDown(with: event)
            case .leftMouseUp: view.mouseUp(with: event)
            default: view.mouseDragged(with: event)
            }
        }
        /// Shares of the canvas under places in the world.
        guard let packet = state.currentPacket, let wearer = state.snapshot.wearer(ofHair: hair), let rig = state.snapshot.objects[wearer]?.kind.meshData?.skinBinding?.skeletonID else { throw CheckFailure(description: "No figure") }
        let canvas = try state.snapshot.hairCanvas(of: wearer) { bone in packet.skeletons.first { $0.id == rig }?.jointWorldMatrices[bone] }
        guard let matrix = view.quadDrawView()?.viewProjection else { throw CheckFailure(description: "No camera") }
        func share(_ p: SIMD3<Double>) -> SIMD2<Double> { let q = matrix * SIMD4(canvas.world.transformPoint(p), 1); return [(q.x / q.w + 1) / 2, (1 - q.y / q.w) / 2] }
        state.hairDraw.toggle(hair, editor: state)
        try must(state.hairDraw.owns(state), "the button starts drawing")
        let line = (0...24).map { i -> SIMD2<Double> in let t = Double(i) / 24; return share([0.10 + 0.40 * sin(t * 1.5), 0.42 - 1.25 * t, 0.45]) }
        try send(.leftMouseDown, line[0])
        for p in line.dropFirst() { try send(.leftMouseDragged, p) }
        try must(state.hairDraw.isDrawing && state.hairDraw.overlay(editor: state) != nil, "the line shows while it is drawn")
        try send(.leftMouseUp, line[24])
        try await Task.sleep(for: .milliseconds(500))
        let layers = state.snapshot.objects[hair]?.hair?.layers ?? []
        try must(layers.count == count + 1 && layers.last?.name == HairStroke.layerName, "a stroke makes a layer of drawn locks")
        let guide = layers.last?.guides.first ?? [], tip = guide.last.map(share) ?? .zero
        try must(simd_distance(tip, line[24]) < 0.02, "the tip lies under the pointer")
        try send(.leftMouseDown, line[2])
        try send(.leftMouseUp, line[2])
        try must(state.snapshot.objects[hair]?.hair?.layers == layers, "a click draws nothing")
        state.hairDraw.escape(editor: state)
        try must(!state.hairDraw.owns(state), "Escape stops drawing")
        guard bending, let drawn = layers.last, guide.count > 3 else { return }

        // Then the same lock is bent by a point in its middle.
        state.hairShape.toggle(hair, editor: state)
        state.hairShape.choose(drawn.id, editor: state)
        try must(state.hairShape.owns(state) && state.hairShape.overlay(editor: state) != nil, "the points of the chosen layer show")
        let at = guide.count - 2, from = share(guide[at]), to = from + [0.06, 0.02]
        try send(.leftMouseDown, from)
        try must(state.hairShape.isDragging && state.hairShape.chosen?.point == at, "a press takes the point under the pointer")
        for i in 1...6 { try send(.leftMouseDragged, from + (to - from) * Double(i) / 6) }
        try must(state.snapshot.objects[hair]?.hair?.layers == layers, "the hair waits for the end of the drag")
        try send(.leftMouseUp, to)
        try await Task.sleep(for: .milliseconds(500))
        let bent = state.snapshot.objects[hair]?.hair?.layers ?? [], now = bent.last?.guides.first ?? []
        try must(now.count == guide.count && simd_distance(share(now[at]), to) < 0.02, "the point lies under the pointer")
        try must(simd_distance(now[0], guide[0]) < 1e-9 && simd_distance(now[at + 1], guide[at + 1]) > 0.01, "the root stays and the tip follows")
        try must(Array(bent.dropLast()) == Array(layers.dropLast()), "no other layer changes")
        // The undo manager gathers the changes of one event, so each pause sends the app an empty one.
        func pause() async throws {
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(event, atStart: false) }
            try await Task.sleep(for: .milliseconds(400))
        }
        try await pause()
        state.hairShape.remove(editor: state)
        try must(state.snapshot.objects[hair]?.hair?.layers?.count == count, "Delete removes the chosen lock")
        try await pause()
        state.performUndo()
        try await Task.sleep(for: .milliseconds(500))
        try must(state.snapshot.objects[hair]?.hair?.layers == bent, "Undo brings it back")
        try send(.leftMouseDown, to)
        try send(.leftMouseUp, to)
        try await Task.sleep(for: .milliseconds(500))
        try must(state.hairShape.chosen != nil && state.snapshot.objects[hair]?.hair?.layers == bent, "a click chooses a lock and changes nothing")
    }

    private static func look(_ controller: StudioWindowController, selecting name: String?, at center: SIMD3<Double>, distance: Double, yaw: Double, pitch: Double = 0.1) {
        let state = controller.macPolyDocument.editorState
        state.stopPlayback()
        state.shadingMode = .materialPreview
        let id = state.snapshot.objects.values.first { $0.name == name }?.id
        _ = state.commit(.selectObjects(ids: id.map { [$0] } ?? []))
        state.editorCamera.target = center
        state.editorCamera.distance = distance
        state.editorCamera.yaw = yaw
        state.editorCamera.pitch = pitch
        state.reevaluateScene()
    }

    private static func picture(_ name: String, _ scene: @escaping @MainActor () -> DocumentSnapshot, size: NSSize = NSSize(width: 1728, height: 1080), light: Bool = false,
                                prepare: @escaping @MainActor (StudioWindowController) async throws -> Void) -> InterfacePicture {
        var result = InterfacePicture(name + (light ? "-light" : ""), size: size, appearance: light ? .light : .dark, settle: 6000, prepare: prepare)
        result.scene = scene
        return result
    }

    private static var browPictures: [InterfacePicture] {
        let finishes: [HairStyle.Finish] = [.locks, .cards]
        return finishes.flatMap { finish -> [InterfacePicture] in
            [picture("hair-brows-\(finish.rawValue)", surprised(finish, .hero)) { look($0, selecting: nil, at: [1.1, 1.3, 0], distance: 2.5, yaw: 0) },
             picture("hair-brows-real-\(finish.rawValue)", surprised(finish, .realistic)) { look($0, selecting: nil, at: [1.1, 1.65, 0], distance: 2.5, yaw: 0) }]
        }
    }

    static var hairPictures: [InterfacePicture] {
        let small = NSSize(width: 1024, height: 700), long = NSSize(width: 1280, height: 1500)
        return HairStyle.Finish.allCases.flatMap { finish in
            [("", -20.0), ("-back", 160)].map { view in
                picture("hair-\(finish.rawValue)\(view.0)", gallery(finish, turn: view.1)) { look($0, selecting: nil, at: [1.6, 1.62, -0.3], distance: 4.1, yaw: 0) }
            }
        } + [picture("hair-real", gallery(.cards, .realistic, turn: -20)) { look($0, selecting: nil, at: [2.0, 1.8, -0.3], distance: 4.3, yaw: 0) }]
            + browPictures + drawnPictures
            + [false, true].flatMap { light in
                [picture("hair-panel", one(HairStyle(.long, color: HairSample.colors[5].color)), size: long, light: light) { look($0, selecting: "Hero", at: [0, 1.15, 0], distance: 1.9, yaw: 0.5) },
                 picture("hair-panel-small", one(HairStyle(.ponytail, finish: .cards, color: HairSample.colors[4].color)), size: small, light: light) { look($0, selecting: "Hero Hair", at: [0, 1.15, 0], distance: 1.9, yaw: 2.2) }]
            } + [picture("hair-first", one(nil), size: long) { look($0, selecting: "Hero", at: [0, 1.15, 0], distance: 1.9, yaw: 0.5) },
                 picture("hair-close", one(HairStyle(.swept, finish: .strands, color: HairSample.colors[3].color))) { look($0, selecting: nil, at: [0, 1.32, 0], distance: 0.95, yaw: 0.6) },
                 picture("hair-check", one(nil, moves: [.run]), prepare: checkHair), InterfacePicture("rename-check", prepare: checkRename)]
    }

    private static func checkHair(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState
        guard let hero = state.snapshot.objects.values.first(where: { $0.name == "Hero" })?.id else { throw CheckFailure(description: "no hero") }
        _ = state.commit(.selectObjects(ids: [hero]))
        func panel() throws -> HairSection { HairSection(editor: state, object: try found(state, hero)) }
        try panel().choose(.ponytail)
        guard let hair = state.snapshot.hair(on: hero).first else { throw CheckFailure(description: "no hair") }
        try must(state.selection.selectedObjectIDs == [hero], "the character stays selected when it gets hair")
        // An undo step closes when the next event arrives, as it does with a real click. A pause alone does not close it.
        if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(event, atStart: false) }
        try await Task.sleep(for: .milliseconds(500))
        state.sharing.drag(true, in: state)
        for length in [1.1, 1.4, 1.7] { try panel().change { $0.length = length } }
        state.sharing.drag(false, in: state)
        try await Task.sleep(for: .milliseconds(300))
        try must(state.committedSnapshot.objects[hair]?.hair?.length == 1.7, "dragging Length changes the hair")
        state.performUndo()
        try must(state.snapshot.objects[hair]?.hair?.length == 1, "one undo takes back the whole drag")
        state.performUndo()
        try must(state.snapshot.objects[hair] == nil, "one more undo takes the hair off")
        state.performRedo()
        // The hair moves with the head.
        state.stopPlayback()
        state.reevaluateScene()
        let still = state.evaluatedBounds([hair]), head = state.evaluatedBounds([hero])
        state.currentFrame = 8
        state.reevaluateScene()
        let moved = state.evaluatedBounds([hair]), body = state.evaluatedBounds([hero])
        try must(simd_distance(still.center, moved.center) > 0.02, "hair moves when the character runs")
        try must(abs((moved.max.y - body.max.y) - (still.max.y - head.max.y)) < 0.03, "hair stays on the head in the run")
    }

    /// A name is kept when the keyboard goes somewhere else.
    private static func checkRename(_ controller: StudioWindowController) async throws {
        final class Kept { var names: [String?] = [] }
        func field(_ view: NSView) -> [NSTextField] { (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(field) }
        for (ending, wanted) in [("elsewhere", "Lamp!"), ("escape", nil), ("return", "Lamp!")] as [(String, String?)] {
            let kept = Kept()
            let window = NSWindow(contentViewController: NSHostingController(rootView: VStack { RenameField("Name", name: "Lamp") { kept.names.append($0) }; TextField("Other", text: .constant("")) }.frame(width: 240, height: 90)))
            window.setFrameOrigin(NSPoint(x: -6000, y: -6000))
            window.orderBack(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(400))
            guard let content = window.contentView, case let fields = field(content), fields.count == 2 else { throw CheckFailure(description: "the name field is missing") }
            if fields[0].currentEditor() == nil { window.makeFirstResponder(fields[0]) }
            try await Task.sleep(for: .milliseconds(200))
            guard let typing = fields[0].currentEditor() as? NSTextView else { throw CheckFailure(description: "the name field takes no keys") }
            typing.setSelectedRange(NSRange(location: typing.string.count, length: 0))
            typing.insertText("!", replacementRange: typing.selectedRange())
            try await Task.sleep(for: .milliseconds(100))
            switch ending {
            case "escape": typing.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
            case "return": typing.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            default: window.makeFirstResponder(fields[1])
            }
            try await Task.sleep(for: .milliseconds(300))
            try must(kept.names.count == 1 && kept.names[0] == wanted, "renaming ends once with \(ending) and gives \(wanted ?? "the old name")")
        }
    }

    private static func found(_ state: DocumentEditorState, _ id: ObjectID) throws -> SceneObject {
        guard let object = state.snapshot.objects[id] else { throw CheckFailure(description: "the character is gone") }
        return object
    }
}
#endif
