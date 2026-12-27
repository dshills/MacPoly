import Foundation
import PolyCore
import PolyGeometry
import simd

/// A place on a mesh: three corners and how much each one counts.
struct SurfacePoint {
    let corner: (Int, Int, Int)
    let weight: SIMD3<Double>

    init(corner: (Int, Int, Int), weight: SIMD3<Double>) {
        self.corner = corner
        self.weight = weight
    }

    init(_ texel: PGWearTexel) {
        corner = (Int(texel.corner.0), Int(texel.corner.1), Int(texel.corner.2))
        weight = SIMD3(Double(texel.weight.0), Double(texel.weight.1), Double(texel.weight.2))
    }

    init(_ hit: PGTraceHit) {
        corner = (Int(hit.corner.0), Int(hit.corner.1), Int(hit.corner.2))
        weight = SIMD3(Double(hit.weight.0), Double(hit.weight.1), Double(hit.weight.2))
    }

    @inline(__always) func mix(_ v: [SIMD2<Float>]) -> SIMD2<Double> {
        v.withUnsafeBufferPointer { SIMD2<Double>($0[corner.0]) * weight.x + SIMD2<Double>($0[corner.1]) * weight.y + SIMD2<Double>($0[corner.2]) * weight.z }
    }

    @inline(__always) func mix(_ v: [SIMD3<Float>]) -> SIMD3<Double> {
        v.withUnsafeBufferPointer { SIMD3<Double>($0[corner.0]) * weight.x + SIMD3<Double>($0[corner.1]) * weight.y + SIMD3<Double>($0[corner.2]) * weight.z }
    }

    @inline(__always) func mix(_ v: [SIMD4<Float>]) -> SIMD4<Double> {
        v.withUnsafeBufferPointer { SIMD4<Double>($0[corner.0]) * weight.x + SIMD4<Double>($0[corner.1]) * weight.y + SIMD4<Double>($0[corner.2]) * weight.z }
    }
}

/// The directions a normal map is measured in.
struct SurfaceFrame {
    let tangent: SIMD3<Double>, bitangent: SIMD3<Double>, normal: SIMD3<Double>

    /// Directions of a mesh as they are on an object that stretches it.
    init(normal: SIMD3<Double>, tangent t: SIMD4<Double>, stretch: SIMD3<Double>) {
        let s = SIMD3(t.x, t.y, t.z) * stretch
        self.init(normal: surfaceUnit(normal / stretch, or: normal), tangent: SIMD4(s.x, s.y, s.z, t.w))
    }

    init(normal: SIMD3<Double>, tangent t: SIMD4<Double>) {
        let raw = SIMD3(t.x, t.y, t.z), flat = raw - normal * simd_dot(normal, raw)
        if simd_length_squared(flat) > 1e-12 {
            tangent = simd_normalize(flat)
        } else {
            tangent = simd_normalize(simd_cross(abs(normal.y) < 0.99 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0), normal))
        }
        bitangent = simd_cross(normal, tangent) * (t.w < 0 ? -1 : 1)
        self.normal = normal
    }

    func object(_ v: SIMD3<Double>) -> SIMD3<Double> { surfaceUnit(tangent * v.x + bitangent * v.y + normal * v.z, or: normal) }
    func local(_ v: SIMD3<Double>) -> SIMD3<Double> {
        surfaceUnit(SIMD3(simd_dot(v, tangent), simd_dot(v, bitangent), simd_dot(v, normal)), or: SIMD3(0, 0, 1))
    }
}

/// How long an object makes each axis of its mesh. Surface patterns are measured with it.
func surfaceStretch(_ m: simd_double4x4) -> SIMD3<Double> {
    let s = SIMD3(simd_length(m.columns.0), simd_length(m.columns.1), simd_length(m.columns.2))
    return s.min() > 1e-12 && s.max().isFinite ? s : .one
}

func surfaceUnit(_ v: SIMD3<Double>, or fallback: SIMD3<Double>) -> SIMD3<Double> {
    let length = simd_length(v)
    return length.isFinite && length > 1e-12 ? v / length : fallback
}

/// A mesh taken apart for reading, one value for each corner.
final class SurfaceShape: @unchecked Sendable {
    let mesh: MeshHandle
    let positions: [SIMD3<Float>]
    let normals: [SIMD3<Float>]
    let slots: [Int]
    let usedSlots: [Int]
    let tint: [SIMD4<Float>]?
    private let triangles: [UInt32]
    /// Three corners for each triangle.
    var triangleCorners: [UInt32] { triangles }
    private var tangents = [UInt32: [SIMD4<Float>]]()
    private var coordinates = [UInt32: [SIMD2<Float>]]()

    init(_ mesh: MeshHandle) throws {
        self.mesh = mesh
        let display = try mesh.triangulateDisplay().get().displayMesh
        guard display.vertexCount == mesh.cornerCount, display.indexCount >= 3 else {
            throw PolyCoreError.invalidOperation("The surface could not be read.")
        }
        (positions, normals, slots, triangles) = withExtendedLifetime(display) {
            let v = display.vertices
            return (v.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }, v.map { SIMD3($0.normal.x, $0.normal.y, $0.normal.z) },
                    v.map { Int($0.materialSlot) }, Array(display.indices))
        }
        usedSlots = withExtendedLifetime(mesh) { Set(mesh.faces.map { Int($0.materialSlot) }).sorted() }
        tint = mesh.cornerColors()
    }

    /// Reading prepares its tables here, before any work in parallel starts.
    func uv(_ layer: UInt32) throws -> [SIMD2<Float>] {
        if let known = coordinates[layer] { return known }
        guard let made = mesh.uvCoordinates(layerID: layer) else {
            throw PolyCoreError.invalidOperation("A UV map is missing on the finished shape, because its modifiers do not keep it. Apply them first.")
        }
        coordinates[layer] = made
        return made
    }

    func tangents(_ layer: UInt32) throws -> [SIMD4<Float>] {
        if let known = tangents[layer] { return known }
        let display = try mesh.settingRenderUVLayer(layer).triangulateDisplay().get().displayMesh
        let made = withExtendedLifetime(display) { display.vertices.map { SIMD4($0.tangent.x, $0.tangent.y, $0.tangent.z, $0.tangent.w) } }
        tangents[layer] = made
        return made
    }

    func normal(_ p: SurfacePoint) -> SIMD3<Double> { surfaceUnit(p.mix(normals), or: SIMD3(0, 1, 0)) }

    /// Area of the faces of a slot, on the surface after `world` and in the map.
    func areas(slot: Int?, layer: UInt32, world: simd_double4x4) throws -> (surface: Double, map: Double) {
        let uv = try uv(layer), m = simd_double3x3(SIMD3(world.columns.0.x, world.columns.0.y, world.columns.0.z),
                                                  SIMD3(world.columns.1.x, world.columns.1.y, world.columns.1.z),
                                                  SIMD3(world.columns.2.x, world.columns.2.y, world.columns.2.z))
        var surface = 0.0, map = 0.0
        for i in stride(from: 0, to: triangles.count - 2, by: 3) {
            let a = Int(triangles[i]), b = Int(triangles[i + 1]), c = Int(triangles[i + 2])
            if let slot, slots[a] != slot { continue }
            let p = SIMD3<Double>(positions[a])
            surface += simd_length(simd_cross(m * (SIMD3<Double>(positions[b]) - p), m * (SIMD3<Double>(positions[c]) - p))) / 2
            let u = SIMD2<Double>(uv[b] - uv[a]), v = SIMD2<Double>(uv[c] - uv[a])
            map += abs(u.x * v.y - u.y * v.x) / 2
        }
        return (surface, map)
    }

    /// How much of the map a square meter gets where it gets little. A tenth of the surface may have less.
    func mapShare(slot: Int, layer: UInt32, world: simd_double4x4) throws -> Double {
        let uv = try uv(layer), m = simd_double3x3(SIMD3(world.columns.0.x, world.columns.0.y, world.columns.0.z),
                                                  SIMD3(world.columns.1.x, world.columns.1.y, world.columns.1.z),
                                                  SIMD3(world.columns.2.x, world.columns.2.y, world.columns.2.z))
        var parts = [(share: Double, surface: Double)](), total = 0.0
        for i in stride(from: 0, to: triangles.count - 2, by: 3) {
            let a = Int(triangles[i]), b = Int(triangles[i + 1]), c = Int(triangles[i + 2])
            guard slots[a] == slot else { continue }
            let p = SIMD3<Double>(positions[a])
            let surface = simd_length(simd_cross(m * (SIMD3<Double>(positions[b]) - p), m * (SIMD3<Double>(positions[c]) - p))) / 2
            guard surface > 1e-18 else { continue }
            let u = SIMD2<Double>(uv[b] - uv[a]), v = SIMD2<Double>(uv[c] - uv[a])
            parts.append((abs(u.x * v.y - u.y * v.x) / 2 / surface, surface))
            total += surface
        }
        var left = total * 0.1
        for part in parts.sorted(by: { $0.share < $1.share }) {
            left -= part.surface
            if left < 0 { return part.share }
        }
        return 0
    }
}

/// Decoded images, shared by every material that shows them.
final class SurfaceImages {
    private struct Key: Hashable { let id: ImageID, srgb: Bool, level: Int }
    private let images: [ImageID: ImageResource]
    private var made = [Key: MaterialMap]()
    private var bytes = 0

    init(_ images: [ImageID: ImageResource]) { self.images = images }

    func size(_ id: ImageID) -> SIMD2<Double>? { images[id].map { SIMD2(Double($0.width), Double($0.height)) } }

    /// `level` halves the image that many times, so that shrinking it does not flicker or drop thin lines.
    func map(_ id: ImageID, srgb: Bool, level: Int, material: String) throws -> MaterialMap {
        let key = Key(id: id, srgb: srgb, level: level)
        if let known = made[key] { return known }
        try Task.checkCancellation()
        let result: MaterialMap
        if level > 0 {
            result = Self.half(try map(id, srgb: srgb, level: level - 1, material: material))
        } else {
            guard let image = images[id], (1...8192).contains(image.width), (1...8192).contains(image.height),
                  bytes + image.width * image.height * 4 <= 1 << 30,
                  let rgba = ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: srgb) else {
                throw PolyCoreError.invalidOperation("The images of ‘\(material)’ cannot be read, or the images together need more than 1 GB.")
            }
            result = MaterialMap(width: rgba.width, height: rgba.height, pixels: rgba.bytes, srgb: srgb)
        }
        bytes += result.pixels.count
        made[key] = result
        return result
    }

    private static func half(_ map: MaterialMap) -> MaterialMap {
        guard map.width > 1, map.height > 1, map.width % 2 == 0, map.height % 2 == 0 else { return map }
        let width = map.width / 2, height = map.height / 2, linear = MaterialMap.linear
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        map.pixels.withUnsafeBufferPointer { from in
            pixels.withUnsafeMutableBufferPointer { to in
                for y in 0..<height {
                    for x in 0..<width {
                        let i = (y * 2 * map.width + x * 2) * 4, below = i + map.width * 4, o = (y * width + x) * 4
                        for c in 0..<4 {
                            let four = (from[i + c], from[i + 4 + c], from[below + c], from[below + 4 + c])
                            if map.srgb && c < 3 {
                                to[o + c] = ColorService.linearToSRGB8(Float((linear[Int(four.0)] + linear[Int(four.1)] + linear[Int(four.2)] + linear[Int(four.3)]) / 4))
                            } else {
                                to[o + c] = UInt8((Int(four.0) + Int(four.1) + Int(four.2) + Int(four.3) + 2) / 4)
                            }
                        }
                    }
                }
            }
        }
        return MaterialMap(width: width, height: height, pixels: pixels, srgb: map.srgb)
    }
}

/// Everything images can hold about a material, readable at any point of one mesh.
struct SurfaceLook: Sendable {
    struct Value {
        var color = SIMD3<Double>.one
        var alpha = 1.0
        var roughness = 1.0
        var metal = 0.0
        var glow = SIMD3<Double>.zero
        var occlusion = 1.0
    }

    private struct Bound: Sendable {
        let binding: TextureBinding
        let base: MaterialMap
        let tiles: [Int: MaterialMap]
        let coordinates: [SIMD2<Float>]

        func sample(_ p: SurfacePoint) -> SIMD4<Double> { sample(p.mix(coordinates)) }

        func sample(_ uv: SIMD2<Double>) -> SIMD4<Double> {
            guard uv.x.isFinite, uv.y.isFinite, abs(uv.x) < 1e6, abs(uv.y) < 1e6 else { return .one }
            guard !tiles.isEmpty else { return base.sample(uv, binding) }
            let u = Int(uv.x.rounded(.down)), v = Int(uv.y.rounded(.down))
            guard (0..<10).contains(u), v >= 0 else { return .one }
            let number = 1001 + u + v * 10
            guard let map = number == 1001 ? base : tiles[number] else { return .one }
            var local = binding
            local.wrapS = .clampToEdge
            local.wrapT = .clampToEdge
            return map.sample(uv - SIMD2(Double(u), Double(v)), local)
        }
    }

    /// The material with factors that apply on top of the images.
    let material: MaterialResource
    let notes: [String]
    private var color: Bound?, finish: Bound?, bumps: Bound?, shade: Bound?, light: Bound?
    private var bumpTangents = [SIMD4<Float>]()
    private var program: MaterialIR?
    private var programMaps = [TextureBinding: Bound]()
    private var programCoordinates = [SIMD2<Float>]()
    private var older: SurfaceSource?
    private let shape: SurfaceShape
    private let pattern: ProceduralSurfacePattern
    private let stretch: SIMD3<Double>
    private let soft: HardEdges?

    var hasBumps: Bool { bumps != nil || pattern != .none || soft != nil }
    var hasOcclusion: Bool { shade != nil }
    var glows: Bool { program != nil || pattern != .none || material.emissiveFactor.max() > 0 }

    /// Whether the look depends only on the images on one map, so that equal places in it look equal.
    static func followsOneMap(_ material: MaterialResource?, layer: UInt32) -> Bool {
        guard let material else { return true }
        if material.surfacePattern != .none || material.softEdges > 0 { return false }
        if let graph = material.shaderGraph, graph.maps == nil { return false }
        return material.allTextureBindings.allSatisfy { $0.uvLayerID == nil || $0.uvLayerID == layer }
    }

    /// - Parameters:
    ///   - layer: The map that images without one of their own use.
    ///   - spacing: World meters between two points of the image that is drawn.
    init(_ original: MaterialResource?, slot: Int, shape: SurfaceShape, layer: UInt32, world: simd_double4x4, spacing: Double,
         library: SurfaceImages, images: [ImageID: ImageResource], purpose: String) throws {
        var material = try SurfaceSource.check(original, images: images, purpose: purpose, patterns: true)
        var notes = [String]()
        pattern = material.surfacePattern
        stretch = surfaceStretch(world)
        if pattern != .none { notes.append("Surface patterns were drawn into the images. From now on they stretch when an object is resized.") }
        material.surfacePattern = .none
        func bound(_ binding: TextureBinding, srgb: Bool) throws -> Bound {
            let map = binding.uvLayerID ?? layer, areas = try shape.areas(slot: slot, layer: map, world: world)
            var level = 0
            if areas.surface > 0, areas.map > 0, let size = library.size(binding.imageID) {
                let ratio = (areas.map / areas.surface * size.x * size.y).squareRoot() * spacing
                if ratio.isFinite, ratio > 1 { level = min(12, Int(log2(ratio).rounded())) }
            }
            return Bound(binding: binding, base: try library.map(binding.imageID, srgb: srgb, level: level, material: material.name),
                         tiles: try (binding.udimTiles ?? [:]).mapValues { try library.map($0, srgb: srgb, level: level, material: material.name) },
                         coordinates: try shape.uv(map))
        }
        if let graph = material.shaderGraph {
            if let typed = graph.program {
                let ir = try MaterialIR.compile(material: material)
                if !typed.baked {
                    program = ir
                    programCoordinates = try shape.uv(layer)
                    for binding in typed.textures { programMaps[binding] = try bound(binding, srgb: false) }
                    notes.append("The nodes of ‘\(material.name)’ were turned into images.")
                }
                material = ir.resolvedMaterial(from: material)
            } else if graph.maps == nil, material.baseColorTexture == nil {
                let source = try SurfaceSource(material, images: images, mesh: shape.mesh.settingRenderUVLayer(layer), size: 1024, purpose: purpose)
                older = source
                notes += source.notes
            }
        }
        if program == nil, older == nil {
            color = try material.baseColorTexture.map { try bound($0, srgb: true) }
            finish = try material.metallicRoughnessTexture.map { try bound($0, srgb: false) }
        }
        if let binding = material.normalTexture {
            bumps = try bound(binding, srgb: false)
            bumpTangents = try shape.tangents(binding.uvLayerID ?? layer)
        }
        shade = try material.occlusionTexture.map { try bound($0, srgb: false) }
        light = try material.emissiveTexture.map { try bound($0, srgb: true) }
        soft = material.softEdges > 0 ? try HardEdges(shape.mesh, displayMesh: shape.mesh.triangulateDisplay().get().displayMesh) : nil
        self.shape = shape
        self.notes = notes
        self.material = material
    }

    func value(_ p: SurfacePoint, registers: inout [MaterialIR.Register]) -> Value {
        var v = Value()
        if let program {
            let position = p.mix(shape.positions), normal = shape.normal(p)
            let c = program.evaluate(uv: p.mix(programCoordinates), position: position, normal: normal, sample: { binding, uv in
                guard let map = programMaps[binding] else { return .one }
                return binding.uvLayerID == nil ? map.sample(uv) : map.sample(p)
            }, registers: &registers)
            v.color = SIMD3(c.baseColor.x, c.baseColor.y, c.baseColor.z)
            (v.alpha, v.roughness, v.metal, v.glow) = (c.opacity, c.roughness, c.metallic, c.emission)
        } else if let older {
            var texel = PGWearTexel()
            texel.corner = (UInt32(p.corner.0), UInt32(p.corner.1), UInt32(p.corner.2))
            texel.weight = (Float(p.weight.x), Float(p.weight.y), Float(p.weight.z))
            let look = older.look(at: texel, registers: &registers)
            (v.color, v.alpha, v.roughness, v.metal) = (look.color, look.alpha, look.roughness, look.metalness)
            v.glow = material.emissiveFactor
        } else {
            let factor = material.baseColorFactor
            v.color = SIMD3(factor.x, factor.y, factor.z)
            (v.alpha, v.roughness, v.metal, v.glow) = (factor.w, material.roughnessFactor, material.metallicFactor, material.emissiveFactor)
            if let color {
                let c = color.sample(p)
                v.color *= SIMD3(c.x, c.y, c.z)
                v.alpha *= c.w
            }
            if let finish {
                let c = finish.sample(p)
                v.roughness *= c.y
                v.metal *= c.z
            }
        }
        if let light {
            let c = light.sample(p)
            v.glow *= SIMD3(c.x, c.y, c.z)
        }
        if let shade { v.occlusion = 1 + (shade.sample(p).x - 1) * material.occlusionStrength }
        v.color = simd_clamp(v.color, .zero, .one)
        v.glow = simd_max(v.glow, .zero)
        if pattern != .none {
            var color = SIMD3<Float>(v.color), roughness = Float(min(max(v.roughness, 0), 1)), glow = SIMD3<Float>.zero
            let position = SIMD3<Float>(p.mix(shape.positions) * stretch)
            Self.floats(position) { position in Self.floats(&color) { color in Self.floats(&glow) { glow in
                pg_surface_pattern_color(pattern.shaderCode, Float(material.patternScale), position, color, &roughness, glow)
            } } }
            v.color = simd_clamp(SIMD3<Double>(color), .zero, .one)
            v.roughness = Double(roughness)
            v.glow += simd_max(SIMD3<Double>(glow), .zero)
        }
        switch material.alphaMode {
        case .opaque: v.alpha = 1
        case .blend: break
        case .mask(let cutoff):
            // Every cutoff moves to one half, so that materials with different ones fit together.
            v.alpha = v.alpha < cutoff ? 0.5 * v.alpha / cutoff - 0.004 : cutoff < 1 ? 0.504 + 0.496 * (v.alpha - cutoff) / (1 - cutoff) : 1
        }
        return v
    }

    /// The bumped normal in the space of the mesh.
    func normal(_ p: SurfacePoint) -> SIMD3<Double> {
        let normal = shape.normal(p)
        guard hasBumps else { return normal }
        var flat = surfaceUnit(normal / stretch, or: normal)
        if let soft { flat = soft.soften(flat, at: p.mix(shape.positions), corner: p.corner.0, width: material.softEdges, scale: stretch) }
        var bumped = flat
        if let bumps {
            let c = bumps.sample(p), scale = material.normalScale
            bumped = SurfaceFrame(normal: soft == nil ? normal : surfaceUnit(flat * stretch, or: normal), tangent: p.mix(bumpTangents), stretch: stretch)
                .object(SIMD3((c.x * 2 - 1) * scale, (c.y * 2 - 1) * scale, c.z * 2 - 1))
        }
        if pattern != .none {
            var tilted = SIMD3<Float>(bumped)
            Self.floats(SIMD3<Float>(p.mix(shape.positions) * stretch)) { position in Self.floats(SIMD3<Float>(flat)) { facing in Self.floats(&tilted) { tilted in
                pg_surface_pattern_bump(pattern.shaderCode, Float(material.patternScale), position, facing, tilted)
            } } }
            bumped = SIMD3<Double>(tilted)
        }
        return surfaceUnit(bumped * stretch, or: normal)
    }

    /// Three numbers in a row, as C reads them.
    private static func floats(_ v: SIMD3<Float>, _ body: (UnsafePointer<Float>) -> Void) {
        withUnsafeBytes(of: v) { body($0.assumingMemoryBound(to: Float.self).baseAddress!) }
    }

    private static func floats(_ v: inout SIMD3<Float>, _ body: (UnsafeMutablePointer<Float>) -> Void) {
        withUnsafeMutableBytes(of: &v) { body($0.assumingMemoryBound(to: Float.self).baseAddress!) }
    }

    /// What images cannot hold. Materials can share images only when these are equal.
    static func traits(_ m: MaterialResource) -> [(name: String, value: [Double])] {
        func color(_ c: SIMD3<Double>) -> [Double] { [c.x, c.y, c.z] }
        return [("clear coat", m.clearcoatFactor > 0 ? [m.clearcoatFactor, m.clearcoatRoughness] : []),
                ("sheen", m.sheenColor.max() > 0 ? color(m.sheenColor) + [m.sheenRoughness] : []),
                ("transmission", m.transmissionFactor > 0 ? [m.transmissionFactor, m.dispersion, m.tintDepth] : []),
                ("index of refraction", [m.ior]),
                ("iridescence", m.iridescenceFactor > 0 ? [m.iridescenceFactor, m.iridescenceThicknessNM] : []),
                ("skin profile", m.skinProfile.map { color($0.radiusMM) + [$0.detail, $0.mask ? 1 : 0] } ?? []),
                ("subsurface", m.subsurfaceFactor > 0 ? [m.subsurfaceFactor] + color(m.subsurfaceColor) : []),
                ("anisotropy", [m.anisotropy]), ("volume density", [m.volumeDensity]), ("hair roughness", [m.hairRoughness])]
    }
}
