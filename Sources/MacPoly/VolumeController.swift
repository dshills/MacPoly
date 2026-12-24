import Foundation
import Observation
import PolyCore
import PolyEvaluation
import Synchronization

/// The document that smoke, fire and fog read and write.
@MainActor
protocol VolumeHost: AnyObject {
    /// The committed document, without a live preview.
    var volumeDocument: DocumentSnapshot { get }
    /// An open tool preview, during which nothing can be committed.
    var isVolumeBlocked: Bool { get }
    /// False while an agent builds and the person looks on.
    var mayStoreVolume: Bool { get }
    /// Makes one undo step. False when the document refused it.
    func applyVolume(_ command: DocumentCommand) -> Bool
    /// The frame that is shown.
    var volumeFrame: Int { get }
    /// False while the artist looks at something else.
    func isWatchingVolume(_ id: ObjectID) -> Bool
    func playVolume(from frame: Int)

    /// Shows a change without applying it. Returns why it cannot be shown.
    func beginVolumePreview(label: String) -> Bool
    func updateVolumePreview(_ command: DocumentCommand) -> String?
    /// Applies what is shown as one undo step.
    func commitVolumePreview() -> Bool
    func cancelVolumePreview()
}

/// Whether a finished bake of an agent may be stored.
enum VolumeBakeTurn { case now, later, never }

/// The agent behind a bake. The person may pause it while the solver works.
@MainActor
protocol VolumeBakeAgent: AnyObject, Sendable {
    var bakeName: String { get }
    var bakeTurn: VolumeBakeTurn { get }
    /// Makes one undo step in the agent's name. False when the document refused it.
    func storeBake(_ command: DocumentCommand, in host: some VolumeHost) -> Bool
}

/// Bakes smoke and fire beside the interface, one volume at a time.
@MainActor
@Observable
final class VolumeController {
    /// Set before the first use. Only pictures and tests change it.
    @ObservationIgnored var engine = VolumeService.live
    private(set) var progress: Double?
    /// The volume that is being baked.
    private(set) var running: ObjectID?
    /// Who asked for the bake that runs.
    private(set) var starter = Starter.person
    /// The bake is finished and waits until whoever started it may change the project again.
    private(set) var isHeld = false
    /// How long an agent that waits for its bake is left without an answer while the person has control.
    @ObservationIgnored var patience = Duration.seconds(20)
    private var failures = [ObjectID: Failure]()
    private var offers = [ObjectID: Offer]()
    private var statuses = [ObjectID: VolumeRun.Status]()
    private var problems = [ObjectID: [PhysicsProblem]]()
    /// Whether the gas reaches the open sides of its box. Looking takes a while, so the answer is kept for each bake.
    private var edges = [ObjectID: Edge]()

    @MainActor
    enum Starter {
        case person
        case agent(any VolumeBakeAgent)

        var agentName: String? { if case .agent(let agent) = self { agent.bakeName } else { nil } }
        func isAgent(_ other: any VolumeBakeAgent) -> Bool { if case .agent(let agent) = self { agent === other } else { false } }
    }

    /// How a bake ended, for whoever waits for it.
    enum End: Sendable {
        case stored, cancelled, outdated
        /// Finished, but the person has control. It goes on without whoever waited.
        case held
        case failed(PhysicsFailure)
    }
    @ObservationIgnored private var whenDone: ((End) -> Void)?

    @ObservationIgnored private var job: Task<VolumeBake, any Error>?
    @ObservationIgnored private var serial = 0
    @ObservationIgnored private var check: Task<Void, Never>?
    @ObservationIgnored private var checked: Checked?
    @ObservationIgnored private var edgeLook: Task<Void, Never>?
    @ObservationIgnored private var edgesToSee = [(ObjectID, VolumeBake, Set<GasSettings.Side>, SIMD3<Double>)]()
    /// There is something new to look at, though the document is the same.
    @ObservationIgnored private var looksAgain = false

    /// Another document may have the same revision number.
    fileprivate struct Checked: Equatable {
        let document: DocumentID, revision: UInt64
        init(_ snapshot: DocumentSnapshot) { (document, revision) = (snapshot.documentID, snapshot.revision) }
    }

    private struct Edge {
        let digest: String, sides: Set<GasSettings.Side>, size: SIMD3<Double>, isReached: Bool
    }

    /// A message stays until the document changes.
    private struct Failure {
        let reason: PhysicsFailure
        let at: Checked
    }

    /// A finished bake of an agent that left before the person let it go on. The person decides about it.
    struct Offer {
        let bake: VolumeBake
        let agentName: String
        /// Something it depends on changed since.
        fileprivate(set) var isOutOfDate = false
        fileprivate let at: Checked
    }

    var isRunning: Bool { running != nil }

    func offer(of id: ObjectID, in snapshot: DocumentSnapshot) -> Offer? {
        offers[id].flatMap { $0.at.document == snapshot.documentID ? $0 : nil }
    }

    /// Stores it as the person's own step.
    func useOffer(of id: ObjectID, in host: some VolumeHost) {
        guard !isRunning, let offer = offer(of: id, in: host.volumeDocument) else { return }
        if let reason = refusal(of: id, in: host) { return fail(.init(message: reason), id, in: host) }
        failures[id] = nil
        store(offer.bake, of: id, from: offer.at, at: host.volumeFrame, by: .person, in: host)
    }

    func discardOffer(of id: ObjectID) { offers[id] = nil }

    /// What closing the project now would throw away. Nil for nearly every project, and then it costs nothing.
    func loss(in snapshot: DocumentSnapshot) -> VolumeLoss? {
        guard isRunning || !offers.isEmpty else { return nil }
        // An offer for something that is gone cannot be kept anyway.
        func kind(_ id: ObjectID) -> SceneVolume.Kind? { snapshot.objects[id]?.volume.flatMap { $0.needsBake ? $0.kind : nil } }
        var finished = offers.compactMap { id, offer in
            offer.at.document == snapshot.documentID ? kind(id).map { VolumeLoss.Finished(agent: offer.agentName, kind: $0) } : nil
        }
        let working = running.flatMap(kind)
        if isHeld, let working { finished.append(.init(agent: starter.agentName, kind: working)) }
        return VolumeLoss(finished: finished, running: isHeld ? nil : working)
    }

    /// The person closes the project without them.
    func abandon() {
        cancel()
        offers = [:]
    }

#if DEBUG
    /// For pictures of the interface: a bake that an agent left behind.
    func leaveOffer(_ bake: VolumeBake, of id: ObjectID, by name: String, in host: some VolumeHost) {
        offers[id] = Offer(bake: bake, agentName: name, at: Checked(host.volumeDocument))
        refresh(from: host, after: .zero)
    }
#endif

    /// Why no bake can be stored for this volume now.
    private func refusal(of id: ObjectID, in host: some VolumeHost) -> String? {
        let document = host.volumeDocument
        if host.isVolumeBlocked { return "Apply or cancel the active tool first." }
        if document.isReadOnly { return "This project is read-only, so a bake cannot be stored. Save an editable copy first." }
        if document.effectiveLocked(objectID: id) { return "‘\(document.objects[id]?.name ?? "")’ is locked. Unlock it in the scene panel first." }
        return nil
    }

    /// Nil for fog, which needs no bake.
    func state(of id: ObjectID, in snapshot: DocumentSnapshot) -> VolumeBakeState? {
        guard snapshot.objects[id]?.volume?.needsBake == true else { return nil }
        if running == id { return .running(progress ?? 0) }
        if let failure = failures[id] { return .failed(failure.reason) }
        guard snapshot.volumeBakes[id] != nil else { return .neverBaked }
        // Undo may bring a bake back before it was looked at. Nothing is claimed about it but that it is there.
        return statuses[id] == .outOfDate ? .outOfDate : .current
    }

    /// The gas is cut off at the sides of its box. Said only about a bake that matches its settings, because any other needs a new one anyway.
    func needsLargerBox(_ id: ObjectID, in snapshot: DocumentSnapshot) -> Bool {
        guard let found = edges[id], found.isReached, state(of: id, in: snapshot) == .current, VolumeResize.larger(id, in: snapshot) != nil else { return false }
        let volume = snapshot.objects[id]?.volume
        return found.digest == snapshot.volumeBakes[id]?.digest && found.size == volume?.size && found.sides == volume?.simulation.map(Self.sidesThatCount)
    }

    /// One undo step. The bake stays and says that it is out of date.
    func makeBoxLarger(_ id: ObjectID, in host: some VolumeHost) {
        guard !isRunning, needsLargerBox(id, in: host.volumeDocument), let command = VolumeResize.larger(id, in: host.volumeDocument) else { return }
        if let reason = refusal(of: id, in: host) { return fail(.init(message: reason), id, in: host) }
        guard host.applyVolume(command) else { return fail(.init(message: "The box could not be made larger."), id, in: host) }
        refresh(from: host, after: .zero)
    }

    /// What the engine would say about a volume right now, warnings included.
    func notes(of id: ObjectID) -> [PhysicsProblem] {
        running == id ? [] : (problems[id] ?? []).filter { $0.message != failures[id]?.reason.message }
    }

    /// Looks at the document again when it has changed. Several views may ask for the same revision.
    func refresh(from host: some VolumeHost, after pause: Duration = .milliseconds(250)) {
        let document = host.volumeDocument, now = Checked(document)
        guard checked != now || looksAgain else { return }
        looksAgain = false
        let isFirst = checked?.document != now.document
        if isFirst {
            (statuses, problems) = ([:], [:])
            forgetEdges()
        }
        checked = now
        if !failures.isEmpty { failures = failures.filter { $0.value.at == now } }
        check?.cancel()
        let ids = document.objects.values.filter { $0.volume?.needsBake == true }.map(\.id)
        guard !ids.isEmpty else {
            if !statuses.isEmpty || !problems.isEmpty { (statuses, problems) = ([:], [:]) }
            forgetEdges()
            return
        }
        let engine = engine, offers = offers.filter { $0.value.at.document == now.document }.mapValues(\.bake)
        check = Task { [weak self] in
            // The digest reads the emitters, so it waits for a pause in editing.
            if !isFirst { try? await Task.sleep(for: pause) }
            guard !Task.isCancelled else { return }
            let look = Task.detached(priority: .utility) {
                var statuses = [ObjectID: VolumeRun.Status](), problems = [ObjectID: [PhysicsProblem]]()
                for id in ids {
                    guard !Task.isCancelled else { break }
                    statuses[id] = engine.status(id, document)
                    problems[id] = engine.problems(id, document)
                }
                var old = Set<ObjectID>()
                for (id, bake) in offers where document.objects[id]?.volume?.needsBake == true && !Task.isCancelled {
                    var other = document
                    other.volumeBakes[id] = bake
                    if engine.status(id, other) == .outOfDate { old.insert(id) }
                }
                return (statuses, problems, old)
            }
            let found = await withTaskCancellationHandler { await look.value } onCancel: { look.cancel() }
            guard let self, !Task.isCancelled, self.checked == now else { return }
            (self.statuses, self.problems) = (found.0, found.1)
            for id in offers.keys { self.offers[id]?.isOutOfDate = found.2.contains(id) }
            self.lookAtEdges(ids.filter { found.0[$0] == .current }, in: document, with: engine)
        }
    }

    /// Reads every frame, so nothing waits for it, and one look at a time goes on while the artist keeps editing.
    private func lookAtEdges(_ ids: [ObjectID], in document: DocumentSnapshot, with engine: VolumeService) {
        edgesToSee = ids.compactMap { id in
            guard let bake = document.volumeBakes[id], let volume = document.objects[id]?.volume, let gas = volume.simulation else { return nil }
            let sides = Self.sidesThatCount(gas)
            if let known = edges[id], known.digest == bake.digest, known.sides == sides, known.size == volume.size { return nil }
            return (id, bake, sides, volume.size)
        }
        guard edgeLook == nil, !edgesToSee.isEmpty else { return }
        edgeLook = Task { [weak self] in
            while let (id, bake, sides, size) = self?.nextEdge() {
                let isReached = await Task.detached(priority: .utility) { !sides.isEmpty && engine.atEdge(bake, sides).contains { $0 > VolumeService.mostAtEdge } }.value
                guard let self, !Task.isCancelled else { return }
                self.edges[id] = Edge(digest: bake.digest, sides: sides, size: size, isReached: isReached)
            }
            // Cancelled looks were replaced already.
            if !Task.isCancelled { self?.edgeLook = nil }
        }
    }

    /// Smoke that leaves at the top is what most people want, so only the other open sides count.
    private static func sidesThatCount(_ gas: GasSettings) -> Set<GasSettings.Side> { gas.openSides.subtracting([.top]) }

    private func nextEdge() -> (ObjectID, VolumeBake, Set<GasSettings.Side>, SIMD3<Double>)? {
        while let next = edgesToSee.popLast() {
            if let known = edges[next.0], known.digest == next.1.digest, known.sides == next.2, known.size == next.3 { continue }
            return next
        }
        return nil
    }

    private func forgetEdges() {
        edgeLook?.cancel()
        (edgeLook, edges, edgesToSee) = (nil, [:], [])
    }

    /// Stops the bake. The bake from before stays.
    func cancel() {
        serial += 1
        job?.cancel()
        job = nil
        progress = nil
        running = nil
        isHeld = false
        finish(.cancelled)
    }

    private func finish(_ end: End) {
        let tell = whenDone
        whenDone = nil
        tell?(end)
    }

    /// Ends all work for a document that closes.
    func close() {
        cancel()
        check?.cancel()
        check = nil
        forgetEdges()
        offers = [:]
    }

    /// `whenDone` is called once. Only what an agent waits for is dropped when the document changed meanwhile.
    func bake(_ id: ObjectID, in host: some VolumeHost, by starter: Starter = .person, onlyIfUnchanged: Bool = false, whenDone: ((End) -> Void)? = nil) {
        let document = host.volumeDocument
        guard !isRunning, let volume = document.objects[id]?.volume, volume.needsBake else { whenDone?(.cancelled); return }
        cancel()
        self.whenDone = whenDone
        if let reason = refusal(of: id, in: host) { return fail(.init(message: reason), id, in: host) }
        self.starter = starter
        let serial = serial, engine = engine, frame = host.volumeFrame
        failures[id] = nil
        (running, progress) = (id, 0)
        let shown = VolumeProgress()
        let report: @Sendable (Double) -> Void = { [weak self] value in
            // The bar needs a hundred steps or so.
            guard value.isFinite, shown.advance(to: value) else { return }
            Task { @MainActor in
                guard let self, self.serial == serial, let old = self.progress else { return }
                self.progress = min(max(old, value), 1)
            }
        }
        let job = Task.detached(priority: .userInitiated) {
            if let problem = engine.problems(id, document).first(where: { !$0.isWarning }) {
                throw PhysicsFailure(message: problem.message, objectID: problem.objectID)
            }
            try Task.checkCancellation()
            return try engine.bake(id, document, report)
        }
        self.job = job
        Task { [weak self, weak host] in
            let result = await job.result
            var isStrict = onlyIfUnchanged
            if case .success = result {
                // An open preview may still be cancelled, which leaves the document as it was. Someone who may not build now gets a turn later.
                let clock = ContinuousClock()
                var since: ContinuousClock.Instant?
                while let self, let host, self.serial == serial {
                    let turn = Self.turn(of: starter, in: host)
                    guard turn == .later || turn == .now && host.isVolumeBlocked else { break }
                    if self.isHeld != (turn == .later) { self.isHeld = turn == .later }
                    since = turn == .later ? since ?? clock.now : nil
                    if let since, self.whenDone != nil, clock.now - since > self.patience {
                        // Nobody waits any more, so the bake is kept like one that nobody waited for.
                        isStrict = false
                        self.finish(.held)
                    }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            guard let self, let host, self.serial == serial else { return }
            self.job = nil
            (self.running, self.progress, self.isHeld) = (nil, nil, false)
            switch result {
            case .success(let bake) where Self.turn(of: starter, in: host) == .never:
                // It can hold minutes of work, and nobody can let the agent go on.
                if host.volumeDocument.documentID == document.documentID {
                    self.offers[id] = Offer(bake: bake, agentName: starter.agentName ?? "Your agent", at: Checked(document))
                    self.looksAgain = true
                    self.refresh(from: host, after: .zero)
                }
                self.finish(.outdated)
            case .failure(is CancellationError): self.finish(.cancelled)
            case .failure where host.volumeDocument.documentID != document.documentID: self.finish(.outdated)
            case .failure(let error): self.fail(error as? PhysicsFailure ?? .about(error.localizedDescription, in: document), id, in: host)
            case .success where isStrict && Checked(host.volumeDocument) != Checked(document):
                if host.volumeDocument.documentID == document.documentID {
                    self.fail(.init(message: "The project changed during the agent's bake, so it was not kept. Bake it again."), id, in: host, end: .outdated)
                } else { self.finish(.outdated) }
            case .success(let bake): self.store(bake, of: id, from: Checked(document), at: frame, by: starter, in: host)
            }
        }
    }

    /// A long bake is not thrown away because the artist kept working. If something it depends on changed, it says "Out of date".
    /// It plays only for an artist who waited for it. Anyone else keeps the frame they work on.
    private func store(_ bake: VolumeBake, of id: ObjectID, from document: Checked, at frame: Int, by starter: Starter, in host: some VolumeHost) {
        let now = host.volumeDocument
        // The object was deleted or became fog, or another document was opened. There is nothing left to bake for.
        guard now.documentID == document.document, now.objects[id]?.volume?.needsBake == true else { return finish(.outdated) }
        let room = VolumeBake.maximumBytes - now.volumeBytes + (now.volumeBakes[id]?.byteCount ?? 0)
        guard bake.byteCount <= min(room, VolumeBake.maximumBytesPerBake) else {
            let size = VolumeRun.Estimate.bytes(bake.byteCount)
            return fail(.init(message: room < VolumeBake.maximumBytesPerBake
                ? "It takes \(size), which is more than the project has room for. Clear another bake, or use less detail or fewer frames."
                : "It takes \(size), and one bake may take up to \(VolumeRun.Estimate.bytes(VolumeBake.maximumBytesPerBake)). Use less detail or fewer frames."), id, in: host)
        }
        let plays = starter.agentName == nil && now.revision == document.revision && host.volumeFrame == frame && host.isWatchingVolume(id)
        let command = DocumentCommand.setVolumeBake(objectID: id, bake), isStored: Bool
        if case .agent(let agent) = starter { isStored = agent.storeBake(command, in: host) } else { isStored = host.applyVolume(command) }
        guard isStored else {
            return fail(.init(message: "The bake could not be stored in the project."), id, in: host)
        }
        offers[id] = nil
        statuses[id] = now.revision == document.revision ? .current : nil
        refresh(from: host, after: .zero)
        if plays { host.playVolume(from: bake.startFrame) }
        finish(.stored)
    }

    private static func turn(of starter: Starter, in host: some VolumeHost) -> VolumeBakeTurn {
        if case .agent(let agent) = starter { agent.bakeTurn } else { host.mayStoreVolume ? .now : .later }
    }

    private func fail(_ reason: PhysicsFailure, _ id: ObjectID, in host: some VolumeHost, end: End? = nil) {
        failures[id] = Failure(reason: reason, at: Checked(host.volumeDocument))
        refresh(from: host)
        finish(end ?? .failed(reason))
    }
}

/// The last progress that was passed on. The solver may call from any thread.
private final class VolumeProgress: Sendable {
    private let value = Mutex(0.0)

    func advance(to new: Double) -> Bool {
        value.withLock { old in
            guard new >= old + 0.01 || (new >= 1 && old < 1) else { return false }
            old = new
            return true
        }
    }
}
