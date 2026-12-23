import Foundation
import Observation
import PolyCore
import PolyEvaluation
import Synchronization

/// The document that physics reads and writes.
@MainActor
protocol PhysicsHost: AnyObject {
    /// The committed document, without a live preview.
    var physicsDocument: DocumentSnapshot { get }
    /// An open tool preview, during which nothing can be committed.
    var isPhysicsBlocked: Bool { get }
    /// Makes one undo step. False when the document refused it.
    func applyPhysics(_ command: DocumentCommand) -> Bool
    func playPhysics(_ clip: ClipID, from frame: Int)
}

/// Runs physics beside the interface. The inspector and the timeline of a document share one.
@MainActor
@Observable
final class PhysicsController {
    /// Set before the first use. Only pictures and tests change it.
    @ObservationIgnored var engine = PhysicsService.live
    private(set) var progress: Double?
    private(set) var failure: PhysicsFailure?
    private(set) var status = PhysicsRun.Status.empty
    /// What the engine would say about the scene right now, warnings included.
    private(set) var problems = [PhysicsProblem]()
    /// The joint whose settings are open.
    var selectedJoint: UUID?

    @ObservationIgnored private var job: Task<PhysicsBake, any Error>?
    @ObservationIgnored private var serial = 0
    @ObservationIgnored private var check: Task<Void, Never>?
    /// The revision that `status` is about, or that is being looked at.
    @ObservationIgnored private var checked: Checked?
    @ObservationIgnored private var failedAt: Checked?

    /// Another document may have the same revision number.
    private struct Checked: Equatable {
        let document: DocumentID, revision: UInt64
        init(_ snapshot: DocumentSnapshot) { (document, revision) = (snapshot.documentID, snapshot.revision) }
    }

    var isRunning: Bool { progress != nil }

    var state: PhysicsRunState {
        if let progress { return .running(progress) }
        if let failure { return .failed(failure) }
        return switch status {
        case .empty: .empty
        case .neverRun: .neverRun
        case .current: .current
        case .outOfDate: .outOfDate
        }
    }

    /// Looks at the document again when it has changed. Several views may ask for the same revision.
    func refresh(from host: some PhysicsHost, after pause: Duration = .milliseconds(250)) {
        let document = host.physicsDocument
        let now = Checked(document)
        guard checked != now else { return }
        let isFirst = checked == nil
        checked = now
        if failure != nil, failedAt != now { failure = nil }
        check?.cancel()
        guard document.physics != nil || document.objects.values.contains(where: { $0.physics != nil }) else {
            (status, problems) = (.empty, [])
            return
        }
        let engine = engine
        check = Task { [weak self] in
            // The digest reads every mesh, so it waits for a pause in editing.
            if !isFirst { try? await Task.sleep(for: pause) }
            guard !Task.isCancelled else { return }
            let found = await Task.detached(priority: .utility) { (engine.status(document), engine.problems(document)) }.value
            guard let self, !Task.isCancelled, self.checked == now else { return }
            (self.status, self.problems) = found
        }
    }

    func cancel() {
        serial += 1
        job?.cancel()
        job = nil
        progress = nil
    }

    /// Ends all work for a document that closes.
    func close() {
        cancel()
        check?.cancel()
        check = nil
    }

    func simulate(in host: some PhysicsHost) {
        guard !isRunning else { return }
        guard !host.isPhysicsBlocked else { return fail(.init(message: "Apply or cancel the active tool first."), in: host) }
        cancel()
        let serial = serial, document = host.physicsDocument, engine = engine
        failure = nil
        progress = 0
        let shown = ProgressGate(0.0)
        let report: @Sendable (Double) -> Void = { [weak self] value in
            // A solver may report every substep. The bar needs a hundred steps or so.
            guard value.isFinite, shown.advance(to: value, by: 0.01) else { return }
            Task { @MainActor in
                guard let self, self.serial == serial, let old = self.progress else { return }
                self.progress = min(max(old, value), 1)
            }
        }
        let job = Task.detached(priority: .userInitiated) {
            if let problem = engine.problems(document).first(where: { !$0.isWarning }) {
                throw PhysicsFailure(message: problem.message, objectID: problem.objectID)
            }
            try Task.checkCancellation()
            return try engine.bake(document, nil, report)
        }
        self.job = job
        Task { [weak self, weak host] in
            let result = await job.result
            // An open preview may still be cancelled, which leaves the document as it was.
            while let self, let host, self.serial == serial, host.isPhysicsBlocked { try? await Task.sleep(for: .milliseconds(100)) }
            guard let self, let host, self.serial == serial else { return }
            self.job = nil
            self.progress = nil
            switch result {
            case .failure(is CancellationError): break
            case .failure(let error):
                self.fail(error as? PhysicsFailure ?? .about(error.localizedDescription, in: document), in: host)
            case .success(let bake):
                guard host.physicsDocument.documentID == document.documentID, host.physicsDocument.revision == document.revision else {
                    return self.fail(.changed, in: host)
                }
                guard host.applyPhysics(.setPhysicsResult(bake)) else {
                    return self.fail(.init(message: "The motion could not be stored in the project."), in: host)
                }
                self.check?.cancel()
                self.checked = Checked(host.physicsDocument)
                self.status = .current
                host.playPhysics(bake.clip.id, from: bake.clip.startFrame)
            }
        }
    }

    func play(in host: some PhysicsHost) {
        let document = host.physicsDocument
        guard let id = document.physics?.result?.clipID, let clip = document.clips[id] else { return }
        host.playPhysics(id, from: clip.startFrame)
    }

    private func fail(_ failure: PhysicsFailure, in host: some PhysicsHost) {
        self.failure = failure
        failedAt = Checked(host.physicsDocument)
        refresh(from: host)
    }
}

/// The last progress value that was passed on. The solver may call from any thread.
private final class ProgressGate: Sendable {
    private let value: Mutex<Double>
    init(_ start: Double) { value = Mutex(start) }

    func advance(to new: Double, by step: Double) -> Bool {
        value.withLock { old in
            guard new >= old + step || (new >= 1 && old < 1) else { return false }
            old = new
            return true
        }
    }
}
