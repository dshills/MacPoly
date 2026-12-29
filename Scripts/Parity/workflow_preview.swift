// Run with workflow_preview.sh. Observe a real Quick Render panel without
// taking focus, synthesizing input, or interacting with the user's documents.
import AppKit
import SwiftUI
@testable import MacPoly
import PolyCore
import PolyStorage

@main @MainActor
struct PreviewWorkflow {
    struct Sample: Codable {
        let action: String
        let command: Double
        let draft: Double?
        let ready: Double
        let undoCount: Int
    }
    struct Report: Codable {
        let scene: String
        let read: Double
        let editor: Double
        let samples: [Sample]
        let write: Double
        let reopen: Double
    }
    static func now() -> Double { ProcessInfo.processInfo.systemUptime }

    static func main() async throws {
        guard ProcessInfo.processInfo.environment["MACPOLY_ISOLATED_DEFAULTS"] == "1",
              CommandLine.arguments.count == 3 else { exit(2) }
        let name = CommandLine.arguments[1]
        let out = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        guard ["CinematicWatchMacro", "MidCenturyLounge"].contains(name),
              !FileManager.default.fileExists(atPath: out.path) else { exit(2) }
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
        let start = now()
        var scene = try PackageReader().read(at: URL(fileURLWithPath: "Examples/\(name).macpoly")).snapshot
        let read = now() - start
        scene.renderSettings.width = 768
        scene.renderSettings.height = 432
        scene.renderSettings.realistic = .init(samplesPerPixel: 4, maxBounces: 4, enableDenoiser: true)
        let opening = now()
        let editor = DocumentEditorState(initialSnapshot: scene)
        let setup = now() - opening
        var changes = [DocumentCommand]()
        for item in scene.objects.values {
            if item.name == "MacroBokehCam", case .camera(var camera) = item.kind {
                precondition(camera.projection == .perspective(focalLengthMM: 56))
                camera.projection = .perspective(focalLengthMM: 70)
                changes.append(.updateCamera(objectID: item.id, camera: camera))
            } else if ["WindowSun", "WindowSunSoftbox"].contains(item.name), case .light(var light) = item.kind {
                light.intensity /= 8
                changes.append(.updateLight(objectID: item.id, light: light))
            }
        }
        precondition(changes.count == (name == "CinematicWatchMacro" ? 1 : 2))
        let command = changes.count == 1 ? changes[0] : .batch(commands: changes, label: "Dim daylight")
        let session = QuickRenderSession(editor: editor)
        let view = QuickRenderPreview(editor: editor, session: session)
        let request = QuickRenderRequest(editor: editor, useCamera: true, supportsTracing: view.supportsTracing)
        precondition(session.useCamera && request.key.engine == .pathTracer && request.key.tracing.samplesPerPixel == 4)
        let root = NSHostingView(rootView: view)
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 850, height: 580),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        defer { session.stop(); window.orderOut(nil) }
        var samples = [Sample]()
        var changed: String?
        let before = editor.snapshot.semanticHash()
        for action in ["open", "edit", "undo", "redo", "undo2", "redo2", "undo3", "redo3"] {
            let prior = session.image
            let t = now()
            if action == "open" {
                window.contentView = root
                window.orderBack(nil)
            } else if action == "edit" {
                guard editor.commit(command) else { throw PolyCoreError.invalidOperation("Rejected edit") }
            } else if action.hasPrefix("undo") {
                editor.performUndo()
            } else {
                editor.performRedo()
            }
            let spent = now() - t
            var draft: Double?
            while now() - t < 90 {
                if let message = session.error { throw PolyCoreError.invalidOperation(message) }
                if let image = session.image, image !== prior {
                    if session.result != nil && !session.rendering { break }
                    if draft == nil && session.result == nil { draft = now() - t }
                }
                try await Task.sleep(for: .milliseconds(5))
            }
            let elapsed = now() - t
            guard let png = session.result, !session.rendering, session.image !== prior,
                  let rep = NSBitmapImageRep(data: png), rep.pixelsWide == 768, rep.pixelsHigh == 432,
                  session.status.contains("Realistic"), !session.resetNotice.isShown else {
                throw PolyCoreError.invalidOperation("No updated preview for \(action): \(session.status)")
            }
            let current = editor.snapshot.semanticHash()
            if action == "edit" { changed = current }
            let modified = action == "edit" || action.hasPrefix("redo")
            guard current == (modified ? changed : before), (!modified || current != before),
                  editor.history.undoCount == (modified ? 1 : 0) else {
                throw PolyCoreError.invalidOperation("Incorrect history after \(action)")
            }
            try png.write(to: out.appendingPathComponent(action + ".png"), options: .withoutOverwriting)
            samples.append(.init(action: action, command: spent, draft: draft, ready: elapsed, undoCount: editor.history.undoCount))
            print(name, action, draft ?? -1, elapsed)
        }
        let destination = out.appendingPathComponent("Edited.macpoly")
        let saving = now()
        _ = try PackageWriter().write(snapshot: editor.snapshot, to: destination)
        let write = now() - saving
        let reopening = now()
        let reloaded = try PackageReader().read(at: destination).snapshot
        let reopen = now() - reopening
        guard reloaded.semanticHash() == changed else { throw PolyCoreError.invalidOperation("Saved state differs") }
        let report = Report(scene: name, read: read, editor: setup, samples: samples, write: write, reopen: reopen)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(report).write(to: out.appendingPathComponent("native.json"))
    }
}
