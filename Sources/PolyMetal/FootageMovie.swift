import AVFoundation
import CoreGraphics
import Foundation
import PolyCore
import PolyEvaluation

/// A clip whose camera was found. The solution has no floor yet, see `FootageSolution.standing(at:)`.
public struct FootageMatch: Sendable {
    public let clip: FootageClip
    public let tracks: [FootageTrack]
    public let solution: FootageSolution
    public var width: Int { solution.camera.width }
    public var height: Int { solution.camera.height }
}

/// Reads a movie and finds out how its camera moved. Everything happens on this Mac.
public enum FootageMovie {
    /// Longer clips take long and are seldom one shot.
    public static let mostPictures = 1800
    /// Points are followed in pictures of about this width. More detail hardly makes them more exact.
    static let workingWidth = 1920

    public enum Step: Sendable {
        /// Following points: how much is done, the picture and where the points are in it, in pixels of the movie.
        case following(done: Double, places: [SIMD2<Double>], width: Int, picture: CGImage?)
        case solving(done: Double)
    }

    /// - Parameters:
    ///   - part: Seconds of the movie to use. Nil is all of it.
    ///   - lens: The lens in millimeters for a 36 mm wide picture, when it is known.
    ///   - pictures: Also hands over small pictures, to show what happens.
    public static func match(_ url: URL, part: ClosedRange<Double>? = nil, lens: Double? = nil, pictures: Bool = false,
                             progress: @escaping @Sendable (Step) -> Void = { _ in }) async throws -> FootageMatch {
        let title = url.lastPathComponent
        guard url.isFileURL, FileManager.default.isReadableFile(atPath: url.path) else { throw TrackingError("“\(title)” was not found on this Mac.") }
        if let lens, !(4...2000).contains(lens) { throw TrackingError("Give the lens in millimeters, from 4 to 2000.") }
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else { throw TrackingError("“\(title)” holds no video that this Mac can play. Save it as MP4 or MOV.") }
        let (turn, pace, length) = try await (track.load(.preferredTransform), track.load(.nominalFrameRate), asset.load(.duration).seconds)
        let rate = try rational(Double(pace)), from = max(0, part?.lowerBound ?? 0), to = min(length, part?.upperBound ?? length)
        guard to - from > 0.2 else { throw TrackingError("Choose a part of the clip that lasts longer.") }
        let expected = max(1, (to - from) * rate.value)
        guard expected <= Double(mostPictures) + 1 else {
            throw TrackingError("This clip has about \(Int(expected)) pictures, and MacPoly uses at most \(mostPictures). Choose a part of up to \(Int(Double(mostPictures) / rate.value)) seconds.")
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw TrackingError("“\(title)” cannot be read. Save it as MP4 or MOV.") }
        reader.add(output)
        if part != nil { reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 60_000), end: CMTime(seconds: to, preferredTimescale: 60_000)) }
        guard reader.startReading() else { throw reader.error ?? TrackingError("“\(title)” cannot be read.") }
        defer { reader.cancelReading() }

        var tracker = FootageTracker(), first: Int64?, whole = 1, size = SIMD2(0, 0), last: Int64 = -1, before: FootagePicture?
        let quarter = quarters(turn)
        while true {
            try Task.checkCancellation()
            let isDone = try autoreleasepool { () throws -> Bool in
                guard let sample = output.copyNextSampleBuffer() else { return true }
                guard let pixels = CMSampleBufferGetImageBuffer(sample) else { return false }
                let seconds = CMSampleBufferGetPresentationTimeStamp(sample).seconds, frame = max(0, Int64((seconds * rate.value).rounded()))
                // Phones do not keep an even pace. Every picture has its place, and gaps repeat the one before.
                guard frame > last else { return false }
                let picture: FootagePicture
                (picture, whole, size) = try gray(pixels, quarter: quarter)
                if first == nil { first = frame } else if let before, frame - last <= 8 {
                    for _ in last + 1..<frame { try tracker.add(before) }
                } else if frame - last > 8 { throw TrackingError("The clip misses pictures at \(String(format: "%.1f", seconds)) seconds. Use the part before or after.") }
                try tracker.add(picture)
                (before, last) = (picture, frame)
                let isShown = pictures && (tracker.frame % 3 == 0)
                progress(.following(done: min(1, Double(tracker.frame + 1) / expected), places: tracker.places.map { $0 * Double(whole) }, width: size.x, picture: isShown ? image(picture) : nil))
                return false
            }
            if isDone { break }
        }
        if reader.status == .failed { throw reader.error ?? TrackingError("“\(title)” cannot be read to its end.") }
        let start = Int(first ?? 0), scale = Double(whole)
        let tracks = tracker.finish().map { FootageTrack(id: $0.id, first: $0.first + start, places: $0.places.map { $0 * scale }) }
        try Task.checkCancellation()
        let solution = try FootageSolver.solve(tracks, width: size.x, height: size.y, focal: lens.map { $0 / 36 * Double(max(size.x, size.y)) }) { progress(.solving(done: $0)) }
        try Task.checkCancellation()
        return FootageMatch(clip: FootageClip(url: url, rate: rate), tracks: tracks, solution: solution)
    }

    /// 29.97 and the like are 30000/1001.
    static func rational(_ pace: Double) throws -> RationalRate {
        guard pace.isFinite, pace >= 1 else { return try RationalRate(30) }
        let whole = pace.rounded(), film = max(1, (pace * 1.001).rounded())
        if abs(pace - whole) < 0.004 { return try RationalRate(Int(whole)) }
        if abs(pace - film / 1.001) < 0.004 { return try RationalRate(Int(film) * 1000, 1001) }
        // Uneven clips: the usual pace just above.
        return try RationalRate(Int([24, 25, 30, 50, 60, 120, 240].first { $0 >= pace - 0.5 } ?? whole))
    }

    /// How often the picture is turned clockwise by 90 degrees to stand upright.
    private static func quarters(_ t: CGAffineTransform) -> Int {
        switch (t.a.rounded(), t.b.rounded()) {
        case (0, 1): 1
        case (-1, 0): 2
        case (0, -1): 3
        default: 0
        }
    }

    /// The light of a picture, upright, and made smaller by a whole number when it is very large.
    private static func gray(_ pixels: CVPixelBuffer, quarter: Int) throws -> (FootagePicture, Int, SIMD2<Int>) {
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let raw = CVPixelBufferGetBaseAddressOfPlane(pixels, 0) else { throw TrackingError("A picture of the clip cannot be read.") }
        let w = CVPixelBufferGetWidthOfPlane(pixels, 0), h = CVPixelBufferGetHeightOfPlane(pixels, 0), row = CVPixelBufferGetBytesPerRowOfPlane(pixels, 0)
        let k = max(1, Int((Double(max(w, h)) / Double(workingWidth)).rounded(.up))), sw = w / k, sh = h / k, isTurned = quarter % 2 == 1, ow = isTurned ? sh : sw, oh = isTurned ? sw : sh
        nonisolated(unsafe) let from = raw.assumingMemoryBound(to: UInt8.self)
        let share = 1 / Float(255 * k * k)
        let light = [Float](unsafeUninitializedCapacity: ow * oh) { out, count in
            nonisolated(unsafe) let out = out
            DispatchQueue.concurrentPerform(iterations: sh) { y in
                for x in 0..<sw {
                    var sum = 0
                    for j in 0..<k { let line = (y * k + j) * row + x * k; for i in 0..<k { sum += Int(from[line + i]) } }
                    let at = switch quarter {
                    case 1: x * ow + (sh - 1 - y)
                    case 2: (sh - 1 - y) * ow + (sw - 1 - x)
                    case 3: (sw - 1 - x) * ow + y
                    default: y * ow + x
                    }
                    out[at] = Float(sum) * share
                }
            }
            count = ow * oh
        }
        return (try FootagePicture(width: ow, height: oh, light: light), k, isTurned ? SIMD2(h, w) : SIMD2(w, h))
    }

    /// A small picture in shades of gray, for showing progress.
    private static func image(_ picture: FootagePicture) -> CGImage? {
        let (w, h, light) = picture.small(most: 960)
        let bytes = Data(light.map { UInt8(max(0, min(255, $0 * 255))) })
        guard let data = CGDataProvider(data: bytes as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
