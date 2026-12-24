import Foundation

/// Watches over a picture that is averaged from several frames while the view stands still. A frame lost in a graphics reset leaves the
/// average damaged, and nothing else would notice. Whoever averages keeps one of these:
/// call `startOver` with every new average, remember `run` with each frame, and report a frame that did not complete with `lost`.
@MainActor
final class AverageGuard {
    /// One average. Frames of an earlier one say nothing about the present one.
    final class Run: Sendable {}
    enum Loss: Equatable { case averageAgain(after: Double), stop }

    private(set) var run = Run()
    private var retry = LiveTraceRetry()

    func startOver() { run = Run() }

    /// False for a while after a loss. Show single frames until then.
    func mayAverage(at now: Double) -> Bool { retry.mayTrace(at: now) }

    /// Nil when the frame belongs to an earlier average. Otherwise the present one is damaged and has to start over.
    func lost(_ run: Run, at now: Double) -> Loss? {
        guard run === self.run else { return nil }
        startOver()
        return retry.lost(at: now, reset: true).map { .averageAgain(after: $0) } ?? .stop
    }

    /// Averaging only refines a picture, so it may try again with a new one after a quiet minute.
    func pictureChanged(at now: Double) { retry.pictureChanged(at: now) }
}
