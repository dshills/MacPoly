import Foundation
import PolyCore
import os
import simd

/// The solved frames of one emitter. Frames are counted from its first one.
final class ParticleRun: @unchecked Sendable {
    /// What is solved so far. Changes only while `work` is held, and is read from anywhere.
    private struct Shelf {
        var steps = [Int: ParticleStep]()
        var checkpoints = [Int: ParticleState]()
        /// Everything that ever stuck, in the order it happened.
        var stuck = [StuckParticle]()
        var resting = [PhysicsPose]()
        var anchor = SIMD3<Double>.zero
        var dropped = [Int: Int]()
        var bytes = 0
        var cursor = 0
    }

    static let checkpointEvery = 24

    let digest: String
    let inputs: ParticleInputs
    private let traits: ParticleTraits
    /// Past this frame every particle is gone.
    let last: Int
    private let shelf = OSAllocatedUnfairLock(initialState: Shelf())
    /// Held by whoever solves. Only guards `stepper`.
    private let work = NSLock()
    private var stepper: ParticleStepper?
    private let waiting = OSAllocatedUnfairLock(initialState: 0)

    init(_ inputs: ParticleInputs, digest: String) {
        self.inputs = inputs
        self.digest = digest
        traits = ParticleTraits(emitter: inputs.emitter)
        let emitter = inputs.emitter, longest = max(emitter.life.value * (1 + emitter.life.variation), 1e-6)
        let end = (emitter.rate > 0 ? inputs.end : 0) + longest
        let perFrame = inputs.time(inputs.tick(1)), estimate = end / perFrame
        last = estimate < Double(ParticleEmitter.maximumFrames) ? Int(estimate.rounded(.up)) : .max
    }

    var bytes: Int { shelf.withLock { $0.bytes } }
    func has(_ frame: Int) -> Bool { frame < 0 || frame > last || shelf.withLock { $0.steps[frame] != nil } }
    /// How many of the first `count` frames are ready.
    func ready(of count: Int) -> Int { shelf.withLock { shelf in shelf.steps.count >= count ? count : shelf.steps.keys.count { $0 < count } } }
    func missing(in range: Range<Int>) -> Int? { shelf.withLock { shelf in range.first { shelf.steps[$0] == nil } } }
    /// Left out because too many were alive at once.
    func dropped(at frame: Int) -> Int { shelf.withLock { $0.dropped[frame] ?? 0 } }

    /// Makes sure that a frame is ready. Several threads may ask at once.
    /// - Parameter isUrgent: Goes ahead of background work.
    func solve(_ frame: Int, isUrgent: Bool = true, keepGoing: () -> Bool) throws {
        guard !has(frame) else { return }
        guard frame < ParticleEmitter.maximumFrames else {
            throw SimulationCacheError("‘\(inputs.name)’ can only be solved for 10,000 frames after its first one. Start it later.")
        }
        if isUrgent { waiting.withLock { $0 += 1 } } else { while waiting.withLock({ $0 > 0 }), keepGoing() { usleep(500) } }
        defer { if isUrgent { waiting.withLock { $0 -= 1 } } }
        while !work.try() {
            guard keepGoing() else { throw CancellationError() }
            if work.lock(before: Date(timeIntervalSinceNow: 0.05)) { break }
        }
        defer { work.unlock() }
        guard !has(frame) else { return }
        guard keepGoing() else { throw CancellationError() }
        if stepper == nil {
            var made = try setUp(keepGoing: keepGoing)
            let resting = try made.restingPoses(), anchor = made.anchor
            shelf.withLock { ($0.resting, $0.anchor) = (resting, anchor) }
            stepper = made
        }
        let saved = shelf.withLock { shelf in shelf.checkpoints.filter { $0.key < frame }.max { $0.key < $1.key }?.value }
        if stepper!.state.frame >= frame { stepper!.state = saved ?? ParticleState() } else if let saved, saved.frame > stepper!.state.frame { stepper!.state = saved }
        while stepper!.state.frame < frame {
            guard keepGoing() else { throw CancellationError() }
            let before = stepper!.state.stuckCount, (step, stuck) = try stepper!.step(keepGoing: keepGoing)
            let (table, grewStuck): ([StuckParticle], Bool) = shelf.withLock { shelf in
                // A frame that is solved again finds its own entries.
                let grew = before == shelf.stuck.count
                if grew { shelf.stuck += stuck }
                return (shelf.stuck, grew)
            }
            stepper!.prune(table)
            let state = stepper!.state, index = state.frame
            shelf.withLock { shelf in
                var step = step
                step.stuck = state.stuck
                if shelf.steps[index] == nil {
                    shelf.steps[index] = step
                    shelf.bytes += step.bytes + (grewStuck ? stuck.count * MemoryLayout<StuckParticle>.stride : 0)
                }
                if state.dropped > 0 { shelf.dropped[index] = state.dropped }
                if index % Self.checkpointEvery == 0, shelf.checkpoints[index] == nil { shelf.checkpoints[index] = state; shelf.bytes += state.bytes }
            }
        }
    }

    /// The shapes of large obstacles take a while. Another thread makes them, so whoever asked can stop waiting at once.
    /// Nobody else can wait for the same one, because `work` is held. So a stop also ends the setup, and what it made is never used.
    private func setUp(keepGoing: () -> Bool) throws -> ParticleStepper {
        let setup = ParticleSetup(inputs)
        while true {
            if let result = setup.wait(0.02) { return try result.get() }
            guard keepGoing() else {
                setup.cancel()
                throw CancellationError()
            }
        }
    }

    /// Lets go of frames far from the one on screen. Checkpoints bring them back. Frames ahead stay longer, because playback needs them.
    func thin(to budget: Int, around cursor: Int) {
        shelf.withLock { shelf in
            guard shelf.bytes > budget else { return }
            var saved = shelf.checkpoints.values.reduce(0) { $0 + $1.bytes }
            while saved > budget / 4, shelf.checkpoints.count > 1 {
                // Every other one, so that the way from one to the next stays even.
                for (place, index) in shelf.checkpoints.keys.sorted().enumerated() where place % 2 == 1 {
                    let bytes = shelf.checkpoints.removeValue(forKey: index)!.bytes
                    (shelf.bytes, saved) = (shelf.bytes - bytes, saved - bytes)
                }
            }
            func far(_ index: Int) -> Int { index < cursor ? (cursor - index) * 8 : index - cursor }
            for index in shelf.steps.keys.sorted(by: { (far($0), $0) > (far($1), $1) }) {
                guard shelf.bytes > budget / 10 * 9, !(cursor - 1...cursor + Self.least).contains(index) else { break }
                shelf.bytes -= shelf.steps.removeValue(forKey: index)!.bytes
            }
        }
    }

    /// Frames that always stay, whatever the budget.
    private static let least = 4

    /// How many frames ahead of the one on screen fit into a budget, judged by those that are here. Less than `thin` keeps.
    func capacity(_ budget: Int) -> Int {
        shelf.withLock { shelf in
            // Before the first frame there is nothing to judge by.
            let most = ParticleEmitter.maximumFrames * 2
            guard let widest = shelf.steps.values.map(\.bytes).max(), widest > 0 else { return most }
            return min(most, max(Self.least, budget / 2 / widest))
        }
    }

    // MARK: Showing

    /// The particles at a tick. Without `isExact` the nearest solved frame stands in when that one is missing. Nil when there is none.
    func frame(_ tick: Int64, sources: [ParticleFrame.Source], colors: [SIMD4<Float>]) -> ParticleFrame? {
        let place = inputs.index(at: tick)
        guard place >= 0, place <= Double(last) else { return ParticleFrame(anchor: shelf.withLock { $0.anchor }) }
        var guess = min(Int(place), last)
        // Rounded ticks can land just beside a frame.
        if inputs.tick(guess + 1) <= tick { guess += 1 } else if inputs.tick(guess) > tick, guess > 0 { guess -= 1 }
        let index = guess
        let isWhole = inputs.tick(index) == tick || index == last
        let (from, to, near, stuck, resting, anchor) = shelf.withLock { shelf in
            shelf.cursor = index
            let from = shelf.steps[index], to = isWhole ? nil : shelf.steps[index + 1]
            var near: (Int, ParticleStep)?
            if from == nil || (!isWhole && to == nil) {
                near = shelf.steps.min { (abs($0.key - index), $0.key) < (abs($1.key - index), $1.key) }.map { ($0.key, $0.value) }
            }
            return (from, to, near, shelf.stuck, shelf.resting, shelf.anchor)
        }
        if let near {
            var frame = show(near.1, nil, time: inputs.time(inputs.tick(near.0)), share: 0, start: 0, stuck: stuck, resting: resting, anchor: anchor, sources, colors)
            frame.isExact = false
            return frame
        }
        guard let from else { return nil }
        let start = inputs.time(inputs.tick(index)), time = inputs.time(tick)
        return show(from, to, time: time, share: isWhole ? 0 : (time - start) / (inputs.time(inputs.tick(index + 1)) - start), start: start,
                    stuck: stuck, resting: resting, anchor: anchor, sources, colors)
    }

    private struct Shown { var birth: UInt32; var stuck: Int32; var point: SIMD3<Float> }

    /// Between two frames everything goes straight. Births and ends happen at their own moments.
    private static func between(_ a: ParticleStep, _ b: ParticleStep, time: Double, share: Double, start: Double, traits: ParticleTraits) -> [Shown] {
        var result = [Shown](), next = 0, end = 0
        result.reserveCapacity(a.flying.count + b.births.count)
        func add(_ entry: ParticleStep.Entry, from: Double, isBorn: Bool) {
            while next < b.flying.count, b.flying[next].birth < entry.birth { next += 1 }
            while end < b.ends.count, b.ends[end].entry.birth < entry.birth { end += 1 }
            guard !isBorn || from <= time else { return }
            if next < b.flying.count, b.flying[next].birth == entry.birth {
                let step = start + (time - start) / share - from
                let s = isBorn ? (step > 0 ? Float(min(1, (time - from) / step)) : 0) : Float(share)
                result.append(.init(birth: entry.birth, stuck: -1, point: entry.point + (b.flying[next].point - entry.point) * s))
            } else if end < b.ends.count, b.ends[end].entry.birth == entry.birth, time < b.ends[end].time {
                let s = Float((time - from) / (b.ends[end].time - from))
                result.append(.init(birth: entry.birth, stuck: -1, point: entry.point + (b.ends[end].entry.point - entry.point) * s))
            }
        }
        for entry in a.flying { add(entry, from: start, isBorn: false) }
        for entry in b.births { add(entry, from: traits.birthTime(entry.birth), isBorn: true) }
        return result
    }

    private func show(_ a: ParticleStep, _ b: ParticleStep?, time: Double, share: Double, start: Double, stuck table: [StuckParticle], resting: [PhysicsPose],
                      anchor: SIMD3<Double>, _ sources: [ParticleFrame.Source], _ colors: [SIMD4<Float>]) -> ParticleFrame {
        let isBetween = b != nil && share > 0
        var shown = isBetween ? Self.between(a, b!, time: time, share: share, start: start, traits: traits)
            : a.flying.map { Shown(birth: $0.birth, stuck: -1, point: $0.point) }
        var poses = a.bodies.isEmpty ? resting : a.bodies
        if isBetween, !a.bodies.isEmpty, b!.bodies.count == poses.count {
            poses = zip(a.bodies, b!.bodies).map { a, b in
                a == b ? a : PhysicsPose(position: a.position + (b.position - a.position) * share, rotation: simd_slerp(a.rotation, b.rotation, share))
            }
        }
        // A stuck one of the first frame may be gone from the second, and one of the second may not have arrived.
        var held = a.stuck
        if isBetween, let newest = b!.stuck.last { held += b!.stuck.filter { $0 > (a.stuck.last ?? -1) && $0 <= newest && table[Int($0)].time > start } }
        for index in held {
            let item = table[Int(index)]
            guard item.time <= time, time < item.end else { continue }
            shown.append(.init(birth: item.birth, stuck: index, point: SIMD3<Float>(poses[Int(item.body)].point(item.local) - anchor)))
        }

        let items = shown, traits = traits, curve = inputs.emitter.sizeOverLife, seed = inputs.emitter.seed, places = poses
        let turns = inputs.emitter.turn.value > 0, varies = !curve.isEmpty || colors.count > 1
        let made = UnsafeMutableBufferPointer<RenderPlacement>.allocate(capacity: items.count)
        let picks = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: items.count)
        // Neither holds anything that needs cleaning up.
        defer { made.deallocate(); picks.deallocate() }
        let out = (ParticleBuffer(pointer: made), ParticleBuffer(pointer: picks))
        _ = ParticleThreads.run(items.count, part: 2048, keepGoing: { true }) { range in
            for i in range {
                let item = items[i], born = traits.birthTime(item.birth), age = time - born
                let life = varies ? min(1, max(0, age / traits.life(item.birth))) : 0
                let size = Float(traits.size(item.birth) * ParticleTraits.factor(curve, at: life))
                var m = simd_float4x4(diagonal: SIMD4(size, size, size, 1))
                if item.stuck >= 0 {
                    let held = table[Int(item.stuck)], turn = places[Int(held.body)].rotation * held.rotation
                    m = simd_float4x4(simd_quatf(vector: SIMD4<Float>(turn.vector))) * m
                } else if turns {
                    m = simd_float4x4(simd_quatf(vector: SIMD4<Float>(traits.rotation(item.birth, age: age).vector))) * m
                }
                m.columns.3 = SIMD4(item.point, 1)
                let color = colors.isEmpty ? .one : colors[Int((life * Double(colors.count - 1)).rounded())]
                (out.0.pointer.baseAddress! + i).initialize(to: RenderPlacement(localMatrix: m, stableID: UInt64(item.birth), color: color))
                // Too small to have a shape at all.
                out.1.pointer[i] = size > 1e-6 ? UInt8(min(sources.count - 1, Int(ParticleRandom.unit(seed, item.birth, .source) * Double(sources.count)))) : .max
            }
        }
        var frame = ParticleFrame(anchor: anchor)
        if sources.count == 1, !picks.contains(.max) {
            if !items.isEmpty { frame.groups = [.init(source: sources[0], placements: Array(made))] }
            return frame
        }
        var groups = [[RenderPlacement]](repeating: [], count: sources.count)
        for i in 0..<items.count where picks[i] != .max { groups[Int(picks[i])].append(made[i]) }
        frame.groups = zip(sources, groups).compactMap { $1.isEmpty ? nil : .init(source: $0, placements: $1) }
        return frame
    }
}

/// Makes the stepper of a run on a thread of its own.
final class ParticleSetup: @unchecked Sendable {
    /// At most two at once, so that quick edits of a large obstacle do not pile up. One that was stopped before its turn costs nothing.
    private final class Executor: TaskExecutor {
        private let queue = OperationQueue()
        init() {
            queue.name = "Particle setup"
            queue.maxConcurrentOperationCount = 2
            queue.qualityOfService = .userInitiated
        }
        func enqueue(_ job: consuming ExecutorJob) {
            let job = UnownedJob(job)
            queue.addOperation { [self] in job.runSynchronously(on: asUnownedTaskExecutor()) }
        }
    }

    private static let executor = Executor()
    /// How many there are, at work or in line, and the most at work at once. For tests.
    static let count = OSAllocatedUnfairLock(initialState: (alive: 0, working: 0, most: 0))

    private let condition = NSCondition()
    private var result: Result<ParticleStepper, any Error>?
    private var task: Task<Void, Never>?

    init(_ inputs: ParticleInputs) {
        Self.count.withLock { $0.alive += 1 }
        // The task keeps this and the document only until it ends.
        let task = Task.detached(executorPreference: Self.executor, priority: .userInitiated) { [self] in
            Self.count.withLock { $0.working += 1; $0.most = max($0.most, $0.working) }
            defer { Self.count.withLock { $0.working -= 1 } }
            finish(Result {
                try Task.checkCancellation()
                return try ParticleStepper(inputs)
            })
        }
        condition.withLock { self.task = task }
    }

    deinit { Self.count.withLock { $0.alive -= 1 } }

    func cancel() { condition.withLock { task }?.cancel() }

    private func finish(_ made: Result<ParticleStepper, any Error>) {
        condition.withLock { result = made; condition.broadcast() }
    }

    /// The result, or nil when it takes longer than that.
    func wait(_ seconds: Double) -> Result<ParticleStepper, any Error>? {
        condition.withLock {
            if result == nil { _ = condition.wait(until: Date(timeIntervalSinceNow: seconds)) }
            return result
        }
    }
}
