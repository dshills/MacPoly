import Foundation
import PolyCore
import PolyMetal

/// The line above the Render button. It follows the job it was written for, so it never says "Rendering" about a finished picture.
public struct RenderNotice: Sendable, Equatable {
    /// Where the job is now.
    public enum Stage: Sendable, Equatable {
        case working, cancelling, done, cancelled
        case failed(String)
    }

    /// The picture, folder or movie, by name.
    public let file: String
    /// What the line says while the job is working.
    public let working: String
    /// What the picture does without. It stays with the line until the end.
    public let note: String?

    public init(file: String, working: String, note: String? = nil) {
        self.file = file
        self.working = working
        self.note = note
    }

    /// A large picture is made in tiles of one moment. It is rendered all the same, and every route says so.
    public static func leftOut(_ settings: RenderSettings, _ tracing: PathTracerSettings) -> String? {
        guard settings.isLarge, tracing.motionBlurShutter > 0 else { return nil }
        return "Motion blur is left out, because it works on pictures of up to \(RenderSettings.maxDimension) pixels a side."
    }

    public func text(_ stage: Stage) -> String {
        switch stage {
        case .working: return [working, note].compactMap { $0 }.joined(separator: " ")
        case .cancelling: return "Cancelling “\(file)”…"
        case .done: return ["“\(file)” is done.", note].compactMap { $0 }.joined(separator: " ")
        case .cancelled: return "“\(file)” was cancelled."
        case .failed(let reason): return reason.isEmpty ? "“\(file)” could not be rendered." : "“\(file)” could not be rendered: \(reason)"
        }
    }
}

public extension RenderJobState {
    var noticeStage: RenderNotice.Stage {
        switch self {
        case .queued, .preflighting, .running: return .working
        case .cancelling: return .cancelling
        case .completed: return .done
        case .cancelled: return .cancelled
        case .failed(let reason): return .failed(reason)
        }
    }
}
