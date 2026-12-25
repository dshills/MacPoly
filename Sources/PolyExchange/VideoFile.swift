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
        var people = PeopleSeen(), small: (part: CGRect, time: Double)?, trouble = Trouble(), kept = [VideoTake.Preview](), count = 0, last = -Double.infinity
        while true {
            if cancelled() { throw CancellationError() }
            let isDone = try autoreleasepool { () throws -> Bool in
                guard let sample = output.copyNextSampleBuffer() else { return true }
                guard let pixels = CMSampleBufferGetImageBuffer(sample) else { return false }
                let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                // Thirty pictures a second tell all there is to a move. More only take longer.
                guard time - last > 0.85 / 30 else { return false }
                last = time
                let body = people.add(Self.people(pixels, way, size, time, &small, &trouble))
                count += 1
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
        let seen = people.main
        // When most pictures fail, the reason is not the person.
        if let error = trouble.error, trouble.times * 2 >= count, !seen.contains(where: { !$0.body.isEmpty }) { throw error }
        guard !seen.isEmpty else { throw ExchangeError.invalidInput("No person was found in this video. It works best with the whole body in view and not too far away, good light, and clothes that stand out from the room.") }
        return VideoTake(name: url.deletingPathExtension().lastPathComponent, start: from, end: to, rate: pace > 0 ? Double(pace) : 30, size: size, pictures: count, seen: seen, previews: kept, others: people.hasOthers)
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

    /// The looks at which macOS failed.
    private struct Trouble {
        var error: (any Error)?, times = 0
        mutating func add(_ new: any Error) { error = new; times += 1 }
    }

    /// Everybody in one picture. Usually that is one person, and then nothing is looked at twice.
    private static func people(_ pixels: CVPixelBuffer, _ way: CGImagePropertyOrientation, _ size: SIMD2<Double>, _ time: Double, _ small: inout (part: CGRect, time: Double)?, _ trouble: inout Trouble) -> [SeenBody] {
        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: way), found = flat(handler, &trouble, CGRect(origin: .zero, size: CGSize(width: size.x, height: size.y)))
        // Somebody small in the background is no actor.
        let tall = found.map(PeopleSeen.height), most = tall.max() ?? 0
        let near = found.indices.filter { tall[$0] > most * 0.4 && found[$0].values.filter { $0.trust > 0.2 }.count >= 5 }.sorted { tall[$0] > tall[$1] }.prefix(3).map { found[$0] }
        let whole = deep(handler, &trouble)
        // Somebody far away is looked at once more, cut out and larger, when their depth is not found. Whoever was just lost is looked for where they were.
        if near.count == 1, most < size.y * smallest { small = (around(near[0], size), time) } else if near.count > 0 || small.map({ time - $0.time > VideoMotion.longestHole }) ?? false { small = nil }
        if whole == nil, let part = small?.part, let closer = enlarged(pixels, way, part) {
            let handler = VNImageRequestHandler(cgImage: closer)
            let again = flat(handler, &trouble, part).filter { $0.values.filter { $0.trust > 0.2 }.count >= 5 }.max { PeopleSeen.height($0) < PeopleSeen.height($1) }
            if let picture = again ?? near.first {
                small = (around(picture, size), time)
                return [SeenBody(time: time, body: deep(handler, &trouble).map(joints) ?? [:], picture: picture)]
            }
        }
        guard near.count > 1 else {
            guard let whole else { return near.map { SeenBody(time: time, body: [:], picture: $0) } }
            return [SeenBody(time: time, body: joints(whole), picture: near.first ?? found.first ?? [:])]
        }
        // The body in three dimensions is of one person only. The others are looked at once more, each in their part of the picture.
        let hips = (try? whole?.pointInImage(.root).location).map { SIMD2($0.x * size.x, $0.y * size.y) }
        var own: Int?, closest = 0.12
        if let hips { for (i, picture) in near.enumerated() {
            guard let spot = picture[.hips] else { continue }
            let far = simd_distance(spot.place, hips) / max(PeopleSeen.height(picture), 1e-9)
            if far < closest { own = i; closest = far }
        } }
        return near.enumerated().map { i, picture in
            if i == own, let whole { return SeenBody(time: time, body: joints(whole), picture: picture) }
            let sure = picture.values.filter { $0.trust > 0.2 }.map { $0.place / size }, low = sure.reduce(sure[0]) { simd_min($0, $1) }, high = sure.reduce(sure[0]) { simd_max($0, $1) }
            let room = max((high.x - low.x) * size.x, (high.y - low.y) * size.y) * 0.25 / size, from = simd_clamp(low - room, .zero, .one), to = simd_clamp(high + room, .zero, .one)
            // Without depth the picture still tells most of it.
            return SeenBody(time: time, body: deep(handler, &trouble, CGRect(x: from.x, y: from.y, width: to.x - from.x, height: to.y - from.y)).map(joints) ?? [:], picture: picture)
        }
    }

    /// Below this share of the picture's height, macOS finds a person but not their depth.
    private static let smallest = 0.3
    private static let painter = CIContext(options: [.cacheIntermediates: false])

    /// The bodies in a picture that shows a part of the whole one. Places are those in the whole picture.
    private static func flat(_ handler: VNImageRequestHandler, _ trouble: inout Trouble, _ part: CGRect) -> [[BodyPoint: SeenBody.Spot]] {
        let flat = VNDetectHumanBodyPoseRequest()
        // Now and then macOS stumbles over one picture. That is no reason to give up on the video.
        do { try handler.perform([flat]) } catch { trouble.add(error); return [] }
        return (flat.results ?? []).map { one in
            var picture = [BodyPoint: SeenBody.Spot]()
            for (point, name) in inPicture {
                guard let spot = try? one.recognizedPoint(name), spot.confidence > 0 else { continue }
                picture[point] = .init([part.minX + spot.location.x * part.width, part.minY + spot.location.y * part.height], trust: Double(spot.confidence))
            }
            return picture
        }
    }

    private static func deep(_ handler: VNImageRequestHandler, _ trouble: inout Trouble, _ region: CGRect? = nil) -> VNHumanBodyPose3DObservation? {
        let deep = VNDetectHumanBodyPose3DRequest()
        if let region { deep.regionOfInterest = region }
        do { try handler.perform([deep]) } catch { trouble.add(error); return nil }
        return deep.results?.first
    }

    /// The part of the picture around a person, with room to move.
    private static func around(_ picture: [BodyPoint: SeenBody.Spot], _ size: SIMD2<Double>) -> CGRect {
        let sure = picture.values.filter { $0.trust > 0.2 }.map(\.place)
        guard let first = sure.first else { return CGRect(x: 0, y: 0, width: size.x, height: size.y) }
        let low = sure.reduce(first) { simd_min($0, $1) }, high = sure.reduce(first) { simd_max($0, $1) }
        let side = max(high.x - low.x, high.y - low.y) * 2, middle = (low + high) / 2, wide = min(side, size.x), tall = min(side, size.y)
        return CGRect(x: min(max(0, middle.x - wide / 2), size.x - wide), y: min(max(0, middle.y - tall / 2), size.y - tall), width: wide, height: tall)
    }

    private static func enlarged(_ pixels: CVPixelBuffer, _ way: CGImagePropertyOrientation, _ part: CGRect) -> CGImage? {
        guard part.width >= 8, part.height >= 8 else { return nil }
        let scale = max(1, 720 / part.height)
        let picture = CIImage(cvPixelBuffer: pixels).oriented(way).cropped(to: part).transformed(by: .init(translationX: -part.minX, y: -part.minY)).transformed(by: .init(scaleX: scale, y: scale))
        return painter.createCGImage(picture, from: CGRect(x: 0, y: 0, width: (part.width * scale).rounded(.down), height: (part.height * scale).rounded(.down)))
    }

    private static func joints(_ one: VNHumanBodyPose3DObservation) -> [BodyPoint: SIMD3<Double>] {
        var body = [BodyPoint: SIMD3<Double>]()
        for (point, name) in inBody {
            guard let place = try? one.recognizedPoint(name).position.columns.3 else { continue }
            body[point] = [Double(place.x), Double(place.y), Double(place.z)]
        }
        return body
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

/// Keeps the people of a video apart, so that somebody who walks past does not take over.
struct PeopleSeen {
    private struct Track {
        var seen = [SeenBody]()
        /// The last one that told something.
        var sight: SeenBody?
        var speed = SIMD2<Double>.zero, weight = 0.0
    }
    /// Two people in front of each other. Where both were heading tells who is who when they part.
    private struct Crossing { let a: Int, b: Int, start: Double, places: [SIMD2<Double>], speeds: [SIMD2<Double>]; var parted = 0 }
    private var tracks = [Track](), crossing: Crossing?

    /// From the lowest to the highest point that is seen, or across when somebody lies down.
    static func height(_ picture: [BodyPoint: SeenBody.Spot]) -> Double {
        let sure = picture.values.filter { $0.trust > 0.2 }.map(\.place)
        guard let first = sure.first else { return 0 }
        let size = sure.reduce(first) { simd_max($0, $1) } - sure.reduce(first) { simd_min($0, $1) }
        return max(size.x, size.y)
    }

    private static func middle(_ body: SeenBody) -> SIMD2<Double> {
        let sure = body.picture.values.filter { $0.trust > 0.2 }.map(\.place)
        return [MotionTransfer.median(sure.map(\.x)), MotionTransfer.median(sure.map(\.y))]
    }

    /// How far two sights are apart, in body heights, when the earlier one went on moving.
    private static func apart(_ track: Track, _ body: SeenBody) -> Double? {
        guard let last = track.sight else { return nil }
        let time = min(body.time - last.time, 0.3), way = track.speed * time, tall = max(height(last.picture), height(body.picture), 1e-9)
        // Left and right are mixed up now and then. That makes nobody another person.
        return [false, true].compactMap { isSwapped -> Double? in
            let far = body.picture.compactMap { point, spot -> Double? in
                guard spot.trust > 0.2, let old = last.picture[isSwapped ? point.mirrored : point], old.trust > 0.2 else { return nil }
                return simd_distance(old.place + way, spot.place)
            }
            return far.count >= 3 ? MotionTransfer.median(far) / tall : nil
        }.min()
    }

    /// Adds everybody of one picture. Returns the one the move is about, if they are in it.
    mutating func add(_ all: [SeenBody]) -> SeenBody? {
        guard let time = all.first?.time else { return nil }
        var people = all
        if let crossing {
            // Overlapping people are sometimes seen as one that is too large.
            let usual = [crossing.a, crossing.b].map { t in MotionTransfer.median(tracks[t].seen.filter { $0.time <= crossing.start }.suffix(30).map { Self.height($0.picture) }) }.max()!
            people.removeAll { Self.height($0.picture) > usual * 1.3 }
        }
        var pairs = [(track: Int, body: Int, far: Double)]()
        for t in tracks.indices { for b in people.indices {
            guard let last = tracks[t].sight?.time, let far = Self.apart(tracks[t], people[b]) else { continue }
            if far < (people.count == 1 && tracks.count == 1 ? 1 : 0.25) + min(time - last, 0.5) * 0.8 { pairs.append((t, b, far)) }
        } }
        var isTaken = Set<Int>(), isPlaced = Set<Int>()
        for pair in pairs.sorted(by: { $0.far < $1.far }) where !isTaken.contains(pair.track) && !isPlaced.contains(pair.body) {
            isTaken.insert(pair.track)
            isPlaced.insert(pair.body)
            put(people[pair.body], in: pair.track)
        }
        for b in people.indices where !isPlaced.contains(b) {
            if let crossing {
                // Nobody new appears in a crowd of two.
                if let free = [crossing.a, crossing.b].first(where: { !isTaken.contains($0) }) { isTaken.insert(free); put(people[b], in: free) }
            } else if people.count == 1, let main = best, Self.height(people[b].picture) == 0 || time - tracks[main].seen.last!.time > VideoMotion.longestHole {
                // Somebody who was away for a while, or whose picture told nothing, comes back alone.
                put(people[b], in: main)
            } else {
                tracks.append(Track())
                put(people[b], in: tracks.count - 1)
            }
        }
        cross(time)
        return best.flatMap { tracks[$0].seen.last }.flatMap { $0.time == time ? $0 : nil }
    }

    private mutating func cross(_ time: Double) {
        guard var now = crossing else {
            let near = tracks.indices.filter { time - (tracks[$0].sight?.time ?? -1) < 0.2 && tracks[$0].seen.count >= 5 }.sorted { tracks[$0].weight > tracks[$1].weight }.prefix(2)
            guard near.count == 2, let a = near.first, let b = near.last, let one = tracks[a].sight, let two = tracks[b].sight else { return }
            guard abs(Self.middle(one).x - Self.middle(two).x) < max(Self.height(one.picture), Self.height(two.picture)) * 0.6 else { return }
            crossing = Crossing(a: a, b: b, start: time, places: [Self.middle(one), Self.middle(two)], speeds: [heading(a), heading(b)])
            return
        }
        guard let one = tracks[now.a].seen.last, let two = tracks[now.b].seen.last, one.time == time, two.time == time else { return }
        let a = Self.middle(one), b = Self.middle(two), tall = max(Self.height(one.picture), Self.height(two.picture))
        now.parted = abs(a.x - b.x) > tall * 0.6 ? now.parted + 1 : 0
        crossing = now
        guard now.parted >= 3 else { return }
        crossing = nil
        let since = time - now.start, goals = zip(now.places, now.speeds).map { $0 + $1 * since }
        if abs(a.x - goals[1].x) + abs(b.x - goals[0].x) < abs(a.x - goals[0].x) + abs(b.x - goals[1].x) {
            let tails = [now.a, now.b].map { t in tracks[t].seen.filter { $0.time > now.start } }
            for (t, other) in [(now.a, tails[1]), (now.b, tails[0])] { tracks[t].seen.removeAll { $0.time > now.start }; tracks[t].seen += other }
            (tracks[now.a].sight, tracks[now.b].sight) = (tracks[now.b].sight, tracks[now.a].sight)
            (tracks[now.a].speed, tracks[now.b].speed) = (tracks[now.b].speed, tracks[now.a].speed)
        }
        // In between, only what lies on the way from before to after belongs to them.
        for (t, from) in zip([now.a, now.b], now.places) {
            guard let last = tracks[t].seen.last else { continue }
            let to = Self.middle(last)
            tracks[t].seen.removeAll { body in
                guard body.time > now.start, body.time < time, !body.picture.isEmpty else { return false }
                return abs(Self.middle(body).x - (from.x + (to.x - from.x) * (body.time - now.start) / max(since, 1e-9))) > tall * 0.25
            }
            unmix(t, now.start, time)
        }
    }

    /// People in front of each other are sometimes seen as one, with the hips of the one and the neck of the other. Such a sight tells nothing.
    private mutating func unmix(_ track: Int, _ start: Double, _ end: Double) {
        func trunk(_ body: SeenBody) -> SIMD2<Double>? {
            guard let a = body.picture[.hips], let b = body.picture[.neck], min(a.trust, b.trust) > 0.2 else { return nil }
            return b.place - a.place
        }
        let sure = tracks[track].seen.filter { $0.time <= start || $0.time >= end }.suffix(60), ways = sure.compactMap(trunk)
        guard ways.count >= 3 else { return }
        let usual = SIMD2(MotionTransfer.median(ways.map(\.x)), MotionTransfer.median(ways.map(\.y))), long = simd_length(usual)
        tracks[track].seen.removeAll { body in
            guard body.time > start, body.time < end, let way = trunk(body) else { return false }
            return simd_distance(way, usual) > long * 0.4
        }
        // A limb that is far too long ends at somebody else.
        let limbs: [(BodyPoint, BodyPoint)] = [(.leftShoulder, .leftElbow), (.leftElbow, .leftWrist), (.rightShoulder, .rightElbow), (.rightElbow, .rightWrist), (.leftHip, .leftKnee), (.leftKnee, .leftAnkle), (.rightHip, .rightKnee), (.rightKnee, .rightAnkle)]
        for (from, to) in limbs {
            let looks = sure.compactMap { body in body.picture[from].flatMap { a in body.picture[to].map { simd_distance(a.place, $0.place) } } }.sorted()
            guard looks.count >= 3 else { continue }
            let most = looks[looks.count * 9 / 10] * 1.25
            for i in tracks[track].seen.indices where tracks[track].seen[i].time > start && tracks[track].seen[i].time < end {
                if let a = tracks[track].seen[i].picture[from], let b = tracks[track].seen[i].picture[to], simd_distance(a.place, b.place) > most { tracks[track].seen[i].picture[to] = nil }
            }
        }
    }

    /// Pixels a second over the last moments.
    private func heading(_ track: Int) -> SIMD2<Double> {
        let seen = tracks[track].seen.filter { !$0.picture.isEmpty }
        guard let last = seen.last, let first = seen.last(where: { last.time - $0.time >= 0.3 }) ?? seen.first, last.time > first.time else { return .zero }
        return (Self.middle(last) - Self.middle(first)) / (last.time - first.time)
    }

    private mutating func put(_ body: SeenBody, in track: Int) {
        tracks[track].seen.append(body)
        tracks[track].weight += max(Self.height(body.picture), 1)
        guard body.picture.values.filter({ $0.trust > 0.2 }).count >= 5 else { return }
        if let last = tracks[track].sight, body.time > last.time {
            let ways = body.picture.compactMap { point, spot in last.picture[point].flatMap { min($0.trust, spot.trust) > 0.2 ? spot.place - $0.place : nil } }
            if ways.count >= 3 {
                let now = SIMD2(MotionTransfer.median(ways.map(\.x)), MotionTransfer.median(ways.map(\.y))) / (body.time - last.time)
                tracks[track].speed += (now - tracks[track].speed) * 0.3
            }
        }
        tracks[track].sight = body
    }

    private var best: Int? { tracks.indices.max { tracks[$0].weight < tracks[$1].weight } }
    var main: [SeenBody] { best.map { tracks[$0].seen } ?? [] }
    /// A wrong sight in a picture or two is nobody.
    var hasOthers: Bool { tracks.indices.contains { $0 != best && tracks[$0].seen.count >= 8 } }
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
    /// Somebody else was in the video too. The move is of the person who was seen longest and largest.
    public let others: Bool

    public init(name: String, start: Double, end: Double, rate: Double, size: SIMD2<Double>, pictures: Int, seen: [SeenBody], previews: [Preview], others: Bool = false) {
        self.name = name
        self.start = start
        self.end = end
        self.rate = rate
        self.size = size
        self.pictures = pictures
        self.seen = seen
        self.previews = previews
        self.others = others
        let spots = seen.flatMap { $0.picture.values.filter { $0.trust > 0.3 }.map(\.place) }, whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        guard let first = spots.first, size.x > 0, size.y > 0 else { focus = whole; return }
        let low = spots.reduce(first) { simd_min($0, $1) }, high = spots.reduce(first) { simd_max($0, $1) }
        // Head, hands and shoes reach beyond the joints.
        let room = max(high.x - low.x, high.y - low.y) * 0.2
        let from = simd_clamp((low - room) / size, .zero, .one), to = simd_clamp((high + room) / size, .zero, .one)
        focus = to.x - from.x > 0.05 && to.y - from.y > 0.05 ? CGRect(x: from.x, y: 1 - to.y, width: to.x - from.x, height: to.y - from.y) : whole
    }

    /// How much of the picture's height the person usually fills.
    var tall: Double { MotionTransfer.median(seen.filter { !$0.picture.isEmpty }.map { PeopleSeen.height($0.picture) }) / max(size.y, 1) }

    /// What would make the move better, or nil when the video is fine.
    public var advice: String? {
        let sure = seen.filter { !$0.picture.isEmpty }
        guard !sure.isEmpty else { return nil }
        func share(_ points: [BodyPoint]) -> Double { Double(sure.filter { body in points.contains { (body.picture[$0]?.trust ?? 0) > 0.15 } }.count) / Double(sure.count) }
        // First, or somebody far away would be told to step back.
        if tall < 0.12 { return "The person is very small in the picture. Step closer for a better move." }
        if share([.leftAnkle, .rightAnkle, .leftKnee, .rightKnee]) < 0.5 { return "The legs are out of the picture, so they are guessed. Step back until head and feet can be seen." }
        if share([.leftAnkle, .rightAnkle]) < 0.4 { return "The feet can hardly be seen, so they are guessed." }
        return nil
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
        let used = seen.filter { $0.time >= part.lowerBound - 1e-6 && $0.time <= part.upperBound + 1e-6 }
        do { return try VideoMotion.motion(from: used, name: name, cancelled: cancelled) } catch let error as PolyCoreError {
            // The whole body may well be in view, only too far away.
            guard used.contains(where: { !$0.picture.isEmpty }), tall < 0.2 else { throw error }
            throw PolyCoreError.invalidOperation("The person is too small in this video to be followed. Step closer, so that they fill at least half of the picture's height.")
        }
    }
}
