import Foundation
import PolyCore
import simd

/// Native tiles use a top-left origin in each tile. Blender uses a bottom-left
/// origin. Both number rows upward from 1001, so faces flip within their row.
enum BlendUDIM {
    static func row(_ coordinates: ArraySlice<SIMD2<Float>>) -> Double {
        guard !coordinates.isEmpty else { return 0 }
        return floor(coordinates.reduce(0) { $0+Double($1.y) }/Double(coordinates.count))
    }

    /// The mesh reader flips V globally. Move other rows back into place.
    static func restore(in doc: inout DocumentSnapshot) throws {
        var maps = [MeshID:Set<UInt32>]()
        for object in doc.objects.values {
            guard let data = object.kind.meshData, let mesh = doc.meshes[data.meshID] else { continue }
            maps[data.meshID,default:[]].formUnion(layers(mesh,data.materialSlots.compactMap { $0.flatMap { doc.materials[$0] } }))
        }
        for (id,layers) in maps {
            guard var mesh = doc.meshes[id] else { continue }
            for layer in layers.sorted() {
                guard var values = mesh.uvCoordinates(layerID:layer) else { continue }
                var changed = false
                for face in mesh.faces {
                    let range = Int(face.cornerStart)..<(Int(face.cornerStart)+Int(face.cornerCount))
                    let row = row(values[range])
                    guard row != 0 else { continue }
                    changed = true
                    for i in range { values[i].y -= Float(2*row) }
                }
                if changed { mesh = try mesh.replacingUVLayer(layer,coordinates:values) }
            }
            doc.meshes[id] = mesh
        }
    }

    static func layers(_ mesh: MeshHandle, _ materials: [MaterialResource]) -> Set<UInt32> {
        Set(materials.flatMap(\.allTextureBindings).filter { $0.udimTiles != nil }.map { $0.uvLayerID ?? mesh.renderUVLayerID })
    }
}
