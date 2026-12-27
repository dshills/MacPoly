#if DEBUG
import AppKit
import SwiftUI
import PolyCore
import PolyEvaluation
import PolyMetal
import simd

/// Takes pictures of the interface without using the screen, pointer or keyboard.
///
/// Launch a Debug build with `MACPOLY_SNAPSHOT_DIR=<folder>`, `MACPOLY_ISOLATED_DEFAULTS=1` and a private
/// `MACPOLY_RECOVERY_DIR`. Windows open beyond every display and the app never becomes active.
/// `MACPOLY_SNAPSHOT_ONLY=model,render` limits the run to the named pictures.
@MainActor
enum InterfaceSnapshots {
    static let folder = ProcessInfo.processInfo.environment["MACPOLY_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    static var isRunning: Bool { folder != nil }
    nonisolated static let origin = NSPoint(x: -30_000, y: -30_000)
    /// AppKit places a popover on the screen of its window, and off screen there is none. While `usesStandInScreen` is on, the
    /// main screen of this process claims to surround the studio window. It stays the real object, because AppKit stops the
    /// app when a screen made by hand lacks something.
    private(set) static var standInScreen: NSScreen?
    static var usesStandInScreen = false {
        didSet {
            guard usesStandInScreen != oldValue else { return }
            if usesStandInScreen, let main = NSScreen.main ?? NSScreen.screens.first, object_getClass(main) == NSScreen.self {
                object_setClass(main, StandInScreen.self)
                standInScreen = main
            } else if let used = standInScreen {
                object_setClass(used, NSScreen.self)
                standInScreen = nil
            }
        }
    }
    /// No stored properties: a real screen turns into this class and back.
    private final class StandInScreen: NSScreen {
        override var frame: NSRect { NSRect(x: InterfaceSnapshots.origin.x - 200, y: InterfaceSnapshots.origin.y - 200, width: 2400, height: 1800) }
        override var visibleFrame: NSRect { frame }
    }
    /// `MACPOLY_OFFSCREEN=1` runs the whole app beyond every display, for checks that talk to it over a socket.
    static let isOffScreen = ProcessInfo.processInfo.environment["MACPOLY_OFFSCREEN"] == "1"
    /// A view in a window of its own is cut out of the picture. In points from the lower left of the studio window.
    static var cutout: NSRect?
    /// Photographed instead of the studio window, without anything around it.
    static var subject: NSWindow?
    /// Some pictures arrive late in a Debug build. Waits up to two minutes for them.
    static var isReady: (@MainActor () -> Bool)?
    /// What the app started with. A look that one picture chooses must not tint the next.
    private static let firstLook = BeautifulView.shared.look

    private typealias CaptureWindows = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
    /// An app may read its own windows without the Screen Recording permission. The SDK only offers a
    /// replacement that asks for it, so look the call up at run time in this debug-only tool.
    private static let captureWindows: CaptureWindows? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray")
        .map { unsafeBitCast($0, to: CaptureWindows.self) }

    /// Every window, including panels and sheets, has to stay out of sight and look like the active one.
    static func keepWindowsOffScreen() {
        func exchange(_ original: Selector, _ replacement: Selector) {
            guard let a = class_getInstanceMethod(NSWindow.self, original),
                  let b = class_getInstanceMethod(NSWindow.self, replacement) else { return }
            method_exchangeImplementations(a, b)
        }
        exchange(#selector(NSWindow.constrainFrameRect(_:to:)), #selector(NSWindow.snapshotConstrainFrameRect(_:to:)))
        exchange(#selector(getter: NSWindow.screen), #selector(getter: NSWindow.snapshotScreen))
        exchange(#selector(getter: NSWindow.isKeyWindow), #selector(getter: NSWindow.snapshotIsKey))
        exchange(#selector(getter: NSWindow.isMainWindow), #selector(getter: NSWindow.snapshotIsKey))
    }

    static func start() {
        guard let folder else { return }
        keepWindowsOffScreen()
        Task { @MainActor in
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let only = ProcessInfo.processInfo.environment["MACPOLY_SNAPSHOT_ONLY"]?.split(separator: ",").map(String.init) ?? []
                for picture in InterfacePicture.all where only.isEmpty || only.contains(picture.name) {
                    try await take(picture, in: folder)
                }
            } catch {
                FileHandle.standardError.write(Data("Snapshot failed: \(error)\n".utf8))
                exit(1)
            }
            exit(0)
        }
    }

    private static func take(_ picture: InterfacePicture, in folder: URL) async throws {
        UserPreferences.shared.appearance = picture.appearance
        UserPreferences.shared.resetLayoutToDefaults()
        BeautifulView.shared.look = firstLook
        let document = try picture.scene.map { MacPolyDocument(imported: try $0()) } ?? MacPolyDocument(template: .defaultScene)
        if let example = picture.example {
            let root = ProcessInfo.processInfo.environment["MACPOLY_SNAPSHOT_EXAMPLES"] ?? "Examples"
            try document.read(from: URL(fileURLWithPath: root).appendingPathComponent(example + ".macpoly"),
                              ofType: MacPolyDocument.sceneTypeIdentifier)
            document.displayName = example
        }
        if let stage = picture.stage { document.editorState.setWorkspace(stage) }
        let controller = StudioWindowController(document: document)
        controller.chrome.surfaceTask = picture.surface
        document.addWindowController(controller)
        guard let window = controller.window else { return }
        window.tabbingMode = .disallowed
        let studioOnly = picture.name == "character-studio" && ProcessInfo.processInfo.environment["MACPOLY_SIMULATE_NO_METAL"] == "1"
        window.setFrame(NSRect(origin: origin, size: picture.size), display: !studioOnly)
        if !studioOnly { window.makeKeyAndOrderFront(nil) }
        try await Task.sleep(for: .milliseconds(700))
        (cutout, subject, isReady, usesStandInScreen) = (nil, nil, nil, false)
        GraphicsResetNotice.staged = nil
        try await picture.prepare(controller)
        document.editorState.reevaluateScene()
        try await Task.sleep(for: .milliseconds(picture.settle))
        let limit = ContinuousClock.now + .seconds(120)
        while let isReady, !isReady(), ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(200)) }
        if let isReady { print("READY \(picture.name) \(isReady())"); try await Task.sleep(for: .milliseconds(600)) }
        func canvases(_ view: NSView) -> [ViewportMTKView] {
            ((view as? ViewportMTKView).map { [$0] } ?? []) + view.subviews.flatMap(canvases)
        }
        // Off screen, the window server shows a canvas only after it has presented a few frames.
        for _ in 0..<(studioOnly ? 0 : 4) {
            for canvas in window.contentView.map(canvases) ?? [] { canvas.renderer.requestRedraw() }
            try await Task.sleep(for: .milliseconds(150))
        }
        guard var image = subject.map({ capture(near: $0, alone: true) }) ?? capture(near: window) else { throw CocoaError(.fileWriteUnknown) }
        if let cutout {
            let scale = CGFloat(image.width) / window.frame.width
            image = image.cropping(to: CGRect(x: cutout.minX * scale, y: CGFloat(image.height) - cutout.maxY * scale,
                                              width: cutout.width * scale, height: cutout.height * scale)) ?? image
        }
        let bitmap = NSBitmapImageRep(cgImage: image)
        try bitmap.representation(using: .png, properties: [:])?
            .write(to: folder.appendingPathComponent(picture.name + ".png"))
        print("SNAPSHOT \(picture.name) \(image.width)x\(image.height)")
        usesStandInScreen = false
        for sheet in window.sheets { window.endSheet(sheet) }
        for other in NSApp.windows where other !== window { other.orderOut(nil) }
        window.orderOut(nil)
        document.updateChangeCount(.changeCleared)
        document.close()
    }

    /// The studio window with its sheets and popovers, in front-to-back order.
    /// Lets a check that drives the app from outside press the caption's buttons and take pictures.
    /// It writes `<name>.do` holding an action into `MACPOLY_CHECK_DIR`. The file goes away once that is done.
    static func answerChecks() {
        guard let path = ProcessInfo.processInfo.environment["MACPOLY_CHECK_DIR"] else { return }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        Task { @MainActor in
            while true {
                try? await Task.sleep(for: .milliseconds(100))
                let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
                for file in files where file.pathExtension == "do" {
                    let words = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: " ").map(String.init)
                    let last = LiveAgents.shared.all.last, editor = last?.document?.editorState
                    // The person only reaches the agent in the caption.
                    let agent = editor?.agent ?? last
                    switch words.first {
                    case "pause": agent?.pause()
                    case "takeOver": agent?.takeOver()
                    case "handBack": agent?.handBack()
                    case "together": agent?.buildTogether()
                    case "allowScripts": UserPreferences.shared.agentScripts = words[1] == "on"
                    case "runScript": agent?.answerScript(.once)
                    case "allowScript": agent?.answerScript(.always)
                    case "forgetScripts": LiveAgents.approvals.removeAll()
                    case "declineScript": agent?.answerScript(.no)
                    case "stopScript": agent?.stopScript()
                    case "look":
                        BeautifulView.shared.look = StageLook(rawValue: words[1])
                        editor?.reevaluateScene()
                    case "tool":
                        // The person is in the middle of a drag, or lets go without a change.
                        if words[1] == "on" { _ = editor?.beginVolumePreview(label: "Drag") } else { editor?.cancelVolumePreview() }
                    case "undo": editor?.performUndo()
                    case "sky":
                        // Looks far above everything, as a view left over from another project can.
                        guard let editor else { break }
                        editor.editorCamera.target.y += editor.editorCamera.distance * 6
                        editor.reevaluateScene()
                    case "view":
                        // The camera of the picture beside the one it should have, and the window as it is.
                        guard let agent, let editor, let packet = editor.currentPacket else { break }
                        let drawn = packet.activeCamera.position, wanted = editor.editorCamera.eyePosition
                        let shown = packet.instances.filter { instance in
                            let middle = instance.worldBounds.center, p = packet.activeCamera.viewProjMatrix * SIMD4(middle, 1)
                            return p.w > 0 && abs(p.x) < p.w && abs(p.y) < p.w
                        }.count
                        try? JSONSerialization.data(withJSONObject: ["drawn": [drawn.x, drawn.y, drawn.z], "wanted": [wanted.x, wanted.y, wanted.z],
                            "shown": shown, "all": packet.instances.count, "moving": agent.isGliding] as [String: Any])
                            .write(to: file.deletingPathExtension().appendingPathExtension("json"))
                        if let window = agent.document?.windowControllers.first?.window, let image = capture(near: window, alone: true) {
                            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                                .write(to: file.deletingPathExtension().appendingPathExtension("png"))
                        }
                    case "glide":
                        // How evenly the view follows: the pictures made, and the longest the app was busy.
                        guard let agent, let editor else { break }
                        agent.followWork()
                        var pictures = 0, longest = 0.0, busy = 0.0, seen = editor.currentPacket?.packetIdentity
                        let start = Date.now
                        var last = start
                        while agent.isGliding, start.timeIntervalSinceNow > -15 {
                            try? await Task.sleep(for: .milliseconds(1))
                            let gap = Date.now.timeIntervalSince(last) * 1000
                            last = .now
                            longest = max(longest, gap)
                            if gap > 4 { busy += gap }
                            if editor.currentPacket?.packetIdentity != seen { pictures += 1; seen = editor.currentPacket?.packetIdentity }
                        }
                        try? JSONSerialization.data(withJSONObject: ["pictures": pictures, "longestMs": longest, "busyMs": busy,
                            "seconds": -start.timeIntervalSinceNow, "stopped": !agent.isGliding, "triangles": editor.lastEvaluationStats.visibleTriangleCount,
                            "objects": editor.currentPacket?.instances.count ?? 0] as [String: Any])
                            .write(to: file.deletingPathExtension().appendingPathExtension("json"))
                    case "new":
                        // Command-N, with a name to tell it by.
                        guard let controller = NSDocumentController.shared as? MacPolyDocumentController else { break }
                        controller.newDefaultDocumentAction(nil)
                        controller.documents.last?.displayName = words[1]
                    case "projects":
                        let projects = NSDocumentController.shared.documents.compactMap { $0 as? MacPolyDocument }.map { project in
                            ["name": project.displayName ?? "", "revision": project.editorState.committedSnapshot.revision,
                             "objects": project.editorState.committedSnapshot.objects.values.map(\.name).sorted(),
                             "hasAgent": project.editorState.agent != nil,
                             "agent": project.editorState.agent?.session.name ?? "", "asks": project.editorState.agent?.asksAboutScript == true,
                             "wants": project.editorState.agent?.script?.script.needs.permissions.map(\.rawValue) ?? [],
                             "runsScript": project.editorState.agent?.runsScript == true, "hidesPanels": project.editorState.agent?.isQuiet == true] as [String: Any]
                        }
                        try? JSONSerialization.data(withJSONObject: projects).write(to: file.deletingPathExtension().appendingPathExtension("json"))
                    case "askToClose":
                        // Command-W, which asks about unsaved work.
                        agent?.document?.windowControllers.first?.window?.performClose(nil)
                    case "editAndClose":
                        // An edit in the same moment, like a preview that is applied by closing.
                        if let object = editor?.committedSnapshot.objects.values.first(where: { $0.name == words[1] }) {
                            editor?.commit(.renameObject(objectID: object.id, newName: words[2]))
                        }
                        agent?.document?.windowControllers.first?.window?.performClose(nil)
                    case "nudge":
                        // Any event ends an undo step, such as the pointer moving.
                        if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                          context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(event, atStart: false) }
                    case "redo": editor?.performRedo()
                    case "save":
                        if let project = agent?.document, let url = project.fileURL {
                            project.save(to: url, ofType: MacPolyDocument.sceneTypeIdentifier, for: .saveOperation) { _ in }
                        }
                    case "revert":
                        if let project = agent?.document, let url = project.fileURL { try? project.revert(toContentsOf: url, ofType: MacPolyDocument.sceneTypeIdentifier) }
                    case "edited":
                        // What the window, the closing question and the Edit menu go by.
                        guard let project = agent?.document, let window = project.windowControllers.first?.window else { break }
                        let state = project.editorState
                        try? JSONSerialization.data(withJSONObject: ["project": project.isDocumentEdited, "window": window.isDocumentEdited, "undo": state.undoLabel ?? "",
                            "redo": state.redoLabel ?? "", "system": project.undoManager?.canUndo == true, "shared": window.undoManager === project.undoManager,
                            "names": state.committedSnapshot.objects.values.map(\.name).sorted(),
                            "heights": Dictionary(state.committedSnapshot.objects.values.map { ($0.name, $0.transform.translation.y) }) { a, _ in a }] as [String: Any])
                            .write(to: file.deletingPathExtension().appendingPathExtension("json"))
                    case "type":
                        // Typing in a field undoes by itself and leaves the project alone.
                        guard let project = agent?.document, let window = project.windowControllers.first?.window else { break }
                        let field = NSTextField(string: "Before")
                        window.contentView?.addSubview(field)
                        window.makeFirstResponder(field)
                        let steps = project.undoManager, scene = project.editorState.committedSnapshot.revision
                        (window.firstResponder as? NSTextView)?.insertText("Typed", replacementRange: NSRange(location: 0, length: 6))
                        let typed = field.currentEditor()?.string ?? ""
                        window.firstResponder?.undoManager?.undo()
                        let undone = field.currentEditor()?.string ?? ""
                        window.makeFirstResponder(nil)
                        field.removeFromSuperview()
                        try? JSONSerialization.data(withJSONObject: ["typed": typed, "undone": undone, "steps": steps != nil,
                            "untouched": project.editorState.committedSnapshot.revision == scene] as [String: Any])
                            .write(to: file.deletingPathExtension().appendingPathExtension("json"))
                    case "drag":
                        // Three metres up, by way of many smaller moves.
                        guard let editor, let object = editor.committedSnapshot.objects.values.first(where: { $0.name == words[1] }) else { break }
                        editor.setSelectionDirectly(SelectionState(selectedObjectIDs: [object.id], activeObjectID: object.id))
                        editor.beginModalTransform(.move)
                        for part in 1...12 {
                            editor.updateModalTransformFromDrag(worldDelta: [0, Double(part) / 4, 0], scalarDelta: 0, cursorScreen: nil, viewportSize: CGSize(width: 800, height: 600))
                        }
                        _ = editor.commitModalSession()
                    case "previewAndClose":
                        // Command-W with a move still open, and Apply Preview in the question about it.
                        guard let editor, let object = editor.committedSnapshot.objects.values.first(where: { $0.name == words[1] }) else { break }
                        editor.setSelectionDirectly(SelectionState(selectedObjectIDs: [object.id], activeObjectID: object.id))
                        editor.beginModalTransform(.move)
                        editor.updateModalTransformFromDrag(worldDelta: [0, 3, 0], scalarDelta: 0, cursorScreen: nil, viewportSize: CGSize(width: 800, height: 600))
                        // The question holds up everything but timers.
                        let click = Timer(timeInterval: 0.2, repeats: true) { _ in
                            MainActor.assumeIsolated {
                                func buttons(_ view: NSView) -> [NSButton] { ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(buttons) }
                                guard let button = NSApp.modalWindow?.contentView.map(buttons)?.first(where: { $0.title == "Apply Preview" }) else { return }
                                button.performClick(nil)
                            }
                        }
                        RunLoop.main.add(click, forMode: .common)
                        agent?.document?.windowControllers.first?.window?.performClose(nil)
                        click.invalidate()
                    case "saveAs":
                        // Save in the panel that asks for a place, which nothing off screen can click.
                        if let project = agent?.document {
                            let url = folder.appending(path: words[1])
                            project.save(to: url, ofType: MacPolyDocument.sceneTypeIdentifier, for: .saveAsOperation) { _ in }
                        }
                    case "keepOpen":
                        // Cancel in that question.
                        if let window = agent?.document?.windowControllers.first?.window, let sheet = window.attachedSheet {
                            if let panel = sheet as? NSSavePanel { panel.cancel(nil) } else { window.endSheet(sheet, returnCode: .cancel) }
                            try? Data().write(to: file.deletingPathExtension().appendingPathExtension("asked"))
                        }
                    case "close":
                        agent?.document?.updateChangeCount(.changeCleared)
                        agent?.document?.close()
                    case "rename":
                        // An edit by hand, through the same door as every panel.
                        if let object = editor?.committedSnapshot.objects.values.first(where: { $0.name == words[1] }) {
                            editor?.commit(.renameObject(objectID: object.id, newName: words[2]))
                        }
                    case "renameFirst":
                        if let object = editor?.committedSnapshot.objects.values.first { editor?.commit(.renameObject(objectID: object.id, newName: words[1])) }
                    case "panel":
                        // The same edit through the door that the library, text and script windows use.
                        if let object = editor?.committedSnapshot.objects.values.first(where: { $0.name == words[1] }) {
                            _ = try? editor?.executeCommand(.renameObject(objectID: object.id, newName: words[2]))
                        }
                    case "settings":
                        let page = AgentSettingsView(preferences: .shared, bridge: .shared, home: folder)
                        let window = NSWindow(contentViewController: NSHostingController(rootView: page.frame(width: 620, height: 760)))
                        window.setFrameOrigin(origin)
                        window.orderFrontRegardless()
                        try? await Task.sleep(for: .milliseconds(800))
                        if let image = capture(near: window, alone: true) {
                            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                                .write(to: file.deletingPathExtension().appendingPathExtension("png"))
                        }
                        window.orderOut(nil)
                    case "picture":
                        if let window = agent?.document?.windowControllers.first?.window {
                            window.setFrame(NSRect(origin: origin, size: NSSize(width: 1440, height: 900)), display: true)
                            try? await Task.sleep(for: .milliseconds(1500))
                            for _ in 0..<4 {
                                editor?.onRequestViewportRedraw?()
                                try? await Task.sleep(for: .milliseconds(150))
                            }
                            // Only a window in front is one the person sees.
                            let front = NSApp.orderedWindows.first { $0.windowController is StudioWindowController }
                            if front === window, let image = capture(near: window, alone: true) {
                                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                                    .write(to: file.deletingPathExtension().appendingPathExtension("png"))
                            }
                        }
                    default: break
                    }
                    try? FileManager.default.removeItem(at: file)
                }
            }
        }
    }

    /// Saves one window as it looks now, for a check that runs in a window of its own.
    @discardableResult
    static func save(_ window: NSWindow, as name: String, inspectorWidth: CGFloat? = nil,
                     acceptPanel: (Data) -> Bool = { _ in true }) throws -> Bool {
        guard let folder else { return false }
        guard let image = capture(near: window, alone: true) else {
            if inspectorWidth != nil { return false }
            throw CocoaError(.fileWriteUnknown)
        }
        var panelData: Data?
        if let inspectorWidth {
            guard let content = window.contentView else { return false }
            let scale = CGFloat(image.width) / window.frame.width
            let top = window.frame.height - content.bounds.height + 59
            let rect = CGRect(x: (window.frame.width - inspectorWidth) * scale, y: top * scale,
                              width: inspectorWidth * scale, height: (content.bounds.height - 96) * scale)
            guard let panel = image.cropping(to: rect.integral),
                  let png = NSBitmapImageRep(cgImage: panel).representation(using: .png, properties: [:]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            // A rejected frame must leave neither half of the pair on disk.
            guard acceptPanel(png) else { return false }
            panelData = png
        }
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try data.write(to: folder.appendingPathComponent(name + ".png"), options: .atomic)
        try panelData?.write(to: folder.appendingPathComponent(name + "-panel.png"), options: .atomic)
        print("SNAPSHOT \(name) \(image.width)x\(image.height)")
        return true
    }

    private static func capture(near window: NSWindow, alone: Bool = false) -> CGImage? {
        guard let captureWindows else { return nil }
        let windows = NSApp.orderedWindows.filter { $0.isVisible && $0 !== window } + NSApp.windows.filter {
            $0.isVisible && $0 !== window && !NSApp.orderedWindows.contains($0)
        }
        let numbers = ((alone ? [] : windows) + [window]).filter { $0.windowNumber > 0 }.map { UnsafeRawPointer(bitPattern: $0.windowNumber) }
        guard let list = numbers.withUnsafeBufferPointer({ buffer in
            CFArrayCreate(nil, UnsafeMutablePointer(mutating: buffer.baseAddress), buffer.count, nil)
        }) else { return nil }
        // Ignore the shadows, keep full resolution.
        return captureWindows(.null, list, 1 | 8)?.takeRetainedValue()
    }
}

private extension NSWindow {
    @objc func snapshotConstrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect {
        guard frame.minX > -10_000 else { return frame }
        return NSRect(origin: InterfaceSnapshots.origin, size: frame.size)
    }
    // After the exchange, this name calls AppKit's own getter.
    /// Only the studio window gets the stand-in. AppKit's own windows, such as the one of the text cursor, stop the app with it.
    @objc var snapshotScreen: NSScreen? {
        windowController is StudioWindowController ? InterfaceSnapshots.standInScreen ?? snapshotScreen : snapshotScreen
    }
    @objc var snapshotIsKey: Bool { true }
}

/// One state of the interface worth looking at.
@MainActor
struct InterfacePicture {
    let name: String
    var example: String?
    /// Shown instead of an example or the default scene.
    var scene: (@MainActor () throws -> DocumentSnapshot)?
    var size = NSSize(width: 1728, height: 1080)
    var appearance: StudioAppearance = .dark
    var settle = 900
    /// A canvas that is replaced while the window is off screen never shows its frames, so open in the right stage.
    var stage: WorkspaceKind?
    var surface = SurfaceTask.materials
    let prepare: @MainActor (StudioWindowController) async throws -> Void

    init(_ name: String, example: String? = nil, size: NSSize = NSSize(width: 1728, height: 1080),
         appearance: StudioAppearance = .dark, settle: Int = 900, stage: WorkspaceKind? = nil, surface: SurfaceTask = .materials,
         prepare: @escaping @MainActor (StudioWindowController) async throws -> Void = { _ in }) {
        self.name = name
        self.example = example
        self.size = size
        self.appearance = appearance
        self.settle = settle
        self.stage = stage
        self.surface = surface
        self.prepare = prepare
    }

    private static func editor(_ controller: StudioWindowController) -> DocumentEditorState { controller.macPolyDocument.editorState }

    /// A panel in a window of its own. A real popover needs a visible anchor, which nothing off screen has.
    static func panel(_ panel: StudioPanel, name: String? = nil, page: AssetLibraryView.LibraryTab? = nil, light: Bool = false, settle: Int = 6000,
                      prepare: @escaping @MainActor (DocumentEditorState) throws -> Void = { _ in }) -> InterfacePicture {
        InterfacePicture(name ?? "panel-\(panel.rawValue)" + (page.map { "-\($0)" } ?? "") + (light && panel == .meshTools ? "-light" : ""), size: NSSize(width: 1024, height: 740),
                         appearance: light ? .light : .dark, settle: settle) { controller in
            let state = editor(controller)
            try prepare(state)
            let chrome = StudioChrome(editor: state)
            if let page { chrome.libraryPage = page }
            let host = NSHostingController(rootView: StudioPanelContent(panel: panel, editor: state, chrome: chrome)
                .background(state.preferences.appearance.palette(scheme: light ? .light : .dark).sidebar))
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.borderless]
            window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            let size = host.sizeThatFits(in: NSSize(width: 1000, height: 700))
            window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 30, y: InterfaceSnapshots.origin.y + 20,
                                   width: size.width, height: min(700, size.height)), display: true)
            window.isReleasedWhenClosed = false
            window.orderFront(nil)
        }
    }

    /// Replaces the default cube with `mesh` and leaves it selected.
    private static func replaceCube(_ state: DocumentEditorState, name: String, with mesh: MeshHandle) -> ObjectID {
        let meshes = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
        let data = MeshObjectData(meshID: mesh.meshID, materialSlots: [state.snapshot.materials.keys.sorted().first])
        let object = SceneObject(name: name, collectionID: state.snapshot.rootCollectionID, kind: .mesh(data))
        _ = state.commit(.batch(commands: [.deleteObjects(objectIDs: meshes, keepChildren: false), .addObject(object: object, mesh: mesh),
                                           .selectObjects(ids: [object.id])], label: "Set Up Picture"))
        return object.id
    }

    /// A chain made from one pair of links, repeated along a curve.
    private static func chain(_ state: DocumentEditorState) throws {
        let link = try MeshHandle.torus(majorRadius: 0.3, minorRadius: 0.07).applyTransform(Transform(scale: [1.4, 1, 1]).matrix).get().mesh
        let turn = Transform(translation: [0.74, 0, 0], rotation: Quatd(axis: [1, 0, 0], angleRadians: .pi / 2)).matrix
        let pair = try link.join(secondary: link, secondaryToPrimary: turn).get().mesh
        let host = replaceCube(state, name: "Chain", with: pair)
        let points: [SIMD3<Double>] = [[-4, 2.4, 0], [-1.8, 0.4, 1], [1.2, 0.9, -1], [3.8, 3, 0]]
        let curve = CurveSource(points: points.map { CurvePoint($0) }, basis: .nurbs, bevelRadius: 0.01, profileSides: 6)
        let path = SceneObject(name: "Chain Path", collectionID: state.snapshot.rootCollectionID, renderVisible: false,
                               kind: .mesh(.init(meshID: MeshID(), materialSlots: [nil])))
        let array = ModifierSpec(kind: .surface(.curveArray(.init(target: path.id, spacing: .fit, gap: -0.29))))
        _ = state.commit(.batch(commands: [.addGeometry(object: path, source: .curve(curve)), .addModifier(objectID: host, modifier: array),
                                           .selectObjects(ids: [host])], label: "Set Up Picture"))
        state.frameVisibleScene()
    }

    /// The Wear and Dirt section in a window of its own, tall enough for all of it.
    private static func wear(_ name: String, light: Bool = false,
                             _ prepare: @escaping @MainActor (DocumentEditorState) async throws -> Void = { _ in }) -> InterfacePicture {
        InterfacePicture("wear-\(name)", size: NSSize(width: 1024, height: 900), appearance: light ? .light : .dark, settle: 9000) { controller in
            let state = editor(controller)
            selectShape(state)
            UserPreferences.shared.defaults.set(true, forKey: "macpoly.section.open.macpoly.materials.wear")
            try await prepare(state)
            let host = NSHostingController(rootView: ScrollView { WearSection(editor: state) { _ in }.font(.system(size: 12)).padding(10) }
                .frame(width: 330, height: 860)
                .background(state.preferences.appearance.palette(scheme: light ? .light : .dark).sidebar))
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.borderless]
            window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 30, y: InterfaceSnapshots.origin.y + 20, width: 330, height: 860), display: true)
            window.isReleasedWhenClosed = false
            window.orderFront(nil)
        }
    }

    /// The Anime Look section, first as it opens and then with every group showing.
    private static func animeLook(_ name: String, _ preset: AnimeLook.Preset, open: Set<String> = ["Shadow"], light: Bool = false, height: CGFloat = 420) -> InterfacePicture {
        InterfacePicture("anime-look-\(name)", size: NSSize(width: 1024, height: 1300), appearance: light ? .light : .dark, settle: 3000) { controller in
            let state = editor(controller)
            var material = MaterialResource(name: preset.title, baseColorFactor: [0.4, 0.2, 0.1, 1])
            material.anime = AnimeLook(preset)
            UserPreferences.shared.defaults.set(true, forKey: "macpoly.section.open.Anime Look")
            let colors = state.preferences.appearance.palette(scheme: light ? .light : .dark)
            let host = NSHostingController(rootView: ScrollView { AnimeLookSection(material: material, drawFigure: {}, change: { _ in }, open: open).font(.system(size: 12)).padding(10) }
                .frame(width: 330, height: height)
                .background(colors.sidebar).environment(\.studioColors, colors).tint(colors.accent))
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.borderless]
            window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 30, y: InterfaceSnapshots.origin.y + 20, width: 330, height: height), display: true)
            window.isReleasedWhenClosed = false
            window.orderFront(nil)
        }
    }

    /// The Real Size section for a material that came with MacPoly, first over the whole shape and then with every setting showing.
    private static func realSize(_ name: String, light: Bool = false, bends: Bool = false) -> InterfacePicture {
        InterfacePicture("real-size-\(name)", size: NSSize(width: 1024, height: 700), appearance: light ? .light : .dark, settle: 3000) { controller in
            let state = editor(controller)
            guard let wood = RealMaterial.all.first(where: { $0.family == "Wood" }) else { return }
            var material = try wood.make(pixels: 256).material
            if bends { material.realSize?.unwrapped = 1 }
            UserPreferences.shared.defaults.set(true, forKey: "macpoly.section.open.Real Size")
            let colors = state.preferences.appearance.palette(scheme: light ? .light : .dark)
            let host = NSHostingController(rootView: ScrollView { RealSizeSection(material: material) { _ in }.font(.system(size: 12)).padding(10) }
                .frame(width: 330, height: 340)
                .background(colors.sidebar).environment(\.studioColors, colors).tint(colors.accent))
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.borderless]
            window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 30, y: InterfaceSnapshots.origin.y + 20, width: 330, height: 340), display: true)
            window.isReleasedWhenClosed = false
            window.orderFront(nil)
        }
    }

    private static func addWear(_ state: DocumentEditorState) async throws {
        guard let id = state.selection.activeObjectID else { return }
        state.wear.bake([id], recipe: SurfaceWearPreset.paintedMetal.recipe(size: 2, resolution: 512), unwrap: true, in: state)
        while state.wear.isRunning { try await Task.sleep(for: .milliseconds(50)) }
    }

    private static func outdateWear(_ state: DocumentEditorState) async throws {
        try await addWear(state)
        guard let id = state.activeMeshObjectData?.meshID, let mesh = state.snapshot.meshes[id] else { return }
        let wider = mesh.vertices.map { SIMD3($0.position.x * 1.2, $0.position.y, $0.position.z) }
        _ = state.commit(.replaceMesh(meshID: id, newMesh: try mesh.rebuildingWithPositions(wider).get(), label: "Stretch"))
    }

    /// Starts late enough to be caught in the act.
    private static func startWear(_ state: DocumentEditorState) async throws {
        guard let id = state.selection.activeObjectID else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(8))
            state.wear.bake([id], recipe: SurfaceWearPreset.wood.recipe(size: 2, resolution: 4096), unwrap: true, in: state)
        }
    }

    /// The Shared Textures section beside ten props, each with a material of its own.
    private static func textureSet(_ name: String, _ mode: TextureSetSection.Mode, light: Bool = false,
                                   _ prepare: @escaping @MainActor (DocumentEditorState) async throws -> Void = { _ in }) -> InterfacePicture {
        InterfacePicture("texture-set-\(name)", size: NSSize(width: 1024, height: 700), appearance: light ? .light : .dark, settle: 9000) { controller in
            let state = editor(controller)
            try props(state)
            UserPreferences.shared.defaults.set(true, forKey: "macpoly.section.open.macpoly.materials.textureSet")
            try await prepare(state)
            if mode == .detail {
                for (i, id) in state.snapshot.objectOrder.filter({ state.snapshot.objects[$0]?.kind.meshData != nil }).prefix(6).enumerated() {
                    _ = state.commit(.renameObject(objectID: id, newName: ["Barrel", "Crate", "Lantern"][i / 2] + (i % 2 == 0 ? "_high" : "_low")))
                }
            }
            let colors = state.preferences.appearance.palette(scheme: light ? .light : .dark)
            let host = NSHostingController(rootView: ScrollView { TextureSetSection(editor: state, showMaterial: { _ in }, mode: mode).font(.system(size: 12)).padding(10) }
                .frame(width: 330, height: 560)
                .background(colors.sidebar).environment(\.studioColors, colors).tint(colors.accent))
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.borderless]
            window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 30, y: InterfaceSnapshots.origin.y + 20, width: 330, height: 560), display: true)
            window.isReleasedWhenClosed = false
            window.orderFront(nil)
        }
    }

    /// The Baked Light section beside the props, before and after baking.
    private static func lightBake(_ name: String, baked: Bool, points: Bool = false, light: Bool = false) -> InterfacePicture {
        InterfacePicture("light-bake-\(name)", size: NSSize(width: 1024, height: 700), appearance: light ? .light : .dark, settle: 9000) { controller in
            let state = editor(controller)
            try props(state)
            UserPreferences.shared.defaults.set(true, forKey: "macpoly.section.open.macpoly.materials.lightBake")
            let ids = state.selection.selectedObjectIDs
            // A ground catches the shadows.
            let ground = SceneObject(name: "Ground", collectionID: state.snapshot.rootCollectionID, transform: Transform(translation: [0, -0.05, 0]),
                                     kind: .mesh(.init(meshID: MeshID(), materialSlots: [nil])))
            guard let meshID = ground.kind.meshData?.meshID else { return }
            _ = state.commit(.addObject(object: ground, mesh: .cube(id: meshID, size: [9, 0.1, 7])))
            state.updateSelection { $0.selectedObjectIDs = ids + [ground.id]; $0.activeObjectID = ground.id }
            if baked {
                state.lightBakes.bake(ids + [ground.id], settings: LightBakeSettings(size: 256, samples: 16), intoPoints: points, in: state)
                for _ in 0..<1200 where state.lightBakes.isRunning { try await Task.sleep(for: .milliseconds(100)) }
                try expect((points ? state.lightBakes.pointResult != nil : state.lightBakes.result != nil) && state.showsBakedLight, "The light was not baked.")
            } else { state.shadingMode = .sceneLit }
            let colors = state.preferences.appearance.palette(scheme: light ? .light : .dark)
            let host = NSHostingController(rootView: ScrollView { LightBakeSection(editor: state).font(.system(size: 12)).padding(10) }
                .frame(width: 330, height: 420)
                .background(colors.sidebar).environment(\.studioColors, colors).tint(colors.accent))
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.borderless]
            window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 30, y: InterfaceSnapshots.origin.y + 20, width: 330, height: 420), display: true)
            window.isReleasedWhenClosed = false
            window.orderFront(nil)
        }
    }

    /// The props on a ground with many points, under the lamps or as a game shows them. Nothing covers the view.
    private static func lightCompared(_ name: String, points: Bool? = nil) -> InterfacePicture {
        InterfacePicture("light-bake-compare-\(name)", size: NSSize(width: 1440, height: 960), settle: 6000) { controller in
            let state = editor(controller)
            try props(state)
            let ids = state.selection.selectedObjectIDs, mesh = try MeshHandle.cube(size: [9, 0.1, 7]).subdivideFaces(faceIDs: nil, cuts: 40).get()
            let white = MaterialResource(name: "Paper", baseColorFactor: [0.7, 0.7, 0.68, 1], roughnessFactor: 1)
            let ground = SceneObject(name: "Ground", collectionID: state.snapshot.rootCollectionID, transform: Transform(translation: [0, -0.05, 0]),
                                     kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [white.id])))
            _ = state.commit(.batch(commands: [.createMaterial(material: white), .addObject(object: ground, mesh: mesh)], label: "Ground"))
            state.shadingMode = .sceneLit
            if let points {
                state.lightBakes.bake(ids + [ground.id], settings: LightBakeSettings(size: 1024, samples: 64), intoPoints: points, in: state)
                for _ in 0..<6000 where state.lightBakes.isRunning { try await Task.sleep(for: .milliseconds(100)) }
                try expect((points ? state.lightBakes.pointResult != nil : state.lightBakes.result != nil) && state.showsBakedLight, "The light was not baked.")
            }
            state.overlayOptions = .none
            state.updateSelection { $0.selectedObjectIDs = []; $0.activeObjectID = nil }
        }
    }

    /// The Vase Studio through its camera, with its lamps or as a game shows it. Baking takes minutes in a debug build,
    /// so `MACPOLY_SNAPSHOT_EXAMPLES` has to name a folder with a copy whose light `macpoly automate` has baked.
    private static func vase(_ name: String, game: Bool) -> InterfacePicture {
        InterfacePicture("light-bake-vase-\(name)", example: "SculptedVaseStudio", size: NSSize(width: 1440, height: 960), settle: 6000) { controller in
            let state = editor(controller)
            try expect(state.snapshot.materials.values.contains { $0.bakedLight != nil }, "This copy has no baked light.")
            state.shadingMode = .sceneLit
            state.overlayOptions = .none
            state.showBakedLight(game)
            state.updateSelection { $0.selectedObjectIDs = []; $0.activeObjectID = nil }
        }
    }

    /// Ten small shapes with drawn textures, all selected.
    private static func props(_ state: DocumentEditorState) throws {
        var commands: [DocumentCommand] = [.deleteObjects(objectIDs: state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }, keepChildren: true)]
        var ids = [ObjectID]()
        let shapes: [MeshHandle] = [.cube(size: [1, 1, 1]), .cylinder(radius: 0.5, height: 1), .torus(majorRadius: 0.4, minorRadius: 0.17), .cone(radiusBottom: 0.55, height: 1.1)]
        for i in 0..<10 {
            var pixels = Data(capacity: 128 * 128 * 4)
            let hue = Double(i) / 10 * 2 * .pi
            let color = SIMD3(0.55 + 0.4 * cos(hue), 0.55 + 0.4 * cos(hue - 2.1), 0.55 + 0.4 * cos(hue + 2.1))
            for y in 0..<128 { for x in 0..<128 {
                let on = switch i % 4 {
                case 0: (x / 16 + y / 16) % 2 == 0
                case 1: (y + x) % 32 < 14
                case 2: (x % 32 - 16) * (x % 32 - 16) + (y % 32 - 16) * (y % 32 - 16) < 90
                default: y % 24 < 10
                }
                let c = on ? color : color * 0.25 + 0.6
                for v in [c.x, c.y, c.z] { pixels.append(UInt8(max(0, min(1, v)) * 255)) }
                pixels.append(255)
            } }
            let image = PolyCore.ImageResource(name: "Prop \(i + 1).png", format: .png, width: 128, height: 128,
                                               encodedBytes: try MeshHandle.encodeRGBA8ToPNG(rgba8: pixels, width: 128, height: 128).get())
            var material = MaterialResource(name: "Prop \(i + 1)", metallicFactor: i % 5 == 0 ? 0.8 : 0, roughnessFactor: 0.25 + Double(i) * 0.07)
            material.baseColorTexture = TextureBinding(imageID: image.id)
            let mesh = try shapes[i % 4].uvSmartUnwrap().get().mesh
            let own = try mesh.applyTransform(Transform(scale: SIMD3(repeating: 0.85 + Double(i % 3) * 0.1)).matrix).get().mesh
            var object = SceneObject(name: "Prop \(i + 1)", collectionID: state.snapshot.rootCollectionID, kind: .mesh(.init(meshID: own.meshID, materialSlots: [material.id])))
            object.transform = Transform(translation: [Double(i % 5) * 1.5 - 3, 0.6, Double(i / 5) * 1.7 - 0.8], rotation: Quatd(axis: [0, 1, 0], angleRadians: Double(i) * 0.5))
            commands += [.addImage(image: image), .createMaterial(material: material), .addObject(object: object, mesh: own)]
            ids.append(object.id)
        }
        _ = state.commit(.batch(commands: commands + [.selectObjects(ids: ids)], label: "Set Up Picture"))
        state.shadingMode = .materialPreview
        state.frameVisibleScene()
    }

    /// Eight shapes with surface patterns, some of them stretched. Nothing is selected, so no outline covers them.
    private static func patternProps(_ state: DocumentEditorState, combined: Bool) async throws {
        var commands: [DocumentCommand] = [.deleteObjects(objectIDs: state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }, keepChildren: true)]
        var ids = [ObjectID]()
        let shapes: [MeshHandle] = [.cube(size: [1, 1, 1]), .cylinder(radius: 0.5, height: 1), .torus(majorRadius: 0.4, minorRadius: 0.17), .cone(radiusBottom: 0.55, height: 1.1)]
        let looks: [(ProceduralSurfacePattern, SIMD4<Double>, Double)] = [
            (.woodGrain, [0.55, 0.33, 0.16, 1], 0), (.brick, [0.6, 0.25, 0.18, 1], 0), (.marble, [0.85, 0.84, 0.8, 1], 0), (.obsidianLava, [0.3, 0.28, 0.27, 1], 0),
            (.cobblestone, [0.45, 0.45, 0.48, 1], 0), (.hammeredMetal, [0.8, 0.6, 0.35, 1], 1), (.patinaCopper, [0.7, 0.4, 0.25, 1], 0.7), (.quiltedLeather, [0.4, 0.16, 0.12, 1], 0)]
        for (i, look) in looks.enumerated() {
            var material = MaterialResource(name: look.0.displayName, baseColorFactor: look.1, metallicFactor: look.2, roughnessFactor: 0.55)
            material.surfacePattern = look.0
            material.patternScale = 1.5
            let mesh = try shapes[i % 4].uvSmartUnwrap().get().mesh
            var object = SceneObject(name: "Prop \(i + 1)", collectionID: state.snapshot.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
            object.transform = Transform(translation: [Double(i % 4) * 1.5 - 2.25, 0.6, Double(i / 4) * 1.7 - 0.8], rotation: Quatd(axis: [0, 1, 0], angleRadians: Double(i) * 0.5),
                                         scale: i % 3 == 1 ? [1.2, 0.8, 1] : [1, 1, 1])
            commands += [.createMaterial(material: material), .addObject(object: object, mesh: mesh)]
            ids.append(object.id)
        }
        _ = state.commit(.batch(commands: commands + [.selectObjects(ids: ids)], label: "Set Up Picture"))
        state.shadingMode = .materialPreview
        state.frameSelection()
        if combined {
            var settings = TextureSetSettings()
            settings.size = 4096
            state.textureSets.run(.combine(ids, settings), in: state)
            while state.textureSets.isRunning { try await Task.sleep(for: .milliseconds(50)) }
            try expect(Set(ids.compactMap { state.snapshot.objects[$0]?.kind.meshData?.materialSlots.first }).count == 1, "The props do not share a material.")
        }
        state.updateSelection { $0.selectedObjectIDs = []; $0.activeObjectID = nil }
    }

    /// Two copies of a selected prop that are not selected.
    private static func leaveOutCopies(_ state: DocumentEditorState) async throws {
        guard let id = state.selection.selectedObjectIDs.first else { return }
        let chosen = state.selection
        for i in 0..<2 {
            guard var copy = state.snapshot.objects[id] else { return }
            copy = SceneObject(name: "Prop 1 Copy \(i + 1)", collectionID: copy.collectionID, kind: copy.kind)
            copy.transform = Transform(translation: [Double(i) * 1.5 - 3, 0.6, 3])
            _ = state.commit(.addObject(object: copy, mesh: nil))
        }
        state.updateSelection { $0 = chosen }
    }

    private static func mixCoats(_ state: DocumentEditorState) async throws { try await mixCoats(state, combined: false) }

    /// Clear coat and glass among the props, with a locked one, or combined into several sets.
    private static func mixCoats(_ state: DocumentEditorState, combined: Bool) async throws {
        let ids = state.selection.selectedObjectIDs
        for (i, name) in [(1, "Bronze Bowl"), (4, "Lacquered Vase"), (6, "Glass Bottle"), (8, "Locked Stand")] {
            guard let slot = state.snapshot.objects[ids[i]]?.kind.meshData?.materialSlots.first ?? nil, var material = state.snapshot.materials[slot] else { return }
            if i == 6 { material.alphaMode = .blend; material.transmissionFactor = 0.9 } else if i != 8 { material.clearcoatFactor = i == 1 ? 0.4 : 1 }
            _ = state.commit(.updateMaterial(material: material))
            _ = state.commit(.renameObject(objectID: ids[i], newName: name))
            if i == 8, !combined { _ = state.commit(.setLocked(objectIDs: [ids[i]], locked: true)) }
        }
        state.updateSelection { $0.selectedObjectIDs = ids; $0.activeObjectID = ids.last }
        guard combined else { return }
        state.textureSets.run(.combine(ids, TextureSetSettings()), in: state)
        for _ in 0..<600 where state.textureSets.isRunning { try await Task.sleep(for: .milliseconds(100)) }
        try expect((state.textureSets.result?.sets.count ?? 0) > 1, "There is only one set.")
    }

    /// The props lie side by side, and only two of them belong together.
    private static func moveDetailAside(_ state: DocumentEditorState) async throws {
        state.updateSelection { $0.selectedObjectIDs = Array($0.selectedObjectIDs.prefix(2)); $0.activeObjectID = $0.selectedObjectIDs.last }
    }

    /// A light model whose front and back share one place in the UV map, right after a bake.
    private static func bakeFolded(_ state: DocumentEditorState) async throws {
        try await moveDetailAside(state)
        let ids = state.selection.selectedObjectIDs
        guard ids.count == 2, let data = state.snapshot.objects[ids[1]]?.kind.meshData, let mesh = state.snapshot.meshes[data.meshID] else { return }
        _ = state.commit(.replaceMesh(meshID: data.meshID, newMesh: try mesh.uvProjectPlanar(faceIDs: nil, axis: .z, scale: 0.4).get().mesh, label: "Set Up Picture"))
        if let place = state.snapshot.objects[ids[0]]?.transform { _ = state.commit(.setTransform(objectID: ids[1], transform: place)) }
        _ = state.commit(.renameObject(objectID: ids[1], newName: "Barrel_low"))
        var settings = DetailBakeSettings()
        settings.size = 256
        settings.distance = 10
        state.textureSets.run(.bake([DetailPair(low: ids[1], high: [ids[0]])], settings), in: state)
        while state.textureSets.isRunning { try await Task.sleep(for: .milliseconds(50)) }
        try expect(state.textureSets.result?.overlapping == [ids[1]], "The bake does not name the folded model.")
    }

    /// The light model grew after its textures were drawn.
    private static func changeAfterBake(_ state: DocumentEditorState) async throws {
        try await bakeFolded(state)
        guard let low = state.textureSets.result?.objectIDs.first, let data = state.snapshot.objects[low]?.kind.meshData, let mesh = state.snapshot.meshes[data.meshID] else { return }
        _ = state.commit(.replaceMesh(meshID: data.meshID, newMesh: try mesh.applyTransform(Transform(scale: [1.1, 1.2, 1.1]).matrix).get().mesh, label: "Set Up Picture"))
        try expect(OldBake.find([low], in: state.snapshot).count == 1, "The bake is not out of date.")
    }

    /// A red cube that is not metal, baked onto a copy of itself. It has to look the same afterwards, though its Metal slider is at 100%.
    private static func redCube(_ state: DocumentEditorState, baked: Bool) async throws {
        var commands: [DocumentCommand] = [.deleteObjects(objectIDs: state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }, keepChildren: true)]
        let red = MaterialResource(name: "Red Paint", baseColorFactor: [0.7, 0.05, 0.04, 1], metallicFactor: 0, roughnessFactor: 0.35)
        commands.append(.createMaterial(material: red))
        var ids = [ObjectID]()
        for name in ["Cube_high", "Cube_low"] {
            let mesh = try MeshHandle.cube(size: [1, 1, 1]).uvSmartUnwrap().get().mesh
            let object = SceneObject(name: name, collectionID: state.snapshot.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [red.id])))
            commands.append(.addObject(object: object, mesh: mesh))
            ids.append(object.id)
        }
        _ = state.commit(.batch(commands: commands + [.selectObjects(ids: ids)], label: "Set Up Picture"))
        state.shadingMode = .materialPreview
        state.frameSelection()
        if baked {
            // Without events in between, the window's undo manager would take both steps back at once.
            state.undoManager = nil
            state.textureSets.run(.bake([DetailPair(low: ids[1], high: [ids[0]])], DetailBakeSettings()), in: state)
            while state.textureSets.isRunning { try await Task.sleep(for: .milliseconds(50)) }
            func isBaked() -> Bool { state.snapshot.objects[ids[1]]?.kind.meshData?.materialSlots.first != red.id }
            try expect(isBaked() && state.statusBannerMessage != nil, "The bake did not say that it is done.")
            state.performUndo()
            try expect(!isBaked() && state.statusBannerMessage == nil, "The message stays after an undo.")
            state.performRedo()
            try expect(isBaked() && state.statusBannerMessage == nil, "The message is wrong after a redo.")
        }
        _ = state.commit(.deleteObjects(objectIDs: [ids[0]], keepChildren: true))
        state.updateSelection { $0.selectedObjectIDs = [ids[1]]; $0.activeObjectID = ids[1] }
    }

    private static func combineProps(_ state: DocumentEditorState) async throws {
        state.textureSets.run(.combine(state.selection.selectedObjectIDs, TextureSetSettings()), in: state)
        while state.textureSets.isRunning { try await Task.sleep(for: .milliseconds(50)) }
    }

    private static func openWear(_ controller: StudioWindowController) async throws {
        let state = editor(controller), defaults = UserPreferences.shared.defaults
        defaults.set(true, forKey: "macpoly.section.open.macpoly.materials.wear")
        for closed in ["Color and Finish", "Ready-Made Looks"] { defaults.set(false, forKey: "macpoly.section.open.\(closed)") }
        selectShape(state)
        try await addWear(state)
    }

    private static func selectShape(_ state: DocumentEditorState) {
        guard let shape = state.snapshot.objectOrder.first(where: { state.snapshot.objects[$0]?.kind.meshData != nil }) else { return }
        state.updateSelection { $0.selectedObjectIDs = [shape]; $0.activeObjectID = shape }
    }

    /// Small files made by other apps. Run from the project folder.
    private static func sample(_ path: String) -> URL { URL(fileURLWithPath: "Fixtures/Parity").appendingPathComponent(path) }

    /// A cut in progress: three clicks across the default cube and a line to the pointer.
    private static func knife(_ name: String, appearance: StudioAppearance = .dark) -> InterfacePicture {
        InterfacePicture(name, size: NSSize(width: 1280, height: 800), appearance: appearance) { controller in
            let state = editor(controller)
            if let cube = state.snapshot.objects.values.first(where: { $0.kind.meshData != nil })?.id {
                state.updateSelection { $0.selectedObjectIDs = [cube]; $0.activeObjectID = cube }
            }
            state.frameSelection()
            state.setInteractionMode(.edit)
            state.executeCommand(id: "model.knifePath")
            try await Task.sleep(for: .milliseconds(700))
            guard let camera = state.currentPacket?.activeCamera else { return }
            let size = state.viewportSizePoints
            let lens = QuadDrawTool.Lens(viewProjection: camera.viewProjMatrix, size: SIMD2(Double(size.width), Double(size.height)))
            let middle = NSPoint(x: size.width / 2, y: size.height / 2)
            for (x, y) in [(-70.0, 30.0), (-20, 10), (40, 50)] {
                _ = state.knife.press(NSPoint(x: middle.x + x, y: middle.y + y), view: lens, editor: state)
            }
            _ = state.knife.hover(NSPoint(x: middle.x + 60, y: middle.y - 30), view: lens, editor: state)
        }
    }

    private struct Unexpected: Error { let what: String }
    private static func expect(_ ok: Bool, _ what: String) throws { if !ok { throw Unexpected(what: what) } }

    /// A dense ball that was sculpted, painted and masked through the same calls as the pointer makes.
    private static func sculpt(_ name: String, open: [String], appearance: StudioAppearance = .dark, shading: ShadingMode = .solid,
                               _ more: @escaping @MainActor (DocumentEditorState, QuadDrawTool.Lens) async throws -> Void = { _, _ in }) -> InterfacePicture {
        InterfacePicture("sculpt-" + name, size: NSSize(width: 1500, height: 1080), appearance: appearance, stage: .sculpt) { controller in
            let state = editor(controller), defaults = UserPreferences.shared.defaults
            for section in ["Brush Settings", "macpoly.sculpt.detail", "Mirror and Repeat", "macpoly.sculpt.faceSets", "Protect Areas",
                            "macpoly.sculpt.stamp", "macpoly.sculpt.trim"] {
                defaults.set(open.contains(section), forKey: "macpoly.section.open.\(section)")
            }
            let ball = try MeshHandle.uvSphere(radius: 1, segments: 160, rings: 100).commitTriangulate().get().mesh
            _ = replaceCube(state, name: "Head", with: ball)
            state.setInteractionMode(.sculpt)
            state.shadingMode = shading
            state.frameSelection()
            try await Task.sleep(for: .milliseconds(500))
            guard let camera = state.currentPacket?.activeCamera else { return }
            let toward = simd_normalize(camera.position), right = simd_normalize(simd_cross(camera.up, toward)), up = simd_cross(toward, right)
            func at(_ x: Double, _ y: Double) -> SIMD3<Double> { simd_normalize(toward + right * x + up * y) }
            @MainActor func stroke(_ points: [SIMD3<Double>]) throws {
                let before = state.snapshot.revision
                state.beginSculptStroke(worldPoint: points[0], worldNormal: points[0], pressure: 1)
                for p in points.dropFirst() { state.continueSculptStroke(worldPoint: p, worldNormal: simd_normalize(p), pressure: 1) }
                state.endSculptStroke()
                try expect(state.snapshot.revision == before + 1, "stroke: \(state.statusBannerMessage ?? "")")
            }
            state.sculptSettings.brush = .faceSet
            state.sculptSettings.radiusMeters = 0.35
            try stroke([at(-0.5, 0.5), at(-0.3, 0.6)])
            try stroke([at(0.6, 0.35), at(0.6, -0.1)])
            try expect(state.sculptTool.faceSets(in: state).count == 2, "two sets")
            state.sculptSettings.brush = .draw
            state.sculptSettings.strength = 0.6
            state.sculptSettings.useStamp(.scales)
            state.sculptSettings.placeStamp(.rolled)
            try stroke((0...12).map { at(-0.75 + 0.11 * Double($0), -0.35) })
            let size = state.viewportSizePoints
            try await more(state, .init(viewProjection: camera.viewProjMatrix, size: SIMD2(Double(size.width), Double(size.height))))
        }
    }

    private static func settle(_ state: DocumentEditorState) async throws {
        for _ in 0..<200 where state.sculptTool.isBusy { try await Task.sleep(for: .milliseconds(50)) }
        try expect(!state.sculptTool.isBusy, "the edit finishes")
    }

    private static func outline(_ state: DocumentEditorState, _ lens: QuadDrawTool.Lens, _ gesture: SculptTool.Gesture,
                                _ x: Double, _ y: Double, _ radius: Double, release: Bool = true) async throws {
        state.sculptTool.start(gesture, editor: state)
        for i in 0...40 {
            let angle = 2 * Double.pi * Double(i) / 44, r = radius * (1 + 0.12 * sin(3 * angle))
            let p = NSPoint(x: lens.size.x / 2 + x + r * cos(angle), y: lens.size.y / 2 + y + r * sin(angle))
            _ = i == 0 ? state.sculptTool.press(p, view: lens, editor: state) : state.sculptTool.drag(p, editor: state)
        }
        guard release else { return }
        let before = state.snapshot.revision
        _ = state.sculptTool.release(editor: state)
        try await settle(state)
        try expect(state.snapshot.revision == before + 1, "outline: \(state.statusBannerMessage ?? "")")
    }

    private static func sculptSets(_ state: DocumentEditorState, _ lens: QuadDrawTool.Lens) async throws {
        try await outline(state, lens, .init(purpose: .mask, isLasso: true), 0, 0, 70)
        state.sculptTool.stop(editor: state)
        state.sculptTool.edit(.hide(1), in: state)
        try await settle(state)
        try expect(state.sculptTool.faceSets(in: state).first?.hidden == true, "the set is hidden")
        try expect(state.sculptTool.trimObstacle(in: state) != nil, "no trimming with hidden parts")
        let shown = state.currentPacket?.instances.first { $0.objectID == state.selection.activeObjectID }
            .flatMap { state.currentPacket?.meshes[$0.contentKey]?.meshHandle.faceCount } ?? 0
        try expect(shown > 0 && shown < state.activeMeshHandle?.faceCount ?? 0, "hidden faces leave the view, not the mesh")
        state.sculptSettings.faceSet = 2
        state.sculptSettings.brush = .faceSet
    }

    private static func sculptTrim(_ state: DocumentEditorState, _ lens: QuadDrawTool.Lens) async throws {
        try await outline(state, lens, .init(purpose: .trim, isLasso: true), 170, 150, 110)
        try expect(try state.activeMeshHandle?.inspect().get().isWatertight == true, "the cut is closed")
        try await outline(state, lens, .init(purpose: .trim, isLasso: true), -150, 60, 80, release: false)
    }

    private static func sculptPose(_ state: DocumentEditorState, _ lens: QuadDrawTool.Lens) async throws {
        try await outline(state, lens, .init(purpose: .mask, isLasso: true), 0, 0, 60)
        state.sculptTool.stop(editor: state)
        state.sculptTool.editMask(.blur, in: state)
        try await settle(state)
        state.sculptTool.extractMask(thickness: 0.05, in: state)
        try await settle(state)
        try expect(state.snapshot.objects.values.contains { $0.name == "Head Extract" }, "the masked part is an object")
        // Back to the sculpt, with the new object lying on it.
        if let head = state.snapshot.objects.values.first(where: { $0.name == "Head" }) { _ = state.commit(.selectObjects(ids: [head.id])) }
        state.setInteractionMode(.sculpt)
        try await outline(state, lens, .init(purpose: .mask, frontOnly: false), 120, -120, 60, release: false)
        state.sculptSettings.options.autoMask = [.faceSet, .cavities]
    }

    /// Detail levels at the width that the panel has in a new installation.
    private static var sculptDetail: InterfacePicture {
        InterfacePicture("sculpt-detail", size: NSSize(width: 1440, height: 949), appearance: .light, stage: .sculpt) { controller in
            let state = editor(controller)
            state.preferences.inspectorWidth = 278
            state.setInteractionMode(.sculpt)
            try await Task.sleep(for: .milliseconds(600))
            state.changeSculpt { _, cage in try MultiresSculpt(cage: cage, levels: 6) }
            state.sculptSettings.brush = .inflate
            try await settle(state)
            // The panel would hang over the canvas and the edge of the window.
            let width = NSHostingController(rootView: SculptPanelView(editorState: state)).sizeThatFits(in: CGSize(width: 10, height: 900)).width
            try expect(width <= state.preferences.inspectorWidth, "the panel needs \(width) points")
        }
    }

    /// The Scripts window with an example, up to the step in `until`.
    private static func scriptsWindow(_ name: String, light: Bool = false, example: String = "stool.py",
                                until: @escaping @MainActor (ScriptDesk) async throws -> Void) -> InterfacePicture {
        InterfacePicture("scripts-\(name)", size: NSSize(width: 1440, height: 900), appearance: light ? .light : .dark) { controller in
            controller.scriptsAction(nil)
            guard let panel = controller.scriptWindow else { return }
            panel.setFrameOrigin(NSPoint(x: InterfaceSnapshots.origin.x + 840, y: InterfaceSnapshots.origin.y + 120))
            if let file = ScriptDesk.examples.first(where: { $0.lastPathComponent == example }) { panel.desk.openExample(file) }
            await panel.desk.findPythons()
            try await until(panel.desk)
        }
    }

    private static func run(_ desk: ScriptDesk) async throws {
        desk.start()
        // It asks before the script starts.
        while desk.isRunning || desk.question != nil {
            if desk.question != nil { desk.answer(true) }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private static func askOnly(_ desk: ScriptDesk) async throws {
        desk.start()
        while desk.isRunning, desk.question == nil { try await Task.sleep(for: .milliseconds(50)) }
    }

    private static func runBroken(_ desk: ScriptDesk) async throws {
        desk.text = desk.text.replacingOccurrences(of: "leg.set_material", with: "leg.paint")
        try await run(desk)
    }

    private static func startNew(_ desk: ScriptDesk) async throws { desk.start(.python) }

    /// Long lines at several depths, typed as a person would.
    private static func longLines(_ desk: ScriptDesk) async throws {
        try await Task.sleep(for: .milliseconds(300))
        guard let field = desk.commands.field else { return }
        let words = "the seat rests on three legs that lean outward, so the stool stands firmly even on an uneven floor in the workshop"
        let step = desk.language == .go ? "\t" : "    ", note = desk.language == .go ? "//" : "#"
        let lines = (0..<4).map { String(repeating: step, count: $0) + "\(note) \($0): \(words)" }
        field.insertText(lines.joined(separator: "\n") + "\n", replacementRange: NSRange(location: 0, length: 0))
    }

    private static let scripts = [
        scriptsWindow("wrap", until: longLines), scriptsWindow("wrap-go", light: true, example: "stool.go", until: longLines),
        scriptsWindow("new", until: startNew), scriptsWindow("ask", until: askOnly), scriptsWindow("done", until: run),
        scriptsWindow("done-light", light: true, example: "stool.go", until: run), scriptsWindow("error", light: true, until: runBroken),
        scriptsWindow("rust", example: "stool.rs", until: run), scriptsWindow("cpp", light: true, example: "stool.cpp", until: run)
    ]

    static let all: [InterfacePicture] = [resetNotices, footage, firstStart, turning, comparisons, basics, meshTools, budgets, modifiers, scripts, [sculptDetail], lights, sunSky, lightHandles, lightMix, lightLayers, references, assets, geometry, building, firstBuilding, street, parts, geometryGroups, painting, uvPictures, rigs, shapes, boneAttachments, boneGroups, poseRoom, objectRules, materialNodes, [materialNodeKeys], curveTools, curvePanel, keyPictures, strips, timelineChecks, physics, physicsCanvas, volumes, recordedMotion, screenFaults, cameras, everyday, editMany, pointColors, collisions, projectPalettes, reliefHints, returningFiles, hairPictures, outfitPictures, rufflePictures, strapPictures, deletions, motionKeys].flatMap { $0 }

    private static let basics: [InterfacePicture] = [
        InterfacePicture("character-studio", size: NSSize(width: 1300, height: 850)) { controller in
            try await CharacterStudioWindow.checkWorkspace(controller)
        },
        sculpt("sets", open: ["macpoly.sculpt.faceSets", "Protect Areas"], sculptSets),
        sculpt("sets-light", open: ["macpoly.sculpt.faceSets", "Protect Areas"], appearance: .light, sculptSets),
        sculpt("trim", open: ["macpoly.sculpt.stamp", "macpoly.sculpt.trim"], sculptTrim),
        sculpt("trim-light", open: ["macpoly.sculpt.stamp", "macpoly.sculpt.trim"], appearance: .light, sculptTrim),
        sculpt("protect", open: ["Protect Areas"], shading: .materialPreview, sculptPose),
        sculpt("protect-light", open: ["Protect Areas"], appearance: .light, shading: .materialPreview, sculptPose),
        InterfacePicture("curve-chain") { try chain(editor($0)) },
        InterfacePicture("curve-chain-light", appearance: .light) { try chain(editor($0)) },
        InterfacePicture("curve-missing", appearance: .light) { controller in
            let state = editor(controller)
            let host = replaceCube(state, name: "Pod", with: .uvSphere(radius: 0.6))
            _ = state.commit(.addModifier(objectID: host, modifier: ModifierSpec(kind: .surface(.curve(.init(target: nil))))))
        },
        InterfacePicture("curve-guide") { controller in
            let state = editor(controller)
            let rod = try MeshHandle.uvSphere(radius: 0.4, segments: 48, rings: 32).applyTransform(Transform(scale: [5, 1, 1]).matrix).get().mesh
            let host = replaceCube(state, name: "Horn", with: rod)
            let bend = ModifierSpec(kind: .surface(.curve(.init(target: nil, stretch: true))))
            _ = state.commit(.addModifier(objectID: host, modifier: bend))
            state.addGuideCurve(for: host, modifier: bend)
            state.frameVisibleScene()
        },
        animeLook("cloth", .cloth), animeLook("leather", .leather, open: Set(AnimeLook.groups.map(\.title)), height: 1240),
        animeLook("leather-light", .leather, open: Set(AnimeLook.groups.map(\.title)), light: true, height: 1240),
        realSize("whole"), realSize("bends", bends: true), realSize("bends-light", light: true, bends: true),
        wear("offer"), wear("offer-light", light: true), wear("applied", addWear), wear("applied-light", light: true, addWear),
        wear("outdated", outdateWear), wear("outdated-light", light: true, outdateWear), wear("running", startWear),
        vase("before", game: false), vase("after", game: true),
        lightBake("offer", baked: false), lightBake("offer-light", baked: false, light: true),
        lightBake("made", baked: true), lightBake("made-light", baked: true, light: true),
        lightCompared("lamps"), lightCompared("image", points: false), lightCompared("points", points: true),
        lightBake("points", baked: true, points: true), lightBake("points-light", baked: true, points: true, light: true),
        textureSet("offer", .combine), textureSet("offer-light", .combine, light: true),
        textureSet("made", .combine, combineProps), textureSet("made-light", .combine, light: true, combineProps),
        textureSet("detail", .detail), textureSet("detail-light", .detail, light: true),
        textureSet("copies", .combine, leaveOutCopies), textureSet("copies-light", .combine, light: true, leaveOutCopies),
        textureSet("misfits", .combine, mixCoats), textureSet("misfits-light", .combine, light: true, mixCoats),
        textureSet("sets", .combine) { try await mixCoats($0, combined: true) }, textureSet("sets-light", .combine, light: true) { try await mixCoats($0, combined: true) },
        textureSet("folded", .detail, bakeFolded), textureSet("folded-light", .detail, light: true, bakeFolded),
        textureSet("old", .detail, changeAfterBake), textureSet("old-light", .detail, light: true, changeAfterBake),
        textureSet("apart", .detail, moveDetailAside), textureSet("apart-light", .detail, light: true, moveDetailAside),
        InterfacePicture("texture-set-baked-before", settle: 9000, stage: .uvMaterials) { try await redCube(editor($0), baked: false) },
        InterfacePicture("texture-set-baked-after", settle: 9000, stage: .uvMaterials) { try await redCube(editor($0), baked: true) },
        InterfacePicture("texture-set-baked-after-light", appearance: .light, settle: 9000, stage: .uvMaterials) { try await redCube(editor($0), baked: true) },
        InterfacePicture("texture-set-before", settle: 9000, stage: .uvMaterials) { try props(editor($0)) },
        InterfacePicture("texture-set-after", settle: 9000, stage: .uvMaterials) { try props(editor($0)); try await combineProps(editor($0)) },
        InterfacePicture("texture-set-patterns-before", settle: 9000, stage: .uvMaterials) { try await patternProps(editor($0), combined: false) },
        InterfacePicture("texture-set-patterns-after", settle: 9000, stage: .uvMaterials) { try await patternProps(editor($0), combined: true) },
        InterfacePicture("texture-set-patterns-before-light", appearance: .light, settle: 9000, stage: .uvMaterials) { try await patternProps(editor($0), combined: false) },
        InterfacePicture("texture-set-patterns-after-light", appearance: .light, settle: 9000, stage: .uvMaterials) { try await patternProps(editor($0), combined: true) },
        InterfacePicture("wear-panel", settle: 9000, stage: .uvMaterials, prepare: openWear),
        panel(.add), panel(.add, name: "panel-add-light", light: true), panel(.lighting), panel(.materials), panel(.effects), panel(.lens), panel(.photo), panel(.export, light: true),
        panel(.softSelect), panel(.meshTools), panel(.meshTools, light: true), panel(.snapping), panel(.viewOptions), panel(.problems), panel(.history), panel(.views),
        panel(.library, page: .examples), panel(.library, page: .props, settle: 20000), panel(.library, page: .materials, settle: 12000),
        panel(.library, page: .studios),
        InterfacePicture("help-lesson", settle: 1800) { _ in
            let view = HelpTutorialView(initialSection: .context, contextPage: "docs/studio/academy/hummingbird.md",
                                        onOpenWindmillExample: {}, onOpenShortcuts: {})
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.setFrame(NSRect(origin: InterfaceSnapshots.origin, size: NSSize(width: 1040, height: 780)), display: true)
            window.orderFront(nil)
            InterfaceSnapshots.subject = window
        },
        InterfacePicture("model"),
        InterfacePicture("model-light", appearance: .light),
        InterfacePicture("model-small", size: NSSize(width: 1024, height: 728)),
        InterfacePicture("model-edit") { controller in
            editor(controller).setInteractionMode(.edit)
            editor(controller).setComponentDomain(.face)
        },
        knife("knife"), knife("knife-light", appearance: .light),
        InterfacePicture("model-scene", example: "SciFiSpacecraft") { controller in
            editor(controller).shadingMode = .materialPreview
            editor(controller).frameVisibleScene()
        },
        InterfacePicture("sculpt", stage: .sculpt),
        InterfacePicture("materials", example: "SculptedVaseStudio", settle: 4000, stage: .uvMaterials),
        InterfacePicture("unwrap", example: "SculptedVaseStudio", settle: 4000, stage: .uvMaterials, surface: .unwrap),
        InterfacePicture("paint", example: "SculptedVaseStudio", settle: 4000, stage: .uvMaterials, surface: .paint) { editor($0).setTexturePaintMode(true) },
        InterfacePicture("animate", example: "Windmill", stage: .animate),
        InterfacePicture("render", example: "SciFiSpacecraft", settle: 2500, stage: .render),
        InterfacePicture("preview", example: "SciFiSpacecraft", settle: 6000) { controller in
            controller.quickRenderPreview(nil)
            controller.previewPanel?.setFrameOrigin(NSPoint(x: InterfaceSnapshots.origin.x + 400, y: InterfaceSnapshots.origin.y + 200))
        },
        InterfacePicture("render-movie", example: "Windmill", size: NSSize(width: 1280, height: 800), appearance: .light, settle: 2500, stage: .render) {
            $0.chrome.rendersMovie = true
        },
        InterfacePicture("animate-small", example: "Windmill", size: NSSize(width: 1100, height: 760), appearance: .light, stage: .animate),
        InterfacePicture("materials-light", example: "SciFiSpacecraft", appearance: .light, settle: 5000, stage: .uvMaterials),
        InterfacePicture("sculpt-light", size: NSSize(width: 1280, height: 800), appearance: .light, stage: .sculpt),
        InterfacePicture("model-large", example: "SciFiSpacecraft", size: NSSize(width: 2560, height: 1400)) { editor($0).shadingMode = .sceneLit },
        InterfacePicture("export-light", size: NSSize(width: 1280, height: 800), appearance: .light, settle: 2500) { $0.exportGLBAction(nil) },
        InterfacePicture("import-fbx", settle: 2500) { $0.macPolyDocument.editorState.beginImportFBX(from: sample("fbx/rig.fbx")) },
        InterfacePicture("import-fbx-light", appearance: .light, settle: 2500) { $0.importFBXAction(nil) },
        InterfacePicture("import-empty", size: NSSize(width: 1024, height: 700), settle: 1500) { $0.importSceneAction(nil) },
        InterfacePicture("import-character", settle: 9000) { $0.macPolyDocument.editorState.beginImport([sample("usd/motion.usda")]) },
        InterfacePicture("import-glb", settle: 5000) { $0.macPolyDocument.editorState.beginImport([sample("glb/walker.glb")]) },
        InterfacePicture("import-glb-light", size: NSSize(width: 1024, height: 700), appearance: .light, settle: 5000) { $0.macPolyDocument.editorState.beginImport([sample("glb/walker.glb")]) },
        InterfacePicture("import-character-small", size: NSSize(width: 1024, height: 700), appearance: .light, settle: 9000) { $0.macPolyDocument.editorState.beginImport([sample("usd/motion.usda")]) },
        InterfacePicture("import-several", size: NSSize(width: 1024, height: 700), settle: 12000) { $0.macPolyDocument.editorState.beginImport(["usd/motion.usda", "alembic/motion.abc", "fbx/rig.fbx"].map(sample)) },
        InterfacePicture("import-several-light", appearance: .light, settle: 12000) { $0.macPolyDocument.editorState.beginImport(["usd/motion.usda", "alembic/motion.abc", "fbx/rig.fbx"].map(sample)) },
        InterfacePicture("import-alembic", size: NSSize(width: 1024, height: 700), appearance: .light, settle: 9000) { $0.macPolyDocument.editorState.beginImport([sample("alembic/motion.abc")]) },
        InterfacePicture("import-usd", settle: 4000) { $0.macPolyDocument.editorState.beginImportUSD(from: sample("usd/layers.usdz")) },
        InterfacePicture("import-usd-light", appearance: .light, settle: 4000) { $0.macPolyDocument.editorState.beginImportUSD(from: sample("usd/layers.usdz")) },
        InterfacePicture("export-colors", example: "AlpineLandscape", settle: 9000) { $0.exportGLBAction(nil) },
        InterfacePicture("export-colors-on", example: "HighlandCastleKeep", settle: 9000, prepare: joinColors),
        InterfacePicture("export-unlit", settle: 5000, prepare: unlit(true)),
        InterfacePicture("export-unlit-light", size: NSSize(width: 1024, height: 700), appearance: .light, settle: 5000, prepare: unlit(false)),
        InterfacePicture("export-fbx-step", settle: 5000, prepare: fbxPictures),
        InterfacePicture("export-fbx-step-light", size: NSSize(width: 1024, height: 700), appearance: .light, settle: 5000, prepare: fbxPictures),
        InterfacePicture("export-colors-light", example: "AlpineLandscape", size: NSSize(width: 1024, height: 700), appearance: .light, settle: 9000) { $0.exchangeProfilesAction(nil) },
        InterfacePicture("export", settle: 2500) { $0.exportGLBAction(nil) }
    ] + beautiful + effects + compositing + [compositingMouse, compositingTiming] + drawnThings
}
#endif
