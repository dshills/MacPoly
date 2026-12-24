import SwiftUI
import PolyCore

/// Frame numbers and the playhead, shared by every tab of the timeline.
struct TimelineRuler: View {
    @Environment(\.studioColors) private var colors
    let editor: DocumentEditorState
    let source: TimelineSource?

    static let height: CGFloat = 24

    var body: some View {
        let axis = editor.timeline.axis, playhead = source?.playhead ?? Double(editor.currentFrame)
        Canvas { context, size in
            if let clip = source?.clip {
                let left = axis.x(frame: Double(clip.startFrame)), right = axis.x(frame: Double(clip.endFrame))
                context.fill(Path(CGRect(x: left, y: 0, width: max(1, right - left), height: size.height)),
                             with: .color(.primary.opacity(0.05)))
            }
            for frame in axis.labelFrames(width: size.width) {
                let x = axis.x(frame: Double(frame))
                context.fill(Path(CGRect(x: x, y: size.height - 5, width: 1, height: 5)), with: .color(.primary.opacity(0.25)))
                context.draw(Text(String(frame)).font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary),
                             at: CGPoint(x: x, y: size.height / 2 - 2))
            }
            let label = context.resolve(Text(String(Int(playhead.rounded()))).font(.system(size: 10, weight: .bold).monospacedDigit())
                .foregroundStyle(colors.onAccent))
            let text = label.measure(in: size), x = axis.x(frame: playhead)
            let pill = CGRect(x: x - max(24, text.width + 12) / 2, y: 3, width: max(24, text.width + 12), height: 18)
            context.fill(Path(roundedRect: pill, cornerRadius: 5, style: .continuous), with: .color(colors.accent))
            context.draw(label, at: CGPoint(x: pill.midX, y: pill.midY))
        }
        .frame(height: Self.height)
        .background(colors.field)
        .clipped()
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
            seek(Int(min(max(axis.frame(drag.location.x), -1e9), 1e9).rounded()))
        })
        .accessibilityElement()
        .accessibilityLabel("Playhead")
        .accessibilityValue("Frame \(Int(playhead.rounded()))")
        .accessibilityAdjustableAction { direction in
            seek(Int(playhead.rounded()) + (direction == .increment ? 1 : -1))
        }
        .accessibilityIdentifier("macpoly.timeline.ruler")
    }

    private func seek(_ frame: Int) {
        guard let source else { return }
        editor.stopPlayback()
        source.seek(min(max(frame, source.clip.startFrame), max(source.clip.endFrame, source.clip.startFrame)))
    }
}
