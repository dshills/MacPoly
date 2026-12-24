import PolyCore
import simd

public extension SketchOverlayState {
    private static let path = SIMD4<Float>(0.30, 0.78, 1, 1)
    private static let chosen = SIMD4<Float>(1, 0.55, 0.12, 1)
    private static let active = SIMD4<Float>(1, 0.92, 0.55, 1)
    private static let plain = SIMD4<Float>(0.92, 0.94, 0.96, 1)
    private static let grip = SIMD4<Float>(0.80, 0.55, 1, 1)

    private static func color(_ kind: CurveHandle?) -> SIMD4<Float> {
        switch kind {
        case nil, .free: SIMD4(0.95, 0.35, 0.40, 1)
        case .aligned: SIMD4(0.75, 0.55, 0.95, 1)
        case .smooth: SIMD4(0.95, 0.80, 0.25, 1)
        case .straight: SIMD4(0.35, 0.85, 0.50, 1)
        }
    }

    private static func pairs(_ line: [SIMD3<Double>]) -> [SIMD3<Double>] { zip(line, line.dropFirst()).flatMap { [$0, $1] } }

    /// The path, points and handles of a curve in Edit mode, with the ring of the active point and the taper grips.
    init(curve: CurveSource, selection: CurveSelection, world: simd_double4x4, lens: CanvasLens, allHandles: Bool,
         ring: CurveRing?, grips: [CurveTaperGrip]) {
        self.init()
        isOnTop = true
        lines.append(.init(Self.pairs(curve.path().map(world.transformPoint)), color: Self.path))
        let places = curve.points.map { world.transformPoint($0.position) }
        if curve.basis == .nurbs {
            lines.append(.init(Self.pairs(places + (curve.cyclic ? [places[0]] : [])), color: SIMD4(0.6, 0.65, 0.7, 0.6)))
        }
        if curve.basis == .bezier {
            var arms: [CurveHandle?: [SIMD3<Double>]] = [:], tips: [CurveHandle?: [SIMD3<Double>]] = [:], held = [SIMD3<Double>]()
            for i in allHandles ? Array(curve.points.indices) : selection.touched where places.indices.contains(i) {
                for part in [CurveSelection.Part.incoming, .outgoing] {
                    guard let tip = curve.position(of: .init(i, part)).map(world.transformPoint) else { continue }
                    let kind = part == .incoming ? curve.points[i].incomingKind : curve.points[i].outgoingKind
                    arms[kind, default: []] += [places[i], tip]
                    if selection.items.contains(.init(i, part)) { held.append(tip) } else { tips[kind, default: []].append(tip) }
                }
            }
            for kind in [nil] + CurveHandle.allCases.map(Optional.some) {
                if let arm = arms[kind] { lines.append(.init(arm, color: Self.color(kind))) }
                if let tip = tips[kind] { points.append(.init(tip, color: Self.color(kind), size: 7)) }
            }
            points.append(.init(held, color: Self.chosen, size: 9))
        }
        let picked = Set(selection.points)
        points.append(.init(places.indices.filter { !picked.contains($0) }.map { places[$0] }, color: Self.plain, size: 8))
        points.append(.init(picked.filter { $0 != selection.active && places.indices.contains($0) }.map { places[$0] }, color: Self.chosen, size: 10))
        if let i = selection.active, picked.contains(i), places.indices.contains(i) { points.append(.init([places[i]], color: Self.active, size: 11)) }

        if let ring {
            let edge = (0...48).compactMap { k -> SIMD3<Double>? in
                let angle = Double(k) / 48 * 2 * .pi
                return lens.world(ring.center + SIMD2(cos(angle), sin(angle)) * ring.size, depth: ring.depth)
            }
            let stick = [ring.center + simd_normalize(ring.knob - ring.center) * ring.size, ring.knob].compactMap { lens.world($0, depth: ring.depth) }
            lines.append(.init(Self.pairs(edge) + (stick.count == 2 ? stick : []), color: Self.active))
            points.append(.init(stick.suffix(1), color: Self.active, size: 10))
        }
        for grip in grips {
            guard let place = lens.world(grip.place, depth: grip.depth), let center = lens.world(grip.center, depth: grip.depth) else { continue }
            lines.append(.init([center, place], color: SIMD4(0.80, 0.55, 1, 0.55)))
            points.append(.init([place], color: Self.grip, size: 11))
        }
    }

    /// A curve that is being drawn, the stroke in hand and where the next point would go.
    init(drawing: CurveDrawing, lens: CanvasLens) {
        self.init()
        isOnTop = true
        let placed = drawing.points.map(\.position)
        if let curve = try? drawing.curve() { lines.append(.init(Self.pairs(curve.path()), color: Self.path)) }
        lines.append(.init(Self.pairs(drawing.stroke.map(\.position)), color: Self.path))
        for point in drawing.points {
            guard point.outgoingKind == .aligned, let a = point.incoming, let b = point.outgoing else { continue }
            lines.append(.init([a, b], color: Self.color(.aligned)))
            points.append(.init([a, b], color: Self.color(.aligned), size: 7))
        }
        if let next = drawing.next {
            if let last = placed.last { lines.append(.init([last, next], color: SIMD4(0.30, 0.78, 1, 0.5))) }
            points.append(.init([next], color: Self.active, size: 8))
        }
        points.append(.init(Array(placed.dropFirst()), color: Self.chosen, size: 9))
        points.append(.init(Array(placed.prefix(1)), color: Self.active, size: 11))
    }

    /// The control points of a lattice and the lines between them.
    init(lattice: LatticeSource, chosen: Set<Int>, active: Int?, world: simd_double4x4) {
        self.init()
        isOnTop = true
        let places = lattice.offsets.indices.map { world.transformPoint(lattice.place(at: $0) ?? .zero) }
        lines.append(.init(lattice.edges.flatMap { [places[$0.0], places[$0.1]] }, color: SIMD4(0.30, 0.78, 1, 0.7)))
        points.append(.init(places.indices.filter { !chosen.contains($0) }.map { places[$0] }, color: Self.plain, size: 8))
        points.append(.init(chosen.filter { $0 != active }.map { places[$0] }, color: Self.chosen, size: 10))
        if let active, places.indices.contains(active) { points.append(.init([places[active]], color: Self.active, size: 11)) }
    }
}
