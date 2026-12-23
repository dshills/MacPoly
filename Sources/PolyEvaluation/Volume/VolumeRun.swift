import CryptoKit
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
        /// What the project has room for once this bake replaces the old one.
        public let availableBytes: Int

        public var cellCount: Int { Int(dimensions.x) * Int(dimensions.y) * Int(dimensions.z) }
        public var surelyFits: Bool { maximumBytes <= availableBytes }
    }

    public static func estimate(of id: ObjectID, in snapshot: DocumentSnapshot) -> Estimate? {
        guard let volume = snapshot.objects[id]?.volume, let settings = volume.simulation, let dimensions = volume.dimensions else { return nil }
        let others = snapshot.volumeBytes - (snapshot.volumeBakes[id]?.byteCount ?? 0)
        return Estimate(dimensions: dimensions, frameCount: settings.frameCount,
                        maximumBytes: 80 + settings.frameCount * (16 + VolumeBake.maximumFrameBytes(dimensions)),
                        availableBytes: max(0, VolumeBake.maximumBytes - others))
    }

    /// Cheap enough to call when the document changes, on a background thread.
    public static func status(of id: ObjectID, in snapshot: DocumentSnapshot) -> Status {
        guard let volume = snapshot.objects[id]?.volume, volume.needsBake else { return .notNeeded }
        guard let bake = snapshot.volumeBakes[id] else { return .neverBaked }
        return (try? digest(of: id, in: snapshot)) == bake.inputs ? .current : .outOfDate
    }

    /// What stops a bake, or what an artist should know first. Missing emitters and obstacles are named.
    public static func problems(of id: ObjectID, in snapshot: DocumentSnapshot) -> [PhysicsProblem] {
        guard let settings = snapshot.objects[id]?.volume?.simulation else { return [] }
        var result = [PhysicsProblem]()
        for (source, name, word) in settings.emitters.filter(\.isEnabled).map({ ($0.objectID, $0.name, "emitter") })
            + settings.obstacles.filter(\.isEnabled).map({ ($0.objectID, $0.name, "obstacle") }) where snapshot.objects[source] == nil {
            result.append(.init(objectID: id, message: "The \(word) \(name.map { "‘\($0)’" } ?? "of this volume") is missing. Remove it from the list, or pick another object."))
        }
        if !settings.emitters.contains(where: \.isEnabled) { result.append(.init(objectID: id, message: "Nothing gives off smoke yet. Pick a mesh as an emitter.")) }
        return result
    }

    /// Solves every frame. Runs synchronously, stops when its task is cancelled and never changes the document:
    /// commit the result with `DocumentCommand.setVolumeBake`.
    /// - Parameter progress: From 0 to 1, on the calling thread.
    public static func bake(_ id: ObjectID, in snapshot: DocumentSnapshot, progress: (Double) -> Void = { _ in }) throws -> VolumeBake {
        if let problem = problems(of: id, in: snapshot).first(where: { !$0.isWarning }) { throw SimulationCacheError(problem.text(in: snapshot)) }
        throw SimulationCacheError("Smoke cannot be baked yet in this version.")
    }

    /// Bakes away from the calling thread. Cancelling the calling task stops the solver.
    public static func run(_ id: ObjectID, in snapshot: DocumentSnapshot,
                           progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> VolumeBake {
        let work = Task.detached(priority: .userInitiated) { try bake(id, in: snapshot, progress: progress) }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    static func digest(of id: ObjectID, in snapshot: DocumentSnapshot) throws -> String {
        guard let volume = snapshot.objects[id]?.volume, let settings = volume.simulation else { throw SimulationCacheError("This object has no smoke.") }
        return SHA256.hash(data: try SimulationIdentity.encode(settings) + SimulationIdentity.encode(volume.size)).hexText
    }
}
