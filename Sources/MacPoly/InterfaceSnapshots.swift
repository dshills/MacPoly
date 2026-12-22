#if DEBUG
import AppKit
import SwiftUI
import PolyCore
import PolyMetal

/// Takes pictures of the interface without using the screen, pointer or keyboard.
///
/// Launch a Debug build with `MACPOLY_SNAPSHOT_DIR=<folder>`, `MACPOLY_ISOLATED_DEFAULTS=1` and a private
/// `MACPOLY_RECOVERY_DIR`. Windows open beyond every display and the app never becomes active.
/// `MACPOLY_SNAPSHOT_ONLY=model,render` limits the run to the named pictures.
@MainActor
enum InterfaceSnapshots {
    static let folder = ProcessInfo.processInfo.environment["MACPOLY_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    static var isRunning: Bool { folder != nil }
    static let origin = NSPoint(x: -30_000, y: -30_000)

    private typealias CaptureWindows = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
    /// An app may read its own windows without the Screen Recording permission. The SDK only offers a
    /// replacement that asks for it, so look the call up at run time in this debug-only tool.
    private static let captureWindows: CaptureWindows? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray")
        .map { unsafeBitCast($0, to: CaptureWindows.self) }

    /// Every window, including panels and sheets, has to stay out of sight and look like the active one.
    private static func keepWindowsOffScreen() {
        func exchange(_ original: Selector, _ replacement: Selector) {
            guard let a = class_getInstanceMethod(NSWindow.self, original),
                  let b = class_getInstanceMethod(NSWindow.self, replacement) else { return }
            method_exchangeImplementations(a, b)
        }
        exchange(#selector(NSWindow.constrainFrameRect(_:to:)), #selector(NSWindow.snapshotConstrainFrameRect(_:to:)))
        exchange(#selector(getter: NSWindow.isKeyWindow), #selector(getter: NSWindow.snapshotIsKey))
        exchange(#selector(getter: NSWindow.isMainWindow), #selector(getter: NSWindow.snapshotIsKey))
    }

    static func start() {
        guard let folder else { return }
        keepWindowsOffScreen()
        Task { @MainActor in
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let only = ProcessInfo.processInfo.environment["MACPOLY_SNAPSHOT_ONLY"]?.split(separator: ",").map(String.init)
                for picture in InterfacePicture.all where only?.contains(picture.name) ?? true {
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
        let document = MacPolyDocument(template: .defaultScene)
        if let example = picture.example {
            let root = ProcessInfo.processInfo.environment["MACPOLY_SNAPSHOT_EXAMPLES"] ?? "Examples"
            try document.read(from: URL(fileURLWithPath: root).appendingPathComponent(example + ".macpoly"),
                              ofType: MacPolyDocument.sceneTypeIdentifier)
            document.displayName = example
        }
        let controller = StudioWindowController(document: document)
        document.addWindowController(controller)
        guard let window = controller.window else { return }
        window.tabbingMode = .disallowed
        window.setFrame(NSRect(origin: origin, size: picture.size), display: true)
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(700))
        try await picture.prepare(controller)
        document.editorState.reevaluateScene()
        try await Task.sleep(for: .milliseconds(picture.settle))
        guard let image = capture(near: window) else { throw CocoaError(.fileWriteUnknown) }
        let bitmap = NSBitmapImageRep(cgImage: image)
        try bitmap.representation(using: .png, properties: [:])?
            .write(to: folder.appendingPathComponent(picture.name + ".png"))
        print("SNAPSHOT \(picture.name) \(image.width)x\(image.height)")
        for sheet in window.sheets { window.endSheet(sheet) }
        for other in NSApp.windows where other !== window { other.orderOut(nil) }
        window.orderOut(nil)
        document.updateChangeCount(.changeCleared)
        document.close()
    }

    /// The studio window with its sheets and popovers, in front-to-back order.
    private static func capture(near window: NSWindow) -> CGImage? {
        guard let captureWindows else { return nil }
        let windows = NSApp.orderedWindows.filter { $0.isVisible && $0 !== window } + NSApp.windows.filter {
            $0.isVisible && $0 !== window && !NSApp.orderedWindows.contains($0)
        }
        let numbers = (windows + [window]).filter { $0.windowNumber > 0 }.map { UnsafeRawPointer(bitPattern: $0.windowNumber) }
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
    @objc var snapshotIsKey: Bool { true }
}

/// One state of the interface worth looking at.
@MainActor
struct InterfacePicture {
    let name: String
    var example: String?
    var size = NSSize(width: 1728, height: 1080)
    var appearance: StudioAppearance = .dark
    var settle = 900
    let prepare: @MainActor (StudioWindowController) async throws -> Void

    init(_ name: String, example: String? = nil, size: NSSize = NSSize(width: 1728, height: 1080),
         appearance: StudioAppearance = .dark, settle: Int = 900,
         prepare: @escaping @MainActor (StudioWindowController) async throws -> Void = { _ in }) {
        self.name = name
        self.example = example
        self.size = size
        self.appearance = appearance
        self.settle = settle
        self.prepare = prepare
    }

    private static func editor(_ controller: StudioWindowController) -> DocumentEditorState { controller.macPolyDocument.editorState }

    static let all: [InterfacePicture] = [
        InterfacePicture("model"),
        InterfacePicture("model-light", appearance: .light),
        InterfacePicture("model-small", size: NSSize(width: 1024, height: 728)),
        InterfacePicture("model-edit") { controller in
            editor(controller).setInteractionMode(.edit)
            editor(controller).setComponentDomain(.face)
        },
        InterfacePicture("model-scene", example: "SciFiSpacecraft") { controller in
            editor(controller).shadingMode = .materialPreview
            editor(controller).frameVisibleScene()
        },
        InterfacePicture("sculpt") { editor($0).setWorkspace(.sculpt) },
        InterfacePicture("materials", example: "SculptedVaseStudio") { editor($0).setWorkspace(.uvMaterials) },
        InterfacePicture("animate", example: "Windmill") { editor($0).setWorkspace(.animate) },
        InterfacePicture("render", example: "SciFiSpacecraft", settle: 2500) { editor($0).setWorkspace(.render) },
        InterfacePicture("preview", example: "SciFiSpacecraft", settle: 6000) { controller in
            controller.quickRenderPreview(nil)
            controller.previewPanel?.setFrameOrigin(NSPoint(x: InterfaceSnapshots.origin.x + 400, y: InterfaceSnapshots.origin.y + 200))
        },
        InterfacePicture("export", settle: 2500) { $0.exportGLBAction(nil) }
    ]
}
#endif
