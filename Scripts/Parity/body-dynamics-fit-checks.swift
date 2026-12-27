// Disposable native recipe checks. No saved document or live Studio session.
import Foundation
import PolyCore
@testable import PolyEvaluation
import simd

@main enum FitChecks {
    typealias Recipe = StudioCharacter
    static func main() throws {
        var draft = Recipe(.theo)
        draft.autoBlink = false
        draft.fittings.outerwear = .shirt
        draft.fittings.ease = 0.16
        draft.fittings.boots = true
        draft.fittings.gloves = true
        draft.motion = .jump
        let cut = try draft.make(animated: false).scene

        func mesh(_ kind: Garment.Kind, in scene: DocumentSnapshot) -> MeshHandle {
            let obj = scene.objects.values.first { $0.garment?.kind == kind }!
            return scene.meshes[obj.kind.meshData!.meshID]!
        }
        // The native fit format stores signed hundredths of a millimetre.
        // Use different nonzero offsets so a dropped accessory is detectable.
        func fit(_ piece: MeshHandle, _ offset: UInt8) throws -> Recipe.MotionFit {
            var bytes = Data(count: piece.vertexCount * 6)
            bytes[0] = offset
            let fields: [String:Any] = ["surface":Recipe.MotionFit.stamp(piece).base64EncodedString(),
                "offsets":bytes.base64EncodedString(),"limitMM":8,"amount":1]
            return try JSONDecoder().decode(Recipe.MotionFit.self,from:JSONSerialization.data(withJSONObject: fields))
        }
        draft[fit:.shirt] = try fit(mesh(.shirt,in:cut),10)
        draft[fit:.boots] = try fit(mesh(.boots,in:cut),20)
        draft[fit:.gloves] = try fit(mesh(.gloves,in:cut),30)
        let original = try Recipe.read(draft.encoded())
        let fitted = try original.make(animated:false).scene
        func keep(_ candidate: Recipe, _ scene: DocumentSnapshot) {
            for piece in [Garment.Kind.boots,.gloves] {
                precondition(candidate[fit:piece] == original[fit:piece])
                precondition(Recipe.MotionFit.stamp(mesh(piece,in:fitted)) == Recipe.MotionFit.stamp(mesh(piece,in:scene)))
            }
        }

        var recut = original
        recut.fittings.ease = 0.61
        precondition(!recut.sameCut(as:original))
        let stale = try recut.encoded()
        do {
            _ = try Recipe.read(stale)
            preconditionFailure("Stale top accepted")
        } catch is PolyCoreError {}
        recut[fit:.shirt] = nil
        let replacement = try recut.make(animated:false).scene
        keep(recut,replacement)
        recut[fit:.shirt] = try fit(mesh(.shirt,in:replacement),40)
        let restored = try Recipe.read(recut.encoded())
        precondition(restored.motionFit != original.motionFit)
        keep(restored,try restored.make(animated:false).scene)
        print("Recut rejected the stale shirt, refit reopened and independent boots and gloves retained their offsets.")

        // Evaluate both support extremes against the very same source rig and poses.
        func peak(_ made: Recipe.Result, _ recipe: Recipe, _ support: Double) throws -> [SIMD3<Double>] {
            var dynamics = BreastDynamics()
            dynamics.garmentSupport = support
            let setup = try dynamics.prepare(recipe,in:made.scene,body:made.bodyID)
            let clip = made.clipID!
            let doc = try setup.animated([clip])
            let pair = doc.skeletons[made.skeletonID]!.joints.suffix(2)
            var values = [SIMD3<Double>]()
            for frame in 0...doc.clips[clip]!.endFrame {
                let pose = AnimationEvaluator.evaluate(snapshot:doc,clipID:clip,frame:frame)
                for joint in pair {
                    values.append((pose.jointTranslations[joint.id] ?? joint.restLocalTransform.translation)
                                    - joint.restLocalTransform.translation)
                }
            }
            return values
        }
        var removed = restored
        removed.fittings.outerwear = .none
        removed[fit:.shirt] = nil
        removed = try Recipe.read(removed.encoded())
        let bareCut = try removed.make()
        keep(removed,bareCut.scene)
        let free = try peak(bareCut,removed,0)
        let released = try peak(bareCut,removed,1)
        precondition(free == released && free.contains { simd_length($0) > 0.001 })
        let replaced = try restored.make()
        let held = try peak(replaced,restored,1)
        let resumed = try peak(replaced,restored,0)
        precondition(held.allSatisfy { simd_length($0) < 1e-8 })
        precondition(resumed.count == free.count && zip(resumed,free).allSatisfy { simd_distance($0,$1) < 1e-8 })
        print("Removed and refitted Jump", free.count,"helper samples, free peak mm",
              free.map { simd_length($0) * 1000 }.max()!, "held peak mm",held.map { simd_length($0)*1000 }.max()!)
    }
}
