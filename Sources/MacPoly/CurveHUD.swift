import SwiftUI
import PolyCore
import PolyAutomation

/// The controls at the top of the canvas while a curve is drawn or its points are edited.
struct CurveHUD: View {
    @Bindable var editor: DocumentEditorState
    /// The width the canvas has left. A narrow canvas gets more and shorter rows.
    let room: CGFloat
    @Environment(\.studioColors) private var colors

    private var desk: CurveDesk { editor.curves }

    static func isShown(_ editor: DocumentEditorState) -> Bool {
        editor.curve.isDrawing || editor.curve.owns(editor)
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
            if editor.curve.pieces.isActive { PieceDrawBar(editor: editor, narrow: narrow) }
            else if editor.curve.draw.isActive { drawing(narrow) } else if let curve = desk.active(editor)?.curve { editing(curve, narrow) }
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
        let heading = title("Edit Curve", editor.curve.readout ?? (count == 0 ? "Click a point" : "\(count) of \(now.pointCount) points"), "point.topleft.down.to.point.bottomright.curvepath")
        let handles = CurveHandlePicker(editor: editor, curve: curve, height: 20, fill: false)
            .disabled(CurveCommand.smooth.obstacle(now) != nil)
            .help(CurveCommand.smooth.obstacle(now) ?? "How the handles of the chosen points behave")
        let all = Toggle("All Handles", isOn: Binding(get: { editor.curve.showsAllHandles }, set: { editor.curve.showsAllHandles = $0; editor.onRequestViewportRedraw?() }))
            .toggleStyle(.switch).controlSize(.mini).fixedSize().help("Show the handles of every point, not only of the chosen ones")
            .accessibilityIdentifier("macpoly.curve.hud.allHandles")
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
        let done = Button("Done") { editor.setInteractionMode(.object) }.buttonStyle(.studioPrimary)
            .help(tip("Go back to working with objects", editor.shortcut("mode.toggleEdit"))).accessibilityIdentifier("macpoly.curve.hud.done")
        return Group {
            if narrow {
                HStack(spacing: 8) { heading; done; if curve.basis == .bezier { all } }
                if curve.basis == .bezier { handles }
                HStack(spacing: 8) { points }
                HStack(spacing: 8) { shape }
            } else {
                HStack(spacing: 8) { heading; if curve.basis == .bezier { handles }; done }
                HStack(spacing: 8) { points; StudioHairlineDivider(length: 16); shape; if curve.basis == .bezier { all } }
            }
        }
    }

    // MARK: Drawing

    private func drawing(_ narrow: Bool) -> some View {
        let draw = editor.curve.draw, options = draw.settings, count = draw.pointCount, freehand = options.mode == .freehand
        let heading = title("Draw Curve", freehand ? "Drag a line" : count == 0 ? "Click to start" : count == 1 ? "1 point" : "\(count) points", "scribble.variable")
        let style = StudioSegments(items: [
            .init(value: CurveDrawing.Mode.points, title: "Points", systemImage: "smallcircle.filled.circle", help: "Click to place points, drag to bend", identifier: "macpoly.curve.draw.points"),
            .init(value: .freehand, title: "Freehand", systemImage: "scribble", help: "Draw the line in one stroke", identifier: "macpoly.curve.draw.freehand")
        ], selection: options.mode, height: 20) {
            draw.settings.mode = $0
            // The line at the bottom explains the way of drawing that is chosen now.
            if [CurveDrawTool.help, CurveDrawTool.freehandHelp].contains(editor.statusBannerMessage) {
                editor.statusBannerMessage = $0 == .points ? CurveDrawTool.help : CurveDrawTool.freehandHelp
            }
        }
        let place = HStack(spacing: 5) {
            Text("Draw on").foregroundStyle(.secondary)
            Picker("Draw On", selection: Binding(get: { options.plane }, set: { draw.settings.plane = $0 })) {
                ForEach(CurveDrawing.Plane.allCases, id: \.self) { Text(Self.name($0)).tag($0) }
            }
            .labelsHidden().frame(width: 128).help("Where the points land").accessibilityIdentifier("macpoly.curve.draw.place")
            if options.plane == .surface {
                CurveField(title: "Height above the surface", value: options.offset, number: .length(editor.snapshot.displayUnit), identifier: "macpoly.curve.draw.offset") {
                    draw.settings.offset = $0
                }
                .frame(width: 60)
                Text("above").foregroundStyle(.secondary)
            }
        }
        let fit = Group {
            if freehand {
                StudioSlider(title: "Smoothing", value: options.tolerance, range: 1...20, labelWidth: 62, format: { "\(Int($0.rounded())) pt" }) { draw.settings.tolerance = $0 }
                    .frame(width: 200).help("Higher values give fewer points and a calmer line")
                Toggle("Pen Pressure", isOn: Binding(get: { options.usesPressure }, set: { draw.settings.usesPressure = $0 }))
                    .toggleStyle(.switch).controlSize(.mini).fixedSize().help("Press harder for a thicker curve").accessibilityIdentifier("macpoly.curve.draw.pressure")
            }
        }
        let radius = HStack(spacing: 5) {
            Text("Radius").foregroundStyle(.secondary)
            CurveField(title: "Radius of new curves", value: options.radius, number: .length(editor.snapshot.displayUnit), identifier: "macpoly.curve.draw.radius") {
                if $0 > 0 { draw.settings.radius = $0 }
            }
            .frame(width: 60).help("Thickness of new curves")
        }
        let actions = Group {
            if freehand {
                // Every line is stored when the pointer lifts, so there is nothing to finish or lose.
                Button("Done") { draw.stop(editor: editor) }.buttonStyle(.studioPrimary)
                    .help("Stop drawing (Escape)").accessibilityIdentifier("macpoly.curve.draw.done")
            } else {
                Button("Finish") { draw.finish(editor: editor) }.buttonStyle(.studioPrimary).disabled(!draw.canFinish)
                    .help(draw.canFinish ? "Keep the curve (Return)" : "A curve needs two points").accessibilityIdentifier("macpoly.curve.draw.finish")
                Button("Cancel") { draw.stop(editor: editor) }.help("Leave without a curve (Escape)").accessibilityIdentifier("macpoly.curve.draw.cancel")
            }
        }
        return Group {
            if narrow {
                HStack(spacing: 8) { heading; actions }
                HStack(spacing: 8) { style; if draw.continued == nil { radius } }
                place
                if freehand { HStack(spacing: 8) { fit } }
            } else {
                HStack(spacing: 8) { heading; style; actions }
                HStack(spacing: 10) { place; if draw.continued == nil { radius }; fit }
            }
        }
    }

    private static func name(_ place: CurveDrawing.Plane) -> String {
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
