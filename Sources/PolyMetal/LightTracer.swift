import Foundation
import PolyCore
import PolyAutomation
import PolyEvaluation
import simd

private typealias RGB = SIMD3<Float>

struct CPUSky: Sendable {
    let width: Int, height: Int, values: [Float], strength: Float, turn: Float

    func light(_ d: SIMD3<Float>) -> SIMD3<Float> {
        guard strength > 0 else { return .zero }
        let c = cos(turn), s = sin(turn), x = d.x * c - d.z * s, z = d.x * s + d.z * c
        // Match the Metal meridian even when rotation produces negative zero.
        let u: Float = x == 0 && z == 0 ? 0.5 : atan2(z, x) / (2 * .pi) + 0.5
        let v = acos(min(1, max(-1, d.y))) / .pi
        let i = (min(height - 1, Int(v * Float(height))) * width + min(width - 1, max(0, Int(u * Float(width))))) * 4
        return SIMD3<Float>(values[i], values[i + 1], values[i + 2]) * strength
    }
}

/// Follows light to the surfaces of a scene on the processor, for images of baked light. It needs no Metal device.
/// Surfaces pass light on evenly in all directions, as light in games usually does. Glass lets it through in its color.
public struct LightTracer: Sendable {
    private struct Surface: Sendable {
        var color = RGB(repeating: 0.5), alpha: Float = 1, metal: Float = 0, glow = RGB.zero, glass: Float = 0
        var mode = AlphaMode.opaque
        var colorMap, metalMap, glowMap: ImageID?
    }

    private let scene: CPURayScene
    /// Lamps with a size throw soft shadows and need many tries. The others look the same every time.
    private let wide: [EvaluatedLight], sharp: [EvaluatedLight]
    private let all: [EvaluatedLight]
    /// Lamps with a size, an outline or a pattern.
    private let shapes: [ObjectID: LightShapes.Shape]
    private let objects: [UInt32: ObjectID]
    private let surfaces: [MaterialID: Surface]
    private let maps: [ImageID: TexturePaintCanvas]
    private let finishes: [ImageID: SurfaceDataMap]
    private let sky: CPUSky
    private let calibrated: Bool
    private static let near: Float = 0.00005

    public init(_ packet: RenderPacket, isCancelled: @Sendable () -> Bool = { Task.isCancelled }) throws {
        guard !packet.hasBlockingErrors else { throw PolyCoreError.invalidOperation("Repair the scene before its light can be baked.") }
        let masks = Set(packet.materials.compactMap { id, material -> MaterialID? in
            if case .mask = material.alphaMode { return id }
            return nil
        })
        scene = try CPURayScene(packet: packet, filteredMaterials: masks, isCancelled: isCancelled)
        all = packet.lights.filter { $0.renderVisible && $0.intensity > 0 }
        let shapes = Dictionary(zip(all.map(\.objectID), LightShapes(all, images: packet.images).shapes).filter { !$0.1.isPlain }) { first, _ in first }
        wide = all.filter { LampSample.isWide($0, shape: shapes[$0.objectID]) }
        sharp = all.filter { !LampSample.isWide($0, shape: shapes[$0.objectID]) }
        self.shapes = shapes
        objects = packet.pickIDToObjectID
        calibrated = packet.calibratedLighting
        var surfaces = [MaterialID: Surface](), maps = [ImageID: TexturePaintCanvas](), finishes = [ImageID: SurfaceDataMap]()
        for (id, material) in packet.materials {
            func map(_ binding: TextureBinding?, finish: Bool = false) throws -> ImageID? {
                // Rays know the ordinary map of a surface only.
                guard let binding, binding.uvLayerID == nil, binding.udimTiles == nil, let image = packet.images[binding.imageID],
                      !image.isMissingOrCorrupt, image.format != .hdr else { return nil }
                if finish {
                    if finishes[binding.imageID] == nil { finishes[binding.imageID] = try SurfaceDataMap(image) }
                } else if maps[binding.imageID] == nil { maps[binding.imageID] = try TexturePaintCanvas(decoding: image) }
                return binding.imageID
            }
            if isCancelled() { throw CancellationError() }
            var surface = Surface()
            let base = SIMD4<Float>(material.baseColorFactor)
            surface.color = RGB(base.x, base.y, base.z)
            surface.alpha = base.w
            surface.metal = Float(material.metallicFactor)
            surface.glow = RGB(material.emissiveFactor)
            surface.glass = Float(material.transmissionFactor)
            surface.mode = material.alphaMode
            surface.colorMap = try map(material.baseColorTexture)
            surface.metalMap = try map(material.metallicRoughnessTexture, finish: true)
            surface.glowMap = try map(material.emissiveTexture)
            surfaces[id] = surface
        }
        self.surfaces = surfaces
        self.maps = maps
        self.finishes = finishes
        let environment = packet.environment
        let dome: HDRIImageBuffer
        if let sunSky = environment.sunSky {
            // The sun is a lamp of the scene. Its small disc in the sky would only add grain.
            dome = HDRILoader.sky(sunSky, width: 256, height: 128, showsSun: false)
        } else if let id = environment.hdriImageID, let image = packet.images[id], !image.isMissingOrCorrupt,
           let decoded = try? HDRILoader.decodeRadianceHDR(data: image.encodedBytes) {
            dome = decoded
        } else {
            dome = HDRILoader.generateProceduralHDRI(preset: environment.preset, softAurora: environment.softAurora)
        }
        sky = CPUSky(width: dome.width, height: dome.height, values: dome.float32RGBA, strength: Float(environment.ambientIntensity * environment.nightLift),
                  turn: Float(environment.hdriRotationDegrees * .pi / 180))
    }

    /// Light on every point, as what a white surface there would send back. The fourth value is zero for a point inside another object.
    public func light(on points: [LightBakePoint], samples: Int, bounces: Int, progress: (Double) -> Void = { _ in }) throws -> [SIMD4<Float>] {
        var result = [SIMD4<Float>](repeating: .zero, count: points.count)
        let chunk = 256, wave = chunk * 64
        for start in stride(from: 0, to: points.count, by: wave) {
            try Task.checkCancellation()
            let end = min(points.count, start + wave)
            result.withUnsafeMutableBufferPointer { out in
                nonisolated(unsafe) let out = out
                DispatchQueue.concurrentPerform(iterations: (end - start + chunk - 1) / chunk) { part in
                    let first = start + part * chunk
                    for i in first..<min(end, first + chunk) { out[i] = light(on: points[i], number: i, samples: samples, bounces: bounces) }
                }
            }
            progress(Double(end) / Double(points.count))
        }
        return result
    }

    private func light(on point: LightBakePoint, number: Int, samples: Int, bounces: Int) -> SIMD4<Float> {
        var random = RaySampler(number, 0, 0), sum = RGB.zero, behind = 0
        let lift = max(Self.near * 4, min(0.002, point.spacing * 0.02)), origin = point.position + point.face * lift
        let tries = min(samples, 8)
        // Lamps of a size need many tries for a soft shadow. A shift from point to point turns bands into fine grain.
        for sample in 0..<samples {
            random = RaySampler(number, 0, sample, stratified: true)
            sum += light(of: wide, on: point.object, at: origin, normal: point.normal, face: point.face, random: &random)
            // A few tries are for see-through surfaces, which let some of the rays pass.
            if sample < tries { sum += light(of: sharp, on: point.object, at: origin, normal: point.normal, face: point.face, random: &random) * (Float(samples) / Float(tries)) }
            var direction = random.hemisphere(point.normal)
            let rise = simd_dot(direction, point.face)
            if rise <= 0 { direction = simd_normalize(direction + point.face * (0.02 - rise)) }
            var inside = false
            sum += arriving(from: origin, direction, bounces: bounces, inside: &inside, random: &random)
            if inside { behind += 1 }
        }
        // Rays that meet the back of closed surfaces start inside something.
        guard behind * 2 <= samples else { return .zero }
        let value = sum / Float(samples)
        guard value.x.isFinite, value.y.isFinite, value.z.isFinite else { return .zero }
        return SIMD4(value, 1)
    }

    /// Lamps at one point of a white surface that sends light back evenly.
    private func light(of lights: [EvaluatedLight], on object: ObjectID?, at p: RGB, normal: RGB, face: RGB, random: inout RaySampler) -> RGB {
        var sum = RGB.zero
        for light in lights {
            if let object, !light.shaping.reach.includes(object) { continue }
            let shape = shapes[light.objectID], draw = LampSample.isWide(light, shape: shape) ? random.pair() : .zero
            guard let lamp = LampSample(light, at: p, draw: draw, calibrated: calibrated, shape: shape) else { continue }
            let slope = simd_dot(normal, lamp.direction)
            guard slope > 0, simd_dot(face, lamp.direction) > 0 else { continue }
            var way = RGB.one
            if light.castsShadows { way = through(from: p, lamp.direction, until: lamp.distance - Self.near, random: &random) }
            sum += way * lamp.flux * (slope / .pi)
        }
        return sum
    }

    /// What is left of light on a straight way. Glass and see-through surfaces let some of it pass.
    private func through(from start: RGB, _ d: RGB, until end: Float, random: inout RaySampler) -> RGB {
        var left = RGB.one, near = Self.near
        for _ in 0..<16 {
            guard near < end, let hit = firstSurface(from: start, d, near: near, far: end) else { return left }
            let look = look(hit)
            if !isGap(look, &random) {
                guard look.glass > 0 else { return .zero }
                left *= look.color * look.glass
                if left.max() < 0.001 { return .zero }
            }
            near = hit.distance + max(Self.near, hit.distance * 1e-6)
        }
        return .zero
    }

    /// Light that comes back along `d`: from the sky, from glowing surfaces, and from surfaces that others light.
    private func arriving(from start: RGB, _ d: RGB, bounces: Int, inside: inout Bool, random: inout RaySampler) -> RGB {
        var origin = start, d = d, carried = RGB.one, sum = RGB.zero, bounce = 0, skipped = 0
        while true {
            guard let hit = firstSurface(from: origin, d, near: Self.near, far: 1e6) else { return sum + carried * sky.light(d) }
            let look = look(hit), place = origin + d * hit.distance
            if skipped < 32, isGap(look, &random) || (look.glass > 0 && random.unit() < look.glass) {
                if look.glass > 0 { carried *= look.color }
                skipped += 1
                origin = place + d * Self.near
                continue
            }
            var face = hit.geometric, normal = hit.normal
            if simd_dot(face, d) > 0 {
                if bounce == 0, skipped == 0 { inside = true }
                (face, normal) = (-face, -normal)
            }
            if simd_dot(normal, face) <= 0 { normal = face }
            sum += carried * look.glow
            guard bounce < bounces else { return sum }
            carried *= look.color
            guard carried.max() > 0.001 else { return sum }
            origin = place + face * (Self.near * 4)
            // With many lamps, one of them stands for all.
            if all.count > 2 {
                let pick = all[min(all.count - 1, Int(random.unit() * Float(all.count)))]
                sum += carried * light(of: [pick], on: objects[hit.pickID], at: origin, normal: normal, face: face, random: &random) * Float(all.count)
            } else { sum += carried * light(of: all, on: objects[hit.pickID], at: origin, normal: normal, face: face, random: &random) }
            d = random.hemisphere(normal)
            if simd_dot(d, face) <= 0 { d = simd_normalize(d + face * (0.02 - simd_dot(d, face))) }
            bounce += 1
            if bounce > 2 {
                let chance = min(0.95, max(0.05, carried.max()))
                guard random.unit() < chance else { return sum }
                carried /= chance
            }
        }
    }

    // Discard masked holes during traversal. Stepping past them would hide any
    // blocker or emitter at the same depth and spend a transmission step.
    private func firstSurface(from origin: RGB, _ direction: RGB, near: Float, far: Float) -> CPURayHit? {
        scene.intersect(origin: origin, direction: direction, near: near, far: far) { hit in
            guard let id = hit.materialID, case .mask(let cutoff)? = surfaces[id]?.mode else { return true }
            return look(hit).alpha >= Float(cutoff)
        }
    }

    private func isGap(_ look: Surface, _ random: inout RaySampler) -> Bool {
        look.mode == .blend && random.unit() >= look.alpha
    }

    private func look(_ hit: CPURayHit) -> Surface {
        var look = hit.materialID.flatMap { surfaces[$0] } ?? Surface()
        look.color *= RGB(hit.tint.x, hit.tint.y, hit.tint.z)
        look.alpha *= hit.tint.w
        guard hit.uv.x.isFinite, hit.uv.y.isFinite else { return look }
        if let map = look.colorMap.flatMap({ maps[$0] }) {
            let c = map.pixel(atUV: hit.uv)
            look.color *= linear(c)
            look.alpha *= Float(c.w) / 255
        }
        if let map = look.metalMap.flatMap({ finishes[$0] }) { look.metal *= map.value(at: hit.uv).z }
        if let map = look.glowMap.flatMap({ maps[$0] }), look.glow.max() > 0 { look.glow *= linear(map.pixel(atUV: hit.uv)) }
        // Glass has no color of its own to pass on. Metal sends its color back, only less evenly, which counts as even here.
        return look
    }

    private static let shades = (0...255).map { ColorService.sRGBToLinear(Float($0) / 255) }

    private func linear(_ c: SIMD4<UInt8>) -> RGB { RGB(Self.shades[Int(c.x)], Self.shades[Int(c.y)], Self.shades[Int(c.z)]) }
}

public extension LightBaker {
    /// Traces the light of the whole scene as it stands at the first frame. Objects that rendering leaves out cast no shadow.
    static func bake(_ ids: [ObjectID], settings: LightBakeSettings, in snapshot: DocumentSnapshot, evaluator: SceneEvaluator = SceneEvaluator(),
                     progress: @escaping (Double) -> Void = { _ in }) throws -> LightBakeResult {
        try settings.validate()
        let packet = evaluator.evaluate(snapshot: snapshot, frame: 0, quality: .full)
        let tracer = try LightTracer(packet)
        return try bake(ids, settings: settings, in: snapshot, evaluator: evaluator, progress: progress) { points, report in
            try tracer.light(on: points, samples: settings.samples, bounces: settings.bounces, progress: report)
        }
    }

    /// The same light, kept in the points of the meshes.
    static func bakePoints(_ ids: [ObjectID], settings: LightBakeSettings, in snapshot: DocumentSnapshot, evaluator: SceneEvaluator = SceneEvaluator(),
                           progress: @escaping (Double) -> Void = { _ in }) throws -> PointLightResult {
        try settings.validate()
        let tracer = try LightTracer(evaluator.evaluate(snapshot: snapshot, frame: 0, quality: .full))
        return try bakePoints(ids, settings: settings, in: snapshot, evaluator: evaluator, progress: progress) { points, report in
            try tracer.light(on: points, samples: settings.samples, bounces: settings.bounces, progress: report)
        }
    }
}

public extension AutomationServices {
    /// What `evaluated` offers, and light baking, which needs the ray tracer.
    static func traced(images: [ImageID: ImageResource] = [:]) -> Self {
        var services = evaluated(images: images)
        services.bakeLight = { ids, settings, scene in try LightBaker.bake(ids, settings: settings, in: scene) }
        services.bakePointLight = { ids, settings, scene in try LightBaker.bakePoints(ids, settings: settings, in: scene) }
        return services
    }
}
