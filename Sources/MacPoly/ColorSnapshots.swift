#if DEBUG
import AppKit
import PolyCore
import PolyExchange
import PolyGeometry
import simd

/// Interface pictures of painting colors on points and faces. "colors-check" also drives the real canvas with made-up
/// events. A failed check ends the run with an error.
@MainActor
extension InterfacePicture {
    private static func colorCheck(_ condition: Bool, _ what: String) throws {
        guard condition else { throw CheckFailure(description: "Color check failed: \(what)") }
    }

    /// Drags over places given as shares of the canvas.
    private static func brush(_ places: [SIMD2<Double>], _ controller: StudioWindowController, option: Bool = false, releases: Bool = true) async throws {
        func find(_ view: NSView) -> ViewportMTKView? { (view as? ViewportMTKView) ?? view.subviews.lazy.compactMap(find).first }
        guard let view = controller.window?.contentView.flatMap(find) else { throw CheckFailure(description: "No canvas") }
        let state = controller.macPolyDocument.editorState
        await state.colorPaint.settle(state)
        view.renderer.treatCurrentFrameAsDisplayed()
        func send(_ type: NSEvent.EventType, _ p: SIMD2<Double>) throws {
            let place = view.convert(NSPoint(x: p.x * view.bounds.width, y: (view.isFlipped ? p.y : 1 - p.y) * view.bounds.height), to: nil)
            guard let event = NSEvent.mouseEvent(with: type, location: place, modifierFlags: option ? .option : [], timestamp: 0, windowNumber: view.window?.windowNumber ?? 0,
                                                 context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { throw CheckFailure(description: "No event") }
            switch type {
            case .leftMouseDown: view.mouseDown(with: event)
            case .leftMouseUp: view.mouseUp(with: event)
            case .mouseMoved: view.mouseMoved(with: event)
            default: view.mouseDragged(with: event)
            }
        }
        try send(.mouseMoved, places[0])
        try send(.leftMouseDown, places[0])
        for p in places.dropFirst() { try send(.leftMouseDragged, p); try await Task.sleep(for: .milliseconds(10)) }
        if releases { try send(.leftMouseUp, places[places.count - 1]) }
        try await colorPause()
        await state.colorPaint.settle(state)
    }

    /// The undo manager gathers the changes of one event, so each pause sends the app an empty one.
    private static func colorPause() async throws {
        if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                          context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(event, atStart: false) }
        try await Task.sleep(for: .milliseconds(300))
    }

    private static func dash(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> [SIMD2<Double>] { (0...16).map { a + (b - a) * (Double($0) / 16) } }

    /// A small low-poly pine on a patch of ground, all parts selected and the color brush on.
    private static func pine(_ controller: StudioWindowController) async throws -> (state: DocumentEditorState, ids: [String: ObjectID]) {
        let state = controller.macPolyDocument.editorState
        let old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
        var commands: [DocumentCommand] = [.deleteObjects(objectIDs: old, keepChildren: false)], ids = [String: ObjectID]()
        let parts: [(String, MeshHandle, SIMD3<Double>)] = [
            ("Ground", .cylinder(radius: 1.7, height: 0.3, segments: 11), [0, -0.15, 0]), ("Trunk", .cylinder(radius: 0.16, height: 0.6, segments: 7), [0, 0.3, 0]),
            ("Lower", .cone(radiusBottom: 1.0, radiusTop: 0.3, height: 0.9, segments: 9), [0, 0.95, 0]),
            ("Middle", .cone(radiusBottom: 0.78, radiusTop: 0.2, height: 0.8, segments: 9), [0, 1.6, 0]),
            ("Top", .cone(radiusBottom: 0.55, radiusTop: 0, height: 0.8, segments: 9), [0, 2.2, 0]), ("Stone", .uvSphere(radius: 0.32, segments: 7, rings: 4), [1.05, 0.12, 0.55])
        ]
        for (name, mesh, place) in parts {
            let object = SceneObject(name: name, collectionID: state.snapshot.rootCollectionID, transform: Transform(translation: place),
                                     kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [state.snapshot.materials.keys.sorted().first])))
            ids[name] = object.id
            commands.append(.addObject(object: object, mesh: mesh))
        }
        commands.append(.selectObjects(ids: parts.compactMap { ids[$0.0] }))
        _ = state.commit(.batch(commands: commands, label: "Set Up Picture"))
        state.alignCamera(to: .front)
        state.frameSelection()
        state.colorPaint.choose(true, in: state)
        await state.colorPaint.settle(state)
        try await Task.sleep(for: .milliseconds(500))
        return (state, ids)
    }

    private static func painted(_ controller: StudioWindowController) async throws {
        let (state, ids) = try await pine(controller), paint = state.colorPaint
        for (name, color) in [("Ground", 3), ("Trunk", 8), ("Lower", 4), ("Middle", 4), ("Top", 4), ("Stone", 10)] {
            guard let id = ids[name] else { continue }
            let c = ColorPaintTool.linear(ColorPaintPanel.ready[color].color)
            _ = state.commit(try ColorPainting.fill([id], color: c, in: state.committedSnapshot))
        }
        await paint.settle(state)
        paint.wholeFaces = true
        paint.color = ColorPaintPanel.ready[3].color
        paint.radius = 0.12
        for y in [0.36, 0.46, 0.57] { try await brush([[0.46, y]], controller); try await brush([[0.545, y + 0.01]], controller) }
        paint.color = ColorPaintPanel.ready[1].color
        paint.wholeFaces = false
        paint.softness = 0.7
        paint.radius = 0.3
        try await brush([[0.5, 0.31]], controller)
    }

    /// A rounded red roof on a plain block, as a new user would paint it.
    private static func roof(_ controller: StudioWindowController) async throws -> (state: DocumentEditorState, roof: ObjectID, block: ObjectID) {
        let state = controller.macPolyDocument.editorState
        let old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
        let red = MaterialResource(name: "Roof Red", baseColorFactor: [0.45, 0.06, 0.04, 1], metallicFactor: 0, roughnessFactor: 0.25)
        let top = MeshHandle.cone(radiusBottom: 1.3, radiusTop: 0.15, height: 1.3, segments: 4), base = MeshHandle.cube(size: [1.5, 1.5, 1.5])
        func object(_ name: String, _ mesh: MeshHandle, _ y: Double, _ modifiers: [ModifierSpec] = []) -> SceneObject {
            SceneObject(name: name, collectionID: state.snapshot.rootCollectionID, transform: Transform(translation: [0, y, 0]),
                        kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [red.id], modifiers: modifiers)))
        }
        let roof = object("Roof", top, 2.1, [ModifierSpec(name: "Subdivision", kind: .subdivide(levels: 2, viewportLevels: 2, preserveBoundaries: true))]), block = object("Block", base, 0.75)
        _ = state.commit(.batch(commands: [.deleteObjects(objectIDs: old, keepChildren: false), .createMaterial(material: red), .addObject(object: roof, mesh: top),
                                           .addObject(object: block, mesh: base), .selectObjects(ids: [roof.id])], label: "Set Up Picture"))
        state.setWorkspace(.model)
        state.shadingMode = .solid
        state.setWorkspace(.uvMaterials)
        state.alignCamera(to: .front)
        state.frameSelection()
        state.colorPaint.choose(true, in: state)
        await state.colorPaint.settle(state)
        try await Task.sleep(for: .milliseconds(500))
        return (state, roof.id, block.id)
    }

    private static func roofChecks(_ controller: StudioWindowController) async throws {
        let (state, roof, block) = try await roof(controller), paint = state.colorPaint
        func triangles() -> Int { state.lastEvaluationStats.visibleTriangleCount }
        let rounded = triangles()
        try colorCheck(paint.surface(in: state) == nil, "the finished shape stays in view while the brush is on")
        try colorCheck(paint.radius * 2 < 0.4, "the brush starts at about a tenth of the shape, got \(paint.radius * 2)")
        paint.mode = .paint
        paint.wholeFaces = true
        paint.color = ColorPaintPanel.ready[2].color
        let sand = SIMD4<Float>(SIMD4(ColorPaintTool.linear(paint.color), 1)), before = state.history.undoCount
        try await brush([[0.5, 0.45], [0.5, 0.5]], controller, releases: false)
        try colorCheck(paint.isPainting && state.hasActivePreview && triangles() == rounded, "the paint shows on the rounded roof during the stroke")
        paint.finish(editor: state)
        try await colorPause()
        await paint.settle(state)
        func corners(_ id: ObjectID) -> Set<SIMD4<Float>> { Set(state.snapshot.objects[id]?.kind.meshData.flatMap { state.snapshot.meshes[$0.meshID]?.cornerColors() } ?? []) }
        func base(_ id: ObjectID) -> SIMD4<Double>? { state.snapshot.objects[id]?.kind.meshData?.materialSlots.first.flatMap { $0 }.flatMap { state.snapshot.materials[$0]?.baseColorFactor } }
        try colorCheck(corners(roof).contains(sand) && base(roof) == .one && state.history.undoCount == before + 1, "sand on a red roof is sand, in one step: \(corners(roof))")
        try colorCheck(base(block) == [0.45, 0.06, 0.04, 1], "the block keeps the red material")
        // Pointing at another shape says what to do, until that changes.
        try await brush([[0.5, 0.97]], controller)
        try colorCheck(state.statusBannerMessage?.contains("Block") == true, "another shape is named: \(state.statusBannerMessage ?? "nothing")")
        state.updateSelection { $0.selectedObjectIDs = [block]; $0.activeObjectID = block }
        await paint.settle(state)
        try colorCheck(state.statusBannerMessage == nil, "the line goes when the selection changes")
        try await brush([[0.03, 0.5], [0.04, 0.5]], controller)
        try colorCheck(state.statusBannerMessage != nil && !state.hasActivePreview, "a drag beside the shape says so")
        state.setWorkspace(.model)
        try colorCheck(state.shadingMode == .materialPreview, "the first paint stays visible when modeling goes on")
        state.setWorkspace(.uvMaterials)
    }

    /// The red roof with a few strokes, the brush still on.
    private static func paintedRoof(_ controller: StudioWindowController, soft: Bool = false) async throws {
        let (state, _, _) = try await roof(controller), paint = state.colorPaint
        paint.wholeFaces = !soft
        paint.color = ColorPaintPanel.ready[2].color
        try await brush(dash([0.5, 0.3], [0.5, 0.6]), controller)
        await paint.settle(state)
        try await Task.sleep(for: .seconds(1))
    }

    /// The colors in the ordinary views, with the brush put away and nothing selected.
    private static func shown(_ controller: StudioWindowController, _ mode: ShadingMode) async throws {
        try await painted(controller)
        let state = controller.macPolyDocument.editorState
        state.setTexturePaintMode(false)
        _ = state.commit(.selectObjects(ids: []))
        state.shadingMode = mode
        try colorCheck(!state.isTexturePaintModeEnabled, "the brush is off")
        try await Task.sleep(for: .seconds(mode == .pathTraced ? 12 : 2))
    }

    /// A ball as a 3D scanner writes it, with a color on each point and no material.
    private static func scan() throws -> URL {
        var points = [String](), faces = [String]()
        let around = 32, down = 18
        for j in 0...down {
            for i in 0..<around {
                let a = 2 * Double.pi * Double(i) / Double(around), b = Double.pi * Double(j) / Double(down), r = 0.8 + 0.1 * sin(3 * a) * sin(b), t = Double(j) / Double(down)
                points.append("\(r * sin(b) * cos(a)) \(r * cos(b) + 0.8) \(r * sin(b) * sin(a)) \(Int(245 - 185 * t)) \(Int(130 + 60 * sin(b))) \(Int(60 + 150 * t))")
                guard j < down else { continue }
                let k = (i + 1) % around, (p, q, u, v) = (j * around + i, j * around + k, (j + 1) * around + k, (j + 1) * around + i)
                if j > 0 { faces.append("3 \(p) \(q) \(u)") }
                if j < down - 1 { faces.append("3 \(p) \(u) \(v)") }
            }
        }
        let header = ["ply", "format ascii 1.0", "element vertex \(points.count)"] + ["x", "y", "z"].map { "property float \($0)" }
            + ["red", "green", "blue"].map { "property uchar \($0)" } + ["element face \(faces.count)", "property list uchar int vertex_indices", "end_header"]
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Scanned Shell.ply")
        try Data(((header + points + faces).joined(separator: "\n") + "\n").utf8).write(to: file)
        return file
    }

    private static func imported(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState, file = try scan(), result = try ExchangeRegistry.read(.ply, from: file)
        state.deleteSelection()  // the cube every new scene starts with
        let plan = try SceneImportPlan.add([result], to: state.committedSnapshot)
        try colorCheck(try state.finishImport([result], plan: plan, scene: nil, requested: state.history.request, files: [file], dismiss: {}), "the scan comes in")
        state.shadingMode = .materialPreview
        state.frameSelection()
        try await Task.sleep(for: .seconds(2))
    }

    static var pointColors: [InterfacePicture] {
        func shot(_ name: String, _ size: NSSize = NSSize(width: 1500, height: 1100), light: Bool = false,
                  _ make: @escaping @MainActor (StudioWindowController) async throws -> Void) -> InterfacePicture {
            InterfacePicture(name, size: size, appearance: light ? .light : .dark, settle: 1500, stage: .uvMaterials, surface: .paint, prepare: make)
        }
        return [
            shot("colors-panel") { try await painted($0) }, shot("colors-panel-light", light: true) { try await painted($0) },
            shot("colors-small", NSSize(width: 1024, height: 700)) { try await painted($0) },
            shot("colors-live") { try await shown($0, .materialPreview) }, shot("colors-live-light", light: true) { try await shown($0, .materialPreview) },
            shot("colors-lit") { try await shown($0, .sceneLit) }, shot("colors-solid") { try await shown($0, .solid) },
            shot("colors-import") { $0.macPolyDocument.editorState.beginImport([try scan()]); try await Task.sleep(for: .seconds(4)) },
            shot("colors-imported") { try await imported($0) },
            shot("colors-traced") { try await shown($0, .pathTraced) },
            shot("colors-roof-before") { _ = try await roof($0) }, shot("colors-roof") { try await paintedRoof($0) }, shot("colors-roof-soft") { try await paintedRoof($0, soft: true) },
            shot("colors-check") { try await runColorChecks($0) }
        ]
    }

    private static func runColorChecks(_ controller: StudioWindowController) async throws {
        let (state, ids) = try await pine(controller), paint = state.colorPaint
        func colors(_ name: String) -> [SIMD4<Float>] {
            ids[name].flatMap { state.snapshot.objects[$0]?.kind.meshData?.meshID }.flatMap { state.snapshot.meshes[$0]?.cornerColors() } ?? []
        }
        try colorCheck(paint.isReady && paint.problem == nil && paint.wholeFaces, "the brush is ready and starts on whole faces for a low-poly shape")
        try colorCheck(state.isTexturePaintModeEnabled && !state.paint.isOn, "only one brush is on")
        let steps = state.history.undoCount
        paint.color = [1, 0, 0]
        paint.radius = 0.05
        try await brush(dash([0.5, 0.25], [0.5, 0.6]), controller)
        try colorCheck(state.history.undoCount == steps + 1, "one stroke over several shapes is one undo step")
        for name in ["Top", "Middle", "Lower"] { try colorCheck(colors(name).contains([1, 0, 0, 1]) && Set(colors(name)).count == 2, "the stroke painted part of \(name)") }
        try colorCheck(colors("Stone").isEmpty, "shapes the brush did not touch get no layer")
        // A second stroke right away, then both come back one by one.
        paint.color = [0, 0, 1]
        try await brush([[0.5, 0.45]], controller)
        try colorCheck(state.history.undoCount == steps + 2 && colors("Middle").contains([0, 0, 1, 1]), "the next stroke adds to it")
        state.performUndo()
        try await colorPause()
        try colorCheck(!colors("Middle").contains([0, 0, 1, 1]) && colors("Middle").contains([1, 0, 0, 1]), "undo takes back one stroke")
        // The brush goes on from what undo left.
        paint.mode = .erase
        try await brush(dash([0.5, 0.25], [0.5, 0.6]), controller)
        try colorCheck(!colors("Middle").contains([1, 0, 0, 1]), "erase brings the material back")
        state.performUndo()
        try await colorPause()
        paint.mode = .paint
        try await brush([[0.5, 0.45]], controller, option: true)
        try colorCheck(simd_distance(paint.color, [1, 0, 0]) < 0.01, "Option-click takes the color, got \(paint.color)")
        // Escape during a stroke keeps nothing.
        let before = state.history.undoCount
        paint.color = [0, 1, 0]
        try await brush([[0.5, 0.45]], controller, releases: false)
        try colorCheck(paint.isPainting && paint.key(53, "", editor: state), "a stroke is running")
        await paint.settle(state)
        try colorCheck(state.history.undoCount == before && !colors("Middle").contains([0, 1, 0, 1]), "Escape drops the stroke")
        let radius = paint.radius
        try colorCheck(paint.key(30, "]", editor: state) && paint.radius > radius, "the bracket keys change the size")
        // Images and colors take turns.
        paint.choose(false, in: state)
        try colorCheck(state.paint.isOn && !paint.isOn, "images take over")
        state.executeCommand(id: "colors.paint")
        try colorCheck(paint.isOn && !state.paint.isOn, "command search starts the brush")
        await paint.settle(state)
        paint.color = [0.2, 0.4, 0.6]
        state.executeCommand(id: "colors.fill")
        try colorCheck(["Ground", "Stone", "Trunk"].allSatisfy { Set(colors($0)).count == 1 }, "fill colors every selected shape")
        try colorCheck(paint.key(53, "", editor: state) && !paint.isOn, "Escape puts the brush away")
        try await roofChecks(controller)
        print("COLOR CHECKS PASSED")
    }
}
#endif
