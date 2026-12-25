import Foundation
import PolyCore
import simd

/// One picture of a clip in shades of gray, with smaller copies of itself for finding points that moved far.
public struct FootagePicture: Sendable {
    struct Level: Sendable {
        let width: Int, height: Int
        let light: [Float]
    }

    let levels: [Level]
    public var width: Int { levels[0].width }
    public var height: Int { levels[0].height }

    /// - Parameter light: One value for each pixel, from the top left, between 0 and 1.
    public init(width: Int, height: Int, light: [Float]) throws {
        guard (64...16384).contains(width), (64...16384).contains(height), light.count == width * height else { throw TrackingError("Choose a larger video.") }
        var all = [Level(width: width, height: height, light: light)]
        while all.count < 5, let last = all.last, min(last.width, last.height) >= 64 { all.append(Self.half(last)) }
        levels = all
    }

    /// The largest of its copies that is not wider than this.
    public func small(most: Int) -> (width: Int, height: Int, light: [Float]) {
        let level = levels.first { max($0.width, $0.height) <= most } ?? levels[levels.count - 1]
        return (level.width, level.height, level.light)
    }

    private static func half(_ from: Level) -> Level {
        let w = from.width / 2, h = from.height / 2, fw = from.width, fh = from.height
        // A pixel of the small picture lies between four of the large one.
        let share: [Float] = [1 / 8, 3 / 8, 3 / 8, 1 / 8]
        let light = [Float](unsafeUninitializedCapacity: w * h) { out, count in
            from.light.withUnsafeBufferPointer { light in
                share.withUnsafeBufferPointer { share in
                    nonisolated(unsafe) let out = out, light = light, share = share
                    DispatchQueue.concurrentPerform(iterations: h) { y in
                        for x in 0..<w {
                            var sum: Float = 0
                            for j in 0..<4 {
                                let row = min(fh - 1, max(0, 2 * y - 1 + j)) * fw
                                var line: Float = 0
                                for i in 0..<4 { line += share[i] * light[row + min(fw - 1, max(0, 2 * x - 1 + i))] }
                                sum += share[j] * line
                            }
                            out[y * w + x] = sum
                        }
                    }
                }
            }
            count = w * h
        }
        return Level(width: w, height: h, light: light)
    }
}

/// Finds clear points in the pictures of a clip and follows them, one picture after the other.
///
/// Each point is found again from the picture before, and then lined up with how it looked at first, so that small errors do not add up.
/// New points take the place of those that leave the picture or are covered.
public struct FootageTracker {
    /// How many points are followed at the same time.
    public let wanted: Int
    public private(set) var frame = -1
    private var before: FootagePicture?
    private var live = [Live]()
    private var done = [FootageTrack]()
    private var next = 0

    private typealias V2 = SIMD2<Float>
    /// Half the width of the piece of picture around a point.
    private static let reach = 7, look = 8

    private struct Live {
        let id: Int
        let first: Int
        var places: [SIMD2<Double>]
        /// How the point looked when it was found, and how that has been turned and stretched since.
        var face: [Float]
        var warp = matrix_identity_float2x2
        var at: SIMD2<Float> { SIMD2(Float(places.last!.x), Float(places.last!.y)) }
    }

    public init(wanted: Int = 400) { self.wanted = wanted }

    /// How many points are followed right now.
    public var count: Int { live.count }
    /// Where they are, for showing them.
    public var places: [SIMD2<Double>] { live.compactMap(\.places.last) }

    public mutating func add(_ picture: FootagePicture) throws {
        if let before {
            guard before.width == picture.width, before.height == picture.height else { throw TrackingError("All pictures of the clip need the same size.") }
            var found = [Live?](repeating: nil, count: live.count)
            let old = live
            found.withUnsafeMutableBufferPointer { found in
                nonisolated(unsafe) let found = found
                DispatchQueue.concurrentPerform(iterations: (old.count + 15) / 16) { block in
                    for i in block * 16..<min(old.count, block * 16 + 16) { found[i] = Self.follow(old[i], from: before, to: picture) }
                }
            }
            live = []
            for (i, one) in found.enumerated() {
                if let one { live.append(one) } else { finish(old[i]) }
            }
            thinOut()
        }
        frame += 1
        before = picture
        if live.count < wanted * 9 / 10 || frame % 10 == 0 { search(picture) }
    }

    /// All points that were seen in at least a few pictures.
    public mutating func finish() -> [FootageTrack] {
        live.forEach { finish($0) }
        live = []
        return done.sorted { $0.id < $1.id }
    }

    private mutating func finish(_ one: Live) {
        if one.places.count >= 5 { done.append(FootageTrack(id: one.id, first: one.first, places: one.places)) }
    }

    /// Two points that ran together are one. The older one stays.
    private mutating func thinOut() {
        var taken = Set<SIMD2<Int32>>(), kept = [Live]()
        for one in live {
            if taken.insert(SIMD2(Int32(one.at.x / 5), Int32(one.at.y / 5))).inserted { kept.append(one) } else { finish(one) }
        }
        live = kept
    }

    // MARK: - Finding

    private mutating func search(_ picture: FootagePicture) {
        let level = picture.levels[0], w = level.width, h = level.height, edge = Self.look + 4
        // Points spread over the whole picture tell more than many in one place.
        let cell = max(16, Int((Double(w * h) / Double(wanted) * 0.8).squareRoot())), columns = (w - 2 * edge) / cell, rows = (h - 2 * edge) / cell
        guard columns > 0, rows > 0 else { return }
        var filled = Set<Int>()
        for one in live {
            let x = (Int(one.at.x) - edge) / cell, y = (Int(one.at.y) - edge) / cell
            if x >= 0, y >= 0, x < columns, y < rows { filled.insert(y * columns + x) }
        }
        let empty = (0..<columns * rows).filter { !filled.contains($0) }
        var best = [(x: Int, y: Int, strength: Float)](repeating: (0, 0, 0), count: empty.count)
        best.withUnsafeMutableBufferPointer { best in
            level.light.withUnsafeBufferPointer { light in
                nonisolated(unsafe) let best = best, light = light
                DispatchQueue.concurrentPerform(iterations: empty.count) { k in
                    let left = edge + empty[k] % columns * cell, top = edge + empty[k] / columns * cell
                    for y in stride(from: top, to: top + cell, by: 2) { for x in stride(from: left, to: left + cell, by: 2) {
                        let s = Self.strength(light, w, x, y)
                        if s > best[k].strength { best[k] = (x, y, s) }
                    } }
                    let rough = best[k]
                    guard rough.strength > 0 else { return }
                    for y in rough.y - 1...rough.y + 1 { for x in rough.x - 1...rough.x + 1 {
                        let s = Self.strength(light, w, x, y)
                        if s > best[k].strength { best[k] = (x, y, s) }
                    } }
                }
            }
        }
        // Flat walls and plain sky have nothing to hold on to.
        let strong = best.map(\.strength).sorted(), least = max(2e-5, (strong.isEmpty ? 0 : strong[strong.count * 9 / 10]) * 0.01)
        for spot in best.sorted(by: { ($0.strength, $1.y, $1.x) > ($1.strength, $0.y, $0.x) }) where spot.strength > least && live.count < wanted {
            let at = V2(Float(spot.x) + 0.5, Float(spot.y) + 0.5)
            guard !live.contains(where: { simd_distance_squared($0.at, at) < Float(cell * cell) / 9 }), let face = Self.face(level, at) else { continue }
            live.append(Live(id: next, first: frame, places: [SIMD2(Double(at.x), Double(at.y))], face: face))
            next += 1
        }
    }

    /// How clearly a place can be told from those beside it, in its weakest direction.
    private static func strength(_ light: UnsafeBufferPointer<Float>, _ w: Int, _ x: Int, _ y: Int) -> Float {
        var a: Float = 0, b: Float = 0, c: Float = 0
        for j in y - 3...y + 3 {
            let row = j * w
            for i in x - 3...x + 3 {
                let dx = (light[row + i + 1] - light[row + i - 1]) / 2, dy = (light[row + w + i] - light[row - w + i]) / 2
                a += dx * dx
                b += dx * dy
                c += dy * dy
            }
        }
        return ((a + c) / 2 - ((a - c) * (a - c) / 4 + b * b).squareRoot()) / 49
    }

    // MARK: - Following

    @inline(__always) private static func value(_ light: UnsafeBufferPointer<Float>, _ w: Int, _ h: Int, _ p: V2) -> Float {
        let x = min(Float(w) - 1.001, max(0, p.x - 0.5)), y = min(Float(h) - 1.001, max(0, p.y - 0.5)), i = Int(x), j = Int(y), u = x - Float(i), v = y - Float(j), at = j * w + i
        return (light[at] * (1 - u) + light[at + 1] * u) * (1 - v) + (light[at + w] * (1 - u) + light[at + w + 1] * u) * v
    }

    private static func face(_ level: FootagePicture.Level, _ at: V2) -> [Float]? {
        let r = Float(look) + 1
        guard at.x > r, at.y > r, at.x < Float(level.width) - r, at.y < Float(level.height) - r else { return nil }
        return level.light.withUnsafeBufferPointer { light in
            (-look...look).flatMap { y in (-look...look).map { x in value(light, level.width, level.height, at + V2(Float(x), Float(y))) } }
        }
    }

    private static func follow(_ one: Live, from old: FootagePicture, to new: FootagePicture) -> Live? {
        let at = one.at
        // It goes on as it went before.
        var guess = at
        if one.places.count > 1 { let p = one.places[one.places.count - 2]; guess += at - V2(Float(p.x), Float(p.y)) }
        guard var there = shift(at, from: old, to: new, guess: guess) ?? shift(at, from: old, to: new, guess: at),
              // The way back has to lead to where it came from.
              let back = shift(there, from: new, to: old, guess: at), simd_distance(back, at) < 0.7 else { return nil }
        var next = one
        if let (place, warp) = fit(one.face, new.levels[0], there, one.warp), simd_distance(place, there) < 1.5 {
            there = place
            next.warp = warp
        } else {
            // It looks too different by now, so it is compared with how it looked a moment ago.
            guard let face = face(old.levels[0], at), let (place, warp) = fit(face, new.levels[0], there, matrix_identity_float2x2), simd_distance(place, there) < 1.5 else { return nil }
            there = place
            next.face = face
            next.warp = warp
        }
        let edge = Float(look) + 2
        guard there.x > edge, there.y > edge, there.x < Float(new.width) - edge, there.y < Float(new.height) - edge else { return nil }
        next.places.append(SIMD2(Double(there.x), Double(there.y)))
        return next
    }

    /// Where the surroundings of a point are in another picture. Small copies of the pictures come first.
    private static func shift(_ at: V2, from old: FootagePicture, to new: FootagePicture, guess: V2) -> V2? {
        let side = 2 * reach + 1
        var move = guess - at
        return withUnsafeTemporaryAllocation(of: SIMD3<Float>.self, capacity: side * side) { patch in
            for k in old.levels.indices.reversed() {
                let a = old.levels[k], b = new.levels[k], scale = 1 / Float(1 << k), center = at * scale
                var d = move * scale, isLost = false
                a.light.withUnsafeBufferPointer { from in
                    b.light.withUnsafeBufferPointer { to in
                        var xx: Float = 0, xy: Float = 0, yy: Float = 0, mean: Float = 0
                        for y in -reach...reach { for x in -reach...reach {
                            let p = center + V2(Float(x), Float(y)), v = value(from, a.width, a.height, p)
                            let dx = (value(from, a.width, a.height, p + V2(1, 0)) - value(from, a.width, a.height, p - V2(1, 0))) / 2
                            let dy = (value(from, a.width, a.height, p + V2(0, 1)) - value(from, a.width, a.height, p - V2(0, 1))) / 2
                            patch[(y + reach) * side + x + reach] = V3(v, dx, dy)
                            xx += dx * dx; xy += dx * dy; yy += dy * dy; mean += v
                        } }
                        mean /= Float(side * side)
                        let det = xx * yy - xy * xy
                        guard det > 1e-10 else { isLost = k == 0; return }
                        for _ in 0..<12 {
                            var other: Float = 0
                            for y in -reach...reach { for x in -reach...reach { other += value(to, b.width, b.height, center + d + V2(Float(x), Float(y))) } }
                            other /= Float(side * side)
                            var gx: Float = 0, gy: Float = 0
                            for y in -reach...reach { for x in -reach...reach {
                                let s = patch[(y + reach) * side + x + reach], e = (s.x - mean) - (value(to, b.width, b.height, center + d + V2(Float(x), Float(y))) - other)
                                gx += e * s.y
                                gy += e * s.z
                            } }
                            let step = V2(yy * gx - xy * gy, xx * gy - xy * gx) / det
                            d += step
                            if simd_length_squared(step) < 1e-4 { break }
                        }
                    }
                }
                let size = V2(Float(b.width), Float(b.height)), place = center + d
                guard !isLost, d.x.isFinite, d.y.isFinite, place.x > 0, place.y > 0, place.x < size.x, place.y < size.y else { return nil }
                move = d / scale
            }
            return at + move
        }
    }

    private typealias V3 = SIMD3<Float>

    /// Lines the first look of a point up with a picture: place, turn, stretch and light. Nil when it looks different.
    private static func fit(_ face: [Float], _ level: FootagePicture.Level, _ start: V2, _ warp: simd_float2x2) -> (V2, simd_float2x2)? {
        let side = 2 * look + 1, count = Float(side * side), w = level.width, h = level.height
        let mean = face.reduce(0, +) / count, spread = (face.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / count).squareRoot()
        guard spread > 1e-4 else { return nil }
        var at = start, m = warp
        return level.light.withUnsafeBufferPointer { light -> (V2, simd_float2x2)? in
            withUnsafeTemporaryAllocation(of: Float.self, capacity: side * side) { seen in
                func look() -> (mean: Float, spread: Float) {
                    var sum: Float = 0, square: Float = 0
                    for y in 0..<side { for x in 0..<side {
                        let v = value(light, w, h, at + m * V2(Float(x - Self.look), Float(y - Self.look)))
                        seen[y * side + x] = v
                        sum += v
                        square += v * v
                    } }
                    let mean = sum / count
                    return (mean, max(0, square / count - mean * mean).squareRoot())
                }
                for _ in 0..<12 {
                    let now = look()
                    guard now.spread > 1e-4 else { return nil }
                    let gain = spread / now.spread
                    var system = FootageSolver.Square(6)
                    var a = [Double](repeating: 0, count: 6)
                    system.a.withUnsafeMutableBufferPointer { h in
                        for y in 1..<side - 1 { for x in 1..<side - 1 {
                            let i = y * side + x, dx = (seen[i + 1] - seen[i - 1]) / 2 * gain, dy = (seen[i + side] - seen[i - side]) / 2 * gain
                            let e = Double((face[i] - mean) - (seen[i] - now.mean) * gain), px = Double(x - Self.look), py = Double(y - Self.look), gx = Double(dx), gy = Double(dy)
                            let row = (gx, gy, gx * px, gx * py, gy * px, gy * py)
                            withUnsafeBytes(of: row) { raw in
                                let r = raw.bindMemory(to: Double.self)
                                for j in 0..<6 { a[j] += r[j] * e; for k in 0...j { h[j * 6 + k] += r[j] * r[k] } }
                            }
                        } }
                    }
                    system.b = a
                    guard let s = system.solved(damping: 1e-6) else { return nil }
                    // In the turned and stretched piece, back to the picture.
                    let step = m * V2(Float(s[0]), Float(s[1]))
                    m = m * (matrix_identity_float2x2 + simd_float2x2(rows: [V2(Float(s[2]), Float(s[3])), V2(Float(s[4]), Float(s[5]))]))
                    at += step
                    let area = abs(m.determinant)
                    guard area > 0.2, area < 5, simd_distance(at, start) < 4 else { return nil }
                    if simd_length_squared(step) < 1e-5 { break }
                }
                let now = look()
                guard now.spread > 1e-4 else { return nil }
                var same: Float = 0
                for i in 0..<side * side { same += (face[i] - mean) * (seen[i] - now.mean) }
                return same / count / (spread * now.spread) > 0.85 ? (at, m) : nil
            }
        }
    }
}
