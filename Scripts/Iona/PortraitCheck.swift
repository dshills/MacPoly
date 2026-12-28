// Offscreen integration check. Arguments are a read-only Iona project and a scratch directory.
import AppKit
import SwiftUI
import PolyCore
import PolyStorage
import PolyExchange
@testable import MacPoly

@main @MainActor struct PortraitCheck {
    static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let listening = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        app.accessibilitySetValue(true, forAttribute: listening)
        defer { app.accessibilitySetValue(false, forAttribute: listening) }
        let input = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let copy = output.appending(path: "native.macpoly")
        precondition(!FileManager.default.fileExists(atPath: copy.path))
        let scene = try PackageReader().read(at: input).snapshot
        let editor = DocumentEditorState(initialSnapshot: scene)
        let portrait = try StudioScenePortrait(editor)
        let photos = CommandLine.arguments.count == 5
        if photos {
            // Supply the file URLs at the same boundary used by the two
            // NSOpenPanel completions. No precomputed marks enter the session.
            portrait.photoPage = true
            let front = URL(fileURLWithPath: CommandLine.arguments[3])
            let side = URL(fileURLWithPath: CommandLine.arguments[4])
            await portrait.loadPhoto(input.appending(path: "manifest.json"), side: false)
            precondition(portrait.photoError != nil && !portrait.canFit)
            await portrait.loadPhoto(side, side: false)
            precondition(!portrait.canFit)
            await portrait.loadPhoto(front, side: true)
            await portrait.fitPhotos()
            precondition(!portrait.changed && portrait.photoError != nil && !portrait.ready)
            await portrait.loadPhoto(front, side: false)
            await portrait.loadPhoto(side, side: true)
            precondition(portrait.canFit && !portrait.ready)
        }
        let initial = portrait.values
        precondition(initial.count == 4 && initial.prefix(3).elementsEqual([1.0, 1.0, 0.2]))
        precondition(abs(initial[3] - 189.3791411514164) < 1e-8)
        let proposed = [0.7, 0.9, 0.6, 202.5]
        precondition(portrait.name == "Iona" && portrait.values == initial && !portrait.changed)
        let original = scene.semanticHash()
        let host = NSHostingView(rootView: StudioScenePortraitView(portrait: portrait))
        let panel = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 855, height: 712),
                             styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        defer { panel.close() }
        host.layoutSubtreeIfNeeded()
        func capture(_ label: String) async throws {
            let start = Date()
            for _ in 0..<1200 {
                try await Task.sleep(for: .milliseconds(100))
                if let message = portrait.problem { throw PolyCoreError.invalidOperation(message) }
                if portrait.displayed == portrait.view { break }
            }
            guard portrait.displayed == portrait.view, let image = portrait.image else {
                throw PolyCoreError.invalidOperation("Portrait did not finish.")
            }
            try await Task.sleep(for: .milliseconds(250))
            host.layoutSubtreeIfNeeded()
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: output.appending(path: label + ".png"))
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
                .write(to: output.appending(path: label + "-render.png"))
            print(label, portrait.view, Date().timeIntervalSince(start))
            fflush(nil)
        }
        func press(_ id: String) async throws {
            var seen = Set<ObjectIdentifier>()
            var pending: [AnyObject] = [host]
            while let node = pending.popLast() {
                guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
                if node.accessibilityIdentifier?() == "studio.profile." + id,
                   node.accessibilityPerformPress?() == true {
                    try await Task.sleep(for: .milliseconds(150))
                    return
                }
                pending += (node.accessibilityChildren?() ?? []).map { $0 as AnyObject }
                pending += (node as? NSView)?.subviews ?? []
            }
            throw PolyCoreError.invalidOperation("Missing control " + id)
        }
        if photos {
            try await capture("Import")
            try await press("fit")
            for _ in 0..<600 where portrait.loading { try await Task.sleep(for: .milliseconds(100)) }
            if let error = portrait.photoError { throw PolyCoreError.invalidOperation(error) }
            precondition(portrait.photoIndices.count == 4 && portrait.values == initial + [1,1,1,1])
            try await capture("Fit")
            try await press("lock.4")
            try await press("base")
            precondition(!portrait.canFit && portrait.values == initial + [1,0,0,0])
            try await press("lock.4")
            try await press("full")
            try await press("original")
            precondition(!portrait.ready && portrait.view.weights == initial + [0,0,0,0])
            try await press("original")
            portrait.camera = portrait.cameras.first { scene.objects[$0]?.name.hasSuffix("Face") == true }!
            try await press("refine")
            try await capture("Fitted")
            precondition(portrait.ready && editor.committedSnapshot.semanticHash() == original)
            try await press("apply")
            let fitted = editor.committedSnapshot
            let first = scene.objects[portrait.person]!.kind.meshData!
            let current = fitted.objects[portrait.person]!.kind.meshData!
            let extra = current.shapeKeys.suffix(4)
            precondition(extra.map(\.name) == StudioPhotoFit.names)
            precondition(Array(current.shapeKeys.dropLast(4)) == first.shapeKeys)
            precondition(scene.meshes == fitted.meshes && scene.skeletons == fitted.skeletons)
            precondition(first.skinBinding == current.skinBinding && fitted.clips == scene.clips)
            precondition(fitted.images == scene.images && fitted.referencePictures == scene.referencePictures)
            let touched = Set(extra.flatMap { $0.vertexDeltas.keys })
            print("Vertices moved", touched.count, "of", scene.meshes[first.meshID]!.vertexCount)
            let result = fitted.semanticHash()
            editor.performUndo()
            precondition(editor.committedSnapshot.semanticHash() == original)
            editor.performRedo()
            precondition(editor.committedSnapshot.semanticHash() == result)
            _ = try PackageWriter().write(snapshot: fitted, to: copy)
            let reopened = try PackageReader().read(at: copy).snapshot
            precondition(reopened.semanticHash() == result)
            let again = try StudioScenePortrait(DocumentEditorState(initialSnapshot: reopened))
            precondition(again.frontPhoto == nil && again.sidePhoto == nil && again.photoPage)
            precondition(again.values == initial + [1,1,1,1])
            print("PASS • native photo import, comparison, locks, apply, undo, redo and reopen", result)
            fflush(nil)
            // Separate automation fixture. A script can only use pictures
            // the author has already imported into the scene.
            let photos = try zip(["Front", "Side"], CommandLine.arguments.suffix(2)).map { name, path in
                let image = try ReferenceImageFile.load(from: URL(fileURLWithPath: path))
                return (ReferencePicture(name: name, imageID: image.id, size: SIMD2(1,1), isVisible: false), image)
            }
            let add = try ReferencePicture.add(photos, in: scene)
            let fixture = try DocumentReducer.apply(command: add, to: scene, selection: .init()).get().snapshot
            _ = try PackageWriter().write(snapshot: fixture, to: output.appending(path: "references.macpoly"))
            return
        }
        try await capture("Raster")
        try await press("refine")
        precondition(portrait.refined)
        try await capture("Studio")
        portrait.set(3, 183)
        portrait.set(3, 211)
        portrait.set(3, .nan)
        precondition(portrait.values == initial)
        portrait.set(3, 210)
        try await capture("Depth")
        try await press("refine")
        try await capture("Long")
        try await press("lock.3")
        portrait.set(3, 184)
        portrait.set(1, 0.75)
        try await press("lock.1")
        portrait.set(1, 0)
        portrait.set(0, 0)
        try await press("reset")
        precondition(portrait.values == [1, 0.75, initial[2], 210])
        try await press("lock.3")
        try await press("lock.1")
        portrait.reset()
        portrait.set(2, .nan)
        portrait.set(2, 1.2)
        precondition(portrait.values == initial)
        for i in proposed.indices { portrait.set(i, proposed[i]) }
        try await press("original")
        precondition(portrait.view.weights == initial && !portrait.ready)
        try await press("original")
        precondition(portrait.view.weights == proposed)
        try await capture("Edited")
        let raster = portrait.image
        try await press("original")
        try await capture("Before")
        try await press("original")
        // The identical image instance must be available without a render.
        precondition(portrait.image === raster && portrait.displayed == portrait.view)
        try await press("refine")
        try await capture("Sculpt")
        portrait.camera = portrait.cameras.first { scene.objects[$0]?.name.hasSuffix("Face") == true }!
        portrait.frame = 80
        try await capture("Smile")
        precondition(editor.committedSnapshot.semanticHash() == original && portrait.ready)
        let pending = try StudioScenePortrait(editor)
        try await press("apply")
        let edited = editor.committedSnapshot
        let after = try StudioScenePortrait(editor)
        precondition(after.values.count == proposed.count && zip(after.values, proposed).allSatisfy { abs($0 - $1) < 1e-8 } && pending.stale && !pending.apply())
        let result = edited.semanticHash()
        precondition(result != original)
        editor.performUndo()
        precondition(editor.committedSnapshot.semanticHash() == original)
        editor.performRedo()
        precondition(editor.committedSnapshot.semanticHash() == result)
        _ = try PackageWriter().write(snapshot: edited, to: copy)
        let reopened = try PackageReader().read(at: copy).snapshot
        precondition(reopened.semanticHash() == result)
        print("PASS • preview, locks, reset, original, apply, stale edit, undo/redo and reopen", result)
    }
}
