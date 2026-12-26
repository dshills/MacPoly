import Foundation

/// The bonds that hold the pieces of a shattered object together until something hits them hard enough.
/// The pieces themselves are ordinary rigid bodies.
public struct ShatterGroup: Codable, Hashable, Sendable, Identifiable {
    /// Two pieces that share a broken face.
    public struct Bond: Codable, Hashable, Sendable {
        public var a: ObjectID
        public var b: ObjectID
        /// Square metres of the shared face.
        public var area: Double

        public init(a: ObjectID, b: ObjectID, area: Double) {
            self.a = a
            self.b = b
            self.area = area
        }
    }

    /// What shattering changed on the original.
    public struct Before: Codable, Hashable, Sendable {
        /// Nil when it had no physics.
        public var physics: ObjectPhysics?
        /// The material that shattering made for the broken faces. Nil when the user chose one, or when nobody noted it.
        /// It may have been deleted since.
        public var insideMaterial: MaterialID?

        public init(physics: ObjectPhysics?, insideMaterial: MaterialID? = nil) {
            self.physics = physics
            self.insideMaterial = insideMaterial
        }
    }

    public var id: UUID
    /// The object that was shattered. It is hidden. Nil once it is deleted.
    public var original: ObjectID?
    public var bonds: [Bond]
    /// The pull that a bond withstands, in N/m². A bond breaks at `strength × sizeFactor × area`.
    public var strength: Double
    /// How much more the bonds withstand because the object is large, or heavy for its size. It keeps one strength true for a
    /// cup and for a statue. About 1 for a brick. Nil counts as 1.
    public var sizeFactor: Double?
    /// The original as it was, to put it back together. `DocumentCommand.shatter` fills it in. Nil when nobody noted it.
    public var before: Before?

    public init(id: UUID = UUID(), original: ObjectID?, bonds: [Bond], strength: Double = Self.defaultStrength, sizeFactor: Double? = nil, before: Before? = nil) {
        self.id = id
        self.original = original
        self.bonds = bonds
        self.strength = strength
        self.sizeFactor = sizeFactor
        self.before = before
    }

    /// N/m² that a bond really withstands.
    public var holdingStrength: Double { strength * (sizeFactor ?? 1) }

    public static let pieceRange = 2...500
    public static let sizeFactorRange = 1e-12...1e12
    public static let maximumTriangles = 200_000
    public static let maximumGroups = 10_000
    /// For all groups of a document together.
    public static let maximumBonds = 100_000
    public static let strengthRange = 0.0...1e12
    /// With its size factor an object stays whole when it is set down, and breaks when it drops from its own height.
    public static let defaultStrength = 100_000.0

    static func validate(_ groups: [Self], in snapshot: DocumentSnapshot) throws {
        guard !groups.isEmpty else { return }
        func fail(_ message: String) -> PolyCoreError { .invalidOperation("Shattered pieces: " + message) }
        guard groups.count <= maximumGroups, groups.reduce(0, { $0 + $1.bonds.count }) <= maximumBonds else {
            throw fail("A project holds up to 10,000 groups with 100,000 bonds in all.")
        }
        guard Set(groups.map(\.id)).count == groups.count else { throw fail("Two groups have the same ID.") }
        for group in groups {
            if let original = group.original, snapshot.objects[original] == nil { throw fail("The original that they belong to does not exist.") }
            guard strengthRange.contains(group.strength) else { throw fail("Strength must be from 0 to 1,000,000,000,000 N/m².") }
            if let factor = group.sizeFactor, !sizeFactorRange.contains(factor) { throw fail("The size factor must be from 1e-12 to 1e12.") }
            guard !group.bonds.isEmpty else { throw fail("A group needs at least one bond.") }
            // The original may be gone or changed by now, so only the values themselves are checked.
            try group.before?.physics?.validateValues(fail)
            var pairs = Set<Set<ObjectID>>()
            for bond in group.bonds {
                guard snapshot.objects[bond.a]?.kind.meshData != nil, snapshot.objects[bond.b]?.kind.meshData != nil else {
                    throw fail("A bond holds a piece that does not exist.")
                }
                guard bond.a != bond.b, pairs.insert([bond.a, bond.b]).inserted, bond.area > 0, bond.area <= 1e12 else {
                    throw fail("Each bond joins two different pieces once, with a shared area above zero.")
                }
            }
        }
    }
}

extension ShatterGroup {
    /// The bonds between copied pieces, with the same ID. `map` gives the copy of an object, or nil when it stays behind.
    /// Without the original nothing can be put back together. Nil when no bond is left.
    func copied(_ map: (ObjectID) -> ObjectID?) -> Self? {
        var copy = self
        copy.bonds = bonds.compactMap { bond in
            guard let a = map(bond.a), let b = map(bond.b) else { return nil }
            return Bond(a: a, b: b, area: bond.area)
        }
        copy.original = original.flatMap(map)
        if copy.original == nil { copy.before = nil }
        return copy.bonds.isEmpty ? nil : copy
    }
}

/// Everything one shatter adds to a document, ready to commit as one undo step.
public struct ShatterResult: Sendable {
    public var original: ObjectID
    /// New mesh objects. Their physics settings decide whether they wait for a hit.
    public var pieces: [SceneObject]
    public var meshes: [MeshHandle]
    /// Nil when nothing holds the pieces together.
    public var group: ShatterGroup?
    /// The material of the broken faces, when it is a new one.
    public var insideMaterial: MaterialResource?
    /// Whether the pieces can stand, when that was tried out to choose the strength. Saves whoever reports it a second trial.
    /// It does not go into the document.
    public var footing: ShatterFooting?

    public init(original: ObjectID, pieces: [SceneObject], meshes: [MeshHandle], group: ShatterGroup? = nil, insideMaterial: MaterialResource? = nil,
                footing: ShatterFooting? = nil) {
        self.original = original
        self.pieces = pieces
        self.meshes = meshes
        self.group = group
        self.insideMaterial = insideMaterial
        self.footing = footing
    }
}

extension DocumentSnapshot {
    /// Adds the pieces, and hides the original and stops its physics. Materials are checked by the caller.
    mutating func applyShatter(_ result: ShatterResult) throws {
        func fail(_ message: String) -> PolyCoreError { .invalidOperation("Shatter: " + message) }
        guard let original = objects[result.original] else { throw PolyCoreError.objectNotFound(result.original) }
        guard original.kind.meshData != nil else { throw fail("Choose a mesh object.") }
        guard ShatterGroup.pieceRange.contains(result.pieces.count) else { throw fail("Choose from 2 to 500 pieces.") }
        if let material = result.insideMaterial {
            guard materials[material.id] == nil else { throw PolyCoreError.duplicateIdentifier(material.id.uuidString) }
            materials[material.id] = material
        }
        for mesh in result.meshes {
            guard meshes[mesh.meshID] == nil else { throw PolyCoreError.duplicateIdentifier(mesh.meshID.uuidString) }
            guard mesh.validate().isValid else { throw fail("A piece has a broken mesh. Repair the original, or use another number of pieces.") }
            meshes[mesh.meshID] = mesh
        }
        let new = Set(result.meshes.map(\.meshID)), ids = Set(result.pieces.map(\.id))
        for piece in result.pieces {
            guard objects[piece.id] == nil else { throw PolyCoreError.duplicateIdentifier(piece.id.uuidString) }
            guard let data = piece.kind.meshData, new.contains(data.meshID) else { throw fail("A piece has no mesh.") }
            guard collections[piece.collectionID] != nil else { throw PolyCoreError.collectionNotFound(piece.collectionID) }
            if let parent = piece.parentID, objects[parent] == nil || ids.contains(parent) { throw PolyCoreError.objectNotFound(parent) }
            for case let material? in data.materialSlots where materials[material] == nil { throw PolyCoreError.materialNotFound(material) }
            objects[piece.id] = piece
            objectOrder.append(piece.id)
            collections[piece.collectionID]?.objectIDs.append(piece.id)
            meshNames[data.meshID] = piece.name
        }
        if var group = result.group {
            group.before = .init(physics: original.physics, insideMaterial: result.insideMaterial?.id)
            guard group.original == result.original, group.bonds.allSatisfy({ ids.contains($0.a) && ids.contains($0.b) }) else {
                throw fail("The bonds belong to other pieces.")
            }
            if !group.bonds.isEmpty { shatterGroups.append(group) }
        }
        objects[result.original]?.viewportVisible = false
        objects[result.original]?.renderVisible = false
        // It would push its own pieces out of the way.
        objects[result.original]?.physics?.isEnabled = false
    }

    mutating func setShatterStrength(_ strength: Double, of id: UUID) throws -> [ObjectID] {
        guard let index = shatterGroups.firstIndex(where: { $0.id == id }) else {
            throw PolyCoreError.invalidOperation("These shattered pieces no longer exist.")
        }
        shatterGroups[index].strength = strength
        return Set(shatterGroups[index].bonds.flatMap { [$0.a, $0.b] }).sorted()
    }

    mutating func setShatterMass(_ mass: Double, of id: UUID) throws -> [ObjectID] {
        guard let index = shatterGroups.firstIndex(where: { $0.id == id }) else {
            throw PolyCoreError.invalidOperation("These shattered pieces no longer exist.")
        }
        let range = ObjectPhysics.massRange, group = shatterGroups[index], pieces = group.pieces, whole = group.mass(in: self)
        guard range.contains(mass) else { throw PolyCoreError.invalidOperation("Mass must be from 0.0001 to 1,000,000,000 kg.") }
        guard whole > 0 else { throw PolyCoreError.invalidOperation("These pieces have no physics. Choose Falls for them first.") }
        guard mass >= Double(pieces.count) * range.lowerBound else { throw PolyCoreError.invalidOperation("Mass is too small for \(pieces.count) pieces. Each needs at least 0.1 g.") }
        for id in pieces {
            guard let own = objects[id]?.physics?.mass else { continue }
            objects[id]?.physics?.mass = min(max(own * (mass / whole), range.lowerBound), range.upperBound)
        }
        let factor = (group.sizeFactor ?? 1) * (group.mass(in: self) / whole), factors = ShatterGroup.sizeFactorRange
        shatterGroups[index].sizeFactor = min(max(factor, factors.lowerBound), factors.upperBound)
        return pieces
    }

    /// The group that holds this piece.
    public func shatterGroup(of piece: ObjectID) -> ShatterGroup? {
        shatterGroups.first { $0.bonds.contains { $0.a == piece || $0.b == piece } }
    }
}

// MARK: - Libraries

extension LibraryNamespace {
    /// Groups share one list per document, so their plain IDs are renamed as well. Nil without any.
    func shattered(_ groups: [ShatterGroup]) throws -> [ShatterGroup]? {
        guard !groups.isEmpty else { return nil }
        return try remap(groups).map {
            var group = $0
            group.id = mapJoint(group.id)
            return group
        }
    }
}

extension [ShatterGroup] {
    /// The groups whose pieces came with a library. Nil without any.
    func owned(by owners: Set<UUID>) -> [ShatterGroup]? {
        let found = filter { $0.bonds.first.map { owners.contains($0.a.rawValue) } ?? false }
        return found.isEmpty ? nil : found
    }
}
