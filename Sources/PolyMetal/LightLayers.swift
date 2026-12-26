import Foundation
import Metal
import PolyCore
import PolyEvaluation
import simd

/// A part of the light in a finished picture, as a picture of its own.
public enum LightLayer: String, CaseIterable, Codable, Sendable, Identifiable {
    case matte, reflections, throughGlass, glow, fog, direct, bounced, shadow

    /// These add up to the picture. So do `direct` and `bounced` together with `glow` and `fog`.
    public static let whole: [LightLayer] = [.matte, .reflections, .throughGlass, .glow, .fog]
    public static let bySource: [LightLayer] = [.direct, .bounced]

    public var id: String { rawValue }

    /// The compositing canvas uses the same names.
    public var title: String {
        switch self {
        case .matte: "Matte Light"
        case .reflections: "Reflections"
        case .throughGlass: "Light Through Glass"
        case .glow: "Glow and Sky"
        case .fog: "Fog and Smoke"
        case .direct: "Direct Light"
        case .bounced: "Bounced Light"
        case .shadow: "Shadow"
        }
    }

    public var summary: String {
        switch self {
        case .matte: "Light on surfaces in their own color"
        case .reflections: "Shine and mirrored surroundings"
        case .throughGlass: "Light that came through clear things"
        case .glow: "Glowing surfaces and the background"
        case .fog: "Light in the air"
        case .direct: "Straight from a lamp or the sun"
        case .bounced: "From other surfaces and the sky"
        case .shadow: "The light that something blocks"
        }
    }

    /// The name of the plane in the tracers and in EXR files.
    public var pass: String {
        switch self {
        case .matte: "Diffuse"
        case .reflections: "Glossy"
        case .throughGlass: "Transmission"
        case .glow: "Emission"
        case .fog: "Volume"
        case .direct: "Direct"
        case .bounced: "Indirect"
        case .shadow: "Shadow"
        }
    }
}

/// A finished picture that is also split into its light, so that a compositing app can change each part.
public final class LightLayerPicture: Sendable {
    /// Room for a picture of 4096 by 2160. Every layer takes memory while the picture renders.
    public static let largestPixelCount = 4096 * 2160

    public let width, height: Int
    /// Linear light with alpha, cleaned like the picture that Render saves, before the glow of the scene.
    public let beauty: [SIMD4<Float>]
    let albedo, normal: [SIMD4<Float>]
    let depth: [Float]
    private let planes: [LightLayer: [SIMD4<Float>]]
    /// How much of the light of the picture is in each layer, from 0 to 1. Layers without any light are left out, and `shadow` always is.
    public let shares: [LightLayer: Double]

    init(width: Int, height: Int, film: FilmHalf, planes: [LightLayer: [SIMD4<Float>]]) {
        (self.width, self.height, beauty, albedo, normal, depth) = (width, height, film.color, film.albedo, film.normal, film.depth)
        self.planes = planes
        func light(_ plane: [SIMD4<Float>]) -> Double {
            plane.reduce(0) { $0 + Double(simd_dot(SIMD3($1.x, $1.y, $1.z), SIMD3(0.2126, 0.7152, 0.0722))) }
        }
        let all = max(light(film.color), 1e-12)
        shares = planes.filter { $0.key != .shadow }.mapValues { min(1, light($0) / all) }
    }

    /// Layers that show something, in the order of `LightLayer`.
    public var filled: [LightLayer] { LightLayer.allCases.filter { planes[$0] != nil } }
    /// Linear light. All black where the picture has no such light.
    public func plane(_ layer: LightLayer) -> [SIMD4<Float>] { planes[layer] ?? .init(repeating: .zero, count: width * height) }

    // MARK: Tracing

    /// The planes that are traced. Bounced light is what direct light leaves of the first three.
    private static let traced: [LightLayer] = [.matte, .reflections, .throughGlass, .glow, .fog, .direct, .shadow]

    private struct Part {
        var film: FilmHalf
        var planes: [LightLayer: [SIMD4<Float>]]

        init(count: Int) {
            film = FilmHalf(color: .init(repeating: .zero, count: count), albedo: .init(repeating: .zero, count: count),
                            normal: .init(repeating: .zero, count: count), depth: .init(repeating: 0, count: count))
            planes = [:]
        }

        mutating func add(_ tile: PathTraceTile, width: Int, height: Int) throws {
            guard tile.x >= 0, tile.y >= 0, tile.x + tile.width <= width, tile.y + tile.height <= height else {
                throw PolyCoreError.invalidOperation("The parts of the picture do not fit together.")
            }
            func copy<T>(_ source: [T], to target: inout [T]) {
                for row in 0..<tile.height {
                    let start = (tile.y + row) * width + tile.x, from = row * tile.width
                    target.replaceSubrange(start..<(start + tile.width), with: source[from..<(from + tile.width)])
                }
            }
            copy(tile.beauty, to: &film.color)
            copy(tile.albedo, to: &film.albedo)
            copy(tile.normal, to: &film.normal)
            copy(tile.depth, to: &film.depth)
            for layer in LightLayerPicture.traced {
                guard let plane = tile.passes[layer.pass] else { throw PolyCoreError.invalidOperation("The picture came without its layers.") }
                // A layer takes memory from the first tile with such light on.
                guard planes[layer] != nil || plane.contains(where: { $0.x != 0 || $0.y != 0 || $0.z != 0 }) else { continue }
                copy(plane, to: &planes[layer, default: .init(repeating: .zero, count: width * height)])
            }
        }
    }

    /// Traces the picture once and splits it. The whole picture is the one that Render saves with the same settings, before the glow of the scene and ink lines.
    /// With the denoiser on, every layer is cleaned too, and the layers still add up to the picture.
    public static func trace(_ packet: RenderPacket, width: Int, height: Int, settings: PathTracerSettings, transparentBackground: Bool = false,
                             with tracer: MetalPathTracer, isCancelled: @Sendable () -> Bool = { false },
                             progress: (Double) -> Void = { _ in }) throws -> LightLayerPicture {
        guard width > 0, height > 0, width <= RenderSettings.maxDimension, height <= RenderSettings.maxDimension, width * height <= largestPixelCount else {
            throw PolyCoreError.invalidOperation("Light layers fit pictures up to 4096 by 2160 pixels. Choose a smaller size.")
        }
        var settings = settings
        let clean = settings.enableDenoiser
        settings.enableAOVExport = true
        settings.enableDenoiser = false // Every layer is cleaned by itself.
        let samples = clean ? max(2, settings.samplesPerPixel) : settings.samplesPerPixel
        let counts = clean ? [samples - samples / 2, samples / 2] : [samples]
        let transparent = transparentBackground || packet.environment.preset == .transparent
        var halves = [Part](), done = 0
        for count in counts {
            settings.samplesPerPixel = count
            let plan = PathTraceTilePlan(width: width, height: height, sampleStart: done, transparentBackground: transparent)
            var part = Part(count: width * height)
            try tracer.renderTiles(packet: packet, settings: settings, plan: plan, linesInColor: false, isCancelled: isCancelled, progress: {
                progress(0.94 * (Double(done) + Double(count) * Double($0.completedTiles) / Double(max(1, $0.totalTiles))) / Double(samples))
            }, consume: { try part.add($0, width: width, height: height) })
            halves.append(part)
            done += count
        }
        let share = clean ? Float(samples / 2) / Float(samples) : 0
        let made = try joined(halves, share: share, width: width, height: height, device: tracer.device, isCancelled: isCancelled) { progress(0.94 + 0.06 * $0) }
        return LightLayerPicture(width: width, height: height, film: made.film, planes: fitted(made.planes, to: made.film.color, height: height))
    }

    /// Joins both halves of the samples and removes the grain of the picture and of every layer.
    private static func joined(_ halves: [Part], share: Float, width: Int, height: Int, device: any MTLDevice, isCancelled: () -> Bool,
                               progress: (Double) -> Void) throws -> Part {
        guard halves.count == 2 else { return halves[0] }
        var result = halves[0]
        func whole(_ a: [SIMD4<Float>], _ b: [SIMD4<Float>]) -> [SIMD4<Float>] { zip(a, b).map { $0 + ($1 - $0) * share } }
        result.film.albedo = whole(halves[0].film.albedo, halves[1].film.albedo)
        result.film.normal = whole(halves[0].film.normal, halves[1].film.normal)
        result.film.depth = zip(halves[0].film.depth, halves[1].film.depth).map { $0 + ($1 - $0) * share }
        let filter = try FilmDenoiser(device: device), layers = traced.filter { layer in halves.contains { $0.planes[layer] != nil } }
        result.film.color = try filter.denoise(halves[0].film, halves[1].film, width: width, height: height, isCancelled: isCancelled)
        let none = [SIMD4<Float>](repeating: .zero, count: width * height)
        for (index, layer) in layers.enumerated() {
            guard !isCancelled() else { throw CancellationError() }
            progress(Double(index + 1) / Double(layers.count + 1))
            let pair = halves.map { half in
                var film = half.film
                film.color = zip(half.planes[layer] ?? none, half.film.color).map { SIMD4($0.x, $0.y, $0.z, $1.w) }
                return film
            }
            result.planes[layer] = try filter.denoise(pair[0], pair[1], width: width, height: height, isCancelled: isCancelled)
        }
        return result
    }

    /// Makes the layers add up to the picture in every pixel. Each keeps its part of the light, so nothing turns negative.
    static func fitted(_ planes: [LightLayer: [SIMD4<Float>]], to beauty: [SIMD4<Float>], height: Int) -> [LightLayer: [SIMD4<Float>]] {
        let count = beauty.count, width = count / max(1, height), order = LightLayer.whole + LightLayer.bySource
        let matte = planes[.matte], shine = planes[.reflections], glass = planes[.throughGlass], glow = planes[.glow], fog = planes[.fog], straight = planes[.direct]
        func light(_ value: SIMD4<Float>?) -> SIMD3<Float> { value.map { simd_max(SIMD3($0.x, $0.y, $0.z), .zero) } ?? .zero }
        /// `a / b`, and 0 where there is next to nothing to divide by.
        func part(_ a: SIMD3<Float>, of b: SIMD3<Float>) -> SIMD3<Float> { (a / simd_max(b, SIMD3(repeating: 1e-8))).replacing(with: 0, where: b .<= 1e-8) }
        let all = [SIMD4<Float>](unsafeUninitializedCapacity: count * order.count) { buffer, filled in
            // Every row writes its own pixels.
            nonisolated(unsafe) let output = buffer.baseAddress!
            DispatchQueue.concurrentPerform(iterations: height) { y in
                for i in (y * width)..<((y + 1) * width) {
                    let whole = light(beauty[i])
                    var a = light(matte?[i]), b = light(shine?[i]), c = light(glass?[i]), d = light(glow?[i]), e = light(fog?[i])
                    // Traced direct and bounced light are together the light of the first three.
                    let direct = simd_min(part(light(straight?[i]), of: a + b + c), .one), sum = a + b + c + d + e, gain = part(whole, of: sum)
                    a *= gain; b *= gain; c *= gain; d *= gain; e *= gain
                    a.replace(with: whole, where: sum .<= 1e-8)
                    let surfaces = a + b + c, first = surfaces * direct
                    for (k, value) in [a, b, c, d, e, first, surfaces - first].enumerated() { (output + k * count + i).initialize(to: SIMD4(value, 0)) }
                }
            }
            filled = count * order.count
        }
        var made = [LightLayer: [SIMD4<Float>]]()
        for (k, layer) in order.enumerated() {
            let plane = all[(k * count)..<((k + 1) * count)]
            if plane.contains(where: { $0 != .zero }) { made[layer] = Array(plane) }
        }
        if let shadow = planes[.shadow] { made[.shadow] = shadow.map { SIMD4(light($0), 0) } }
        return made
    }

    // MARK: Files

    /// The picture with the chosen layers for a compositing app, in full range. Layers without light are black, so every file has the same ones.
    /// Surface colors, directions and distances come along. The glow of the scene is left to the compositing, or the layers would not add up.
    public func film(_ layers: [LightLayer] = LightLayer.allCases) -> LinearFilm {
        var film = CompositeIO.film(width: width, height: height, pixels: beauty)
        film.setRGB("ViewLayer.Albedo", albedo)
        film.setXYZ("ViewLayer.Normal", normal)
        film.channels["ViewLayer.Depth.Z"] = .float(depth)
        for layer in layers { film.setRGB("ViewLayer." + layer.pass, plane(layer)) }
        return film
    }
}

extension MetalPathTracer {
    /// The whole picture as Render saves it, or one layer in the same exposure and color on black. The glow of the scene is only in the whole picture.
    public func finishedPNG(_ picture: LightLayerPicture, layer: LightLayer? = nil, look packet: RenderPacket, sceneGlow: Bool = true,
                            transparentBackground: Bool = false) throws -> Data {
        let transparent = layer == nil && (transparentBackground || packet.environment.preset == .transparent)
        let pixels = layer.map { picture.plane($0).map { SIMD4($0.x, $0.y, $0.z, 1) } } ?? picture.beauty
        return try OffscreenRenderer.encodeSRGBPNG(
            rgba8Bytes: display(pixels, width: picture.width, height: picture.height, look: packet, sceneGlow: sceneGlow, transparentBackground: transparent, isPart: layer != nil),
            width: picture.width, height: picture.height, transparentBackground: transparent)
    }

    /// Writes the picture and the chosen layers that show something into a folder, named by their titles.
    public func writePictures(_ picture: LightLayerPicture, layers: [LightLayer], to folder: URL, look packet: RenderPacket, sceneGlow: Bool = true,
                              transparentBackground: Bool = false) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let shown: [LightLayer?] = [nil] + picture.filled.filter(layers.contains)
        return try shown.map { layer in
            let file = folder.appendingPathComponent((layer?.title ?? "Picture") + ".png")
            try finishedPNG(picture, layer: layer, look: packet, sceneGlow: sceneGlow, transparentBackground: transparentBackground).write(to: file, options: .atomic)
            return file
        }
    }
}
