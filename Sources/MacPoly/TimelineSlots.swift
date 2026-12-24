import SwiftUI
import PolyCore

// The strips and markers fill these, see StripsPanel.swift and MarkerRuler.swift. `TimelineWorkspaceView` places them.
//
// Every canvas shares `editor.timeline`: names take `TimelineViewState.labelWidth` on the left, and right of them
// a frame is at `timeline.axis.x(frame:)`. Scroll with `timeline.pan(by:)` and `timeline.zoom(by:around:)`.

/// The clip a tab shows, and the playhead in frames of that clip.
@MainActor
struct TimelineSource {
    let clip: AnimationClip
    let playhead: Double
    let seek: (Int) -> Void

    /// For the ruler above the strips: always the clip that plays.
    static func shot(_ editor: DocumentEditorState) -> TimelineSource? {
        editor.activeClip.map { clip in
            TimelineSource(clip: clip, playhead: Double(editor.currentFrame)) { editor.currentFrame = $0 }
        }
    }

    /// For the key and curve editors. While the keys of a strip are open, this is its source clip with the playhead
    /// mapped into it.
    static func keys(_ editor: DocumentEditorState) -> TimelineSource? {
        guard let clip = editor.activeClip, let strip = clip.openStrip, let source = editor.snapshot.clips[strip.clipID] else { return shot(editor) }
        return TimelineSource(clip: source, playhead: source.frame(atTick: strip.sourceTick(at: clip.tick(atFrame: editor.currentFrame)))) { frame in
            editor.currentFrame = clip.nearestFrame(atTick: strip.tick(atSource: source.tick(atFrame: frame)))
        }
    }
}

/// The Strips tab, below the ruler. It fills the space it gets and draws its own names column.
struct StripsTab: View {
    let editor: DocumentEditorState

    var body: some View { StripsPanel(editor: editor) }
}

/// Above the ruler, while the keys of a strip are open.
struct StripBanner: View {
    let editor: DocumentEditorState

    var body: some View { OpenStripBanner(editor: editor) }
}
