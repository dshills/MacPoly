import AVFoundation
import CoreImage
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

    /// What went wrong, in words for a person.
    public static func words(for error: any Error) -> (title: String, detail: String?) {
        if let error = error as? ExchangeError {
            let text = error.localizedDescription
            return (text.hasPrefix("Invalid input: ") ? String(text.dropFirst(15)) : text, nil)
        }
        if let error = error as? PolyCoreError { return (error.localizedDescription, nil) }
        return ("MacPoly cannot read this video. Try to save it as MP4 or MOV.", error.localizedDescription)
    }

    /// Looks for the person in every picture of the video, or only between two moments in seconds.
    /// - Parameter previews: Also keeps small pictures, to show what was found.
    public static func read(_ url: URL, between: ClosedRange<Double>? = nil, previews: Bool = false, progress: (Double, VideoTake.Preview?, SeenBody?) -> Void = { _, _, _ in }, cancelled: () -> Bool = { false }) async throws -> VideoTake {
        let title = url.lastPathComponent, asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ExchangeError.invalidInput("“\(title)” holds no video.") }
        let (turn, natural, whole, pace) = try await (track.load(.preferredTransform), track.load(.naturalSize), asset.load(.duration).seconds, track.load(.nominalFrameRate))
        let from = max(0, between?.lowerBound ?? 0), to = min(whole, between?.upperBound ?? whole), seconds = to - from
        guard seconds > 0 else { throw ExchangeError.invalidInput("The video lasts \(String(format: "%.1f", whole)) seconds, so nothing of it is left.") }
        guard seconds <= mostSeconds else { throw ExchangeError.invalidInput("This video lasts \(Int(seconds.rounded())) seconds, and MacPoly reads at most \(Int(mostSeconds)). Cut out the move that you want.") }
        let reader = try AVAssetReader(asset: asset), output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw ExchangeError.invalidInput("“\(title)” cannot be read.") }
        reader.add(output)
        if between != nil { reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 60_000), duration: CMTime(seconds: seconds, preferredTimescale: 60_000)) }
        guard reader.startReading() else { throw reader.error ?? ExchangeError.invalidInput("“\(title)” cannot be read.") }
        defer { reader.cancelReading() }
        let way = orientation(turn), isTurned = [.left, .right, .leftMirrored, .rightMirrored].contains(way)
        let size = isTurned ? SIMD2(Double(natural.height), Double(natural.width)) : SIMD2(Double(natural.width), Double(natural.height))
        let painter = previews ? CIContext(options: [.cacheIntermediates: false]) : nil, step = max(1 / 15.0, seconds / Double(mostPreviews))
        var seen = [SeenBody](), kept = [VideoTake.Preview](), count = 0
        while true {
            if cancelled() { throw CancellationError() }
            let isDone = try autoreleasepool { () throws -> Bool in
                guard let sample = output.copyNextSampleBuffer() else { return true }
                guard let pixels = CMSampleBufferGetImageBuffer(sample) else { return false }
                let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds, body = try person(pixels, way, size, time)
                count += 1
                if let body { seen.append(body) }
                var preview: VideoTake.Preview?
                if let painter, kept.last.map({ time - $0.time >= step - 1e-6 }) ?? true {
                    let picture = CIImage(cvPixelBuffer: pixels).oriented(way), share = min(1, 480 / max(picture.extent.width, picture.extent.height)), small = picture.transformed(by: .init(scaleX: share, y: share))
                    if let image = painter.createCGImage(small, from: small.extent.integral) { let made = VideoTake.Preview(time: time, image: image, size: size); preview = made; kept.append(made) }
                }
                progress(min(1, max(0, (time - from) / seconds)), preview, body)
                return false
            }
            if isDone { break }
        }
        if reader.status == .failed { throw reader.error ?? ExchangeError.invalidInput("“\(title)” cannot be read to its end.") }
        guard !seen.isEmpty else { throw ExchangeError.invalidInput("No person was found in this video. Use one where the whole body of one person can be seen.") }
        return VideoTake(name: url.deletingPathExtension().lastPathComponent, start: from, end: to, rate: pace > 0 ? Double(pace) : 30, size: size, pictures: count, seen: seen, previews: kept)
    }

    /// The seconds between two pictures, counted from 0. The last one is part of it.
    public static func part(of url: URL, from: Int?, to: Int?) async throws -> ClosedRange<Double> {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ExchangeError.invalidInput("“\(url.lastPathComponent)” holds no video.") }
        let (pace, whole) = try await (track.load(.nominalFrameRate), asset.load(.duration).seconds), rate = pace > 0 ? Double(pace) : 30
        let start = Double(from ?? 0) / rate, end = min(whole, to.map { (Double($0) + 0.5) / rate } ?? whole)
        guard start < end else { throw ExchangeError.invalidInput("The video has only \(Int((whole * rate).rounded())) pictures.") }
        return start...end
    }

    /// Enough to look alive, and few enough to keep.
    private static let mostPreviews = 240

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

/// A person in a video, found picture by picture. Nothing of it leaves this Mac.
public struct VideoTake: Sendable {
    /// A small picture of the video.
    public struct Preview: Sendable {
        public let time: Double
        public let image: CGImage
        /// Of the whole picture in the video, in which the points of a body are measured.
        public let size: SIMD2<Double>
        public init(time: Double, image: CGImage, size: SIMD2<Double>) { self.time = time; self.image = image; self.size = size }
    }

    public let name: String
    /// The part that was read, in seconds of the video.
    public let start: Double, end: Double
    /// Pictures a second.
    public let rate: Double
    /// Of one picture, in pixels as it is meant to be seen.
    public let size: SIMD2<Double>
    /// How many pictures were looked at.
    public let pictures: Int
    public let seen: [SeenBody]
    public let previews: [Preview]
    /// Where the person is in all of the pictures, with some room around. From 0 to 1, from the top left.
    public let focus: CGRect

    public init(name: String, start: Double, end: Double, rate: Double, size: SIMD2<Double>, pictures: Int, seen: [SeenBody], previews: [Preview]) {
        self.name = name
        self.start = start
        self.end = end
        self.rate = rate
        self.size = size
        self.pictures = pictures
        self.seen = seen
        self.previews = previews
        let spots = seen.flatMap { $0.picture.values.filter { $0.trust > 0.3 }.map(\.place) }, whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        guard let first = spots.first, size.x > 0, size.y > 0 else { focus = whole; return }
        let low = spots.reduce(first) { simd_min($0, $1) }, high = spots.reduce(first) { simd_max($0, $1) }
        // Head, hands and shoes reach beyond the joints.
        let room = max(high.x - low.x, high.y - low.y) * 0.2
        let from = simd_clamp((low - room) / size, .zero, .one), to = simd_clamp((high + room) / size, .zero, .one)
        focus = to.x - from.x > 0.05 && to.y - from.y > 0.05 ? CGRect(x: from.x, y: 1 - to.y, width: to.x - from.x, height: to.y - from.y) : whole
    }

    /// The share of the pictures in which the person was found.
    public var share: Double { pictures > 0 ? min(1, Double(seen.count) / Double(pictures)) : 0 }

    /// The times in which the person can be followed without a break.
    public var stretches: [ClosedRange<Double>] {
        var found = [ClosedRange<Double>]()
        for body in seen {
            if let last = found.last, body.time - last.upperBound <= VideoMotion.longestHole { found[found.count - 1] = last.lowerBound...max(last.upperBound, body.time) } else { found.append(body.time...body.time) }
        }
        return found
    }

    /// The longest stretch, which is a good start.
    public var best: ClosedRange<Double> { stretches.max { $0.upperBound - $0.lowerBound < $1.upperBound - $1.lowerBound } ?? start...end }

    /// The small picture at a moment, and the person as found in it.
    public func look(at time: Double) -> (preview: Preview, body: SeenBody?)? {
        guard let preview = previews.last(where: { $0.time <= time + 1e-6 }) ?? previews.first else { return nil }
        return (preview, seen.first { abs($0.time - preview.time) < 1e-3 })
    }

    public func motion(_ part: ClosedRange<Double>? = nil, cancelled: () -> Bool = { false }) throws -> SkeletonMotion {
        let part = part ?? best
        return try VideoMotion.motion(from: seen.filter { $0.time >= part.lowerBound - 1e-6 && $0.time <= part.upperBound + 1e-6 }, name: name, cancelled: cancelled)
    }
}
