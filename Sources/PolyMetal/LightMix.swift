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
    let beauty: [SIMD4<Float>]
    let albedo, normal: [SIMD4<Float>]
    let depth: [Float]
    /// The named groups. The other light is what they leave of the picture.
    private let parts: [[SIMD4<Float>]]

    private init(width: Int, height: Int, names: [String], beauty: [SIMD4<Float>], albedo: [SIMD4<Float>], normal: [SIMD4<Float>],
                 depth: [Float], parts: [[SIMD4<Float>]]) {
        (self.width, self.height, self.names, self.beauty) = (width, height, names, beauty)
        (self.albedo, self.normal, self.depth, self.parts) = (albedo, normal, depth, parts)
    }

    /// Joins the tiles of one picture that was traced with passes.
    public struct Collector {
        private let width, height: Int
        private var names: [String]?
        private var beauty, albedo, normal: [SIMD4<Float>]
        private var depth: [Float]
        private var parts = [[SIMD4<Float>]]()

        public init(width: Int, height: Int) {
            (self.width, self.height) = (width, height)
            beauty = .init(repeating: .zero, count: width * height)
            albedo = beauty
            normal = beauty
            depth = .init(repeating: 0, count: width * height)
        }

        public mutating func add(_ tile: PathTraceTile) throws {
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

        public func finish() throws -> LightMixPicture {
            guard let names else { throw PolyCoreError.invalidOperation("Nothing was rendered.") }
            return LightMixPicture(width: width, height: height, names: names + [LightGroupPasses.other], beauty: beauty, albedo: albedo,
                                   normal: normal, depth: depth, parts: parts)
        }
    }

    /// Traces the picture once. Groups without a change then show exactly this picture.
    public static func trace(_ packet: RenderPacket, width: Int, height: Int, settings: PathTracerSettings, transparentBackground: Bool = false,
                             with tracer: MetalPathTracer, isCancelled: @Sendable () -> Bool = { false },
                             progress: (Double) -> Void = { _ in }) throws -> LightMixPicture {
        var settings = settings
        settings.enableAOVExport = true
        settings.enableDenoiser = false // The mix is cleaned up as a whole.
        let transparent = transparentBackground || packet.environment.preset == .transparent
        let plan = PathTraceTilePlan(width: width, height: height, transparentBackground: transparent)
        var collector = Collector(width: width, height: height)
        try tracer.renderTiles(packet: packet, settings: settings, plan: plan, isCancelled: isCancelled,
                               progress: { progress(Double($0.completedTiles) / Double(max(1, $0.totalTiles))) }, consume: { try collector.add($0) })
        return try collector.finish()
    }

    /// The linear picture with the lights mixed. Unknown names are refused.
    public func mixed(_ mixes: [String: LightMix]) throws -> [SIMD4<Float>] {
        for (name, mix) in mixes {
            guard names.contains(name) else {
                throw PolyCoreError.invalidOperation("There is no light group named \(name). This picture has: \(names.joined(separator: ", ")).")
            }
            try mix.validate()
        }
        func gain(_ name: String) -> SIMD4<Float> { SIMD4(SIMD3<Float>(mixes[name]?.gain ?? .one), 1) }
        let rest = gain(LightGroupPasses.other)
        let changes = zip(names, parts).compactMap { name, part -> (SIMD4<Float>, [SIMD4<Float>])? in
            let change = gain(name) - rest
            return change == .zero ? nil : (change, part)
        }
        guard rest != .one || !changes.isEmpty else { return beauty }
        return Array(unsafeUninitializedCapacity: beauty.count) { buffer, count in
            // Every row writes its own pixels.
            nonisolated(unsafe) let output = buffer.baseAddress!
            DispatchQueue.concurrentPerform(iterations: height) { y in
                for i in (y * width)..<((y + 1) * width) {
                    var color = beauty[i] * rest
                    for (change, part) in changes { color += part[i] * change }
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
        for (name, part) in zip(names, parts) {
            let gain = SIMD4(SIMD3<Float>(mixes[name]?.gain ?? .one), 0)
            let plane = part.map { $0 * gain }
            for i in rest.indices { rest[i] -= plane[i] }
            film.setRGB("ViewLayer." + LightGroupPasses.prefix + name, plane)
        }
        film.setRGB("ViewLayer." + LightGroupPasses.prefix + LightGroupPasses.other, rest)
        return film
    }
}

extension MetalPathTracer {
    /// A mix with the same cleanup, exposure and lens effects as a rendered picture, as sRGB bytes.
    public func finished(_ picture: LightMixPicture, mixes: [String: LightMix], look packet: RenderPacket, denoise: Bool,
                         transparentBackground: Bool = false) throws -> [UInt8] {
        let width = picture.width, height = picture.height
        let transparent = transparentBackground || packet.environment.preset == .transparent
        let region = MTLRegionMake2D(0, 0, width, height)
        func texture<T>(_ values: [T], _ format: MTLPixelFormat, _ label: String) throws -> any MTLTexture {
            let made = try makeTexture(pixelFormat: format, width: width, height: height, usage: [.shaderRead, .shaderWrite], storage: .shared, label: label)
            values.withUnsafeBytes { made.replace(region: region, mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: width * MemoryLayout<T>.stride) }
            return made
        }
        var linear = try texture(picture.mixed(mixes), .rgba32Float, "MacPoly.LightMix")
        let output = try makeTexture(pixelFormat: .rgba8Unorm, width: width, height: height, usage: [.shaderRead, .shaderWrite], storage: .shared,
                                     label: "MacPoly.LightMix.Display")
        guard let commands = commandQueue.makeCommandBuffer() else {
            throw PolyMetalError.commandExecutionFailed("Could not start mixing the lights.")
        }
        commands.label = "MacPoly.LightMix"
        if denoise {
            func scratch(_ storage: MTLStorageMode) throws -> any MTLTexture {
                try makeTexture(pixelFormat: .rgba32Float, width: width, height: height, usage: [.shaderRead, .shaderWrite], storage: storage, label: "MacPoly.LightMix.Clean")
            }
            linear = encodeAtrousDenoiser(commandBuffer: commands, inputBeauty: linear, pingTexture: try scratch(.shared), pongTexture: try scratch(.private),
                                          aovAlbedo: try texture(picture.albedo.map { SIMD4<Float16>($0) }, .rgba16Float, "MacPoly.LightMix.Albedo"),
                                          aovNormal: try texture(picture.normal.map { SIMD4<Float16>($0) }, .rgba16Float, "MacPoly.LightMix.Normal"),
                                          aovDepth: try texture(picture.depth, .r32Float, "MacPoly.LightMix.Depth"), stepSizes: [1, 2, 4, 8, 16])
        }
        let effects = packet.environment.postProcess
        encodeResolveSRGB(commandBuffer: commands, linearBeauty: linear, outputSRGB: output, exposureStops: packet.environment.exposureStops,
                          transparentBackground: transparent, applyToneMap: true, encodeSRGB: true, toneMapper: effects.toneMapper,
                          anamorphicGlare: effects.anamorphicGlare, chromaticAberration: effects.chromaticAberration,
                          vignetteIntensity: effects.vignetteIntensity, colorLook: effects.colorLook, filmGrain: effects.filmGrain)
        commands.commit()
        try finish(commands) { $0 }
        if let color = packet.filmColor {
            var pixels = [SIMD4<Float>](repeating: .zero, count: width * height)
            pixels.withUnsafeMutableBytes { linear.getBytes($0.baseAddress!, bytesPerRow: width * 16, from: region, mipmapLevel: 0) }
            return color.displayRGBA8(pixels, premultiplied: true)
        }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { output.getBytes($0.baseAddress!, bytesPerRow: width * 4, from: region, mipmapLevel: 0) }
        return bytes
    }

    public func finishedPNG(_ picture: LightMixPicture, mixes: [String: LightMix], look packet: RenderPacket, denoise: Bool,
                            transparentBackground: Bool = false) throws -> Data {
        try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: finished(picture, mixes: mixes, look: packet, denoise: denoise, transparentBackground: transparentBackground),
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
