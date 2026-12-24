import CryptoKit
import Foundation
import PolyGeometry
import simd

/// Worn edges and crevice dirt on one object. The object's slots hold generated materials with
/// ordinary image maps. This record keeps the settings and the untouched originals, so the result
/// can always be made again from the start or taken off.
public struct SurfaceWear: Codable, Hashable, Sendable {
    /// One mask and what it shows.
    public struct Layer: Codable, Hashable, Sendable {
        /// Opacity from 0 to 1.
        public var amount: Double
        /// Reach in meters, measured in the object's own space before its scale.
        public var width: Double
        /// 0 is an even band, 1 leaves scattered chips or blotches.
        public var breakup: Double
        /// Linear RGB.
        public var color: SIMD3<Double>

        public init(amount: Double, width: Double, breakup: Double, color: SIMD3<Double>) {
            self.amount = amount
            self.width = width
            self.breakup = breakup
            self.color = color
        }

        fileprivate var isValid: Bool {
            func unit(_ v: Double) -> Bool { v.isFinite && (0...1).contains(v) }
            return unit(amount) && unit(breakup) && width.isFinite && SurfaceWear.widths.contains(width)
                && unit(color.x) && unit(color.y) && unit(color.z)
        }
    }

    public struct Recipe: Codable, Hashable, Sendable {
        public var edges: Layer?
        public var dirt: Layer?
        /// Age and weather from 0 to 1. Nil is none. Each has the one setting and follows the object's shape:
        /// dust settles where it can fall, drips run down from ledges, prints have the size of a finger,
        /// and water pools on top before it covers everything rain can reach.
        public var dust: Double?
        public var drips: Double?
        public var fingerprints: Double?
        public var wetness: Double?
        public var wornRoughness: Double
        public var wornMetalness: Double
        public var seed: UInt32
        /// Width and height of each generated image.
        public var resolution: Int

        public init(edges: Layer? = nil, dirt: Layer? = nil, dust: Double? = nil, drips: Double? = nil, fingerprints: Double? = nil,
                    wetness: Double? = nil, wornRoughness: Double = 0.5, wornMetalness: Double = 0,
                    seed: UInt32 = 1, resolution: Int = 1024) {
            self.edges = edges
            self.dirt = dirt
            self.dust = dust
            self.drips = drips
            self.fingerprints = fingerprints
            self.wetness = wetness
            self.wornRoughness = wornRoughness
            self.wornMetalness = wornMetalness
            self.seed = seed
            self.resolution = resolution
        }

        /// True when dust, drips, fingerprints or wetness is set.
        public var weathers: Bool { dust != nil || drips != nil || fingerprints != nil || wetness != nil }
        public var isEmpty: Bool { edges == nil && dirt == nil && ![dust, drips, fingerprints, wetness].contains { ($0 ?? 0) > 0 } }

        public func validate() throws {
            guard !isEmpty else {
                throw PolyCoreError.invalidOperation("Turn on worn edges, dirt, dust, drips, fingerprints or wetness.")
            }
            guard [dust, drips, fingerprints, wetness].allSatisfy({ $0.map((0...1).contains) ?? true }) else {
                throw PolyCoreError.invalidOperation("Dust, drips, fingerprints and wetness go from 0 to 1.")
            }
            guard edges?.isValid != false, dirt?.isValid != false,
                  wornRoughness.isFinite, (0...1).contains(wornRoughness),
                  wornMetalness.isFinite, (0...1).contains(wornMetalness) else {
                throw PolyCoreError.invalidOperation("Wear needs amounts, breakup, colors, roughness and metalness from 0 to 1, and widths from 0.01 mm to 1 km.")
            }
            guard SurfaceWear.resolutions.contains(resolution) else {
                throw PolyCoreError.invalidOperation("Choose an image size of 256, 512, 1024, 2048 or 4096.")
            }
        }
    }

    public struct Slot: Codable, Hashable, Sendable {
        public var index: Int
        /// Nil is the plain default surface of an empty slot.
        public var original: MaterialID?
        /// Nil once the artist put another material on the slot. That one is then the original.
        public var worn: MaterialID?
        /// Images made for `worn`.
        public var images: [ImageID]

        public init(index: Int, original: MaterialID?, worn: MaterialID?, images: [ImageID] = []) {
            self.index = index
            self.original = original
            self.worn = worn
            self.images = images
        }
    }

    public var recipe: Recipe
    public var slots: [Slot]
    /// How many slots the object had before.
    public var slotCount: Int
    /// The UV map the images were made for.
    public var uvLayerID: UInt32
    /// Identifies the shape, UVs and originals the images were made from.
    public var source: String

    public static let widths = 1e-5...1e3
    public static let resolutions = [256, 512, 1024, 2048, 4096]
    public static let maximumSlots = 32

    public init(recipe: Recipe, slots: [Slot], slotCount: Int, uvLayerID: UInt32, source: String) {
        self.recipe = recipe
        self.slots = slots
        self.slotCount = slotCount
        self.uvLayerID = uvLayerID
        self.source = source
    }

    /// False when every slot was given another material since.
    public var isShown: Bool { slots.contains { $0.worn != nil } }
}

// MARK: - Presets

public enum SurfaceWearPreset: String, CaseIterable, Sendable {
    case paintedMetal, bareMetal, wood, stone, plastic

    public var displayName: String {
        switch self {
        case .paintedMetal: "Painted Metal"
        case .bareMetal: "Bare Metal"
        case .wood: "Wood"
        case .stone: "Stone"
        case .plastic: "Plastic"
        }
    }

    /// Widths follow the object, so one preset suits a bolt and a building. `size` is its longest side.
    public func recipe(size: Double, seed: UInt32 = 1, resolution: Int = 1024) -> SurfaceWear.Recipe {
        let size = size.isFinite && size > 0 ? size : 1
        func layer(_ amount: Double, _ width: Double, _ breakup: Double, _ color: SIMD3<Double>) -> SurfaceWear.Layer {
            // Two digits read better in a field than an exact fraction.
            let raw = min(max(width * size, SurfaceWear.widths.lowerBound), SurfaceWear.widths.upperBound)
            let unit = pow(10, floor(log10(raw)) - 1)
            return .init(amount: amount, width: min(max((raw / unit).rounded() * unit, SurfaceWear.widths.lowerBound), SurfaceWear.widths.upperBound),
                         breakup: breakup, color: color)
        }
        switch self {
        case .paintedMetal:
            return .init(edges: layer(1, 0.02, 0.6, [0.56, 0.55, 0.53]), dirt: layer(0.85, 0.09, 0.5, [0.045, 0.03, 0.018]),
                         wornRoughness: 0.38, wornMetalness: 1, seed: seed, resolution: resolution)
        case .bareMetal:
            return .init(edges: layer(0.8, 0.018, 0.35, [0.78, 0.77, 0.75]), dirt: layer(0.85, 0.08, 0.45, [0.018, 0.015, 0.012]),
                         wornRoughness: 0.2, wornMetalness: 1, seed: seed, resolution: resolution)
        case .wood:
            return .init(edges: layer(0.85, 0.022, 0.65, [0.5, 0.34, 0.19]), dirt: layer(0.85, 0.09, 0.5, [0.035, 0.022, 0.012]),
                         wornRoughness: 0.85, wornMetalness: 0, seed: seed, resolution: resolution)
        case .stone:
            return .init(edges: layer(0.75, 0.03, 0.7, [0.5, 0.48, 0.44]), dirt: layer(0.85, 0.13, 0.6, [0.045, 0.042, 0.028]),
                         wornRoughness: 0.9, wornMetalness: 0, seed: seed, resolution: resolution)
        case .plastic:
            return .init(edges: layer(0.5, 0.012, 0.5, [0.62, 0.62, 0.6]), dirt: layer(0.45, 0.07, 0.5, [0.05, 0.042, 0.032]),
                         wornRoughness: 0.7, wornMetalness: 0, seed: seed, resolution: resolution)
        }
    }
}

// MARK: - Document

public extension SceneObject {
    /// Materials this object needs, including originals that wear only covers.
    var referencedMaterialIDs: Set<MaterialID> {
        guard let data = kind.meshData else { return [] }
        return Set(data.materialSlots.compactMap { $0 }).union(surfaceWear?.slots.compactMap(\.original) ?? [])
    }
}

extension SceneObject {
    func validateSurfaceWear(in snapshot: DocumentSnapshot) throws {
        guard let wear = surfaceWear else { return }
        func fail(_ reason: String) -> PolyCoreError { .invalidOperation("The wear on ‘\(name)’ \(reason)") }
        guard let slots = kind.meshData?.materialSlots else { throw fail("needs a mesh.") }
        try wear.recipe.validate()
        guard (1...SurfaceWear.maximumSlots).contains(wear.slots.count), Set(wear.slots.map(\.index)).count == wear.slots.count,
              (0...MeshObjectData.maxMaterialSlots).contains(wear.slotCount), wear.source.utf8.count <= 128,
              wear.slots.allSatisfy({ slots.indices.contains($0.index) && $0.images.count <= 4 }) else {
            throw fail("has invalid slots.")
        }
        for slot in wear.slots {
            if let id = slot.original, snapshot.materials[id] == nil { throw fail("lost its original material.") }
            if let id = slot.worn, slots[slot.index] != id || id == slot.original || snapshot.materials[id] == nil {
                throw fail("does not match its material slots.")
            }
        }
    }
}

public extension DocumentSnapshot {
    /// True when any object carries wear.
    @discardableResult
    func validateSurfaceWear() throws -> Bool {
        var found = false
        for object in objects.values where object.surfaceWear != nil {
            try object.validateSurfaceWear(in: self)
            found = true
        }
        return found
    }

    /// What a slot looks like without wear, also when the wear belongs to another object.
    func unwornMaterialID(objectID: ObjectID, slot index: Int) -> MaterialID? {
        guard let object = objects[objectID], let slots = object.kind.meshData?.materialSlots,
              slots.indices.contains(index), let current = slots[index] else { return nil }
        if let own = object.surfaceWear?.slots.first(where: { $0.worn == current }) { return own.original }
        for id in objectOrder {
            if let other = objects[id]?.surfaceWear?.slots.first(where: { $0.worn == current }) { return other.original }
        }
        return current
    }
}

extension DocumentSnapshot {
    /// Slots change through many commands. Whatever the artist put over a worn material becomes the new original.
    /// Returns whether any wear is left to check.
    mutating func reconcileSurfaceWear() -> Bool {
        var found = false
        for (id, object) in objects {
            guard var wear = object.surfaceWear else { continue }
            let slots = object.kind.meshData?.materialSlots ?? []
            wear.slots.removeAll { !slots.indices.contains($0.index) }
            for i in wear.slots.indices where wear.slots[i].worn == nil || slots[wear.slots[i].index] != wear.slots[i].worn {
                wear.slots[i] = .init(index: wear.slots[i].index, original: slots[wear.slots[i].index], worn: nil)
            }
            let kept = wear.slots.isEmpty ? nil : wear
            if kept != object.surfaceWear { objects[id]?.surfaceWear = kept }
            found = found || kept != nil
        }
        return found
    }

    mutating func replaceSurfaceWear(on id: ObjectID, with wear: SurfaceWear?, materials added: [MaterialResource],
                                     images made: [ImageResource]) throws {
        guard var object = objects[id] else { throw PolyCoreError.objectNotFound(id) }
        guard case .mesh(var data) = object.kind else {
            throw PolyCoreError.invalidOperation("Wear and dirt need a mesh object.")
        }
        let old = object.surfaceWear
        guard wear != nil || (added.isEmpty && made.isEmpty) else {
            throw PolyCoreError.invalidOperation("Removing wear takes no new materials.")
        }
        if let wear {
            try wear.recipe.validate()
            guard Set(added.map(\.id)) == Set(wear.slots.compactMap(\.worn)), added.count == wear.slots.count,
                  Set(made.map(\.id)) == Set(wear.slots.flatMap(\.images)) else {
                throw PolyCoreError.invalidOperation("Each worn slot needs its own material and images.")
            }
            for image in made {
                guard images[image.id] == nil else { throw PolyCoreError.duplicateIdentifier("Image \(image.id.uuidString)") }
                images[image.id] = image
            }
            for slot in wear.slots {
                guard let worn = slot.worn else { continue }
                // An identity may be kept only by its sole user.
                guard materials[worn] == nil || (old?.slots.contains { $0.worn == worn } == true && objectsUsingMaterial(worn) == [id]) else {
                    throw PolyCoreError.duplicateIdentifier("Material \(worn.uuidString)")
                }
                try data.extendMaterialSlots(toInclude: slot.index)
                data.materialSlots[slot.index] = worn
            }
            for material in added { materials[material.id] = material }
        } else {
            guard let old else { throw PolyCoreError.invalidOperation("‘\(object.name)’ has no wear to remove.") }
            for slot in old.slots where slot.worn != nil && data.materialSlots.indices.contains(slot.index) && data.materialSlots[slot.index] == slot.worn {
                data.materialSlots[slot.index] = slot.original
            }
            while data.materialSlots.count > old.slotCount, data.materialSlots.last == .some(nil) { data.materialSlots.removeLast() }
        }
        object.kind = .mesh(data)
        object.surfaceWear = wear
        objects[id] = object
        // Generated resources go with the last object that shows them.
        guard let old else { return }
        let used = referencedMaterials()
        for case let worn? in old.slots.map(\.worn) where !used.contains(worn) {
            let animated = propertyAnimation.map { a in
                a.curves.contains { $0.target.owner == worn.rawValue } || a.drivers.contains { $0.target.owner == worn.rawValue }
            } ?? false
            if !animated && !shaderAOVs.contains(where: { $0.materialID == worn }) { materials[worn] = nil }
        }
        let usedImages = referencedImages()
        for image in old.slots.flatMap(\.images) where !usedImages.contains(image) { images[image] = nil }
    }
}

public extension SurfaceWear {
    /// The original with its color, roughness and metalness replaced by the generated maps. Everything
    /// else, such as bumps, glow and coat, is untouched.
    static func wornMaterial(from original: MaterialResource, id: MaterialID, name: String, baseColor: ImageID,
                             metallicRoughness: ImageID, uvLayerID: UInt32?) -> MaterialResource {
        var material = original.copy(id: id, name: name)
        material.shaderGraph = nil
        material.baseColorFactor = .one
        material.metallicFactor = 1
        material.roughnessFactor = 1
        material.baseColorTexture = TextureBinding(imageID: baseColor, wrapS: .clampToEdge, wrapT: .clampToEdge, uvLayerID: uvLayerID)
        material.metallicRoughnessTexture = TextureBinding(imageID: metallicRoughness, wrapS: .clampToEdge, wrapT: .clampToEdge, uvLayerID: uvLayerID)
        return material
    }

    /// The original with wear laid over it, for materials with a real size. Their pattern and its detail stay as they are.
    static func coveredMaterial(from original: MaterialResource, id: MaterialID, name: String, tint: ImageID, film: ImageID,
                                uvLayerID: UInt32?) -> MaterialResource {
        var material = original.copy(id: id, name: name)
        material.realSize?.covered = true
        material.emissiveTexture = TextureBinding(imageID: tint, wrapS: .clampToEdge, wrapT: .clampToEdge, uvLayerID: uvLayerID)
        material.occlusionTexture = TextureBinding(imageID: film, wrapS: .clampToEdge, wrapT: .clampToEdge, uvLayerID: uvLayerID)
        return material
    }

    /// Changes when the shape, its UV maps or an original material changes. Names and identities do not count,
    /// so a copy or a library import of the same object stays up to date.
    static func source(mesh: MeshHandle, layers: Set<UInt32>, originals: [(slot: Int, material: MaterialResource?)],
                       images: [ImageID: ImageResource]) throws -> String {
        var hasher = SHA256()
        for layer in layers.sorted() {
            hasher.update(data: Data("uv \(layer) \(try mesh.settingRenderUVLayer(layer).wearFingerprint())".utf8))
        }
        for (slot, material) in originals.sorted(by: { $0.slot < $1.slot }) {
            hasher.update(data: Data("slot \(slot)".utf8))
            guard let material else { continue }
            var text = String(decoding: try LibraryCoding.data(material.copy(id: MaterialID(bytes16: [UInt8](repeating: 0, count: 16)), name: "")), as: UTF8.self)
            for id in material.referencedImageIDs {
                text = text.replacingOccurrences(of: id.uuidString, with: images[id]?.sha256 ?? "missing")
            }
            hasher.update(data: Data(text.utf8))
        }
        return hasher.finalize().hexText
    }
}

// MARK: - Kernel

extension MeshHandle {
    func wearFingerprint() throws -> String {
        var hash: (UInt64, UInt64) = (0, 0)
        let status = withUnsafeMutablePointer(to: &hash) {
            $0.withMemoryRebound(to: UInt64.self, capacity: 2) { pg_wear_fingerprint(rawRef, $0) }
        }
        guard status == PG_OK else { throw makeGeometryError(status, diagnostics: [], fallback: "The surface could not be read.") }
        return "\(hash.0) \(hash.1)"
    }
}

/// Reads wear and dirt masks of one mesh in bands of rows. Masks use the mesh's render UV map.
public final class SurfaceWearSampler: @unchecked Sendable {
    public struct Settings: Sendable {
        public var edgeWidth = 0.0, edgeBreakup = 0.0, dirtWidth = 0.0, dirtBreakup = 0.0
        public var seed: UInt32 = 1
        public var dirtSamples: UInt32 = 64
        public var dust = 0.0, drips = 0.0, fingerprints = 0.0, wetness = 0.0
        /// Where the sky is, how large the object is, and how wide a fingertip is, all in object space.
        public var up = SIMD3(0.0, 1, 0), size = 1.0, fingertip = 0.017
        public init() {}
    }

    private let session: PGWearSessionRef

    public init(mesh: MeshHandle, settings: Settings = .init()) throws {
        var raw = PGWearSettings(edgeWidth: settings.edgeWidth, edgeBreakup: settings.edgeBreakup, dirtWidth: settings.dirtWidth,
                                 dirtBreakup: settings.dirtBreakup, seed: settings.seed, dirtSamples: settings.dirtSamples,
                                 dust: settings.dust, drips: settings.drips, prints: settings.fingerprints, wetness: settings.wetness,
                                 up: PGVec3d(x: settings.up.x, y: settings.up.y, z: settings.up.z), size: settings.size, fingertip: settings.fingertip)
        var made: PGWearSessionRef?
        let status = withExtendedLifetime(mesh) { pg_wear_begin(mesh.rawRef, &raw, &made) }
        guard status == PG_OK, let made else {
            throw makeGeometryError(status, diagnostics: [], fallback: "The surface could not be read.")
        }
        session = made
    }

    deinit { pg_wear_end(session) }

    /// Nil counts every slot.
    public func layout(slot: Int? = nil) -> PGWearLayout {
        var layout = PGWearLayout()
        _ = pg_wear_layout(session, slot.map(UInt32.init) ?? .max, &layout)
        return layout
    }

    /// Fills `texels`, which holds `size` times the number of rows. Returns covered and overlapping texels.
    public func read(slot: Int?, size: Int, rows: Range<Int>, masks: Bool = true,
                     into texels: UnsafeMutableBufferPointer<PGWearTexel>) throws -> (covered: Int, overlapping: Int) {
        guard (1...8192).contains(size), rows.lowerBound >= 0, rows.upperBound <= size, !rows.isEmpty, texels.count >= size * rows.count else {
            throw PolyCoreError.invalidOperation("The texel buffer is too small.")
        }
        var coverage = PGBakeCoverage()
        let status = pg_wear_rows(session, slot.map(UInt32.init) ?? .max, UInt32(size), UInt32(size), UInt32(rows.lowerBound),
                                  UInt32(rows.count), masks, texels.baseAddress, &coverage)
        guard status == PG_OK else { throw makeGeometryError(status, diagnostics: [], fallback: "The masks could not be made.") }
        return (Int(coverage.coveredPixels), Int(coverage.overlappingPixels))
    }

    /// Extends covered RGBA8 pixels past island borders, so that filtering never reaches the background.
    public static func dilate(_ pixels: inout [UInt8], covered: [UInt8], size: Int, steps: Int) {
        guard pixels.count == size * size * 4, covered.count == size * size else { return }
        var covered = covered
        pixels.withUnsafeMutableBufferPointer { p in
            covered.withUnsafeMutableBufferPointer { c in
                pg_dilate_islands(p.baseAddress, c.baseAddress, UInt32(size), UInt32(size), UInt32(max(0, steps)))
            }
        }
    }
}
