import PolyCore

public extension AutomationServices {
    /// Lets a client apply modifiers with the evaluator the editor uses, at the
    /// frame the MCP `modifier_apply_through` tool bakes.
    static func evaluated(images: [ImageID: ImageResource] = [:]) -> Self {
        .init(bakeModifiers: { object, modifier, scene, maxTriangles in
            try ModifierStackEvaluator.applyThrough(modifierID: modifier, on: object, snapshot: scene,
                clipID: scene.renderSettings.activeClipID, frame: 0, maxTriangles: maxTriangles).mesh
        }, combineTextures: { ids, settings, scene in
            try TextureSetMaker.combine(ids, settings: settings, in: scene)
        }, bakeTextures: { pairs, settings, scene in
            try TextureSetMaker.bake(pairs, settings: settings, in: scene)
        }, images: images)
    }
}
