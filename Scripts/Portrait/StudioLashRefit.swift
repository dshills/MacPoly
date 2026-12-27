import Foundation
import PolyCore
import simd

/// Call inside FigureShape.faceCommand after the dentition pass, before
/// applying the moves and expression shifts. No new scene fields required.
enum StudioLashRefit {
    typealias Point = SIMD3<Double>
    typealias Deltas = [UInt64: Point]
    static func refit(
        _ mesh: MeshHandle, slot: UInt32, before: MeshHandle, moves: inout Deltas,
        was: inout [String: Deltas], will: inout [String: Deltas]
    ) throws {
        let invalid = PolyCoreError.invalidOperation(
            "Refit the remodeled lashes in Studio before reshaping the face.")
        let faces = mesh.faces.filter { $0.materialSlot == slot }
        guard !faces.isEmpty else { return }
        var ids = Set<UInt64>()
        for f in faces {
            guard f.cornerCount == 3 else { throw invalid }
            for i in f.cornerStart..<(f.cornerStart + 3) { ids.insert(mesh.corners[Int(i)].vertexID) }
        }
        let ordered = mesh.vertices.map(\.id).filter { ids.contains($0) }
        guard ordered.count % 18 == 0, faces.count == ordered.count / 18 * 30 else { throw invalid }
        let points = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, Point(pgVec3d: $0.position)) })
        // Search the actual edited lid, excluding lash triangles and teeth.
        let positions = before.vertices.compactMap { points[$0.id] }
        guard positions.count == before.vertexCount, let lid = before.deformedKeepingFolds(to: positions) else {
            throw invalid
        }
        let index = try lid.makeSurfaceIndex().get()
        let vertices = Dictionary(uniqueKeysWithValues: lid.corners.map { ($0.id, $0.vertexID) })
        let names = Set(was.keys).intersection(will.keys)
        for start in stride(from: 0, to: ordered.count, by: 18) {
            let group = ordered[start..<(start + 18)]
            let center = group.prefix(3).reduce(Point.zero) { $0 + points[$1]! } / 3
            guard let hit = index.nearest(to: center, maxDistance: 0.0001) else { throw invalid }
            let anchors = (0..<3).compactMap { vertices[hit.cornerIDs[$0]] }
            guard anchors.count == 3 else { throw invalid }
            func sample(_ field: Deltas) -> Point {
                var value = Point.zero
                for j in 0..<3 { value += (field[anchors[j]] ?? .zero) * hit.barycentric[j] }
                return value
            }
            let shift = sample(moves)
            for id in group { moves[id] = shift }
            for name in names {
                let a = sample(was[name]!)
                let b = sample(will[name]!)
                guard a != b else { continue }
                for id in group {
                    was[name]![id] = a
                    will[name]![id] = b
                }
            }
        }
    }
}
