import Foundation
import PolyCore

/// Solving particles and breaking objects, as the interface and the MCP tools use them. Tests put stand-ins here.
public struct EffectsService: Sendable {
    public var shatter: @Sendable (DocumentSnapshot, ObjectID, ShatterSettings) throws -> ShatterResult
    public var particles: @Sendable (DocumentSnapshot, _ clip: ClipID?, _ emitter: ObjectID, _ tick: Int64) throws -> ParticleFrame
    public var progress: @Sendable (DocumentID) -> [ParticleStore.Progress]
    public var cancel: @Sendable (DocumentID) -> Void
    public var resume: @Sendable (DocumentID) -> Void
    public var stand: @Sendable (ShatterGroup, DocumentSnapshot) throws -> ShatterFooting? = { try Shatter.footing(of: $0, in: $1) }

    public init(shatter: @escaping @Sendable (DocumentSnapshot, ObjectID, ShatterSettings) throws -> ShatterResult,
                particles: @escaping @Sendable (DocumentSnapshot, ClipID?, ObjectID, Int64) throws -> ParticleFrame,
                progress: @escaping @Sendable (DocumentID) -> [ParticleStore.Progress] = { _ in [] },
                cancel: @escaping @Sendable (DocumentID) -> Void = { _ in }, resume: @escaping @Sendable (DocumentID) -> Void = { _ in }) {
        self.shatter = shatter
        self.particles = particles
        self.progress = progress
        self.cancel = cancel
        self.resume = resume
    }

    public static let live = Self(shatter: { try Shatter.result($0, object: $1, settings: $2) },
                                  particles: { try ParticleStore.shared.frame($0, clipID: $1, emitter: $2, tick: $3, waits: true) },
                                  progress: { ParticleStore.shared.progress(of: $0) }, cancel: { ParticleStore.shared.cancel($0) },
                                  resume: { ParticleStore.shared.resume($0) })

    /// Breaks an object away from the calling thread. Cancelling the calling task stops it.
    public func pieces(of id: ObjectID, in snapshot: DocumentSnapshot, settings: ShatterSettings) async throws -> ShatterResult {
        try await Self.away { try shatter(snapshot, id, settings) }
    }

    /// What pieces need to carry themselves, worked out away from the calling thread. Nil when that cannot be told.
    public func footing(of group: ShatterGroup, in snapshot: DocumentSnapshot) async -> ShatterFooting? {
        (try? await Self.away { try stand(group, snapshot) }) ?? nil
    }

    /// The particles of one emitter at a moment, solved away from the calling thread.
    public func frame(of emitter: ObjectID, in snapshot: DocumentSnapshot, clip: ClipID?, tick: Int64) async throws -> ParticleFrame {
        try await Self.away { try particles(snapshot, clip, emitter, tick) }
    }

    private static func away<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        let task = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let value = try work()
            try Task.checkCancellation()
            return value
        }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }
}
