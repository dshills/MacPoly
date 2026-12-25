import Foundation
import simd

/// Groups of geometry nodes as assets. Objects keep copies of the groups they use. A group that is marked for the library
/// also has a place of its own in the project, so it stays when no object uses it.
public extension AssetTarget {
    static func group(_ id: NodeGroupID) -> Self { .init(kind: .group, id: id.rawValue) }
}

/// How the version of a group on an object relates to the one in the library of the project.
public enum NodeGroupStanding: Sendable, Hashable {
    /// The library does not have the group.
    case unmarked
    /// Edits on the object reach the library.
    case shared
    /// A linked object can bring another version. Edits there leave the library as it is.
    case separate
}

public extension GeometryNodeGraph {
    /// The groups that nodes of this graph use directly, by name. Those inside other groups are left out.
    var directGroups: [GeometryNodeGroup] {
        let used = Set(nodes.compactMap(\.group))
        return groups.filter { used.contains($0.id) }.sorted { ($0.name.lowercased(), $0.id.uuidString) < ($1.name.lowercased(), $1.id.uuidString) }
    }
}

public extension DocumentSnapshot {
    /// The groups marked for the library.
    var markedGroupIDs: [NodeGroupID] { assets.compactMap { $0.target.kind == .group ? NodeGroupID(rawValue: $0.target.id) : nil } }

    func standing(of group: GeometryNodeGroup) -> NodeGroupStanding {
        guard let kept = nodeGroups.first(where: { $0.id == group.id }) else { return .unmarked }
        return kept == group ? .shared : .separate
    }

    /// Objects that have exactly this version of a group, so an edit reaches them all.
    func objects(sharing group: GeometryNodeGroup) -> [ObjectID] {
        objectOrder.filter { objects[$0]?.kind.meshData?.geometryGraph?.group(group.id) == group }
    }

    /// Objects that use the group in a version of their own.
    func objects(partingFrom group: GeometryNodeGroup) -> [ObjectID] {
        objectOrder.filter { objects[$0]?.kind.meshData?.geometryGraph?.group(group.id).map { $0 != group } == true }
    }

    /// The name of a group in the library that an edit leaves as it is, because the object had a version of its own.
    func libraryGroupLeftBehind(by graphs: [(id: ObjectID, graph: GeometryNodeGraph?)]) -> String? {
        for (id, new) in graphs {
            guard let new, let old = objects[id]?.kind.meshData?.geometryGraph else { continue }
            for group in new.groups {
                if let before = old.group(group.id), before != group, standing(of: before) == .separate { return group.name }
            }
        }
        return nil
    }

    /// Refuses damaged groups, and groups that no mark needs.
    func validateNodeGroups() throws {
        let marked = markedGroupIDs
        guard !nodeGroups.isEmpty || !marked.isEmpty else { return }
        func fail(_ text: String) -> PolyCoreError { .invalidOperation(text) }
        guard Set(nodeGroups.map(\.id)).count == nodeGroups.count else { throw fail("The library holds a group twice.") }
        let all = groupLibrary
        var needed = Set<NodeGroupID>()
        for id in marked {
            let groups = all.groupsNeeded(by: id)
            guard let group = groups.last else { throw fail("A group in the library is incomplete.") }
            do { try GeometryNodeGraph(using: groups).validateGroups() } catch let error as PolyCoreError {
                throw fail("“\(group.name)” in the library cannot work this way. \(error.errorDescription ?? "\(error)")")
            }
            needed.formUnion(groups.map(\.id))
        }
        guard needed.count == nodeGroups.count else { throw fail("The library holds a group that nothing needs.") }
    }
}

extension GeometryNodeGraph {
    /// One node that uses the last of these groups. Without it a graph does not see what its groups read.
    init(using groups: [GeometryNodeGroup]) {
        self.init(name: groups.last?.name ?? "", nodes: groups.last.map { [Self.user(of: $0)] } ?? [], formatVersion: 2, groups: groups)
    }

    static func user(of group: GeometryNodeGroup) -> GeometryNode {
        GeometryNode(id: .init(rawValue: group.id.rawValue), name: group.name, kind: .group, group: group.id)
    }
}

extension DocumentSnapshot {

    /// The groups of the library as a graph with one node for each marked group. What works on the groups of an object works on it too.
    var groupLibrary: GeometryNodeGraph {
        let marked = Set(markedGroupIDs)
        return GeometryNodeGraph(name: "Library", nodes: nodeGroups.filter { marked.contains($0.id) }.map(GeometryNodeGraph.user), formatVersion: 2, groups: nodeGroups)
    }

    /// Gives every marked group its place, and forgets those that no mark needs anymore.
    mutating func reconcileNodeGroups() {
        let marked = markedGroupIDs
        guard !marked.isEmpty else { if !nodeGroups.isEmpty { nodeGroups = [] }; return }
        let missing = marked.filter { id in !nodeGroups.contains { $0.id == id } }
        if !missing.isEmpty {
            // Groups inside keep the version the library has already.
            let source = GeometryNodeGraph(groups: geometryGroupSource())
            for id in missing {
                for group in source.groupsNeeded(by: id) where !nodeGroups.contains(where: { $0.id == group.id }) { nodeGroups.append(group) }
            }
        }
        var kept = groupLibrary
        kept.pruneGroups()
        let next = kept.groups.sorted { $0.id.uuidString < $1.id.uuidString }
        if next != nodeGroups { nodeGroups = next }
    }

    /// An edit on an object reaches the library when both had the same version.
    mutating func followGroupEdits(from old: GeometryNodeGraph?, to new: GeometryNodeGraph?) throws {
        guard !nodeGroups.isEmpty, let old, let new else { return }
        let edited = new.groups.filter { group in
            guard let before = old.group(group.id), before != group else { return false }
            return nodeGroups.contains(before)
        }
        guard !edited.isEmpty else { return }
        let more = edited.flatMap { new.groupsNeeded(by: $0.id) }.filter { group in !nodeGroups.contains { $0.id == group.id } }
        nodeGroups = groupLibrary.replacing(edited + more).groups.sorted { $0.id.uuidString < $1.id.uuidString }
        try validateNodeGroups()
    }

    /// Edits a group that no object shares, in the library alone.
    func editingLibraryGroup(_ group: GeometryNodeGroup, label: String, edit: (inout GeometryNodeGraph) throws -> Void) throws -> DocumentCommand {
        let library = groupLibrary
        var body = group.body(with: library.groups), next = self
        try edit(&body)
        try body.validateWhileEditing()
        next.nodeGroups = library.replacing(body.groups.filter { $0.id != group.id } + [.init(body: body)]).groups.sorted { $0.id.uuidString < $1.id.uuidString }
        try next.validateNodeGroups()
        return .applyLibrary(LibraryTransition(before: self, after: next, label: label))
    }

    /// What to say when linked objects have another version of a group than the library of this project.
    func groupsParting(since before: DocumentSnapshot) -> [String] {
        nodeGroups.compactMap { group in
            let known = Set(before.objects(partingFrom: group)), new = objects(partingFrom: group).filter { !known.contains($0) }
            guard !new.isEmpty else { return nil }
            return "“\(group.name)” in this project's library stays as it is. \(new.count == 1 ? "One linked object uses" : "\(new.count) linked objects use") another version of it."
        }
    }

    // MARK: - Coming from another project

    /// A scene in which one plain box uses the group, for its picture and to find what comes along with it.
    func wearing(group id: NodeGroupID, dressed: Bool) throws -> (scene: DocumentSnapshot, host: ObjectID, graph: GeometryNodeGraph) {
        let groups = GeometryNodeGraph(groups: geometryGroupSource()).groupsNeeded(by: id)
        guard let group = groups.last else { throw LibraryError("This group is no longer in its project.") }
        let mesh = MeshHandle.cube(size: SIMD3(2, 1.4, 1.6))
        let clay = MaterialResource(name: "Clay", baseColorFactor: SIMD4(0.80, 0.52, 0.38, 1), metallicFactor: 0, roughnessFactor: 0.6)
        let object = SceneObject(name: group.name, collectionID: rootCollectionID,
                                 kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [dressed ? clay.id : nil])))
        var scene = self
        scene.meshes[mesh.meshID] = mesh
        if dressed { scene.materials[clay.id] = clay }
        scene.objects[object.id] = object
        scene.objectOrder.append(object.id)
        scene.collections[rootCollectionID]?.objectIDs.append(object.id)
        let takesGeometry = group.incoming.contains { $0.type == .geometry }
        var graph = try scene.addingGeometryGroup(id, to: object.id, placement: takesGeometry ? .through : .replace, plainPath: true)
        graph.name = group.name
        guard case .mesh(var data) = object.kind else { throw LibraryError("“\(group.name)” could not be shown.") }
        data.geometryGraph = graph
        scene.objects[object.id]?.kind = .mesh(data)
        return (scene, object.id, graph)
    }

    /// The same group, as it came here before. What it reads has other identities here, so only the place of a reference counts.
    func arrived(_ groups: [GeometryNodeGroup]) -> NodeGroupID? {
        guard let id = groups.last?.id else { return nil }
        func plain(_ groups: [GeometryNodeGroup]) -> [GeometryNodeGroup] {
            let same = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2)).uuidString
            return GeometryNodeGraph(formatVersion: 2, groups: groups).followingReferences(object: { text, _ in text.isEmpty ? "" : same },
                                                                                           collection: { $0.isEmpty ? "" : same }).groups
        }
        let here = GeometryNodeGraph(groups: geometryGroups).groupsNeeded(by: id)
        guard !here.isEmpty, plain(here) == plain(groups) else { return nil }
        return id
    }

    /// Groups from another project, with new identities where this project has another version.
    func separating(_ groups: [GeometryNodeGroup]) -> (id: NodeGroupID, groups: [GeometryNodeGroup])? {
        let made = separatingGroups(of: [GeometryNodeGraph(using: groups)], from: objectOrder)[0]
        return made.nodes.first?.group.map { ($0, made.groups) }
    }
}
