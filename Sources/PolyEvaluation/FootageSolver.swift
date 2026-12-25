import Foundation
import PolyCore
import simd

/// One point of a clip, followed from frame to frame without a gap.
public struct FootageTrack: Sendable, Equatable {
    public let id: Int
    /// The frame of the first place.
    public let first: Int
    /// Pixels from the top left, one for each frame.
    public var places: [SIMD2<Double>]

    public init(id: Int, first: Int, places: [SIMD2<Double>]) {
        self.id = id
        self.first = first
        self.places = places
    }

    public var last: Int { first + places.count - 1 }
    public func place(at frame: Int) -> SIMD2<Double>? { frame >= first && frame <= last ? places[frame - first] : nil }
}

/// How well a clip was understood, in words that need no knowledge of tracking.
public struct FootageQuality: Sendable, Codable, Equatable {
    public enum Grade: String, Sendable, Codable, CaseIterable { case good, fair, poor }

    public let grade: Grade
    /// How far points that did not help to find the camera are from where they should be. In pixels, the middle of all.
    public let checkError: Double
    /// The same for the points that did help.
    public let error: Double
    public let points: Int
    /// How uncertain the lens is, as a share of its focal length.
    public let lensDoubt: Double
    /// The largest angle between two views of one point, in the middle of all points. In degrees.
    public let parallax: Double
    /// What would make it better. Empty when it is good.
    public let advice: String
}

/// Where the camera was in every frame, and where the points are. The size and the floor are not known yet.
public struct FootageSolution: Sendable {
    public var camera: TrackingCamera
    /// From the camera to the world, one for each frame from `firstFrame` on.
    public var poses: [Transform]
    public let firstFrame: Int
    /// By track.
    public var points: [Int: SIMD3<Double>]
    public var quality: FootageQuality

    public func pose(at frame: Int) -> Transform? { poses.indices.contains(frame - firstFrame) ? poses[frame - firstFrame] : nil }
}

/// Finds out how a camera moved from nothing but points in its pictures.
///
/// It is meant for a clip of things that stand still, filmed by a camera that moves. A few pictures that differ enough come first:
/// two of them give a first idea of the place, for several lenses and directions, and the idea that explains the next pictures best wins.
/// Then everything is improved together, and every other picture is fitted to the points.
public enum FootageSolver {
    typealias V2 = SIMD2<Double>
    typealias V3 = SIMD3<Double>

    /// From the world to the camera, which looks along −Z.
    struct View {
        var turn = matrix_identity_double3x3
        var shift = V3.zero
        var place: V3 { -(turn.transpose * shift) }
        func seen(_ p: V3) -> V3 { turn * p + shift }
        func moved(_ d: V3, _ w: V3) -> View {
            let r = FootageSolver.rotation(w)
            return View(turn: r * turn, shift: r * shift + d)
        }
    }

    struct Lens {
        var focal: Double
        var bend = 0.0
        let center: V2

        func pixel(_ p: V3) -> V2? {
            guard p.z < -1e-9 else { return nil }
            let q = V2(p.x, -p.y) / -p.z
            return center + q * (focal * (1 + bend * simd_length_squared(q)))
        }

        /// On the plane at distance one, without the bend of the lens.
        func flat(_ pixel: V2) -> V2 {
            let d = (pixel - center) / focal
            var q = d
            if bend != 0 { for _ in 0..<8 { q = d / (1 + bend * simd_length_squared(q)) } }
            return q
        }

        func ray(_ pixel: V2) -> V3 { let q = flat(pixel); return V3(q.x, -q.y, -1) }
    }

    static func rotation(_ w: V3) -> simd_double3x3 {
        let angle = simd_length(w)
        return angle < 1e-14 ? matrix_identity_double3x3 : simd_double3x3(simd_quatd(angle: angle, axis: w / angle))
    }

    static func quaternion(_ m: simd_double3x3) -> Quatd {
        let q = simd_normalize(simd_quatd(m))
        return Quatd(x: q.imag.x, y: q.imag.y, z: q.imag.z, w: q.real)
    }

    // MARK: - All of it

    /// - Parameter focal: The focal length in pixels, if it is known.
    public static func solve(_ tracks: [FootageTrack], width: Int, height: Int, focal: Double? = nil,
                             progress: (@Sendable (Double) -> Void)? = nil) throws -> FootageSolution {
        guard let start = tracks.map(\.first).min(), let end = tracks.map(\.last).max(), end - start >= 4 else { throw TrackingError("Choose a clip with more pictures.") }
        // Every eighth point only checks the result.
        let long = tracks.filter { $0.places.count >= 5 }
        let checks = long.enumerated().filter { $0.offset % 8 == 7 }.map(\.element), used = long.enumerated().filter { $0.offset % 8 != 7 }.map(\.element)
        guard used.count >= 16 else { throw TrackingError("There are too few clear points in this clip. Film a place with more detail, in good light.") }
        var work = Work(tracks: used, center: V2(Double(width), Double(height)) / 2, width: Double(width))
        let keys = work.keyFrames(from: start, to: end)
        let (a, b) = try work.firstPair(keys)
        progress?(0.05)

        // The lens is not known, so several are tried.
        let lenses = focal.map { [$0] } ?? [0.55, 0.7, 0.88, 1.1, 1.4, 1.8, 2.4].map { $0 * Double(width) }
        let near = work.nearest(keys, to: (a, b), count: 8), judged = ([a, b] + near).sorted()
        var best: (score: Double, state: State)?
        for (i, length) in lenses.enumerated() {
            try Task.checkCancellation()
            let lens = Lens(focal: length, center: work.center)
            for guess in work.motions(from: a, to: b, lens) {
                guard var state = work.begin(a, b, guess, lens) else { continue }
                for frame in near where state.views[frame] == nil { work.add(frame, to: &state) }
                work.improve(&state, rounds: 20, freesFocal: focal == nil, freesBend: false)
                work.drop(&state, beyond: work.width * 0.004)
                work.improve(&state, rounds: 30, freesFocal: focal == nil, freesBend: false)
                let score = work.score(state, frames: judged)
                if score < best?.score ?? .infinity { best = (score, state) }
            }
            progress?(0.05 + 0.4 * Double(i + 1) / Double(lenses.count))
        }
        guard var state = best?.state else { throw TrackingError("The camera could not be found. Film a place where nothing moves, and walk a step or two sideways.") }

        // From the middle outward, always the picture that sees most known points.
        var open = Set(keys).subtracting(state.views.keys), count = 0
        while !open.isEmpty {
            try Task.checkCancellation()
            let next = open.max { x, y in (work.known(x, state), -x) < (work.known(y, state), -y) }!
            open.remove(next)
            work.add(next, to: &state)
            count += 1
            if count % 6 == 0 { work.improve(&state, rounds: 5, freesFocal: focal == nil, freesBend: false) }
        }
        progress?(0.6)
        for limit in [0.004, 0.002, 0.0015] {
            work.improve(&state, rounds: 12, freesFocal: focal == nil, freesBend: true)
            work.drop(&state, beyond: work.width * limit)
            work.fillIn(&state)
        }
        let doubt = work.improve(&state, rounds: 60, freesFocal: focal == nil, freesBend: true)
        progress?(0.8)

        // Now every picture. The points stay where they are.
        var all = [View](), last = state.views[keys[0]]
        for frame in start...end {
            if frame % 32 == 0 { try Task.checkCancellation() }
            let first = state.views[frame] ?? last ?? View()
            guard let view = work.fit(frame, first, state) else {
                throw TrackingError("The camera is lost at frame \(frame). Shorten the clip to the part before it, or film with less blur.")
            }
            all.append(view)
            last = view
        }
        progress?(0.95)

        let quality = try grade(state, all, from: start, work, checks: checks, lensDoubt: focal == nil ? doubt : 0)
        // The world starts where the camera starts.
        let origin = all[0], poses = all.map { view in
            Transform(translation: origin.seen(view.place), rotation: FootageSolver.quaternion(origin.turn * view.turn.transpose))
        }
        var points = [Int: V3]()
        for (track, place) in state.points { points[work.tracks[track].id] = origin.seen(place) }
        var camera = TrackingCamera(width: width, height: height, focal: state.lens.focal)
        camera.radial = [state.lens.bend, 0]
        progress?(1)
        return FootageSolution(camera: camera, poses: poses, firstFrame: start, points: points, quality: quality)
    }

    private static func grade(_ state: State, _ views: [View], from start: Int, _ work: Work, checks: [FootageTrack], lensDoubt: Double) throws -> FootageQuality {
        func middle(_ values: [Double]) -> Double { values.isEmpty ? .infinity : values.sorted()[values.count / 2] }
        func errors(_ track: FootageTrack, _ point: V3, _ fits: (Int) -> Bool) -> [Double] {
            (track.first...track.last).filter(fits).map { f in state.lens.pixel(views[f - start].seen(point)).map { simd_distance($0, track.place(at: f)!) } ?? .infinity }
        }
        // A check point is placed with half of its pictures and tested in the others.
        var unseen = [Double]()
        for track in checks {
            let sights = (track.first...track.last).filter { $0 % 2 == 0 }.map { (views[$0 - start], track.place(at: $0)!) }
            guard let point = work.locate(sights, state.lens), work.angle(point, sights.map(\.0)) > 0.4 else { continue }
            unseen.append(middle(errors(track, point) { $0 % 2 == 1 }))
        }
        let seen = state.points.map { track, point in middle(errors(work.tracks[track], point) { _ in true }) }
        let angles = state.points.map { track, point in work.angle(point, [work.tracks[track].first, work.tracks[track].last].map { views[$0 - start] }) }
        let check = unseen.isEmpty ? middle(seen) : middle(unseen), parallax = middle(angles)
        // Pixels count for less in a larger picture.
        let share = check / work.width * 1920
        var grade = FootageQuality.Grade.good, advice = ""
        func atMost(_ limit: FootageQuality.Grade, _ text: String) {
            if limit == .poor && grade != .poor || grade == .good { grade = limit; advice = text }
        }
        if share > 4 { atMost(.poor, "Something in the clip moves, or it is blurred. Use a part where everything stands still.") }
        if parallax < 1 { atMost(.poor, "The camera hardly changes its place. Walk a step or two sideways while filming.") }
        if lensDoubt > 0.15 { atMost(.poor, "The lens cannot be told from this clip. Give its focal length, or walk around more.") }
        if state.points.count < 24 { atMost(.fair, "There are few clear points. More detail on the ground or the walls helps.") }
        if share > 1.5 { atMost(.fair, "Points drift a little. Less blur and fewer moving things help.") }
        if parallax < 2.5 { atMost(.fair, "The camera moves only a little. Walking a step further helps.") }
        if lensDoubt > 0.04 { atMost(.fair, "The lens is a little uncertain. Give its focal length if you know it.") }
        return FootageQuality(grade: grade, checkError: check, error: middle(seen), points: state.points.count, lensDoubt: lensDoubt, parallax: parallax, advice: advice)
    }

    // MARK: - Steps

    struct State {
        var lens: Lens
        /// By frame.
        var views: [Int: View]
        /// By place in the list of tracks.
        var points = [Int: V3]()
    }

    struct Work {
        let tracks: [FootageTrack]
        let center: V2
        let width: Double

        /// Pictures that differ enough from each other to tell something.
        func keyFrames(from start: Int, to end: Int) -> [Int] {
            var keys = [start]
            let step = width * 0.02
            for frame in (start + 1)...end {
                let last = keys.last!
                var ways = [Double](), before = 0
                for track in tracks {
                    guard let p = track.place(at: last) else { continue }
                    before += 1
                    if let q = track.place(at: frame) { ways.append(simd_distance(p, q)) }
                }
                ways.sort()
                if ways.count * 10 < before * 7 || ways.count > 0 && ways[ways.count / 2] > step { keys.append(frame) }
            }
            if keys.last != end { if end - keys.last! > 3 || keys.count < 3 { keys.append(end) } else { keys[keys.count - 1] = end } }
            // More than these only take time.
            let most = 48
            return keys.count <= most ? keys : (0..<most).map { keys[$0 * (keys.count - 1) / (most - 1)] }
        }

        func shared(_ a: Int, _ b: Int) -> [(V2, V2)] { tracks.compactMap { t in t.place(at: a).flatMap { p in t.place(at: b).map { (p, $0) } } } }

        /// The two pictures that a turn of the camera explains worst, while they still share many points.
        func firstPair(_ keys: [Int]) throws -> (Int, Int) {
            let lens = Lens(focal: width * 1.1, center: center)
            var best = (score: 0.0, a: keys[0], b: keys[0]), widest = 0.0
            for i in keys.indices {
                for j in keys.indices where j > i {
                    let pairs = shared(keys[i], keys[j])
                    guard pairs.count >= 16 else { break }
                    let turn = FootageSolver.turn(pairs.map { (lens.ray($0), lens.ray($1)) })
                    let left = pairs.map { p, q in lens.pixel(turn * lens.ray(p)).map { simd_distance($0, q) } ?? width }.sorted()[pairs.count / 2]
                    widest = max(widest, left)
                    // Beyond a tenth of the picture more distance does not help.
                    let score = min(left / width, 0.06) * Double(min(pairs.count, 120)).squareRoot()
                    if score > best.score { best = (score, keys[i], keys[j]) }
                }
            }
            guard best.a != best.b, widest > width * 0.0015 else {
                throw TrackingError("The camera only turns in this clip, so depth cannot be told. Walk a step or two sideways while filming.")
            }
            return (best.a, best.b)
        }

        func nearest(_ keys: [Int], to pair: (Int, Int), count: Int) -> [Int] {
            let inside = keys.filter { $0 > pair.0 && $0 < pair.1 }, outside = keys.filter { $0 < pair.0 || $0 > pair.1 }
            let some = inside.count <= count ? inside : (0..<count).map { inside[$0 * (inside.count - 1) / (count - 1)] }
            func way(_ f: Int) -> Int { f < pair.0 ? pair.0 - f : f - pair.1 }
            return some + outside.sorted { way($0) < way($1) }.prefix(count - some.count)
        }

        /// The ways to get from one picture to the other that explain them equally well. A flat floor allows two.
        func motions(from a: Int, to b: Int, _ lens: Lens) -> [View] {
            let rays = shared(a, b).map { (lens.ray($0), lens.ray($1)) }, some = rays.count <= 120 ? rays : (0..<120).map { rays[$0 * rays.count / 120] }
            let turn = FootageSolver.turn(some), unit = 1.5 * width / 1920 / lens.focal
            var ways = [V3]()
            for x in -1...1 { for y in -1...1 { for z in 0...1 where z == 1 || x == 1 || x == 0 && y == 1 { ways.append(simd_normalize(V3(Double(x), Double(y), Double(z)))) } } }
            var found = ways.map { FootageSolver.epipolar(some, View(turn: turn, shift: $0), unit: unit, rounds: 12) }.sorted { $0.cost < $1.cost }
            found = found.filter { $0.cost <= found[0].cost * 1.5 + 1e-9 }
            var kept = [View]()
            for one in found where kept.count < 3 {
                let isNew = kept.allSatisfy { other in
                    abs(simd_dot(other.shift, one.view.shift)) < 0.97 || abs(simd_quatd(other.turn * one.view.turn.transpose).angle) > 0.02
                }
                if isNew { kept.append(FootageSolver.epipolar(rays, one.view, unit: unit, rounds: 10).view) }
            }
            // Which way along the line: the points have to be in front of both.
            return kept.map { view in
                let back = View(turn: view.turn, shift: -view.shift)
                func inFront(_ v: View) -> Int { some.count { p, q in FootageSolver.depths(p, q, v).map { $0.0 > 0 && $0.1 > 0 } ?? false } }
                return inFront(view) >= inFront(back) ? view : back
            }
        }

        func begin(_ a: Int, _ b: Int, _ motion: View, _ lens: Lens) -> State? {
            var state = State(lens: lens, views: [a: View(), b: motion])
            fillIn(&state)
            return state.points.count >= 12 ? state : nil
        }

        func known(_ frame: Int, _ state: State) -> Int { state.points.keys.count { tracks[$0].place(at: frame) != nil } }

        func add(_ frame: Int, to state: inout State) {
            guard let near = state.views.keys.min(by: { (abs($0 - frame), $0) < (abs($1 - frame), $1) }), let view = fit(frame, state.views[near]!, state) else { return }
            state.views[frame] = view
            fillIn(&state)
        }

        /// Places every point that enough solved pictures see from different sides.
        func fillIn(_ state: inout State) {
            let frames = state.views.keys.sorted(), limit = width * 0.004
            for (i, track) in tracks.enumerated() where state.points[i] == nil {
                let sights = frames.compactMap { f in track.place(at: f).map { (state.views[f]!, $0) } }
                guard sights.count >= 2, let point = locate(sights, state.lens), angle(point, sights.map(\.0)) > 0.4 else { continue }
                if sights.allSatisfy({ view, p in state.lens.pixel(view.seen(point)).map { simd_distance($0, p) < limit } ?? false }) { state.points[i] = point }
            }
        }

        /// The largest angle between two views of a point, in degrees.
        func angle(_ point: V3, _ views: [View]) -> Double {
            guard let first = views.first.map({ simd_normalize($0.place - point) }) else { return 0 }
            let least = views.map { simd_dot(first, simd_normalize($0.place - point)) }.min() ?? 1
            return acos(min(1, max(-1, least))) * 180 / .pi
        }

        func locate(_ sights: [(View, V2)], _ lens: Lens) -> V3? {
            var a = simd_double3x3(), b = V3.zero
            for (view, pixel) in sights {
                let way = simd_normalize(view.turn.transpose * lens.ray(pixel)), m = matrix_identity_double3x3 - simd_double3x3(way * way.x, way * way.y, way * way.z)
                a += m
                b += m * view.place
            }
            guard abs(a.determinant) > 1e-12 else { return nil }
            var point = a.inverse * b
            for _ in 0..<4 {
                var h = simd_double3x3(diagonal: V3(repeating: 1e-12)), g = V3.zero
                for (view, pixel) in sights {
                    guard let s = FootageSolver.slope(view.seen(point), lens) else { return nil }
                    let e = pixel - s.pixel, w = min(1, 2 / max(1e-9, simd_length(e)))
                    for (row, off) in [(view.turn.transpose * s.x, e.x), (view.turn.transpose * s.y, e.y)] {
                        h += simd_double3x3(row * row.x, row * row.y, row * row.z) * w
                        g += row * (off * w)
                    }
                }
                guard h.determinant != 0 else { return nil }
                point += h.inverse * g
            }
            return point.x.isFinite && point.y.isFinite && point.z.isFinite && sights.allSatisfy { $0.0.seen(point).z < -1e-6 } ? point : nil
        }

        /// Fits one picture to points that are known already.
        func fit(_ frame: Int, _ start: View, _ state: State) -> View? {
            let sights = state.points.compactMap { i, p in tracks[i].place(at: frame).map { (i, p, $0) } }.sorted { $0.0 < $1.0 }
            guard sights.count >= 6 else { return nil }
            let unit = width / 1920
            func cost(_ view: View) -> Double {
                sights.reduce(0) { sum, sight in
                    let far = state.lens.pixel(view.seen(sight.1)).map { simd_length_squared($0 - sight.2) / (unit * unit) } ?? 1e6
                    return sum + log1p(far / 4)
                }
            }
            var view = start, now = cost(view), damping = 1e-4
            for _ in 0..<40 {
                var system = Square(6)
                for (_, point, pixel) in sights {
                    let p = view.seen(point)
                    guard let s = FootageSolver.slope(p, state.lens) else { continue }
                    let e = pixel - s.pixel, w = 1 / (1 + simd_length_squared(e) / (4 * unit * unit))
                    for (d, off) in [(s.x, e.x), (s.y, e.y)] {
                        let t = simd_cross(p, d)
                        system.add([d.x, d.y, d.z, t.x, t.y, t.z], off, w)
                    }
                }
                guard let step = system.solved(damping: damping) else { damping *= 10; if damping > 1e6 { break }; continue }
                let next = view.moved(V3(step[0], step[1], step[2]), V3(step[3], step[4], step[5])), then = cost(next)
                if then < now {
                    let isDone = now - then < 1e-9 * now
                    (view, now, damping) = (next, then, max(1e-9, damping / 5))
                    if isDone { break }
                } else { damping *= 8; if damping > 1e6 { break } }
            }
            let good = sights.count { _, p, pixel in state.lens.pixel(view.seen(p)).map { simd_distance($0, pixel) < width * 0.005 } ?? false }
            return good >= 6 && good * 2 >= sights.count ? view : nil
        }

        /// Leaves out points that do not fit.
        func drop(_ state: inout State, beyond limit: Double) {
            for (i, point) in state.points {
                let sights = state.views.compactMap { f, view in tracks[i].place(at: f).map { (view, $0) } }
                let fits = sights.count >= 2 && sights.allSatisfy { view, p in state.lens.pixel(view.seen(point)).map { simd_distance($0, p) < limit } ?? false }
                if !fits || angle(point, sights.map(\.0)) < 0.3 { state.points[i] = nil }
            }
        }

        /// How badly these pictures are explained. Every lens is judged by the same points, also by those too far away to place well.
        func score(_ state: State, frames: [Int]) -> Double {
            guard frames.allSatisfy({ state.views[$0] != nil }) else { return 10 + Double(frames.count { state.views[$0] == nil }) }
            var sum = 0.0, count = 0
            for track in tracks {
                let sights = frames.compactMap { f in track.place(at: f).map { (state.views[f]!, $0) } }
                guard sights.count >= 3 else { continue }
                let away = sights[0].0.place + sights[0].0.turn.transpose * state.lens.ray(sights[0].1) * 1e5
                let point = locate(sights, state.lens) ?? away
                for (view, p) in sights {
                    let far = state.lens.pixel(view.seen(point)).map { simd_distance($0, p) / width * 1920 } ?? .infinity
                    sum += far < 4 ? far * far : 16
                    count += 1
                }
            }
            return count == 0 ? .infinity : sum / Double(count)
        }

        /// Improves the lens, all pictures and all points together. Returns how uncertain the focal length is, as a share of it.
        @discardableResult
        func improve(_ state: inout State, rounds: Int, freesFocal: Bool, freesBend: Bool) -> Double {
            let frames = state.views.keys.sorted(), ids = state.points.keys.sorted(), shared = (freesFocal ? 1 : 0) + (freesBend ? 1 : 0)
            guard frames.count >= 2, ids.count >= 8 else { return .infinity }
            // The first picture stays, or everything could drift away together.
            let n = shared + 6 * (frames.count - 1), unit = width / 1920, soft = 4 * unit * unit, steady = unit * unit / (0.05 * 0.05)
            let sights = ids.map { i in frames.indices.compactMap { k in tracks[i].place(at: frames[k]).map { (view: k, pixel: $0) } } }
            var lens = state.lens, views = frames.map { state.views[$0]! }, points = ids.map { state.points[$0]! }

            func cost(_ lens: Lens, _ views: [View], _ points: [V3]) -> Double {
                var sum = 0.0
                for j in points.indices { for s in sights[j] {
                    guard let p = lens.pixel(views[s.view].seen(points[j])) else { return .infinity }
                    sum += log1p(simd_length_squared(p - s.pixel) / soft)
                } }
                // Most lenses bend straight lines only a little.
                return sum + (freesBend ? lens.bend * lens.bend * steady / soft : 0)
            }
            var now = cost(lens, views, points), damping = 1e-4, doubt = Double.infinity
            guard now.isFinite else { return doubt }
            for round in 0..<rounds {
                if Task.isCancelled { return doubt }
                var system = Square(n)
                // Every point is solved for on its own, which leaves a small system for the pictures.
                if freesBend { system.add([(shared - 1, 1)], -lens.bend, steady) }
                var solo = [(inverse: simd_double3x3, g: V3, links: [(at: Int, w: V3)])]()
                solo.reserveCapacity(points.count)
                for j in points.indices {
                    var h = simd_double3x3(), g = V3.zero, links = [Int: V3]()
                    for s in sights[j] {
                        let view = views[s.view], p = view.seen(points[j])
                        guard let d = FootageSolver.slope(p, lens) else { continue }
                        let e = s.pixel - d.pixel, w = 1 / (1 + simd_length_squared(e) / soft), r = simd_length_squared(d.flat)
                        for k in 0..<2 {
                            let way = k == 0 ? d.x : d.y, off = e[k], q = d.flat[k], turn = simd_cross(p, way), local = view.turn.transpose * way
                            var row = [(Int, Double)]()
                            row.reserveCapacity(8)
                            if freesFocal { row.append((0, lens.focal * q * (1 + lens.bend * r))) }
                            if freesBend { row.append((shared - 1, lens.focal * q * r)) }
                            if s.view > 0 {
                                let at = shared + 6 * (s.view - 1)
                                for c in 0..<3 { row.append((at + c, way[c])) }
                                for c in 0..<3 { row.append((at + 3 + c, turn[c])) }
                            }
                            system.add(row, off, w)
                            h += simd_double3x3(local * local.x, local * local.y, local * local.z) * w
                            g += local * (off * w)
                            for (at, value) in row { links[at, default: .zero] += local * (value * w) }
                        }
                    }
                    for c in 0..<3 { h[c][c] = h[c][c] * (1 + damping) + 1e-12 }
                    solo.append((h.inverse, g, links.map { ($0.key, $0.value) }))
                }
                let full = system
                for one in solo { system.reduce(one.links, one.inverse, one.g) }
                if round == rounds - 1 || rounds > 20 && round % 5 == 4, freesFocal, let share = system.spread(of: 0) {
                    let seen = Double(sights.reduce(0) { $0 + 2 * $1.count }), noise = max(1e-12, now * soft / max(1, seen - Double(n + 3 * points.count)))
                    doubt = (share * noise).squareRoot()
                }
                system.damp(like: full, damping)
                guard let step = system.solved(damping: 0) else { damping *= 10; if damping > 1e8 { break }; continue }
                var newLens = lens, newViews = views, newPoints = points
                if freesFocal { newLens.focal *= exp(max(-0.3, min(0.3, step[0]))) }
                if freesBend { newLens.bend = max(-0.6, min(0.6, lens.bend + step[shared - 1])) }
                for k in 1..<views.count {
                    let at = shared + 6 * (k - 1)
                    newViews[k] = views[k].moved(V3(step[at], step[at + 1], step[at + 2]), V3(step[at + 3], step[at + 4], step[at + 5]))
                }
                for j in points.indices {
                    var g = solo[j].g
                    for (at, w) in solo[j].links { g -= w * step[at] }
                    newPoints[j] += solo[j].inverse * g
                }
                let then = cost(newLens, newViews, newPoints)
                if then < now {
                    let isDone = now - then < 1e-7 * now
                    (lens, views, points, now, damping) = (newLens, newViews, newPoints, then, max(1e-10, damping / 5))
                    if isDone, doubt.isFinite || !freesFocal { break }
                } else { damping *= 6; if damping > 1e8 { break } }
            }
            state.lens = lens
            for (k, f) in frames.enumerated() { state.views[f] = views[k] }
            for (j, i) in ids.enumerated() { state.points[i] = points[j] }
            return doubt
        }
    }

    // MARK: - Mathematics

    /// Where a point in front of the camera lands in the picture, and how that changes when the point moves.
    static func slope(_ p: V3, _ lens: Lens) -> (pixel: V2, x: V3, y: V3, flat: V2)? {
        guard p.z < -1e-9 else { return nil }
        let near = -1 / p.z, q = V2(p.x, -p.y) * near, r = simd_length_squared(q), d = 1 + lens.bend * r
        let u = V3(1, 0, q.x) * near, v = V3(0, -1, q.y) * near, radial = (u * q.x + v * q.y) * (2 * lens.bend)
        return (lens.center + q * (lens.focal * d), (u * d + radial * q.x) * lens.focal, (v * d + radial * q.y) * lens.focal, q)
    }

    /// The turn that brings most rays of one picture onto those of the other.
    static func turn(_ rays: [(V3, V3)]) -> simd_double3x3 {
        var turn = matrix_identity_double3x3
        let pairs = rays.map { (simd_normalize($0), simd_normalize($1)) }
        for _ in 0..<12 {
            var h = simd_double3x3(diagonal: V3(repeating: 1e-9)), g = V3.zero
            for (a, b) in pairs {
                let p = turn * a, e = b - p, w = 1 / (1 + simd_length_squared(e) / 1e-4)
                h += (matrix_identity_double3x3 - simd_double3x3(p * p.x, p * p.y, p * p.z)) * w
                g += simd_cross(p, e) * w
            }
            let step = h.inverse * g
            turn = rotation(step) * turn
            if simd_length(step) < 1e-10 { break }
        }
        return turn
    }

    /// Improves a movement between two pictures. Only its direction can be told, not its length.
    static func epipolar(_ rays: [(V3, V3)], _ start: View, unit: Double, rounds: Int) -> (view: View, cost: Double) {
        func errors(_ v: View) -> [Double] {
            let t = v.shift, cross = simd_double3x3(V3(0, t.z, -t.y), V3(-t.z, 0, t.x), V3(t.y, -t.x, 0)), e = cross * v.turn, back = e.transpose
            return rays.map { a, b in
                let l = e * a, m = back * b
                return simd_dot(b, l) / max(1e-12, (l.x * l.x + l.y * l.y + m.x * m.x + m.y * m.y).squareRoot()) / unit
            }
        }
        func cost(_ e: [Double]) -> Double { e.reduce(0) { $0 + log1p($1 * $1) } / Double(max(1, e.count)) }
        func moved(_ v: View, _ s: [Double]) -> View {
            let side = simd_normalize(abs(v.shift.x) < 0.8 ? simd_cross(v.shift, V3(1, 0, 0)) : simd_cross(v.shift, V3(0, 1, 0))), other = simd_cross(v.shift, side)
            return View(turn: rotation(V3(s[0], s[1], s[2])) * v.turn, shift: simd_normalize(v.shift + side * s[3] + other * s[4]))
        }
        var view = start, now = errors(view), value = cost(now), damping = 1e-3
        for _ in 0..<rounds {
            let slopes = (0..<5).map { k in
                var s = [Double](repeating: 0, count: 5)
                s[k] = 1e-6
                return zip(errors(moved(view, s)), now).map { ($0 - $1) / 1e-6 }
            }
            var system = Square(5)
            for i in now.indices { system.add((0..<5).map { slopes[$0][i] }, -now[i], 1 / (1 + now[i] * now[i])) }
            guard let step = system.solved(damping: damping) else { damping *= 10; continue }
            let next = moved(view, step), then = errors(next), new = cost(then)
            if new < value {
                let isDone = value - new < 1e-7 * value
                (view, now, value, damping) = (next, then, new, max(1e-9, damping / 5))
                if isDone { break }
            } else { damping *= 8 }
        }
        return (view, value)
    }

    /// How far along its ray in each of two pictures a point is.
    static func depths(_ a: V3, _ b: V3, _ v: View) -> (Double, Double)? {
        let r = v.turn * a, aa = simd_dot(r, r), bb = simd_dot(b, b), ab = simd_dot(r, b), d = aa * bb - ab * ab
        guard d > 1e-12 * aa * bb else { return nil }
        let ta = simd_dot(r, v.shift), tb = simd_dot(b, v.shift)
        return ((ab * tb - bb * ta) / d, (aa * tb - ab * ta) / d)
    }

    /// A symmetric system of equations, of which the lower half is kept.
    struct Square {
        let n: Int
        var a: [Double]
        var b: [Double]

        init(_ n: Int) {
            self.n = n
            a = [Double](repeating: 0, count: n * n)
            b = [Double](repeating: 0, count: n)
        }

        mutating func add(_ row: [Double], _ value: Double, _ weight: Double) {
            for i in 0..<n {
                let w = row[i] * weight
                b[i] += w * value
                for j in 0...i { a[i * n + j] += w * row[j] }
            }
        }

        mutating func add(_ row: [(Int, Double)], _ value: Double, _ weight: Double) {
            for (i, x) in row {
                let w = x * weight
                b[i] += w * value
                for (j, y) in row where j <= i { a[i * n + j] += w * y }
            }
        }

        /// Takes out what a point explains by itself.
        mutating func reduce(_ links: [(at: Int, w: V3)], _ inverse: simd_double3x3, _ g: V3) {
            for (i, w) in links {
                let v = inverse * w
                b[i] -= simd_dot(v, g)
                for (j, other) in links where j <= i { a[i * n + j] -= simd_dot(v, other) }
            }
        }

        mutating func damp(like full: Square, _ damping: Double) { for i in 0..<n { a[i * n + i] += damping * full.a[i * n + i] + 1e-12 } }

        private func factor(damping: Double) -> [Double]? {
            var l = a
            for i in 0..<n { l[i * n + i] = l[i * n + i] * (1 + damping) }
            let n = n
            let works = l.withUnsafeMutableBufferPointer { l in
                for j in 0..<n {
                    var d = l[j * n + j]
                    let whole = d
                    for k in 0..<j { d -= l[j * n + k] * l[j * n + k] }
                    guard d > 1e-14 * abs(whole), d.isFinite else { return false }
                    let root = d.squareRoot()
                    l[j * n + j] = root
                    for i in (j + 1)..<max(n, j + 1) {
                        var s = l[i * n + j]
                        for k in 0..<j { s -= l[i * n + k] * l[j * n + k] }
                        l[i * n + j] = s / root
                    }
                }
                return true
            }
            return works ? l : nil
        }

        private func through(_ l: [Double], _ b: [Double]) -> [Double] {
            var x = b
            for i in 0..<n {
                for k in 0..<i { x[i] -= l[i * n + k] * x[k] }
                x[i] /= l[i * n + i]
            }
            for i in (0..<n).reversed() {
                for k in (i + 1)..<max(n, i + 1) { x[i] -= l[k * n + i] * x[k] }
                x[i] /= l[i * n + i]
            }
            return x
        }

        func solved(damping: Double) -> [Double]? {
            guard let x = factor(damping: damping).map({ through($0, b) }), x.allSatisfy(\.isFinite) else { return nil }
            return x
        }

        /// How freely one unknown can move while the others follow. The size of everything is free, so a trace of damping holds it.
        func spread(of i: Int) -> Double? {
            guard let l = factor(damping: 1e-9) else { return nil }
            var unit = [Double](repeating: 0, count: n)
            unit[i] = 1
            let x = through(l, unit)[i]
            return x.isFinite && x > 0 ? x : nil
        }
    }
}
