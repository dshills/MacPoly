#if DEBUG
import AppKit
import PolyCore
import SwiftUI
import simd

/// Pictures of straps, lacing and what hangs from them.
@MainActor
extension InterfacePicture {
    private static func geared(_ build: CharacterBody.Build, _ detail: CharacterBody.Detail = .lowPoly, _ outfit: [Garment], _ sets: [StrapSet], move: HumanMove = .run) -> @MainActor () -> DocumentSnapshot {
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
            } catch { print("GEAR failed: \(error.localizedDescription)") }
            return scene
        }
    }

    private static func gear(_ name: String, _ scene: @escaping @MainActor () -> DocumentSnapshot, at center: SIMD3<Double>, distance: Double, yaw: Double, frame: Int? = nil) -> InterfacePicture {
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

    static var strapPictures: [InterfacePicture] {
        let clothes = [Garment(.shirt, color: [0.72, 0.68, 0.60], trim: [0.5, 0.45, 0.38]), Garment(.trousers, looseness: 0.1, color: [0.30, 0.03, 0.045], trim: [0.2, 0.02, 0.03]), Garment(.boots, looseness: 0.2, length: 1.1)]
        let full = geared(.realistic, .lowPoly, clothes, StrapSet.allCases)
        let fine = geared(.realistic, .medium, clothes, StrapSet.allCases), finest = geared(.realistic, .high, [], StrapSet.allCases)
        let still = geared(.realistic, .medium, [Garment(.shirt, looseness: 0.2, color: [0.72, 0.66, 0.56], trim: [0.6, 0.54, 0.45]), Garment(.trousers, looseness: 0.05, color: [0.50, 0.44, 0.36], trim: [0.4, 0.34, 0.28]),
                                                    Garment(.boots, looseness: 0.05, length: 1.1, color: [0.060, 0.030, 0.021], trim: [0.034, 0.018, 0.013])], StrapSet.allCases, move: .idle)
        return [gear("strap-still", still, at: [0, 0.80, 0], distance: 2.0, yaw: 0.1), gear("strap-still-belt", still, at: [0, 1.02, 0], distance: 0.85, yaw: 0.0), gear("strap-still-side", still, at: [0, 0.95, 0], distance: 1.0, yaw: -0.8),
                gear("strap-still-boots", still, at: [0, 0.25, 0], distance: 0.9, yaw: 0.35), gear("strap-fine", fine, at: [0, 0.95, 0], distance: 2.3, yaw: 0.35), gear("strap-fine-belt", fine, at: [0, 1.0, 0], distance: 1.0, yaw: 0.2),
                gear("strap-fine-run", fine, at: [0, 0.95, 0], distance: 2.3, yaw: 2.4, frame: 8), gear("strap-fine-boots", fine, at: [0, 0.28, 0], distance: 0.95, yaw: 0.3),
                gear("strap-finest", finest, at: [0, 0.95, 0], distance: 2.3, yaw: 0.5)] + [gear("strap-figure", full, at: [0, 0.95, 0], distance: 2.9, yaw: 0.35), gear("strap-belt", full, at: [0, 1.05, 0], distance: 1.1, yaw: -0.35),
                gear("strap-boots", full, at: [0, 0.32, 0], distance: 1.1, yaw: 0.3), gear("strap-back", full, at: [0, 0.95, 0], distance: 2.9, yaw: 3.3),
                gear("strap-run", full, at: [0, 0.95, 0], distance: 2.9, yaw: 0.7, frame: 8), gear("strap-hero", geared(.hero, .lowPoly, [], StrapSet.allCases), at: [0, 0.8, 0], distance: 2.6, yaw: 0.35)]
    }
}
#endif
