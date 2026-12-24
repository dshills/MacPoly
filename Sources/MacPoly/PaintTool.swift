import AppKit
import PolyCore
import PolyEvaluation
import PolyStorage
import SwiftUI
import simd

/// Paints on the surface under the pointer. The rules live in PolyCore; this keeps the settings, prepares the surface
/// beside the interface and turns every stroke, fill and layer change into one document command.
@MainActor
@Observable
final class PaintTool {
    enum Tool: String, CaseIterable, Identifiable {
        case brush, erase, smear, blur, clone, fill, gradient
        var id: String { rawValue }
        var isStroke: Bool { self != .fill && self != .gradient }
    }
    enum Reach: String, CaseIterable, Identifiable {
        case object, faces, island, similar
        var id: String { rawValue }
    }
    enum Tip: Hashable { case builtIn(PaintTip), picture(PaintPicture) }

    struct Overlay: Equatable {
        var picture: PaintPicture
        var image: NSImage
        /// Share of the canvas, so that the picture keeps its place when the window changes size.
        var center = SIMD2(0.5, 0.5)
        var width = 0.4
        var angle = 0.0
        var opacity = 0.5
        /// Dragging moves the picture. Off, dragging paints through it.
        var isAdjusting = true

        func size(in canvas: SIMD2<Double>) -> SIMD2<Double> {
            let w = width * canvas.x
            return [w, w * Double(picture.height) / Double(max(1, picture.width))]
        }
        func stencil(in canvas: SIMD2<Double>) -> PaintStencil {
            PaintStencil(picture: picture, center: center * canvas, size: size(in: canvas), angle: angle)
        }
    }

    // MARK: Settings

    private(set) var isOn = false
    var tool = Tool.brush
    var brush = PaintBrush()
    var tip = Tip.builtIn(.round)
    /// Colors the paint in place of one flat color.
    var texture: PaintPicture?
    var usesColor = true { didSet { settingsChanged() } }
    var color = SIMD3(0.80, 0.20, 0.15)
    var usesRoughness = false { didSet { settingsChanged() } }
    var roughness = 0.5
    var usesMetalness = false { didSet { settingsChanged() } }
    var metalness = 0.0
    var usesHeight = false { didSet { settingsChanged() } }
    var height = 0.8
    /// Paints the mask of the layer. White shows the layer, black hides it.
    var paintsMask = false { didSet { settingsChanged() } }
    var maskValue = 0.0
    var reach = Reach.object
    var tolerance = 0.1
    var gradientIsRadial = false
    var gradientFades = true
    var gradientColor = SIMD3(0.10, 0.25, 0.70)
    var overlay: Overlay?
    var newSize = 2048

    // MARK: State

    /// What has to happen before this material can be painted.
    private(set) var inspection: PaintTarget.Inspection?
    private(set) var problem: String?
    private(set) var isPreparing = false
    private(set) var isWorking = false
    private(set) var activeSlot = 0
    var activeLayerID: UUID? { didSet { if oldValue != activeLayerID { settingsChanged() } } }
    /// Opacity while its slider moves.
    private(set) var draftOpacity: Double?
    private(set) var draftBump: Double?
    /// Canvas place of the pointer and radius of the brush there, in points.
    private(set) var pointer: (place: SIMD2<Double>, radius: Double)?
    private(set) var cloneMark: SIMD3<Double>?
    private(set) var gradientLine: (start: SIMD2<Double>, end: SIMD2<Double>)?

    private struct Key: Equatable {
        let object: ObjectID
        let slot: Int
        let mesh: ObjectIdentifier
        let matrix: simd_double4x4
        let document: DocumentID
        let revision: UInt64
        let settings: Int
    }
    private struct Ready: Sendable {
        let mesh: MeshHandle
        let matrix: simd_double4x4
        let target: PaintTarget
        /// Has at least one layer.
        let stack: PaintStack
        let surface: PaintSurface
        let compositor: PaintCompositor
        let rehearsal: PaintRehearsal?
    }
    /// Result of work that runs beside the interface.
    private final class Job: @unchecked Sendable {
        let group = DispatchGroup()
        let isStroke: Bool
        let token: HistoryRequest?
        var result: Swift.Result<DocumentCommand, any Error>?
        private let lock = NSLock()
        private var stopped = false
        var isCancelled: Bool { lock.withLock { stopped } }
        func cancel() { lock.withLock { stopped = true } }
        init(isStroke: Bool, token: HistoryRequest?) { self.isStroke = isStroke; self.token = token }
    }
    private struct Handed<T>: @unchecked Sendable { let value: T }

    @ObservationIgnored private(set) var stroke: PaintStroke?
    @ObservationIgnored private var key: Key?
    @ObservationIgnored private var ready: Ready?
    @ObservationIgnored private var preparing: Task<Void, Never>?
    @ObservationIgnored private var job: Job?
    @ObservationIgnored private var cloneSource: (hit: PaintSurface.Hit, surface: PaintSurface)?
    @ObservationIgnored private var gradientHit: PaintSurface.Hit?
    @ObservationIgnored private var gradientView: PaintView?
    @ObservationIgnored private var settings = 0
    @ObservationIgnored private var strokes: UInt32 = 0
    @ObservationIgnored private var delayed: Task<Void, Never>?
    @ObservationIgnored weak var editor: DocumentEditorState?

    var activeStroke: (any PaintPreviewSource)? { stroke }

    var values: PaintValues {
        PaintValues(color: usesColor ? color : nil, roughness: usesRoughness ? roughness : nil, metalness: usesMetalness ? metalness : nil,
                    height: usesHeight ? height : nil)
    }

    /// Material that paint goes to, also when wear covers it.
    var materialID: MaterialID? {
        guard let editor, let id = editor.selection.activeObjectID else { return nil }
        return editor.committedSnapshot.unwornMaterialID(objectID: id, slot: activeSlot)
    }
    var stack: PaintStack? { materialID.flatMap { editor?.committedSnapshot.paintStacks[$0] } }
    var layer: PaintLayer? {
        guard let layers = stack?.layers else { return nil }
        return layers.first { $0.id == activeLayerID } ?? layers.last
    }

    // MARK: - Mode

    func setOn(_ on: Bool, in editor: DocumentEditorState) {
        self.editor = editor
        guard on != isOn else { return }
        if on {
            isOn = true
            if covers(editor.committedSnapshot) { editor.paintSceneChanged() } else { sceneChanged() }
        } else {
            cancelStroke()
            finish()
            let covered = covers(editor.committedSnapshot)
            isOn = false
            release()
            pointer = nil
            if covered { editor.paintSceneChanged() }
        }
    }

    func close() {
        job?.cancel()
        job = nil
        stroke = nil
        isOn = false
        release()
    }

    private func release() {
        preparing?.cancel()
        preparing = nil
        delayed?.cancel()
        key = nil
        ready = nil
        cloneSource = nil
        cloneMark = nil
        gradientLine = nil
        inspection = nil
        problem = nil
        isPreparing = false
    }

    /// New maps get another size.
    func sizeChanged() { settingsChanged() }

    private func settingsChanged() {
        settings += 1
        sceneChanged()
    }

    // MARK: - Preparation

    /// Follows the scene. Cheap when nothing that matters here has changed.
    func sceneChanged() {
        guard isOn, stroke == nil, job == nil, let editor else { return }
        guard let id = editor.selection.activeObjectID, editor.committedSnapshot.objects[id]?.kind.meshData != nil, let packet = editor.currentPacket,
              let instance = packet.instances.first(where: { $0.objectID == id }), let mesh = packet.meshes[instance.contentKey]?.meshHandle else {
            release()
            return
        }
        let matrix = instance.worldMatrix, document = editor.committedSnapshot
        let new = Key(object: id, slot: activeSlot, mesh: ObjectIdentifier(mesh), matrix: matrix, document: document.documentID,
                      revision: document.revision, settings: settings)
        guard new != key else { return }
        let old = key
        key = new
        if old?.object != id || old?.document != document.documentID {
            activeSlot = 0
            key = Key(object: id, slot: 0, mesh: new.mesh, matrix: matrix, document: new.document, revision: new.revision, settings: settings)
            inspection = nil
            cloneSource = nil
            cloneMark = nil
        }
        preparing?.cancel()
        let slot = activeSlot, wanted = activeLayerID, values = paintsMask ? PaintValues() : values, size = newSize, wantedKey = key
        // The same shape keeps its surface, and paint never changes what lies below the layers.
        let kept = ready.flatMap { $0.mesh === mesh && $0.matrix == matrix && $0.target.objectID == id && $0.target.slot == slot ? $0 : nil }
        ready = nil
        if let kept, let quick = try? Self.reuse(kept, in: document), !quick.stack.needsMaps(for: values) {
            ready = quick
            (problem, isPreparing) = (nil, false)
            inspection?.needsImages = nil
            return
        }
        isPreparing = true
        let pause = old != nil && old?.object == id && (old?.mesh != new.mesh || old?.matrix != matrix)
        preparing = Task { [weak self] in
            // A shape that is still changing is read once it rests.
            if pause { try? await Task.sleep(for: .milliseconds(200)) }
            guard !Task.isCancelled else { return }
            let work = Task.detached(priority: .userInitiated) {
                try Self.prepare(kept, mesh: mesh, matrix: matrix, object: id, slot: slot, layer: wanted, values: values, size: size, in: document)
            }
            let result = await withTaskCancellationHandler { await work.result } onCancel: { work.cancel() }
            guard let self, !Task.isCancelled, self.key == wantedKey else { return }
            self.isPreparing = false
            switch result {
            case .success(let made):
                self.inspection = made.inspection ?? self.inspection
                self.ready = made.ready
                self.problem = nil
            case .failure(is CancellationError): self.key = nil
            case .failure(let error): self.problem = error.localizedDescription
            }
        }
    }

    private nonisolated static func reuse(_ old: Ready, in document: DocumentSnapshot) throws -> Ready? {
        guard let id = document.unwornMaterialID(objectID: old.target.objectID, slot: old.target.slot), let stack = document.paintStacks[id], !stack.layers.isEmpty,
              id == old.target.materialID, stack.hasSameBase(as: old.stack), old.compositor.reads(document.images, below: stack) else { return nil }
        let target = try PaintTarget(objectID: old.target.objectID, slot: old.target.slot, in: document)
        return Ready(mesh: old.mesh, matrix: old.matrix, target: target, stack: stack, surface: old.surface, compositor: old.compositor, rehearsal: nil)
    }

    private nonisolated static func prepare(_ kept: Ready?, mesh: MeshHandle, matrix: simd_double4x4, object: ObjectID, slot: Int, layer: UUID?, values: PaintValues,
                                            size: Int, in document: DocumentSnapshot) throws -> (inspection: PaintTarget.Inspection?, ready: Ready?) {
        let stop: @Sendable () -> Bool = { Task.isCancelled }
        let found = try PaintTarget.inspect(objectID: object, slot: slot, in: document)
        try Task.checkCancellation()
        if found.obstacle != nil || found.needsImages != nil { return (found, nil) }
        switch found.layout {
        case .needsUnwrap, .blocked: return (found, nil)
        case .good, .shared: break
        }
        guard !document.effectiveLocked(objectID: object) else { return (found, nil) }
        let hasMaps = document.unwornMaterialID(objectID: object, slot: slot).flatMap { document.materials[$0] }.map { !PaintedFields($0).bindings.isEmpty } ?? false
        let target = try PaintTarget(objectID: object, slot: slot, in: document, size: hasMaps ? nil : size)
        let stack = target.stack.layers.isEmpty ? try target.stack.applying(.add(PaintLayer(name: "Layer 1"))) : target.stack
        let reused = kept.flatMap { $0.surface.width == stack.width && $0.surface.height == stack.height && $0.surface.isTiled == stack.isTiled
            && $0.stack.uvLayerID == stack.uvLayerID ? $0.surface : nil }
        let shape = try stack.uvLayerID.map { try mesh.settingRenderUVLayer($0) } ?? mesh
        let surface = try reused ?? PaintSurface(mesh: shape, transform: matrix, width: stack.width, height: stack.height, isTiled: stack.isTiled)
        try surface.prepare(slot: slot, isCancelled: stop)
        try Task.checkCancellation()
        let compositor = kept.flatMap { $0.stack.hasSameBase(as: stack) && $0.compositor.reads(target.images, below: stack) ? $0.compositor : nil } ?? PaintCompositor(images: target.images)
        let rehearsal = try compositor.rehearse(stack, values: values, isCancelled: stop)
        return (found, Ready(mesh: mesh, matrix: matrix, target: target, stack: stack, surface: surface, compositor: compositor, rehearsal: rehearsal))
    }

    // MARK: - What the canvas shows

    private func covers(_ snapshot: DocumentSnapshot) -> Bool {
        guard isOn, let editor, let id = editor.selection.activeObjectID, let object = snapshot.objects[id] else { return false }
        return object.surfaceWear?.slots.contains { $0.index == activeSlot && $0.worn != nil && $0.original != nil } == true
    }

    /// The scene with a stroke's new maps in it, and without the wear that would hide the paint. Nil when nothing differs.
    func shown(_ snapshot: DocumentSnapshot) -> DocumentSnapshot? {
        guard isOn, let id = editor?.selection.activeObjectID else { return nil }
        let rehearsal = stroke == nil ? nil : ready?.rehearsal, covered = covers(snapshot)
        guard rehearsal != nil || covered, var object = snapshot.objects[id], case .mesh(var data) = object.kind else { return nil }
        var made = snapshot
        if let ready, let rehearsal {
            for image in rehearsal.images { made.images[image.id] = image }
            let target = ready.target
            made.materials[target.materialID] = rehearsal.shown(snapshot.materials[target.materialID] ?? target.material, before: target.before)
        }
        let below = snapshot.unwornMaterialID(objectID: id, slot: activeSlot) ?? ready?.target.materialID
        if let below, made.materials[below] != nil, activeSlot < 1024 {
            while data.materialSlots.count <= activeSlot { data.materialSlots.append(nil) }
            data.materialSlots[activeSlot] = below
            object.kind = .mesh(data)
            made.objects[id] = object
        }
        return made
    }

    // MARK: - Pointer

    func hover(_ place: SIMD2<Double>, view: PaintView?) {
        guard isOn, let view, tool.isStroke else { pointer = nil; return }
        var radius = brush.radius
        if brush.sizing == .scene, let ray = view.ray(at: place) {
            let hit = ready?.surface.hit(origin: ray.origin, direction: ray.direction)
            radius = min(2000, brush.radius / view.pointLength(at: hit?.point ?? ready.map { SIMD3($0.matrix.columns.3.x, $0.matrix.columns.3.y, $0.matrix.columns.3.z) } ?? .zero))
        }
        pointer = (place, radius)
    }
    func leave() { pointer = nil }

    /// Why a press would do nothing, or nil.
    private func obstacle() -> String? {
        if let problem { return problem }
        if let reason = inspection?.obstacle { return reason }
        if let editor, let id = editor.selection.activeObjectID, let object = editor.committedSnapshot.objects[id] {
            if editor.committedSnapshot.effectiveLocked(objectID: id) { return "‘\(object.name)’ is locked. Unlock it in the scene panel first." }
        } else { return "Select a shape to paint on." }
        switch inspection?.layout {
        case .needsUnwrap(let reason)?: return "\(reason) Choose Unwrap in the Paint panel first."
        case .blocked(let reason)?: return reason
        default: break
        }
        if inspection?.needsImages != nil { return "This material is made with nodes. Turn it into images in the Paint panel first." }
        if ready == nil { return "The surface is still being prepared. Try again in a moment." }
        return nil
    }

    func press(_ place: SIMD2<Double>, view: PaintView?, pressure: Double) -> Bool {
        guard isOn, let editor, let view, !editor.hasActivePreview else { return false }
        if let job, !job.isStroke {
            editor.statusBannerMessage = "The last fill is still running."
            return false
        }
        finish()
        if let reason = obstacle() { editor.reportTransientError(reason); return false }
        guard let ready, let ray = view.ray(at: place) else { return false }
        let hit = ready.surface.hit(origin: ray.origin, direction: ray.direction)
        if let hit, hit.slot != activeSlot {
            let covered = covers(editor.committedSnapshot)
            activeSlot = hit.slot
            activeLayerID = nil
            let name = materialID.flatMap { editor.committedSnapshot.materials[$0]?.name } ?? "a part without a material"
            editor.statusBannerMessage = "Now painting on \(name). Drag again to paint."
            if covered || covers(editor.committedSnapshot) { editor.paintSceneChanged() }
            sceneChanged()
            return false
        }
        switch tool {
        case .fill:
            guard let hit else { return false }
            fill(at: hit, gradient: nil, view: view)
            return false
        case .gradient:
            guard let hit else { return false }
            gradientHit = hit
            gradientView = view
            gradientLine = (place, place)
            return true
        default: break
        }
        do {
            strokes &+= 1
            var brush = brush
            brush.tool = PaintBrush.Tool(rawValue: tool == .brush ? "paint" : tool.rawValue) ?? .paint
            brush.values = values
            brush.mask = paintsMask ? maskValue : nil
            brush.seed = strokes
            brush.tip = nil
            switch tip {
            case .builtIn(let tip): brush.tip = tip.picture
            case .picture(let picture): brush.tip = picture
            }
            brush.picture = tool == .brush ? texture : nil
            let source = cloneSource.flatMap { $0.surface === ready.surface ? $0.hit : nil }
            let made = try PaintStroke(stack: ready.stack, layer: layerID(in: ready.stack), surface: ready.surface, slot: activeSlot, compositor: ready.compositor,
                                       brush: brush, view: view, stencil: overlay?.stencil(in: view.size), cloneSource: source, maps: ready.rehearsal?.maps)
            try made.move(to: place, pressure: pressure)
            stroke = made
            if ready.rehearsal != nil { editor.paintSceneChanged() } else { editor.onRequestViewportRedraw?() }
            return true
        } catch {
            editor.reportTransientError(error.localizedDescription)
            return false
        }
    }

    private func layerID(in stack: PaintStack) -> UUID {
        activeLayerID.flatMap { stack.index(of: $0) == nil ? nil : $0 } ?? stack.layers.last?.id ?? UUID()
    }

    func drag(_ place: SIMD2<Double>, view: PaintView?, pressure: Double) {
        if let line = gradientLine { gradientLine = (line.start, place); return }
        guard let stroke else { return }
        hover(place, view: view)
        do {
            try stroke.move(to: place, pressure: pressure)
            editor?.onRequestViewportRedraw?()
        } catch {
            cancelStroke()
            editor?.reportTransientError(error.localizedDescription)
        }
    }

    func releasePress() {
        if let line = gradientLine {
            gradientLine = nil
            guard let hit = gradientHit, let view = gradientView, simd_distance(line.start, line.end) > 3 else { return }
            fill(at: hit, gradient: PaintGradient(isRadial: gradientIsRadial, start: line.start, end: line.end,
                                                  endColor: gradientFades || paintsMask ? nil : gradientColor), view: view)
            return
        }
        guard let stroke, let ready else { return }
        do {
            try stroke.end()
            guard stroke.hasChanges else { cancelStroke(); return }
        } catch {
            cancelStroke()
            editor?.reportTransientError(error.localizedDescription)
            return
        }
        if stroke.isFull { editor?.statusBannerMessage = "The stroke reached its memory limit. Lift the brush and go on with a new one." }
        else if stroke.missedUVs { editor?.statusBannerMessage = "Some faces have no place in the UV map and stayed unpainted." }
        let label = switch tool {
        case .erase: "Erase Paint"
        case .smear: "Smear Paint"
        case .blur: "Blur Paint"
        case .clone: "Clone Paint"
        default: paintsMask ? "Paint Mask" : "Paint"
        }
        activeLayerIDQuietly(stroke.layerID)
        let handed = Handed(value: stroke)
        run(isStroke: true) { stop in
            try ready.target.command(label, to: handed.value.result(), compositor: ready.compositor, isCancelled: stop)
        }
    }

    /// Selecting the layer that is painted anyway needs no new preparation.
    private func activeLayerIDQuietly(_ id: UUID) {
        guard activeLayerID != id else { return }
        let old = settings, oldKey = key
        activeLayerID = id
        settings = old
        key = oldKey
    }

    func cancelStroke() {
        gradientLine = nil
        guard stroke != nil, job == nil else { return }
        let showed = ready?.rehearsal != nil
        stroke = nil
        // Particles that were solved during the stroke are waiting to be shown.
        if showed || editor?.currentPacket?.awaitsParticles == true { editor?.paintSceneChanged() } else { editor?.onRequestViewportRedraw?() }
    }

    /// Option-click on the surface.
    func setCloneSource(at place: SIMD2<Double>, view: PaintView?) {
        guard isOn, tool == .clone, let ready, let ray = view?.ray(at: place) else { return }
        guard let hit = ready.surface.hit(origin: ray.origin, direction: ray.direction), hit.tile != nil else {
            editor?.reportTransientError("Option-click a painted place on the shape.")
            return
        }
        cloneSource = (hit, ready.surface)
        cloneMark = hit.point
    }

    // MARK: - Fill

    nonisolated static let noFaces = "No faces are selected. Press Tab for Edit mode, select faces, then press Tab again."

    /// Faces that were selected when Edit mode was left, by object. Object mode has no face selection, but painting needs it.
    private var pickedFaces: [ObjectID: Set<UInt64>] = [:]

    func keepFaces(of selection: SelectionState) {
        for id in selection.selectedObjectIDs {
            let faces = selection.components(for: id).faces
            pickedFaces[id] = faces.isEmpty ? nil : faces
        }
    }

    /// Selected faces of the edited shape, or those selected when Edit mode was left.
    var selectedFaces: Set<UInt64> {
        guard let selection = editor?.selection else { return [] }
        if selection.mode == .edit || !selection.selectedFaceIDs.isEmpty { return selection.selectedFaceIDs }
        return selection.activeObjectID.flatMap { pickedFaces[$0] } ?? []
    }

    private func fill(at hit: PaintSurface.Hit, gradient: PaintGradient?, view: PaintView?) {
        guard let ready, let document = editor?.committedSnapshot else { return }
        let selected = reach == .faces ? selectedFaces : nil
        let region: PaintRegion = switch reach {
        case .object, .faces: .object
        case .island: .island(hit)
        case .similar: .similar(hit, tolerance: tolerance)
        }
        let layer = layerID(in: ready.stack), values = values, mask = paintsMask ? maskValue : nil, strength = brush.strength, slot = activeSlot
        activeLayerIDQuietly(layer)
        run { stop in
            let region = try selected.map { faces -> PaintRegion in
                // An edit since then may have removed some of them.
                let cage = document.objects[ready.target.objectID]?.kind.meshData.flatMap { document.meshes[$0.meshID] }
                let left = cage.map { mesh in withExtendedLifetime(mesh) { faces.intersection(mesh.faces.map(\.id)) } } ?? []
                guard !left.isEmpty else { throw PolyCoreError.invalidOperation(Self.noFaces) }
                return .faces(try PaintTarget.faces(left, of: ready.target.objectID, on: ready.mesh, in: document))
            } ?? region
            let made = try ready.stack.filling(region, layer: layer, values: values, mask: mask, strength: strength, gradient: gradient, view: view,
                                               surface: ready.surface, slot: slot, compositor: ready.compositor, isCancelled: stop)
            return try ready.target.command(gradient == nil ? "Fill" : "Gradient", to: made, compositor: ready.compositor, isCancelled: stop)
        }
    }

    // MARK: - Layers

    /// Changes the layer list. Works before the surface is ready, because it needs none.
    func edit(_ edit: PaintLayerEdit) {
        guard let editor, let id = editor.selection.activeObjectID, prepareForEdit() else { return }
        let document = editor.committedSnapshot, slot = activeSlot, size = newSize
        let compositor = ready?.compositor, base = ready?.stack
        if case .add(let layer, _) = edit { activeLayerIDQuietly(layer.id) }
        if case .duplicate(_, let copy) = edit { activeLayerIDQuietly(copy) }
        if case .mergeDown(let id) = edit, let stack, let i = stack.index(of: id), i > 0 { activeLayerIDQuietly(stack.layers[i - 1].id) }
        run { stop in
            let known = document.unwornMaterialID(objectID: id, slot: slot).flatMap { document.materials[$0] }
            let target = try PaintTarget(objectID: id, slot: slot, in: document, size: known.map { !PaintedFields($0).bindings.isEmpty } == true ? nil : size)
            let made = try target.stack.applying(edit)
            let tools = compositor.flatMap { base?.hasSameBase(as: target.stack) == true && $0.reads(document.images, below: target.stack) ? $0 : nil } ?? PaintCompositor(images: target.images)
            return try target.command(edit.label, to: made, compositor: tools, isCancelled: stop)
        }
    }

    private func prepareForEdit() -> Bool {
        finish()
        guard job == nil, stroke == nil else {
            editor?.statusBannerMessage = "The last change is still running."
            return false
        }
        return true
    }

    /// Sliders move often. The change is made once they rest.
    func setOpacity(_ value: Double) {
        guard let layer else { return }
        draftOpacity = value
        later { $0.edit(.change(layer.id, opacity: value)) }
    }
    func setBump(_ value: Double) {
        draftBump = value
        later { $0.edit(.bump(value)) }
    }
    private func later(_ action: @escaping @MainActor (PaintTool) -> Void) {
        delayed?.cancel()
        delayed = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            action(self)
            (self.draftOpacity, self.draftBump) = (nil, nil)
        }
    }

    func removeAll(keepingMaps: Bool) {
        guard let editor, let id = materialID, prepareForEdit(), let stack else { return }
        _ = editor.commit(.setPaintLayers(.remove(stack, from: id, keepingMaps: keepingMaps, objectID: editor.selection.activeObjectID)))
        activeLayerID = nil
    }

    /// Unwraps, or turns nodes into images, and adds the first layer.
    func setUp(unwrap: Bool, separateTiles: Bool = false) {
        guard let editor, let id = editor.selection.activeObjectID, prepareForEdit() else { return }
        let document = editor.committedSnapshot, slot = activeSlot, size = newSize, layer = PaintLayer(name: "Layer 1")
        activeLayerIDQuietly(layer.id)
        run { stop in
            let target = try PaintTarget(objectID: id, slot: slot, in: document, size: size, unwrap: unwrap, separateTiles: separateTiles ? true : nil)
            return try target.command(unwrap ? "Unwrap to Paint" : "Set Up Paint", to: target.stack.applying(.add(layer)),
                                      compositor: PaintCompositor(images: target.images), isCancelled: stop)
        }
    }

    /// Gives this object a copy of the material, with the paint, so that the other objects stay as they are.
    func makeOwnMaterial() {
        guard let editor, let object = editor.selection.activeObjectID, let id = materialID, prepareForEdit() else { return }
        guard editor.committedSnapshot.objects[object]?.surfaceWear == nil else {
            editor.reportTransientError("Remove wear and dirt first. It belongs to the shared material.")
            return
        }
        let copy = MaterialID()
        let name = (editor.committedSnapshot.materials[id]?.name ?? "Material") + " (" + (editor.committedSnapshot.objects[object]?.name ?? "Copy") + ")"
        _ = editor.commit(.batch(commands: [.duplicateMaterial(materialID: id, newID: copy, newName: name),
                                            .assignMaterial(objectID: object, slotIndex: activeSlot, materialID: copy)], label: "Make Material Its Own"))
    }

    // MARK: - Pictures

    static func loadPicture(for editor: DocumentEditorState) -> (PaintPicture, NSImage)? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a PNG or JPEG picture."
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do { return try picture(at: url) } catch {
            editor.reportTransientError("This picture could not be read. \(error.localizedDescription)")
            return nil
        }
    }

    static func picture(at url: URL) throws -> (PaintPicture, NSImage) {
        let data = try Data(contentsOf: url)
        let header = try ImageHeaderInspector.inspect(data: data, memberName: url.lastPathComponent)
        let made = try PaintPicture(PolyCore.ImageResource(name: url.lastPathComponent, format: header.format, width: header.width, height: header.height, encodedBytes: data))
        return (made, NSImage(data: data) ?? NSImage())
    }

    func placeOverlay(_ picture: PaintPicture, _ image: NSImage) { overlay = Overlay(picture: picture, image: image) }

    // MARK: - Work beside the interface

    private func run(isStroke: Bool = false, _ make: @escaping @Sendable (@escaping @Sendable () -> Bool) throws -> DocumentCommand) {
        // Other commands wait for a stroke. Everything else is dropped when the document moved on.
        let job = Job(isStroke: isStroke, token: isStroke ? nil : editor?.history.request)
        self.job = job
        isWorking = !isStroke
        DispatchQueue.global(qos: .userInitiated).async(group: job.group) {
            job.result = Swift.Result { try make { job.isCancelled } }
            Task { @MainActor [weak self] in self?.complete(job) }
        }
    }

    /// Takes a finished stroke into the document now, for commands that must come after it.
    func finish() {
        guard let job, job.isStroke else { return }
        job.group.wait()
        complete(job)
    }

    func cancelWork() {
        guard let job, !job.isStroke else { return }
        job.cancel()
        self.job = nil
        isWorking = false
        editor?.statusBannerMessage = "Stopped. Nothing changed."
        sceneChanged()
    }

    private func complete(_ job: Job) {
        guard self.job === job, let result = job.result, let editor else { return }
        self.job = nil
        isWorking = false
        let showed = stroke != nil && ready?.rehearsal != nil
        stroke = nil
        var done = false
        switch result {
        case .success(let command):
            if let token = job.token, !editor.history.accepts(token) {
                editor.reportTransientError("The document changed in the meantime. Nothing was applied. Try again.")
            } else { done = editor.commit(command) }
        case .failure(is CancellationError): break
        case .failure(let error): editor.reportTransientError(error.localizedDescription)
        }
        if done, editor.shadingMode == .solid || editor.shadingMode == .wireframe {
            editor.shadingMode = .materialPreview
            editor.reevaluateScene()
        }
        if !done { if showed { editor.paintSceneChanged() } else { editor.onRequestViewportRedraw?() } }
        sceneChanged()
    }

    /// Waits for everything that runs. Tests and pictures use it.
    func settle() async {
        for _ in 0..<2000 {
            sceneChanged()
            if !isPreparing && job == nil { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}
