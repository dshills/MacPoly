import AppKit
import PolyCore
import PolyEvaluation
import PolyMetal
import simd

/// Paints the colors that a shape carries itself, on its points or on whole faces. The rules live in PolyCore. This keeps
/// the settings, prepares the selected shapes beside the interface and turns every stroke into one document command.
@MainActor @Observable
final class ColorPaintTool {
    /// The Paint page works on the shape itself in place of its images.
    private(set) var isChosen = false
    private(set) var isOn = false

    // MARK: Settings

    var mode = ColorBrush.Mode.paint
    /// World meters.
    var radius = 0.1
    var strength = 1.0
    var softness = 0.5
    /// sRGB.
    var color = SIMD3(0.90, 0.36, 0.22) { didSet { if color != oldValue { paletteSlot = nil } } }
    /// The palette color that is painted with. Another color lets go of it.
    private(set) var paletteSlot: Int?
    @ObservationIgnored private weak var paletteEditor: DocumentEditorState?
    /// Paints how heavy ink lines are in place of a color.
    var paintsLines = false
    var lineWeight = 0.0
    var wholeFaces = false { didSet { choseFaces = true } }
    var isMirrored = false
    var onlySelectedFaces = false

    // MARK: State

    private(set) var isPainting = false
    private(set) var cursor: BrushCursorOverlayState?
    /// Why the selected shape cannot be painted.
    private(set) var problem: String?
    /// What goes on tinting the paint, such as a picture.
    private(set) var note: String?
    private(set) var isPreparing = false
    /// The largest useful brush, from the size of the shapes.
    private(set) var reach = 1.0
    /// sRGB colors that the shapes already have, the most common first.
    private(set) var used: [SIMD3<Double>] = []

    private struct Part {
        let object: ObjectID; let meshID: MeshID; let shape: ColorPainting.Shape; let stroke: ColorStroke; let base: [SIMD3<Float>]; let light: [Float]; let start: Int
        /// Modifiers move the surface that people see and point at.
        let isShaped: Bool
    }
    /// Built away from the main thread and handed over whole. Only the main thread touches it afterwards.
    private struct Skin: @unchecked Sendable { let parts: [Part]; let surface: WeightSurfaceOverlay; let size: Double; let extent: Double; let used: [SIMD3<Double>]
        /// A stroke shows on the finished shape itself. Only very dense shapes without modifiers show it on a simple surface until it ends.
        let isLive: Bool
    }
    private struct Key: Equatable { let objects: [ObjectID]; let revision: UInt64; let frame: Int; let faces: Set<UInt64>?; let lines: Bool }
    @ObservationIgnored private var skin: Skin?
    @ObservationIgnored private var ready: Key?
    @ObservationIgnored private var building: (key: Key, task: Task<Void, Never>)?
    @ObservationIgnored private var sized: [ObjectID] = []
    @ObservationIgnored private var choseFaces = false
    @ObservationIgnored private var hasTouched = false
    /// The pointer was on a part that modifiers make, far from the shape itself.
    @ObservationIgnored private var missedCopy = false
    @ObservationIgnored private weak var painter: DocumentEditorState?
    @ObservationIgnored private var hasPreview = false
    /// What the last press said about the selection. It goes when the selection changes.
    @ObservationIgnored private var saidAbout: (objects: [ObjectID], text: String)?

    var isReady: Bool { ready != nil && building == nil && skin != nil }

    // MARK: - Mode

    func choose(_ chosen: Bool, in editor: DocumentEditorState) {
        isChosen = chosen
        editor.setTexturePaintMode(true)
    }

    func setOn(_ on: Bool, in editor: DocumentEditorState) {
        guard on != isOn else { return }
        cancel()
        isOn = on
        if !on { release() }
        editor.onRequestViewportRedraw?()
    }

    func release() {
        dropPreview()
        note = nil
        building?.task.cancel()
        building = nil
        skin = nil
        ready = nil
        cursor = nil
        problem = nil
        isPreparing = false
        isPainting = false
    }

    /// The selected shapes, the active one first. Faces can only be singled out on the active one.
    func objects(_ editor: DocumentEditorState) -> [ObjectID] {
        let selection = editor.selection
        let ids = [selection.activeObjectID].compactMap { $0 } + (onlySelectedFaces ? [] : selection.selectedObjectIDs.sorted())
        var seen = Set<ObjectID>()
        return ids.filter { editor.snapshot.objects[$0]?.kind.meshData != nil && seen.insert($0).inserted }
    }

    func selectedFaces(_ editor: DocumentEditorState) -> Set<UInt64> {
        editor.paint.editor = editor
        return editor.paint.selectedFaces
    }

    // MARK: - Palette

    func paint(with slot: Int) {
        guard let paint = paletteEditor?.snapshot.palette?.paint(slot: slot) else { return }
        color = Self.srgb(SIMD3<Float>(paint.color))
        paletteSlot = slot
        mode = .paint
    }

    /// Keeps the brush on its palette color when the look or the color changes, also by undo.
    func followPalette(_ editor: DocumentEditorState) {
        paletteEditor = editor
        guard let slot = paletteSlot else { return }
        guard let paint = editor.snapshot.palette?.paint(slot: slot) else { paletteSlot = nil; return }
        color = Self.srgb(SIMD3<Float>(paint.color))
        paletteSlot = slot
    }

    /// The exact color of the palette, without the way through the color picker.
    private var ink: SIMD3<Double> { paintsLines ? SIMD3(repeating: lineWeight) : paletteSlot.flatMap { paletteEditor?.snapshot.palette?.paint(slot: $0)?.color } ?? Self.linear(color) }

    // MARK: - Preparation

    /// Follows undo, the selection, the playhead and every other change. Cheap when nothing has changed.
    private func prepare(_ editor: DocumentEditorState) {
        guard isOn, !isPainting, !editor.isPlaying, !editor.history.hasActivePreview else { return }
        let ids = objects(editor)
        if let said = saidAbout, said.objects != ids {
            if editor.statusBannerMessage == said.text { editor.statusBannerMessage = nil }
            saidAbout = nil
        }
        let key = Key(objects: ids, revision: editor.committedSnapshot.revision, frame: editor.currentFrame, faces: onlySelectedFaces ? selectedFaces(editor) : nil, lines: paintsLines)
        guard ready != key, building?.key != key else { return }
        building?.task.cancel()
        building = nil
        let scene = editor.snapshot, obstacle = ids.isEmpty ? "Select a shape to paint on." : ids.lazy.compactMap { ColorPainting.obstacle($0, in: scene) }.first
        guard obstacle == nil, let packet = editor.currentPacket else {
            (skin, ready, problem, note, isPreparing) = (nil, key, obstacle, nil, false)
            return
        }
        problem = nil
        note = paintsLines ? nil : ColorPainting.note(ids, in: scene)
        isPreparing = true
        let worlds = Dictionary(uniqueKeysWithValues: ids.map { ($0, packet.worldMatrices[$0] ?? scene.worldMatrix(objectID: $0)) })
        let skeletons = packet.skeletons, pose = packet.evaluatedPose ?? EvaluatedPose()
        let task = Task { [weak self, weak editor] in
            do {
                let made = try await Task.detached(priority: .userInitiated) {
                    try Self.build(ids, scene: scene, worlds: worlds, skeletons: skeletons, pose: pose, faces: key.faces, lines: key.lines)
                }.value
                guard let self, let editor, self.building?.key == key else { return }
                (self.building, self.skin, self.ready, self.isPreparing, self.used) = (nil, made, key, false, made.used)
                if self.sized != ids {
                    self.sized = ids
                    self.reach = max(made.size * 0.5, 1e-4)
                    // About a tenth of the shape across. A stroke finds the face or point under it, however small the brush is.
                    self.radius = min(self.reach, max(made.extent * 0.05, 1e-5))
                    if !self.choseFaces {
                        self.wholeFaces = made.parts.reduce(0) { $0 + $1.stroke.mesh.faceCount } < 1500
                        self.choseFaces = false
                    }
                }
                editor.onRequestViewportRedraw?()
            } catch {
                guard let self, self.building?.key == key else { return }
                (self.building, self.skin, self.ready, self.isPreparing) = (nil, nil, key, false)
                if !(error is CancellationError) { self.problem = error.localizedDescription }
            }
        }
        building = (key, task)
    }

    private nonisolated static func build(_ ids: [ObjectID], scene: DocumentSnapshot, worlds: [ObjectID: simd_double4x4], skeletons: [EvaluatedSkeleton],
                                          pose: EvaluatedPose, faces: Set<UInt64>?, lines: Bool) throws -> Skin {
        var parts = [Part](), places = [SIMD3<Double>](), triangles = [SIMD3<Int32>](), extent = 0.0, counts = [SIMD3<Int32>: Int]()
        for shape in try ColorPainting.shapes(ids, in: scene) {
            let id = shape.object, mesh = shape.mesh
            try Task.checkCancellation()
            guard let data = scene.objects[id]?.kind.meshData, let world = worlds[id] else { continue }
            var posed: [SIMD3<Double>]?
            if data.skinBinding != nil || !data.shapeKeys.isEmpty {
                let rig = data.skinBinding.flatMap { scene.skeletons[$0.skeletonID] }
                posed = SkinningEvaluator.deformMesh(baseMesh: mesh, meshWorldMatrix: world, shapeKeys: data.shownShapeKeys(), skinBinding: data.skinBinding,
                                                     evaluatedSkeleton: skeletons.first { $0.id == rig?.id }, pose: pose, skeleton: rig)
                    .vertices.map { SIMD3(pgVec3d: $0.position) }
            }
            let stroke = try ColorStroke(mesh: mesh, world: world, posed: posed, faces: faces, lineWeight: lines)
            var base = [SIMD3<Float>](repeating: .one, count: stroke.colors.count)
            for face in mesh.faces {
                let slot = Int(face.materialSlot)
                guard !shape.slots.contains(slot), slot < data.materialSlots.count, let material = data.materialSlots[slot].flatMap({ scene.materials[$0] }) else { continue }
                let tint = SIMD3<Float>(SIMD3(material.baseColorFactor.x, material.baseColorFactor.y, material.baseColorFactor.z))
                for i in Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount) { base[i] = tint }
            }
            let turn = world.inverse.transpose, sun = simd_normalize(SIMD3<Double>(0.35, 0.8, 0.5))
            let light = mesh.corners.enumerated().map { i, corner -> Float in
                let n = corner.splitNormal, turned = turn * SIMD4(Double(n.x), Double(n.y), Double(n.z), 0)
                var normal = SIMD3(turned.x, turned.y, turned.z)
                normal = simd_length(normal) > 1e-9 ? simd_normalize(normal) : SIMD3<Double>(stroke.cornerNormals[i])
                return Float(min(1, 0.84 + 0.22 * simd_dot(normal, sun)))
            }
            for color in stroke.colors where !lines && color != .one {
                counts[SIMD3(Int32((color.x * 255).rounded()), Int32((color.y * 255).rounded()), Int32((color.z * 255).rounded())), default: 0] += 1
            }
            let start = Int32(places.count)
            parts.append(Part(object: id, meshID: shape.meshID, shape: shape, stroke: stroke, base: base, light: light, start: Int(start),
                              isShaped: data.modifiers.contains(where: \.enabled) || data.geometryGraph != nil))
            if extent == 0 { extent = BoundingBox3d(points: stroke.cornerPositions).extents.max() }
            places += stroke.cornerPositions
            triangles += stroke.triangles.map { $0 &+ SIMD3(repeating: start) }
        }
        let known = parts, surface = WeightSurfaceOverlay(positions: places, triangles: triangles, lift: 0.002) { node in
            let part = known.last { $0.start <= node }!
            return shown(part, node - part.start)
        }
        let common = counts.sorted { $0.value != $1.value ? $0.value > $1.value : ($0.key.x, $0.key.y, $0.key.z) < ($1.key.x, $1.key.y, $1.key.z) }.prefix(200)
        // Soft edges leave many shades of one color. Show it once.
        var used = [SIMD3<Double>]()
        for item in common where used.count < 12 {
            let color = srgb(SIMD3<Float>(item.key) / 255)
            if !used.contains(where: { simd_distance($0, color) < 0.08 }) { used.append(color) }
        }
        return Skin(parts: parts, surface: surface, size: places.isEmpty ? 1 : simd_length(BoundingBox3d(points: places).extents), extent: extent, used: used,
                    isLive: triangles.count <= 40_000 || parts.contains(where: \.isShaped))
    }

    /// The color over the material, with a soft light so that the form stays readable.
    private nonisolated static func shown(_ part: Part, _ corner: Int) -> SIMD4<Float> {
        let c = part.stroke.colors[corner], tint = part.base[corner]
        let color = SIMD3<Float>(srgb(SIMD3(c.x, c.y, c.z) * tint))
        return SIMD4(color * part.light[corner], 1)
    }

    nonisolated static func srgb(_ linear: SIMD3<Float>) -> SIMD3<Double> {
        SIMD3(Double(ColorService.linearToSRGB(linear.x)), Double(ColorService.linearToSRGB(linear.y)), Double(ColorService.linearToSRGB(linear.z)))
    }
    nonisolated static func linear(_ srgb: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(Double(ColorService.sRGBToLinear(Float(srgb.x))), Double(ColorService.sRGBToLinear(Float(srgb.y))), Double(ColorService.sRGBToLinear(Float(srgb.z))))
    }

    func surface(in editor: DocumentEditorState) -> WeightSurfaceOverlay? {
        guard isOn, editor.workspace != .render else { return nil }
        prepare(editor)
        return editor.isPlaying || !isPainting || skin?.isLive == true ? nil : skin?.surface
    }

    // MARK: - Strokes

    private func brush(pressure: Double) -> ColorBrush {
        var brush = ColorBrush(radius: radius, strength: strength * min(1, max(0.05, pressure)), hardness: 1 - softness, color: ink, mode: mode,
                               wholeFaces: wholeFaces && mode != .smooth, mirrored: isMirrored, paletteSlot: paintsLines ? nil : paletteSlot)
        brush.findsPoints = true
        return brush
    }

    func hover(_ hit: ObjectPickHit?, editor: DocumentEditorState) {
        cursor = hit.map { BrushCursorOverlayState(worldPosition: $0.worldPoint, worldNormal: $0.worldNormal, radiusMeters: radius) }
        editor.onRequestViewportRedraw?()
    }

    func press(_ hit: ObjectPickHit?, pressure: Double, editor: DocumentEditorState) {
        guard isOn, !editor.hasActivePreview else { return }
        if let problem { editor.reportTransientError(problem); return }
        guard isReady, let skin else {
            editor.statusBannerMessage = "Getting the colors ready. Try again in a moment."
            return
        }
        // A drag may start beside the shape and paint once it gets there.
        if let hit, !objects(editor).contains(hit.objectID) {
            let text = "Select ‘\(editor.snapshot.objects[hit.objectID]?.name ?? "this shape")’ first to paint on it."
            editor.statusBannerMessage = text
            saidAbout = (objects(editor), text)
            return
        }
        editor.statusBannerMessage = nil
        painter = editor
        isPainting = true
        hasTouched = false
        missedCopy = false
        for part in skin.parts { part.stroke.begin() }
        move(hit, pressure: pressure, editor: editor)
    }

    func move(_ hit: ObjectPickHit?, pressure: Double, editor: DocumentEditorState) {
        guard isPainting, let skin else { return }
        if let hit {
            hasTouched = true
            let brush = brush(pressure: pressure)
            // Rounded or smoothed surfaces lie a little beside the shape that holds the colors.
            var place: SIMD3<Double>? = hit.worldPoint
            if let part = skin.parts.first(where: { $0.object == hit.objectID }), part.isShaped { place = part.stroke.place(near: hit.worldPoint, reach: part.stroke.size * 0.2) }
            var hasChanged = false
            if let place {
                for part in skin.parts {
                    let changed = part.stroke.move(to: place, normal: hit.worldNormal, brush: brush)
                    hasChanged = hasChanged || !changed.isEmpty
                    if !skin.isLive { skin.surface.recolor(changed.map { $0 + part.start }) { Self.shown(part, $0 - part.start) } }
                }
            } else {
                missedCopy = true
                for part in skin.parts { part.stroke.lift() }
            }
            if hasChanged, skin.isLive { showStroke(editor) }
        } else { for part in skin.parts { part.stroke.lift() } }
        hover(hit, editor: editor)
    }

    /// Everything that the running stroke has changed, as one command.
    private func strokeCommand(_ editor: DocumentEditorState) throws -> DocumentCommand {
        let changed = skin?.parts.filter(\.stroke.hasChanges) ?? [], label = strokeLabel
        let materials = paintsLines ? [] : try ColorPainting.whitening(changed.map(\.shape), in: editor.committedSnapshot)
        return .batch(commands: try materials + changed.map { .replaceMesh(meshID: $0.meshID, newMesh: try $0.stroke.finished(), label: label) }, label: label)
    }

    private var strokeLabel: String {
        if paintsLines { return "Paint Line Weight" }
        return switch mode { case .paint: "Paint Colors"; case .erase: "Erase Colors"; case .smooth: "Smooth Colors" }
    }

    /// The finished shape with its modifiers, gloss and light takes the paint while the pointer moves.
    private func showStroke(_ editor: DocumentEditorState) {
        do {
            if !hasPreview {
                guard editor.beginVolumePreview(label: strokeLabel) else { return }
                hasPreview = true
            }
            if let problem = editor.updateVolumePreview(try strokeCommand(editor)) { editor.statusBannerMessage = problem }
        } catch { editor.statusBannerMessage = error.localizedDescription }
    }

    private func dropPreview() {
        guard hasPreview else { return }
        hasPreview = false
        painter?.cancelVolumePreview()
    }

    func finish(editor: DocumentEditorState) {
        guard isPainting else { return }
        isPainting = false
        guard let skin else { dropPreview(); return }
        let changed = skin.parts.filter(\.stroke.hasChanges)
        guard !changed.isEmpty else {
            editor.statusBannerMessage = if !hasTouched { "Drag on the selected shape to paint it." }
                else if missedCopy { "A modifier makes this part. Paint on the original side, or apply the modifier first." }
                else { nil }
            return
        }
        let isFirst = isUnpainted(editor)
        do {
            let command = try strokeCommand(editor), wasShown = hasPreview
            hasPreview = false
            // The last sample stands in the document exactly as it was shown.
            if wasShown ? editor.commitVolumePreview() : editor.commit(command), let old = ready {
                if isFirst, !paintsLines { editor.showFirstColors() }
                // The strokes already hold these colors, so the next one can start at once.
                ready = Key(objects: old.objects, revision: editor.committedSnapshot.revision, frame: editor.currentFrame, faces: old.faces, lines: old.lines)
                if mode == .paint, !paintsLines { used = Array(([color] + used.filter { simd_distance($0, color) > 0.08 }).prefix(12)) }
                return
            }
        } catch { editor.reportTransientError(error.localizedDescription) }
        ready = nil
    }

    /// Lets go of a stroke without keeping it.
    func cancel() {
        guard isPainting else { return }
        isPainting = false
        dropPreview()
        ready = nil
    }

    private func isUnpainted(_ editor: DocumentEditorState) -> Bool {
        let scene = editor.committedSnapshot
        return !scene.objects.values.contains { $0.kind.meshData.flatMap { scene.meshes[$0.meshID] }?.colorLayers.isEmpty == false }
    }

    /// Takes the color under the pointer.
    func pick(_ hit: ObjectPickHit?, editor: DocumentEditorState) {
        guard isOn, let hit, let part = skin?.parts.first(where: { $0.object == hit.objectID }) else { return }
        let places = part.stroke.cornerPositions
        // Of the corners at the nearest point, the one on the face that was clicked.
        var best = (corner: -1, distance: Double.infinity)
        for i in places.indices where simd_dot(SIMD3<Double>(part.stroke.cornerNormals[i]), hit.worldNormal) > 0.5 {
            let d = simd_distance_squared(places[i], hit.worldPoint)
            if d < best.distance { best = (i, d) }
        }
        guard best.corner >= 0 else { return }
        let c = part.stroke.colors[best.corner]
        mode = .paint
        if paintsLines { lineWeight = Double(c.x); return }
        color = Self.srgb(SIMD3(c.x, c.y, c.z))
        editor.statusBannerMessage = "Took the color from ‘\(editor.snapshot.objects[hit.objectID]?.name ?? "the shape")’."
    }

    /// Escape lets go of a stroke, or else of the brush. The bracket keys change the brush, as they do for sculpting.
    func key(_ code: UInt16, _ characters: String, editor: DocumentEditorState) -> Bool {
        guard isOn else { return false }
        if code == 53 {
            if isPainting { cancel(); editor.onRequestViewportRedraw?() } else { editor.setTexturePaintMode(false) }
            return true
        }
        guard characters == "[" || characters == "]" else { return false }
        radius = min(reach, max(reach / 1000, radius * (characters == "]" ? 1.15 : 1 / 1.15)))
        if let cursor { self.cursor = BrushCursorOverlayState(worldPosition: cursor.worldPosition, worldNormal: cursor.worldNormal, radiusMeters: radius) }
        editor.onRequestViewportRedraw?()
        return true
    }

    // MARK: - Fill and layers

    func fill(faces: Set<UInt64>? = nil, editor: DocumentEditorState) {
        let ids = faces == nil ? objects(editor) : Array(objects(editor).prefix(1))
        do {
            guard !ids.isEmpty else { throw PolyCoreError.invalidOperation("Select a shape first.") }
            if faces?.isEmpty == true { throw PolyCoreError.invalidOperation("Select faces in Edit mode first.") }
            if paintsLines { _ = editor.commit(try ColorPainting.fillLineWeight(ids, weight: lineWeight, faces: faces, in: editor.committedSnapshot)); return }
            let isFirst = isUnpainted(editor)
            if editor.commit(try ColorPainting.fill(ids, color: ink, faces: faces, paletteSlot: paletteSlot, in: editor.committedSnapshot)), isFirst { editor.showFirstColors() }
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    /// Changes the color layers of the active shape.
    func edit(_ label: String, editor: DocumentEditorState, _ change: (MeshHandle) throws -> MeshHandle) {
        guard let mesh = editor.activeMeshHandle else { return }
        do { _ = editor.commit(.replaceMesh(meshID: mesh.meshID, newMesh: try change(mesh), label: label)) }
        catch { editor.reportTransientError(error.localizedDescription) }
    }

    func removeLayer(_ id: UInt32, editor: DocumentEditorState) {
        guard let object = editor.selection.activeObjectID else { return }
        do { _ = editor.commit(try ColorPainting.removeLayer(id, of: object, in: editor.committedSnapshot)) }
        catch { editor.reportTransientError(error.localizedDescription) }
    }

    /// Commands from the palette, without the "colors." in front.
    func run(_ name: String, editor: DocumentEditorState) {
        switch name {
        case "paint":
            if isOn { editor.setTexturePaintMode(false) } else {
                editor.setWorkspace(.uvMaterials)
                choose(true, in: editor)
            }
        case "fill": fill(editor: editor)
        case "fillFaces": fill(faces: selectedFaces(editor), editor: editor)
        default: break
        }
    }

    /// Waits until the shapes can be painted. For checks.
    func settle(_ editor: DocumentEditorState) async {
        prepare(editor)
        while let task = building?.task { await task.value }
    }
}
