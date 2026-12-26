import AVFoundation
import CoreImage
import Synchronization
import Foundation
import PolyCore
import PolyEvaluation

/// A source must be given explicitly by the caller. A path stored in an
/// untrusted project alone never grants permission to read a movie.
final class MatchedPlate: Sendable {
    private let generator: Mutex<AVAssetImageGenerator>
    let rate: RationalRate
    private let context = CIContext(options: [.cacheIntermediates: false])

    init(url: URL, output: URL, scene: DocumentSnapshot, camera: ObjectID?, clip: AnimationClip?, start: Int, end: Int) throws {
        let url = url.standardizedFileURL.resolvingSymlinksInPath()
        guard url != output.standardizedFileURL.resolvingSymlinksInPath(),
              FileManager.default.isReadableFile(atPath: url.path),
              let id = camera ?? scene.renderSettings.activeCameraID,
              let data = scene.objects[id]?.kind.cameraData,
              data.viewfinder.backdrops.contains(where: {
                  guard case let .movie(path) = $0.source else { return false }
                  return URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath() == url
              }), let clip, let rate = clip.action?.frameRate, start >= 0, end <= 100_000_000 else {
            throw MCPToolError(code: "VIDEO_SOURCE", message: "Use the matched camera, its original readable movie, a nonnegative frame range and a separate output path.")
        }
        let reader = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        reader.appliesPreferredTrackTransform = true
        reader.requestedTimeToleranceBefore = .zero
        reader.requestedTimeToleranceAfter = .zero
        generator = Mutex(reader)
        self.rate = rate
    }

    // MovieEncoder asks synchronously for one PNG at a time. Read from the
    // source timeline even when the requested export starts partway through.
    func composite(_ foreground: Data, frame: Int, overlay: MatchedOverlay, packet: RenderPacket?) throws -> Data {
        let time = CMTime(value: Int64(frame) * Int64(rate.denominator), timescale: Int32(rate.numerator))
        let plate = try generator.withLock { reader in
            CIImage(cgImage: try reader.copyCGImage(at: time, actualTime: nil))
        }
        guard let subject = CIImage(data: foreground), let space = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw MCPToolError(code: "VIDEO_FRAME", message: "Could not read the rendered image.")
        }
        let sx = subject.extent.width / plate.extent.width, sy = subject.extent.height / plate.extent.height
        guard abs(sx - sy) * min(plate.extent.width, plate.extent.height) <= 1 else {
            throw MCPToolError(code: "VIDEO_ASPECT", message: "Use the same width-to-height ratio as the matched movie.")
        }
        let background = plate.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
        let output = try overlay.composite(background: background, subject: subject, frame: frame, packet: packet)
        guard let data = context.pngRepresentation(of: output, format: .RGBA8, colorSpace: space) else {
            throw MCPToolError(code: "VIDEO_FRAME", message: "Could not combine the scene with the movie at frame \(frame).")
        }
        return data
    }
}
