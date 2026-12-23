import Foundation
import PolyCore
import simd

/// A joint on the canvas: a picture of its kind that keeps its size on screen, its axis, its limits at their real place, and a
/// line to each object it holds.
public struct PhysicsJointSymbol: Sendable {
    public enum Emphasis: Sendable, Equatable {
        /// Belongs to nothing that is selected.
        case faint
        case related
        case selected
    }

    public let id: UUID
    public private(set) var strokes: [PhysicsOverlayState.Stroke] = []
    public private(set) var fills: [PhysicsOverlayState.Fill] = []
    public let position: SIMD3<Double>
    /// The other end of a spring or distance joint.
    public let end: SIMD3<Double>?
    /// Strokes from here on belong to the picture. The ones before are halos and lines to objects, which take no clicks.
    private var pictureStart = 0

    /// Distance in points from the middle of a symbol that still counts as a hit.
    static let grip = 17.0
    static let lineGrip = 6.0

    private struct Drawing {
        let view: PhysicsView, origin: SIMD3<Double>, axes: simd_double3x3, scale: Double
        /// Round ends close the corners of a path. Where they overlap they would add up in a color that lets light through.
        let joins: Bool
        var lines: [(a: SIMD3<Double>, b: SIMD3<Double>, width: Float, round: Bool, alpha: Float)] = []
        var areas: [(points: [SIMD3<Double>], alpha: Float)] = []

        /// Along the joint's own axes, in points.
        func turned(_ x: Double, _ y: Double, _ z: Double = 0) -> SIMD3<Double> { origin + axes * SIMD3(x, y, z) * scale }
        /// Along the screen, in points.
        func flat(_ x: Double, _ y: Double) -> SIMD3<Double> { origin + (view.right * x + view.up * y) * scale }

        mutating func line(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ width: Float = 2, round: Bool = false, alpha: Float = 1) {
            lines.append((a, b, width, round, alpha))
        }
        mutating func path(_ points: [SIMD3<Double>], _ width: Float = 2, closed: Bool = false, alpha: Float = 1) {
            for (a, b) in zip(points, points.dropFirst()) { line(a, b, width, round: joins && alpha == 1, alpha: alpha) }
            if closed, let first = points.first, let last = points.last { line(last, first, width, round: joins && alpha == 1, alpha: alpha) }
        }
        mutating func dot(_ p: SIMD3<Double>, _ width: Float, alpha: Float = 1) { line(p, p, width, round: true, alpha: alpha) }
        mutating func area(_ points: [SIMD3<Double>], _ alpha: Float) { areas.append((points, alpha)) }
    }

    /// - Parameters:
    ///   - end: The other end of a spring or distance joint.
    ///   - holdsEnd: The handles are on that end.
    ///   - first: The middle of each joined object. Nil when it is not shown, and `second` also for a joint to the world.
    public init(_ joint: PhysicsJoint, position: SIMD3<Double>, rotation: Quatd, end: SIMD3<Double>? = nil, holdsEnd: Bool = false,
                first: SIMD3<Double>?, second: SIMD3<Double>?, emphasis: Emphasis, view: PhysicsView, style: PhysicsOverlayStyle) {
        id = joint.id
        self.position = position
        self.end = joint.hasTwoEnds ? end : nil
        let isSolid = emphasis != .faint && joint.isEnabled
        // The selected one stands out from the handles around it.
        var draw = Drawing(view: view, origin: position, axes: rotation.toMatrix3x3(), scale: view.scale(at: position) * (emphasis == .selected ? 1.35 : 1), joins: isSolid)
        let showsLimits = emphasis != .faint
        switch joint.kind {
        case .hinge: Self.hinge(joint, &draw, showsLimits)
        case .ball: Self.ball(joint, &draw, showsLimits)
        case .slider: Self.slider(joint, &draw, showsLimits)
        case .fixed: Self.fixed(&draw)
        case .spring: Self.spring(to: end, &draw)
        case .distance: Self.distance(joint, to: end, &draw, showsLimits)
        }

        var links = Drawing(view: view, origin: position, axes: draw.axes, scale: draw.scale, joins: isSolid)
        for (from, to) in [(position, first), (self.end ?? position, second)] {
            guard let to else { continue }
            links.line(from, to, 1.4, alpha: 0.75)
            links.dot(to, 6)
        }
        if joint.second == nil { Self.world(&links, at: self.end ?? position) }
        // Which of the two ends a drag moves.
        if emphasis == .selected, joint.hasTwoEnds { draw.dot(holdsEnd ? self.end ?? position : position, 13) }

        var color = emphasis == .selected ? style.selected : style.joint
        color.w *= joint.isEnabled ? 1 : 0.4
        if emphasis == .faint { color.w *= 0.4 }
        func add(_ part: Drawing, _ color: SIMD4<Float>, wider: Float = 0) {
            strokes += part.lines.map {
                .init(a: $0.a, b: $0.b, color: color * SIMD4(1, 1, 1, $0.alpha), width: $0.width + wider, isRound: $0.round)
            }
        }
        if emphasis != .faint {
            var halo = style.halo
            halo.w = joint.isEnabled ? 1 : 0.3
            add(links, halo, wider: 2.4)
            add(draw, halo, wider: emphasis == .selected ? 4 : 3)
        }
        add(links, color)
        pictureStart = strokes.count
        add(draw, color)
        fills = draw.areas.map { .init(triangles: $0.points, color: color * SIMD4(1, 1, 1, $0.alpha)) }
    }

    /// A joint among very many: a dot with a piece of its axis.
    init(dotFor joint: PhysicsJoint, position: SIMD3<Double>, rotation: Quatd, view: PhysicsView, style: PhysicsOverlayStyle) {
        id = joint.id
        self.position = position
        end = nil
        let along = rotation.rotate([1, 0, 0]) * 9 * view.scale(at: position), color = style.joint * SIMD4(1, 1, 1, 0.45)
        strokes = [.init(a: position - along, b: position + along, color: color, width: 1.5, isRound: false),
                   .init(a: position, b: position, color: color, width: 7, isRound: true)]
    }

    // MARK: - Pictures

    /// Two leaves on a pin, opened wide enough that at least one of them shows from any side.
    private static func hinge(_ joint: PhysicsJoint, _ draw: inout Drawing, _ showsLimits: Bool) {
        draw.line(draw.turned(-36, 0), draw.turned(36, 0), 1.5)
        for leaf in [SIMD2(1.0, 0), SIMD2(cos(2.4), sin(2.4))] {
            func corner(_ x: Double, _ out: Double) -> SIMD3<Double> { draw.turned(x, leaf.x * out, leaf.y * out) }
            let plate = [corner(-17, 4), corner(17, 4), corner(17, 24), corner(-17, 24)]
            draw.area([plate[0], plate[1], plate[2], plate[0], plate[2], plate[3]], 0.35)
            draw.path(plate, 2, closed: true)
            for x in [-9.0, 9] { draw.dot(corner(x, 15), 4) }
        }
        for x in [-14.0, 0, 14] { draw.line(draw.turned(x - 3, 0), draw.turned(x + 3, 0), 8, round: true) }
        guard showsLimits, joint.lowerLimit != nil || joint.upperLimit != nil else { return }
        let low = joint.lowerLimit ?? -.pi, high = joint.upperLimit ?? .pi, radius = 44.0
        func rim(_ angle: Double, _ r: Double = radius) -> SIMD3<Double> { draw.turned(0, r * cos(angle), r * sin(angle)) }
        // Seen from its edge the arc is only a stroke across the hinge, so it steps back.
        let toEye = simd_normalize(draw.view.camera.position - draw.origin)
        let alpha = Float(min(1, max(0.35, abs(simd_dot(toEye, draw.axes.columns.0)) * 3)))
        let steps = max(2, Int((high - low) / .pi * 32))
        let ring = (0...steps).map { rim(low + (high - low) * Double($0) / Double(steps)) }
        draw.area(zip(ring, ring.dropFirst()).flatMap { [draw.origin, $0, $1] }, 0.16)
        draw.path(ring, 2, alpha: alpha)
        if joint.lowerLimit != nil { draw.line(draw.origin, rim(low, radius + 5), 2, alpha: alpha) }
        if joint.upperLimit != nil { draw.line(draw.origin, rim(high, radius + 5), 2, alpha: alpha) }
    }

    /// A ball in an open socket, with the arm it holds.
    private static func ball(_ joint: PhysicsJoint, _ draw: inout Drawing, _ showsLimits: Bool) {
        let arm = draw.turned(1, 0) - draw.origin
        // The socket opens toward the arm as it appears on screen.
        let open = atan2(simd_dot(arm, draw.view.up), simd_dot(arm, draw.view.right))
        draw.path((0...24).map { i in
            let angle = open + (0.32 + 1.36 * Double(i) / 24) * .pi
            return draw.flat(15 * cos(angle), 15 * sin(angle))
        }, 3.5)
        draw.line(draw.origin, draw.turned(34, 0), 4, round: true)
        draw.dot(draw.origin, 18)
        guard showsLimits, let limit = joint.upperLimit else { return }
        let length = 52.0, ring = (0..<48).map { i -> SIMD3<Double> in
            let turn = Double(i) / 48 * 2 * .pi
            return draw.turned(length * cos(limit), length * sin(limit) * cos(turn), length * sin(limit) * sin(turn))
        }
        draw.area(ring.indices.flatMap { [draw.origin, ring[$0], ring[($0 + 1) % ring.count]] }, 0.09)
        draw.path(ring, 2, closed: true)
        for i in stride(from: 0, to: 48, by: 12) { draw.line(draw.origin, ring[i], 1.2, alpha: 0.7) }
    }

    /// A block on two rails.
    private static func slider(_ joint: PhysicsJoint, _ draw: inout Drawing, _ showsLimits: Bool) {
        // Seen from their end the rails are only specks on the block.
        let toEye = simd_normalize(draw.view.camera.position - draw.origin)
        let alpha = Float(min(1, max(0.2, (1 - abs(simd_dot(toEye, draw.axes.columns.0))) * 5)))
        for y in [-8.0, 8] { draw.line(draw.turned(-36, y), draw.turned(36, y), 2, alpha: alpha) }
        block(&draw, half: [12, 8, 8])
        let direction = draw.axes.columns.0
        for (side, limit) in [(-1.0, joint.lowerLimit), (1.0, joint.upperLimit)] {
            guard let limit else {
                // Free to go on.
                let tip = draw.turned(side * 48, 0)
                draw.line(draw.turned(side * 36, 0), tip, 2)
                for y in [-6.0, 6] { draw.line(tip, draw.turned(side * 39, y), 2.5, round: true) }
                continue
            }
            guard showsLimits else { continue }
            // A stop where the block really ends.
            let stop = draw.origin + direction * limit
            draw.line(draw.origin, stop, 1.6)
            for (u, v) in [(draw.axes.columns.1, draw.axes.columns.2), (draw.axes.columns.2, draw.axes.columns.1)] {
                let across = u * 14 * draw.scale, along = v * 14 * draw.scale
                draw.line(stop - across - along, stop - across + along, 3, round: true)
                draw.line(stop + across - along, stop + across + along, 3, round: true)
            }
        }
    }

    private static func block(_ draw: inout Drawing, half: SIMD3<Double>) {
        let corners = (0..<8).map { i in
            draw.turned(i & 1 == 0 ? -half.x : half.x, i & 2 == 0 ? -half.y : half.y, i & 4 == 0 ? -half.z : half.z)
        }
        // Only the sides that face the eye. The others would turn it into a grid.
        var seen = Set<SIMD2<Int>>()
        for quad in [[0, 4, 6, 2], [1, 3, 7, 5], [0, 1, 5, 4], [2, 6, 7, 3], [0, 2, 3, 1], [4, 5, 7, 6]] {
            let middle = (corners[quad[0]] + corners[quad[2]]) / 2
            guard simd_dot(middle - draw.origin, draw.view.camera.position - middle) > 0 else { continue }
            draw.area([0, 1, 2, 0, 2, 3].map { corners[quad[$0]] }, 0.6)
            for i in 0..<4 {
                let edge = SIMD2(min(quad[i], quad[(i + 1) % 4]), max(quad[i], quad[(i + 1) % 4]))
                if seen.insert(edge).inserted { draw.line(corners[edge.x], corners[edge.y], 1.8, round: true) }
            }
        }
    }

    /// A padlock, which faces the artist because nothing about it turns.
    private static func fixed(_ draw: inout Drawing) {
        let body = [(-11.0, -12.0), (11, -12), (11, 4), (-11, 4)].map { draw.flat($0.0, $0.1) }
        draw.area([body[0], body[1], body[2], body[0], body[2], body[3]], 0.55)
        for i in body.indices { draw.line(body[i], body[(i + 1) % 4], 2.5, round: true) }
        draw.path([draw.flat(-7, 4)] + (0...16).map { i in
            let angle = Double.pi * (1 - Double(i) / 16)
            return draw.flat(7 * cos(angle), 9 + 7 * sin(angle))
        } + [draw.flat(7, 4)], 3)
        draw.dot(draw.flat(0, -3), 5)
        draw.line(draw.flat(0, -3), draw.flat(0, -7), 2.4, round: true)
    }

    /// Both ends of something that spans a gap, or a short piece along the axis when there is no gap to span.
    private static func span(to end: SIMD3<Double>?, _ draw: Drawing) -> (a: SIMD3<Double>, b: SIMD3<Double>, points: Double) {
        if let end, simd_distance(end, draw.origin) > 30 * draw.scale {
            return (draw.origin, end, simd_distance(end, draw.origin) / draw.scale)
        }
        return (draw.turned(-24, 0), draw.turned(24, 0), 48)
    }

    private static func spring(to end: SIMD3<Double>?, _ draw: inout Drawing) {
        let (a, b, points) = span(to: end, draw), along = simd_normalize(b - a)
        let seed = abs(simd_dot(along, draw.view.up)) < 0.9 ? draw.view.up : draw.view.right
        let u = simd_normalize(simd_cross(along, seed)), v = simd_cross(along, u)
        let turns = min(14, max(4, Int(points / 11))), steps = turns * 14, lead = 0.12
        var path = [a]
        for i in 0...steps {
            let t = Double(i) / Double(steps), angle = t * Double(turns) * 2 * .pi
            // The first and last half turn open up from the wire.
            let radius = 9 * draw.scale * min(1, min(t, 1 - t) * Double(turns) * 2)
            path.append(a + (b - a) * (lead + (1 - 2 * lead) * t) + (u * cos(angle) + v * sin(angle)) * radius)
        }
        draw.path(path + [b], 2.4)
        for p in [a, b] { draw.dot(p, 9) }
    }

    /// A rod with a stop at each end, like a dimension in a drawing.
    private static func distance(_ joint: PhysicsJoint, to end: SIMD3<Double>?, _ draw: inout Drawing, _ showsLimits: Bool) {
        let (a, b, _) = span(to: end, draw), along = simd_normalize(b - a), facing = draw.view.camera.position - a
        let across = (simd_cross(along, facing).normalized() ?? draw.view.up) * draw.scale
        draw.line(a, b, 3.5)
        for (p, inward) in [(a, along), (b, -along)] {
            draw.line(p - across * 12, p + across * 12, 3, round: true)
            for side in [-7.0, 7] { draw.line(p, p + inward * 12 * draw.scale + across * side, 3, round: true) }
        }
        guard showsLimits else { return }
        for limit in [joint.lowerLimit, joint.upperLimit].compactMap({ $0 }) {
            let stop = draw.origin + along * limit
            draw.line(b, stop, 1.4, alpha: 0.8)
            draw.line(stop - across * 18, stop + across * 18, 2.4, round: true)
        }
    }

    /// The sign for solid ground, for a joint that holds on to the world.
    private static func world(_ draw: inout Drawing, at place: SIMD3<Double>) {
        let ground = Drawing(view: draw.view, origin: place, axes: draw.axes, scale: draw.view.scale(at: place), joins: draw.joins)
        draw.line(place, ground.flat(0, -34), 1.4, alpha: 0.75)
        draw.line(ground.flat(-14, -34), ground.flat(14, -34), 2.6, round: true)
        for x in [-10.0, -2, 6, 14] { draw.line(ground.flat(x, -34), ground.flat(x - 6, -41), 1.6) }
    }

    // MARK: - Clicking

    /// Whether a click means the other end of a spring or distance joint.
    public func isOnEnd(_ click: SIMD2<Double>, view: PhysicsView) -> Bool {
        guard let middle = view.screen(position), let other = end.flatMap(view.screen) else { return false }
        let away = simd_distance(click, other)
        return away <= Self.grip && away < simd_distance(click, middle)
    }

    /// How far a click is from the picture, in points. Nil when it is too far to mean this joint.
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
            // A long spring or rod is easy to hit anywhere, but the middle of another symbol wins over it.
            if away <= Self.lineGrip { best = min(best ?? .infinity, Self.grip * 0.5 + away) }
        }
        return best
    }

    /// The joint under a click: the closest one, and of equally close ones the one nearest to the eye.
    public static func pick(_ symbols: [PhysicsJointSymbol], at click: SIMD2<Double>, view: PhysicsView) -> UUID? {
        var best: (id: UUID, distance: Double, depth: Double)?
        for symbol in symbols {
            guard let distance = symbol.distance(from: click, view: view) else { continue }
            let depth = simd_dot(symbol.position - view.camera.position, view.camera.forward)
            guard let old = best else { best = (symbol.id, distance, depth); continue }
            if distance < old.distance - 1 || (abs(distance - old.distance) <= 1 && depth < old.depth) { best = (symbol.id, distance, depth) }
        }
        return best?.id
    }
}

public extension PhysicsOverlayState {
    mutating func add(_ symbol: PhysicsJointSymbol) {
        fills += symbol.fills
        symbols += symbol.strokes
    }
}
