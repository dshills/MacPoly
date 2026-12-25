import Foundation
import PolyCore
import PolyEvaluation
import simd

/// How detail levels and collision are spelled for the receiving engine.
///
/// No single file convention is read everywhere, so the choice is explicit.
/// docs/PARITY_GAME_ASSETS.md records the engine behavior behind each case.
public enum GameAssetConvention: String, Codable, CaseIterable, Sendable {
    /// `MSFT_lod` with `OMI_physics_shape` and `OMI_physics_body`. Godot imports the physics natively.
    case gltf
    /// `_LODn` meshes in an FBX LOD group and `UCX_` collision beside the render mesh.
    case unreal
    /// `_LODn` meshes. Unity has no collision naming rule, so shapes arrive as plain meshes.
    case unity
    /// `-convcolonly` and `-colonly` node suffixes.
    case godot

    public var displayName: String {
        switch self {
        case .gltf: return "glTF extensions"
        case .unreal: return "Unreal Engine"
        case .unity: return "Unity"
        case .godot: return "Godot"
        }
    }

    public static func standard(for format: ExchangeFormat) -> GameAssetConvention? {
        switch format {
        case .glb, .gltf: return .gltf
        case .fbx: return .unreal
        default: return nil
        }
    }

    public static func supported(by format: ExchangeFormat) -> [GameAssetConvention] {
        switch format {
        case .glb, .gltf: return allCases
        case .fbx: return [.unreal, .unity, .godot]
        default: return []
        }
    }

    /// Unreal pairs collision with a render mesh only when both share a parent.
    var placesCollisionBesideOwner: Bool { self == .unreal }

    /// `render` is the exact node name of the most detailed mesh.
    func collisionName(render: String, index: Int, geometry: CollisionGeometry) -> String {
        let number = String(format: "%02d", index)
        switch self {
        case .unreal:
            let prefix: String
            switch geometry {
            case .box: prefix = "UBX"
            case .sphere: prefix = "USP"
            case .capsule: prefix = "UCP"
            case .convexHull, .mesh, .fittedHull: prefix = "UCX"
            }
            return "\(prefix)_\(render)_\(number)"
        case .godot:
            // Godot strips trailing digits before it compares the suffix.
            if case .mesh = geometry { return "\(render)_\(number)-colonly" }
            return "\(render)_\(number)-convcolonly"
        case .unity, .gltf: return "\(render)_Collider_\(number)"
        }
    }

    /// What the receiving engine will not pick up from a file that is otherwise complete.
    func warnings(_ realized: GameAssetRealization, format: ExchangeFormat) -> [DiagnosticItem] {
        var result = [DiagnosticItem]()
        func add(_ message: String, _ action: String) {
            result.append(DiagnosticItem(code: "GAME_ASSET_ENGINE", severity: .warning, message: message, suggestedAction: action))
        }
        let assets = realized.assets.values
        let hasLevels = assets.contains { !$0.levels.isEmpty }, colliding = assets.filter { !$0.collisions.isEmpty }
        switch self {
        case .unreal:
            if hasLevels, format != .fbx {
                add("Unreal's glTF importer is not known to read MSFT_lod.", "Export FBX to bring detail levels into Unreal.")
            }
            if colliding.count > 1 {
                add("Unreal may keep custom collision for only the first mesh when one file holds several.", "Export one asset per file.")
            }
            if colliding.contains(where: { $0.collisions.contains { if case .mesh = $0.shape.geometry { return true }; return false } }) {
                add("Unreal treats every UCX mesh as convex. Mesh collision with hollows will be filled.", "Use Keep Openings Free, or enable complex collision in Unreal.")
            }
        case .unity:
            if !colliding.isEmpty {
                add("Unity has no collision naming rule. The shapes arrive as ordinary meshes ending in _Collider_NN.", "Assign them to Mesh Collider components and disable their renderers.")
            }
            if hasLevels, format != .fbx {
                add("Unity needs the UnityGLTF package to read MSFT_lod.", "Export FBX for the built-in importer.")
            }
        case .godot:
            if hasLevels {
                add("Godot builds its own detail levels on import and shows only LOD0 from this file.", "Leave Generate LODs enabled in Godot's import settings.")
            }
        case .gltf:
            if hasLevels {
                add("Readers without MSFT_lod differ. Godot shows only LOD0, while Blender shows every level at once.", "Choose FBX for Unreal or Unity's built-in importer.")
            }
        }
        return result
    }
}

/// Recognizes stand-in meshes by the names engines use, so importing a delivered
/// asset yields the render mesh once instead of every level and collider merged.
enum GameAssetNaming {
    static func standsIn(_ name: String, among names: Set<String>) -> Bool {
        if ["UBX_", "USP_", "UCP_", "UCX_"].contains(where: name.hasPrefix) {
            let render = String(name.dropFirst(4))
            return names.contains(render) || names.contains(render.replacingOccurrences(of: "_[0-9]+$", with: "", options: .regularExpression))
        }
        if name.hasSuffix("-colonly") || name.hasSuffix("-convcolonly") { return true }
        if let range = name.range(of: "_Collider_[0-9]+$", options: .regularExpression) { return names.contains(String(name[..<range.lowerBound])) }
        guard let range = name.range(of: "_LOD[1-9][0-9]*$", options: .regularExpression) else { return false }
        return names.contains(name[..<range.lowerBound] + "_LOD0")
    }
}

/// `OMI_physics_shape` and `OMI_physics_body` records for glTF.
enum OMIPhysics {
    static let shapeExtension = "OMI_physics_shape"
    static let bodyExtension = "OMI_physics_body"

    /// Nil when the shape needs a mesh. Capsules do too: the specification measures the
    /// straight section, while Godot reads the same field as the full height.
    static func primitive(_ geometry: CollisionGeometry) -> [String: Any]? {
        switch geometry {
        case .box(let size): return ["type": "box", "box": ["size": [size.x, size.y, size.z]]]
        case .sphere(let radius): return ["type": "sphere", "sphere": ["radius": radius]]
        case .capsule, .convexHull, .mesh, .fittedHull: return nil
        }
    }

    static func mesh(_ geometry: CollisionGeometry, index: Int) -> [String: Any] {
        if case .mesh = geometry { return ["type": "trimesh", "trimesh": ["mesh": index]] }
        return ["type": "convex", "convex": ["mesh": index]]
    }

    /// A body without `motion` is static.
    static func body(shape: Int) -> [String: Any] { [bodyExtension: ["collider": ["shape": shape]]] }
}
