import CryptoKit
import Foundation
import PolyCore
import PolyEvaluation

public struct PathTraceTile: Sendable {
    public let x, y, width, height: Int
    // x and y locate the output within its crop. Dithering needs the original
    // film origin even when this tile was restored from a checkpoint.
    var filmOrigin: SIMD2<Int>
    public let beauty, albedo, normal: [SIMD4<Float>]
    /// Optional premultiplied, scene-linear result of display-only filtering.
    /// The unfiltered beauty remains the source of the Combined EXR channels.
    var filteredDisplay: [SIMD4<Float>]?
    public let depth: [Float]
    public let rgba8: [UInt8]
    public let shaderAOVs: [ShaderAOV]
    public let passes: [String: [SIMD4<Float>]]
    /// About half of a shutter's moments and their share of all of them, when the caller cleans the whole picture itself.
    var firstHalf: (film: FilmHalf, share: Float)?

    public init(x: Int, y: Int, width: Int, height: Int, beauty: [SIMD4<Float>],
                albedo: [SIMD4<Float>], normal: [SIMD4<Float>], depth: [Float],
                rgba8: [UInt8], passes: [String: [SIMD4<Float>]] = [:], shaderAOVs: [ShaderAOV] = []) {
        filmOrigin = SIMD2(x, y)
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.beauty = beauty
        self.albedo = albedo
        self.normal = normal
        self.depth = depth
        self.rgba8 = rgba8
        self.shaderAOVs = shaderAOVs
        self.passes = passes
    }
}

public struct PathTraceTileWork: Sendable {
    /// Output location relative to the selected crop.
    public let x, y, width, height: Int
    /// True pixel index in the original camera film. Overscan may be negative.
    public let filmX, filmY: Int
}

public struct PathTraceTileMetrics: Sendable, Codable, Equatable {
    public internal(set) var totalTiles = 0
    public internal(set) var completedTiles = 0
    public internal(set) var resumedTiles = 0
    public internal(set) var retriedTiles = 0
    public internal(set) var peakTileBytes = 0
    public internal(set) var elapsedMilliseconds = 0.0
    public internal(set) var firstTileMilliseconds = 0.0
    public internal(set) var preparationMilliseconds = 0.0
    public internal(set) var checkpointMilliseconds = 0.0
    public internal(set) var outputMilliseconds = 0.0
    public internal(set) var tracingMilliseconds = 0.0
    public internal(set) var denoiseMilliseconds = 0.0
    public internal(set) var blasBuilds = 0
    public internal(set) var blasReuses = 0
    public init() {}
}

public struct PathTraceTilePlan: Sendable, Codable {
    public let width, height, tileSize, overscan: Int
    public let cropX, cropY, cropWidth, cropHeight: Int
    public let sampleStart: Int
    public let transparentBackground: Bool
    public let calibrated: Bool
    /// Opt-in mean absolute RGB limit per indirect light contribution. Omitted
    /// in original plans and checkpoints. Primary light remains unbounded.
    public let indirectClamp: Float?
    public let transport: TransportOptions
    public let memoryLimitBytes: Int
    /// For persistent checkpoints use the full semantic scene digest including
    /// external image bytes. Without it caches are scoped to one packet instance.
    public let sourceIdentity: String?

    public init(width: Int, height: Int, tileSize: Int = 256, overscan: Int = 0,
                cropX: Int? = nil, cropY: Int? = nil, cropWidth: Int? = nil, cropHeight: Int? = nil,
                sampleStart: Int = 0, transparentBackground: Bool = false, calibrated: Bool = false,
                memoryLimitBytes: Int = 256 * 1024 * 1024, sourceIdentity: String? = nil,
                transport: TransportOptions = .init(), indirectClamp: Float? = nil) {
        self.width = width
        self.height = height
        self.tileSize = tileSize
        self.overscan = overscan
        let pad = min(4096, max(0, overscan))
        self.cropX = cropX ?? -pad
        self.cropY = cropY ?? -pad
        self.cropWidth = cropWidth ?? Int(clamping: Int128(width) + Int128(2 * pad))
        self.cropHeight = cropHeight ?? Int(clamping: Int128(height) + Int128(2 * pad))
        self.sampleStart = sampleStart
        self.transparentBackground = transparentBackground
        self.calibrated = calibrated
        self.indirectClamp = indirectClamp == 0 ? nil : indirectClamp
        self.transport = transport
        self.memoryLimitBytes = memoryLimitBytes
        self.sourceIdentity = sourceIdentity
    }
}

public extension PathTraceTilePlan {
    /// Shared restart planner for Metal and portable renderers. A checkpoint
    /// contains complete tiles only. Cancellation discards an unfinished tile.
    func render(packet: RenderPacket, settings: PathTracerSettings, engine: String,
                initialMetrics: PathTraceTileMetrics = .init(), checkpointDirectory: URL? = nil,
                isCancelled: @Sendable () -> Bool = { false }, progress: (PathTraceTileMetrics) -> Void = { _ in },
                consume: (PathTraceTile) throws -> Void,
                trace: (PathTraceTileWork) throws -> PathTraceTile) throws -> PathTraceTileMetrics {
        try render(packet: packet, settings: settings, engine: engine, initialMetrics: initialMetrics,
                   checkpointDirectory: checkpointDirectory, readback: .full, isCancelled: isCancelled,
                   progress: progress, consume: consume, trace: trace)
    }

    /// Only the PNG sink may request a partial tile. Checkpoints and public
    /// consumers always receive all planes.
    internal enum Readback { case full, display, linearDisplay }

    internal func render(packet: RenderPacket, settings: PathTracerSettings, engine: String,
                initialMetrics: PathTraceTileMetrics = .init(), checkpointDirectory: URL? = nil,
                readback: Readback, isCancelled: @Sendable () -> Bool = { false }, progress: (PathTraceTileMetrics) -> Void = { _ in },
                consume: (PathTraceTile) throws -> Void,
                trace: (PathTraceTileWork) throws -> PathTraceTile) throws -> PathTraceTileMetrics {
        guard readback == .full || (checkpointDirectory == nil && !settings.enableAOVExport) else {
            throw PolyCoreError.invalidOperation("Checkpoints and pass exports require complete tiles.")
        }
        guard !isCancelled() else { throw CancellationError() }
        try validate(settings: settings)
        guard indirectClamp == nil || calibrated || packet.calibratedLighting else {
            throw PolyCoreError.invalidOperation("Indirect clamping requires calibrated lighting.")
        }
        let shader = try ShaderPassProgram(packet: packet, enabled: settings.enableAOVExport)
        let groups = LightGroupPasses(packet: packet, enabled: settings.enableAOVExport).passes
        let start = ProcessInfo.processInfo.systemUptime
        var metrics = initialMetrics
        metrics.totalTiles = ((cropWidth + tileSize - 1) / tileSize) * ((cropHeight + tileSize - 1) / tileSize)
        guard metrics.totalTiles <= 1_000_000 else {
            throw PolyCoreError.invalidOperation("Too many tiles. Choose a larger tile size.")
        }
        let directory = try checkpointDirectory.map { url -> URL in
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            var hash = SHA256()
            let key = ["MacPoly.tiles.v3", PolyCoreModule.version, engine,
                       sourceIdentity ?? packet.packetIdentity.uuidString,
                       String(packet.evaluatedTick), packet.clipID?.uuidString ?? ""]
            hash.update(data: try encoder.encode(key))
            if calibrated || packet.calibratedLighting || packet.realisticSurfaces {
                hash.update(data: Data("nested-sobol.v1".utf8))
            }
            hash.update(data: try encoder.encode(self))
            hash.update(data: try encoder.encode(settings))
            // Source IDs may be stable across sky edits. Include the evaluated world
            // and the actual image behind its slot, even for a hidden background
            // (it can still light the scene). v3 also retires pre-clip-plane tiles.
            hash.update(data: try encoder.encode(packet.environment))
            var imageIDs = Set(packet.lights.compactMap { $0.shaping.pattern?.pictureID })
            if let id = packet.environment.hdriImageID { imageIDs.insert(id) }
            for id in packet.materials.keys.sorted() {
                guard let material = packet.materials[id] else { continue }
                // The document fingerprint omits some surface properties, including
                // transmission. Include even default materials so that reverting a
                // glass edit can never pick up an old, unversioned glass tile.
                hash.update(data: try encoder.encode(material))
                imageIDs.formUnion(material.referencedImageIDs)
                guard let program = material.shaderGraph?.program else { continue }
                if program.containsPortal {
                    hash.update(data: try encoder.encode(["ray-portal.v1",id.uuidString]))
                } else if try MaterialIR.compile(material: material).previewsUV {
                    // A resumed render must never mix a center sample with a map,
                    // or reuse a tile after a shader image changes in place.
                    hash.update(data: try encoder.encode(["live-uv.v2",id.uuidString]))
                } else { continue }
            }
            // A paint stroke or relink may change a map without changing any
            // binding. Visit just the referenced images, once each, in stable order.
            for id in imageIDs.sorted() {
                let image = packet.images[id]
                hash.update(data: try encoder.encode([id.uuidString, image?.sha256, image?.format.rawValue]))
                hash.update(data: try encoder.encode(image?.isMissingOrCorrupt))
            }
            if !shader.outputs.isEmpty {
                hash.update(data: try encoder.encode(shader.outputs))
                shader.words.withUnsafeBytes { hash.update(bufferPointer: $0) }
            }
            if !groups.isEmpty { hash.update(data: try encoder.encode(["light-groups.v1"] + groups)) }
            // Since then the processor keeps smoke in a layer of its own. Older tiles do not fit.
            if settings.enableAOVExport, engine.contains("cpu") { hash.update(data: try encoder.encode(["smoke-layer.v1"])) }
            // Projection can clamp the clip interval or hide a change in
            // focal length paired with a matching change in sensor width.
            // Include the independent ray inputs, even for unnamed overrides.
            let camera = packet.activeCamera
            let lens = settings.apertureFStop > 0 ? camera.focalLengthMM : nil
            hash.update(data: try encoder.encode([camera.position, camera.forward, camera.up]))
            hash.update(data: try encoder.encode([camera.near, camera.far, camera.orthoWidth, lens]))
            withUnsafeBytes(of: camera.projMatrix) { hash.update(bufferPointer: $0) }
            withUnsafeBytes(of: camera.viewMatrix) { hash.update(bufferPointer: $0) }
            let identity = hash.finalize().hexText
            let folder = url.appendingPathComponent(identity, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        }
        for y in stride(from: 0, to: cropHeight, by: tileSize) {
            for x in stride(from: 0, to: cropWidth, by: tileSize) {
                guard !isCancelled() else { throw CancellationError() }
                let work = PathTraceTileWork(x: x, y: y, width: min(tileSize, cropWidth - x),
                    height: min(tileSize, cropHeight - y), filmX: cropX + x, filmY: cropY + y)
                let budget = work.width * work.height * (settings.enableAOVExport ? 768 + 48*(shader.outputs.count + groups.count) : 192)
                guard budget <= memoryLimitBytes else {
                    throw PolyCoreError.invalidOperation("Tile exceeds the memory budget. Reduce tile size.")
                }
                metrics.peakTileBytes = max(metrics.peakTileBytes, budget)
                try autoreleasepool {
                    let url = directory?.appendingPathComponent("\(y)-\(x).mptile")
                    var tile: PathTraceTile
                    let t0 = ProcessInfo.processInfo.systemUptime
                    if let url, let cached = PathTraceTile.load(url, work: work, limit: budget),
                       cached.shaderAOVs == shader.outputs {
                        metrics.resumedTiles += 1
                        metrics.checkpointMilliseconds += (ProcessInfo.processInfo.systemUptime - t0) * 1000
                        tile = cached
                    } else {
                        tile = try trace(work)
                        try tile.validate(work, readback: readback)
                        let t1 = ProcessInfo.processInfo.systemUptime
                        metrics.tracingMilliseconds += (t1 - t0) * 1000
                        guard !isCancelled() else { throw CancellationError() }
                        if let url { try tile.save(url) }
                        metrics.checkpointMilliseconds += (ProcessInfo.processInfo.systemUptime - t1) * 1000
                    }
                    let t2 = ProcessInfo.processInfo.systemUptime
                    if metrics.completedTiles == 0 {
                        metrics.firstTileMilliseconds = metrics.preparationMilliseconds + (t2 - start) * 1000
                    }
                    guard !isCancelled() else { throw CancellationError() }
                    tile.filmOrigin = SIMD2(work.filmX, work.filmY)
                    try consume(tile)
                    metrics.outputMilliseconds += (ProcessInfo.processInfo.systemUptime - t2) * 1000
                }
                // The output sink can cancel during a write, including on a resumed tile.
                guard !isCancelled() else { throw CancellationError() }
                metrics.completedTiles += 1
                metrics.elapsedMilliseconds = metrics.preparationMilliseconds + (ProcessInfo.processInfo.systemUptime - start) * 1000
                progress(metrics)
            }
        }
        // A final progress callback has no next tile to observe its cancellation.
        guard !isCancelled() else { throw CancellationError() }
        return metrics
    }

    func validate(settings: PathTracerSettings) throws {
        if let limit = indirectClamp, !(limit > 0 && (limit * 3).isFinite) {
            throw PolyCoreError.invalidOperation("Choose a finite positive indirect light limit.")
        }
        guard (1...32_768).contains(width), (1...32_768).contains(height),
              (16...2048).contains(tileSize), (0...4096).contains(overscan),
              cropX >= -overscan, cropY >= -overscan,
              (1...width + 2 * overscan).contains(cropWidth), (1...height + 2 * overscan).contains(cropHeight),
              cropX <= width + overscan - cropWidth, cropY <= height + overscan - cropHeight,
              (1...4096).contains(settings.samplesPerPixel), (1...16).contains(settings.maxBounces),
              (0...16_777_216 - settings.samplesPerPixel).contains(sampleStart),
              (1...Int.max).contains(memoryLimitBytes), settings.apertureFStop.isFinite,
              settings.focusDistance.isFinite, settings.motionBlurShutter.isFinite else {
            throw PolyCoreError.invalidOperation("Invalid film, crop, sample range or tile budget.")
        }
    }
}

private extension PathTraceTile {
    struct Header: Codable {
        let identity: String
        let x, y, width, height: Int
        let planes: [String]
        var outputs: [ShaderAOV]?
        var filteredDisplay: Bool?

        var bytesPerPixel: Int { 56 + 16 * planes.count + (filteredDisplay == true ? 16 : 0) }
    }

    func validate(_ work: PathTraceTileWork, readback: PathTraceTilePlan.Readback = .full) throws {
        let n = work.width * work.height
        let guides = readback == .full ? n : 0
        guard x == work.x, y == work.y, width == work.width, height == work.height,
              beauty.count == (readback == .display ? 0 : n),
              albedo.count == guides, normal.count == guides, depth.count == guides,
              readback == .full || (passes.isEmpty && shaderAOVs.isEmpty && filteredDisplay == nil),
              (filteredDisplay?.count ?? n) == n, rgba8.count == (readback == .linearDisplay ? 0 : n * 4), passes.count <= 12 + ShaderAOV.limit + LightGroupPasses.limit + 1,
              shaderAOVs.allSatisfy({ passes[$0.name] != nil }), passes.values.allSatisfy({ $0.count == n }) else {
            throw PolyCoreError.invalidOperation("Invalid plane dimensions in tile (\(work.x), \(work.y)).")
        }
    }

    func save(_ url: URL) throws {
        let header = Header(identity: url.deletingLastPathComponent().lastPathComponent, x: x, y: y, width: width, height: height, planes: passes.keys.sorted(),
                            outputs: shaderAOVs.isEmpty ? nil : shaderAOVs,
                            filteredDisplay: filteredDisplay == nil ? nil : true)
        let names = try JSONEncoder().encode(header)
        guard names.count <= 8192 else { throw PolyCoreError.invalidOperation("Too many pass names.") }
        var data = Data(capacity: 4 + names.count + width * height * header.bytesPerPixel + 32)
        withUnsafeBytes(of: UInt32(names.count).littleEndian) { data.append(contentsOf: $0) }
        data.append(names)
        func append<T>(_ values: [T]) { values.withUnsafeBytes { data.append(contentsOf: $0) } }
        append(beauty)
        append(albedo)
        append(normal)
        append(depth)
        append(rgba8)
        if let filteredDisplay { append(filteredDisplay) }
        for name in header.planes { if let values = passes[name] { append(values) } }
        data.append(contentsOf: SHA256.hash(data: data))
        try data.write(to: url, options: .atomic)
    }

    static func load(_ url: URL, work: PathTraceTileWork, limit: Int) -> PathTraceTile? {
        guard let attrs = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
              attrs.isRegularFile == true, attrs.isSymbolicLink == false,
              let size = attrs.fileSize, size > 36, size <= limit + 8192,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count == size,
              data.suffix(32).elementsEqual(SHA256.hash(data: data.prefix(size - 32))) else { return nil }
        let length = Int(data.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian)
        guard length <= 8192, length <= size - 36,
              let header = try? JSONDecoder().decode(Header.self, from: data[4..<(4 + length)]),
              header.identity == url.deletingLastPathComponent().lastPathComponent,
              header.x == work.x, header.y == work.y, header.width == work.width, header.height == work.height,
              header.planes.count <= 12 + ShaderAOV.limit + LightGroupPasses.limit + 1, Set(header.planes).count == header.planes.count else { return nil }
        let count = work.width * work.height
        var offset = 4 + length
        guard offset + count * header.bytesPerPixel + 32 == size else { return nil }
        // The exact payload size was checked above. Fill each plane directly
        // from the packed bytes, which need not be aligned after the JSON header.
        func plane<T: BitwiseCopyable>(_ type: T.Type, count n: Int) -> [T] {
            [T](unsafeUninitializedCapacity: n) { buffer, initialized in
                let bytes = UnsafeMutableRawBufferPointer(buffer)
                let copied = data.copyBytes(to: bytes, from: offset..<(offset + bytes.count))
                initialized = copied / MemoryLayout<T>.stride
                offset += copied
            }
        }
        let beauty = plane(SIMD4<Float>.self, count: count)
        let albedo = plane(SIMD4<Float>.self, count: count)
        let normal = plane(SIMD4<Float>.self, count: count)
        let depth = plane(Float.self, count: count)
        let rgba = plane(UInt8.self, count: count * 4)
        let display = header.filteredDisplay == true ? plane(SIMD4<Float>.self, count: count) : nil
        var passes = [String: [SIMD4<Float>]]()
        for name in header.planes { passes[name] = plane(SIMD4<Float>.self, count: count) }
        guard offset == size - 32 else { return nil }
        var tile = PathTraceTile(x: work.x, y: work.y, width: work.width, height: work.height,
                                 beauty: beauty, albedo: albedo, normal: normal, depth: depth, rgba8: rgba, passes: passes, shaderAOVs: header.outputs ?? [])
        tile.filteredDisplay = display
        return tile
    }
}
