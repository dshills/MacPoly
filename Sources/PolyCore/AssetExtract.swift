import Foundation
import simd

/// Collects every typed reference that a value stores. It runs in the decoder that renames references for
/// libraries, so a reference that a library can follow is also found here.
final class LibraryReferences: @unchecked Sendable {
    static let key = CodingUserInfoKey(rawValue: "macpoly.library.references.v1")!
    private(set) var ids = Set<AnyHashable>()

    func add<T: EntityID>(_ id: T) { ids.insert(id) }

    static func of<T: Codable>(_ value: T) throws -> LibraryReferences {
        let found = LibraryReferences(), decoder = JSONDecoder()
        decoder.userInfo[key] = found
        _ = try decoder.decode(T.self, from: LibraryCoding.data(value))
        return found
    }

    func all<T: EntityID>(_ type: T.Type) -> [T] { ids.compactMap { $0.base as? T }.sorted() }
}

/// One asset with everything it needs, as a small project of its own.
public struct AssetExtract: Sendable {
    public let target: AssetTarget
    public let name: String
    /// Has the identity of the source project. An object or collection sits at the origin below `root`.
    public let snapshot: DocumentSnapshot
    /// The one object without a parent. Nil for a material, and for everything else that is not placed as a model.
    public let root: ObjectID?
    /// What a person should know about the copy.
    public let notes: [String]
    /// The empty that keeps the helpers of a node graph around its first object.
    let holder: ObjectID?

    public init(_ target: AssetTarget, from original: DocumentSnapshot) throws { try self.init(target, from: original, leaving: []) }

    /// `known` are armatures that an earlier link brought in without a carrier.
    init(_ target: AssetTarget, from original: DocumentSnapshot, leaving known: Set<SkeletonID>) throws {
        // Libraries from before imported figures carried their armature are never opened, so they are repaired on the way.
        var source = original.carryingFigures(except: known)
        notes = source.releaseFromCharacters(outside: target)
        guard let name = source.assetName(target) else { throw LibraryError("This asset is no longer in its project.") }
        var next = DocumentSnapshot(documentID: source.documentID, generation: source.generation, name: source.name,
                                    displayUnit: source.displayUnit, rootCollectionID: source.rootCollectionID,
                                    collections: [source.rootCollectionID: CollectionNode(id: source.rootCollectionID, name: name)])
        var root: ObjectID?, holder: ObjectID?, host: ObjectID?
        if target.kind == .group {
            let worn = try source.wearing(group: NodeGroupID(rawValue: target.id), dressed: true)
            (source, host) = (worn.scene, worn.host)
        }
        switch target.kind {
        case .material:
            try next.take(materials: [MaterialID(target.id)], from: source)
        case .world:
            next.environment = source.environment
            try next.take(images: Set([source.environment.hdriImageID].compactMap { $0 }), from: source)
        case .object:
            let id = ObjectID(target.id)
            let own = source.family(of: [id])
            root = try next.take(objects: own, tops: [id], name: name, wrapper: ObjectID(Self.wrapperID(target.id)), from: source) { _ in source.rootCollectionID }
        case .nodes, .group:
            guard let host = host ?? source.geometryGraphHost(NodeGraphID(rawValue: target.id)) else { throw LibraryError("These geometry nodes are no longer in their project.") }
            let top = try next.take(objects: [host], tops: [host], name: name, wrapper: ObjectID(Self.wrapperID(target.id)), from: source) { _ in source.rootCollectionID }
            holder = top == host ? nil : top
        case .pose:
            // The characters that wear the armature show the pose.
            guard let saved = source.savedPose(target.id) else { throw LibraryError("This pose is no longer in its project.") }
            let wearers = Set(source.objects.values.filter { $0.kind.meshData?.skinBinding?.skeletonID == saved.rig.id }.map(\.id))
            if !wearers.isEmpty {
                _ = try next.take(objects: wearers, tops: wearers, name: name, wrapper: ObjectID(Self.wrapperID(target.id)), from: source) { _ in source.rootCollectionID }
            }
            var rig = saved.rig
            let change = try rig.pasting(saved.pose)
            rig.poseOverrides.merge(change.bones) { $1 }
            for i in rig.ikConstraints.indices {
                guard let place = change.goals[rig.ikConstraints[i].id] else { continue }
                rig.ikConstraints[i].targetWorldPosition = place
                rig.ikConstraints[i].targetObjectID = nil
            }
            next.skeletons[rig.id] = rig
        case .collection:
            let top = CollectionID(target.id)
            let members = Set(source.collections.keys.filter { source.isCollection($0, inside: top) })
            for id in members {
                guard var node = source.collections[id] else { continue }
                if id == top {
                    node.parentID = source.rootCollectionID
                    (node.viewportVisible, node.renderVisible, node.locked) = (true, true, false)
                }
                node.objectIDs = []
                node.childCollectionIDs = node.childCollectionIDs.filter(members.contains)
                next.collections[id] = node
            }
            next.collections[source.rootCollectionID]?.childCollectionIDs = [top]
            let own = Set(source.objects.values.filter { members.contains($0.collectionID) }.map(\.id))
            guard !own.isEmpty else { throw LibraryError("“\(name)” is empty.") }
            root = try next.take(objects: own, tops: own, name: name, wrapper: ObjectID(target.id), from: source) {
                members.contains($0.collectionID) ? $0.collectionID : top
            }
        }
        if target.kind != .pose { try next.takeMotion(from: source) }
        try next.validateLibraryClosure()
        self.target = target
        self.name = name
        self.snapshot = try RealMaterialLibrary.finish(next)
        self.root = root
        self.holder = holder
    }

    /// A stable identity for the empty that carries an object and what it depends on.
    private static func wrapperID(_ id: UUID) -> UUID {
        LibraryNamespace(id).map(ObjectID(id)).rawValue
    }
}

extension DocumentSnapshot {
    /// Constraints, keys or drivers decide where this object is.
    func movesByItself(_ id: ObjectID) -> Bool {
        // Drivers of a smile, a color or a modifier leave it where it is.
        func moves(_ path: AnimatedPath) -> Bool {
            guard path.owner == id.rawValue else { return false }
            return switch path.channel {
            case .locationX, .locationY, .locationZ, .scaleX, .scaleY, .scaleZ, .constraintInfluence: true
            default: false
            }
        }
        return objects[id]?.constraints.isEmpty == false || hasTransformAnimationTracks(for: id)
            || propertyAnimation.map { $0.curves.contains { moves($0.target) } || $0.drivers.contains { moves($0.target) } } == true
    }
}

private extension DocumentSnapshot {
    func family(of ids: Set<ObjectID>) -> Set<ObjectID> {
        let children = Dictionary(grouping: objects.values.filter { $0.parentID != nil }, by: { $0.parentID! })
        var result = Set<ObjectID>(), waiting = Array(ids)
        while let id = waiting.popLast() {
            guard result.insert(id).inserted else { continue }
            waiting += children[id]?.map(\.id) ?? []
        }
        return result
    }

    /// Copies objects with whatever they refer to. Objects whose parent stays behind keep their place in the world.
    /// Returns the single object at the top. An empty holds the rest when there would be several.
    mutating func take(objects wanted: Set<ObjectID>, tops: Set<ObjectID>, name: String, wrapper: ObjectID, from source: DocumentSnapshot,
                       collection: (SceneObject) -> CollectionID) throws -> ObjectID {
        var waiting = wanted.sorted(), wantedMaterials = Set<MaterialID>(), read = Set<CollectionID>()
        while let id = waiting.popLast() {
            guard objects[id] == nil else { continue }
            guard var object = source.objects[id] else { throw LibraryError("“\(name)” depends on an object that is missing.") }
            object.collectionID = collection(object)
            if let parent = object.parentID, tops == [id] || !wanted.contains(parent) { object.parentID = nil }
            var found = object
            found.parentID = nil
            var references = [try LibraryReferences.of(found)]
            if let meshID = object.kind.meshData?.meshID, meshes[meshID] == nil {
                meshes[meshID] = source.meshes[meshID]
                meshNames[meshID] = source.meshNames[meshID]
                sculpts[meshID] = source.sculpts[meshID]
                geometrySources[meshID] = source.geometrySources[meshID]
                if let shape = source.geometrySources[meshID] { references.append(try .of(shape)) }
            }
            objects[id] = object
            grooms[id] = source.grooms[id]
            meshCaches[id] = source.meshCaches[id]
            // An asset looks the same where it is dropped. A bake that finds no room there is named after the drop.
            volumeBakes[id] = source.volumeBakes[id]
            for rig in Set(references.flatMap { $0.all(SkeletonID.self) }) where skeletons[rig] == nil {
                guard let skeleton = source.skeletons[rig] else { continue }
                skeletons[rig] = skeleton
                references.append(try .of(skeleton))
            }
            for reference in references {
                waiting += reference.all(ObjectID.self).filter { $0 != id && source.objects[$0] != nil }
                wantedMaterials.formUnion(reference.all(MaterialID.self))
                // Node graphs can read all members of a collection.
                for id in reference.all(CollectionID.self) where collections[id] == nil {
                    guard source.collections[id] != nil else { continue }
                    let family = Set(source.collections.keys.filter { source.isCollection($0, inside: id) })
                    read.formUnion(family)
                    for member in family where collections[member] == nil {
                        guard var node = source.collections[member] else { continue }
                        if node.parentID.map({ !family.contains($0) && collections[$0] == nil }) ?? true { node.parentID = rootCollectionID }
                        node.objectIDs = []
                        node.childCollectionIDs = node.childCollectionIDs.filter(family.contains)
                        collections[member] = node
                        if let parent = node.parentID, collections[parent]?.childCollectionIDs.contains(member) == false { collections[parent]?.childCollectionIDs.append(member) }
                    }
                    waiting += source.objects.values.filter { family.contains($0.collectionID) }.map(\.id)
                }
                for mesh in reference.all(MeshID.self) where meshes[mesh] == nil {
                    meshes[mesh] = source.meshes[mesh]
                    meshNames[mesh] = source.meshNames[mesh]
                    sculpts[mesh] = source.sculpts[mesh]
                    geometrySources[mesh] = source.geometrySources[mesh]
                }
                try take(images: Set(reference.all(ImageID.self)), from: source)
            }
        }
        for id in objects.keys {
            if let home = source.objects[id]?.collectionID, read.contains(home) { objects[id]?.collectionID = home }
        }
        try take(materials: wantedMaterials, from: source)
        objectOrder = source.objectOrder.filter { objects[$0] != nil }
        shatterGroups = source.shatterGroups.compactMap { $0.copied { objects[$0] == nil ? nil : $0 } }

        let roots = objectOrder.filter { objects[$0]?.parentID == nil }
        for id in roots {
            let world = source.worldMatrix(objectID: id)
            if let placed = try? Transform.decompose(matrix: world) { objects[id]?.transform = placed }
            else { objects[id]?.transform.translation = SIMD3(world.columns.3.x, world.columns.3.y, world.columns.3.z) }
        }
        // Its own keys, drivers or constraints would undo the place an animated model gets.
        let moving = roots.contains(where: source.movesByItself)
        let top: ObjectID
        if roots.count == 1, tops == [roots[0]], !moving {
            top = roots[0]
            objects[top]?.transform.translation = .zero
        } else {
            guard objects[wrapper] == nil, source.objects[wrapper] == nil else { throw LibraryError("“\(name)” could not be prepared.") }
            top = wrapper
            let home = tops.sorted().first.flatMap { objects[$0]?.collectionID } ?? rootCollectionID
            // The empty stands where the object stood, so that moving things around in the library changes nothing here.
            var origin = SIMD3<Double>.zero
            if !moving, tops.count == 1, let only = tops.first, let place = objects[only]?.transform.translation { origin = place }
            for id in roots {
                objects[id]?.parentID = top
                objects[id]?.transform.translation -= origin
            }
            objects[top] = SceneObject(id: top, name: name, collectionID: home, kind: .empty)
            objectOrder.insert(top, at: 0)
        }
        // A model that the library hides or locks still has to arrive visible and movable.
        for id in tops.union([top]) {
            objects[id]?.viewportVisible = true
            objects[id]?.renderVisible = true
        }
        objects[top]?.locked = false
        for id in objectOrder {
            guard let home = objects[id]?.collectionID else { continue }
            collections[home]?.objectIDs.append(id)
        }
        return top
    }

    mutating func take(materials wanted: Set<MaterialID>, from source: DocumentSnapshot) throws {
        for id in wanted.sorted() where materials[id] == nil {
            guard var material = source.materials[id] else { throw LibraryError("A material is missing from the library.") }
            if let followed = material.shaderGraph?.maps?.surface?.objectID, objects[followed] == nil {
                // The images made for that object stay. New ones follow the flat UV map until an object is chosen.
                material.shaderGraph?.maps?.surface = nil
            }
            materials[id] = material
            paintStacks[id] = source.paintStacks[id]
            try take(images: Set(LibraryReferences.of(material).all(ImageID.self)).union(source.paintStacks[id]?.imageIDs ?? []), from: source)
        }
    }

    mutating func take(images wanted: Set<ImageID>, from source: DocumentSnapshot) throws {
        for id in wanted where images[id] == nil { images[id] = source.images[id] }
    }

    /// Brings the parts of actions, drivers and joints that move only what was taken.
    mutating func takeMotion(from source: DocumentSnapshot) throws {
        let owners = Set(objects.keys.map(\.rawValue)).union(skeletons.keys.map(\.rawValue)).union(materials.keys.map(\.rawValue))
        let animation = source.propertyAnimation ?? PropertyAnimation()
        let curves = animation.curves.filter { owners.contains($0.target.owner) }
        var kept = [ClipID: AnimationClip]()
        for (id, var clip) in source.clips {
            clip.tracks = clip.tracks.filter { owners.contains($0.target.objectID.rawValue) }
            let tracks = Set(clip.tracks.map(\.id))
            clip.action?.channels.removeAll { !tracks.contains($0.trackID) }
            clip.setBlockHeels((clip.blockHeels ?? []).filter { skeletons[$0.rig] != nil })
            kept[id] = clip
        }
        func moves(_ id: ClipID) -> Bool { kept[id]?.tracks.isEmpty == false || curves.contains { $0.clipID == id } }
        var used = Set(source.clips.keys.filter(moves))
        func plays(_ strip: ActionStrip) -> Bool {
            used.contains(strip.clipID) && (strip.slot.map { owners.contains($0.source.rawValue) && owners.contains($0.target.rawValue) } ?? true)
        }
        while true {
            let more = source.clips.keys.filter { !used.contains($0) && kept[$0]?.action?.layers.contains { $0.strips.contains(where: plays) } == true }
            if more.isEmpty { break }
            used.formUnion(more)
        }
        for id in used {
            guard var clip = kept[id] else { continue }
            if var action = clip.action {
                for index in action.layers.indices { action.layers[index].strips.removeAll { !plays($0) } }
                action.layers.removeAll { $0.strips.isEmpty }
                if let tweak = action.tweakStripID, !action.layers.contains(where: { $0.strips.contains { $0.id == tweak } }) { action.tweakStripID = nil }
                clip.action = action
            }
            clips[id] = clip
        }
        let values = PropertyAnimation(
            curves: curves,
            drivers: animation.drivers.filter { owners.contains($0.target.owner) && $0.variables.values.allSatisfy { owners.contains($0.owner) } },
            custom: animation.custom.filter { owners.contains($0.path.owner) })
        propertyAnimation = values.isEmpty ? nil : values
        if let physics = source.physics, objects.values.contains(where: { $0.physics != nil }) {
            var own = ScenePhysics(world: physics.world)
            own.joints = physics.joints.filter { objects[$0.first] != nil && ($0.second.map { objects[$0] != nil } ?? true) }
            self.physics = own
        }
    }
}
