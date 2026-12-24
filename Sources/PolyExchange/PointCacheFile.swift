import Foundation
import PolyCore
import PolyEvaluation
import PolyGeometry
import simd

/// Point cache files hold the place of every point of one mesh for every frame. PC2 and MDD are the two common kinds.
/// They are read and written frame by frame, so a long file never has to fit in memory.
public enum PointCacheFile {
    public enum Format: String, CaseIterable, Sendable {
        case pc2, mdd

        public init?(url: URL) { self.init(rawValue: url.pathExtension.lowercased()) }
    }

    /// Which way is up in the file. Neither kind of file says so itself.
    public enum Axes: String, CaseIterable, Sendable { case automatic, yUp, zUp }

    public struct Header: Equatable, Sendable {
        public let points: Int
        public let frames: Int
        /// Seconds of the first frame, and frames per second.
        public let start: Double
        public let fps: Double
        let offset: UInt64
        /// The frames of the file are not evenly spaced.
        public let isUneven: Bool
    }

    public struct Loaded: Sendable {
        public let cache: MeshCache
        /// The choice that was made, never `automatic`.
        public let axes: Axes
        public let warnings: [String]
    }

    // MARK: - Reading

    /// `fps` is the rate of the project. PC2 files count in frames and do not say how long one lasts.
    public static func header(of url: URL, fps: Double) throws -> Header {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try header(file, format(url), fps: fps, name: url.lastPathComponent)
    }

    private static func format(_ url: URL) throws -> Format {
        guard let format = Format(url: url) else { throw ExchangeError.invalidInput("Choose a .pc2 or .mdd point cache.") }
        return format
    }

    private static func header(_ file: FileHandle, _ format: Format, fps: Double, name: String) throws -> Header {
        func damaged(_ detail: String) -> ExchangeError { .invalidInput("‘\(name)’ is not a complete \(format.rawValue.uppercased()) point cache. \(detail)") }
        let size = try file.seekToEnd()
        try file.seek(toOffset: 0)
        let head = try file.read(upToCount: 32) ?? Data()
        let points: Int, frames: Int, offset: UInt64
        var start = 0.0, rate = fps, isUneven = false
        switch format {
        case .pc2:
            guard head.count == 32, head.prefix(12) == Data("POINTCACHE2\0".utf8), integer(head, 12, big: false) == 1 else { throw damaged("Its header is not known.") }
            (points, frames, offset) = (integer(head, 16, big: false), integer(head, 28, big: false), 32)
            let first = Double(real(head, 20, big: false)), step = Double(real(head, 24, big: false))
            guard first.isFinite, abs(first) <= 1_000_000, step.isFinite, step > 0, (0.001...100_000).contains(fps / step) else { throw damaged("Its timing cannot be used.") }
            (start, rate) = (first / fps, fps / step)
        case .mdd:
            guard head.count >= 8 else { throw damaged("It is too short.") }
            (frames, points) = (integer(head, 0, big: true), integer(head, 4, big: true))
            guard (1...PhysicsWorld.maximumFrames).contains(frames) else { throw damaged("It says it has \(frames) frames. Files with 1 to 10,000 frames can be used.") }
            offset = 8 + UInt64(frames) * 4
            try file.seek(toOffset: 8)
            let bytes = try file.read(upToCount: frames * 4) ?? Data()
            guard bytes.count == frames * 4 else { throw damaged("It ends early.") }
            let times = (0..<frames).map { Double(real(bytes, $0 * 4, big: true)) }
            guard times.allSatisfy(\.isFinite), zip(times, times.dropFirst()).allSatisfy({ $0 < $1 }), abs(times[0]) <= 1_000_000 else { throw damaged("Its times are out of order.") }
            start = times[0]
            if frames > 1 {
                rate = Double(frames - 1) / (times[frames - 1] - times[0])
                // Times are stored with limited precision, so whole rates come back slightly off.
                if abs(rate - rate.rounded()) < rate * 1e-4 { rate = rate.rounded() }
                isUneven = times.enumerated().contains { abs($1 - times[0] - Double($0) / rate) > 0.1 / rate }
            }
            guard (0.001...100_000).contains(rate) else { throw damaged("Its timing cannot be used.") }
        }
        guard (1...PhysicsWorld.maximumFrames).contains(frames) else { throw damaged("It says it has \(frames) frames. Files with 1 to 10,000 frames can be used.") }
        guard (1...4_000_000).contains(points) else { throw damaged("It says it has \(points) points. Files with 1 to 4,000,000 points can be used.") }
        guard size == offset + UInt64(frames) * UInt64(points) * 12 else {
            throw damaged(size < offset + UInt64(frames) * UInt64(points) * 12 ? "It ends early, so it may not have finished copying." : "It is longer than its header says.")
        }
        return Header(points: points, frames: frames, start: start, fps: rate, offset: offset, isUneven: isUneven)
    }

    /// Reads the motion for a mesh that has the same points in the same order.
    public static func load(_ url: URL, onto mesh: MeshHandle, named object: String, fps: Double, axes: Axes = .automatic,
                            progress: (Double) -> Void = { _ in }) throws -> Loaded {
        let format = try format(url), file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let head = try header(file, format, fps: fps, name: url.lastPathComponent)
        guard head.points == mesh.vertexCount else {
            throw ExchangeError.invalidInput("‘\(url.lastPathComponent)’ moves \(head.points.formatted()) point\(head.points == 1 ? "" : "s"), but ‘\(object)’ has \(mesh.vertexCount.formatted()). Choose the mesh that the file was made with.")
        }
        var recorder = try MeshMotion.Recorder(mesh: mesh, frameCount: head.frames, onDisk: true), choice = axes
        try file.seek(toOffset: head.offset)
        for frame in 0..<head.frames {
            try Task.checkCancellation()
            // Foundation hands out temporary buffers here, which would otherwise pile up.
            try autoreleasepool {
                guard let bytes = try file.read(upToCount: head.points * 12), bytes.count == head.points * 12 else {
                    throw ExchangeError.invalidInput("‘\(url.lastPathComponent)’ ends early, so it may not have finished copying.")
                }
                var points = bytes.withUnsafeBytes { raw in
                    (0..<head.points).map { i -> SIMD3<Double> in
                        func value(_ axis: Int) -> Double {
                            let bits = raw.loadUnaligned(fromByteOffset: i * 12 + axis * 4, as: UInt32.self)
                            return Double(Float(bitPattern: format == .mdd ? UInt32(bigEndian: bits) : UInt32(littleEndian: bits)))
                        }
                        return SIMD3(value(0), value(1), value(2))
                    }
                }
                guard points.allSatisfy(\.isFinite) else { throw ExchangeError.invalidInput("‘\(url.lastPathComponent)’ has points without a place in frame \(frame + 1).") }
                if choice == .automatic { choice = nearest(points, mesh) }
                if choice == .zUp { for i in points.indices { points[i] = SIMD3(points[i].x, points[i].z, -points[i].y) } }
                try recorder.append(points)
            }
            progress(Double(frame + 1) / Double(head.frames))
        }
        let motion = try recorder.motion(fps: head.fps, startFrame: 0)
        return Loaded(cache: MeshCache(motion: motion, name: url.lastPathComponent, delay: head.start), axes: choice,
                      warnings: head.isUneven ? ["The frames in ‘\(url.lastPathComponent)’ are not evenly spaced. They play at an even pace of \(head.fps.formatted(.number.precision(.fractionLength(0...3)))) frames per second."] : [])
    }

    /// The first frame usually looks like the mesh itself, which shows which way is up.
    private static func nearest(_ points: [SIMD3<Double>], _ mesh: MeshHandle) -> Axes {
        let rest = withExtendedLifetime(mesh) { mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) } }
        // Without the middle, so that a character that starts elsewhere is still recognized.
        func centered(_ list: [SIMD3<Double>]) -> [SIMD3<Double>] {
            let middle = list.reduce(.zero, +) / Double(max(1, list.count))
            return list.map { $0 - middle }
        }
        let wanted = centered(rest), found = centered(points)
        let same = zip(wanted, found).reduce(0) { $0 + simd_distance_squared($1.0, $1.1) }
        let turned = zip(wanted, found).reduce(0) { $0 + simd_distance_squared($1.0, SIMD3($1.1.x, $1.1.z, -$1.1.y)) }
        return turned < same * 0.999 ? .zUp : .yUp
    }

    private static func integer(_ data: Data, _ offset: Int, big: Bool) -> Int {
        let bits = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: Int32.self) }
        return Int(big ? Int32(bigEndian: bits) : Int32(littleEndian: bits))
    }

    private static func real(_ data: Data, _ offset: Int, big: Bool) -> Float { Float(bitPattern: UInt32(bitPattern: Int32(integer(data, offset, big: big)))) }

    // MARK: - Writing

    /// Writes the motion of a recording. The file appears only when it is complete.
    public static func write(_ recording: MotionRecording, to url: URL, zUp: Bool = false, progress: (Double) -> Void = { _ in }) throws {
        let format = try format(url), big = format == .mdd, frames = recording.frames, fps = recording.clip.preciseFPS
        var head = Data()
        func add(_ value: Int, to data: inout Data) { withUnsafeBytes(of: big ? Int32(value).bigEndian : Int32(value).littleEndian) { data.append(contentsOf: $0) } }
        func add(_ value: Double, to data: inout Data) {
            let bits = Float(value).bitPattern
            withUnsafeBytes(of: big ? bits.bigEndian : bits.littleEndian) { data.append(contentsOf: $0) }
        }
        switch format {
        case .pc2:
            head.append(Data("POINTCACHE2\0".utf8))
            add(1, to: &head)
            add(recording.mesh.vertexCount, to: &head)
            add(Double(frames.lowerBound), to: &head)
            add(1.0, to: &head)
            add(frames.count, to: &head)
        case .mdd:
            add(frames.count, to: &head)
            add(recording.mesh.vertexCount, to: &head)
            for frame in frames { add(Double(frame) / fps, to: &head) }
        }
        let partial = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).partial")
        guard FileManager.default.createFile(atPath: partial.path, contents: head) else { throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: url.path]) }
        defer { try? FileManager.default.removeItem(at: partial) }
        let file = try FileHandle(forWritingTo: partial)
        defer { try? file.close() }
        try file.seekToEnd()
        try recording.forEachFrame { frame, points in
            var words = [UInt32]()
            words.reserveCapacity(points.count * 3)
            for point in points {
                let place = SIMD3<Float>(zUp ? SIMD3(point.x, -point.z, point.y) : point)
                guard place.x.isFinite, place.y.isFinite, place.z.isFinite else { throw ExchangeError.invalidInput("A point is too far away to be stored in frame \(frame).") }
                for axis in 0..<3 { words.append(big ? place[axis].bitPattern.bigEndian : place[axis].bitPattern.littleEndian) }
            }
            try words.withUnsafeBytes { try file.write(contentsOf: $0) }
            progress(Double(frame - frames.lowerBound + 1) / Double(frames.count))
        }
        try file.synchronize()
        if FileManager.default.fileExists(atPath: url.path) { _ = try FileManager.default.replaceItemAt(url, withItemAt: partial) } else { try FileManager.default.moveItem(at: partial, to: url) }
    }
}
