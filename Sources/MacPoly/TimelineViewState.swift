import Foundation
import Observation
import PolyCore

/// What every tab of the timeline shares: the visible stretch of time and the open tab.
@MainActor @Observable
final class TimelineViewState {
    enum Tab: Hashable { case keys, curves, strips }

    /// Names on the left of every canvas. Time starts right of them, so frame `axis.firstFrame` is at this x.
    nonisolated static let labelWidth: CGFloat = 190
    /// Free space before the first and after the last frame when the whole clip shows.
    nonisolated static let margin: CGFloat = 14

    var tab = Tab.keys
    private(set) var axis = TimelineAxis(firstFrame: 0, framesPerPoint: 0.1)
    /// Width of the time area, without the names.
    private(set) var width: CGFloat = 0
    /// Until the artist zooms or pans, the whole clip stays in view.
    private(set) var showsWholeClip = true

    private struct Range: Equatable { let clip: ClipID?, first: Int, last: Int }
    private var range = Range(clip: nil, first: 0, last: 47)

    /// Call when the canvas gets a size or the clip may have changed.
    func layout(width: CGFloat, clip: ClipID?, frames: ClosedRange<Int>) {
        guard width > 40 else { return }
        let next = Range(clip: clip, first: frames.lowerBound, last: frames.upperBound)
        if next.clip != range.clip { showsWholeClip = true }
        guard next != range || width != self.width else { return }
        range = next
        self.width = width
        if showsWholeClip { showWholeClip() }
    }

    func showWholeClip() {
        show(Double(range.first)...Double(max(range.last, range.first + 1)))
        showsWholeClip = true
    }

    /// Keeps the marker in sight when the frame changes. The view turns like a page, so it stands still in between.
    func follow(_ frame: Int) {
        let x = axis.x(frame: Double(frame))
        guard width > 40, !(0...width).contains(x) else { return }
        let margin = Double(Self.margin) * axis.framesPerPoint
        var first = Double(frame) - margin
        // A page back ends at the marker, but shows no empty time before the clip. Otherwise Play would turn two pages each time it starts over.
        if x < 0 { first = max(Double(frame) + margin - Double(width) * axis.framesPerPoint, Double(min(frame, range.first)) - margin) }
        set(first: first, scale: axis.framesPerPoint)
    }

    /// Stands behind the frame field: "of 119", or the range while the frame lies outside of it.
    nonisolated static func rangeText(_ shown: ClosedRange<Int>, at frame: Int) -> String {
        shown.contains(frame) ? "of \(shown.upperBound)" : "outside \(shown.lowerBound) to \(shown.upperBound)"
    }

    func show(_ frames: ClosedRange<Double>) {
        let room = max(20, width - 2 * Self.margin), span = max(frames.upperBound - frames.lowerBound, 1)
        let scale = span / Double(room)
        set(first: frames.lowerBound - Double(Self.margin) * scale, scale: scale)
    }

    func pan(by points: CGFloat) {
        guard points != 0 else { return }
        set(first: axis.firstFrame - Double(points) * axis.framesPerPoint, scale: axis.framesPerPoint)
    }

    /// Zooms and keeps the frame under `x` in place. `x` starts at the time area.
    func zoom(by factor: Double, around x: CGFloat) {
        guard factor.isFinite, factor > 0 else { return }
        // Between 200 points for one frame and a million frames across the canvas.
        let scale = min(max(axis.framesPerPoint / factor, 0.005), 1_000_000 / max(Double(width), 100))
        set(first: axis.frame(x) - Double(x) * scale, scale: scale)
    }

    private func set(first: Double, scale: Double) {
        axis = TimelineAxis(firstFrame: min(max(first, -1e9), 1e9), framesPerPoint: scale)
        showsWholeClip = false
    }
}

extension TimelineAxis {
    /// Whole frames between two numbers on the ruler, at least `points` apart.
    func labelStep(points: Double = 56) -> Int {
        let wanted = max(1, framesPerPoint * points)
        guard wanted < 1e9 else { return 1_000_000_000 }
        var size = 1
        while true {
            for part in [1, 2, 5] where Double(size * part) >= wanted { return size * part }
            size *= 10
        }
    }

    /// The labelled frames inside a width.
    func labelFrames(width: CGFloat) -> StrideTo<Int> {
        let step = labelStep()
        let first = Int((min(max(firstFrame, -1e12), 1e12) / Double(step)).rounded(.up)) * step
        let last = min(max(frame(width), -1e12), 1e12)
        return stride(from: first, to: Int(last.rounded(.down)) + 1, by: step)
    }
}
