import AppKit
import SwiftUI
import simd
import PolyCore
import PolyMetal

// MARK: - UV canvas

/// The flat map of the selected object, with its tools around the edge.
public struct UVCanvasView: View {
    @Environment(\.studioColors) private var colors
    @Bindable var editorState: DocumentEditorState
    @State private var showsSnapping = false

    public init(editorState: DocumentEditorState) { self.editorState = editorState }

    private var tool: UVTool { editorState.uv }

    private struct AnalysisKey: Equatable { let revision: UInt64, object: ObjectID? }

    public var body: some View {
        @Bindable var tool = editorState.uv
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { modes; MeshLayerControls(editor: editorState, tile: $tool.tile) }
                VStack(alignment: .leading, spacing: 6) { modes; HStack(spacing: 8) { MeshLayerControls(editor: editorState, tile: $tool.tile) } }
                ScrollView(.horizontal) { HStack(spacing: 8) { modes; MeshLayerControls(editor: editorState, tile: $tool.tile) } }
            }
            .controlSize(.small).padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)

            UVCanvasSurface(editor: editorState, colors: colors)
                .overlay(alignment: .topLeading) { rail.padding(8) }
                .overlay(alignment: .top) { notices.padding(.leading, 56).padding(.trailing, 10).padding(.top, 8) }
                .overlay(alignment: .bottom) { if tool.stretch != nil { UVStretchLegend(kind: tool.stretch!).padding(8) } }
                .frame(minHeight: 200)
                .clipped()

            Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 1)
            detail
            report
        }
        .background(colors.sidebar)
        .task(id: AnalysisKey(revision: editorState.committedSnapshot.revision, object: editorState.selection.activeObjectID)) {
            await editorState.refreshUVAnalysisLater()
        }
        .onDisappear { tool.cancel(editorState) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("2D UV Editor Canvas")
        .accessibilityIdentifier("macpoly.uv.canvas")
    }

    private var modes: some View {
        StudioSegments(items: [
            .init(value: UVPickMode.point, title: "Points", systemImage: nil, help: "Select points (1)"),
            .init(value: .edge, title: "Edges", systemImage: nil, help: "Select edges (2)"),
            .init(value: .face, title: "Faces", systemImage: nil, help: "Select faces (3)"),
            .init(value: .island, title: "Pieces", systemImage: nil, help: "Select whole pieces (4)")
        ], selection: tool.pickMode, height: 22) { tool.pickMode = $0 }
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("What to Select")
            .accessibilityIdentifier("macpoly.uv.pickMode")
    }

    // MARK: Tools

    private var rail: some View {
        let edits = editorState.selection.mode == .edit
        return VStack(spacing: 2) {
            choice("Select", "cursorarrow", .select, "Click to select, or drag a box around things")
            choice("Move", "arrow.up.and.down.and.arrow.left.and.right", .translate, "Drag the selection to move it (W)")
            choice("Rotate", "arrow.triangle.2.circlepath", .rotate, "Drag the ring to turn the selection" + (edits ? "" : " (E)"))
            choice("Scale", "arrow.up.left.and.arrow.down.right", .scale, "Drag a handle to resize the selection" + (edits ? "" : " (R)"))
            RailButton(title: "Relax Brush", symbol: "paintbrush.pointed", help: "Brush over stretched places to even them out", labels: false, filled: tool.usesBrush) {
                tool.usesBrush.toggle()
            }.accessibilityIdentifier("macpoly.uv.relaxBrush")
            StudioHairlineDivider(vertical: false, length: 20).padding(.vertical, 3)
            RailButton(title: "Lasso", symbol: "lasso", help: "Draw around things to select them, instead of a box", labels: false, isOn: tool.usesLasso) {
                tool.usesLasso.toggle()
            }.accessibilityIdentifier("macpoly.uv.lasso")
            RailButton(title: "Live Unfold", symbol: "pin", help: "Drag pinned points, and the rest of the piece unfolds around them", labels: false, isOn: tool.unfoldsLive) {
                tool.unfoldsLive.toggle()
            }.accessibilityIdentifier("macpoly.uv.liveUnfold")
            RailButton(title: "Snap", symbol: "scope", help: "Snapping to pixels, points or a grid (⇧Tab turns snapping on or off)", labels: false,
                       filled: showsSnapping, isOn: editorState.snapSettings.enabled) { showsSnapping.toggle() }
                .popover(isPresented: $showsSnapping, arrowEdge: .trailing) { UVSnapPanel(editor: editorState).environment(\.studioColors, colors).tint(colors.accent) }
                .accessibilityIdentifier("macpoly.uv.snap")
        }
        .padding(4)
        .studioGlassPanel(cornerRadius: 13)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("UV Tools")
        .accessibilityIdentifier("macpoly.uv.rail")
    }

    private func choice(_ title: String, _ symbol: String, _ kind: GizmoToolKind, _ help: String) -> some View {
        RailButton(title: title, symbol: symbol, help: help, labels: false, filled: !tool.usesBrush && editorState.activeGizmoTool == kind) {
            tool.usesBrush = false
            editorState.setActiveGizmoTool(kind)
        }
    }

    // MARK: Messages

    @ViewBuilder private var notices: some View {
        VStack(spacing: 6) {
            if editorState.activeMeshSharedCount > 1, let object = editorState.activeObject {
                notice("link", "\(editorState.activeMeshSharedCount) objects share this map and change together.") {
                    Button("Change Only This One") { _ = editorState.commit(.makeMeshUnique(objectID: object.id)) }
                        .disabled(tool.isWorking || tool.isEditing)
                        .accessibilityIdentifier("macpoly.uv.makeSeparate")
                }
            }
            if let question = tool.pendingCopy {
                notice("link", question) {
                    Button("Copy to All") { tool.copyToSelected(editorState, includingShared: true) }.accessibilityIdentifier("macpoly.uv.copyShared")
                    Button("Cancel") { tool.cancelCopy() }
                }
            }
            if let question = editorState.openPaintMoveQuestion {
                notice("paintbrush", question.text) { PaintMoveButtons(editor: editorState) }
            }
            if let busy = tool.busy {
                notice("hourglass", "\(busy)…") { Button("Stop") { tool.stopWork() }.accessibilityIdentifier("macpoly.uv.stop") }
            } else if tool.isDrawingBox {
                notice("rectangle.dashed", "Drag the area that the pieces should fill.") { Button("Cancel") { tool.isDrawingBox = false } }
            } else if tool.unfoldsLive, tool.layout?.hasPins == false {
                notice("pin", "Live Unfold follows pinned points. Select a few points that should lead.") {
                    Button("Pin Selected") { editorState.setUVPins(pinned: true) }
                        .disabled(!tool.hasSelection)
                        .help(tool.hasSelection ? "Pins the selected points" : "Select points on the map first.")
                }
            }
        }
        .controlSize(.small)
    }

    private func notice<Actions: View>(_ symbol: String, _ text: String, @ViewBuilder actions: () -> Actions) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(colors.accent)
            Text(text).font(.system(size: 11.5)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            actions().fixedSize()
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .frame(maxWidth: 460)
        .studioGlassPanel(cornerRadius: 10)
    }

    // MARK: Values

    /// One row whose content follows the tool, always the same height.
    private var detail: some View {
        Group {
            if tool.usesBrush || tool.bounds != nil {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if tool.usesBrush {
                            StudioSlider(title: "Size", value: tool.brushSize, range: 8...400, labelWidth: 26) { "\(Int($0)) pt" } change: { tool.brushSize = $0 }
                                .frame(width: 180).help("Radius of the brush. [ and ] change it too.")
                            StudioSlider(title: "Strength", value: tool.brushStrength, range: 0.05...1, labelWidth: 54) { "\(Int(($0 * 100).rounded()))%" } change: { tool.brushStrength = $0 }
                                .frame(width: 210)
                        } else if let box = tool.bounds {
                            UVNumbers(low: box.min, high: box.max, editor: editorState)
                        }
                    }
                    .controlSize(.small).padding(.horizontal, 12)
                }
            } else {
                // Two short lines on a narrow map, instead of a sentence that is cut off.
                Text(tool.layout == nil ? "Select an object with a surface." : "Click or drag on the map to select. Shift adds, Command removes.")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2).minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12)
            }
        }
        .frame(height: 34)
    }

    @ViewBuilder private var report: some View {
        if let report = editorState.uvAnalysis {
            let size = HStack(spacing: 14) {
                Text(report.islandCount == 1 ? "1 piece" : "\(report.islandCount) pieces")
                Text("\(Int((report.coverage * 100).rounded()))% of the image used")
            }
            let faults = HStack(spacing: 14) {
                if !report.overlappingFaces.isEmpty {
                    Label("\(report.overlappingFaces.count) faces overlap", systemImage: "square.on.square").foregroundStyle(.orange)
                }
                if !report.flippedFaces.isEmpty {
                    Label("\(report.flippedFaces.count) mirrored", systemImage: "arrow.left.and.right").foregroundStyle(.red)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { size; faults }.frame(minHeight: 28)
                VStack(alignment: .leading, spacing: 3) { size; faults }.padding(.vertical, 5)
            }
            .font(.system(size: 11.5).monospacedDigit()).lineLimit(1).padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Exact values

private struct UVNumbers: View {
    let low, high: SIMD2<Float>
    let editor: DocumentEditorState
    @State private var turn = 0.0

    var body: some View {
        field("U", low.x, "Left edge of the selection") { place(SIMD2($0, low.y), high - low) }
        field("V", low.y, "Upper edge of the selection. V counts downwards.") { place(SIMD2(low.x, $0), high - low) }
        field("W", high.x - low.x, "Width of the selection. 1 is the whole image.") { place(low, SIMD2($0, high.y - low.y)) }
        field("H", high.y - low.y, "Height of the selection. 1 is the whole image.") { place(low, SIMD2(high.x - low.x, $0)) }
        HStack(spacing: 4) {
            Text("Turn").foregroundStyle(.secondary)
            TextField("Turn", value: Binding(get: { turn }, set: { value in
                turn = 0
                guard value != 0, value.isFinite else { return }
                editor.uv.run(.transform(move: .zero, radians: Float(value * .pi / 180), scale: .one, pivot: nil), editor: editor)
            }), format: .number.precision(.fractionLength(0...2)))
                .frame(width: 38).multilineTextAlignment(.trailing).labelsHidden()
            Text("°").foregroundStyle(.secondary)
        }
        .font(.system(size: 11.5).monospacedDigit())
        .help("Turns the selection by this many degrees, clockwise")
        .accessibilityIdentifier("macpoly.uv.value.turn")
    }

    private func place(_ low: SIMD2<Float>, _ size: SIMD2<Float>) { editor.uv.setBox(min: low, size: size, editor: editor) }

    private func field(_ title: String, _ value: Float, _ help: String, apply: @escaping (Float) -> Void) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            TextField(title, value: Binding(get: { Double(value) }, set: { if $0.isFinite, abs(Float($0) - value) > 5e-5 { apply(Float($0)) } }),
                      format: .number.precision(.fractionLength(0...4)))
                .frame(width: 54).multilineTextAlignment(.trailing).labelsHidden().accessibilityLabel(help)
        }
        .font(.system(size: 11.5).monospacedDigit())
        .help(help)
        .accessibilityIdentifier("macpoly.uv.value.\(title.lowercased())")
    }
}

struct UVSnapPanel: View {
    @Bindable var editor: DocumentEditorState

    var body: some View {
        @Bindable var tool = editor.uv
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Snap while dragging", isOn: $editor.snapSettings.enabled).help("⇧Tab turns snapping on or off")
            StudioSegments(items: [
                .init(value: UVSnap.Target.pixels, title: "Pixels", systemImage: nil, help: "Stops on whole pixels of the image"),
                .init(value: .points, title: "Points", systemImage: nil, help: "Stops on points that are not selected"),
                .init(value: .grid, title: "Grid", systemImage: nil, help: "Stops on an even grid")
            ], selection: tool.snapTarget, fill: true) { tool.snapTarget = $0 }
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            switch tool.snapTarget {
            case .pixels:
                Picker("Image size", selection: $editor.uvOptions.packTextureSize) {
                    ForEach([256, 512, 1024, 2048, 4096, 8192], id: \.self) { n in Text("\(String(n)) px").tag(UInt32(n)) }
                }
            case .points: StudioHint("The point you grab comes to rest on the nearest other point.")
            case .grid: Stepper("\(tool.gridDivisions) steps across the image", value: $tool.gridDivisions, in: 1...256)
            }
            StudioHint("Turning and scaling use the steps of the 3D canvas.")
        }
        .font(.system(size: 12)).controlSize(.small)
        .padding(14).frame(width: 270)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.uv.snapPanel")
    }
}

private struct UVStretchLegend: View {
    let kind: UVStretch

    private func color(_ t: Double) -> Color {
        let c = UVCanvasPainter.stretchColor(Float(kind == .angle ? t : t * 4 - 2), kind)
        return Color(.sRGB, red: c.x, green: c.y, blue: c.z)
    }

    var body: some View {
        HStack(spacing: 7) {
            Text(kind == .angle ? "Shape kept" : "Too little detail")
            LinearGradient(colors: stride(from: 0, through: 1, by: 0.125).map(color), startPoint: .leading, endPoint: .trailing)
                .frame(width: 90, height: 8).clipShape(Capsule())
            Text(kind == .angle ? "Skewed" : "Too much")
        }
        .font(.system(size: 11)).padding(.horizontal, 10).padding(.vertical, 5)
        .studioGlassPanel(cornerRadius: 9)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind == .angle ? "Blue keeps the shape. Red is skewed." : "Blue has too little image detail. Gray is even. Red has too much.")
        .accessibilityIdentifier("macpoly.uv.stretchLegend")
    }
}

struct UVStretchPicker: View {
    @Bindable var tool: UVTool
    var body: some View {
        Picker("Stretch", selection: $tool.stretch) {
            Text("Off").tag(UVStretch?.none)
            Text("Skewed Shapes").tag(UVStretch?.some(.angle))
            Text("Uneven Detail").tag(UVStretch?.some(.area))
        }
        .help("Colors the map by how much an image would be distorted on the surface")
        .accessibilityIdentifier("macpoly.uv.stretch")
    }
}

// MARK: - Commands in the panel

/// Turns a control off with a reason when its command cannot run.
private struct UVCommand: ViewModifier {
    let edit: UVEdit?
    let help: String
    let editor: DocumentEditorState

    func body(content: Content) -> some View {
        let reason = editor.uv.obstacle(to: edit, editor: editor)
        content.disabled(reason != nil).help(reason ?? help).accessibilityHint(reason ?? help)
    }
}

extension View {
    func uvCommand(_ edit: UVEdit?, help: String, editor: DocumentEditorState) -> some View {
        modifier(UVCommand(edit: edit, help: help, editor: editor))
    }
}

/// Everything that changes pieces on the map, grouped by what the artist wants to do.
struct UVPiecePanel: View {
    @Bindable var editor: DocumentEditorState
    /// Opens every section, for pictures.
    var isOpen = false

    private var tool: UVTool { editor.uv }

    var body: some View {
        @Bindable var tool = editor.uv
        StudioSection("Change Pieces", systemImage: "scissors", open: true) {
            if !tool.hasSelection { StudioHint("Select points, edges, faces or pieces on the map first.") }
            row {
                button("Split", .split, "Makes the selected faces a piece of their own", "split")
                button("Rip", .rip, "Opens the piece along the selected edges", "rip")
                button("Stitch", .stitch, "Brings the piece on the other side of the selected edges here and joins it", "stitch")
                button("Weld", .weld, "Joins the selected edges halfway. The rest of the pieces stays.", "weld")
            }
            row {
                button("Relax", .relax(keepBorders: tool.keepsBorders), "Evens out stretched places in the selection, or everywhere without one", "relax")
                Toggle("Keep outlines", isOn: $tool.keepsBorders).toggleStyle(.checkbox).help("Points on the outline of a piece stay in place")
            }
            row {
                button("Straighten", .straighten(follow: tool.followsStrip), "Makes the selected strip or grid of four-sided faces even", "straighten")
                Toggle("Follow strip", isOn: $tool.followsStrip).toggleStyle(.checkbox)
                    .help("Goes on through the connected four-sided faces, so one face is enough to start")
                    .accessibilityIdentifier("macpoly.uv.straightenConnected")
            }
        }
        StudioSection("Line Up Pieces", systemImage: "align.horizontal.left", open: isOpen) {
            row {
                ForEach([(UVAlignment.left, "align.horizontal.left", "Left"), (.centerU, "align.horizontal.center", "Center"), (.right, "align.horizontal.right", "Right"),
                         (.top, "align.vertical.top", "Top"), (.centerV, "align.vertical.center", "Middle"), (.bottom, "align.vertical.bottom", "Bottom")], id: \.0) { side, symbol, name in
                    icon("Line Up \(name)", symbol, .align(side), "align.\(side.rawValue)")
                }
                StudioHairlineDivider(length: 18)
                icon("Even Gaps Across", "distribute.horizontal.center", .distribute(.u), "distribute.u")
                icon("Even Gaps Down", "distribute.vertical.center", .distribute(.v), "distribute.v")
            }
            row {
                button("Level", .turnToLongestEdge, "Turns each piece so that its longest edge is straight", "level")
                Button("Stand Upright") {
                    if let id = editor.selection.activeObjectID { tool.run(.turnUpright(up: editor.committedSnapshot.localUp(of: id)), editor: editor) }
                }
                .uvCommand(.turnUpright(up: SIMD3(0, 1, 0)), help: "Turns each piece so that up in the scene is up on the image", editor: editor)
                .accessibilityIdentifier("macpoly.uv.upright")
            }
            row {
                button("Stack Matching", .stack, "Lays pieces of the same shape on the active one, so that they share the image", "stack")
            }
        }
        StudioSection("Packing", systemImage: "square.grid.2x2", open: isOpen) {
            Picker("Turn pieces", selection: $tool.pack.rotation) {
                Text("Any angle").tag(UVPackSettings.Rotation.any)
                Text("Quarter turns").tag(UVPackSettings.Rotation.quarter)
                Text("Never").tag(UVPackSettings.Rotation.none)
            }.accessibilityIdentifier("macpoly.uv.pack.rotation")
            Picker("Size", selection: Binding(get: { tool.pack.keepScale ? 1 : tool.pack.equalize ? 2 : 0 },
                                              set: { tool.pack.keepScale = $0 == 1; tool.pack.equalize = $0 == 2 })) {
                Text("As large as possible").tag(0)
                Text("Keep each size").tag(1)
                Text("Same detail everywhere").tag(2)
            }.accessibilityIdentifier("macpoly.uv.pack.size")
            Toggle("Only selected pieces", isOn: $tool.packsSelection).help("The others stay, and nothing is put on top of them")
            Toggle("Keep stacks together", isOn: $tool.pack.keepStacks).help("Pieces that lie exactly on top of each other move as one")
            row {
                Text(tool.packBox == nil ? "Fills tile \(String(tool.tile))" : "Fills the drawn area")
                Spacer(minLength: 0)
                if tool.packBox != nil { Button("Use Tile") { tool.packBox = nil }.accessibilityIdentifier("macpoly.uv.pack.useTile") }
                Button("Draw Area") { tool.isDrawingBox = true }
                    .uvCommand(nil, help: "Drag a box on the map for the pieces to fill", editor: editor)
                    .accessibilityIdentifier("macpoly.uv.pack.drawArea")
            }
            StudioHint("Pinned pieces always stay.")
        }
        StudioSection("Reuse the Map", systemImage: "doc.on.doc", open: isOpen) {
            row {
                let targets = tool.copyTargets(editor)
                Button("Copy to Selected") { tool.copyToSelected(editor) }
                    .disabled(targets.isEmpty || tool.isWorking)
                    .help(targets.isEmpty ? "Select other objects too, and this one last. They need the same faces in the same order." : "Gives the other selected objects this map")
                    .accessibilityIdentifier("macpoly.uv.copy")
                Button("Save Picture…") { tool.savePicture(editor) }
                    .uvCommand(nil, help: "Saves the outlines of tile \(String(tool.tile)) as an image to paint over", editor: editor)
                    .accessibilityIdentifier("macpoly.uv.savePicture")
            }
            if tool.copyTargets(editor).isEmpty { StudioHint("To copy, select the other objects first and this one last.") }
        }
    }

    private func row<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 6) { content(); Spacer(minLength: 0) }
    }

    private func button(_ title: String, _ edit: UVEdit, _ help: String, _ name: String) -> some View {
        Button(title) { tool.run(edit, editor: editor) }
            .uvCommand(edit, help: help, editor: editor)
            .accessibilityIdentifier("macpoly.uv.\(name)")
    }

    private func icon(_ title: String, _ symbol: String, _ edit: UVEdit, _ name: String) -> some View {
        StudioDockIconButton(systemImage: symbol, label: title, size: 26) { tool.run(edit, editor: editor) }
            .disabled(tool.obstacle(to: edit, editor: editor) != nil)
            .help(tool.obstacle(to: edit, editor: editor) ?? title)
            .accessibilityIdentifier("macpoly.uv.\(name)")
    }
}

/// Answers for a change that moves paint.
struct PaintMoveButtons: View {
    let editor: DocumentEditorState

    var body: some View {
        Button("Move the Paint") { editor.answerPaintMove(true) }.accessibilityIdentifier("macpoly.uv.movePaint")
        Button("Cancel") { editor.answerPaintMove(false) }
    }
}
