import AppKit
import PolyCore
import simd

/// Points on the canvas that are not mesh vertices: those of a curve or a lattice.
/// The gizmo, G, R and S, typed numbers, snapping, Soft Select, box select and Select All reach them through this.
@MainActor
protocol PointTool: AnyObject {
    /// What an undo step and a message call them, such as "Curve Points".
    var pointsName: String { get }
    func owns(_ editor: DocumentEditorState) -> Bool
    func hasSelection(_ editor: DocumentEditorState) -> Bool
    /// World positions of what is chosen, and of the active one.
    func chosenPlaces(_ editor: DocumentEditorState) -> (all: [SIMD3<Double>], active: SIMD3<Double>?)
    /// Shows a change of the committed points. Returns a note for the artist.
    func preview(_ request: MeshEditTransform, editor: DocumentEditorState) throws -> String?
    /// Puts full detail into the preview before it is stored.
    func settle(_ editor: DocumentEditorState) throws
    /// The preview is over, stored or not.
    func previewEnded()
    func selectAll(_ editor: DocumentEditorState)
    func invert(_ editor: DocumentEditorState)
    func clear(_ editor: DocumentEditorState)
    /// Changes the selection by the points that lie in any of the areas.
    func select(in areas: [ScreenRegion], _ way: SelectionCombine, view: QuadDrawTool.Lens?, editor: DocumentEditorState)
    func press(_ point: NSPoint, toggle: Bool, clicks: Int, view: QuadDrawTool.Lens?, editor: DocumentEditorState) -> PointPress?
    /// The button came up where it went down.
    func clicked(_ editor: DocumentEditorState)
}

enum PointPress {
    /// The point can be dragged from here.
    case grab(SIMD3<Double>)
    case handled
}

extension PointTool {
    func bounds(_ editor: DocumentEditorState) -> BoundingBox3d? {
        let places = chosenPlaces(editor).all
        return places.isEmpty ? nil : BoundingBox3d(points: places)
    }

    func pivot(in editor: DocumentEditorState) -> SIMD3<Double>? {
        let chosen = chosenPlaces(editor)
        guard !chosen.all.isEmpty else { return nil }
        if editor.pivotMode == .cursor3D { return editor.selection.cursor3D }
        if editor.pivotMode == .activeElement, let active = chosen.active { return active }
        return chosen.all.reduce(.zero, +) / Double(chosen.all.count)
    }
}

extension QuadDrawTool.Lens {
    var canvas: CanvasLens { CanvasLens(viewProjection: viewProjection, size: size) }
}

extension DocumentEditorState {
    var pointTool: (any PointTool)? { curve.owns(self) ? curve : lattice.owns(self) ? lattice : nil }

    /// The lens of the picture on screen, for marks that keep their size.
    var canvasLens: CanvasLens? {
        guard let camera = currentPacket?.activeCamera else { return nil }
        return CanvasLens(viewProjection: camera.viewProjMatrix, size: SIMD2(max(1, Double(viewportSizePoints.width)), max(1, Double(viewportSizePoints.height))))
    }
}
