import Foundation
import simd

/// A driven point relative to a moving parent. Lengths are metres and time is in seconds.
/// No document state lives here. A trajectory can be read from any thread in any order.
public struct DynamicBone: Codable, Hashable, Sendable {
    public typealias V = SIMD3<Double>
    public var frequency = 3.0
    public var damping = 0.7
    public var inertia = 0.7
    public var gravityResponse = 0.45
    public var travel = V(0.018, 0.028, 0.014)
    public var support = 0.0
    public var tiltDegrees = 9.0
    public init() {}

    public var valid: Bool {
        (0.5...16).contains(frequency) && (0.1...3).contains(damping)
            && (0...2).contains(inertia) && (0...2).contains(gravityResponse)
            && (0...1).contains(support) && (0...60).contains(tiltDegrees)
            && (0..<3).allSatisfy { (0...0.5).contains(travel[$0]) }
    }

    public struct Capsule: Sendable {
        public var a, b: V
        public var radius: Double
        public init(_ a: V, _ b: V, radius: Double) {
            self.a = a
            self.b = b
            self.radius = radius
        }
        fileprivate func separation(at p: V) -> V {
            let d = b - a
            return p - (a + d * min(1, max(0, simd_dot(p - a, d) / max(1e-16, simd_length_squared(d)))))
        }
    }

    public struct Anchor: Sendable {
        public var point: V
        public var axes: simd_quatd
        public var contacts: [Capsule]
        public var cut: Bool
        public init(_ point: V, axes: simd_quatd = simd_quatd(real: 1, imag: .zero),
                    contacts: [Capsule] = [], cut: Bool = false) {
            self.point = point
            self.axes = axes
            self.contacts = contacts
            self.cut = cut
        }
    }

    public enum Failure: Error, Equatable {
        case invalidParameters, badAnchor(Int), impossibleContact(sample: Int, collider: Int), unclosedLoop
    }

    public static let rate = 240
    public struct Response: Sendable {
        public let offsets: [V]
        public let interval: Double
        public func offset(at seconds: Double) -> V {
            guard seconds.isFinite, seconds > 0 else { return offsets[0] }
            let t = min(seconds / interval, Double(offsets.count - 1))
            let i = Int(t)
            return offsets[i] + (offsets[min(i + 1, offsets.count - 1)] - offsets[i]) * (t - Double(i))
        }
    }

    /// Samples include the terminal endpoint. Use a slightly shorter last-grid spacing
    /// over the full interval for durations that do not divide into exact 240 Hz steps.
    public func solve(_ anchors: [Anchor], neutral: simd_quatd, looping: Bool = false,
                      interval h: Double = 1.0 / 240, cancelled: () -> Bool = { false }) throws -> Response {
        guard valid, !anchors.isEmpty, (1.0 / 480...1.0 / 240 + 1e-12).contains(h),
              abs(neutral.length - 1) < 1e-6 else { throw Failure.invalidParameters }
        func finite(_ p: V) -> Bool { (0..<3).allSatisfy { abs(p[$0]) < 1e9 } }
        for (i, a) in anchors.enumerated() {
            if i % 64 == 0, cancelled() { throw CancellationError() }
            guard finite(a.point), abs(a.axes.length - 1) < 1e-6,
                  a.contacts.allSatisfy({ finite($0.a) && finite($0.b) && (0...100).contains($0.radius) })
            else { throw Failure.badAnchor(i) }
        }
        let last = anchors.count - 1
        let cycle = looping && last > 1 && !anchors.contains(where: \.cut)
        let free = 1 - support
        let limit = travel * free
        let w = 2 * Double.pi * frequency * (1 + support)
        let drag = 2 * w * (damping + support * 0.4)
        let g = V(0, -9.81, 0), localGravity = neutral.inverse.act(g)
        let stride = anchors[last].point - anchors[0].point
        var x = V.zero, v = V.zero, offsets = [V](repeating: .zero, count: last + 1)
        if support == 1 { return Response(offsets: offsets, interval: h) }

        func gravity(_ a: Anchor) -> V { (g - a.axes.act(localGravity)) * (gravityResponse * free) }
        // Add resistance only in the last 30% of each degree of freedom.
        // The stiffness and its first derivative meet the linear spring at
        // the transition. Leave the orthogonal axes free when one compresses.
        func resistance(_ distance: Double, _ bound: Double) -> Double {
            guard bound > 1e-10 else { return 1 }
            let t = min(1, max(0, (abs(distance) / bound - 0.7) / 0.3))
            return 1 + 4 * t * t
        }
        // Invert x * (base + spring * resistance(x)) = target. In the
        // transition band the function is strictly increasing. Solving at
        // the midpoint keeps the spring from adding energy on release.
        func displacement(_ target: Double, base: Double, spring: Double, bound: Double) -> Double {
            guard bound > 1e-10 else { return 0 }
            let linear = target / (base + spring)
            guard abs(linear) > 0.7 * bound else { return linear }
            let stiff = target / (base + spring * 5)
            guard abs(stiff) < bound else { return stiff }
            var lo = max(0.7 * bound, abs(stiff)), hi = min(bound, abs(linear))
            for _ in 0..<28 {
                let mid = (lo + hi) * 0.5
                if mid * (base + spring * resistance(mid, bound)) < abs(target) { lo = mid } else { hi = mid }
            }
            return target < 0 ? -hi : hi
        }
        func equilibrium(_ a: Anchor) -> V {
            var target = a.axes.inverse.act(gravity(a))
            for j in 0..<3 {
                target[j] = displacement(target[j], base: 0, spring: w * w, bound: limit[j])
            }
            return a.axes.act(target)
        }
        func acceleration(_ i: Int) -> V {
            if !cycle && (i == 0 || i == last) { return .zero }
            if anchors[i].cut || (i < last && anchors[i + 1].cut) { return .zero }
            let prev = i > 0 ? anchors[i - 1].point : anchors[last - 1].point - stride
            let next = i < last ? anchors[i + 1].point : anchors[1].point + stride
            return ((next - anchors[i].point) - (anchors[i].point - prev)) / (h * h)
        }
        func project(_ i: Int) throws {
            let a = anchors[i]
            // Keep the allowed box in attachment space. Remove only outward velocity.
            func constrain(_ bounds: V) {
                var p = a.axes.inverse.act(x), speed = a.axes.inverse.act(v)
                for j in 0..<3 {
                    let edge = min(bounds[j], max(-bounds[j], p[j]))
                    if (p[j] - edge) * speed[j] > 0 || limit[j] == 0 { speed[j] = 0 }
                    p[j] = edge
                }
                x = a.axes.act(p)
                v = a.axes.act(speed)
            }
            // Reserve room for the moving region, not only its center.
            // Inside one travel envelope the adjacent surface supports the
            // region. Fade back to free motion over the next envelope. Hard
            // contact below may still push the center up to its authored limit.
            let envelope = simd_length(travel)
            var room = 1.0
            if envelope > 1e-8 {
                for capsule in a.contacts where capsule.radius > 0 {
                    let clearance = simd_length(capsule.separation(at: a.point)) - capsule.radius
                    room = min(room, max(0, clearance / envelope - 1))
                }
            }
            constrain(limit * (room * room * (3 - 2 * room)))
            if !a.contacts.isEmpty {
                for _ in 0..<8 {
                    var moved = false
                    for shape in a.contacts {
                        let delta = shape.separation(at: a.point + x)
                        let distance = simd_length(delta)
                        if distance >= shape.radius - 1e-9 { continue }
                        let normal = distance > 1e-10 ? delta / distance : a.axes.act(V(0, 0, 1))
                        x += normal * (shape.radius - distance)
                        v -= normal * min(0, simd_dot(normal, v))
                        moved = true
                    }
                    if !moved { break }
                    constrain(limit)
                }
                for (j, shape) in a.contacts.enumerated() where
                    simd_length(shape.separation(at: a.point + x)) < shape.radius - 1e-5 {
                    throw Failure.impossibleContact(sample: i, collider: j)
                }
            }
            offsets[i] = a.axes.inverse.act(x)
        }
        x = equilibrium(anchors[0])
        try project(0)
        for _ in 0..<(cycle ? 32 : 1) {
            let start = x, velocity = v
            if last > 0 {
                for i in 1...last {
                    if i % 32 == 1, cancelled() { throw CancellationError() }
                    let a = anchors[i]
                    if a.cut {
                        x = equilibrium(a)
                        v = .zero
                    } else {
                        // Solve the midpoint in the current attachment axes.
                        // Average accelerations so a stop contributes one impulse.
                        let drive = (gravity(a) + gravity(anchors[i - 1])) * 0.5
                        let force = drive - (acceleration(i) + acceleration(i - 1)) * (0.5 * inertia * free)
                        let local = a.axes.inverse.act(x)
                        let speed = a.axes.inverse.act(v)
                        let load = a.axes.inverse.act(force)
                        var velocity = V.zero
                        for j in 0..<3 {
                            let damping = drag * resistance(local[j], limit[j]).squareRoot()
                            let base = 1 + damping * h * 0.5
                            let target = base * local[j] + (speed[j] + load[j] * h * 0.5) * (h * 0.5)
                            let middle = displacement(target, base: base, spring: w * w * h * h * 0.25,
                                                      bound: limit[j])
                            let stiffness = w * w * resistance(middle, limit[j])
                            velocity[j] = (speed[j] + (load[j] - local[j] * stiffness) * (h * 0.5))
                                / (base + stiffness * h * h * 0.25)
                        }
                        let mid = a.axes.act(velocity)
                        x += mid * h
                        v = 2 * mid - v
                    }
                    try project(i)
                }
            }
            if !cycle || (simd_distance(start, x) < 1e-7 && simd_distance(velocity, v) < 1e-5) {
                if cycle { offsets[0] = offsets[last] }
                return Response(offsets: offsets, interval: h)
            }
            offsets[0] = offsets[last]
        }
        throw Failure.unclosedLoop
    }
}

extension DynamicBone {
    public struct Control: Hashable, Codable, Sendable {
        public var joint: JointID
        public var settings: DynamicBone
        public var colliders: [Collider]
        public struct Collider: Hashable, Codable, Sendable {
            public var start, end: JointID
            public var radius: Double
            public init(_ start: JointID, _ end: JointID, radius: Double) {
                self.start = start
                self.end = end
                self.radius = radius
            }
        }
        public init(_ joint: JointID, settings: DynamicBone = .init(), colliders: [Collider] = []) {
            self.joint = joint
            self.settings = settings
            self.colliders = colliders
        }
    }
}
