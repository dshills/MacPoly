import Foundation
import PolyCore
import PolyEvaluation

/// What a large picture asks of this Mac.
public struct LargePictureEstimate: Sendable, Equatable {
    /// Memory on top of the scene, at any size.
    public static let memoryLimit = 1 << 30

    public let seconds: Double

    public init(seconds: Double) { self.seconds = seconds }

    /// Such as "about 12 minutes". Times are rounded, because they are measured on small parts of the picture.
    public var time: String {
        switch seconds {
        case ..<50: "less than a minute"
        case ..<90: "about a minute"
        case ..<(100 * 60): "about \(Int((seconds / 60).rounded())) minutes"
        default: "about \(String(format: "%g", (seconds / 1800).rounded() / 2)) hours"
        }
    }

    public var summary: String { "It takes \(time) and up to 1 GB of memory on top of the scene." }
}

public extension MetalPathTracer {
    /// Renders a large picture into a PNG file and returns it. The file stays on disk, so that the picture does not fill the memory.
    func renderLargePNG(packet: RenderPacket, plan: LargePicturePlan, settings: PathTracerSettings,
                        isCancelled: @escaping @Sendable () -> Bool = { false }, progress: (Double) -> Void = { _ in }) throws -> PathTraceOutput {
        let start = Date()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("MacPoly-\(UUID().uuidString).png")
        // The returned data keeps the contents until it is let go.
        defer { try? FileManager.default.removeItem(at: url) }
        let file = try TilePNG(url: url, width: plan.width, height: plan.height)
        try renderLarge(packet: packet, plan: plan, settings: settings, isCancelled: isCancelled, progress: progress) { rows in
            try file.append(x: 0, y: rows.row, width: plan.width, height: rows.count, rgba: rows.rgba8)
        }
        try file.finish()
        return PathTraceOutput(width: plan.width, height: plan.height, samplesRendered: max(2, min(4096, settings.samplesPerPixel)),
                               pngData: try Data(contentsOf: url, options: .alwaysMapped), rgba8SRGBBytes: [], aovs: nil,
                               renderTimeMilliseconds: Date().timeIntervalSince(start) * 1000, usedHardwareRayTracing: true)
    }
}
