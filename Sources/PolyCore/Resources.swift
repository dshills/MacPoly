import Foundation
import CryptoKit
import simd
import PolyGeometry

// MARK: - Geometry Enums

public enum Axis3D: String, CaseIterable, Codable, Sendable, Hashable {
    case x
    case y
    case z

    public var pgAxis: PGAxis {
        switch self {
        case .x: return PG_AXIS_X
        case .y: return PG_AXIS_Y
        case .z: return PG_AXIS_Z
        }
    }

    public var unitVector: SIMD3<Double> {
        switch self {
        case .x: return SIMD3<Double>(1, 0, 0)
        case .y: return SIMD3<Double>(0, 1, 0)
        case .z: return SIMD3<Double>(0, 0, 1)
        }
    }
}

public enum BevelFilter: String, CaseIterable, Codable, Sendable, Hashable {
    case all
    case angle
    case sharp

    public var pgFilter: PGBevelFilter {
        switch self {
        case .all: return PG_BEVEL_FILTER_ALL
        case .angle: return PG_BEVEL_FILTER_ANGLE
        case .sharp: return PG_BEVEL_FILTER_SHARP
        }
    }
}

public enum FalloffMode: String, CaseIterable, Codable, Sendable, Hashable {
    case smooth
    case linear
    case sphere
    case sharp

    public var pgFalloff: PGFalloffMode {
        switch self {
        case .smooth: return PG_FALLOFF_SMOOTH
        case .linear: return PG_FALLOFF_LINEAR
        case .sphere: return PG_FALLOFF_SPHERE
        case .sharp: return PG_FALLOFF_SHARP
        }
    }
}

public enum SculptBrushKind: String, CaseIterable, Codable, Sendable, Hashable {
    case draw
    case smooth
    case grab
    case inflate
    case mask

    public var pgBrush: PGSculptBrush {
        switch self {
        case .draw: return PG_BRUSH_DRAW
        case .smooth: return PG_BRUSH_SMOOTH
        case .grab: return PG_BRUSH_GRAB
        case .inflate: return PG_BRUSH_INFLATE
        case .mask: return PG_BRUSH_MASK
        }
    }
}

// MARK: - Modifiers (GEO-03)

public enum ModifierKind: Sendable, Hashable, Codable {
    case mirror(axis: Axis3D, weldCenter: Bool, weldTolerance: Double, bisect: Bool)
    case array(count: Int, offset: SIMD3<Double>, rotationDegrees: SIMD3<Double>, scale: SIMD3<Double>)
    case bevel(width: Double, segments: Int, filter: BevelFilter, angleDegrees: Double)
    case solidify(thickness: Double, offset: Double, createRim: Bool)
    case subdivide(levels: Int, viewportLevels: Int?, preserveBoundaries: Bool)

    public var defaultName: String {
        switch self {
        case .mirror: return "Mirror"
        case .array: return "Array"
        case .bevel: return "Bevel"
        case .solidify: return "Solidify"
        case .subdivide: return "Subdivide"
        }
    }
}

public struct ModifierSpec: Sendable, Hashable, Codable, Identifiable {
    public let id: ModifierID
    public var name: String
    public var enabled: Bool
    public var kind: ModifierKind

    public init(
        id: ModifierID = ModifierID(),
        name: String? = nil,
        enabled: Bool = true,
        kind: ModifierKind
    ) {
        self.id = id
        self.name = name ?? kind.defaultName
        self.enabled = enabled
        self.kind = kind
    }
}

// MARK: - Materials & Textures (SURF-02)

public enum AlphaMode: Sendable, Hashable, Codable {
    case opaque
    case mask(cutoff: Double)

    public var isOpaque: Bool {
        if case .opaque = self { return true }
        return false
    }

    public var alphaCutoff: Double {
        switch self {
        case .opaque: return 0.5
        case .mask(let cutoff): return cutoff
        }
    }
}

public enum SamplerWrap: String, CaseIterable, Codable, Sendable, Hashable {
    case `repeat`
    case clampToEdge
    case mirroredRepeat
}

public enum SamplerFilter: String, CaseIterable, Codable, Sendable, Hashable {
    case nearest
    case linear
}

public struct TextureBinding: Sendable, Hashable, Codable {
    public var imageID: ImageID
    public var wrapS: SamplerWrap
    public var wrapT: SamplerWrap
    public var minFilter: SamplerFilter
    public var magFilter: SamplerFilter

    public init(
        imageID: ImageID,
        wrapS: SamplerWrap = .repeat,
        wrapT: SamplerWrap = .repeat,
        minFilter: SamplerFilter = .linear,
        magFilter: SamplerFilter = .linear
    ) {
        self.imageID = imageID
        self.wrapS = wrapS
        self.wrapT = wrapT
        self.minFilter = minFilter
        self.magFilter = magFilter
    }
}

public struct MaterialResource: Sendable, Hashable, Codable, Identifiable {
    public let id: MaterialID
    public var name: String
    /// Linear RGBA base color factor (default neutral gray 0.5, 0.5, 0.5, 1.0 per SURF-02).
    public var baseColorFactor: SIMD4<Double>
    public var metallicFactor: Double
    public var roughnessFactor: Double
    public var normalScale: Double
    public var occlusionStrength: Double
    public var emissiveFactor: SIMD3<Double>
    public var doubleSided: Bool
    public var alphaMode: AlphaMode

    public var baseColorTexture: TextureBinding?
    public var metallicRoughnessTexture: TextureBinding?
    public var normalTexture: TextureBinding?
    public var occlusionTexture: TextureBinding?
    public var emissiveTexture: TextureBinding?

    public init(
        id: MaterialID = MaterialID(),
        name: String = "Material",
        baseColorFactor: SIMD4<Double> = SIMD4<Double>(0.5, 0.5, 0.5, 1.0),
        metallicFactor: Double = 0.0,
        roughnessFactor: Double = 0.5,
        normalScale: Double = 1.0,
        occlusionStrength: Double = 1.0,
        emissiveFactor: SIMD3<Double> = .zero,
        doubleSided: Bool = false,
        alphaMode: AlphaMode = .opaque,
        baseColorTexture: TextureBinding? = nil,
        metallicRoughnessTexture: TextureBinding? = nil,
        normalTexture: TextureBinding? = nil,
        occlusionTexture: TextureBinding? = nil,
        emissiveTexture: TextureBinding? = nil
    ) {
        self.id = id
        self.name = name
        self.baseColorFactor = baseColorFactor
        self.metallicFactor = metallicFactor
        self.roughnessFactor = roughnessFactor
        self.normalScale = normalScale
        self.occlusionStrength = occlusionStrength
        self.emissiveFactor = emissiveFactor
        self.doubleSided = doubleSided
        self.alphaMode = alphaMode
        self.baseColorTexture = baseColorTexture
        self.metallicRoughnessTexture = metallicRoughnessTexture
        self.normalTexture = normalTexture
        self.occlusionTexture = occlusionTexture
        self.emissiveTexture = emissiveTexture
    }

    public var referencedImageIDs: Set<ImageID> {
        var ids = Set<ImageID>()
        if let t = baseColorTexture { ids.insert(t.imageID) }
        if let t = metallicRoughnessTexture { ids.insert(t.imageID) }
        if let t = normalTexture { ids.insert(t.imageID) }
        if let t = occlusionTexture { ids.insert(t.imageID) }
        if let t = emissiveTexture { ids.insert(t.imageID) }
        return ids
    }
}

// MARK: - Images

public enum ImageFormat: String, CaseIterable, Codable, Sendable, Hashable {
    case png
    case jpeg

    public var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        }
    }

    public var mimeType: String {
        switch self {
        case .png: return "image/png"
        case .jpeg: return "image/jpeg"
        }
    }
}

public struct ImageResource: Sendable, Hashable, Codable, Identifiable {
    public let id: ImageID
    public var name: String
    public var sha256: String
    public var format: ImageFormat
    public var width: Int
    public var height: Int
    public var encodedBytes: Data
    public var isMissingOrCorrupt: Bool
    public var originalRelativePath: String?

    public init(
        id: ImageID = ImageID(),
        name: String,
        sha256: String? = nil,
        format: ImageFormat,
        width: Int,
        height: Int,
        encodedBytes: Data,
        isMissingOrCorrupt: Bool = false,
        originalRelativePath: String? = nil
    ) {
        self.id = id
        self.name = name
        self.sha256 = sha256 ?? ImageResource.computeSHA256Hex(encodedBytes)
        self.format = format
        self.width = width
        self.height = height
        self.encodedBytes = encodedBytes
        self.isMissingOrCorrupt = isMissingOrCorrupt
        self.originalRelativePath = originalRelativePath
    }

    public static func computeSHA256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
