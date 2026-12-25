import PolyCore
import PolyEvaluation
import simd

/// Lays a reference picture over the head of a figure, so that locks can be drawn right over a painted head.
extension ReferenceTool {
    /// The figure whose head is nearest to the middle of the view, with the way its head stands now.
    private func figure(in editor: DocumentEditorState) -> (id: ObjectID, bone: JointID, stands: simd_double4x4)? {
        guard let packet = editor.currentPacket else { return nil }
        let scene = editor.snapshot, view = packet.activeCamera.viewProjMatrix, shown = Set(packet.instances.map(\.objectID))
        var best: (Double, (ObjectID, JointID, simd_double4x4))?
        for (id, object) in scene.objects where shown.contains(id) && object.hair == nil {
            guard let rig = object.kind.meshData?.skinBinding?.skeletonID, let bones = scene.skeletons[rig], let head = try? HumanBones(bones).head,
                  let stands = packet.skeletons.first(where: { $0.id == rig })?.jointWorldMatrices[head] else { continue }
            let at = view * stands.columns.3
            guard at.w > 0 else { continue }
            let off = simd_length(SIMD2(at.x, at.y) / at.w)
            if off < best?.0 ?? .infinity { best = (off, (id, head, stands)) }
        }
        return best.map { ($0.1.0, $0.1.1, $0.1.2) }
    }

    func canMatchHead(in editor: DocumentEditorState) -> Bool { figure(in: editor) != nil }

    /// Takes the marks between the brows and on the chin, in any order.
    func matchHead(in editor: DocumentEditorState) {
        guard let picture = selected(in: editor), let points, points.count == 2 else { return }
        guard let camera = editor.currentPacket?.activeCamera, let figure = figure(in: editor) else { return editor.reportTransientError("Show a character with a head first.") }
        do {
            // Clothes can follow the same bones, but only a body has a head of its own.
            let canvas = try editor.snapshot.hairCanvas(of: figure.id) { $0 == figure.bone ? figure.stands : nil }
            let marks = canvas.head.faceMarks, middle = canvas.world.transformPoint(.zero), right = simd_normalize(simd_cross(camera.forward, camera.up)), up = simd_cross(right, camera.forward), back = camera.viewProjMatrix.inverse
            /// Where a place on the face is seen on a plane through the middle of the head.
            func seen(_ place: SIMD3<Double>) throws -> SIMD3<Double> {
                let at = camera.viewProjMatrix * SIMD4(canvas.world.transformPoint(place), 1), x = at.x / at.w, y = at.y / at.w
                let near = back * SIMD4(x, y, 0.8, 1), far = back * SIMD4(x, y, 0.2, 1), start = SIMD3(near.x, near.y, near.z) / near.w, way = SIMD3(far.x, far.y, far.z) / far.w - start
                let slope = simd_dot(way, camera.forward)
                guard at.w > 0, abs(slope) > 1e-12 else { throw PolyCoreError.invalidOperation("Turn the view so that the face shows, then try again.") }
                return start + way * (simd_dot(middle - start, camera.forward) / slope)
            }
            let brows = try seen(marks.brows), chin = try seen(marks.chin)
            // The upper mark in the view is the one between the brows, unless the head hangs down.
            let isTurned = (picture.worldPoint(points[1]) - picture.worldPoint(points[0])).dot(chin - brows) < 0, a = points[isTurned ? 1 : 0], b = points[isTurned ? 0 : 1]
            if edit(picture.id, in: editor, { $0 = try $0.laid(a, b, onto: brows, chin, right: right, up: up) }) { stopMarking(in: editor) }
        } catch { editor.reportTransientError(error.localizedDescription) }
    }
}

private extension SIMD3<Double> { func dot(_ other: Self) -> Double { simd_dot(self, other) } }
