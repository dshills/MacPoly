import CryptoKit
import Foundation
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import simd

public struct SequenceProxy: Sendable {
    public let directory: URL
    public let divisor: Int
    public init(directory: URL, divisor: Int = 2) throws {
        guard directory.isFileURL, [2,4,8].contains(divisor) else {
            throw SequenceError("Choose a local proxy cache and scale of 2, 4 or 8.")
        }
        self.directory = directory
        self.divisor = divisor
    }

    public func location(for url: URL, index: Int, rate: RationalRate) throws -> URL {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var digest = SHA256()
        let settings = "proxy-v1|linear709|\(divisor)|\(index)|\(rate.numerator)/\(rate.denominator)|\(url.pathExtension)"
        digest.update(data: Data(settings.utf8))
        while let bytes = try file.read(upToCount: 1<<20), !bytes.isEmpty {
            try Task.checkCancellation()
            digest.update(data: bytes)
        }
        let key = digest.finalize().hexText
        return directory.appendingPathComponent(key + ".exr")
    }

    public func resolve(_ url: URL, index: Int, rate: RationalRate) async throws -> LinearFilm {
        let path = try location(for: url, index: index, rate: rate)
        if let cached = try? EXRFilmReader.read(from: path) { return cached }
        let original = try await SequenceMedia.frame(from: url, index: index, rate: rate)
        let resized = try SequenceMedia.resize(original, width: max(1, original.width/divisor),
                                             height: max(1, original.height/divisor))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try EXRFilmWriter.write(resized, to: path)
        return resized
    }
}

public actor SequenceRenderer {
    public let timeline: SequenceTimeline
    private let root: URL
    private let preview: SequenceProxy?
    private let assets: [UUID: SequenceAsset]
    private let edits: [UUID: SequenceEdit]
    private let canvas: CompositeCanvas
    private let broker: ResourceBroker
    private typealias Pixel = SIMD4<Float>
    private struct SourceCache {
        let url: URL
        let index: Int
        let pixels: [Pixel]
        let framing: SequenceFraming
        let lease: ResourceLease
    }
    private var still: SourceCache?
    // Only decoded scene strips contribute, even for nested edits. Report once per export.
    private(set) var skinNotice: String?

    public init(timeline: SequenceTimeline, root: URL, preview: SequenceProxy? = nil,
                resourceBroker: ResourceBroker = .shared) throws {
        try timeline.validate()
        self.timeline = timeline
        self.root = root
        self.preview = preview
        self.broker = resourceBroker
        assets = Dictionary(uniqueKeysWithValues: timeline.assets.map { ($0.id,$0) })
        edits = Dictionary(uniqueKeysWithValues: timeline.nested.map { ($0.id,$0) })
        canvas = CompositeCanvas(width: timeline.width, height: timeline.height)
    }

    public func frame(_ index: Int) async throws -> LinearFilm {
        guard (0..<timeline.root.duration).contains(index) else { throw SequenceError("Frame is outside the edit.") }
        let data = try await composite(timeline.root, index)
        return SequenceMedia.film(width: timeline.width, height: timeline.height, pixels: data)
    }

    private func composite(_ edit: SequenceEdit, _ frame: Int) async throws -> [Pixel] {
        let w = canvas.width, h = canvas.height
        let lease = try broker.acquire(.init(cpuScratchBytes: w*h*16*4))
        defer { lease.release() }
        let rect = FilmRegion(x: 0, y: 0, width: w, height: h)
        let active = edit.strips.enumerated().filter { !$0.element.muted && $0.element.start <= frame && frame < $0.element.end }
            .sorted { ($0.element.channel,$0.offset) < ($1.element.channel,$1.offset) }
        var dest = [Pixel](repeating: .zero, count: w*h)
        for (_,strip) in active {
            try Task.checkCancellation()
            let local = Double(frame - strip.start + strip.trimOffset)
            var src: [Pixel]
            switch strip.source {
            case .asset(let id):
                guard let asset = assets[id], asset.kind != .sound else { continue }
                let index = try strip.sourceFrame(at: frame, timelineRate: timeline.rate, mediaRate: asset.frameRate)
                src = try await decode(asset, index: index, framing: strip.framing ?? .stretch)
            case .nested(let id):
                guard let child = edits[id] else { throw SequenceError("Missing nested edit.") }
                let index = try strip.sourceFrame(at: frame, timelineRate: timeline.rate)
                src = try await composite(child,index)
            case .solid(let c):
                src = [Pixel](repeating: c * Pixel(c.w,c.w,c.w,1), count: w*h)
            case .title(let text, let color, let size):
                src = try SequenceMedia.pixels(SequenceMedia.title(text,color: color,size: size,width: w,height: h))
            }
            let offset = SIMD2<Float>(Float(strip.value(.x,at:local)),Float(strip.value(.y,at:local)))
            let angle = Float(strip.value(.rotation,at:local)), scale = Float(strip.value(.scale,at:local))
            if offset != .zero || angle != 0 || scale != 1 {
                let operation = CompositeOperation.transform(translation: offset, rotation: angle, scale: scale, edge: .transparent)
                guard let shifted = try CompositeCPUKernel().process(operation: operation,
                    inputs: [CompositeTile(region: rect, pixels: src)], region: rect, canvas: canvas, frame: frame) else {
                    throw SequenceError("Image transform failed.")
                }
                src = shifted
            }
            let fade = strip.envelope(at: local)
            let opacity = Float(strip.value(.opacity,at:local) * (strip.transition == .wipe ? 1 : fade))
            let light = exp2f(Float(strip.value(.exposure,at:local)))
            let factor = Pixel(light,light,light,1) * opacity
            let edge = strip.transition == .wipe ? Int((Double(w)*fade).rounded()) : w
            for y in 0..<h {
                for x in 0..<edge {
                    let i = y*w+x, p = src[i]*factor
                    dest[i] = p + (1-p.w)*dest[i]
                }
            }
        }
        return dest
    }

    private func decode(_ asset: SequenceAsset, index: Int, framing: SequenceFraming) async throws -> [Pixel] {
        let sample = asset.kind == .still ? 0 : index
        let url = try asset.url(root: root, index: sample)
        let rate = asset.frameRate ?? timeline.rate
        if asset.kind == .scene {
            let doc = try PackageReader().read(at: url).snapshot
            let packet = SceneEvaluator().evaluate(snapshot: doc, clipID: doc.renderSettings.activeClipID,
                frame: sample + asset.firstFrame, quality: .full, aspectRatio: Double(canvas.width)/Double(canvas.height))
            var result = [Pixel](repeating: .zero, count: canvas.width*canvas.height)
            // One sample either meets smoke or misses it, so scenes with smoke or fog take more.
            let smoky = packet.volumes.contains(where: \.renderVisible)
            let settings = PathTracerSettings(samplesPerPixel: smoky ? 16 : 1, maxBounces: smoky ? 3 : 2, enableDenoiser: false)
            let plan = PathTraceTilePlan(width: canvas.width, height: canvas.height, transparentBackground: true)
            try CPUPathTracer().renderTiles(packet: packet, settings: settings, plan: plan,
                isCancelled: { Task.isCancelled }) { tile in
                for row in 0..<tile.height {
                    let start = (row + tile.y)*canvas.width + tile.x
                    let source = row*tile.width
                    result.replaceSubrange(start..<(start+tile.width),with: tile.beauty[source..<(source+tile.width)])
                }
            }
            if skinNotice == nil {
                skinNotice = CPUPathTracer.skinNotice(in: doc, usedHardwareRayTracing: false)
            }
            return result
        }
        let mediaIndex = asset.kind == .movie || asset.kind == .drawing ? sample + asset.firstFrame : 0
        if asset.kind == .still, preview == nil, let still, still.url == url, still.index == mediaIndex, still.framing == framing {
            return still.pixels
        }
        let film: LinearFilm
        if let preview { film = try await preview.resolve(url, index: mediaIndex, rate: rate) }
        else { film = try await SequenceMedia.frame(from: url,index: mediaIndex,rate: rate) }
        let pixels: [Pixel]
        if film.width == canvas.width && film.height == canvas.height {
            pixels = try SequenceMedia.pixels(film)
        } else {
            pixels = try SequenceMedia.pixels(SequenceMedia.resize(film,width:canvas.width,height:canvas.height,framing:framing))
        }
        if asset.kind == .still, preview == nil,
           let lease = try? broker.acquire(.init(cacheBytes: pixels.count*16)) {
            still = SourceCache(url: url, index: mediaIndex, pixels: pixels, framing: framing, lease: lease)
        }
        return pixels
    }
}
