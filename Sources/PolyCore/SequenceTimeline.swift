import Foundation

public struct SequenceError: LocalizedError, Sendable {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

public enum SequenceMediaKind: String, Codable, Hashable, Sendable, CaseIterable {
    case still, movie, imageSequence, sound, drawing, scene
}

/// External media is resolved relative to the edit, never relative to the
/// application's current directory. A sequence path contains one {frame} token.
public struct SequenceAsset: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public var kind: SequenceMediaKind
    public var path: String
    public var frameRate: RationalRate?
    public var firstFrame: Int
    public init(_ path: String, kind: SequenceMediaKind, rate: RationalRate? = nil, firstFrame: Int = 0,
                id: UUID = UUID()) {
        self.id = id
        self.kind = kind
        self.path = path
        self.frameRate = rate
        self.firstFrame = firstFrame
    }

    public func url(root: URL, index: Int = 0) throws -> URL {
        guard !path.isEmpty, !path.utf8.contains(0), !path.contains("://"),
              (0...100_000_000).contains(index), (0...10_000_000).contains(firstFrame) else {
            throw SequenceError("Invalid local media reference or frame.")
        }
        let filename = path.replacingOccurrences(of: "{frame}", with: String(format: "%04d", index + firstFrame))
        return mediaURL(filename, in: root)
    }
}

public enum SequenceSource: Codable, Hashable, Sendable {
    case asset(UUID)
    case nested(UUID)
    case title(String, color: SIMD4<Float>, size: Float)
    case solid(SIMD4<Float>)
}

public struct SequenceMarker: Codable, Hashable, Sendable {
    public var frame: Int
    public var name: String
    public init(_ frame: Int, _ name: String) { self.frame = frame; self.name = name }
}

public struct SequenceKey: Codable, Hashable, Sendable {
    public var frame: Int
    public var value: Double
    public init(_ frame: Int, _ value: Double) { self.frame = frame; self.value = value }
}

public enum SequenceParameter: String, Codable, Hashable, Sendable, CaseIterable {
    case opacity, exposure, gain, pan, x, y, scale, rotation
}

public enum SequenceTransition: String, Codable, Sendable, Hashable, CaseIterable {
    case dissolve, wipe
}

/// Fit adds transparent margins. Fill crops equally about the source center.
/// A missing setting preserves the original per-axis stretch for v1 edits.
public enum SequenceFraming: String, Codable, Sendable, CaseIterable {
    case stretch, fit, fill
}

public struct SequenceStrip: Codable, Hashable, Sendable, Identifiable {
    public private(set) var id: UUID
    public var name: String
    public var source: SequenceSource
    public var channel: Int
    public var start, duration: Int
    public var sourceIn: Int = 0
    public var speed: RationalRate?
    public var muted = false
    public var gain = 1.0
    public var pan = 0.0
    public var opacity = 1.0
    public var exposure = 0.0
    public var translation = SIMD2<Double>.zero
    public var framing: SequenceFraming?
    public var scale = 1.0
    public var rotation = 0.0
    public var fadeIn = 0, fadeOut = 0
    public var transition = SequenceTransition.dissolve
    public var curves: [String: [SequenceKey]] = [:]
    /// The offset into the original edit preserves subframe speed and fade
    /// phase after a split, including fractional sound sample boundaries.
    public var trimOffset = 0
    public var originalDuration: Int?
    public var end: Int { Int(clamping: Int128(start) + Int128(duration)) }

    public init(_ name: String, source: SequenceSource, start: Int, duration: Int,
                channel: Int = 1, id: UUID = UUID()) {
        self.id = id
        self.name = name
        self.source = source
        self.start = start
        self.duration = duration
        self.channel = channel
    }

    public func value(_ parameter: SequenceParameter, at local: Double) -> Double {
        if let keys = curves[parameter.rawValue], var previous = keys.first {
            if local <= Double(previous.frame) { return previous.value }
            for key in keys.dropFirst() {
                if local <= Double(key.frame) {
                    let t = (local - Double(previous.frame)) / Double(key.frame - previous.frame)
                    return previous.value + (key.value - previous.value) * t
                }
                previous = key
            }
            return previous.value
        }
        switch parameter {
        case .opacity: return opacity
        case .exposure: return exposure
        case .gain: return gain
        case .pan: return pan
        case .x: return translation.x
        case .y: return translation.y
        case .scale: return scale
        case .rotation: return rotation
        }
    }

    public func envelope(at local: Double) -> Double {
        let length = originalDuration ?? duration
        let up = fadeIn == 0 ? 1 : local / Double(fadeIn)
        let down = fadeOut == 0 ? 1 : (Double(length)-local) / Double(fadeOut)
        return min(1, max(0,min(up,down)))
    }

    /// A source frame remains on screen until the next source frame starts.
    /// Do not accumulate rounded durations when rates differ.
    public func sourceFrame(at frame: Int, timelineRate: RationalRate, mediaRate: RationalRate? = nil) throws -> Int {
        guard (0...10_000_000).contains(frame), start <= frame, frame < end else {
            throw SequenceError("Frame lies outside this strip.")
        }
        let local = frame - start + trimOffset, src = mediaRate ?? timelineRate
        let numerator = Int128(local) * Int128(speed?.numerator ?? 1) * Int128(timelineRate.denominator)
            * Int128(src.numerator)
        let denominator = Int128(speed?.denominator ?? 1) * Int128(timelineRate.numerator) * Int128(src.denominator)
        let result = Int128(sourceIn) + numerator / denominator
        guard (0...100_000_000).contains(result) else { throw SequenceError("Source frame exceeds the media limit.") }
        return Int(result)
    }

    public mutating func trim(to interval: Range<Int>) throws {
        guard interval.lowerBound >= start, interval.upperBound <= end, !interval.isEmpty else {
            throw SequenceError("Trim must remain inside the strip.")
        }
        originalDuration = originalDuration ?? duration
        trimOffset += interval.lowerBound - start
        start = interval.lowerBound
        duration = interval.count
    }

    public mutating func split(at frame: Int) throws -> Self {
        guard frame > start && frame < end else { throw SequenceError("Choose an interior cut frame.") }
        var left = self
        try left.trim(to: start..<frame)
        var right = self
        try right.trim(to: frame..<end)
        right.id = UUID()
        self = left
        return right
    }
}

public struct SequenceEdit: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public var name: String
    public var duration: Int
    public var strips: [SequenceStrip]
    public var markers: [SequenceMarker]
    public init(name: String, duration: Int, strips: [SequenceStrip] = [], markers: [SequenceMarker] = [],
                id: UUID = UUID()) {
        self.id = id
        self.name = name
        self.duration = duration
        self.strips = strips
        self.markers = markers
    }

    public func snapped(_ frame: Int, tolerance: Int = 5) -> Int {
        guard (0...10_000_000).contains(frame) else { return frame }
        let points = [0,duration] + markers.map(\.frame) + strips.flatMap { [$0.start, $0.end] }
        return points.filter { abs($0-frame) <= tolerance }.min {
            (abs($0-frame), $0) < (abs($1-frame), $1)
        } ?? frame
    }

    /// Remove a time range from every channel and close the resulting gap.
    public mutating func rippleDelete(_ range: Range<Int>) throws {
        guard range.lowerBound >= 0, range.upperBound <= duration,
              !range.isEmpty, range.count < duration else { throw SequenceError("Invalid ripple range.") }
        var revised = [SequenceStrip]()
        for var strip in strips {
            if strip.end <= range.lowerBound { revised.append(strip); continue }
            if strip.start < range.lowerBound {
                let rest = try strip.split(at: range.lowerBound)
                revised.append(strip)
                strip = rest
            }
            guard strip.end > range.upperBound else { continue }
            if strip.start < range.upperBound { try strip.trim(to: range.upperBound..<strip.end) }
            strip.start -= range.count
            revised.append(strip)
        }
        strips = revised
        duration -= range.count
        markers = markers.compactMap { point in
            if range.contains(point.frame) { return nil }
            return point.frame < range.lowerBound ? point : SequenceMarker(point.frame-range.count,point.name)
        }
    }
}

public struct SequenceTimeline: Codable, Hashable, Sendable {
    public var formatVersion = 1
    public var width, height: Int
    public var rate: RationalRate
    public var timecodeStart: Int = 0
    public var assets: [SequenceAsset]
    public var root: SequenceEdit
    public var nested: [SequenceEdit]

    public init(width: Int, height: Int, rate: RationalRate, root: SequenceEdit,
                assets: [SequenceAsset] = [], nested: [SequenceEdit] = []) {
        self.width = width
        self.height = height
        self.rate = rate
        self.root = root
        self.assets = assets
        self.nested = nested
    }

    public func timecode(_ frame: Int) -> String {
        let fps = max(1,Int(rate.value.rounded()))
        let n = max(0,Int(clamping: Int128(frame) + Int128(timecodeStart)))
        return String(format: "%02d:%02d:%02d:%02d", n/(3600*fps), n/(60*fps)%60, n/fps%60, n%fps)
    }

    public mutating func relink(_ id: UUID, to path: String) throws {
        guard let i = assets.firstIndex(where: { $0.id == id }) else { throw SequenceError("Unknown media ID.") }
        var candidate = self
        candidate.assets[i].path = path
        try candidate.validate()
        self = candidate
    }

    /// Keep an exported edit reopenable beside the movie after moving the
    /// edit JSON away from its original media root.
    /// An untitled edit has no stable destination yet. Resolve its media
    /// now, before a first save can change the working directory.
    public func rebased(from base: URL, to destination: URL?) throws -> Self {
        try validate()
        var copy = self
        for (i, asset) in assets.enumerated() {
            copy.assets[i].path = relativeMediaPath(asset.path, from: base, to: destination)
        }
        try copy.validate()
        return copy
    }

    public func encoded() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys,.withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    public static func load(_ url: URL) throws -> Self {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey,.fileSizeKey])
        guard info.isRegularFile == true, let bytes = info.fileSize, bytes <= 16<<20 else {
            throw SequenceError("Choose a local sequence file no larger than 16 MiB.")
        }
        let value = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        try value.validate()
        return value
    }
}

// The caller supplies a directory even if Foundation inferred a file URL
// before that directory existed. Never drop its last component.
private func mediaURL(_ path: String, in directory: URL) -> URL {
    let base = directory.hasDirectoryPath ? directory : URL(fileURLWithPath: directory.path, isDirectory: true)
    return URL(fileURLWithPath: path, relativeTo: base).absoluteURL.standardizedFileURL
}

private func relativeMediaPath(_ path: String, from base: URL, to destination: URL?) -> String {
    let address = mediaURL(path, in: base)
    guard let destination else { return address.path }
    let source = address.pathComponents
    let directory = destination.standardizedFileURL.pathComponents
    let common = zip(directory, source).prefix { $0 == $1 }.count
    let relative = Array(repeating: "..", count: directory.count - common) + source.dropFirst(common)
    return relative.joined(separator: "/")
}

public extension DocumentSnapshot {
    /// Resolve against the old package before changing the base. The writer acts
    /// on a copy. History adopts the same change only after a successful save.
    /// A recovered copy is untitled, so use absolute references until its next save.
    mutating func relocatePackage(to destination: URL?) {
        let original = packageURL
        packageURL = destination
        guard let original else { return }
        let old = original.deletingLastPathComponent()
        let new = destination?.deletingLastPathComponent()
        guard old.standardizedFileURL.path != new?.standardizedFileURL.path else { return }
        for i in libraryLinks.indices where !libraryLinks[i].packed && !libraryLinks[i].path.hasPrefix("/") {
            libraryLinks[i].path = relativeMediaPath(libraryLinks[i].path, from: old, to: new)
        }
        if var timeline = sequenceTimeline {
            for i in timeline.assets.indices where !timeline.assets[i].path.hasPrefix("/") {
                timeline.assets[i].path = relativeMediaPath(timeline.assets[i].path, from: old, to: new)
            }
            sequenceTimeline = timeline
        }
    }
}
