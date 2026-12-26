import Foundation
import PolyCore
import simd

/// How far an object reaches down from its pivot, however it is turned. Made once for each shape.
/// The points lie in small boxes, so that a heavy shape is not searched point by point.
final class Underside: Sendable {
    private struct Box { var low: SIMD3<Double>, high: SIMD3<Double>, points: Range<Int> }
    let key: String
    private let points: [SIMD3<Double>]
    private let boxes: [Box]
    private let lowestY: Double, highestY: Double

    // NSCache can be used from every thread.
    private nonisolated(unsafe) static let made: NSCache<NSString, Underside> = {
        let cache = NSCache<NSString, Underside>()
        cache.totalCostLimit = 64 << 20
        return cache
    }()

    /// Nil for things without a shape. Those stand on their pivot. A shape that bones, shape keys or nodes change counts as it is without them,
    /// so that a walking character does not bob up and down with its own poses.
    static func of(_ id: ObjectID, in snapshot: DocumentSnapshot, world: simd_double4x4, seconds: Double) -> Underside? {
        guard let (key, shape) = GroundSurface.shape(of: id, in: snapshot, world: world, seconds: seconds) else { return nil }
        if let known = made.object(forKey: key as NSString) { return known }
        let mesh = shape()
        let cloud = withExtendedLifetime(mesh) { mesh.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) } }
        guard let underside = Underside(cloud, key: key) else { return nil }
        made.setObject(underside, forKey: key as NSString, cost: underside.points.count * MemoryLayout<SIMD3<Double>>.stride)
        return underside
    }

    init?(_ cloud: [SIMD3<Double>], key: String = "") {
        guard let first = cloud.first else { return nil }
        self.key = key
        let low = cloud.reduce(first, simd_min), high = cloud.reduce(first, simd_max)
        lowestY = low.y
        highestY = high.y
        guard cloud.count > 256 else {
            (points, boxes) = (cloud, [Box(low: low, high: high, points: cloud.indices)])
            return
        }
        let side = 8, step = simd_max(high - low, SIMD3(repeating: 1e-12)) / Double(side)
        var cells = [[SIMD3<Double>]](repeating: [], count: side * side * side)
        for p in cloud {
            let at = simd_min((p - low) / step, SIMD3(repeating: Double(side - 1)))
            cells[Int(at.x) + side * (Int(at.y) + side * Int(at.z))].append(p)
        }
        var points = [SIMD3<Double>](), boxes = [Box]()
        points.reserveCapacity(cloud.count)
        for cell in cells {
            guard let first = cell.first else { continue }
            boxes.append(Box(low: cell.reduce(first, simd_min), high: cell.reduce(first, simd_max), points: points.count..<points.count + cell.count))
            points += cell
        }
        (self.points, self.boxes) = (points, boxes)
    }

    /// How far below the pivot the lowest point lies, seen along `up` in the scene. Below zero, the whole object floats above its pivot.
    func depth(_ world: simd_double4x4, up: SIMD3<Double> = SIMD3(0, 1, 0)) -> Double {
        // The height of a point is one product in the object's own space.
        func along(_ c: SIMD4<Double>) -> Double { c.x * up.x + c.y * up.y + c.z * up.z }
        let axis = SIMD3(along(world.columns.0), along(world.columns.1), along(world.columns.2))
        // Yaw and scale leave the vertical support at one of the two original extrema.
        // Even a small tilt can change the contact point on a wide shape.
        if axis.x == 0 && axis.z == 0 { return -axis.y * (axis.y < 0 ? highestY : lowestY) }

        // Project each box's lowest corner and find the first box in the same pass.
        var floors = [Double]()
        floors.reserveCapacity(boxes.count)
        var first = 0
        for box in boxes {
            let corner = SIMD3(axis.x < 0 ? box.high.x : box.low.x,
                               axis.y < 0 ? box.high.y : box.low.y,
                               axis.z < 0 ? box.high.z : box.low.z)
            let floor = simd_dot(corner, axis)
            if floors.isEmpty || floor < floors[first] { first = floors.count }
            floors.append(floor)
        }
        var lowest = Double.infinity
        func search(_ box: Int) { for i in boxes[box].points { lowest = min(lowest, simd_dot(points[i], axis)) } }
        // The box that reaches lowest comes first. Most others cannot beat it then.
        search(first)
        for box in boxes.indices where box != first && floors[box] < lowest { search(box) }
        return -lowest
    }
}
