import Foundation
import PolyCore

/// Something that stops physics from running, or that an artist should know first.
public struct PhysicsProblem: Hashable, Sendable {
    public var objectID: ObjectID?
    public var message: String
    /// A warning lets the run go ahead.
    public var isWarning: Bool

    public init(objectID: ObjectID? = nil, message: String, isWarning: Bool = false) {
        self.objectID = objectID
        self.message = message
        self.isWarning = isWarning
    }
}

/// Turns the physics settings of a document into keys and mesh motion.
public enum PhysicsRun {
    public enum Status: Hashable, Sendable {
        /// No enabled object can move.
        case empty
        case neverRun
        case current
        /// Something the run depends on has changed.
        case outOfDate
    }

    /// Cheap enough to call when the document changes, on a background thread.
    public static func status(of snapshot: DocumentSnapshot) -> Status { .empty }

    public static func problems(in snapshot: DocumentSnapshot) -> [PhysicsProblem] { [] }

    /// Solves every frame. Runs synchronously, stops when its task is cancelled and never changes the document:
    /// commit the result with `DocumentCommand.setPhysicsResult`. `sourceClipID` animates obstacles and bodies before
    /// their release. Nil uses the clip the last run started from, or the active clip.
    /// - Parameter progress: From 0 to 1, on the calling thread.
    public static func bake(_ snapshot: DocumentSnapshot, sourceClipID: ClipID? = nil,
                            progress: (Double) -> Void = { _ in }) throws -> PhysicsBake {
        throw SimulationCacheError("Physics is not available yet.")
    }
}
