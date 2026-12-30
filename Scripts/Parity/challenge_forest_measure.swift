// Inspect the evaluated static trees independently of the import or editing path.
import Foundation
import PolyCore
import PolyEvaluation
import simd

private struct Tree: Encodable {
    var matrix: [Double]
    var colors: [SIMD4<Double>] = []
    var geometry: [[SIMD3<Double>]] = []
}

func measureForest(_ saved: DocumentSnapshot, to target: URL) throws {
    let packet = SceneEvaluator(mode: .reference).evaluate(snapshot: saved, frame: 0, quality: .full)
    guard !packet.hasBlockingErrors, packet.instanceBatches.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
    var trees: [String: Tree] = [:]
    for obj in packet.instances where obj.name.hasPrefix("Placement_") {
        let key = String(obj.name.dropFirst("Placement_".count))
        guard obj.renderVisible, trees[key] == nil, let mesh = packet.meshes[obj.contentKey]?.displayMesh,
              mesh.indexCount == 156, mesh.submeshes.count == 2 else { throw CocoaError(.fileReadCorruptFile) }
        let world = obj.worldMatrix
        var tree = Tree(matrix: (0..<4).flatMap { c in (0..<4).map { world[c][$0] } })
        for part in mesh.submeshes {
            let slot = Int(part.materialSlot)
            guard obj.materialSlots.indices.contains(slot), let id = obj.materialSlots[slot],
                  let material = packet.materials[id] else { throw CocoaError(.fileReadCorruptFile) }
            tree.colors.append(material.baseColorFactor)
            let start = Int(part.indexOffset)
            tree.geometry.append((start ..< start + Int(part.indexCount)).map { i in
                let p = mesh.vertices[Int(mesh.indices[i])].position
                return SIMD3(Double(p.x), Double(p.y), Double(p.z))
            })
        }
        trees[key] = tree
    }
    try JSONEncoder().encode(trees).write(to: target)
}
