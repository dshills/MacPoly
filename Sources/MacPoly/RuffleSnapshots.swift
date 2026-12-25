#if DEBUG
import AppKit
import PolyCore
import SwiftUI
import simd

/// Pictures of the panel for ruffles. "ruffle-check" works its commands and counts undo steps.
@MainActor
extension InterfacePicture {
    private static func must(_ condition: Bool, _ what: String) throws {
        guard condition else { throw CheckFailure(description: "Check failed: \(what)") }
        print("CHECKED \(what)")
    }

    private static func dancer(_ pieces: [Ruffle], moves: [HumanMove] = []) -> @MainActor () -> DocumentSnapshot {
        {
            var scene = DocumentSnapshot.makeEmpty(name: "Dancer")
            func run(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
            let id = ObjectID()
            do {
                try run(scene.characterCommand(CharacterBody(.tall, detail: .medium), name: "Hero", objectID: id, moves: .init(moves: moves)).command)
                try run(scene.dressCommand([Garment(.shirt), Garment(.boots)], on: id).command)
                for piece in pieces { try run(scene.ruffleCommand(piece, on: id).command) }
            } catch { print("failed: \(error)") }
            return scene
        }
    }

    private static func checkRuffles(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState
        guard let hero = state.snapshot.objects.values.first(where: { $0.name == "Hero" })?.id else { throw CheckFailure(description: "no hero") }
        _ = state.commit(.selectObjects(ids: [hero]))
        func pause() async throws {
            // An undo step closes when the next event arrives, as it does with a real click.
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(event, atStart: false) }
            try await Task.sleep(for: .milliseconds(500))
        }
        /// The cloth is made in the background.
        func until(_ what: String, _ isDone: () -> Bool) async throws {
            for _ in 0..<240 where !isDone() { try await Task.sleep(for: .milliseconds(250)) }
            try must(isDone(), what)
            try await pause()
        }
        func panel() throws -> RuffleSection {
            guard let object = state.snapshot.objects[hero] else { throw CheckFailure(description: "the hero is gone") }
            return RuffleSection(editor: state, object: object)
        }
        func worn() -> [Ruffle] { state.committedSnapshot.ruffles(on: hero).compactMap { state.committedSnapshot.objects[$0]?.ruffle } }
        let bones = state.snapshot.skeletons.values.first?.joints.count ?? 0
        try panel().add(RuffleStyle.cardSkirt.ruffle.swinging(0.7, 0.35), hero)
        try await until("one click puts on a skirt") { worn().count == 1 }
        try must(Set(state.selection.selectedObjectIDs) == [hero], "the character stays selected")
        try must((state.snapshot.skeletons.values.first?.joints.count ?? 0) > bones, "the skirt gets bones to swing with")
        guard let skirt = state.snapshot.ruffles(on: hero).first else { throw CheckFailure(description: "no skirt") }
        try panel().change(skirt, hero) { $0.symbols = RuffleSection.start(tiers: $0.layers) }
        try await until("symbols can be placed by hand") { worn().first?.symbols.count == 6 }
        try panel().change(skirt, hero) { $0.symbols[0].angle = -90 }
        try await until("a symbol moves to its new place") { worn().first?.symbols.first?.angle == -90 }
        try panel().add(RuffleStyle.overskirt.ruffle, hero)
        try await until("an overskirt joins the skirt") { worn().count == 2 }
        state.performUndo()
        try must(worn().count == 1, "one undo takes the overskirt off")
        try await pause()
        state.performUndo()
        try must(worn().first?.symbols.first?.angle == -50, "one more undo brings the symbol back")
        try await pause()
        state.performUndo()
        try await pause()
        state.performUndo()
        try must(worn().isEmpty && state.snapshot.skeletons.values.first?.joints.count == bones, "undo takes off the skirt and its bones")
    }

    static var rufflePictures: [InterfacePicture] {
        func panel(_ name: String, _ pieces: [Ruffle], _ size: NSSize, light: Bool = false, selecting: String = "Hero", moves: [HumanMove] = [], prepare: (@MainActor (StudioWindowController) async throws -> Void)? = nil) -> InterfacePicture {
            var result = InterfacePicture(name + (light ? "-light" : ""), size: size, appearance: light ? .light : .dark, settle: 12000) { controller in
                let state = controller.macPolyDocument.editorState
                state.stopPlayback()
                for (section, isOpen) in [("Transform", false), ("Modifiers", false), ("Groups", false), ("macpoly.inspector.outfit", false), ("macpoly.inspector.hair", false), ("macpoly.inspector.ruffles", true)] { StudioSectionStore.defaults.set(isOpen, forKey: "macpoly.section.open.\(section)") }
                state.shadingMode = .materialPreview
                _ = state.commit(.selectObjects(ids: state.snapshot.objects.values.filter { $0.name == selecting }.map(\.id)))
                (state.editorCamera.target, state.editorCamera.distance, state.editorCamera.yaw, state.editorCamera.pitch) = ([0, 0.9, 0], 3.0, 0.4, 0.08)
                state.reevaluateScene()
                try await prepare?(controller)
                // The tiles are drawn one after the other.
                if name == "ruffle-panel" { for _ in 0..<240 where RuffleStyle.allCases.contains(where: { StudioThumbnails.shared.isPending("ruffle.\($0.rawValue)") }) { try await Task.sleep(for: .milliseconds(250)) } }
            }
            result.scene = dancer(pieces, moves: moves)
            return result
        }
        let long = NSSize(width: 1280, height: 1500), small = NSSize(width: 1024, height: 700)
        var placed = RuffleStyle.cardSkirt.ruffle
        placed.symbols = RuffleSection.start(tiers: placed.layers)
        return [panel("ruffle-panel-first", [], long), panel("ruffle-panel", [placed], long), panel("ruffle-panel", [placed], long, light: true),
                panel("ruffle-panel-small", [RuffleStyle.cardSkirt.ruffle, RuffleStyle.overskirt.ruffle], small, selecting: "Hero Skirt 2"), panel("ruffle-check", [], small, moves: [.walk], prepare: checkRuffles)]
    }
}
#endif
