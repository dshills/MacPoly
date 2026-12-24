import Foundation
import PolyCore
import PolyGeometry

/// Cuts pieces whose boxes are nearly empty, such as rings, frames and curved twigs, into parts that lie closer together.
/// Only the UV map gets a new seam. The mesh stays as it is.
struct TextureSetCuts {
    /// Coordinates with every new part moved away from its neighbors, ready to be packed again.
    let coordinates: [[SIMD2<Float>]]
    let pieces: Int

    /// - Parameters:
    ///   - packed: Where the pieces lie in the finished square, so that the room they take can be compared with the gap.
    ///   - gap: Free room around each piece in the same unit.
    ///   - turns: Whether pieces may turn by any angle to fit.
    init?(_ parts: [TextureSetPart], packed: [[SIMD2<Float>]], gap: Double, turns: Bool) {
        var result = packed, cut = 0, places = [[Bool]: Int]()
        for (index, part) in parts.enumerated() {
            let faces = Faces(part.base, uv: packed[index], turns: turns)
            for piece in faces.components(Array(0..<faces.count)) {
                let found = faces.best(piece, gap: gap, path: [])
                guard found.parts.count > 1 else { continue }
                cut += 1
                for (path, members) in found.parts {
                    // Equal pieces that share a place are cut alike and move alike, so they still share it.
                    let place = places[path] ?? places.count + 1
                    places[path] = place
                    let shift = SIMD2(Float(place % 16), Float(place / 16)) * 2
                    for face in members { for corner in faces.corners[face] { result[index][corner] += shift } }
                }
            }
        }
        // Far from zero, coordinates are too coarse.
        guard cut > 0, places.count < 256 else { return nil }
        coordinates = result
        pieces = cut
    }

    private struct Faces {
        let corners: [Range<Int>]
        private let uv: [SIMD2<Float>]
        private let directions: [SIMD2<Float>]
        private let centers: [SIMD2<Float>]
        private let neighbors: [[Int]]

        var count: Int { corners.count }

        init(_ mesh: MeshHandle, uv: [SIMD2<Float>], turns: Bool) {
            struct Edge: Hashable { let a: UInt64, b: UInt64 }
            var corners = [Range<Int>](), centers = [SIMD2<Float>]()
            var open = [Edge: [(face: Int, a: SIMD2<Float>, b: SIMD2<Float>)]](), neighbors = [[Int]](repeating: [], count: mesh.faceCount)
            withExtendedLifetime(mesh) {
                let all = mesh.corners
                for (number, face) in mesh.faces.enumerated() {
                    let range = Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)
                    var sum = SIMD2<Float>.zero
                    for i in range {
                        sum += uv[i]
                        let next = i + 1 == range.upperBound ? range.lowerBound : i + 1
                        let v = all[i].vertexID, w = all[next].vertexID
                        let edge = v < w ? Edge(a: v, b: w) : Edge(a: w, b: v), a = v < w ? uv[i] : uv[next], b = v < w ? uv[next] : uv[i]
                        for other in open[edge] ?? [] where meets(other.a, a) && meets(other.b, b) {
                            neighbors[number].append(other.face)
                            neighbors[other.face].append(number)
                        }
                        open[edge, default: []].append((number, a, b))
                    }
                    corners.append(range); centers.append(sum / Float(max(1, range.count)))
                }
            }
            (self.corners, self.uv, self.centers, self.neighbors) = (corners, uv, centers, neighbors)
            directions = (0..<(turns ? 16 : 1)).map { SIMD2(cos(Float($0) * .pi / 32), sin(Float($0) * .pi / 32)) }
        }

        func components(_ faces: [Int]) -> [[Int]] {
            var left = Set(faces), result = [[Int]]()
            for seed in faces where left.remove(seed) != nil {
                var piece = [seed], next = 0
                while next < piece.count {
                    for other in neighbors[piece[next]] where left.remove(other) != nil { piece.append(other) }
                    next += 1
                }
                result.append(piece)
            }
            return result
        }

        /// The cheapest way to lay out a connected piece, and the room it takes. A path names the side of each cut.
        func best(_ faces: [Int], gap: Double, path: [Bool]) -> (room: Double, parts: [(path: [Bool], faces: [Int])]) {
            var room = Double.infinity, size = SIMD2<Double>.zero, axis = SIMD2<Float>(1, 0)
            for along in directions {
                let across = SIMD2(-along.y, along.x)
                var low = SIMD2<Float>(repeating: .infinity), high = -low
                for face in faces {
                    for i in corners[face] {
                        let p = SIMD2((uv[i] * along).sum(), (uv[i] * across).sum())
                        low = pointwiseMin(low, p); high = pointwiseMax(high, p)
                    }
                }
                let box = SIMD2<Double>(high - low), taken = (box.x + gap) * (box.y + gap)
                if taken < room * (1 - 1e-6) { (room, size, axis) = (taken, box, along) }
            }
            let whole: (room: Double, parts: [(path: [Bool], faces: [Int])]) = (room, [(path: path, faces: faces)])
            // A thin or small piece already lies as close to the others as the gap allows.
            guard faces.count > 1, path.count < 12, min(size.x, size.y) > gap else { return whole }
            for side in size.x >= size.y ? [0, 1] : [1, 0] {
                // Between the centers of the outer faces, because a large face can reach across the middle of the box.
                let direction = side == 0 ? axis : SIMD2(-axis.y, axis.x), places = faces.map { (centers[$0] * direction).sum() }
                guard let least = places.min(), let most = places.max(), most - least > 1e-4 else { continue }
                let border = (least + most) / 2 - 1e-5
                let sides = [zip(faces, places).filter { $1 < border }.map(\.0), zip(faces, places).filter { $1 >= border }.map(\.0)]
                guard !sides[0].isEmpty, !sides[1].isEmpty else { continue }
                var total = 0.0, parts = [(path: [Bool], faces: [Int])]()
                for (half, members) in sides.enumerated() {
                    // Two loose ends on one side are pieces of their own.
                    for (number, piece) in components(members).enumerated() {
                        var next = path
                        next.append(half == 1)
                        next.append(contentsOf: repeatElement(true, count: number))
                        next.append(false)
                        let found = best(piece, gap: gap, path: next)
                        total += found.room
                        parts.append(contentsOf: found.parts)
                    }
                }
                // A seam has to be worth it.
                if total < room * 0.7 { return (room: total, parts: parts) }
                return whole
            }
            return whole
        }
    }
}

/// A difference that only comes from rounding.
private func meets(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Bool { abs(a.x - b.x) < 1e-5 && abs(a.y - b.y) < 1e-5 }
