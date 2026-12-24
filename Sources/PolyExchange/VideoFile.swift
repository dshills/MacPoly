import AVFoundation
import Foundation
import PolyCore
import Vision
import simd

/// Finds a person in the pictures of a video, with what macOS brings for it. Everything happens on this Mac.
public enum VideoFile {
    public static let formats = ["mp4", "mov", "m4v"]
    /// Longer videos hold more than one move.
    public static let mostSeconds = 60.0

    private static let inBody: [BodyPoint: VNHumanBodyPose3DObservation.JointName] = [
        .hips: .root, .chest: .spine, .neck: .centerShoulder, .head: .centerHead,
        .leftShoulder: .leftShoulder, .leftElbow: .leftElbow, .leftWrist: .leftWrist, .leftHip: .leftHip, .leftKnee: .leftKnee, .leftAnkle: .leftAnkle,
        .rightShoulder: .rightShoulder, .rightElbow: .rightElbow, .rightWrist: .rightWrist, .rightHip: .rightHip, .rightKnee: .rightKnee, .rightAnkle: .rightAnkle]
    private static let inPicture: [BodyPoint: VNHumanBodyPoseObservation.JointName] = [
        .hips: .root, .neck: .neck, .head: .nose,
        .leftShoulder: .leftShoulder, .leftElbow: .leftElbow, .leftWrist: .leftWrist, .leftHip: .leftHip, .leftKnee: .leftKnee, .leftAnkle: .leftAnkle,
        .rightShoulder: .rightShoulder, .rightElbow: .rightElbow, .rightWrist: .rightWrist, .rightHip: .rightHip, .rightKnee: .rightKnee, .rightAnkle: .rightAnkle]

    /// Every picture in which a person was found.
    public static func people(in url: URL, progress: (Double) -> Void = { _ in }, cancelled: () -> Bool = { false }) async throws -> [SeenBody] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ExchangeError.invalidInput("“\(url.lastPathComponent)” holds no video.") }
        let (turn, seconds) = try await (track.load(.preferredTransform), asset.load(.duration).seconds)
        guard seconds <= mostSeconds else { throw ExchangeError.invalidInput("This video lasts \(Int(seconds.rounded())) seconds. Use at most \(Int(mostSeconds)).") }
        let reader = try AVAssetReader(asset: asset), output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw ExchangeError.invalidInput("“\(url.lastPathComponent)” cannot be read.") }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? ExchangeError.invalidInput("“\(url.lastPathComponent)” cannot be read.") }
        defer { reader.cancelReading() }
        let way = orientation(turn), isTurned = [.left, .right, .leftMirrored, .rightMirrored].contains(way)
        var found = [SeenBody]()
        while true {
            if cancelled() { throw CancellationError() }
            let isDone = try autoreleasepool { () throws -> Bool in
                guard let sample = output.copyNextSampleBuffer() else { return true }
                guard let pixels = CMSampleBufferGetImageBuffer(sample) else { return false }
                let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds, size = SIMD2(Double(CVPixelBufferGetWidth(pixels)), Double(CVPixelBufferGetHeight(pixels)))
                if let body = try person(pixels, way, isTurned ? [size.y, size.x] : size, time) { found.append(body) }
                progress(seconds > 0 ? min(1, time / seconds) : 1)
                return false
            }
            if isDone { break }
        }
        if reader.status == .failed { throw reader.error ?? ExchangeError.invalidInput("“\(url.lastPathComponent)” cannot be read to its end.") }
        return found
    }

    private static func person(_ pixels: CVPixelBuffer, _ way: CGImagePropertyOrientation, _ size: SIMD2<Double>, _ time: Double) throws -> SeenBody? {
        let deep = VNDetectHumanBodyPose3DRequest(), flat = VNDetectHumanBodyPoseRequest()
        try VNImageRequestHandler(cvPixelBuffer: pixels, orientation: way).perform([deep, flat])
        guard let whole = deep.results?.first else { return nil }
        var body = [BodyPoint: SIMD3<Double>](), picture = [BodyPoint: SeenBody.Spot]()
        for (point, name) in inBody {
            guard let place = try? whole.recognizedPoint(name).position.columns.3 else { continue }
            body[point] = [Double(place.x), Double(place.y), Double(place.z)]
        }
        // With several people in the picture, the one that the 3D body lies on.
        let hips = try? whole.pointInImage(.root).location
        let same = (flat.results ?? []).min { a, b in away(a, hips) < away(b, hips) }
        if let same {
            for (point, name) in inPicture {
                guard let spot = try? same.recognizedPoint(name), spot.confidence > 0 else { continue }
                picture[point] = .init([spot.location.x * size.x, spot.location.y * size.y], trust: Double(spot.confidence))
            }
        }
        return SeenBody(time: time, body: body, picture: picture)
    }

    private static func away(_ one: VNHumanBodyPoseObservation, _ hips: CGPoint?) -> Double {
        guard let hips, let root = try? one.recognizedPoint(.root), root.confidence > 0 else { return .infinity }
        return hypot(root.location.x - hips.x, root.location.y - hips.y)
    }

    /// Phones store upright videos lying on their side.
    private static func orientation(_ t: CGAffineTransform) -> CGImagePropertyOrientation {
        switch (t.a.rounded(), t.b.rounded(), t.c.rounded(), t.d.rounded()) {
        case (0, 1, -1, 0): .right
        case (0, -1, 1, 0): .left
        case (-1, 0, 0, -1): .down
        default: .up
        }
    }
}
