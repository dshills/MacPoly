import PolyCore
import SwiftUI

/// The keys of one face slider in the timeline, laid out like the other rows.
struct FaceSliderRow: View {
    struct Row: Identifiable {
        let id: UUID
        let objectID: ObjectID
        let object: String
        let name: String
        let ticks: [Int64]
    }

    let editor: DocumentEditorState
    let row: Row
    let clip: AnimationClip
    let startF: Int
    let endF: Int
    @Environment(\.studioColors) private var colors

    static func rows(_ editor: DocumentEditorState, _ clip: AnimationClip?) -> [Row] {
        guard let clip, let curves = editor.snapshot.propertyAnimation?.curves.filter({ $0.clipID == clip.id && $0.target.channel.isFaceControl }),
              !curves.isEmpty else { return [] }
        return editor.snapshot.objectOrder.compactMap { editor.snapshot.objects[$0] }.flatMap { object in
            (object.kind.meshData?.faceControls ?? []).compactMap { control in
                let ticks = Set(curves.filter { $0.target.owner == object.id.rawValue && $0.target.element == control.id }.flatMap { $0.keys.map(\.tick) })
                return ticks.isEmpty ? nil : Row(id: control.id, objectID: object.id, object: object.name, name: control.name, ticks: ticks.sorted())
            }
        }
    }

    var body: some View {
        GeometryReader { geo in
            let labelWidth: CGFloat = 190, trackWidth = max(100, geo.size.width - labelWidth - 16)
            let place = { (frame: Double) in 8 + trackWidth * CGFloat(min(max((frame - Double(startF)) / Double(max(1, endF - startF)), 0), 1.04)) }
            HStack(spacing: 0) {
                HStack(spacing: 4) {
                    Text(row.object).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                    Text(row.name).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).layoutPriority(1)
                    Spacer()
                }
                .padding(.leading, 12)
                .frame(width: labelWidth, height: 28, alignment: .leading)
                .help("A face slider of \(row.object)")
                ZStack(alignment: .leading) {
                    Color.clear
                    Rectangle().fill(colors.accent.opacity(0.6)).frame(width: 1.5, height: 28).position(x: place(Double(min(max(editor.currentFrame, startF), endF))), y: 14)
                    ForEach(row.ticks, id: \.self) { tick in
                        let frame = clip.frame(atTick: tick), here = Int(frame.rounded()) == editor.currentFrame
                        Button { go(to: frame) } label: {
                            Image(systemName: "diamond.fill").font(.system(size: here ? 14 : 12))
                                .foregroundStyle(here ? Color.orange : Color.primary.opacity(0.75))
                                .frame(width: 20, height: 24).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Go to frame \(Int(frame.rounded()))")
                        .accessibilityLabel("\(row.object), \(row.name), frame \(Int(frame.rounded()))")
                        .contextMenu { Button("Delete Key", role: .destructive) { editor.shapes.removeKey(of: row.id, on: row.objectID, clip: clip.id, tick: tick, editor: editor) } }
                        .position(x: place(frame), y: 14)
                    }
                }
                .frame(width: trackWidth + 16, height: 28)
            }
        }
        .frame(height: 28)
        .accessibilityElement(children: .contain).accessibilityIdentifier("macpoly.timeline.faceSlider.\(row.name)")
    }

    private func go(to frame: Double) {
        editor.stopPlayback()
        editor.currentFrame = Int(frame.rounded())
    }
}
