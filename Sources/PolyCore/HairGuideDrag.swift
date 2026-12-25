import Foundation
import simd

/// Bends a guide of drawn hair by one of its points. The points beside it follow softly, the root stays on the head, and nothing sinks into the skin.
public struct HairGuideDrag: Sendable {
    /// One point of a guide. A layer on both sides shows its guides twice, and either one bends both.
    public struct Handle: Hashable, Sendable {
        public var layer: HairLayer.ID, guide: Int, point: Int, isFlipped = false
        public init(layer: HairLayer.ID, guide: Int, point: Int, isFlipped: Bool = false) { (self.layer, self.guide, self.point, self.isFlipped) = (layer, guide, point, isFlipped) }
    }

    /// A line of sight in the measure of the head.
    public struct Ray: Sendable {
        var origin: SIMD3<Double>, way: SIMD3<Double>
        public init?(origin: SIMD3<Double>, direction: SIMD3<Double>) {
            guard origin.isFinite, direction.isFinite, simd_length(direction) > 1e-12 else { return nil }
            (self.origin, way) = (origin, simd_normalize(direction))
        }
        func at(_ depth: Double) -> SIMD3<Double> { origin + way * depth }
    }

    public let handle: Handle
    private let layer: HairLayer, head: HairHead, start: SIMD3<Double>, facing: SIMD3<Double>, held: SIMD3<Double>

    public init?(_ handle: Handle, in layers: [HairLayer], on head: HairHead, ray: Ray) {
        guard let layer = layers.first(where: { $0.id == handle.layer }), layer.guides.indices.contains(handle.guide), layer.guides[handle.guide].indices.contains(handle.point) else { return nil }
        (self.handle, self.layer, self.head, facing) = (handle, layer, head, ray.way)
        held = Self.side(layer.guides[handle.guide][handle.point], handle.isFlipped)
        // Where the pointer took hold, so that the point does not jump to it.
        start = ray.at(simd_dot(held - ray.origin, ray.way))
    }

    static func side(_ point: SIMD3<Double>, _ isFlipped: Bool) -> SIMD3<Double> { isFlipped ? [-point.x, point.y, point.z] : point }

    /// The nearest point of a guide under the pointer. `beside` is a line of sight as far away as the pointer reaches.
    /// The layer that is chosen comes first, then all others.
    public static func handle(under ray: Ray, beside: Ray, in layers: [HairLayer], chosen: HairLayer.ID?) -> Handle? {
        func nearest(_ layers: [HairLayer]) -> Handle? {
            var best: (gap: Double, depth: Double, handle: Handle)?
            for layer in layers {
                for flipped in layer.isMirrored ? [false, true] : [false] {
                    for (g, guide) in layer.guides.enumerated() {
                        for (p, point) in guide.enumerated() {
                            let place = side(point, flipped), depth = simd_dot(place - ray.origin, ray.way), reach = simd_distance(ray.at(depth), beside.at(depth)), gap = simd_distance(place, ray.at(depth)) / max(reach, 1e-9)
                            guard depth > 0, gap <= 1 else { continue }
                            // Of two under the pointer, the one in front counts.
                            if let best, best.gap < gap - 0.35 || abs(best.gap - gap) <= 0.35 && best.depth <= depth { continue }
                            best = (gap, depth, Handle(layer: layer.id, guide: g, point: p, isFlipped: flipped))
                        }
                    }
                }
            }
            return best?.handle
        }
        return nearest(layers.filter { $0.id == chosen }) ?? nearest(layers.filter { $0.id != chosen })
    }

    /// The layer with the guide bent to where the pointer is now.
    public func bent(to ray: Ray) -> HairLayer? {
        let along = simd_dot(ray.way, facing)
        guard along > 1e-6 else { return nil }
        let now = ray.at(simd_dot(start - ray.origin, facing) / along), move = Self.side(now - start, handle.isFlipped)
        guard move.isFinite, simd_length(move) < 6 else { return nil }
        var next = layer, guide = layer.guides[handle.guide]
        for i in guide.indices {
            // What hangs below the point comes along further than what holds it, so that a tip does not bend back.
            let share = i > handle.point ? [1, 0.85, 0.5, 0.2] : [1, 0.6, 0.25, 0.05], far = abs(i - handle.point)
            guard far < share.count, i > 0 || handle.point == 0 else { continue }
            guide[i] += move * share[far]
            // The root slides over the skin. Everything else stays clear of it.
            if i == 0 { let out = simd_normalize(guide[0]); guide[0] = out * (head.radius(out) + 0.03) } else { guide[i] = head.clear(guide[i], by: 0.02) }
        }
        next.guides[handle.guide] = guide
        return next.problem == nil ? next : nil
    }
}

public extension HairStyle {
    /// Without one guide of a layer. The last guide takes its layer along.
    func removing(_ handle: HairGuideDrag.Handle) throws -> HairStyle {
        guard var layers, let at = layers.firstIndex(where: { $0.id == handle.layer }), layers[at].guides.indices.contains(handle.guide) else { throw PolyCoreError.invalidOperation("Choose a lock first.") }
        if layers[at].guides.count > 1 { layers[at].guides.remove(at: handle.guide) } else if layers.count > 1 { layers.remove(at: at) } else {
            throw PolyCoreError.invalidOperation("Drawn hair needs at least one lock. Remove the hair to start over.")
        }
        var next = self
        next.layers = layers
        return next
    }
}
