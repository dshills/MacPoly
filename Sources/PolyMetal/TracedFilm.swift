import Foundation
import Metal
import PolyCore
import PolyEvaluation

/// The planes of a whole traced picture, put together from tiles. Pixels outside a traced region stay zero.
struct TracedPlanes {
    let width, height: Int
    var beauty, albedo, normal: [SIMD4<Float>]
    var depth: [Float]
    var passes = [String: [SIMD4<Float>]]()
    var shaderAOVs = [ShaderAOV]()
    /// The two halves of the samples that the filter compares, and how much the second one counts.
    var halves: (first: FilmHalf, second: FilmHalf)?
    var share: Float = 0
    /// Some of the shutter's moments on their own. `splitMoments` makes the halves from them.
    private var moments: FilmHalf?

    init(width: Int, height: Int, beauty: [SIMD4<Float>], albedo: [SIMD4<Float>], normal: [SIMD4<Float>], depth: [Float]) {
        (self.width, self.height) = (width, height)
        (self.beauty, self.albedo, self.normal, self.depth) = (beauty, albedo, normal, depth)
    }

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        let empty = [SIMD4<Float>](repeating: .zero, count: width * height)
        beauty = empty
        albedo = empty
        normal = empty
        depth = [Float](repeating: 0, count: width * height)
    }

    /// `origin` is where the crop that the tile belongs to begins.
    mutating func add(_ tile: PathTraceTile, origin: (x: Int, y: Int), keeping names: Set<String>) {
        let left = origin.x + tile.x, top = origin.y + tile.y, width = width
        func copy<T>(_ from: [T], _ to: inout [T]) {
            for y in 0..<tile.height {
                let start = (top + y) * width + left
                to.replaceSubrange(start..<(start + tile.width), with: from[(y * tile.width)..<((y + 1) * tile.width)])
            }
        }
        copy(tile.beauty, &beauty)
        copy(tile.albedo, &albedo)
        copy(tile.normal, &normal)
        copy(tile.depth, &depth)
        if let half = tile.firstHalf {
            if moments == nil {
                let empty = [SIMD4<Float>](repeating: .zero, count: self.width * height)
                moments = FilmHalf(color: empty, albedo: empty, normal: empty, depth: .init(repeating: 0, count: empty.count))
            }
            share = 1 - half.share
            copy(half.film.color, &moments!.color)
            copy(half.film.albedo, &moments!.albedo)
            copy(half.film.normal, &moments!.normal)
            copy(half.film.depth, &moments!.depth)
        }
        shaderAOVs = tile.shaderAOVs
        for (name, values) in tile.passes where names.contains(name) {
            var whole = passes.removeValue(forKey: name) ?? [SIMD4<Float>](repeating: .zero, count: width * height)
            copy(values, &whole)
            passes[name] = whole
        }
    }

    private var film: FilmHalf { FilmHalf(color: beauty, albedo: albedo, normal: normal, depth: depth) }

    mutating func splitMoments() {
        guard let first = moments else { return }
        var second = film
        second.subtract(first, share: 1 - share)
        (halves, moments) = ((first, second), nil)
    }

    /// Joins two renders of every other sample each. Names, places and motion come from the first one, which holds the first sample.
    mutating func join(_ other: TracedPlanes, share: Float) {
        halves = (film, other.film)
        self.share = share
        func mix<T: SIMD>(_ a: inout [T], _ b: [T]) where T.Scalar == Float { for i in a.indices { a[i] += (b[i] - a[i]) * share } }
        mix(&beauty, other.beauty)
        mix(&albedo, other.albedo)
        mix(&normal, other.normal)
        for i in depth.indices { depth[i] += (other.depth[i] - depth[i]) * share }
        for (name, values) in other.passes where !["ObjectID", "MaterialID", "Position", "Vector"].contains(name) {
            guard var plane = passes.removeValue(forKey: name) else { continue }
            mix(&plane, values)
            passes[name] = plane
        }
    }

    /// Distances are averaged over the samples that hit something. The tracer counts misses as 0, which would pull edges to the camera.
    func film(mattes: FilmMatteManifest? = nil) -> LinearFilm {
        let distance = zip(depth, normal).map { $1.w > 0 ? $0 / $1.w : 0 }
        var film = PathTraceTile(x: 0, y: 0, width: width, height: height, beauty: beauty, albedo: albedo, normal: normal, depth: distance,
                                 rgba8: [], passes: passes, shaderAOVs: shaderAOVs).film(mattes: mattes)
        film.metadata["macpoly/workingSpace"] = "Linear Rec.709"
        film.metadata["macpoly/alpha"] = "premultiplied"
        return film
    }
}

extension MetalPathTracer {
    /// The filter of a normal render, run once over everything that was traced. Tiles and shutter times need no filter of their own.
    /// `small` measures brightness and distance on a small version of the whole picture, for a region and for large pictures.
    func clean(_ planes: inout TracedPlanes, area: FilmRegion, transparent: Bool, small: () throws -> FilmScale, cancelled: () -> Bool) throws {
        // One sample shows no noise to compare, so it gets the simple filter, as in a normal render.
        guard let halves = planes.halves else { return try denoise(&planes) }
        planes.halves = nil
        let across = planes.width, isWhole = area.width == across && area.height == planes.height
        // The same measure and strips as in a normal render, so that the result is the same to the last bit.
        let plan = LargePicturePlan(width: across, height: planes.height, transparentBackground: transparent), isMeasuredWhole = isWhole && plan.isMeasuredWhole
        let filter = try FilmDenoiser(device: device, recovery: TraceRecovery(wait: recoveryWait), simulatedFailure: simulatedFailure)
        var cleaned = [SIMD4<Float>]()
        cleaned.reserveCapacity(area.width * area.height)
        let scale = isMeasuredWhole ? FilmScale(halves.first, halves.second) : try small()
        let strips = try FilmStrips(denoiser: filter, width: area.width, height: area.height, scale: scale) { cleaned += $1 }
        let rows = isMeasuredWhole ? area.height : plan.rows
        for row in stride(from: 0, to: area.height, by: rows) {
            func part(_ film: FilmHalf) -> FilmHalf { film.cropped(x: area.x, y: area.y + row, width: area.width, height: min(rows, area.height - row), across: across) }
            try strips.append(part(halves.first), part(halves.second), isCancelled: cancelled)
        }
        for y in 0..<area.height {
            let start = (area.y + y) * across + area.x
            planes.beauty.replaceSubrange(start..<(start + area.width), with: cleaned[(y * area.width)..<((y + 1) * area.width)])
        }
    }

    /// The ink lines of drawn materials, over the finished light. Lines of moving objects are the average of all `moments` of the shutter.
    func drawLines(on planes: inout TracedPlanes, moments: [(packet: RenderPacket, weight: Float)]) throws {
        guard moments.contains(where: { resourceCache.maps($0.packet)?.hasInk == true }) else { return }
        let width = planes.width, height = planes.height
        let source = try upload(planes.beauty, width, height, .rgba32Float, "MacPoly.PT.Film.Light")
        var sum = [SIMD4<Float>](repeating: .zero, count: width * height), drawn = sum
        for (packet, weight) in moments {
            var result: any MTLTexture = source
            try finish("ink lines") { result = try drawInk(InkRenderer(), over: source, part: InkPart(source), packet: packet, commands: $0) }
            drawn.withUnsafeMutableBytes { result.getBytes($0.baseAddress!, bytesPerRow: width * 16, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0) }
            if moments.count == 1 { sum = drawn } else { for i in sum.indices { sum[i] += drawn[i] * weight } }
        }
        planes.beauty = sum
    }

    /// The simple filter for pictures of a single sample.
    private func denoise(_ planes: inout TracedPlanes) throws {
        let width = planes.width, height = planes.height
        let input = try upload(planes.beauty, width, height, .rgba32Float, "MacPoly.PT.Film.Beauty")
        let albedo = try upload(PixelCopy.halves(planes.albedo), width, height, .rgba16Float, "MacPoly.PT.Film.Albedo")
        let normal = try upload(PixelCopy.halves(planes.normal), width, height, .rgba16Float, "MacPoly.PT.Film.Normal")
        let depth = try upload(planes.depth, width, height, .r32Float, "MacPoly.PT.Film.Depth")
        let first = try makeTexture(pixelFormat: .rgba32Float, width: width, height: height, usage: [.shaderRead, .shaderWrite], storage: .shared, label: "MacPoly.PT.Film.DenoiseA")
        let second = try makeTexture(pixelFormat: .rgba32Float, width: width, height: height, usage: [.shaderRead, .shaderWrite], storage: .shared, label: "MacPoly.PT.Film.DenoiseB")
        let steps: [Int32] = [1, 2, 4, 8, 16]
        // One pass at a time, so that a large picture never holds the graphics processor for long.
        for pass in steps.indices {
            try finish("denoiser") { commands in
                _ = try encodeAtrousDenoiser(commandBuffer: commands, inputBeauty: input, pingTexture: first, pongTexture: second,
                                         aovAlbedo: albedo, aovNormal: normal, aovDepth: depth, stepSizes: steps, only: pass)
            }
        }
        let result = steps.count.isMultiple(of: 2) ? second : first
        planes.beauty.withUnsafeMutableBytes { bytes in
            result.getBytes(bytes.baseAddress!, bytesPerRow: width * 16, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
    }

    /// Exposure, tone mapping, look and grain of a normal render.
    func displayRGBA8(linear: [SIMD4<Float>], width: Int, height: Int, packet: RenderPacket, isTransparent: Bool, hasGlow: Bool = false) throws -> [UInt8] {
        let uncovers = hasGlow && isTransparent
        if let color = packet.filmColor {
            var bytes = color.displayRGBA8(linear, premultiplied: true, dither: FineDither(width: width))
            if uncovers { GlowPicture.uncover(&bytes, light: color.lightRGBA8(linear, dither: FineDither(width: width))) }
            return bytes
        }
        let source = try upload(linear, width, height, .rgba32Float, "MacPoly.PT.Film.Linear")
        let output = try makeTexture(pixelFormat: .rgba8Unorm, width: width, height: height, usage: [.shaderWrite, .shaderRead], storage: .shared, label: "MacPoly.PT.Film.Display")
        let environment = packet.environment, fx = environment.postProcess
        var light: (any MTLTexture)?
        try finish("display conversion") { commands in
            if uncovers { light = try encodeLight(of: source, packet: packet, commands: commands) }
            try encodeResolveSRGB(commandBuffer: commands, linearBeauty: source, outputSRGB: output, exposureStops: environment.exposureStops,
                              transparentBackground: isTransparent, applyToneMap: true, encodeSRGB: true, toneMapper: fx.toneMapper,
                              anamorphicGlare: fx.anamorphicGlare, chromaticAberration: fx.chromaticAberration, vignetteIntensity: fx.vignetteIntensity,
                              colorLook: fx.colorLook, filmGrain: fx.filmGrain)
        }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes {
            output.getBytes($0.baseAddress!, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        if let light { GlowPicture.uncover(&bytes, light: self.bytes(of: light)) }
        return bytes
    }

    private func upload<T>(_ values: [T], _ width: Int, _ height: Int, _ format: MTLPixelFormat, _ label: String) throws -> any MTLTexture {
        let texture = try makeTexture(pixelFormat: format, width: width, height: height, usage: [.shaderRead], storage: .shared, label: label)
        values.withUnsafeBytes {
            texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: width * MemoryLayout<T>.stride)
        }
        return texture
    }

    /// The inputs stay in memory, so work that a GPU reset threw away can run again.
    private func finish(_ name: String, _ encode: (any MTLCommandBuffer) throws -> Void) throws {
        for attempt in 0...1 {
            guard let commands = commandQueue.makeCommandBuffer() else { throw PolyMetalError.commandExecutionFailed("Cannot start the \(name).") }
            commands.label = "MacPoly.PT.Film"
            try encode(commands)
            commands.commit()
            commands.waitUntilCompleted()
            if commands.status == .completed { return }
            let failure = TraceBatchFailure(cause: commands.error as NSError?, message: commands.error?.localizedDescription ?? "The \(name) failed.")
            guard attempt == 0, failure.isTransient else { throw PolyMetalError.commandExecutionFailed(failure.message) }
        }
    }
}

public extension MetalPathTracer {
    /// How far lens effects of the display step read beyond a pixel.
    static func displayReach(_ packet: RenderPacket, width: Int, height: Int) -> Int {
        let fx = packet.environment.postProcess
        let shift = Double(max(width, height)) * 0.5 * min(1, max(0, fx.chromaticAberration)) * 0.024
        return max(fx.anamorphicGlare > 0 ? 28 : 0, Int(shift.rounded(.up)))
    }
}

public extension LinearFilm {
    /// This film as a part of a larger one that is empty elsewhere.
    func placed(at area: FilmRegion, width: Int, height: Int) -> LinearFilm {
        guard area != FilmRegion(x: 0, y: 0, width: width, height: height), area.width == self.width, area.height == self.height else { return self }
        var film = LinearFilm(width: width, height: height, metadata: metadata)
        for (name, plane) in channels {
            guard case .float(let values) = plane else { continue }
            var whole = [Float](repeating: 0, count: width * height)
            for y in 0..<area.height {
                let start = (area.y + y) * width + area.x
                whole.replaceSubrange(start..<(start + area.width), with: values[(y * area.width)..<((y + 1) * area.width)])
            }
            film.channels[name] = .float(whole)
        }
        return film
    }

    /// The colors inside a region, and nothing around it.
    func cropped(to region: FilmRegion?) throws -> LinearFilm {
        guard let region, region != FilmRegion(x: 0, y: 0, width: width, height: height) else { return self }
        let part = try CompositePlanes(self, .init("Picture")).tile(region)
        return CompositeIO.film(width: region.width, height: region.height, pixels: part.pixels).placed(at: region, width: width, height: height)
    }

    /// What the display step needs besides the colors.
    mutating func carryDisplayInformation(from render: LinearFilm?, engine: RenderEngineKind) {
        metadata[SceneFilmSource.engineKey] = engine.rawValue
        metadata[SceneFilmSource.glowKey] = render?.metadata[SceneFilmSource.glowKey]
        channels[OffscreenRenderer.screenDepthChannel] = render?.channels[OffscreenRenderer.screenDepthChannel]
    }
}

public extension CompositeGraph {
    /// How many pixels beyond a region the graph reads. Nil when an operation needs the whole picture.
    func reach() throws -> Int? {
        let plan = try schedule()
        var reach = [NodeID: Int]()
        for node in plan.order {
            if node.operation.requiresFullFrame { return nil }
            reach[node.id] = (plan.sources[node.id]!.map { reach[$0] ?? 0 }.max() ?? 0) + node.operation.halo
        }
        return outputs.map { reach[$0.node] ?? 0 }.max() ?? 0
    }
}
