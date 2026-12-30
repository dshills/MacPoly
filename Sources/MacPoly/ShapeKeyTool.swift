import AppKit
import PolyCore
import PolyEvaluation
import simd

/// Work on the shapes of a face: shape one key on the canvas, and move weights and face sliders.
/// The rules live in PolyCore. This type connects them to the pointer, the playhead and undo.
@MainActor @Observable
final class ShapeKeyTool {
    /// The key being shaped on the canvas. Nil while the tools work on the base shape.
    private(set) var stage: ShapeKeyStage?
    /// The key whose settings the panel shows.
    var chosen: ShapeKeyID?
    /// Where the panels of the canvas are in the window. The face sliders stay clear of them.
    var canvasPanels = [String: CGRect]()
    #if DEBUG
    /// Where the canvas with the face sliders is, for the checks.
    var sliderCanvas = CGRect.zero
    #endif
    var showsSliders = true
    /// Sliders can be dragged to another place instead of moved.
    var arrangesSliders = false

    /// Observed, so that sliders that stayed only for the hand on them step aside when it lets go.
    private(set) var isSliding = false
    @ObservationIgnored private var slideFailed = false
    @ObservationIgnored private var signatures: [ShapeKeyID: (revision: UInt64, text: String)] = [:]
    @ObservationIgnored private var bones: [UUID: (revision: UInt64, joint: JointID?)] = [:]
    @ObservationIgnored private var partBoxes: (mesh: MeshHandle, rig: SkeletonID?, boxes: [JointID?: BoundingBox3d])?
    /// The outline from before playback. The sliders would hop about if they made room for every swing of an arm.
    @ObservationIgnored private var stillFigure: (object: ObjectID, figure: FaceSliderLayout.Figure)?

    // MARK: - Shaping a key

    func isShaping(_ editor: DocumentEditorState) -> Bool { stage != nil && editor.workspace != .render }

    func shapedKey(_ editor: DocumentEditorState) -> ShapeKey? {
        guard isShaping(editor), let stage else { return nil }
        return editor.committedSnapshot.objects[stage.objectID]?.kind.meshData?.shapeKeys.key(stage.keyID)
    }

    /// Opens a key for the point tools and brushes. The base shape and the other keys cannot change meanwhile.
    func shape(_ id: ShapeKeyID, of objectID: ObjectID, sculpting: Bool? = nil, editor: DocumentEditorState) {
        guard !editor.hasActivePreview, let data = editor.committedSnapshot.objects[objectID]?.kind.meshData else { return }
        if editor.committedSnapshot.geometrySources[data.meshID] != nil {
            return editor.reportTransientError("This shape still follows its settings. Convert it to a mesh first, then edit its shape keys.")
        }
        let mode: InteractionMode = (sculpting ?? (editor.selection.mode == .sculpt)) ? .sculpt : .edit
        if editor.selection.activeObjectID != objectID || editor.selection.selectedObjectIDs != [objectID] {
            if editor.selection.mode != .object { editor.setInteractionMode(.object) }
            editor.updateSelection { $0 = SelectionState(mode: .object, selectedObjectIDs: [objectID], activeObjectID: objectID) }
        }
        if editor.selection.mode != mode { editor.setInteractionMode(mode) }
        guard editor.selection.mode == mode else { return }
        chosen = id
        stage = ShapeKeyStage(objectID: objectID, keyID: id)
        if editor.committedSnapshot.sculpts[data.meshID].map({ $0.activeLevel > 0 }) == true {
            editor.statusBannerMessage = "You shape the simple base here. Choose Done to see it with all sculpted detail."
        }
        editor.reevaluateScene()
    }

    func finishShaping(_ editor: DocumentEditorState, leavingMode: Bool = true) {
        guard stage != nil, !editor.hasActivePreview else { return }
        stage = nil
        if leavingMode, editor.selection.mode != .object { editor.setInteractionMode(.object) } else { editor.reevaluateScene() }
    }

    /// Puts the stand-in in place. It lets go when undo, another selection or another mode takes the key away.
    func stage(_ scene: DocumentSnapshot, selection: SelectionState, workspace: WorkspaceKind) -> DocumentSnapshot? {
        guard let stage, workspace != .render else { return nil }
        if selection.activeObjectID == stage.objectID, selection.mode == .edit || selection.mode == .sculpt {
            stage.usesTriangles = selection.mode == .sculpt
            if let staged = stage.staging(scene) { return staged }
        }
        self.stage = nil
        return nil
    }

    // MARK: - Commands

    @discardableResult
    func perform(_ action: ShapeKeyAction, on objectID: ObjectID, editor: DocumentEditorState) -> ShapeKeyEdit? {
        guard !editor.hasActivePreview else { return nil }
        do {
            let edit = try editor.committedSnapshot.prepareShapeKeys(action, on: objectID)
            guard editor.commit(edit.command) else { return nil }
            if let note = edit.note { editor.statusBannerMessage = note }
            if let new = edit.created.last, editor.committedSnapshot.objects[objectID]?.kind.meshData?.shapeKeys.key(new) != nil { chosen = new }
            return edit
        } catch {
            editor.reportTransientError(error.localizedDescription)
            return nil
        }
    }

    /// A new key, opened at once: naming it can wait, shaping it cannot.
    func addAndShape(_ objectID: ObjectID, sculpting: Bool? = nil, editor: DocumentEditorState) {
        guard let id = perform(.add(name: "Shape", mix: [:]), on: objectID, editor: editor)?.created.first else { return }
        shape(id, of: objectID, sculpting: sculpting, editor: editor)
    }

    static let commands: Set<String> = ["shapes.new", "shapes.edit", "shapes.mirror", "shapes.limit", "shapes.sliders", "shapes.blink"]

    func run(_ command: String, editor: DocumentEditorState) {
        guard let object = editor.activeObject, let data = object.kind.meshData else {
            return editor.reportTransientError("Select a mesh first.")
        }
        let key = chosen.flatMap(data.shapeKeys.key) ?? data.shapeKeys.last
        if command == "shapes.new" { return addAndShape(object.id, editor: editor) }
        if command == "shapes.edit", isShaping(editor) { return finishShaping(editor) }
        guard let key else { return editor.reportTransientError("Add a shape key first.") }
        switch command {
        case "shapes.edit": shape(key.id, of: object.id, editor: editor)
        case "shapes.mirror": perform(.mirror(key.id), on: object.id, editor: editor)
        case "shapes.limit": limitToSelection(key.id, on: object.id, editor: editor)
        case "shapes.blink": setBlinking(data.blinking == nil, on: object.id, editor: editor)
        case "shapes.sliders": addSliders(for: data.shapeKeys.map(\.id), on: object.id, editor: editor)
        default: break
        }
    }

    // MARK: - Weights

    func isKeyed(_ id: ShapeKeyID, of objectID: ObjectID, here: Bool, editor: DocumentEditorState) -> Bool {
        guard let clip = editor.activeClip, let track = clip.tracks.first(where: { $0.target == .shapeKeyWeight(objectID, id) }) else { return false }
        let tick = clip.tick(atFrame: editor.currentFrame)
        return here ? track.keyframes.contains { $0.tick == tick } : !track.keyframes.isEmpty
    }

    func isDriven(_ id: ShapeKeyID, of objectID: ObjectID, editor: DocumentEditorState) -> Bool {
        let path = AnimatedPath(objectID.rawValue, .shapeWeight, element: id.rawValue)
        return editor.snapshot.propertyAnimation?.drivers.contains { $0.target == path } == true
    }

    /// The weight at the playhead, without what face sliders add.
    func weight(_ key: ShapeKey, editor: DocumentEditorState) -> Double {
        let pose = editor.currentPacket?.evaluatedPose
        return pose?.ownShapeWeights[key.id] ?? pose?.shapeKeyWeights[key.id] ?? key.weight
    }

    /// How much of a key shows when the face sliders are added to its own weight.
    func total(_ key: ShapeKey, editor: DocumentEditorState) -> Double {
        editor.currentPacket?.evaluatedPose.shapeKeyWeights[key.id] ?? key.weight
    }

    func setWeight(_ value: Double, of key: ShapeKey, on objectID: ObjectID, key keyed: Bool = false, editor: DocumentEditorState) {
        if let reason = editor.committedSnapshot.portraitWeightRestriction(key.id, on: objectID) {
            return editor.reportTransientError(reason)
        }
        let value = key.limited(value)
        apply("Set \(key.name)", editor) {
            let set = DocumentCommand.setShapeKeyWeight(objectID: objectID, shapeKeyID: key.id, weight: value)
            guard keyed || editor.autoKeyEnabled || self.isKeyed(key.id, of: objectID, here: false, editor: editor) else { return set }
            let (clip, create) = self.clip(editor), scene = editor.committedSnapshot, face = KeySelection(objects: [objectID]), choice = editor.keyChoice
            let isRecording = !keyed && editor.autoKeyEnabled, only = isRecording ? scene.recordedKeys(for: choice, selection: face, clipID: clip.id) : nil
            if let only, !only.targets.contains(.shapeKeyWeight(objectID, key.id)), !self.isKeyed(key.id, of: objectID, here: false, editor: editor) { return set }
            let one = DocumentCommand.batch(commands: create + [set, .insertKeyframe(clipID: clip.id, target: .shapeKeyWeight(objectID, key.id),
                keyframe: Keyframe(tick: clip.tick(atFrame: editor.currentFrame), value: .scalar(value), interpolation: .linear), replaceExisting: true)],
                label: "Key \(key.name)")
            guard only?.targets.contains(.shapeKeyWeight(objectID, key.id)) == true else { return one }
            return scene.completing(one, for: choice, selection: face, clipID: clip.id, tick: clip.tick(atFrame: editor.currentFrame), pose: editor.currentPacket?.evaluatedPose ?? EvaluatedPose())
        }
    }

    // MARK: - Face sliders

    struct Shown: Identifiable {
        let object: SceneObject
        let control: FaceControl
        var id: UUID { control.id }
    }

    /// The sliders of the selected mesh, or of the character whose bones are being posed.
    func shown(_ editor: DocumentEditorState) -> [Shown] {
        guard showsSliders, editor.selection.mode == .object, editor.workspace != .render, !editor.isTexturePaintModeEnabled else { return [] }
        let posed = editor.rig.isPosing(editor) ? editor.rig.skeletonID : nil
        return editor.snapshot.objectOrder.compactMap { editor.snapshot.objects[$0] }.flatMap { object -> [Shown] in
            guard let data = object.kind.meshData, !data.faceControls.isEmpty, editor.snapshot.effectiveViewportVisible(objectID: object.id),
                  object.id == editor.selection.activeObjectID || posed != nil && data.skinBinding?.skeletonID == posed else { return [] }
            return data.faceControls.map { Shown(object: object, control: $0) }
        }
    }

    func value(_ shown: Shown, editor: DocumentEditorState) -> SIMD2<Double> {
        editor.currentPacket?.evaluatedPose.value(of: shown.control, on: shown.object.id) ?? shown.control.value
    }

    func addSliders(for keys: [ShapeKeyID], on objectID: ObjectID, editor: DocumentEditorState) {
        guard let data = editor.committedSnapshot.objects[objectID]?.kind.meshData, let mesh = editor.committedSnapshot.meshes[data.meshID] else { return }
        let new = data.suggestedFaceControls(for: keys, mesh: mesh)
        showsSliders = true
        guard !new.isEmpty else {
            editor.statusBannerMessage = "These shape keys already have face sliders."
            return
        }
        setSliders(data.faceControls + new, on: objectID, label: new.count == 1 ? "Add Face Slider" : "Add Face Sliders", editor: editor)
    }

    /// Lets a key work on the selected points only, with a soft edge around them. Without a selection the area is painted.
    func limitToSelection(_ key: ShapeKeyID, on objectID: ObjectID, editor: DocumentEditorState) {
        let points = editor.selectedPoints(of: objectID)
        guard !points.isEmpty else { return paintArea(of: key, on: objectID, editor: editor) }
        perform(.limit(key, to: .points(Dictionary(uniqueKeysWithValues: points.map { ($0, 1) }))), on: objectID, editor: editor)
    }

    /// Opens the brush on the area of a key, and makes an empty area when it has none.
    func paintArea(of key: ShapeKeyID, on objectID: ObjectID, editor: DocumentEditorState) {
        let group = editor.committedSnapshot.objects[objectID]?.kind.meshData?.shapeKeys.key(key)?.area?.group
            ?? perform(.limit(key, to: .points([:])), on: objectID, editor: editor)?.group
        guard let group else { return }
        // The brush works on the base shape, so shaping ends first.
        if isShaping(editor) { finishShaping(editor) }
        editor.rig.startArea(group, editor: editor)
    }

    func setBlinking(_ on: Bool, on objectID: ObjectID, editor: DocumentEditorState) {
        do {
            let command = try editor.committedSnapshot.blinkingCommand(on, for: objectID)
            apply(on ? "Blink by Itself" : "Stop Blinking", editor) { command }
        } catch { editor.statusBannerMessage = error.localizedDescription }
    }

    func setSliders(_ controls: [FaceControl], on objectID: ObjectID, label: String, editor: DocumentEditorState) {
        apply(label, editor) { .setFaceControls(objectID: objectID, controls: controls, label: label) }
    }

    func move(_ shown: Shown, to value: SIMD2<Double>, key: Bool = false, editor: DocumentEditorState) {
        apply("Move \(shown.control.name)", editor) {
            let keyed = key || editor.autoKeyEnabled && [.standard, .face].contains(editor.keyChoice) || editor.activeClip.map {
                editor.committedSnapshot.isFaceControlKeyed(shown.id, of: shown.object.id, clip: $0.id)
            } == true
            guard keyed else { return try editor.committedSnapshot.movingFaceControl(shown.id, of: shown.object.id, to: value) }
            let (clip, create) = self.clip(editor)
            let move = try editor.committedSnapshot.movingFaceControl(shown.id, of: shown.object.id, to: value,
                                                                      key: (clip.id, clip.tick(atFrame: editor.currentFrame)))
            return create.isEmpty ? move : .batch(commands: create + [move], label: "Key \(shown.control.name)")
        }
    }

    /// Keys every slider of the object, so that one click holds the whole expression.
    func keyAll(_ objectID: ObjectID, editor: DocumentEditorState) {
        let all = shown(editor).filter { $0.object.id == objectID }
        guard !all.isEmpty else { return }
        apply("Key Face", editor) {
            let (clip, create) = self.clip(editor), tick = clip.tick(atFrame: editor.currentFrame)
            var scene = editor.committedSnapshot, last: PropertyAnimation?
            for item in all {
                let command = try scene.movingFaceControl(item.id, of: objectID, to: self.value(item, editor: editor), key: (clip.id, tick))
                guard case .batch(let parts, _) = command else { continue }
                for case .setPropertyAnimation(let animation) in parts { scene.propertyAnimation = animation; last = animation }
            }
            return .batch(commands: create + [.setPropertyAnimation(last)], label: "Key Face")
        }
    }

    func isKeyed(_ shown: Shown, here: Bool, editor: DocumentEditorState) -> Bool {
        guard let clip = editor.activeClip else { return false }
        return editor.snapshot.isFaceControlKeyed(shown.id, of: shown.object.id, clip: clip.id, tick: here ? clip.tick(atFrame: editor.currentFrame) : nil)
    }

    /// Where a slider sits in the scene. On a rigged face it follows the bone that moves its points.
    func place(_ shown: Shown, editor: DocumentEditorState) -> SIMD3<Double> {
        let world = editor.currentPacket?.worldMatrices[shown.object.id] ?? editor.snapshot.worldMatrix(objectID: shown.object.id)
        let rest = world.transformPoint(shown.control.position)
        guard let carrier = carrier(shown, editor: editor) else { return rest }
        return carrier.transformPoint(rest)
    }

    /// Where the figure of these sliders is on the canvas: a box for every bone, and the one that carries the sliders is the face.
    func figure(_ shown: [Shown], matrix: simd_double4x4, size: SIMD2<Double>, editor: DocumentEditorState) -> FaceSliderLayout.Figure? {
        guard let first = shown.first, shown.allSatisfy({ $0.object.id == first.object.id }), let data = first.object.kind.meshData, let mesh = editor.snapshot.meshes[data.meshID] else { return nil }
        let skeleton = data.skinBinding.flatMap { binding in editor.currentPacket?.skeletons.first { $0.id == binding.skeletonID } }
        let world = editor.currentPacket?.worldMatrices[first.object.id] ?? editor.snapshot.worldMatrix(objectID: first.object.id)
        _ = carrier(first, editor: editor)
        let bone = skeleton == nil ? nil : bones[first.id]?.joint
        func onCanvas(_ box: BoundingBox3d, _ joint: JointID?) -> FaceSliderLayout.Box? {
            let place = (joint.flatMap { skeleton?.carrier(of: $0) } ?? matrix_identity_double4x4) * world
            var low = SIMD2(repeating: Double.infinity), high = -low
            for i in 0..<8 {
                let corner = SIMD3(i & 1 == 0 ? box.min.x : box.max.x, i & 2 == 0 ? box.min.y : box.max.y, i & 4 == 0 ? box.min.z : box.max.z)
                guard let point = CameraMath.project(worldPoint: place.transformPoint(corner), viewProjection: matrix, viewportSize: size), point.z >= 0, point.z <= 1 else { return nil }
                low = simd_min(low, [point.x, point.y])
                high = simd_max(high, [point.x, point.y])
            }
            return .init(center: (low + high) / 2, size: high - low)
        }
        let boxes = partBoxes(mesh, skeleton == nil ? nil : data.skinBinding, editor)
        guard let face = (boxes[bone] ?? boxes[nil]).flatMap({ onCanvas($0, bone) }) else { return nil }
        if editor.isPlaying, let still = stillFigure, still.object == first.object.id { return still.figure.moved(by: face.center - still.figure.face.center) }
        let figure = FaceSliderLayout.Figure(face: face, parts: boxes.compactMap { onCanvas($1, $0) }.filter { max($0.size.x, $0.size.y) > 6 })
        stillFigure = (first.object.id, figure)
        return figure
    }

    /// The space that the points of each bone take in the mesh at rest.
    private func partBoxes(_ mesh: MeshHandle, _ binding: MeshSkinBinding?, _ editor: DocumentEditorState) -> [JointID?: BoundingBox3d] {
        if let known = partBoxes, known.mesh === mesh, known.rig == binding?.skeletonID { return known.boxes }
        let joints = binding.flatMap { editor.snapshot.skeletons[$0.skeletonID]?.joints } ?? []
        var ends = [JointID?: (low: SIMD3<Double>, high: SIMD3<Double>)]()
        for vertex in mesh.vertices {
            let p = SIMD3(vertex.position.x, vertex.position.y, vertex.position.z)
            var joint: JointID?
            if let skin = binding?.vertexWeights[vertex.id], let most = (0..<4).max(by: { skin.weights[$0] < skin.weights[$1] }), joints.indices.contains(Int(skin.jointIndices[most])) {
                joint = joints[Int(skin.jointIndices[most])].id
            }
            let old = ends[joint] ?? (p, p)
            ends[joint] = (simd_min(old.low, p), simd_max(old.high, p))
        }
        let boxes = ends.mapValues { BoundingBox3d(min: $0.low, max: $0.high) }
        partBoxes = (mesh, binding?.skeletonID, boxes)
        return boxes
    }

    /// Puts a slider at a place in the scene.
    func setPlace(_ place: SIMD3<Double>, of shown: Shown, editor: DocumentEditorState) {
        let world = editor.currentPacket?.worldMatrices[shown.object.id] ?? editor.snapshot.worldMatrix(objectID: shown.object.id)
        let rest = carrier(shown, editor: editor)?.inverse.transformPoint(place) ?? place
        guard var controls = editor.committedSnapshot.objects[shown.object.id]?.kind.meshData?.faceControls,
              let i = controls.firstIndex(where: { $0.id == shown.id }) else { return }
        controls[i].position = world.inverse.transformPoint(rest)
        setSliders(controls, on: shown.object.id, label: "Place \(shown.control.name)", editor: editor)
    }

    private func carrier(_ shown: Shown, editor: DocumentEditorState) -> simd_double4x4? {
        guard let binding = shown.object.kind.meshData?.skinBinding,
              let skeleton = editor.currentPacket?.skeletons.first(where: { $0.id == binding.skeletonID }) else { return nil }
        if bones[shown.id]?.revision != editor.snapshot.revision {
            bones[shown.id] = (editor.snapshot.revision, mainBone(shown, binding, editor))
        }
        return bones[shown.id]?.joint.flatMap { skeleton.carrier(of: $0) }
    }

    private func mainBone(_ shown: Shown, _ binding: MeshSkinBinding, _ editor: DocumentEditorState) -> JointID? {
        guard let keys = shown.object.kind.meshData?.shapeKeys, let joints = editor.snapshot.skeletons[binding.skeletonID]?.joints else { return nil }
        var pull = [Int: Double]()
        for link in shown.control.links {
            for id in keys.key(link.shapeKeyID)?.vertexDeltas.keys ?? [:].keys {
                guard let skin = binding.vertexWeights[id] else { continue }
                for i in skin.slots { pull[Int(skin.joint(i)), default: 0] += Double(skin.share(i)) }
            }
        }
        guard let index = pull.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key, joints.indices.contains(index) else { return nil }
        return joints[index].id
    }

    // MARK: - Drags

    /// Between these two calls every change is a preview, and the whole drag is one undo step.
    func beginDrag() { isSliding = true; slideFailed = false }

    func endDrag(_ editor: DocumentEditorState) {
        guard isSliding else { return }
        isSliding = false
        guard editor.history.hasActivePreview else { return }
        if slideFailed || editor.history.previewSession?.latestOutcome == nil {
            editor.history.cancelPreview()
            return editor.reevaluateScene()
        }
        _ = editor.handleHistoryCommitResult(editor.history.commitPreview(policy: .warn), retryCommand: nil)
    }

    private func apply(_ label: String, _ editor: DocumentEditorState, _ command: () throws -> DocumentCommand) {
        do {
            guard isSliding else {
                _ = editor.commit(try command())
                return
            }
            if !editor.history.hasActivePreview {
                guard !editor.hasActivePreview, case .success = editor.history.beginPreview(label: label) else { return }
            }
            _ = try editor.history.updatePreview(command: command()).get()
            slideFailed = false
            editor.reevaluateScene()
        } catch {
            slideFailed = true
            editor.reportTransientError(error.localizedDescription)
        }
    }

    private func clip(_ editor: DocumentEditorState) -> (AnimationClip, [DocumentCommand]) {
        // A drag starts over from the stored scene at every step, so a clip that only its preview has is made again.
        if let clip = editor.activeClip { return (clip, editor.committedSnapshot.clips[clip.id] == nil ? [.createClip(clip: clip)] : []) }
        let clip = editor.committedSnapshot.newClip()
        return (clip, [.createClip(clip: clip)])
    }

    // MARK: - Pictures

    /// Changes exactly when the picture of a key would.
    func signature(_ key: ShapeKey?, keys: [ShapeKey], mesh: MeshHandle, revision: UInt64) -> String {
        guard let key else { return mesh.contentHashHex }
        if let known = signatures[key.id], known.revision == revision { return known.text }
        var sum = SIMD3<Double>.zero, turn = 0.0, count = 0
        for (id, delta) in keys.fullShape(key.id) {
            sum += delta; count += 1
            turn += simd_dot(delta, SIMD3(1, 1.7, 2.3)) * Double(id % 9973)
        }
        let text = "\(mesh.contentHashHex).\(key.id.uuidString).\(count).\(sum.x).\(sum.y).\(sum.z).\(turn)"
        signatures[key.id] = (revision, text)
        return text
    }
}
