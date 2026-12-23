#if DEBUG
import AppKit
import PolyCore
import simd

/// Interface pictures of painting. "paint-check" also drives the real canvas with made-up events, so it needs no pointer,
/// focus or visible window. A failed check ends the run with an error.
@MainActor
extension InterfacePicture {
    private static func require(_ condition: Bool, _ what: String) throws {
        guard condition else { throw CheckFailure(description: "Paint check failed: \(what)") }
    }

    private static func paintCanvas(_ controller: StudioWindowController) throws -> ViewportMTKView {
        func find(_ view: NSView) -> ViewportMTKView? { (view as? ViewportMTKView) ?? view.subviews.lazy.compactMap(find).first }
        guard let view = controller.window?.contentView.flatMap(find) else { throw CheckFailure(description: "No canvas") }
        return view
    }

    /// Places are shares of the canvas.
    private static func drag(_ places: [SIMD2<Double>], _ controller: StudioWindowController, option: Bool = false) async throws {
        let view = try paintCanvas(controller)
        await controller.macPolyDocument.editorState.paint.settle()
        view.renderer.treatCurrentFrameAsDisplayed()
        func send(_ type: NSEvent.EventType, _ p: SIMD2<Double>) throws {
            let y = view.isFlipped ? p.y : 1 - p.y
            let place = view.convert(NSPoint(x: p.x * view.bounds.width, y: y * view.bounds.height), to: nil)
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
        for p in places.dropFirst() {
            try send(.leftMouseDragged, p)
            try await Task.sleep(for: .milliseconds(15))
        }
        try send(.leftMouseUp, places[places.count - 1])
        await controller.macPolyDocument.editorState.paint.settle()
        try await pause()
    }

    /// The undo manager gathers the changes of one event, so each pause sends the app an empty one.
    private static func pause() async throws {
        if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                          context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(event, atStart: false) }
        try await Task.sleep(for: .milliseconds(300))
    }

    /// A jar that fills the canvas, with the brush on.
    private static func jar(_ controller: StudioWindowController, unwraps: Bool = true) async throws -> DocumentEditorState {
        let state = controller.macPolyDocument.editorState
        let meshes = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
        let mesh = MeshHandle.cylinder(radius: 0.8, height: 1.8, segments: 48)
        let object = SceneObject(name: "Jar", collectionID: state.snapshot.rootCollectionID,
                                 kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [state.snapshot.materials.keys.sorted().first])))
        _ = state.commit(.batch(commands: [.deleteObjects(objectIDs: meshes, keepChildren: false), .addObject(object: object, mesh: mesh),
                                           .selectObjects(ids: [object.id])], label: "Set Up Picture"))
        state.alignCamera(to: .front)
        state.frameSelection()
        let paint = state.paint
        paint.newSize = 1024
        state.setTexturePaintMode(true)
        await paint.settle()
        if unwraps {
            if case .needsUnwrap = paint.inspection?.layout { paint.setUp(unwrap: true) } else if case .shared = paint.inspection?.layout { paint.setUp(unwrap: true) }
            await paint.settle()
        }
        try await Task.sleep(for: .milliseconds(400))
        return state
    }

    private static func line(_ a: SIMD2<Double>, _ b: SIMD2<Double>, wave: Double = 0) -> [SIMD2<Double>] {
        (0...24).map { let t = Double($0) / 24; return a + (b - a) * t + [0, sin(t * 3 * .pi) * wave] }
    }

    private static func decorated(_ controller: StudioWindowController) async throws -> DocumentEditorState {
        let state = try await jar(controller), paint = state.paint
        paint.color = [0.16, 0.42, 0.55]
        paint.usesRoughness = true
        paint.roughness = 0.35
        paint.tool = .fill
        try await drag([[0.5, 0.5]], controller)
        if let id = paint.layer?.id { paint.edit(.change(id, name: "Glaze")) }
        await paint.settle()
        paint.edit(.add(PaintLayer(name: "Bands"), above: paint.layer?.id))
        await paint.settle()
        paint.tool = .brush
        paint.color = [0.93, 0.80, 0.52]
        paint.usesHeight = true
        paint.height = 0.95
        paint.brush.radius = 24
        for y in [0.36, 0.62] { try await drag(line([0.25, y], [0.75, y], wave: 0.02), controller) }
        paint.edit(.add(PaintLayer(name: "Dust", opacity: 0.7, blend: .multiply), above: paint.layer?.id))
        await paint.settle()
        paint.usesHeight = false
        paint.tip = .builtIn(.speckle)
        paint.color = [0.45, 0.32, 0.22]
        paint.brush.radius = 60
        paint.brush.scatter = 0.5
        try await drag(line([0.35, 0.72], [0.65, 0.74]), controller)
        return state
    }

    private static func stencil() throws -> (PaintPicture, NSImage) {
        let side = 256
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        for i in 0..<8 {
            let a = Double(i) * .pi / 4
            NSColor(srgbRed: 0.85, green: i % 2 == 0 ? 0.25 : 0.55, blue: 0.2, alpha: 1).setFill()
            NSBezierPath(ovalIn: NSRect(x: 128 + cos(a) * 70 - 42, y: 128 + sin(a) * 70 - 42, width: 84, height: 84)).fill()
        }
        NSColor(srgbRed: 0.98, green: 0.85, blue: 0.3, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 88, y: 88, width: 80, height: 80)).fill()
        NSGraphicsContext.restoreGraphicsState()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("MacPolyFlower-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try bitmap.representation(using: .png, properties: [:])!.write(to: url)
        return try PaintTool.picture(at: url)
    }

    static var painting: [InterfacePicture] {
        let size = NSSize(width: 1500, height: 1250)
        func shot(_ name: String, light: Bool = false, _ make: @escaping @MainActor (StudioWindowController) async throws -> Void) -> InterfacePicture {
            InterfacePicture(name, size: size, appearance: light ? .light : .dark, settle: 1500, stage: .uvMaterials, surface: .paint, prepare: make)
        }
        return [
            shot("paint-layers") { _ = try await decorated($0) },
            shot("paint-layers-light", light: true) { _ = try await decorated($0) },
            shot("paint-unwrap", light: true) { _ = try await jar($0, unwraps: false) },
            shot("paint-stencil") { controller in
                let state = try await decorated(controller), (picture, image) = try stencil()
                state.preferences.defaults.set(true, forKey: "macpoly.section.open.macpoly.paint.stencil")
                state.paint.placeOverlay(picture, image)
            },
            shot("paint-check") { try await runPaintChecks($0) }
        ]
    }

    private static func runPaintChecks(_ controller: StudioWindowController) async throws {
        let original = controller.macPolyDocument.editorState.snapshot.materials
        let state = try await jar(controller), paint = state.paint
        func stack() -> PaintStack? { paint.stack }
        func undo() async throws { try await pause(); state.performUndo(); await paint.settle(); try await pause() }
        try require(paint.problem == nil && paint.inspection?.obstacle == nil, "ready: \(paint.problem ?? "")")

        paint.brush.radius = 30
        try await drag(line([0.42, 0.5], [0.58, 0.5]), controller)
        try require(stack()?.layers.count == 1 && stack()?.layers.first?.isEmpty == false, "a stroke makes a layer, \(paint.problem ?? "no problem")")
        let first = state.snapshot.semanticHash()
        try await drag(line([0.45, 0.4], [0.55, 0.6]), controller)
        try require(state.snapshot.semanticHash() != first, "second stroke")
        try await undo()
        try require(state.snapshot.semanticHash() == first, "undo takes one stroke")
        try await drag(line([0.02, 0.02], [0.05, 0.05]), controller)
        try require(state.snapshot.semanticHash() == first, "a drag beside the object changes nothing")

        paint.tool = .clone
        try await drag([[0.5, 0.5]], controller, option: true)
        try require(paint.cloneMark != nil, "Option-click marks the source")
        try await drag(line([0.45, 0.35], [0.55, 0.35]), controller)
        try require(state.snapshot.semanticHash() != first, "clone")
        try await undo()
        paint.tool = .gradient
        try await drag(line([0.5, 0.35], [0.5, 0.65]), controller)
        try require(state.snapshot.semanticHash() != first, "gradient")
        try await undo()
        for tool in [PaintTool.Tool.smear, .blur, .erase] {
            paint.tool = tool
            let before = state.snapshot.semanticHash()
            try await drag(line([0.5, 0.45], [0.5, 0.56]), controller)
            try require(state.snapshot.semanticHash() != before, tool.rawValue)
        }
        paint.tool = .brush
        let (picture, image) = try stencil()
        paint.placeOverlay(picture, image)
        paint.overlay?.isAdjusting = false
        let before = state.snapshot.semanticHash()
        try await drag(line([0.4, 0.5], [0.6, 0.5]), controller)
        try require(state.snapshot.semanticHash() != before, "paint through a picture")
        paint.overlay = nil

        guard let id = paint.layer?.id else { throw CheckFailure(description: "No layer") }
        paint.setOpacity(0.5)
        try await Task.sleep(for: .milliseconds(700))
        await paint.settle()
        try require(stack()?.layers.first?.opacity == 0.5, "opacity")
        paint.edit(.duplicate(id))
        await paint.settle()
        try require(stack()?.layers.count == 2, "duplicate")
        paint.edit(.mergeDown(stack()!.layers[1].id))
        await paint.settle()
        try require(stack()?.layers.count == 1, "merge down")
        paint.removeAll(keepingMaps: false)
        await paint.settle()
        try require(state.snapshot.paintStacks.isEmpty && state.snapshot.images.isEmpty && state.snapshot.materials == original, "removing restores the original")
        FileHandle.standardError.write(Data("PAINT CHECKS PASSED\n".utf8))
    }
}
#endif
