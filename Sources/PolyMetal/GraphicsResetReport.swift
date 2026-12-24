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

    /// What a person reads when repeating did not help.
    static func gaveUp(resets: Int, details: String) -> String {
        """
        The graphics processor was reset again and again, so this picture could not be finished (\(resets) resets). \
        Try again later. If it keeps happening, restart this Mac. Details: \(details)
        """
    }
#if DEBUG
    /// Interface pictures show what a person sees without a loss, and without tracing anything.
    public static func stage(_ event: Event) { tell(event) }
    public static var stagedFailure: any Error {
        TraceBatchFailure(cause: nil, message: gaveUp(resets: 6, details: "Trace at 1920×1080: Caused GPU Hang Error"))
    }
#endif

    /// What stays as a note once the picture is done.
    public static func summary(resets: Int, of what: String) -> String {
        "The graphics chip was reset \(resets == 1 ? "once" : "\(resets) times") while MacPoly rendered \(what). The lost work was repeated."
    }
}

/// Counts resets for a note.
public final class GraphicsResetCount: Sendable {
    private let count = OSAllocatedUnfairLock(initialState: 0)
    public init() {}
    public var resets: Int { count.withLock { $0 } }
    public func hear(_ event: GraphicsResetReport.Event) { if event == .repeating { count.withLock { $0 += 1 } } }
}
