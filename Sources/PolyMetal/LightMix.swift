import Foundation
import Metal
import PolyCore
import PolyEvaluation
import simd

/// How one light group is changed after rendering.
public struct LightMix: Sendable, Equatable, Codable {
    public static let stopsRange = -8.0...8.0
    /// Each step up doubles the light.
    public var stops: Double
    /// Linear RGB that multiplies the light.
    public var tint: SIMD3<Double>
    public var isOn: Bool

    public init(stops: Double = 0, tint: SIMD3<Double> = .one, isOn: Bool = true) {
        self.stops = stops
        self.tint = tint
        self.isOn = isOn
    }

    public var isNeutral: Bool { self == LightMix() }
    public var gain: SIMD3<Double> { isOn ? tint * exp2(stops) : .zero }

    public func validate() throws {
        guard Self.stopsRange.contains(stops) else { throw PolyCoreError.invalidOperation("Change a light group by -8 to 8 stops.") }
        guard tint.isFinite, tint.min() >= 0, tint.max() <= 100 else {
            throw PolyCoreError.invalidOperation("Give the tint of a light group as red, green and blue from 0 to 100.")
        }
    }
}

/// A finished picture that still knows the light of each group, so the lights can be mixed without rendering again.
public final class LightMixPicture: Sendable {
    public let width, height: Int
    /// Light groups in alphabetical order, then all other light.
    public let names: [String]
    /// All samples, or two halves of them, which the noise filter compares.
    private let halves: [Part]
    /// How much the second half counts.
    private let share: Float

    /// What some of the samples show.
    struct Part: Sendable {
        var film: FilmHalf
        /// The named groups. The other light is what they leave of the picture.
        var groups: [[SIMD4<Float>]]
    }

    private init(width: Int, height: Int, names: [String], halves: [Part], share: Float) {
        (self.width, self.height, self.names, self.halves, self.share) = (width, height, names, halves, share)
    }

    /// The picture as it was traced.
    var beauty: [SIMD4<Float>] { whole(halves.map(\.film.color)) }

    private func whole(_ planes: [[SIMD4<Float>]]) -> [SIMD4<Float>] {
        planes.count == 1 ? planes[0] : zip(planes[0], planes[1]).map { $0 + ($1 - $0) * share }
    }

    /// Joins the tiles of one picture that was traced with passes.
    private struct Collector {
        private let width, height: Int
        private(set) var names: [String]?
        private var beauty, albedo, normal: [SIMD4<Float>]
        private var depth: [Float]
        private var parts = [[SIMD4<Float>]]()

        init(width: Int, height: Int) {
            (self.width, self.height) = (width, height)
            beauty = .init(repeating: .zero, count: width * height)
            albedo = beauty
            normal = beauty
            depth = .init(repeating: 0, count: width * height)
        }

        mutating func add(_ tile: PathTraceTile) throws {
            let prefix = LightGroupPasses.prefix, other = prefix + LightGroupPasses.other
            guard tile.passes[other] != nil else {
                throw PolyCoreError.invalidOperation("This scene has no light groups. Give lights a group first.")
            }
            let found = tile.passes.keys.filter { $0.hasPrefix(prefix) && $0 != other }.map { String($0.dropFirst(prefix.count)) }.sorted()
            if names == nil {
                names = found
                parts = found.map { _ in .init(repeating: .zero, count: width * height) }
            }
            guard names == found, tile.x >= 0, tile.y >= 0, tile.x + tile.width <= width, tile.y + tile.height <= height else {
                throw PolyCoreError.invalidOperation("The parts of the picture do not fit together.")
            }
            func copy<T>(_ source: [T], to target: inout [T]) {
                for row in 0..<tile.height {
                    let start = (tile.y + row) * width + tile.x, from = row * tile.width
                    target.replaceSubrange(start..<(start + tile.width), with: source[from..<(from + tile.width)])
                }
            }
            copy(tile.beauty, to: &beauty)
            copy(tile.albedo, to: &albedo)
            copy(tile.normal, to: &normal)
            copy(tile.depth, to: &depth)
            for (i, name) in found.enumerated() { if let plane = tile.passes[prefix + name] { copy(plane, to: &parts[i]) } }
        }

        func finish() -> Part {
            Part(film: FilmHalf(color: beauty, albedo: albedo, normal: normal, depth: depth), groups: parts)
        }
    }

    /// Traces the picture once. Groups without a change then show exactly this picture.
    /// With the denoiser on, both halves of the samples are kept, so that every mix can be cleaned like a final picture.
    public static func trace(_ packet: RenderPacket, width: Int, height: Int, settings: PathTracerSettings, transparentBackground: Bool = false,
                             with tracer: MetalPathTracer, isCancelled: @Sendable () -> Bool = { false },
                             progress: (Double) -> Void = { _ in }) throws -> LightMixPicture {
        var settings = settings
        let clean = settings.enableDenoiser
        settings.enableAOVExport = true
        settings.enableDenoiser = false // The mix is cleaned up as a whole.
        let samples = clean ? max(2, settings.samplesPerPixel) : settings.samplesPerPixel
        let counts = clean ? [samples - samples / 2, samples / 2] : [samples]
        let transparent = transparentBackground || packet.environment.preset == .transparent
        var names = [String](), halves = [Part](), done = 0
        for count in counts {
            settings.samplesPerPixel = count
            let plan = PathTraceTilePlan(width: width, height: height, sampleStart: done, transparentBackground: transparent)
            var collector = Collector(width: width, height: height)
            try tracer.renderTiles(packet: packet, settings: settings, plan: plan, linesInColor: false, isCancelled: isCancelled, progress: {
                progress((Double(done) + Double(count) * Double($0.completedTiles) / Double(max(1, $0.totalTiles))) / Double(samples))
            }, consume: { try collector.add($0) })
            guard let found = collector.names else { throw PolyCoreError.invalidOperation("Nothing was rendered.") }
            names = found
            halves.append(collector.finish())
            done += count
        }
        return LightMixPicture(width: width, height: height, names: names + [LightGroupPasses.other], halves: halves,
                               share: clean ? Float(samples / 2) / Float(samples) : 0)
    }

    /// The linear picture with the lights mixed. Unknown names are refused.
    public func mixed(_ mixes: [String: LightMix]) throws -> [SIMD4<Float>] {
        try whole(mixedHalves(mixes).map(\.color))
    }

    /// Both halves with the lights mixed, or all samples when the picture was traced without the denoiser.
    func mixedHalves(_ mixes: [String: LightMix]) throws -> [FilmHalf] {
        for (name, mix) in mixes {
            guard names.contains(name) else {
                throw PolyCoreError.invalidOperation("There is no light group named \(name). This picture has: \(names.joined(separator: ", ")).")
            }
            try mix.validate()
        }
        func gain(_ name: String) -> SIMD4<Float> { SIMD4(SIMD3<Float>(mixes[name]?.gain ?? .one), 1) }
        let rest = gain(LightGroupPasses.other)
        return halves.map { half in
            var film = half.film
            let changes = zip(names, half.groups).compactMap { name, group -> (SIMD4<Float>, [SIMD4<Float>])? in
                let change = gain(name) - rest
                return change == .zero ? nil : (change, group)
            }
            if rest != .one || !changes.isEmpty { film.color = mixed(film.color, rest: rest, changes: changes) }
            return film
        }
    }

    private func mixed(_ beauty: [SIMD4<Float>], rest: SIMD4<Float>, changes: [(SIMD4<Float>, [SIMD4<Float>])]) -> [SIMD4<Float>] {
        Array(unsafeUninitializedCapacity: beauty.count) { buffer, count in
            // Every row writes its own pixels.
            nonisolated(unsafe) let output = buffer.baseAddress!
            DispatchQueue.concurrentPerform(iterations: height) { y in
                for i in (y * width)..<((y + 1) * width) {
                    var color = beauty[i] * rest
                    for (change, group) in changes { color += group[i] * change }
                    color = simd_max(color, .zero)
                    color.w = beauty[i].w
                    (output + i).initialize(to: color)
                }
            }
            count = beauty.count
        }
    }

    /// The mix as a linear film, with each group as it is in the mix.
    public func film(_ mixes: [String: LightMix]) throws -> LinearFilm {
        let result = try mixed(mixes)
        var film = CompositeIO.film(width: width, height: height, pixels: result), rest = result
        for (index, name) in names.dropLast().enumerated() {
            let gain = SIMD4(SIMD3<Float>(mixes[name]?.gain ?? .one), 0)
            let plane = whole(halves.map { $0.groups[index] }).map { $0 * gain }
            for i in rest.indices { rest[i] -= plane[i] }
            film.setRGB("ViewLayer." + LightGroupPasses.prefix + name, plane)
        }
        film.setRGB("ViewLayer." + LightGroupPasses.prefix + LightGroupPasses.other, rest)
        return film
    }
}

extension MetalPathTracer {
    /// A mix with the same cleanup, glow, exposure and lens effects as a rendered picture, as sRGB bytes.
    public func finished(_ picture: LightMixPicture, mixes: [String: LightMix], look packet: RenderPacket, denoise: Bool,
                         sceneGlow: Bool = true, transparentBackground: Bool = false) throws -> [UInt8] {
        // A picture that was traced without the denoiser has no halves to compare and stays as it is.
        let halves = try picture.mixedHalves(mixes)
        let pixels = try denoise && halves.count == 2
            ? FilmDenoiser(device: device).denoise(halves[0], halves[1], width: picture.width, height: picture.height) : picture.mixed(mixes)
        return try display(pixels, width: picture.width, height: picture.height, look: packet, sceneGlow: sceneGlow, transparentBackground: transparentBackground)
    }

    /// Linear light with the glow of the scene, exposure, color, ink lines and lens effects of a rendered picture, as sRGB bytes.
    /// A part of the light has no glow of the scene, lines or lens effects, which belong to the whole picture.
    func display(_ light: [SIMD4<Float>], width: Int, height: Int, look packet: RenderPacket, sceneGlow: Bool = true, transparentBackground: Bool,
                 isPart: Bool = false) throws -> [UInt8] {
        let transparent = !isPart && (transparentBackground || packet.environment.preset == .transparent)
        let region = MTLRegionMake2D(0, 0, width, height)
        let glow = sceneGlow && !isPart ? SceneGlow(packet.environment.postProcess, exposureStops: packet.environment.exposureStops) : nil
        var pixels = light
        if !isPart {
            try drawWeather(on: &pixels, part: InkPart(left: 0, top: 0, width: width, height: height, fullWidth: width, fullHeight: height), packet: packet, forRender: true)
        }
        glow?.add(to: &pixels, width: width, height: height)
        var linear = try makeTexture(pixelFormat: .rgba32Float, width: width, height: height, usage: [.shaderRead, .shaderWrite], storage: .shared, label: "MacPoly.Finish")
        pixels.withUnsafeBytes { linear.replace(region: region, mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: width * 16) }
        let output = try makeTexture(pixelFormat: .rgba8Unorm, width: width, height: height, usage: [.shaderRead, .shaderWrite], storage: .shared,
                                     label: "MacPoly.Finish.Display")
        guard let commands = commandQueue.makeCommandBuffer() else {
            throw PolyMetalError.commandExecutionFailed("Could not start finishing the picture.")
        }
        commands.label = "MacPoly.Finish"
        if !isPart { linear = try drawInk(InkRenderer(), over: linear, part: InkPart(linear), packet: packet, commands: commands) }
        let effects = packet.environment.postProcess
        try encodeResolveSRGB(commandBuffer: commands, linearBeauty: linear, outputSRGB: output, exposureStops: packet.environment.exposureStops,
                          transparentBackground: transparent, applyToneMap: true, encodeSRGB: true, toneMapper: effects.toneMapper,
                          anamorphicGlare: isPart ? 0 : effects.anamorphicGlare, chromaticAberration: isPart ? 0 : effects.chromaticAberration,
                          vignetteIntensity: isPart ? 0 : effects.vignetteIntensity, colorLook: effects.colorLook, filmGrain: isPart ? 0 : effects.filmGrain)
        let shine = glow != nil && transparent && packet.filmColor == nil ? try encodeLight(of: linear, packet: packet, commands: commands) : nil
        commands.commit()
        try finish(commands) { $0 }
        if let color = packet.filmColor {
            var drawn = pixels
            drawn.withUnsafeMutableBytes { linear.getBytes($0.baseAddress!, bytesPerRow: width * 16, from: region, mipmapLevel: 0) }
            var bytes = color.displayRGBA8(drawn, premultiplied: true)
            if glow != nil, transparent { GlowPicture.uncover(&bytes, light: color.lightRGBA8(drawn)) }
            return bytes
        }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { output.getBytes($0.baseAddress!, bytesPerRow: width * 4, from: region, mipmapLevel: 0) }
        if let shine { GlowPicture.uncover(&bytes, light: self.bytes(of: shine)) }
        return bytes
    }

    public func finishedPNG(_ picture: LightMixPicture, mixes: [String: LightMix], look packet: RenderPacket, denoise: Bool,
                            sceneGlow: Bool = true, transparentBackground: Bool = false) throws -> Data {
        try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: finished(picture, mixes: mixes, look: packet, denoise: denoise, sceneGlow: sceneGlow, transparentBackground: transparentBackground),
                                            width: picture.width, height: picture.height,
                                            transparentBackground: transparentBackground || packet.environment.preset == .transparent)
    }
}

// MARK: - Back to the scene

extension LightMix {
    /// The lights of a snapshot by the name their group has in a picture.
    public static func lights(in snapshot: DocumentSnapshot) -> [String: [ObjectID]] {
        var found = [String: [ObjectID]]()
        for id in snapshot.objectOrder {
            guard let group = snapshot.objects[id]?.kind.lightData?.shaping.group else { continue }
            found[LightGroupPasses.label(group), default: []].append(id)
        }
        return found
    }

    /// One step that gives the lights of each group the strength and color of the mix. Groups that are off leave the final picture.
    /// Nil when nothing changes. Other light is the sky, glowing surfaces and lights without a group, so it stays as it is.
    public static func command(for mixes: [String: LightMix], in snapshot: DocumentSnapshot) throws -> DocumentCommand? {
        let groups = lights(in: snapshot)
        var commands = [DocumentCommand](), hidden = [ObjectID]()
        for name in mixes.keys.sorted() where name != LightGroupPasses.other {
            guard let mix = mixes[name], !mix.isNeutral else { continue }
            guard let ids = groups[name] else { throw PolyCoreError.invalidOperation("There is no light group named \(name) in the scene.") }
            try mix.validate()
            if !mix.isOn { hidden += ids; continue }
            for id in ids {
                guard var light = snapshot.objects[id]?.kind.lightData else { continue }
                var color = light.color * mix.tint, stops = light.shaping.exposureStops + mix.stops
                // A color brighter than white becomes exposure.
                if color.max() > 1, color.max() > light.color.max() {
                    stops += log2(color.max())
                    color /= color.max()
                }
                guard LightShaping.exposureRange.contains(stops) else {
                    throw PolyCoreError.invalidOperation("\(snapshot.objects[id]?.name ?? name) cannot take that much change. Its exposure would leave the range from -20 to 20.")
                }
                light.color = color
                light.shaping.exposureStops = stops
                commands.append(.updateLight(objectID: id, light: light))
            }
        }
        if !hidden.isEmpty { commands.append(.setRenderIncluded(objectIDs: hidden, renderVisible: false)) }
        return commands.isEmpty ? nil : .batch(commands: commands, label: "Mix Lights")
    }

    /// One step that gives every light without a group one of its own, named like the light. Nil when there is no such light, or more than fit.
    public static func commandToGroupEachLight(in snapshot: DocumentSnapshot) -> DocumentCommand? {
        var taken = Set(lights(in: snapshot).keys)
        let loose = snapshot.objectOrder.filter { snapshot.objects[$0]?.renderVisible == true && snapshot.objects[$0]?.kind.lightData.map { $0.shaping.group == nil } == true }
        guard !loose.isEmpty, taken.count + loose.count <= LightGroupPasses.limit else { return nil }
        let commands = loose.compactMap { id -> DocumentCommand? in
            guard let object = snapshot.objects[id], var light = object.kind.lightData else { return nil }
            let base = String(object.name.prefix(LightShaping.groupLengthLimit - 4))
            var name = base, number = 2
            while taken.contains(LightGroupPasses.label(name)) || LightGroupPasses.label(name) == LightGroupPasses.other { name = "\(base) \(number)"; number += 1 }
            taken.insert(LightGroupPasses.label(name))
            light.shaping.group = name
            return .updateLight(objectID: id, light: light)
        }
        return .batch(commands: commands, label: "Group Lights")
    }
}
