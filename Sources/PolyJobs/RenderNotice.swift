import Foundation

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

    public init(file: String, working: String) {
        self.file = file
        self.working = working
    }

    public func text(_ stage: Stage) -> String {
        switch stage {
        case .working: return working
        case .cancelling: return "Cancelling “\(file)”…"
        case .done: return "“\(file)” is done."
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
