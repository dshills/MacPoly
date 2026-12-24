import Foundation
import simd

public enum GroomBrushKind: String, CaseIterable, Sendable {
    case comb, grab, slide, pinch, puff, smooth, grow, trim, density, radius

    public var title: String { self == .radius ? "Thickness" : rawValue.capitalized }
    /// What a stroke does, in one line.
    public var hint: String {
        switch self {
        case .comb: "Lay hair the way you drag. It keeps its length."
        case .grab: "Pull only the part of the hair under the brush."
        case .slide: "Move the roots along the surface."
        case .pinch: "Gather hair toward the brush. Invert spreads it."
        case .puff: "Raise hair from the surface. Invert lays it flat."
        case .smooth: "Take kinks out."
        case .grow: "Make hair longer. Invert makes it shorter."
        case .trim: "Make hair shorter. Invert makes it longer."
        case .density: "Bring back hidden hair. Invert thins it out."
        case .radius: "Make each hair thicker. Invert makes it finer."
        }
    }
}

public struct GroomBrush: Sendable {
    public var kind: GroomBrushKind
    public var radius: Double
    public var strength: Double
    public var invert: Bool
    public var symmetryX: Bool

    public init(kind: GroomBrushKind = .comb, radius: Double = 0.25, strength: Double = 0.5,
                invert: Bool = false, symmetryX: Bool = false) {
        self.kind = kind
        self.radius = radius
        self.strength = strength
        self.invert = invert
        self.symmetryX = symmetryX
    }
}

public extension GroomResource {
    /// One transaction per stroke. Coordinates, brush radius and delta are
    /// emitter local. Mirror the closest dab only, including on the symmetry plane.
    func applying(_ brush: GroomBrush, samples: [SculptSample], on mesh: MeshHandle) throws -> Self {
        guard !samples.isEmpty else { throw GroomError.invalidSettings }
        var stroke = try GroomStroke(self, brush: brush, on: mesh)
        for sample in samples { try stroke.add(sample) }
        return try stroke.result()
    }
}

/// A stroke that grows sample by sample, so that the hair can be shown while the brush moves.
public struct GroomStroke {
    private let start: GroomResource
    private let brush: GroomBrush
    private let mesh: MeshHandle
    private let index: MeshSurfaceIndex?
    private var frames: [GroomFrame]
    private var guides: [GroomGuide]
    public private(set) var hasChanged = false

    /// `index` belongs to `mesh`. It is made when it is left out and the brush needs it.
    public init(_ groom: GroomResource, brush: GroomBrush, on mesh: MeshHandle, index: MeshSurfaceIndex? = nil) throws {
        guard !groom.guides.isEmpty else { throw GroomError.noGuides }
        guard brush.radius.isFinite, brush.radius > 0, (0...1).contains(brush.strength) else { throw GroomError.invalidSettings }
        start = groom
        self.brush = brush
        self.mesh = mesh
        frames = try groom.guides.map { try GroomFrame(mesh: mesh, guide: $0) }
        guides = groom.guides
        self.index = [.comb, .grab, .pinch, .slide].contains(brush.kind) ? try index ?? mesh.makeSurfaceIndex().get() : nil
    }

    public func result() throws -> GroomResource {
        guard hasChanged else { return start }
        return try GroomResource(guides: guides, children: start.children, clump: start.clump, materialSlot: start.materialSlot, shape: start.shape)
    }

    public mutating func add(_ sample: SculptSample) throws {
        try sample.validate()
        for i in guides.indices {
            var guide = guides[i]
            // Grab works where the brush is, the others at the roots.
            if brush.kind == .grab { grab(&guide, i, sample) } else { try dab(&guide, i, sample) }
            if guide != guides[i] { guides[i] = guide; hasChanged = true }
        }
    }

    private func strength(_ distance: Double, _ sample: SculptSample) -> Double {
        let falloff = 1 - distance / brush.radius
        return falloff > 0 ? brush.strength * sample.pressure * falloff * falloff * (3 - 2 * falloff) : 0
    }

    private func mirrored(_ sample: SculptSample) -> SculptSample {
        var other = sample
        other.position.x *= -1
        other.normal.x *= -1
        other.delta.x *= -1
        return other
    }

    private mutating func dab(_ guide: inout GroomGuide, _ i: Int, _ dab: SculptSample) throws {
        let frame = frames[i], near = simd_distance(frame.origin, dab.position), other = brush.symmetryX ? simd_distance(frame.origin, dab.position * SIMD3(-1, 1, 1)) : .infinity
        let amount = Float(strength(min(near, other), dab))
        guard amount > 0 else { return }
        let sample = other < near ? mirrored(dab) : dab, signed = brush.invert ? -amount : amount, count = Float(guide.points.count)
        switch brush.kind {
        case .grab: break
        case .density:
            guide.density = min(1, max(0, guide.density + signed))
        case .radius:
            guide.radius = min(100, max(1e-7, guide.radius * (1 + signed * 0.5)))
        case .comb:
            let local = SIMD3<Float>(frame.basis.transpose * sample.delta)
            move(&guide, frame) { k, point in
                let t = Float(k + 1) / count
                return point + local * (signed * t * t)
            }
        case .pinch:
            let center = SIMD3<Float>(frame.basis.transpose * (sample.position - frame.origin)), up = SIMD3<Float>(frame.basis.transpose * sample.normal)
            move(&guide, frame) { k, point in
                let away = center - point, across = away - up * simd_dot(away, up)
                return point + across * (signed * 0.5 * Float(k + 1) / count)
            }
        case .puff:
            var before = SIMD3<Float>.zero, last = SIMD3<Float>.zero
            for k in guide.points.indices {
                let step = guide.points[k] - before, long = simd_length(step)
                before = guide.points[k]
                guard long > 1e-9 else { guide.points[k] = last + step; last = guide.points[k]; continue }
                var way = step / long
                way.z += signed * (1 - 0.7 * Float(k) / count)
                // Laid flat, but not into the surface.
                if signed < 0, step.z >= 0 { way.z = max(way.z, 0.02) }
                if simd_length_squared(way) < 1e-8 { way = step / long }
                last += simd_normalize(way) * long
                guide.points[k] = last
            }
        case .slide:
            guard sample.delta != .zero, let hit = index?.nearest(to: frame.origin + sample.delta * Double(signed), maxDistance: brush.radius) else { return }
            guide.root = try GroomResource.root(for: hit, on: mesh, id: guide.id)
            let next = try GroomFrame(mesh: mesh, guide: guide), turn = simd_quatd(from: frame.basis.columns.2, to: next.basis.columns.2)
            // The hair tips with the surface and does not spin when it enters another face.
            guard turn.vector.x.isFinite else { return }
            for k in guide.points.indices { guide.points[k] = SIMD3<Float>(next.basis.transpose * turn.act(frame.basis * SIMD3<Double>(guide.points[k]))) }
            frames[i] = next
        case .grow, .trim:
            let factor = 1 + signed * (brush.kind == .grow ? 0.25 : -0.25)
            if simd_length(guide.points[0]) * factor > 1e-7 {
                for k in guide.points.indices { guide.points[k] *= factor }
            }
        case .smooth:
            let original = guide.points
            for k in 0..<(original.count - 1) {
                let before: SIMD3<Float> = k == 0 ? .zero : original[k-1]
                guide.points[k] += ((before + original[k+1]) * 0.5 - original[k]) * amount
            }
        }
    }

    /// Takes hold of whatever is under the brush, also far from its root.
    private func grab(_ guide: inout GroomGuide, _ i: Int, _ dab: SculptSample) {
        let frame = frames[i], dabs = brush.symmetryX ? [dab, mirrored(dab)] : [dab], sign: Double = brush.invert ? -1 : 1
        var pulls = [SIMD3<Float>](repeating: .zero, count: guide.points.count), isHeld = false
        for k in guide.points.indices {
            let place = frame.origin + frame.basis * SIMD3<Double>(guide.points[k])
            for sample in dabs {
                // The brush reaches up through the hair above the surface.
                let away = place - sample.position, rise = simd_dot(away, sample.normal)
                guard rise > -brush.radius else { continue }
                let amount = strength(rise > 0 ? simd_length(away - sample.normal * rise) : simd_length(away), sample)
                if amount > 0 { pulls[k] += SIMD3<Float>(frame.basis.transpose * sample.delta * (amount * sign)); isHeld = true }
            }
        }
        if isHeld { move(&guide, frame) { k, point in point + pulls[k] } }
    }

    /// Moves the points of one hair like a hand would: it keeps its length and stays out of the body.
    private func move(_ guide: inout GroomGuide, _ frame: GroomFrame, _ place: (Int, SIMD3<Float>) -> SIMD3<Float>) {
        let old = guide.points
        var lengths = [Float](), before = SIMD3<Float>.zero
        for point in old { lengths.append(simd_distance(point, before)); before = point }
        func keepLengths(_ points: inout [SIMD3<Float>]) {
            var last = SIMD3<Float>.zero, wanted = SIMD3<Float>.zero
            for k in points.indices {
                let step = points[k] - (k == 0 ? .zero : wanted), long = simd_length(step)
                wanted = points[k]
                let way = long > 1e-9 ? step / long : (k == 0 ? SIMD3<Float>(0, 0, 1) : simd_normalize(old[k] - old[k - 1] + SIMD3(0, 0, 1e-6)))
                last += way * lengths[k]
                points[k] = last
            }
        }
        var points = old.indices.map { place($0, old[$0]) }
        guard points != old else { return }
        keepLengths(&points)
        if let index {
            var isInside = false
            for k in points.indices {
                let point = frame.origin + frame.basis * SIMD3<Double>(points[k])
                guard let hit = index.nearest(to: point, maxDistance: Double(lengths[k])) else { continue }
                // Only a point behind the inside of a face counts, not one beyond the edge of an open surface.
                let off = point - hit.point, deep = simd_dot(off, hit.normal)
                guard deep < 0, -deep > 0.9 * simd_length(off) else { continue }
                points[k] = SIMD3<Float>(frame.basis.transpose * (hit.point + hit.normal * Double(lengths[k]) * 0.05 - frame.origin))
                isInside = true
            }
            if isInside { keepLengths(&points) }
        }
        guide.points = points
    }
}
