import Foundation

/// Authoring data is keyed by MeshID. Linked users share the source and its
/// portable evaluated mesh until made unique or converted explicitly.
public enum GeometrySource: Sendable, Hashable, Codable {
    case curve(CurveSource)
    case text(TextSource)
    case loft(LoftSource)
    case metaballs(MetaballSource)
    case volume(VolumeSource)
    case splats(SPZSource)
    case surface(SurfaceSource)

    private enum Keys: String, CodingKey { case curve, text, loft, metaballs, volume, splats, surface }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        guard values.allKeys.count == 1 else {
            throw PolyCoreError.invalidOperation("A geometry source must contain exactly one authored type.")
        }
        if values.contains(.curve) {
            self = .curve(try values.decode(CurveSource.self, forKey: .curve))
        } else if values.contains(.splats) {
            self = .splats(try values.decode(SPZSource.self, forKey: .splats))
        } else if values.contains(.surface) {
            self = .surface(try values.decode(SurfaceSource.self, forKey: .surface))
        } else if values.contains(.volume) {
            self = .volume(try values.decode(VolumeSource.self, forKey: .volume))
        } else if values.contains(.metaballs) {
            self = .metaballs(try values.decode(MetaballSource.self, forKey: .metaballs))
        } else if values.contains(.loft) {
            self = .loft(try values.decode(LoftSource.self, forKey: .loft))
        } else {
            self = .text(try values.decode(TextSource.self, forKey: .text))
        }
        try validate()
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Keys.self)
        switch self {
        case .curve(let source): try values.encode(source, forKey: .curve)
        case .text(let source): try values.encode(source, forKey: .text)
        case .loft(let source): try values.encode(source, forKey: .loft)
        case .metaballs(let source): try values.encode(source, forKey: .metaballs)
        case .splats(let source): try values.encode(source, forKey: .splats)
        case .volume(let source): try values.encode(source, forKey: .volume)
        case .surface(let source): try values.encode(source, forKey: .surface)
        }
    }

    public func validate() throws {
        switch self {
        case .curve(let source): try source.validate()
        case .text(let source): try source.validate()
        case .loft(let source): try source.validate()
        case .metaballs(let source): try source.validate()
        case .splats: break // Checked on immutable source initialization, including package decode.
        case .volume(let source): try source.validate()
        case .surface(let source): try source.validate()
        }
    }

    public func generateMesh(id: MeshID) throws -> MeshHandle {
        switch self {
        case .curve(let source): return try source.generateMesh(id: id)
        case .text(let source): return try source.generateMesh(id: id)
        case .loft(let source): return try source.generateMesh(id: id)
        case .metaballs(let source): return try source.generateMesh(id: id)
        case .splats(let source): return try source.proxy(id: id).mesh
        case .volume(let source): return try source.generateMesh(id: id)
        case .surface(let source): return try source.generateMesh(id: id)
        }
    }

    public var diagnostics: [DiagnosticItem] {
        if case .splats = self {
            return [.init(code: "SPZ_PROXY", severity: .warning, message: SPZSource.proxyMessage)]
        }
        if case .text(let source) = self, let warning = source.fontDiagnostic { return [warning] }
        return []
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}
