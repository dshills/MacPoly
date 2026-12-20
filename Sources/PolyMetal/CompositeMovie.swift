import AVFoundation
import CoreGraphics
import Foundation
import PolyCore

public extension CompositeIO {
    /// Resolve an explicitly authorized local movie at a presentation time.
    /// AVFoundation honors embedded orientation and source dynamic range.
    static func movieFrame(from url: URL, at time: CMTime) async throws -> LinearFilm {
        guard url.isFileURL, time.isNumeric, time >= .zero else {
            throw CompositeError("Supply a local movie and a non-negative presentation time.")
        }
        try Task.checkCancellation()
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceAfter = .zero
        generator.requestedTimeToleranceBefore = .zero
        if #available(macOS 15, *) { generator.dynamicRangePolicy = .matchSource }
        let (image, stamp) = try await generator.image(at: time)
        try Task.checkCancellation()
        let w = image.width, h = image.height
        guard (1...16384).contains(w), (1...16384).contains(h),
              let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else {
            throw CompositeError("Unsupported movie frame dimensions or working space.")
        }
        let lease = try ResourceBroker.shared.acquire(.init(cpuScratchBytes: w * h * 32))
        defer { lease.release() }
        var rgba = [SIMD4<Float>](repeating: .zero, count: w*h)
        try rgba.withUnsafeMutableBytes { bytes in
            let info = CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
                | CGImageAlphaInfo.premultipliedLast.rawValue
            guard let context = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 32,
                                          bytesPerRow: w * 16, space: space, bitmapInfo: info) else {
                throw CompositeError("Unable to transform the decoded movie frame into linear light.")
            }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        var output = film(width: w, height: h, pixels: rgba)
        output.metadata["macpoly/presentationTime"] = "\(stamp.value)/\(stamp.timescale)"
        return output
    }
}
