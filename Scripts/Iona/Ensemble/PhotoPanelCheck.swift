// Compile like CustomizeCheck.swift with the testable app dylib. Run offscreen with
// input.macpoly, a new output directory, and the original front and profile files.
import AppKit
import SwiftUI
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyStorage
@testable import MacPoly

@main @MainActor struct PhotoPanelCheck {
    static func main() async throws {
        precondition(ProcessInfo.processInfo.environment["MACPOLY_OFFSCREEN"] == "1")
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        let args = CommandLine.arguments
        precondition(args.count == 5, "input.macpoly newDirectory front.jpg profile.jpg")
        let input = URL(fileURLWithPath: args[1]), output = URL(fileURLWithPath: args[2])
        let front = URL(fileURLWithPath: args[3]), side = URL(fileURLWithPath: args[4])
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        let scene = try PackageReader().read(at: input).snapshot
        let original = scene.semanticHash()
        let editor = DocumentEditorState(initialSnapshot: scene)
        let pane = try StudioScenePortrait(editor)
        let id = pane.person
        let base = pane.values
        precondition(pane.isStudy && pane.supportsPhotos && pane.baseCount == 45 && pane.photoIndices.isEmpty)
        precondition(pane.photoConflict == nil && !pane.changed)
        pane.photoPage = true

        // These URLs enter at the two NSOpenPanel completions. Reject swapped
        // views, and never silently refit with an old file after a failed replace.
        await pane.loadPhoto(side, side: false)
        await pane.loadPhoto(front, side: true)
        precondition(pane.canFit)
        await pane.fitPhotos()
        precondition(!pane.changed && pane.photoError != nil && !pane.ready)
        await pane.loadPhoto(input.appending(path: "manifest.json"), side: false)
        precondition(pane.frontPhoto == nil && pane.photoError != nil && !pane.canFit)
        await pane.loadPhoto(front, side: false)
        await pane.loadPhoto(side, side: true)
        precondition(pane.canFit && pane.pendingPhotos && !pane.ready)
        let sculpt = pane.keys.firstIndex { $0.name == "Nose projection" }!
        let amount = base[sculpt] == 0.25 ? 0.125 : 0.25
        pane.set(sculpt, amount)
        pane.locked.insert(sculpt)

        let host = NSHostingView(rootView: StudioScenePortraitView(portrait: pane, owner: nil))
        let panel = NSWindow(contentRect: NSRect(x: -12000, y: -12000, width: 810, height: 608),
                             styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        defer { panel.close() }
        host.layoutSubtreeIfNeeded()
        let deadline = Date().addingTimeInterval(300)
        func pause(_ action: String) async throws {
            if let error = pane.problem ?? pane.photoError { throw PolyCoreError.invalidOperation(error) }
            guard Date() < deadline else { throw PolyCoreError.invalidOperation("Timeout waiting for " + action) }
            try await Task.sleep(for: .milliseconds(100))
        }
        func find(_ control: String, pressing: Bool = false) -> AnyObject? {
            var seen = Set<ObjectIdentifier>(), pending: [AnyObject] = [host]
            while let node = pending.popLast() {
                guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
                if node.accessibilityIdentifier?() == "studio.profile." + control,
                   !pressing || node.accessibilityPerformPress?() == true { return node }
                pending += (node.accessibilityChildren?() ?? []).map { $0 as AnyObject }
                pending += (node as? NSView)?.subviews ?? []
            }
            return nil
        }
        func press(_ control: String) async throws {
            try await pause(control)
            guard find(control, pressing: true) != nil else {
                throw PolyCoreError.invalidOperation("Cannot press " + control)
            }
            try await Task.sleep(for: .milliseconds(150))
        }
        func capture(_ name: String) async throws -> Data {
            try await pause("display")
            host.layoutSubtreeIfNeeded()
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: rep)
            let bytes = rep.representation(using: .png, properties: [:])!
            try bytes.write(to: output.appending(path: name + ".png"))
            return bytes
        }
        func review(_ name: String) async throws {
            while !pane.ready { try await pause("preview") }
            let image = pane.image, view = pane.view
            let limit = Date().addingTimeInterval(8)
            while find("compareLayout") == nil && Date() < limit { try await pause("registration") }
            guard let divider = find("divider") else {
                throw PolyCoreError.invalidOperation("No aligned divider for " + name)
            }
            let centered = try await capture(name)
            guard divider.accessibilityPerformIncrement?() == true else {
                throw PolyCoreError.invalidOperation("Cannot adjust " + name + " divider")
            }
            let swept = try await capture(name + "Sweep")
            precondition(centered != swept)
            try await press("compareLayout")
            precondition(find("divider") == nil)
            _ = try await capture(name + "Pair")
            try await press("compareLayout")
            precondition(find("divider") != nil)
            precondition(image != nil && pane.image === image && pane.view == view && pane.ready)
        }

        try await press("fit")
        while pane.loading || pane.pendingPhotos { try await pause("fit") }
        let eyes = pane.baseCount
        precondition(pane.keys.suffix(4).map(\.name) == StudioPhotoFit.names)
        precondition(pane.values[sculpt] == amount && pane.values.suffix(4).elementsEqual([1,1,1,1]))
        try await press("lock.\(eyes)")
        try await press("base")
        precondition(!pane.canFit && pane.values.suffix(4).elementsEqual([1,0,0,0]))
        await pane.fitPhotos()
        precondition(pane.values.suffix(4).elementsEqual([1,0,0,0]))
        try await press("lock.\(eyes)")
        pane.set(eyes, 0.625)
        pane.set(eyes, 1.01)
        precondition(pane.values[eyes] == 0.625)
        try await press("resetFit")
        precondition(pane.values.suffix(4).allSatisfy { $0 == 0 } && pane.values[sculpt] == amount)
        try await press("full")
        try await press("original")
        precondition(!pane.ready && pane.view.weights == base + [0,0,0,0])
        try await press("original")
        // Leave the resulting file at full strength for direct host comparisons.
        pane.locked.remove(sculpt)
        pane.set(sculpt, base[sculpt])
        precondition(pane.values == base + [1,1,1,1])
        try await press("compareSide")
        try await review("Profile")
        try await press("compareFront")
        try await review("Front")
        precondition(editor.committedSnapshot.semanticHash() == original)
        try await press("apply")
        while !pane.stale { try await pause("apply") }
        panel.contentView = nil
        precondition(!pane.canFit && !pane.ready)
        let edited = editor.committedSnapshot
        let before = scene.objects[id]!.kind.meshData!, after = edited.objects[id]!.kind.meshData!
        precondition(after.shapeKeys.count == before.shapeKeys.count + 4)
        precondition(after.shapeKeys.dropLast(4).elementsEqual(before.shapeKeys))
        precondition(after.shapeKeys.suffix(4).map(\.id) == StudioPhotoFit.ids(id))
        precondition(after.shapeKeys.suffix(4).allSatisfy { $0.weight == 1 && !$0.vertexDeltas.isEmpty })
        precondition(after.skinBinding == before.skinBinding && scene.meshes == edited.meshes)
        precondition(scene.grooms == edited.grooms && scene.skeletons == edited.skeletons && scene.clips == edited.clips)
        precondition(scene.referencePictures == edited.referencePictures && scene.images == edited.images)
        let digest = edited.semanticHash()
        editor.performUndo()
        precondition(editor.committedSnapshot.semanticHash() == original)
        editor.performRedo()
        precondition(editor.committedSnapshot.semanticHash() == digest)
        let file = output.appending(path: "native.macpoly")
        _ = try PackageWriter().write(snapshot: editor.committedSnapshot, to: file)
        let saved = try PackageReader().read(at: file)
        precondition(!saved.requiresRepair && saved.snapshot.semanticHash() == digest)
        let reopenedEditor = DocumentEditorState(initialSnapshot: saved.snapshot)
        let reopened = try StudioScenePortrait(reopenedEditor)
        precondition(reopened.photoPage && reopened.values == pane.values && !reopened.changed)
        precondition(reopened.frontPhoto == nil && reopened.sidePhoto == nil)
        precondition(reopened.proportions == pane.proportions && reopened.fittedHair == pane.fittedHair)
        precondition(reopened.offersActing == pane.offersActing && reopened.eyes == pane.eyes)

        // Refit a reopened project without appending duplicate sliders or
        // allowing unseen geometry to be committed.
        await reopened.loadPhoto(front, side: false)
        await reopened.loadPhoto(side, side: true)
        reopened.set(eyes, 0.375)
        await reopened.fitPhotos()
        precondition(reopened.photoError == nil && reopened.values == pane.values)
        precondition(reopened.photoIndices.count == 4 && reopened.changed && !reopened.ready)
        precondition(reopenedEditor.committedSnapshot.semanticHash() == digest)

        // A muted artist shape with a photo ID blocks replacement, not unrelated edits.
        var keys = after.shapeKeys
        keys[keys.count - 1].isMuted = true
        let conflict = DocumentCommand.setShapeKeys(objectID: id, keys: keys, label: "Mute photo jaw")
        let changed = try DocumentReducer.apply(command: conflict, to: saved.snapshot, selection: .init()).get().snapshot
        let conflictEditor = DocumentEditorState(initialSnapshot: changed)
        let blocked = try StudioScenePortrait(conflictEditor)
        precondition(blocked.photoConflict != nil && blocked.photoIndices.isEmpty && !blocked.canChoosePhoto)
        blocked.set(sculpt, amount)
        precondition(blocked.changed && blocked.values[sculpt] == amount)
        precondition(conflictEditor.committedSnapshot.semanticHash() == changed.semanticHash())
        print("PASS", input.lastPathComponent, "front and side fit, locks, aligned divider, full views, apply, undo, redo, reopen and conflict", digest)
    }
}
