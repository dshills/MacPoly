import AppKit
import SwiftUI
@testable import MacPoly
import PolyCore
import PolyStorage

/// Exercise the real SwiftUI preview and both Metal paths inside a transparent,
/// non-key host. No keyboard, pointer, clipboard, or desktop screenshots.
@main @MainActor
struct QuickPreviewProbe {
    static func wait(_ session: QuickRenderSession, width: Int, height: Int) async throws -> Data {
        for _ in 0..<2400 {
            try await Task.sleep(for: .milliseconds(50))
            if let error = session.error { throw PolyCoreError.invalidOperation(error) }
            if let png = session.result, let rep = NSBitmapImageRep(data: png),
               rep.pixelsWide == width && rep.pixelsHigh == height { return png }
        }
        throw PolyCoreError.invalidOperation("Timed out waiting for \(width) × \(height), status \(session.status)")
    }

    static func main() async throws {
        guard ProcessInfo.processInfo.environment["MACPOLY_ISOLATED_DEFAULTS"] == "1" else { exit(2) }
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
        let args = CommandLine.arguments
        let delegate = AppDelegate()
        let menu = MainMenuBuilder.buildMainMenu(appDelegate: delegate)
        let shortcut = menu.items.compactMap(\.submenu).flatMap(\.items).first {
            $0.action == #selector(StudioWindowController.quickRenderPreview(_:))
        }
        precondition(shortcut?.keyEquivalent == "r" && shortcut?.keyEquivalentModifierMask == [.command, .shift])
        var scene = try args.count > 1 ? PackageReader().read(at: URL(fileURLWithPath: args[1])).snapshot : .makeDefault()
        let fullSize = args.last == "--full-size"
        if !fullSize {
            scene.renderSettings.width = 800
            scene.renderSettings.height = 640
        }
        let editor = DocumentEditorState(initialSnapshot: scene)
        let original = editor.snapshot.semanticHash()
        let defaults = QuickRenderRequest(editor: editor, useCamera: true, supportsTracing: true)
        precondition(defaults.key.engine == .pathTracer && defaults.key.camera == scene.renderSettings.activeCameraID)
        precondition(defaults.key.tracing.samplesPerPixel == 32 && editor.renderEngine == .raster)
        let free = QuickRenderRequest(editor: editor, useCamera: false, supportsTracing: false)
        precondition(free.key.engine == .raster && free.key.view != nil)
        let empty = DocumentEditorState(initialSnapshot: .makeEmpty(name: "No camera"))
        let fallback = QuickRenderRequest(editor: empty, useCamera: true, supportsTracing: true)
        precondition(!fallback.hasCamera && fallback.key.view != nil)
        if !fullSize { editor.pathTracerSettings.samplesPerPixel = 8 }
        let session = QuickRenderSession(editor: editor)
        let root = NSHostingView(rootView: QuickRenderPreview(editor: editor, session: session))
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 800, height: 734),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = root
        window.alphaValue = 0
        let start = Date()
        window.orderBack(nil)
        defer { session.stop(); window.orderOut(nil) }
        for _ in 0..<500 {
            if session.image != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(session.image != nil, "Preview must display a draft even on a cold launch")
        print("First image after", Int(Date().timeIntervalSince(start)*1000), "ms")
        let rendered = try await wait(session, width: scene.renderSettings.width, height: scene.renderSettings.height)
        print("Full image after", Int(Date().timeIntervalSince(start)*1000), "ms")
        precondition(editor.snapshot.semanticHash() == original && editor.history.undoCount == 0)
        print("Preview ready", session.status, rendered.count, "bytes")
        if args.count > 2 {
            if fullSize {
                try rendered.write(to: URL(fileURLWithPath: args[2]).appendingPathComponent("Full.png"))
            }
            for (w,h) in (fullSize ? [(1300,1130)] : [(800,734),(500,420)]) {
                window.setContentSize(NSSize(width:w,height:h))
                try await Task.sleep(for: .milliseconds(150))
                root.layoutSubtreeIfNeeded()
                guard let image = root.bitmapImageRepForCachingDisplay(in: root.bounds) else { exit(4) }
                root.cacheDisplay(in: root.bounds, to: image)
                try image.representation(using:.png,properties:[:])!.write(to:
                    URL(fileURLWithPath: args[2]).appendingPathComponent("Preview-\(w).png"))
            }
        }
        if fullSize { return }
        session.live = false
        try await Task.sleep(for: .milliseconds(100))
        editor.renderEngine = .raster
        try await Task.sleep(for: .milliseconds(450))
        precondition(session.result == rendered && !session.rendering)
        session.live = true
        session.useCamera = false
        try await Task.sleep(for: .milliseconds(150))
        let beforeOrbit = try await wait(session, width: 800, height: 640)
        editor.editorCamera.yaw += 0.6
        editor.reevaluateScene()
        try await Task.sleep(for: .milliseconds(150))
        let afterOrbit = try await wait(session, width: 800, height: 640)
        precondition(beforeOrbit != afterOrbit && editor.history.undoCount == 0)
        print("Verified shortcut binding, pause, resume and live viewport orbit.")
        session.useCamera = true
        var changed = scene.renderSettings
        for width in [320,512,720] {
            changed.width = width
            changed.height = 400
            precondition(editor.commit(.updateRenderSettings(changed)))
            try await Task.sleep(for: .milliseconds(50))
        }
        _ = try await wait(session, width:720, height:400)
        precondition(session.status.contains("Raster") && editor.history.undoCount == 3)
        editor.performUndo()
        _ = try await wait(session, width:512, height:400)
        editor.renderEngine = .pathTracer
        try await Task.sleep(for: .milliseconds(100))
        session.stop()
        try await Task.sleep(for: .milliseconds(550))
        precondition(!session.rendering && session.result == nil)
        print("Verified live changes, latest dimensions, undo, cancellation and camera-free fallback.")
    }
}
