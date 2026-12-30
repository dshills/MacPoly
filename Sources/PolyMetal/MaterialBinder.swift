import Foundation
import Metal
import simd
import PolyCore
import PolyEvaluation

/// One material on one mesh, converted to shader inputs once and shared by every
/// object, pass and camera move that draws the same evaluated scene.
final class SurfaceBinding: @unchecked Sendable {
    let uniforms: MaterialUniforms
    /// Shadow and picking passes sample only the base color, for alpha cutouts.
    let baseColorUniforms: MaterialUniforms
    let layout: SurfaceMapUniforms
    let samplers: [any MTLSamplerState]
    let doubleSided: Bool
    let isBlend: Bool
    let material: MaterialID
    let isCutout: Bool
    /// Whether the material uses none of the parts that `kPlain` leaves out of the shader. A new optional part belongs in both places.
    let isPlain: Bool
    /// Glass and water, which the live view draws after everything solid. See `LiveGlass`.
    let isClear: Bool
    /// Glass, water and see-through surfaces take only some of the light. See `ClearShadows`.
    var letsLight: Bool { isBlend || isClear }
    /// The roughness without a picture, or nil for surfaces that never mirror what is around them in the live view: glass and
    /// blended ones, drawn ones, and those that show baked light.
    private let shine: Float?
    private let shineMaps: [ShineMap]
    /// Smooth enough to mirror its neighbors. Nil until its roughness picture was read.
    var isShiny: Bool? {
        guard let shine else { return false }
        guard !shineMaps.isEmpty else { return shine < ScreenMirror.fades.y }
        let read = shineMaps.map(\.smoothest)
        if read.contains(where: { $0.map { $0 * shine < ScreenMirror.fades.y } == true }) { return true }
        return read.contains(nil) ? nil : false
    }
    /// Smooth enough to mirror, whatever else the surface is.
    let isSmooth: Bool
    /// Clear, but not perfectly smooth.
    let isFrosted: Bool

    static let defaultMaterial = MaterialResource(name: "Default")

    init(material: MaterialResource, layout: SurfaceMapUniforms, cache: GPUResourceCache, shineMaps: [ShineMap] = []) {
        self.layout = layout
        self.material = material.id
        samplers = MapRole.allCases.map { cache.sampler(for: $0.binding(material)) }
        doubleSided = material.doubleSided
        isBlend = Self.fades(material)
        if case .mask = material.alphaMode { isCutout = true } else { isCutout = false }
        uniforms = Self.uniforms(material, layout: layout, roles: MapRole.allCases)
        isPlain = layout.closure.w <= 0 && layout.closure.x <= 0 && material.surfacePattern.shaderCode == 0 && material.clearcoatFactor <= 0
            && material.sheenColor.max() <= 0 && material.subsurfaceFactor <= 0 && material.bakedLight == nil && layout.drawn.x == 0
        isClear = Self.isClear(material)
        isSmooth = Float(material.roughnessFactor) < ScreenMirror.fades.y
        // A smooth coat shines over a rough base, and no picture changes it.
        let coat = material.clearcoatFactor > 0.05 ? Float(material.clearcoatRoughness) : 1, base = Float(material.roughnessFactor)
        shine = isBlend || isClear || layout.drawn.x != 0 || material.bakedLight != nil ? nil : min(coat, base)
        self.shineMaps = coat < ScreenMirror.fades.y ? [] : shineMaps
        isFrosted = isClear && (material.roughnessFactor > 0.02 || material.realSize != nil || material.surfacePattern != .none)
        baseColorUniforms = Self.uniforms(material, layout: layout, roles: [.base])
    }

    func part(glassApart: Bool) -> SurfacePart { isBlend ? .blended : glassApart && isClear ? .clear : .solid }

    /// Blended with what lies behind it. Honey or glass that is set to blend but covers fully is clear instead: light goes
    /// through it, bends and takes on color. Many files from other programs mark their glass this way.
    static func fades(_ material: MaterialResource) -> Bool {
        guard case .blend = material.alphaMode else { return false }
        return material.transmissionFactor <= 0.01 || material.metallicFactor >= 1 || material.baseColorFactor.w < 1 || material.baseColorTexture != nil
            || material.shaderGraph != nil
    }

    static func isClear(_ material: MaterialResource) -> Bool {
        if fades(material) { return false }
        // A drawn surface keeps its tones and lets no light through.
        return material.anime == nil && material.transmissionFactor > 0.01 && material.metallicFactor < 1
    }

    private static func uniforms(_ material: MaterialResource, layout: SurfaceMapUniforms, roles: [MapRole]) -> MaterialUniforms {
        var flags: UInt32 = 0
        // Wear over a real size uses these two pictures for itself.
        let covered = material.realSize?.covered == true
        for role in roles where role.binding(material) != nil && !(covered && (role == .emission || role == .occlusion)) { flags |= role.textureFlag }
        if case .mask = material.alphaMode {
            flags |= MaterialUniforms.flagAlphaModeMask
        }
        if material.doubleSided {
            flags |= MaterialUniforms.flagDoubleSided
        }
        if fades(material) { flags |= 1 << 16 }
        if material.baseColorTexture != nil && layout.base.z == 0 && layout.base.w == .max {
            flags |= MaterialUniforms.flagHasMissingTexture
        }
        flags |= ((material.surfacePattern.shaderCode & 0xFF) << 8)

        return MaterialUniforms(
            baseColorFactor: SIMD4<Float>(
                Float(material.baseColorFactor.x),
                Float(material.baseColorFactor.y),
                Float(material.baseColorFactor.z),
                Float(material.baseColorFactor.w)
            ),
            emissiveFactor: SIMD3<Float>(
                Float(material.emissiveFactor.x),
                Float(material.emissiveFactor.y),
                Float(material.emissiveFactor.z)
            ),
            alphaCutoff: Float(material.alphaMode.alphaCutoff),
            metallicFactor: Float(material.metallicFactor),
            roughnessFactor: Float(material.roughnessFactor),
            normalScale: Float(material.normalScale),
            occlusionStrength: Float(material.occlusionStrength),
            clearcoatFactor: Float(material.clearcoatFactor),
            clearcoatRoughness: Float(material.clearcoatRoughness),
            sheenColor: SIMD3<Float>(
                Float(material.sheenColor.x),
                Float(material.sheenColor.y),
                Float(material.sheenColor.z)
            ),
            sheenRoughness: Float(material.sheenRoughness),
            transmissionFactor: Float(material.transmissionFactor),
            ior: Float(material.ior),
            iridescenceFactor: Float(min(max(material.iridescenceFactor, 0.0), 1.0)),
            iridescenceThicknessNM: Float(min(max(material.iridescenceThicknessNM, 100.0), 1200.0)),
            patternScale: Float(max(0.05, min(100.0, material.patternScale))),
            edgeTint: material.liveEdgeTint,
            subsurfaceColor: SIMD3<Float>(
                Float(material.subsurfaceColor.x),
                Float(material.subsurfaceColor.y),
                Float(material.subsurfaceColor.z)
            ),
            subsurfaceFactor: Float(min(max(material.subsurfaceFactor, 0.0), 1.0)),
            flags: flags
        )
    }
}

extension MapRole {
    var textureFlag: UInt32 {
        switch self {
        case .base: MaterialUniforms.flagHasBaseColorTex
        case .normal: MaterialUniforms.flagHasNormalTex
        case .combined: MaterialUniforms.flagHasMetallicRoughnessTex
        case .emission: MaterialUniforms.flagHasEmissiveTex
        case .occlusion: MaterialUniforms.flagHasOcclusionTex
        case .light: MaterialUniforms.flagHasBakedLight
        }
    }

    var textureSlot: Int {
        switch self {
        case .base: ShaderTextureIndex.baseColor
        case .normal: ShaderTextureIndex.normal
        case .combined: ShaderTextureIndex.metallicRoughness
        case .emission: ShaderTextureIndex.emissive
        case .occlusion: ShaderTextureIndex.occlusion
        case .light: ShaderTextureIndex.bakedLight
        }
    }
}

extension MapRole {
    /// The slot after the texture of smoke belongs to baked light, but samplers have no gap.
    var samplerSlot: Int { self == .light ? 7 : textureSlot }
}

/// Used by a single encoder for one solid pass. Lazy optionals remember failed lookups too,
/// so each variant needs at most one trip through the shared pipeline cache.
final class SolidMirrorVariants<Value> {
    private let canPaint: Bool
    private let make: (Bool) -> Value?
    private lazy var plain = make(false)
    private lazy var painted = canPaint ? make(true) : nil

    init(canPaint: Bool, make: @escaping (Bool) -> Value?) {
        self.canPaint = canPaint
        self.make = make
    }

    func resolve(isShiny: Bool?, hasColors: Bool) -> Value? {
        guard isShiny == true else { return nil }
        return hasColors ? painted : plain
    }
}

/// Binds scene-wide textures when a pass begins, then only what differs between consecutive materials.
final class MaterialBinder {
    private let encoder: any MTLRenderCommandEncoder
    private let maps: SurfaceMaps
    private let cache: GPUResourceCache
    private let roles: [MapRole]
    private let baseColorOnly: Bool
    private var current: SurfaceBinding?
    private var bound: (any MTLRenderPipelineState)?
    typealias Choice = (opaque: any MTLRenderPipelineState, plain: any MTLRenderPipelineState, tested: any MTLRenderPipelineState)
    /// When set, the pipeline follows each material: `tested` for those that can discard pixels.
    var pipelines: Choice? { didSet { bound = nil } }
    /// The same for meshes with point colors.
    var painted: Choice?
    /// The same for materials that give each copy a look of its own.
    var varied: Choice?
    /// Shiny surfaces use these instead when they are set, so that all others keep their fast shaders.
    var mirrors: SolidMirrorVariants<Choice>?
    /// Whether the pass had shiny surfaces, and whether the pictures of some are still being read.
    private(set) var foundShine = false, awaitsShine = false
    /// Set for passes that want to know.
    var looksForShine = false

    /// The stage's stand-in for objects without a material, and how many objects there are.
    var finish: (palette: StageFinish, count: Int)?

    /// A pass without a shadow texture draws depth or IDs and reads only base color.
    init(encoder: any MTLRenderCommandEncoder, maps: SurfaceMaps, cache: GPUResourceCache,
         shadow: (texture: any MTLTexture, sampler: any MTLSamplerState)? = nil) {
        self.encoder = encoder
        self.maps = maps
        self.cache = cache
        baseColorOnly = shadow == nil
        roles = shadow == nil ? [.base] : MapRole.allCases
        var empty = SIMD2<UInt32>.zero
        if let coordinates = maps.coordinates {
            encoder.setVertexBuffer(coordinates, offset: 0, index: 6)
        } else {
            encoder.setVertexBytes(&empty, length: 8, index: 6)
        }
        if let tiles = maps.tileTable {
            encoder.setFragmentBuffer(tiles, offset: 0, index: 6)
        } else {
            encoder.setFragmentBytes(&empty, length: 8, index: 6)
        }
        for role in roles { encoder.setFragmentTexture(maps.texture(role), index: role.textureSlot) }
        if let shadow {
            encoder.setFragmentTexture(shadow.texture, index: ShaderTextureIndex.shadowMap)
            encoder.setFragmentSamplerState(shadow.sampler, index: ShaderTextureIndex.shadowMap)
        }
    }

    func surface(_ instance: RenderInstance, slot: UInt32, hash: String) -> SurfaceBinding {
        let slot = Int(slot)
        let id = slot < instance.materialSlots.count ? instance.materialSlots[slot] : nil
        // A painted shape has colors of its own, so the stage does not pick one for it.
        if let finish, maps.pointColors[hash] == nil, StageFinish.isUnpicked(id.flatMap { maps.materials[$0] }) {
            return maps.surface(finish.palette.material(for: instance.objectID, among: finish.count), hash: hash, cache: cache)
        }
        return maps.surface(id, hash: hash, cache: cache)
    }

    /// Neighbors that look alike without the stage may have different finishes on it.
    func isFinished(_ instance: RenderInstance) -> Bool {
        finish != nil && (instance.materialSlots.isEmpty || instance.materialSlots.contains {
            StageFinish.isUnpicked($0.flatMap { maps.materials[$0] })
        })
    }

    func bind(_ surface: SurfaceBinding) {
        guard surface !== current else { return }
        let ordinary = surface.layout.drawn.z == 0 ? pipelines : varied ?? pipelines
        let isShiny = looksForShine ? surface.isShiny : false
        if isShiny == true { foundShine = true } else if isShiny == nil { awaitsShine = true }
        let hasColors = surface.layout.pointColor.x != .max || surface.layout.pointColor.z != 0
        let mirror = mirrors?.resolve(isShiny: isShiny, hasColors: hasColors)
        if let pipelines = mirror ?? (hasColors ? painted ?? ordinary : ordinary) {
            // Shadows also drop fully transparent parts of blended surfaces.
            let tested = surface.isCutout || (baseColorOnly && surface.isBlend)
            let wanted = tested ? pipelines.tested : surface.isPlain ? pipelines.plain : pipelines.opaque
            if wanted !== bound {
                encoder.setRenderPipelineState(wanted)
                bound = wanted
            }
        }
        var layout = surface.layout
        encoder.setVertexBytes(&layout, length: MemoryLayout<SurfaceMapUniforms>.stride, index: 7)
        encoder.setFragmentBytes(&layout, length: MemoryLayout<SurfaceMapUniforms>.stride, index: 7)
        for role in roles where current?.samplers[role.rawValue] !== surface.samplers[role.rawValue] {
            encoder.setFragmentSamplerState(surface.samplers[role.rawValue], index: role.samplerSlot)
        }
        var uniforms = baseColorOnly ? surface.baseColorUniforms : surface.uniforms
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<MaterialUniforms>.stride, index: ShaderBufferIndex.materialUniforms)
        current = surface
    }
}
