import SwiftUI
import simd
import PolyCore
import PolyMetal

/// The controls around the edge of the 3D view. Each edge answers one question:
/// top left what is being edited, left which tool, top right how it is viewed, bottom what light and finish it has.
struct StudioCanvasControls<Notices: View>: View {
    @Bindable var editor: DocumentEditorState
    @Bindable var chrome: StudioChrome
    @ViewBuilder let notices: Notices

    var body: some View {
        GeometryReader { area in
            let wide = area.size.width >= 800 && area.size.height >= 560
            // Two short rows on a narrow canvas, or the view controls would be pushed over the right edge.
            let stacked = area.size.width < 640
            ZStack {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 8) {
                            let pickers = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
                            pickers {
                                modePicker(compact: area.size.width < 560)
                                if editor.selection.mode == .edit && !CurveHUD.isShown(editor) { domainPicker(compact: area.size.width < 900) }
                            }
                            notices
                        }
                        Spacer(minLength: 0)
                        if editor.isMetalAvailable {
                            ShadingControl(editor: editor, chrome: chrome, room: area.size.width - (editor.selection.mode == .edit && !stacked ? 640 : editor.sculptTool.owns(editor) ? 560 : 420))
                                .keepsFaceSlidersClear("shading", editor)
                            ViewControls(editor: editor, chrome: chrome, labels: wide).keepsFaceSlidersClear("view", editor)
                        }
                    }
                    Spacer(minLength: 0)
                }
                if !editor.viewportOnly && editor.selection.mode != .sculpt {
                    HStack {
                        ViewThatFits(in: .vertical) {
                            if wide { ToolRail(editor: editor, chrome: chrome, labels: true) }
                            ToolRail(editor: editor, chrome: chrome, labels: false)
                            ScrollView(.vertical, showsIndicators: false) { ToolRail(editor: editor, chrome: chrome, labels: false) }
                                .scrollClipDisabled(false)
                                .frame(width: 44)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .keepsFaceSlidersClear("tools", editor)
                        Spacer(minLength: 0)
                    }
                    .padding(.top, stacked && editor.selection.mode == .edit ? 104 : 46)
                    .padding(.bottom, area.size.width < 760 ? 46 : 0)
                }
                VStack {
                    Spacer(minLength: 0)
                    ViewThatFits(in: .horizontal) {
                        LookBar(editor: editor, chrome: chrome, labels: true)
                        LookBar(editor: editor, chrome: chrome, labels: false)
                    }
                    .keepsFaceSlidersClear("look", editor)
                }
            }
            .padding(10)
        }
    }

    private func modePicker(compact: Bool) -> some View {
        StudioSegments(items: [
            .init(value: InteractionMode.object, title: "Object", systemImage: "cube",
                  help: "Move, turn and resize whole objects", label: "Object Mode", identifier: "macpoly.mode.object"),
            .init(value: .edit, title: "Edit", systemImage: "square.on.square.squareshape.controlhandles",
                  help: tip("Change the shape of the selected object", editor.shortcut("mode.toggleEdit")), label: "Edit Mode", identifier: "macpoly.mode.edit"),
            .init(value: .sculpt, title: "Sculpt", systemImage: "hand.draw",
                  help: "Shape the surface with brushes", label: "Sculpt Mode", identifier: "macpoly.mode.sculpt")
        ], selection: editor.selection.mode, compact: compact) { editor.setInteractionMode($0) }
        .studioGlassPanel(cornerRadius: 11)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("What to Change")
    }

    private func domainPicker(compact: Bool) -> some View {
        StudioSegments(items: [
            .init(value: ComponentDomain.vertex, title: "Points", systemImage: "smallcircle.filled.circle",
                  help: tip("Select points", editor.shortcut("edit.domain.vertex")), label: "Points"),
            .init(value: .edge, title: "Edges", systemImage: "line.diagonal",
                  help: tip("Select edges", editor.shortcut("edit.domain.edge")), label: "Edges"),
            .init(value: .face, title: "Faces", systemImage: "square.fill",
                  help: tip("Select faces", editor.shortcut("edit.domain.face")), label: "Faces")
        ], selection: editor.selection.domain, compact: compact) { editor.setComponentDomain($0) }
        .studioGlassPanel(cornerRadius: 11)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("What to Select")
    }
}

extension DocumentEditorState {
    func shortcut(_ command: String) -> String? { preferences.keymap.shortcut(for: command)?.displayString }
}

// MARK: - Tools

private struct ToolRail: View {
    @Bindable var editor: DocumentEditorState
    @Bindable var chrome: StudioChrome
    let labels: Bool

    var body: some View {
        VStack(spacing: 2) {
            tool("Select", "cursorarrow", .select, help: "Click, or drag a box, lasso or brush (V, L, B)")
            tool("Move", "arrow.up.and.down.and.arrow.left.and.right", .translate, help: "Drag arrows to move (W)")
            tool("Rotate", "arrow.triangle.2.circlepath", .rotate, help: editor.selection.mode == .object ? "Drag rings to turn (E)" : "Drag rings to turn")
            tool("Scale", "arrow.up.left.and.arrow.down.right", .scale, help: editor.selection.mode == .object ? "Drag handles to resize (R)" : "Drag handles to resize")
            if CurveHUD.isShown(editor) {
                divider
                curveTools
            } else if editor.selection.mode == .edit {
                divider
                action("Extrude", StudioTool.extrude.systemImage, "model.extrude", help: "Pull new shape out of the selection") {
                    editor.activeTool = .extrude; editor.beginExtrudePreview()
                }
                action("Inset", StudioTool.inset.systemImage, "model.inset", help: "Make a smaller face inside the selected one") {
                    editor.activeTool = .inset; editor.beginInsetPreview()
                }
                action("Bevel", StudioTool.bevel.systemImage, "model.bevel", help: "Round off the selected edges") {
                    editor.activeTool = .bevel; editor.beginBevelPreview()
                }
                action("Loop Cut", "square.split.1x2", "model.loopCut", help: "Cut a ring of new edges around the object") {
                    editor.activeTool = .loopCut; editor.beginLoopCutPreview()
                }
                RailButton(title: "Soft", symbol: "circle.circle", help: "Soft Select: nearby points follow the ones you move (O)", labels: labels,
                           filled: chrome.panel == .softSelect, isOn: editor.proportionalEditingEnabled) { chrome.toggle(.softSelect) }
                    .studioPanel(.softSelect, editor: editor, chrome: chrome, edge: .trailing)
                RailButton(title: "More", symbol: "ellipsis", help: "More editing tools", labels: labels,
                           filled: chrome.panel == .meshTools) { chrome.toggle(.meshTools) }
                    .studioPanel(.meshTools, editor: editor, chrome: chrome, edge: .trailing)
            }
            divider
            RailButton(title: "Snap", symbol: "scope", help: "Snapping, direction and turning point (⇧Tab turns snapping on or off)", labels: labels,
                       filled: chrome.panel == .snapping, isOn: editor.snapSettings.enabled) { chrome.toggle(.snapping) }
                .studioPanel(.snapping, editor: editor, chrome: chrome, edge: .trailing)
        }
        .padding(4)
        .studioGlassPanel(cornerRadius: 13)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tools")
        .accessibilityIdentifier("macpoly.toolbar.gizmoPicker")
    }

    @ViewBuilder private var curveTools: some View {
        let now = editor.curves.situation(editor)
        curve("Draw", "scribble.variable", .draw, now, filled: now.isDrawing)
        // Commands that act at once are in the bar above the canvas, which also has these two when the rail is short.
        if labels, editor.curve.owns(editor) {
            curve("Thick", "circle.and.line.horizontal", .radius, now)
            curve("Tilt", "rotate.right", .tilt, now)
        }
        if !now.isDrawing {
            RailButton(title: "Soft", symbol: "circle.circle", help: "Soft Select: nearby points follow the ones you move (O)", labels: labels,
                       filled: chrome.panel == .softSelect, isOn: editor.proportionalEditingEnabled) { chrome.toggle(.softSelect) }
                .studioPanel(.softSelect, editor: editor, chrome: chrome, edge: .trailing)
        }
    }

    private func curve(_ title: String, _ symbol: String, _ command: CurveCommand, _ now: CurveSituation, filled: Bool = false) -> some View {
        let obstacle = command.obstacle(now)
        return RailButton(title: title, symbol: symbol, help: obstacle ?? tip(command.tooltip, editor.shortcut(command.rawValue)), labels: labels, filled: filled) {
            editor.executeCommand(id: command.rawValue)
        }
        .disabled(obstacle != nil)
        .accessibilityIdentifier("macpoly.rail.\(command.rawValue)")
    }

    private var divider: some View { StudioHairlineDivider(vertical: false, length: labels ? 34 : 20).padding(.vertical, 3) }

    private func tool(_ title: String, _ symbol: String, _ kind: GizmoToolKind, help: String) -> some View {
        RailButton(title: title, symbol: symbol, help: help, labels: labels, filled: editor.activeGizmoTool == kind && !editor.curve.draw.isActive) {
            // Drawing owns the canvas, so another tool ends it.
            editor.curve.draw.stop(editor: editor)
            editor.setActiveGizmoTool(kind)
        }
    }

    private func action(_ title: String, _ symbol: String, _ command: String, help: String, perform: @escaping () -> Void) -> some View {
        RailButton(title: title, symbol: symbol, help: tip(help, editor.shortcut(command)), labels: labels, action: perform)
    }
}

struct RailButton: View {
    let title: String
    let symbol: String
    let help: String
    let labels: Bool
    var filled = false
    var isOn = false
    let action: () -> Void
    @Environment(\.studioColors) private var colors
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 14, weight: .medium)).frame(height: 17)
                if labels { Text(title).font(.system(size: 10, weight: .medium)).lineLimit(1).fixedSize() }
            }
            .foregroundStyle(filled ? colors.onAccent : Color.primary.opacity(hovering ? 1 : 0.85))
            .frame(width: labels ? 54 : 34, height: labels ? 44 : 32)
            .background(filled ? AnyShapeStyle(colors.accent) : AnyShapeStyle(Color.primary.opacity(hovering ? 0.10 : 0)),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if isOn && !filled { Circle().fill(colors.accent).frame(width: 6, height: 6).padding(5) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "On" : "")
        .accessibilityAddTraits(filled ? .isSelected : [])
    }
}

// MARK: - Shading

private struct ShadingControl: View {
    @Bindable var editor: DocumentEditorState
    @Bindable var chrome: StudioChrome
    let room: CGFloat

    static let modes: [(mode: ShadingMode, title: String, symbol: String, help: String)] = [
        (.wireframe, "Wireframe", "circle.grid.cross", "Only the edges"),
        (.solid, "Solid", "cube.fill", "Plain surfaces, best for building shape"),
        (.materialPreview, "Material", "circle.lefthalf.filled", "Real materials under neutral light"),
        (.sceneLit, "Scene Light", "sun.max.fill", "Real materials under your own lights"),
        (.pathTraced, "Ray Traced", "rays", "The final look, with real light and shadow")
    ]

    var body: some View {
        HStack(spacing: 0) {
            if room >= 210 {
                StudioSegments(items: Self.modes.map {
                    .init(value: $0.mode, title: $0.title, systemImage: $0.symbol, help: "\($0.title): \($0.help)", label: $0.title)
                }, selection: editor.shadingMode, compact: room < 520, choose: choose)
            } else {
                let now = Self.modes.first { $0.mode == editor.shadingMode } ?? Self.modes[1]
                Menu {
                    ForEach(Self.modes.indices, id: \.self) { index in
                        let mode = Self.modes[index]
                        Button(mode.title, systemImage: mode.symbol) { choose(mode.mode) }
                    }
                } label: {
                    if room < 100 { Image(systemName: now.symbol).font(.system(size: 12, weight: .medium)) }
                    else { Label(now.title, systemImage: now.symbol).font(.system(size: 12, weight: .medium)) }
                }
                .accessibilityLabel(now.title)
                .menuStyle(.borderlessButton).fixedSize().padding(.horizontal, 8).frame(height: 32)
                .help("How objects are drawn")
            }
            StudioHairlineDivider(length: 18)
            if BeautifulView.shared.look != nil {
                StudioDockIconButton(systemImage: "sparkles", label: editor.showsWorkingView ? "Show the Beautiful View" : "Show the Plain View for Working",
                                     isActive: !editor.showsWorkingView, size: 26) { editor.toggleBeautifulView() }
                .accessibilityIdentifier("macpoly.toolbar.beautifulView")
                .padding(.leading, 3)
            }
            StudioDockIconButton(systemImage: "slider.horizontal.3", label: "View Options", isActive: chrome.panel == .viewOptions, size: 26) {
                chrome.toggle(.viewOptions)
            }
            .padding(3)
            .studioPanel(.viewOptions, editor: editor, chrome: chrome)
        }
        .studioGlassPanel(cornerRadius: 11)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("How Objects Are Drawn")
        .accessibilityIdentifier("macpoly.toolbar.shadingPicker")
    }

    private func choose(_ mode: ShadingMode) {
        editor.shadingMode = mode
        editor.reevaluateScene()
    }
}

// MARK: - View

private struct ViewControls: View {
    @Bindable var editor: DocumentEditorState
    @Bindable var chrome: StudioChrome
    let labels: Bool

    var body: some View {
        let parallel = editor.editorCamera.isOrthographic
        let shot = editor.editorCamera.activeSceneCameraID != nil
        VStack(spacing: 4) {
            AxisCompass(editor: editor, size: labels ? 92 : 68)
            let buttons = Group {
                button("Fit All", "arrow.up.left.and.arrow.down.right", tip("Fit everything in view", editor.shortcut("viewport.frameScene")),
                       "macpoly.viewport.fitAll") { editor.frameVisibleScene() }
                button("Frame", "viewfinder", tip("Zoom to the selection", editor.shortcut("viewport.frameSelection")),
                       "macpoly.viewport.frameSelection", label: "Frame Selection") { editor.frameSelection() }
                button(parallel ? "Parallel" : "Perspective", parallel ? "square.grid.2x2" : "perspective",
                       parallel ? "Parallel lines stay parallel. Click for perspective" : "Far things look smaller. Click for a flat view",
                       "macpoly.viewport.toggleProjection") { editor.toggleCameraProjection() }
                button("Shot View", "video", shot ? "Stop looking through the shot camera" : "Look through the camera that takes the final shot",
                       "macpoly.viewport.toggleCameraView", label: "Shot Camera", filled: shot) { editor.toggleActiveSceneCameraView() }
                button("Views", "bookmark", "Save an angle and come back to it", "macpoly.toolbar.savedViews", label: "Saved Views",
                       filled: chrome.panel == .views) { chrome.toggle(.views) }
                    .studioPanel(.views, editor: editor, chrome: chrome, edge: .leading)
            }
            if labels {
                VStack(spacing: 1) { buttons }
            } else {
                LazyVGrid(columns: [GridItem(.fixed(28), spacing: 2), GridItem(.fixed(28), spacing: 2)], spacing: 2) { buttons }
            }
        }
        .padding(5)
        .frame(width: labels ? 128 : 78)
        .studioGlassPanel(cornerRadius: 13)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("View")
        .accessibilityIdentifier("macpoly.viewport.orientationWidget")
    }

    private func button(_ title: String, _ symbol: String, _ help: String, _ identifier: String, label: String? = nil,
                        filled: Bool = false, action: @escaping () -> Void) -> some View {
        ViewControlButton(title: title, symbol: symbol, labels: labels, filled: filled, action: action)
            .help(help)
            .accessibilityLabel(label ?? title)
            .accessibilityIdentifier(identifier)
    }
}

private struct ViewControlButton: View {
    let title: String
    let symbol: String
    let labels: Bool
    let filled: Bool
    let action: () -> Void
    @Environment(\.studioColors) private var colors
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 12, weight: .medium)).frame(width: 17)
                if labels {
                    Text(title).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, labels ? 6 : 0)
            .foregroundStyle(filled ? colors.onAccent : Color.primary.opacity(hovering ? 1 : 0.85))
            .frame(maxWidth: labels ? .infinity : 28).frame(height: 26)
            .background(filled ? AnyShapeStyle(colors.accent) : AnyShapeStyle(Color.primary.opacity(hovering ? 0.10 : 0)),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(filled ? .isSelected : [])
    }
}

/// Shows where X, Y and Z point right now. Clicking the end of an axis looks along it.
private struct AxisCompass: View {
    let editor: DocumentEditorState
    let size: CGFloat
    @State private var hovered: AxisViewPreset?

    private struct Axis {
        let preset: AxisViewPreset
        let name: String
        let direction: SIMD3<Double>
        let color: Color
    }

    private struct End: Identifiable {
        let axis: Axis
        let x, y, depth: Double
        var id: AxisViewPreset { axis.preset }
    }

    private static let axes: [Axis] = [
        Axis(preset: .right, name: "X", direction: SIMD3(1, 0, 0), color: AppleStudioPalette.axisX),
        Axis(preset: .left, name: "", direction: SIMD3(-1, 0, 0), color: AppleStudioPalette.axisX),
        Axis(preset: .top, name: "Y", direction: SIMD3(0, 1, 0), color: AppleStudioPalette.axisY),
        Axis(preset: .bottom, name: "", direction: SIMD3(0, -1, 0), color: AppleStudioPalette.axisY),
        Axis(preset: .front, name: "Z", direction: SIMD3(0, 0, 1), color: AppleStudioPalette.axisZ),
        Axis(preset: .back, name: "", direction: SIMD3(0, 0, -1), color: AppleStudioPalette.axisZ)
    ]

    /// The camera's right, up and backward directions in the world.
    private var basis: (right: SIMD3<Double>, up: SIMD3<Double>, back: SIMD3<Double>) {
        let camera = editor.editorCamera
        if let id = camera.activeSceneCameraID, let world = editor.currentPacket?.worldMatrices[id] {
            func direction(_ column: SIMD4<Double>) -> SIMD3<Double> { simd_normalize(SIMD3(column.x, column.y, column.z)) }
            return (direction(world.columns.0), direction(world.columns.1), direction(world.columns.2))
        }
        return (camera.rightVector, camera.upVector, -camera.forwardVector)
    }

    var body: some View {
        let view = basis
        let reach = size / 2 - 11
        let ends = Self.axes.map { axis in
            End(axis: axis, x: simd_dot(axis.direction, view.right), y: -simd_dot(axis.direction, view.up),
                depth: simd_dot(axis.direction, view.back))
        }.sorted { $0.depth < $1.depth }
        ZStack {
            Circle().fill(Color.primary.opacity(0.05))
            ForEach(ends) { end in
                let named = !end.axis.name.isEmpty
                let point = CGPoint(x: size / 2 + end.x * reach, y: size / 2 + end.y * reach)
                let diameter: CGFloat = named ? 19 : 13
                let fade = 0.55 + 0.45 * (end.depth + 1) / 2
                if named {
                    Path { $0.move(to: CGPoint(x: size / 2, y: size / 2)); $0.addLine(to: point) }
                        .stroke(end.axis.color.opacity(fade), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .allowsHitTesting(false)
                }
                Button { editor.alignCamera(to: end.axis.preset) } label: {
                    ZStack {
                        Circle().fill(end.axis.color.opacity(named ? fade : 0.28 * fade))
                        Circle().strokeBorder(end.axis.color.opacity(fade), lineWidth: 1.2)
                        if hovered == end.axis.preset { Circle().fill(.white.opacity(0.35)) }
                        Text(end.axis.name).font(.system(size: 10.5, weight: .bold, design: .rounded)).foregroundStyle(.black.opacity(0.85))
                    }
                    .frame(width: diameter, height: diameter)
                    .contentShape(Circle().inset(by: -3))
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 ? end.axis.preset : (hovered == end.axis.preset ? nil : hovered) }
                .position(point)
                .help("Look from the \(end.axis.preset.rawValue.lowercased())")
                .accessibilityLabel("\(end.axis.preset.rawValue) View")
                .accessibilityIdentifier("macpoly.viewport.axis.\(end.axis.preset.rawValue.lowercased())")
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Compass")
    }
}

// MARK: - Look

private struct LookBar: View {
    @Bindable var editor: DocumentEditorState
    @Bindable var chrome: StudioChrome
    let labels: Bool

    var body: some View {
        let env = editor.snapshot.environment
        let canRender = editor.isMetalAvailable && !editor.requiresRepair
        HStack(spacing: 2) {
            panel(.lighting, "Lighting", "sun.max", "Sky, brightness and lights", "macpoly.toolbar.skyQuickButton")
            panel(.materials, "Materials", "paintpalette", "Put a material on the selected object", "macpoly.toolbar.quickMatButton")
            panel(.effects, "Effects", "sparkles", "Color, glow, fog and film looks", "macpoly.toolbar.postFXButton",
                  isOn: env.postProcess.isActive || env.atmosphere.isActive)
            panel(.lens, "Lens", "camera.aperture", "Lens, angle and quick views", "macpoly.toolbar.lensRigButton", isOn: editor.isTurntableActive)
            StudioHairlineDivider(length: 18).padding(.horizontal, 4)
            panel(.photo, "Picture", "camera.shutter.button", "Take a finished picture of this view", "macpoly.toolbar.beautySnapButton")
                .disabled(!canRender)
            StudioDirectorPillButton(labels ? "Compare" : "", systemImage: "rectangle.split.2x1") { chrome.isComparing = true }
                .disabled(!canRender)
                .help("See the working view and the finished look side by side")
                .accessibilityLabel("Compare")
                .accessibilityIdentifier("macpoly.toolbar.compareRenderButton")
            StudioHairlineDivider(length: 18).padding(.horizontal, 4)
            StudioDirectorPillButton(labels ? (editor.viewportOnly ? "Show Panels" : "Focus") : "",
                                     systemImage: editor.viewportOnly ? "arrow.down.right.and.arrow.up.left" : "rectangle.dashed",
                                     isActive: editor.viewportOnly) { editor.viewportOnly.toggle() }
                .help(editor.viewportOnly ? "Bring the panels back (⌥⌘F)" : "Hide every panel (⌥⌘F)")
                .accessibilityLabel(editor.viewportOnly ? "Show Panels" : "Focus on the View")
                .accessibilityIdentifier("macpoly.toolbar.viewportOnly")
        }
        .padding(4)
        .fixedSize()
        .studioGlassPanel(cornerRadius: 13)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Look")
    }

    private func panel(_ panel: StudioPanel, _ title: String, _ symbol: String, _ help: String, _ identifier: String, isOn: Bool = false) -> some View {
        StudioDirectorPillButton(labels ? title : "", systemImage: symbol, isActive: chrome.panel == panel, isOn: isOn) { chrome.toggle(panel) }
            .help(help)
            .accessibilityLabel(title)
            .accessibilityIdentifier(identifier)
            .studioPanel(panel, editor: editor, chrome: chrome, edge: .top)
    }
}
