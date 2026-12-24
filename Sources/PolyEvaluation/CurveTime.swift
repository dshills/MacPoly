import Foundation
import PolyCore

/// Where a curve and each of its modifiers read their input at one moment of the clip.
struct CurveTime {
    /// The tick inside the keys.
    let tick: Int64
    /// Each modifier with its own time. Stepped Time holds what is above it and leaves what is below it alone.
    let modifiers: [(ActionModifier, Int64)]
    private let extrapolation: TrackExtrapolation
    private let held: Int64

    init(_ tick: Int64, keyframes: [Keyframe], extrapolation: TrackExtrapolation, channel: ActionChannel?) {
        func inside(_ tick: Int64) -> Int64 {
            AnimationEvaluator.remapTickForExtrapolation(tick, keyframes: keyframes, extrapolation: extrapolation)
        }
        var held = tick, timed = [(ActionModifier, Int64)]()
        for modifier in (channel?.modifiers ?? []).reversed() {
            timed.append((modifier, inside(held)))
            held = modifier.inputTick(held)
        }
        modifiers = timed.reversed()
        self.tick = inside(held)
        self.extrapolation = extrapolation
        self.held = held
    }

    /// What Continue Slope and Cycle with Offset add outside the keys, for each axis.
    func extra(_ keys: [Keyframe], channel: ActionChannel?) -> [Double]? {
        guard extrapolation == .continueSlope || extrapolation == .cycleOffset, let first = keys.first, let last = keys.last,
              held < first.tick || held > last.tick else { return nil }
        if extrapolation == .cycleOffset {
            let span = Int128(last.tick) - Int128(first.tick), offset = Int128(held) - Int128(first.tick)
            guard span > 0 else { return nil }
            let runs = Double(offset / span - (offset < 0 && offset % span != 0 ? 1 : 0))
            return zip(first.value.components, last.value.components).map { ($1 - $0) * runs }
        }
        let after = held > last.tick
        let seconds = Double(Int128(held) - Int128(after ? last.tick : first.tick)) / Double(TimeClock.ticksPerSecond)
        return Self.slope(keys, atEnd: after, channel: channel).map { $0 * seconds }
    }

    /// Units a second at the first or last key, on the side of the other keys.
    private static func slope(_ keys: [Keyframe], atEnd: Bool, channel: ActionChannel?) -> [Double] {
        let count = keys[0].value.components.count
        let still = Array(repeating: 0.0, count: count)
        func tangent(_ values: [Double]?) -> [Double] { values?.count == count ? values! : still }
        guard keys.count > 1 else {
            guard keys[0].interpolation == .cubicHermite else { return still }
            return tangent(atEnd ? keys[0].outTangent : keys[0].inTangent)
        }
        let from = keys[atEnd ? keys.count - 2 : 0], to = keys[atEnd ? keys.count - 1 : 1]
        switch from.interpolation {
        case .step: return still
        case .cubicHermite: return tangent(atEnd ? to.inTangent : from.outTangent)
        case .linear:
            let seconds = Double(Int128(to.tick) - Int128(from.tick)) / Double(TimeClock.ticksPerSecond)
            guard seconds > 0 else { return still }
            let speed = channel?.eases?.first { $0.keyID == from.id }?.curve.speed(atEnd: atEnd) ?? 1
            return zip(from.value.components, to.value.components).map { ($1 - $0) / seconds * speed }
        }
    }
}

extension AnimationEvaluator {
    /// The share of a linear segment that has passed, with the ease of the key that starts it.
    static func eased(_ share: Double, _ key: Keyframe, _ channel: ActionChannel?) -> Double {
        guard let ease = channel?.eases?.first(where: { $0.keyID == key.id }) else { return share }
        return ease.curve.value(at: share)
    }
}
