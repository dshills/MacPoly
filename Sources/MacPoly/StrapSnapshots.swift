#if DEBUG
import AppKit
import PolyCore
import SwiftUI
import simd

/// Pictures of straps, lacing and what hangs from them.
@MainActor
extension InterfacePicture {
    private static func geared(_ build: CharacterBody.Build, _ detail: CharacterBody.Detail = .lowPoly, _ outfit: [Garment], _ sets: [StrapSet], move: HumanMove = .run, skirt: Bool = false, flying: Bool = false) -> @MainActor () -> DocumentSnapshot {
        {
            var scene = DocumentSnapshot.makeEmpty(name: "Gear"), id = ObjectID()
            func run(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
            do {
                try run(scene.characterCommand(CharacterBody(build, detail: detail), name: "Hero", objectID: id, at: .zero, turn: 0, moves: .init(moves: [move])).command)
                if !outfit.isEmpty { try run(scene.dressCommand(outfit, on: id).command) }
                for set in sets {
                    let start = Date(), made = try scene.strapSetCommand(set, on: id)
                    try run(made.command)
                    print("GEAR \(build) \(detail) \(set.rawValue): \(made.triangles) triangles in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
                }
                if skirt {
                    // After the gear on purpose: the belt has to end up on top by itself.
                    try run(scene.ruffleCommand(Ruffle(.waist), on: id).command)
                    var over = Ruffle(.waist, layers: 1, length: 0.8, color: [0.12, 0.01, 0.02])
                    // Red cloth that flies out almost flat at the height of the belt.
                    if flying { (over.lift, over.swirl) = (0.9, 0.6) }
                    try run(scene.ruffleCommand(over, on: id).command)
                    try run(scene.hairCommand(HairStyle(.long), on: id).command)
                }
            } catch { print("GEAR failed: \(error.localizedDescription)") }
            return scene
        }
    }

    private static func shot(_ name: String, _ scene: @escaping @MainActor () -> DocumentSnapshot, at center: SIMD3<Double>, distance: Double, yaw: Double, frame: Int? = nil) -> InterfacePicture {
        var result = InterfacePicture(name, size: NSSize(width: 1280, height: 1080), appearance: .dark, settle: 6000) { controller in
            let state = controller.macPolyDocument.editorState
            state.stopPlayback()
            state.shadingMode = .materialPreview
            _ = state.commit(.selectObjects(ids: []))
            state.editorCamera.target = center
            state.editorCamera.distance = distance
            state.editorCamera.yaw = yaw
            state.editorCamera.pitch = 0.05
            if let frame { state.currentFrame = frame }
            state.reevaluateScene()
        }
        result.scene = scene
        return result
    }

    /// The Leather panel, on a figure that wears nothing of it yet and on one that does.
    private static func leather(_ name: String, _ sets: [StrapSet], _ size: NSSize, light: Bool = false, selecting: String = "Hero") -> InterfacePicture {
        var result = InterfacePicture(name + (light ? "-light" : ""), size: size, appearance: light ? .light : .dark, settle: 9000) { controller in
            let state = controller.macPolyDocument.editorState
            state.stopPlayback()
            for (section, isOpen) in [("Transform", false), ("Modifiers", false), ("Groups", false), ("macpoly.inspector.outfit", false), ("macpoly.inspector.straps", true)] { StudioSectionStore.defaults.set(isOpen, forKey: "macpoly.section.open.\(section)") }
            _ = state.commit(.selectObjects(ids: state.snapshot.objects.values.filter { $0.name == selecting }.map(\.id)))
            state.editorCamera.target = [0, 0.8, 0]
            state.editorCamera.distance = 3.2
            state.editorCamera.yaw = 0.3
            state.editorCamera.pitch = 0.08
            state.reevaluateScene()
        }
        result.scene = geared(.hero, .lowPoly, Outfit.everyday.pieces, sets, move: .idle)
        return result
    }

    static var strapPictures: [InterfacePicture] {
        let clothes = [Garment(.shirt, color: [0.72, 0.68, 0.60], trim: [0.5, 0.45, 0.38]), Garment(.trousers, looseness: 0.1, color: [0.30, 0.03, 0.045], trim: [0.2, 0.02, 0.03]), Garment(.boots, looseness: 0.2, length: 1.1)]
        // Bracers go where cuffs would be.
        let gear = StrapSet.allCases.filter { $0 != .cuffs }
        let skirted = geared(.realistic, .medium, [clothes[0], clothes[2]], gear, skirt: true)
        let flying = geared(.hero, .medium, [clothes[0], clothes[2]], gear, move: .walk, skirt: true, flying: true)
        let full = geared(.realistic, .lowPoly, clothes, gear)
        let fine = geared(.realistic, .medium, clothes, gear), finest = geared(.realistic, .high, [], gear)
        let still = geared(.realistic, .medium, [Garment(.shirt, looseness: 0.2, color: [0.72, 0.66, 0.56], trim: [0.6, 0.54, 0.45]), Garment(.trousers, looseness: 0.05, color: [0.50, 0.44, 0.36], trim: [0.4, 0.34, 0.28]),
                                                    Garment(.boots, looseness: 0.05, length: 1.1, color: [0.060, 0.030, 0.021], trim: [0.034, 0.018, 0.013])], gear, move: .idle)
        let long = NSSize(width: 1280, height: 1500), small = NSSize(width: 1024, height: 700)
        let panels = [leather("strap-panel", [.belt, .corset], long), leather("strap-panel", [.belt, .corset], long, light: true), leather("strap-panel-first", [], long), leather("strap-panel-small", [.belt], small, selecting: "Hero Belt")]
        return panels + [shot("strap-flying", flying, at: [0, 0.85, 0], distance: 2.0, yaw: -0.3, frame: 0), shot("strap-flying-belt", flying, at: [0, 0.9, 0], distance: 1.0, yaw: -0.5, frame: 0), shot("strap-flying-back", flying, at: [0, 0.85, 0], distance: 2.0, yaw: 2.8, frame: 9),
                shot("strap-skirt", skirted, at: [0, 0.95, 0], distance: 2.3, yaw: 0.35, frame: 0), shot("strap-skirt-run", skirted, at: [0, 0.95, 0], distance: 1.9, yaw: -0.3, frame: 8), shot("strap-skirt-belt", skirted, at: [0, 1.0, 0], distance: 1.0, yaw: -0.4, frame: 8),
                shot("strap-still", still, at: [0, 0.80, 0], distance: 2.0, yaw: 0.1), shot("strap-still-belt", still, at: [0, 1.02, 0], distance: 0.85, yaw: 0.0), shot("strap-still-side", still, at: [0, 0.95, 0], distance: 1.0, yaw: -0.8),
                shot("strap-still-boots", still, at: [0, 0.25, 0], distance: 0.9, yaw: 0.35), shot("strap-fine", fine, at: [0, 0.95, 0], distance: 2.3, yaw: 0.35), shot("strap-fine-belt", fine, at: [0, 1.0, 0], distance: 1.0, yaw: 0.2),
                shot("strap-fine-run", fine, at: [0, 0.95, 0], distance: 2.3, yaw: 2.4, frame: 8), shot("strap-fine-boots", fine, at: [0, 0.28, 0], distance: 0.95, yaw: 0.3),
                shot("strap-finest", finest, at: [0, 0.95, 0], distance: 2.3, yaw: 0.5)] + [shot("strap-figure", full, at: [0, 0.95, 0], distance: 2.9, yaw: 0.35), shot("strap-belt", full, at: [0, 1.05, 0], distance: 1.1, yaw: -0.35),
                shot("strap-boots", full, at: [0, 0.32, 0], distance: 1.1, yaw: 0.3), shot("strap-back", full, at: [0, 0.95, 0], distance: 2.9, yaw: 3.3),
                shot("strap-run", full, at: [0, 0.95, 0], distance: 2.9, yaw: 0.7, frame: 8), shot("strap-hero", geared(.hero, .lowPoly, [], gear), at: [0, 0.8, 0], distance: 2.6, yaw: 0.35)]
    }
}
#endif
