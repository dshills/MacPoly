import Foundation
import PolyCore
import simd

/// Small, column-scaled weighted least-squares systems. Rank-deficient
/// systems are rejected before testing any trial pose.
struct TrackingNormal {
    private let n: Int
    private var coefficients: [Double]
    private var b: [Double]

    init(_ count: Int) {
        n = count
        coefficients = Array(repeating:0,count:n*n)
        b = Array(repeating:0,count:n)
    }

    mutating func add(_ row: [Double], _ value: Double, weight: Double = 1) {
        for i in 0..<n {
            let a = weight * row[i]
            b[i] += a * value
            for j in 0..<n { coefficients[i*n+j] += a * row[j] }
        }
    }

    func solve() throws -> [Double] {
        let issue = TrackingError("Underconstrained solve. Spread the markers across the plate and use more independent landmarks.")
        let scale = (0..<n).map { sqrt(coefficients[$0*n+$0]) }
        guard scale.allSatisfy({ $0.isFinite && $0 > 1e-12 }) else { throw issue }
        var a = coefficients
        var x = b
        for i in 0..<n {
            x[i] /= scale[i]
            for j in 0..<n { a[i*n+j] /= scale[i] * scale[j] }
        }
        for k in 0..<n {
            var pivot = k
            for i in k..<n where abs(a[i*n+k]) > abs(a[pivot*n+k]) { pivot = i }
            guard abs(a[pivot*n+k]) > 1e-10 else { throw issue }
            if pivot != k {
                for j in k..<n { a.swapAt(k*n+j,pivot*n+j) }
                x.swapAt(k,pivot)
            }
            let inverse = 1 / a[k*n+k]
            for j in k..<n { a[k*n+j] *= inverse }
            x[k] *= inverse
            for i in 0..<n where i != k {
                let factor = a[i*n+k]
                for j in k..<n { a[i*n+j] -= factor * a[k*n+j] }
                x[i] -= factor * x[k]
            }
        }
        for i in 0..<n { x[i] /= scale[i] }
        guard x.allSatisfy(\.isFinite) else { throw issue }
        return x
    }
}

public struct TrackingPose: Sendable, Codable, Equatable {
    public let frame: Int
    public let transform: Transform
    public let inliers: Int
    public let rmsPixels: Double
    public let heldOutErrors: [Double]
}

public enum TrackingSolver {
    private typealias Point = SIMD3<Double>
    private typealias Pixel = SIMD2<Double>

    private struct Observation {
        let point: Point
        let pixel: Pixel
        let confidence: Double
        let heldOut: Bool
    }

    private static func observations(_ project: TrackingProject, _ frame: Int) throws -> [Observation] {
        let entries: [Observation] = project.markers.compactMap { marker in
            guard marker.enabled, let point = marker.position, let sample = marker.sample(at:frame),
                  sample.confidence > 0 else { return nil }
            return Observation(point:point,pixel:sample.pixel,confidence:sample.confidence,heldOut:marker.heldOut)
        }
        guard entries.filter({ !$0.heldOut }).count >= 6 else {
            throw TrackingError("Frame \(frame) is underconstrained. Supply at least six visible surveyed points excluding held-out markers.")
        }
        return entries
    }

    /// Fit principal point, common focal length and two radial terms from
    /// surveyed points observed at a known camera pose.
    public static func calibrate(_ project: TrackingProject, frame: Int, pose: Transform) throws -> TrackingCamera {
        try project.validate()
        var system = TrackingNormal(5)
        for sample in try observations(project,frame) where !sample.heldOut {
            let point = pose.rotation.conjugate.rotate(sample.point - pose.translation)
            guard point.z < -1e-8 else { throw TrackingError("Calibration points must be in front of the camera.") }
            let q = Pixel(point.x,-point.y) / -point.z
            let r = simd_length_squared(q)
            system.add([1,0,q.x,q.x*r,q.x*r*r], sample.pixel.x, weight:sample.confidence)
            system.add([0,1,q.y,q.y*r,q.y*r*r], sample.pixel.y, weight:sample.confidence)
        }
        let values = try system.solve()
        var lens = project.camera
        lens.principal = [values[0],values[1]]
        lens.focal = values[2]
        lens.radial = Pixel(values[3],values[4]) / lens.focal
        try lens.validate()
        return lens
    }

    /// A world-to-camera rigid transform, updated by a left perturbation in
    /// camera space. Camera solves invert it. Object solves compose it with
    /// the known camera-to-world transformation.
    private struct Model {
        var r: Quatd
        var t: Point
        func point(_ world: Point) -> Point { r.rotate(world) + t }
        func advancing(_ update: [Double], by scale: Double) -> Self {
            let axis = Point(update[3],update[4],update[5])
            let delta = Quatd(axis:axis,angleRadians:simd_length(axis)*scale)
            let shift = Point(update[0],update[1],update[2]) * scale
            return Self(r:(delta*r).normalized() ?? r,t:delta.rotate(t)+shift)
        }
    }

    private static func fit(_ initial: Model, _ lens: TrackingCamera, _ observations: [Observation]) throws -> Model {
        let samples = observations.filter { !$0.heldOut }
        func cost(_ model: Model) -> Double {
            var total = 0.0
            for entry in samples {
                let p = model.point(entry.point)
                if p.z >= -1e-8 { return .infinity }
                let error = simd_distance(entry.pixel,lens.distorted(Pixel(p.x,-p.y) / -p.z))
                total += entry.confidence * (error < 2 ? error * error * 0.5 : (error - 1) * 2)
            }
            return total
        }
        var model = initial
        var last = cost(initial)
        guard last.isFinite else { throw TrackingError("Place the initial camera in front of all surveyed points.") }
        for _ in 0..<36 {
            try Task.checkCancellation()
            var system = TrackingNormal(6)
            for entry in samples {
                let p = model.point(entry.point)
                let q = Pixel(p.x,-p.y) / -p.z
                let r = simd_length_squared(q)
                let d = 1 + r * (lens.radial.x + r*lens.radial.y)
                let slope = 2 * lens.radial.x + 4 * lens.radial.y * r
                let error = entry.pixel - lens.distorted(q)
                let weight = entry.confidence * min(1,2/max(1e-12,simd_length(error)))
                let du = Point(1,0,q.x) / -p.z
                let dv = Point(0,-1,q.y) / -p.z
                let radial = (du * q.x + dv * q.y) * slope
                for k in 0...1 {
                    let grad = ((k == 0 ? du : dv) * d + radial * q[k]) * lens.focal
                    let angular = simd_cross(p,grad)
                    system.add([grad.x,grad.y,grad.z,angular.x,angular.y,angular.z],error[k],weight:weight)
                }
            }
            let delta = try system.solve()
            if delta.allSatisfy({ abs($0) < 1e-11 }) { break }
            var scale = 1.0
            var advanced = false
            while scale >= 1.0/128 {
                let next = model.advancing(delta,by:scale)
                let value = cost(next)
                if value < last {
                    model = next
                    last = value
                    advanced = true
                    break
                }
                scale *= 0.5
            }
            if !advanced { break }
        }
        return model
    }

    public static func solve(_ project: TrackingProject, frames: ClosedRange<Int>,
                             objectInitial: Transform? = nil,
                             knownCamera: ((Int) throws -> Transform)? = nil) throws -> [TrackingPose] {
        try project.validate()
        guard frames.lowerBound >= 0, frames.upperBound <= 10_000_000,
              frames.upperBound - frames.lowerBound < 100_000 else { throw TrackingError("Choose a bounded tracking range.") }
        var pose = objectInitial ?? project.initialCamera
        guard pose.rotation.isNormalized, pose.scale == Point(repeating:1) else {
            throw TrackingError("Use a rigid body with applied scale for a tracking solve.")
        }
        var results = [TrackingPose]()
        for frame in frames {
            let samples = try observations(project,frame)
            let camera = try knownCamera?(frame) ?? project.initialCamera
            let initial: Model
            if objectInitial != nil {
                guard camera.rotation.isNormalized else { throw TrackingError("Invalid camera rotation.") }
                initial = Model(r:camera.rotation.conjugate * pose.rotation,
                                t:camera.rotation.conjugate.rotate(pose.translation-camera.translation))
            } else {
                initial = Model(r:pose.rotation.conjugate,t:pose.rotation.conjugate.rotate(-pose.translation))
            }
            let model = try fit(initial,project.camera,samples)
            if objectInitial != nil {
                pose = Transform(translation:camera.translation+camera.rotation.rotate(model.t),rotation:camera.rotation * model.r)
            } else {
                pose = Transform(translation:model.r.conjugate.rotate(-model.t),rotation:model.r.conjugate)
            }
            var sum = 0.0, count = 0
            var heldOut = [Double]()
            for entry in samples {
                let p = model.point(entry.point)
                guard p.z < -1e-8 else { throw TrackingError("A solved marker falls behind the camera at frame \(frame).") }
                let error = simd_distance(project.camera.distorted(Pixel(p.x,-p.y) / -p.z), entry.pixel)
                if entry.heldOut { heldOut.append(error) }
                else if error <= 3 { sum += error*error; count += 1 }
            }
            guard count >= 6, 2 * count >= samples.count - heldOut.count else {
                throw TrackingError("Frame \(frame) has only \(count) inliers within three pixels. Review markers, units and lens calibration.")
            }
            results.append(TrackingPose(frame:frame,transform:pose,inliers:count,
                                        rmsPixels:sqrt(sum/Double(count)),heldOutErrors:heldOut))
        }
        return results
    }
}

/// Camera-only reconstruction in the initial camera's world frame. The distance
/// between the first and last camera centers defines one arbitrary scene unit.
public struct UnsurveyedTrackingSolution: Sendable, Equatable {
    public let poses: [TrackingPose]
    /// Estimated fitting landmarks only. Never write these back as a survey.
    public let points: [UUID: SIMD3<Double>]
    /// Consensus and parallax below describe the original endpoints even
    /// when an interior pair was needed to reconstruct additional points.
    public let commonTracks: Int
    public let epipolarInliers: Int
    public let medianParallaxDegrees: Double
    /// Visible samples of reconstructed markers outside the three-pixel pose gate.
    public let rejectedSamples: Int
    /// Active fitting tracks without a usable two-view reconstruction.
    public let skippedTracks: Int
    /// Active validation tracks with no usable pair or no scorable interior sample.
    public let unscoredHeldOutTracks: Int

    // Keep the solver's filtered arrays by value, including skipped training
    // tracks. The poses already record the solved span and initial camera pose.
    fileprivate let trainingCamera: TrackingCamera
    fileprivate let trainingSamples: [UUID:[MarkerSample]]

    /// Equality compares reconstruction outputs. The private inputs are only
    /// used to check whether a diagnostic review still belongs to this solve.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.poses == rhs.poses && lhs.points == rhs.points &&
        lhs.commonTracks == rhs.commonTracks && lhs.epipolarInliers == rhs.epipolarInliers &&
        lhs.medianParallaxDegrees == rhs.medianParallaxDegrees && lhs.rejectedSamples == rhs.rejectedSamples &&
        lhs.skippedTracks == rhs.skippedTracks && lhs.unscoredHeldOutTracks == rhs.unscoredHeldOutTracks
    }
}

/// One-sided Jacobi SVD for the small 3- and 9-column systems below. Rotate
/// the columns of A and I together to recover the right singular vectors,
/// including the null direction of an 8 by 9 minimal sample. Forming AᵀA
/// first would square the condition number of the epipolar fit.
private struct TrackingSVD {
    let vectors: [Double]
    let order: [Int]
    let lengths: [Double]
    let offset: Int
    let columns: Int

    init?(_ rows: [Double], columns n: Int) {
        let energy = rows.reduce(0) { $0 + $1*$1 }
        guard energy.isFinite, energy > 0 else { return nil }
        var a = rows + [Double](repeating:0,count:n*n)
        for i in 0..<n { a[rows.count+i*n+i] = 1 }
        for sweep in 0..<32 {
            var changed = false
            for i in 0..<(n-1) {
                for j in (i+1)..<n {
                    var p = 0.0, q = 0.0, d = 0.0
                    for k in stride(from:0,to:rows.count,by:n) {
                        let x = a[k+i], y = a[k+j]
                        p += x*x
                        q += y*y
                        d += x*y
                    }
                    guard min(p,q) > energy*1e-28, abs(d) > 1e-13*sqrt(p*q) else { continue }
                    let tau = (q-p)/(2*d)
                    let t = (tau < 0 ? -1.0 : 1.0)/(abs(tau)+hypot(1,tau))
                    let c = 1/sqrt(1+t*t), s = c*t
                    for k in stride(from:0,to:a.count,by:n) {
                        let x = a[k+i], y = a[k+j]
                        a[k+i] = c*x - s*y
                        a[k+j] = s*x + c*y
                    }
                    changed = true
                }
            }
            if !changed { break }
            if sweep == 31 { return nil }
        }
        var norms = [Double](repeating:0,count:n)
        for i in rows.indices { norms[i%n] += a[i]*a[i] }
        let indices = (0..<n).sorted { norms[$0] > norms[$1] }
        guard norms[indices[n-2]] > energy*1e-20 else { return nil }
        order = indices
        lengths = indices.map { sqrt(norms[$0]) }
        vectors = a
        offset = rows.count
        columns = n
    }

    func right(_ index: Int, row: Int = 0) -> SIMD3<Double> {
        let k = offset + row*columns + order[index]
        return [vectors[k],vectors[k+columns],vectors[k+2*columns]]
    }
}

private enum TrackingSeed {
    typealias Point = SIMD3<Double>
    typealias Matrix = simd_double3x3

    struct Pair {
        let id: UUID
        let a: Point
        let b: Point
    }

    // All bearings use the native camera convention (+Y up, −Z forward).
    static func ray(_ lens: TrackingCamera, _ sample: MarkerSample) throws -> Point {
        let q = try lens.normalized(sample.pixel)
        return Point(q.x,-q.y,-1)
    }

    static func intersect(_ first: Point, _ last: Point, baseline: Point) -> (point: Point, angle: Double)? {
        let a = simd_normalize(first), b = simd_normalize(last)
        let d = simd_dot(a,b), denominator = 1-d*d
        guard denominator > 1e-8 else { return nil }
        let u = simd_dot(a,baseline), v = simd_dot(b,baseline)
        let za = (u-d*v)/denominator, zb = (d*u-v)/denominator
        guard min(za,zb) > 1e-8 else { return nil }
        let point = (a*za + baseline + b*zb)*0.5
        return (point,acos(d)*180 / .pi)
    }

    /// Complete both leading singular frames with a cross product so each
    /// is a proper rotation, regardless of the sign chosen by the SVD.
    private static func axes(_ m: Matrix) -> (u: Matrix, v: Matrix, values: Point)? {
        var rows = [Double]()
        for i in 0..<3 { rows += [m[0][i],m[1][i],m[2][i]] }
        guard let svd = TrackingSVD(rows,columns:3) else { return nil }
        let a = svd.right(0), b = svd.right(1)
        let x = simd_normalize(m*a), y = simd_normalize(m*b)
        let u = Matrix(columns:(x,y,simd_cross(x,y)))
        let v = Matrix(columns:(a,b,simd_cross(a,b)))
        return (u,v,[svd.lengths[0],svd.lengths[1],0])
    }

    private enum Model {
        case rotation, homography, epipolar

        func fit(_ pairs: [Pair]) -> Matrix? {
            if self == .rotation {
                var m = Matrix(diagonal:.zero)
                for pair in pairs {
                    let a = simd_normalize(pair.a), b = simd_normalize(pair.b)
                    m += Matrix(columns:(b*a.x,b*a.y,b*a.z))
                }
                guard let basis = axes(m) else { return nil }
                return basis.u * basis.v.transpose
            }
            var rows = [Double]()
            for pair in pairs {
                let a = pair.a, b = pair.b
                if self == .homography {
                    rows += [a.x,a.y,a.z,0,0,0,b.x*a.x,b.x*a.y,b.x*a.z]
                    rows += [0,0,0,a.x,a.y,a.z,b.y*a.x,b.y*a.y,b.y*a.z]
                } else {
                    for i in 0..<3 { rows += [b[i]*a.x,b[i]*a.y,b[i]*a.z] }
                }
            }
            guard let svd = TrackingSVD(rows,columns:9) else { return nil }
            let m = Matrix(rows:[svd.right(8),svd.right(8,row:3),svd.right(8,row:6)])
            if self == .homography { return abs(simd_determinant(m)) > 1e-12 ? m : nil }
            guard let basis = axes(m) else { return nil }
            return basis.u * Matrix(diagonal:basis.values) * basis.v.transpose
        }

        func limit(focal: Double) -> Double {
            (self == .epipolar ? 1.25 : 2.0) / focal
        }

        func residual(_ m: Matrix, _ pair: Pair) -> Double {
            let h = m*pair.a
            if self != .epipolar {
                guard abs(h.z) > 1e-12 else { return .infinity }
                return simd_distance(h / -h.z,pair.b)
            }
            // Sampson distance in undistorted normalized plate coordinates.
            let g = m.transpose*pair.b
            let denominator = h.x*h.x + h.y*h.y + g.x*g.x + g.y*g.y
            return denominator > 1e-20 ? abs(simd_dot(pair.b,h))/sqrt(denominator) : .infinity
        }
    }

    /// A fixed sequence of partial shuffles. Each draw selects distinct
    /// pairs, and the next draw continues with the same pool.
    private struct Sampler {
        private var state: UInt64 = 0xa3e4_3f17_7a6c_82b9
        private var pool: [Pair]

        init(_ pairs: [Pair]) { pool = pairs }

        mutating func draw(_ size: Int) -> ArraySlice<Pair> {
            for i in 0..<size {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                let j = i + Int((state >> 32) % UInt64(pool.count-i))
                pool.swapAt(i,j)
            }
            return pool.prefix(size)
        }
    }

    /// Bounded RANSAC. Neither Dictionary order nor held-out IDs enter it.
    private static func consensus(_ model: Model, _ pairs: [Pair], focal: Double,
                                  size: Int, trials: Int) throws -> (matrix: Matrix, support: [Pair])? {
        let limit = model.limit(focal:focal)
        var sampler = Sampler(pairs)
        var best = [Pair](), bestCost = Double.infinity
        func score(_ m: Matrix) -> (support: [Pair], cost: Double) {
            var support = [Pair](), cost = 0.0
            for pair in pairs {
                let e = model.residual(m,pair)
                if e <= limit { support.append(pair) }
                cost += min(e,limit)
            }
            return (support,cost)
        }
        for trial in 0..<trials {
            if trial.isMultiple(of:16) { try Task.checkCancellation() }
            guard let m = model.fit(Array(sampler.draw(size))) else { continue }
            let result = score(m)
            if result.support.count > best.count || (result.support.count == best.count && result.cost < bestCost) {
                best = result.support
                bestCost = result.cost
                if best.count == pairs.count { break }
            }
        }
        return try refine(model,pairs,support:best,size:size,limit:limit)
    }

    private static func refine(_ model: Model, _ pairs: [Pair], support: [Pair], size: Int,
                               limit: Double) throws -> (matrix: Matrix, support: [Pair])? {
        guard support.count >= size else { return nil }
        var current = support
        for pass in 1...3 {
            try Task.checkCancellation()
            guard let fit = model.fit(current) else { return nil }
            let revised = pairs.filter { model.residual(fit,$0) <= limit }
            guard revised.count >= size else { return nil }
            if pass == 3 || revised.elementsEqual(current,by:{ $0.id == $1.id }) { return (fit,revised) }
            current = revised
        }
        return nil
    }

    /// Keep the original sampled refusal. When that misses, screen more
    /// than the winning hypothesis in a fixed geometric order. At 16…19
    /// pairs check every quartet (at most 3,876), otherwise draw just 160.
    private static func hasDominantPlane(_ input: [Pair], focal: Double) throws -> Bool {
        let n = input.count, required = (3*n+3)/4, trials = 160
        if let plane = try consensus(.homography,input,focal:focal,size:4,trials:trials),
           plane.support.count >= required { return true }

        let pairs = input.sorted { ($0.a.x,$0.a.y,$0.b.x,$0.b.y) < ($1.a.x,$1.a.y,$1.b.x,$1.b.y) }
        let limit = Model.homography.limit(focal:focal)
        // A sampled seed can gain two matches on refit (e.g. 13 to 15).
        // Keep the exhaustive search's original one-match margin. Only
        // a refitted plane with the full required support can veto a solve.
        let exhaustive = n <= 19
        let maxMisses = n - required + (exhaustive ? 1 : 2)
        var candidates = Set<[Int]>()
        var misses = [Int]()
        func screen(_ h: Matrix) {
            misses.removeAll(keepingCapacity:true)
            for i in pairs.indices {
                if Model.homography.residual(h,pairs[i]) <= limit { continue }
                guard misses.count < maxMisses else { return }
                misses.append(i)
            }
            candidates.insert(misses)
        }

        func check(_ first: Pair, _ second: Pair, _ third: Pair, fourths: ArraySlice<Pair>) {
            // The first three rays form a projective basis in each
            // view. The fourth fixes the relative column scales.
            let a = Matrix(columns:(first.a,second.a,third.a))
            let b = Matrix(columns:(first.b,second.b,third.b))
            guard abs(simd_determinant(a)) > 1e-12, abs(simd_determinant(b)) > 1e-12 else { return }
            let left = a.inverse, right = b.inverse
            for fourth in fourths {
                let u = left*fourth.a, v = right*fourth.b
                guard simd_reduce_min(simd_abs(u)) > 1e-12, simd_reduce_min(simd_abs(v)) > 1e-12 else { continue }
                screen(b * Matrix(diagonal:v/u) * left)
            }
        }

        if exhaustive {
            for i in 0..<(n-3) {
                for j in (i+1)..<(n-2) {
                    for k in (j+1)..<(n-1) {
                        try Task.checkCancellation()
                        check(pairs[i],pairs[j],pairs[k],fourths:pairs[(k+1)...])
                    }
                }
            }
        } else {
            var sampler = Sampler(pairs)
            for trial in 0..<trials {
                if trial.isMultiple(of:16) { try Task.checkCancellation() }
                let sample = sampler.draw(4)
                check(sample[0],sample[1],sample[2],fourths:sample[3...])
            }
        }
        // Fewest misses first. At equal counts prefer the set containing
        // the highest differing inlier, as in the original support mask.
        try Task.checkCancellation()
        let ranked = candidates.sorted {
            if $0.count != $1.count { return $0.count < $1.count }
            return $0.reversed().lexicographicallyPrecedes($1.reversed())
        }
        for excluded in ranked.prefix(16) {
            let outliers = Set(excluded)
            let support = pairs.indices.compactMap { outliers.contains($0) ? nil : pairs[$0] }
            if let plane = try refine(.homography,pairs,support:support,size:4,limit:limit),
               plane.support.count >= required { return true }
        }
        return false
    }

    struct Reconstruction {
        let points: [UUID: Point]
        let inliers: Int
        let medianAngle: Double
    }

    // Only after a valid outer seed runs out of observations. Keep every
    // original pair. Prefer more tracks, then a wider span, then earlier start.
    // At most 256 tracks, 120 frames and 15 x 15 candidate pairs.
    static func widerSupport(_ tracks: [TrackingMarker], frames: ClosedRange<Int>) throws -> ClosedRange<Int>? {
        typealias Mask = SIMD4<UInt64>
        func count(_ bits: Mask) -> Int {
            bits.x.nonzeroBitCount + bits.y.nonzeroBitCount + bits.z.nonzeroBitCount + bits.w.nonzeroBitCount
        }
        let end = frames.count-1, margin = end/8
        guard margin > 0 else { return nil }
        var visible = [Mask](repeating:.zero,count:frames.count)
        for (i,track) in tracks.enumerated() {
            try Task.checkCancellation()
            for sample in track.samples {
                visible[sample.frame-frames.lowerBound][i/64] |= UInt64(1) << (i%64)
            }
        }
        let original = visible[0] & visible[end]
        var best = (count(original),end), pair: ClosedRange<Int>?
        for a in 0...margin {
            try Task.checkCancellation()
            for b in (end-margin)...end {
                let shared = visible[a] & visible[b]
                let rank = (count(shared),b-a)
                guard rank > best, shared & original == original,
                      visible.allSatisfy({ count(shared & $0) >= 12 }) else { continue }
                best = rank
                pair = (frames.lowerBound+a)...(frames.lowerBound+b)
            }
        }
        return pair
    }

    static func reconstruct(_ pairs: [Pair], focal: Double) throws -> Reconstruction {
        guard pairs.count >= 16 else {
            throw TrackingError("Use at least 16 unsurveyed markers visible in both endpoint frames.")
        }
        if let rotation = try consensus(.rotation,pairs,focal:focal,size:3,trials:96),
           rotation.support.count*4 >= pairs.count*3 {
            throw TrackingError("Rotation or too little parallax. Choose endpoints with more camera translation.")
        }
        if try hasDominantPlane(pairs,focal:focal) {
            throw TrackingError("A single plane explains the tracks. Include landmarks at different depths.")
        }
        guard let fit = try consensus(.epipolar,pairs,focal:focal,size:8,trials:768),
              fit.support.count >= 16, fit.support.count*5 >= pairs.count*3,
              let basis = axes(fit.matrix), basis.values.y >= 0.8*basis.values.x else {
            throw TrackingError("Weak two-view geometry. Check the fixed lens and spread reliable markers across both frames.")
        }
        // The four calibrated decompositions differ by a quarter-turn choice
        // and translation sign. Only one can put the scene in front of both views.
        let w = Matrix(columns:([0,1,0],[-1,0,0],[0,0,1]))
        var points = [UUID:Point](), angles = [Double]()
        for turn in [w,w.transpose] {
            let toWorld = basis.v * turn * basis.u.transpose
            for sign in [-1.0,1.0] {
                let center = (toWorld * basis.u.columns.2) * sign
                var candidate = [UUID:Point](), parallax = [Double]()
                for pair in fit.support {
                    guard let hit = intersect(pair.a,toWorld*pair.b,baseline:center),
                          hit.angle >= 0.5, hit.point.z < -1e-8,
                          (toWorld.transpose*(hit.point-center)).z < -1e-8 else { continue }
                    candidate[pair.id] = hit.point
                    parallax.append(hit.angle)
                }
                if candidate.count > points.count {
                    points = candidate
                    angles = parallax
                }
            }
        }
        guard points.count >= 16, points.count*5 >= fit.support.count*4 else {
            throw TrackingError("Too few reliable points in front of both cameras. Check the tracks and parallax.")
        }
        let median = angles.sorted()[angles.count/2]
        guard median >= 1.5 else {
            throw TrackingError("Insufficient parallax. Choose frames with at least 1.5 degrees of median triangulation angle.")
        }
        return Reconstruction(points:points,inliers:fit.support.count,medianAngle:median)
    }
}

public extension TrackingSolver {
    /// Reconstruct a short, static scene with fixed intrinsics and modest motion.
    /// The endpoints must see the same nonplanar landmarks with enough parallax.
    /// Select 2…120 frames, up to 256 active tracks and 30,000 samples.
    /// At least 16 common fitting tracks must seed the solution and at least
    /// 12 reconstructed markers must support each frame. If a valid endpoint
    /// seed lacks coverage, try one wider set of tracks near the ends.
    /// The first camera equals project.initialCamera. Score held-out tracks
    /// only on interior frames after triangulation at the original endpoints.
    static func solveUnsurveyed(_ project: TrackingProject, frames: ClosedRange<Int>) throws -> UnsurveyedTrackingSolution {
        try Task.checkCancellation()
        try project.validate()
        let first = frames.lowerBound, last = frames.upperBound
        guard first >= 0, last <= 10_000_000, first < last, last-first < 120 else {
            throw TrackingError("Choose between 2 and 120 consecutive frames for unsurveyed tracking.")
        }
        let lens = project.camera
        var training = [TrackingMarker](), held = [TrackingMarker]()
        var pairs = [TrackingSeed.Pair]()
        var sampleCount = 0
        for marker in project.markers where marker.enabled {
            try Task.checkCancellation()
            let samples = marker.samples.filter { frames.contains($0.frame) && $0.confidence > 0 }
            if samples.isEmpty { continue }
            sampleCount += samples.count
            guard training.count + held.count < 256, sampleCount <= 30_000 else {
                throw TrackingError("Limit the selection to 256 active tracks and 30,000 samples.")
            }
            var selected = marker
            selected.samples = samples
            if marker.heldOut {
                held.append(selected)
                continue
            }
            guard marker.position == nil else {
                throw TrackingError("Use the surveyed solver for known positions or choose only unsurveyed fitting tracks.")
            }
            training.append(selected)
            if let a = selected.sample(at:first), let b = selected.sample(at:last) {
                pairs.append(try .init(id:marker.id,a:TrackingSeed.ray(lens,a),b:TrackingSeed.ray(lens,b)))
            }
        }
        let seed = try TrackingSeed.reconstruct(pairs,focal:lens.focal)
        func requireSupport(_ count: Int, frame: Int) throws {
            guard count >= 12 else {
                throw TrackingError("Frame \(frame) has \(count) reliable reconstructed markers. Repair tracks to provide at least 12.")
            }
        }
        // Only a coverage gap after an intact original reconstruction can
        // use one alternative. Never retry weak geometry or a failed fit.
        var positions = seed.points
        func coverage() -> [Int] {
            var counts = [Int](repeating:0,count:frames.count)
            for marker in training where positions[marker.id] != nil {
                for sample in marker.samples { counts[sample.frame-first] += 1 }
            }
            return counts
        }
        var counts = coverage()
        if counts.contains(where:{ $0 < 12 }), seed.points.count == pairs.count, training.count > pairs.count,
           let span = try TrackingSeed.widerSupport(training,frames:frames) {
            var extra = [TrackingSeed.Pair]()
            for track in training {
                try Task.checkCancellation()
                guard let a = track.sample(at:span.lowerBound), let b = track.sample(at:span.upperBound) else { continue }
                extra.append(try .init(id:track.id,a:TrackingSeed.ray(lens,a),b:TrackingSeed.ray(lens,b)))
            }
            let inner = try TrackingSeed.reconstruct(extra,focal:lens.focal)
            if pairs.allSatisfy({ inner.points[$0.id] != nil }) {
                positions = inner.points
                counts = coverage()
            }
        }
        for frame in frames { try requireSupport(counts[frame-first],frame:frame) }
        // Keep estimated coordinates local to this fit. The original project
        // remains the source of the authored tracks for TrackingSolver.command.
        let landmarks = training.compactMap { marker -> TrackingMarker? in
            guard let point = positions[marker.id] else { return nil }
            var local = marker
            local.position = point
            return local
        }
        let local = TrackingProject(camera:lens,rate:project.rate,markers:landmarks)
        let fit = try solve(local,frames:frames)
        for pose in fit { try requireSupport(pose.inliers,frame:pose.frame) }
        if positions.count > pairs.count {
            // Partial tracks must not outvote the original camera evidence.
            // Keep all original matches at both ends, plus a majority and at
            // least six of the spanning tracks on every interior pose.
            for pose in fit {
                try Task.checkCancellation()
                var original = 0, trusted = 0
                var inliers = [SIMD2<Double>]()
                for track in landmarks {
                    guard let sample = track.sample(at:pose.frame) else { continue }
                    let spans = seed.points[track.id] != nil
                    if spans { original += 1 }
                    guard let point = track.position, let p = try? lens.project(point,pose:pose.transform),
                          simd_distance(SIMD2(p.x,p.y),sample.pixel) <= 3 else { continue }
                    if spans { trusted += 1 }
                    inliers.append(sample.pixel)
                }
                // A repeated or subpixel-shifted copy cannot supply the twelfth point.
                var distinct = [SIMD2<Double>]()
                for p in inliers.sorted(by:{ ($0.x,$0.y) < ($1.x,$1.y) }) {
                    if distinct.allSatisfy({ simd_distance_squared(p,$0) > 9 }) { distinct.append(p) }
                    if distinct.count == 12 { break }
                }
                let endpoint = pose.frame == first || pose.frame == last
                guard distinct.count >= 12, trusted >= 6, 2*trusted > original,
                      !endpoint || trusted == original, pose.rmsPixels < 1 else {
                    throw TrackingError("The additional tracks do not reliably support frame \(pose.frame). Check the original markers.")
                }
            }
        }
        // Pose fitting can move both seed cameras. Fix the similarity gauge
        // once, transforming the points and camera centers together.
        let origin = fit[0].transform, anchor = project.initialCamera
        let distance = simd_distance(origin.translation,fit[fit.count-1].transform.translation)
        guard distance.isFinite, distance > 1e-6 else {
            throw TrackingError("The fitted baseline collapsed. Choose endpoints with greater translation.")
        }
        let rotation = anchor.rotation * origin.rotation.conjugate
        func world(_ point: SIMD3<Double>) -> SIMD3<Double> {
            anchor.translation + rotation.rotate((point-origin.translation)/distance)
        }
        let transforms = fit.map { pose in
            pose.frame == first ? anchor : Transform(translation:world(pose.transform.translation),
                                                      rotation:rotation * pose.transform.rotation)
        }
        let end = transforms[transforms.count-1]
        let baseline = end.translation - anchor.translation
        var errors = [[Double]](repeating:[],count:fit.count)
        var unscored = held.count
        for marker in held {
            try Task.checkCancellation()
            guard let a = marker.sample(at:first), let b = marker.sample(at:last),
                  let rayA = try? TrackingSeed.ray(lens,a), let rayB = try? TrackingSeed.ray(lens,b),
                  let hit = TrackingSeed.intersect(anchor.rotation.rotate(rayA),end.rotation.rotate(rayB),baseline:baseline),
                  hit.angle >= 0.5 else { continue }
            var scored = false
            for sample in marker.samples where sample.frame > first && sample.frame < last {
                let i = sample.frame-first
                guard let p = try? lens.project(anchor.translation+hit.point,pose:transforms[i]) else { continue }
                errors[i].append(simd_distance(SIMD2(p.x,p.y),sample.pixel))
                scored = true
            }
            if scored { unscored -= 1 }
        }
        let poses = fit.enumerated().map { i, pose in
            TrackingPose(frame:pose.frame,transform:transforms[i],inliers:pose.inliers,
                         rmsPixels:pose.rmsPixels,heldOutErrors:errors[i])
        }
        let samples = landmarks.reduce(0) { $0 + $1.samples.count }
        return UnsurveyedTrackingSolution(poses:poses,points:positions.mapValues(world),
            commonTracks:pairs.count,epipolarInliers:seed.inliers,medianParallaxDegrees:seed.medianAngle,
            rejectedSamples:samples-fit.reduce(0) { $0+$1.inliers },skippedTracks:training.count-landmarks.count,
            unscoredHeldOutTracks:unscored,trainingCamera:lens,
            trainingSamples:Dictionary(uniqueKeysWithValues:training.lazy.map { ($0.id,$0.samples) }))
    }
}

/// Evidence for reviewing one unsurveyed training track. The fitted camera path
/// may itself depend on this marker. These are not independent validation errors.
public struct UnsurveyedTrackDiagnostic: Sendable, Equatable {
    public enum Assessment: Sendable, Equatable {
        case suspectEndpoint(frame: Int)
        case bothEndpointsDisagree
        case endpointsAgree
        case insufficientInterior
        case weakGeometry
        case noConsensus
    }

    public let markerID: UUID
    public let assessment: Assessment
    /// Positive-confidence samples in the solved range, including both endpoints.
    public let sampleCount: Int
    /// Support within three pixels for the returned point. Nil if already excluded.
    public let fittedInliers: Int?
    /// Median over all visible samples of the returned point, when projectable.
    public let fittedMedianPixels: Double?
    /// The marker was among the reconstructed landmarks used for camera fitting.
    public var contributed: Bool { fittedInliers != nil }
    /// Support for a point estimated using only interior observations.
    public var interiorSampleCount: Int { sampleCount - 2 }
    public let interiorInliers: Int?
    /// Median over the interior observations when both endpoints can be checked.
    public let interiorMedianPixels: Double?
    /// Prediction errors at the first and last frames, respectively. Nil when
    /// the interior observations cannot justify comparing the endpoints.
    public let endpointResidualsPixels: SIMD2<Double>?
}

public extension TrackingSolver {
    /// Check the caller's current frame selection before reviewing the solve.
    static func unsurveyedTrackDiagnostics(_ project: TrackingProject, solution: UnsurveyedTrackingSolution,
                                           frames: ClosedRange<Int>) throws -> [UnsurveyedTrackDiagnostic] {
        try Task.checkCancellation()
        guard solution.poses.first?.frame == frames.lowerBound, solution.poses.last?.frame == frames.upperBound else {
            throw TrackingError("The frame range changed. Restore the solved range or solve again.")
        }
        return try unsurveyedTrackDiagnostics(project,solution:solution)
    }

    /// Inspect a successful solve over its original span. No camera refit or
    /// change of selection. Report reconstructed tracks supported in fewer than
    /// half their samples, and already excluded pairs with endpoint disagreement.
    /// A unique suggestion requires at least six visible interior samples, a
    /// strict majority within three pixels and just one endpoint outside that gate.
    /// The camera and visible training samples must match the solve. Marker
    /// order, names and held-out measurements do not affect this review.
    static func unsurveyedTrackDiagnostics(_ project: TrackingProject, solution: UnsurveyedTrackingSolution) throws
        -> [UnsurveyedTrackDiagnostic] {
        try Task.checkCancellation()
        try project.validate()
        let poses = solution.poses
        let mismatch = TrackingError("The training tracks or camera changed. Restore the original inputs or solve again.")
        guard solution.trainingCamera == project.camera,
              let first = poses.first, let last = poses.last, first.transform == project.initialCamera,
              (2...120).contains(poses.count), first.frame >= 0, first.frame < last.frame, last.frame <= 10_000_000,
              poses.enumerated().allSatisfy({ $0.element.frame == first.frame + $0.offset }) else { throw mismatch }
        let frames = first.frame...last.frame
        let audit = UnsurveyedTrackAudit(lens:project.camera,poses:poses,start:first.frame)
        var diagnostics = [UnsurveyedTrackDiagnostic]()
        var active = 0, common = 0, reconstructed = 0, total = 0, fittedSamples = 0
        for marker in project.markers where marker.enabled && !marker.heldOut {
            try Task.checkCancellation()
            let samples = marker.samples.filter { frames.contains($0.frame) && $0.confidence > 0 }
            if samples.isEmpty { continue }
            active += 1
            total += samples.count
            // Check even tracks with a missing endpoint or no reconstructed point.
            guard marker.position == nil, active <= 256, total <= 30_000,
                  let original = solution.trainingSamples[marker.id], original == samples else { throw mismatch }
            let point = solution.points[marker.id]
            if point != nil {
                reconstructed += 1
                fittedSamples += samples.count
            }
            // Count every fitted sample, but only audit actual endpoint pairs.
            guard samples.first?.frame == first.frame, samples.last?.frame == last.frame else { continue }
            common += 1
            if let review = audit.inspect(marker.id,samples,point:point) { diagnostics.append(review) }
        }
        guard common == solution.commonTracks, reconstructed == solution.points.count,
              active == solution.trainingSamples.count,
              fittedSamples == poses.reduce(solution.rejectedSamples,{ $0 + $1.inliers }) else { throw mismatch }
        try Task.checkCancellation()
        return diagnostics.sorted { $0.markerID.uuidString < $1.markerID.uuidString }
    }
}

private struct UnsurveyedTrackAudit {
    typealias Point = SIMD3<Double>
    typealias Diagnostic = UnsurveyedTrackDiagnostic
    let lens: TrackingCamera
    let poses: [TrackingPose]
    let start: Int

    private func error(_ point: Point, _ sample: MarkerSample) -> Double {
        let pose = poses[sample.frame-start].transform
        guard let pixel = try? lens.project(point,pose:pose) else { return .infinity }
        return simd_distance(SIMD2(pixel.x,pixel.y),sample.pixel)
    }

    private struct Score {
        let errors: [Double]
        let inliers: Int
        let median: Double

        init(_ errors: [Double]) {
            self.errors = errors
            inliers = errors.count { $0 <= 3 }
            let sorted = errors.sorted()
            median = (sorted[(sorted.count-1)/2] + sorted[sorted.count/2])*0.5
        }

        func beats(_ other: Score) -> Bool {
            inliers == other.inliers ? median < other.median : inliers > other.inliers
        }
    }

    func inspect(_ id: UUID, _ samples: [MarkerSample], point: Point?) -> Diagnostic? {
        let fit = point.map { p in Score(samples.map { error(p,$0) }) }
        let projectable = fit?.errors.allSatisfy(\.isFinite) ?? true
        if let fit, fit.inliers*2 >= samples.count { return nil }
        func report(_ assessment: Diagnostic.Assessment, _ interior: Score? = nil,
                    _ ends: SIMD2<Double>? = nil) -> Diagnostic? {
            // Absence from the reconstruction alone is not evidence of a bad match.
            if fit == nil && ends == nil { return nil }
            return Diagnostic(markerID:id,assessment:assessment,sampleCount:samples.count,
                fittedInliers:fit?.inliers,fittedMedianPixels:projectable ? fit?.median : nil,
                interiorInliers:interior?.inliers,
                interiorMedianPixels:ends == nil ? nil : interior?.median,endpointResidualsPixels:ends)
        }

        guard projectable else { return report(.weakGeometry) }
        let interior = samples.dropFirst().dropLast()
        guard interior.count >= 6 else { return report(.insufficientInterior) }
        var rays = [(center:Point, direction:Point)]()
        for sample in interior {
            let pose = poses[sample.frame-start].transform
            guard let ray = try? TrackingSeed.ray(lens,sample) else { return report(.weakGeometry) }
            rays.append((pose.translation,simd_normalize(pose.rotation.rotate(ray))))
        }
        func score(_ p: Point) -> Score { Score(interior.map { error(p,$0) }) }
        // Symmetric pairs over visible interior observations, even with occlusions.
        var best: (point: Point, score: Score)?
        for i in 0..<min(8,rays.count/2) {
            let a = rays[i], b = rays[rays.count-1-i]
            guard let hit = TrackingSeed.intersect(a.direction,b.direction,baseline:b.center-a.center),
                  hit.angle >= 0.5 else { continue }
            let p = a.center + hit.point, candidate = score(p)
            if let best, !candidate.beats(best.score) { continue }
            best = (p,candidate)
        }
        guard var best else { return report(.weakGeometry) }
        guard best.score.inliers*2 > interior.count else { return report(.noConsensus,best.score) }

        // Closest point to the supporting rays with the cameras fixed. Work
        // relative to a nearby center to avoid loss of precision at large anchors.
        let origin = rays[0].center
        for _ in 0..<2 {
            var normal = simd_double3x3(diagonal:.zero), rhs = Point.zero
            for (ray,residual) in zip(rays,best.score.errors) where residual <= 3 {
                let v = ray.direction
                let h = matrix_identity_double3x3 - simd_double3x3(columns:(v*v.x,v*v.y,v*v.z))
                normal += h
                rhs += h * (ray.center-origin)
            }
            // Eigenvalues of the mean projector lie in [0,1]. Its determinant
            // bounds the smallest one from below.
            let mean = normal * (1 / Double(best.score.inliers))
            guard simd_determinant(mean) > 1e-10 else { return report(.weakGeometry,best.score) }
            let p = origin + normal.inverse * rhs, candidate = score(p)
            guard candidate.beats(best.score) else { break }
            best = (p,candidate)
        }
        let last = samples[samples.count-1]
        let ends = SIMD2(error(best.point,samples[0]),error(best.point,last))
        guard ends.x.isFinite, ends.y.isFinite else { return report(.weakGeometry,best.score) }
        switch (ends.x > 3,ends.y > 3) {
        case (true,false): return report(.suspectEndpoint(frame:start),best.score,ends)
        case (false,true): return report(.suspectEndpoint(frame:last.frame),best.score,ends)
        case (true,true): return report(.bothEndpointsDisagree,best.score,ends)
        case (false,false): return fit == nil ? nil : report(.endpointsAgree,best.score,ends)
        }
    }
}
