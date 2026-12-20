import Foundation
import simd
import PolyCore
import PolyEvaluation
import PolyExchange

let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
var doc = DocumentSnapshot.makeEmpty()
let terrain = MeshHandle.plane(width: 10, depth: 10, segX: 4, segZ: 4)
let bark = MaterialResource(name: "Bark", baseColorFactor: SIMD4(0.5, 0.75, 1, 1))
let graph = GeometryNodeGraph.makeForestPreset(count: 8, coverage: 1)
let data = MeshObjectData(meshID: terrain.meshID, materialSlots: [bark.id], geometryGraph: graph)
let host = SceneObject(name: "Pines", collectionID: doc.rootCollectionID,
    transform: Transform(translation: SIMD3(4, 2, 0)), kind: .mesh(data),
    constraints: [.init(kind: .orbitAround(targetObjectID: nil, radius: 4,
        speedDegreesPerSecond: 90, axis: .y, phaseDegrees: 0))])
let clip = AnimationClip(name: "Orbit", fps: 24, startFrame: 0, endFrame: 24)
doc.clips[clip.id] = clip
doc.renderSettings.activeClipID = clip.id
doc.objects[host.id] = host
doc.objectOrder = [host.id]
doc.collections[host.collectionID]?.objectIDs = [host.id]
doc.meshes[terrain.meshID] = terrain
doc.materials[bark.id] = bark
let evaluator = SceneEvaluator()
var reference: [String: [String: [Double]]] = [:]
for frame in [0, 12, 24] {
    let packet = evaluator.evaluate(snapshot: doc, clipID: clip.id, frame: frame, quality: .full)
    guard !packet.hasBlockingErrors, let batch = packet.instanceBatches.first, batch.placements.count == 8 else {
        throw ExchangeError.invalidInput("Placement evaluation failed at frame \(frame).")
    }
    for p in batch.placements {
        let world = batch.prototype.worldMatrix * p.localMatrix.placementMatrix
        let color = bark.baseColorFactor * SIMD4<Double>(p.color)
        reference[String(frame), default: [:]]["Placement_\(p.stableID)"] = [
            world.columns.3.x, world.columns.3.y, world.columns.3.z, color.x, color.y, color.z
        ]
    }
}
try JSONEncoder().encode(reference).write(to: directory.appendingPathComponent("reference.json"))
let glb = try exportGLB(snapshot: doc, options: .init(approvedLosses: [.lighting]))
try glb.data.write(to: directory.appendingPathComponent("forest.glb"))
let usd = try USDExporter.exportUSDA(snapshot: doc)
try usd.usdaString.write(to: directory.appendingPathComponent("forest.usda"), atomically: true, encoding: .utf8)
