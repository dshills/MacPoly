// Exercise the real SwiftUI portrait panel on a disposable copy, offscreen.
import AppKit
import SwiftUI
import PolyCore
import PolyEvaluation
import PolyStorage
@testable import MacPoly

@main @MainActor struct CustomizeCheck {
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
        precondition(pane.proportions != nil && pane.complexion != nil)
        pane.setProportion(\.hips, 0.5)
        pane.setComplexion(\.skinTone, -0.5)
        precondition(pane.changed && !pane.ready && !pane.apply())
        pane.resetProportions()
        pane.resetSkin()
        pane.setProportion(\.waist, 1.25)
        pane.setComplexion(\.age, .nan)
        precondition(!pane.changed && original == editor.committedSnapshot.semanticHash())
        let nose = pane.keys.firstIndex(where: { $0.name == "Nose projection" })!
        let amount = pane.values[nose] == -0.25 ? -0.375 : -0.25
        pane.set(nose, amount)
        pane.page = .body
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
        for key in ["shoulders", "chest", "waist", "hips"] { try await waitFor("studio.profile.body." + key) }
        pane.setProportion(\.shoulders, 0.25)
        pane.setProportion(\.chest, -0.125)
        pane.setProportion(\.waist, -0.375)
        pane.setProportion(\.hips, 0.25)
        pane.page = .skin
        try await waitFor("studio.profile.skin.age")
        try await waitFor("studio.profile.skin.skinTone")
        pane.setComplexion(\.age, 0.375)
        pane.setComplexion(\.skinTone, -0.125)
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
        precondition(actor.skeletons == scene.skeletons && actor.grooms.keys.count == scene.grooms.keys.count)
        precondition(PortraitProportions(in: actor, portrait: id) == pane.proportions)
        precondition(PortraitComplexion(in: actor, portrait: id) == pane.complexion)
        var expected = scene.objects[id]!.kind.meshData!.shapeKeys
        let index = expected.firstIndex { $0.id == pane.keys[nose].id }!
        expected[index].weight = amount
        precondition(actor.objects[id]!.kind.meshData!.shapeKeys.prefix(expected.count).elementsEqual(expected))
        let digest = actor.semanticHash()
        let age = actor.objects[id]!.kind.meshData!.shapeKeys.first { $0.name == "Portrait age" }!
        editor.setShapeKeyWeight(objectID: id, shapeKeyID: age.id, weight: -0.5)
        precondition(editor.committedSnapshot.semanticHash() == digest)
        editor.performUndo()
        precondition(editor.committedSnapshot.semanticHash() == original)
        editor.performRedo()
        precondition(editor.committedSnapshot.semanticHash() == digest)
        _ = try PackageWriter().write(snapshot: editor.committedSnapshot, to: output)
        let saved = try PackageReader().read(at: output)
        precondition(!saved.requiresRepair && saved.snapshot.semanticHash() == digest)
        let reopened = try StudioScenePortrait(DocumentEditorState(initialSnapshot: saved.snapshot))
        precondition(reopened.person == id && reopened.keys.count == 45 && !reopened.offersBody)
        precondition(reopened.eyes != nil && reopened.skin != nil)
        precondition(reopened.proportions == pane.proportions && reopened.complexion == pane.complexion)
        var next = reopened.proportions!
        next.chest = 0.35
        _ = try next.command(in: saved.snapshot, portrait: id)
        var look = reopened.complexion!
        look.age = -0.5
        _ = try look.command(in: saved.snapshot, portrait: id)
        print("PASS", source.lastPathComponent, "six controls, refusal, preview, apply, undo, redo and reopen", digest)
    }
}
