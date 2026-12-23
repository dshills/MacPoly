import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage

/// Runs, inspects or removes physics in a saved project. The source is never changed: a run writes a new package.
public struct PhysicsProjectJob: Sendable, Equatable {
    public enum Operation: String, Codable, CaseIterable, Sendable { case run, status, remove }

    public struct Problem: Codable, Hashable, Sendable {
        public let object: String?
        public let objectID: String?
        public let message: String
        public let isWarning: Bool
    }

    public struct Report: Codable, Hashable, Sendable {
        public var kind = "physics"
        public let operation: Operation
        public let status: String
        public let startFrame, endFrame: Int
        public let rigid, obstacles, cloth, soft, joints: Int
        public let clipID, clipName: String?
        public let deformedObjects: Int
        public let problems: [Problem]
        public let elapsedSeconds: Double
    }

    public struct Outcome: Sendable {
        public let report: Report
        public let documentHash: String
    }

    public var operation: Operation
    public var source: URL
    /// Required for run and remove. Must not exist yet.
    public var output: URL?
    /// Replaces the frames of the scene and is saved with it.
    public var frames: ClosedRange<Int>?
    /// Name or UUID of the clip that animates obstacles and held bodies.
    public var clip: String?

    public init(operation: Operation, source: URL, output: URL? = nil, frames: ClosedRange<Int>? = nil, clip: String? = nil) {
        self.operation = operation
        self.source = source
        self.output = output
        self.frames = frames
        self.clip = clip
    }

    public func perform(with service: PhysicsService = .live, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Outcome {
        let began = ProcessInfo.processInfo.systemUptime
        let document = try PackageReader().read(at: source)
        var snapshot = document.snapshot
        if operation != .status {
            guard !document.requiresRepair else { throw SimulationCacheError("Repair the project before you change its physics.") }
            // Solving can take minutes, so find out first whether the result has a place to go.
            guard let output else { throw SimulationCacheError("Choose a new project to write.") }
            let files = FileManager.default
            guard !files.fileExists(atPath: output.path) else { throw POSIXError(.EEXIST) }
            guard files.fileExists(atPath: output.deletingLastPathComponent().path) else { throw POSIXError(.ENOENT) }
            func apply(_ command: DocumentCommand) throws {
                snapshot = try DocumentReducer.apply(command: command, to: snapshot, selection: SelectionState()).get().snapshot
            }
            if operation == .remove {
                guard snapshot.physics?.result != nil else { throw SimulationCacheError("This project has no physics result to remove.") }
                try apply(.setPhysicsResult(nil))
            } else {
                if let frames {
                    var world = snapshot.physics?.world ?? PhysicsWorld()
                    world.startFrame = frames.lowerBound
                    world.endFrame = frames.upperBound
                    try apply(.setScenePhysics(world: world, joints: snapshot.physics?.joints ?? []))
                }
                let sourceClipID = try clip.map { try PhysicsService.sourceClip($0, in: snapshot) }
                try apply(.setPhysicsResult(try await service.simulate(snapshot, sourceClipID: sourceClipID, progress: progress)))
            }
            try Task.checkCancellation()
            // Reads the new package back and compares it before it appears under its name.
            try PackageWriter().publishImport(snapshot, to: output)
        }
        let kinds = snapshot.objects.values.compactMap { $0.physics.flatMap { $0.isEnabled ? $0.kind : nil } }
        func count(_ kind: ObjectPhysics.Kind) -> Int { kinds.count { $0 == kind } }
        let world = snapshot.physics?.world ?? PhysicsWorld(), result = snapshot.physics?.result
        let report = Report(
            operation: operation, status: service.status(snapshot).code, startFrame: world.startFrame, endFrame: world.endFrame,
            rigid: count(.rigid), obstacles: count(.obstacle), cloth: count(.cloth), soft: count(.soft),
            joints: snapshot.physics?.joints.count ?? 0, clipID: result?.clipID.uuidString,
            clipName: result.flatMap { snapshot.clips[$0.clipID]?.name }, deformedObjects: snapshot.meshMotions.count,
            problems: service.problems(snapshot).map { problem in
                Problem(object: problem.objectID.flatMap { snapshot.objects[$0]?.name }, objectID: problem.objectID?.uuidString,
                        message: problem.message, isWarning: problem.isWarning)
            },
            elapsedSeconds: ProcessInfo.processInfo.systemUptime - began)
        return Outcome(report: report, documentHash: snapshot.semanticHash())
    }
}
