import Foundation
import simd

public enum WorkspaceKind: String, CaseIterable, Codable, Sendable, Hashable {
    case model
    case sculpt
    case uvMaterials
    case animate
    case render

    public var displayName: String {
        switch self {
        case .model: return "Model"
        case .sculpt: return "Sculpt"
        case .uvMaterials: return "UV & Materials"
        case .animate: return "Animate"
        case .render: return "Render"
        }
    }
}

public enum InteractionMode: String, CaseIterable, Codable, Sendable, Hashable {
    case object
    case edit
    case sculpt
}

public enum ComponentDomain: String, CaseIterable, Codable, Sendable, Hashable {
    case vertex
    case edge
    case face
}

public enum PivotMode: String, CaseIterable, Codable, Sendable, Hashable {
    case median
    /// The middle of the box around the selection.
    case bounds
    case individualOrigins
    case cursor3D
    case activeElement
}

public enum TransformSpace: String, CaseIterable, Codable, Sendable, Hashable {
    case world
    case local
    case parent
    /// Along the selected surface: Z points out of it.
    case normal
    case view
    case cursor
    case custom
}

public enum ShadingMode: String, CaseIterable, Codable, Sendable, Hashable {
    case wireframe
    case solid
    case materialPreview
    case sceneLit
    case pathTraced
}

/// Mesh-local IDs are only meaningful together with the object whose cage owns them.
public struct MeshComponentSelection: Sendable, Hashable, Codable {
    public var vertices: Set<UInt64> = []
    public var edges: Set<UInt64> = []
    public var faces: Set<UInt64> = []
    public var corners: Set<UInt64> = []
    public var active: UInt64?

    public init() {}

    public subscript(domain: ComponentDomain) -> Set<UInt64> {
        get {
            switch domain {
            case .vertex: return vertices
            case .edge: return edges
            case .face: return faces
            }
        }
        set {
            switch domain {
            case .vertex: vertices = newValue
            case .edge: edges = newValue
            case .face: faces = newValue
            }
        }
    }
}

public struct SelectionState: Sendable, Hashable, Codable {
    public var mode: InteractionMode {
        didSet { if mode != .object { activePlacementID = nil } }
    }
    public var domain: ComponentDomain
    /// Ordered unique selected object IDs.
    public var selectedObjectIDs: [ObjectID] {
        didSet { if selectedObjectIDs != oldValue { activePlacementID = nil } }
    }
    public var activeObjectID: ObjectID? {
        didSet { if activeObjectID != oldValue { activePlacementID = nil } }
    }
    /// Stable graph element ID scoped to the active object. Never a frame-local GPU pick ID.
    public var activePlacementID: UInt64?
    public var selectedVertexIDs: Set<UInt64>
    public var selectedEdgeIDs: Set<UInt64>
    public var selectedFaceIDs: Set<UInt64>
    public var selectedCornerIDs: Set<UInt64>
    public var activeElementID: UInt64?
    /// Keep the active object's existing fields for older snapshots and tools.
    private var otherComponents: [ObjectID: MeshComponentSelection]?
    /// A point the user placed, which the interface calls the anchor.
    public var cursor3D: SIMD3<Double>
    /// Its directions. Nil follows the world.
    public var cursorRotation: Quatd?

    public init(
        mode: InteractionMode = .object,
        domain: ComponentDomain = .face,
        selectedObjectIDs: [ObjectID] = [],
        activeObjectID: ObjectID? = nil,
        selectedVertexIDs: Set<UInt64> = [],
        selectedEdgeIDs: Set<UInt64> = [],
        selectedFaceIDs: Set<UInt64> = [],
        selectedCornerIDs: Set<UInt64> = [],
        activeElementID: UInt64? = nil,
        cursor3D: SIMD3<Double> = .zero,
        activePlacementID: UInt64? = nil
    ) {
        self.mode = mode
        self.domain = domain
        self.selectedObjectIDs = selectedObjectIDs
        self.activeObjectID = activeObjectID
        self.selectedVertexIDs = selectedVertexIDs
        self.selectedEdgeIDs = selectedEdgeIDs
        self.selectedFaceIDs = selectedFaceIDs
        self.selectedCornerIDs = selectedCornerIDs
        self.activeElementID = activeElementID
        self.cursor3D = cursor3D
        self.activePlacementID = mode == .object && activeObjectID != nil ? activePlacementID : nil
    }

    public func components(for object: ObjectID) -> MeshComponentSelection {
        guard object == activeObjectID else { return otherComponents?[object] ?? MeshComponentSelection() }
        var result = MeshComponentSelection()
        result.vertices = selectedVertexIDs
        result.edges = selectedEdgeIDs
        result.faces = selectedFaceIDs
        result.corners = selectedCornerIDs
        result.active = activeElementID
        return result
    }

    public mutating func setComponents(_ value: MeshComponentSelection, for object: ObjectID) {
        if object == activeObjectID {
            selectedVertexIDs = value.vertices
            selectedEdgeIDs = value.edges
            selectedFaceIDs = value.faces
            selectedCornerIDs = value.corners
            activeElementID = value.active
        } else if selectedObjectIDs.contains(object) {
            if otherComponents == nil { otherComponents = [:] }
            otherComponents?[object] = value
        }
    }

    public mutating func focusComponents(on object: ObjectID) {
        guard object != activeObjectID, selectedObjectIDs.contains(object) else { return }
        let next = otherComponents?.removeValue(forKey: object) ?? MeshComponentSelection()
        let oldID = activeObjectID
        let old = oldID.map { components(for: $0) }
        activeObjectID = object
        if let oldID, let old { setComponents(old, for: oldID) }
        setComponents(next, for: object)
    }

    /// Resolve every cage before publishing a replacement selection.
    public mutating func selectTopology(_ query: MeshTopologyQuery, in scene: DocumentSnapshot, extend: Bool = false) throws {
        guard mode == .edit, !selectedObjectIDs.isEmpty else {
            throw PolyCoreError.invalidOperation("Enter mesh edit mode to select by topology.")
        }
        var next = self
        next.domain = query.domain
        for object in selectedObjectIDs {
            guard let id = scene.objects[object]?.kind.meshData?.meshID, let mesh = scene.meshes[id],
                  !scene.effectiveLocked(objectID: object),
                  scene.effectiveViewportVisible(objectID: object) else {
                throw PolyCoreError.invalidOperation("Select visible, unlocked meshes.")
            }
            guard scene.geometrySources[id] == nil else {
                throw PolyCoreError.invalidOperation("Curves have points, not vertices, edges or faces. Convert the curve to a mesh first.")
            }
            let matches = try mesh.selectTopology(query)
            var group = MeshComponentSelection()
            group[query.domain] = Set(matches)
            if extend && query.domain == domain { group[domain].formUnion(components(for: object)[domain]) }
            group.active = matches.first ?? group[query.domain].min()
            next.setComponents(group, for: object)
        }
        self = next
    }

    public func componentCount(in domain: ComponentDomain) -> Int {
        let count: Int
        switch domain {
        case .vertex: count = selectedVertexIDs.count
        case .edge: count = selectedEdgeIDs.count
        case .face: count = selectedFaceIDs.count
        }
        return selectedObjectIDs.reduce(count) { $0 + (otherComponents?[$1]?[domain].count ?? 0) }
    }

    public var totalComponentCount: Int { componentCount(in: domain) }

    /// Linked instances share their mesh. Give one cage ownership, preferring the
    /// active instance for world-space conversion and filtering hidden/locked meshes.
    public mutating func beginMeshEditing(in snapshot: DocumentSnapshot) throws {
        guard let active = activeObjectID, let data = snapshot.objects[active]?.kind.meshData,
              snapshot.effectiveViewportVisible(objectID: active), !snapshot.effectiveLocked(objectID: active)
        else { throw PolyCoreError.invalidOperation("Select an unlocked visible mesh to edit.") }
        guard snapshot.geometrySources[data.meshID] == nil else {
            throw PolyCoreError.invalidOperation("Convert an editable curve or text copy to mesh before baking or editing its vertices.")
        }
        var seen: Set<MeshID> = [data.meshID]
        let others = selectedObjectIDs.filter { id in
            guard let meshID = snapshot.objects[id]?.kind.meshData?.meshID,
                  snapshot.geometrySources[meshID] == nil,
                  snapshot.effectiveViewportVisible(objectID: id), !snapshot.effectiveLocked(objectID: id)
            else { return false }
            return seen.insert(meshID).inserted
        }
        mode = .edit
        selectedObjectIDs = others + [active]
        clearComponentSelection()
    }

    /// Edit mode on the points of the active curve object. The points themselves are chosen by the canvas tool.
    public mutating func beginCurveEditing(in snapshot: DocumentSnapshot) throws {
        guard let active = activeObjectID, snapshot.curveSource(for: active) != nil,
              snapshot.effectiveViewportVisible(objectID: active), !snapshot.effectiveLocked(objectID: active)
        else { throw PolyCoreError.invalidOperation("Select an unlocked visible curve to edit.") }
        mode = .edit
        selectedObjectIDs = [active]
        clearComponentSelection()
    }

    public mutating func selectAllComponents(in snapshot: DocumentSnapshot, invert: Bool = false) {
        for id in selectedObjectIDs {
            guard let meshID = snapshot.objects[id]?.kind.meshData?.meshID, let mesh = snapshot.meshes[meshID] else { continue }
            var selected = components(for: id)
            let all: Set<UInt64>
            switch domain {
            case .vertex: all = Set(mesh.vertices.map(\.id))
            case .edge: all = Set(mesh.edges.map(\.id))
            case .face: all = Set(mesh.faces.map(\.id))
            }
            selected[domain] = invert ? all.subtracting(selected[domain]) : all
            selected.active = selected[domain].min()
            setComponents(selected, for: id)
        }
    }

    /// Edits these vertices and nothing else. Vertices that the mesh no longer has are left out, and without any
    /// vertex left the selection stays as it was.
    @discardableResult
    public mutating func selectVertices(_ vertices: some Sequence<UInt64>, of object: ObjectID, in snapshot: DocumentSnapshot) -> Bool {
        guard mode == .edit, object == activeObjectID, let id = snapshot.objects[object]?.kind.meshData?.meshID,
              let mesh = snapshot.meshes[id] else { return false }
        let found = Set(vertices).intersection(mesh.vertices.lazy.map(\.id))
        guard !found.isEmpty else { return false }
        clearComponentSelection()
        domain = .vertex
        selectedVertexIDs = found
        activeElementID = found.min()
        return true
    }

    public mutating func clearComponentSelection() {
        otherComponents = nil
        selectedVertexIDs.removeAll()
        selectedEdgeIDs.removeAll()
        selectedFaceIDs.removeAll()
        selectedCornerIDs.removeAll()
        activeElementID = nil
    }

    public mutating func selectSingleObject(_ id: ObjectID) {
        activePlacementID = nil
        selectedObjectIDs = [id]
        activeObjectID = id
        clearComponentSelection()
    }

    public mutating func prune(validObjectIDs: Set<ObjectID>) {
        selectedObjectIDs.removeAll { !validObjectIDs.contains($0) }
        otherComponents = otherComponents?.filter { validObjectIDs.contains($0.key) }
        if otherComponents?.isEmpty == true { otherComponents = nil }
        if let active = activeObjectID, !validObjectIDs.contains(active) {
            activeObjectID = selectedObjectIDs.last
            if mode != .object {
                mode = .object
                clearComponentSelection()
            }
        }
    }

    public var activeComponentCount: Int {
        switch domain {
        case .vertex: return selectedVertexIDs.count
        case .edge: return selectedEdgeIDs.count
        case .face: return selectedFaceIDs.count
        }
    }
}

extension SelectionState {
    /// Reflect the current domain in each editable cage's local origin plane (X, Y, Z).
    /// Replacement drops unmatched elements. Extend retains the original active element.
    public mutating func selectMirror(in snapshot: DocumentSnapshot, axis: Int, extend: Bool,
                                      broker: ResourceBroker = .shared) throws {
        guard (0...2).contains(axis) else {
            throw PolyCoreError.invalidOperation("Choose X, Y or Z for Select Mirror.")
        }
        guard mode == .edit, let activeObjectID, selectedObjectIDs.contains(activeObjectID),
              totalComponentCount > 0 else {
            throw PolyCoreError.invalidOperation("Select vertices, edges or faces in Edit Mode.")
        }

        var next = self
        next.clearComponentSelection()
        var seen = Set<MeshID>()
        for object in selectedObjectIDs {
            guard let id = snapshot.objects[object]?.kind.meshData?.meshID, let mesh = snapshot.meshes[id],
                  snapshot.geometrySources[id] == nil, !mesh.isReadOnlyPreview,
                  snapshot.effectiveViewportVisible(objectID: object), !snapshot.effectiveLocked(objectID: object),
                  seen.insert(id).inserted else {
                throw PolyCoreError.invalidOperation("Select visible, unlocked meshes with one edit object per mesh.")
            }
            let source = components(for: object)
            let ids = source[domain]
            guard !ids.isEmpty else { continue }
            // Bound the spatial index, reciprocal pairs and topology keys before allocation.
            let scratch = mesh.vertexCount * 384 + (domain == .vertex ? 0 : mesh.cornerCount * 192)
                + (mesh.hasHiddenFaces ? mesh.cornerCount * 96 : 0)
            let lease = try broker.acquire(.init(cpuScratchBytes: scratch), documentID: snapshot.documentID)
            defer { lease.release() }
            let shown = snapshot.sculpts[id] == nil ? mesh.visibleComponents()?[domain] : nil
            if let shown, !ids.isSubset(of: shown) {
                throw PolyCoreError.invalidOperation("Select visible components of the current mesh.")
            }
            var matches = try mesh.mirroredElements(ids, domain: domain, axis: axis)
            if let shown { matches = matches.filter { shown.contains($0.value) } }
            var group = MeshComponentSelection()
            group[domain] = extend ? ids.union(matches.values) : Set(matches.values)
            if let active = source.active, ids.contains(active) {
                group.active = extend ? active : matches[active]
            }
            if group.active == nil { group.active = group[domain].min() }
            next.setComponents(group, for: object)
        }
        self = next
    }
}

private extension MeshHandle {
    /// Exact reflections (including points on the plane) take priority. Allow small
    /// coordinate noise in local units, but never break ties by storage order.
    /// Only reciprocal pairs survive, including when two sources share one target.
    func mirrorVertexPairs(axis: Int) throws -> [UInt64: UInt64] {
        let tolerance = 0.00002
        let records = vertices
        guard records.count <= Int32.max else {
            throw PolyCoreError.invalidOperation("This mesh has too many vertices to index for Select Mirror.")
        }
        var exact = [SIMD3<Double>: Int](minimumCapacity: records.count)
        for (i, vertex) in records.enumerated() {
            let point = SIMD3<Double>(pgVec3d: vertex.position)
            guard point.isFinite else {
                throw PolyCoreError.invalidOperation("Select Mirror requires finite mesh coordinates.")
            }
            // A negative index marks coincident vertices or multiple nearby matches.
            if exact.updateValue(i, forKey: point) != nil { exact[point] = -1 }
        }

        // Regular grids need only the hash table. Build the spatial index once
        // on the first inexact lookup, using one sample per distinct position.
        var grid: PointGrid?
        var candidates = [UInt64: UInt64](minimumCapacity: exact.count)
        for (point, i) in exact where i >= 0 {
            var target = point
            target[axis].negate()
            var match = exact[target]
            if match == nil {
                if grid == nil { grid = PointGrid(Array(exact.keys), cell: tolerance) }
                if let grid {
                    grid.within(tolerance, of: target) { index, _ in
                        match = match == nil ? exact[grid.points[index]] : -1
                    }
                }
            }
            if let j = match, j >= 0 { candidates[records[i].id] = records[j].id }
        }
        return candidates.filter { candidates[$0.value] == $0.key }
    }

    func mirroredElements(_ ids: Set<UInt64>, domain: ComponentDomain, axis: Int) throws -> [UInt64: UInt64] {
        let pairs = try mirrorVertexPairs(axis: axis)
        let stale = PolyCoreError.invalidOperation("The selection contains elements that no longer exist.")
        if domain == .vertex {
            guard ids.isSubset(of: vertices.lazy.map(\.id)) else { throw stale }
            return pairs.filter { ids.contains($0.key) }
        }

        // A valid face visits each vertex once. Start at the smallest ID and
        // choose a canonical direction so winding and loop rotation don't matter.
        // This also orders an edge's two endpoints. Work is linear in corners.
        func key(_ loop: [UInt64]) -> [UInt64] {
            let n = loop.count
            if n == 2 { return loop[0] < loop[1] ? loop : [loop[1], loop[0]] }
            let start = loop.indices.min { loop[$0] < loop[$1] }!
            let forward = loop[(start + 1) % n] <= loop[(start + n - 1) % n]
            return (0..<n).map { loop[(start + (forward ? $0 : n - $0)) % n] }
        }
        var index = [[UInt64]: UInt64]()
        var ambiguous = Set<UInt64>()
        var wanted = [UInt64: [UInt64]]()
        var found = 0
        func visit(_ id: UInt64, _ loop: [UInt64]) {
            let original = key(loop)
            if let previous = index.updateValue(id, forKey: original) {
                ambiguous.insert(previous)
                ambiguous.insert(id)
            }
            guard ids.contains(id) else { return }
            found += 1
            let reflected = loop.compactMap { pairs[$0] }
            if reflected.count == loop.count { wanted[id] = key(reflected) }
        }
        if domain == .edge {
            for edge in edges { visit(edge.id, [edge.v0, edge.v1]) }
        } else {
            let buffer = corners
            for face in faces {
                let start = Int(face.cornerStart), end = start + Int(face.cornerCount)
                guard face.cornerCount >= 3, end <= buffer.count else {
                    throw PolyCoreError.invalidOperation("A face has invalid corners.")
                }
                visit(face.id, buffer[start..<end].map(\.vertexID))
            }
        }
        guard found == ids.count else { throw stale }
        var result = [UInt64: UInt64]()
        for (id, target) in wanted where !ambiguous.contains(id) {
            if let match = index[target], !ambiguous.contains(match) { result[id] = match }
        }
        return result
    }
}
