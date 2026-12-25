import Foundation
import PolyCore
import PolyGeometry
import simd

extension ColorDepthFit {
    /// How deep the part of an object with one material slot is, as it looks with its modifiers. Nil when it has no volume.
    public static func depth(of id: ObjectID, slot: Int, in snapshot: DocumentSnapshot) -> Double? {
        guard snapshot.objects[id]?.kind.meshData != nil, let alone = try? AssetExtract(.object(id), from: snapshot).snapshot else { return nil }
        let packet = SceneEvaluator().evaluate(snapshot: alone, frame: 0)
        let place = snapshot.worldMatrix(objectID: id) * (packet.worldMatrices[id] ?? alone.worldMatrix(objectID: id)).inverse
        var volume = 0.0, area = 0.0
        for instance in packet.instances where instance.objectID == id {
            guard let mesh = packet.meshes[instance.contentKey]?.displayMesh else { continue }
            let matrix = place * instance.worldMatrix, points = mesh.vertices, corners = mesh.indices
            let faces = mesh.submeshes.filter { Int($0.materialSlot) == slot }
                .flatMap { Int($0.indexOffset)..<Int($0.indexOffset + $0.indexCount) }
            func point(_ corner: Int) -> SIMD3<Double> {
                let p = points[Int(corners[corner])].position, moved = matrix * SIMD4(Double(p.x), Double(p.y), Double(p.z), 1)
                return SIMD3(moved.x, moved.y, moved.z)
            }
            guard !faces.isEmpty else { continue }
            // Measured from the middle, so a missing lid or bottom changes little.
            let middle = faces.reduce(SIMD3<Double>.zero) { $0 + point($1) } / Double(faces.count)
            var own = 0.0
            for i in stride(from: 0, to: faces.count - 2, by: 3) {
                let a = point(faces[i]) - middle, b = point(faces[i + 1]) - middle, c = point(faces[i + 2]) - middle
                own += simd_dot(a, simd_cross(b, c)) / 6
                area += simd_length(simd_cross(b - a, c - a)) / 2
            }
            volume += abs(own)
        }
        return depth(volume: volume, area: area)
    }
}
