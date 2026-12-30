import Foundation
import PolyCore
import PolyMetal

/// Publish distributed results through the same generation transaction as local shot delivery.
/// The callback looks up an accepted result by the digest of the supplied scene. It never
/// receives output paths. Lease, receipt and transfer digest checks belong to the coordinator.
public struct DistributedDelivery {
    let identity: String
    private let lookup: (DistributedPackage) throws -> Data
    private let display = SceneFilmSource()

    public static func run(_ plan: DeliveryPlan, root: URL, rendererIdentity: String, resume: Bool = false,
                           cancellation: RenderCancellationToken = .init(),
                           progress: (_ task: DeliveryTaskID, _ done: Int, _ total: Int, _ reused: Bool) -> Void = { _,_,_,_ in },
                           boundary: (DeliveryBoundary) throws -> Void = { _ in },
                           film: (DistributedPackage) throws -> Data) throws -> DeliveryResult {
        try plan.validate()
        guard (1...1024).contains(rendererIdentity.utf8.count),
              rendererIdentity.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw DeliveryError("Specify the exact renderer profile and build for this generation.")
        }
        let identity = "distributed/surface-1/linear-rgba32-v1/finish-1/" + rendererIdentity
        return try withoutActuallyEscaping(film) { lookup in
            let remote = Self(identity: identity, lookup: lookup)
            return try DeliveryRunner.execute(plan, root: root, resume: resume, input: .distributed(remote),
                                              cancellation: cancellation, progress: progress, boundary: boundary)
        }
    }

    func finish(_ frame: DistributedExport.Frame, shot: DeliveryShot,
                target: URL, cancellation: RenderCancellationToken) throws {
        let packet = frame.packet, package = frame.package
        guard !cancellation.isCancelled, !Task.isCancelled else { throw RenderJobError.cancelled }
        let bytes = try lookup(package)
        guard !cancellation.isCancelled, !Task.isCancelled else { throw RenderJobError.cancelled }
        if shot.image == .exr {
            try DistributedFilm.writeEXR(bytes, package: package, to: target, channelPrefix: "ViewLayer.Combined.",
                                         metadata: packet.filmColor?.metadata ?? [:])
            return
        }
        try package.validateFilm(bytes)
        // Keep the original camera and environment for the display transform.
        // SceneFilmSource.png only resolves the finished pixels.
        let width = package.scene.width, height = package.scene.height
        var linear = LinearFilm(width: width, height: height)
        linear.carryDisplayInformation(from: nil, engine: .pathTracer)
        // A worker returns packed RGBA bytes. A Data slice need not be aligned for SIMD.
        var pixels = [SIMD4<Float>](repeating: .zero, count: width * height)
        _ = pixels.withUnsafeMutableBytes { bytes.copyBytes(to: $0) }
        linear.setRGBA("ViewLayer.Combined", pixels)
        let png = try display.png(linear, packet: packet, transparent: package.scene.transparent, region: nil)
        try png.write(to: target, options: .withoutOverwriting)
    }
}
