import SwiftUI
import PolyCore

/// What to draw, how large and how calm, and how many triangles the stroke has.
struct PieceDrawBar: View {
    @Bindable var editor: DocumentEditorState
    let narrow: Bool
    @Environment(\.studioColors) private var colors

    private var tool: PieceDrawTool { editor.curve.pieces }

    var body: some View {
        Group {
            if narrow {
                HStack(spacing: 8) { heading; done }
                choice
                sizes
                HStack(spacing: 8) { calm }
                limit
            } else {
                HStack(spacing: 8) { heading; choice; done }
                HStack(spacing: 12) { sizes; calm; limit }
            }
        }
        // The pieces of the project change with undo and with every group that is made.
        .onChange(of: tool.isHolding ? nil : editor.snapshot.revision) { _, revision in
            if revision != nil { tool.refresh(editor) }
        }
    }

    private var heading: some View {
        HStack(spacing: 8) {
            Image(systemName: "paintbrush.pointed").foregroundStyle(colors.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text("Draw Things").font(.caption.weight(.bold))
                Text(tool.triangles.map { "\($0.formatted()) triangles" } ?? "Drag across a model").font(.caption2.monospacedDigit())
                    .foregroundStyle(tool.isOverBudget ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .accessibilityIdentifier("macpoly.pieces.triangles")
            }
            .frame(minWidth: 104, alignment: .leading).fixedSize()
        }
    }

    @ViewBuilder private var choice: some View {
        let ready = tool.pieces.filter { $0.ready != nil }.prefix(3), own = tool.pieces.dropFirst(ready.count)
        HStack(spacing: 6) {
            StudioSegments(items: ready.map { piece in
                .init(value: Optional(piece.id), title: piece.ready == .woodFence ? "Fence" : piece.name, systemImage: Self.symbol(piece), help: piece.ready?.summary ?? piece.name,
                      identifier: "macpoly.pieces.\(piece.ready?.rawValue ?? piece.name)")
            }, selection: tool.pieceID, height: 20) { if let id = $0 { tool.choose(id, editor: editor) } }
            if !own.isEmpty {
                Menu(own.first { $0.id == tool.pieceID }?.name ?? "More") {
                    ForEach(Array(own)) { piece in Button(piece.name) { tool.choose(piece.id, editor: editor) } }
                }
                .fixedSize().help("Your own node groups that take a curve").accessibilityIdentifier("macpoly.pieces.more")
            }
        }
    }

    private static func symbol(_ piece: DrawnPiece) -> String {
        switch piece.ready {
        case .rope: "lasso"
        case .vine: "leaf"
        case .woodFence: "square.split.2x1"
        default: "point.3.connected.trianglepath.dotted"
        }
    }

    /// Each step of the slider multiplies, so small and large sizes are equally easy to reach.
    private var sizes: some View {
        StudioSlider(title: "Size", value: log2(tool.size), range: -3...3, labelWidth: 30, format: { "\(Int((exp2($0) * 100).rounded()))%" }) { tool.size = exp2($0) }
            .frame(width: 170).help("100% is the real size")
    }

    private var calm: some View {
        StudioSlider(title: "Steady", value: tool.calm, range: 0...1, labelWidth: 42, format: { "\(Int(($0 * 100).rounded()))%" }) { tool.calm = $0 }
            .frame(width: 180).help("Takes the shake out of the hand. Higher values draw longer, calmer bends")
    }

    private var limit: some View {
        HStack(spacing: 5) {
            Text("Up to").foregroundStyle(.secondary)
            Picker("Most triangles in one stroke", selection: Binding(get: { tool.budget }, set: { tool.budget = $0 })) {
                ForEach(PieceDrawTool.budgets, id: \.self) { Text($0.formatted()).tag($0) }
            }
            .labelsHidden().frame(width: 82).accessibilityIdentifier("macpoly.pieces.budget")
            Text("triangles").foregroundStyle(.secondary)
        }
        .help("Long strokes use simpler parts. An orange count means the simplest version still exceeds this budget.")
    }

    private var done: some View {
        Button("Done") { tool.stop(editor: editor) }.buttonStyle(.studioPrimary)
            .help("Stop drawing (Escape)").accessibilityIdentifier("macpoly.pieces.done")
    }
}
