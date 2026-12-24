import Darwin

/// How finely a curve is shown during one drag. When steps take too long, later steps use fewer samples.
/// The caller stores the full curve when the drag ends.
public struct CurvePreviewDetail: Sendable {
    /// Leaves room for drawing within a frame of 16 ms.
    public static let budget = 9.0

    public private(set) var maxVertices = 40_000
    private var slowSteps = 0
    /// The limit and the time before the last reduction.
    private var before: (maxVertices: Int, milliseconds: Double)?
    private var isFinal = false

    public init() {}

    public func shown(_ curve: CurveSource) -> CurveSource { curve.simplified(maxVertices: maxVertices) }

    /// Tells how long a step with this curve took.
    public mutating func record(_ milliseconds: Double, showing curve: CurveSource) {
        guard !isFinal, !curve.fill, milliseconds > Self.budget else { slowSteps = 0; return }
        slowSteps += 1
        // The first step also pays for preparations, and one slow step can be an accident.
        guard slowSteps == 2 else { return }
        slowSteps = 0
        if let before, milliseconds > before.milliseconds * 0.8 {
            // Fewer samples did not help, so something else is slow and the curve can look its best.
            maxVertices = before.maxVertices
            isFinal = true
            return
        }
        before = (maxVertices, milliseconds)
        maxVertices = max(1, Int(Double(curve.sweepVertices) * Self.budget * 0.8 / milliseconds))
    }

    /// Runs a step and records its processor time, which other programs do not change much.
    public mutating func measuring<T>(_ curve: CurveSource, _ step: () throws -> T) rethrows -> T {
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        defer { record(Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e6, showing: curve) }
        return try step()
    }
}

extension CurveSource {
    var sweepVertices: Int { max(1, segmentCount) * (basis == .poly ? 1 : resolution) * (profile?.sideCount ?? profileSides) }
}
