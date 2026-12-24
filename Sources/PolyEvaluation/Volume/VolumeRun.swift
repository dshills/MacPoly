import Foundation
import PolyCore

/// Bakes smoke and fire.
public enum VolumeRun {
    public enum Status: String, Hashable, Sendable {
        /// Fog, or an object without a volume.
        case notNeeded
        case neverBaked
        case current
        /// Something the bake depends on has changed. It still plays.
        case outOfDate
    }

    /// What a bake will take, known before it starts.
    public struct Estimate: Hashable, Sendable {
        public let dimensions: SIMD3<Int32>
        public let frameCount: Int
        /// When every part of the box holds smoke. Most bakes are much smaller.
        public let maximumBytes: Int
        /// What this bake may take: the limit of one bake, or what the project has room for once it replaces the old one.
        public let availableBytes: Int
        /// True when the project has less room than one bake may take.
        public let isLimitedByProject: Bool

        public var cellCount: Int { Int(dimensions.x) * Int(dimensions.y) * Int(dimensions.z) }
        public var surelyFits: Bool { maximumBytes <= availableBytes }
    }

    public static func estimate(of id: ObjectID, in snapshot: DocumentSnapshot) -> Estimate? {
        guard let volume = snapshot.objects[id]?.volume, let settings = volume.simulation, let dimensions = volume.dimensions else { return nil }
        let others = snapshot.volumeBytes - (snapshot.volumeBakes[id]?.byteCount ?? 0)
        let room = max(0, VolumeBake.maximumBytes - others)
        return Estimate(dimensions: dimensions, frameCount: settings.frameCount,
                        maximumBytes: 80 + settings.frameCount * (16 + VolumeBake.maximumFrameBytes(dimensions)),
                        availableBytes: min(room, VolumeBake.maximumBytesPerBake), isLimitedByProject: room < VolumeBake.maximumBytesPerBake)
    }

    /// Cheap enough to call when the document changes, on a background thread.
    public static func status(of id: ObjectID, in snapshot: DocumentSnapshot) -> Status {
        guard let volume = snapshot.objects[id]?.volume, volume.needsBake else { return .notNeeded }
        guard let bake = snapshot.volumeBakes[id] else { return .neverBaked }
        return (try? digest(of: id, in: snapshot)) == bake.inputs ? .current : .outOfDate
    }

    /// What stops a bake, or what an artist should know first. Missing emitters and obstacles are named.
    public static func problems(of id: ObjectID, in snapshot: DocumentSnapshot) -> [PhysicsProblem] {
        (try? VolumeSetup(id, in: snapshot))?.problems() ?? []
    }

    /// Solves every frame. Runs synchronously, stops when its task is cancelled and never changes the document:
    /// commit the result with `DocumentCommand.setVolumeBake`.
    /// - Parameter progress: From 0 to 1, on the calling thread.
    public static func bake(_ id: ObjectID, in snapshot: DocumentSnapshot, progress: (Double) -> Void = { _ in }) throws -> VolumeBake {
        try bake(id, in: snapshot, threads: ProcessInfo.processInfo.activeProcessorCount, progress: progress)
    }

    static func bake(_ id: ObjectID, in snapshot: DocumentSnapshot, threads: Int, progress: (Double) -> Void = { _ in }) throws -> VolumeBake {
        let setup = try VolumeSetup(id, in: snapshot)
        if let problem = setup.problems().first(where: { !$0.isWarning }) { throw SimulationCacheError(problem.text(in: snapshot)) }
        try Task.checkCancellation()
        return try VolumeSolver(setup, threads: threads).bake(inputs: setup.digest(), limit: estimate(of: id, in: snapshot)?.availableBytes ?? 0,
                                                              progress: progress)
    }

    /// Bakes away from the calling thread. Cancelling the calling task stops the solver.
    public static func run(_ id: ObjectID, in snapshot: DocumentSnapshot,
                           progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> VolumeBake {
        let work = Task.detached(priority: .userInitiated) { try bake(id, in: snapshot, progress: progress) }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    static func digest(of id: ObjectID, in snapshot: DocumentSnapshot) throws -> String { try VolumeSetup(id, in: snapshot).digest() }
}
