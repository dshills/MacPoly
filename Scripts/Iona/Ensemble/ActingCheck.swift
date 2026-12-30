// Exercise the real SwiftUI portrait panel on a disposable copy, offscreen.
import AppKit
import SwiftUI
import PolyCore
import PolyEvaluation
import PolyStorage
@testable import MacPoly

@main @MainActor struct ActingCheck {
    static func main() async throws {
        precondition(ProcessInfo.processInfo.environment["MACPOLY_OFFSCREEN"] == "1")
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        let args = CommandLine.arguments
        let source = URL(fileURLWithPath: args[1])
        let output = URL(fileURLWithPath: args[2])
        precondition(!FileManager.default.fileExists(atPath: output.path))
        let scene = try PackageReader().read(at: source).snapshot
        let original = scene.semanticHash()
        let editor = DocumentEditorState(initialSnapshot: scene)
        let pane = try StudioScenePortrait(editor)
        let id = pane.person
        precondition(!pane.offersBody && pane.keys.count == 45)
        precondition(pane.offersActing)
        pane.updateActing { $0.glance = .nan }
        precondition(!pane.changed)
        pane.page = .acting
        pane.frame = 38
        pane.updateActing { $0.speech = "0 XX" }
        await pane.preview(pane.view)
        precondition(pane.problem != nil && !pane.ready && !pane.apply())
        pane.updateActing { $0 = PortraitActing() }
        precondition(!pane.changed && original == editor.committedSnapshot.semanticHash())
        if let close = pane.cameras.first(where: { scene.objects[$0]?.name == "Portrait • motion" }) {
            pane.camera = close
        }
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
        for key in ["glance", "blink", "smile", "breath", "speech", "example"] {
            try await waitFor("studio.profile.acting." + key)
        }
        pane.updateActing {
            $0.glance = 0.625
            $0.blink = 1
            $0.breath = 0.75
            $0.smile = 0.875
        }
        precondition(find(view, "studio.profile.acting.example")?.accessibilityPerformPress?() == true)
        while pane.acting.speech != SpeechCues.example {
            precondition(Date() < deadline, "The example did not load")
            try await Task.sleep(for: .milliseconds(100))
        }
        pane.comparing = true
        precondition(pane.view.acting == PortraitActing() && !pane.ready)
        pane.comparing = false
        while !pane.ready {
            if let error = pane.problem { throw PolyCoreError.invalidOperation(error) }
            precondition(Date() < deadline, "Preview did not complete")
            try await Task.sleep(for: .milliseconds(100))
        }
        precondition(editor.committedSnapshot.semanticHash() == original)
        guard find(view, "studio.profile.apply")?.accessibilityPerformPress?() == true else {
            throw PolyCoreError.invalidOperation("The Apply button did not accept the press.")
        }
        while !pane.stale {
            precondition(Date() < deadline, "Apply did not finish")
            try await Task.sleep(for: .milliseconds(100))
        }
        panel.contentView = nil
        let actor = editor.committedSnapshot
        guard let take = actor.shownClip, take.id != scene.shownClip?.id,
              actor.clips.count == scene.clips.count + 1 else {
            throw PolyCoreError.invalidOperation("The performance did not select a new take.")
        }
        for (key, value) in scene.clips { precondition(actor.clips[key] == value) }
        let mouth = actor.objects[id]!.kind.meshData!.shapeKeys
        for name in ["Speech spread", "Speech round", "Jaw open", "Blink", "Smile"] {
            let shape = mouth.first { $0.name == name }!
            precondition(take.tracks.contains { $0.target == .shapeKeyWeight(id, shape.id) })
        }
        let body = actor.objects[id]!.parentID!
        // Selecting a take remembers it on the rig carrier. All bind data,
        // joint properties, object identities and groom resources stay exact.
        let rig = scene.objects[body]!.kind.meshData!.skinBinding!.skeletonID
        var expected = scene.skeletons
        expected[rig]?.carrier?.clipID = take.id
        precondition(actor.skeletons == expected && actor.grooms == scene.grooms)
        let tracks = take.tracks.filter {
            guard case .shapeKeyWeight(let owner, let key) = $0.target else { return false }
            return key == PortraitCut.breathID(on: owner)
        }
        precondition(tracks.count >= 2 && tracks.contains { $0.target.objectID == body })
        let digest = actor.semanticHash()
        editor.performUndo()
        precondition(editor.committedSnapshot.semanticHash() == original)
        editor.performRedo()
        precondition(editor.committedSnapshot.semanticHash() == digest)
        _ = try PackageWriter().write(snapshot: editor.committedSnapshot, to: output)
        let saved = try PackageReader().read(at: output)
        precondition(!saved.requiresRepair && saved.snapshot.semanticHash() == digest)
        let reopened = try StudioScenePortrait(DocumentEditorState(initialSnapshot: saved.snapshot))
        precondition(reopened.person == id && reopened.keys.count == 45 && !reopened.offersBody)
        precondition(reopened.offersActing && !reopened.changed)
        precondition(saved.snapshot.shownClip?.id == take.id)
        print("PASS", source.lastPathComponent, "new take, refusal, preview, speech, apply, undo, redo and reopen", digest)
    }
}
