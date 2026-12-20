import Darwin
import Foundation
import PolyCore

/// Every retained chunk is a complete, independently decodable snapshot.
/// Periodic checkpoints survive eviction ahead of transient scrub frames.
public struct SimulationChunk: Codable, Sendable, Equatable {
    public let frame: Int
    public let isCheckpoint: Bool
    public let dependencyChain: String
    public let checksum: String
    public let byteCount: Int
    public var filename: String { "simulation-v1-\(frame)-\(checksum).chunk" }
}

public struct SimulationManifest: Codable, Sendable, Equatable {
    public let version: Int
    public let identity: SimulationIdentity
    public let options: SimulationBakeOptions
    public fileprivate(set) var chunks: [SimulationChunk]

    public var payloadBytes: Int { chunks.reduce(0) { $0 + $1.byteCount } }

    fileprivate func validate() throws {
        try options.validate()
        try checkIdentity(identity)
        guard version == 1, chunks.count <= 65_536 else {
            throw SimulationCacheError("Unsupported or oversized simulation cache manifest.")
        }
        var previous = -1
        for chunk in chunks {
            guard (0...10_000_000).contains(chunk.frame), chunk.frame > previous,
                  chunk.isCheckpoint == (chunk.frame % options.checkpointInterval == 0),
                  (1...SimulationCache.maximumChunkBytes).contains(chunk.byteCount),
                  validDigest(chunk.dependencyChain), validDigest(chunk.checksum) else {
                throw SimulationCacheError("Invalid simulation chunk index. Clear this cache and rebake from frame zero.")
            }
            previous = chunk.frame
        }
    }
}

private func validDigest(_ value: String) -> Bool {
    value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
}

private func checkIdentity(_ value: SimulationIdentity) throws {
    guard value.version > 0,
          [value.solver, value.settings, value.topology].allSatisfy({ !$0.isEmpty && $0.utf8.count <= 4096 }) else {
        throw SimulationCacheError("Supply a versioned solver identity and stable topology and settings digests.")
    }
}

/// One content-addressed timeline per directory. An exclusive advisory lock
/// serializes mutations across windows and worker processes. Reader locks
/// protect every page of the requested chunk from concurrent eviction.
public final class SimulationCache: Sendable {
    public let directory: URL
    public let diskQuotaBytes: Int
    public let resourceBroker: ResourceBroker
    public static let maximumChunkBytes = 512 << 20
    private static let maximumManifestBytes = 32 << 20
    private var index: URL { directory.appendingPathComponent("simulation-v1.json") }

    public init(directory: URL, diskQuotaBytes: Int = 4 << 30, resourceBroker: ResourceBroker = .shared) throws {
        guard directory.isFileURL, diskQuotaBytes > 0 else {
            throw SimulationCacheError("Use a local cache directory and a positive disk quota.")
        }
        self.directory = directory.standardizedFileURL
        self.diskQuotaBytes = diskQuotaBytes
        self.resourceBroker = resourceBroker
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    private func locked<T>(_ writing: Bool, _ body: () throws -> T) throws -> T {
        let fd = open(directory.path, O_DIRECTORY | O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw SimulationCacheError("Unable to open simulation cache directory.") }
        defer { close(fd) }
        guard flock(fd, (writing ? LOCK_EX : LOCK_SH) | LOCK_NB) == 0 else {
            throw SimulationCacheError("Simulation cache is in use. Retry when its current operation finishes.")
        }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }

    private func blob(_ url: URL, maximum: Int) throws -> Data? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        if fd < 0, errno == ENOENT { return nil }
        guard fd >= 0 else { throw SimulationCacheError("Unable to open \(url.lastPathComponent).") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size > 0,
              info.st_size <= maximum else {
            throw SimulationCacheError("Invalid size or format for \(url.lastPathComponent).")
        }
        let n = Int(info.st_size)
        let lease = try resourceBroker.acquire(.init(cpuScratchBytes: n))
        defer { lease.release() }
        guard let data = try handle.read(upToCount: n), data.count == n else {
            throw SimulationCacheError("Short simulation cache read.")
        }
        return data
    }

    private func openIndex() throws -> (SimulationManifest,Int)? {
        guard let data = try blob(index, maximum: Self.maximumManifestBytes) else { return nil }
        let manifest: SimulationManifest
        do { manifest = try JSONDecoder().decode(SimulationManifest.self, from: data) }
        catch { throw SimulationCacheError("Unreadable simulation manifest. Clear this cache and rebake from frame zero.") }
        try manifest.validate()
        return (manifest, data.count)
    }

    public func inspect() throws -> SimulationManifest? { try locked(false) { try openIndex()?.0 } }

    /// Delete only generated payload names. Unrelated files and subdirectories
    /// are never traversed, even during recovery from an unreadable index.
    private func sweep(keeping chunks: [SimulationChunk]) throws {
        let keep = Set(chunks.map(\.filename))
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for file in files {
            let name = file.lastPathComponent
            guard !keep.contains(name), name.hasPrefix("simulation-v1-"), name.hasSuffix(".chunk") else { continue }
            let fields = name.dropFirst("simulation-v1-".count).dropLast(".chunk".count).split(separator: "-")
            guard fields.count == 2, let frame = Int(fields[0]), frame >= 0, validDigest(String(fields[1])) else { continue }
            if unlink(file.path) != 0 && errno != ENOENT { throw SimulationCacheError("Could not evict cache frame \(frame).") }
        }
    }

    public func clear() throws {
        try locked(true) {
            if unlink(index.path) != 0 && errno != ENOENT { throw SimulationCacheError("Cannot clear simulation manifest.") }
            try sweep(keeping: [])
        }
    }

    public func invalidate(from frame: Int) throws {
        try locked(true) {
            guard frame >= 0 else { throw SimulationCacheError("Invalid simulation frame.") }
            guard var manifest = try openIndex()?.0 else { return }
            manifest.chunks.removeAll { $0.frame >= frame }
            try SimulationIdentity.encode(manifest).write(to: index, options: .atomic)
            try sweep(keeping: manifest.chunks)
        }
    }

    private func chunkData(_ chunk: SimulationChunk) throws -> Data {
        guard let data = try blob(directory.appendingPathComponent(chunk.filename), maximum: chunk.byteCount),
              data.count == chunk.byteCount, SimulationIdentity.hash(data) == chunk.checksum else {
            throw SimulationCacheError("Missing or damaged frame \(chunk.frame). Rebake through the requested frame.")
        }
        return data
    }

    private func key<S: SimulationSolver>(_ solver: S, _ frame: Int, _ options: SimulationBakeOptions) throws -> SimulationIdentity {
        guard (0...10_000_000).contains(frame) else { throw SimulationCacheError("Invalid simulation frame.") }
        try options.validate()
        let identity = try solver.identity
        try checkIdentity(identity)
        return identity
    }

    private struct Link: Encodable {
        let previous: String
        let frame: Int
        let dependencies: [SimulationDependency]
    }

    private func advance<S: SimulationSolver>(_ solver: S, _ previous: String, _ frame: Int) throws -> String {
        let values = try solver.dependencies(at: frame).sorted { $0.id < $1.id }
        guard values.count <= 65_536,
              values.allSatisfy({ !$0.id.isEmpty && !$0.digest.isEmpty && $0.id.utf8.count <= 4096 && $0.digest.utf8.count <= 4096 }),
              zip(values,values.dropFirst()).allSatisfy({ $0.id != $1.id }) else {
            throw SimulationCacheError("Frame \(frame) has invalid or duplicate simulation dependency IDs.")
        }
        return try SimulationIdentity.digest(Link(previous: previous, frame: frame, dependencies: values))
    }

    /// Hold a stable source timeline while a separate derived cache runs.
    /// Validate dependencies in one forward pass rather than rescan every
    /// preceding frame for each read. Check the actual bytes before use.
    func withFrames<S: SimulationSolver,T>(_ solver: S, through frame: Int, options: SimulationBakeOptions,
                                          cancelled: () -> Bool,
                                          _ body: ([SimulationChunk], @Sendable (Int) throws -> S.State) throws -> T) throws -> T {
        try locked(false) {
            let id = try key(solver, frame, options)
            guard let manifest = try openIndex()?.0, manifest.identity == id, manifest.options == options else {
                throw SimulationCacheError("Bake matching base data before computing detail.")
            }
            let chunks = manifest.chunks
            var chain = try SimulationIdentity.digest(SimulationManifest(version: 1, identity: id, options: options, chunks: []))
            for n in 0...frame {
                if cancelled() || Task.isCancelled { throw CancellationError() }
                guard n < chunks.count, chunks[n].frame == n else {
                    throw SimulationCacheError("Missing base frame \(n). Increase the quota, clear the base cache and bake all source frames.")
                }
                chain = try advance(solver, chain, n)
                guard chunks[n].dependencyChain == chain else {
                    throw SimulationCacheError("Base inputs changed at frame \(n). Rebake base data before detail.")
                }
                // Even a complete derivative must not mask a corrupt base.
                _ = try chunkData(chunks[n])
            }
            return try body(chunks) { n in
                guard (0...frame).contains(n) else { throw SimulationCacheError("Outside the validated base range.") }
                return try solver.restore(self.chunkData(chunks[n]))
            }
        }
    }

    /// Random reads validate the cumulative dependencies, then decode only the
    /// requested state. Scrubbing never advances a solver or returns a stale frame.
    public func read<S: SimulationSolver>(_ solver: S, frame: Int,
                                          options: SimulationBakeOptions = .init()) throws -> S.State {
        try locked(false) {
            let identity = try key(solver, frame, options)
            guard let manifest = try openIndex()?.0, manifest.identity == identity, manifest.options == options,
                  let chunk = manifest.chunks.first(where: { $0.frame == frame }) else {
                throw SimulationCacheError("Frame \(frame) is absent or settings changed. Bake through this frame.")
            }
            var chain = try SimulationIdentity.digest(SimulationManifest(version: 1, identity: identity, options: options, chunks: []))
            for n in 0...frame {
                try Task.checkCancellation()
                chain = try advance(solver, chain, n)
            }
            guard chain == chunk.dependencyChain else {
                throw SimulationCacheError("Dependencies changed by frame \(frame). Bake again before reading it.")
            }
            return try solver.restore(chunkData(chunk))
        }
    }
}

extension SimulationCache {
    /// Evict transient scrub frames before periodic checkpoints. A single
    /// bounded pass also handles a much smaller quota on a reopened cache.
    private func fit(_ manifest: inout SimulationManifest, preserving frame: Int) throws -> (Data,[SimulationChunk]) {
        let encoded = try SimulationIdentity.encode(manifest)
        var bytes = manifest.payloadBytes
        var indexSize = encoded.count
        var removed = [SimulationChunk]()
        func fits() -> Bool {
            bytes <= diskQuotaBytes - indexSize && manifest.chunks.count - removed.count <= 65_536 &&
                indexSize <= Self.maximumManifestBytes
        }
        if fits() { return (encoded, []) }
        for checkpoint in [false,true] {
            for chunk in manifest.chunks where chunk.isCheckpoint == checkpoint && chunk.frame != frame {
                if fits() { break }
                bytes -= chunk.byteCount
                indexSize -= try SimulationIdentity.encode(chunk).count + 1
                removed.append(chunk)
            }
        }
        guard fits() else {
            throw SimulationCacheError("Frame \(frame) and its manifest require \(bytes + indexSize) bytes. Increase the disk quota or lower resolution.")
        }
        let evicted = Set(removed.map(\.frame))
        manifest.chunks.removeAll { evicted.contains($0.frame) }
        let result = try SimulationIdentity.encode(manifest)
        guard result.count == indexSize else { throw SimulationCacheError("Inconsistent simulation index size.") }
        return (result, removed)
    }

    /// Future reads first consult the atomically published index. A crash
    /// between files leaves an orphan reclaimed before the next bake.
    private func publish(_ manifest: inout SimulationManifest, _ chunk: SimulationChunk, _ payload: Data,
                         stats: inout SimulationBakeStatistics) throws {
        if let last = manifest.chunks.last, last.frame > chunk.frame {
            let i = manifest.chunks.firstIndex { $0.frame > chunk.frame }!
            manifest.chunks.insert(chunk, at: i)
        } else {
            manifest.chunks.append(chunk)
        }
        let (encoded,removed) = try fit(&manifest,preserving:chunk.frame)
        let bytes = manifest.payloadBytes
        let lease = try resourceBroker.acquire(.init(cpuScratchBytes: encoded.count + payload.count,
                                                      cacheFileBytes: bytes + encoded.count))
        defer { lease.release() }
        // Commit evictions before the next payload to keep the live chunk set
        // within budget. One additional small index is needed for atomic rename.
        if !removed.isEmpty {
            var retained = manifest
            retained.chunks.removeAll { $0.frame == chunk.frame }
            try SimulationIdentity.encode(retained).write(to: index, options: .atomic)
            for drop in removed {
                if unlink(directory.appendingPathComponent(drop.filename).path) != 0 && errno != ENOENT {
                    throw SimulationCacheError("Could not evict cache frame \(drop.frame).")
                }
            }
            stats.evictedFrames += removed.count
        }
        let url = directory.appendingPathComponent(chunk.filename)
        try payload.write(to: url, options: .atomic)
        do { try encoded.write(to: index, options: .atomic) }
        catch {
            _ = unlink(url.path)
            throw error
        }
        stats.diskBytes = bytes + encoded.count
    }

    public func bake<S: SimulationSolver>(_ solver: S, through frame: Int, options: SimulationBakeOptions = .init(),
                                          cancelled: () -> Bool = { false },
                                          progress: (SimulationProgress) -> Void = { _ in }) throws -> SimulationBake<S.State> {
        try locked(true) {
            let began = ProcessInfo.processInfo.systemUptime
            func check() throws {
                if cancelled() || Task.isCancelled { throw CancellationError() }
            }
            try check()
            let identity = try key(solver,frame,options)
            let empty = SimulationManifest(version: 1, identity: identity, options: options, chunks: [])
            var chain = try SimulationIdentity.digest(empty)
            var stats = SimulationBakeStatistics()
            var working = empty
            var state: S.State?
            if let (old,count) = try openIndex() {
                stats.diskBytes = old.payloadBytes + count
                if old.identity != identity || old.options != options {
                    stats.invalidatedFrom = 0
                } else {
                    working = old
                    var candidate: (SimulationChunk,Data)?
                    var next = 0
                    var cursor = chain
                    for chunk in old.chunks where chunk.frame <= frame {
                        while next <= chunk.frame {
                            try check()
                            cursor = try advance(solver,cursor,next)
                            next += 1
                        }
                        guard chunk.dependencyChain == cursor else {
                            stats.invalidatedFrom = chunk.frame
                            break
                        }
                        do { candidate = (chunk,try chunkData(chunk)) }
                        catch let refusal as ResourceRefusal { throw refusal }
                        catch {
                            stats.invalidatedFrom = chunk.frame
                            break
                        }
                    }
                    if let (chunk,data) = candidate {
                        do { state = try solver.restore(data) }
                        catch {
                            throw SimulationCacheError("Cannot decode cached frame \(chunk.frame). Invalidate from this frame and rebake. \(error.localizedDescription)")
                        }
                        chain = chunk.dependencyChain
                        stats.restoredFrame = chunk.frame
                    }
                }
            }
            try check()
            if let from = stats.invalidatedFrom { working.chunks.removeAll { $0.frame >= from } }
            if stats.invalidatedFrom != nil || stats.diskBytes > diskQuotaBytes {
                let (data,removed) = try fit(&working,preserving:stats.restoredFrame ?? 0)
                try data.write(to: index, options: .atomic)
                stats.diskBytes = data.count + working.payloadBytes
                stats.evictedFrames += removed.count
            }
            try sweep(keeping: working.chunks)
            func report(_ n: Int) {
                stats.elapsedSeconds = ProcessInfo.processInfo.systemUptime - began
                progress(SimulationProgress(frame: n, target: frame, statistics: stats))
            }
            if let restored = stats.restoredFrame { report(restored) }
            var current = try state ?? solver.initialState()
            state = nil
            let start = (stats.restoredFrame ?? -1) + 1
            if start <= frame {
                for n in start...frame {
                    try check()
                    chain = try advance(solver,chain,n)
                    if n > 0 {
                        let clock = try SimulationClock(frame: n, fps: options.fps, substeps: options.substeps,
                                                        timeScale: options.timeScale, seed: identity.seed)
                        try solver.step(&current,clock: clock)
                    }
                    try check()
                    let data = try solver.checkpoint(current)
                    guard (1...Self.maximumChunkBytes).contains(data.count) else {
                        throw SimulationCacheError("Frame \(n) is empty or exceeds the 512 MiB checkpoint limit.")
                    }
                    let chunk = SimulationChunk(frame: n, isCheckpoint: n % options.checkpointInterval == 0,
                                                dependencyChain: chain, checksum: SimulationIdentity.hash(data),
                                                byteCount: data.count)
                    try check()
                    try publish(&working,chunk,data,stats: &stats)
                    stats.computedFrames += 1
                    report(n)
                }
            }
            return SimulationBake(state: current,statistics: stats)
        }
    }
}
