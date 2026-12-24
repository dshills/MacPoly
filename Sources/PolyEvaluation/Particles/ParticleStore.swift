import Foundation
import PolyCore
import os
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

    /// Which frames an evaluator asked for. Another clip moves other things.
    private struct Key: Hashable { var document: DocumentID; var emitter: ObjectID; var clip: ClipID? }

    private struct Entry {
        /// The last document this was asked for, and its run once that is known.
        var snapshot: DocumentSnapshot
        /// Changes with the snapshot.
        var version: UInt64 = 0
        var run: ParticleRun?
        /// The run before the last change. It is shown until the new one has something.
        var previous: ParticleRun?
        /// The frame on screen and the frames that playback will reach.
        var cursor = 0
        var count = 0
        var job: Task<Void, Never>?
        var serial = 0
        var isStopped = false
        var problem: String?
        var lastUse: UInt64 = 0
    }

    private struct State {
        var entries = [Key: Entry]()
        var runs = [String: (run: ParticleRun, lastUse: UInt64)]()
        /// The clip each emitter was asked with last.
        var latest = [DocumentID: [ObjectID: ClipID?]]()
        var clock: UInt64 = 0
        var serial = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    /// Bytes of solved frames for all documents together.
    let budget: Int

    public convenience init() { self.init(budget: 512 << 20) }
    init(budget: Int) { self.budget = budget }

    var runCount: Int { state.withLock { $0.runs.count } }
    var bytes: Int { state.withLock { $0.runs.values.reduce(0) { $0 + $1.run.bytes } } }

    /// The emitters of a document that were asked for last, ordered by ID.
    public func progress(of document: DocumentID) -> [Progress] {
        state.withLock { state in
            (state.latest[document] ?? [:]).sorted { $0.key < $1.key }.compactMap { emitter, clip in
                guard let entry = state.entries[Key(document: document, emitter: emitter, clip: clip)] else { return nil }
                let ready = entry.run.map { Double($0.ready(of: entry.count)) / Double(max(1, entry.count)) } ?? 0
                return Progress(emitter: emitter, fraction: ready, isSolving: entry.job != nil, problem: entry.problem)
            }
        }
    }

    /// Stops background solving for a document. What is already solved stays. An edit or `resume` starts it again.
    public func cancel(_ document: DocumentID) {
        state.withLock { state in
            for key in state.entries.keys where key.document == document {
                state.entries[key]!.job?.cancel()
                state.entries[key]!.job = nil
                state.entries[key]!.isStopped = true
            }
        }
        announce()
    }

    /// Lets background solving go on after `cancel`. The canvas has to ask for a frame once more.
    public func resume(_ document: DocumentID) {
        state.withLock { state in for key in state.entries.keys where key.document == document { state.entries[key]!.isStopped = false } }
        announce()
    }

    /// Forgets a document that was closed.
    public func forget(_ document: DocumentID) {
        state.withLock { state in
            for (key, entry) in state.entries where key.document == document {
                entry.job?.cancel()
                state.entries[key] = nil
            }
            state.latest[document] = nil
            let used = Set(state.entries.values.compactMap { $0.run?.digest })
            state.runs = state.runs.filter { used.contains($0.key) }
        }
    }

    /// - Parameter waits: Solves up to `tick` before returning. Otherwise returns at once with the nearest solved frame.
    public func frame(_ snapshot: DocumentSnapshot, clipID: ClipID?, emitter: ObjectID, tick: Int64, waits: Bool) throws -> ParticleFrame {
        try frame(snapshot, clipID: clipID, emitter: emitter, tick: tick, waits: waits) { !Task.isCancelled }
    }

    func frame(_ snapshot: DocumentSnapshot, clipID: ClipID?, emitter: ObjectID, tick: Int64, waits: Bool, keepGoing: () -> Bool) throws -> ParticleFrame {
        guard let object = snapshot.objects[emitter], let settings = object.particles, object.kind.meshData != nil else {
            throw SimulationCacheError("This object does not give off particles.")
        }
        let sources = try Self.sources(settings.look, of: emitter, in: snapshot), colors = Self.colors(settings.colorOverLife)
        let key = Key(document: snapshot.documentID, emitter: emitter, clip: clipID)
        guard waits else { return nearest(snapshot, key, tick, sources, colors) }
        let run = try resolve(snapshot, key)
        let place = run.inputs.index(at: tick)
        if place >= 0, place < Double(run.last) + 1 {
            guard place < Double(ParticleEmitter.maximumFrames) else {
                throw SimulationCacheError("‘\(object.name)’ can only be solved for 10,000 frames after its first one. Start it later.")
            }
            // Two at once can only push each other out when the budget is smaller than a frame, so try again then.
            for _ in 0..<8 {
                for index in max(0, Int(place) - 1)...Int(place) + 1 where run.inputs.tick(index) <= tick || run.inputs.tick(index - 1) < tick {
                    try run.solve(index, keepGoing: keepGoing)
                }
                if let frame = run.frame(tick, sources: sources, colors: colors), frame.isExact {
                    trim(run, around: Int(place))
                    return frame
                }
            }
            throw SimulationCacheError("The particles of ‘\(object.name)’ need more memory than there is. Lower the rate or the life.")
        }
        return run.frame(tick, sources: sources, colors: colors) ?? ParticleFrame()
    }

    /// How many particles were left out at a frame because too many were alive.
    func dropped(_ snapshot: DocumentSnapshot, clipID: ClipID?, emitter: ObjectID, tick: Int64) -> Int {
        let key = Key(document: snapshot.documentID, emitter: emitter, clip: clipID)
        guard let run = state.withLock({ $0.entries[key]?.run }) else { return 0 }
        return run.dropped(at: Int(min(max(run.inputs.index(at: tick), 0), 1e9)))
    }

    func problem(_ document: DocumentID, _ emitter: ObjectID, clipID: ClipID?) -> String? {
        state.withLock { $0.entries[Key(document: document, emitter: emitter, clip: clipID)]?.problem }
    }

    // MARK: Looks

    static func sources(_ look: ParticleEmitter.Look, of emitter: ObjectID, in snapshot: DocumentSnapshot) throws -> [ParticleFrame.Source] {
        switch look {
        case .ball: return [.ball]
        case .objects(let ids): return ids.map { .object($0) }
        case .collection(let collection):
            let ids = snapshot.objects.values.filter {
                $0.id != emitter && $0.kind.meshData != nil && ($0.collectionID == collection || snapshot.isCollection($0.collectionID, inside: collection))
            }.map(\.id).sorted()
            guard ids.count <= ParticleEmitter.maximumSources else {
                throw SimulationCacheError("The collection that the particles of ‘\(snapshot.objects[emitter]?.name ?? "")’ look like has more than 64 objects. Choose a smaller one.")
            }
            return ids.isEmpty ? [.ball] : ids.map { .object($0) }
        }
    }

    /// 64 steps from birth to the end, so that exported files need few materials. Empty without a curve.
    static func colors(_ stops: [ParticleEmitter.ColorStop]) -> [SIMD4<Float>] {
        guard let first = stops.first, let last = stops.last else { return [] }
        if stops.allSatisfy({ $0.color == first.color }) { return [SIMD4<Float>(first.color)] }
        return (0..<64).map { step in
            let share = Double(step) / 63
            if share <= first.position { return SIMD4<Float>(first.color) }
            if share >= last.position { return SIMD4<Float>(last.color) }
            let next = stops.firstIndex { $0.position > share }!, a = stops[next - 1], b = stops[next]
            return SIMD4<Float>(a.color + (b.color - a.color) * ((share - a.position) / (b.position - a.position)))
        }
    }

    // MARK: Runs

    /// The run for a document, on the calling thread.
    private func resolve(_ snapshot: DocumentSnapshot, _ key: Key) throws -> ParticleRun {
        let known = state.withLock { state in
            state.clock += 1
            return state.entries[key].flatMap { entry in entry.run.map { (entry.snapshot, $0) } }
        }
        if let known, ParticleInputs.isSame(known.0, snapshot) { return touch(known.1) }
        let run = try find(snapshot, key)
        state.withLock { state in
            // The canvas keeps its own entry while it works on another document state.
            if state.entries[key]?.job == nil {
                var entry = state.entries[key] ?? Entry(snapshot: snapshot)
                state.clock += 1
                if entry.run !== run { (entry.previous, entry.run) = (entry.run, run) }
                (entry.snapshot, entry.problem, entry.lastUse, entry.version) = (snapshot, nil, state.clock, state.clock)
                state.entries[key] = entry
                Self.limit(&state)
            }
        }
        return run
    }

    private func find(_ snapshot: DocumentSnapshot, _ key: Key) throws -> ParticleRun {
        let inputs = try ParticleInputs(snapshot, clipID: key.clip, emitter: key.emitter), digest = try inputs.digest()
        return touch(state.withLock { state in
            if let known = state.runs[digest] { return known.run }
            let run = ParticleRun(inputs, digest: digest)
            state.runs[digest] = (run, state.clock)
            return run
        })
    }

    private func touch(_ run: ParticleRun) -> ParticleRun {
        state.withLock { state in state.clock += 1; state.runs[run.digest] = (run, state.clock) }
        return run
    }

    /// Entries hold on to documents, so old ones go.
    private static func limit(_ state: inout State) {
        while state.entries.count > 64, let oldest = state.entries.filter({ $0.value.job == nil }).min(by: { $0.value.lastUse < $1.value.lastUse })?.key {
            state.entries[oldest] = nil
        }
    }

    /// Keeps the solved frames inside the budget: first whole runs nobody asked for lately go, then frames far from the one on screen.
    private func trim(_ run: ParticleRun, around cursor: Int) {
        let (others, active): ([ParticleRun], Int) = state.withLock { state in
            var total = state.runs.values.reduce(0) { $0 + $1.run.bytes }
            guard total > budget else { return ([], 0) }
            let current = Set(state.entries.values.compactMap { $0.run?.digest }).union([run.digest])
            for (digest, item) in state.runs.sorted(by: { $0.value.lastUse < $1.value.lastUse }) where total > budget && !current.contains(digest) {
                total -= item.run.bytes
                state.runs[digest] = nil
                for key in state.entries.keys where state.entries[key]!.previous === item.run { state.entries[key]!.previous = nil }
            }
            guard total > budget else { return ([], 0) }
            return (state.runs.values.map(\.run).filter { $0 !== run }, state.runs.count)
        }
        guard active > 0 else { return }
        for other in others { other.thin(to: budget / active, around: 0) }
        run.thin(to: budget / active, around: cursor)
    }

    // MARK: In the background

    private func nearest(_ snapshot: DocumentSnapshot, _ key: Key, _ tick: Int64, _ sources: [ParticleFrame.Source], _ colors: [SIMD4<Float>]) -> ParticleFrame {
        let known = state.withLock { state in
            state.clock += 1
            state.latest[key.document, default: [:]][key.emitter] = .some(key.clip)
            return state.entries[key]
        }
        let isSame = known.map { ParticleInputs.isSame($0.snapshot, snapshot) } ?? false
        let start = snapshot.objects[key.emitter]!.particles!.startFrame, clip = key.clip.flatMap { snapshot.clips[$0] }
        let place = Int((clip?.frame(atTick: tick) ?? TimeClock.ticksToSeconds(tick) * 24).rounded(.down)) - start
        // As far as playback goes. Without a clip there is only what was asked for.
        let count = min(max(place + 2, (clip?.endFrame ?? start) - start + 1), ParticleEmitter.maximumFrames)
        let entry = state.withLock { state in
            var entry = state.entries[key] ?? Entry(snapshot: snapshot)
            // Another evaluation may have put its own document there since the comparison.
            let isSame = isSame && entry.version == known?.version
            (entry.cursor, entry.count, entry.lastUse) = (max(0, place), max(0, count), state.clock)
            if !isSame {
                entry.job?.cancel()
                entry.job = nil
                if let run = entry.run, run.ready(of: 1) > 0 { entry.previous = run }
                state.clock += 1
                (entry.snapshot, entry.run, entry.isStopped, entry.problem, entry.version) = (snapshot, nil, false, nil, state.clock)
            }
            if entry.job == nil, !entry.isStopped, entry.problem == nil, entry.count > 0, Self.next(entry, budget: budget) != nil {
                state.serial += 1
                let serial = state.serial
                entry.serial = serial
                entry.job = Task.detached(priority: .utility) { [weak self] in self?.work(key, serial) }
            }
            state.entries[key] = entry
            Self.limit(&state)
            return entry
        }
        if let run = entry.run, let frame = touch(run).frame(tick, sources: sources, colors: colors) { return frame }
        if var frame = entry.previous?.frame(tick, sources: sources, colors: colors) { frame.isExact = false; return frame }
        return ParticleFrame(isExact: place < 0)
    }

    /// The frame to solve next, or nil when all that fit are there. Playback comes first, then what came before it.
    private static func next(_ entry: Entry, budget: Int) -> Int? {
        guard let run = entry.run else { return entry.cursor }
        let count = min(entry.count, run.last == .max ? .max : run.last + 1), cursor = min(entry.cursor, max(0, count - 1))
        guard count > 0 else { return nil }
        let room = run.capacity(budget)
        if let missing = run.missing(in: cursor..<max(cursor, min(count, cursor + room))) { return missing }
        return room >= count ? run.missing(in: 0..<count) : nil
    }

    private func work(_ key: Key, _ serial: Int) {
        func isCurrent() -> Bool { !Task.isCancelled && state.withLock { $0.entries[key]?.serial == serial } }
        var said = ContinuousClock.now, mine: ParticleRun?
        // A run that has nothing and that nobody uses would keep its document alive, even a closed one.
        defer { if let mine { drop(mine) } }
        do {
            guard let snapshot = state.withLock({ $0.entries[key]?.snapshot }), isCurrent() else { return }
            let run = try find(snapshot, key)
            mine = run
            guard state.withLock({ state in
                guard state.entries[key]?.serial == serial, !Task.isCancelled else { return false }
                state.entries[key]!.run = run
                return true
            }) else { return }
            announce()
            // Frames that do not fit are not worth a second try until the cursor moves.
            var tried = Set<Int>(), cursor = -1
            while isCurrent() {
                let entry = state.withLock { $0.entries[key] }
                guard let entry, let next = Self.next(entry, budget: budget / max(1, state.withLock { $0.runs.count })) else { break }
                if entry.cursor != cursor { (tried, cursor) = ([], entry.cursor) }
                guard tried.insert(next).inserted else { break }
                try run.solve(next, isUrgent: false, keepGoing: isCurrent)
                trim(run, around: entry.cursor)
                let now = ContinuousClock.now
                if now - said > .milliseconds(200) || (next <= entry.cursor + 1 && run.has(entry.cursor) && !run.has(entry.cursor + 2)) { said = now; announce() }
            }
            finish(key, serial, nil)
        } catch is CancellationError { finish(key, serial, nil) } catch { finish(key, serial, error.localizedDescription) }
    }

    private func drop(_ run: ParticleRun) {
        state.withLock { state in
            guard run.bytes == 0, state.runs[run.digest]?.run === run,
                  !state.entries.values.contains(where: { $0.run === run || $0.previous === run }) else { return }
            state.runs[run.digest] = nil
        }
    }

    private func finish(_ key: Key, _ serial: Int, _ problem: String?) {
        state.withLock { state in
            guard state.entries[key]?.serial == serial else { return }
            state.entries[key]!.job = nil
            state.entries[key]!.problem = problem
        }
        announce()
    }

    private func announce() { DispatchQueue.main.async { [self] in NotificationCenter.default.post(name: Self.didChange, object: self) } }
}
