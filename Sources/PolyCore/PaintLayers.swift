import CryptoKit
import Foundation
import PolyGeometry
import zlib

/// What a layer can change. Each plane holds four bytes per texel.
public enum PaintPlane: Int, CaseIterable, Codable, Hashable, Sendable {
    /// sRGB color and coverage.
    case color
    /// Roughness, its coverage, metalness and its coverage.
    case finish
    /// A 16-bit height, low byte first, and coverage. One half is level.
    case height
    /// How much of the layer shows, in the first byte. Places without a block show it fully.
    case mask

    var kernel: PGPaintPlane { PGPaintPlane(UInt32(rawValue)) }
    public static let painted: [PaintPlane] = [.color, .finish, .height]
}

public enum PaintBlend: String, CaseIterable, Codable, Hashable, Sendable {
    case normal, multiply, screen, overlay, add, subtract, color

    public var displayName: String { rawValue.capitalized }
    var kernel: PGPaintBlend { PGPaintBlend(UInt32(Self.allCases.firstIndex(of: self)!)) }
}

/// One square of texels in one tile.
public struct PaintPlace: Hashable, Comparable, Sendable {
    public var tile: Int
    public var x, y: Int
    public init(tile: Int, x: Int, y: Int) { self.tile = tile; self.x = x; self.y = y }
    init(_ block: PGPaintBlock) { self.init(tile: Int(block.tile), x: Int(block.x), y: Int(block.y)) }
    public static func < (a: Self, b: Self) -> Bool { (a.tile, a.y, a.x) < (b.tile, b.y, b.x) }
}

/// Texels of one block, unpacked.
final class PaintPixels: @unchecked Sendable {
    let bytes = UnsafeMutablePointer<UInt8>.allocate(capacity: PaintBlock.bytes)
    init() {}
    deinit { bytes.deallocate() }
    static func filled(_ value: UInt32) -> PaintPixels {
        let made = PaintPixels()
        UnsafeMutableRawPointer(made.bytes).bindMemory(to: UInt32.self, capacity: PaintBlock.texels)
            .initialize(repeating: value, count: PaintBlock.texels)
        return made
    }
    func copy() -> PaintPixels {
        let made = PaintPixels()
        made.bytes.initialize(from: bytes, count: PaintBlock.bytes)
        return made
    }
}

/// 128 by 128 texels that never change. Edits replace blocks, so an old document shares every block that stayed the same.
public final class PaintBlock: Hashable, @unchecked Sendable {
    public static let side = Int(PG_PAINT_BLOCK)
    static let texels = side * side
    static let bytes = texels * 4

    /// Set when all texels are equal. Nothing else is stored then.
    let uniform: UInt32?
    let packed: Data
    private let digest: SHA256Digest

    /// Unpacked blocks of all documents share one budget.
    nonisolated(unsafe) private static let unpacked: NSCache<PaintBlock, PaintPixels> = {
        let cache = NSCache<PaintBlock, PaintPixels>()
        cache.totalCostLimit = 192 << 20
        return cache
    }()

    init(uniform value: UInt32) {
        uniform = value
        packed = Data()
        digest = withUnsafeBytes(of: value.littleEndian) { SHA256.hash(data: $0) }
    }

    init(_ pixels: PaintPixels) {
        let raw = UnsafeRawBufferPointer(start: pixels.bytes, count: Self.bytes)
        if memcmp(raw.baseAddress!, raw.baseAddress! + 4, Self.bytes - 4) == 0 {
            let value = raw.loadUnaligned(as: UInt32.self)
            uniform = value
            packed = Data()
            digest = withUnsafeBytes(of: value.littleEndian) { SHA256.hash(data: $0) }
            return
        }
        uniform = nil
        digest = SHA256.hash(data: raw)
        var size = compressBound(uLong(Self.bytes))
        var out = Data(count: Int(size))
        let status = out.withUnsafeMutableBytes {
            compress2($0.bindMemory(to: UInt8.self).baseAddress!, &size, pixels.bytes, uLong(Self.bytes), Z_BEST_SPEED)
        }
        precondition(status == Z_OK, "The buffer has the size that zlib asks for.")
        packed = Data(out.prefix(Int(size)))
        Self.unpacked.setObject(pixels, forKey: self, cost: Self.bytes)
    }

    /// Reads stored data. Nil when it is damaged.
    init?(packed data: Data) {
        let pixels = PaintPixels()
        guard Self.unpack(data, into: pixels) else { return nil }
        uniform = nil
        packed = data
        digest = SHA256.hash(data: UnsafeRawBufferPointer(start: pixels.bytes, count: Self.bytes))
    }

    private static func unpack(_ data: Data, into pixels: PaintPixels) -> Bool {
        var size = uLong(bytes)
        let status = data.withUnsafeBytes {
            uncompress(pixels.bytes, &size, $0.bindMemory(to: UInt8.self).baseAddress, uLong(data.count))
        }
        return status == Z_OK && size == bytes
    }

    /// Shared pixels. Callers must not write to them.
    var pixels: PaintPixels {
        if let ready = Self.unpacked.object(forKey: self) { return ready }
        let made: PaintPixels
        if let uniform {
            made = .filled(uniform)
        } else {
            made = PaintPixels()
            let whole = Self.unpack(packed, into: made)
            precondition(whole, "Blocks are checked when they are made.")
        }
        Self.unpacked.setObject(made, forKey: self, cost: Self.bytes)
        return made
    }

    public var storedBytes: Int { 96 + packed.count }
    var digestBytes: Data { Data(digest) }
    public static func == (a: PaintBlock, b: PaintBlock) -> Bool { a === b || (a.digest == b.digest && (a.uniform == nil) == (b.uniform == nil)) }
    public func hash(into hasher: inout Hasher) { hasher.combine(digest) }
}

extension PaintPlane {
    /// The value of a texel that nobody painted.
    var empty: UInt32 { self == .mask ? .max : 0 }

    /// Nil when the block shows nothing, so that it takes no space.
    func block(_ pixels: PaintPixels) -> PaintBlock? {
        let made = PaintBlock(pixels)
        if let value = made.uniform {
            let bytes = withUnsafeBytes(of: value) { [UInt8]($0) }
            switch self {
            case .color: if bytes[3] == 0 { return nil }
            case .finish: if bytes[1] == 0 && bytes[3] == 0 { return nil }
            case .height: if bytes[2] == 0 { return nil }
            case .mask: if bytes[0] == 255 { return nil }
            }
        }
        return made
    }
}

public struct PaintLayer: Hashable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var isVisible: Bool
    /// 0 to 1.
    public var opacity: Double
    public var blend: PaintBlend
    /// False keeps a painted mask but shows the whole layer.
    public var hasMask: Bool
    public internal(set) var planes: [PaintPlane: [PaintPlace: PaintBlock]]

    public init(id: UUID = UUID(), name: String, isVisible: Bool = true, opacity: Double = 1, blend: PaintBlend = .normal, hasMask: Bool = false) {
        self.id = id
        self.name = name
        self.isVisible = isVisible
        self.opacity = opacity
        self.blend = blend
        self.hasMask = hasMask
        planes = [:]
    }

    public func holds(_ plane: PaintPlane) -> Bool { planes[plane]?.isEmpty == false }
    public var isEmpty: Bool { !PaintPlane.painted.contains(where: holds) }
    public var storedBytes: Int { planes.values.reduce(0) { $1.values.reduce($0) { $0 + $1.storedBytes } } }

    func copy(name: String) -> PaintLayer {
        var made = PaintLayer(name: name, isVisible: isVisible, opacity: opacity, blend: blend, hasMask: hasMask)
        made.planes = planes
        return made
    }
}

/// The parts of a material that painting replaces.
public struct PaintedFields: Codable, Hashable, Sendable {
    public var baseColorFactor: SIMD4<Double>
    public var metallicFactor: Double
    public var roughnessFactor: Double
    public var normalScale: Double
    public var baseColorTexture: TextureBinding?
    public var metallicRoughnessTexture: TextureBinding?
    public var normalTexture: TextureBinding?
    public var shaderGraph: ShaderNodeGraph?

    public init(_ material: MaterialResource) {
        baseColorFactor = material.baseColorFactor
        metallicFactor = material.metallicFactor
        roughnessFactor = material.roughnessFactor
        normalScale = material.normalScale
        baseColorTexture = material.baseColorTexture
        metallicRoughnessTexture = material.metallicRoughnessTexture
        normalTexture = material.normalTexture
        shaderGraph = material.shaderGraph
    }

    func put(back material: inout MaterialResource) {
        material.baseColorFactor = baseColorFactor
        material.metallicFactor = metallicFactor
        material.roughnessFactor = roughnessFactor
        material.normalScale = normalScale
        material.baseColorTexture = baseColorTexture
        material.metallicRoughnessTexture = metallicRoughnessTexture
        material.normalTexture = normalTexture
        material.shaderGraph = shaderGraph
    }

    public var bindings: [TextureBinding] { [baseColorTexture, metallicRoughnessTexture, normalTexture].compactMap { $0 } }
    var imageIDs: Set<ImageID> {
        var graphed: Set<ImageID> = []
        if let shaderGraph {
            var probe = MaterialResource(name: "")
            probe.shaderGraph = shaderGraph
            graphed = Set(probe.referencedImageIDs)
        }
        return graphed.union(bindings.flatMap { [$0.imageID] + ($0.udimTiles.map { Array($0.values) } ?? []) })
    }
}

/// What nodes can decide besides color and finish. One value holds for the whole surface.
public struct PaintedLook: Codable, Hashable, Sendable {
    var emissiveFactor: SIMD3<Double>
    var transmissionFactor, ior, anisotropy, volumeDensity, hairRoughness, subsurfaceFactor: Double

    public init(_ m: MaterialResource) {
        emissiveFactor = m.emissiveFactor
        (transmissionFactor, ior, anisotropy) = (m.transmissionFactor, m.ior, m.anisotropy)
        (volumeDensity, hairRoughness, subsurfaceFactor) = (m.volumeDensity, m.hairRoughness, m.subsurfaceFactor)
    }
    func put(on m: inout MaterialResource) {
        m.emissiveFactor = emissiveFactor
        (m.transmissionFactor, m.ior, m.anisotropy) = (transmissionFactor, ior, anisotropy)
        (m.volumeDensity, m.hairRoughness, m.subsurfaceFactor) = (volumeDensity, hairRoughness, subsurfaceFactor)
    }
}

/// Which map a painted plane ends up in.
public enum PaintMap: String, CaseIterable, Codable, Hashable, Sendable {
    case color, finish, normal
    public var plane: PaintPlane { switch self { case .color: .color; case .finish: .finish; case .normal: .height } }
    public init?(_ plane: PaintPlane) {
        switch plane { case .color: self = .color; case .finish: self = .finish; case .height: self = .normal; case .mask: return nil }
    }
    var displayName: String { switch self { case .color: "color"; case .finish: "roughness and metalness"; case .normal: "bumps" } }
}

/// Paint layers over the maps of one material. The material holds the flattened result as ordinary textures.
public struct PaintStack: Hashable, Sendable {
    /// Texels of each tile.
    public internal(set) var width, height: Int
    /// Nil follows the render UV map of the mesh.
    public internal(set) var uvLayerID: UInt32?
    /// UDIM numbers. An ordinary material has 1001 alone.
    public internal(set) var tiles: [Int]
    public internal(set) var isTiled: Bool
    /// What was there before, put back when the layers go.
    public internal(set) var original: PaintedFields
    /// Maps below the first layer: the original ones, or images made from a material that computes its look.
    public internal(set) var base: [PaintMap: [Int: ImageID]]
    /// True when `base` holds images made for this stack.
    public internal(set) var isBaseMade: Bool
    /// Look before and after nodes became images. Nil for a material without nodes.
    public internal(set) var originalLook, madeLook: PaintedLook?
    /// Set when the original bumps cannot carry painted height.
    public internal(set) var heightProblem: String?
    /// How far full height rises, as a share of the width of the map.
    public var bump: Double
    /// The flattened maps. A map without paint is missing here and the original one stays.
    public internal(set) var maps: [PaintMap: [Int: ImageID]]
    /// Bottom first.
    public internal(set) var layers: [PaintLayer]

    public static let sizes = [256, 512, 1024, 2048, 4096]
    public static let maximumLayers = 64
    public static let maximumTexels = 8 * 4096 * 4096
    /// Decoded size of all images that one project can hold.
    public static let maximumDocumentBytes = 1 << 30
    public static let bumps = 0.0...0.2
    public static let defaultBump = 0.01

    public var texels: Int { width * height * tiles.count }
    public var columns: Int { (width + PaintBlock.side - 1) / PaintBlock.side }
    public var rows: Int { (height + PaintBlock.side - 1) / PaintBlock.side }
    public var storedBytes: Int { layers.reduce(0) { $0 + $1.storedBytes } }
    public var generatedImageIDs: Set<ImageID> { Set(maps.values.flatMap(\.values)) }
    /// Every image the stack needs to stay editable.
    public var imageIDs: Set<ImageID> { generatedImageIDs.union(base.values.flatMap(\.values)).union(original.imageIDs) }

    /// True when only layers and their maps differ, so that prepared surfaces and base pixels still fit.
    public func hasSameBase(as other: PaintStack) -> Bool {
        width == other.width && height == other.height && uvLayerID == other.uvLayerID && tiles == other.tiles && isTiled == other.isTiled
            && isBaseMade == other.isBaseMade && base == other.base && original == other.original
    }
    /// True when painting these values needs a map that does not exist yet.
    public func needsMaps(for values: PaintValues) -> Bool {
        values.planes.contains { plane in PaintMap(plane).map { maps[$0] == nil && ($0 != .normal || heightProblem == nil) } ?? false }
    }
    public func index(of layer: UUID) -> Int? { layers.firstIndex { $0.id == layer } }
    var places: [PaintPlace] {
        tiles.flatMap { tile in (0..<rows).flatMap { y in (0..<columns).map { PaintPlace(tile: tile, x: $0, y: y) } } }
    }

    func validate() throws {
        func fail(_ reason: String) -> PolyCoreError { .invalidOperation("The paint layers \(reason)") }
        guard (16...4096).contains(width), (16...4096).contains(height), !tiles.isEmpty, Set(tiles).count == tiles.count,
              tiles.allSatisfy({ (1001...2000).contains($0) }), isTiled || tiles == [1001], texels <= Self.maximumTexels else {
            throw fail("need maps of 16 to 4096 pixels, and no more than eight 4K tiles.")
        }
        guard layers.count <= Self.maximumLayers else { throw fail("are limited to \(Self.maximumLayers).") }
        guard Set(layers.map(\.id)).count == layers.count else { throw fail("have duplicate identities.") }
        guard bump.isFinite, Self.bumps.contains(bump) else { throw fail("need a bump height from 0 to 0.2.") }
        let known = Set(tiles)
        for ids in maps.values where Set(ids.keys) != known { throw fail("miss a flattened tile.") }
        for layer in layers {
            guard !layer.name.isEmpty, layer.name.utf8.count <= 256, layer.opacity.isFinite, (0...1).contains(layer.opacity) else {
                throw fail("need a name and an opacity from 0 to 1.")
            }
            for (plane, blocks) in layer.planes {
                guard blocks.keys.allSatisfy({ known.contains($0.tile) && (0..<columns).contains($0.x) && (0..<rows).contains($0.y) }) else {
                    throw fail("have paint outside their maps.")
                }
                if let map = PaintMap(plane), !blocks.isEmpty, maps[map] == nil { throw fail("miss their flattened \(map.displayName).") }
            }
        }
        if maps[.normal] != nil, let heightProblem { throw PolyCoreError.invalidOperation(heightProblem) }
    }

    private func binding(_ map: PaintMap, like old: TextureBinding?) -> TextureBinding? {
        guard let ids = maps[map], let first = ids[1001] ?? ids.min(by: { $0.key < $1.key })?.value else { return nil }
        var made = old ?? TextureBinding(imageID: first)
        made.imageID = first
        made.uvLayerID = uvLayerID
        made.udimTiles = isTiled ? ids.filter { $0.key != 1001 } : nil
        return made
    }

    /// Puts new maps on the material and original values back where a map went. Everything else keeps the artist's changes.
    func painted(_ material: MaterialResource, before: PaintStack?) -> MaterialResource {
        var made = material
        if before == nil, isBaseMade {
            made.shaderGraph = nil
            madeLook?.put(on: &made)
        }
        func isNew(_ map: PaintMap) -> Bool { before?.maps[map] == nil }
        if let color = binding(.color, like: original.baseColorTexture) {
            made.baseColorTexture = color
            // Images made for the base hold the opacity too.
            if isNew(.color) { made.baseColorFactor = SIMD4(1, 1, 1, isBaseMade ? 1 : original.baseColorFactor.w) }
        } else if !isNew(.color) {
            made.baseColorTexture = original.baseColorTexture
            made.baseColorFactor = original.baseColorFactor
        }
        if let finish = binding(.finish, like: original.metallicRoughnessTexture) {
            made.metallicRoughnessTexture = finish
            if isNew(.finish) { made.roughnessFactor = 1; made.metallicFactor = 1 }
        } else if !isNew(.finish) {
            made.metallicRoughnessTexture = original.metallicRoughnessTexture
            made.roughnessFactor = original.roughnessFactor
            made.metallicFactor = original.metallicFactor
        }
        if let normal = binding(.normal, like: original.normalTexture) {
            made.normalTexture = normal
            if isNew(.normal) { made.normalScale = 1 }
        } else if !isNew(.normal) {
            made.normalTexture = original.normalTexture
            made.normalScale = original.normalScale
        }
        return made
    }

    /// True while the material still shows the maps of these layers.
    func isShown(by material: MaterialResource) -> Bool {
        material.baseColorTexture == (binding(.color, like: original.baseColorTexture) ?? original.baseColorTexture)
            && material.metallicRoughnessTexture == (binding(.finish, like: original.metallicRoughnessTexture) ?? original.metallicRoughnessTexture)
            && material.normalTexture == (binding(.normal, like: original.normalTexture) ?? original.normalTexture)
            && material.shaderGraph == (isBaseMade ? nil : original.shaderGraph)
    }

    /// Identifies the content for change checks and saved files.
    func digest(into hasher: inout SHA256) {
        hasher.update(data: (try? PaintStackHeader(self).encoded()) ?? Data())
        for layer in layers {
            for plane in PaintPlane.allCases {
                for (place, block) in (layer.planes[plane] ?? [:]).sorted(by: { $0.key < $1.key }) {
                    hasher.update(data: Data("\(plane.rawValue) \(place.tile) \(place.x) \(place.y)".utf8))
                    hasher.update(data: block.digestBytes)
                }
            }
        }
    }
}

extension PaintStack {
    var contentHash: String {
        var hasher = SHA256()
        digest(into: &hasher)
        return LibraryCoding.digest(Data(hasher.finalize()))
    }

    /// The same layers with the identities of a library import.
    func remapped(by namespace: LibraryNamespace) throws -> PaintStack {
        var made = try namespace.remap(PaintStackHeader(self)).stack()
        for i in layers.indices { made.layers[i].planes = layers[i].planes }
        return made
    }
}

// MARK: - File

/// Everything except the blocks.
struct PaintStackHeader: Codable {
    struct Layer: Codable {
        var id: UUID
        var name: String
        var isVisible: Bool
        var opacity: Double
        var blend: PaintBlend
        var hasMask: Bool
        /// Blocks of each plane, in the order of the planes.
        var blocks: [Int]
    }
    var width, height: Int
    var uvLayerID: UInt32?
    var tiles: [Int]
    var isTiled: Bool
    var original: PaintedFields
    var base, maps: [String: [String: ImageID]]
    var isBaseMade: Bool
    var originalLook, madeLook: PaintedLook?
    var heightProblem: String?
    var bump: Double
    var layers: [Layer]

    init(_ s: PaintStack) {
        func names(_ m: [PaintMap: [Int: ImageID]]) -> [String: [String: ImageID]] {
            Dictionary(uniqueKeysWithValues: m.map { ($0.key.rawValue, Dictionary(uniqueKeysWithValues: $0.value.map { (String($0.key), $0.value) })) })
        }
        width = s.width; height = s.height; uvLayerID = s.uvLayerID; tiles = s.tiles; isTiled = s.isTiled
        original = s.original; base = names(s.base); maps = names(s.maps); isBaseMade = s.isBaseMade
        originalLook = s.originalLook; madeLook = s.madeLook; heightProblem = s.heightProblem; bump = s.bump
        layers = s.layers.map { l in
            Layer(id: l.id, name: l.name, isVisible: l.isVisible, opacity: l.opacity, blend: l.blend, hasMask: l.hasMask,
                  blocks: PaintPlane.allCases.map { l.planes[$0]?.count ?? 0 })
        }
    }

    func encoded() throws -> Data { try LibraryCoding.data(self) }

    func stack() throws -> PaintStack {
        func ids(_ m: [String: [String: ImageID]]) throws -> [PaintMap: [Int: ImageID]] {
            var made: [PaintMap: [Int: ImageID]] = [:]
            for (name, tiles) in m {
                guard let map = PaintMap(rawValue: name) else { throw PaintStack.damaged }
                for (tile, id) in tiles {
                    guard let number = Int(tile) else { throw PaintStack.damaged }
                    made[map, default: [:]][number] = id
                }
            }
            return made
        }
        return PaintStack(width: width, height: height, uvLayerID: uvLayerID, tiles: tiles, isTiled: isTiled, original: original,
                          base: try ids(base), isBaseMade: isBaseMade, originalLook: originalLook, madeLook: madeLook, heightProblem: heightProblem, bump: bump, maps: try ids(maps),
                          layers: layers.map { PaintLayer(id: $0.id, name: $0.name, isVisible: $0.isVisible, opacity: $0.opacity,
                                                          blend: $0.blend, hasMask: $0.hasMask) })
    }
}

public extension PaintStack {
    static let damaged = PolyCoreError.invalidOperation("The paint layers in this file are damaged.")
    private static let magic = Data("MPPAINT1".utf8)
    static let maximumFileBytes = 1 << 30

    /// A header, then the blocks of each layer and plane in a fixed order.
    func encoded() throws -> Data {
        let header = try PaintStackHeader(self).encoded()
        var data = Self.magic
        data.reserveCapacity(header.count + storedBytes + 64)
        func put(_ n: Int) { withUnsafeBytes(of: UInt32(n).littleEndian) { data.append(contentsOf: $0) } }
        put(header.count)
        data.append(header)
        for layer in layers {
            for plane in PaintPlane.allCases {
                for (place, block) in (layer.planes[plane] ?? [:]).sorted(by: { $0.key < $1.key }) {
                    put(place.tile); put(place.x); put(place.y); put(block.packed.count)
                    if let value = block.uniform { put(Int(value)) } else { data.append(block.packed) }
                }
            }
        }
        guard data.count <= Self.maximumFileBytes else {
            throw PolyCoreError.invalidOperation("The paint layers need more than 1 GB. Merge or flatten some of them.")
        }
        return data
    }

    init(encoded source: Data) throws {
        let data = Data(source)
        var at = Self.magic.count
        guard data.count <= Self.maximumFileBytes, data.prefix(at) == Self.magic else { throw Self.damaged }
        func number() throws -> Int {
            guard at + 4 <= data.count else { throw Self.damaged }
            defer { at += 4 }
            return Int(data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: at, as: UInt32.self)) })
        }
        let size = try number()
        guard size <= 16 << 20, at + size <= data.count,
              let header = try? JSONDecoder().decode(PaintStackHeader.self, from: data.subdata(in: at..<at + size)) else { throw Self.damaged }
        at += size
        var made = try header.stack()
        guard made.layers.count <= Self.maximumLayers, (16...4096).contains(made.width), (16...4096).contains(made.height),
              (1...128).contains(made.tiles.count), made.texels <= Self.maximumTexels else { throw Self.damaged }
        struct Entry { let layer: Int; let plane: PaintPlane; let place: PaintPlace; let uniform: UInt32?; let range: Range<Int> }
        var entries: [Entry] = []
        let most = made.columns * made.rows * made.tiles.count
        for (i, layer) in header.layers.enumerated() {
            guard layer.blocks.count == PaintPlane.allCases.count, layer.blocks.allSatisfy({ (0...most).contains($0) }) else { throw Self.damaged }
            for (plane, count) in zip(PaintPlane.allCases, layer.blocks) {
                for _ in 0..<count {
                    let place = PaintPlace(tile: try number(), x: try number(), y: try number())
                    let bytes = try number()
                    if bytes == 0 {
                        entries.append(Entry(layer: i, plane: plane, place: place, uniform: UInt32(try number()), range: 0..<0))
                    } else {
                        guard at + bytes <= data.count else { throw Self.damaged }
                        entries.append(Entry(layer: i, plane: plane, place: place, uniform: nil, range: at..<at + bytes))
                        at += bytes
                    }
                }
            }
        }
        guard at == data.count else { throw Self.damaged }
        let blocks = paintParallel(entries.count) { i -> PaintBlock? in
            entries[i].uniform.map(PaintBlock.init(uniform:)) ?? PaintBlock(packed: data.subdata(in: entries[i].range))
        }
        for (entry, block) in zip(entries, blocks) {
            guard let block, made.layers[entry.layer].planes[entry.plane, default: [:]].updateValue(block, forKey: entry.place) == nil else {
                throw Self.damaged
            }
        }
        try made.validate()
        self = made
    }
}

/// Hands values to workers that each touch only their own part.
struct PaintShared<T>: @unchecked Sendable { let value: T }

/// Runs work on all cores and returns the results in order.
func paintParallel<T>(_ count: Int, _ work: (Int) -> T) -> [T] {
    guard count > 1 else { return count == 1 ? [work(0)] : [] }
    let out = UnsafeMutablePointer<T?>.allocate(capacity: count)
    out.initialize(repeating: nil, count: count)
    defer { out.deinitialize(count: count); out.deallocate() }
    withoutActuallyEscaping(work) { work in
        let shared = PaintShared(value: (work, out))
        DispatchQueue.concurrentPerform(iterations: count) { shared.value.1[$0] = shared.value.0($0) }
    }
    return (0..<count).map { out[$0]! }
}
