import Foundation
import PolyCore

/// What the MCP server and the command line need of the physics engine. Tests put a small bake in its place.
public struct PhysicsService: Sendable {
    public typealias Bake = @Sendable (_ snapshot: DocumentSnapshot, _ sourceClipID: ClipID?, _ progress: (Double) -> Void) throws -> PhysicsBake

    public var status: @Sendable (DocumentSnapshot) -> PhysicsRun.Status
    public var problems: @Sendable (DocumentSnapshot) -> [PhysicsProblem]
    public var bake: Bake

    public init(status: @escaping @Sendable (DocumentSnapshot) -> PhysicsRun.Status,
                problems: @escaping @Sendable (DocumentSnapshot) -> [PhysicsProblem], bake: @escaping Bake) {
        self.status = status
        self.problems = problems
        self.bake = bake
    }

    public static let live = Self(status: { PhysicsRun.status(of: $0) }, problems: { PhysicsRun.problems(in: $0) },
                                  bake: { try PhysicsRun.bake($0, sourceClipID: $1, progress: $2) })

    /// Solves away from the calling thread. Cancelling the calling task stops the solver.
    public func simulate(_ snapshot: DocumentSnapshot, sourceClipID: ClipID? = nil,
                         progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> PhysicsBake {
        let work = Task.detached(priority: .userInitiated) {
            let blocking = problems(snapshot).filter { !$0.isWarning }
            guard blocking.isEmpty else { throw PhysicsRefusal(problems: blocking, in: snapshot) }
            guard status(snapshot) != .empty else {
                throw SimulationCacheError("Nothing in this scene can move. Give an object physics as rigid, cloth or soft first.")
            }
            try Task.checkCancellation()
            let result = try bake(snapshot, sourceClipID, progress)
            try Task.checkCancellation()
            return result
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    /// A clip to start from, by unique name or UUID. The clip that physics wrote itself is refused.
    public static func sourceClip(_ query: String, in snapshot: DocumentSnapshot) throws -> ClipID {
        let matches: [ClipID]
        if let id = ClipID(uuidString: query), snapshot.clips[id] != nil {
            matches = [id]
        } else {
            matches = snapshot.clips.values.filter { $0.name == query }.map(\.id)
        }
        guard matches.count == 1, let id = matches.first else {
            throw SimulationCacheError(matches.isEmpty ? "There is no clip called ‘\(query)’."
                                                       : "\(matches.count) clips are called ‘\(query)’. Use the clip's UUID.")
        }
        guard id != snapshot.physics?.result?.clipID else {
            throw SimulationCacheError("‘\(query)’ is the physics result itself. Choose the clip that animates the scene before physics.")
        }
        return id
    }
}

/// Problems that keep a run from starting, each with the name of its object.
public struct PhysicsRefusal: LocalizedError, Sendable {
    public let problems: [PhysicsProblem]
    public let errorDescription: String?

    public init(problems: [PhysicsProblem], in snapshot: DocumentSnapshot) {
        self.problems = problems
        errorDescription = problems.map { $0.text(in: snapshot) }.joined(separator: " ")
    }
}

extension PhysicsProblem {
    /// The message with the object's name in front, unless the message already has it.
    public func text(in snapshot: DocumentSnapshot) -> String {
        guard let name = objectID.flatMap({ snapshot.objects[$0]?.name }), !message.contains("‘\(name)’") else { return message }
        return "‘\(name)’: " + message
    }
}

extension PhysicsRun.Status {
    /// The word that tools and the command line print.
    public var code: String {
        switch self {
        case .empty: "empty"
        case .neverRun: "neverRun"
        case .current: "current"
        case .outOfDate: "outOfDate"
        }
    }
}
