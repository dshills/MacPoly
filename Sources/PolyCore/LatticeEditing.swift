import CoreGraphics
import Foundation
import simd

public extension LatticeSource {
    /// Where a control point is, in the space of the lattice.
    func place(at index: Int) -> SIMD3<Double>? { restPoint(at: index).map { $0 + offsets[index] } }

    /// Pairs of neighbouring control points, for drawing the cage.
    var edges: [(Int, Int)] {
        let u = resolutionU, v = resolutionV
        return offsets.indices.flatMap { i -> [(Int, Int)] in
            var pairs = [(Int, Int)]()
            if i % u + 1 < u { pairs.append((i, i + 1)) }
            if (i / u) % v + 1 < v { pairs.append((i, i + u)) }
            if i + u * v < offsets.count { pairs.append((i, i + u * v)) }
            return pairs
        }
    }

    /// Moves, turns or scales control points in the scene. `world` takes lattice space to world space.
    func moving(_ chosen: Set<Int>, by request: MeshEditTransform, world: simd_double4x4) throws -> LatticeSource {
        try validate()
        guard !chosen.isEmpty, chosen.allSatisfy(offsets.indices.contains) else { throw PolyCoreError.invalidOperation("Select lattice points first.") }
        let inverse = world.inverse
        guard world.isFinite, inverse.isFinite else {
            throw PolyCoreError.invalidOperation("This object or its lattice has a zero or invalid scale. Fix the scale first.")
        }
        let motion = try request.matrix(), places = offsets.indices.map { world.transformPoint(place(at: $0) ?? .zero) }
        var weights = [Double](repeating: 0, count: places.count)
        for i in chosen { weights[i] = 1 }
        if let radius = request.proportionalRadius {
            guard chosen.count * places.count <= 20_000_000 else {
                throw PolyCoreError.invalidOperation("Too many lattice points for Soft Select. Select fewer points or turn it off.")
            }
            let sources = chosen.map { places[$0] }
            for i in places.indices where weights[i] == 0 {
                let nearest = sources.reduce(Double.infinity) { min($0, simd_distance_squared($1, places[i])) }
                weights[i] = request.falloff.weight(distance: nearest.squareRoot(), radius: radius)
            }
        }
        var result = self
        for i in places.indices where weights[i] > 0 {
            let center = request.individualOrigins ? places[i] : request.pivot
            let goal = motion.transformPoint(places[i] - center) + center
            // Adding the change keeps a point that does not move exactly where it was.
            result.offsets[i] += inverse.transformDirection((goal - places[i]) * weights[i])
        }
        try result.validate()
        return result
    }

    /// The control point under the pointer. The nearer to the eye wins between equals.
    func point(at p: SIMD2<Double>, world: simd_double4x4, lens: CanvasLens, radius: Double = 9) -> Int? {
        var best: (index: Int, distance: Double, depth: Double)?
        for i in offsets.indices {
            guard let place = place(at: i), let seen = lens.seen(world.transformPoint(place)) else { continue }
            let distance = simd_distance(SIMD2(seen.x, seen.y), p)
            guard distance <= radius else { continue }
            if let best, distance > best.distance + 0.5 || (distance > best.distance - 0.5 && seen.z >= best.depth) { continue }
            best = (i, distance, seen.z)
        }
        return best?.index
    }

    func points(in box: CGRect, world: simd_double4x4, lens: CanvasLens) -> Set<Int> {
        let box = box.standardized
        return points(world: world, lens: lens) { box.contains(CGPoint(x: $0.x, y: $0.y)) }
    }

    /// Every point whose place on screen is wanted.
    func points(world: simd_double4x4, lens: CanvasLens, where isWanted: (SIMD2<Double>) -> Bool) -> Set<Int> {
        Set(offsets.indices.filter { i in
            place(at: i).flatMap { lens.screen(world.transformPoint($0)) }.map { isWanted(SIMD2($0.x, $0.y)) } ?? false
        })
    }
}
