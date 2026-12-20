import Foundation
import PolyCore
import PolyEvaluation
import simd

/// Match the primary ray and ViewLayer.Depth.Z convention in the path tracer.
/// Tracking plates can instead supply calibrated project and unproject closures.
public struct DrawingCamera: Sendable {
    let camera: EvaluatedCamera
    let size: SIMD2<Double>

    public init(_ camera: EvaluatedCamera, width: Int, height: Int) {
        self.camera = camera
        size = .init(Double(width),Double(height))
    }

    public func project(_ point: SIMD3<Double>) throws -> SIMD3<Double> {
        let p = camera.viewProjMatrix * SIMD4<Double>(point,1)
        let z = simd_dot(point - camera.position,camera.forward)
        guard p.w > 1e-12, z >= camera.near, z <= camera.far else {
            throw DrawingError("A world stroke is outside the camera clipping range.")
        }
        let pixel = SIMD2<Double>(p.x,-p.y) / p.w * 0.5 + SIMD2<Double>(repeating: 0.5)
        let distance = camera.orthoWidth == nil ? simd_distance(camera.position,point) : z - camera.near
        return SIMD3(pixel * size, max(1e-12,distance))
    }

    public func unproject(_ sample: SIMD3<Double>) throws -> SIMD3<Double> {
        let x = sample.x * 2 / size.x - 1, y = 1 - sample.y * 2 / size.y
        let p = camera.viewProjMatrix.inverse * SIMD4<Double>(x,y,0,1)
        guard abs(p.w) > 1e-12 && sample.z > 0 else { throw DrawingError("Invalid camera or placement depth.") }
        let near = SIMD3<Double>(p.x,p.y,p.z) / p.w
        if camera.orthoWidth != nil { return near + camera.forward * sample.z }
        return camera.position + simd_normalize(near - camera.position) * sample.z
    }
}
