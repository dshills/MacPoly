import CryptoKit
import Foundation
import PolyCore

public struct CompositeStatistics: Sendable {
    public fileprivate(set) var renderedTiles = 0
    public fileprivate(set) var gpuTiles = 0
    public fileprivate(set) var reusedTiles = 0
    public fileprivate(set) var cachedBytes = 0
    public fileprivate(set) var computed = Set<NodeID>()
    public fileprivate(set) var reused = Set<NodeID>()
    public fileprivate(set) var fullFrame = false
}

private struct TileKey: Hashable {
    let digest: SHA256.Digest
    let x, y, width, height: Int
    init(_ digest: SHA256.Digest, _ area: FilmRegion) {
        self.digest = digest
        x = area.x
        y = area.y
        width = area.width
        height = area.height
    }
}

private extension FilmRegion {
    func expanding(_ r: Int, in canvas: CompositeCanvas) -> Self {
        let l = max(0, x-r), t = max(0, y-r)
        return Self(x: l, y: t, width: min(canvas.width, x+width+r) - l,
                    height: min(canvas.height, y+height+r) - t)
    }
    func union(_ other: Self) -> Self {
        let l = min(x, other.x), t = min(y, other.y)
        return Self(x: l, y: t, width: max(x+width, other.x+other.width) - l,
                    height: max(y+height, other.y+other.height) - t)
    }
}

/// Cache entries are private to a processor and to its execution backend.
/// Only the LRU and the most recently completed statistics are shared.
public final class CompositeProcessor: @unchecked Sendable {
    private struct Entry {
        let tile: CompositeTile
        var stamp: UInt64
        let lease: ResourceLease
    }
    private let lock = NSLock()
    private var entries = [TileKey: Entry]()
    private var stamp: UInt64 = 0
    private var bytes = 0
    private var last = CompositeStatistics()
    private let capacity: Int
    private let broker: ResourceBroker
    private let kernel: (any CompositeKernel)?
    public var statistics: CompositeStatistics { lock.withLock { last } }

    public init(cacheBytes: Int = 256 << 20, kernel: (any CompositeKernel)? = nil,
                resourceBroker: ResourceBroker = .shared) {
        capacity = max(0, cacheBytes)
        self.kernel = kernel
        broker = resourceBroker
    }

    public func clearCache() {
        lock.withLock {
            entries.removeAll()
            bytes = 0
            last.cachedBytes = 0
        }
    }

    private func hit(_ key: TileKey) -> CompositeTile? {
        lock.withLock {
            guard entries[key] != nil else { return nil }
            stamp &+= 1
            entries[key]!.stamp = stamp
            return entries[key]!.tile
        }
    }

    private func cache(_ tile: CompositeTile, _ key: TileKey) {
        let cost = tile.pixels.count * 16 + 192
        guard cost <= capacity else { return }
        lock.withLock {
            guard entries[key] == nil else { return }
            while bytes > capacity - cost, let oldest = entries.min(by: { $0.value.stamp < $1.value.stamp }) {
                entries.removeValue(forKey: oldest.key)
                bytes -= oldest.value.tile.pixels.count * 16 + 192
            }
            guard let lease = try? broker.acquire(.init(cacheBytes: cost)) else { return }
            stamp &+= 1
            entries[key] = Entry(tile: tile, stamp: stamp, lease: lease)
            bytes += cost
        }
    }

    /// Films have the size of the graph's canvas. For another size, resolve the graph for it first.
    /// `identities` names films whose contents the caller knows. Those are not read again to recognize them.
    public func render(graph: CompositeGraph, frame: Int, inputs: [CompositeInput: LinearFilm],
                       tileSize: Int = 128, region: FilmRegion? = nil, identities: [CompositeInput: String] = [:],
                       cancelled: () -> Bool = { false }) throws -> [String: LinearFilm] {
        let graph = graph.needsResolving ? try graph.resolved(for: graph.canvas) : graph
        let crop = region ?? FilmRegion(x: 0, y: 0, width: graph.canvas.width, height: graph.canvas.height)
        var films = [NodeID: LinearFilm]()
        for (id, image) in try pixels(graph: graph, frame: frame, inputs: inputs, tileSize: tileSize, crop: crop, identities: identities, cancelled: cancelled) {
            var film = CompositeIO.film(width: crop.width, height: crop.height, pixels: image)
            film.metadata["macpoly/pixelAspect"] = String(graph.canvas.pixelAspect)
            film.metadata["macpoly/frame"] = String(frame)
            films[id] = film
        }
        return Dictionary(uniqueKeysWithValues: graph.outputs.map { ($0.name, films[$0.node]!) })
    }

    /// The result of any operation of a graph as it is stored, in colors one can look at. Masks are gray, distances fade with depth
    /// and directions are tinted. Films have the size of `canvas`, or of the graph's own canvas.
    public func render(graph: CompositeGraph, frame: Int, inputs: [CompositeInput: LinearFilm], showing node: NodeID,
                       canvas: CompositeCanvas? = nil, tileSize: Int = 128, region: FilmRegion? = nil,
                       identities: [CompositeInput: String] = [:], cancelled: () -> Bool = { false }) throws -> CompositeTile {
        let ready = try graph.resolution(for: canvas ?? graph.canvas, showing: node).graph
        let crop = region ?? FilmRegion(x: 0, y: 0, width: ready.canvas.width, height: ready.canvas.height)
        let made = try pixels(graph: ready, frame: frame, inputs: inputs, tileSize: tileSize, crop: crop, identities: identities, cancelled: cancelled)
        return CompositeTile(region: crop, pixels: made[ready.outputs[0].node]!)
    }

    private func pixels(graph: CompositeGraph, frame: Int, inputs: [CompositeInput: LinearFilm], tileSize: Int, crop: FilmRegion,
                        identities: [CompositeInput: String], cancelled: () -> Bool) throws -> [NodeID: [SIMD4<Float>]] {
        let plan = try graph.schedule()
        let canvas = graph.canvas
        let whole = FilmRegion(x: 0, y: 0, width: canvas.width, height: canvas.height)
        guard crop.fits(canvas.width, canvas.height), (1...16384).contains(tileSize) else {
            throw CompositeError("Invalid compositor tile or preview region.")
        }
        func check() throws {
            if cancelled() || Task.isCancelled { throw CancellationError() }
        }
        try check()
        if broker.snapshot.pressure != .normal { clearCache() }
        var stats = CompositeStatistics()
        let outputs = Set(graph.outputs.map(\.node))
        var used = outputs
        for node in plan.order.reversed() where used.contains(node.id) {
            used.formUnion(plan.sources[node.id]!)
            if node.operation.requiresFullFrame { stats.fullFrame = true }
        }
        let order = plan.order.filter { used.contains($0.id) }
        let outputLease = try broker.acquire(.init(cpuScratchBytes: crop.width * crop.height * 16 * (outputs.count + 1)))
        defer { outputLease.release() }
        var buffers = Dictionary(uniqueKeysWithValues: outputs.map {
            ($0, [SIMD4<Float>](repeating: .zero, count: crop.width * crop.height))
        })
        var source = [NodeID: CompositePlanes]()
        var hashes = [NodeID: SHA256.Digest]()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let shape = try encoder.encode(canvas)
        for node in order {
            try check()
            var hasher = SHA256()
            hasher.update(data: shape)
            hasher.update(data: try encoder.encode(node))
            for id in plan.sources[node.id]! {
                hashes[id]!.withUnsafeBytes { hasher.update(bufferPointer: $0) }
            }
            switch node.operation {
            case .input(let ref):
                guard let film = inputs[CompositeInput(ref.source, frameOffset: ref.frameOffset)],
                      film.width == canvas.width, film.height == canvas.height else {
                    throw CompositeError("Missing or incorrectly sized input \(ref.source) at offset \(ref.frameOffset).")
                }
                let planes = try CompositePlanes(film, ref)
                source[node.id] = planes
                if capacity > 0, let identity = identities[CompositeInput(ref.source, frameOffset: ref.frameOffset)] {
                    hasher.update(data: Data("identity:\(identity)".utf8))
                } else if capacity > 0 {
                    hasher.update(data: Data([planes.straight ? 1 : 0]))
                    for plane in planes.planes {
                        try check()
                        hasher.update(data: Data([UInt8(plane.code)]))
                        plane.bytes { hasher.update(bufferPointer: $0) }
                    }
                }
            case let operation where operation.dependsOnFrame:
                withUnsafeBytes(of: frame) { hasher.update(bufferPointer: $0) }
            default: break
            }
            hashes[node.id] = hasher.finalize()
        }
        let extent = stats.fullFrame ? whole : crop
        let stride = stats.fullFrame ? max(canvas.width, canvas.height) : tileSize
        for y in Swift.stride(from: extent.y, to: extent.y+extent.height, by: stride) {
            for x in Swift.stride(from: extent.x, to: extent.x+extent.width, by: stride) {
                try check()
                let piece = FilmRegion(x: x, y: y, width: min(stride, extent.x+extent.width-x),
                                       height: min(stride, extent.y+extent.height-y))
                let requested = stats.fullFrame ? crop : piece
                var area = Dictionary(uniqueKeysWithValues: outputs.map { ($0, piece) })
                var consumers = [NodeID: Int]()
                var resolved = [NodeID: CompositeTile]()
                var leases = [NodeID: ResourceLease]()
                // Stop walking each branch at a warm tile. Shared upstream nodes
                // see the union of every consumer's halo before they run.
                for node in order.reversed() {
                    guard let rect = area[node.id] else { continue }
                    if capacity > 0, let value = hit(TileKey(hashes[node.id]!, rect)) {
                        resolved[node.id] = value
                        stats.reusedTiles += 1
                        stats.reused.insert(node.id)
                        continue
                    }
                    let support = rect.expanding(node.operation.halo, in: canvas)
                    for id in plan.sources[node.id]! {
                        consumers[id, default: 0] += 1
                        area[id] = area[id]?.union(support) ?? support
                    }
                }
                for node in order {
                    let id = node.id
                    guard let rect = area[id], resolved[id] == nil else { continue }
                    try check()
                    let ids = plan.sources[id]!
                    let inputTiles = ids.map { resolved[$0]! }
                    let cost = rect.width * rect.height * 16
                    leases[id] = try broker.acquire(.init(cpuScratchBytes: cost))
                    let tile: CompositeTile
                    if let planes = source[id] { tile = planes.tile(rect) }
                    else {
                        var result = try kernel?.process(operation: node.operation, inputs: inputTiles,
                                                         region: rect, canvas: canvas, frame: frame)
                        if result != nil { stats.gpuTiles += 1 }
                        else {
                            result = try CompositeCPUKernel().process(operation: node.operation, inputs: inputTiles,
                                                                     region: rect, canvas: canvas, frame: frame)
                        }
                        guard let result, result.count == rect.width * rect.height else {
                            throw CompositeError("The compositor backend produced an incomplete tile.")
                        }
                        tile = CompositeTile(region: rect, pixels: result)
                    }
                    stats.renderedTiles += 1
                    stats.computed.insert(id)
                    resolved[id] = tile
                    cache(tile, TileKey(hashes[id]!, rect))
                    for sourceID in ids {
                        consumers[sourceID]! -= 1
                        if consumers[sourceID] == 0 && !outputs.contains(sourceID) {
                            resolved[sourceID] = nil
                            leases[sourceID] = nil
                        }
                    }
                }
                for id in outputs {
                    let tile = resolved[id]!
                    buffers[id]!.withUnsafeMutableBufferPointer { dest in
                        tile.pixels.withUnsafeBufferPointer { src in
                            for row in requested.y..<(requested.y+requested.height) {
                                let target = (row-crop.y) * crop.width + (requested.x-crop.x)
                                let start = (row-tile.region.y) * tile.region.width + (requested.x-tile.region.x)
                                dest.baseAddress!.advanced(by: target).update(from: src.baseAddress!.advanced(by: start),
                                                                             count: requested.width)
                            }
                        }
                    }
                }
                withExtendedLifetime(leases) {}
            }
        }
        try check()
        lock.withLock { stats.cachedBytes = bytes; last = stats }
        return buffers
    }
}
