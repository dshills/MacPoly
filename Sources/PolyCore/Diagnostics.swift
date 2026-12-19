import Foundation

public enum DiagnosticSeverity: String, Codable, Sendable, Hashable, CaseIterable {
    case info
    case warning
    case error
}

public struct DiagnosticItem: Sendable, Hashable, Codable, Identifiable {
    public let id: UUID
    public let code: String
    public let severity: DiagnosticSeverity
    public let message: String
    public let targetEntity: String?
    public let suggestedAction: String?
    public let rawDetails: String?

    public init(
        id: UUID = UUID(),
        code: String,
        severity: DiagnosticSeverity,
        message: String,
        targetEntity: String? = nil,
        suggestedAction: String? = nil,
        rawDetails: String? = nil
    ) {
        self.id = id
        self.code = code
        self.severity = severity
        self.message = message
        self.targetEntity = targetEntity
        self.suggestedAction = suggestedAction
        self.rawDetails = rawDetails
    }
}

public enum PolyCoreError: Error, Sendable, Equatable, LocalizedError {
    case readOnlyDocument
    case objectNotFound(ObjectID)
    case collectionNotFound(CollectionID)
    case meshNotFound(MeshID)
    case materialNotFound(MaterialID)
    case imageNotFound(ImageID)
    case clipNotFound(ClipID)
    case modifierNotFound(ModifierID)
    case keyframeNotFound(KeyID)
    case objectLocked(ObjectID)
    case duplicateIdentifier(String)
    case hierarchyCycle(objectID: ObjectID, proposedParentID: ObjectID)
    case invalidTransform(TransformError)
    case animatedReparentNotSupported(ObjectID)
    case stackDependentOperationRejected(ObjectID, reason: String)
    case resourceInUse(kind: String, id: String, userCount: Int)
    case invalidOperation(String)
    case geometryFailure(status: MeshStatus, message: String, diagnostics: [DiagnosticItem])
    case keyframeCollision(trackID: TrackID, tick: Int64)
    case scaleCrossesZero(trackID: TrackID)
    case invalidAnimationParameter(String)
    case invalidPreviewState(String)
    case staleRevision(expected: UInt64, actual: UInt64)
    case duplicateShortcut(shortcut: String, scope: String, existingCommandID: String)

    public var errorDescription: String? {
        switch self {
        case .readOnlyDocument:
            return "This document is open in read-only mode. Save a copy before editing."
        case .objectNotFound(let id):
            return "Object \(id.uuidString) was not found."
        case .collectionNotFound(let id):
            return "Collection \(id.uuidString) was not found."
        case .meshNotFound(let id):
            return "Mesh \(id.uuidString) was not found."
        case .materialNotFound(let id):
            return "Material \(id.uuidString) was not found."
        case .imageNotFound(let id):
            return "Image \(id.uuidString) was not found."
        case .clipNotFound(let id):
            return "Animation clip \(id.uuidString) was not found."
        case .modifierNotFound(let id):
            return "Modifier \(id.uuidString) was not found."
        case .keyframeNotFound(let id):
            return "Keyframe \(id.uuidString) was not found."
        case .objectLocked(let id):
            return "Object \(id.uuidString) is locked. Unlock the object or its collection to edit it."
        case .duplicateIdentifier(let desc):
            return "Duplicate identifier: \(desc)."
        case .hierarchyCycle(let obj, let parent):
            return "Cannot parent \(obj.uuidString) under \(parent.uuidString) because it would create a hierarchy cycle."
        case .invalidTransform(let err):
            return err.localizedDescription
        case .animatedReparentNotSupported(let id):
            return "Cannot reparent animated object \(id.uuidString) without baking its motion."
        case .stackDependentOperationRejected(let id, let reason):
            return "Operation rejected on \(id.uuidString): \(reason)"
        case .resourceInUse(let kind, let id, let count):
            return "\(kind) \(id) is still referenced by \(count) user(s). Reassign or remove references before deleting."
        case .invalidOperation(let msg):
            return msg
        case .geometryFailure(_, let msg, _):
            return msg
        case .keyframeCollision(_, let tick):
            return "A keyframe already exists at tick \(tick). Choose Replace to overwrite colliding keys."
        case .scaleCrossesZero:
            return "Animated scale keys cannot cross zero between keyframes."
        case .invalidAnimationParameter(let msg):
            return msg
        case .invalidPreviewState(let msg):
            return msg
        case .staleRevision(let expected, let actual):
            return "Operation targeted revision \(expected), but document is at revision \(actual)."
        case .duplicateShortcut(let shortcut, let scope, let existing):
            return "Shortcut \(shortcut) is already bound to '\(existing)' in scope '\(scope)'."
        }
    }
}
