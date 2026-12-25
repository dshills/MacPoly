#if DEBUG
import AppKit
import PolyCore

/// Turning the view has to leave the interface around the canvas alone.
@MainActor
extension InterfacePicture {
    static let turning = [
        InterfacePicture("turning-leaves-interface", size: NSSize(width: 1728, height: 1000)) { try await turn($0) },
    ]

    private static func turn(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState, view = try canvas(controller)
        guard let window = view.window, let cube = state.snapshot.objects.values.first(where: { $0.kind.meshData != nil })?.id
        else { throw CheckFailure(description: "No window or no object") }
        try check(state.commit(.selectObjects(ids: [cube])), "the cube is selected")
        state.showInspector = true
        try await Task.sleep(for: .milliseconds(1500))
        func event(_ kind: NSEvent.EventType, _ step: Int) throws -> NSEvent {
            let place = view.convert(NSPoint(x: 300 + step * 6, y: 300 + step), to: nil)
            guard let event = NSEvent.mouseEvent(with: kind, location: place, modifierFlags: .option, timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: step, clickCount: 1, pressure: 1)
            else { throw CheckFailure(description: "No event") }
            return event
        }
        let before = state.editorCamera, saved = state.preferences.lastEditorCamera, steps = 40
        view.mouseDown(with: try event(.leftMouseDown, 0))
        try await Task.sleep(for: .milliseconds(300))
        RefreshCount.counts = [:]
        var took: [Duration] = []
        for step in 1...steps {
            view.mouseDragged(with: try event(.leftMouseDragged, step))
            // The step is worked out on the next turn of the main queue, and the interface right after it.
            await withCheckedContinuation { next in DispatchQueue.main.async { next.resume() } }
            let start = ContinuousClock().now
            window.contentView?.layoutSubtreeIfNeeded()
            took.append(ContinuousClock().now - start)
            try await Task.sleep(for: .milliseconds(16))
        }
        let counts = RefreshCount.counts, isSavedAtOnce = state.preferences.lastEditorCamera != saved
        view.mouseUp(with: try event(.leftMouseUp, steps))
        print("CHECK turning \(steps) steps: \(counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")), layout \(took.sorted()[steps / 2]) median, saved while turning \(isSavedAtOnce)")
        try check(state.editorCamera.yaw != before.yaw, "the view turned")
        try check((counts["compass"] ?? 0) >= steps / 2, "the compass follows")
        try check((counts["canvas"] ?? 0) <= 4 && (counts["guide"] ?? 0) <= 4 && (counts["inspector"] ?? 0) <= 4, "turning leaves the rest of the interface alone")
        try check(!isSavedAtOnce, "the view is not saved with every step")
        try await Task.sleep(for: .milliseconds(700))
        try check(state.preferences.lastEditorCamera == state.editorCamera.persisted, "the view is saved once it rests")
        // What the interface asks about the view still follows it.
        state.editorCamera.isOrthographic.toggle()
        try check(state.isParallelView == state.editorCamera.isOrthographic, "the view controls know the projection")
        state.editorCamera.isOrthographic.toggle()
        if let camera = state.snapshot.objects.values.first(where: { $0.kind.cameraData != nil })?.id {
            state.lookThrough(camera)
            try check(state.viewedCameraID == camera && state.cameraView.active(in: state) == camera, "the interface knows the camera in view")
            state.editorCamera.activeSceneCameraID = nil
            try check(state.viewedCameraID == nil, "and that it is left again")
        }
        print("CHECK turning ok")
    }
}
#endif
