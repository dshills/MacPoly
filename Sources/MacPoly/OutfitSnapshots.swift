#if DEBUG
import AppKit
import PolyCore
import PolyEvaluation
import SwiftUI
import simd

/// Pictures of one outfit on every body.
@MainActor
extension InterfacePicture {
    private static func dressed(_ detail: CharacterBody.Detail, turn: Double, pieces: [Garment.Kind] = [.shirt, .trousers], move: HumanMove? = nil, share: Double = 0) -> @MainActor () -> DocumentSnapshot {
        {
            var scene = DocumentSnapshot.makeEmpty(name: "Outfits")
            func run(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
            for (i, build) in CharacterBody.Build.allCases.enumerated() {
                do {
                    let id = ObjectID()
                    let made = try scene.characterCommand(CharacterBody(build, detail: detail), name: build.title, objectID: id, at: [Double(i - 2) * (move == nil ? 1.25 : 0.95), 0, 0], turn: turn, moves: .init(moves: move.map { [$0] } ?? []))
                    try run(made.command)
                    try run(scene.hairCommand(HairStyle(HairStyle.Cut.allCases[[1, 6, 3, 0, 4][i]], color: HairSample.colors[(i * 2 + 1) % HairSample.colors.count].color), on: id).command)
                    try run(scene.dressCommand(pieces.map { Garment($0) }, on: id).command)
                    if let clip = made.moves.first?.clipID, let rig = scene.objects[id]?.kind.meshData?.skinBinding?.skeletonID, let length = scene.clips[clip]?.endFrame {
                        // Everybody stands still in the same moment of the move, because only one clip plays at a time.
                        let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: clip, frame: Int(Double(length) * share))
                        for bone in scene.skeletons[rig]?.joints ?? [] {
                            var place = bone.restLocalTransform
                            place.translation = pose.jointTranslations[bone.id] ?? place.translation
                            place.rotation = pose.jointRotations[bone.id] ?? place.rotation
                            scene.skeletons[rig]?.poseOverrides[bone.id] = place
                        }
                        scene.skeletons[rig]?.ikConstraints = []
                    }
                } catch { print("OUTFIT \(build): \(error)") }
            }
            scene.renderSettings.activeClipID = nil
            return scene
        }
    }

    private static var drawnPicture: InterfacePicture {
        var result = InterfacePicture("outfit-drawn", size: NSSize(width: 2560, height: 1440), appearance: .dark, settle: 6000) { controller in
            let state = controller.macPolyDocument.editorState
            state.stopPlayback()
            state.shadingMode = .materialPreview
            _ = state.commit(.selectObjects(ids: []))
            state.editorCamera.target = [0, 0.95, 0]
            state.editorCamera.distance = 5.2
            state.editorCamera.yaw = 0
            state.editorCamera.pitch = 0.08
            state.reevaluateScene()
        }
        result.scene = drawnOutfits
        return result
    }

    /// Clothes on figures with a drawn face, in every ready outfit.
    private static func drawnOutfits() -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeEmpty(name: "Drawn Outfits")
        func run(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        for (i, outfit) in Outfit.allCases.enumerated() {
            do {
                let id = ObjectID()
                try run(scene.characterCommand(CharacterBody(detail: .high, face: FaceShape.Preset.fighter.face), name: outfit.title, objectID: id, at: [(Double(i) - 1.5) * 1.35, 0, i % 2 == 0 ? 0 : -0.9], turn: i == 3 ? 150 : -20, moves: .init(moves: [])).command)
                try run(scene.dressCommand(outfit.pieces, on: id).command)
            } catch { print("OUTFIT drawn \(outfit): \(error)") }
        }
        return scene
    }

    private static func must(_ condition: Bool, _ what: String) throws {
        guard condition else { throw CheckFailure(description: "Check failed: \(what)") }
        print("CHECKED \(what)")
    }

    private static func one(_ pieces: [Garment], _ detail: CharacterBody.Detail = .lowPoly, hair: HairStyle.Cut? = nil, moves: [HumanMove] = []) -> @MainActor () -> DocumentSnapshot {
        {
            var scene = DocumentSnapshot.makeEmpty(name: "Hero")
            func run(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
            let id = ObjectID()
            try? run(scene.characterCommand(CharacterBody(.hero, detail: detail), name: "Hero", objectID: id, moves: .init(moves: moves)).command)
            if let hair { try? run(scene.hairCommand(HairStyle(hair, finish: detail == .lowPoly ? .locks : .cards), on: id).command) }
            if !pieces.isEmpty { try? run(scene.dressCommand(pieces, on: id).command) }
            return scene
        }
    }

    /// Works the commands of the panel and counts undo steps.
    private static func checkOutfit(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState
        guard let hero = state.snapshot.objects.values.first(where: { $0.name == "Hero" })?.id else { throw CheckFailure(description: "no hero") }
        _ = state.commit(.selectObjects(ids: [hero]))
        func pause() async throws {
            // An undo step closes when the next event arrives, as it does with a real click.
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(event, atStart: false) }
            try await Task.sleep(for: .milliseconds(500))
        }
        func panel() throws -> OutfitSection {
            guard let object = state.snapshot.objects[hero] else { throw CheckFailure(description: "the hero is gone") }
            return OutfitSection(editor: state, object: object)
        }
        try panel().put(on: Outfit.rider.pieces, hero)
        let jacket = state.snapshot.garments(on: hero).last
        try must(state.snapshot.garments(on: hero).count == 4 && Set(state.selection.selectedObjectIDs) == [hero], "one click puts on a whole outfit, and the character stays selected")
        try await pause()
        state.sharing.drag(true, in: state)
        for value in [0.4, 0.6, 0.8] { try panel().change(.jacket, hero) { $0.looseness = $1 } (value) }
        state.sharing.drag(false, in: state)
        try await pause()
        try must(jacket.flatMap { state.committedSnapshot.objects[$0]?.garment?.looseness } == 0.8, "dragging Looseness changes the jacket")
        state.performUndo()
        try must(jacket.flatMap { state.snapshot.objects[$0]?.garment?.looseness } == 0.2, "one undo takes back the whole drag")
        state.performUndo()
        try must(state.snapshot.garments(on: hero).isEmpty && state.snapshot.objects[hero]?.kind.meshData?.modifiers.isEmpty == true, "one more undo takes the outfit off and brings the skin back")
        state.performRedo()
        try await pause()
        OutfitDrag.drop([Garment(.hat)], on: hero, in: state)
        try must(state.snapshot.garments(on: hero).count == 5, "a dropped hat joins the outfit")
        try await pause()
        OutfitDrag.drop(Outfit.everyday.pieces, on: hero, in: state)
        try must(state.snapshot.garments(on: hero).count == 3, "a dropped outfit replaces the old one")
        guard let shirt = state.snapshot.garments(on: hero).first(where: { state.snapshot.objects[$0]?.garment?.kind == .shirt }) else { throw CheckFailure(description: "no shirt") }
        try must(OutfitDrag.wearer(shirt, in: state.snapshot) == hero, "dropping onto a shirt means its wearer")
        try must(OutfitDrag.wearer(nil, in: state.snapshot) == nil, "dropping beside everybody does nothing")
    }

    static var outfitPictures: [InterfacePicture] {
        func panel(_ name: String, _ pieces: [Garment], _ size: NSSize, light: Bool = false, selecting: String = "Hero", detail: CharacterBody.Detail = .lowPoly, hair: HairStyle.Cut? = nil, close: Bool = false, moves: [HumanMove] = [], prepare: (@MainActor (StudioWindowController) async throws -> Void)? = nil) -> InterfacePicture {
            var result = InterfacePicture(name + (light ? "-light" : ""), size: size, appearance: light ? .light : .dark, settle: 9000) { controller in
                let state = controller.macPolyDocument.editorState
                state.stopPlayback()
                for (section, isOpen) in [("Transform", false), ("Modifiers", false), ("Groups", false), ("macpoly.inspector.outfit", true)] { StudioSectionStore.defaults.set(isOpen, forKey: "macpoly.section.open.\(section)") }
                _ = state.commit(.selectObjects(ids: state.snapshot.objects.values.filter { $0.name == selecting }.map(\.id)))
                state.editorCamera.target = [0, 0.8, 0]
                state.editorCamera.distance = 3.2
                state.editorCamera.yaw = 0.5
                state.editorCamera.pitch = 0.08
                if close { (state.editorCamera.target, state.editorCamera.distance, state.editorCamera.yaw) = ([0, 1.35, 0], 1.7, 0.9) }
                state.reevaluateScene()
                try await prepare?(controller)
            }
            result.scene = one(pieces, detail, hair: hair, moves: moves)
            return result
        }
        let long = NSSize(width: 1280, height: 1500), small = NSSize(width: 1024, height: 700)
        let panels = [panel("outfit-panel", Outfit.explorer.pieces, long), panel("outfit-panel", Outfit.explorer.pieces, long, light: true), panel("outfit-panel-first", [], long),
                      panel("outfit-panel-small", Outfit.rider.pieces, small, selecting: "Hero Jacket"), panel("outfit-check", [], small, moves: [.run], prepare: checkOutfit)]
            + Outfit.allCases.map { panel("outfit-\($0.rawValue)", $0.pieces, NSSize(width: 1280, height: 1000), selecting: "", detail: .medium) }
        let hats: [InterfacePicture] = [HairStyle.Cut.long, .bun].flatMap { cut in [CharacterBody.Detail.lowPoly, .medium].map { panel("outfit-hat-" + cut.rawValue + ($0 == .lowPoly ? "-low" : "-fine"), Outfit.explorer.pieces, NSSize(width: 1280, height: 1000), selecting: "", detail: $0, hair: cut, close: true) } }
        return panels + hats + bodyPictures
    }

    private static var bodyPictures: [InterfacePicture] {
        func picture(_ name: String, _ scene: @escaping @MainActor () -> DocumentSnapshot, wide: Double = 6.0) -> InterfacePicture {
            var result = InterfacePicture(name, size: NSSize(width: 1728, height: 1080), appearance: .dark, settle: 6000) { controller in
                let state = controller.macPolyDocument.editorState
                state.stopPlayback()
                _ = state.commit(.selectObjects(ids: []))
                state.editorCamera.target = [0, 0.85, 0]
                state.editorCamera.distance = wide
                state.editorCamera.yaw = 0
                state.editorCamera.pitch = 0.08
                state.reevaluateScene()
            }
            result.scene = scene
            return result
        }
        return [drawnPicture] + [CharacterBody.Detail.lowPoly, .medium].flatMap { detail in
            [picture("outfit-\(detail.rawValue)", dressed(detail, turn: -25)), picture("outfit-\(detail.rawValue)-back", dressed(detail, turn: 155)),
             picture("outfit-\(detail.rawValue)-run", dressed(detail, turn: -50, move: .run, share: 0.3), wide: 5.0),
             picture("outfit-\(detail.rawValue)-all", dressed(detail, turn: -25, pieces: Garment.Kind.allCases)), picture("outfit-\(detail.rawValue)-all-back", dressed(detail, turn: 155, pieces: Garment.Kind.allCases)),
             picture("outfit-\(detail.rawValue)-all-run", dressed(detail, turn: -50, pieces: Garment.Kind.allCases, move: .run, share: 0.3), wide: 5.0)]
        }
    }
}
#endif
