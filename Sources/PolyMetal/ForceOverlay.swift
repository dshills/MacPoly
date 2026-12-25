import Foundation
import PolyCore
import PolyEvaluation
import simd

/// A force, a hidden emitter or a breaking point on the canvas. It keeps its size on screen, while the reach of a force is shown
/// at its real size. Drawn by the physics pass, which renders and exports do not have.
public struct EffectSymbol: Sendable {
    /// The object that a click selects. Nil for the breaking point.
    public let id: ObjectID?
    public let position: SIMD3<Double>
    public private(set) var strokes: [PhysicsOverlayState.Stroke] = []
    public private(set) var fills: [PhysicsOverlayState.Fill] = []
    /// Strokes from here on belong to the picture. Halos and the reach before them take no clicks.
    private var pictureStart = 0

    static let grip = 20.0
    static let lineGrip = 6.0

    private struct Drawing {
        let view: PhysicsView, origin: SIMD3<Double>, axes: simd_double3x3, scale: Double
        var lines: [(a: SIMD3<Double>, b: SIMD3<Double>, width: Float, round: Bool, alpha: Float)] = []
        var areas: [(points: [SIMD3<Double>], alpha: Float)] = []

        /// Along the object's own axes, in points.
        func turned(_ x: Double, _ y: Double, _ z: Double) -> SIMD3<Double> { origin + axes * SIMD3(x, y, z) * scale }
        /// Along the screen, in points.
        func flat(_ x: Double, _ y: Double) -> SIMD3<Double> { origin + (view.right * x + view.up * y) * scale }

        mutating func line(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ width: Float = 2, round: Bool = false, alpha: Float = 1) {
            lines.append((a, b, width, round, alpha))
        }
        mutating func dot(_ p: SIMD3<Double>, _ width: Float) { line(p, p, width, round: true) }
        mutating func path(_ points: [SIMD3<Double>], _ width: Float = 2, closed: Bool = false, alpha: Float = 1) {
            for (a, b) in zip(points, points.dropFirst()) { line(a, b, width, round: alpha == 1, alpha: alpha) }
            if closed, let first = points.first, let last = points.last { line(last, first, width, round: alpha == 1, alpha: alpha) }
        }
        /// The head turns toward the eye, so that an arrow reads from any side.
        mutating func head(at tip: SIMD3<Double>, along: SIMD3<Double>, _ size: Double = 8, width: Float = 2.6) {
            guard let along = along.normalized() else { return }
            let across = simd_cross(along, view.camera.position - tip).normalized() ?? view.up
            for side in [-0.62, 0.62] { line(tip, tip + (across * side - along) * size * scale, width, round: true) }
        }
        mutating func arrow(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ width: Float = 2.6, head size: Double = 8) {
            line(a, b, width, round: true)
            head(at: b, along: b - a, size, width: width)
        }
    }

    // MARK: - Forces

    public init?(_ field: ForceField, id: ObjectID, world: simd_double4x4, isSelected: Bool, view: PhysicsView, backdrop: ViewportBackdrop? = nil) {
        guard world.isFinite else { return nil }
        self.id = id
        position = world.transformPoint(.zero)
        let style = Style(backdrop)
        var draw = Drawing(view: view, origin: position, axes: Self.axes(of: world), scale: view.scale(at: position) * (isSelected ? 1.3 : 1))
        let way = field.strength < 0 ? -1.0 : 1
        switch field.kind {
        case .wind: Self.wind(&draw, way, strength: abs(field.strength))
        case .vortex: Self.vortex(&draw, way)
        case .attraction: Self.attraction(&draw, way)
        case .turbulence: Self.turbulence(&draw)
        }
        var reach = Drawing(view: view, origin: position, axes: draw.axes, scale: draw.scale)
        if let radius = field.radius { Self.reach(&reach, radius, falloff: field.falloff, isSelected) }
        add(reach, draw, color: isSelected ? style.selected : style.force * SIMD4(1, 1, 1, field.strength == 0 || field.affects.isEmpty ? 0.4 : 0.9),
            halo: style.halo, isSelected: isSelected)
    }

    /// Parallel arrows through a ring, like air through a fan.
    private static func wind(_ draw: inout Drawing, _ way: Double, strength: Double) {
        let start = 20 * way, tip = -(18 + 20 * min(1, strength / 15)) * way
        draw.path((0..<32).map { let a = Double($0) / 16 * .pi; return draw.turned(19 * cos(a), 19 * sin(a), start) }, 2.4, closed: true)
        draw.arrow(draw.turned(0, 0, start), draw.turned(0, 0, tip * 1.25), 3.2, head: 10)
        for (x, y) in [(12.0, 0.0), (-12, 0), (0, 12), (0, -12)] { draw.arrow(draw.turned(x, y, start), draw.turned(x, y, tip), 2, head: 6) }
    }

    /// A funnel of turning arrows around its axis.
    private static func vortex(_ draw: inout Drawing, _ way: Double) {
        draw.line(draw.turned(0, -30, 0), draw.turned(0, 34, 0), 1.6, alpha: 0.7)
        for (y, radius, start) in [(-20.0, 10.0, 0.4), (0, 18, 2.2), (22, 27, 4.0)] {
            // At +X the air moves toward −Z, as the solver has it.
            let arc = (0...28).map { i -> SIMD3<Double> in
                let a = start + way * Double(i) / 28 * 1.6 * .pi
                return draw.turned(radius * cos(a), y, -radius * sin(a))
            }
            draw.path(arc, 2.6)
            draw.head(at: arc[28], along: arc[28] - arc[26], 9)
        }
    }

    /// Arrows from every side toward the middle, or away from it.
    private static func attraction(_ draw: inout Drawing, _ way: Double) {
        for axis in 0..<3 {
            for side in [-1.0, 1] {
                var v = SIMD3<Double>.zero
                v[axis] = side
                let near = draw.turned(v.x * 13, v.y * 13, v.z * 13), far = draw.turned(v.x * 36, v.y * 36, v.z * 36)
                draw.arrow(way > 0 ? far : near, way > 0 ? near : far, 2.6, head: 8)
            }
        }
        draw.dot(draw.origin, 11)
    }

    /// Three gusts that curl. They face the artist, because nothing about them turns.
    private static func turbulence(_ draw: inout Drawing) {
        for (y, shift, width) in [(15.0, 0.0, 24.0), (0, 2.1, 30), (-15, 4.2, 24)] {
            let wave = (0...26).map { i -> SIMD3<Double> in
                let t = Double(i) / 26
                return draw.flat((t * 2 - 1) * width, y + 5.5 * sin(shift + t * 3 * .pi))
            }
            draw.path(wave, 2.6)
            draw.head(at: wave[26], along: wave[26] - wave[24], 8)
        }
    }

    private static func reach(_ draw: inout Drawing, _ radius: Double, falloff: Double, _ isSelected: Bool) {
        func circle(_ u: SIMD3<Double>, _ v: SIMD3<Double>, _ r: Double) -> [SIMD3<Double>] {
            (0..<72).map { let a = Double($0) / 36 * .pi; return draw.origin + (u * cos(a) + v * sin(a)) * r }
        }
        draw.path(circle(draw.view.right, draw.view.up, radius), isSelected ? 2 : 1.4, closed: true, alpha: isSelected ? 0.85 : 0.4)
        guard isSelected else { return }
        let (x, y, z) = (draw.axes.columns.0, draw.axes.columns.1, draw.axes.columns.2)
        for (u, v) in [(x, y), (y, z), (z, x)] { draw.path(circle(u, v, radius), 1.2, closed: true, alpha: 0.3) }
        // Where half of the strength is left.
        if falloff > 0 { draw.path(circle(draw.view.right, draw.view.up, radius * (1 - pow(0.5, 1 / falloff))), 1.2, closed: true, alpha: 0.5) }
    }

    // MARK: - Emitters and breaking points

    /// An emitter whose own mesh is not drawn: the box around it, and a spray in its middle to click on.
    public init(emitter id: ObjectID, box: BoundingBox3d, isSelected: Bool, view: PhysicsView, backdrop: ViewportBackdrop? = nil) {
        self.id = id
        position = box.center
        let style = Style(backdrop)
        var frame = Drawing(view: view, origin: position, axes: matrix_identity_double3x3, scale: view.scale(at: position))
        var draw = Drawing(view: view, origin: position, axes: matrix_identity_double3x3, scale: view.scale(at: position) * (isSelected ? 1.25 : 1))
        let corners = (0..<8).map { i in
            SIMD3(i & 1 == 0 ? box.min.x : box.max.x, i & 2 == 0 ? box.min.y : box.max.y, i & 4 == 0 ? box.min.z : box.max.z)
        }
        for i in 0..<8 {
            for bit in [1, 2, 4] where i & bit == 0 { frame.line(corners[i], corners[i | bit], 1.4, alpha: isSelected ? 0.85 : 0.45) }
        }
        for i in 0..<7 {
            let a = Double(i) / 7 * 2 * .pi + .pi / 2, far = i.isMultiple(of: 2) ? 19.0 : 14
            draw.line(draw.flat(7 * cos(a), 7 * sin(a)), draw.flat((far - 5) * cos(a), (far - 5) * sin(a)), 2, round: true)
            draw.dot(draw.flat(far * cos(a), far * sin(a)), 5)
        }
        draw.dot(draw.origin, 7)
        add(frame, draw, color: isSelected ? style.selected : style.force * SIMD4(1, 1, 1, 0.9), halo: style.halo, isSelected: isSelected)
    }

    /// Where an object is about to break the most.
    public init(focus: SIMD3<Double>, view: PhysicsView, backdrop: ViewportBackdrop? = nil) {
        id = nil
        position = focus
        let style = Style(backdrop)
        var draw = Drawing(view: view, origin: focus, axes: matrix_identity_double3x3, scale: view.scale(at: focus))
        draw.path((0..<32).map { let a = Double($0) / 16 * .pi; return draw.flat(13 * cos(a), 13 * sin(a)) }, 2.4, closed: true)
        for (x, y) in [(1.0, 0.0), (-1, 0), (0, 1), (0, -1)] { draw.line(draw.flat(x * 8, y * 8), draw.flat(x * 20, y * 20), 2.4, round: true) }
        draw.dot(focus, 5)
        add(Drawing(view: view, origin: focus, axes: draw.axes, scale: draw.scale), draw, color: style.selected, halo: style.halo, isSelected: false)
    }

    private struct Style {
        let force: SIMD4<Float>, selected: SIMD4<Float>, halo: SIMD4<Float>
        init(_ backdrop: ViewportBackdrop?) {
            let physics = PhysicsOverlayStyle(backdrop: backdrop)
            force = backdrop?.isLight == true ? [0, 0.46, 0.52, 1] : [0.45, 0.95, 0.98, 1]
            (selected, halo) = (physics.selected, physics.halo)
        }
    }

    private static func axes(of world: simd_double4x4) -> simd_double3x3 {
        let own = [world.columns.0, world.columns.1, world.columns.2].map { SIMD3($0.x, $0.y, $0.z).normalized() }
        guard let x = own[0], let y = own[1], let z = own[2] else { return matrix_identity_double3x3 }
        return simd_double3x3(x, y, z)
    }

    private mutating func add(_ back: Drawing, _ draw: Drawing, color: SIMD4<Float>, halo: SIMD4<Float>, isSelected: Bool) {
        func strokes(_ part: Drawing, _ color: SIMD4<Float>, wider: Float = 0) -> [PhysicsOverlayState.Stroke] {
            part.lines.map { .init(a: $0.a, b: $0.b, color: color * SIMD4(1, 1, 1, $0.alpha), width: $0.width + wider, isRound: $0.round) }
        }
        self.strokes = strokes(back, color) + strokes(draw, SIMD4(halo.x, halo.y, halo.z, 1), wider: isSelected ? 4 : 3)
        pictureStart = self.strokes.count
        self.strokes += strokes(draw, color)
        fills = draw.areas.map { .init(triangles: $0.points, color: color * SIMD4(1, 1, 1, $0.alpha)) }
    }

    // MARK: - Clicking

    /// How far a click is from the picture, in points. Nil when it is too far to mean it.
    func distance(from click: SIMD2<Double>, view: PhysicsView) -> Double? {
        guard let middle = view.screen(position) else { return nil }
        var best: Double?
        let centre = simd_distance(click, middle)
        if centre <= Self.grip { best = centre }
        for stroke in strokes[pictureStart...] {
            guard let a = view.screen(stroke.a), let b = view.screen(stroke.b) else { continue }
            let run = b - a, length = simd_length_squared(run)
            let t = length > 0 ? min(1, max(0, simd_dot(click - a, run) / length)) : 0
            let away = max(0, simd_distance(click, a + run * t) - Double(stroke.width) / 2)
            if away <= Self.lineGrip { best = min(best ?? .infinity, Self.grip * 0.5 + away) }
        }
        return best
    }

    /// The object under a click: the closest symbol, and of equally close ones the one nearest to the eye.
    public static func pick(_ symbols: [EffectSymbol], at click: SIMD2<Double>, view: PhysicsView) -> ObjectID? {
        var best: (id: ObjectID, distance: Double, depth: Double)?
        for symbol in symbols {
            guard let id = symbol.id, let distance = symbol.distance(from: click, view: view) else { continue }
            let depth = simd_dot(symbol.position - view.camera.position, view.camera.forward)
            guard let old = best else { best = (id, distance, depth); continue }
            if distance < old.distance - 1 || (abs(distance - old.distance) <= 1 && depth < old.depth) { best = (id, distance, depth) }
        }
        return best?.id
    }

    // MARK: - Scenes

    /// The forces and hidden emitters of a scene in the pose of the evaluated frame. Selected ones come last and cover the others.
    public static func symbols(of snapshot: DocumentSnapshot, packet: RenderPacket, selection: SelectionState, view: PhysicsView,
                               backdrop: ViewportBackdrop? = nil) -> [EffectSymbol] {
        guard selection.mode == .object else { return [] }
        let chosen = Set(selection.selectedObjectIDs)
        var layers: [[EffectSymbol]] = [[], []]
        for id in snapshot.objectOrder {
            guard let object = snapshot.objects[id], object.forceField != nil || object.particles?.showsEmitter == false,
                  snapshot.effectiveViewportVisible(objectID: id), let world = packet.worldMatrices[id] else { continue }
            let isSelected = chosen.contains(id)
            if let field = object.forceField {
                if let symbol = EffectSymbol(field, id: id, world: world, isSelected: isSelected, view: view, backdrop: backdrop) {
                    layers[isSelected ? 1 : 0].append(symbol)
                }
            } else if let mesh = object.kind.meshData?.meshID, let box = snapshot.meshes[mesh]?.bounds, box.isValid {
                let placed = BoundingBox3d(points: (0..<8).map { corner in
                    world.transformPoint([corner & 1 == 0 ? box.min.x : box.max.x, corner & 2 == 0 ? box.min.y : box.max.y, corner & 4 == 0 ? box.min.z : box.max.z])
                })
                layers[isSelected ? 1 : 0].append(EffectSymbol(emitter: id, box: placed, isSelected: isSelected, view: view, backdrop: backdrop))
            }
        }
        return layers.flatMap { $0 }
    }
}

public extension PhysicsOverlayState {
    mutating func add(_ symbol: EffectSymbol) {
        fills += symbol.fills
        symbols += symbol.strokes
    }
}
