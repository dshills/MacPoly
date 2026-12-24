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
    /// - Returns: How far to move the shape. The middle comes first, then the nearest free spot around it. A crowded scene gets the middle.
    public static func offset(for shape: BoundingBox3d, among taken: [BoundingBox3d]) -> SIMD3<Double> {
        guard shape.isValid else { return .zero }
        let lift = SIMD3(0, -shape.min.y, 0)
        let size = shape.max - shape.min
        // Something flat to stand on, such as a floor, is no obstacle.
        let obstacles = taken.filter { $0.isValid && $0.max.y > 0.05 && $0.min.y < size.y }
        func isFree(_ place: SIMD3<Double>) -> Bool {
            let low = shape.min + place, high = shape.max + place
            return obstacles.allSatisfy {
                low.x >= $0.max.x || high.x <= $0.min.x || low.z >= $0.max.z || high.z <= $0.min.z || low.y >= $0.max.y || high.y <= $0.min.y
            }
        }
        if isFree(lift) { return lift }
        let step = max(size.x, size.z) / 2 + gap
        for ring in 1...rings {
            let reach = step * Double(ring)
            for (x, z) in [(1.0, 0.0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, 1), (1, -1), (-1, -1)] {
                let place = lift + SIMD3(x * reach, 0, z * reach)
                if isFree(place) { return place }
            }
        }
        return lift
    }
}
