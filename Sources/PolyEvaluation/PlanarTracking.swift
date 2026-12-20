import Foundation
import PolyCore
import simd

/// Reference-to-current pullback for stabilization and forward motion for
/// masks. Solve in normalized, undistorted image coordinates.
public struct TrackingWarp: Sendable {
    public let lens: TrackingCamera
    public let matrix: simd_double3x3
    public let rmsPixels: Double

    public init(project: TrackingProject, reference: Int, frame: Int, markerIDs: [UUID]? = nil) throws {
        let selected = markerIDs.map(Set.init)
        let camera = project.camera
        try camera.validate()
        var pairs = [(SIMD2<Double>,SIMD2<Double>,Double)]()
        for marker in project.markers where marker.enabled && !marker.heldOut && (selected?.contains(marker.id) ?? true) {
            guard let a = marker.sample(at:reference), let b = marker.sample(at:frame),
                  min(a.confidence,b.confidence) > 0 else { continue }
            pairs.append((try camera.normalized(a.pixel),try camera.normalized(b.pixel),min(a.confidence,b.confidence)))
        }
        guard !pairs.isEmpty, selected == nil || selected?.count == pairs.count else {
            throw TrackingError("Missing tracked landmarks at frame \(frame). Repair the track or choose a different reference.")
        }
        let transform: simd_double3x3
        if pairs.count == 1 {
            let delta = pairs[0].1 - pairs[0].0
            transform = simd_double3x3(columns: ([1,0,0],[0,1,0],[delta.x,delta.y,1]))
        } else if pairs.count == 2 {
            let source = pairs[1].0 - pairs[0].0, target = pairs[1].1 - pairs[0].1
            let length = simd_length_squared(source)
            guard length > 1e-14 else { throw TrackingError("Coincident markers do not define a rotation.") }
            let a = simd_dot(source,target)/length, b = (source.x*target.y - source.y*target.x)/length
            let p = pairs[0].0
            let delta = pairs[0].1 - SIMD2(a*p.x-b*p.y,b*p.x+a*p.y)
            transform = simd_double3x3(columns: ([a,b,0],[-b,a,0],[delta.x,delta.y,1]))
        } else {
            let planar = pairs.count >= 4
            var system = TrackingNormal(planar ? 8 : 6)
            for (p,q,w) in pairs {
                let x = [p.x,p.y,1,0,0,0] + (planar ? [-q.x*p.x,-q.x*p.y] : [])
                let y = [0,0,0,p.x,p.y,1] + (planar ? [-q.y*p.x,-q.y*p.y] : [])
                system.add(x,q.x,weight:w)
                system.add(y,q.y,weight:w)
            }
            let h = try system.solve()
            transform = simd_double3x3(columns: ([h[0],h[3],planar ? h[6] : 0],
                [h[1],h[4],planar ? h[7] : 0],[h[2],h[5],1]))
        }
        guard abs(simd_determinant(transform)) > 1e-12 else { throw TrackingError("Singular planar tracking transform.") }
        var error = 0.0
        for (source,target,_) in pairs {
            let h = transform * SIMD3(source,1)
            error += simd_distance_squared(camera.distorted(SIMD2(h.x,h.y)/h.z),camera.distorted(target))
        }
        guard error.isFinite else { throw TrackingError("Invalid planar residual.") }
        self.matrix = transform
        self.lens = camera
        self.rmsPixels = sqrt(error/Double(pairs.count))
    }

    public func map(_ pixel: SIMD2<Double>, inverse: Bool = false) throws -> SIMD2<Double> {
        let q = try lens.normalized(pixel)
        let h = (inverse ? simd_inverse(matrix) : matrix) * SIMD3(q,1)
        guard abs(h.z) > 1e-10 else { throw TrackingError("The planar warp crosses the horizon.") }
        let result = lens.distorted(SIMD2(h.x,h.y)/h.z)
        guard simd_length_squared(result).isFinite else { throw TrackingError("Invalid image warp.") }
        return result
    }
}

public extension TrackingMask {
    func evaluated(in project: TrackingProject, frame: Int) throws -> MaskShape {
        guard !shapes.isEmpty else { throw TrackingError("Mask has no keyframes.") }
        let a = shapes.last(where:{ $0.frame <= frame }) ?? shapes[0]
        let b = shapes.first(where:{ $0.frame >= frame }) ?? a
        guard a.vertices.count == b.vertices.count else { throw TrackingError("Mask vertex counts differ.") }
        let t = a.frame == b.frame ? 0 : (Double(frame) - Double(a.frame))/(Double(b.frame) - Double(a.frame))
        let warp = markerIDs.isEmpty ? nil : try TrackingWarp(project:project,reference:reference,frame:frame,markerIDs:markerIDs)
        let vertices = try zip(a.vertices,b.vertices).map { start,end in
            let p = start + (end-start)*t
            return try warp?.map(p) ?? p
        }
        return MaskShape(frame:frame,vertices:vertices,feather:a.feather+(b.feather-a.feather)*t,
                         opacity:a.opacity+(b.opacity-a.opacity)*t)
    }
}
