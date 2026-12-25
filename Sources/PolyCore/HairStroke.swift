import Foundation
import simd

/// A lock that someone draws over a head in the 3D view. Every move of the pointer is a ray, and the rays become a guide that lies on the head and hangs free below it.
public struct HairStroke: Sendable {
    /// Where the hair lies, in the measure of the head.
    public private(set) var points: [SIMD3<Double>] = []
    private let head: HairHead
    /// How far over the skin a drawn lock lies, so that it shows on top of the hair that is there.
    public static let lift = 0.16
    public static let layerName = "Drawn Locks"

    public init(on head: HairHead) { self.head = head }

    /// Goes on under a ray in the measure of the head. The first one must meet the head. Says whether the stroke has grown.
    @discardableResult
    public mutating func add(origin: SIMD3<Double>, direction: SIMD3<Double>) -> Bool {
        guard origin.isFinite, direction.isFinite, simd_length(direction) > 1e-12 else { return false }
        let way = simd_normalize(direction), middle = -simd_dot(origin, way)
        func gap(_ t: Double) -> Double { let at = origin + way * t, far = max(simd_length(at), 1e-9); return far - head.radius(at / far) - Self.lift }
        var found: SIMD3<Double>?, t = max(0, middle - 1.6)
        if gap(t) > 0 {
            while t < middle + 0.02 {
                t += 0.02
                guard gap(t) <= 0 else { continue }
                var (near, away) = (t, t - 0.02)
                for _ in 0..<12 { let half = (near + away) / 2; if gap(half) <= 0 { near = half } else { away = half } }
                found = origin + way * near
                break
            }
        }
        if found == nil, let last = points.last {
            // Beside and below the head hair hangs free, as far from the viewer as it was.
            let depth = simd_dot(last - origin, way)
            if depth > 0 { found = origin + way * depth }
        }
        guard let found, simd_reduce_max(simd_abs(found)) < 7, points.last.map({ simd_distance($0, found) > 0.012 }) ?? true else { return false }
        points.append(found)
        return true
    }

    /// The guide: smooth, with a few even points, and rooted in the skin. Nil while the stroke is too short for a lock.
    public var guide: [SIMD3<Double>]? {
        guard points.count > 1 else { return nil }
        var line = points
        for _ in 0..<3 where line.count > 2 { line = line.indices.map { $0 == 0 || $0 == line.count - 1 ? line[$0] : (line[$0 - 1] + line[$0] * 2 + line[$0 + 1]) / 4 } }
        var marks = [0.0]
        for i in 1..<line.count { marks.append(marks[i - 1] + simd_distance(line[i - 1], line[i])) }
        guard let long = marks.last, long > 0.08 else { return nil }
        let count = min(10, max(3, Int((long / 0.18).rounded()) + 1))
        var even: [SIMD3<Double>] = [], at = 1
        for i in 0..<count {
            let mark = long * Double(i) / Double(count - 1)
            while at < line.count - 1, marks[at] < mark { at += 1 }
            even.append(simd_mix(line[at - 1], line[at], SIMD3(repeating: min(1, max(0, (mark - marks[at - 1]) / max(marks[at] - marks[at - 1], 1e-12))))))
        }
        let out = simd_normalize(even[0])
        even[0] = out * (head.radius(out) + 0.03)
        return even
    }
}

public extension HairStyle {
    /// The same drawn hair with one more lock along a guide. Drawn locks share a layer, so that its settings change all of them together.
    func drawing(_ guide: [SIMD3<Double>]) throws -> HairStyle {
        guard var layers else { throw PolyCoreError.invalidOperation("Locks can be drawn on hair in layers. Choose a style under Drawn in Layers first.") }
        if let at = layers.lastIndex(where: { $0.name.hasPrefix(HairStroke.layerName) && $0.kind == .locks && $0.guides.count < HairLayer.mostGuides }) {
            layers[at].guides.append(guide)
        } else {
            var layer = HairLayer(HairStyle.freeName(HairStroke.layerName, in: layers), guides: [guide])
            (layer.locks, layer.width, layer.thickness, layer.spread, layer.taper, layer.split, layer.bend) = (1, 0.075, 0.036, 0, 0.6, 2, 0.12)
            (layer.mess, layer.strays, layer.shine, layer.depth) = (0.1, 0, layers.first { $0.kind == .locks }?.shine ?? 0, 0)
            layers.append(layer)
        }
        var next = self
        next.layers = layers
        if let problem = next.problem { throw PolyCoreError.invalidOperation(problem) }
        return next
    }
}

public extension DocumentSnapshot {
    /// The head of a figure, and the way from its measure to the world while its head bone stands at `bone`.
    func hairCanvas(of wearer: ObjectID, bone: (JointID) -> simd_double4x4?) throws -> (head: HairHead, world: simd_double4x4) {
        let head = try hairHead(of: wearer)
        guard let id = objects[wearer]?.kind.meshData?.skinBinding?.skeletonID, let rig = skeletons[id] else { throw PolyCoreError.invalidOperation("Choose a character to draw hair on.") }
        let top = try HumanBones.found(in: rig).head
        guard let joint = rig.joints.first(where: { $0.id == top }), let now = bone(top) else { throw PolyCoreError.invalidOperation("The head of this character is not shown.") }
        return (head, now * joint.inverseBindMatrix * matrix(of: wearer, asSeenBy: rig) * head.place)
    }
}
