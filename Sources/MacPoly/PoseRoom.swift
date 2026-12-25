import AppKit
import PolyCore
import PolyEvaluation
import simd

/// Room for a figure below the pose bar. The bar takes up to four rows at the top of the canvas, just where the head tends to be.
extension EditorCameraState {
    private var toward: SIMD3<Double> { SIMD3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) }
    private var up: SIMD3<Double> { simd_cross(toward, SIMD3(cos(yaw), 0, -sin(yaw))) }

    /// Half the height of the picture, in meters, at this distance from the eye.
    private func halfHeight(at depth: Double, aspectRatio: Double) -> Double {
        let aspect = max(aspectRatio, 0.2)
        return isOrthographic ? orthoWidth / aspect / 2 : depth * tan(CameraMath.verticalFOVRadians(focalLengthMM: focalLengthMM, aspectRatio: aspect) / 2)
    }

    /// Frames `bounds` in the part of the canvas below `covered`, the share of its height that a bar takes at the top.
    mutating func frame(bounds: BoundingBox3d, marginFraction: Double = 0.10, aspectRatio: Double, covered: Double) {
        frame(bounds: bounds, marginFraction: marginFraction, aspectRatio: aspectRatio)
        guard covered > 0, bounds.isValid else { return }
        let share = min(covered, 0.5), radius = max(bounds.diagonal / 2, 0.25) * (1 + max(0, marginFraction))
        if isOrthographic {
            orthoWidth = min(max(orthoWidth, radius * 2 * max(aspectRatio, 0.2) / (1 - share)), Self.maxDistance)
        } else {
            let slope = halfHeight(at: 1, aspectRatio: aspectRatio) * (1 - share)
            distance = min(max(distance, radius / sin(atan(slope))), Self.maxDistance)
        }
        target += up * halfHeight(at: distance, aspectRatio: aspectRatio) * share
    }

    /// The same view with everything at the depth of `point` further down, by a share of the canvas height.
    func lowering(_ point: SIMD3<Double>, by share: Double, aspectRatio: Double) -> EditorCameraState {
        var next = self
        let depth = max(simd_dot(target + toward * distance - point, toward), nearClip)
        next.target += up * share * 2 * halfHeight(at: depth, aspectRatio: aspectRatio)
        return next
    }

    /// Part of the way to another view from the same side.
    func moving(to goal: EditorCameraState, _ part: Double) -> EditorCameraState {
        var next = goal
        next.target = target + (goal.target - target) * part
        next.distance = distance + (goal.distance - distance) * part
        next.orthoWidth = orthoWidth + (goal.orthoWidth - orthoWidth) * part
        return next
    }
}

extension DocumentEditorState {
    /// The share of the canvas height under the pose bar, for framing. Zero when the bar leaves the middle free.
    var coveredByPoseBar: Double {
        let bar = rig.barFrame, size = viewportSizePoints
        guard rig.isPosing(self), !bar.isEmpty, size.height > 0, bar.maxX > size.width / 2 else { return 0 }
        return min(max(Double(bar.maxY / size.height), 0), 1)
    }
}

extension ShapeKeyTool {
    /// The sliders that show on the canvas. They step aside while a person poses a bone below the neck, but never out of a hand that holds one.
    func onCanvas(_ editor: DocumentEditorState) -> [Shown] {
        let all = shown(editor)
        guard !all.isEmpty, !isSliding, !arrangesSliders, editor.rig.isPosing(editor), !editor.rig.bones.isEmpty,
              let head = editor.rig.headBones(editor), head.isDisjoint(with: editor.rig.bones) else { return all }
        return all.filter { $0.object.kind.meshData?.skinBinding?.skeletonID != editor.rig.skeletonID }
    }
}

extension RigTool {
    /// Asked for with every movement of the view, so the answer is kept until the project changes.
    func headBones(_ editor: DocumentEditorState) -> Set<JointID>? {
        guard let rig = rig(editor) else { return nil }
        if let known = knownHead, known.rig == rig.id, known.revision == editor.snapshot.revision { return known.bones }
        knownHead = (rig.id, editor.snapshot.revision, rig.headBones)
        return knownHead?.bones
    }

    /// Called when the pose bar has found its place, and when posing starts under a bar that is there already.
    func makeRoomForHead(_ editor: DocumentEditorState) {
        guard wantsHeadRoom, !barFrame.isEmpty, isPosing(editor) else { return }
        wantsHeadRoom = false
        guard let goal = viewWithHeadInSight(editor) else { return }
        roomMove?.cancel()
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || editor.preferences.effectiveReduceMotion
        let start = editor.editorCamera, began = Date.now
        roomMove = Task { [weak self, weak editor] in
            var last = start, cost = Duration.zero
            while !Task.isCancelled, let editor, self?.isPosing(editor) == true {
                // The person took hold of the view, so it is theirs.
                guard editor.editorCamera == last else { return }
                let time = still ? 1 : min(1, Date.now.timeIntervalSince(began) / 0.35), done = time >= 1
                last = done ? goal : start.moving(to: goal, time * time * (3 - 2 * time))
                editor.editorCamera = last
                guard !done else { editor.persistEditorCamera(); editor.reevaluateScene(); return }
                cost = ContinuousClock().measure { editor.reevaluateNavigation(lastPresentation: nil) }
                try? await Task.sleep(for: max(.milliseconds(16), cost))
            }
        }
    }

    /// Another view only when the bar covers the head. Any other view was set up on purpose.
    func viewWithHeadInSight(_ editor: DocumentEditorState) -> EditorCameraState? {
        guard let rig = rig(editor), let id = BodyParts(rig)[.head], editor.agent?.isQuiet != true, !editor.isPlaying,
              editor.editorCamera.activeSceneCameraID == nil, let packet = editor.currentPacket, let camera = packet.activeCamera,
              let head = packet.skeletons.first(where: { $0.id == rig.id })?.bones.first(where: { $0.jointID == id }) else { return nil }
        let size = SIMD2(Double(editor.viewportSizePoints.width), Double(editor.viewportSizePoints.height))
        guard size.x > 0, size.y > 0 else { return nil }
        func place(_ point: SIMD3<Double>) -> SIMD2<Double>? {
            guard let found = CameraMath.project(worldPoint: point, viewProjection: camera.viewProjMatrix, viewportSize: size), found.z >= 0, found.z <= 1 else { return nil }
            return [found.x, found.y]
        }
        guard let a = place(head.headWorld), let b = place(head.tailWorld) else { return nil }
        // A head is about as wide as its bone is long.
        let side = simd_distance(a, b) / 2, low = simd_min(a, b) - [side, 0], high = simd_max(a, b) + [side, 0]
        let box = CGRect(x: low.x, y: low.y, width: max(high.x - low.x, 1), height: max(high.y - low.y, 1))
        guard box.intersects(CGRect(x: 0, y: 0, width: size.x, height: size.y)), box.intersects(barFrame) else { return nil }
        let top = a.y < b.y ? head.headWorld : head.tailWorld, need = (Double(barFrame.maxY) + 14 - low.y) / size.y
        let moved = editor.editorCamera.lowering(top, by: need, aspectRatio: editor.viewportAspectRatio)
        // Making room must not push the feet out of a view that showed them.
        let worn = editor.snapshot.objects.values.filter { $0.kind.meshData?.skinBinding?.skeletonID == rig.id }.map(\.id), whole = editor.evaluatedBounds(worn)
        guard whole.isValid, let foot = place([whole.center.x, whole.min.y, whole.center.z]), foot.y <= size.y, foot.y + need * size.y > size.y else { return moved }
        var framed = editor.editorCamera
        framed.frame(bounds: whole, aspectRatio: editor.viewportAspectRatio, covered: editor.coveredByPoseBar)
        return framed
    }
}
