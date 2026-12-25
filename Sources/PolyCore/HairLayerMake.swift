import Foundation
import simd

extension HairStyle {
    /// Lays all layers over a close cap.
    func drawn(_ layers: [HairLayer], on head: HairHead, meshID: MeshID) throws -> Made {
        var cap = HairMesh(), growth = HairLayerGrowth(head)
        cap.addCap(on: head, above: { min(HairGrowth.hairline($0), head.paint($0)) }, gap: 0.022, turns: 36, rings: 7, uneven: 0, slot: HairLayerMesh.shade)
        for (number, var layer) in layers.enumerated() {
            // Shuffle moves the locks of every layer.
            layer.seed = layer.seed &+ (seed &- 1) &* 7919
            growth.grow(layer, number: number)
        }
        let locks = growth.mesh, first = cap.points.count, faces = cap.faces + locks.faces.map { $0.map { $0 + first } }
        guard faces.count <= 400_000 else { throw PolyCoreError.invalidOperation("This hair would have more than 400,000 faces. Use fewer locks, or shorter guides.") }
        func facing(_ way: SIMD3<Double>) -> SIMD3<Float> { SIMD3<Float>(simd_normalize(head.place.transformDirection(way))) }
        let normals = cap.faces.flatMap { $0.map { facing(HairLayerMesh.round(cap.points[$0])) } } + locks.normals.flatMap { $0.map(facing) }
        let mesh = try MeshHandle.buildFromRaw(id: meshID, positions: (cap.points + locks.points).map(head.place.transformPoint), faceCornerCounts: faces.map { UInt32($0.count) },
                                               faceVertexIndices: faces.flatMap { $0.map(UInt32.init) }, cornerUVs: cap.uvs + locks.uvs.flatMap { $0 }, cornerNormals: normals,
                                               faceMaterialSlots: cap.slots + locks.slots).get().mesh
        return Made(mesh: mesh, hasBand: locks.slots.contains(HairLayerMesh.ribbon), hasRoots: false, hasShine: locks.slots.contains(HairLayerMesh.shine), hasShade: true, triangles: faces.reduce(0) { $0 + $1.count - 2 },
                    groom: nil, place: head.place, places: Array(repeating: nil, count: first) + locks.places)
    }
}
