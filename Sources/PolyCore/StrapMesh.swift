import Foundation
import simd

/// The leather, metal and thread of one strap, as one mesh with a material for each.
struct StrapMesh {
    typealias V = SIMD3<Double>
    typealias Spot = StrapSurface.Spot

    /// What a face is made of. Only those in use become materials.
    enum Stuff: UInt32, CaseIterable { case leather, edge, metal, thread, glass, dial, clear }

    private(set) var points: [V] = []
    var pulls: [VertexSkinInfluence] = []
    private(set) var faces: [[Int]] = [], uvs: [[SIMD2<Float>]] = [], stuffs: [Stuff] = [], isSoft: [Bool] = []

    /// A place to build at: x goes along, y across and z out.
    struct Frame {
        var origin: V, x: V, y: V, z: V
        var pull: VertexSkinInfluence
        func at(_ p: V) -> V { origin + x * p.x + y * p.y + z * p.z }
        func moved(_ p: V) -> Frame { var f = self; f.origin = at(p); return f }
    }

    /// A piece that hangs from the strap and turns around its hook.
    struct Hook {
        var kind: Strap.Fitting.Kind
        /// Where it hangs, and its lower end.
        var place: V, end: V, out: V
        var points: Range<Int>
        /// What moves the strap at the hook.
        var pull: VertexSkinInfluence
    }
    private(set) var hooks: [Hook] = []

    /// For games far away: bars of three sides and bands without a bevel.
    private var isLight = false

    var triangleCount: Int { faces.reduce(0) { $0 + $1.count - 2 } }

    // MARK: Simple forms

    mutating func follow(_ some: Range<Int>, bone: Int) {
        for i in some { pulls[i] = VertexSkinInfluence(jointIndices: [UInt16(bone), 0, 0, 0], weights: [1, 0, 0, 0]) }
    }

    mutating func add(_ p: V, _ pull: VertexSkinInfluence) -> Int { points.append(p); pulls.append(pull); return points.count - 1 }

    mutating func face(_ corners: [Int], _ stuff: Stuff, soft: Bool = true, uv: [SIMD2<Float>]? = nil) {
        guard Set(corners).count == corners.count else { return }
        // A bent face whose outline would cross itself becomes two triangles, along the diagonal that suits it.
        if corners.count == 4 {
            func way(_ a: Int, _ b: Int, _ c: Int) -> V { simd_cross(points[corners[b]] - points[corners[a]], points[corners[c]] - points[corners[a]]) }
            func fits(_ a: V, _ b: V) -> Double { let size = simd_length(a) * simd_length(b); return size > 0 ? simd_dot(a, b) / size : -1 }
            let one = fits(way(0, 1, 2), way(0, 2, 3)), other = fits(way(1, 2, 3), way(1, 3, 0))
            // A mesh is checked as seen along the main axis nearest to the way a face looks. From there each half has to look the same way too.
            func clear(_ a: V, _ b: V) -> Bool {
                let whole = a + b, sizes = simd_abs(whole), most = sizes.max()
                return (0..<3).allSatisfy { axis in
                    let side = whole[axis] < 0 ? -1.0 : 1.0
                    return sizes[axis] < most * 0.99 || a[axis] * side > simd_length(a) * 0.05 && b[axis] * side > simd_length(b) * 0.05
                }
            }
            if min(one, other) < 0.2 || !clear(way(0, 1, 2), way(0, 2, 3)) && !clear(way(1, 2, 3), way(1, 3, 0)) {
                for t in one >= other ? [[0, 1, 2], [0, 2, 3]] : [[1, 2, 3], [1, 3, 0]] where simd_length(way(t[0], t[1], t[2])) > 1e-14 {
                    face(t.map { corners[$0] }, stuff, soft: soft, uv: uv.map { marks in t.map { marks[$0] } })
                }
                return
            }
        }
        let marks = uv ?? {
            // A flat picture from the side that the face looks to.
            let n = simd_abs(simd_cross(points[corners[1]] - points[corners[0]], points[corners[2]] - points[corners[0]])), a = n.x >= n.y && n.x >= n.z ? 1 : 0, b = n.z > n.x && n.z > n.y ? 1 : 2
            return corners.map { SIMD2(Float(points[$0][a] * 10), Float(points[$0][b] * 10)) }
        }()
        faces.append(corners)
        uvs.append(marks)
        stuffs.append(stuff)
        isSoft.append(soft)
    }

    /// A skin over rings of the same number of points. Seen from outside, each ring turns to the left on its way to the next.
    private mutating func skin(_ rings: [[Int]], _ stuff: Stuff, closed: Bool = false, caps: Bool = false, soft: Bool = true) {
        guard let n = rings.first?.count else { return }
        for r in 0..<(closed ? rings.count : rings.count - 1) {
            let a = rings[r], b = rings[(r + 1) % rings.count]
            for k in 0..<n { let l = (k + 1) % n; face([a[k], a[l], b[l], b[k]], stuff, soft: soft) }
        }
        if caps, !closed { face(rings[0].reversed(), stuff, soft: false); face(rings[rings.count - 1], stuff, soft: false) }
    }

    /// A round bar along a line in a frame.
    private mutating func bar(_ line: [V], _ radius: Double, _ f: Frame, _ stuff: Stuff, sides usual: Int, closed: Bool = false, flat: Double = 1) {
        let sides = isLight ? 3 : usual
        let places = line.map(f.at), n = places.count
        var up = f.z, rings = [[Int]]()
        for i in 0..<n {
            let a = closed ? places[(i + n - 1) % n] : places[max(0, i - 1)], b = closed ? places[(i + 1) % n] : places[min(n - 1, i + 1)]
            let way = (b - a).normalized() ?? f.x
            up = (up - way * simd_dot(up, way)).normalized() ?? simd_normalize(simd_cross(way, abs(way.x) < 0.9 ? V(1, 0, 0) : V(0, 1, 0)))
            let side = simd_cross(way, up)
            // A corner needs more to keep its width.
            let bend = (places[i] - a).normalized().map { max(0.6, simd_dot($0, way)) } ?? 1
            rings.append((0..<sides).map { k in
                let angle = (Double(k) + 0.5) / Double(sides) * 2 * .pi
                return add(places[i] + (side * cos(angle) / bend + up * sin(angle) * flat) * radius, f.pull)
            })
        }
        // side × up points back along the path. Reverse the indices, keeping
        // vertex order and weights intact, so the ring and both caps face out.
        skin(rings.map { Array($0.reversed()) }, stuff, closed: closed, caps: !closed)
    }

    /// Outlines on top of each other, each with its own size, closed at both ends.
    private mutating func stack(_ outline: [SIMD2<Double>], _ levels: [(z: Double, size: SIMD2<Double>)], _ f: Frame, _ stuff: Stuff, soft: Bool = false, bottom: Bool = true) {
        let rings = levels.map { level in outline.map { add(f.at([$0.x * level.size.x, $0.y * level.size.y, level.z]), f.pull) } }
        skin(rings, stuff, soft: soft)
        if bottom { face(rings[0].reversed(), stuff, soft: false) }
        face(rings[rings.count - 1], stuff, soft: false)
    }

    private static func round(_ sides: Int, turn: Double = 0) -> [SIMD2<Double>] { (0..<sides).map { let a = (Double($0) + turn) / Double(sides) * 2 * .pi; return [cos(a), sin(a)] } }

    /// A rectangle from -1 to 1 with cut corners.
    private static func plate(_ cut: SIMD2<Double>) -> [SIMD2<Double>] {
        [[1, -1 + cut.y], [1, 1 - cut.y], [1 - cut.x, 1], [-1 + cut.x, 1], [-1, 1 - cut.y], [-1, -1 + cut.y], [-1 + cut.x, -1], [1 - cut.x, -1]]
    }

    /// A rectangle from -1 to 1 with round corners.
    private static func rounded(_ x: Double, _ y: Double) -> [SIMD2<Double>] {
        [(1.0, -1.0, -90.0), (1, 1, 0), (-1, 1, 90), (-1, -1, 180)].flatMap { sx, sy, from in
            (0...3).map { k in let a = (from + Double(k) * 30) * .pi / 180; return SIMD2(sx * (1 - x) + cos(a) * x, sy * (1 - y) + sin(a) * y) }
        }
    }

    // MARK: Leather

    /// A band over these places. `lift` is what lies below it, `tip` how far before its end it gets narrower.
    private mutating func band(_ path: [Spot], width: Double, thickness t: Double, edge: Double, lift: Double, isClosed: Bool, tip: Double = 0, scale: Double, stuff: Stuff = .leather) {
        let soft = min(width * 0.2, t * (0.15 + 0.85 * edge)), end = path.last?.way ?? 0
        var spots = path
        if tip > 0, end > tip * 1.5, let last = path.last {
            // Steps of its own for the tip, so that it is as short as it should be on any strap.
            let near = (isLight ? [1, 0.4] : [1, 0.66, 0.36, 0.14]).map { Self.at(end - tip * $0, path, long: end, isClosed: false) }
            spots = path.filter { $0.way < end - tip * 1.05 } + near + [last]
        }
        var rings = [[Int]]()
        for s in spots {
            let left = tip > 0 ? min(1, max(0, (end - s.way) / tip)) : 1, wide = tip > 0 ? max(0.12, (left * (2 - left)).squareRoot()) : 1
            func at(_ y: Double, _ z: Double) -> Int {
                let share = y / (width / 2) * wide, base = share < 0 ? s.place + (s.place - s.low) * share : s.place + (s.high - s.place) * share
                return add(base + s.out * (lift + z), s.pull)
            }
            let w = width / 2
            rings.append(isLight ? [at(-w, -t * 0.5), at(-w, t), at(w, t), at(w, -t * 0.5)] : [at(-w, -t * 0.5), at(-w, t - soft), at(-w + soft, t), at(0, t), at(w - soft, t), at(w, t - soft), at(w, -t * 0.5)])
        }
        let marks: [Float] = isLight ? [0, 0.05, 0.95, 1] : [0, 0.05, 0.08, 0.5, 0.92, 0.95, 1], n = spots.count, last = marks.count - 2
        for i in 0..<(isClosed ? n : n - 1) {
            let j = (i + 1) % n, a = Float(spots[i].way * scale), b = j == 0 ? a + Float((spots[1].way - spots[0].way) * scale) : Float(spots[j].way * scale)
            for k in 0...last {
                face([rings[i][k], rings[j][k], rings[j][k + 1], rings[i][k + 1]], k == 0 || k == last ? (stuff == .leather ? .edge : stuff) : stuff, uv: [[a, marks[k]], [b, marks[k]], [b, marks[k + 1]], [a, marks[k + 1]]])
            }
        }
        guard !isClosed else { return }
        // The ends in pieces from edge to edge, because a strap over a curve is not flat there.
        for (ring, isStart) in [(rings[0], true), (rings[n - 1], false)] {
            for k in 0..<(ring.count / 2) {
                let piece = [ring[k], ring[k + 1], ring[ring.count - 2 - k], ring[ring.count - 1 - k]], corners = piece[1] == piece[2] ? [piece[0], piece[1], piece[3]] : piece
                if Set(corners).count > 2 { face(isStart ? corners : corners.reversed(), .edge, soft: false) }
            }
        }
    }

    /// The strap at a distance from its start.
    static func at(_ way: Double, _ spots: [Spot], long: Double, isClosed: Bool) -> Spot {
        let w = isClosed ? way - (way / long).rounded(.down) * long : min(long, max(0, way)), n = spots.count
        var i = spots.lastIndex { $0.way <= w } ?? 0
        if !isClosed { i = min(i, n - 2) }
        let a = spots[i], b = spots[(i + 1) % n], end = i + 1 < n ? b.way : long, t = end > a.way ? (w - a.way) / (end - a.way) : 0
        func mix(_ x: V, _ y: V) -> V { x + (y - x) * t }
        func turn(_ x: V, _ y: V) -> V { mix(x, y).normalized() ?? x }
        return Spot(place: mix(a.place, b.place), along: turn(a.along, b.along), across: turn(a.across, b.across), out: turn(a.out, b.out), low: mix(a.low, b.low), high: mix(a.high, b.high),
                    pull: Garment.mix(a.pull, b.pull, t), way: w)
    }

    private static func frame(_ s: Spot, lift: Double) -> Frame {
        let z = s.out, x = (s.along - z * simd_dot(s.along, z)).normalized() ?? s.along
        // The middle between both edges, so that a piece lies level on a strap over a curve.
        return Frame(origin: s.place + z * lift, x: x, y: simd_cross(z, x), z: z, pull: s.pull)
    }

    // MARK: The whole strap

    init(_ strap: Strap, on surface: StrapSurface) throws {
        try self.init(laying: strap, on: surface)
        if let part = strap.route.part, let side = surface.legSide(part) {
            lazy var faces = surface.legFaces(side)
            for i in points.indices { pulls[i] = surface.own(pulls[i], side: side, near: points[i], among: faces) }
            for i in hooks.indices { hooks[i].pull = surface.own(hooks[i].pull, side: side, near: hooks[i].place, among: faces) }
        }
    }

    private init(laying strap: Strap, on surface: StrapSurface) throws {
        if let problem = strap.problem { throw PolyCoreError.invalidOperation(problem) }
        isLight = strap.detail < 0.75
        let m = surface.meter, width = strap.width * m, t = strap.thickness * m, isClosed = strap.route.isClosed
        if let part = strap.route.part, strap.form == .corset { try corset(strap, part, on: surface, m: m); return }
        if let part = strap.route.part, strap.form == .sole { try sole(strap, part, on: surface, m: m); return }
        let places = try strap.route.part.map { strap.route.span > 0 && $0 != .leftShoulder && $0 != .rightShoulder ? try surface.up(strap.route, part: $0) : [] } ?? strap.route.points
        func laid(_ count: Int) throws -> [Spot] {
            if let part = strap.route.part, part == .leftShoulder || part == .rightShoulder { return try surface.overShoulder(strap.route, part: part, width: width, count: count) }
            if let part = strap.route.part, strap.route.span == 0 { return try surface.around(strap.route, part: part, width: width, count: count) }
            return try surface.along(places, isClosed: isClosed, width: width, count: count)
        }
        let rough = try laid(24), size = (rough.last?.way ?? 0) + (isClosed ? simd_distance(rough[rough.count - 1].place, rough[0].place) : 0)
        guard size > width * 0.5 else { throw PolyCoreError.invalidOperation("The strap is shorter than it is wide. Move its points apart, or make it narrower.") }
        let steps = isClosed ? 20.0 : max(4, min(40, size / (width * 0.8))), laidDown = try laid(max(isClosed ? 12 : 3, min(160, Int((steps * strap.detail.squareRoot()).rounded()))))
        // A little air below, so that cloth that bends does not come through.
        let air = strap.form == .strap ? t * 0.35 : 0, spots = laidDown.map { spot -> Spot in
            var s = spot
            (s.place, s.low, s.high) = (s.place + s.out * air, s.low + s.out * air, s.high + s.out * air)
            return s
        }
        let long = (spots.last?.way ?? 0) + (isClosed ? simd_distance(spots[spots.count - 1].place, spots[0].place) : 0)
        func spot(_ way: Double) -> Spot { Self.at(way, spots, long: long, isClosed: isClosed) }

        if strap.form == .lacing {
            lace(strap, long: long, width: width, m: m, spot: spot)
            return
        }
        let marks = 1 / (width * 4)
        band(spots, width: width, thickness: t, edge: strap.edge, lift: 0, isClosed: isClosed, tip: isClosed ? 0 : width * 0.45, scale: marks)
        let closing = strap.fittings.first { $0.kind == .buckle }, start = (closing?.place ?? 0) * long
        // An open strap has a tongue as well when it has a buckle.
        let more = isClosed ? min(strap.overlap * m, long * 0.8) : closing == nil ? 0 : min(strap.overlap * m, (long - start) * 0.9), hasTongue = more > width * 0.3
        func isUnderTongue(_ way: Double) -> Bool {
            var past = way - start
            while isClosed, past < -width * 0.6 { past += long }
            return hasTongue && past > -width * 0.6 && past < more
        }
        if hasTongue {
            let count = max(5, Int((more / long * Double(spots.count)).rounded(.up)) + 4)
            // Closer steps at the tip, which gets narrow there.
            let ways = (0..<count).map { i -> Double in let x = Double(i) / Double(count - 1); return more * (1 - (1 - x) * (1 - x) * 0.5 - (1 - x) * 0.5) }
            let end = ways.map { way -> Spot in var s = spot(start + way); s.way = way; return s }
            band(end, width: width * 0.94, thickness: t, edge: strap.edge, lift: t, isClosed: false, tip: width * 0.6, scale: marks)
            for i in 0..<strap.holes {
                let way = width * 0.45 + Double(i) * width * 0.55
                guard way < more - width * 0.5 else { break }
                let f = Self.frame(spot(start + way), lift: t * 2 + 0.0004 * m), hole = Self.round(strap.detail < 0.75 ? 5 : 8).map { add(f.at([$0.x * width * 0.07, $0.y * width * 0.07, 0]), f.pull) }
                face(hole, .edge, soft: false)
            }
        }
        if strap.isStitched, strap.detail >= 0.75 {
            let stitch = max(width * 0.16, 0.004 * m), step = stitch * 1.6
            func row(_ from: Double, _ to: Double, _ lift: Double, _ share: Double) {
                let count = Int((to - from) / step)
                for i in 0..<max(0, count) {
                    let way = from + (Double(i) + 0.5) * (to - from) / Double(count)
                    if lift < t * 1.5, isUnderTongue(way) { continue }
                    let a = spot(way - stitch / 2), b = spot(way + stitch / 2)
                    for side in [-1.0, 1] {
                        func p(_ s: Spot, _ y: Double) -> Int { add(s.place + (side < 0 ? s.low - s.place : s.high - s.place) * (share + y) + s.out * (lift + 0.0004 * m), s.pull) }
                        let half = 0.035, corners = [p(a, -half), p(b, -half), p(b, half), p(a, half)]
                        face(side > 0 ? corners : corners.reversed(), .thread, soft: false)
                    }
                }
            }
            row(isClosed ? 0 : width * 0.5, isClosed ? long : long - width * 0.5, t, 0.78)
            if hasTongue { row(start + width * 0.5, start + more - width * 0.6, t * 2, 0.73) }
        }
        for piece in strap.fittings {
            for i in 0..<piece.count {
                let way = (piece.place + Double(i) * piece.spacing) * long
                if !isClosed, way > long * 1.0001 { break }
                let s = spot(way)
                put(piece, Self.frame(s, lift: isUnderTongue(way) || piece.kind == .buckle ? t * 2 : t), s, width: width, t: t, m: m, detail: strap.detail, surface: surface)
            }
        }
    }

    // MARK: Pieces

    private mutating func put(_ piece: Strap.Fitting, _ f: Frame, _ s: Spot, width: Double, t: Double, m: Double, detail: Double, surface: StrapSurface) {
        let w = width * piece.size, sides = detail < 0.75 ? 4 : detail < 1.5 ? 6 : 10, turns = detail < 0.75 ? 6 : detail < 1.5 ? 10 : 18
        switch piece.kind {
        case .buckle:
            let hx = w * 0.46, hy = w * 0.64, r = w * 0.085, c = w * 0.07, z = r * 0.7
            bar([[hx, -hy + c, z], [hx, hy - c, z], [hx - c, hy, z], [-hx + c, hy, z], [-hx, hy - c, z], [-hx, -hy + c, z], [-hx + c, -hy, z], [hx - c, -hy, z]], r, f, .metal, sides: detail < 1.5 ? 4 : 8, closed: true)
            // The prong goes from one side over the other.
            bar([[-hx, 0, z + r * 0.6], [0, 0, z + r * 0.9], [hx + r * 0.8, 0, z + r * 0.9]], r * 0.62, f, .metal, sides: 4)
        case .loop:
            let hx = w * 0.13, hy = width * 0.5 + w * 0.05, z = t * 1.1
            stack(Self.plate([0.25, 0.04]), [(-t * 2.2, [hx, hy]), (z * 0.6, [hx, hy]), (z, [hx * 0.75, hy * 0.97])], f, .leather, bottom: false)
        case .rivet:
            stack(Self.round(sides + 2), [(-t * 0.2, SIMD2(repeating: w * 0.13)), (w * 0.035, SIMD2(repeating: w * 0.12)), (w * 0.065, SIMD2(repeating: w * 0.06))], f, .metal, soft: true, bottom: false)
        default: hang(piece.kind, s, w: w, t: t, m: m, sides: sides, turns: turns, surface: surface)
        }
    }

    /// Lets a long piece rest on what is below it, pulled tight over hollows, and gives each height of it the weights of the cloth there.
    private mutating func drape(_ some: Range<Int>, from base: V, along flat: V, side: V, long: Double, w: Double, _ start: VertexSkinInfluence, _ surface: StrapSurface) {
        let up = surface.body.up, steps = 28, step = long * 1.05 / Double(steps)
        let need = (0...steps).map { k -> Double in
            let share = Double(k) / Double(steps), half = w * (1.5 - 0.9 * min(1, share * 1.6)), p = base - up * step * Double(k)
            var most = 0.0
            for x in stride(from: -1.0, through: 1, by: 0.25) {
                // A wide skirt stands out as far as the strap is long.
                guard let away = surface.outward(from: p + side * (half * x), along: flat, within: max(w * 2.5, long), arms: false) else { continue }
                most = max(most, away + (k > 0 ? w * 0.06 : 0))
            }
            return most
        }
        let out = need.indices.map { k -> Double in
            var far = need[k]
            for i in 0..<k {
                for j in k..<need.count {
                    let share = Double(k - i) / Double(j - i), level = need[i] + (need[j] - need[i]) * share
                    far = max(far, level)
                }
            }
            return far
        }
        let moves = need.indices.map { k in k == 0 ? start : surface.pull(near: base - up * step * Double(k) + flat * out[k]) }
        // Down over the cloth, so that the strap keeps its length on a skirt that spreads.
        let path = out.indices.map { base - up * step * Double($0) + flat * out[$0] }
        var ways = [0.0]
        for k in 1..<path.count { ways.append(ways[k - 1] + simd_distance(path[k], path[k - 1])) }
        for i in some {
            let p = points[i] - base, down = -simd_dot(p, up), k = min(steps - 1, max(0, (ways.firstIndex { $0 > down } ?? steps) - 1)), share = (down - ways[k]) / max(ways[k + 1] - ways[k], 1e-12)
            let way = simd_normalize(path[k + 1] - path[k])
            // Square to the cloth, in one go from step to step.
            func out(_ k: Int) -> V { let a = path[max(0, k - 1)], b = path[min(steps, k + 1)], along = simd_normalize(b - a); return simd_normalize(flat - along * simd_dot(flat, along)) }
            let facing = simd_normalize(out(k) + (out(k + 1) - out(k)) * min(1, max(0, share)))
            points[i] = path[k] + way * (down - ways[k]) + side * simd_dot(p, side) + facing * simd_dot(p, flat)
            pulls[i] = Garment.mix(moves[k], moves[k + 1], min(1, max(0, share)))
        }
    }

    /// Pieces that hang down from the lower edge and lie on what is below.
    private mutating func hang(_ kind: Strap.Fitting.Kind, _ s: Spot, w: Double, t: Double, m: Double, sides: Int, turns: Int, surface: StrapSurface) {
        let up = surface.body.up, long: Double, deep: Double
        switch kind {
        case .ring: (long, deep) = (w * 1.1, w * 0.08)
        case .pouch: (long, deep) = (w * 2.75, w * 0.02)
        case .vial: (long, deep) = (w * 2.2, w * 0.30)
        case .key: (long, deep) = (w * 2.7, w * 0.16)
        case .tail: (long, deep) = (w * 8.6, w * 0.10)
        default: (long, deep) = (w * 2.1, w * 0.24)
        }
        let isLower = simd_dot(s.high - s.low, up) >= 0, base = (kind == .pouch || kind == .tail ? s.place : isLower ? s.low : s.high) + s.out * t * 1.5
        let flat = (s.out - up * simd_dot(s.out, up)).normalized() ?? s.out
        // Leans out as far as the shape below needs it to. Folds count across the whole width of a piece.
        let beside = simd_cross(up, flat), wide = kind == .pouch ? w * 1.2 : kind == .ring || kind == .tail ? 0 : w * 0.45
        func reach(_ p: V) -> Double? { (wide > 0 ? [-wide, 0, wide] : [0]).compactMap { surface.outward(from: p + beside * $0, along: flat, within: long) }.max() }
        var lean = 0.0
        for k in 1...6 where kind != .tail {
            let far = long * Double(k) / 6
            if let away = reach(base - up * far) { lean = max(lean, (away + deep) / far) }
        }
        // On a wide skirt it presses into the cloth sooner than it lies down flat, or nobody would see its front. A bag is deep enough for that, and the rest comes forward a little.
        lean = min(lean, kind == .pouch ? 0.32 : 1.15)
        var ahead = 0.0
        for k in 1...6 where kind != .tail {
            let far = long * Double(k) / 6
            if let away = reach(base - up * far) { ahead = max(ahead, away + deep - lean * far) }
        }
        ahead = min(max(0, ahead - (kind == .pouch ? w * 0.45 : 0)), w * 0.32)
        let y = simd_normalize(up - flat * lean), x = simd_normalize(simd_cross(y, flat)), z = simd_cross(x, y)
        let f = Frame(origin: base + z * ahead, x: x, y: y, z: z, pull: s.pull), first = points.count
        defer {
            // A long strap lies on the cloth and moves with it. Everything else gets a bone at its hook.
            if kind == .tail { drape(first..<points.count, from: base, along: flat, side: x, long: long, w: w, s.pull, surface) } else {
                hooks.append(Hook(kind: kind, place: base, end: f.at([0, -long, 0]), out: s.out, points: first..<points.count, pull: s.pull))
            }
        }
        func ring(_ middle: V, _ size: SIMD2<Double>, _ r: Double, _ stuff: Stuff = .metal) { bar(Self.round(turns).map { middle + V($0.x * size.x, $0.y * size.y, 0) }, r, f, stuff, sides: 4, closed: true) }
        /// The hook that goes over the lower edge of the strap.
        func hook() { ring([0, -w * 0.12, w * 0.07], [w * 0.17, w * 0.46], w * 0.055) }
        switch kind {
        case .ring: ring([0, -w * 0.45, w * 0.06], [w * 0.52, w * 0.52], w * 0.07)
        case .pouch:
            let hx = w * 1.5, hy = w * 1.32, deep = w * 1.3, g = f.moved([0, -w * 1.12, 0])
            let body = isLight ? Self.plate([0.12, 0.14]) : Self.rounded(0.26, 0.30)
            let full = SIMD2<Double>(hx, hy)
            var levels: [(z: Double, size: SIMD2<Double>)] = [(0, full * 0.93), (deep * 0.10, full), (deep * 0.45, full * 1.03), (deep * 0.80, full), (deep * 0.94, full * 0.95)]
            if isLight { levels = [(0, full * 0.96), (deep * 0.85, full)] }
            levels.append((deep, full * (isLight ? 0.93 : 0.86)))
            stack(body, levels, g, .leather, soft: true)
            // The flap comes from behind, bends over the top and lies down in front, with round corners: how high, how far out and how wide.
            let whole: [(y: Double, z: Double, wide: Double)] = [(0.80, 0, 1), (1.03, 0.06, 1), (1.10, 0.30, 1), (1.10, 0.72, 1), (1.03, 0.97, 1), (0.86, 1.08, 1), (0.40, 1.12, 1), (0.04, 1.10, 1), (-0.12, 1.08, 0.95), (-0.20, 1.06, 0.80)]
            let path = isLight ? [whole[0], whole[2], whole[4], whole[6], whole[8]] : whole, thick = w * 0.07
            let across = path.indices.map { i -> V in
                let a = path[max(0, i - 1)], b = path[min(path.count - 1, i + 1)], way = simd_normalize(SIMD2((b.y - a.y) * hy, (b.z - a.z) * deep))
                return V(0, way.y, -way.x)
            }
            let rows = path.map { V(0, $0.y * hy, $0.z * deep) }, half = path.map { $0.wide * hx * 1.05 }
            let rings = path.indices.map { i in
                [(1.0, 0.0), (1, 0.7), (0.93, 1), (-0.93, 1), (-1, 0.7), (-1, 0)].map { x, lift in add(g.at(rows[i] + V(x * half[i], 0, 0) + across[i] * thick * lift), g.pull) }
            }
            skin(rings, .leather, soft: true)
            face(rings[0].reversed(), .edge, soft: false)
            face(rings[rings.count - 1], .edge, soft: false)
            // Piping along its border.
            let border = path.indices.dropFirst(isLight ? 1 : 3), rim = { (i: Int, side: Double) in rows[i] + V(side * half[i] * 0.985, 0, 0) + across[i] * thick * 0.8 }
            bar(border.map { rim($0, 1) } + border.reversed().map { rim($0, -1) }, w * 0.05, g, .edge, sides: isLight ? 3 : 5)
            if !isLight {
                // A seam around the front below the flap.
                bar(body.map { V($0.x * full.x * 0.965, $0.y * full.y * 0.965, deep * 0.93) }, w * 0.045, g, .edge, sides: 4, closed: true)
            }
            // The strap that closes it hangs from the flap down over the front.
            let front = deep * 1.12 + w * 0.05
            stack(Self.plate([0.2, 0.05]), [(deep * 0.98, [w * 0.24, hy * 0.62]), (front + w * 0.06, [w * 0.24, hy * 0.62]), (front + w * 0.10, [w * 0.20, hy * 0.60])], g.moved([0, -hy * 0.12, 0]), .leather, bottom: false)
            let lock = g.moved([0, -hy * 0.10, front + w * 0.10])
            bar([[w * 0.36, -w * 0.28, 0], [w * 0.36, w * 0.28, 0], [-w * 0.36, w * 0.28, 0], [-w * 0.36, -w * 0.28, 0]], w * 0.07, lock, .metal, sides: 4, closed: true)
            for side in [-1.0, 1] {
                stack(Self.plate([0.2, 0.05]), [(-t, [w * 0.17, w * 0.62]), (t * 2.2, [w * 0.16, w * 0.61])], f.moved([side * hx * 0.62, 0, -ahead]), .leather, bottom: false)
            }
        case .tail:
            /// A flat strip from one place to another, with a point at its lower end when it has one.
            func strip(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ half: Double, point: Bool, holes: Int, _ lift: Double = 0) {
                let way = simd_normalize(a - b), side = SIMD2(way.y, -way.x), tip = point ? half * 1.2 : 0
                var g = f.moved([(a.x + b.x) / 2, (a.y + b.y) / 2, lift])
                (g.x, g.y) = (f.x * side.x + f.y * side.y, f.x * way.x + f.y * way.y)
                let reach = simd_distance(a, b) / 2
                // Rows close enough to bend with the cloth, or it would come through between them.
                let straight = 2 * reach - tip, count = max(1, Int((straight / (w * (isLight ? 1.4 : 0.6))).rounded(.up)))
                let rows = (point ? [(-reach, half * 0.12)] : []) + (0...count).map { (-reach + tip + straight * Double($0) / Double(count), half) }
                // The cross section turns from +x toward +z, so its normal is
                // -y. The rows advance along +y, which needs the opposite winding.
                let strips = rows.map { y, wide in
                    ([[wide, 0], [wide, t * 0.7], [wide * 0.9, t], [-wide * 0.9, t], [-wide, t * 0.7], [-wide, 0]] as [SIMD2<Double>]).map { add(g.at([$0.x, y, $0.y]), g.pull) }
                }
                skin(strips.map { Array($0.reversed()) }, .leather, caps: true, soft: false)
                for i in 0..<holes {
                    let y = reach - 2 * reach * (Double(i) + 1) / Double(holes + 1)
                    face(Self.round(8).map { add(g.at([$0.x * w * 0.08, y + $0.y * w * 0.08, t * 1.02 + w * 0.004]), g.pull) }, .edge, soft: false)
                    bar(Self.round(turns).map { V($0.x * w * 0.11, y + $0.y * w * 0.11, t) }, w * 0.024, g, .metal, sides: 4, closed: true)
                }
            }
            let half = w * 0.27
            strip([-w * 1.25, -w * 0.2], [-w * 0.36, -w * 5.35], half, point: false, holes: 5)
            strip([w * 1.25, -w * 0.2], [w * 0.36, -w * 5.35], half, point: false, holes: 5, t * 0.2)
            ring([0, -w * 5.75, w * 0.08], [w * 0.62, w * 0.62], w * 0.07)
            strip([0, -w * 6.15], [0, -w * 8.6], half * 1.1, point: true, holes: 2)
        case .vial:
            hook()
            let g = Frame(origin: f.at([0, -w * 0.62, w * 0.30]), x: x, y: z, z: -y, pull: s.pull), round = Self.round(sides + 2)
            func part(_ from: Double, _ to: Double, _ r: Double, _ stuff: Stuff) { stack(round, [(from * w, SIMD2(repeating: r * w * 0.9)), ((from + 0.05) * w, SIMD2(repeating: r * w)), ((to - 0.05) * w, SIMD2(repeating: r * w)), (to * w, SIMD2(repeating: r * w * 0.9))], g, stuff, soft: true) }
            // A cap, clear glass, and what is left in it.
            part(0, 0.24, 0.20, .metal); part(0.22, 0.62, 0.24, .clear); part(0.60, 1.50, 0.25, .glass)
        case .key:
            hook()
            ring([0, -w * 0.82, w * 0.05], [w * 0.26, w * 0.26], w * 0.07)
            bar([[0, -w * 1.05, w * 0.05], [0, -w * 2.55, w * 0.05]], w * 0.08, f, .metal, sides: sides)
            for (k, far) in [(2.42, 0.34), (2.16, 0.26)] { bar([[0, -w * k, w * 0.05], [w * far, -w * k, w * 0.05]], w * 0.075, f, .metal, sides: 4) }
        default:
            hook()
            ring([0, -w * 0.70, w * 0.08], [w * 0.13, w * 0.13], w * 0.035)
            let g = f.moved([0, -w * 1.35, 0]), round = Self.round(turns + 2)
            stack(round, [(0, SIMD2(repeating: w * 0.44)), (w * 0.08, SIMD2(repeating: w * 0.54)), (w * 0.17, SIMD2(repeating: w * 0.52)), (w * 0.19, SIMD2(repeating: w * 0.43))], g, .metal, soft: true)
            face(round.map { add(g.at([$0.x * w * 0.42, $0.y * w * 0.42, w * 0.195]), f.pull) }, .dial, soft: false)
            if !isLight {
                for i in 0..<12 {
                    let a = Double(i) / 6 * .pi, way = V(cos(a), sin(a), 0) * w
                    bar([way * 0.33 + V(0, 0, w * 0.20), way * 0.385 + V(0, 0, w * 0.20)], w * 0.014, g, .edge, sides: 3)
                }
            }
            for (angle, far) in [(0.9, 0.30), (2.4, 0.22)] { bar([[0, 0, w * 0.21], [cos(angle) * w * far, sin(angle) * w * far, w * 0.21]], w * 0.022, g, .edge, sides: 3) }
        }
    }

    // MARK: Lacing

    private mutating func lace(_ strap: Strap, long: Double, width: Double, m: Double, spot: (Double) -> Spot) {
        let count = strap.eyelets, r = strap.thickness * m * 0.55, hole = max(r * 1.6, width * 0.055), detail = strap.detail, sides = detail < 1.5 ? 4 : 6, turns = detail < 0.75 ? 6 : 8
        func eyelet(_ i: Int, _ side: Double) -> Frame {
            var s = spot((0.02 + 0.96 * Double(i) / Double(count - 1)) * long)
            s.place = side < 0 ? s.low : s.high
            return Self.frame(s, lift: 0.0006 * m)
        }
        for i in 0..<count {
            for side in [-1.0, 1] {
                let f = eyelet(i, side), rings = [(1.75, 0.0), (1.45, hole * 0.45), (0.95, hole * 0.15)].map { size, z in Self.round(turns).map { add(f.at([$0.x * hole * size, $0.y * hole * size, z]), f.pull) } }
                skin(rings, .metal)
                face(rings[2], .edge, soft: false)
            }
        }
        /// A cord between two eyelets that rests on what is between them.
        func cord(_ a: Frame, _ b: Frame, _ lift: Double) {
            let p = a.at([0, 0, hole * 0.45]), q = b.at([0, 0, hole * 0.45]), out = simd_normalize(a.z + b.z), places = [p, p + (q - p) * 0.25 + out * (lift + r), (p + q) / 2 + out * (lift + r * 1.3), p + (q - p) * 0.75 + out * (lift + r), q]
            let from = points.count
            bar(places, r, Frame(origin: .zero, x: [1, 0, 0], y: [0, 1, 0], z: [0, 0, 1], pull: a.pull), .thread, sides: sides)
            for i in from..<points.count { pulls[i] = Garment.mix(a.pull, b.pull, min(1, max(0, simd_dot(points[i] - p, q - p) / max(simd_length_squared(q - p), 1e-18)))) }
        }
        cord(eyelet(0, -1), eyelet(0, 1), 0)
        for i in 0..<(count - 1) {
            cord(eyelet(i, -1), eyelet(i + 1, 1), 0)
            cord(eyelet(i, 1), eyelet(i + 1, -1), r * 2)
        }
        guard strap.hasBow else { return }
        var s = spot(long * 0.98)
        s.place = (s.low + s.high) / 2
        let top = Self.frame(s, lift: r * 3), size = width * 1.05
        for side in [-1.0, 1] {
            cord(eyelet(count - 1, side), top, r)
            // Loops go out to the sides, ends hang down. x points along the lacing, which goes up.
            let loop: [V] = [[0, 0, r], [size * 0.12, side * size * 0.32, r * 3], [-size * 0.06, side * size * 0.70, r * 3.5], [-size * 0.46, side * size * 0.80, r * 3], [-size * 0.58, side * size * 0.52, r * 2], [-size * 0.24, side * size * 0.16, r * 1.5], [0, side * size * 0.04, r]]
            bar(loop, r, top, .thread, sides: sides)
            bar([[0, 0, r], [-size * 0.45, side * size * 0.14, r * 2], [-size * 1.20, side * size * 0.30, r]], r, top, .thread, sides: sides)
        }
        stack(Self.plate([0.4, 0.4]), [(0, [r * 2.4, r * 2.4]), (r * 3, [r * 2.4, r * 2.4]), (r * 3.8, [r * 1.4, r * 1.4])], top, .thread, soft: true, bottom: false)
    }

    // MARK: Result

    /// Which materials are in use, in the order of the slots.
    var used: [Stuff] { Stuff.allCases.filter(Set(stuffs).contains) }

    func mesh(id: MeshID) throws -> (mesh: MeshHandle, pulls: [UInt64: VertexSkinInfluence]) {
        let slots = Dictionary(uniqueKeysWithValues: used.enumerated().map { ($1, UInt32($0)) })
        let made = try MeshHandle.buildFromRaw(id: id, positions: points, faceCornerCounts: faces.map { UInt32($0.count) }, faceVertexIndices: faces.flatMap { $0.map(UInt32.init) },
                                               cornerUVs: uvs.flatMap { $0 }, faceMaterialSlots: stuffs.map { slots[$0]! }).get().mesh
        let soft = zip(made.faces, isSoft).filter(\.1).map(\.0.id)
        let mesh = soft.isEmpty ? made : try made.setFaceAttributes(faceIDs: soft, smooth: true).get().mesh
        // Mirrored fittings and the small closed cords of a lacing can
        // wind inward. Bind by the original vertex IDs before correcting
        // face winding so weights stay with the same points.
        let weights = Dictionary(uniqueKeysWithValues: zip(mesh.vertices.map(\.id), pulls))
        return (try mesh.withPartsRightSideOut(), weights)
    }
}

extension StrapSurface {
    /// How far the shape reaches out from a place, or nil when the place is free.
    /// Without `arms`, a hand that hangs in front of the place does not count.
    func outward(from p: V, along way: V, within limit: Double, arms: Bool = true) -> Double? {
        // From far outside back to the place, so that the outermost layer counts.
        layers.compactMap { layer -> Double? in
            var past = 0.0
            for _ in 0..<6 {
                guard let hit = layer.index.raycast(origin: p + way * (limit - past), direction: -way, maxDistance: limit * 1.5 - past) else { return nil }
                past += hit.distance
                guard !arms, (0..<3).reduce(0.0, { sum, n in sum + hit.barycentric[n] * (layer.pulls[hit.cornerIDs[n]].map { body.shares($0).arm } ?? 0) }) > 0.5 else { return limit - past }
                past += body.height * 1e-5
            }
            return nil
        }.max().flatMap { $0 > -limit * 0.2 ? $0 : nil }
    }
}
