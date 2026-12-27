import Foundation
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyStorage
import simd

// Compare genuine Studio preview frames before/after the material pass.
// A material change must not change any helper tracks, weights or geometry.
let out = URL(fileURLWithPath: CommandLine.arguments[1])
let recipe = try StudioCharacter.read(Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])))
var preview = StudioCharacter.Preview()
let source = try preview.prepare(recipe, animated: true)
let original = source.scene
let oldHash = original.semanticHash()
let portrait = try source.portraitScene()
precondition(oldHash == original.semanticHash())
precondition(original.clips == portrait.clips && original.skeletons == portrait.skeletons)
var restored = portrait
for id in portrait.grooms.keys where original.grooms[id] == nil {
    var data = restored.objects[id]!.kind.meshData!
    for case let material? in data.materialSlots where original.materials[material] == nil {
        restored.materials.removeValue(forKey: material)
    }
    data.materialSlots = original.objects[id]!.kind.meshData!.materialSlots
    restored.objects[id]?.kind = .mesh(data)
}
precondition(restored.objects == original.objects)
let clip = original.clips[source.clipID!]!
precondition(original.skeletons[source.skeletonID]?.bodyDynamics?.count == (recipe.upperBodyDynamics != nil ? 10 : recipe.lowerBodyDynamics == nil ? 2 : 4))
let shirt = original.objects.values.first { $0.garment?.kind == .shirt }!
let hair = original.hair(on: source.bodyID)
let pair = [source.bodyID, shirt.id] + hair
if recipe.wearsHair && recipe.layers == nil && [.short, .swept, .curly].contains(recipe.cut) {
    precondition(hair.count == 1 && portrait.grooms[hair[0]] != nil)
}
for id in pair {
    let data = original.objects[id]!.kind.meshData!
    let old = original.meshes[data.meshID]!, new = portrait.meshes[data.meshID]!
    defer { withExtendedLifetime((old, new)) {} }
    precondition(old.vertices.map(\.id) == new.vertices.map(\.id))
    precondition(old.corners.map(\.vertexID) == new.corners.map(\.vertexID))
    if id == shirt.id { precondition(old === new) }
}
let samples = recipe.upperBodyDynamics == nil ? [0, 15, 16, 17, 18, 42, 74, 2 * clip.endFrame] :
    [0, 32, 68, 76, 96, 2 * clip.endFrame]
for half in samples {
    let frame = half / 2
    let tick = clip.tick(atFrame: frame) + (half % 2 == 0 ? 0 : (clip.tick(atFrame: frame + 1) - clip.tick(atFrame: frame)) / 2)
    let a = SceneEvaluator().evaluate(snapshot: original, clipID: clip.id, tick: tick, quality: .full)
    let b = SceneEvaluator().evaluate(snapshot: portrait, clipID: clip.id, tick: tick, quality: .full)
    precondition(!b.hasBlockingErrors && !b.diagnostics.contains { $0.code == "GROOM_EVALUATION_FAILED" })
    var count = 0
    for id in pair {
        func mesh(_ p: RenderPacket) -> MeshHandle {
            p.meshes[p.instances.first { $0.objectID == id }!.contentKey]!.meshHandle
        }
        let x = mesh(a), y = mesh(b)
        defer { withExtendedLifetime((x,y)) {} }
        precondition(x.vertices.elementsEqual(y.vertices) { l, r in
            l.id == r.id && l.position.x == r.position.x && l.position.y == r.position.y && l.position.z == r.position.z
        })
        if let groom = portrait.grooms[id] {
            precondition(b.instanceBatches.contains { $0.prototype.objectID == id })
            let vertices = Dictionary(uniqueKeysWithValues: x.vertices.map { ($0.id, SIMD3<Double>(pgVec3d: $0.position)) })
            let strands = try groom.deformed(on: y, includeChildren: false)
            precondition(strands.count == groom.guides.count && !strands.isEmpty)
            for (guide, strand) in zip(groom.guides, strands) {
                let ids = guide.root.vertexIDs, weights = guide.root.barycentric
                let anchor = vertices[ids.x]! * weights.x + vertices[ids.y]! * weights.y + vertices[ids.z]! * weights.z
                precondition(simd_distance(anchor, strand.points[0]) < 1e-9)
                precondition(strand.points.allSatisfy { $0.isFinite })
            }
            print("Attached guides", strands.count)
        }
        count += x.vertexCount
    }
    print("Exact body, fitted shirt and haircut positions", Double(half) / 2, count)
}
// Exercise interchange only on an explicit scratch snapshot. Ordinary delivery uses the recipe.
let package = out.appendingPathComponent("Portrait.macpoly")
_ = try PackageWriter().write(snapshot: portrait, to: package)
let saved = try PackageReader().read(at: package).snapshot
precondition(portrait.semanticHash() == saved.semanticHash())
precondition(portrait.grooms == saved.grooms)
// Studio delivers the unmodified recipe. GLB cannot represent attached groom
// instances on a skin. Also exercise the portrait materials separately, with
// only this preview's generated fibers removed from the scratch copy.
let delivery = try StudioDelivery.export(original, bodyID: source.bodyID)
try delivery.data.write(to: out.appendingPathComponent("Performer.glb"))
print(delivery.report)
var materials = saved
materials.grooms = original.grooms
materials.objects = restored.objects
materials.materials = materials.materials.filter { restored.materials[$0.key] != nil }
let file = try StudioDelivery.export(materials, bodyID: source.bodyID)
try file.data.write(to: out.appendingPathComponent("Portrait.glb"))
let copy = try GLBImporter.importGLB(data: file.data).snapshot
let eyes = copy.materials.values.first { $0.name.hasSuffix(" Eyes") }!
precondition(eyes.baseColorTexture.flatMap { copy.images[$0.imageID] } != nil)
print(file.report)
let drawn = try preview.prepare(StudioCharacter(.aya), animated: false)
do {
    _ = try drawn.portraitScene()
    preconditionFailure("Illustrated eyes must remain independent.")
} catch let error as PolyCoreError {
    print("Illustrated face unchanged", error)
}
