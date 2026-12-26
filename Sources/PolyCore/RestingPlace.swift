import simd

/// Finds where a new shape can stand on the ground without cutting into what is already there.
public enum RestingPlace {
    private static let gap = 0.25
    private static let rings = 6

    /// How much smaller a new shape has to be to suit what is already there: the middle one of its neighbors sets the size. It never grows.
    public static func scale(for shape: BoundingBox3d, among taken: [BoundingBox3d]) -> Double {
        func length(_ box: BoundingBox3d) -> Double { (box.max - box.min).max() }
        let sizes = taken.filter { $0.isValid && $0.max.y > 0.05 }.map(length).filter { $0 > 0 }.sorted()
        guard shape.isValid, length(shape) > 0, !sizes.isEmpty else { return 1 }
        let count = sizes.count, middle = (sizes[(count - 1) / 2] + sizes[count / 2]) / 2
        return [1, 0.5, 0.25, 0.1, 0.05, 0.025].first { length(shape) * $0 <= middle * 1.25 } ?? 0.01
    }

    /// - Parameters:
    ///   - shape: The new shape's own bounds.
    ///   - taken: The bounds of everything in the scene.
    /// - Returns: How far to move the shape. Try the middle, then the nearby rings, then step past any remaining blockers along X.
    public static func offset(for shape: BoundingBox3d, among taken: [BoundingBox3d]) -> SIMD3<Double> {
        guard shape.isValid else { return .zero }
        let lift = SIMD3(0, -shape.min.y, 0)
        let size = shape.extents, reach = max(size.max(), 1e-3), close = 1e-6 * reach
        // A flat patch at a solid's feet is hidden too. Ignore floors, things overhead and
        // surrounding scenery such as rooms and terrain, but keep small objects in small scenes.
        let ceiling = size.y > close ? size.y - close : close
        let obstacles = taken.filter {
            $0.isValid && $0.max.y > close && $0.min.y < ceiling && $0.extents.max() <= 8 * reach
        }
        func isFree(_ place: SIMD3<Double>) -> Bool {
            let low = shape.min + place, high = shape.max + place
            return obstacles.allSatisfy {
                low.x >= $0.max.x || high.x <= $0.min.x || low.z >= $0.max.z || high.z <= $0.min.z
            }
        }
        if isFree(lift) { return lift }
        let clearance = 0.15 * reach
        let step = max(size.x, size.z) / 2 + min(gap, clearance)
        for ring in 1...rings {
            let reach = step * Double(ring)
            for (x, z) in [(1.0, 0.0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, 1), (1, -1), (-1, -1)] {
                let place = lift + SIMD3(x * reach, 0, z * reach)
                if isFree(place) { return place }
            }
        }
        // All nearby probes are occupied. Walk the intervals that cross the original
        // footprint in Z. Moving right cannot re-enter an interval already passed.
        let row = obstacles.filter { shape.min.z < $0.max.z && shape.max.z > $0.min.z }
        var x = 0.0
        for block in row.sorted(by: { $0.min.x == $1.min.x ? $0.max.x > $1.max.x : $0.min.x < $1.min.x }) {
            if shape.max.x + x <= block.min.x { break }
            if shape.min.x + x < block.max.x { x = block.max.x + clearance - shape.min.x }
        }
        return lift + SIMD3(x, 0, 0)
    }

    /// How far to the right copies have to go so that they stand beside the first ones, and not inside anything else.
    /// - Parameters:
    ///   - group: The bounds of what is copied, one box for each object. A light or a camera is a box without size.
    ///   - taken: The bounds of everything in the scene, the copied objects included.
    ///   - inPlace: The copies may stay where they are when nothing like them stands there, as after pasting into another project.
    /// - Returns: The way along the x axis. A crowded scene gets the first step beside the group.
    public static func aside(_ group: [BoundingBox3d], among taken: [BoundingBox3d], inPlace: Bool = false) -> Double {
        let boxes = group.filter(\.isValid), whole = boxes.reduce(BoundingBox3d.empty) { $0.union($1) }
        guard whole.isValid else { return inPlace ? 0 : 0.5 }
        func touches(_ a: BoundingBox3d, _ b: BoundingBox3d, _ way: Double) -> Bool {
            // Feet that dip into the ground a little do not count.
            let slack = (a.max - a.min) * 0.02
            return a.min.x + way + slack.x < b.max.x && a.max.x + way - slack.x > b.min.x
                && a.min.y + slack.y < b.max.y && a.max.y - slack.y > b.min.y && a.min.z + slack.z < b.max.z && a.max.z - slack.z > b.min.z
        }
        /// Nearly the same box in nearly the same place: the first one, or an earlier copy, perhaps in another pose.
        func isTwin(_ a: BoundingBox3d, _ b: BoundingBox3d) -> Bool {
            let size = a.max - a.min, reach = max(0.01, size.max() * 0.25)
            return simd_distance(a.center, b.center) <= reach && simd_reduce_max(simd_abs((b.max - b.min) - size)) <= reach
        }
        // What the group already stands on or in, such as a floor or a room, is no obstacle.
        var isTaken = !inPlace, obstacles = [BoundingBox3d]()
        for box in taken where box.isValid {
            if boxes.contains(where: { isTwin($0, box) }) { isTaken = true; obstacles.append(box) }
            else if box.min != box.max, !touches(whole, box, 0) { obstacles.append(box) }
        }
        guard isTaken else { return 0 }
        let width = whole.max.x - whole.min.x, first = width > 0.0001 ? width * 1.1 : 0.5
        // Many shapes together are looked at as one.
        let shapes = boxes.count > 64 ? [whole] : boxes
        for step in 0..<200 {
            let way = first + Double(step) * first / 4
            if !obstacles.contains(where: { box in shapes.contains { $0.min == $0.max ? isTwin(BoundingBox3d(min: $0.min + [way, 0, 0], max: $0.max + [way, 0, 0]), box) : touches($0, box, way) } }) { return way }
        }
        return first
    }
}
