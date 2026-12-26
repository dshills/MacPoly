import Foundation
import PolyGeometry
import simd

/// Lets the large flat faces of a low-poly shape take shadow as one round shape. Points, faces and pictures stay where they are.
public extension MeshHandle {
    /// Edges steeper than this stay hard, such as those of a box or a buckle. A limb with only five sides still counts as round.
    static let roundingLimit = 80.0 * Double.pi / 180

    /// The mesh with smooth directions across the flat faces of the chosen material slots. Edges that somebody marked as sharp stay
    /// sharp, steep ones become so, and directions set by hand win over both. Next to slots in `marked` only the marks of a person count,
    /// because lines are drawn along them. Nil when no face there is flat.
    func roundingFlatFaces(slots: Set<UInt32>, marked: Set<UInt32> = [], limit: Double = roundingLimit) -> MeshHandle? {
        let faces = faces, smooth = UInt32(PG_FACE_SMOOTH.rawValue)
        let flat = faces.map { slots.contains($0.materialSlot) && $0.flags & smooth == 0 }
        guard flat.contains(true) else { return nil }
        let corners = corners, places = Dictionary(vertices.map { ($0.id, SIMD3($0.position.x, $0.position.y, $0.position.z)) }, uniquingKeysWith: { a, _ in a })
        let directions = faces.map { face -> SIMD3<Double> in
            let start = Int(face.cornerStart), count = Int(face.cornerCount)
            guard count >= 3, start + count <= corners.count else { return .zero }
            let points = (0..<count).compactMap { places[corners[start + $0].vertexID] }
            guard points.count == count else { return .zero }
            var sum = SIMD3<Double>.zero
            for i in 1..<(count - 1) { sum += simd_cross(points[i] - points[0], points[i + 1] - points[0]) }
            let length = simd_length(sum)
            return length > 1e-18 ? sum / length : .zero
        }
        var first = [UInt64: Int](), steep = Set<UInt64>()
        let least = cos(limit), byHand = faces.map { marked.contains($0.materialSlot) }
        for (i, face) in faces.enumerated() {
            for corner in Int(face.cornerStart)..<min(corners.count, Int(face.cornerStart) + Int(face.cornerCount)) {
                let edge = corners[corner].edgeID
                guard let other = first[edge] else { first[edge] = i; continue }
                // Two faces that were smooth before keep the edge between them as it was.
                if flat[i] || flat[other], !byHand[i], !byHand[other], simd_dot(directions[i], directions[other]) < least { steep.insert(edge) }
            }
        }
        var made = self
        if !steep.isEmpty {
            guard let marked = try? made.setEdgeFlags(edgeIDs: steep.sorted(), setFlags: UInt32(PG_EDGE_SHARP.rawValue)).get().mesh else { return nil }
            made = marked
        }
        return try? made.setFaceAttributes(faceIDs: zip(faces, flat).filter(\.1).map(\.0.id), smooth: true).get().mesh
    }
}

/// Rounded meshes that were worked out before, so that a character that moves asks only once.
public final class RoundedMeshes: @unchecked Sendable {
    private struct Key: Hashable { let mesh: String, slots: Set<UInt32>, marked: Set<UInt32> }
    private let lock = NSLock()
    private var known: [Key: MeshHandle?] = [:]

    public init() {}

    public func clear() {
        lock.withLock { known.removeAll() }
    }

    public func mesh(_ mesh: MeshHandle, slots: Set<UInt32>, marked: Set<UInt32> = []) -> MeshHandle {
        let key = Key(mesh: mesh.contentHashHex, slots: slots, marked: marked)
        if let found = lock.withLock({ known[key] }) { return found ?? mesh }
        let made = mesh.roundingFlatFaces(slots: slots, marked: marked)
        lock.withLock {
            if known.count >= 64 { known.removeAll() }
            known[key] = .some(made)
        }
        return made ?? mesh
    }
}
