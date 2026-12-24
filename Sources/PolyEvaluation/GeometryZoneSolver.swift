import Foundation
import PolyCore

/// A simulation zone uses its authored integer step index. The mesh or
/// placement stream is immutable for this bake. Changed inputs receive a new
/// signature from the same interpreter that verifies resumed checkpoints.
public struct GeometryZoneSolver: SimulationSolver {
    public let identity: SimulationIdentity
    private let initial: GeometryFieldCheckpoint
    private let evaluate: @Sendable (Int, GeometryFieldCheckpoint?) throws -> GeometryFieldResult

    public init(program: GeometryFieldProgram, mesh: MeshHandle, domain: GeometryFieldDomain = .face,
                scene: GeometryNodeScene? = nil) throws {
        try self.init(program: program, domain: domain) { frame, resume in
            let context = GeometryFieldContext(mesh: mesh)
            context.lookups = GeometrySurfaceLookups(scene, maxTriangles: ModifierStackEvaluator.defaultMaxTriangles)
            return try GeometryFieldInterpreter.evaluate(program, context: context, domain: domain, frame: frame, resume: resume)
        }
    }

    /// Points as a graph makes them, which may lie on a curve.
    public init(program: GeometryFieldProgram, points: [EvaluatedPointInstance], scene: GeometryNodeScene? = nil) throws {
        try self.init(program: program, domain: .instance) { frame, resume in
            let context = try GeometryFieldContext(points: points)
            context.lookups = GeometrySurfaceLookups(scene, maxTriangles: ModifierStackEvaluator.defaultMaxTriangles)
            return try GeometryFieldInterpreter.evaluate(program, context: context, domain: .instance, frame: frame, resume: resume)
        }
    }

    public init(program: GeometryFieldProgram, positions: [SIMD3<Double>], ids: [UInt64],
                domain: GeometryFieldDomain = .instance) throws {
        try self.init(program: program, domain: domain) { frame, resume in
            try GeometryFieldInterpreter.evaluate(program, positions: positions, ids: ids, domain: domain,
                                                   frame: frame, resume: resume)
        }
    }

    private init(program: GeometryFieldProgram, domain: GeometryFieldDomain,
                 evaluate: @escaping @Sendable (Int, GeometryFieldCheckpoint?) throws -> GeometryFieldResult) throws {
        guard program.usesSimulation else { throw SimulationCacheError("Select a field with a simulation zone.") }
        let checkpoint = try evaluate(0, nil).checkpoint
        self.initial = checkpoint
        self.evaluate = evaluate
        self.identity = SimulationIdentity(solver: "geometry-zone.\(domain.rawValue)",
            topology: SimulationIdentity.hash(checkpoint.signature), settings: try SimulationIdentity.digest(program))
    }

    public func initialState() -> GeometryFieldCheckpoint { initial }

    public func step(_ state: inout GeometryFieldCheckpoint, clock: SimulationClock) throws {
        guard state.frame == clock.frame - 1 else { throw SimulationCacheError("Expected a consecutive geometry zone step.") }
        state = try evaluate(clock.frame, state).checkpoint
    }

    public func result(at state: GeometryFieldCheckpoint) throws -> GeometryFieldResult {
        try evaluate(state.frame,state)
    }
}
