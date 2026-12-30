// Exercise the real SwiftUI portrait panel on a disposable copy, offscreen.
import AppKit
import SwiftUI
import PolyCore
import PolyAutomation
import PolyEvaluation
import PolyStorage
@testable import MacPoly

@main @MainActor struct LookCheck {
    static func main() async throws {
        precondition(ProcessInfo.processInfo.environment["MACPOLY_OFFSCREEN"] == "1")
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        let args = CommandLine.arguments
        let source = URL(fileURLWithPath: args[1])
        let output = URL(fileURLWithPath: args[2])
        precondition(!FileManager.default.fileExists(atPath: output.path))
        let input = try PackageReader().read(at: source).snapshot
        let editor = DocumentEditorState(initialSnapshot: input)
        let original = input.semanticHash()
        let pane = try StudioScenePortrait(editor)
        let standalone = args.dropFirst(3).contains("--standalone")
        precondition(pane.isStudy && pane.quick == (pane.canTracePreview ? .traced : .film))
        if standalone {
            precondition(pane.initialProportions == nil && input.objects[pane.person]?.parentID == nil)
            var graded = input
            graded.environment.postProcess.vignetteIntensity = 0.3
            let other = DocumentEditorState(initialSnapshot: graded)
            let custom = try StudioScenePortrait(other)
            precondition(custom.isStudy && custom.quick == .scene)
            pane.camera = input.objects.values.first { $0.name == "Front" }!.id
        } else {
            precondition(pane.initialProportions != nil && pane.canOrbit)
        }
        pane.frame = 23
        let prior = pane.camera
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let view = NSHostingView(rootView: StudioScenePortraitView(portrait: pane, owner: nil))
        let panel = NSWindow(contentRect: NSRect(x: -12000, y: -12000, width: 1210, height: 840),
                             styleMask: [.titled], backing: .buffered, defer: false)
        panel.contentView = view
        view.layoutSubtreeIfNeeded()
        func find(_ view: NSView, _ id: String) -> AnyObject? {
            var seen = Set<ObjectIdentifier>(), pending: [AnyObject] = [view]
            while let node = pending.popLast() {
                guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
                if node.accessibilityIdentifier?() == id { return node }
                pending += (node.accessibilityChildren?() ?? []).map { $0 as AnyObject }
                pending += (node as? NSView)?.subviews ?? []
            }
            return nil
        }
        let deadline = Date().addingTimeInterval(300)
        func waitFor(_ name: String) async throws {
            while find(view, name) == nil {
                precondition(Date() < deadline, "Missing " + name)
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        func press(_ item: String) async throws {
            let name = "studio.profile." + item
            try await waitFor(name)
            guard find(view, name)?.accessibilityPerformPress?() == true else {
                throw PolyCoreError.invalidOperation("Could not press " + name)
            }
            try await Task.sleep(for: .milliseconds(120))
        }
        func capture(_ name: String) async throws -> Data {
            while pane.displayed != pane.view {
                if let error = pane.problem { throw PolyCoreError.invalidOperation(error) }
                precondition(Date() < deadline, "Preview did not complete")
                try await Task.sleep(for: .milliseconds(100))
            }
            guard let image = pane.image,
                  let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                throw PolyCoreError.invalidOperation("Missing portrait image.")
            }
            precondition(image.width == 512 && image.height == 640 && !pane.changed && !pane.ready)
            try data.write(to: output.appendingPathComponent(name + ".png"))
            print(name, data.count, Date())
            fflush(stdout)
            return data
        }
        if !standalone {
            try await press("orbit")
            precondition(input.objects[pane.camera]?.name == "Front" && pane.orbit != nil)
            pane.orbitDrag(CGSize(width: -70, height: 20))
            pane.orbit?.zoom = 1.25
            precondition(pane.orbit == StudioPortraitOrbit(yaw: 35, pitch: 8, zoom: 1.25))
        }
        let traced = pane.canTracePreview ? try await capture("Traced") : nil
        if traced != nil { try await press("film") }
        precondition(pane.view.quick == .film)
        let film = try await capture("Film")
        precondition(film != traced)
        try await press("scene")
        precondition(pane.view.quick == .scene)
        let plain = try await capture("Scene")
        precondition(plain != film)
        try await press("film")
        let again = try await capture("Again")
        precondition(again == film)
        if let traced {
            try await press("traced")
            let repeatTrace = try await capture("TracedAgain")
            precondition(repeatTrace == traced)
            if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent("Panel.png"))
            }
            try await press("film")
        }
        if !standalone {
            try await press("orbitReset")
            precondition(pane.orbit == StudioPortraitOrbit())
            let front = try await capture("Front")
            precondition(front != film)
            try await press("orbit")
        }
        precondition(pane.orbit == nil && pane.camera == prior)
        panel.contentView = nil
        precondition(!pane.changed && !pane.ready && editor.committedSnapshot.semanticHash() == original)
        precondition(!pane.apply())
        precondition(editor.committedSnapshot.semanticHash() == original)
        print("PASS", source.lastPathComponent, standalone ? "standalone Film, custom grade" : "Film, orbit, reset",
              "cache, camera restore, no edit", original)
    }
}
