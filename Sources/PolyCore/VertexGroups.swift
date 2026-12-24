import CryptoKit
import Foundation
import simd

public struct VertexGroupID: EntityID {
    public let rawValue: UUID
    public init(rawValue: UUID) { self.rawValue = rawValue }
}

/// One weight from 0 to 1 for each vertex, by persistent vertex ID. A vertex that is not listed weighs nothing.
/// The IDs are sorted, so equal weights always have equal storage, digests and files.
public struct VertexWeights: Sendable, Hashable, Codable {
    public private(set) var ids: [UInt64]
    public private(set) var values: [Float]
    /// Identifies the weights in evaluation caches without reading them again on every frame.
    public private(set) var digest: String

    public static let empty = VertexWeights([:])

    public init(_ weights: [UInt64: Float]) {
        let kept = weights.filter { $0.value.isFinite && $0.value > 0 }.sorted { $0.key < $1.key }
        ids = kept.map(\.key)
        values = kept.map { min(1, $0.value) }
        digest = Self.digest(ids, values)
    }

    private static func digest(_ ids: [UInt64], _ values: [Float]) -> String {
        var hasher = SHA256()
        ids.withUnsafeBytes { hasher.update(bufferPointer: $0) }
        values.withUnsafeBytes { hasher.update(bufferPointer: $0) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public var count: Int { ids.count }
    public var isEmpty: Bool { ids.isEmpty }

    public subscript(id: UInt64) -> Float {
        var low = 0, high = ids.count
        while low < high {
            let middle = (low + high) / 2
            if ids[middle] < id { low = middle + 1 } else { high = middle }
        }
        return low < ids.count && ids[low] == id ? values[low] : 0
    }

    public var dictionary: [UInt64: Float] { Dictionary(uniqueKeysWithValues: zip(ids, values)) }

    /// One weight for each vertex, in mesh order.
    public func dense(on mesh: MeshHandle) -> [Float] {
        let lookup = dictionary
        return mesh.vertices.map { lookup[$0.id] ?? 0 }
    }

    public static func == (a: Self, b: Self) -> Bool { a.digest == b.digest }
    public func hash(into hasher: inout Hasher) { hasher.combine(digest) }

    private enum CodingKeys: String, CodingKey { case ids, values }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ids = try c.decode([UInt64].self, forKey: .ids)
        values = try c.decode([Float].self, forKey: .values)
        guard ids.count == values.count, zip(ids, ids.dropFirst()).allSatisfy({ $0 < $1 }),
              values.allSatisfy({ $0 > 0 && $0 <= 1 }) else {
            throw DecodingError.dataCorruptedError(forKey: .values, in: c, debugDescription: "Vertex weights must be sorted by vertex and lie above 0, up to 1.")
        }
        digest = Self.digest(ids, values)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(ids, forKey: .ids)
        try c.encode(values, forKey: .values)
    }
}

/// A named, soft-edged area of a mesh. It moves nothing by itself. Bones keep their own weights.
public struct VertexGroup: Sendable, Hashable, Codable, Identifiable {
    public static let maximumPerObject = 256

    public let id: VertexGroupID
    public var name: String
    public var weights: VertexWeights

    public init(id: VertexGroupID = VertexGroupID(), name: String, weights: VertexWeights = .empty) {
        self.id = id
        self.name = name
        self.weights = weights
    }

    public static func validate(_ groups: [VertexGroup]) throws {
        guard groups.count <= maximumPerObject else {
            throw PolyCoreError.invalidOperation("An object holds up to \(maximumPerObject) vertex groups.")
        }
        var ids = Set<VertexGroupID>(), names = Set<String>()
        for group in groups {
            guard !group.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, group.name.count <= 127 else {
                throw PolyCoreError.invalidOperation("Give the vertex group a name of up to 127 characters.")
            }
            guard names.insert(group.name).inserted else {
                throw PolyCoreError.invalidOperation("Another vertex group is already named \"\(group.name)\".")
            }
            guard ids.insert(group.id).inserted else { throw PolyCoreError.duplicateIdentifier("Vertex group \(group.id.uuidString)") }
        }
    }

    /// `base`, or `base 2`, `base 3` and so on when the name is taken.
    public static func freeName(_ base: String, in groups: [VertexGroup]) -> String {
        let taken = Set(groups.map(\.name))
        guard taken.contains(base) else { return base }
        return (2...).lazy.map { "\(base) \($0)" }.first { !taken.contains($0) }!
    }
}

/// Where on the mesh a modifier works. The strength follows the weights, so soft edges stay soft.
public struct ModifierReach: Sendable, Hashable, Codable {
    public enum Source: Sendable, Hashable, Codable {
        case group(VertexGroupID)
        /// The area that a bone moves, taken from the weights that already bind the mesh.
        case bone(JointID)
        /// What is protected by the sculpt mask.
        case mask
        case height(HeightArea)
        case near(NearArea)
        case picture(PictureArea)
    }

    public var source: Source
    public var inverted: Bool

    public init(_ source: Source, inverted: Bool = false) {
        self.source = source
        self.inverted = inverted
    }
}

/// Places where a modifier is left out while it stays switched on.
public struct ModifierPlaces: OptionSet, Sendable, Hashable, Codable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let canvas = ModifierPlaces(rawValue: 1)
    public static let editMode = ModifierPlaces(rawValue: 2)
    public static let finalRender = ModifierPlaces(rawValue: 4)
    public static let all: ModifierPlaces = [.canvas, .editMode, .finalRender]
}

public extension VertexWeights {
    /// The same area on an edited mesh. Vertices that are still there keep their weight. A new vertex takes the weight
    /// of the old surface below it, so cuts, bevels, extrusions and tools that do not exist yet need no code of their own.
    func carried(from old: MeshHandle, to new: MeshHandle) throws -> VertexWeights {
        guard !isEmpty else { return self }
        return try Self.carry([self], from: old, to: new)[0]
    }

    /// Remeshing counts points from one again, so an ID can come back on an unrelated point.
    private static func renumbered(_ old: MeshHandle, _ new: MeshHandle) -> Bool {
        if new.nextElementID < old.nextElementID { return true }
        var shared = 0, strangers = 0
        let edges = Dictionary(uniqueKeysWithValues: old.edges.lazy.map { ($0.id, ($0.v0, $0.v1)) })
        for edge in new.edges {
            guard let before = edges[edge.id] else { continue }
            shared += 1
            if edge.v0 != before.0, edge.v0 != before.1, edge.v1 != before.0, edge.v1 != before.1 { strangers += 1 }
        }
        if shared > 0 { return strangers * 2 > shared }
        var kept = 0, moved = 0
        for vertex in new.vertices {
            guard let before = old.findVertex(id: vertex.id) else { continue }
            kept += 1
            if SIMD3<Double>(pgVec3d: vertex.position) != SIMD3<Double>(pgVec3d: before.position) { moved += 1 }
        }
        return moved * 2 > kept
    }

    /// Carries several areas with one search of the old surface.
    static func carry(_ list: [VertexWeights], from old: MeshHandle, to new: MeshHandle) throws -> [VertexWeights] {
        guard list.contains(where: { !$0.isEmpty }) else { return list }
        let known = renumbered(old, new) ? [] : Set(old.vertices.lazy.map(\.id))
        let added = new.vertices.filter { !known.contains($0.id) }
        if added.isEmpty {
            let left = Set(new.vertices.lazy.map(\.id))
            // Moving points changes no weights and is by far the most common edit.
            if known.isSubset(of: left) { return list }
            return list.map { VertexWeights($0.dictionary.filter { left.contains($0.key) }) }
        }
        let index = old.faceCount > 0 ? try old.makeSurfaceIndex(targetToSource: matrix_identity_double4x4).get() : nil
        let owner = Dictionary(uniqueKeysWithValues: old.corners.lazy.map { ($0.id, $0.vertexID) })
        // The three old vertices around each new one, with their shares.
        let sources: [(id: UInt64, shares: [(UInt64, Float)])] = added.map { vertex in
            guard let hit = index?.nearest(to: SIMD3(pgVec3d: vertex.position), maxDistance: 0) else { return (vertex.id, []) }
            return (vertex.id, (0..<3).compactMap { k in owner[hit.cornerIDs[k]].map { ($0, Float(max(0, hit.barycentric[k]))) } })
        }
        let kept = new.vertices.filter { known.contains($0.id) }.map(\.id)
        return list.map { weights in
            let before = weights.dictionary
            var after = [UInt64: Float](minimumCapacity: before.count)
            for id in kept { after[id] = before[id] }
            for source in sources {
                let value = source.shares.reduce(Float(0)) { $0 + (before[$1.0] ?? 0) * $1.1 }
                if value > 1e-6 { after[source.id] = value }
            }
            return VertexWeights(after)
        }
    }
}

public extension MeshObjectData {
    /// The weights behind a modifier's reach, or nil when the group, bone or mask is gone.
    func weights(for source: ModifierReach.Source, mesh: MeshHandle, skeleton: SkeletonResource?) -> VertexWeights? {
        switch source {
        case .group(let id):
            return vertexGroups.first { $0.id == id }?.weights
        case .bone(let id):
            guard let binding = skinBinding, let skeleton, skeleton.id == binding.skeletonID,
                  let joint = skeleton.joints.firstIndex(where: { $0.id == id }) else { return nil }
            var result = [UInt64: Float]()
            for vertex in binding.vertexWeights.keys {
                let weight = binding.weight(forVertexID: vertex, jointIndex: joint)
                if weight > 0 { result[vertex] = weight }
            }
            return VertexWeights(result)
        case .mask:
            return VertexWeights(Dictionary(uniqueKeysWithValues: mesh.vertices.lazy.filter { $0.mask > 0 }.map { ($0.id, $0.mask) }))
        case .height, .near, .picture: return nil // measured at each modifier
        }
    }
}

extension MeshObjectData {
    mutating func carryVertexGroups(from old: MeshHandle, to new: MeshHandle) throws {
        guard !vertexGroups.isEmpty else { return }
        for (i, weights) in try VertexWeights.carry(vertexGroups.map(\.weights), from: old, to: new).enumerated() {
            vertexGroups[i].weights = weights
        }
    }
}

extension DocumentSnapshot {
    /// Every object that shows the mesh has groups of its own, and all of them follow the edit.
    mutating func carryVertexGroups(of users: [ObjectID], from old: MeshHandle, to new: MeshHandle) throws {
        for id in users {
            guard var data = objects[id]?.kind.meshData, !data.vertexGroups.isEmpty else { continue }
            try data.carryVertexGroups(from: old, to: new)
            objects[id]?.kind = .mesh(data)
        }
    }
}

extension MeshObjectData {
    func validateReach(of modifier: ModifierSpec, skeletons: [SkeletonID: SkeletonResource]) throws {
        if let places = modifier.hiddenIn, !places.isSubset(of: .all) {
            throw PolyCoreError.invalidOperation("Unknown place in the modifier's visibility.")
        }
        guard let reach = modifier.reach else { return }
        guard modifier.kind.reachStyle != nil else {
            throw PolyCoreError.invalidOperation("\(modifier.kind.defaultName) always changes the whole mesh.")
        }
        switch reach.source {
        case .mask, .height, .near, .picture: break
        case .group(let id):
            guard vertexGroups.contains(where: { $0.id == id }) else {
                throw PolyCoreError.invalidOperation("The vertex group for \(modifier.name) is not on this object.")
            }
        case .bone(let id):
            guard let rig = skinBinding.flatMap({ skeletons[$0.skeletonID] }), rig.joints.contains(where: { $0.id == id }) else {
                throw PolyCoreError.invalidOperation("The bone for \(modifier.name) does not move this object.")
            }
        }
    }
}

public extension DocumentSnapshot {
    /// True when the document uses groups, limited modifiers, per-place visibility or a modifier that came with them.
    func usesVertexGroups() throws -> Bool {
        var used = false
        for object in objects.values {
            guard let data = object.kind.meshData else { continue }
            if !data.vertexGroups.isEmpty { used = true; try VertexGroup.validate(data.vertexGroups) }
            if data.modifiers.contains(where: { $0.reach != nil || $0.hiddenIn != nil || $0.kind.shaping != nil }) { used = true }
        }
        if let motion = propertyAnimation, motion.curves.contains(where: { $0.target.channel == .modifierNumber }) || motion.drivers.contains(where: {
            $0.target.channel == .modifierNumber || $0.variables.values.contains { $0.channel == .modifierNumber }
        }) { used = true }
        return used
    }
}
