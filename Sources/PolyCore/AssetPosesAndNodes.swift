import Foundation
import simd

/// Poses and geometry nodes as assets. Both change something that is already in the scene instead of adding a model.
public extension AssetTarget {
    static func pose(_ id: UUID) -> Self { .init(kind: .pose, id: id) }
    static func nodes(_ id: NodeGraphID) -> Self { .init(kind: .nodes, id: id.rawValue) }
}

public extension DocumentSnapshot {
    /// A saved pose with the armature that holds it.
    func savedPose(_ id: UUID) -> (rig: SkeletonResource, pose: RigPose)? {
        for rig in skeletons.values.sorted(by: { $0.id < $1.id }) {
            if let pose = rig.rigAuthoring?.poses.first(where: { $0.id == id }) { return (rig, pose) }
        }
        return nil
    }

    /// The first object that uses a node graph.
    func geometryGraphHost(_ id: NodeGraphID) -> ObjectID? {
        objectOrder.first { objects[$0]?.kind.meshData?.geometryGraph?.id == id }
    }
}

extension AssetImport {
    /// Puts a character into a pose. Bones are matched by name when the pose was made with another armature.
    init(pose id: UUID, from source: DocumentSnapshot, into destination: DocumentSnapshot, onto skeletonID: SkeletonID?) throws {
        guard let saved = source.savedPose(id) else { throw LibraryError("This pose is no longer in its project.") }
        guard let rig = skeletonID.flatMap({ destination.skeletons[$0] }) else {
            throw LibraryError("“\(saved.pose.name)” is a pose. Choose a character with an armature for it.")
        }
        let change: PoseChange
        do { change = try rig.pasting(saved.pose, names: saved.rig.jointNames) } catch {
            throw LibraryError("“\(rig.name)” has no bones named like those in “\(saved.pose.name)”.")
        }
        let missing = saved.pose.joints.count - change.bones.count
        self.init(command: try destination.poseCommand(change, skeletonID: rig.id, label: "Apply Pose “\(saved.pose.name)”"),
                  notes: missing > 0 ? ["\(missing) of its \(saved.pose.joints.count) bones are not in “\(rig.name)”."] : [])
    }

    /// Gives an object a node graph, with the objects and collections that the graph reads.
    init(nodes id: NodeGraphID, from source: DocumentSnapshot, path: String, into destination: DocumentSnapshot,
         onto objectID: ObjectID?, copies: Bool) throws {
        guard let host = source.geometryGraphHost(id), var graph = source.objects[host]?.kind.meshData?.geometryGraph else {
            throw LibraryError("These geometry nodes are no longer in their project.")
        }
        guard let objectID, let old = destination.objects[objectID], let data = old.kind.meshData else {
            throw LibraryError("“\(graph.name)” is a set of geometry nodes. Choose an object with geometry for it.")
        }
        let notes = copies ? ["Geometry nodes always come in as a copy."] : []
        guard source.documentID != destination.documentID, source.readsHelpers(graph) else {
            if let mine = data.geometryGraph, mine.id == graph.id { graph = mine.adoptingStructure(of: graph) }
            try self.init(giving: graph, called: graph.name, to: objectID, in: destination, before: destination, holder: nil, notes: notes)
            return
        }
        let arrival = try Self.bringingHelpers(of: graph, on: host, from: source, path: path, into: destination)
        graph = arrival.graph
        if let mine = data.geometryGraph, mine.id == graph.id { graph = mine.adoptingStructure(of: graph) }
        try self.init(giving: graph, called: graph.name, to: objectID, in: arrival.scene, before: destination, holder: arrival.holder, notes: notes + arrival.notes)
    }

    /// Puts a group on an object, with the objects and collections that the group reads.
    init(group id: NodeGroupID, from source: DocumentSnapshot, path: String, into destination: DocumentSnapshot, onto objectID: ObjectID?, copies: Bool) throws {
        let own = GeometryNodeGraph(groups: source.geometryGroupSource()).groupsNeeded(by: id)
        guard let group = own.last else { throw LibraryError("This group is no longer in its project.") }
        guard let objectID, destination.objects[objectID]?.kind.meshData != nil else {
            throw LibraryError("“\(group.name)” is a group of geometry nodes. Choose an object with geometry for it.")
        }
        var notes = copies ? ["Groups of nodes always come in as a copy."] : [], scene = destination, holder: ObjectID?, wanted = id
        var arriving: [GeometryNodeGroup] = []
        if source.documentID != destination.documentID, destination.arrived(own) == nil {
            arriving = own
            let user = GeometryNodeGraph(formatVersion: 2, groups: own)
            if source.readsHelpers(user) {
                let worn = try source.wearing(group: id, dressed: false)
                let arrival = try Self.bringingHelpers(of: worn.graph, on: worn.host, from: worn.scene, path: path, into: destination)
                (scene, holder) = (arrival.scene, arrival.holder)
                notes += arrival.notes
                arriving = arrival.graph.groupsNeeded(by: id)
            }
            guard let fresh = destination.separating(arriving) else { throw LibraryError("“\(group.name)” could not be brought in.") }
            (wanted, arriving) = (fresh.id, fresh.groups)
            if let name = arriving.first(where: { $0.id == wanted })?.name, wanted != id {
                notes.append("This project has another version of “\(group.name)”, so this one is called “\(name)”.")
            }
        }
        let graph = try scene.addingGeometryGroup(wanted, to: objectID, from: arriving)
        try self.init(giving: graph, called: group.name, to: objectID, in: scene, before: destination, holder: holder, notes: notes)
    }

    /// Gives an object its new graph. `holder` carries what came along, and lands around the object.
    private init(giving graph: GeometryNodeGraph, called name: String, to objectID: ObjectID, in scene: DocumentSnapshot, before destination: DocumentSnapshot,
                 holder: ObjectID?, notes: [String]) throws {
        var after = scene, notes = notes
        if let lost = after.geometryKeysLost(to: after.followingGroupEdits([(objectID, graph)])) {
            notes.append("Keys on \(lost.names.formatted(.list(type: .and))) were taken away.")
        }
        after = try DocumentReducer.apply(command: after.settingGeometryGraphs([(objectID, graph)], label: "Use Geometry Nodes", removingKeys: true),
                                          to: after, selection: .init()).get().snapshot
        after.revision = destination.revision
        if let loop = after.geometryLoop(from: objectID) {
            throw LibraryError("“\(destination.objects[objectID]?.name ?? "")” cannot use these nodes, because they would go in a circle: \(loop.joined(separator: " → ")).")
        }
        // The helpers keep the places they had around the first object.
        var place = matrix_identity_double4x4
        if holder != nil { place.columns.3 = destination.worldMatrix(objectID: objectID).columns.3 }
        try self.init(before: destination, after: after, label: "Use “\(name)”", object: holder, material: nil,
                      placement: place, start: nil, slot: nil, notes: notes)
    }

    /// Brings in what a graph reads, around a stand-in for the object that has it. The stand-in gives its graph away and leaves again.
    private static func bringingHelpers(of graph: GeometryNodeGraph, on host: ObjectID, from source: DocumentSnapshot, path: String,
                                        into destination: DocumentSnapshot) throws -> (scene: DocumentSnapshot, graph: GeometryNodeGraph, holder: ObjectID?, notes: [String]) {
        var library = source
        guard var stand = library.objects[host], var plain = stand.kind.meshData else { throw LibraryError("“\(graph.name)” could not be read.") }
        (plain.materialSlots, plain.modifiers, plain.skinBinding, plain.shapeKeys) = ([nil], [], nil, [])
        stand.kind = .mesh(plain)
        library.objects[host] = stand
        library.grooms[host] = nil
        let target = AssetTarget.nodes(graph.id)
        let plan = try LibraryService.prepare(.append, source: library, asset: target, path: path, destination: destination)
        let standIn = plan.namespace.map(host)
        guard let made = plan.transition.after.objects[standIn]?.kind.meshData, let brought = made.geometryGraph else {
            throw LibraryError("“\(graph.name)” could not be brought in.")
        }
        var after = try DocumentReducer.apply(command: .deleteObjects(objectIDs: [standIn], keepChildren: false), to: plan.transition.after,
                                              selection: .init()).get().snapshot
        // Deleting an object leaves its mesh in the project, and nothing here needs that of the stand-in.
        if !after.objects.values.contains(where: { $0.kind.meshData?.meshID == made.meshID }) {
            after.meshes[made.meshID] = nil
            after.meshNames[made.meshID] = nil
            after.sculpts[made.meshID] = nil
            after.geometrySources[made.meshID] = nil
        }
        let holder = try AssetExtract(target, from: library).holder.map(plan.namespace.map).flatMap { after.objects[$0] == nil ? nil : $0 }
        return (after, brought, holder, plan.notes)
    }
}

extension SkeletonResource {
    public var jointNames: [JointID: String] { Dictionary(joints.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }) }
}

private extension DocumentSnapshot {
    /// Whether a graph needs something that has to come along.
    func readsHelpers(_ graph: GeometryNodeGraph) -> Bool { !geometryDependencies(of: graph).isEmpty || !graph.referencedCollections.isEmpty }
}

private extension GeometryNodeGraph {
    var referencedCollections: Set<CollectionID> {
        Set(references.compactMap { if case .collection(let id) = $0.source { id } else { nil } })
    }
}
