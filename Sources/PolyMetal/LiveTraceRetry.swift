import Foundation

/// Decides when the live view may trace again after work was lost. It never waits, because the view runs on the main thread:
/// it names the time of the next attempt, and the view shows its other picture until then.
struct LiveTraceRetry {
    /// Losses that follow each other within `memory` seconds. More than this ends tracing until the person chooses it again.
    static let limit = 5
    static let memory = 60.0

    private(set) var losses = 0
    private(set) var gaveUp = false
    private var lastLoss = -Double.infinity
    private var notBefore = -Double.infinity
    /// The last loss was a reset of the graphics chip and not a scene that cannot be traced.
    private(set) var wasReset = false

    func mayTrace(at now: Double) -> Bool { !gaveUp && now >= notBefore }

    /// Returns the seconds until the next attempt, or nil when there is none.
    mutating func lost(at now: Double, reset: Bool) -> Double? {
        losses = now - lastLoss < Self.memory ? losses + 1 : 1
        lastLoss = now
        wasReset = reset
        guard losses <= Self.limit else {
            gaveUp = true
            return nil
        }
        let pause = 0.25 * pow(2, Double(losses - 1))
        notBefore = now + pause
        return pause
    }

    /// Forgets everything after a quiet minute.
    mutating func pictureChanged(at now: Double) { if now - lastLoss >= Self.memory { self = Self() } }

    /// Another scene may do better, unless the graphics processor itself was the trouble.
    mutating func sceneChanged() { if !wasReset { self = Self() } }
}
