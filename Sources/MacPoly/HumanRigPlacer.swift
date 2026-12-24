import AppKit
import PolyCore
import PolyEvaluation
import PolyMetal
import simd

/// Markers inside a body that the artist drags to where its joints are.
@MainActor @Observable
final class HumanRigPlacer {
    private(set) var objectID: ObjectID?
    private(set) var markers: HumanRigMarkers?
    private(set) var held: HumanRigMarkers.Marker?
    private(set) var hovered: HumanRigMarkers.Marker?
    @ObservationIgnored private var probe: BodyProbe?
    /// Where the body stood when its markers were placed. Its weights are solved there too.
    @ObservationIgnored private var world = matrix_identity_double4x4
    @ObservationIgnored private var before: HumanRigMarkers?
    @ObservationIgnored private var run = UUID()

    var problem: String? { markers == nil ? "Finding the body…" : markers?.problem }

    func start(_ id: ObjectID, editor: DocumentEditorState) {
        stop()
        guard let data = editor.snapshot.objects[id]?.kind.meshData, let mesh = editor.snapshot.meshes[data.meshID] else { return }
        objectID = id
        let world = editor.currentPacket?.worldMatrices[id] ?? editor.snapshot.worldMatrix(objectID: id), token = run
        self.world = world
        Task { [weak self, weak editor] in
            do {
                let found = try await Task.detached(priority: .userInitiated) {
                    (try HumanRigMarkers(mesh: mesh, world: world), try BodyProbe(mesh: mesh, world: world))
                }.value
                guard let self, self.run == token else { return }
                (self.markers, self.probe) = found
                editor?.onRequestViewportRedraw?()
            } catch {
                guard let self, let editor, self.run == token else { return }
                editor.rig.stop(editor: editor)
                editor.reportTransientError(error.localizedDescription)
            }
        }
    }

    func stop() {
        run = UUID()
        objectID = nil
        markers = nil
        probe = nil
        held = nil
        hovered = nil
        before = nil
    }

    /// Both sides of a paired marker can be dragged.
    private func marker(at point: NSPoint, _ lens: QuadDrawTool.Lens) -> HumanRigMarkers.Marker? {
        guard let markers else { return nil }
        var best: (HumanRigMarkers.Marker, Double)?
        for marker in HumanRigMarkers.Marker.allCases {
            let place = markers[marker]
            for p in marker.isCentered ? [place] : [place, markers.opposite(place)] {
                guard let at = CameraMath.project(worldPoint: p, viewProjection: lens.viewProjection, viewportSize: lens.size) else { continue }
                let distance = simd_distance(SIMD2(at.x, at.y), SIMD2(Double(point.x), Double(point.y)))
                if distance < 14, distance < best?.1 ?? .infinity { best = (marker, distance) }
            }
        }
        return best?.0
    }

    func hover(_ point: NSPoint, view: QuadDrawTool.Lens?, editor: DocumentEditorState) {
        let next = view.flatMap { marker(at: point, $0) }
        guard next != hovered else { return }
        hovered = next
        editor.onRequestViewportRedraw?()
    }

    func press(_ point: NSPoint, view: QuadDrawTool.Lens?, editor: DocumentEditorState) {
        guard let view, let marker = marker(at: point, view) else { return }
        before = markers
        held = marker
        hovered = marker
        editor.onRequestViewportRedraw?()
    }

    func move(_ point: NSPoint, view: QuadDrawTool.Lens?, editor: DocumentEditorState) {
        guard let held, let old = markers?[held], let twin = markers?.opposite(old), let view,
              let ray = CameraMath.screenRay(screenPoint: SIMD2(Double(point.x), Double(point.y)),
                                             inverseViewProjection: view.viewProjection.inverse, viewportSize: view.size) else { return }
        if let inside = probe?.middle(origin: ray.origin, direction: ray.direction) {
            markers?[held] = inside
        } else {
            // Beside the body the marker keeps its distance from the eye.
            var place = old
            if !held.isCentered, let a = CameraMath.project(worldPoint: old, viewProjection: view.viewProjection, viewportSize: view.size),
               let b = CameraMath.project(worldPoint: twin, viewProjection: view.viewProjection, viewportSize: view.size),
               abs(b.x - Double(point.x)) < abs(a.x - Double(point.x)) { place = twin }
            markers?[held] = ray.origin + ray.direction * simd_dot(place - ray.origin, ray.direction)
        }
        editor.onRequestViewportRedraw?()
    }

    func release() { held = nil; before = nil }

    func cancelHold() {
        guard held != nil else { return }
        if let before { markers = before }
        release()
    }

    /// Bones, IK and weights in one undo step.
    func apply(editor: DocumentEditorState) {
        guard let objectID, let markers else { return }
        if let problem { editor.reportTransientError(problem); return }
        let document = editor.committedSnapshot, world = world
        editor.rig.calculate("Add Human Rig", editor: editor) { work, report in
            try document.humanRigCommand(objectID: objectID, markers: markers, meshWorldMatrix: world, work: work, progress: report)
        } then: { made in
            guard editor.commit(made.command) else { return }
            editor.rig.startPosing(made.skeletonID, editor: editor)
            editor.rig.explain(made.weights, object: objectID, editor: editor)
        }
    }

    func overlay(editor: DocumentEditorState) -> SketchOverlayState? {
        guard let markers else { return nil }
        var overlay = SketchOverlayState()
        overlay.isOnTop = true
        func other(_ p: SIMD3<Double>) -> SIMD3<Double> { markers.opposite(p) }
        let limbs: [(HumanRigMarkers.Marker, HumanRigMarkers.Marker)] = [(.neck, .shoulder), (.shoulder, .elbow), (.elbow, .wrist), (.hips, .knee), (.knee, .ankle)]
        let lines = [markers[.hips], markers[.spine], markers[.spine], markers[.neck]]
            + limbs.flatMap { [markers[$0.0], markers[$0.1], other(markers[$0.0]), other(markers[$0.1])] }
        overlay.lines = [.init(lines, color: SIMD4(0.22, 0.74, 0.97, 1))]
        for marker in HumanRigMarkers.Marker.allCases {
            let p = markers[marker], near = marker == held || marker == hovered
            let places = marker.isCentered ? [p] : [p, other(p)]
            overlay.points.append(.init(places, color: SIMD4(0, 0, 0, 0.8), size: near ? 19 : 15))
            overlay.points.append(.init(places, color: near ? RigTool.highlight : SIMD4(0.55, 0.88, 1, 1), size: near ? 14 : 10))
        }
        return overlay
    }
}
