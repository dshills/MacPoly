import Foundation
import PolyCore
import simd

/// The arithmetic of the rules, without scenes or objects. Nothing here depends on earlier frames, so a frame looks the same
/// whether it was played or jumped to.
enum ObjectRuleSolver {
    // MARK: - Distance

    struct Pull {
        var target: SIMD3<Double>
        var rule: DistanceRule
        /// The direction in the world that the object slides along.
        var slide: SIMD3<Double>?
        var influence = 1.0

        /// How far the object is from where the rule wants it. A slack rope and a bumper that nothing touches want nothing.
        func gap(at p: SIMD3<Double>) -> Double {
            let miss = simd_distance(p, target) - max(0, rule.length)
            switch rule.way {
            case .rod: return miss
            case .rope: return max(0, miss)
            case .bumper: return min(0, miss)
            }
        }
    }

    /// Several distances are met together. When they cannot all be right, the object stands in the middle, and `miss` says how far off it is.
    static func place(_ p: SIMD3<Double>, _ pulls: [Pull]) -> (place: SIMD3<Double>, miss: Double) {
        let active = pulls.enumerated().filter { $0.element.influence > 0 }.sorted { ($0.element.influence, $1.offset) > ($1.element.influence, $0.offset) }.map(\.element)
        guard let first = active.first else { return (p, 0) }
        // Layers from the strongest rule down. A rule that fades out leaves without a jump, whatever the others do.
        var result = p * (1 - first.influence), miss = 0.0
        for index in active.indices {
            let share = active[index].influence - (index + 1 < active.count ? active[index + 1].influence : 0)
            guard share > 0 else { continue }
            let some = Array(active[...index]), place = meet(p, some)
            result += place * share
            miss = max(miss, some.map { abs($0.gap(at: place)) }.max()! * share)
        }
        return (result, miss)
    }

    /// All of them at full strength.
    private static func meet(_ start: SIMD3<Double>, _ pulls: [Pull]) -> SIMD3<Double> {
        if pulls.count == 1 { return single(start, pulls[0]) }
        let axis = pulls.lazy.compactMap(\.slide).first.flatMap { $0.normalized() }
        // Straight above a target every way is the same, so the first step has a direction of its own.
        var p = pulls.contains { simd_distance(start, $0.target) < 1e-9 } ? single(start, pulls[0]) : start
        func error(_ p: SIMD3<Double>) -> Double { pulls.reduce(0) { $0 + pow($1.gap(at: p), 2) } }
        var now = error(p), damping = 1e-6, mayStepAside = true
        /// Exactly between its targets every pull cancels out, although there may be a better place beside the line. Always looks the same way first.
        func aside() -> SIMD3<Double>? {
            guard mayStepAside, now > 1e-18 else { return nil }
            mayStepAside = false
            let reach = 1e-3 * max(1e-3, pulls.map { simd_distance(p, $0.target) }.max()!)
            return (axis.map { [$0] } ?? [SIMD3(0, 1, 0), SIMD3(1, 0, 0), SIMD3(0, 0, 1)]).map { p + $0 * reach }.first { error($0) < now * (1 - 1e-9) }
        }
        for _ in 0..<100 {
            var matrix = simd_double3x3(diagonal: SIMD3(repeating: 0)), slope = SIMD3<Double>.zero
            for pull in pulls {
                let gap = pull.gap(at: p), away = p - pull.target, distance = simd_length(away)
                guard gap != 0, distance > 1e-12 else { continue }
                var way = away / distance
                if let axis { way = axis * simd_dot(way, axis) }
                matrix += simd_double3x3(columns: (way * way.x, way * way.y, way * way.z))
                slope += way * gap
            }
            guard simd_length(slope) > 1e-13 else {
                guard let beside = aside() else { break }
                (p, now, damping) = (beside, error(beside), 1e-6)
                continue
            }
            var next = p, later = now
            while damping < 1e9 {
                next = p - (matrix + simd_double3x3(diagonal: SIMD3(repeating: damping))).inverse * slope
                later = error(next)
                if later < now { break }
                damping *= 10
            }
            guard later < now else {
                guard let beside = aside() else { break }
                (p, now, damping) = (beside, error(beside), 1e-6)
                continue
            }
            let step = simd_distance(next, p)
            (p, now, damping) = (next, later, max(damping / 10, 1e-9))
            if step < 1e-13 * max(1, simd_length(p)) {
                guard let beside = aside() else { break }
                (p, now, damping) = (beside, error(beside), 1e-6)
            }
        }
        return p
    }

    private static func single(_ p: SIMD3<Double>, _ pull: Pull) -> SIMD3<Double> {
        guard pull.gap(at: p) != 0 else { return p }
        let length = max(0, pull.rule.length), away = p - pull.target, distance = simd_length(away)
        guard let axis = pull.slide?.normalized() else {
            // Straight up when both are in the same place, so that the direction never depends on rounding.
            return pull.target + (distance > 1e-9 ? away / distance : SIMD3(0, 1, 0)) * length
        }
        // The point of the line that is closest to the target, and how far along the line the length reaches from there.
        let along = simd_dot(away, axis), middle = p - axis * along, side = simd_distance(middle, pull.target)
        let half = max(0, length * length - side * side).squareRoot()
        return middle + axis * (along < 0 ? -half : half)
    }

    // MARK: - Surface

    /// `pivot` is how high the pivot is when the object touches the ground, and `low` how far the object reaches below its pivot on a level floor.
    static func place(_ p: SIMD3<Double>, on ground: Double, _ rule: SurfaceRule, pivot: Double = 0, low: Double = 0) -> SIMD3<Double> {
        let floor = ground + rule.gap + pivot
        switch rule.way {
        case .rest: return SIMD3(p.x, floor, p.z)
        case .neverThrough: return SIMD3(p.x, max(p.y, floor), p.z)
        case .ride: return SIMD3(p.x, floor + p.y - low - rule.level, p.z)
        }
    }

    /// The turn from level ground to a slope by the shortest way, so that the object keeps its heading.
    static func lean(to normal: SIMD3<Double>) -> Quatd {
        guard var n = normal.normalized() else { return .identity }
        // A surface has two sides, and the object stands on the upper one.
        if n.y < 0 { n = -n }
        let axis = simd_cross(SIMD3(0, 1, 0), n)
        return Quatd(x: axis.x, y: axis.y, z: axis.z, w: 1 + n.y).normalized() ?? .identity
    }

    // MARK: - Size

    /// Mirrored axes stay mirrored.
    static func limit(_ size: SIMD3<Double>, _ smallest: SIMD3<Double>?, _ largest: SIMD3<Double>?) -> SIMD3<Double> {
        var result = size
        for i in 0..<3 {
            var value = abs(size[i])
            if let smallest { value = max(value, smallest[i]) }
            if let largest { value = min(value, largest[i]) }
            result[i] = size[i] < 0 ? -value : value
        }
        return result
    }

    // MARK: - Mix

    /// The mean of several places. Shares count in proportion to each other. Nil when none has a share.
    static func mix(_ places: [(place: Transform, share: Double)]) -> Transform? {
        let used = places.filter { $0.share > 0 }, total = used.reduce(0) { $0 + $1.share }
        guard let first = used.max(by: { $0.share < $1.share })?.place, total > 0, total.isFinite else { return nil }
        var position = SIMD3<Double>.zero, size = SIMD3<Double>.zero, turn = SIMD4<Double>.zero
        for (place, share) in used {
            let part = share / total, q = place.rotation.ensuredSignContinuity(relativeTo: first.rotation)
            position += place.translation * part
            size += place.scale * part
            turn += SIMD4(q.x, q.y, q.z, q.w) * part
        }
        return Transform(translation: position, rotation: Quatd(xyzw: turn).normalized() ?? first.rotation, scale: size)
    }

    // MARK: - Linked movement

    /// Turns are read around one axis alone, above -180 and up to 180 degrees.
    static func read(_ channel: LinkedMovement.Channel, of place: Transform) -> Double {
        let axis = channel.axis.unitVector
        switch channel.kind {
        case .move: return simd_dot(place.translation, axis)
        case .size: return simd_dot(place.scale, axis)
        case .turn:
            let q = place.rotation, angle = 2 * atan2(q.x * axis.x + q.y * axis.y + q.z * axis.z, q.w) * 180 / .pi
            return angle > 180 ? angle - 360 : angle <= -180 ? angle + 360 : angle
        }
    }

    static func value(_ source: Double, _ rule: LinkedMovement) -> Double {
        let from = rule.source, to = rule.result, range = from.end - from.start
        guard abs(range) > 1e-12 else { return to.start }
        var way = source
        // Counted around the middle of the range, so that a range may pass half a turn, and the reading starts anew as far from it as possible.
        if from.kind == .turn { way = (from.start + from.end) / 2 + (source - (from.start + from.end) / 2).remainder(dividingBy: 360) }
        var share = (way - from.start) / range
        if !rule.goesOn { share = min(1, max(0, share)) }
        return to.start + (to.end - to.start) * share
    }

    static func write(_ value: Double, _ channel: LinkedMovement.Channel, to place: Transform) -> Transform {
        var result = place
        let axis = channel.axis.unitVector
        switch channel.kind {
        case .move: result.translation += axis * (value - simd_dot(place.translation, axis))
        case .size: result.scale += axis * (value - simd_dot(place.scale, axis))
        case .turn: result.rotation = (place.rotation * Quatd(axis: axis, angleDegrees: value - read(channel, of: place))).normalized() ?? place.rotation
        }
        return result
    }
}
