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
        endAfter(seconds: 70)
        return [
            InterfacePicture("getting-ready") { try waits($0) },
            InterfacePicture("getting-ready-light", size: NSSize(width: 1024, height: 700), appearance: .light) { try waits($0) },
            InterfacePicture("getting-ready-render", appearance: .dark, stage: .render) { try waits($0) },
            InterfacePicture("got-ready") { try await clickEarly($0) },
            // Needs a run of its own: after the first picture nothing compiles anymore.
            InterfacePicture("opened-early") { try await openEarly($0) },
            InterfacePicture("saved-early") { try await saveEarly($0) },
            InterfacePicture("quit-early") { try await quitEarly($0) },
        ]
    }

    /// A check that waits forever would keep the graphics lock from everyone else.
    private static func endAfter(seconds: Int) {
        setvbuf(stdout, nil, _IONBF, 0)
        DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(seconds)) {
            FileHandle.standardError.write(Data("Snapshot failed: no end after \(seconds) s\n".utf8))
            exit(1)
        }
    }

    private static func waits(_ controller: StudioWindowController) throws {
        let state = controller.macPolyDocument.editorState
        try check(try canvas(controller).renderer.isGettingReady, "the shaders still compile")
        try check(state.viewIsGettingReady && state.isMetalAvailable, "the canvas says that it gets ready, and nothing is reported as broken")
    }

    private static func openEarly(_ controller: StudioWindowController) async throws {
        // With `MACPOLY_SLOW_SHADERS=0` the same steps run on a canvas that is ready.
        print("FIRST START file check begins")
        let early = ProcessInfo.processInfo.environment["MACPOLY_SLOW_SHADERS"] != "0"
        if early { try waits(controller) }
        // An existing project, because saving one writes a preview and so waits for the shaders.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("early-\(UUID().uuidString).macpoly")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "Examples/ArticulatedRobot.macpoly"), to: file)
        let (opened, _) = try await NSDocumentController.shared.openDocument(withContentsOf: file, display: true)
        guard let document = opened as? MacPolyDocument, let other = document.windowControllers.first as? StudioWindowController
        else { throw CheckFailure(description: "The project did not open") }
        print("FIRST START file opened")
        let view = try canvas(other)
        try check(document.editorState.snapshot.objects.count > 3, "the project opens before the first picture")
        try check(!early || view.renderer.isGettingReady && view.renderer.awaitsFirstPicture, "its canvas waits too")
        for _ in 0..<600 where view.renderer.isGettingReady { try await Task.sleep(for: .milliseconds(100)) }
        try check(view.renderer.isDeviceAvailable && !view.renderer.isGettingReady, "its canvas is ready")
        view.renderer.treatCurrentFrameAsDisplayed()
        print("FIRST START note", document.editorState.viewIsGettingReady, "awaits", view.renderer.awaitsFirstPicture)
        for _ in 0..<50 where document.editorState.viewIsGettingReady { try await Task.sleep(for: .milliseconds(100)) }
        try check(!document.editorState.viewIsGettingReady && !view.renderer.awaitsFirstPicture, "its first picture is there and the note is gone")
        document.close()
        print("FIRST START file ok")
    }

    private static func edit(_ controller: StudioWindowController, _ name: String) throws {
        let state = controller.macPolyDocument.editorState
        guard let cube = state.snapshot.objects.values.first(where: { $0.kind.meshData != nil })?.id else { throw CheckFailure(description: "No cube") }
        try check(state.commit(.renameObject(objectID: cube, newName: name)), "an edit works before the first picture")
    }

    /// Saves twice while the shaders compile, then once with them.
    private static func saveEarly(_ controller: StudioWindowController) async throws {
        let document = controller.macPolyDocument, view = try canvas(controller), clock = ContinuousClock()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("saved-\(UUID().uuidString).macpoly")
        let preview = file.appendingPathComponent("preview.png")
        func save(_ operation: NSDocument.SaveOperationType) async throws -> Duration {
            let start = clock.now
            try await document.save(to: file, ofType: MacPolyDocument.sceneTypeIdentifier, for: operation)
            return clock.now - start
        }
        try waits(controller)
        try edit(controller, "First")
        let first = try await save(.saveAsOperation)
        try check(!FileManager.default.fileExists(atPath: preview.path), "the first save leaves the preview out")
        let old = Data("an older picture".utf8)
        try old.write(to: preview)
        try edit(controller, "Second")
        let second = try await save(.saveOperation)
        print("FIRST START saves took", first, second)
        try check(view.renderer.isGettingReady, "both saves end before the shaders are there")
        try check(max(first, second) < .seconds(3), "both saves are quick")
        try check(try Data(contentsOf: preview) == old, "the second save keeps the older preview")
        let again = MacPolyDocument(template: .defaultScene)
        try again.read(from: file, ofType: MacPolyDocument.sceneTypeIdentifier)
        try check(again.editorState.snapshot.objects.values.contains { $0.name == "Second" }, "the saved project holds the last edit")
        for _ in 0..<600 where view.renderer.isGettingReady { try await Task.sleep(for: .milliseconds(100)) }
        try edit(controller, "Third")
        _ = try await save(.saveOperation)
        try check(NSBitmapImageRep(data: try Data(contentsOf: preview)) != nil, "the next save draws the preview")
        print("FIRST START save ok")
    }

    /// Quits with unsaved changes and answers the question in the window. The run ends with the app.
    private static func quitEarly(_ controller: StudioWindowController) async throws {
        try waits(controller)
        // A project with a file gets the plain question. Without one, macOS asks in a save panel that a check cannot press.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("quit-\(UUID().uuidString).macpoly")
        try await controller.macPolyDocument.save(to: file, ofType: MacPolyDocument.sceneTypeIdentifier, for: .saveAsOperation)
        let view = try canvas(controller), start = ContinuousClock().now
        // The app asks only about documents it knows, and a picture run does not add its own.
        NSDocumentController.shared.addDocument(controller.macPolyDocument)
        try edit(controller, "Unsaved")
        try await Task.sleep(for: .milliseconds(100))
        try check(controller.macPolyDocument.isDocumentEdited, "the edit counts as unsaved")
        // The question may run a loop of its own, which only a timer in the common modes gets into.
        var isAnswered = false, looks = 0
        let timer = Timer(timeInterval: 0.1, repeats: true) { _ in
            MainActor.assumeIsolated {
                func buttons(_ view: NSView) -> [NSButton] { ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(buttons) }
                guard !isAnswered else { return }
                looks += 1
                if looks % 50 == 0 {
                    for window in NSApp.windows where window.isVisible { print("FIRST START window", type(of: window), window.isSheet, window.contentView.map(buttons)?.map(\.title) ?? []) }
                }
                for window in NSApp.windows where window is NSPanel || window.isSheet {
                    let all = window.contentView.map(buttons) ?? []
                    guard let leave = all.first(where: { ["Delete", "Don’t Save", "Don't Save", "Close Without Saving"].contains($0.title) }) else { continue }
                    print("FIRST START quit asks after", ContinuousClock().now - start, all.map(\.title), "still getting ready", view.renderer.isGettingReady)
                    isAnswered = true
                    leave.performClick(nil)
                    return
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { print("FIRST START quit after", ContinuousClock().now - start, "still getting ready", view.renderer.isGettingReady) }
        }
        DispatchQueue.main.async { NSApp.terminate(nil) }
        try await Task.sleep(for: .seconds(20))
        throw CheckFailure(description: "The app did not quit. Windows: \(NSApp.windows.filter(\.isVisible).map { "\(type(of: $0)) \($0.title)" })")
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
