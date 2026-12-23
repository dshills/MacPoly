#if DEBUG
import AppKit
import PolyCore
import PolyEvaluation
import simd
import SwiftUI

/// Sends real key presses and clicks through the node editor in a window off screen:
/// MACPOLY_SNAPSHOT_ONLY=matnodes-keys. It prints one line for each thing that goes wrong.
@MainActor final class MaterialNodeKeyCheck {
    private let window: NSWindow
    private var wrong = 0

    /// The studio window itself.
    init(_ window: NSWindow) { self.window = window }

    init(_ view: AnyView, size: NSSize) {
        window = NSWindow(contentViewController: NSHostingController(rootView: view.frame(width: size.width, height: size.height)))
        // Without a title bar a window cannot have the keyboard. The app itself stays in the background.
        window.styleMask = [.titled]
        window.isReleasedWhenClosed = false
        window.setContentSize(size)
        window.setFrameOrigin(InterfaceSnapshots.origin)
        window.makeKeyAndOrderFront(nil)
    }

    private var height: CGFloat { window.contentView?.bounds.height ?? 0 }
    private func pause(_ time: Int = 350) async { try? await Task.sleep(for: .milliseconds(time)) }

    func key(_ code: UInt16, _ text: String) async {
        let isArrow = (123...126).contains(code)
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: isArrow ? [.numericPad, .function] : [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) else { return }
            NSApp.postEvent(event, atStart: false)
        }
        await pause()
    }

    func type(_ text: String) async { for letter in text { await key(0, String(letter)) } }
    func down() async { await key(125, "\u{F701}") }
    func enter() async { await key(36, "\r") }
    func delete() async { await key(51, "\u{7F}") }

    /// From the top left corner.
    func click(_ x: CGFloat, _ y: CGFloat) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            NSApp.postEvent(event, atStart: false)
            // A press and release in the same instant is not always taken as a click.
            await pause(80)
        }
        await pause()
    }

    func expect(_ good: Bool, _ what: String) {
        print("NODE KEYS \(good ? "ok" : "WRONG"): \(what)")
        if !good { wrong += 1 }
    }

    private func all<T: NSView>(_ kind: T.Type, in view: NSView? = nil) -> [T] {
        guard let view = view ?? window.contentView else { return [] }
        return ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { all(kind, in: $0) }
    }

    private func fields() -> [NSTextField] { all(NSTextField.self).filter(\.isEditable) }

    private func spot(_ view: NSView) -> CGPoint {
        let box = view.convert(view.bounds, to: nil)
        return CGPoint(x: box.midX, y: height - box.midY)
    }

    /// SwiftUI takes no clicks in an app that is not active, and this one stays in the background.
    private static func pretendActive() {
        guard let real = class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.isActive)),
              let stand = class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.isActiveForKeyCheck)) else { return }
        method_exchangeImplementations(real, stand)
    }

    static func run(_ controller: StudioWindowController, _ id: MaterialID) async throws {
        pretendActive()
        defer { pretendActive() }
        let state = controller.macPolyDocument.editorState
        var wrong = 0
        let palette = state.preferences.appearance.palette(scheme: .dark)
        for (words, downs) in [("col", 0), ("col", 1), ("col", 2), ("", 3)] {
            var added: [ShaderNodeKind] = []
            let check = MaterialNodeKeyCheck(AnyView(MaterialNodeMenu { added.append($0) }.environment(\.studioColors, palette)), size: NSSize(width: 340, height: 460))
            await check.pause(900)
            if let field = check.fields().first { check.window.makeFirstResponder(field) }
            await check.type(words)
            for _ in 0..<downs { await check.down() }
            await check.enter()
            let kinds = MaterialNodeMenu.matches(words).flatMap(\.kinds)
            var row = kinds.best(for: words)
            for _ in 0..<downs { row = kinds.step(from: row, by: 1) }
            check.expect(added == [row].compactMap { $0 }, "“\(words)”, \(downs) down, Return adds \(row?.title ?? "nothing"), got \(added.map(\.title))")
            check.window.orderOut(nil)
            wrong += check.wrong
        }

        var noise = ShaderNodeKind.noiseTexture.fresh(at: [0, 0])
        noise.name = "Noise"
        let surface = ShaderNodeKind.principledOutput.fresh(at: [360, 0])
        state.materialNodes.apply(ShaderNodeGraph(name: "Keys", nodes: [noise, surface], maps: ShaderNodeMaps(resolution: 256)), to: id)
        await state.materialNodes.settled()
        state.activeNodeShaderMaterialID = id
        state.nodeEditorMode = .shader
        state.openNodeEditor(mode: .shader, materialID: id)
        guard let studio = controller.window else { throw Failure() }
        let check = MaterialNodeKeyCheck(studio)
        studio.makeKeyAndOrderFront(nil)
        await check.pause(2500)
        func has(_ node: ShaderNode) -> Bool { state.materialNodes.graph(for: id)?.node(node.id) != nil }
        func ball() -> Int { state.snapshot.objects.values.filter { $0.name == "Ball" }.count }
        func restore() async {
            if !has(noise) || ball() == 0 { state.performUndo() }
            await state.materialNodes.settled()
            await check.pause(900)
        }
        // The canvas is the largest view that draws the scene. The cards lie below it, in the drawer.
        guard let scene = check.all(ViewportMTKView.self).max(by: { $0.bounds.height < $1.bounds.height }) else { throw Failure() }
        let bottom = check.height - scene.convert(scene.bounds, to: nil).minY
        guard let number = check.fields().map({ check.spot($0) }).filter({ $0.y > bottom }).min(by: { $0.x < $1.x }) else {
            check.expect(false, "a number field can be found")
            throw Failure()
        }
        var header: CGPoint?
        for y in stride(from: number.y - 20, to: bottom, by: -12) where header == nil {
            await check.click(number.x - 60, y)
            check.window.makeFirstResponder(nil)
            await check.delete()
            if !has(noise) { header = CGPoint(x: number.x - 60, y: y) }
        }
        check.expect(header != nil, "Delete removes a card after a click on its header")
        guard let header else { throw Failure() }
        await restore()
        check.expect(has(noise), "one Undo brings the card back")

        /// Lets go of the ball first, so that only a click that lands selects it.
        func clickBall() async {
            state.clearSelection()
            await check.pause(900)
            guard let camera = state.currentPacket?.activeCamera, let ball = state.snapshot.objects.values.first(where: { $0.name == "Ball" }) else { return }
            let clip = camera.viewProjMatrix * SIMD4(state.evaluatedBounds([ball.id]).center, 1)
            let place = scene.convert(NSPoint(x: (clip.x / clip.w + 1) / 2 * scene.bounds.width, y: (1 - clip.y / clip.w) / 2 * scene.bounds.height), to: nil)
            await check.click(place.x, check.height - place.y)
            check.expect(state.selection.selectedObjectIDs == [ball.id], "a click on the object selects it")
        }

        await clickBall()
        await check.delete()
        check.expect(has(noise) && ball() == 0, "Delete removes the object after a click on it")
        await restore()

        func typeNumber(enter: Bool = true) async {
            await check.click(number.x, number.y)
            await check.type("7")
            if enter { await check.enter() }
            await state.materialNodes.settled()
            await check.pause(900)
        }
        await typeNumber()
        await check.delete()
        check.expect(has(noise), "Delete in a number field leaves the card alone")
        await typeNumber()
        await check.click(header.x, header.y)
        await check.delete()
        check.expect(!has(noise), "Delete removes the card after a number was typed in it")
        await restore()

        func settings() -> [String: NodeValue]? { state.materialNodes.graph(for: id)?.node(noise.id)?.parameters }
        let before = settings()
        await typeNumber(enter: false)
        await check.click(header.x, header.y)
        await state.materialNodes.settled()
        check.expect(settings() != before, "a number typed without Return is kept after a click on the header")

        await typeNumber()
        await clickBall()
        await check.delete()
        check.expect(has(noise) && ball() == 0, "Delete removes the object, not the card, after a number was typed: card \(has(noise)), objects \(ball())")
        wrong += check.wrong
        print("NODE KEYS \(wrong == 0 ? "PASSED" : "FAILED \(wrong)")")
        if wrong > 0 { throw Failure() }
    }

    struct Failure: Error {}
}

private extension NSApplication {
    @objc var isActiveForKeyCheck: Bool { true }
}
#endif
