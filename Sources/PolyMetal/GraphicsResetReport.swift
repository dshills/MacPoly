import os

/// Tells whoever asked for a picture that a reset of the graphics chip took some of its work and that the work is being repeated.
/// The listener belongs to the task that renders, so every path that ends in the path tracer reports without passing anything along.
/// A detached task starts without one: use `carried` there.
public enum GraphicsResetReport {
    public enum Event: Sendable, Equatable {
        /// Work was lost. MacPoly waits a moment and does it again.
        case repeating
        /// The picture is past the place where the work was lost.
        case caughtUp
        /// Repeating did not help, so there is no picture. The details are for the log, scripts and agents.
        case gaveUp(details: String)
    }
    /// Called on the thread that renders.
    public typealias Listener = @Sendable (Event) -> Void
    public static let note = "The graphics chip was reset. MacPoly is continuing your picture."

    @TaskLocal private static var listener: Listener?

    static func tell(_ event: Event) { listener?(event) }

    /// Listeners add up: a job keeps its notes, and the tool that started the job hears the same.
    private static func adding(_ listener: @escaping Listener) -> Listener {
        guard let outer = self.listener else { return listener }
        return { listener($0); outer($0) }
    }

    public static func listening<T>(_ listener: @escaping Listener, _ work: () throws -> T) rethrows -> T {
        try $listener.withValue(adding(listener), operation: work)
    }

    public static func listening<T>(_ listener: @escaping Listener, isolation: isolated (any Actor)? = #isolation,
                                    _ work: () async throws -> T) async rethrows -> T {
        try await $listener.withValue(adding(listener), operation: work)
    }

    /// Work for a detached task that keeps the listener of the task it was made in.
    public static func carried<Input, T>(_ work: @escaping @Sendable (Input) throws -> T) -> @Sendable (Input) throws -> T {
        guard let listener else { return work }
        return { input in try $listener.withValue(listener) { try work(input) } }
    }

    /// The error after repeating did not help. A person reads what to do, without the technical part.
    static func giveUp(resets: Int, details: String) -> TraceBatchFailure {
        Logger(subsystem: "com.macpoly", category: "Render")
            .error("Gave up a picture after \(resets) graphics resets. The last one: \(details, privacy: .public)")
        tell(.gaveUp(details: details))
        return TraceBatchFailure(cause: nil, message: "The graphics chip was reset \(resets) times\(advice)")
    }
    private static let advice = ", so this picture could not be finished. Try again later. If it keeps happening, restart this Mac."

    /// Whether a message already says all a person needs, so that no "Render failed" belongs before it.
    /// Errors change their type on the way to a job, but not their text.
    public static func isExplained(_ message: String) -> Bool { message.hasSuffix(advice) }

    /// What a command says while it renders.
    public static func line(for event: Event) -> String? {
        switch event {
        case .repeating: note
        case .caughtUp: nil
        case .gaveUp(let details): "Last graphics reset: \(details)"
        }
    }
#if DEBUG
    /// Interface pictures show what a person sees without a loss, and without tracing anything.
    public static func stage(_ event: Event) { tell(event) }
    public static var stagedFailure: any Error { giveUp(resets: 6, details: "Trace at 1920×1080: Caused GPU Hang Error") }
#endif
}

/// Counts resets for a note that stays with a job or an answer.
public final class GraphicsResetCount: Sendable {
    private let heard = OSAllocatedUnfairLock(initialState: (resets: 0, details: String?.none))
    public init() {}
    public var resets: Int { heard.withLock { $0.resets } }

    public func hear(_ event: GraphicsResetReport.Event) {
        heard.withLock {
            switch event {
            case .repeating: $0.resets += 1
            case .caughtUp: break
            case .gaveUp(let details): $0 = ($0.resets + 1, details) // The last reset was not repeated any more.
            }
        }
    }

    /// Nil without a reset. The technical part is here, because scripts and agents read this.
    public func summary(of what: String) -> String? {
        let (resets, details) = heard.withLock { $0 }
        guard resets > 0 else { return nil }
        let times = resets == 1 ? "once" : "\(resets) times"
        return "The graphics chip was reset \(times) while MacPoly rendered \(what). "
            + (details.map { "MacPoly gave up. The last reset: \($0)" } ?? "The lost work was repeated.")
    }
}
