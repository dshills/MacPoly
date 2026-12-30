import CoreGraphics
import Foundation
import PolyCore
import PolyEvaluation
import simd

/// Paired photographs constrain four independent changes on a Head II portrait.
/// Distances in the solver are head-local millimetres. No image, camera
/// calibration or tracking state is needed to reopen or animate the result.
enum PortraitLandmarks {
    typealias Point = SIMD2<Double>
    typealias V = SIMD3<Double>
    typealias Marks = StudioPhotoFit.Marks

    static func clamp(_ value: Double, _ limit: Double) -> Double {
        min(limit, max(-limit, value))
    }

    static func ramp(_ a: Double, _ b: Double, _ value: Double) -> Double {
        let s = max(0, min(1, (value - a) / (b - a)))
        return s * s * (3 - 2 * s)
    }

    static func mean(_ points: [Point]) -> Point {
        points.reduce(.zero, +) / Double(points.count)
    }

    static func span(_ points: [Point], _ axis: Int = 0) -> Double {
        let values = points.map { $0[axis] }
        return (values.max() ?? 0) - (values.min() ?? 0)
    }

    /// Estimate the visible width and height of the opening in millimetres.
    /// Measure the two eyes separately so a tilted head cannot enlarge both
    /// apertures. The Head II shell extends under both lid margins.
    static func aperture(_ rings: [V]) -> Point? {
        var average = Point.zero
        for sign in [-1.0, 1.0] {
            let ring = rings.filter { $0.x * sign > 0 }
            guard ring.count == 4255 else { return nil }
            let low = ring.reduce(V(repeating: .infinity), simd_min)
            let high = ring.reduce(V(repeating: -.infinity), simd_max)
            average += Point(high.x - low.x, high.y - low.y) * 0.5
        }
        return average - Point(0.90, 0.54)
    }

    /// Let the cheek carry a large width change. Applying all of a deep
    /// narrowing to the same short falloff can pinch the thin triangles
    /// lining the mouth, especially when the lips are also being stretched.
    static func cheekFalloff(_ width: Double, radius: Double, lipExtent: Double) -> Double {
        let normal = ramp(16, 56, radius)
        guard abs(width) > 5 else { return normal }
        let inner = min(32, max(25, lipExtent + 1))
        let excess = 1 - 5 / abs(width)
        return normal + (ramp(inner, 56, radius) - normal) * excess
    }

    /// Softly interpolate along the jaw and brow, with flat end tangents.
    static func curve(_ points: [Point], _ x: Double) -> Double {
        guard let first = points.first, let last = points.last else { return 0 }
        if x <= first.x { return first.y }
        for i in 1..<points.count where x < points[i].x {
            let a = points[i - 1], b = points[i]
            let t = (x - a.x) / (b.x - a.x)
            let before = points[max(0, i - 2)], after = points[min(points.count - 1, i + 1)]
            let u = (b.y - before.y) * (b.x - a.x) / (b.x - before.x)
            let v = (after.y - a.y) * (b.x - a.x) / (after.x - a.x)
            return a.y + (b.y - a.y) * t * t * (3 - 2 * t) + t * (1 - t) * ((1 - t) * u - t * v)
        }
        return last.y
    }

    /// Canonical front projection. Average paired measurements after removing
    /// camera roll so gaze direction and a head tilt do not become a sculpt.
    struct Front {
        var spacing, width, opening, tilt, noseWidth, noseBase: Double
        var lips, fullness, seam, corner, scale: Double
        var brow, jaw: [Point]

        init(_ marks: Marks, height: Double) throws {
            let left = mean(marks.left), right = mean(marks.right)
            let line = right - left, distance = simd_length(line)
            guard distance > 24, line.x > 0.9 * distance, marks.brows.count == 12,
                  marks.pupils.count == 2, marks.seam.count >= 4 else {
                throw PolyCoreError.invalidOperation("Use an upright front view with both eyes, brows and lips clearly visible.")
            }
            let axis = line / distance, middle = (left + right) * 0.5
            func level(_ p: Point) -> Point {
                let v = p - middle
                return [simd_dot(v, axis), v.y * axis.x - v.x * axis.y]
            }
            let edge = marks.contour.map(level)
            let h = edge.map(\.y).max() ?? 0
            guard h > 50, (1.15...3.05).contains(h / distance), span(edge) > 1.6 * distance else {
                throw PolyCoreError.invalidOperation("Include the full chin and both sides of the face in the front photo.")
            }
            // Normalize both views to the same eye-to-chin distance. A fixed
            // temple-width prior couples mouth height to the width of the jaw.
            let mm = height / h
            scale = mm
            let mouth = marks.lips.map(level), inner = marks.seam.map(level)
            let nose = marks.wings.map(level)
            noseWidth = span(nose) * mm
            noseBase = (nose.map(\.y).max() ?? 0) * mm
            lips = span(mouth) * mm
            fullness = span(mouth, 1) * mm
            seam = mean(inner).y * mm
            let sides = inner.sorted { abs($0.x) > abs($1.x) }
            corner = seam - (sides[0].y + sides[1].y) * 0.5 * mm
            let eyes = [marks.left.map(level), marks.right.map(level)]
            let pupils = marks.pupils.map(level)
            spacing = (distance * 0.7 + span(pupils) * 0.3) * mm
            width = (span(eyes[0]) + span(eyes[1])) * 0.5 * mm
            opening = (span(eyes[0], 1) + span(eyes[1], 1)) * 0.5 * mm
            var cant = 0.0
            for eye in eyes {
                let sorted = eye.sorted { abs($0.x) < abs($1.x) }
                cant += (sorted[0].y - sorted[sorted.count - 1].y) * mm * 0.5
            }
            tilt = cant
            guard opening > 0.085 * width, width > 10, seam > noseBase + 5,
                  seam < height * 0.86, span(inner, 1) * 0.72 < span(mouth, 1) * 0.5 else {
                throw PolyCoreError.invalidOperation("Use a relaxed face with open eyes and the lips resting together.")
            }
            let browPoints = marks.brows.map(level).sorted { abs($0.x) < abs($1.x) }
            brow = stride(from: 0, to: 12, by: 4).map { start in
                let group = browPoints[start..<(start + 4)].map { Point(abs($0.x), -$0.y) }
                return mean(group) * mm
            }
            let halves = [edge.filter { $0.x < 0 }, edge.filter { $0.x > 0 }]
            let curves = halves.map { half in
                half.map { Point($0.y / h, abs($0.x) * mm) }.sorted { $0.x < $1.x }
            }
            guard curves.allSatisfy({ $0.count >= 5 }) else {
                throw PolyCoreError.invalidOperation("Both sides of the jaw must be visible.")
            }
            jaw = [0.12, 0.36, 0.57, 0.73, 0.84, 0.91].map { f in
                Point(f, 0.5 * (curve(curves[0], f) + curve(curves[1], f)))
            }
        }
    }

    /// Vision encloses each brow with three pairs of points. Their centres
    /// describe the envelope, but often miss the turn of the actual hairs.
    /// Look for a dark ridge inside that envelope on *both* sides. Work in
    /// eye-relative millimetres, with positive Y toward the forehead.
    struct Brow {
        let lift: [Point]
        let inner, outer, gap, tail, floor: Double

        /// Remove the local lighting gradient between the two skin samples.
        /// A shadow on one side of the nose is poor evidence for a new arch.
        static func ridge(_ light: [Double]) -> Double? {
            guard light.count == 25 else { return nil }
            let low = light.prefix(3).reduce(0, +) / 3
            let high = light.suffix(3).reduce(0, +) / 3
            var mass = 0.0, moment = 0.0, peak = 0.0
            for (i, value) in light.enumerated() {
                let t = Double(i) / Double(light.count - 1)
                let contrast = low + (high - low) * t - value
                peak = max(peak, contrast)
                let weight = max(0, contrast - 6)
                mass += weight
                moment += weight * (t - 0.5) * 12
            }
            guard peak > 20, mass > 80 else { return nil }
            return moment / mass
        }

        init?(hairs: [Point], marks: [Point], floor: Double, light: (Point) -> Double?) {
            let xs = hairs.map(\.x).sorted()
            guard xs.count > 100, marks.count == 3 else { return nil }
            let a = xs[xs.count / 500], b = xs[xs.count - 1 - xs.count / 500]
            guard (28...63).contains(b - a), abs(marks[0].x - a) < 9, abs(marks[2].x - b) < 9 else { return nil }
            inner = a
            outer = b
            self.floor = floor
            gap = clamp(marks[0].x - a, 1.5) * 0.65
            tail = clamp(marks[2].x - b, 1.5) * 0.65

            var samples = [Point]()
            for k in 1...9 {
                let x = a + (b - a) * Double(k) / 10
                var sum = 0.0, weight = 0.0
                for hair in hairs {
                    let w = max(0, 1 - abs(hair.x - x) / 5)
                    sum += hair.y * w
                    weight += w
                }
                guard weight > 0 else { return nil }
                let y = sum / weight
                guard y > floor + 3, abs(y - curve(marks, x)) < 6 else { return nil }
                func sample(_ sign: Double) -> Double? {
                    var rows = [Double]()
                    for row in -12...12 {
                        var value = 0.0
                        for column in -4...4 {
                            let pos = Point(sign * (x + Double(column) * 0.5), y + Double(row) * 0.5)
                            guard let luma = light(pos) else { return nil }
                            value += luma
                        }
                        rows.append(value / 9)
                    }
                    return Self.ridge(rows)
                }
                if let l = sample(-1), let r = sample(1), abs(l - r) < 3 {
                    samples.append([x, clamp((l + r) * 0.5, 2.2)])
                }
            }
            // A majority must agree. Avoid extending a short, well-lit
            // patch into an unsupported guess across the whole forehead.
            guard samples.count >= 5, samples[0].x < a + (b - a) * 0.5,
                  samples[samples.count - 1].x > a + (b - a) * 0.5 else { return nil }
            lift = samples.enumerated().map { i, sample in
                let last = samples[min(samples.count - 1, i + 1)].y
                let first = samples[max(0, i - 1)].y
                return Point(sample.x, (first + 2 * sample.y + last) * 0.2)
            }
        }

        func shift(_ p: V) -> Point {
            let x = abs(p.x)
            guard x > inner - 8, x < outer + 8, p.z > 28, p.y > floor, p.y < 39 else { return .zero }
            let band = ramp(inner - 8, inner, x) * ramp(outer + 8, outer, x) * ramp(28, 44, p.z)
                * ramp(floor, floor + 6, p.y) * ramp(39, 27, p.y)
            let dx = gap + (tail - gap) * ramp(inner, outer, x)
            return band * Point(p.x < 0 ? -dx : dx, curve(lift, x))
        }
    }

    static func browFit(image: CGImage, primary: Marks, front: Front, hairs: [Point], floor: Double) -> Brow? {
        let l = mean(primary.left), r = mean(primary.right)
        let center = (l + r) / 2
        let axis = simd_normalize(r - l) / front.scale
        let w = image.width, h = image.height
        guard w <= 2048, h <= 2048,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let pixels = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        return withExtendedLifetime(ctx) {
            Brow(hairs: hairs, marks: front.brow, floor: floor) { p in
                let q = center + p.x * axis + p.y * Point(axis.y, -axis.x)
                guard q.x >= 0, q.x < Double(w), q.y >= 0, q.y < Double(h) else { return nil }
                return Double(pixels[Int(q.y) * w + Int(q.x)])
            }
        }
    }

    /// Follow the underside vertically. A row scan can skip the entire
    /// hollow between a prominent chin and the throat. Distances are mm
    /// back from the chin pad and down from the estimated chin base.
    static func underChinAngle(sample: (Int, Int) -> V?) -> Double? {
        // Require a clean background just ahead of the chin. Use the same
        // row to tolerate backdrops with a vertical lighting gradient.
        var background = [V]()
        for y in -12...22 {
            guard let a = sample(-7, y), let b = sample(-13, y),
                  simd_distance(a, b) < 22 else { return nil }
            background.append((a + b) * 0.5)
        }
        var edge = [Point]()
        for x in stride(from: 16, through: 40, by: 2) {
            var difference = [Double]()
            for (i, bg) in background.enumerated() {
                guard let color = sample(x, i - 12) else { return nil }
                difference.append(simd_distance(bg, color))
            }
            // Look for a single well-supported foreground to background
            // crossing. Ignore a stray pixel on either side of the edge.
            let hits = (3..<(difference.count - 3)).filter { i in
                difference[i - 1] >= 28 && difference[i] < 28
                    && max(difference[i - 3], difference[i - 2]) >= 48
                    && max(difference[i + 1], difference[i + 2]) < 28
            }
            guard hits.count == 1, let i = hits.first,
                  difference.suffix(3).allSatisfy({ $0 < 28 }) else { continue }
            let fraction = (28 - difference[i]) / (difference[i - 1] - difference[i])
            edge.append([Double(x), Double(i - 12) - fraction])
        }
        guard edge.count >= 10, let first = edge.first, let last = edge.last,
              last.x - first.x >= 20 else { return nil }
        // Median of long chords resists stubble and pixel quantization.
        var slopes = [Double]()
        for a in edge {
            for b in edge where b.x - a.x >= 12 {
                slopes.append((b.y - a.y) / (b.x - a.x))
            }
        }
        let slope = slopes.sorted()[slopes.count / 2]
        let offsets = edge.map { $0.y - slope * $0.x }.sorted()
        guard abs(slope) < 0.55, offsets[offsets.count - 2] - offsets[1] <= 3.5 else { return nil }
        return atan(slope)
    }

    /// Space the fade along skin loops too. A fitted collar can compress
    /// the lower neck into the same height range as the unattached throat.
    /// Non-skin islands follow the 437 skin rows in this topology.
    static func throatWeight(row: Int, depth: Double, width: Double, z: Double, t: Double) -> Double {
        guard row > 316, row < 411 else { return 0 }
        return ramp(316, 345, Double(row)) * ramp(411, 395, Double(row))
            * ramp(7, 49, depth) * ramp(6, 35, z) * ramp(56, 25, width)
            * ramp(0.66, 0.95, t) * ramp(1.38, 1.04, t)
    }

    /// A bounded profile search uses the actual image boundary rather than
    /// treating the hidden eye or the edge of a moustache as the nose tip.
    struct Profile {
        let tip, mouth, chin: Point
        let bridge: [Point]
        let underChin: Double?
        let confidence: Double

        init(_ marks: Marks, image: CGImage, height: Double, front: Front) throws {
            guard marks.pupils.count == 2 else {
                throw PolyCoreError.invalidOperation("Show one open eye in the profile photo.")
            }
            let eyeLine = mean(marks.pupils)
            let direction = mean(marks.ridge).x < eyeLine.x ? -1.0 : 1.0
            let eye = marks.pupils.min { $0.x * direction < $1.x * direction }!
            let bottom = marks.contour.map(\.y).max() ?? 0
            let h = bottom - eye.y
            guard h > 48 else { throw PolyCoreError.invalidOperation("Include the chin in the side photo.") }
            let mm = height / h
            func local(_ p: Point) -> Point { Point((p.x - eye.x) * direction, p.y - eye.y) * mm }
            let nose = marks.ridge.map(local).max { $0.x < $1.x }!
            let lip = marks.lips.map(local).max { $0.x < $1.x }!
            let seam = local(mean(marks.seam.isEmpty ? marks.lips : marks.seam)).y
            guard (10...66).contains(nose.x), (14...69).contains(nose.y),
                  seam > nose.y + 6, seam < height * 0.9 else {
                throw PolyCoreError.invalidOperation("Choose a full profile of the same person, with an unobstructed nose and chin.")
            }
            let reliability = 1 / (1 + pow((seam - front.seam) / 7, 2))
            confidence = reliability
            let width = image.width, rows = image.height
            guard width <= 2048, rows <= 2048,
                  let ctx = CGContext(data: nil, width: width, height: rows, bitsPerComponent: 8,
                                     bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                throw PolyCoreError.invalidOperation("Use a smaller profile image.")
            }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: rows))
            let pixels = ctx.data!.assumingMemoryBound(to: UInt8.self)
            func boundary(_ point: Point, radius: Int) -> Double {
                let row = Int((eye.y + point.y / mm).rounded())
                let half = max(1, Int((0.56 / mm).rounded()))
                let x0 = Int((eye.x + direction * point.x / mm).rounded())
                let reach = min(width, Int(Double(radius) / mm))
                var values = [Double]()
                for y in (row - half)...(row + half) where y >= 0 && y < rows {
                    var best = 23.0, hit = point.x
                    for x in (x0 - reach)...(x0 + reach) where x >= half && x < width - half {
                        let l = 4 * (y * width + x - half), r = l + half * 8
                        let dr = Double(pixels[r]) - Double(pixels[l])
                        let dg = Double(pixels[r + 1]) - Double(pixels[l + 1])
                        let db = Double(pixels[r + 2]) - Double(pixels[l + 2])
                        let offset = Double(x - x0) * mm / Double(radius)
                        let score = sqrt(dr * dr + dg * dg + db * db) * exp(-offset * offset)
                        if score > best { best = score; hit = (Double(x) - eye.x) * direction * mm }
                    }
                    if best > 23 { values.append(hit) }
                }
                guard values.count >= half + 1 else { return point.x }
                return values.sorted()[values.count / 2]
            }
            let peak = (-4...5).map { i -> Point in
                let p = nose + Point(0, Double(i))
                return [boundary(p, radius: 6), p.y]
            }.max { $0.x < $1.x }!
            tip = nose * 0.4 + peak * 0.6
            // Sample intermediate rows of the actual contour. The sparse
            // crest points alone describe an almost straight ramp.
            let root = local(marks.ridge[0])
            guard root.y < tip.y - 8 else {
                throw PolyCoreError.invalidOperation("Use a profile with a clearly visible nose bridge.")
            }
            var bridgeSamples = [Point]()
            for u in [0.15, 0.29, 0.43, 0.57, 0.71, 0.85] {
                let seed = root + (tip - root) * u
                let depths = [-1.5, 0, 1.5].map { y in
                    boundary(seed + Point(0, y), radius: 7)
                }.sorted()
                bridgeSamples.append(Point(seed.y, depths[1]))
            }
            bridge = bridgeSamples
            let upper = Point(lip.x, seam - 3)
            mouth = [boundary(upper, radius: 8), seam]
            let pad = Point(nose.x - 13, height * 0.86)
            chin = [boundary(pad, radius: 13), pad.y]
            let origin = chin.x
            underChin = withExtendedLifetime(ctx) {
                underChinAngle { back, down in
                    let x = Int((eye.x + direction * (origin - Double(back)) / mm).rounded())
                    let y = Int((bottom + Double(down) / mm).rounded())
                    guard x >= 0, x < width, y >= 0, y < rows else { return nil }
                    let i = 4 * (y * width + x)
                    guard pixels[i + 3] == 255 else { return nil }
                    return V(Double(pixels[i]), Double(pixels[i + 1]), Double(pixels[i + 2]))
                }
            }
        }
    }
}

extension PortraitLandmarks {
    /// Gather the neutral sculpt using the same persistent skin grid as
    /// PortraitNeck. The four earlier fit fields and performance tracks must
    /// never feed back into the measurements, even after a save or an edit.
    static func fit(in scene: DocumentSnapshot, person: ObjectID, controls: [ShapeKey],
                    front: CGImage, profile: CGImage) throws -> [ShapeKey] {
        let layout = PolyCoreError.invalidOperation("Use a Head II portrait with the original face, eye and mouth topology.")
        guard let body = scene.objects[person]?.kind.meshData, let mesh = scene.meshes[body.meshID],
              mesh.vertexCount == 199_795, body.materialSlots.count >= 14 else { throw layout }
        guard controls.allSatisfy({ !$0.isMuted && $0.basis == nil && $0.area == nil }) else {
            throw PolyCoreError.invalidOperation("Restore the full, unmuted portrait sculpt before measuring it.")
        }
        try Task.checkCancellation()
        let primary = try Marks(front, profile: false)
        try Task.checkCancellation()
        let secondary = try Marks(profile, profile: true)
        let vertices = mesh.vertices
        let grid = 344 * 437
        var p = [V](), indices = [UInt64: Int]()
        p.reserveCapacity(vertices.count)
        indices.reserveCapacity(vertices.count)
        for (i, v) in vertices.enumerated() {
            guard i >= grid || v.id == UInt64(i + 1) else { throw layout }
            indices[v.id] = i
            p.append(V(v.position.x, v.position.y, v.position.z))
        }
        for key in controls where key.weight != 0 {
            for (id, delta) in key.vertexDeltas {
                guard let i = indices[id] else { throw layout }
                p[i] += key.weight * delta
            }
        }
        for i in p.indices {
            p[i] *= 1000
            guard simd_length_squared(p[i]) < 1_000_000 else { throw layout }
        }
        // Read attached islands in vertex order. Material names, file names
        // and choice of starter play no part in the solution.
        let corners = mesh.corners
        var slot = [UInt32](repeating: 0, count: p.count)
        var lashes = Set<Int>(), rim = Set<Int>()
        // The generated fields use a sub-micron grid so the four arrays
        // share repeated components. Keep original precision on thin faces
        // (notably the inner helix and lash ends). Never round artist keys.
        var delicate = [Bool](repeating: false, count: p.count)
        for f in mesh.faces {
            guard f.cornerCount >= 3 else { throw layout }
            let start = Int(f.cornerStart)
            guard let a = indices[corners[start].vertexID] else { throw layout }
            for k in 2..<Int(f.cornerCount) {
                guard let b = indices[corners[start + k - 1].vertexID],
                      let c = indices[corners[start + k].vertexID] else { throw layout }
                let ab = p[b] - p[a], ac = p[c] - p[a]
                let longest = max(simd_length_squared(ab), simd_length_squared(ac), simd_length_squared(ab - ac))
                if simd_length_squared(simd_cross(ab, ac)) < 0.01 * 0.01 * longest {
                    delicate[a] = true
                    delicate[b] = true
                    delicate[c] = true
                }
            }
            // Slot 5 is shared by lash strips (quads) and individual brow
            // hairs (triangles). Keep only the former for the lash cutoff.
            let lash = f.materialSlot == 5 && f.cornerCount == 4
            let edge = f.materialSlot == 2 || f.materialSlot == 12
            guard lash || edge || [3, 6, 9, 11].contains(f.materialSlot) else { continue }
            for i in Int(f.cornerStart)..<Int(f.cornerStart + f.cornerCount) {
                guard let j = indices[corners[i].vertexID] else { throw layout }
                if lash { lashes.insert(j) }
                else if edge { rim.insert(j) }
                else { slot[j] = f.materialSlot }
            }
        }
        func part(_ n: UInt32) -> [V] {
            p.indices.compactMap { slot[$0] == n ? V(abs(p[$0].x), p[$0].y, p[$0].z) : nil }
        }
        let pupils = part(3), lips = part(6), brows = part(9), whites = part(11)
        guard pupils.count == 1440, lips.count == 726, brows.count >= 3000, whites.count == 8510 else { throw layout }
        func center(_ row: Int) -> V { p[row * 344 + 171] }
        let eye = pupils.reduce(.zero, +) / Double(pupils.count)
        let height = eye.y - center(368).y
        let mouthY = lips.map(\.y).sorted()[lips.count / 2], mouthX = lips.map(\.x).max()!
        let tip = p[(175 * 344)..<(213 * 344)].max { $0.z < $1.z }!
        let wing = abs(p[200 * 344 + 211].x)
        let mouthH = center(252).y - center(300).y
        let rings = p.indices.compactMap { slot[$0] == 11 ? p[$0] : nil }
        guard let bounds = aperture(rings) else { throw layout }
        let eyeW = bounds.x, eyeH = bounds.y
        guard (84...136).contains(height), (17...42).contains(eye.x), (40...86).contains(eye.z),
              (16...38).contains(eyeW), (3...17).contains(eyeH), (13...42).contains(mouthX),
              (6...36).contains(mouthH), abs(tip.x) < 14, tip.z > eye.z, mouthY < tip.y - 7,
              (8...34).contains(wing) else { throw layout }
        let f = try Front(primary, height: height)
        let side = try Profile(secondary, image: profile, height: height, front: f)
        let trust = side.confidence
        // Profile depths share eye-plane uncertainty. Give a small common
        // part to the orbits instead of growing all three central features.
        let relief = side.tip.x - (tip.z - eye.z)
        let orbit = -clamp(relief * 0.23, 1.8)
        let spacing = clamp(f.spacing / 2 - eye.x, 4.2) * 0.8
        let width = clamp(f.width / eyeW - 1, 0.10) * 0.8
        let opening = clamp(f.opening / eyeH - 1, 0.12) * 0.65
        let slope = clamp(f.tilt / f.width - 0.05, 0.05)
        var arch = [Point]()
        for x in [15.0, 32, 50] {
            let hairs = brows.filter { abs($0.x - x) <= 4 }
            guard !hairs.isEmpty else { throw layout }
            let y = hairs.reduce(0) { $0 + $1.y } / Double(hairs.count)
            arch.append([x, clamp(eye.y + curve(f.brow, x) - y, 4.5)])
        }
        func orbitOffset(_ v: V) -> V {
            let u = abs(v.x), y = v.y, z = v.z, dy = y - eye.y, dx = u - eye.x
            let s = v.x < 0 ? -1.0 : 1.0
            // One continuous field across skin, corneas, lid rims and lashes.
            // Keep the aperture nearly affine and blend out toward the temple.
            let mask = ramp(2, 15, u) * ramp(69, 46, u) * ramp(26, 51, z)
            let orbital = mask * ramp(26, 8, abs(dy))
            let brow = mask * ramp(5, 14, dy) * ramp(45, 22, y) * curve(arch, u)
            let localX = clamp(dx, 16)
            return V(s * orbital * (spacing + width * localX),
                     orbital * (opening * clamp(dy, 6) + slope * localX) + 0.88 * brow,
                     orbital * orbit + 0.08 * brow)
        }
        // Find the actual fitted lash and eye rim heights. Changing the arch
        // must not move these, even on a low brow or a high outer canthus.
        let eyeLine = V(0, eye.y, 0)
        let rimPoints = lashes.union(rim).map { p[$0] } + whites
        let floor = rimPoints.map { ($0 + orbitOffset($0)).y - eye.y }.max() ?? .infinity
        let hairs = brows.map { v -> Point in
            let q = v + orbitOffset(v)
            return [q.x, q.y - eye.y]
        }
        let brow = lashes.count == 2 * 57 * 18
            ? browFit(image: front, primary: primary, front: f, hairs: hairs, floor: floor) : nil
        // The image marks the alar base and the outside of the shadow at
        // each wing. The support rows lie above and lateral to these marks.
        let baseY = clamp(eye.y - f.noseBase + 1.7 - center(219).y, 4)
        let tipY = clamp(eye.y - side.tip.y - tip.y, 5)
        let tipZ = clamp(relief + orbit, 5) * 0.74
        // Compare the photographed bridge to the current side silhouette
        // after accounting for orbital and tip movement. Average over several
        // rows to keep a stray edge or frame of eyeglasses out of the sculpt.
        var residual = [Point]()
        for sample in side.bridge {
            let row = eye.y - sample.x
            var z = -Double.infinity
            for r in 93...215 {
                let point = center(r)
                if abs(point.y - row) < 1.25 {
                    let pad = exp(-pow((point.y - tip.y) / 13, 2))
                    z = max(z, point.z + tipZ * pad)
                }
            }
            guard z.isFinite else { throw layout }
            residual.append([row, clamp(sample.y + eye.z + orbit - z, 4.5)])
        }
        let bridge = residual.indices.reversed().map { i -> Point in
            let left = residual[max(0, i - 1)].y, right = residual[min(residual.count - 1, i + 1)].y
            return [residual[i].x, (left + right + 2 * residual[i].y) * 0.18]
        }
        let breadth = clamp(f.noseWidth / 2 + 3.3 - wing, 3.4) * 0.64
        // A profile marks the projecting lip, not the seam seen in front.
        // Bring the oral crease, behind the lower lip roll, to the line.
        let seam = f.seam - min(2.2, mouthH * 0.12) - 0.6
        let mouthShift = clamp(eye.y - seam - mouthY, 5)
        let mouthDepth = clamp(side.mouth.x + eye.z + orbit - center(267).z, 4) * trust * 0.73
        let stretch = clamp(f.lips / (2 * mouthX) - 1, 0.155)
        let fullness = clamp(f.fullness / (mouthH * 0.83) - 1, 0.155) * 0.68
        let cornersY = clamp(f.corner - 0.55, 1.5)
        let chin = clamp(side.chin.x + eye.z + orbit - center(330).z, 4.8) * trust * 0.78
        // Compare inclinations relative to the nose-to-chin axis. Its
        // projection is only approximate, so limit pitch compensation.
        let padZ = center(330).z
        var liftAtThroat = 0.0
        if let angle = side.underChin {
            let contour = (344...394).map { Point(padZ - center($0).z, -center($0).y) }
            if zip(contour, contour.dropFirst()).allSatisfy({ $0.x < $1.x }),
               contour[0].x < 16, contour.last!.x > 40 {
                let inclination = atan((curve(contour, 40) - curve(contour, 16)) / 24)
                let photo = atan2(side.tip.x - side.chin.x, side.chin.y - side.tip.y)
                let model = atan2(tip.z + tipZ - padZ - chin, tip.y + tipY - center(330).y)
                let target = angle + clamp(photo - model, 0.07)
                let error = tan(inclination) - tan(target)
                liftAtThroat = clamp(28 * error, 13) * trust
            }
        }
        let skin = p.prefix(grid)
        var widths = [Point]()
        for node in f.jaw {
            let y = eye.y - node.x * height
            var half = 0.0
            for v in skin where v.z > 5 && abs(v.y - y) < 1.65 { half = max(half, abs(v.x)) }
            guard half > 14 else { throw layout }
            // At the chin the front outline also sees the neck. Give the
            // lower contour back to the profile instead of pinching the jaw.
            widths.append([node.x, clamp(node.y - half, 10) * 0.83 * ramp(0.92, 0.53, node.x)])
        }
        let span = p.filter { $0.z < 0 && $0.y > -54 && $0.y < 12 }.map { abs($0.x) }.max() ?? 0
        let ear = clamp(f.jaw[0].y + 11 - span, 6) * 0.68

        var offsets = StudioPhotoFit.names.map { _ in [UInt64: V]() }
        for i in p.indices {
            if i.isMultiple(of: 8192) { try Task.checkCancellation() }
            let v = p[i], u = abs(v.x), y = v.y, z = v.z
            let s = v.x < 0 ? -1.0 : 1.0
            let dy = y - eye.y, lip = y - mouthY
            func put(_ region: Int, _ delta: V) {
                let shift = delicate[i] ? delta : (delta * 2000).rounded(.toNearestOrEven) / 2000
                if shift != .zero { offsets[region][vertices[i].id] = shift * 0.001 }
            }
            let orbital = orbitOffset(v)
            // The skin and all three hair shades share this local field.
            // Preserve variable depth, including the buried strand roots.
            let adjust = brow?.shift(v + orbital - eyeLine) ?? .zero
            put(0, orbital + V(adjust.x, adjust.y, 0))

            let nose = ramp(40, 16, u) * ramp(31, 65, z) * ramp(5, -21, y) * ramp(0, 16, lip)
            let pad = exp(-pow(u / 14, 2) - pow((y - tip.y) / 13, 2))
            let ridge = ramp(eye.y + 9, eye.y - 9, y) * ramp(tip.y - 3, tip.y + 10, y)
                * ramp(46, 68, z) * exp(-pow(u / 11, 2))
            let depth = nose * tipZ * pad + curve(bridge, y) * ridge
            put(1, V(nose * s * ramp(0, 17, u) * breadth, nose * 0.63 * (baseY + (tipY - baseY) * pad), depth))

            let mouth = ramp(50, mouthX, u) * ramp(29, 11, abs(lip)) * ramp(20, 57, z)
            let lift = mouthShift + fullness * clamp(lip, 10) + cornersY * ramp(4, mouthX, u)
            put(2, mouth * V(stretch * clamp(v.x, mouthX), lift * 0.92, mouthDepth))

            let t = -dy / height
            // Keep the jaw width falloff forward of the inner ear folds.
            let width = curve(widths, t)
            let sideMask = cheekFalloff(width, radius: u, lipExtent: mouthX)
                * ramp(-12, 8, z) * ramp(-0.14, 0.24, t) * ramp(1.13, 0.94, t)
            let helix = ramp(51, 85, u) * ramp(4, -12, z) * ramp(-79, -47, y) * ramp(42, 12, y)
            let jaw = sideMask * width + helix * ear
            let prominence = ramp(52, 23, u) * ramp(32, 69, z) * ramp(0, -20, lip) * ramp(1.11, 0.90, t)
            // Shear the underside smoothly into the throat. Leave the lip
            // seam, forward chin, ears and the neck attachment untouched.
            let underside = throatWeight(row: i / 344, depth: padZ - z, width: u, z: z, t: t)
            put(3, V(s * jaw, liftAtThroat * underside, chin * prominence))
        }
        let ids = StudioPhotoFit.ids(person)
        return ids.indices.map { ShapeKey(id: ids[$0], name: StudioPhotoFit.names[$0], weight: 1, vertexDeltas: offsets[$0]) }
    }
}
