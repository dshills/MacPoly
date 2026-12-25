import AppKit
import PolyCore
import PolyEvaluation
import PolyMetal
import simd
import SwiftUI

/// Draws locks of hair in the 3D view, from root to tip. With a reference picture behind the figure, that is tracing.
@MainActor @Observable
final class HairDrawTool {
    static let help = "Draw Locks: drag from the head to the tip of a lock. Undo takes the last one back. Esc to stop."

    private(set) var hair: ObjectID?
    private var stroke: HairStroke?
    @ObservationIgnored private var world = matrix_identity_double4x4

    var isDrawing: Bool { stroke != nil }

    /// It rests while something else is chosen or shown.
    func owns(_ editor: DocumentEditorState) -> Bool {
        hair.map { Self.canWork(on: $0, in: editor) } ?? false
    }

    static func canWork(on hair: ObjectID, in editor: DocumentEditorState) -> Bool {
        guard editor.selection.mode == .object, editor.workspace != .render, !editor.hasActivePreview, let active = editor.selection.activeObjectID,
              editor.snapshot.objects[hair]?.hair?.layers != nil else { return false }
        return active == hair || editor.snapshot.wearer(ofHair: hair) == active
    }

    /// Puts away what else would answer to the pointer.
    static func makeRoom(in editor: DocumentEditorState) {
        editor.hairDraw.stop(editor: editor)
        editor.hairShape.stop(editor: editor)
        if editor.quadDraw.isActive { editor.quadDraw.stop(editor: editor) }
        editor.groomTool.activeHost = nil
        editor.setTexturePaintMode(false)
        if editor.selection.mode != .object { editor.setInteractionMode(.object) }
        editor.stopPlayback()
    }

    func toggle(_ id: ObjectID, editor: DocumentEditorState) {
        if owns(editor), hair == id { return stop(editor: editor) }
        Self.makeRoom(in: editor)
        (hair, stroke) = (id, nil)
        editor.statusBannerMessage = Self.help
        editor.onRequestViewportRedraw?()
    }

    func stop(editor: DocumentEditorState) {
        (hair, stroke) = (nil, nil)
        if editor.statusBannerMessage == Self.help { editor.statusBannerMessage = nil }
        editor.onRequestViewportRedraw?()
    }

    func press(_ ray: (origin: SIMD3<Double>, direction: SIMD3<Double>), editor: DocumentEditorState) {
        guard let hair, let wearer = editor.snapshot.wearer(ofHair: hair), let rig = editor.snapshot.objects[wearer]?.kind.meshData?.skinBinding?.skeletonID else { return }
        do {
            let shown = editor.currentPacket?.skeletons.first { $0.id == rig }
            let canvas = try editor.snapshot.hairCanvas(of: wearer) { shown?.jointWorldMatrices[$0] }
            world = canvas.world
            stroke = HairStroke(on: canvas.head)
            if !extend(ray) {
                stroke = nil
                editor.reportTransientError("Start on the head, where the lock grows.")
            }
        } catch { editor.reportTransientError(error.localizedDescription) }
        editor.onRequestViewportRedraw?()
    }

    func drag(_ ray: (origin: SIMD3<Double>, direction: SIMD3<Double>), editor: DocumentEditorState) {
        if extend(ray) { editor.onRequestViewportRedraw?() }
    }

    private func extend(_ ray: (origin: SIMD3<Double>, direction: SIMD3<Double>)) -> Bool {
        let back = world.inverse
        return stroke?.add(origin: back.transformPoint(ray.origin), direction: back.transformDirection(ray.direction)) ?? false
    }

    func release(editor: DocumentEditorState) {
        guard let done = stroke else { return }
        stroke = nil
        defer { editor.onRequestViewportRedraw?() }
        // A click without a drag draws nothing.
        guard let guide = done.guide, let hair else { return }
        do {
            let scene = editor.committedSnapshot
            guard let style = scene.objects[hair]?.hair, let wearer = scene.wearer(ofHair: hair), let rig = scene.objects[wearer]?.kind.meshData?.skinBinding?.skeletonID else { return }
            let made = try scene.hairCommand(style.drawing(guide), on: wearer, replacing: hair)
            let command = try HairMotion.adding(to: made.command, of: rig, in: scene)
            let chosen = editor.selection.activeObjectID ?? wearer
            _ = editor.commit(.batch(commands: [command, .selectObjects(ids: [chosen])], label: "Draw Lock"))
            if let message = made.newBones.message { editor.reportTransientError(message) }
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    /// Escape first drops the lock in hand, then the tool.
    func escape(editor: DocumentEditorState) {
        if stroke == nil { stop(editor: editor) } else {
            stroke = nil
            editor.onRequestViewportRedraw?()
        }
    }

    /// What drawing or shaping locks shows in the view.
    func marks(editor: DocumentEditorState) -> SketchOverlayState? { overlay(editor: editor) ?? editor.hairShape.overlay(editor: editor) }

    func overlay(editor: DocumentEditorState) -> SketchOverlayState? {
        guard owns(editor), let stroke, let first = stroke.points.first else { return nil }
        let line = stroke.points.map(world.transformPoint)
        var sketch = SketchOverlayState()
        sketch.isOnTop = true
        sketch.lines = [.init(zip(line, line.dropFirst()).flatMap { [$0, $1] }, color: [1, 0.72, 0.25, 1])]
        sketch.points = [.init([world.transformPoint(first)], color: [1, 0.72, 0.25, 1], size: 9)]
        return sketch
    }
}

/// Starts and stops drawing, above the list of layers.
struct HairDrawButton: View {
    let editor: DocumentEditorState
    let hair: ObjectID

    var body: some View {
        let isOn = editor.hairDraw.hair == hair && editor.hairDraw.owns(editor), isShaping = editor.hairShape.hair == hair && editor.hairShape.owns(editor)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button { editor.hairDraw.toggle(hair, editor: editor) } label: {
                    Label(isOn ? "Stop Drawing" : "Draw Locks", systemImage: isOn ? "checkmark" : "pencil.and.scribble").frame(maxWidth: .infinity)
                }
                .controlSize(.regular).help("Draw locks in the 3D view, from root to tip").accessibilityIdentifier("macpoly.hair.draw")
                Button { editor.hairShape.toggle(hair, editor: editor) } label: {
                    Label(isShaping ? "Stop Shaping" : "Shape Locks", systemImage: isShaping ? "checkmark" : "point.topleft.down.to.point.bottomright.curvepath").frame(maxWidth: .infinity)
                }
                .controlSize(.regular).help("Drag the points of a lock in the 3D view to bend it").accessibilityIdentifier("macpoly.hair.shape")
            }
            if isShaping { StudioHint("Drag a point to bend its lock. Points of the layer chosen below show in the view. Click a lock of another layer to choose that one.") }
            if isOn { StudioHint("Drag from the head to the tip. To trace a picture, choose File > Add Reference Pictures, turn the view until the head stands like the painted one, and click Use This View. Then Set Size from Two Points has Match the Head. All drawn locks share one layer below.") }
        }
    }
}
