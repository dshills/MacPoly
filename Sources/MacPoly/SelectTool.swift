import AppKit
import Observation
import PolyCore
import PolyMetal
import SwiftUI

extension SelectionShape {
    var commandID: String { "select.tool.\(rawValue)" }

    init?(commandID: String) {
        guard let shape = SelectionShape.allCases.first(where: { $0.commandID == commandID }) else { return nil }
        self = shape
    }
}

/// How the Select tool draws around what it selects. A drag holds everything until it ends, so nothing flickers on the way.
@MainActor
@Observable
final class SelectTool {
    static let brushSizes = 4.0...200.0

    private(set) var shape = SelectionShape.box
    /// What a drag without a modifier key does.
    var way = SelectionCombine.replace
    var brushRadius = 24.0
    /// The drag so far, in points from the top left of the canvas.
    private(set) var path: [CGPoint] = []
    private(set) var pointer: CGPoint?
    @ObservationIgnored fileprivate(set) var objects: [ObjectID] = []
    @ObservationIgnored fileprivate(set) var parts: [ObjectID: Set<UInt64>] = [:]
    @ObservationIgnored fileprivate(set) var bones: Set<JointID> = []
    @ObservationIgnored fileprivate(set) var areas: [ScreenRegion] = []

    var isDrawing: Bool { !path.isEmpty }

    func owns(_ editor: DocumentEditorState) -> Bool {
        editor.activeGizmoTool == .select && editor.selection.mode != .sculpt && editor.workspace != .render && !editor.viewportOnly
    }

    func choose(_ shape: SelectionShape, editor: DocumentEditorState) {
        guard editor.selection.mode != .sculpt else { editor.reportTransientError("Leave Sculpt mode to select."); return }
        guard !editor.hasActivePreview else { editor.reportTransientError("Apply or cancel the active preview first."); return }
        self.shape = shape
        if shape != .brush { pointer = nil }
        editor.setActiveGizmoTool(.select)
    }

    func way(_ flags: NSEvent.ModifierFlags, editor: DocumentEditorState) -> SelectionCombine {
        if flags.contains(.command) { return .subtract }
        if flags.contains(.shift) { return .add }
        return owns(editor) ? way : .replace
    }

    func press(_ p: CGPoint) {
        cancel()
        path = [p]
    }

    /// Returns the area that this step of a brush covers.
    func drag(_ p: CGPoint) -> ScreenRegion? {
        guard let last = path.last else { return nil }
        if shape == .brush { pointer = p }
        if shape == .box { path = [path[0], p]; return nil }
        guard hypot(p.x - last.x, p.y - last.y) >= 2, path.count < 20_000 else { return nil }
        path.append(p)
        return shape == .brush ? stroke(from: last, to: p) : nil
    }

    func stroke(from a: CGPoint, to b: CGPoint) -> ScreenRegion {
        ScreenRegion(brushFrom: SIMD2(Double(a.x), Double(a.y)), to: SIMD2(Double(b.x), Double(b.y)), radius: brushRadius)
    }

    /// The outline of a finished box or lasso.
    var outline: ScreenRegion? {
        guard let first = path.first, let last = path.last else { return nil }
        switch shape {
        case .box: return ScreenRegion(rect: CGRect(x: min(first.x, last.x), y: min(first.y, last.y), width: abs(last.x - first.x), height: abs(last.y - first.y)))
        case .lasso: return ScreenRegion(outline: path.map { SIMD2(Double($0.x), Double($0.y)) })
        case .brush: return nil
        }
    }

    /// A press that hardly moved is a click.
    var isClick: Bool {
        guard let first = path.first else { return true }
        return !path.contains { abs($0.x - first.x) >= 4 || abs($0.y - first.y) >= 4 }
    }

    func hover(_ p: CGPoint?, editor: DocumentEditorState) {
        let next = shape == .brush && owns(editor) ? p : nil
        if pointer != next { pointer = next }
    }

    func resize(larger: Bool) { brushRadius = min(max(brushRadius * (larger ? 1.18 : 0.85), Self.brushSizes.lowerBound), Self.brushSizes.upperBound) }

    func cancel() {
        if !path.isEmpty { path = [] }
        objects = []
        parts = [:]
        bones = []
        areas = []
    }
}

extension ViewportMTKView {
    /// Adds what lies in the region to the running drag. False when the picture on screen is no longer the one that was pressed.
    func gather(_ region: ScreenRegion, token: PickContextToken) -> Bool {
        let tool = editorState.select
        if editorState.rig.isPosing(editorState) {
            tool.bones.formUnion(editorState.rig.bones(in: region, view: quadDrawView(), editor: editorState))
            return true
        }
        if editorState.pointTool != nil {
            tool.areas.append(region)
            return true
        }
        switch editorState.selection.mode {
        case .object:
            switch renderer.boxSelectObjects(rect: region.bounds, region: region, expectedContext: token) {
            case .hit(let ids):
                let quiet = editorState.snapshot.quietHelpers
                tool.objects += ids.filter { quiet[$0] == nil && !tool.objects.contains($0) }
            case .empty: break
            case .stale: return false
            }
        case .edit:
            for id in editorState.selection.selectedObjectIDs {
                switch renderer.boxSelectComponents(rect: region.bounds, region: region, activeObjectID: id,
                                                    domain: editorState.selection.domain, expectedContext: token) {
                case .hit(let ids): tool.parts[id, default: []].formUnion(editorState.realComponents(Set(ids), of: id))
                case .empty: break
                case .stale: return false
                }
            }
        case .sculpt: return false
        }
        return true
    }

    func applyGathered(_ way: SelectionCombine) {
        let tool = editorState.select
        if editorState.rig.isPosing(editorState) {
            editorState.rig.combine(tool.bones, way, editor: editorState)
            return
        }
        if let points = editorState.pointTool {
            points.select(in: tool.areas, way, view: quadDrawView(), editor: editorState)
            return
        }
        switch editorState.selection.mode {
        case .object:
            if tool.objects.isEmpty, way == .replace { editorState.clearSelection() }
            else if !tool.objects.isEmpty { editorState.updateSelection { $0.combine(objects: tool.objects, way) } }
        case .edit:
            let found = editorState.selection.selectedObjectIDs.compactMap { id in tool.parts[id].map { (object: id, ids: $0) } }
            if way == .replace || !found.isEmpty { editorState.updateSelection { $0.combine(components: found, way) } }
        case .sculpt: break
        }
    }
}

// MARK: - On the canvas

struct SelectCanvasOverlay: View {
    let tool: SelectTool
    let editor: DocumentEditorState
    @Environment(\.studioColors) private var colors

    var body: some View {
        Canvas { context, _ in
            var line = Path()
            line.addLines(tool.path)
            switch tool.shape {
            case .box:
                if let first = tool.path.first, let last = tool.path.last, tool.path.count > 1 {
                    outline(Path(CGRect(x: min(first.x, last.x), y: min(first.y, last.y), width: abs(last.x - first.x), height: abs(last.y - first.y))), in: context)
                }
            case .lasso:
                if tool.path.count > 1 { line.closeSubpath(); outline(line, in: context) }
            case .brush:
                if tool.path.count > 1 {
                    context.stroke(line, with: .color(colors.accent.opacity(0.28)),
                                   style: StrokeStyle(lineWidth: tool.brushRadius * 2, lineCap: .round, lineJoin: .round))
                }
                if let p = tool.pointer {
                    let r = tool.brushRadius, ring = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
                    context.stroke(ring, with: .color(.black.opacity(0.55)), lineWidth: 2.5)
                    context.stroke(ring, with: .color(.white), lineWidth: 1.2)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func outline(_ path: Path, in context: GraphicsContext) {
        context.fill(path, with: .color(colors.accent.opacity(0.12)))
        context.stroke(path, with: .color(colors.accent), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
    }
}

/// Sits under the mode switch while the Select tool is in hand.
struct SelectHUD: View {
    @Bindable var editor: DocumentEditorState

    var body: some View {
        @Bindable var tool = editor.select
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { shapes; ways; size($tool.brushRadius) }.fixedSize()
            VStack(alignment: .leading, spacing: 6) { shapes; ways; size($tool.brushRadius) }.fixedSize()
        }
        .font(.caption)
        .controlSize(.small)
        .padding(6)
        .studioGlassPanel(cornerRadius: 11)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Select")
        .accessibilityIdentifier("macpoly.viewport.selectHUD")
    }

    private var shapes: some View {
        StudioSegments(items: [
            .init(value: SelectionShape.box, title: "Box", systemImage: "rectangle.dashed",
                  help: tip("Drag from corner to corner", .box), identifier: "macpoly.select.box"),
            .init(value: .lasso, title: "Lasso", systemImage: "lasso",
                  help: tip("Draw around what you want", .lasso), identifier: "macpoly.select.lasso"),
            .init(value: .brush, title: "Brush", systemImage: "paintbrush.pointed",
                  help: tip("Paint over what you want", .brush), identifier: "macpoly.select.brush")
        ], selection: editor.select.shape, height: 22) { editor.select.choose($0, editor: editor) }
    }

    private var ways: some View {
        StudioSegments(items: [
            .init(value: SelectionCombine.replace, title: "New", systemImage: nil, help: "Start a new selection", identifier: "macpoly.select.new"),
            .init(value: .add, title: "Add", systemImage: nil, help: "Add to the selection (hold Shift)", identifier: "macpoly.select.add"),
            .init(value: .subtract, title: "Subtract", systemImage: nil, help: "Take away from the selection (hold Command)", identifier: "macpoly.select.subtract")
        ], selection: editor.select.way, height: 22) { editor.select.way = $0 }
    }

    @ViewBuilder private func size(_ radius: Binding<Double>) -> some View {
        if editor.select.shape == .brush {
            HStack(spacing: 6) {
                Text("Size").foregroundStyle(.secondary)
                Slider(value: radius, in: SelectTool.brushSizes).frame(width: 90)
                    .accessibilityLabel("Brush Size")
                    .accessibilityIdentifier("macpoly.select.size")
            }
            .help("Size of the brush ([ and ])")
        }
    }

    private func tip(_ text: String, _ shape: SelectionShape) -> String {
        editor.shortcut(shape.commandID).map { "\(text) (\($0))" } ?? text
    }
}

extension StudioWindowController {
    @objc func chooseSelectShapeAction(_ sender: NSMenuItem) {
        (sender.representedObject as? String).flatMap(SelectionShape.init(commandID:)).map { state.select.choose($0, editor: state) }
    }

    func validateSelectShapeItem(_ item: NSMenuItem) -> Bool {
        guard let id = item.representedObject as? String else { return false }
        item.state = state.select.owns(state) && state.select.shape.commandID == id ? .on : .off
        return state.preferences.commandRegistry.evaluateAvailability(commandID: id, context: state.currentCommandContext).isEnabled
    }
}

extension MainMenuBuilder {
    static func addSelectShapeItems(to menu: NSMenu) {
        for (shape, title) in [(SelectionShape.box, "Box Select (V)"), (.lasso, "Lasso Select (L)"), (.brush, "Brush Select (B)")] {
            menu.addItem(withTitle: title, action: #selector(StudioWindowController.chooseSelectShapeAction(_:)), keyEquivalent: "")
                .representedObject = shape.commandID
        }
    }
}
