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
    case individualOrigins
    case cursor3D
    case activeElement
}

public enum TransformSpace: String, CaseIterable, Codable, Sendable, Hashable {
    case world
    case local
}

public enum ShadingMode: String, CaseIterable, Codable, Sendable, Hashable {
    case wireframe
    case solid
    case materialPreview
    case sceneLit
    case pathTraced
}

public struct SelectionState: Sendable, Hashable, Codable {
    public var mode: InteractionMode
    public var domain: ComponentDomain
    /// Ordered unique selected object IDs.
    public var selectedObjectIDs: [ObjectID]
    public var activeObjectID: ObjectID?
    public var selectedVertexIDs: Set<UInt64>
    public var selectedEdgeIDs: Set<UInt64>
    public var selectedFaceIDs: Set<UInt64>
    public var selectedCornerIDs: Set<UInt64>
    public var activeElementID: UInt64?
    public var cursor3D: SIMD3<Double>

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
        cursor3D: SIMD3<Double> = .zero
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
    }

    public mutating func clearComponentSelection() {
        selectedVertexIDs.removeAll()
        selectedEdgeIDs.removeAll()
        selectedFaceIDs.removeAll()
        selectedCornerIDs.removeAll()
        activeElementID = nil
    }

    public mutating func selectSingleObject(_ id: ObjectID) {
        selectedObjectIDs = [id]
        activeObjectID = id
        clearComponentSelection()
    }

    public mutating func prune(validObjectIDs: Set<ObjectID>) {
        selectedObjectIDs.removeAll { !validObjectIDs.contains($0) }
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
