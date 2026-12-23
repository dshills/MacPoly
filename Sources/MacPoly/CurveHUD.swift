import SwiftUI
import PolyCore

/// The controls at the top of the canvas while a curve is drawn or its points are edited.
struct CurveHUD: View {
    @Bindable var editor: DocumentEditorState
    /// The width the canvas has left. A narrow canvas gets more and shorter rows.
    let room: CGFloat
    @Environment(\.studioColors) private var colors

    private var desk: CurveDesk { editor.curves }

    static func isShown(_ editor: DocumentEditorState) -> Bool {
        editor.curves.canvas.isDrawing(editor) || editor.curves.canvas.isEditing(editor)
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            content(narrow: false)
            content(narrow: true)
        }
        .frame(width: max(room, 1), alignment: .topLeading)
    }

    private func content(narrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if desk.canvas.isDrawing(editor) { drawing(narrow) } else if let curve = desk.active(editor)?.curve { editing(curve, narrow) }
        }
        .controlSize(.small)
        .font(.caption)
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .fixedSize()
        .studioGlassPanel(cornerRadius: 11)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Curve")
        .accessibilityIdentifier("macpoly.viewport.curveHUD")
    }

    private func title(_ name: String, _ detail: String, _ symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(colors.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.caption.weight(.bold))
                Text(detail).font(.caption2.monospacedDigit()).foregroundStyle(.secondary).accessibilityIdentifier("macpoly.curve.hud.detail")
            }
            .frame(minWidth: 92, alignment: .leading).fixedSize()
        }
    }

    // MARK: Points

    private func editing(_ curve: CurveSource, _ narrow: Bool) -> some View {
        let now = desk.situation(editor), count = now.chosen.count
        let heading = title("Edit Curve", count == 0 ? "Click a point" : "\(count) of \(now.pointCount) points", "point.topleft.down.to.point.bottomright.curvepath")
        let handles = CurveHandlePicker(editor: editor, curve: curve, height: 20, fill: false)
            .disabled(CurveCommand.smooth.obstacle(now) != nil)
            .help(CurveCommand.smooth.obstacle(now) ?? "How the handles of the chosen points behave")
        let points = Group {
            CurveCommandButton("Extend", .extend, now, editor)
            CurveCommandButton("Insert", .insert, now, editor)
            CurveCommandButton("Split", .split, now, editor)
            CurveCommandButton("Delete", .delete, now, editor)
        }
        let shape = Group {
            CurveCommandButton("Thickness", .radius, now, editor)
            CurveCommandButton("Tilt", .tilt, now, editor)
            CurveCommandButton(curve.cyclic ? "Open" : "Close", .close, now, editor)
            CurveCommandButton("Reverse", .reverse, now, editor)
        }
        let done = Button("Done") { desk.canvas.finish(editor) }.buttonStyle(.studioPrimary)
            .help(tip("Go back to working with objects", editor.shortcut("mode.toggleEdit"))).accessibilityIdentifier("macpoly.curve.hud.done")
        return Group {
            if narrow {
                HStack(spacing: 8) { heading; done }
                if curve.basis == .bezier { handles }
                HStack(spacing: 8) { points }
                HStack(spacing: 8) { shape }
            } else {
                HStack(spacing: 8) { heading; if curve.basis == .bezier { handles }; done }
                HStack(spacing: 8) { points; StudioHairlineDivider(length: 16); shape }
            }
        }
    }

    // MARK: Drawing

    private func drawing(_ narrow: Bool) -> some View {
        let options = desk.canvas.options, count = desk.canvas.drawnPoints, freehand = options.style == .freehand
        let heading = title("Draw Curve", freehand ? "Drag to draw" : count == 0 ? "Click to start" : count == 1 ? "1 point" : "\(count) points", "scribble.variable")
        let style = StudioSegments(items: [
            .init(value: CurveDrawOptions.Style.points, title: "Points", systemImage: "smallcircle.filled.circle", help: "Click to place points, drag to bend", identifier: "macpoly.curve.draw.points"),
            .init(value: .freehand, title: "Freehand", systemImage: "scribble", help: "Draw the line in one stroke", identifier: "macpoly.curve.draw.freehand")
        ], selection: options.style, height: 20) { desk.canvas.options.style = $0 }
        let place = HStack(spacing: 5) {
            Text("Draw on").foregroundStyle(.secondary)
            Picker("Draw On", selection: Binding(get: { options.place }, set: { desk.canvas.options.place = $0 })) {
                ForEach(CurveDrawOptions.Place.allCases, id: \.self) { Text(Self.name($0)).tag($0) }
            }
            .labelsHidden().frame(width: 128).help("Where the points land").accessibilityIdentifier("macpoly.curve.draw.place")
            if options.place == .surface {
                CurveField(title: "Height above the surface", value: options.offset, number: .length(editor.snapshot.displayUnit), identifier: "macpoly.curve.draw.offset") {
                    desk.canvas.options.offset = $0
                }
                .frame(width: 60)
                Text("above").foregroundStyle(.secondary)
            }
        }
        let fit = Group {
            if freehand {
                StudioSlider(title: "Smoothing", value: options.tolerance, range: 1...20, labelWidth: 62, format: { "\(Int($0.rounded())) pt" }) { desk.canvas.options.tolerance = $0 }
                    .frame(width: 200).help("Higher values give fewer points and a calmer line")
                Toggle("Pen Pressure", isOn: Binding(get: { options.usesPressure }, set: { desk.canvas.options.usesPressure = $0 }))
                    .toggleStyle(.switch).controlSize(.mini).fixedSize().help("Press harder for a thicker curve").accessibilityIdentifier("macpoly.curve.draw.pressure")
            }
        }
        let actions = Group {
            Button("Finish") { desk.canvas.finish(editor) }.buttonStyle(.studioPrimary).disabled(count < 2)
                .help(count < 2 ? "A curve needs two points" : "Keep the curve (Return)").accessibilityIdentifier("macpoly.curve.draw.finish")
            Button("Cancel") { desk.canvas.cancel(editor) }.help("Leave without a curve (Escape)").accessibilityIdentifier("macpoly.curve.draw.cancel")
        }
        return Group {
            if narrow {
                HStack(spacing: 8) { heading; actions }
                style
                place
                if freehand { HStack(spacing: 8) { fit } }
            } else {
                HStack(spacing: 8) { heading; style; actions }
                HStack(spacing: 10) { place; fit }
            }
        }
    }

    private static func name(_ place: CurveDrawOptions.Place) -> String {
        switch place {
        case .surface: "Objects"
        case .ground: "The Ground"
        case .view: "Facing the View"
        case .x: "Across X"
        case .y: "Across Y"
        case .z: "Across Z"
        }
    }
}
