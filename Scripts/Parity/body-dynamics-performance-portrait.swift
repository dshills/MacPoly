// Compare a styled Studio performance with its exact unstyled source, using
// the same libraries for both. No display override or second material pass.
import Foundation
import PolyCore
@testable import PolyEvaluation
import simd

func verifyPortrait(_ recipe: StudioCharacter, _ raw: StudioCharacter, _ styled: Playback,
                    _ inserted: Playback, _ saved: Playback, _ delivered: Playback,
                    out: URL) throws {
    var cache = StudioCharacter.Preview()
    let source = try cache.prepare(raw, animated: true)
    let plain = try Playback(source.scene, source.clipID!)
    let toggled = try cache.prepare(recipe, animated: true)
    let back = try cache.prepare(raw, animated: true)
    let originalKeys = source.scene.objects[source.bodyID]!.kind.meshData!.shapeKeys
    // A material pass must preserve the actual IDs. Rebuilding a preview creates
    // transient helper and eye-arc channels, so compare those by role instead.
    let decorated = try source.withPortraitMaterials()
    // The generated lashes extend the existing expression keys. Compare the
    // complete original stream after removing only deltas for added points.
    let base = source.scene.objects[source.bodyID]!.kind.meshData!
    let enhanced = decorated.scene.objects[decorated.bodyID]!.kind.meshData!
    let oldIDs = Set(source.scene.meshes[base.meshID]!.vertices.map(\.id))
    let newIDs = Set(decorated.scene.meshes[enhanced.meshID]!.vertices.map(\.id))
    try require(oldIDs.isSubset(of: newIDs), "Portrait removed original body vertices")
    let added = newIDs.subtracting(oldIDs)
    var keys = enhanced.shapeKeys
    for i in keys.indices {
        keys[i].vertexDeltas = keys[i].vertexDeltas.filter { !added.contains($0.key) }
    }
    try require(source.scene.skeletons == decorated.scene.skeletons && source.scene.clips == decorated.scene.clips
                && originalKeys == keys,
                "A material pass replaced the rig or expression channels")
    for version in [toggled, back] {
        let rebuilt = version.scene.objects[version.bodyID]!.kind.meshData!.shapeKeys
        try require(rebuilt.map(\.name) == originalKeys.map(\.name)
                    && rebuilt.filter { !$0.name.hasPrefix("eyeArc") }.map(\.id)
                    == originalKeys.filter { !$0.name.hasPrefix("eyeArc") }.map(\.id),
                    "Changing materials replaced the facial controls")
        try require(plain.rig.joints.map(\.name) == version.scene.skeletons[version.skeletonID]!.joints.map(\.name),
                    "Changing materials changed the rig")
    }
    try require(back.scene.grooms == source.scene.grooms && !toggled.scene.grooms.isEmpty,
                "Portrait toggle did not restore the original hair")
    for player in [styled, inserted, saved, delivered] {
        let scene = player.scene
        guard let iris = scene.materials.values.first(where: { $0.name.hasSuffix(" Eyes") }),
              let color = iris.baseColorTexture, let relief = iris.normalTexture,
              scene.images[color.imageID] != nil && scene.images[relief.imageID] != nil else {
            throw PolyCoreError.invalidOperation("Missing iris color or relief")
        }
    }
    let pairs = try SurfaceMap(plain, styled)
    var trajectory = Errors()
    var maxRoot = 0.0, roots = 0
    try require(plain.steps == styled.steps, "Portrait changed playback length")
    for sample in plain.steps {
        try trajectory.compare(plain.sample(sample, surfaces: true), styled.sample(sample, surfaces: true), pairs)
    }
    try require(trajectory.peak.values.allSatisfy { $0 <= 1e-9 }, "Portrait changed motion")
    try require(inserted.scene.grooms == saved.scene.grooms && delivered.scene.grooms.isEmpty,
                "Unexpected strand persistence")
    for playback in [styled,saved] {
        let scene = playback.scene
        let id = playback.objects[2]
        guard let groom = scene.grooms[id], !groom.guides.isEmpty else {
            throw PolyCoreError.invalidOperation("Missing portrait groom")
        }
        for sample in playback.steps {
            let f = sample / 2, clip = playback.clip
            let t = clip.tick(atFrame: f)
            let tick = sample % 2 == 0 ? t : t + (clip.tick(atFrame: f + 1) - t) / 2
            let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: clip.id, tick: tick)
            let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
            let rig = playback.rig
            let bones = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: worlds, curves: scene.rigCurves)
            let mesh = SceneEvaluator.posedMesh(id, snapshot: scene, pose: pose, quality: .full,
                matrices: worlds, skeletons: [rig.id: bones])!
            defer { withExtendedLifetime(mesh) {} }
            let vertices = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, V(pgVec3d: $0.position)) })
            let strands = try groom.deformed(on: mesh, includeChildren: false)
            try require(strands.count == groom.guides.count, "Guide count changed")
            for (guide, strand) in zip(groom.guides, strands) {
                let ids = guide.root.vertexIDs, weights = guide.root.barycentric
                let anchor = vertices[ids.x]! * weights.x + vertices[ids.y]! * weights.y + vertices[ids.z]! * weights.z
                let gap = simd_distance(anchor, strand.points[0])
                try require(gap.isFinite && gap < 1e-9, "Groom root drift")
                maxRoot = max(maxRoot, gap)
                roots += 1
            }
        }
    }
    var report = trajectory.peak
    report["guideChecks"] = Double(roots)
    report["maxRootMetres"] = maxRoot
    let json = JSONEncoder()
    json.outputFormatting = [.prettyPrinted, .sortedKeys]
    try json.encode(report).write(to: out.appending(path: "portrait.json"))
    print("Portrait vs source", report)
    fflush(nil)
}
