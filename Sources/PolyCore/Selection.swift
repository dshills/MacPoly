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
