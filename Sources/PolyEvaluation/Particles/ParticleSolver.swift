import Foundation
import PolyCore
import os
import simd

/// Random numbers by seed, particle and purpose. Never a running sequence, so that no setting reshuffles another
/// and no thread can be early.
enum ParticleRandom {
    enum Channel: UInt64 { case face = 1, across, along, tilt, heading, speed, life, size, turn, axis, start, source, cell, depth }

    @inline(__always)
    static func bits(_ seed: UInt64, _ birth: UInt32, _ channel: Channel, _ part: UInt64 = 0) -> UInt64 {
        var x = seed &+ (UInt64(birth) &+ 1) &* 0x9e37_79b9_7f4a_7c15
        x = (x ^ (x >> 30)) &* 0xbf58_476d_1ce4_e5b9
        x ^= (channel.rawValue &+ part &* 64) &* 0xd6e8_feb8_6659_fd93
        x = (x ^ (x >> 27)) &* 0x94d0_49bb_1331_11eb
        x = (x ^ (x >> 31)) &* 0x9e37_79b9_7f4a_7c15
        return x ^ (x >> 32)
    }

    /// From 0 up to but not including 1.
    @inline(__always)
    static func unit(_ seed: UInt64, _ birth: UInt32, _ channel: Channel, _ part: UInt64 = 0) -> Double {
        Double(bits(seed, birth, channel, part) >> 11) * 0x1p-53
    }

    static func direction(_ seed: UInt64, _ birth: UInt32, _ channel: Channel) -> SIMD3<Double> {
        let z = 1 - 2 * unit(seed, birth, channel), angle = 2 * Double.pi * unit(seed, birth, channel, 1), r = max(0, 1 - z * z).squareRoot()
        return SIMD3(r * cos(angle), z, r * sin(angle))
    }
}

/// What a particle was born with. Computed from its number whenever it is needed.
struct ParticleTraits: Sendable {
    let emitter: ParticleEmitter

    @inline(__always)
    private func varied(_ item: ParticleEmitter.Varied, _ birth: UInt32, _ channel: ParticleRandom.Channel) -> Double {
        item.variation == 0 ? item.value : item.value * (1 + item.variation * (2 * ParticleRandom.unit(emitter.seed, birth, channel) - 1))
    }

    /// Seconds after the first frame. A burst comes first, and the stream is numbered after it.
    @inline(__always)
    func birthTime(_ birth: UInt32) -> Double { birth < emitter.burst ? 0 : Double(Int(birth) - emitter.burst) / emitter.rate }
    func life(_ birth: UInt32) -> Double { max(varied(emitter.life, birth, .life), 1e-6) }
    func speed(_ birth: UInt32) -> Double { varied(emitter.speed, birth, .speed) }
    func size(_ birth: UInt32) -> Double { varied(emitter.size, birth, .size) }

    /// How many are born up to and including a time.
    func born(by time: Double, before end: Double) -> Int {
        guard time >= 0, end > 0 else { return 0 }
        guard emitter.rate > 0 else { return emitter.burst }
        func isBorn(_ k: Int) -> Bool { let t = Double(k) / emitter.rate; return t <= time && t < end }
        var count = Int(min(time, end) * emitter.rate) + 1
        while count > 0, !isBorn(count - 1) { count -= 1 }
        while isBorn(count) { count += 1 }
        return emitter.burst + count
    }

    /// A direction inside a cone about `normal`, evenly over its cap.
    func heading(_ birth: UInt32, about normal: SIMD3<Double>) -> SIMD3<Double> {
        guard emitter.spread > 0 else { return normal }
        let z = 1 - ParticleRandom.unit(emitter.seed, birth, .tilt) * (1 - cos(emitter.spread))
        let angle = 2 * Double.pi * ParticleRandom.unit(emitter.seed, birth, .heading), r = max(0, 1 - z * z).squareRoot()
        let side = abs(normal.x) < 0.6 ? SIMD3<Double>(1, 0, 0) : SIMD3(0, 1, 0)
        let a = simd_normalize(simd_cross(normal, side)), b = simd_cross(normal, a)
        return normal * z + a * (r * cos(angle)) + b * (r * sin(angle))
    }

    func rotation(_ birth: UInt32, age: Double) -> simd_quatd {
        guard emitter.turn.value > 0 else { return simd_quatd(ix: 0, iy: 0, iz: 0, r: 1) }
        let angle = 2 * Double.pi * ParticleRandom.unit(emitter.seed, birth, .start) + varied(emitter.turn, birth, .turn) * age
        return simd_quatd(angle: angle, axis: ParticleRandom.direction(emitter.seed, birth, .axis))
    }

    /// The factor on the size at a share of the life.
    static func factor(_ curve: [SIMD2<Double>], at share: Double) -> Double {
        guard let first = curve.first, let last = curve.last else { return 1 }
        if share <= first.x { return first.y }
        if share >= last.x { return last.y }
        let next = curve.firstIndex { $0.x > share }!, a = curve[next - 1], b = curve[next]
        return a.y + (b.y - a.y) * ((share - a.x) / (b.x - a.x))
    }
}

// MARK: - State

struct Particle: Sendable {
    var position: SIMD3<Double>
    var velocity: SIMD3<Double>
    /// When its life is over, in seconds after the first frame.
    var end: Double
    var birth: UInt32
}

/// A particle that stuck to something, and where on it.
struct StuckParticle: Sendable {
    var local: SIMD3<Double>
    var rotation: simd_quatd
    var time: Double
    var end: Double
    var birth: UInt32
    /// Negative for the floor.
    var body: Int32
}

/// Everything the next frame needs, in full precision.
struct ParticleState: Sendable {
    var frame = -1
    var flying = [Particle]()
    /// Indices of stuck particles that still live.
    var stuck = [Int32]()
    /// How many have stuck so far.
    var stuckCount = 0
    /// How many were left out because too many were alive.
    var dropped = 0

    var bytes: Int { flying.count * MemoryLayout<Particle>.stride + stuck.count * 4 }
}

/// One solved frame, as it is kept for showing.
struct ParticleStep: Sendable {
    struct Entry: Sendable {
        var birth: UInt32
        var x: Float, y: Float, z: Float

        init(_ birth: UInt32, _ p: SIMD3<Double>) {
            self.birth = birth
            (x, y, z) = (Float(p.x), Float(p.y), Float(p.z))
        }
        var point: SIMD3<Float> { SIMD3(x, y, z) }
    }

    struct End: Sendable {
        var entry: Entry
        var time: Double
    }

    /// Relative to the anchor, by ascending birth number, as are all of these.
    var flying: [Entry]
    var stuck: [Int32]
    /// Birthplaces of the particles that were born since the frame before.
    var births: [Entry]
    /// Last places in flight of those that died or stuck since the frame before.
    var ends: [End]
    /// Places of the moving bodies. Empty when nothing moves.
    var bodies: [PhysicsPose]

    var bytes: Int {
        (flying.count + births.count) * MemoryLayout<Entry>.stride + ends.count * MemoryLayout<End>.stride + stuck.count * 4
            + bodies.count * MemoryLayout<PhysicsPose>.stride + 160
    }
}

// MARK: - Things in the way

struct ParticleBody: Sendable {
    var collider: any PhysicsCollider
    var friction: Double
    var bounce: Double
}

/// What acts on particles during one substep.
struct ParticleMedium: Sendable {
    var start: Double
    var end: Double
    var from: [PhysicsPose]
    var to: [PhysicsPose]
    /// Speed of the scene's air and its pull.
    var air: SIMD3<Double>
    var pull: SIMD3<Double>
    var forces: ForceSampler?
    var tree: ParticleBodyTree
}

/// Bounds of the bodies over one substep.
struct ParticleBodyTree: Sendable {
    private struct Node: Sendable {
        var lower: SIMD3<Double>, upper: SIMD3<Double>
        /// A body, or minus the index of the second child.
        var item: Int32
    }

    private var nodes = [Node]()
    /// Bodies without an end, such as the floor.
    private var endless = [Int32]()

    init(_ bodies: [ParticleBody], from: [PhysicsPose], to: [PhysicsPose]) {
        var items = [(Int32, PhysicsBounds)]()
        for i in bodies.indices {
            var box = bodies[i].collider.bounds(from[i])
            if from[i] != to[i] {
                box = box.union(bodies[i].collider.bounds(to[i]))
                // A turning body bulges past both ends.
                let turn = min(abs((from[i].rotation.inverse * to[i].rotation).angle), .pi)
                box = box.expanded(by: simd_length(box.upper - box.lower) * min(1, turn * turn / 8))
            }
            if simd_reduce_max(box.upper - box.lower) > 1e12 { endless.append(Int32(i)) } else { items.append((Int32(i), box)) }
        }
        if !items.isEmpty { build(&items, 0, items.count) }
    }

    private mutating func build(_ items: inout [(Int32, PhysicsBounds)], _ first: Int, _ last: Int) {
        let box = items[first..<last].dropFirst().reduce(items[first].1) { $0.union($1.1) }
        let index = nodes.count
        nodes.append(Node(lower: box.lower, upper: box.upper, item: items[first].0))
        guard last - first > 1 else { return }
        let size = box.upper - box.lower, axis = size.x >= size.y && size.x >= size.z ? 0 : (size.y >= size.z ? 1 : 2)
        items[first..<last].sort { ($0.1.lower[axis] + $0.1.upper[axis], $0.0) < ($1.1.lower[axis] + $1.1.upper[axis], $1.0) }
        let middle = (first + last) / 2
        build(&items, first, middle)
        nodes[index].item = -Int32(nodes.count)
        build(&items, middle, last)
    }

    /// Bodies whose bounds touch a box.
    @inline(__always)
    func visit(_ lower: SIMD3<Double>, _ upper: SIMD3<Double>, _ body: (Int) -> Void) {
        for i in endless { body(Int(i)) }
        guard !nodes.isEmpty else { return }
        nodes.withUnsafeBufferPointer { nodes in
            withUnsafeTemporaryAllocation(of: Int32.self, capacity: 64) { stack in
                var top = 1
                stack[0] = 0
                while top > 0 {
                    top -= 1
                    let index = stack[top], node = nodes[Int(index)]
                    guard all(node.lower .<= upper), all(lower .<= node.upper) else { continue }
                    if node.item >= 0 { body(Int(node.item)) } else {
                        stack[top] = -node.item
                        stack[top + 1] = index + 1
                        top += 2
                    }
                }
            }
        }
    }
}

// MARK: - Motion

/// Moves particles through one frame. They never meet each other, so each one can be solved on any thread.
struct ParticleMotion: Sendable {
    enum Fate { case flying, dead(Double), stuck(StuckParticle) }

    let traits: ParticleTraits
    let bodies: [ParticleBody]
    let media: [ParticleMedium]

    /// `time` is where the particle starts, inside the frame or at its beginning.
    func advance(_ p: inout Particle, from time: Double) -> Fate {
        let emitter = traits.emitter, born = traits.birthTime(p.birth), life = p.end - born, size = traits.size(p.birth)
        let meets = emitter.hit != .ignore && !bodies.isEmpty
        for medium in media where medium.end > time {
            let start = max(medium.start, time), end = min(medium.end, p.end), h = end - start
            guard h > 0 else { return .dead(max(p.end, start)) }
            var air = medium.air, pull = medium.pull
            if let forces = medium.forces {
                let force = forces.at(p.position, time: start, for: .particles)
                air += force.air
                pull += force.push
            }
            // Exact for steady air and pull, whatever the step.
            let k = emitter.drag, x = k * h
            let kept, moved, pulled: Double
            if x < 1e-4 {
                kept = 1 - x + x * x / 2
                moved = h * (1 - x / 2 + x * x / 6)
                pulled = h * h * (0.5 - x / 6 + x * x / 24)
            } else {
                kept = exp(-x)
                moved = -expm1(-x) / k
                pulled = (h - moved) / k
            }
            let push = air * k + pull
            let motion = p.velocity * moved + push * pulled, change = p.velocity * (kept - 1) + push * moved
            if meets {
                // A tenth of a millimetre at least, so that nothing slips through between two roundings.
                let radius = max(1e-4, size / 2 * ParticleTraits.factor(emitter.sizeOverLife, at: (end - born) / life))
                if let fate = collide(&p, motion, change, radius, start, end, medium) { return fate }
            } else {
                p.position += motion
                p.velocity += change
            }
            if p.end <= medium.end { return .dead(p.end) }
        }
        return .flying
    }

    private func pose(_ medium: ParticleMedium, _ body: Int, _ time: Double) -> PhysicsPose {
        let a = medium.from[body], b = medium.to[body]
        if a == b { return a }
        let s = (time - medium.start) / (medium.end - medium.start)
        if s <= 0 { return a }
        if s >= 1 { return b }
        return PhysicsPose(position: a.position + (b.position - a.position) * s, rotation: simd_slerp(a.rotation, b.rotation, s))
    }

    /// Metres that a particle keeps from what it touched. Otherwise rounding makes it hit the same place again and again.
    private static let gap = 1e-7

    /// Follows the way through up to six contacts. Whatever is left of the step after that is given up, never the wall.
    private func collide(_ p: inout Particle, _ whole: SIMD3<Double>, _ gained: SIMD3<Double>, _ radius: Double, _ start: Double, _ end: Double,
                         _ medium: ParticleMedium) -> Fate? {
        let emitter = traits.emitter
        var motion = whole, change = gained, time = start, last: (body: Int, local: SIMD3<Double>)?
        for _ in 0..<6 {
            var best = Double.infinity, normal = SIMD3<Double>.zero, body = -1, contact = SIMD3<Double>.zero
            let target = p.position + motion, margin = radius * 1.001 + 1e-6
            medium.tree.visit(simd_min(p.position, target) - margin, simd_max(p.position, target) + margin) { i in
                let collider = bodies[i].collider
                if medium.from[i] == medium.to[i] {
                    guard let hit = collider.cast(from: p.position, motion: motion, radius: radius, medium.from[i]), hit.fraction < best else { return }
                    (best, normal, body, contact) = (hit.fraction, hit.normal, i, p.position + motion * hit.fraction)
                } else {
                    // In the frame of the body, where it stands still.
                    let a = pose(medium, i, time), b = pose(medium, i, end), from = a.local(p.position), way = b.local(target) - from
                    guard let hit = collider.cast(from: from, motion: way, radius: radius, PhysicsPose()), hit.fraction < best else { return }
                    let now = pose(medium, i, time + (end - time) * hit.fraction)
                    (best, normal, body, contact) = (hit.fraction, now.rotation.act(hit.normal), i, now.point(from + way * hit.fraction))
                }
            }
            guard body >= 0 else {
                p.position = target
                p.velocity += change
                return nil
            }
            let now = time + (end - time) * best, place = pose(medium, body, now)
            p.position = contact
            if best == 0, let near = bodies[body].collider.closest(to: contact, place, limit: radius), near.distance < radius, simd_dot(near.normal, normal) > 0 {
                // It grew, or was born too close.
                p.position += near.normal * (radius - near.distance)
            }
            p.position += normal * Self.gap
            switch emitter.hit {
            case .die: return .dead(now)
            case .stick:
                let turn = traits.rotation(p.birth, age: now - traits.birthTime(p.birth))
                return .stuck(StuckParticle(local: place.local(p.position), rotation: place.rotation.inverse * turn, time: now, end: p.end,
                                            birth: p.birth, body: Int32(body)))
            case .bounce, .ignore: break
            }
            var carried = SIMD3<Double>.zero
            if medium.from[body] != medium.to[body] {
                // To where this spot of the body will be. For a turning body that differs from its speed at the moment.
                let local = place.local(p.position), rest = end - now, whole = medium.end - medium.start
                carried = rest > whole * 1e-3 ? (pose(medium, body, end).point(local) - p.position) / rest
                    : (medium.to[body].point(local) - medium.from[body].point(local)) / whole
                last = (body, local)
            } else { last = nil }
            var v = p.velocity + change * best - carried
            change *= 1 - best
            let inward = max(0, -simd_dot(v, normal)), pressed = max(0, -simd_dot(change, normal))
            // Something at rest is pressed down again in every step. That must not make it hop.
            let isResting = inward <= 2 * pressed + 1e-3
            let kept = isResting ? 0 : max(emitter.bounce, bodies[body].bounce)
            v += normal * (inward * (1 + kept))
            // Whatever flies off again is still pulled for the rest of the step.
            let held = isResting ? pressed : 0
            change += normal * held
            let across = v - normal * simd_dot(v, normal), speed = simd_length(across)
            if speed > 0 {
                let grip = (emitter.friction * bodies[body].friction).squareRoot() * (inward * (1 + kept) + held)
                v -= across * min(1, grip / speed)
            }
            p.velocity = v + carried
            time = now
            guard time < end else { p.velocity += change; return nil }
            motion = (p.velocity + change / 2) * (end - time)
        }
        // A body that is still on its way takes the particle along, unless something that stands still is behind it.
        guard let last else { return nil }
        let way = pose(medium, last.body, end).point(last.local) - p.position, margin = radius * 1.001 + 1e-6
        var free = 1.0
        medium.tree.visit(simd_min(p.position, p.position + way) - margin, simd_max(p.position, p.position + way) + margin) { i in
            guard medium.from[i] == medium.to[i], let hit = bodies[i].collider.cast(from: p.position, motion: way, radius: radius, medium.from[i]) else { return }
            free = min(free, hit.fraction)
        }
        p.position += way * free
        return nil
    }
}

/// Runs a job on every part of a range, on as many threads as there are. False when `keepGoing` stopped it.
/// The job may not depend on how the range is cut: the time a batch takes decides that, so that a stop is
/// noticed soon on a slow or busy Mac too. Batches never get so small that waiting for the threads costs more than the work.
enum ParticleThreads {
    /// Tests set the size of every batch here, to show that it changes nothing.
    @TaskLocal static var fixedBatch: Int?

    static func run(_ count: Int, part: Int = 512, keepGoing: () -> Bool, _ job: @Sendable (Range<Int>) -> Void) -> Bool {
        let most = part * 32, least = part
        let fixed = fixedBatch
        var start = 0, batch = fixed ?? least
        while start < count {
            guard keepGoing() else { return false }
            let end = min(count, start + batch), size = max(1, min(part, (batch + 31) / 32)), parts = (end - start + size - 1) / size, first = start
            let began = ContinuousClock.now
            if parts == 1 { job(start..<end) } else {
                DispatchQueue.concurrentPerform(iterations: parts) { i in job(first + i * size..<min(end, first + (i + 1) * size)) }
            }
            let took = ContinuousClock.now - began
            if fixed != nil { } else if took < .milliseconds(12) { batch = min(most, batch * 2) } else if took > .milliseconds(35) { batch = max(least, batch / 2) }
            start = end
        }
        return keepGoing()
    }
}

/// A buffer that several threads fill, each its own part.
struct ParticleBuffer<Element>: @unchecked Sendable {
    let pointer: UnsafeMutableBufferPointer<Element>
}
