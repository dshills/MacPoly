import SwiftUI
import PolyCore

// The strips and markers fill these. `TimelineWorkspaceView` places them and stays as it is.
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
    static func keys(_ editor: DocumentEditorState) -> TimelineSource? { shot(editor) }
}

/// The Strips tab, below the ruler. It fills the space it gets and draws its own names column.
struct StripsTab: View {
    let editor: DocumentEditorState

    var body: some View {
        StudioHint("Strips are not here yet.").frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The markers of a clip, in a lane directly below the frame numbers. It starts at the time area, not at the names,
/// and sets its own height. An empty view takes no space.
struct MarkerRuler: View {
    let editor: DocumentEditorState
    let source: TimelineSource

    var body: some View { EmptyView() }
}

/// Above the ruler, such as "Only this strip plays" with Done.
struct StripBanner: View {
    let editor: DocumentEditorState

    var body: some View { EmptyView() }
}
