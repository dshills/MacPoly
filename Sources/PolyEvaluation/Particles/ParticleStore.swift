import Foundation
import PolyCore
import simd

/// How an evaluator shows particles.
public enum ParticlePlayback: Sendable {
    /// Solve up to the frame first. Renders, exports and everything else that must be exact.
    case waits
    /// Never wait: show the nearest solved frame and go on solving in the background. For the canvas.
    case nearest
    /// Leave particles out, for work that only needs the meshes.
    case hidden
}

/// The particles of one emitter at one moment.
public struct ParticleFrame: Sendable {
    public enum Source: Hashable, Sendable {
        case ball
        /// The evaluated mesh of this object, with its materials.
        case object(ObjectID)
    }

    public struct Group: Sendable {
        public var source: Source
        /// Relative to `anchor`, in world directions. `stableID` belongs to a particle for its whole life.
        public var placements: [RenderPlacement]

        public init(source: Source, placements: [RenderPlacement]) {
            self.source = source
            self.placements = placements
        }
    }

    public var groups: [Group]
    /// World space. The same for every frame, so that single precision serves far from the origin as well.
    public var anchor: SIMD3<Double>
    /// False while a nearby frame stands in for the one that was asked for.
    public var isExact: Bool

    public init(groups: [Group] = [], anchor: SIMD3<Double> = .zero, isExact: Bool = true) {
        self.groups = groups
        self.anchor = anchor
        self.isExact = isExact
    }

    public var count: Int { groups.reduce(0) { $0 + $1.placements.count } }
}

/// Solves particles when they are needed and keeps what it solved. Results are found by a digest of everything
/// they depend on, so an edit, an undo and a reopened document all find the right ones.
public final class ParticleStore: Sendable {
    public static let shared = ParticleStore()

    /// Posted on the main queue while frames are being solved and when they are ready. The object is the store.
    public static let didChange = Notification.Name("com.macpoly.particles.didChange")

    public struct Progress: Hashable, Sendable {
        public var emitter: ObjectID
        /// From 0 to 1.
        public var fraction: Double
        public var isSolving: Bool
        /// Why the particles could not be solved.
        public var problem: String?

        public init(emitter: ObjectID, fraction: Double, isSolving: Bool, problem: String? = nil) {
            self.emitter = emitter
            self.fraction = fraction
            self.isSolving = isSolving
            self.problem = problem
        }
    }

    public init() {}

    /// The emitters of a document that were asked for last, ordered by ID.
    public func progress(of document: DocumentID) -> [Progress] { [] }

    /// Stops background solving for a document. What is already solved stays.
    public func cancel(_ document: DocumentID) {}

    /// - Parameter waits: Solves up to `tick` before returning. Otherwise returns at once with the nearest solved frame.
    public func frame(_ snapshot: DocumentSnapshot, clipID: ClipID?, emitter: ObjectID, tick: Int64, waits: Bool) throws -> ParticleFrame {
        throw SimulationCacheError("Particles cannot be solved in this version yet.")
    }
}
