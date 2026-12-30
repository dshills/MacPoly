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
            // A weak size prior shares scale error between the chin and the
            // temples. Absolute head size cannot be recovered from two photos.
            let mm = height / h * pow(140 * h / (height * span(edge)), 0.23)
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

    /// A bounded profile search uses the actual image boundary rather than
    /// treating the hidden eye or the edge of a moustache as the nose tip.
    struct Profile {
        let tip, mouth, chin: Point
        let bridge: [Point]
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
            guard [3, 6, 9, 11].contains(f.materialSlot) else { continue }
            for i in Int(f.cornerStart)..<Int(f.cornerStart + f.cornerCount) {
                guard let j = indices[corners[i].vertexID] else { throw layout }
                slot[j] = f.materialSlot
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
        let eyeW = whites.map(\.x).max()! - whites.map(\.x).min()!
        let eyeH = whites.map(\.y).max()! - whites.map(\.y).min()!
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
        let spacing = clamp(f.spacing / 2 - eye.x, 4.2)
        let width = clamp(f.width / eyeW - 1, 0.10) * 0.8
        let opening = clamp(f.opening / eyeH - 1, 0.16) * 0.64
        let slope = clamp(f.tilt / f.width - 0.05, 0.05)
        var arch = [Point]()
        for x in [15.0, 32, 50] {
            let hairs = brows.filter { abs($0.x - x) <= 4 }
            guard !hairs.isEmpty else { throw layout }
            let y = hairs.reduce(0) { $0 + $1.y } / Double(hairs.count)
            arch.append([x, clamp(eye.y + curve(f.brow, x) - y, 4.5)])
        }
        let baseY = clamp(eye.y - f.noseBase - center(219).y, 4)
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
        let breadth = clamp(f.noseWidth / 2 + 1.6 - wing, 3.4)
        let seam = f.seam + 0.32 * trust * (side.mouth.y - f.seam)
        let mouthShift = clamp(eye.y - seam - mouthY, 5)
        let mouthDepth = clamp(side.mouth.x + eye.z + orbit - center(267).z, 4) * trust * 0.73
        let stretch = clamp(f.lips / (2 * mouthX) - 1, 0.155)
        let fullness = clamp(f.fullness / mouthH - 1, 0.195) * 0.65
        let cornersY = clamp(f.corner - 0.55, 1.5)
        let chin = clamp(side.chin.x + eye.z + orbit - center(330).z, 4.8) * trust * 0.78
        let skin = p.prefix(grid)
        var widths = [Point]()
        for node in f.jaw {
            let y = eye.y - node.x * height
            var half = 0.0
            for v in skin where v.z > 5 && abs(v.y - y) < 1.65 { half = max(half, abs(v.x)) }
            guard half > 14 else { throw layout }
            widths.append([node.x, clamp(node.y - half, 10) * 0.86])
        }
        let span = p.filter { $0.z < 0 && $0.y > -54 && $0.y < 12 }.map { abs($0.x) }.max() ?? 0
        let ear = clamp(f.jaw[0].y + 11 - span, 6) * 0.68

        var offsets = StudioPhotoFit.names.map { _ in [UInt64: V]() }
        for i in p.indices {
            if i.isMultiple(of: 8192) { try Task.checkCancellation() }
            let v = p[i], u = abs(v.x), y = v.y, z = v.z
            let s = v.x < 0 ? -1.0 : 1.0
            let dy = y - eye.y, dx = u - eye.x, lip = y - mouthY
            func put(_ region: Int, _ delta: V) {
                let shift = delicate[i] ? delta : (delta * 2000).rounded(.toNearestOrEven) / 2000
                if shift != .zero { offsets[region][vertices[i].id] = shift * 0.001 }
            }
            // One continuous field across skin, corneas, lid rims and lashes.
            // Keep the aperture nearly affine and blend out toward the temple.
            let mask = ramp(2, 15, u) * ramp(69, 46, u) * ramp(26, 51, z)
            let orbital = mask * ramp(26, 8, abs(dy))
            let brow = mask * ramp(5, 14, dy) * ramp(45, 22, y) * curve(arch, u)
            let localX = clamp(dx, 16)
            put(0, V(s * orbital * (spacing + width * localX),
                     orbital * (opening * clamp(dy, 6) + slope * localX) + 0.88 * brow,
                     orbital * orbit + 0.08 * brow))

            let nose = ramp(40, 16, u) * ramp(31, 65, z) * ramp(5, -21, y) * ramp(0, 16, lip)
            let pad = exp(-pow(u / 14, 2) - pow((y - tip.y) / 13, 2))
            let ridge = ramp(eye.y + 9, eye.y - 9, y) * ramp(tip.y - 3, tip.y + 10, y)
                * ramp(46, 68, z) * exp(-pow(u / 11, 2))
            let depth = nose * tipZ * pad + curve(bridge, y) * ridge
            put(1, V(nose * s * ramp(0, 17, u) * breadth, nose * 0.63 * (baseY + (tipY - baseY) * pad), depth))

            let mouth = ramp(50, mouthX, u) * ramp(29, 11, abs(lip)) * ramp(20, 57, z)
            let lift = mouthShift + fullness * clamp(lip, 10) + cornersY * ramp(4, mouthX, u)
            put(2, mouth * V(stretch * clamp(v.x, mouthX), lift * 0.82, mouthDepth))

            let t = -dy / height
            let sideMask = ramp(16, 56, u) * ramp(-23, 7, z) * ramp(-0.14, 0.24, t) * ramp(1.13, 0.94, t)
            let helix = ramp(51, 85, u) * ramp(4, -22, z) * ramp(-79, -47, y) * ramp(42, 12, y)
            let jaw = sideMask * curve(widths, t) + helix * ear
            let prominence = ramp(52, 23, u) * ramp(32, 69, z) * ramp(0, -20, lip) * ramp(1.11, 0.90, t)
            put(3, V(s * jaw, 0, chin * prominence))
        }
        let ids = StudioPhotoFit.ids(person)
        return ids.indices.map { ShapeKey(id: ids[$0], name: StudioPhotoFit.names[$0], weight: 1, vertexDeltas: offsets[$0]) }
    }
}
