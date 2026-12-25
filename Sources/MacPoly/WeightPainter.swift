import AppKit
import PolyCore
import PolyEvaluation
import PolyMetal
import simd

/// Paints the weights of a bone or a vertex group by dragging on the skin, with the weights shown as colors.
@MainActor @Observable
final class WeightPainter {
    enum Brush: String, CaseIterable, Identifiable {
        case add = "Add", subtract = "Subtract", set = "Set", smooth = "Smooth", gradient = "Gradient"
        var id: String { rawValue }
        var mode: WeightPaintBrushMode? {
            switch self { case .add: .add; case .subtract: .subtract; case .set: .set; case .smooth: .smooth; case .gradient: nil }
        }
    }

    private(set) var objectID: ObjectID?
    var joint: JointID?
    /// Set while a vertex group is painted instead of a bone.
    private(set) var group: VertexGroupID?
    var brush = Brush.add
    var radius = 0.1
    var strength = 0.5
    var isMirrored = false
    var isRadial = false
    private(set) var isPainting = false
    private(set) var cursor: BrushCursorOverlayState?
    /// The largest useful brush, from the size of the mesh.
    private(set) var reach = 1.0

    /// Built away from the main thread and handed over whole. Only the main thread touches it afterwards.
    private struct Skin: @unchecked Sendable { let stroke: WeightStroke; let surface: WeightSurfaceOverlay; let size: Double }
    private struct Key: Equatable { let object: ObjectID; let revision: UInt64; let frame: Int }
    @ObservationIgnored private var skin: Skin?
    @ObservationIgnored private var ready: Key?
    @ObservationIgnored private var building: (key: Key, task: Task<Void, Never>)?
    @ObservationIgnored private var last: SIMD3<Double>?
    @ObservationIgnored private var line: (start: SIMD3<Double>, end: SIMD3<Double>)?
    @ObservationIgnored private var sized: ObjectID?

    func start(_ id: ObjectID, joint: JointID, editor: DocumentEditorState) {
        objectID = id
        self.joint = joint
        prepare(editor: editor)
    }

    func start(_ id: ObjectID, group: VertexGroupID, editor: DocumentEditorState) {
        objectID = id
        self.group = group
        joint = nil
        prepare(editor: editor)
    }

    /// The weights being painted. A group stands in for a bone.
    private func subject(_ editor: DocumentEditorState) -> (binding: MeshSkinBinding, rig: SkeletonResource, joint: JointID?)? {
        guard let id = objectID, let data = editor.snapshot.objects[id]?.kind.meshData else { return nil }
        if let group {
            guard let found = data.vertexGroups.first(where: { $0.id == group }), let mesh = editor.snapshot.meshes[data.meshID] else { return nil }
            let paint = AreaPaint(found.weights, on: mesh, world: editor.currentPacket?.worldMatrices[id] ?? editor.snapshot.worldMatrix(objectID: id))
            return (paint.binding, paint.skeleton, paint.bone)
        }
        guard let binding = data.skinBinding, let rig = editor.snapshot.skeletons[binding.skeletonID] else { return nil }
        return (binding, rig, joint)
    }

    /// The command that keeps `binding` as the new weights, of a group or of the bones.
    private func storing(_ binding: MeshSkinBinding, on id: ObjectID, group: VertexGroupID?, editor: DocumentEditorState) -> DocumentCommand? {
        guard let group else { return .bindMeshToSkeleton(objectID: id, binding: binding) }
        guard var groups = editor.snapshot.objects[id]?.kind.meshData?.vertexGroups, let place = groups.firstIndex(where: { $0.id == group }) else { return nil }
        groups[place].weights = AreaPaint.weights(from: binding)
        return .setVertexGroups(objectID: id, groups: groups)
    }

    func stop() {
        group = nil
        building?.task.cancel()
        building = nil
        skin = nil
        ready = nil
        objectID = nil
        cursor = nil
        isPainting = false
        last = nil
        line = nil
    }

    private func index(_ editor: DocumentEditorState) -> Int? {
        if group != nil { return AreaPaint.joint }
        guard let binding = objectID.flatMap({ editor.snapshot.objects[$0]?.kind.meshData?.skinBinding }) else { return nil }
        return editor.snapshot.skeletons[binding.skeletonID]?.joints.firstIndex { $0.id == joint }
    }

    /// Follows undo, the playhead and every other change to the document.
    private func prepare(editor: DocumentEditorState) {
        guard let id = objectID, !isPainting, !editor.isPlaying, !editor.history.hasActivePreview else { return }
        let key = Key(object: id, revision: editor.committedSnapshot.revision, frame: editor.currentFrame)
        guard ready != key, building?.key != key else { return }
        building?.task.cancel()
        building = nil
        guard let data = editor.snapshot.objects[id]?.kind.meshData, let mesh = editor.snapshot.meshes[data.meshID],
              let (binding, rig, _) = subject(editor), let packet = editor.currentPacket else { skin = nil; ready = nil; return }
        let world = packet.worldMatrices[id] ?? editor.snapshot.worldMatrix(objectID: id)
        let rest = editor.snapshot.matrix(of: id, asSeenBy: rig, objects: packet.worldMatrices)
        // The skin bends with its own bones, also while a group is painted on it.
        let body = data.skinBinding.flatMap { editor.snapshot.skeletons[$0.skeletonID] }
        let figure = packet.skeletons.first { $0.id == body?.id }, pose = packet.evaluatedPose ?? EvaluatedPose(), joint = index(editor) ?? 0
        // Modifiers move the visible surface away from the cage, so the colors have to come forward a little more.
        let lift: Float = data.modifiers.contains(where: \.enabled) ? 0.02 : 0.002
        let task = Task { [weak self, weak editor] in
            do {
                let made = try await Task.detached(priority: .userInitiated) {
                    let bent = SkinningEvaluator.deformMesh(baseMesh: mesh, meshWorldMatrix: world, shapeKeys: data.shownShapeKeys(), skinBinding: data.skinBinding,
                                                            evaluatedSkeleton: figure, pose: pose, skeleton: body)
                    let stroke = try WeightStroke(binding: binding, mesh: mesh, world: world, skeleton: rig,
                                                  posed: bent.vertices.map { SIMD3(pgVec3d: $0.position) }, rest: rest)
                    let places = stroke.nodePositions
                    let surface = WeightSurfaceOverlay(positions: places, triangles: stroke.nodeTriangles, lift: lift, isMirrored: world.determinant < 0) {
                        WeightSurfaceOverlay.color(weight: stroke.weight(node: $0, joint: joint))
                    }
                    return Skin(stroke: stroke, surface: surface, size: simd_length(BoundingBox3d(points: places).extents))
                }.value
                guard let self, let editor, self.building?.key == key else { return }
                self.building = nil
                self.skin = made
                self.ready = key
                if self.sized != id {
                    self.sized = id
                    self.reach = max(made.size * 0.3, 1e-4)
                    self.radius = max(made.size * 0.05, 1e-5)
                }
                self.recolor(editor: editor)
            } catch {
                guard let self, let editor, self.building?.key == key else { return }
                self.building = nil
                self.skin = nil
                self.ready = key
                if !(error is CancellationError) { editor.reportTransientError(error.localizedDescription) }
            }
        }
        building = (key, task)
    }

    func surface(in editor: DocumentEditorState) -> WeightSurfaceOverlay? {
        guard editor.rig.owns(editor), editor.rig.isPainting else { return nil }
        prepare(editor: editor)
        return editor.isPlaying ? nil : skin?.surface
    }

    func recolor(editor: DocumentEditorState) {
        if let skin, let joint = index(editor) {
            skin.surface.recolor(0..<skin.stroke.nodeCount) { WeightSurfaceOverlay.color(weight: skin.stroke.weight(node: $0, joint: joint)) }
        }
        editor.onRequestViewportRedraw?()
    }

    func isLocked(_ editor: DocumentEditorState) -> Bool {
        guard let joint, let rig = editor.rig.rig(editor) else { return false }
        return rig.rigAuthoring?.lockedJoints.contains(joint) ?? false
    }

    func setLocked(_ locked: Bool, editor: DocumentEditorState) {
        guard let joint, var rig = editor.rig.rig(editor) else { return }
        var settings = rig.rigAuthoring ?? RigAuthoring()
        settings.lockedJoints.removeAll { $0 == joint }
        if locked { settings.lockedJoints.append(joint) }
        rig.rigAuthoring = settings
        _ = editor.commit(.batch(commands: [.updateSkeleton(skeleton: rig)], label: locked ? "Lock Weights" : "Unlock Weights"))
    }

    // MARK: - Strokes

    func hover(_ hit: ObjectPickHit?, editor: DocumentEditorState) {
        cursor = hit.map { BrushCursorOverlayState(worldPosition: $0.worldPoint, worldNormal: $0.worldNormal, radiusMeters: radius) }
        editor.onRequestViewportRedraw?()
    }

    func press(_ hit: ObjectPickHit?, editor: DocumentEditorState) {
        guard let hit else { return }
        guard ready != nil, building == nil, let skin, let joint = index(editor) else {
            editor.statusBannerMessage = "Getting the weights ready. Try again in a moment."
            return
        }
        guard !skin.stroke.isLocked(joint) else {
            editor.reportTransientError("The weights of this bone are locked. Unlock them to paint.")
            return
        }
        if isMirrored, !skin.stroke.hasOpposite(joint) {
            editor.reportTransientError("This bone has no partner on the other side. Turn Mirror off, or name the sides like “Hand.L” and “Hand.R”.")
            return
        }
        editor.statusBannerMessage = nil
        isPainting = true
        if brush == .gradient { line = (hit.worldPoint, hit.worldPoint) } else { dab(hit.worldPoint, joint, skin) }
        last = hit.worldPoint
        hover(hit, editor: editor)
    }

    private func dab(_ point: SIMD3<Double>, _ joint: Int, _ skin: Skin) {
        guard let mode = brush.mode else { return }
        let changed = skin.stroke.dab(at: point, joint: joint, brush: .init(radius: radius, strength: strength, mode: mode, mirrored: isMirrored))
        skin.surface.recolor(changed) { WeightSurfaceOverlay.color(weight: skin.stroke.weight(node: $0, joint: joint)) }
    }

    func move(_ hit: ObjectPickHit?, editor: DocumentEditorState) {
        guard isPainting, let hit, let skin, let joint = index(editor) else { return }
        if line != nil { line?.end = hit.worldPoint } else if let from = last {
            // Fill the way since the last event, so that a quick drag leaves no gaps.
            let steps = min(32, Int(simd_distance(from, hit.worldPoint) / max(radius * 0.35, 1e-9)))
            guard steps > 0 else { hover(hit, editor: editor); return }
            for i in 1...steps { dab(from + (hit.worldPoint - from) * (Double(i) / Double(steps)), joint, skin) }
        }
        last = hit.worldPoint
        hover(hit, editor: editor)
    }

    func release(editor: DocumentEditorState) {
        guard isPainting else { return }
        isPainting = false
        last = nil
        if let line {
            self.line = nil
            guard simd_distance(line.start, line.end) > 1e-9, let joint = subject(editor)?.joint else {
                editor.statusBannerMessage = "Drag from full weight to no weight."
                return
            }
            apply(.gradient(bone: joint, start: line.start, end: line.end, radial: isRadial), editor: editor)
            return
        }
        guard let skin, let objectID, skin.stroke.hasChanges, let command = storing(skin.stroke.finished(), on: objectID, group: group, editor: editor) else { return }
        if editor.commit(.batch(commands: [command], label: group == nil ? "Paint Weights" : "Paint Group")) {
            // The stroke already holds these weights, so the next one can start at once.
            ready = Key(object: objectID, revision: editor.committedSnapshot.revision, frame: editor.currentFrame)
        } else { ready = nil }
    }

    func cancelStroke(editor: DocumentEditorState) {
        guard isPainting else { return }
        isPainting = false
        last = nil
        if line != nil { line = nil } else { skin = nil; ready = nil }
    }

    /// Runs one of the weight tools on the whole mesh, away from the main thread.
    func apply(_ tool: WeightTool, editor: DocumentEditorState) {
        guard let id = objectID, let data = editor.snapshot.objects[id]?.kind.meshData, let mesh = editor.snapshot.meshes[data.meshID],
              let (binding, rig, _) = subject(editor) else { return }
        let world = editor.currentPacket?.worldMatrices[id] ?? editor.snapshot.worldMatrix(objectID: id)
        // The artist may choose another group, or leave the tool, before the result is there.
        let group = group
        editor.rig.calculate(tool.title, editor: editor) { work, _ in
            try binding.applying(tool, mesh: mesh, world: world, skeleton: rig, work: work)
        } wanted: {
            group == nil || editor.snapshot.objects[id]?.kind.meshData?.vertexGroups.contains { $0.id == group } == true
        } then: { [weak self] result in
            guard let self else { return }
            guard result.changedVertices > 0 else {
                let skipped = result.skippedVertexIDs
                editor.rig.unsolved = skipped.isEmpty ? nil : .init(object: id, vertices: skipped, bound: false)
                editor.statusBannerMessage = "\(tool.title) changed nothing." + (skipped.isEmpty ? "" : " \(skipped.count.formatted()) points could not change: \(RigTool.list(skipped)).")
                return
            }
            guard let command = self.storing(result.binding, on: id, group: group, editor: editor), editor.commit(.batch(commands: [command], label: tool.title)) else { return }
            var text = "\(tool.title): \(result.changedVertices.formatted()) points changed."
            let skipped = result.skippedVertexIDs
            editor.rig.unsolved = skipped.isEmpty ? nil : .init(object: id, vertices: skipped, bound: false)
            if !skipped.isEmpty { text += " \(skipped.count.formatted()) stayed as they were: \(RigTool.list(skipped))." }
            if !result.unpairedBones.isEmpty { text += " No partner for \(result.unpairedBones.prefix(3).joined(separator: ", "))." }
            editor.statusBannerMessage = text
        }
    }

    func addGuide(to overlay: inout SketchOverlayState) {
        guard let line else { return }
        overlay.lines.append(.init([line.start, line.end], color: SIMD4(1, 1, 1, 1)))
        overlay.points.append(.init([line.start], color: WeightSurfaceOverlay.color(weight: 1), size: 11))
        overlay.points.append(.init([line.end], color: WeightSurfaceOverlay.color(weight: 0), size: 11))
    }
}
