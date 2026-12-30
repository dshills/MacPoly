// Exercise the real SwiftUI portrait panel on a disposable copy, offscreen.
import AppKit
import SwiftUI
import PolyCore
import PolyAutomation
import PolyEvaluation
import PolyStorage
@testable import MacPoly

@main @MainActor struct StyleCheck {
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
        let id = try StudioScenePortrait(editor).person
        let body = input.objects[id]!.parentID!
        var cut = PortraitProportions(in: input, portrait: id)!
        cut.shoulders = -0.55
        cut.chest = -0.25
        cut.waist = -0.15
        cut.hips = -0.4
        let command = try cut.command(in: input, portrait: id)
        precondition(editor.sharing.run(command, in: editor))
        func dress(_ recipe: OutfitRequest) throws {
            let before = editor.committedSnapshot
            let pieces = try recipe.wardrobe(from: before.wardrobe(on: body))
            editor.dress(body, in: pieces, from: before, selecting: id, inBackground: false)
            precondition(editor.committedSnapshot.wardrobe(on: body).count == pieces.count)
        }
        var base = OutfitRequest()
        base.pieces = [.trousers, .boots]
        base.bootShape = .soft
        try dress(base)
        var shirt = OutfitRequest()
        shirt.pieces = [.shirt]
        shirt.sleeves = 0.28
        shirt.length = 1
        shirt.looseness = 0.12
        func rgb(_ a: Double, _ b: Double, _ c: Double) -> SIMD3<Double> {
            func linear(_ x: Double) -> Double { pow((x / 255 + 0.055) / 1.055, 2.4) }
            return [linear(a), linear(b), linear(c)]
        }
        shirt.color = rgb(52, 72, 98)
        shirt.trim = rgb(37, 49, 64)
        try dress(shirt)
        let scene = editor.committedSnapshot
        let original = scene.semanticHash()
        let pane = try StudioScenePortrait(editor)
        precondition(pane.person == id && pane.fittedHair?.hosts.count == 4 && pane.offersActing)
        pane.page = .hair
        pane.frame = 24
        pane.setBreeze(2)
        precondition(!pane.changed)
        pane.updateHair { $0.children = 5 }
        await pane.preview(pane.view)
        precondition(pane.problem != nil && !pane.ready && !pane.apply())
        pane.updateHair { $0 = pane.initialHair! }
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
        for key in ["children", "clump", "frizz", "luster", "breeze", "reset"] {
            try await waitFor("studio.profile.groom." + key)
        }
        pane.updateHair { $0.frizz = 0.5 }
        pane.setBreeze(-0.25)
        try await Task.sleep(for: .milliseconds(200))
        precondition(find(view, "studio.profile.groom.reset")?.accessibilityPerformPress?() == true)
        while pane.changed {
            precondition(Date() < deadline, "Reset did not restore the groom")
            try await Task.sleep(for: .milliseconds(100))
        }
        pane.updateHair {
            $0.clump = 0.325
            $0.luster = 0.72
            $0.children = 3
        }
        pane.setBreeze(0.75)
        pane.comparing = true
        precondition(pane.view.fittedHair == pane.initialHair && pane.view.breeze == 0 && !pane.ready)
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
        let hair = PortraitHair(in: actor, portrait: id)!
        precondition(hair.hosts == pane.initialHair!.hosts && hair.frizz == pane.initialHair!.frizz)
        precondition(abs(hair.clump - 0.325) < 1e-6 && abs(hair.luster - 0.72) < 1e-6 && hair.children == 3)
        for host in hair.hosts { precondition(actor.grooms[host]?.guides == scene.grooms[host]?.guides) }
        let wind = actor.propertyAnimation!.curves.first {
            $0.clipID == take.id && $0.target.key == "studio.portrait.breeze.v1"
        }!
        precondition(wind.keys.count == 7 && wind.keys[1].value == .scalar(0.75))
        precondition(actor.wardrobe(on: body) == scene.wardrobe(on: body))
        let rig = scene.objects[body]!.kind.meshData!.skinBinding!.skeletonID
        var expected = scene.skeletons
        expected[rig]?.carrier?.clipID = take.id
        precondition(actor.skeletons == expected)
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
        precondition(reopened.fittedHair == hair && !reopened.changed)
        precondition(saved.snapshot.shownClip?.id == take.id)
        print("PASS", source.lastPathComponent, "wardrobe, refusal, preview, reset, groom, breeze, apply, undo, redo and reopen", digest)
    }
}
