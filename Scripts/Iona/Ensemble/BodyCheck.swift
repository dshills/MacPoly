// Exercise the real SwiftUI portrait panel on a disposable copy, offscreen.
import AppKit
import SwiftUI
import PolyCore
import PolyEvaluation
import PolyStorage
@testable import MacPoly

@main @MainActor struct BodyCheck {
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
        let contact = ProcessInfo.processInfo.environment["MACPOLY_CHECK_CONTACT"] == "1"
        let expected = contact ? 53 : 45
        precondition(pane.canAttachBody && pane.keys.count == expected)
        if contact { precondition(pane.photoIndices.count == 4) }
        pane.set(0, pane.values[0] == 0.25 ? 0.5 : 0.25)
        precondition(pane.changed && !pane.canAttachBody)
        let refused = await pane.addBody()
        precondition(!refused && original == editor.committedSnapshot.semanticHash())
        pane.set(0, pane.keys[0].weight)
        precondition(pane.canAttachBody)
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
        while !pane.canAttachBody || find(view, "studio.profile.addBody") == nil {
            precondition(Date() < deadline, pane.problem ?? "Portrait panel did not become ready")
            try await Task.sleep(for: .milliseconds(100))
        }
        guard find(view, "studio.profile.addBody")?.accessibilityPerformPress?() == true else {
            throw PolyCoreError.invalidOperation("The Add body button did not accept the press.")
        }
        print("Pressed Add body", Date()); fflush(stdout)
        while !pane.stale || pane.attachingBody {
            if let error = pane.problem { throw PolyCoreError.invalidOperation(error) }
            precondition(Date() < deadline, "Attachment did not finish")
            try await Task.sleep(for: .milliseconds(100))
        }
        panel.contentView = nil
        let actor = editor.committedSnapshot
        let attached = actor.objects[id]!.kind.meshData!
        let body = actor.objects[id]!.parentID!
        let rig = actor.objects[body]!.kind.meshData!.skinBinding!.skeletonID
        precondition(attached.skinBinding?.skeletonID == rig && actor.grooms.keys.count == scene.grooms.keys.count)
        precondition(attached.shapeKeys == scene.objects[id]!.kind.meshData!.shapeKeys)
        precondition(actor.grooms.keys.allSatisfy { actor.objects[$0]?.kind.meshData?.skinBinding?.skeletonID == rig })
        precondition(actor.objects.values.contains { $0.name == "Cotton • neckline" && !$0.renderVisible && !$0.viewportVisible })
        let digest = actor.semanticHash()
        editor.performUndo()
        precondition(editor.committedSnapshot.semanticHash() == original)
        editor.performRedo()
        precondition(editor.committedSnapshot.semanticHash() == digest)
        _ = try PackageWriter().write(snapshot: editor.committedSnapshot, to: output)
        let saved = try PackageReader().read(at: output)
        precondition(!saved.requiresRepair && saved.snapshot.semanticHash() == digest)
        let reopened = try StudioScenePortrait(DocumentEditorState(initialSnapshot: saved.snapshot))
        precondition(reopened.person == id && reopened.keys.count == expected && !reopened.offersBody)
        if contact {
            let blink = attached.shapeKeys.first { $0.name == "Blink" }!.id
            let correction = attached.shapeKeys.first { $0.name == "Lid contact" }!.id
            let take = saved.snapshot.shownClip!
            var peak = 0.0
            for frame in 0...take.endFrame {
                let pose = AnimationEvaluator.evaluate(snapshot: saved.snapshot, clipID: take.id, frame: frame)
                let w = pose.shapeKeyWeights[blink] ?? 0
                let value = pose.shapeKeyWeights[correction] ?? 0
                precondition(abs(value - (3 + 5.35*w)*w*w*(1-w)) < 1e-10)
                peak = max(peak, value)
            }
            precondition(peak > 0.1)
            print("Reopened body take", take.name, "peak lid correction", peak)
        }
        precondition(reopened.eyes != nil && reopened.skin != nil)
        print("PASS", source.lastPathComponent, "native press, pending edit refusal, grooms, face, rig, undo/redo and reopen")
    }
}
