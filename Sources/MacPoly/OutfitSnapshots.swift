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

    static var outfitPictures: [InterfacePicture] {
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
        return [CharacterBody.Detail.lowPoly, .medium].flatMap { detail in
            [picture("outfit-\(detail.rawValue)", dressed(detail, turn: -25)), picture("outfit-\(detail.rawValue)-back", dressed(detail, turn: 155)),
             picture("outfit-\(detail.rawValue)-run", dressed(detail, turn: -50, move: .run, share: 0.3), wide: 5.0),
             picture("outfit-\(detail.rawValue)-all", dressed(detail, turn: -25, pieces: Garment.Kind.allCases)), picture("outfit-\(detail.rawValue)-all-back", dressed(detail, turn: 155, pieces: Garment.Kind.allCases)),
             picture("outfit-\(detail.rawValue)-all-run", dressed(detail, turn: -50, pieces: Garment.Kind.allCases, move: .run, share: 0.3), wide: 5.0)]
        }
    }
}
#endif
