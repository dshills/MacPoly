import Foundation
import Dispatch
import PolyCore
import PolyEvaluation
import simd

private typealias RGB = SIMD3<Float>
private typealias Pixel = SIMD4<Float>

/// Calibrated camera and opaque surface sampling. All densities are per steradian.
enum CalibratedGloss {
    // Sample white reflection and tinted transmission in proportion to
    // their mean channel energy. For reflectance R and tint mean T, the
    // proposal probabilities are R/Z and (1-R)*T/Z. The corresponding
    // throughput factors Z and Z/T recover the original Fresnel terms
    // without dividing by a difference that vanishes near total reflection.
    static func glassProposal(reflectance r: Float, tint: SIMD3<Float>) ->
        (probability: Float, reflection: Float, transmission: Float) {
        // Give very dark or saturated transmission a bounded weight.
        let t = max(0.05, simd_reduce_add(tint) / 3)
        let z = r + (1-r)*t
        return (r/z, z, z/t)
    }

    // Invert the integrated, normalized four-term Blackman-Harris response once.
    // With width 1.5, support extends 1.5 pixels on either side of the center.
    private static let filter: [Double] = (0...4096).map { index in
        let u = Double(index) / 4096
        var lo = -0.5, hi = 0.5
        for _ in 0..<21 {
            let x = (lo + hi) * 0.5
            let r = 2 * Double.pi * x
            let wave = 0.48829*sin(r) + 0.07064*sin(2*r) + (0.01168/3)*sin(3*r)
            let cdf = 0.5 + x + wave/(0.35875 * 2 * Double.pi)
            if cdf < u { lo = x } else { hi = x }
        }
        return 0.5 + 1.5 * (lo + hi)
    }

    static func camera(_ u: Float) -> Double {
        let x = Double(u) * 4096
        let i = min(4095, Int(x))
        return filter[i] + (filter[i+1] - filter[i]) * (x - Double(i))
    }

    /// Rotate the smooth normal minimally toward the triangle to keep the
    /// mirror ray above it. Its elevation is z*cos(2 theta) + x*sin(2 theta).
    static func adjusted(_ normal: SIMD3<Float>, view: SIMD3<Float>, surface g: SIMD3<Float>) -> SIMD3<Float> {
        let n = simd_dot(g,normal) < 0 ? -normal : normal
        let z = simd_dot(view,g)
        let threshold = min(0.9*z,0.01)
        if simd_dot(simd_reflect(-view,n),g) >= threshold && simd_dot(view,n) > 0 { return n }
        let planar = n - g * simd_dot(g,n)
        guard simd_length_squared(planar) > 1e-12, z > 0 else { return g }
        let tangent = simd_normalize(planar)
        let x = simd_dot(view,tangent)
        let theta = 0.5 * (atan2(x,z) + acos(min(1,threshold/sqrt(x*x+z*z))))
        return g*cos(theta) + tangent*sin(theta)
    }

    // Approximate the projected GGX hemispherical integral for a dielectric.
    // Fit to 192² midpoint quadrature over the GGX normal distribution at
    // 20 roughness levels and 21 incidence angles. The second fit estimates
    // (1-E)/E, the energy missing from single scattering. Use the same
    // width here as in the sampled GGX distribution.
    static func directionalFit(cosine m: Float, alpha a: Float) -> (cosine: Float, loss: Float) {
        let a2 = a*a
        let c = m + 6.33*a2*(1-m)/max(1e-8,m + 3.27*a + 9.61*a2 + 9.19*m*m)
        let t = m + 1.43*a
        let bias: Float = -0.141 + 0.761*a + 1.87*m + 0.995*m*a - 0.921*m*m - 0.661*a2
        let loss = a2*max(0,1.98*m/max(1e-12,t*t*t) + bias)
        return (c,loss)
    }

    // Two Sobol dimensions with an independent digital shift per pixel.
    // Use the absolute index so crop, resume and sample batching agree.
    static func filmSample(_ index: Int, x: Int, y: Int) -> SIMD2<Float> {
        var seed = RaySampler(x,y,0)
        let u = UInt32(seed.unit()*16777216), v = UInt32(seed.unit()*16777216)
        return sobol(UInt32(index), bits:24, u:u, v:v)/16777216
    }

    static func sobol(_ index: UInt32, bits: Int, u: UInt32, v: UInt32) -> SIMD2<Float> {
        var u = u, v = v
        var i = index, a: UInt32 = 1 << (bits-1), b = a
        while i > 0 {
            if i & 1 != 0 { u ^= a; v ^= b }
            a >>= 1
            b ^= b >> 1
            i >>= 1
        }
        return SIMD2(Float(u),Float(v))
    }

    static func power(_ pdf: Float, against other: Float) -> Float {
        guard pdf > 0 else { return 0 }
        let ratio = other/pdf
        return 1/(1 + ratio*ratio)
    }
}

struct RaySampler {
    let sampleIndex: UInt32
    let stratified: Bool
    var dimension: UInt32

    // Mirror Metal ptSamplePair. Reversing the low byte makes the original
    // high bits independent of the low ones under odd products and XOR.
    // Thus each aligned 2^k run still covers a full Sobol net for k <= 8.
    private static func reversedByte(_ value: UInt32) -> UInt32 {
        var v = ((value & 0x55) << 1) | ((value & 0xaa) >> 1)
        v = ((v & 0x33) << 2) | ((v & 0xcc) >> 2)
        return ((v & 0x0f) << 4) | ((v & 0xf0) >> 4)
    }

    mutating func pair() -> SIMD2<Float> {
        let jitter = SIMD2(unit(),unit())
        guard stratified else { return jitter }
        dimension = dimension &* 747796405 &+ 2891336453
        let key = Self.mix(dimension)
        var index = Self.reversedByte(sampleIndex) ^ key
        index &*= (key >> 8) | 1
        index ^= key >> 16
        index &*= (key >> 24) | 1
        index = Self.reversedByte(index)
        let shift = Self.mix(dimension ^ 0x633c1ce9)
        let net = CalibratedGloss.sobol(index, bits:8, u:shift >> 24, v:(shift >> 16) & 255)
        // Avoid rounding into the next stratum when a jitter is almost one.
        return (net + simd_min(jitter, SIMD2(repeating: 65535.0 / 65536.0)))/256
    }

    var state: UInt32
    init(_ x: Int, _ y: Int, _ sample: Int, stratified: Bool = false) {
        self.stratified = stratified
        sampleIndex = UInt32(truncatingIfNeeded:sample)
        dimension = 0xb02952ad ^ (UInt32(truncatingIfNeeded:x) &* 0x316c6d29)
            ^ (UInt32(truncatingIfNeeded:y) &* 0xa2ea4207) ^ ((sampleIndex >> 8) &* 0xb7592639)
        state = 0x9E37_79B9 ^ (UInt32(truncatingIfNeeded:x) &* 0xb5297a4d)
            ^ (UInt32(truncatingIfNeeded:y) &* 0x68e31da4) ^ (UInt32(truncatingIfNeeded:sample) &* 0x1b56c4e9)
    }
    mutating func unit() -> Float {
        state = state &* 747796405 &+ 2891336453
        return Float(Self.mix(state) >> 8) / 16777216
    }
    private static func mix(_ state: UInt32) -> UInt32 {
        var bits = ((state >> ((state >> 28) + 4)) ^ state) &* 277803737
        bits = (bits >> 22) ^ bits
        return bits
    }
    mutating func disk() -> SIMD2<Float> {
        let draw = pair()
        let angle = 2 * Float.pi * draw.x
        return SIMD2(cos(angle),sin(angle)) * sqrt(draw.y)
    }
    // Sample the isotropic GGX distribution conditioned on the view direction.
    mutating func visibleNormal(view: SIMD3<Float>, normal n: SIMD3<Float>, roughness: Float) -> SIMD3<Float> {
        guard roughness >= 0.04 else { return n }
        let alpha = max(0.001,roughness*roughness)
        let nv = simd_dot(n,view)
        let v = simd_normalize(alpha*(view-nv*n) + max(1e-5,nv)*n)
        let tangent = simd_cross(n,v)
        let x = simd_length_squared(tangent) > 1e-7 ? simd_normalize(tangent)
            : simd_normalize(simd_cross(abs(n.x) < 0.8 ? RGB(1,0,0) : RGB(0,1,0), n))
        let y = simd_cross(v,x)
        var p = disk()
        let s = 0.5*(1+simd_dot(n,v))
        p.y = (1-s)*sqrt(max(0,1-p.x*p.x)) + s*p.y
        let h = x*p.x + y*p.y + v*sqrt(max(0,1-simd_length_squared(p)))
        let nh = simd_dot(n,h)
        return simd_normalize(alpha*(h-nh*n) + max(0,nh)*n)
    }

    mutating func hemisphere(_ n: SIMD3<Float>) -> SIMD3<Float> {
        let u = simd_normalize(simd_cross(abs(n.x) < 0.8 ? RGB(1,0,0) : RGB(0,1,0),n))
        let v = simd_cross(n,u)
        let p = disk()
        return u*p.x + v*p.y + n*sqrt(max(0,1-simd_length_squared(p)))
    }
}

/// Light from one place of a lamp, before anything stands in its way.
struct LampSample {
    let direction: SIMD3<Float>
    let distance: Float
    let flux: SIMD3<Float>

    /// Lamps with a size throw soft shadows, and each try sees another place of them.
    static func isWide(_ l: EvaluatedLight, shape: LightShapes.Shape?) -> Bool {
        if case .area = l.kind { return true }
        return (shape?.size ?? 0) > 0
    }

    /// - Parameter draw: Which place of a lamp with a size, from 0 to 1.
    init?(_ l: EvaluatedLight, at p: SIMD3<Float>, draw: SIMD2<Float>, calibrated: Bool, shape: LightShapes.Shape? = nil) {
        var power = RGB(l.linearColor)*Float(l.intensity)
        let axis = RGB(l.worldDirection)
        if case .directional = l.kind {
            guard let shape, shape.size > 0 else {
                (direction, distance, flux) = (-axis, .greatestFiniteMagnitude, power)
                return
            }
            let aim = LightShapes.Shape.aim(-axis, cap: shape.size, draw)
            (direction, distance, flux) = (aim.direction, .greatestFiniteMagnitude, power * aim.factor)
            return
        }
        var source = RGB(l.worldPosition), panel = SIMD2<Float>.zero
        if case .area = l.kind {
            panel = shape?.panelPoint(draw) ?? draw - 0.5
            source += RGB(l.worldRight)*(panel.x*Float(l.areaWidth))
            source += RGB(l.worldUp)*(panel.y*Float(l.areaHeight))
        }
        let delta = source-p
        let r = simd_length(delta)
        guard r > 0.0001 else { return nil }
        let dir = delta/r
        let cosine = simd_dot(-dir,axis)
        if let limit = l.range, limit > 0 {
            let ratio = r/Float(limit)
            let w = max(0,1-ratio*ratio*ratio*ratio)
            power *= w*w
        }
        power /= r*r
        switch l.kind {
        case .area:
            guard cosine > 0 else { return nil }
            // Without physical units the intensity is per square meter, as on the graphics chip.
            power *= cosine * (calibrated ? 1 / .pi : max(Float(l.areaWidth), 0.001) * max(Float(l.areaHeight), 0.001) * (shape?.share ?? 1))
            if let shape { power *= shape.color(away: -dir, at: panel, onPanel: true) }
        case .spot:
            let lo = Float(l.outerCosine), hi = Float(l.innerCosine)
            if calibrated && lo < 1 {
                // Half the squared chord retains 1 - cos(angle) even near the axis.
                let chord = dir + axis
                let inside = lo >= 0.5 ? (1 - lo) - 0.5 * simd_dot(chord, chord) : cosine - lo
                if hi > lo {
                    guard inside > 0 else { return nil }
                    let t = min(1, inside / (hi - lo))
                    power *= t*t*(3 - 2*t)
                } else if inside < 0 { return nil }
                // The cubic integrates to half the transition. Subtract before adding.
                power /= Float.pi * ((1 - hi) + (1 - lo))
            } else {
                // Two packed ones cannot distinguish a tiny cone from zero. Keep the old CPU response.
                guard cosine > lo else { return nil }
                let s = min(1,(cosine-lo)/max(1e-6,hi-lo))
                power *= s*s*(3-2*s)
                if calibrated { power /= 2 * .pi * max(1e-6,1-(hi+lo)*0.5) }
            }
        case .point:
            if calibrated { power /= 4 * .pi }
        case .directional: break
        }
        if let shape, !l.isPanel {
            power *= shape.color(away: -dir)
            if shape.size > 0 {
                if r < shape.size { power *= r*r / (shape.size*shape.size) }
                let aim = LightShapes.Shape.aim(dir, distance: r, radius: shape.size, draw)
                (direction, distance, flux) = (aim.direction, max(aim.distance, 0.0001), power * aim.factor)
                return
            }
        }
        (direction, distance, flux) = (dir, r, power)
    }

    /// A surface ray starts off the receiver. Intersect that parallel ray with the ball
    /// without changing the sampled direction, flux or distance used at the receiver.
    func shadowDistance(_ light: EvaluatedLight, at p: SIMD3<Float>, from origin: SIMD3<Float>) -> Float {
        switch light.kind {
        case .area, .directional: return distance
        case .point, .spot: break
        }
        let radius = Float(light.shaping.sourceRadius)
        guard radius > 0 else { return distance }
        let center = RGB(light.worldPosition)
        guard simd_distance(center, p) > radius else { return distance }

        // Widen before subtraction. Even a tiny error in the perpendicular distance
        // can move a grazing intersection past a blocker.
        let delta = SIMD3<Double>(center) - SIMD3<Double>(origin)
        let ray = SIMD3<Double>(direction), a = simd_length_squared(ray)
        let t = simd_dot(delta, ray) / a
        let h2 = Double(radius) * Double(radius) - simd_length_squared(delta - ray * t)
        if h2 < 0 {
            // On a miss, stop by closest approach and never extend the sampled segment.
            let advance = simd_dot(SIMD3<Double>(origin) - SIMD3<Double>(p), ray) / a
            return Float(max(0, min(t, Double(distance) - max(0, advance))))
        }
        return Float(max(0, t - sqrt(h2 / a)))
    }
}

private struct Surface: Sendable {
    var tint = Pixel(0.5,0.5,0.5,1)
    var edgeTint = Pixel.zero
    var light = RGB.zero
    var glass: Float = 0
    var eta: Float = 1.5
    var metal: Float = 0
    var rough: Float = 0.5
    var texture: TextureBinding?
    /// Metal in blue and roughness in green, on top of the two numbers.
    var finish: TextureBinding?
    /// Painted shade in red. It holds back light from the surroundings and from other surfaces, never lamps or the surface's own glow.
    var shade: TextureBinding?
    var shadeStrength: Float = 0
    var surroundings: Float = 1
    var alpha = AlphaMode.opaque
    /// How copies differ, see `CopyLooks.settings`, and by how much the pictures move on this one.
    var copies: UInt32 = 0
    var slide = SIMD2<Float>.zero
    var code: UInt32 = 0
    init() {}
    init(_ m: MaterialResource, _ id: UInt32) {
        tint = Pixel(m.baseColorFactor)
        edgeTint = m.liveEdgeTint
        light = RGB(m.emissiveFactor)
        glass = Float(m.transmissionFactor)
        eta = max(1,Float(m.ior))
        metal = Float(m.metallicFactor)
        rough = max(0.035,Float(m.roughnessFactor))
        alpha = m.alphaMode
        texture = m.baseColorTexture
        finish = m.metallicRoughnessTexture
        shadeStrength = min(1,max(0,Float(m.occlusionStrength)))
        // Under wear the same place holds the picture of the wear.
        if m.realSize?.covered != true, shadeStrength > 0 { shade = m.occlusionTexture }
        copies = CopyLooks.settings(m)
        code = id
    }
}

private struct Contribution {
    var direct = RGB.zero, indirect = RGB.zero, emission = RGB.zero
    var glossy = RGB.zero, diffuse = RGB.zero, transmission = RGB.zero
    /// Glowing and lit smoke in front of the first surface.
    var volume = RGB.zero
    var normal = RGB.zero, albedo = RGB.zero, position = RGB.zero
    var alpha: Float = 0, depth: Float = 0, shadow: Float = 0
    var object: UInt32 = 0, material: UInt32 = 0

    enum Lobe { case diffuse, glossy, transmission }

    mutating func recordIndirect(_ value: RGB, from first: Lobe) {
        indirect += value
        switch first {
        case .diffuse: diffuse += value
        case .glossy: glossy += value
        case .transmission: transmission += value
        }
    }

    mutating func accumulate(_ s: Contribution) {
        direct += s.direct
        indirect += s.indirect
        emission += s.emission
        diffuse += s.diffuse
        glossy += s.glossy
        transmission += s.transmission
        volume += s.volume
        alpha += s.alpha
        shadow += s.shadow
        if object == 0 && s.object != 0 {
            object = s.object
            material = s.material
            position = s.position
            normal = s.normal
            albedo = s.albedo
            depth = s.depth
        }
    }
}

private extension EvaluatedLight {
    var isPanel: Bool { if case .area = kind { true } else { false } }
}

private struct CPUIntegrator: Sendable {
    let packet: RenderPacket
    let settings: PathTracerSettings
    let plan: PathTraceTilePlan
    let scene: CPURayScene
    let inverse: simd_double4x4
    let surfaces: [MaterialID:Surface]
    let hasMasks: Bool
    let panorama: CPUSky?
    let maps: [ImageID:TexturePaintCanvas]
    let finishes: [ImageID:SurfaceDataMap]
    /// Real-world light units, which always come with realistic surfaces.
    let units: Bool
    /// Realistic surfaces and their sampling.
    let calibrated: Bool
    let portals: [MaterialID: RayPortal]
    let shaderPasses: ShaderPassProgram
    let lightGroups: LightGroupPasses
    let hasAreaLight: Bool
    /// Only lights that are not plain.
    let shapes: [ObjectID: LightShapes.Shape]
    /// Nil without visible smoke, fire or fog.
    let volumes: CPUVolumeTracer?

    init(packet: RenderPacket, settings: PathTracerSettings, plan: PathTraceTilePlan,
         liveMaterials: LiveMaterialMaps, isCancelled: @Sendable () -> Bool) throws {
        portals = try packet.materials.compactMapValues { try $0.shaderGraph?.program?.rayPortal() }
        shaderPasses = try ShaderPassProgram(packet: packet, enabled: settings.enableAOVExport)
        lightGroups = LightGroupPasses(packet: packet, enabled: settings.enableAOVExport)
        self.packet = packet
        self.settings = settings
        let world = packet.environment
        if world.sunSky == nil, let id = world.hdriImageID, let image = packet.images[id], !image.isMissingOrCorrupt,
           let sky = try? HDRILoader.decodeRadianceHDR(data: image.encodedBytes) {
            panorama = CPUSky(width: sky.width, height: sky.height, values: sky.float32RGBA, strength: 1,
                              turn: Float(world.hdriRotationDegrees * .pi / 180))
        } else {
            panorama = nil
        }
        self.plan = plan
        volumes = try CPUVolumeTracer(packet: packet)
        units = packet.calibratedLighting || plan.calibrated
        calibrated = units || packet.realisticSurfaces
        let shaped = LightShapes(packet.lights, images: packet.images).shapes
        shapes = Dictionary(zip(packet.lights.map(\.objectID), shaped).filter { !$0.1.isPlain }) { first, _ in first }
        hasAreaLight = packet.lights.contains { light in
            if case .area = light.kind { return light.renderVisible && light.intensity > 0 }
            return false
        }
        inverse = simd_inverse(packet.activeCamera.viewProjMatrix)
        var table = [MaterialID:Surface](), images = [ImageID:TexturePaintCanvas](), finishes = [ImageID:SurfaceDataMap]()
        var masks = Set<MaterialID>()
        var transient: [ImageID: ImageResource] = [:]
        for (index,id) in packet.materials.keys.sorted().enumerated() {
            guard var material = packet.materials[id] else { continue }
            if material.shaderGraph?.formatVersion == 2 {
                if isCancelled() { throw CancellationError() }
                let ir = try MaterialIR.compile(material: material)
                if ir.previewsUV {
                    material = try liveMaterials.project(material, ir: ir, images: packet.images,
                        transient: &transient) { _ in }
                }
            }
            // Use the same alpha mode as acceptsSurface, after live graph projection.
            let surface = Surface(material,UInt32(index+1))
            table[id] = surface
            if case .mask = surface.alpha { masks.insert(id) }
            if let texture = material.baseColorTexture {
                for key in [texture.imageID] + (texture.udimTiles?.values.map { $0 } ?? []) where images[key] == nil {
                    if isCancelled() { throw CancellationError() }
                    if let image = transient[key] ?? packet.images[key] { images[key] = try .init(decoding:image) }
                }
            }
            for texture in [material.metallicRoughnessTexture, surface.shade].compactMap({ $0 }) {
                for key in [texture.imageID] + (texture.udimTiles?.values.map { $0 } ?? []) where finishes[key] == nil {
                    if isCancelled() { throw CancellationError() }
                    // Color works without a lost image, and so do these.
                    if let image = transient[key] ?? packet.images[key], !image.isMissingOrCorrupt { finishes[key] = try .init(image) }
                }
            }
        }
        surfaces = table
        hasMasks = !masks.isEmpty
        let layers = packet.materials.values.flatMap { [$0.baseColorTexture?.uvLayerID, $0.metallicRoughnessTexture?.uvLayerID, $0.occlusionTexture?.uvLayerID].compactMap { $0 } }
        scene = try CPURayScene(packet: packet, layers: Set(layers), filteredMaterials: masks, isCancelled: isCancelled)
        maps = images
        self.finishes = finishes
    }

    /// The image and the place on it that a hit shows. Nil without one.
    private func place(_ binding: TextureBinding, _ hit: CPURayHit, _ slide: SIMD2<Float>) -> (key: ImageID, uv: SIMD2<Float>)? {
        guard let uv = scene.uv(of:hit,layer:binding.uvLayerID).map({ $0 + slide }), uv.x.isFinite && uv.y.isFinite else { return nil }
        var key = binding.imageID
        if let tiles = binding.udimTiles, uv.x >= 0, uv.x < 10, uv.y >= 0, uv.y < 1000 {
            key = tiles[1001+Int(uv.x)+10*Int(uv.y)] ?? key
        }
        return (key,uv)
    }

    /// Metal and roughness at a hit, from the numbers and the image together. Metal is never see-through.
    private func finish(_ m: inout Surface, _ hit: CPURayHit) {
        if let binding = m.finish, let (key,uv) = place(binding,hit,m.slide), let image = finishes[key] {
            let value = image.value(at:uv,tile:binding.udimTiles != nil)
            m.rough = max(0.035,m.rough*value.y)
            m.metal *= value.z
        }
        m.glass *= 1-m.metal
        if let binding = m.shade, let (key,uv) = place(binding,hit,m.slide), let image = finishes[key] {
            m.surroundings = 1 + (image.value(at:uv,tile:binding.udimTiles != nil).x - 1)*m.shadeStrength
        }
    }

    private func textureSample(_ binding: TextureBinding, _ hit: CPURayHit, _ slide: SIMD2<Float>) -> Pixel {
        guard let (key,uv) = place(binding,hit,slide), let image = maps[key] else { return .one }
        return Pixel(image.pixel(atUV:uv))/255
    }

    private func texel(_ binding: TextureBinding, _ hit: CPURayHit, _ slide: SIMD2<Float>) -> Pixel {
        let p = textureSample(binding,hit,slide)
        func linear(_ n: Float) -> Float { n <= 0.04045 ? n/12.92 : pow((n+0.055)/1.055,2.4) }
        return Pixel(linear(p.x),linear(p.y),linear(p.z),p.w)
    }

    // Reject holes during traversal. Advancing the ray past a hole would also
    // skip any opaque triangle at the same depth. Portals precede surface shading.
    private func acceptsSurface(_ hit: CPURayHit) -> Bool {
        guard hasMasks, let id = hit.materialID, let m = surfaces[id],
              case .mask(let cutoff) = m.alpha, portals[id] == nil else { return true }
        var alpha = m.tint.w * hit.tint.w
        // Only opaque materials can shift texture coordinates between copies.
        if let binding = m.texture { alpha *= textureSample(binding,hit,.zero).w }
        return alpha >= Float(cutoff)
    }

    // Camera, bounce and shadow rays see the same cutout coverage. Only path
    // shading handles blending, portals and transmission after a hit.
    private func firstSurface(origin: RGB, direction: RGB, near: Float, far: Float) -> CPURayHit? {
        scene.intersect(origin: origin, direction: direction, near: near, far: far,
                        accepting: { acceptsSurface($0) })
    }

    func ray(_ x: Int, _ y: Int, _ sample: Int, _ rng: inout RaySampler) -> (RGB,RGB) {
        let u = rng.unit(), v = rng.unit()
        var jitter = SIMD2(Double(u),Double(v))
        if units {
            let film = CalibratedGloss.filmSample(sample, x:x, y:y)
            jitter = SIMD2(CalibratedGloss.camera(film.x),CalibratedGloss.camera(film.y))
        }
        let uv = (SIMD2(Double(x),Double(y)) + jitter) /
                 SIMD2(Double(plan.width),Double(plan.height))
        let clip = SIMD4<Double>(2*uv.x-1,1-2*uv.y,0,1)
        let p = inverse * clip
        let q = inverse * (clip+SIMD4(0,0,0.5,0))
        let camera = packet.activeCamera
        let a = SIMD3(p.x,p.y,p.z)/p.w, b = SIMD3(q.x,q.y,q.z)/q.w
        let start = camera.orthoWidth == nil ? camera.position : a
        let projected = plan.transport.ray(uv:uv,camera:camera,origin:start,direction:simd_normalize(b-a))
        var o = RGB(projected.origin), d = RGB(projected.direction)
        if settings.apertureFStop > 0, let mm = camera.focalLengthMM {
            let blur = rng.disk() * Float(mm/2000/settings.apertureFStop)
            let forward = RGB(camera.forward), up = RGB(camera.up)
            let focus = o+d*(Float(settings.focusDistance)/max(0.001,simd_dot(d,forward)))
            o += simd_normalize(simd_cross(forward,up))*blur.x+up*blur.y
            d = simd_normalize(focus-o)
        }
        return (o,d)
    }

    func lamp(_ l: EvaluatedLight, at p: RGB, rng: inout RaySampler) -> LampSample? {
        let shape = shapes[l.objectID]
        return LampSample(l, at: p, draw: LampSample.isWide(l, shape: shape) ? rng.pair() : .zero, calibrated: units, shape: shape)
    }

    private func interfaceReflectance(_ cosine: Float, eta: Float) -> Float {
        let c = min(max(0,cosine),1)
        let s2 = eta*eta * (1 - c*c)
        if s2 >= 1 { return 1 }
        let t = sqrt(max(0,1-s2))
        let rs = (eta*c-t)/max(1e-7,eta*c+t)
        let rp = (c-eta*t)/max(1e-7,c+eta*t)
        return 0.5 * (rs*rs + rp*rp)
    }

    private func smithLambda(_ cosine: Float, alpha: Float) -> Float {
        let c2 = max(1e-8,cosine*cosine)
        return 0.5 * (sqrt(1+alpha*alpha*(1-c2)/c2)-1)
    }

    // For transmission the path already knows the accepted hit distance.
    // Reflection tests visibility only after hitting an analytic rectangle.
    func areaRadiance(origin: RGB, direction d: RGB, distance: Float?,
                      receiver: UInt32, glossyPDF: Float = 0, group: Int? = nil) -> RGB {
        var sum = RGB.zero
        for light in packet.lights where light.renderVisible && light.intensity > 0 {
            guard case .area = light.kind else { continue }
            if let group, lightGroups.index(of: light) != group { continue }
            if let object = packet.pickIDToObjectID[receiver],
               !plan.transport.allows(light, receiver: object) { continue }
            let axis = RGB(light.worldDirection)
            let incidence = -simd_dot(d, axis)
            guard incidence > 1e-6 else { continue }
            let offset = origin - RGB(light.worldPosition)
            let t = simd_dot(offset, axis) / incidence
            guard t > 0.00005 else { continue }
            let point = offset + d * t
            let width = max(Float(light.areaWidth),0.0001), height = max(Float(light.areaHeight),0.0001)
            let at = SIMD2(simd_dot(point, RGB(light.worldRight)) / width, simd_dot(point, RGB(light.worldUp)) / height)
            let shape = shapes[light.objectID], share = shape?.share ?? 1
            guard abs(at.x) * 2 <= 1, abs(at.y) * 2 <= 1, shape?.holds(at) ?? true else { continue }
            if light.castsShadows {
                if let distance {
                    if t >= distance { continue }
                } else if firstSurface(origin: origin, direction: d, near: 0.00005,
                                       far: t - 0.00005) != nil { continue }
            }
            var le = units ? Float(light.intensity) / (.pi * width * height * share) : Float(light.intensity)
            if let limit = light.range, limit > 0 {
                let q = t / Float(limit)
                let w = max(0,1-q*q*q*q)
                le *= w*w
            }
            if glossyPDF > 0 {
                let lightPDF = t*t / (incidence*width*height*share)
                le *= CalibratedGloss.power(glossyPDF, against: lightPDF)
            }
            sum += RGB(light.linearColor) * le * (shape?.color(away: -d, at: at, onPanel: true) ?? .one)
        }
        return sum
    }

    /// How far a reflected ray runs before it meets the nearest rectangle that casts shadows, for the smoke on its way.
    private func lampDistance(from p: RGB, along r: RGB) -> Float {
        var nearest = Float.infinity
        for light in packet.lights where light.renderVisible && light.intensity > 0 && light.castsShadows {
            guard case .area = light.kind else { continue }
            let incidence = -simd_dot(r, RGB(light.worldDirection))
            guard incidence > 1e-6 else { continue }
            let t = simd_dot(p - RGB(light.worldPosition), RGB(light.worldDirection)) / incidence, at = p + r*t - RGB(light.worldPosition)
            guard t > 0, abs(simd_dot(at, RGB(light.worldRight)))*2 <= Float(light.areaWidth),
                  abs(simd_dot(at, RGB(light.worldUp)))*2 <= Float(light.areaHeight),
                  shapes[light.objectID]?.holds(SIMD2(simd_dot(at, RGB(light.worldRight)) / Float(light.areaWidth),
                                                      simd_dot(at, RGB(light.worldUp)) / Float(light.areaHeight))) ?? true else { continue }
            nearest = min(nearest, t)
        }
        return nearest.isFinite ? nearest : 0
    }

    func trace(_ x: Int, _ y: Int, _ sample: Int, passes: UnsafeMutablePointer<Pixel>?,
               observeGlass: ((CPUPathTracer.GlassEvent) -> Void)? = nil) -> Contribution {
        var result = Contribution()
        var rng = RaySampler(x,y,sample,stratified:calibrated)
        var (o,d) = ray(x,y,sample,&rng)
        var crossings = 0
        var throughput = RGB.one, bounce = 0, skipped = 0
        var firstLobe = Contribution.Lobe.diffuse
        let epsilon: Float = 0.00005
        var rouletteEta: Float = 1
        var minAlpha: Float = 0
        let indirectLimit = (plan.indirectClamp ?? 0)*3
        var survival: Float = 1
        func limited(_ rgb: RGB) -> RGB {
            guard indirectLimit > 0 else { return rgb }
            let sum = simd_reduce_add(simd_abs(rgb))
            let cap = indirectLimit*survival
            return sum > cap ? rgb*(cap/sum) : rgb
        }
        // Light groups follow the shader passes. The rest of the light is worked out when a pixel is done.
        let parts = lightGroups.names.isEmpty ? nil : passes.map { $0 + shaderPasses.outputs.count }
        func record(_ value: RGB, from light: EvaluatedLight) {
            guard let parts, let group = lightGroups.index(of: light) else { return }
            parts[group] += Pixel(bounce == 0 ? value : limited(value), 0)
        }
        /// Panels that a ray sees at once. `total` is their light together.
        func recordPanels(_ total: RGB, direct: Bool, _ part: (Int) -> RGB) {
            guard let parts, total != .zero else { return }
            let kept = direct ? 1 : simd_reduce_add(simd_abs(limited(total))) / simd_reduce_add(simd_abs(total))
            for group in lightGroups.names.indices { parts[group] += Pixel(part(group) * kept, 0) }
        }
        var transmitted: (origin: RGB, receiver: UInt32)?
        /// Whether the last step went into, through or out of a clear object.
        var clearStep = false
        func scoreTransmitted(until surface: RGB?) {
            guard let segment = transmitted else { return }
            let distance = surface.map { simd_distance($0, segment.origin) } ?? Float.infinity
            let light = throughput * areaRadiance(origin: segment.origin, direction: d,
                                                        distance: distance, receiver: segment.receiver)
            if bounce == 1 {
                result.direct += light
                result.transmission += light
            } else {
                result.recordIndirect(limited(light), from: firstLobe)
            }
            recordPanels(light, direct: bounce == 1) {
                throughput * areaRadiance(origin: segment.origin, direction: d, distance: distance, receiver: segment.receiver, group: $0)
            }
            transmitted = nil
        }
        // Smoke in front of the first surface waits until that surface is recorded, because passes describe surfaces.
        var waiting: (hit: CPUVolumeTracer.Hit, place: RGB, way: RGB, weight: RGB)?
        var smokeRandom = volumes == nil ? 0 : rng.state ^ 0x5b0c3a71
        // How much of the light that flames send along this path falls on a surface, and whose smoke the path met first.
        var away: Float = 0, own = -1
        func travel(until distance: Float) {
            guard let volumes, waiting == nil else { return }
            let hit = volumes.travel(smooth: bounce == 0, origin: o, direction: d, limit: distance, random: &smokeRandom, away: away, own: own)
            let glow = throughput * hit.glow
            if bounce == 0 { result.volume += glow } else { result.recordIndirect(limited(glow), from: firstLobe) }
            if hit.index >= 0 { waiting = (hit, o + d*hit.distance, d, throughput) }
        }
        // Lights the smoke where a path scatters and turns the path. False ends it.
        func scatter() -> Bool {
            guard let volumes, let event = waiting else { return true }
            waiting = nil
            own = event.hit.index
            throughput = event.weight * volumes.color(event.hit.index)
            if indirectLimit > 0 && bounce >= 2 {
                survival = min(survival,sqrt(max(0,throughput.max()*rouletteEta*survival)))
            }
            for light in packet.lights where light.renderVisible && plan.transport.allows(light, receiver: volumes.object(event.hit.index)) {
                guard let l = lamp(light, at: event.place, rng: &rng) else { continue }
                var shade: Float = 1
                if light.castsShadows {
                    if firstSurface(origin: event.place, direction: l.direction, near: epsilon, far: l.distance - epsilon) != nil { continue }
                    shade = volumes.through(origin: event.place, direction: l.direction, limit: l.distance, random: &smokeRandom)
                }
                let value = throughput * l.flux * (shade * volumes.phase(event.hit.index, along: simd_dot(event.way, l.direction)))
                record(value, from: light)
                if bounce == 0 {
                    result.volume += value
                } else {
                    result.recordIndirect(limited(value), from: firstLobe)
                }
            }
            if bounce == 0 { result.alpha = 1 }
            d = volumes.turn(event.hit.index, event.way, random: &smokeRandom)
            o = event.place
            bounce += 1
            transmitted = nil
            clearStep = false
            if calibrated { minAlpha = max(minAlpha, 0.4) }
            let peak = throughput.max()*rouletteEta
            if peak < 0.0001 { return false }
            if bounce >= 3 {
                let chance = min(0.95, max(0.05, calibrated ? sqrt(peak) : peak))
                guard CPUVolumeTracer.random(&smokeRandom) < chance else { return false }
                throughput /= chance
                if indirectLimit > 0 { survival = min(1,survival/chance) }
            }
            return true
        }
        while bounce < settings.maxBounces || transmitted != nil || clearStep {
            let start = bounce == 0 && crossings == 0 && skipped == 0 && packet.activeCamera.orthoWidth == nil
                ? Float(packet.activeCamera.near) : epsilon
            guard let hit = firstSurface(origin: o, direction: d, near: start, far: Float(packet.activeCamera.far)) else {
                travel(until: 1e6)
                scoreTransmitted(until: waiting?.place)
                guard bounce < settings.maxBounces || clearStep else { break }
                if waiting != nil {
                    if scatter() { continue }
                    break
                }
                let background = RGB(packet.environment.backgroundColor)
                let sky = bounce == 0 && !packet.environment.hdriVisibleInBackground
                    ? background : (panorama?.light(d) ?? background)
                if bounce == 0 {
                    if !plan.transparentBackground {
                        result.alpha = 1
                        result.emission += throughput * sky
                    } else if crossings > 0 {
                        result.alpha = 1 - (throughput.x + throughput.y + throughput.z)/3
                    }
                } else {
                    let light = throughput*sky*Float(packet.environment.ambientIntensity)
                    result.recordIndirect(limited(light), from:firstLobe)
                }
                break
            }
            travel(until: hit.distance)
            if waiting != nil && bounce > 0 {
                scoreTransmitted(until: waiting?.place)
                guard bounce < settings.maxBounces || clearStep, scatter() else { break }
                continue
            }
            if !portals.isEmpty, let id = hit.materialID, let portal = portals[id] {
                let p = o + d*hit.distance
                scoreTransmitted(until: p)
                guard bounce < settings.maxBounces || clearStep else { break }
                guard crossings < RayPortal.maximumCrossings else {
                    if bounce == 0 { result.alpha = 1 }
                    if waiting != nil && scatter() { continue }
                    break
                }
                crossings += 1
                let exit = portal.exit(hit: SIMD3<Double>(p),incoming: SIMD3<Double>(d))
                o = RGB(exit.origin)
                d = RGB(exit.direction)
                throughput *= RGB(portal.tint)
                continue
            }
            var m = hit.materialID.flatMap { surfaces[$0] } ?? Surface()
            var base = m.tint*hit.tint
            let own = m.copies == 0 ? nil : CopyLook(copy:hit.copy,settings:m.copies)
            if let own {
                base *= Pixel(own.color,1)
                m.slide = SIMD2(own.slide.x,own.slide.y)
            }
            if let binding = m.texture { base *= texel(binding,hit,m.slide) }
            let p = o + d*hit.distance
            if case .blend = m.alpha, rng.unit() >= base.w, skipped < 32 {
                skipped += 1
                o = p + d*epsilon
                continue
            }
            scoreTransmitted(until: p)
            guard bounce < settings.maxBounces || clearStep else { break }
            finish(&m,hit)
            if let own {
                base = simd_clamp(base,.zero,.one)
                m.rough = min(max(m.rough*own.roughness,0.035),1)
            }
            var color = RGB(base.x,base.y,base.z)
            // The triangle decides which side of the interface we hit.
            // A smoothed normal can point below the facet near silhouettes.
            let face = calibrated && simd_length_squared(hit.geometric).isFinite ? hit.geometric : hit.normal
            let inside = simd_dot(face,d) > 0
            let ng = inside ? -face : face
            let n: RGB
            if !calibrated {
                n = ng
            } else if m.glass == 0 {
                n = CalibratedGloss.adjusted(hit.normal, view: -d, surface: ng)
            } else {
                let smooth = simd_dot(ng,hit.normal) < 0 ? -hit.normal : hit.normal
                n = simd_dot(smooth,-d) < 1e-4 ? ng : smooth
            }
            if m.edgeTint.w > 0 {
                let x = 1 - min(1, abs(simd_dot(hit.normal, d)))
                color += (RGB(m.edgeTint.x, m.edgeTint.y, m.edgeTint.z) - color) * (x*x*x*x*x)
            }
            if bounce == 0 {
                if waiting == nil { result.emission += throughput * m.light }
                result.normal = n
                result.alpha = 1
                result.object = hit.pickID
                result.material = m.code
                result.position = p
                result.depth = simd_distance(p, RGB(packet.activeCamera.position))
                if let passes {
                    shaderPasses.accumulate(into: passes, material: m.code, base: color, emission: m.light,
                        metallic: m.metal, roughness: m.rough, uv: hit.uv, position: p, normal: n)
                }
                result.albedo = color
                if waiting != nil {
                    guard scatter() else { break }
                    skipped = 0
                    continue
                }
            } else {
                result.recordIndirect(limited(throughput*m.light), from:firstLobe)
                // Account for the earlier roulette used by the reference.
                // Score incoming emitters first. Track the expected fraction
                // of surviving paths instead of discarding extra samples.
                if indirectLimit > 0 && bounce >= 2 {
                    survival = min(survival,sqrt(max(0,throughput.max()*rouletteEta*survival)))
                }
            }
            let nv = max(0.00001,simd_dot(-d,n))
            let f = (m.eta-1)/(m.eta+1)
            let f0 = RGB(repeating:f*f)*(1-m.metal)+color*m.metal
            var layerF: Float = f*f
            var multiplier = RGB.one
            let rough = max(m.rough,sqrt(minAlpha))
            let a = rough*rough
            if calibrated {
                let fit = CalibratedGloss.directionalFit(cosine: min(1,nv), alpha: a)
                // Kulla-Conty multiple-scattering compensation. Integrate
                // Schlick over the hemisphere, then sum repeated reflections.
                let average = 1/(1+1.6*a*a)
                let dielectric = f*f + (1-f*f)/21
                let albedo = simd_clamp(color,RGB.zero,RGB.one)
                let tint = RGB(repeating:dielectric)*(1-m.metal) + (albedo+(RGB.one-albedo)/21)*m.metal
                multiplier += tint*(average*fit.loss)/(RGB.one-tint*(1-average))
                layerF = interfaceReflectance(fit.cosine,eta:1/m.eta)*(1+dielectric*fit.loss)/(1+fit.loss)
            }
            func surfaceFresnel(_ vh: Float) -> RGB {
                let s = pow(max(0,1-vh),Float(5))
                if !calibrated { return f0 + (RGB.one-f0)*s }
                let dielectric = interfaceReflectance(vh,eta:1/m.eta)
                return RGB(repeating:dielectric*(1-m.metal)) + (color+(RGB.one-color)*s)*m.metal
            }
            let alpha2 = a*a
            // On smooth surfaces a random point on the lamp almost always
            // misses the specular lobe. Draw the half vector from the visible
            // distribution instead. Its PDF cancels D and G1, leaving F·G2/G1.
            let sampleGloss = calibrated && hasAreaLight && rough < 0.32
            // Delta mirrors have no continuous PDF to combine with the area sample.
            let combine = sampleGloss && rough >= 0.04
            if sampleGloss {
                let h = rng.visibleNormal(view: -d, normal: n, roughness: rough)
                let r = simd_reflect(d,h)
                let nl = simd_dot(n,r)
                if nl > 0 && simd_dot(ng,r) > 0 {
                    // Visible normal density times the reflection Jacobian is D*G1/(4*NdotV).
                    let nh = min(1,max(0,simd_dot(n,h)))
                    let den = (1-nh*nh) + nh*nh*alpha2
                    let pdf = alpha2 / (4*Float.pi*den*den*nv*(1+smithLambda(nv,alpha:a)))
                    let le = areaRadiance(origin: p+ng*epsilon, direction: r, distance: nil,
                                          receiver: hit.pickID, glossyPDF: combine ? pdf : 0)
                    let vh = min(1,max(0,simd_dot(-d,h)))
                    var reflection = surfaceFresnel(vh)
                    if m.glass > 0 {
                        let fr = interfaceReflectance(vh, eta: inside ? m.eta : 1/m.eta)
                        reflection += (RGB(repeating: fr)-reflection)*m.glass
                    }
                    let lv = smithLambda(nv,alpha:a)
                    let weight = (1+lv)/(1+lv+smithLambda(nl,alpha:a))
                    var light = throughput * le * reflection * multiplier * weight
                    var clear = RGB.one
                    if let volumes, light != .zero {
                        clear *= volumes.through(origin: p+ng*epsilon, direction: r, limit: lampDistance(from: p, along: r), random: &smokeRandom)
                        light *= clear
                    }
                    recordPanels(light, direct: bounce == 0) {
                        throughput * areaRadiance(origin: p+ng*epsilon, direction: r, distance: nil, receiver: hit.pickID,
                                                  glossyPDF: combine ? pdf : 0, group: $0) * reflection * multiplier * weight * clear
                    }
                    if bounce == 0 {
                        result.direct += light
                        result.glossy += light
                    } else {
                        result.recordIndirect(limited(light), from:firstLobe)
                    }
                }
            }
            for light in packet.lights where light.renderVisible {
                if let object = packet.pickIDToObjectID[hit.pickID],
                   !plan.transport.allows(light, receiver: object) { continue }
                guard let l = lamp(light,at:p,rng:&rng) else { continue }
                let nl = simd_dot(n,l.direction)
                guard nl > 0, simd_dot(ng,l.direction) > 0 else { continue }
                var flux = l.flux
                if light.castsShadows {
                    let origin = p + ng * epsilon
                    let reach = l.shadowDistance(light, at: p, from: origin)
                    if firstSurface(origin: origin, direction: l.direction, near: epsilon, far: reach - epsilon) != nil {
                        if bounce == 0 { result.shadow = 1 }
                        continue
                    }
                    if let volumes {
                        flux *= volumes.through(origin: origin, direction: l.direction, limit: reach, random: &smokeRandom)
                    }
                }
                let h = simd_normalize(l.direction-d)
                let nh = max(0,simd_dot(n,h)), vh = max(0,simd_dot(-d,h))
                var fresnel = surfaceFresnel(vh)
                if calibrated && m.glass > 0 {
                    let glass = interfaceReflectance(vh, eta: inside ? m.eta : 1/m.eta)
                    fresnel += (RGB(repeating: glass)-fresnel)*m.glass
                }
                let den = nh*nh*(alpha2-1)+1
                let distribution = alpha2/(Float.pi*den*den)
                let gv = nl*sqrt(nv*nv*(1-alpha2)+alpha2)
                let gl = nv*sqrt(nl*nl*(1-alpha2)+alpha2)
                var spec = multiplier * fresnel * (distribution*0.5/max(1e-7,gv+gl))
                if sampleGloss, case .area = light.kind {
                    if combine {
                        let pdf = distribution / (4*nv*(1+smithLambda(nv,alpha:a)))
                        let cosine = simd_dot(-l.direction,RGB(light.worldDirection))
                        let lightPDF = l.distance*l.distance / (cosine*Float(light.areaWidth*light.areaHeight)*(shapes[light.objectID]?.share ?? 1))
                        spec *= CalibratedGloss.power(lightPDF, against: pdf)
                    } else { spec = .zero }
                }
                // The metallic component contributes no diffuse. Use the
                // dielectric Fresnel on the remaining dielectric fraction.
                let diffuseF = calibrated ? RGB(repeating:layerF) : fresnel
                let diffuse = color*(RGB.one-diffuseF)*((1-m.metal)*(1-m.glass)/Float.pi)
                let power = throughput*flux*nl
                record(power*(diffuse+spec), from: light)
                if bounce == 0 {
                    result.direct += power*(diffuse+spec)
                    result.diffuse += power*diffuse
                    result.glossy += power*spec
                } else {
                    let radiance = power*(diffuse+spec)
                    result.recordIndirect(limited(radiance), from:firstLobe)
                }
            }
            let fresnel = surfaceFresnel(min(1,nv))
            var pr = min(1,max(0.001,fresnel.max()))
            if calibrated {
                let spec = max(0.0001,simd_reduce_add(fresnel)/3)
                let diffuse = max(0.0001,simd_reduce_add(color)*(1-layerF)/3)*(1-m.metal)
                pr = m.metal >= 1 ? 1 : min(0.95,max(0.08,spec/(diffuse+spec)))
            }
            // Partition one stratified dimension into glass, opaque specular
            // and diffuse intervals. The other dimension selects the branch
            // at a dielectric interface independently of the sampled normal.
            let decision = calibrated ? rng.pair() : .zero
            clearStep = false
            func light(_ share: Float) { if volumes != nil { away = max(away, share) } }
            if calibrated && decision.x < m.glass {
                light(CPUVolumeTracer.away(rough))
                // The sampled lobe probability cancels its BSDF weight.
                // A total internal reflection never crosses an interface.
                #if DEBUG
                let incoming = d, before = throughput
                #endif
                let eta = inside ? m.eta : 1/m.eta
                let h = rng.visibleNormal(view: -d, normal: n, roughness: rough)
                let next = simd_refract(d,h,eta)
                let reflectance = interfaceReflectance(-simd_dot(d,h),eta: eta)
                let tint = simd_max(color, RGB.zero).squareRoot()
                let tir = simd_length_squared(next) < 1e-10
                let proposal = rough >= 0.04 && !tir
                    ? CalibratedGloss.glassProposal(reflectance: reflectance, tint: tint)
                    : (probability: reflectance, reflection: Float(1), transmission: Float(1))
                if tir || decision.y < proposal.probability {
                    throughput *= proposal.reflection
                    let ray = simd_reflect(d,h)
                    d = simd_normalize(simd_dot(ray,ng) > 0 ? ray : simd_reflect(d,ng))
                    if bounce == 0 { firstLobe = .glossy }
                } else {
                    guard simd_dot(next,ng) < 0 else { break }
                    d = simd_normalize(next)
                    throughput *= tint * (eta*eta * proposal.transmission)
                    rouletteEta /= eta*eta
                    transmitted = (p - ng*epsilon, hit.pickID)
                    if bounce == 0 { firstLobe = .transmission }
                }
                if rough >= 0.04 {
                    let lv = smithLambda(nv,alpha:a)
                    let ll = smithLambda(simd_dot(n,d),alpha:a)
                    throughput *= (1+lv)/(1+lv+ll)
                }
                #if DEBUG
                observeGlass?(.init(sample: sample, bounce: bounce, material: m.rough, effective: rough,
                                    incoming: incoming, outgoing: d, before: before, after: throughput,
                                    normal: ng, reflectionProbability: proposal.probability, transmitted: transmitted != nil))
                #endif
                // Light inside a clear object goes on past the chosen number of bounces, as in the ray tracer (kPTMaxClearBounces).
                clearStep = bounce + 1 < 16 && (inside || simd_dot(d,ng) < 0)
            } else if calibrated ? decision.x < m.glass + (1-m.glass)*pr : rng.unit() < pr {
                throughput *= m.surroundings
                light(CPUVolumeTracer.away(rough))
                if calibrated {
                    let h = rng.visibleNormal(view: -d, normal: n, roughness: rough)
                    let vh = min(1,max(0,simd_dot(-d,h)))
                    d = simd_normalize(simd_reflect(d,h))
                    let nl = simd_dot(n,d)
                    guard nl > 0, simd_dot(d,ng) > 0 else { break }
                    let lv = smithLambda(nv,alpha:a)
                    let weight = (1+lv)/(1+lv+smithLambda(nl,alpha:a))
                    throughput *= multiplier * surfaceFresnel(vh) * (weight/pr)
                } else {
                    let r = simd_reflect(d,n)
                    d = simd_normalize(r*(1-a)+rng.hemisphere(n)*a)
                    if simd_dot(n,d) <= 0 { break }
                    throughput *= fresnel/pr
                }
                if bounce == 0 { firstLobe = .glossy }
            } else if !calibrated && rng.unit() < m.glass {
                let transmitted = simd_refract(d,n,inside ? m.eta : 1/m.eta)
                d = simd_length_squared(transmitted) < 1e-10 ? simd_reflect(d,n) : simd_normalize(transmitted)
                throughput *= color * (RGB.one-fresnel) * ((1-m.metal)/(1-pr))
                if bounce == 0 { firstLobe = .transmission }
            } else {
                throughput *= m.surroundings
                light(1)
                d = rng.hemisphere(n)
                // A diffuse bounce has a broad PDF. Broaden subsequent
                // narrow lobes to suppress high-variance indirect caustics.
                if calibrated {
                    let height = simd_dot(d,ng)
                    if height <= 0 { d = simd_normalize(d + ng*(0.05-height)) }
                    minAlpha = max(minAlpha,0.5*sqrt(1-max(0,simd_dot(d,n))/Float.pi))
                }
                let diffuseF = calibrated ? RGB(repeating:layerF) : fresnel
                throughput *= color * (RGB.one-diffuseF) * ((1-m.metal)/(1-pr))
            }
            o = p + ng * (simd_dot(d,ng) >= 0 ? epsilon : -epsilon)
            bounce += 1
            if throughput.max() < 0.0001 { break }
            // Keep the transmitted emitter connection alive through its
            // visibility query. A second roulette draw here would apply the
            // indirect clamp to the survival-compensated weight too early.
            // Budget an entry and exit before roulette on camera transmission.
            let rouletteStart = calibrated && firstLobe == .transmission ? 5 : 3
            if bounce >= rouletteStart && (transmitted == nil || indirectLimit == 0) {
                let peak = throughput.max()*rouletteEta
                let chance = calibrated ? min(0.95,max(0.05,sqrt(peak))) : min(0.95,peak)
                guard rng.unit() < chance else { break }
                throughput /= chance
                if indirectLimit > 0 { survival = min(1,survival/chance) }
            }
        }
        return result
    }

    func tile(_ work: PathTraceTileWork, cancelled: @Sendable () -> Bool) throws -> PathTraceTile {
        let n = work.width*work.height
        let halo = settings.enableDenoiser ? 1 : 0
        let stride = work.width+2*halo
        let rows = work.height+2*halo
        let scale = 1 / Float(settings.samplesPerPixel)
        // Each worker owns one row. No pointers escape concurrentPerform.
        let groupPasses = lightGroups.passes, named = lightGroups.names.count
        let count = shaderPasses.outputs.count + named
        let planes = UnsafeMutableBufferPointer<Pixel>.allocate(capacity: rows*stride*count)
        planes.initialize(repeating: .zero)
        defer { planes.deinitialize(); planes.deallocate() }
        nonisolated(unsafe) let values = count > 0 ? planes.baseAddress : nil
        var samples = Array(repeating:Contribution(),count:rows*stride)
        try samples.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let pixels = buffer.baseAddress!
            withoutActuallyEscaping(cancelled) { stop in
                DispatchQueue.concurrentPerform(iterations:rows) { y in
                    if stop() { return }
                    for x in 0..<stride {
                        let px = work.filmX+x-halo, py = work.filmY+y-halo
                        let custom = values?.advanced(by: (y*stride+x)*count)
                        var value = Contribution()
                        for i in 0..<settings.samplesPerPixel {
                            if i % 64 == 0 && stop() { return }
                            value.accumulate(trace(px,py,plan.sampleStart+i,passes:custom))
                        }
                        pixels[y*stride+x] = value
                    }
                }
            }
            if cancelled() { throw CancellationError() }
        }
        var beauty = [Pixel](), albedo = [Pixel](), normal = [Pixel](), depth = [Float](), rgba = [UInt8]()
        var passes = [String:[Pixel]]()
        beauty.reserveCapacity(n)
        normal.reserveCapacity(n)
        albedo.reserveCapacity(n)
        depth.reserveCapacity(n)
        rgba.reserveCapacity(n*4)
        let exposure = exp2(Float(packet.environment.exposureStops))
        let dither = FineDither(width: work.width, left: work.filmX, top: work.filmY)
        func encode(_ linear: Float, _ shift: Float) -> UInt8 {
            guard linear.isFinite else { return 0 }
            let v = min(1,max(0,linear*exposure))
            let out = v <= 0.0031308 ? 12.92*v : 1.055*pow(v,1/2.4)-0.055
            return UInt8(clamping:Int((out*255+shift).rounded()))
        }
        for y in 0..<work.height {
            if cancelled() { throw CancellationError() }
            for x in 0..<work.width {
                let offset = (y+halo)*stride+x+halo
                let c = samples[offset]
                let alpha = c.alpha*scale
                let raw = (c.direct+c.indirect+c.emission+c.volume)*scale
                beauty.append(Pixel(raw,alpha))
                albedo.append(Pixel(c.albedo,alpha))
                normal.append(Pixel(c.normal,alpha))
                depth.append(c.depth)
                // Filter the display copy only. The EXR stays linear and reconstructable.
                var color = raw
                if halo > 0 && c.object != 0 {
                    var weight: Float = 4
                    color *= weight
                    for delta in [-stride,-1,1,stride] {
                        let adj = samples[offset+delta]
                        guard adj.object == c.object, adj.alpha == c.alpha else { continue }
                        let w = pow(max(0,simd_dot(c.normal,adj.normal)),16) /
                                (1+abs(c.depth-adj.depth)*8)
                        color += (adj.direct+adj.indirect+adj.emission+adj.volume)*(scale*w)
                        weight += w
                    }
                    color /= weight
                }
                if alpha > 0 { color /= alpha }
                let shift = dither.shift(y*work.width+x)
                rgba.append(encode(color.x, shift))
                rgba.append(encode(color.y, shift))
                rgba.append(encode(color.z, shift))
                rgba.append(UInt8(clamping:Int((alpha*255).rounded())))
                if settings.enableAOVExport {
                    for i in shaderPasses.outputs.indices {
                        passes[shaderPasses.outputs[i].name,default:[]].append(planes[offset*count+i]*scale)
                    }
                    var rest = raw
                    for (i, name) in groupPasses.enumerated() {
                        var part = rest
                        if i < named {
                            let plane = planes[offset*count + shaderPasses.outputs.count + i]*scale
                            part = RGB(plane.x, plane.y, plane.z)
                            rest -= part
                        }
                        passes[name,default:[]].append(Pixel(part,alpha))
                    }
                    passes["Direct",default:[]].append(Pixel(c.direct*scale,alpha))
                    passes["Indirect",default:[]].append(Pixel(c.indirect*scale,alpha))
                    passes["Glossy",default:[]].append(Pixel(c.glossy*scale,alpha))
                    passes["Diffuse",default:[]].append(Pixel(c.diffuse*scale,alpha))
                    passes["Emission",default:[]].append(Pixel(c.emission*scale,alpha))
                    passes["Volume",default:[]].append(Pixel(c.volume*scale,alpha))
                    passes["Transmission",default:[]].append(Pixel(c.transmission*scale,alpha))
                    passes["Shadow",default:[]].append(Pixel(RGB(repeating:c.shadow*scale),alpha))
                    passes["Position",default:[]].append(Pixel(c.position,alpha))
                    passes["ObjectID",default:[]].append(Pixel(Float(bitPattern:c.object),0,0,alpha))
                    passes["MaterialID",default:[]].append(Pixel(Float(bitPattern:c.material),0,0,alpha))
                }
            }
        }
        return PathTraceTile(x:work.x,y:work.y,width:work.width,height:work.height,beauty:beauty,
                             albedo:albedo,normal:normal,depth:depth,rgba8:rgba,passes:passes,shaderAOVs:shaderPasses.outputs)
    }
}

/// Portable renderer. No Metal device, command queue or acceleration structure is required.
public struct CPUPathTracer: Sendable {
    public static func skinNotice(in scene: DocumentSnapshot, usedHardwareRayTracing: Bool?) -> String? {
        guard usedHardwareRayTracing == false,
              scene.materials.values.contains(where: { $0.skinProfile != nil && $0.subsurfaceFactor > 0 }) else { return nil }
        return "CPU rendering approximates skin as a local surface. Use Metal ray tracing for scattering, thickness and skin detail."
    }

    struct GlassEvent {
        let sample, bounce: Int
        let material, effective: Float
        let incoming, outgoing, before, after, normal: SIMD3<Float>
        let reflectionProbability: Float
        let transmitted: Bool
    }

    #if DEBUG
    /// Inspect a pixel's actual glass events without recording paths in normal renders.
    /// Roughness includes the material floor before any broadening by previous bounces.
    func inspectGlass(packet: RenderPacket, settings: PathTracerSettings, plan: PathTraceTilePlan,
                      x: Int, y: Int) throws -> [GlassEvent] {
        try plan.validate(settings: settings)
        let integrator = try CPUIntegrator(packet: packet, settings: settings.focused(by: packet.activeCamera),
                                           plan: plan, liveMaterials: liveMaterials, isCancelled: { false })
        var events = [GlassEvent]()
        for i in 0..<settings.samplesPerPixel {
            _ = integrator.trace(x, y, plan.sampleStart + i, passes: nil) { events.append($0) }
        }
        return events
    }
    #endif

    private let liveMaterials = LiveMaterialMaps()
    public init() {}

    @discardableResult
    public func renderTiles(packet: RenderPacket, settings: PathTracerSettings, plan: PathTraceTilePlan,
                            checkpointDirectory: URL? = nil, isCancelled: @Sendable () -> Bool = { false },
                            progress: (PathTraceTileMetrics) -> Void = { _ in },
                            consume: (PathTraceTile) throws -> Void) throws -> PathTraceTileMetrics {
        let start = ProcessInfo.processInfo.systemUptime
        if isCancelled() { throw CancellationError() }
        guard !packet.hasBlockingErrors else { throw PolyCoreError.invalidOperation("Invalid scene for CPU rendering.") }
        let settings = settings.focused(by: packet.activeCamera)
        try plan.validate(settings:settings)
        try plan.transport.validate(packet:packet)
        let integrator = try CPUIntegrator(packet: packet, settings: settings, plan: plan,
                                           liveMaterials: liveMaterials, isCancelled: isCancelled)
        var metrics = PathTraceTileMetrics()
        metrics.preparationMilliseconds = (ProcessInfo.processInfo.systemUptime-start)*1000
        var engine = integrator.calibrated ? (integrator.units ? "cpu-v10" : "cpu-v10-surfaces") : "cpu-v6"
        if integrator.hasMasks { engine += "-cutout-shadows-v1" }
        if integrator.volumes != nil { engine += "-volumes-v1" }
        if !integrator.finishes.isEmpty { engine += "-finish-v1" }
        if integrator.surfaces.values.contains(where: { $0.shade != nil }) { engine += "-shade-v1" }
        if integrator.surfaces.values.contains(where: { $0.edgeTint.w > 0 }) { engine += "-edge-tint-v1" }
        if integrator.panorama != nil { engine += "-hdri-v2" }
        if packet.materials.values.contains(where: { $0.realSize?.spread == .repeat }) { engine += "-repeat-v1" }
        return try plan.render(packet:packet,settings:settings,engine:engine,initialMetrics:metrics,
                               checkpointDirectory:checkpointDirectory,isCancelled:isCancelled,
                               progress:progress,consume:consume) { work in
            let extra = 16 * (integrator.shaderPasses.outputs.count + integrator.lightGroups.names.count)
            let padded = (work.width+2)*(work.height+2)*(MemoryLayout<Contribution>.stride + extra)
            let output = work.width*work.height*(settings.enableAOVExport ? 512 + 2*extra : 72)
            guard padded+output <= plan.memoryLimitBytes else {
                throw PolyCoreError.invalidOperation("CPU tile exceeds memory budget. Reduce tile size.")
            }
            return try integrator.tile(work,cancelled:isCancelled)
        }
    }
}
