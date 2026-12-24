#if DEBUG
import AppKit
import PolyCore
import PolyEvaluation
import PolyMetal
import simd

/// Pictures and checks for faults that only showed on a real screen.
extension InterfacePicture {
    static let screenFaults: [InterfacePicture] = [
        InterfacePicture("unwrap-small", example: "SculptedVaseStudio", size: NSSize(width: 1024, height: 700), appearance: .light, settle: 4000,
                         stage: .uvMaterials, surface: .unwrap) { controller in
            let state = controller.macPolyDocument.editorState
            if let vase = state.snapshot.objects.values.first(where: { $0.name == "ArtisanVase" }) {
                state.updateSelection { $0.selectSingleObject(vase.id) }
            }
            state.uv.sync(state)
        },
        InterfacePicture("record-check", size: NSSize(width: 1440, height: 900), appearance: .light, stage: .animate) { try record($0) },
    ]

    private struct FaultFailure: Error, CustomStringConvertible { let description: String }
    private static func expectFault(_ holds: Bool, _ what: String) throws {
        guard holds else { throw FaultFailure(description: "Check failed: \(what)") }
        print("CHECK \(what)")
    }

    @MainActor private static func record(_ controller: StudioWindowController) throws {
        let state = controller.macPolyDocument.editorState
        guard let id = state.snapshot.objects.values.first(where: { $0.kind.meshData != nil })?.id else { throw FaultFailure(description: "no mesh") }
        state.updateSelection { $0.selectSingleObject(id) }
        let start = state.snapshot.objects[id]!.transform.translation
        func shown() -> SIMD3<Double> { state.currentPacket?.evaluatedPose.objectTransforms[id]?.translation ?? state.snapshot.objects[id]!.transform.translation }
        func keys() -> Int {
            state.committedSnapshot.playingClip?.tracks.first { $0.target == .objectTranslation(id) }?.keyframes.count ?? 0
        }
        func near(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Bool { simd_distance(a, b) < 1e-9 }
        func drag(_ steps: [SIMD3<Double>], commit: Bool = true) throws {
            let session = GizmoDragSession(tool: .translate, handle: .xAxis, space: .world, pivotWorld: shown(), axisFrame: matrix_identity_double3x3,
                                           startRayOrigin: .zero, startRayDirection: [0, 0, -1], startHitPoint: .zero, startScreenPoint: .zero)
            guard state.beginGizmoPreview(session: session) else { throw FaultFailure(description: "the drag did not start") }
            for step in steps { state.updateGizmoPreview(delta: GizmoDragDelta(translationDelta: step)) }
            if commit { _ = state.commitGizmoPreview() } else { state.cancelGizmoPreview() }
        }
        state.snapSettings.enabled = false
        state.currentFrame = 0
        try drag([[1, 0, 0]])
        try expectFault(state.committedSnapshot.clips.isEmpty, "a move without Record adds no key")
        state.autoKeyEnabled = true
        try drag([[1, 0, 0], [2, 0, 0]])
        try expectFault(keys() == 1 && state.committedSnapshot.clips.count == 1, "the first recorded move adds a key")
        try expectFault(near(shown(), start + [3, 0, 0]), "the object stays where the drag left it")
        state.currentFrame = 24
        state.reevaluateScene()
        try drag([[0, 1, 0]], commit: false)
        try expectFault(keys() == 1 && near(shown(), start + [3, 0, 0]), "a canceled drag adds no key")
        try drag([[0, 1, 0], [0, 2, 0]])
        try expectFault(keys() == 2 && near(shown(), start + [3, 2, 0]), "a later move is keyed where it ends")
        state.currentFrame = 12
        state.reevaluateScene()
        try expectFault(near(shown(), start + [3, 1, 0]), "the object moves between the keys")
        try drag([[0, 0, 1]])
        try expectFault(keys() == 3 && near(shown(), start + [3, 1, 1]), "a move between keys starts from the shown pose")
        state.beginModalTransform(.move)
        state.setModalAxisConstraint(.axis(.x))
        state.appendModalNumericCharacter("4")
        try expectFault(state.commitModalSession() && keys() == 3 && near(shown(), start + [7, 1, 1]), "a typed move is keyed as well")
        state.performUndo()
        try expectFault(near(shown(), start + [3, 1, 1]) && keys() == 3, "one undo takes back the typed move")
        state.performUndo()
        try expectFault(keys() == 2, "one undo takes back a move with its key")
        state.performUndo(); state.performUndo()
        try expectFault(state.committedSnapshot.clips.isEmpty && near(state.snapshot.objects[id]!.transform.translation, start + [1, 0, 0]), "one undo takes back the first recorded move with its clip")
        state.performRedo()
        try expectFault(keys() == 1, "redo brings it back")
    }
}
#endif
