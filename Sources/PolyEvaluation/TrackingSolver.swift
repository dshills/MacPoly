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
