import Foundation
import PolyCore

/// Time across a canvas. The dope sheet, curves, strips and ruler share one, so they line up.
struct TimelineAxis: Equatable {
    var firstFrame: Double
    var framesPerPoint: Double

    init(firstFrame: Double, framesPerPoint: Double) {
        self.firstFrame = firstFrame.isFinite ? firstFrame : 0
        self.framesPerPoint = framesPerPoint.isFinite && framesPerPoint > 0 ? framesPerPoint : 1
    }

    func x(frame: Double) -> CGFloat { CGFloat((frame - firstFrame) / framesPerPoint) }

    func frame(_ x: CGFloat) -> Double { firstFrame + Double(x) * framesPerPoint }

    func x(_ tick: Int64, _ clip: AnimationClip) -> CGFloat { x(frame: clip.frame(atTick: tick)) }

    /// The time under a point, on a whole frame when `snap` is set.
    func tick(_ x: CGFloat, _ clip: AnimationClip, snap: Bool) -> Int64 {
        let at = frame(x)
        guard at.isFinite else { return clip.startTick }
        let near = min(max(at, -1e9), 1e9)
        return snap ? clip.tick(atFrame: Int(near.rounded())) : TimeClock.secondsToTicks(near / clip.preciseFPS)
    }
}
