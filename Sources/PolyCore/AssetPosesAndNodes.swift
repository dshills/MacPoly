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
        var after = destination, notes = copies ? ["Geometry nodes always come in as a copy."] : [], holder: ObjectID?
        if source.documentID != destination.documentID, !source.geometryDependencies(of: graph).isEmpty || !graph.referencedCollections.isEmpty {
            // Its helpers come in around a stand-in for the first object. That one gives its graph away and leaves again.
            var library = source
            guard var stand = library.objects[host], var plain = stand.kind.meshData else { throw LibraryError("“\(graph.name)” could not be read.") }
            (plain.materialSlots, plain.modifiers, plain.skinBinding, plain.shapeKeys) = ([nil], [], nil, [])
            stand.kind = .mesh(plain)
            library.objects[host] = stand
            library.grooms[host] = nil
            let target = AssetTarget.nodes(id)
            let plan = try LibraryService.prepare(.append, source: library, asset: target, path: path, destination: destination)
            let standIn = plan.namespace.map(host)
            guard let made = plan.transition.after.objects[standIn]?.kind.meshData, let brought = made.geometryGraph else {
                throw LibraryError("“\(graph.name)” could not be brought in.")
            }
            graph = brought
            after = try DocumentReducer.apply(command: .deleteObjects(objectIDs: [standIn], keepChildren: false), to: plan.transition.after,
                                              selection: .init()).get().snapshot
            // Deleting an object leaves its mesh in the project, and nothing here needs that of the stand-in.
            if !after.objects.values.contains(where: { $0.kind.meshData?.meshID == made.meshID }) {
                after.meshes[made.meshID] = nil
                after.meshNames[made.meshID] = nil
                after.sculpts[made.meshID] = nil
                after.geometrySources[made.meshID] = nil
            }
            holder = try AssetExtract(target, from: library).holder.map(plan.namespace.map).flatMap { after.objects[$0] == nil ? nil : $0 }
            notes += plan.notes
        }
        var own = graph
        if let mine = data.geometryGraph, mine.id == graph.id { own = mine.adoptingStructure(of: graph) }
        if let lost = after.geometryKeysLost(to: [(objectID, own)]) { notes.append("Keys on \(lost.names.formatted(.list(type: .and))) were taken away.") }
        after = try DocumentReducer.apply(command: after.settingGeometryGraphs([(objectID, own)], label: "Use Geometry Nodes", removingKeys: true),
                                          to: after, selection: .init()).get().snapshot
        after.revision = destination.revision
        if let loop = after.geometryLoop(from: objectID) {
            throw LibraryError("“\(old.name)” cannot use these nodes, because they would go in a circle: \(loop.joined(separator: " → ")).")
        }
        // The helpers keep the places they had around the first object.
        var place = matrix_identity_double4x4
        if holder != nil { place.columns.3 = destination.worldMatrix(objectID: objectID).columns.3 }
        try self.init(before: destination, after: after, label: "Use “\(graph.name)”", object: holder, material: nil,
                      placement: place, start: nil, slot: nil, notes: notes)
    }
}

extension SkeletonResource {
    public var jointNames: [JointID: String] { Dictionary(joints.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }) }
}

private extension GeometryNodeGraph {
    var referencedCollections: Set<CollectionID> {
        Set(references.compactMap { if case .collection(let id) = $0.source { id } else { nil } })
    }
}
