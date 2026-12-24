import Foundation
import PolyCore
import PolyEvaluation
import simd

/// Turns sampled motion from another program into a clip. Importers sample every frame and
/// every key between frames, and this keeps only the samples that have to stay keys.
struct MotionClip {
    struct Sample {
        /// The file's own time: ticks in FBX, time codes in USD, seconds in Alembic.
        var time: Double
        var tick: Int64
    }

    static let maximumSamples = 4_000_000
    static let maximumFrames = 100_000

    var clip: AnimationClip
    /// Lens settings that change. They are curves of a property, not tracks of the clip.
    private(set) var curves = [PropertyCurve]()
    var isEmpty: Bool { clip.tracks.isEmpty && curves.isEmpty }
    let samples: [Sample]
    private let ticks: [Int64]

    /// `perSecond` is how many units of file time make a second. `keys` are times that must not be lost between two frames.
    init(name: String, rate: (fps: Int, exact: RationalRate?, value: Double), start: Double, stop: Double, perSecond: Double, keys: Set<Double>) throws {
        let first = (start / perSecond * rate.value + 1e-4).rounded(.down), last = (stop / perSecond * rate.value - 1e-4).rounded(.up)
        guard abs(first) < 1e7, abs(last) < 1e7, last - first <= Double(Self.maximumFrames) else {
            throw ExchangeError.invalidInput("‘\(name)’ is longer than 100,000 frames. Shorten it, or import the file without animation.")
        }
        clip = AnimationClip(name: name.isEmpty ? "Animation" : name, fps: rate.fps, startFrame: Int(first), endFrame: Int(max(first, last)),
                             action: rate.exact.map { ActionSettings(frameRate: $0) })
        var all = [Sample]()
        for frame in clip.startFrame...clip.endFrame { all.append(.init(time: Double(frame) / rate.value * perSecond, tick: clip.tick(atFrame: frame))) }
        // Keys between frames keep corners and jumps where they belong.
        let grid = all.map(\.time), slack = perSecond / 100_000
        for time in keys.sorted() where time >= start && time <= stop {
            var low = 0, high = grid.count
            while low < high { let mid = (low + high) / 2; if grid[mid] < time - slack { low = mid + 1 } else { high = mid } }
            if low < grid.count, grid[low] <= time + slack { continue }
            all.append(.init(time: time, tick: TimeClock.secondsToTicks(time / perSecond)))
        }
        all.sort { $0.tick < $1.tick }
        samples = all.enumerated().filter { $0.offset == 0 || all[$0.offset - 1].tick < $0.element.tick }.map(\.element)
        ticks = samples.map(\.tick)
    }

    /// Whole rates stay whole, and broadcast rates keep their exact fraction.
    static func rate(_ requested: Double?) -> (fps: Int, exact: RationalRate?, value: Double) {
        guard let rate = requested, rate >= 1, rate <= Double(TimeClock.maxFPS) else { return (30, nil, 30) }
        let whole = rate.rounded()
        if abs(rate - whole) < 1e-4 { return (Int(whole), nil, whole) }
        let broadcast = (rate * 1001).rounded()
        let exact = abs(broadcast / 1001 - rate) < 1e-4 && broadcast.truncatingRemainder(dividingBy: 1000) == 0
            ? try? RationalRate(Int(broadcast), 1001) : try? RationalRate(Int((rate * 1000).rounded()), 1000)
        return (max(1, Int(whole)), exact, exact?.value ?? whole)
    }

    private func share(_ a: Int, _ b: Int, _ m: Int) -> Double { Double(ticks[m] - ticks[a]) / Double(ticks[b] - ticks[a]) }

    mutating func vectors(_ target: TrackTarget, _ values: [SIMD3<Double>], _ holds: [Bool]? = nil, rest: SIMD3<Double>) {
        let tolerance = 1e-6
        let keys = Self.reduce(values.count, holds: holds, same: { simd_distance(values[$0], values[$1]) <= tolerance * 1e-3 }) { a, b, m in
            simd_distance(values[a] + (values[b] - values[a]) * share(a, b, m), values[m]) <= tolerance
        }
        if keys.count == 1, simd_distance(values[0], rest) <= tolerance { return }
        clip.tracks.append(.init(target: target, keyframes: keys.map { .init(tick: ticks[$0.index], value: .vec3(values[$0.index]), interpolation: $0.step ? .step : .linear) }))
    }

    mutating func turns(_ target: TrackTarget, _ raw: [Quatd], _ holds: [Bool]? = nil, rest: Quatd) {
        // The same rotation has two signs. Stay on one side so that nothing flips.
        var values = raw
        for i in values.indices { values[i] = values[i].ensuredSignContinuity(relativeTo: i == 0 ? rest : values[i - 1]) }
        func gap(_ a: Quatd, _ b: Quatd) -> Double { min(simd_distance(a.xyzw, b.xyzw), simd_distance(a.xyzw, -b.xyzw)) }
        let keys = Self.reduce(values.count, holds: holds, same: { gap(values[$0], values[$1]) <= 1e-9 }) { a, b, m in
            // Long arcs between two keys would take the short way round.
            guard simd_dot(values[a].xyzw, values[b].xyzw) > 0.5 else { return false }
            return gap(Quatd.slerp(values[a], values[b], t: share(a, b, m)), values[m]) <= 1e-6
        }
        if keys.count == 1, gap(values[0], rest) <= 1e-7 { return }
        clip.tracks.append(.init(target: target, keyframes: keys.map { .init(tick: ticks[$0.index], value: .quat(values[$0.index]), interpolation: $0.step ? .step : .linear) }))
    }

    /// `scale` is the size of a typical value, which sets how exact the result has to be.
    mutating func numbers(_ target: TrackTarget, _ values: [Double], _ holds: [Bool]? = nil, rest: Double, scale: Double = 1) {
        let keys = keys(values, holds, rest: rest, scale: scale)
        if !keys.isEmpty { clip.tracks.append(.init(target: target, keyframes: keys)) }
    }

    /// Shift, focus distance and f-stop of a camera. Its rest lens has to have the setting.
    mutating func lens(_ id: ObjectID, _ channel: AnimatedChannel, _ values: [Double], _ holds: [Bool]? = nil, of optics: CameraOptics) {
        guard let rest = optics.value(of: channel) else { return }
        let range = switch channel {
        case .cameraFocusDistance: CameraFocus.distanceRange
        case .cameraFStop: CameraFocus.fStopRange
        default: CameraOptics.shiftRange
        }
        let values = values.map { $0.isFinite ? min(range.upperBound, max(range.lowerBound, $0)) : rest }
        let keys = keys(values, holds, rest: rest, scale: rest)
        if !keys.isEmpty { curves.append(.init(clipID: clip.id, target: .init(id.rawValue, channel), keys: keys)) }
    }

    /// No keys when the value never leaves its rest.
    private func keys(_ values: [Double], _ holds: [Bool]?, rest: Double, scale: Double) -> [Keyframe] {
        let tolerance = 1e-6 * max(1, scale)
        let keys = Self.reduce(values.count, holds: holds, same: { abs(values[$0] - values[$1]) <= tolerance * 1e-3 }) { a, b, m in
            abs(values[a] + (values[b] - values[a]) * share(a, b, m) - values[m]) <= tolerance
        }
        if keys.count == 1, abs(values[0] - rest) <= tolerance { return [] }
        return keys.map { .init(tick: ticks[$0.index], value: .scalar(values[$0.index]), interpolation: $0.step ? .step : .linear) }
    }

    /// Puts the clip and its curves into a scene, and shows it if no other clip is active.
    func add(to snapshot: inout DocumentSnapshot) {
        snapshot.clips[clip.id] = clip
        if snapshot.renderSettings.activeClipID == nil { snapshot.renderSettings.activeClipID = clip.id }
        guard !curves.isEmpty else { return }
        var animation = snapshot.propertyAnimation ?? PropertyAnimation()
        animation.curves += curves
        snapshot.propertyAnimation = animation
    }

    mutating func transforms(_ id: ObjectID, _ values: [Transform], _ holds: [Bool]? = nil, rest: Transform) {
        vectors(.objectTranslation(id), values.map(\.translation), holds, rest: rest.translation)
        turns(.objectRotation(id), values.map(\.rotation), holds, rest: rest.rotation)
        vectors(.objectScale(id), values.map(\.scale), holds, rest: rest.scale)
    }

    mutating func joint(_ skeleton: SkeletonID, _ id: JointID, _ values: [Transform], _ holds: [Bool]? = nil, rest: Transform) {
        vectors(.jointTranslation(skeleton, id), values.map(\.translation), holds, rest: rest.translation)
        turns(.jointRotation(skeleton, id), values.map(\.rotation), holds, rest: rest.rotation)
    }

    /// The size of a bone, if it changes. False when it would turn the bone inside out.
    mutating func size(_ skeleton: SkeletonID, _ id: JointID, _ values: [SIMD3<Double>], _ holds: [Bool]? = nil, rest: SIMD3<Double>) -> Bool {
        guard values.contains(where: { simd_distance($0, rest) > 1e-5 }) else { return true }
        let count = clip.tracks.count
        vectors(.jointScale(skeleton, id), values, holds, rest: rest)
        guard clip.tracks.count > count, !AnimationEvaluator.validateScaleTrack(clip.tracks[count]).isEmpty else { return true }
        clip.tracks.removeLast()
        return false
    }

    /// A move that ends as it began repeats without showing that moment twice.
    mutating func closeLoop() {
        let last = clip.tick(atFrame: clip.endFrame)
        let all = clip.tracks.map(\.keyframes) + curves.map(\.keys)
        guard clip.endFrame - clip.startFrame >= 2, all.contains(where: { $0.count > 1 }), all.allSatisfy({ keys in
            guard keys.count > 1, let a = keys.first, let b = keys.last else { return true }
            guard b.tick == last else { return false }
            switch (a.value, b.value) {
            case (.vec3(let x), .vec3(let y)): return simd_distance(x, y) <= 1e-4 * max(1, simd_length(x))
            case (.scalar(let x), .scalar(let y)): return abs(x - y) <= 1e-4 * max(1, abs(x))
            case (.quat(let x), .quat(let y)): return min(simd_distance(x.xyzw, y.xyzw), simd_distance(x.xyzw, -y.xyzw)) <= 1e-4
            default: return false
            }
        }) else { return }
        clip.terminalKeyFrame = clip.endFrame
        clip.endFrame -= 1
    }

    /// Picks the samples that have to stay keys. A held stretch becomes a step.
    static func reduce(_ count: Int, holds: [Bool]?, same: (Int, Int) -> Bool, fits: (_ from: Int, _ to: Int, _ middle: Int) -> Bool) -> [(index: Int, step: Bool)] {
        guard count > 1, (1..<count).contains(where: { !same(0, $0) }) else { return count > 0 ? [(0, false)] : [] }
        func held(_ index: Int) -> Bool { holds?[index] ?? false }
        var result = [(index: Int, step: Bool)](), i = 0
        while i < count - 1 {
            var j = i + 1
            if held(i) {
                while j < count - 1, held(j), same(i, j) { j += 1 }
                // A stretch that ends where it began needs no jump.
                result.append((i, !same(i, j)))
            } else {
                while j + 1 < count, !held(j), j - i < 512, (i + 1...j).allSatisfy({ fits(i, j + 1, $0) }) { j += 1 }
                result.append((i, false))
            }
            i = j
        }
        result.append((count - 1, false))
        return result
    }
}
