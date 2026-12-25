#if DEBUG
import AppKit
import PolyCore
import PolyMetal
import simd

/// The first start after an update, when the shaders still compile. Run with `MACPOLY_SLOW_SHADERS=25`, which stands in for a slow Mac.
@MainActor
extension InterfacePicture {
    static var firstStart: [InterfacePicture] {
        guard ProcessInfo.processInfo.environment["MACPOLY_SLOW_SHADERS"] != nil else { return [] }
        return [
            InterfacePicture("getting-ready") { try waits($0) },
            InterfacePicture("getting-ready-light", size: NSSize(width: 1024, height: 700), appearance: .light) { try waits($0) },
            InterfacePicture("getting-ready-render", appearance: .dark, stage: .render) { try waits($0) },
            InterfacePicture("got-ready") { try await clickEarly($0) },
        ]
    }

    private static func waits(_ controller: StudioWindowController) throws {
        let state = controller.macPolyDocument.editorState
        try check(try canvas(controller).renderer.isGettingReady, "the shaders still compile")
        try check(state.viewIsGettingReady && state.isMetalAvailable, "the canvas says that it gets ready, and nothing is reported as broken")
    }

    private static func clickEarly(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState, view = try canvas(controller)
        try waits(controller)
        guard let cube = state.selection.selectedObjectIDs.first ?? state.snapshot.objects.values.first(where: { $0.kind.meshData != nil })?.id,
              let camera = state.currentPacket?.activeCamera
        else { throw CheckFailure(description: "No cube to click") }
        let clip = camera.viewProjMatrix * SIMD4(state.snapshot.worldMatrix(objectID: cube).transformPoint(.zero), 1)
        let place = NSPoint(x: (clip.x / clip.w + 1) / 2 * view.bounds.width, y: (1 - clip.y / clip.w) / 2 * view.bounds.height)
        state.clearSelection()
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: view.convert(place, to: nil), modifierFlags: [], timestamp: 0,
                                                 windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            else { throw CheckFailure(description: "No event") }
            if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
        }
        try check(view.heldClicks.count == 2 && state.selection.selectedObjectIDs.isEmpty, "an early click waits")
        // An edit goes on meanwhile, because only the picture is late.
        try check(state.commit(.renameObject(objectID: cube, newName: "Early")), "a command works before the first picture")
        for _ in 0..<600 where view.renderer.isGettingReady { try await Task.sleep(for: .milliseconds(100)) }
        try check(view.renderer.isDeviceAvailable && !view.renderer.isGettingReady, "the canvas is ready")
        try await Task.sleep(for: .milliseconds(500))
        try check(!state.viewIsGettingReady, "the note is gone")
        view.renderer.treatCurrentFrameAsDisplayed()
        try await Task.sleep(for: .milliseconds(300))
        try check(state.selection.selectedObjectIDs == [cube], "the early click counts now")
        print("FIRST START ok")
    }
}
#endif
