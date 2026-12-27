import Foundation
import Metal
import os
import simd
import PolyCore
import PolyEvaluation
import PolyGeometry

/// Shared shader ABI for raster, picking, shadow and path tracing. Each map
/// stores the per-vertex UV offset, the first tile index, the tile count and
/// the single-image slice. A sentinel offset uses the native render UV.
/// Without tiles, the second number says how the image goes on past its edges. See `edges(_:)`.
/// closure.w is zero, or one more than the index of a real size record in the tile table.
struct SurfaceMapUniforms: Sendable {
    static let empty = SIMD4<UInt32>(.max, 0, 0, .max)
    var base = empty
    var normal = empty
    var combined = empty
    var emission = empty
    var occlusion = empty
    /// Baked light never has tiles. Its y holds the bits of what white in the image stands for.
    var light = empty
    /// Anisotropy, volume density, hair roughness, and the real size record.
    var closure = SIMD4<Float>.zero
    /// xyz diffusion lengths in meters. w is 1 + normal detail, negative for an ORM red mask.
    var skin = SIMD4<Float>.zero
    /// x: where the corner colors start. y: the bits of the tint depth of a clear material, or zero.
    /// z: one more than where baked light on the corners starts, or zero. w: where the roundness of flat facets starts. See `DrawnFacets`.
    var pointColor = empty
    /// x: zero, or one more than the index of an anime record in the tile table. y: where the painted line weights start.
    /// z: how copies differ, see `CopyLooks.settings`, or zero. w: free.
    /// `pointColor` has no free part left: x corner colors, y tint depth, z baked light, w roundness of flat facets. Palettes keep
    /// their rows in the tile table and take no part of either. Write down here what a new effect takes.
    /// z: zero, or one more than where the hard edges of each corner start. w: the bits of how wide they look rounded.
    var drawn = SIMD4<UInt32>(0, .max, 0, 0)

    static func depth(_ material: MaterialResource) -> UInt32 { Float(max(material.tintDepth, 0)).bitPattern }

    /// The path tracer reads all images through one repeating sampler and follows these settings by itself.
    /// Two bits for each direction (0 repeats, 1 holds the edge, 2 mirrors), then one for sharp pixels.
    static func edges(_ binding: TextureBinding) -> UInt32 {
        func code(_ wrap: SamplerWrap) -> UInt32 {
            switch wrap {
            case .repeat: 0
            case .clampToEdge: 1
            case .mirroredRepeat: 2
            }
        }
        return code(binding.wrapS) | code(binding.wrapT) << 2 | (binding.magFilter == .nearest ? 16 : 0)
    }
}

enum MapRole: Int, CaseIterable {
    case base, normal, combined, emission, occlusion, light

    var srgb: Bool { self == .base || self == .emission || self == .light }

    func binding(_ material: MaterialResource) -> TextureBinding? {
        switch self {
        case .base: material.baseColorTexture
        case .normal: material.normalTexture
        case .combined: material.metallicRoughnessTexture
        case .emission: material.emissiveTexture
        case .occlusion: material.occlusionTexture
        case .light: material.bakedLight?.texture
        }
    }
}

struct SurfaceKey: Hashable {
    let hash: String
    let material: MaterialID
}

private struct CoordinateKey: Hashable {
    let hash: String
    let layer: UInt32
}

/// Transient UV projection. The source graph, image store and explicit export bake
/// are untouched. One renderer keeps up to 32 tiles and four MiB of RGBA data.
final class LiveMaterialMaps: Sendable {
    private struct Key: Hashable {
        let program: MaterialProgram
        let hashes: [String]
    }

    struct Pair: Sendable {
        let base: ImageResource
        let combined: ImageResource

        func bind(to material: inout MaterialResource) {
            material.baseColorTexture = TextureBinding(imageID: base.id)
            material.metallicRoughnessTexture = TextureBinding(imageID: combined.id)
            material.baseColorFactor = .one
            material.metallicFactor = 1
            material.roughnessFactor = 1
        }
    }

    private let entries = OSAllocatedUnfairLock(initialState: [(Key, Pair)]())

    func removeAll() { entries.withLock { $0.removeAll() } }

    func project(_ material: MaterialResource, ir: MaterialIR, images: [ImageID: ImageResource],
                 transient: inout [ImageID: ImageResource], warning: (String) -> Void) throws -> MaterialResource {
        var projection = ir.resolvedMaterial(from: material)
        do {
            if let maps = try resolve(material, ir: ir, images: images) {
                maps.bind(to: &projection)
                transient[maps.base.id] = maps.base
                transient[maps.combined.id] = maps.combined
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            warning("\(material.name) shows one color. \(error.localizedDescription)")
        }
        return projection
    }

    func resolve(_ material: MaterialResource, ir: MaterialIR, images: [ImageID: ImageResource]) throws -> Pair? {
        guard ir.previewsUV, let program = material.shaderGraph?.program else { return nil }

        var hashes: [String] = []
        for binding in program.textures {
            guard let image = images[binding.imageID], !image.isMissingOrCorrupt,
                  !image.encodedBytes.isEmpty else {
                throw PolyCoreError.invalidOperation("Relink the shader images to see the pattern.")
            }
            hashes.append(image.sha256)
        }
        let key = Key(program: program, hashes: hashes)
        if let hit = entries.withLock({ $0.first { $0.0 == key }?.1 }) { return hit }

        // Bound evaluation even for deeply nested groups. Do not hold the lock
        // while decoding images or interpreting the graph.
        let (side, maps) = try ShaderGraphCompiler.previewMaterial(material, images: images)
        let pair = Pair(base: ImageResource(name: "Live color", format: .png, width: side,
                                           height: side, encodedBytes: maps.baseColorPNG),
                        combined: ImageResource(name: "Live finish", format: .png, width: side,
                                               height: side, encodedBytes: maps.metallicRoughnessPNG))
        return entries.withLock { cache in
            if let hit = cache.first(where: { $0.0 == key }) { return hit.1 }
            var pixels = side * side + cache.reduce(0) { $0 + $1.1.base.width * $1.1.base.height }
            while cache.count >= 32 || pixels > 32 * 128 * 128 {
                let removed = cache.removeFirst().1.base
                pixels -= removed.width * removed.height
            }
            cache.append((key, pair))
            return pair
        }
    }
}

/// Each mesh/layer is uploaded once even when multiple materials choose the
/// same UV set. All placements use the prototype's corner data.
final class SurfaceMaps: @unchecked Sendable {
    let sceneIdentity: UUID
    let materials: [MaterialID: MaterialResource]
    let layouts: [SurfaceKey: SurfaceMapUniforms]
    let coordinates: (any MTLBuffer)?
    let tileTable: (any MTLBuffer)?
    let textures: [any MTLTexture]
    let warnings: [String]
    let hasBlend: Bool
    private let shine: [MaterialID: [ShineMap]]
    let hasClear: Bool
    /// Whether some material is drawn with ink lines.
    let hasInk: Bool
    /// Whether some material gives each copy a look of its own.
    let hasVariedCopies: Bool
    /// Whether some hard edges catch light as if they were rounded.
    let hasSoftEdges: Bool
    /// Marked edges that get an ink line: corners, two for each edge, and which of them belong to a material on a mesh.
    let markedEdges: (any MTLBuffer)?
    let marks: [SurfaceKey: Range<Int>]
    let supportsStudioLighting: Bool
    /// Where the corner colors of each mesh start. See `PointColors`.
    let pointColors: [String: UInt32]
    /// The same for baked light on the corners.
    let pointLights: [String: UInt32]

    private let paintPipeline: (any MTLComputePipelineState)?
    private let paintViews: [MapRole: any MTLTexture]
    private let paintSlices: [ImageID: [(MapRole, Int)]]

    init(packet: RenderPacket, cache: GPUResourceCache, painting: Set<ImageID> = [],
         commandBuffer: (any MTLCommandBuffer)? = nil) throws {
        sceneIdentity = packet.sceneIdentity
        var transient: [ImageID: ImageResource] = [:]
        var resolved = packet.materials
        var warnings = Set(packet.diagnostics.filter { $0.code.hasPrefix("MATERIAL_") }.map(\.message))
        var used: [SurfaceKey: EvaluatedRenderMesh] = [:]
        var slotsOf: [SurfaceKey: Set<UInt32>] = [:]
        func include(_ instance: RenderInstance) {
            guard let mesh = packet.meshes[instance.contentKey] else { return }
            for (slot, id) in instance.materialSlots.enumerated() {
                guard let id else { continue }
                let key = SurfaceKey(hash: mesh.renderCacheKey, material: id)
                used[key] = mesh
                if resolved[id]?.anime != nil { slotsOf[key, default: []].insert(UInt32(slot)) }
            }
        }
        for host in packet.instances { include(host) }
        for batch in packet.instanceBatches { include(batch.prototype) }
        var images = Array(repeating: [ImageResource](), count: MapRole.allCases.count)
        var slices = Array(repeating: [String: UInt32](), count: MapRole.allCases.count)
        var records: [MaterialID: SurfaceMapUniforms] = [:]
        var tiles: [SIMD2<UInt32>] = []
        var blend = false, clear = false
        var shine: [MaterialID: [ShineMap]] = [:]
        var sized = false
        var studio = true
        for id in Set(used.keys.map(\.material)).sorted() {
            guard var mat = resolved[id] else { continue }
            if mat.shaderGraph?.formatVersion == 2 {
                let ir = try MaterialIR.compile(material: mat)
                mat = try cache.liveMaterials.project(mat, ir: ir, images: packet.images,
                    transient: &transient) { warnings.insert($0) }
                resolved[id] = mat
                for message in ir.approximations { warnings.insert("\(mat.name): \(message)") }
            }
            if case .blend = mat.alphaMode { blend = true }
            if SurfaceBinding.isClear(mat) { clear = true }
            if mat.alphaMode != .opaque || mat.normalTexture != nil || mat.surfacePattern.shaderCode != 0 || mat.anime != nil || mat.softEdges > 0 {
                studio = false
            }
            func map(_ role: MapRole) throws -> SIMD4<UInt32> {
                guard let binding = role.binding(mat) else { return SurfaceMapUniforms.empty }
                func slice(_ imageID: ImageID, tile: Int) throws -> UInt32 {
                    guard let image = transient[imageID] ?? packet.images[imageID], !image.isMissingOrCorrupt, !image.encodedBytes.isEmpty else {
                        warnings.insert("\(mat.name) is missing image data for tile \(tile).")
                        return .max
                    }
                    let index = role.rawValue
                    // A blank UDIM set often starts with identical bytes. A
                    // stroke must be able to change just one of those tiles.
                    let key = painting.contains(imageID) ? imageID.uuidString : image.sha256
                    if let previous = slices[index][key] { return previous }
                    guard images[index].count < 2048 else {
                        throw PolyMetalError.unsupportedFeature("A texture role exceeds the 2048-slice Metal array limit.")
                    }
                    let next = UInt32(images[index].count)
                    images[index].append(image)
                    slices[index][key] = next
                    return next
                }
                if var table = binding.udimTiles {
                    table[1001] = binding.imageID
                    let offset = UInt32(tiles.count)
                    for number in table.keys.sorted() {
                        guard (1001...2000).contains(number), let image = table[number] else {
                            throw PolyMetalError.unsupportedFeature("UDIM \(number) lies outside the 10 × 100 tile grid.")
                        }
                        tiles.append(SIMD2(UInt32(number), try slice(image, tile: number)))
                    }
                    return SIMD4(.max, offset, UInt32(table.count), .max)
                }
                return SIMD4(.max, SurfaceMapUniforms.edges(binding), 0, try slice(binding.imageID, tile: 1001))
            }
            var layout = SurfaceMapUniforms()
            layout.base = try map(.base)
            layout.normal = try map(.normal)
            layout.combined = try map(.combined)
            layout.emission = try map(.emission)
            layout.occlusion = try map(.occlusion)
            layout.light = try map(.light)
            layout.light.y = Float(mat.bakedLight?.strength ?? 0).bitPattern
            layout.closure = SIMD4(Float(mat.anisotropy), Float(mat.volumeDensity), Float(mat.hairRoughness), 0)
            if let skin = mat.skinProfile, mat.subsurfaceFactor > 0, mat.transmissionFactor == 0,
               mat.alphaMode == .opaque, mat.anime == nil {
                layout.skin = SIMD4(SIMD3<Float>(skin.radiusMM) * 0.001, Float(1 + skin.detail) * (skin.mask ? -1 : 1))
            }
            layout.pointColor.y = SurfaceMapUniforms.depth(mat)
            layout.drawn.z = CopyLooks.settings(mat)
            if mat.copyVariety?.shift == true, !mat.canShiftCopies {
                warnings.insert("\(mat.name) shows the same part of its pictures on every copy. Holes, glass, UDIM tiles and pictures that do not repeat stay where they are.")
            }
            records[id] = layout
            if let rough = mat.metallicRoughnessTexture {
                shine[id] = Set(rough.udimTiles?.values.map { $0 } ?? []).union([rough.imageID]).compactMap { transient[$0] ?? packet.images[$0] }.map(ShineMap.init)
            }
        }

        var packed: [SIMD2<Float>] = []
        var offsets = [CoordinateKey: UInt32]()
        var layouts: [SurfaceKey: SurfaceMapUniforms] = [:]
        for (key, mesh) in used {
            guard let mat = resolved[key.material], var layout = records[key.material] else { continue }
            func offset(_ binding: TextureBinding?) throws -> UInt32 {
                guard let layer = binding?.uvLayerID, layer != mesh.meshHandle.renderUVLayerID else { return .max }
                let stream = CoordinateKey(hash: key.hash, layer: layer)
                if let index = offsets[stream] { return index }
                guard let values = mesh.meshHandle.uvCoordinates(layerID: layer),
                      values.count == mesh.displayMesh.vertexCount else {
                    warnings.insert("\(mat.name) references missing UV layer \(layer).")
                    return UInt32.max - 1
                }
                guard values.count <= Int(UInt32.max) - 2 - packed.count,
                      packed.count + values.count <= cache.device.maxBufferLength / MemoryLayout<SIMD2<Float>>.stride else {
                    throw PolyMetalError.unsupportedFeature("UV layers exceed the device buffer limit.")
                }
                let start = UInt32(packed.count)
                offsets[stream] = start
                packed.append(contentsOf: values)
                return start
            }
            layout.base.x = try offset(mat.baseColorTexture)
            layout.normal.x = try offset(mat.normalTexture)
            layout.combined.x = try offset(mat.metallicRoughnessTexture)
            layout.emission.x = try offset(mat.emissiveTexture)
            layout.occlusion.x = try offset(mat.occlusionTexture)
            layout.light.x = try offset(mat.bakedLight?.texture)
            if var look = mat.anime {
                // Not on cloth that moves, or its edge would come and go.
                if look.rim > 0, mesh.rest == nil, Self.isFlat(mesh.displayMesh.vertices) { look.rim = 0 }
                layout.drawn.x = UInt32(tiles.count + 1)
                let part = Self.extent(of: mat.id, on: mesh, slots: slotsOf[key] ?? [], when: look.calm > 0)
                tiles += look.record(center: (part.min + part.max) / 2, half: (part.max - part.min) / 2,
                                     material: withUnsafeBytes(of: mat.id.rawValue.uuid) { $0.loadUnaligned(as: UInt32.self) })
            }
            if let size = mat.realSize {
                let maps = [mat.baseColorTexture, mat.metallicRoughnessTexture, mat.normalTexture].compactMap { $0 }
                if mat.alphaMode != .opaque || maps.isEmpty || maps.contains(where: { $0.udimTiles != nil }) {
                    warnings.insert("\(mat.name) follows its UV map. Real size needs an opaque material with ordinary pictures.")
                } else {
                    sized = true
                    layout.closure.w = Float(tiles.count + 1)
                    let packedAO = mat.occlusionTexture != nil && mat.occlusionTexture == mat.metallicRoughnessTexture
                    tiles += size.record(extent: mesh.localBounds.max - mesh.localBounds.min, packedOcclusion: packedAO)
                }
            }
            layouts[key] = layout
        }
        var pointColors = [String: UInt32](), pointLights = [String: UInt32](), seen = Set<String>()
        func pack(_ stream: [SIMD2<Float>]) throws -> UInt32 {
            guard stream.count <= Int(UInt32.max) - 2 - packed.count,
                  packed.count + stream.count <= cache.device.maxBufferLength / MemoryLayout<SIMD2<Float>>.stride else {
                throw PolyMetalError.unsupportedFeature("Point colors exceed the device buffer limit.")
            }
            defer { packed.append(contentsOf: stream) }
            return UInt32(packed.count)
        }
        for mesh in packet.meshes.values where mesh.meshHandle.hasCustomLayers && seen.insert(mesh.renderCacheKey).inserted {
            if let stream = PointColors.stream(mesh) { pointColors[mesh.renderCacheKey] = try pack(stream) }
            if let stream = PointColors.light(mesh) { pointLights[mesh.renderCacheKey] = try pack(stream) }
        }
        for key in layouts.keys {
            layouts[key]?.pointColor.x = pointColors[key.hash] ?? .max
            layouts[key]?.pointColor.z = pointLights[key.hash].map { $0 + 1 } ?? 0
        }
        // How round facets are, for the bright edge of drawn materials.
        var facets = [String: UInt32]()
        for (key, mesh) in used where facets[key.hash] == nil && (resolved[key.material]?.anime?.rim ?? 0) > 0 {
            if let stream = cache.drawnFacets(mesh) { facets[key.hash] = try pack(stream) }
        }
        for key in layouts.keys { layouts[key]?.pointColor.w = facets[key.hash] ?? .max }
        // Painted line weights, one entry for each corner.
        var pens = [String: UInt32](), marks: [SurfaceKey: Range<Int>] = [:], marked = [UInt32]()
        for (key, mesh) in used {
            guard let look = resolved[key.material]?.anime, look.line > 0 else { continue }
            if pens[key.hash] == nil, let stream = PointColors.pens(mesh), packed.count + stream.count < Int(UInt32.max) - 2 {
                pens[key.hash] = UInt32(packed.count)
                packed.append(contentsOf: stream)
            }
            let edges = Self.marked(on: mesh.meshHandle, slots: slotsOf[key] ?? [], seams: look.seamLines, sharp: look.sharpLines)
            if !edges.isEmpty {
                marks[key] = marked.count..<marked.count + edges.count
                marked += edges
            }
        }
        for key in layouts.keys { layouts[key]?.drawn.y = pens[key.hash] ?? .max }
        var softStarts = [String: UInt32](), softMeshes = Set<String>()
        for (key, mesh) in used {
            guard let width = resolved[key.material]?.softEdges, width > 0 else { continue }
            if softMeshes.insert(key.hash).inserted, let edges = cache.hardEdges(mesh) {
                let first = tiles.count
                // The first record must fit the exact whole numbers of a Float.
                if first + edges.edges.count * 5 < 1 << 24, packed.count + edges.near.count < Int(UInt32.max) - 2 {
                    softStarts[key.hash] = UInt32(packed.count) + 1
                    packed += edges.near.map { SIMD2(Float(first + $0.lowerBound * 5), Float($0.count)) }
                    tiles += Self.records(edges)
                }
            }
            // drawn.z belongs to copy variation. Keep the per-material width and
            // the per-mesh span together behind a one-based header in drawn.w.
            if let start = softStarts[key.hash], packed.count < Int(UInt32.max) - 1 {
                layouts[key]?.drawn.w = UInt32(packed.count) + 1
                packed.append(SIMD2(Float(bitPattern: start - 1), Float(width)))
            }
        }
        hasSoftEdges = !softStarts.isEmpty
        self.marks = marks
        markedEdges = try cache.makeMapBuffer(marked, label: "MacPoly.MarkedEdges")
        self.pointColors = pointColors
        self.pointLights = pointLights
        self.layouts = layouts
        self.materials = resolved
        self.warnings = warnings.sorted()
        hasBlend = blend
        self.shine = shine
        hasClear = clear
        hasInk = layouts.values.contains { $0.drawn.x > 0 }
        hasVariedCopies = layouts.values.contains { $0.drawn.z != 0 }
        supportsStudioLighting = studio
        coordinates = try cache.makeMapBuffer(packed, label: "MacPoly.CornerUV")
        tileTable = try cache.makeMapBuffer(tiles, label: "MacPoly.UDIM")
        var writable: [ImageID: [(MapRole, Int)]] = [:]
        var views: [MapRole: any MTLTexture] = [:]
        textures = try MapRole.allCases.map { role in
            let list = images[role.rawValue]
            guard let commandBuffer, list.contains(where: { painting.contains($0.id) }) else {
                return try cache.mapArray(list, srgb: role.srgb, smaller: sized && role != .emission && role != .occlusion)
            }
            // Copy the already resident, content-deduplicated atlas once on
            // the GPU. Never write into a cached texture or an undo source.
            var indices = [String: Int]()
            var unique: [ImageResource] = []
            for image in list where indices[image.sha256] == nil {
                indices[image.sha256] = unique.count
                unique.append(image)
            }
            let source = try cache.mapArray(unique, srgb: role.srgb)
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: source.pixelFormat,
                width: source.width, height: source.height, mipmapped: false)
            descriptor.textureType = .type2DArray
            descriptor.arrayLength = list.count
            // Only mixed-size paint atlases need a writable linear view. The
            // shader copies the exact RGBA bytes, including sRGB color values.
            let expand = cache.device.supportsFamily(.apple4) && list.contains {
                painting.contains($0.id) && ($0.width != source.width || $0.height != source.height)
            }
            descriptor.usage = expand ? [.shaderRead, .shaderWrite, .pixelFormatView] : .shaderRead
            descriptor.storageMode = .private
            guard let scratch = cache.makeResidentTexture(descriptor),
                  let blit = commandBuffer.makeBlitCommandEncoder() else {
                throw PolyMetalError.commandExecutionFailed("Unable to allocate the paint preview.")
            }
            defer { blit.endEncoding() }
            scratch.label = "MacPoly.PaintPreview"
            if expand { views[role] = scratch.makeTextureView(pixelFormat: .rgba8Unorm) }
            for (slice, image) in list.enumerated() {
                if painting.contains(image.id) { writable[image.id, default: []].append((role, slice)) }
                blit.copy(from: source, sourceSlice: indices[image.sha256]!, sourceLevel: 0,
                          sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: source.width, height: source.height, depth: 1),
                          to: scratch, destinationSlice: slice, destinationLevel: 0, destinationOrigin: MTLOrigin())
            }
            return scratch
        }
        paintSlices = writable
        paintViews = views
        paintPipeline = views.isEmpty ? nil : try? SharedShaders.paint(device: cache.device)
    }

    /// Ordered on the same Metal queue as previous and subsequent viewport
    /// draws, so an in-flight frame never races a CPU texture replacement.
    func updatePaint(_ regions: [PaintPreviewRegion], cache: GPUResourceCache,
                     commandBuffer: any MTLCommandBuffer) throws {
        guard !regions.isEmpty else { return }
        var copying: (any MTLBlitCommandEncoder)?
        var scaling: (any MTLComputeCommandEncoder)?
        defer { copying?.endEncoding(); scaling?.endEncoding() }
        for region in regions {
            for (role, slice) in paintSlices[region.imageID] ?? [] {
                let target = texture(role)
                if let paintPipeline, let view = paintViews[role], region.dimensions != SIMD2(target.width, target.height) {
                    copying?.endEncoding()
                    copying = nil
                    if scaling == nil {
                        scaling = commandBuffer.makeComputeCommandEncoder()
                        scaling?.setComputePipelineState(paintPipeline)
                    }
                    if let scaling {
                        guard let source = try cache.makeMapBuffer(region.bytes, label: "MacPoly.PaintPatch") else {
                            throw PolyMetalError.commandExecutionFailed("Unable to stage paint pixels.")
                        }
                        let rect = region.atlasRect(target)
                        var patch = SIMD4(UInt32(region.x), UInt32(region.y), UInt32(region.width), UInt32(slice))
                        var area = SIMD4(UInt32(rect.x), UInt32(rect.y), UInt32(region.dimensions.x), UInt32(region.dimensions.y))
                        scaling.setBuffer(source, offset: 0, index: 0)
                        scaling.setBytes(&patch, length: MemoryLayout.size(ofValue: patch), index: 1)
                        scaling.setBytes(&area, length: MemoryLayout.size(ofValue: area), index: 2)
                        scaling.setTexture(view, index: 0)
                        scaling.dispatchThreads(MTLSize(width: rect.width, height: rect.height, depth: 1),
                                                threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
                        cache.recordPaintUpload(bytes: region.bytes.count)
                        continue
                    }
                }
                // A direct blit for 1:1 updates. Retain CPU scaling when the
                // shader or a writable view is unavailable.
                scaling?.endEncoding()
                scaling = nil
                if copying == nil { copying = commandBuffer.makeBlitCommandEncoder() }
                guard let blit = copying else {
                    throw PolyMetalError.commandExecutionFailed("Unable to upload the paint preview.")
                }
                let update = region.scaled(to: target)
                guard let buffer = try cache.makeMapBuffer(update.bytes, label: "MacPoly.PaintPatch") else {
                    throw PolyMetalError.commandExecutionFailed("Unable to stage paint pixels.")
                }
                blit.copy(from: buffer, sourceOffset: 0, sourceBytesPerRow: update.width * 4,
                          sourceBytesPerImage: update.bytes.count,
                          sourceSize: MTLSize(width: update.width, height: update.height, depth: 1),
                          to: target, destinationSlice: slice, destinationLevel: 0,
                          destinationOrigin: MTLOrigin(x: update.x, y: update.y, z: 0))
                cache.recordPaintUpload(bytes: update.bytes.count)
            }
        }
    }

    /// Pairs of corners along the marked edges of a material, for drawing them as lines.
    private static func marked(on mesh: MeshHandle, slots: Set<UInt32>, seams: Bool, sharp: Bool) -> [UInt32] {
        let mask = (seams ? UInt32(PG_EDGE_SEAM.rawValue) : 0) | (sharp ? UInt32(PG_EDGE_SHARP.rawValue) : 0)
        guard mask != 0 else { return [] }
        var wanted = Set(mesh.edges.lazy.filter { $0.flags & mask != 0 }.map(\.id))
        guard !wanted.isEmpty else { return [] }
        let corners = mesh.corners
        var pairs = [UInt32]()
        for face in mesh.faces where slots.contains(face.materialSlot) {
            for k in 0..<face.cornerCount where wanted.remove(corners[Int(face.cornerStart + k)].edgeID) != nil {
                pairs += [face.cornerStart + k, face.cornerStart + (k + 1) % face.cornerCount]
            }
        }
        return pairs
    }

    /// The part of a mesh that has one material. A calm face is shaded around the middle of it, not of the whole body.
    private static func extent(of material: MaterialID, on mesh: EvaluatedRenderMesh, slots: Set<UInt32>, when needed: Bool)
        -> (min: SIMD3<Double>, max: SIMD3<Double>) {
        var low = SIMD3<Float>(repeating: .infinity), high = -low
        if needed {
            let vertices = mesh.displayMesh.vertices, indices = mesh.displayMesh.indices
            for part in mesh.displayMesh.submeshes where slots.contains(part.materialSlot) {
                for index in indices[Int(part.indexOffset)..<Int(part.indexOffset + part.indexCount)] {
                    let p = vertices[Int(index)].position, at = SIMD3(p.x, p.y, p.z)
                    (low, high) = (simd_min(low, at), simd_max(high, at))
                }
            }
        }
        return low.x <= high.x ? (SIMD3<Double>(low), SIMD3<Double>(high)) : (mesh.localBounds.min, mesh.localBounds.max)
    }

    /// Five entries for each edge: both ends, the direction of the neighbor at both ends, and how far the face reaches.
    private static func records(_ soft: HardEdges) -> [SIMD2<UInt32>] {
        func fold(_ n: SIMD3<Float>) -> UInt32 {
            let p = n / max(abs(n.x) + abs(n.y) + abs(n.z), 1e-9)
            let q = p.z >= 0 ? SIMD2(p.x, p.y) : SIMD2((1 - abs(p.y)) * (p.x >= 0 ? 1 : -1), (1 - abs(p.x)) * (p.y >= 0 ? 1 : -1))
            func half(_ v: Float) -> UInt32 { UInt32(UInt16(bitPattern: Int16((min(max(v, -1), 1) * 32767).rounded()))) }
            return half(q.x) | half(q.y) << 16
        }
        var records = [SIMD2<UInt32>]()
        records.reserveCapacity(soft.edges.count * 5)
        for e in soft.edges {
            records.append(SIMD2(e.from.x.bitPattern, e.from.y.bitPattern))
            records.append(SIMD2(e.from.z.bitPattern, e.to.x.bitPattern))
            records.append(SIMD2(e.to.y.bitPattern, e.to.z.bitPattern))
            records.append(SIMD2(fold(e.first), fold(e.last)))
            records.append(SIMD2(e.reach.bitPattern, 0))
        }
        return records
    }

    /// Whether every corner looks the same way within 12 degrees, as on a floor of worn tiles. Such a thing has no form for a bright edge
    /// to follow. Anything round is found out after a few corners.
    static func isFlat(_ vertices: UnsafeBufferPointer<PGDisplayVertex>) -> Bool {
        guard let first = vertices.first?.normal else { return true }
        let way = simd_normalize(SIMD3(first.x, first.y, first.z))
        return vertices.allSatisfy { simd_dot(way, SIMD3($0.normal.x, $0.normal.y, $0.normal.z)) > 0.978 }
    }

    func texture(_ role: MapRole) -> any MTLTexture { textures[role.rawValue] }

    /// For surfaces without a material of the scene, which can still have point colors.
    func plainLayout(hash: String) -> SurfaceMapUniforms {
        var layout = SurfaceMapUniforms()
        layout.pointColor.x = pointColors[hash] ?? .max
        layout.pointColor.z = pointLights[hash].map { $0 + 1 } ?? 0
        return layout
    }

    private let surfaces = OSAllocatedUnfairLock<[SurfaceKey: SurfaceBinding]>(initialState: [:])

    /// Shader inputs for a material that is not part of the scene.
    func surface(_ finish: MaterialResource, hash: String, cache: GPUResourceCache) -> SurfaceBinding {
        let key = SurfaceKey(hash: hash, material: finish.id)
        if let known = surfaces.withLock({ $0[key] }) { return known }
        var layout = plainLayout(hash: hash)
        layout.pointColor.y = SurfaceMapUniforms.depth(finish)
        let made = SurfaceBinding(material: finish, layout: layout, cache: cache)
        surfaces.withLock { $0[key] = made }
        return made
    }

    /// Shader inputs for a material slot. Empty slots and missing materials use the default material.
    func surface(_ id: MaterialID?, hash: String, cache: GPUResourceCache) -> SurfaceBinding {
        let key = SurfaceKey(hash: hash, material: id ?? SurfaceBinding.defaultMaterial.id)
        if let known = surfaces.withLock({ $0[key] }) { return known }
        let material = materials[key.material] ?? SurfaceBinding.defaultMaterial
        let layout = layouts[SurfaceKey(hash: hash, material: material.id)] ?? plainLayout(hash: hash)
        let made = SurfaceBinding(material: material, layout: layout, cache: cache, shineMaps: shine[material.id] ?? [])
        surfaces.withLock { $0[key] = made }
        return made
    }
}

extension PaintPreviewRegion {
    /// Metal arrays share the largest image dimensions across all materials.
    func atlasRect(_ texture: any MTLTexture) -> (x: Int, y: Int, width: Int, height: Int) {
        let w = texture.width, h = texture.height
        func ceilDiv(_ a: Int, _ b: Int) -> Int { (a + b - 1) / b }
        let x0 = ceilDiv(x*w, dimensions.x), x1 = ceilDiv((x+width)*w, dimensions.x)
        let y0 = ceilDiv(y*h, dimensions.y), y1 = ceilDiv((y+height)*h, dimensions.y)
        return (x0, y0, x1-x0, y1-y0)
    }

    /// Nearest-neighbor preview for smaller images in mixed-size arrays.
    func scaled(to texture: any MTLTexture) -> (x: Int, y: Int, width: Int, height: Int, bytes: [UInt8]) {
        let w = texture.width, h = texture.height
        if dimensions == SIMD2(w, h) { return (x, y, width, height, bytes) }
        let (x0, y0, dx, dy) = atlasRect(texture)
        let x1 = x0 + dx, y1 = y0 + dy
        var pixels: [UInt8] = []
        pixels.reserveCapacity((x1-x0) * (y1-y0) * 4)
        for j in y0..<y1 {
            let row = (j * dimensions.y / h - y) * width
            for i in x0..<x1 {
                let offset = (row + i * dimensions.x / w - x) * 4
                pixels.append(contentsOf: bytes[offset..<(offset + 4)])
            }
        }
        return (x0, y0, x1-x0, y1-y0, pixels)
    }
}
