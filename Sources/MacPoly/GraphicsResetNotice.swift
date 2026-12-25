import Accessibility
import Foundation
import Observation
import PolyMetal
import SwiftUI

/// The quiet line that tells a person about a reset of the graphics chip while a picture goes on.
/// Every place that makes realistic pictures has one of these beside its progress.
@MainActor @Observable
final class GraphicsResetNotice {
    static let picture = GraphicsResetReport.note
    static let liveView = "The graphics chip was reset. Ray Traced goes on in a moment."
    static let liveViewStopped = """
        The graphics chip was reset several times, so Ray Traced stopped. Choose it again to retry. If it keeps happening, restart this Mac.
        """
    /// Checks listen here instead of to VoiceOver.
    @ObservationIgnored static var say: (String) -> Void = { text in
        var words = AttributedString(text)
        words.accessibilitySpeechAnnouncementPriority = .low // Waits until VoiceOver has finished what it is saying.
        AccessibilityNotification.Announcement(words).post()
    }

#if DEBUG
    /// Interface pictures show a loss without rendering anything.
    enum Staged { case waiting, givenUp }
    @ObservationIgnored static var staged: Staged?
#endif

    private(set) var isShown = false
    let text: String
    /// Some repeats take a quarter of a second, and nobody can read that fast.
    private let readingTime: Duration
    /// The live view never ends, so there each reset is news once the line was gone. A picture says it once.
    private let isLive: Bool
    @ObservationIgnored private var run = 0
    @ObservationIgnored private var hasSpoken = false
    @ObservationIgnored private var since = ContinuousClock.now
    @ObservationIgnored private var hiding: Task<Void, Never>?

    init(_ text: String = picture, isLive: Bool = false, readingTime: Duration = .seconds(4)) {
        self.text = text
        self.isLive = isLive
        self.readingTime = readingTime
    }

    /// Starts a picture. What an earlier one still reports is ignored from now on.
    func begin() -> GraphicsResetReport.Listener {
        end()
        let id = run
        return { [weak self] event in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.run == id else { return }
                    self.hear(event)
                }
            }
        }
    }

    func hear(_ event: GraphicsResetReport.Event) {
        hiding?.cancel()
        hiding = nil
        switch event {
        case .repeating:
            if !isShown { since = .now }
            isShown = true
            if !hasSpoken { Self.say(text) }
            hasSpoken = true
        case .caughtUp:
            guard isShown else { return }
            let left = readingTime - (.now - since)
            guard left > .zero else { return hide() }
            hiding = Task { [weak self] in
                do { try await Task.sleep(for: left) } catch { return }
                self?.hide()
            }
        case .gaveUp: hide() // The error says the rest.
        }
    }

    private func hide() {
        isShown = false
        if isLive { hasSpoken = false }
    }

    /// The picture is done, failed or was cancelled.
    func end() {
        run += 1
        hiding?.cancel()
        hiding = nil
        isShown = false
        hasSpoken = false
    }

    /// Makes a picture away from the main thread and shows this line while lost work is repeated.
    func rendering<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let listener = begin(), id = run
        defer { if run == id { end() } }
#if DEBUG
        if let staged = Self.staged {
            listener(.repeating)
            // Detached like the real work, which goes on when its view is laid out anew.
            return try await Task.detached { () async throws -> T in
                try await Task.sleep(for: staged == .waiting ? .seconds(60) : .milliseconds(100))
                throw GraphicsResetReport.stagedFailure
            }.value
        }
#endif
        return try await Task.detached(priority: .userInitiated) {
            try await GraphicsResetReport.listening(listener) { try await work() }
        }.value
    }
}

/// Takes no room while there is nothing to say.
struct GraphicsResetLine: View {
    let notice: GraphicsResetNotice?
    var size: CGFloat = 11.5

    var body: some View {
        if let notice, notice.isShown {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "arrow.clockwise").font(.system(size: size - 1.5, weight: .medium)).accessibilityHidden(true)
                Text(notice.text).fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: size))
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("macpoly.render.resetNotice")
        }
    }
}
