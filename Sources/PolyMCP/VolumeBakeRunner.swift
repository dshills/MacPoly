import Foundation
import PolyCore
import PolyEvaluation
import Synchronization

/// Bakes smoke for the tools, one volume of a document at a time. Each call names its document, because another may come to the front.
public protocol VolumeBakeRunner: Sendable {
    /// Refuses with the reason, or starts. The task ends when the bake is stored, and throws when it is not.
    func start(_ id: ObjectID, in snapshot: DocumentSnapshot, onlyIfUnchanged: Bool) async throws -> Task<Void, any Error>
    func activity(of id: ObjectID, in document: DocumentID) async -> VolumeBakeActivity
    /// Stops a bake that this agent started. Any other is not theirs to stop.
    func cancel(_ id: ObjectID, in snapshot: DocumentSnapshot) async throws
}

public struct VolumeBakeActivity: Sendable, Equatable {
    /// From 0 to 1. Nil when this volume is not being baked.
    public var progress: Double?
    public var isByAgent: Bool
    /// True when it is finished and waits until the person lets the agent go on.
    public var isHeld: Bool
    /// Why the last bake stored nothing. Nil after a cancel and once it no longer matters.
    public var failure: String?

    public init(progress: Double? = nil, isByAgent: Bool = true, isHeld: Bool = false, failure: String? = nil) {
        self.progress = progress
        self.isByAgent = isByAgent
        self.isHeld = isHeld
        self.failure = failure
    }
}

/// A host with a window, where the person sees the same bake and can stop it.
public protocol VolumeBakeHost: MCPDocumentHost {
    var volumeBakes: any VolumeBakeRunner { get }
}

extension MCPToolError {
    public static let bakeCancelled = MCPToolError(code: "CANCELLED", message: "The bake was cancelled. Nothing changed.")
    public static let bakeOutdated = MCPToolError(code: "DOCUMENT_CHANGED", message: "The document changed during the bake. Nothing was applied. Run it again.")

    /// The bake is not lost, so an agent that waited for it is told where it stands.
    public static let bakeHeld = MCPToolError(
        code: "PERSON_IN_CONTROL", message: "The bake is finished. It is stored as soon as the person lets you go on. This is not a failure.",
        suggestedAction: "Call session_wait, then ask volume_bake status.")

    /// `other` started it. Nil when the agent that asks did.
    public static func bakeRunning(_ id: ObjectID, startedBy other: String?, in snapshot: DocumentSnapshot) -> MCPToolError {
        let name = snapshot.objects[id].map { "‘\($0.name)’" } ?? "Another volume"
        return MCPToolError(code: "BAKE_RUNNING", message: "\(name) is being baked now\(other.map { ", started by \($0)" } ?? ""). One bake runs at a time.",
                            suggestedAction: other == nil ? "Wait until volume_bake status shows no progress, or cancel it." : "Wait until volume_bake status shows no progress.")
    }
    public static func bakeNotRunning(_ id: ObjectID, in snapshot: DocumentSnapshot) -> MCPToolError {
        MCPToolError(code: "NOT_RUNNING", message: "‘\(snapshot.objects[id]?.name ?? "")’ is not being baked, so there is nothing to cancel.")
    }
    public static func bakeOfAnotherAgent(_ id: ObjectID, _ name: String, in snapshot: DocumentSnapshot) -> MCPToolError {
        MCPToolError(code: "ANOTHER_AGENT_IS_BUILDING", message: "\(name) started the bake of ‘\(snapshot.objects[id]?.name ?? "")’. Only \(name) or the person can cancel it.")
    }
    public static func bakeOfPerson(_ id: ObjectID, in snapshot: DocumentSnapshot) -> MCPToolError {
        MCPToolError(code: "STARTED_BY_PERSON", message: "The person started the bake of ‘\(snapshot.objects[id]?.name ?? "")’. Only they can cancel it, in the inspector.")
    }
}

/// Bakes for a host without a window.
final class VolumeBakeJobs: VolumeBakeRunner {
    private struct Job {
        let serial: Int, id: ObjectID, document: DocumentID
        let task: Task<Void, any Error>
        var progress = 0.0
    }
    private struct State {
        var serial = 0
        var job: Job?
        var failure: (id: ObjectID, document: DocumentID, text: String)?
    }
    private let state = Mutex(State())
    private let host: any MCPDocumentHost, service: VolumeService

    init(host: any MCPDocumentHost, service: VolumeService) { (self.host, self.service) = (host, service) }

    func start(_ id: ObjectID, in snapshot: DocumentSnapshot, onlyIfUnchanged: Bool) async throws -> Task<Void, any Error> {
        try state.withLock { state in
            if let other = state.job { throw MCPToolError.bakeRunning(other.id, startedBy: nil, in: snapshot) }
            state.serial += 1
            state.failure = nil
            let task = work(state.serial, on: id, in: snapshot, onlyIfUnchanged: onlyIfUnchanged)
            state.job = Job(serial: state.serial, id: id, document: snapshot.documentID, task: task)
            return task
        }
    }

    private func work(_ serial: Int, on id: ObjectID, in snapshot: DocumentSnapshot, onlyIfUnchanged: Bool) -> Task<Void, any Error> {
        let document = snapshot.documentID
        return Task { [self] in
            // A project that closes takes its bake with it.
            let watch = Task { [self] in
                while !Task.isCancelled {
                    if await host.readSnapshot().documentID != document { return stop(serial) }
                    try? await Task.sleep(for: .milliseconds(200))
                }
            }
            defer { watch.cancel() }
            do {
                let bake = try await service.run(id, in: snapshot) { [weak self] value in
                    self?.state.withLock { state in
                        guard let job = state.job, job.serial == serial, value.isFinite else { return }
                        state.job?.progress = min(max(value, job.progress), 1)
                    }
                }
                // Solving takes a while. A result must not land in another project, or on newer work when the caller waits for it.
                let now = await host.readSnapshot()
                guard now.documentID == document, !onlyIfUnchanged || now.revision == snapshot.revision else { throw MCPToolError.bakeOutdated }
                guard now.objects[id]?.volume?.needsBake == true else { throw MCPToolError.bakeOutdated }
                try Task.checkCancellation()
                let command = DocumentCommand.setVolumeBake(objectID: id, bake)
                _ = try await host.applyCommand(command, label: command.undoLabel)
                end(serial, failure: nil)
            } catch is CancellationError {
                end(serial, failure: nil)
                throw MCPToolError.bakeCancelled
            } catch {
                end(serial, failure: (error as? MCPToolError)?.message ?? error.localizedDescription)
                throw error
            }
        }
    }

    func activity(of id: ObjectID, in document: DocumentID) async -> VolumeBakeActivity {
        state.withLock { state in
            if let job = state.job, job.id == id, job.document == document { return .init(progress: job.progress) }
            guard let failure = state.failure, failure.id == id, failure.document == document else { return .init() }
            return .init(failure: failure.text)
        }
    }

    func cancel(_ id: ObjectID, in snapshot: DocumentSnapshot) async throws {
        let task = state.withLock { state in state.job.flatMap { $0.id == id && $0.document == snapshot.documentID ? $0.task : nil } }
        guard let task else { throw MCPToolError.bakeNotRunning(id, in: snapshot) }
        task.cancel()
        // The answer comes when the solver has stopped, so that another bake can start at once.
        _ = await task.result
    }

    private func stop(_ serial: Int) {
        state.withLock { state in
            if let job = state.job, job.serial == serial { job.task.cancel() }
        }
    }

    private func end(_ serial: Int, failure: String?) {
        state.withLock { state in
            guard let job = state.job, job.serial == serial else { return }
            state.job = nil
            state.failure = failure.map { (job.id, job.document, $0) }
        }
    }
}
