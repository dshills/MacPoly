// Compile like body-dynamics-panel.swift in Scripts/render-anatomy-review.sh --panel.
// Run with a disposable output directory and optional --study. This only drives our offscreen SwiftUI tree.
import AppKit
import SwiftUI
import PolyCore
import PolyEvaluation
@testable import MacPoly

@main @MainActor struct StrandControlsCheck {
    static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let listening = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        app.accessibilitySetValue(true, forAttribute: listening)
        defer { app.accessibilitySetValue(false, forAttribute: listening) }
        let session = CharacterStudioSession()
        defer { session.stop() }
        session.section = .hair
        session.recipe = StudioCharacter(.mira)
        session.recipe[groom: "Side Locks"].setLocked(true, guides: [0])
        let study = CommandLine.arguments.dropFirst(2).contains("--study")
        if study {
            session.recipe.face = FaceShape()
            session.recipe.portraitMaterials = true
            session.recipe.portraitStudy = true
        }
        let original = session.recipe
        precondition(original.version == (study ? 9 : 6) && original.strandHair == nil)
        let content = VStack(alignment: .leading, spacing: 15) {
            StudioStrandControls(session: session)
        }.frame(width: 292, alignment: .leading).padding(17)
            .background(Color(nsColor: .windowBackgroundColor)).preferredColorScheme(.dark)
        let host = NSHostingView(rootView: content)
        let panel = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 326, height: 460),
                             styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        defer { panel.close() }
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        func act(_ key: String, increment: Bool = false) async throws {
            try await Task.sleep(for: .milliseconds(150))
            panel.setContentSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
            var pending: [AnyObject] = [host], seen = Set<ObjectIdentifier>()
            while let node = pending.popLast() {
                guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
                if node.accessibilityIdentifier?() == "studio." + key {
                    let done = increment ? node.accessibilityPerformIncrement?() : node.accessibilityPerformPress?()
                    guard done == true else { continue }
                    // Exercise controls and history without running a background render.
                    session.stop()
                    try await Task.sleep(for: .milliseconds(100))
                    return
                }
                pending += (node.accessibilityChildren?() ?? []).map { $0 as AnyObject }
                pending += (node as? NSView)?.subviews ?? []
            }
            throw PolyCoreError.invalidOperation("Could not operate \(key).")
        }

        try await act("strands")
        precondition(session.recipe.strandHair == StudioCharacter.StrandHair() && session.recipe.version == (study ? 10 : 8))
        let fields: [(String, KeyPath<StudioCharacter.StrandHair, Double>)] = [
            ("Length", \.length), ("Density", \.density), ("Wind response", \.windResponse),
            ("Scalp coverage", \.scalpCoverage)
        ]
        for (title, field) in fields {
            let before = session.recipe
            try await act("control." + title, increment: true)
            let after = session.recipe
            precondition(after.strandHair![keyPath: field] > before.strandHair![keyPath: field], title)
            session.undo()
            precondition(session.recipe == before, title)
            session.redo()
            precondition(session.recipe == after, title)
            session.stop()
        }
        let edited = session.recipe
        try await act("strands.side")
        precondition(session.angle == 90 && session.portrait)
        try await act("strands.play")
        precondition(session.animated && session.recipe == edited)
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: output.appending(path: "strands.png"))
        }
        let file = output.appending(path: "StrandControls.mpcharacter")
        try edited.encoded().write(to: file, options: .withoutOverwriting)
        let reopened = try StudioCharacter.read(Data(contentsOf: file))
        precondition(reopened == edited)
        try await act("strands")
        precondition(session.recipe == original)
        session.undo()
        precondition(session.recipe == edited)
        session.redo()
        precondition(session.recipe == original)
        print("PASS Windblown strands, four sliders, profile, motion dispatch, v\(edited.version) reopen, undo/redo and original locked v\(original.version) cut.")
    }
}
