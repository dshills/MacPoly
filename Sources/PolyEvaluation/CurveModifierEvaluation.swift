import CryptoKit
import Foundation
import PolyCore
import simd

extension ModifierStackEvaluator {
    /// Everything about a curve that changes the path followed. The mesh of a
    /// filled curve carries no tilt, so its hash alone would miss an edit.
    static func curveSignature(_ curve: CurveSource?) -> String {
        guard let curve else { return "no curve" }
        var hash = SHA256()
        func feed(_ values: [Double]) {
            for value in values { withUnsafeBytes(of: (value == 0 ? 0 : value).bitPattern.littleEndian) { hash.update(bufferPointer: $0) } }
        }
        func feed(_ value: SIMD3<Double>?) { feed(value.map { [1, $0.x, $0.y, $0.z] } ?? [0]) }
        hash.update(data: Data("\(curve.basis.rawValue)/\(curve.knots.rawValue)".utf8))
        feed([curve.cyclic ? 1 : 0, Double(curve.degree), curve.trimStart, curve.trimEnd, curve.fill ? 1 : 0,
              Double(curve.resolution), Double(curve.profileSides), curve.bevelRadius, curve.taperStart, curve.taperEnd])
        for point in curve.points {
            feed(point.position)
            feed(point.incoming)
            feed(point.outgoing)
            feed([point.weight, point.radius, point.tilt])
        }
        return hash.finalize().hexText
    }

    static func evaluateCurve(
        _ operation: SurfaceModifier, mesh: MeshHandle, context: ModifierSceneContext?, maxTriangles: UInt64,
        resourceBroker: ResourceBroker, priority: ResourcePriority, documentID: DocumentID?
    ) throws -> MeshHandle {
        guard let target = operation.target else {
            throw PolyCoreError.invalidOperation("Choose a curve to follow.")
        }
        guard let context, let info = context.targets[target] else {
            throw PolyCoreError.invalidOperation("The curve was deleted, or it is this object itself. Choose another curve.")
        }
        guard let curve = info.curve else {
            throw PolyCoreError.invalidOperation("The chosen object is not an editable curve. Choose a curve that was not converted to a mesh.")
        }
        let path = try CurvePath(curve, transform: context.hostWorldMatrix.inverse * info.worldMatrix)
        func reserve(_ bytes: Int) throws -> ResourceLease {
            try resourceBroker.acquire(ResourceRequest(cpuScratchBytes: bytes), priority: priority, documentID: documentID)
        }
        switch operation {
        case .curve(let settings):
            let lease = try reserve(4 * mesh.estimatedMemoryBytes)
            defer { lease.release() }
            return try mesh.bending(along: path, settings: settings)
        case .curveArray(let settings):
            let layout = try mesh.curveArrayLayout(on: path, settings: settings)
            let cost = mesh.preflightArray(count: UInt32(layout.count), maxTriangles: maxTriangles)
            guard cost.isAcceptable else {
                let advice = settings.spacing == .count ? "Lower the count" : "Space the copies further apart"
                throw PolyCoreError.geometryFailure(status: .limitExceeded, message:
                    "\(layout.count) copies make \(cost.estimatedTriangles) triangles, over the limit of \(maxTriangles). \(advice) or simplify the object.",
                    diagnostics: [])
            }
            // The kernel's estimate covers its own work. Two matrices per copy are built here first.
            let lease = try reserve(Int(clamping: cost.estimatedBytes) + 2 * mesh.estimatedMemoryBytes + 256 * layout.count)
            defer { lease.release() }
            return try mesh.repeating(along: path, settings: settings, layout: layout, maxTriangles: maxTriangles)
        default:
            throw PolyCoreError.invalidOperation("This operation does not follow a curve.")
        }
    }
}
