import Foundation
import simd

/// Points of a mesh for every frame, read from a file or recorded from the object itself.
/// While it plays, the points take the place of the object's bones and shape keys. Modifiers still run on top.
public struct MeshCache: Hashable, Sendable {
    public var motion: MeshMotion
    /// Where the points came from, such as a file name.
    public var name: String
    public var isPlaying: Bool
    /// Seconds before the motion starts.
    public var delay: Double
    public var speed: Double
    /// Starts again at the end. Otherwise the last frame holds.
    public var repeats: Bool

    public init(motion: MeshMotion, name: String, isPlaying: Bool = true, delay: Double = 0, speed: Double = 1, repeats: Bool = false) {
        self.motion = motion
        self.name = name
        self.isPlaying = isPlaying
        self.delay = delay
        self.speed = speed
        self.repeats = repeats
    }

    public func validate() throws {
        guard name.utf8.count <= 1024, delay.isFinite, abs(delay) <= 1_000_000, (0.001...1000).contains(speed) else {
            throw PolyCoreError.invalidOperation("Use a speed between 0.001 and 1,000 and a start within a million seconds.")
        }
    }

    /// The first and last second at which the motion does something new.
    public var span: ClosedRange<Double> {
        let first = Double(motion.startFrame) / motion.fps, last = Double(motion.startFrame + motion.frameCount - 1) / motion.fps
        return delay + first / speed...delay + last / speed
    }

    /// The frame of the motion that shows at a time of the project.
    public func place(at seconds: Double) -> Double {
        var frame = (seconds - delay) * speed * motion.fps
        // Times are whole ticks, so a whole frame can be off by a little.
        let whole = frame.rounded()
        if abs(frame - whole) <= motion.fps * speed / Double(TimeClock.ticksPerSecond) + abs(frame) * 1e-12 { frame = whole }
        let first = Double(motion.startFrame), length = Double(motion.frameCount - 1)
        if repeats, length > 0, frame > first { frame = first + (frame - first) - ((frame - first) / length).rounded(.down) * length }
        return max(first, min(first + length, frame))
    }
}

/// What moves the points of an object at one time.
public struct PointMotion: Sendable {
    public let motion: MeshMotion
    /// Set when the points come from a cache, which also stands in for bones and shape keys.
    public let cache: MeshCache?

    public func place(at seconds: Double) -> Double { cache?.place(at: seconds) ?? seconds * motion.fps }
    public var span: ClosedRange<Double> {
        cache?.span ?? Double(motion.startFrame) / motion.fps...Double(motion.startFrame + motion.frameCount - 1) / motion.fps
    }
}

extension DocumentSnapshot {
    /// Solved physics comes first, then a cache that plays.
    public func pointMotion(for object: ObjectID, clipID: ClipID?) -> PointMotion? {
        if let solved = meshMotion(for: object, clipID: clipID) { return PointMotion(motion: solved, cache: nil) }
        return meshCaches[object].flatMap { $0.isPlaying ? PointMotion(motion: $0.motion, cache: $0) : nil }
    }

    public func validateMeshCaches() throws {
        for (id, cache) in meshCaches {
            guard objects[id]?.kind.meshData != nil else { throw PolyCoreError.invalidOperation("A motion cache needs a mesh object.") }
            try cache.validate()
        }
    }

    mutating func setMeshCaches(_ caches: [ObjectID: MeshCache?]) throws {
        for (id, cache) in caches {
            if let cache {
                guard let data = objects[id]?.kind.meshData, let mesh = meshes[data.meshID] else { throw PolyCoreError.objectNotFound(id) }
                try cache.validate()
                // Settings may change after the mesh did. New points must fit.
                guard cache.motion == meshCaches[id]?.motion || cache.motion.matches(mesh) else {
                    throw PolyCoreError.invalidOperation("‘\(objects[id]?.name ?? "The mesh")’ has other points than this motion. Use the mesh that the motion was made with.")
                }
            }
            meshCaches[id] = cache
        }
    }
}

/// Large sample data on disk, so that the system can load and drop parts of it as needed.
public enum MappedSamples {
    /// Data below this size stays in memory.
    static let threshold = 16 << 20

    /// The same bytes, backed by a private temporary file that disappears with them. Falls back to memory when the disk is full.
    public static func store(_ data: Data) -> Data {
        guard data.count >= threshold, let file = try? Writer() else { return data.startIndex == 0 ? data : Data(data) }
        do {
            try file.append(data)
            return try file.finish()
        } catch { return Data(data) }
    }

    final class Writer: @unchecked Sendable {
        private let url: URL
        private let handle: FileHandle

        init() throws {
            url = FileManager.default.temporaryDirectory.appendingPathComponent("MacPoly-\(UUID().uuidString).samples")
            guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
            handle = try FileHandle(forWritingTo: url)
        }

        deinit { try? handle.close(); try? FileManager.default.removeItem(at: url) }

        func append(_ data: Data) throws { try handle.write(contentsOf: data) }

        /// The mapping outlives the file's name, which goes at once so that not even a crash leaves the file behind.
        func finish() throws -> Data {
            try handle.close()
            let data = try Data(contentsOf: url, options: .alwaysMapped)
            try FileManager.default.removeItem(at: url)
            return data
        }
    }
}

public extension MeshCache {
    /// Puts the motion on an object. A scene without an animation gets one that is as long, so that there is something to play.
    func command(for objectID: ObjectID, in scene: DocumentSnapshot) -> DocumentCommand {
        let set = DocumentCommand.setMeshCaches([objectID: self])
        guard scene.renderSettings.activeClipID.flatMap({ scene.clips[$0] }) == nil, scene.clips.isEmpty else { return .batch(commands: [set], label: "Play Recorded Motion") }
        let rate = min(TimeClock.maxFPS, max(TimeClock.minFPS, Int(motion.fps.rounded()))), limit = 1_000_000.0
        let first = Int(max(-limit, min(limit, (span.lowerBound * Double(rate)).rounded(.down)))), last = Int(max(-limit, min(limit, (span.upperBound * Double(rate)).rounded(.up))))
        let clip = AnimationClip(name: "Motion", fps: rate, startFrame: first, endFrame: max(first + 1, last))
        return .batch(commands: [set, .createClip(clip: clip)], label: "Play Recorded Motion")
    }
}
