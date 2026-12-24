import PolyCore

/// The smoke solver behind the interface and the tools. Tests and pictures use a stand-in.
public struct VolumeService: Sendable {
    public typealias Bake = @Sendable (_ id: ObjectID, _ snapshot: DocumentSnapshot, _ progress: (Double) -> Void) throws -> VolumeBake

    public var status: @Sendable (ObjectID, DocumentSnapshot) -> VolumeRun.Status
    public var problems: @Sendable (ObjectID, DocumentSnapshot) -> [PhysicsProblem]
    public var bake: Bake
    /// How dense the gas is at these open sides of its box, compared with the densest gas of the frame. One number from 0 to 1 per
    /// baked frame, empty when it is not known. It may read every frame, so the answer should be kept.
    /// `live` does not know it yet, so the app shows no hint: ordinary plumes reached the sides too often for the measure tried first.
    public var atEdge: @Sendable (VolumeBake, Set<GasSettings.Side>) -> [Double] = { _, _ in [] }
    /// From here on a larger box is offered. Not final, like the measure itself.
    public static let mostAtEdge = 0.3

    public init(status: @escaping @Sendable (ObjectID, DocumentSnapshot) -> VolumeRun.Status,
                problems: @escaping @Sendable (ObjectID, DocumentSnapshot) -> [PhysicsProblem], bake: @escaping Bake) {
        self.status = status
        self.problems = problems
        self.bake = bake
    }

    public static let live = Self(status: { VolumeRun.status(of: $0, in: $1) }, problems: { VolumeRun.problems(of: $0, in: $1) },
                                  bake: { try VolumeRun.bake($0, in: $1, progress: $2) })

    /// Bakes away from the calling thread. Cancelling the calling task stops the solver.
    public func run(_ id: ObjectID, in snapshot: DocumentSnapshot, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> VolumeBake {
        let work = Task.detached(priority: .userInitiated) {
            let blocking = problems(id, snapshot).filter { !$0.isWarning }
            guard blocking.isEmpty else { throw PhysicsRefusal(problems: blocking, in: snapshot) }
            try Task.checkCancellation()
            let result = try bake(id, snapshot, progress)
            try Task.checkCancellation()
            return result
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }
}
