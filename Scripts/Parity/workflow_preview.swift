// Run with workflow_preview.sh. Observe a real Quick Render panel without
// taking focus, synthesizing input, or interacting with the user's documents.
import AppKit
import SwiftUI
@testable import MacPoly
import PolyCore
import PolyStorage
import PolyMetal

@main @MainActor
struct PreviewWorkflow {
    struct Sample: Codable {
        let action: String
        let command: Double
        let draft: Double?
        let refinementStart: Double?
        let ready: Double
        let undoCount: Int
    }
    struct Report: Codable {
        let scene: String
        let shaderPreparation: Bool
        let untilPanel: Double
        let read: Double
        let editor: Double
        let samples: [Sample]
        let write: Double
        let reopen: Double
    }
    static func now() -> Double { ProcessInfo.processInfo.systemUptime }

    static func main() async throws {
        guard ProcessInfo.processInfo.environment["MACPOLY_ISOLATED_DEFAULTS"] == "1",
              [3, 5].contains(CommandLine.arguments.count) else { exit(2) }
        let name = CommandLine.arguments[1]
        let out = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let paired = CommandLine.arguments.count == 5
        let allowed = paired ? ["Hypercar", "Autumn", "Mira"] : ["CinematicWatchMacro", "MidCenturyLounge"]
        guard allowed.contains(name),
              !FileManager.default.fileExists(atPath: out.path) else { exit(2) }
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        // Opt in to the same asynchronous preparation as MacPolyBootstrapApp.
        // Keep the original, on-demand mode for comparisons against older runs.
        let launch = now()
        let prepare = ProcessInfo.processInfo.environment["MACPOLY_BENCH_PREPARE"] == "1"
        if prepare { SharedShaders.prepare() }
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
        let path = paired ? CommandLine.arguments[3] : "Examples/\(name).macpoly"
        let start = now()
        var scene = try PackageReader().read(at: URL(fileURLWithPath: path)).snapshot
        let read = now() - start
        scene.renderSettings.width = 768
        scene.renderSettings.height = 432
        scene.renderSettings.realistic = .init(samplesPerPixel: 4, maxBounces: 4, enableDenoiser: true)
        let opening = now()
        let editor = DocumentEditorState(initialSnapshot: scene)
        let setup = now() - opening
        let frame = name == "Mira" ? 40 : name == "Autumn" ? 10 : 0
        editor.currentFrame = frame
        var reference: String?
        func makeCommand() throws -> DocumentCommand {
            var changes = [DocumentCommand]()
            if paired {
                // Reapply the independent authoring run's parameters through the editor.
                var target = try PackageReader().read(at: URL(fileURLWithPath: CommandLine.arguments[4])).snapshot
                guard target.documentID == scene.documentID else { throw PolyCoreError.invalidOperation("Wrong project") }
                target.renderSettings = scene.renderSettings
                reference = target.semanticHash()
                switch name {
                case "Hypercar":
                    var transforms: [ObjectID: Transform] = [:]
                    for obj in scene.objects.values where obj.name.hasPrefix("Wheel_") || obj.name.hasPrefix("Brake_") {
                        if let transform = target.objects[obj.id]?.transform { transforms[obj.id] = transform }
                    }
                    guard transforms.count == 8 else { throw PolyCoreError.invalidOperation("Missing hubs") }
                    changes.append(.transformObjects(transforms: transforms, label: "Widen track"))
                case "Autumn":
                    guard let host = target.objects.values.first(where: { $0.name == "Autumn Island" }),
                          let graph = host.kind.meshData?.geometryGraph else { throw PolyCoreError.invalidOperation("Missing forest") }
                    changes.append(.setGeometryGraph(objectID: host.id, graph: graph))
                default:
                    guard let wave = target.clips.values.first(where: { $0.name == "Mira Wave" }),
                          let rig = target.skeletons.values.first, let hand = rig.joints.first(where: { $0.name == "Hand.R" }),
                          let track = wave.tracks.first(where: { $0.target == .jointRotation(rig.id, hand.id) })
                    else { throw PolyCoreError.invalidOperation("Missing wave") }
                    changes.append(.setMotionKeys(clipID: wave.id, tracks: [track]))
                }
            }

            for item in scene.objects.values where !paired {
                if item.name == "MacroBokehCam", case .camera(var camera) = item.kind {
                    precondition(camera.projection == .perspective(focalLengthMM: 56))
                    camera.projection = .perspective(focalLengthMM: 70)
                    changes.append(.updateCamera(objectID: item.id, camera: camera))
                } else if ["WindowSun", "WindowSunSoftbox"].contains(item.name), case .light(var light) = item.kind {
                    light.intensity /= 8
                    changes.append(.updateLight(objectID: item.id, light: light))
                }
            }
            precondition(changes.count == (name == "MidCenturyLounge" ? 2 : 1))
            return changes.count == 1 ? changes[0] : .batch(commands: changes, label: "Dim daylight")
        }
        var command: DocumentCommand?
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
        let untilPanel = now() - launch
        for action in ["open", "edit", "undo", "redo", "undo2", "redo2", "undo3", "redo3"] {
            // Keep the independent target read out of both startup and edit timing.
            if action == "edit" { command = try makeCommand() }
            let prior = session.image
            let t = now()
            if action == "open" {
                window.contentView = root
                window.orderBack(nil)
            } else if action == "edit" {
                guard let command, editor.commit(command) else { throw PolyCoreError.invalidOperation("Rejected edit") }
            } else if action.hasPrefix("undo") {
                editor.performUndo()
            } else {
                editor.performRedo()
            }
            let spent = now() - t
            var draft: Double?
            var refinementStart: Double?
            while now() - t < 90 {
                if let message = session.error { throw PolyCoreError.invalidOperation(message) }
                if refinementStart == nil && session.rendering && session.status == "Drawing the sharp picture…" {
                    refinementStart = now() - t
                }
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
            if let reference, let changed, reference != changed {
                throw PolyCoreError.invalidOperation("Native edit differs from independently authored target")
            }
            guard editor.currentFrame == frame else { throw PolyCoreError.invalidOperation("Frame changed") }
            let modified = action == "edit" || action.hasPrefix("redo")
            guard current == (modified ? changed : before), (!modified || current != before),
                  editor.history.undoCount == (modified ? 1 : 0) else {
                throw PolyCoreError.invalidOperation("Incorrect history after \(action)")
            }
            try png.write(to: out.appendingPathComponent(action + ".png"), options: .withoutOverwriting)
            samples.append(.init(action: action, command: spent, draft: draft, refinementStart: refinementStart, ready: elapsed, undoCount: editor.history.undoCount))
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
        let report = Report(scene: name, shaderPreparation: prepare, untilPanel: untilPanel, read: read, editor: setup, samples: samples, write: write, reopen: reopen)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(report).write(to: out.appendingPathComponent("native.json"))
    }
}
