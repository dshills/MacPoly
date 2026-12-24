import PolyCore

public extension AutomationServices {
    /// Lets a client apply modifiers and match IK with the evaluator the editor uses, at the
    /// frame the MCP `modifier_apply_through` tool bakes.
    static func evaluated(images: [ImageID: ImageResource] = [:]) -> Self {
        .init(bakeModifiers: { object, modifier, scene, maxTriangles in
            try ModifierStackEvaluator.applyThrough(modifierID: modifier, on: object, snapshot: scene,
                clipID: scene.renderSettings.activeClipID, frame: 0, maxTriangles: maxTriangles).mesh
        }, matchIK: { rig, ik, weight, scene in
            try SkinningEvaluator.matchIK(rig, constraintID: ik, weight: weight,
                objectWorldMatrices: scene.objects.keys.reduce(into: [:]) { $0[$1] = scene.worldMatrix(objectID: $1) }, curves: scene.rigCurves)
        }, images: images)
    }
}
