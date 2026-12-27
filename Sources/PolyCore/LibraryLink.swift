import Foundation
import CryptoKit

public struct LibraryError: LocalizedError, Sendable {
    public let errorDescription: String?
    /// The project has its own version of something that would be reused.
    let isReuseConflict: Bool
    public init(_ message: String) { self.init(message,isReuseConflict:false) }
    init(_ message: String, isReuseConflict: Bool) {
        errorDescription = message
        self.isReuseConflict = isReuseConflict
    }
}

public enum LibraryKind: String, Codable, CaseIterable, Hashable, Sendable {
    case scene, collection, object, mesh, material, image, rig, action, groom, properties
}

/// Baselines contain field digests only. Linked resources are always resident
/// in the shot, including the bytes required to reopen a disconnected asset.
public struct LibraryRecord: Codable, Equatable, Sendable {
    public let remoteID: UUID
    public let kind: LibraryKind
    public let localID: UUID
    public let fields: [String:String]
}

public struct LibraryLink: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let sourceID: DocumentID
    /// The one asset this link brings in. Nil links the whole project.
    public var asset: AssetTarget? = nil
    public internal(set) var name: String
    public internal(set) var path: String
    public internal(set) var generation: UInt64
    public internal(set) var sourceHash: String
    public internal(set) var pinned: Bool
    public internal(set) var packed: Bool
    public internal(set) var records: [LibraryRecord]

    public func localID<T: EntityID>(_ remote: T) -> T {
        LibraryNamespace(id).map(remote)
    }

    public func encoded() throws -> Data {
        try validate()
        return try LibraryCoding.data(self)
    }

    public func validate() throws {
        guard !name.isEmpty, name.utf8.count <= 1024, !path.isEmpty, path.utf8.count <= 4096,
              !path.utf8.contains(0), !path.contains("://"), !packed || !path.contains("/"),
              !sourceHash.isEmpty, sourceHash.utf8.count <= 256, (1...200_000).contains(records.count) else {
            throw LibraryError("Invalid linked library name, path, version or item count.")
        }
        let ns = LibraryNamespace(id)
        var seen = [LibraryKind:Set<UUID>]()
        for record in records {
            let remote = record.remoteID
            let mapped: UUID = switch record.kind {
            case .collection: ns.map(CollectionID(remote)).rawValue
            case .scene: ns.map(SceneID(remote)).rawValue
            case .object, .groom: ns.map(ObjectID(remote)).rawValue
            case .mesh: ns.map(MeshID(remote)).rawValue
            case .material: ns.map(MaterialID(remote)).rawValue
            case .image: ns.map(ImageID(remote)).rawValue
            case .rig: ns.map(SkeletonID(remote)).rawValue
            case .action: ns.map(ClipID(remote)).rawValue
            case .properties: id
            }
            guard mapped == record.localID, record.kind != .properties || record.remoteID == id else {
                throw LibraryError("Invalid library ownership record.")
            }
            guard seen[record.kind,default:[]].insert(record.localID).inserted,
                  (1...128).contains(record.fields.count),
                  record.fields.allSatisfy({ !$0.key.isEmpty && $0.key.utf8.count <= 128 &&
                    $0.value.utf8.count == 44 && Data(base64Encoded:$0.value)?.count == 32 }) else {
                throw LibraryError("Invalid or duplicate linked library field.")
            }
        }
    }
}

public extension DocumentSnapshot {
    func validateLibraryLinks() throws {
        guard libraryLinks.count <= 512, Set(libraryLinks.map(\.id)).count == libraryLinks.count,
              Set(libraryLinks.map { LinkedPart(source:$0.sourceID,asset:$0.asset) }).count == libraryLinks.count else {
            throw LibraryError("A library can be linked only once per shot. Append independent copies instead.")
        }
        var seen = [LibraryKind:Set<UUID>]()
        for link in libraryLinks {
            try link.validate()
            guard link.sourceID != documentID else { throw LibraryError("A shot cannot link itself.") }
            for item in link.records {
                guard seen[item.kind,default:[]].insert(item.localID).inserted else {
                    throw LibraryError("Two libraries cannot own the same local item.")
                }
            }
        }
    }
}

private struct LinkedPart: Hashable {
    let source: DocumentID
    let asset: AssetTarget?
}

enum LibraryCoding {
    static let namespaceKey = CodingUserInfoKey(rawValue:"macpoly.library.namespace.v1")!
    static func data<T: Encodable>(_ item: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys,.withoutEscapingSlashes]
        return try encoder.encode(item)
    }
    static func digest(_ data: Data) -> String { Data(SHA256.hash(data:data)).base64EncodedString() }
}

struct LibraryNamespace: Sendable {
    let id: UUID
    let reuseSource: DocumentID?
    /// Links from earlier versions carry the bone and shape IDs of the library.
    let keepsBones: Bool
    /// Identities that stay as they are, for a paste that shares them with the document.
    var kept: Set<UUID> = []
    /// Pasting may share a material or a rig whose UUID also belongs to a copied object.
    var keptOwners = Set<AnimatedPath.Owner>()
    /// New identities that were chosen before, as for the objects of a duplicate.
    var chosen: [UUID: UUID] = [:]
    init(_ id: UUID, reuseSource: DocumentID? = nil, keepsBones: Bool = false) {
        self.id = id
        self.reuseSource = reuseSource
        self.keepsBones = keepsBones
    }

    /// An evaluated pose names bones and shapes by their own IDs only, so two copies
    /// with the same ones would move together. Key and node IDs remain stable within
    /// their remapped owner. Text is untouched.
    func map<T: EntityID>(_ source: T) -> T {
        if kept.contains(source.rawValue) { return source }
        if !keptOwners.isEmpty {
            switch source {
            case let id as ObjectID where keptOwners.contains(.object(id)): return source
            case let id as SkeletonID where keptOwners.contains(.skeleton(id)): return source
            case let id as MaterialID where keptOwners.contains(.material(id)): return source
            default: break
            }
        }
        if let new = chosen[source.rawValue] { return T(new) }
        let tag: String
        switch T.self {
        case is SceneID.Type: tag = "scene"
        case is ViewLayerID.Type: tag = "layer"
        case is TrackID.Type: tag = "track"
        case is ObjectID.Type: tag = "object"
        case is CollectionID.Type: tag = "collection"
        case is MeshID.Type: tag = "mesh"
        case is MaterialID.Type: tag = "material"
        case is ImageID.Type: tag = "image"
        case is SkeletonID.Type: tag = "skeleton"
        case is ClipID.Type: tag = "clip"
        case is JointID.Type where !keepsBones: tag = "bone"
        case is ShapeKeyID.Type where !keepsBones: tag = "shape"
        default: return source
        }
        // Root objects, collections and animation get fresh identities on each
        // append. Only dependencies from this source may have stable local IDs.
        let input: String
        if let reuseSource, tag == "mesh" || tag == "material" || tag == "image" {
            input = "macpoly.append.v1/\(reuseSource.uuidString)/\(tag)/\(source.uuidString)"
        } else {
            input = "macpoly.library.v1/\(id.uuidString)/\(tag)/\(source.uuidString)"
        }
        return Self.derive(input)
    }

    /// Joints share one list per document, so their plain IDs need a namespace too.
    func mapJoint(_ source: UUID) -> UUID {
        let joint: ObjectID = Self.derive("macpoly.library.v1/\(id.uuidString)/joint/\(source.uuidString)")
        return joint.rawValue
    }

    private static func derive<T: EntityID>(_ input: String) -> T {
        var bytes = Array(SHA256.hash(data:Data(input.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 15) | 0x80
        bytes[8] = (bytes[8] & 63) | 0x80
        return T(bytes16:bytes)
    }

    func remap<T: Codable>(_ value: T) throws -> T {
        let decoder = JSONDecoder()
        decoder.userInfo[LibraryCoding.namespaceKey] = self
        return try decoder.decode(T.self,from:LibraryCoding.data(value))
    }

    /// The decoder leaves the keys of dictionaries alone.
    func remap(_ value: SkeletonResource) throws -> SkeletonResource {
        var rig: SkeletonResource = try remap(value as SkeletonResource?)!
        rig.poseOverrides = Dictionary(uniqueKeysWithValues:rig.poseOverrides.map { (map($0.key),$0.value) })
        return rig
    }

    func remap(_ value: PropertyAnimation) -> PropertyAnimation {
        func path(_ original: AnimatedPath) -> AnimatedPath {
            let owner: UUID
            switch original.channel {
            case .jointX,.jointY,.jointZ,.jointAngle: owner = map(SkeletonID(original.owner)).rawValue
            default:
                owner = original.channel.isObjectProperty
                    ? map(ObjectID(original.owner)).rawValue : map(MaterialID(original.owner)).rawValue
            }
            // Something that stays as it is keeps its bones and shapes too.
            var element = original.element
            if owner != original.owner {
                switch original.channel {
                case .jointX,.jointY,.jointZ,.jointAngle: element = element.map { map(JointID($0)).rawValue }
                case .shapeWeight: element = element.map { map(ShapeKeyID($0)).rawValue }
                default: break
                }
            }
            return AnimatedPath(owner,original.channel,element:element,key:original.key)
        }
        return PropertyAnimation(curves:value.curves.map { curve in
            let id = map(curve.id)
            var channel = curve.channel
            // Handles stay scoped to their keys. The channel belongs to the new track.
            channel?.trackID = id
            return PropertyCurve(id:id,clipID:map(curve.clipID),target:path(curve.target),keys:curve.keys,
                                 extrapolation:curve.extrapolation,channel:channel)
        },drivers:value.drivers.map {
            PropertyDriver(target:path($0.target),expression:$0.expression,variables:$0.variables.mapValues(path))
        },custom:value.custom.map {
            CustomProperty(objectID:map(ObjectID($0.path.owner)),key:$0.path.key ?? "",value:$0.value)
        })
    }
}

public enum LibraryResolution: String, Sendable { case local, upstream }

public struct LibraryConflict: Identifiable, Sendable {
    public let id: String
    public let kind: LibraryKind
    public let localID: UUID
    public let label: String
    public let field: String
    public let reason: String
}

public struct LibraryChange: Sendable {
    public let added: Int
    public let updated: Int
    public let removed: Int
    public let retainedOverrides: Int
    public let reused: Int
}

public enum LibraryImport: Sendable {
    case append
    case appendReuse
    case link
    case resync(UUID)
}

/// The reducer accepts only preflighted transitions, and rechecks the exact
/// source snapshot before mutation. A command cannot survive unrelated edits.
public struct LibraryTransition: Sendable {
    let before: DocumentSnapshot
    let after: DocumentSnapshot
    let label: String
}

public struct LibraryPlan: Sendable {
    public let conflicts: [LibraryConflict]
    public let changes: LibraryChange
    /// What does not come along, or was dropped because its object is gone.
    public let notes: [String]
    public let sourceID: DocumentID
    public let sourceGeneration: UInt64
    public let sourceHash: String
    public let linkID: UUID?
    let namespace: LibraryNamespace
    let transition: LibraryTransition

    public func command() throws -> DocumentCommand {
        guard conflicts.isEmpty else { throw LibraryError("Resolve all \(conflicts.count) library conflicts before applying.") }
        try transition.after.validateLibraryClosure()
        return .applyLibrary(transition)
    }
}
