import Foundation
import PolyCore
import simd

/// The shape on the drawing pad: one flat outline and what is chosen on it. One unit is the radius of the round tube.
/// It has no interface code, so the unit tests can draw on it.
struct ProfileSketch: Equatable {
    enum Hit: Equatable {
        case item(CurveSelection.Item)
        case segment(Int, at: Double)
    }

    static let grid = 0.1
    /// Farther out nothing can be seen or grabbed on the pad.
    static let reach = 8.0

    private(set) var curve: CurveSource
    var chosen = CurveSelection()
    private var scale: Double

    /// Without a profile the pad starts from the round tube.
    init(_ profile: CurveProfile?) {
        if let profile {
            curve = CurveSource(points: profile.points, basis: profile.basis, cyclic: profile.cyclic, degree: min(3, max(1, profile.points.count - 1)),
                                resolution: profile.resolution, bevelRadius: 1, profileSides: 3)
            scale = profile.scale
        } else {
            curve = .circle(radius: 1)
            curve.resolution = 6
            curve.bevelRadius = 1
            for i in curve.points.indices {
                curve.points[i].incomingKind = .smooth
                curve.points[i].outgoingKind = .smooth
            }
            scale = 1
        }
        guard curve.basis == .poly else { return }
        // Corners and round points can stand side by side only on a Bézier curve.
        curve.basis = .bezier
        for i in curve.points.indices {
            curve.points[i] = CurvePoint(curve.points[i].position, incoming: third(i, toward: i - 1), outgoing: third(i, toward: i + 1),
                                         weight: curve.points[i].weight, incomingKind: .straight, outgoingKind: .straight)
        }
    }

    private func third(_ i: Int, toward j: Int) -> SIMD3<Double>? {
        let count = curve.points.count
        guard curve.cyclic || curve.points.indices.contains(j) else { return nil }
        let place = curve.points[i].position
        return place + (curve.points[(j + count) % count].position - place) / 3
    }

    var hasHandles: Bool { curve.basis == .bezier }

    /// What the curve object stores. Straight sides need no divisions, and a detailed shape is divided less so that it fits.
    var profile: CurveProfile {
        var result = CurveProfile(points: curve.points, basis: curve.basis, cyclic: curve.cyclic, resolution: curve.resolution, scale: scale)
        if hasHandles, curve.points.allSatisfy({ $0.incomingKind == .straight && $0.outgoingKind == .straight }) {
            result.basis = .poly
            result.resolution = 1
            result.points = curve.points.map { CurvePoint($0.position, weight: $0.weight) }
        } else if hasHandles, result.resolution < 4 {
            result.resolution = 4
        }
        while result.sideCount > CurveProfile.sideLimit, result.resolution > 1 { result.resolution -= 1 }
        return result
    }

    static func place(_ p: SIMD3<Double>) -> SIMD2<Double> { SIMD2(p.x, p.y) }

    func isSmooth(_ i: Int) -> Bool {
        guard hasHandles, curve.points.indices.contains(i) else { return false }
        let point = curve.points[i]
        if let kind = point.incomingKind ?? point.outgoingKind { return kind == .smooth || kind == .aligned }
        guard let a = point.incoming, let b = point.outgoing else { return false }
        let u = a - point.position, v = b - point.position, size = simd_length(u) * simd_length(v)
        return size > 1e-12 && simd_dot(u, v) / size < -0.999
    }

    /// The handles that can be seen and dragged: those of the chosen points that are round or free.
    var shownHandles: [CurveSelection.Item] {
        guard hasHandles else { return [] }
        return chosen.touched.flatMap { i -> [CurveSelection.Item] in
            let point = curve.points[i]
            return [(CurveSelection.Part.incoming, point.incomingKind), (.outgoing, point.outgoingKind)].compactMap { part, kind in
                let item = CurveSelection.Item(i, part)
                return kind == .straight || curve.position(of: item) == nil ? nil : item
            }
        }
    }

    /// The outline of one side as points on the pad.
    func side(_ i: Int, steps: Int = 16) -> [SIMD2<Double>] {
        let j = (i + 1) % curve.points.count
        let a = Self.place(curve.points[i].position), d = Self.place(curve.points[j].position)
        guard hasHandles, let b = curve.position(of: .init(i, .outgoing)).map(Self.place), let c = curve.position(of: .init(j, .incoming)).map(Self.place),
              curve.points[i].outgoingKind != .straight || curve.points[j].incomingKind != .straight else { return [a, d] }
        return (0...steps).map { step in
            let t = Double(step) / Double(steps), s = 1 - t
            return a * (s * s * s) + b * (3 * s * s * t) + c * (3 * s * t * t) + d * (t * t * t)
        }
    }

    var sides: Range<Int> { 0..<(curve.cyclic ? curve.points.count : curve.points.count - 1) }

    /// The outline as it is swept.
    var outline: [SIMD2<Double>] { (try? profile.outline()) ?? curve.points.map { Self.place($0.position) } }

    // MARK: - Pointer

    /// Points win over handles, and handles over sides.
    func hit(_ place: SIMD2<Double>, within reach: Double) -> Hit? {
        func nearest(_ items: [CurveSelection.Item]) -> CurveSelection.Item? {
            items.compactMap { item in curve.position(of: item).map { (item, simd_distance(Self.place($0), place)) } }
                .filter { $0.1 <= reach }.min { $0.1 < $1.1 }?.0
        }
        if let point = nearest(curve.points.indices.map { .init($0) }) ?? nearest(shownHandles) { return .item(point) }
        guard hasHandles else { return nil }
        var best: (segment: Int, at: Double, distance: Double)?
        for i in sides {
            let path = side(i)
            for (k, (a, b)) in zip(path, path.dropFirst()).enumerated() {
                let way = b - a, size = simd_length_squared(way)
                let t = size > 0 ? min(1, max(0, simd_dot(place - a, way) / size)) : 0
                let distance = simd_distance(place, a + way * t)
                if distance <= reach, distance < best?.distance ?? .infinity { best = (i, (Double(k) + t) / Double(path.count - 1), distance) }
            }
        }
        return best.map { .segment($0.segment, at: min(0.95, max(0.05, $0.at))) }
    }

    mutating func choose(_ item: CurveSelection.Item?, adding: Bool = false) {
        guard let item else { chosen = .init(); return }
        if adding, item.part == .point {
            if chosen.items.remove(item) == nil { chosen.items.insert(item) }
            chosen.items = chosen.items.filter { $0.part == .point }
            chosen.active = chosen.items.contains(item) ? item.index : chosen.points.last
        } else if !(chosen.items.contains(item) && item.part == .point) {
            chosen = .init(items: [item], active: item.index)
        } else { chosen.active = item.index }
    }

    /// Moves what is chosen so that `item` ends up at `place`.
    mutating func move(_ item: CurveSelection.Item, to place: SIMD2<Double>, snapping: Bool) throws {
        guard let old = curve.position(of: item) else { return }
        var goal = simd_clamp(place, SIMD2(repeating: -Self.reach), SIMD2(repeating: Self.reach))
        if snapping { goal = SIMD2((goal.x / Self.grid).rounded(), (goal.y / Self.grid).rounded()) * Self.grid }
        let step = goal - Self.place(old)
        guard step != .zero else { return }
        let request = MeshEditTransform(.move(SIMD3(step.x, step.y, 0)), pivot: .zero)
        let selection = chosen.items.contains(item) ? chosen : .init(items: [item], active: item.index)
        (curve, _) = try curve.applying(.transform(request, world: matrix_identity_double4x4), to: selection)
    }

    mutating func insert(in segment: Int, at place: Double) throws { (curve, chosen) = try curve.applying(.insert(segment: segment, at: place), to: chosen) }

    mutating func delete() throws { (curve, chosen) = try curve.applying(.delete, to: chosen) }

    mutating func setSmooth(_ smooth: Bool) throws {
        let points = CurveSelection(points: chosen.touched, active: chosen.active)
        (curve, _) = try curve.applying(.handles(smooth ? .smooth : .straight), to: points)
    }

    mutating func setClosed(_ closed: Bool) throws { (curve, chosen) = try curve.applying(.close(closed), to: chosen) }

    // MARK: - Freehand

    /// Replaces the shape with a drawn line. A line that ends near its start becomes a closed shape.
    mutating func draw(_ line: [SIMD2<Double>], tolerance: Double) throws {
        var line = line
        guard let first = line.first, line.count > 2 else { throw PolyCoreError.invalidOperation("Draw a longer line.") }
        let low = line.reduce(first, simd_min), high = line.reduce(first, simd_max), size = simd_length(high - low)
        guard size > tolerance * 4 else { throw PolyCoreError.invalidOperation("Draw a longer line.") }
        let closes = simd_distance(first, line[line.count - 1]) < size * 0.2
        if closes { line.append(first) }
        let points = try CurveFit.bezier(line.map { CurvePoint(SIMD3($0.x, $0.y, 0)) }, tolerance: tolerance, cornerDegrees: 50)
        var next = CurveSource(points: points, basis: .bezier, resolution: 6, bevelRadius: 1, profileSides: 3)
        if closes {
            // A calm loop can fit in two pieces. New points do not change it, and a closed shape needs three.
            while next.points.count < 4 { next = try next.applying(.insert(segment: next.points.count - 2, at: 0.5), to: .init()).0 }
            next = try next.applying(.close(true), to: .init()).0
        }
        try next.validate()
        curve = next
        chosen = .init()
    }
}
