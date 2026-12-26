import AppKit
import PolyCore
import PolyEvaluation
import PolyMetal
import simd

/// Work on a character in the canvas: pose its bones, paint its weights or place a human rig.
/// The rules live in PolyCore and PolyEvaluation. This type connects them to the pointer and the document.
@MainActor @Observable
final class RigTool {
    enum Stage: Equatable { case pose, weights, area, human }

    /// A calculation away from the main thread. The artist can stop it.
    struct Job { let title: String; var share = 0.0; let work: WeightWork; let id: UUID }

    /// `bound` tells points a solve could not reach from points a weight tool left alone.
    struct Unsolved { let object: ObjectID; let vertices: [UInt64]; let bound: Bool }
    static func list(_ ids: [UInt64]) -> String { ids.prefix(6).map(String.init).joined(separator: ", ") + (ids.count > 6 ? " and more" : "") }

    private(set) var stage: Stage?
    private(set) var skeletonID: SkeletonID?
    private(set) var bones = Set<JointID>()
    private(set) var activeBone: JointID?
    private(set) var job: Job?
    /// Vertices the last calculation could not solve, for a button that selects them.
    var unsolved: Unsolved?
    /// A pose from the Library that waits for a yes to a key. See PoseKeyOffer.swift.
    var keyOffer: PoseKeyOffer?
    /// Above zero, Move turns this many bones above the dragged one.
    var chain = 0
    /// Where the blend and in-between sliders stand while they are held.
    private(set) var live: Double?
    /// Which slider moves, because several share a panel.
    private(set) var liveLabel: String?
    /// What the bones held when Relax or Push began.
    @ObservationIgnored var shapeStart = [TrackTarget: KeyframeValue]()

    let weights = WeightPainter()
    let human = HumanRigPlacer()
    let trails = MotionTrailTool()

    @ObservationIgnored private var pose: PoseDrag?
    @ObservationIgnored private var liveStart: [JointID: Transform]?
    /// World matrices when the drag or slider began. The preview moves the ones on screen.
    @ObservationIgnored private var startWorlds: [ObjectID: simd_double4x4]?
    @ObservationIgnored private var refused: String?
    @ObservationIgnored private var preparing: Task<Void, Never>?
    /// Where the pose bar is on the canvas. See PoseRoom.swift.
    @ObservationIgnored var barFrame = CGRect.zero
    @ObservationIgnored var wantsHeadRoom = false
    @ObservationIgnored var knownHead: (rig: SkeletonID, revision: UInt64, bones: Set<JointID>?)?
    @ObservationIgnored var roomMove: Task<Void, Never>?

    /// One clipboard for every open document, so that a pose moves between characters with the same bone names.
    /// It is observed, so that Paste turns on in every window.
    @MainActor @Observable final class Clipboard {
        struct Copy { let pose: RigPose; let names: [JointID: String] }
        fileprivate(set) var copy: Copy?
    }
    static let clipboard = Clipboard()
    var canPaste: Bool { Self.clipboard.copy != nil }

    static let commands = shapingCommands.union(["rig.pose", "rig.paintWeights", "rig.human", "rig.copyPose", "rig.pastePose",
                                        "rig.pasteMirroredPose", "rig.resetPose", "animate.motionTrails"])

    func run(_ command: String, editor: DocumentEditorState) {
        switch command {
        case "rig.pose": stage == .pose ? stop(editor: editor) : startPosing(nil, editor: editor)
        case "rig.paintWeights": stage == .weights ? stop(editor: editor) : startWeights(editor: editor)
        case "rig.human": stage == .human ? stop(editor: editor) : startHuman(editor: editor)
        case "rig.copyPose": copyPose(editor: editor)
        case "rig.pastePose": pastePose(mirrored: false, editor: editor)
        case "rig.pasteMirroredPose": pastePose(mirrored: true, editor: editor)
        case "rig.resetPose": resetPose(editor: editor)
        case "animate.motionTrails": trails.isOn.toggle(); editor.onRequestViewportRedraw?()
        default: runShaping(command, editor: editor)
        }
    }

    // MARK: - Starting and stopping

    /// True while the pointer works on the rig and not on objects.
    func owns(_ editor: DocumentEditorState) -> Bool {
        guard let stage, editor.selection.mode == .object, editor.workspace != .render else { return false }
        // Undo may take away what the tool works on. It lets go then, and goes on when redo brings it back.
        switch stage {
        case .pose: return rig(editor) != nil
        case .weights: return weights.objectID.flatMap { editor.snapshot.objects[$0]?.kind.meshData?.skinBinding }?.skeletonID == skeletonID && rig(editor) != nil
        case .area:
            let groups = weights.objectID.flatMap { editor.snapshot.objects[$0]?.kind.meshData?.vertexGroups }
            return groups?.contains { $0.id == weights.group } ?? false
        case .human: return human.objectID.map { editor.snapshot.objects[$0] != nil } ?? false
        }
    }
    /// Posing, painting weights or placing bones.
    func isWorking(_ editor: DocumentEditorState) -> Bool { stage != nil && owns(editor) }

    /// True for bones and for vertex groups. Both use the same brush.
    var isPainting: Bool { stage == .weights || stage == .area }

    func isPosing(_ editor: DocumentEditorState) -> Bool { stage == .pose && owns(editor) }

    func rig(_ editor: DocumentEditorState) -> SkeletonResource? { skeletonID.flatMap { editor.snapshot.skeletons[$0] } }

    /// The armature of the selected mesh, or the only one there is.
    func likelySkeleton(_ editor: DocumentEditorState) -> SkeletonID? {
        if let id = editor.activeObject?.kind.meshData?.skinBinding?.skeletonID, editor.snapshot.skeletons[id] != nil { return id }
        if let skeletonID, editor.snapshot.skeletons[skeletonID] != nil { return skeletonID }
        return editor.snapshot.skeletons.values.sorted { $0.name < $1.name }.first?.id
    }

    private func enter(_ next: Stage, editor: DocumentEditorState) -> Bool {
        guard !editor.hasActivePreview else {
            editor.reportTransientError("Apply or cancel the active preview first.")
            return false
        }
        stop(editor: editor)
        if editor.selection.mode != .object { editor.setInteractionMode(.object) }
        guard editor.selection.mode == .object else { return false }
        editor.groomTool.activeHost = nil
        editor.setTexturePaintMode(false)
        if editor.quadDraw.isActive { editor.quadDraw.stop(editor: editor) }
        if editor.workspace == .render { editor.setWorkspace(.animate) }
        editor.statusBannerMessage = nil
        stage = next
        return true
    }

    func startPosing(_ id: SkeletonID?, bones chosen: Set<JointID> = [], editor: DocumentEditorState) {
        guard let id = id ?? likelySkeleton(editor), let rig = editor.snapshot.skeletons[id] else {
            editor.reportTransientError("Add an armature first. A human rig is ready to place inside a mesh.")
            return
        }
        guard !rig.joints.isEmpty else { editor.reportTransientError("“\(rig.name)” has no bones yet."); return }
        guard enter(.pose, editor: editor) else { return }
        if skeletonID != id { bones = []; activeBone = nil }
        skeletonID = id
        select(chosen.isEmpty ? bones : chosen, rig: rig)
        prepare(editor)
        if editor.activeGizmoTool == .select { editor.setActiveGizmoTool(.rotate) }
        redraw(editor)
        // A new bar reports its place once it is laid out. One that stays from another figure does not.
        wantsHeadRoom = true
        makeRoomForHead(editor)
    }

    func startWeights(bone: JointID? = nil, editor: DocumentEditorState) {
        guard let object = editor.activeObject, let binding = object.kind.meshData?.skinBinding,
              let rig = editor.snapshot.skeletons[binding.skeletonID], !rig.joints.isEmpty else {
            editor.reportTransientError("Select a mesh that follows an armature. Bind it first.")
            return
        }
        guard !editor.snapshot.effectiveLocked(objectID: object.id) else {
            editor.reportTransientError("Unlock “\(object.name)” before painting its weights.")
            return
        }
        let wanted = bone ?? (skeletonID == rig.id ? activeBone : nil)
        guard enter(.weights, editor: editor) else { return }
        skeletonID = rig.id
        weights.start(object.id, joint: wanted ?? rig.joints[0].id, editor: editor)
        select([weights.joint ?? rig.joints[0].id], rig: rig)
        redraw(editor)
    }

    /// Paints a vertex group of the active object.
    func startArea(_ group: VertexGroupID, editor: DocumentEditorState) {
        guard let object = editor.activeObject, object.kind.meshData?.vertexGroups.contains(where: { $0.id == group }) == true else {
            editor.reportTransientError("Select the mesh that has this group first.")
            return
        }
        guard !editor.snapshot.effectiveLocked(objectID: object.id) else {
            editor.reportTransientError("Unlock “\(object.name)” before painting on it.")
            return
        }
        guard enter(.area, editor: editor) else { return }
        weights.start(object.id, group: group, editor: editor)
        redraw(editor)
    }

    func startHuman(editor: DocumentEditorState) {
        guard let object = editor.activeObject, let data = object.kind.meshData, editor.snapshot.meshes[data.meshID] != nil else {
            editor.reportTransientError("Select the mesh of a standing body first.")
            return
        }
        guard data.skinBinding == nil else {
            editor.reportTransientError("“\(object.name)” already follows an armature. Unbind it before adding a human rig.")
            return
        }
        guard !editor.snapshot.effectiveLocked(objectID: object.id) else {
            editor.reportTransientError("Unlock “\(object.name)” before adding a rig.")
            return
        }
        guard enter(.human, editor: editor) else { return }
        human.start(object.id, editor: editor)
        redraw(editor)
    }

    func stop(editor: DocumentEditorState) {
        guard stage != nil else { return }
        if pose != nil { editor.cancelGizmoPreview() }
        if live != nil { cancelLive(editor: editor) }
        weights.stop()
        human.stop()
        stage = nil
        redraw(editor)
    }

    func close() {
        job?.work.cancel()
        job = nil
        preparing?.cancel()
        roomMove?.cancel()
        weights.stop()
        human.stop()
        trails.stop()
    }

    private func redraw(_ editor: DocumentEditorState) { editor.onRequestViewportRedraw?() }

    // MARK: - Calculations

    /// Runs one calculation away from the main thread. Its result is dropped when the document changed meanwhile,
    /// without a word when it is not `wanted` any more.
    func calculate<Result: Sendable>(_ title: String, editor: DocumentEditorState,
                                     _ body: @escaping @Sendable (WeightWork, @escaping @Sendable (Double) -> Void) throws -> Result,
                                     wanted: @escaping @MainActor () -> Bool = { true },
                                     then finish: @escaping @MainActor (Result) -> Void) {
        guard job == nil else { editor.reportTransientError("“\(job?.title ?? "")” is still running."); return }
        guard !editor.hasActivePreview else { editor.reportTransientError("Apply or cancel the active preview first."); return }
        let work = WeightWork(), id = UUID(), revision = editor.committedSnapshot.revision
        job = Job(title: title, work: work, id: id)
        let report: @Sendable (Double) -> Void = { share in
            Task { @MainActor [weak self] in if self?.job?.id == id { self?.job?.share = share } }
        }
        Task { [weak self, weak editor] in
            do {
                let result = try await Task.detached(priority: .userInitiated) { try body(work, report) }.value
                guard let self, let editor, self.job?.id == id else { return }
                self.job = nil
                guard editor.committedSnapshot.revision == revision, !editor.hasActivePreview else {
                    if wanted() { editor.reportTransientError("The scene changed, so “\(title)” was dropped. Run it again.") }
                    return
                }
                finish(result)
            } catch {
                guard let self, let editor, self.job?.id == id else { return }
                self.job = nil
                if !(error is CancellationError) { editor.reportTransientError(error.localizedDescription) }
            }
        }
    }

    func cancelJob() {
        job?.work.cancel()
        job = nil
    }

    /// Weights that follow the shape of the mesh. The older method by distance stays available beside it.
    func bindByShape(_ objectID: ObjectID, to skeletonID: SkeletonID, dualQuaternion: Bool, editor: DocumentEditorState) {
        guard let object = editor.snapshot.objects[objectID], let data = object.kind.meshData, let mesh = editor.snapshot.meshes[data.meshID],
              let rig = editor.snapshot.skeletons[skeletonID] else {
            editor.reportTransientError("Select a mesh and choose a skeleton to bind.")
            return
        }
        let world = editor.snapshot.matrix(of: objectID, asSeenBy: rig, objects: editor.currentPacket?.worldMatrices ?? [:])
        unsolved = nil
        calculate("Weights by Shape", editor: editor) { work, report in
            try HeatWeights.solve(mesh: mesh, meshWorldMatrix: world, skeleton: rig, useDualQuaternion: dualQuaternion, work: work, progress: report)
        } then: { [weak self] result in
            guard editor.commit(.batch(commands: [.bindMeshToSkeleton(objectID: objectID, binding: result.binding)], label: "Bind Weights by Shape")) else { return }
            self?.explain(result, object: objectID, editor: editor)
        }
    }

    func explain(_ result: ShapeWeights, object: ObjectID, editor: DocumentEditorState) {
        let name = editor.snapshot.objects[object]?.name ?? "The mesh", failed = result.unsolvedVertexIDs
        unsolved = failed.isEmpty ? nil : Unsolved(object: object, vertices: failed, bound: true)
        if !failed.isEmpty {
            editor.statusBannerMessage = "\(failed.count.formatted()) \(failed.count == 1 ? "point" : "points") could not be solved: \(Self.list(failed)). They follow the nearest bone."
        } else if result.hiddenParts > 0 {
            editor.statusBannerMessage = "“\(name)” follows its bones. \(result.hiddenParts) \(result.hiddenParts == 1 ? "part has" : "parts have") no bone inside and \(result.hiddenParts == 1 ? "uses" : "use") the nearest one."
        } else {
            editor.statusBannerMessage = "“\(name)” follows its bones."
        }
    }

    func selectUnsolved(editor: DocumentEditorState) {
        guard let unsolved, editor.snapshot.objects[unsolved.object] != nil else { return }
        stop(editor: editor)
        editor.updateSelection { $0.mode = .object; $0.selectSingleObject(unsolved.object) }
        editor.setInteractionMode(.edit)
        let document = editor.committedSnapshot
        editor.updateSelection { $0.selectVertices(unsolved.vertices, of: unsolved.object, in: document) }
        self.unsolved = nil
    }

    // MARK: - Choosing bones

    /// Gets the meshes of the armature ready while the artist aims, so that the first step of a drag does not wait.
    private func prepare(_ editor: DocumentEditorState) {
        guard let skeletonID else { return }
        let document = editor.committedSnapshot
        preparing?.cancel()
        preparing = Task.detached(priority: .userInitiated) { SceneEvaluator.prepareBending(document, skeletonID: skeletonID) }
    }

    private func select(_ ids: Set<JointID>, rig: SkeletonResource) {
        bones = ids.intersection(rig.joints.map(\.id))
        if activeBone.map(bones.contains) != true { activeBone = rig.joints.first { bones.contains($0.id) }?.id }
    }

    func choose(_ id: JointID, toggle: Bool, editor: DocumentEditorState) {
        guard let rig = rig(editor), rig.joints.contains(where: { $0.id == id }) else { return }
        if toggle, bones.contains(id) {
            bones.remove(id)
            if activeBone == id { activeBone = rig.joints.first { bones.contains($0.id) }?.id }
        } else {
            bones = toggle ? bones.union([id]) : [id]
            activeBone = id
        }
        if stage == .pose { prepare(editor) }
        if stage == .weights { weights.joint = activeBone ?? id; weights.recolor(editor: editor) }
        editor.statusBannerMessage = nil
        redraw(editor)
    }

    func selectAll(editor: DocumentEditorState) {
        guard let rig = rig(editor) else { return }
        select(Set(rig.joints.map(\.id)).subtracting(rig.hiddenBones), rig: rig)
        redraw(editor)
    }

    func clearBones(editor: DocumentEditorState) {
        bones = []
        activeBone = nil
        redraw(editor)
    }

    private func picker(_ lens: QuadDrawTool.Lens?, _ editor: DocumentEditorState) -> BonePicker? {
        guard let lens, let found = editor.currentPacket?.skeletons.first(where: { $0.id == skeletonID }) else { return nil }
        let hidden = rig(editor)?.hiddenBones ?? []
        return BonePicker(bones: found.bones.filter { !hidden.contains($0.jointID) }, viewProjection: lens.viewProjection, viewport: lens.size)
    }

    /// True when a bone was under the pointer.
    func pickBone(_ point: NSPoint, toggle: Bool, view: QuadDrawTool.Lens?, editor: DocumentEditorState) -> Bool {
        guard let id = picker(view, editor)?.bone(at: SIMD2(Double(point.x), Double(point.y))) else { return false }
        choose(id, toggle: toggle, editor: editor)
        return true
    }

    func bones(in region: ScreenRegion, view: QuadDrawTool.Lens?, editor: DocumentEditorState) -> Set<JointID> {
        picker(view, editor)?.bones(in: region) ?? []
    }

    func combine(_ found: Set<JointID>, _ way: SelectionCombine, editor: DocumentEditorState) {
        guard let rig = rig(editor) else { return }
        select(way == .replace ? found : way == .add ? bones.union(found) : bones.subtracting(found), rig: rig)
        redraw(editor)
    }

    // MARK: - Posing with the gizmo

    var isDragging: Bool { pose != nil }
    /// True while a drag or a slider changes the pose many times a second.
    var isChangingPose: Bool { pose != nil || live != nil }

    func pivot(in editor: DocumentEditorState) -> SIMD3<Double>? {
        guard isPosing(editor), let found = editor.currentPacket?.skeletons.first(where: { $0.id == skeletonID }) else { return nil }
        let heads = bones.compactMap { found.jointWorldMatrices[$0]?.transformPoint(.zero) }
        return heads.isEmpty ? nil : heads.reduce(.zero, +) / Double(heads.count)
    }

    func basis(in editor: DocumentEditorState) -> simd_double3x3 {
        if [.view, .cursor, .custom].contains(editor.transformSpace), editor.activeGizmoTool != .scale { return editor.axes(editor.transformSpace) }
        guard editor.transformSpace != .world || editor.activeGizmoTool == .scale, let activeBone,
              let m = editor.currentPacket?.skeletons.first(where: { $0.id == skeletonID })?.jointWorldMatrices[activeBone]?.upperLeft3x3
        else { return matrix_identity_double3x3 }
        return simd_double3x3(columns: (m.columns.0.normalized() ?? [1, 0, 0], m.columns.1.normalized() ?? [0, 1, 0], m.columns.2.normalized() ?? [0, 0, 1]))
    }

    func evaluated(_ editor: DocumentEditorState) -> EvaluatedPose { editor.currentPacket?.evaluatedPose ?? EvaluatedPose() }

    /// The pose on screen, clip values included.
    func current(_ editor: DocumentEditorState) -> [JointID: Transform] {
        rig(editor).map { PoseDrag.locals(of: $0, pose: evaluated(editor)) } ?? [:]
    }

    /// Where the IK goals are, before the change in hand.
    private func goals(_ editor: DocumentEditorState) -> [UUID: SIMD3<Double>] {
        skeletonID.map { editor.committedSnapshot.goalPositions(of: $0, objects: startWorlds ?? editor.currentPacket?.worldMatrices ?? [:]) } ?? [:]
    }

    func beginDrag(_ session: GizmoDragSession, in editor: DocumentEditorState) -> Bool {
        guard let rig = rig(editor), !bones.isEmpty else { return false }
        do {
            let drag = try PoseDrag(skeleton: rig, bones: bones, pose: evaluated(editor), objects: editor.currentPacket?.worldMatrices ?? [:],
                                    curves: editor.snapshot.rigCurves, chain: session.tool == .translate ? chain : 0)
            let probe: PoseDrag.Motion = switch session.tool { case .translate: .move(.zero); case .scale: .scale(.one); default: .rotate(.identity) }
            if let reason = drag.refusal(for: probe) { editor.reportTransientError(reason); return false }
            // Find out now, not at the end of the drag, that a key cannot be stored here.
            _ = try keyPlace(editor)
            guard editor.personMayEdit(), case .success = editor.history.beginPreview(label: "Pose Bones") else { return false }
            pose = drag
            startWorlds = editor.currentPacket?.worldMatrices
            refused = nil
            editor.statusBannerMessage = nil
            return true
        } catch {
            editor.reportTransientError(error.localizedDescription)
            return false
        }
    }

    func drag(_ delta: GizmoDragDelta, session: GizmoDragSession, in editor: DocumentEditorState) {
        guard let pose else { return }
        let motion: PoseDrag.Motion, still: Bool
        switch session.tool {
        case .translate: motion = .move(delta.translationDelta); still = simd_length(delta.translationDelta) < 1e-12
        case .rotate:
            motion = .rotate(Quatd(axis: delta.rotationAxis, angleRadians: delta.rotationAngleRadians))
            still = abs(delta.rotationAngleRadians) < 1e-12
        case .scale: motion = .scale(delta.scaleFactor); still = simd_distance(delta.scaleFactor, .one) < 1e-12
        case .select: return
        }
        refused = nil
        if still { backToStart("Pose Bones", editor) } else {
            do { try show(pose.change(motion), start: pose.start, label: "Pose Bones", editor) } catch { refused = error.localizedDescription }
        }
        editor.statusBannerMessage = refused
        editor.reevaluateScene()
    }

    func endDrag(in editor: DocumentEditorState) -> Bool {
        pose = nil
        startWorlds = nil
        return finishPreview(editor)
    }

    func cancelDrag() { pose = nil; startWorlds = nil; shown = nil; settling?.cancel() }

    /// The pose on the canvas while bones move. Hair settles in it once the bones are let go.
    @ObservationIgnored private var shown: DocumentCommand?

    private func show(_ change: PoseChange, start: [JointID: Transform], label: String, _ editor: DocumentEditorState) throws {
        guard let skeletonID else { return }
        try show(command(change, start: start, label: label, id: skeletonID, editor), editor)
    }

    /// Every live change goes through here, so that hair and cloth settle at its end.
    func show(_ next: DocumentCommand, _ editor: DocumentEditorState) throws {
        if case .failure(let error) = editor.history.updatePreview(command: next) { throw error }
        shown = next
        settleInPause(next, editor)
    }

    /// Holding still for a moment already shows how hair and cloth hang in the new pose. Any further movement drops the work.
    private func settleInPause(_ next: DocumentCommand, _ editor: DocumentEditorState) {
        settling?.cancel()
        let scene = editor.committedSnapshot
        guard scene.objects.values.contains(where: { ($0.hair?.moving ?? $0.ruffle?.moving) != nil }) else { return }
        settling = Task { [weak self, weak editor] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let settled = await Task.detached(priority: .userInitiated) { HairMotion.settling(next, in: scene) }.value
            guard !Task.isCancelled, let self, let editor, self.shown != nil else { return }
            _ = editor.history.updatePreview(command: settled)
            editor.reevaluateScene()
        }
    }
    @ObservationIgnored private var settling: Task<Void, Never>?

    /// Coming back to where the drag began must leave nothing behind, not the step before.
    func backToStart(_ label: String, _ editor: DocumentEditorState) {
        shown = nil
        settling?.cancel()
        editor.history.cancelPreview()
        _ = editor.history.beginPreview(label: label)
    }

    private func finishPreview(_ editor: DocumentEditorState) -> Bool {
        let before = editor.history.currentSelection
        settling?.cancel()
        if let shown { _ = editor.history.updatePreview(command: HairMotion.settling(shown, in: editor.committedSnapshot)) }
        shown = nil
        let result = editor.history.commitPreview(policy: .warn)
        switch result {
        case .committed, .requiresConfirmation:
            let done = editor.handleHistoryCommitResult(result, retryCommand: nil)
            // Also the 3D cursor and everything else a plain selection command leaves out.
            if done, editor.selection != before { editor.updateSelection { $0 = before } }
            return done
        default:
            // A click without a drag changes nothing.
            editor.history.cancelPreview()
            editor.reevaluateScene()
            return false
        }
    }

    // MARK: - Keys

    /// Where Auto Key stores this pose: the current clip, the strip being tweaked, or a new clip.
    func keyPlace(_ editor: DocumentEditorState, always: Bool = false) throws -> (target: PoseKeyTarget, create: DocumentCommand?)? {
        guard always || editor.autoKeyEnabled else { return nil }
        guard let clip = editor.activeClip else {
            let clip = editor.committedSnapshot.newClip()
            return (.init(clipID: clip.id, tick: clip.tick(atFrame: editor.currentFrame)), .createClip(clip: clip))
        }
        let tick = clip.tick(atFrame: editor.currentFrame)
        guard clip.action?.tweakStripID != nil else { return (.init(clipID: clip.id, tick: tick), nil) }
        guard let strip = clip.actionSamples(at: tick).first else {
            throw PolyCoreError.invalidOperation("Move the playhead inside the strip before editing its source.")
        }
        guard strip.slot == nil else {
            throw PolyCoreError.invalidOperation("This strip drives one object. Choose a strip without a target to key bones.")
        }
        return (.init(clipID: strip.clipID, tick: strip.tick), nil)
    }

    private func command(_ change: PoseChange, start: [JointID: Transform], label: String, id: SkeletonID,
                         keyed: Bool = false, _ editor: DocumentEditorState) throws -> DocumentCommand {
        var place = try keyPlace(editor, always: keyed)
        // Auto Key follows the picked set. A pose that is keyed on request gets all its keys.
        let scene = editor.committedSnapshot, choice = keyed ? .standard : editor.keyChoice
        let ends = scene.skeletons[id]?.ikConstraints.filter { change.goals[$0.id] != nil }.map(\.endEffectorJointID) ?? []
        let moved = KeySelection(rig: id, bones: Set(change.bones.keys).union(ends))
        if let clipID = place?.target.clipID { place?.target.only = scene.recordedKeys(for: choice, selection: moved, clipID: clipID) }
        var posed = try scene.poseCommand(change, skeletonID: id, current: start,
                                          objects: startWorlds ?? editor.currentPacket?.worldMatrices ?? [:], keys: place?.target,
                                          activeClip: editor.activeClip?.id, label: label)
        if let target = place?.target { posed = scene.completing(posed, for: choice, selection: moved, clipID: target.clipID, tick: target.tick, pose: evaluated(editor)) }
        var commands = (place?.create).map { [$0] } ?? []
        commands.append(posed)
        if place != nil, !change.goals.isEmpty {
            // A key on a plain goal adds an object, and new objects take the selection. Give it back.
            let before = editor.history.currentSelection
            commands.append(.selectObjects(ids: before.selectedObjectIDs.filter { $0 != before.activeObjectID } + (before.activeObjectID.map { [$0] } ?? [])))
        }
        return commands.count == 1 ? posed : .batch(commands: commands, label: label)
    }

    /// Keys the selected bones as they stand, and the goal object of a selected IK end.
    func addKeys(editor: DocumentEditorState) {
        guard let rig = rig(editor), !bones.isEmpty else { editor.reportTransientError("Click a bone to key it."); return }
        guard !editor.hasActivePreview else { editor.reportTransientError("Apply or cancel the active preview first."); return }
        do {
            guard let place = try keyPlace(editor, always: true) else { return }
            let now = current(editor), pose = evaluated(editor)
            var commands = place.create.map { [$0] } ?? []
            func key(_ target: TrackTarget, _ value: KeyframeValue) {
                commands.append(.insertKeyframe(clipID: place.target.clipID, target: target,
                    keyframe: Keyframe(tick: place.target.tick, value: value, interpolation: .linear), replaceExisting: true))
            }
            for bone in rig.joints where bones.contains(bone.id) {
                guard let local = now[bone.id] else { continue }
                key(.jointRotation(rig.id, bone.id), .quat(local.rotation))
                if !rig.isConnected(bone.id) { key(.jointTranslation(rig.id, bone.id), .vec3(local.translation)) }
                if simd_distance(local.scale, bone.restLocalTransform.scale) > 1e-9 { key(.jointScale(rig.id, bone.id), .vec3(local.scale)) }
            }
            for goal in rig.ikConstraints where bones.contains(goal.endEffectorJointID) {
                for id in goal.objectIDs {
                    guard let object = editor.snapshot.objects[id] else { continue }
                    key(.objectTranslation(id), .vec3((pose.objectTransforms[id] ?? object.transform).translation))
                }
            }
            if editor.commit(.batch(commands: commands, label: "Key Pose")) {
                editor.statusBannerMessage = "Added keys for \(bones.count) \(bones.count == 1 ? "bone" : "bones") at frame \(editor.currentFrame)."
            }
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    // MARK: - Pose clipboard, library and in-betweens

    /// What a command on the selection covers: its bones and their hidden helpers. Nil is every bone, when none is selected.
    private func reach(_ rig: SkeletonResource) -> Set<JointID>? { bones.isEmpty ? nil : rig.withHiddenHelpers(bones) }

    func copyPose(editor: DocumentEditorState) {
        guard isPosing(editor), let rig = rig(editor) else { editor.reportTransientError("Start posing an armature first."); return }
        do {
            let pose = try rig.copiedPose(reach(rig), current: current(editor), goals: goals(editor))
            Self.clipboard.copy = .init(pose: pose, names: Dictionary(uniqueKeysWithValues: rig.joints.map { ($0.id, $0.name) }))
            editor.statusBannerMessage = "Copied the pose of \(pose.joints.count) \(pose.joints.count == 1 ? "bone" : "bones")."
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    func pastePose(mirrored: Bool, editor: DocumentEditorState) {
        guard isPosing(editor), let rig = rig(editor) else { editor.reportTransientError("Start posing an armature first."); return }
        guard let copied = Self.clipboard.copy else { editor.reportTransientError("Copy a pose first."); return }
        apply(mirrored ? "Paste Mirrored Pose" : "Paste Pose", editor: editor) {
            try rig.pasting(copied.pose, mirrored: mirrored, bones: self.reach(rig), names: copied.names)
        }
    }

    /// The selected bones, or every bone when none is selected.
    func resetPose(editor: DocumentEditorState) {
        guard isPosing(editor), let rig = rig(editor) else { editor.reportTransientError("Start posing an armature first."); return }
        apply(bones.isEmpty ? "Reset All Bones" : "Reset Bones", editor: editor) { rig.resetting(self.reach(rig)) }
    }

    func savePose(_ name: String, editor: DocumentEditorState) {
        guard var rig = rig(editor) else { return }
        do {
            var settings = rig.rigAuthoring ?? RigAuthoring()
            settings.poses.append(try rig.copiedPose(reach(rig), current: current(editor), goals: goals(editor), name: name))
            rig.rigAuthoring = settings
            try rig.validateRig()
            _ = editor.commit(.batch(commands: [.updateSkeleton(skeleton: rig)], label: "Save Pose"))
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    /// Puts any armature into a pose, whether or not it is being posed. The selected bones only, when some are.
    /// `keyed` stores it as keys at the playhead, also while Auto Key is off.
    func use(_ pose: RigPose, names: [JointID: String], on id: SkeletonID, keyed: Bool = false, editor: DocumentEditorState) throws -> Bool {
        let before = editor.history.currentSelection
        guard editor.commit(try applying(pose, names: names, on: id, keyed: keyed, editor: editor)) else { return false }
        if editor.selection != before { editor.updateSelection { $0 = before } }
        return true
    }

    /// Whether the pose could be stored as keys at the playhead.
    func canKey(_ pose: RigPose, names: [JointID: String], on id: SkeletonID, editor: DocumentEditorState) -> Bool {
        (try? applying(pose, names: names, on: id, keyed: true, editor: editor)) != nil
    }

    private func applying(_ pose: RigPose, names: [JointID: String], on id: SkeletonID, keyed: Bool, editor: DocumentEditorState) throws -> DocumentCommand {
        guard let rig = editor.snapshot.skeletons[id] else { throw PolyCoreError.invalidOperation("Choose a character with an armature.") }
        let chosen = isPosing(editor) && skeletonID == id ? reach(rig) : nil
        let change = try rig.pasting(pose, bones: chosen, names: names)
        let start = PoseDrag.locals(of: rig, pose: evaluated(editor))
        return try command(change, start: start, label: "Apply Pose “\(pose.name)”", id: id, keyed: keyed, editor)
    }

    private func apply(_ label: String, editor: DocumentEditorState, _ change: () throws -> PoseChange) {
        guard let skeletonID else { return }
        let before = editor.history.currentSelection
        do {
            if editor.commit(try command(change(), start: current(editor), label: label, id: skeletonID, editor)), editor.selection != before {
                editor.updateSelection { $0 = before }
            }
        }
        catch { editor.reportTransientError(error.localizedDescription) }
    }

    /// A slider that shows its effect while it is held. Letting go makes one undo step.
    func slide(_ amount: Double, label: String, editor: DocumentEditorState, _ body: ([JointID: Transform]) throws -> Void) {
        if live == nil {
            guard !editor.hasActivePreview else { editor.reportTransientError("Apply or cancel the active preview first."); return }
            liveStart = current(editor)
            startWorlds = editor.currentPacket?.worldMatrices
            guard editor.personMayEdit(), case .success = editor.history.beginPreview(label: label) else { return }
        }
        live = amount
        liveLabel = label
        do {
            try body(liveStart ?? [:])
            editor.statusBannerMessage = nil
        } catch {
            backToStart(label, editor)
            editor.statusBannerMessage = error.localizedDescription
        }
        editor.reevaluateScene()
    }

    func blend(_ amount: Double, toward poseID: UUID, editor: DocumentEditorState) {
        guard isPosing(editor), let rig = editor.committedSnapshot.skeletons[skeletonID ?? SkeletonID()] else { return }
        slide(amount, label: "Blend Pose", editor: editor) { start in
            guard amount > 0 else { backToStart("Blend Pose", editor); return }
            try show(rig.blending(toward: poseID, amount: amount, current: start, goals: goals(editor), bones: reach(rig)), start: start, label: "Blend Pose", editor)
        }
    }

    /// Everything that holds keys of the selected bones, or of all bones.
    func keyedTargets(_ rig: SkeletonResource) -> Set<TrackTarget> {
        let chosen = reach(rig) ?? Set(rig.joints.map(\.id))
        return Set(chosen.flatMap { [TrackTarget.jointRotation(rig.id, $0), .jointTranslation(rig.id, $0), .jointScale(rig.id, $0)] }
            + rig.ikConstraints.filter { chosen.contains($0.endEffectorJointID) }.flatMap { $0.objectIDs.map { .objectTranslation($0) } })
    }

    func inBetween(_ amount: Double, editor: DocumentEditorState) {
        guard isPosing(editor), let rig = rig(editor) else { return }
        slide(amount, label: "Set In-Between", editor: editor) { _ in
            guard editor.activeClip != nil, let place = try keyPlace(editor, always: true) else {
                throw PolyCoreError.invalidOperation("Add keys to the bones first.")
            }
            let command = try editor.committedSnapshot.inBetweenCommand(clipID: place.target.clipID, tick: place.target.tick,
                                                                       targets: keyedTargets(rig), amount: amount)
            try show(command, editor)
        }
    }

    func endLive(editor: DocumentEditorState) {
        guard live != nil else { return }
        live = nil
        liveStart = nil
        startWorlds = nil
        let message = editor.statusBannerMessage
        if !finishPreview(editor) { editor.statusBannerMessage = message }
    }

    func cancelLive(editor: DocumentEditorState) {
        settling?.cancel()
        shown = nil
        live = nil
        liveStart = nil
        startWorlds = nil
        editor.history.cancelPreview()
        editor.reevaluateScene()
    }

    // MARK: - Pointer

    /// True while the pointer paints weights or moves a marker.
    var isHolding: Bool { weights.isPainting || human.held != nil }

    func hover(_ point: NSPoint, view: QuadDrawTool.Lens?, surface: () -> ObjectPickHit?, editor: DocumentEditorState) -> Bool {
        guard owns(editor), !editor.hasActivePreview else { return false }
        switch stage {
        case .weights, .area: weights.hover(surface(), editor: editor); return true
        case .human: human.hover(point, view: view, editor: editor); return true
        default: return false
        }
    }

    func leave(editor: DocumentEditorState) {
        guard owns(editor), !isHolding else { return }
        weights.hover(nil, editor: editor)
    }

    /// Weights and markers take plain clicks. Posing goes through the gizmo and `pickBone`.
    func press(_ point: NSPoint, _ mods: NSEvent.ModifierFlags, view: QuadDrawTool.Lens?, surface: () -> ObjectPickHit?, editor: DocumentEditorState) -> Bool {
        guard owns(editor), !editor.hasActivePreview else { return false }
        switch stage {
        case .weights, .area:
            if stage == .weights, mods.contains(.command) { _ = pickBone(point, toggle: false, view: view, editor: editor) }
            else if job == nil { weights.press(surface(), editor: editor) }
            return true
        case .human:
            if job == nil { human.press(point, view: view, editor: editor) }
            return true
        default: return false
        }
    }

    func move(_ point: NSPoint, view: QuadDrawTool.Lens?, surface: () -> ObjectPickHit?, editor: DocumentEditorState) {
        if weights.isPainting { weights.move(surface(), editor: editor) } else { human.move(point, view: view, editor: editor) }
    }

    func release(editor: DocumentEditorState) {
        if weights.isPainting { weights.release(editor: editor) } else { human.release() }
    }

    func cancelHold(editor: DocumentEditorState) {
        weights.cancelStroke(editor: editor)
        human.cancelHold()
        redraw(editor)
    }

    /// Escape leaves the tool. The bracket keys change the brush, as they do for sculpting.
    func key(_ code: UInt16, _ characters: String, editor: DocumentEditorState) -> Bool {
        guard owns(editor) else { return false }
        if code == 53 {
            if job != nil { cancelJob() } else { stop(editor: editor) }
            return true
        }
        if isPainting, characters == "[" || characters == "]" {
            weights.radius *= characters == "]" ? 1.15 : 1 / 1.15
            redraw(editor)
            return true
        }
        return false
    }

    // MARK: - Drawing

    static let highlight = SIMD4<Float>(1, 0.55, 0.12, 1)

    /// Draws one bone as a bright solid.
    static func addBone(_ bone: EvaluatedBoneSegment, fill alpha: Float = 0.5, to overlay: inout SketchOverlayState) {
        overlay.points.append(.init([bone.headWorld, bone.tailWorld], color: highlight, size: 7))
        let axis = bone.tailWorld - bone.headWorld, length = simd_length(axis)
        guard length > 1e-9 else { return }
        var faces = [SIMD3<Double>](), edges = [SIMD3<Double>](), fill = highlight
        let way = axis / length, side = simd_cross(way, abs(way.y) < 0.9 ? [0, 1, 0] : [1, 0, 0]).normalized() ?? [1, 0, 0]
        let up = simd_cross(way, side), wide = min(max(length * 0.10, 0.015), 0.18), base = bone.headWorld + axis * 0.2
        let ring = [side, up, -side, -up].map { base + $0 * wide }
        for i in 0..<4 {
            let a = ring[i], b = ring[(i + 1) % 4]
            faces += [bone.headWorld, a, b, bone.tailWorld, b, a]
            edges += [bone.headWorld, a, a, b, a, bone.tailWorld]
        }
        fill.w = alpha
        overlay.triangles.append(.init(faces, color: fill))
        overlay.lines.append(.init(edges, color: highlight))
    }

    func brushCursor(in editor: DocumentEditorState) -> BrushCursorOverlayState? {
        owns(editor) && isPainting ? weights.cursor : nil
    }

    func overlay(editor: DocumentEditorState) -> SketchOverlayState? {
        guard owns(editor) else { return nil }
        if stage == .human { return human.overlay(editor: editor) }
        if stage == .area {
            var overlay = SketchOverlayState()
            overlay.isOnTop = true
            weights.addGuide(to: &overlay)
            return overlay
        }
        guard let found = editor.currentPacket?.skeletons.first(where: { $0.id == skeletonID }) else { return nil }
        var overlay = SketchOverlayState()
        overlay.isOnTop = true
        for bone in found.bones where stage == .weights ? bone.jointID == weights.joint : bones.contains(bone.jointID) {
            Self.addBone(bone, fill: stage == .weights ? 0.25 : 0.5, to: &overlay)
        }
        if !editor.overlayOptions.showIcons, !editor.overlayOptions.showOutlines {
            let hidden = rig(editor)?.hiddenBones ?? []
            overlay.lines.append(.init(found.bones.filter { !hidden.contains($0.jointID) }.flatMap { [$0.headWorld, $0.tailWorld] }, color: SIMD4(0.22, 0.74, 0.97, 1)))
        }
        weights.addGuide(to: &overlay)
        return overlay
    }
}
