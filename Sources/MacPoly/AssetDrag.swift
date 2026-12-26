import AppKit
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import simd
import SwiftUI

/// Something in the Library that can be clicked or dragged into the scene.
struct LibraryItem {
    enum Origin {
        case asset(AssetEntry)
        /// A downloaded project can go away with its cache. Always bring in a local copy.
        case downloaded(AssetEntry)
        /// One of MacPoly's own models or materials. It is made in an empty project and brought in from there.
        case builtIn(@MainActor (DocumentEditorState) -> Void)
        /// Changes the material of the selected object directly.
        case nodes(@MainActor (DocumentEditorState) -> Void)
    }
    let title: String
    let kind: AssetTarget.Kind
    let origin: Origin
    var isMaterial: Bool { kind == .material }
    /// Goes onto something that is already there.
    var needsMesh: Bool { [.material, .nodes, .group, .pose].contains(kind) }
    var isModel: Bool { kind == .object || kind == .collection }
}

/// An item that was read and measured, ready to be placed.
struct ReadyAsset: Sendable {
    let target: AssetTarget
    let source: DocumentSnapshot
    let url: URL?
    var method: AssetMethod
    let bounds: BoundingBox3d
    /// The source is the open project with changes that may not be on disk.
    var isUnsaved = false
    var skyOnly = false

    /// Reads and measures an item. `home` is the project whose window shows the Library.
    @MainActor
    static func prepare(_ item: LibraryItem, home: DocumentSnapshot, method: AssetMethod) -> Task<ReadyAsset?, any Error> {
        switch item.origin {
        case .nodes: return Task { nil }
        case .builtIn(let make):
            let scratch = DocumentEditorState(initialSnapshot: .makeEmpty(name: item.title))
            make(scratch)
            var scene = scratch.snapshot
            if item.isModel { scene.dressModels() }
            return Task.detached(priority: .userInitiated) {
                let target: AssetTarget
                if item.isMaterial {
                    guard let id = scene.materials.keys.first else { throw LibraryError("“\(item.title)” could not be made.") }
                    target = .material(id)
                } else {
                    let tops = scene.objectOrder.filter { scene.objects[$0]?.parentID == nil }
                    guard let first = tops.first else { throw LibraryError("“\(item.title)” could not be made.") }
                    if tops.count == 1 { target = .object(first) } else { target = .collection(scene.gather(into: item.title)) }
                }
                return try measured(target, scene, url: nil, method: method == .link ? .reuse : method)
            }
        case .asset(let entry), .downloaded(let entry):
            let use: AssetMethod
            if case .downloaded = item.origin, method == .link { use = .reuse } else { use = method }
            let skyOnly: Bool
            if case .downloaded = item.origin { skyOnly = entry.target.kind == .world } else { skyOnly = false }
            let isHome = entry.projectID == home.documentID
            return Task.detached(priority: .userInitiated) {
                if isHome { return try measured(entry.target, home, url: entry.url, method: use, isUnsaved: true) }
                guard let url = entry.url else { throw LibraryError("Save the project with “\(entry.name)” first.") }
                var ready = try measured(entry.target, LibraryArchive.read(url), url: url, method: use)
                ready.skyOnly = skyOnly
                return ready
            }
        }
    }

    private static func measured(_ target: AssetTarget, _ source: DocumentSnapshot, url: URL?, method: AssetMethod, isUnsaved: Bool = false) throws -> Self {
        let extract = try AssetExtract(target, from: source) // Also finds out that something is missing before the drop.
        let bounds = extract.root == nil ? .empty : SceneEvaluator().evaluate(snapshot: extract.snapshot, frame: 0).sceneBounds
        return Self(target: target, source: source, url: url, method: method, bounds: bounds, isUnsaved: isUnsaved)
    }

    /// The edit that brings the item into a project. Runs away from the main thread.
    func placed(in document: DocumentSnapshot, file: URL?, placement: simd_double4x4, slot: AssetImport.Slot?) throws -> AssetImport {
        var source = source
        if method == .link, document.documentID != source.documentID {
            guard let url else { throw LibraryError("Save the project with this asset first. Then it can be linked.") }
            if isUnsaved { source = try LibraryArchive.read(url) }
        }
        var slot = slot
        if target.kind == .material, let place = slot, source.materials[MaterialID(target.id)]?.tintDepth ?? 0 > 0 {
            slot = .init(objectID: place.objectID, index: place.index, depth: ColorDepthFit.depth(of: place.objectID, slot: place.index, in: document))
        }
        return try AssetImport(target, from: source, path: url.map { LibraryArchive.reference(to: $0, from: file) } ?? source.name,
                               method: method, into: document, placement: placement, slot: slot, skyOnly: skyOnly)
    }
}

private extension DocumentSnapshot {
    /// Puts everything into one collection, so that a model made of several objects moves as one.
    mutating func gather(into name: String) -> CollectionID {
        let id = CollectionID()
        collections[id] = CollectionNode(id: id, name: name, parentID: rootCollectionID,
                                         childCollectionIDs: collections[rootCollectionID]?.childCollectionIDs ?? [],
                                         objectIDs: objects.values.filter { $0.collectionID == rootCollectionID }.map(\.id).sorted())
        for child in collections[id]?.childCollectionIDs ?? [] { collections[child]?.parentID = id }
        for object in collections[id]?.objectIDs ?? [] { objects[object]?.collectionID = id }
        collections[rootCollectionID]?.childCollectionIDs = [id]
        collections[rootCollectionID]?.objectIDs = []
        return id
    }
}

extension AssetTarget.Kind {
    /// What it is called when it is read out.
    var word: String {
        switch self {
        case .object: "model"
        case .collection: "collection"
        case .material: "material"
        case .world: "world"
        case .pose: "pose"
        case .nodes: "geometry nodes"
        case .group: "group of nodes"
        }
    }

    var symbol: String {
        switch self {
        case .object: "cube"
        case .collection: "folder"
        case .material: "paintpalette"
        case .world: "sun.horizon"
        case .pose: "figure.dance"
        case .nodes: "point.3.connected.trianglepath.dotted"
        case .group: "rectangle.3.group"
        }
    }
}

/// Where something from the Library would land.
struct AssetLanding: Equatable {
    var point = SIMD3<Double>.zero
    var normal = SIMD3<Double>(0, 1, 0)
    var isUpright = false
    /// The mesh under the pointer, for materials.
    var mesh: DropTarget?
    /// The armature that gets a pose.
    var skeleton: SkeletonID?
    /// Where a pose was dropped on the canvas.
    var place: CGPoint?
    /// Chosen with a key while dragging. Nil keeps what the Library says.
    var method: AssetMethod?
}

extension DocumentEditorState {
    /// Brings a prepared item in as one undo step. If the project changes meanwhile, the edit is worked out again.
    @discardableResult
    func place(_ item: LibraryItem, _ ready: Task<ReadyAsset?, any Error>, at landing: AssetLanding) -> Task<Bool, Never> {
        Task {
            do {
                guard !hasActivePreview else { throw LibraryError("Apply or cancel the open preview first.") }
                guard ![.material, .nodes, .group].contains(item.kind) || landing.mesh != nil else { throw LibraryError("Select an object first, or drag “\(item.title)” onto one.") }
                guard var asset = try await ready.value else {
                    guard case .nodes(let apply) = item.origin, let mesh = landing.mesh else { return false }
                    updateSelection { $0.selectSingleObject(mesh.objectID) }
                    apply(self)
                    return true
                }
                if let method = landing.method, case .asset = item.origin { asset.method = method }
                if item.kind == .pose {
                    guard let id = landing.skeleton else { throw LibraryError("Select a character with an armature first, or drag “\(item.title)” onto one.") }
                    guard let saved = asset.source.savedPose(asset.target.id) else { throw LibraryError("This pose is no longer in its project.") }
                    rig.keyOffer = nil
                    do {
                        guard try rig.use(saved.pose, names: saved.rig.jointNames, on: id, editor: self) else { return false }
                    } catch {
                        guard rig.offerKey(for: item.title, saved.pose, names: saved.rig.jointNames, on: id, at: landing.place, editor: self) else { throw error }
                        return false
                    }
                    statusBannerMessage = "“\(snapshot.skeletons[id]?.name ?? "The armature")” took the pose “\(item.title)”."
                    return true
                }
                let file = projectFile, chosen = asset
                let placement = !item.isModel ? matrix_identity_double4x4
                    : AssetPlacement.matrix(bounds: asset.bounds, point: landing.point, normal: landing.normal, upright: landing.isUpright)
                let slot = item.needsMesh ? landing.mesh.map { AssetImport.Slot(objectID: $0.objectID, index: $0.slot) } : nil
                for _ in 0..<4 {
                    let document = snapshot
                    let result = try await Task.detached(priority: .userInitiated) {
                        try chosen.placed(in: document, file: file, placement: placement, slot: slot)
                    }.value
                    guard snapshot.revision == document.revision, snapshot.documentID == document.documentID else { continue }
                    guard commit(result.command) else { return false }
                    if let id = [.nodes, .group].contains(item.kind) ? landing.mesh?.objectID : result.objectID { updateSelection { $0.selectSingleObject(id) } }
                    statusBannerMessage = ([item.kind == .world ? "The scene has a new world." : "“\(item.title)” added."] + result.notes).joined(separator: " ")
                    return true
                }
                throw LibraryError("The project kept changing. Try again.")
            } catch {
                reportTransientError(error.localizedDescription)
                return false
            }
        }
    }

    /// What a click does: a model stands in the middle of the ground, a material goes on the selected object.
    @discardableResult
    func add(_ item: LibraryItem) -> Task<Bool, Never> {
        let id = selection.activeObjectID ?? selection.selectedObjectIDs.first
        let mesh = id.flatMap { snapshot.objects[$0]?.kind.meshData == nil || snapshot.effectiveLocked(objectID: $0) ? nil : DropTarget(objectID: $0, slot: 0) }
        return place(item, ReadyAsset.prepare(item, home: snapshot, method: AssetShelf.shared.method), at: AssetLanding(mesh: mesh, skeleton: rig.likelySkeleton(self)))
    }
}

/// A drag from the Library that is under way. Items stay inside the app, so the pasteboard only says that there is one.
@MainActor
final class AssetDrag {
    static let type = NSPasteboard.PasteboardType("com.macpoly.library-item")
    static var current: AssetDrag?

    let item: LibraryItem
    let ready: Task<ReadyAsset?, any Error>
    /// Known once the item was read. Until then the canvas shows a point instead of a box.
    private(set) var bounds: BoundingBox3d?

    init(_ item: LibraryItem, home: DocumentSnapshot) {
        self.item = item
        ready = ReadyAsset.prepare(item, home: home, method: AssetShelf.shared.method)
        Task { bounds = try? await ready.value?.bounds }
    }

    func hint(for landing: AssetLanding, on mesh: String?) -> String {
        var isAsset = false
        if case .asset = item.origin { isAsset = true }
        switch item.kind {
        case .world: return "Drop to use this world"
        case .material: return "Drop on “\(mesh ?? "")”" + (isAsset ? (landing.method == .link ? "  ·  linked" : "  ·  ⌘ links it") : "")
        case .pose: return "Drop to pose “\(mesh ?? "")”"
        case .nodes: return "Drop to give “\(mesh ?? "")” these nodes"
        case .group: return "Drop to add “\(item.title)” to “\(mesh ?? "")”"
        case .object, .collection:
            let stand = landing.isUpright ? "Stands straight up" : "⌥ stands it straight up"
            return stand + (isAsset ? (landing.method == .link ? "  ·  linked" : "  ·  ⌘ links it") : "")
        }
    }
}

// MARK: - Where drags start

/// Lies over a tile. A click runs its action and a drag carries it to the canvas.
/// It also stands for the tile in VoiceOver, so the tile below stays hidden there.
struct AssetDragSource: NSViewRepresentable {
    let item: LibraryItem
    let picture: () -> NSImage?
    let editor: DocumentEditorState
    let chrome: StudioChrome
    var menu: [(title: String, action: () -> Void)] = []
    var hint = ""
    let click: () -> Void

    func makeNSView(context: Context) -> AssetDragView { AssetDragView() }
    func updateNSView(_ view: AssetDragView, context: Context) {
        view.source = self
        view.setAccessibilityLabel("\(item.title), \(item.kind.word)")
        view.setAccessibilityHelp(hint.isEmpty ? nil : hint)
        // The menu of a tile, for those who cannot right-click. Its first line is what a press does.
        view.setAccessibilityCustomActions(menu.dropFirst().map { entry in
            NSAccessibilityCustomAction(name: entry.title) { entry.action(); return true }
        })
    }
}

final class AssetDragView: NSView, NSDraggingSource {
    var source: AssetDragSource?
    private var start: NSPoint?
    private var asideWindow: NSWindow?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityPerformPress() -> Bool {
        source?.click()
        return source != nil
    }
    override func mouseDown(with event: NSEvent) { start = event.locationInWindow }

    override func mouseUp(with event: NSEvent) {
        if start != nil, bounds.contains(convert(event.locationInWindow, from: nil)) { source?.click() }
        start = nil
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start, let source, hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 4 else { return }
        self.start = nil
        beginDraggingSession(with: [draggingItem(for: source)], event: event, source: self)
    }

    /// Starts reading the item too, so that it is ready by the time the pointer reaches the canvas.
    func draggingItem(for source: AssetDragSource) -> NSDraggingItem {
        AssetDrag.current = AssetDrag(source.item, home: source.editor.snapshot)
        let note = NSPasteboardItem()
        note.setString(source.item.title, forType: AssetDrag.type)
        let item = NSDraggingItem(pasteboardWriter: note)
        let picture = source.picture() ?? NSImage(systemSymbolName: source.item.kind.symbol, accessibilityDescription: nil)
        let side = 72.0, middle = window.map { convert($0.mouseLocationOutsideOfEventStream, from: nil) } ?? .zero
        item.setDraggingFrame(NSRect(x: middle.x - side / 2, y: middle.y - side / 2, width: side, height: side), contents: picture)
        return item
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let entries = source?.menu, !entries.isEmpty else { return nil }
        let menu = NSMenu()
        for (index, entry) in entries.enumerated() {
            let item = menu.addItem(withTitle: entry.title, action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
        }
        return menu
    }

    @objc private func choose(_ item: NSMenuItem) { source?.menu[item.tag].action() }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .copy : []
    }

    /// Keys mean something else here: Option stands a model up straight, Command links it.
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    /// The Library covers most of the canvas, so it steps aside. It must stay open, because closing it would end the drag.
    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        guard let window, !(window.windowController is StudioWindowController) else { return }
        asideWindow = window
        window.alphaValue = 0
        window.ignoresMouseEvents = true
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        AssetDrag.current = nil
        if !operation.isEmpty { source?.chrome.panel = nil }
        asideWindow?.alphaValue = 1
        asideWindow?.ignoresMouseEvents = false
        asideWindow = nil
    }
}

// MARK: - Where drags land

extension ViewportMTKView {
    /// The Library item over the canvas, if that is what is being dragged.
    func assetDrag(_ sender: any NSDraggingInfo) -> AssetDrag? {
        sender.draggingPasteboard.types?.contains(AssetDrag.type) == true ? AssetDrag.current : nil
    }

    func assetDragMoved(_ drag: AssetDrag, _ sender: any NSDraggingInfo) -> NSDragOperation {
        guard editorState.workspace != .render, window?.attachedSheet == nil, let landing = landing(of: drag, sender) else {
            showLanding(nil, of: drag)
            return []
        }
        showLanding(landing, of: drag)
        return .copy
    }

    func assetDropped(_ drag: AssetDrag, _ sender: any NSDraggingInfo) -> Bool {
        defer { showLanding(nil, of: drag) }
        guard editorState.workspace != .render, window?.attachedSheet == nil, let landing = landing(of: drag, sender) else { return false }
        editorState.place(drag.item, drag.ready, at: landing)
        window?.makeFirstResponder(self)
        return true
    }

    private func landing(of drag: AssetDrag, _ sender: any NSDraggingInfo) -> AssetLanding? {
        let place = convert(sender.draggingLocation, from: nil)
        let keys = NSEvent.modifierFlags
        var result = switch drag.item.kind {
        case .material, .nodes, .group: dropTarget(at: place).map { AssetLanding(mesh: $0) }
        case .pose: dropTarget(at: place).flatMap { target in
            editorState.snapshot.objects[target.objectID]?.kind.meshData?.skinBinding.map { AssetLanding(mesh: target, skeleton: $0.skeletonID, place: place) }
        }
        case .world: AssetLanding?(AssetLanding())
        case .object, .collection: landing(at: place, upright: keys.contains(.option))
        }
        if keys.contains(.command) { result?.method = .link }
        return result
    }

    /// The surface under a point, else the ground, else a place as far away as what the camera looks at.
    func landing(at place: NSPoint, upright: Bool) -> AssetLanding? {
        guard let ray = worldRayForViewportPoint(place) else { return nil }
        if let hit = surface(at: place) {
            let normal = simd_dot(hit.normal, ray.direction) > 0 ? -hit.normal : hit.normal
            return AssetLanding(point: hit.point, normal: normal, isUpright: upright)
        }
        if let ground = AssetPlacement.ground(origin: ray.origin, direction: ray.direction) { return AssetLanding(point: ground, isUpright: upright) }
        let distance = max(simd_distance(editorState.editorCamera.target, ray.origin), 1)
        return AssetLanding(point: ray.origin + ray.direction * distance, isUpright: upright)
    }

    private func showLanding(_ landing: AssetLanding?, of drag: AssetDrag) {
        let shown = subviews.lazy.compactMap { $0 as? AssetLandingView }.first
        guard let landing, let projection = editorState.currentPacket?.activeCamera.viewProjMatrix else {
            shown?.removeFromSuperview()
            return
        }
        let view = shown ?? AssetLandingView(frame: bounds)
        if shown == nil {
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
        var box = drag.bounds ?? .empty
        var matrix = matrix_identity_double4x4
        if let mesh = landing.mesh { box = editorState.evaluatedBounds([mesh.objectID]) } else if box.isValid {
            matrix = AssetPlacement.matrix(bounds: box, point: landing.point, normal: landing.normal, upright: landing.isUpright)
        }
        let size = SIMD2(Double(bounds.width), Double(bounds.height))
        func screen(_ p: SIMD3<Double>) -> NSPoint? {
            CameraMath.project(worldPoint: p, viewProjection: projection, viewportSize: size).flatMap { $0.z >= 0 && $0.z <= 1 ? NSPoint(x: $0.x, y: $0.y) : nil }
        }
        view.lines = box.isValid ? AssetLandingView.edges(of: box).compactMap { a, b in
            func moved(_ p: SIMD3<Double>) -> SIMD3<Double> { let v = matrix * SIMD4(p, 1); return SIMD3(v.x, v.y, v.z) }
            guard let a = screen(moved(a)), let b = screen(moved(b)) else { return nil }
            return (a, b)
        } : []
        view.point = drag.item.isModel ? screen(landing.point) : nil
        view.hint = drag.hint(for: landing, on: landing.mesh.flatMap { editorState.snapshot.objects[$0.objectID]?.name })
        view.needsDisplay = true
    }
}

/// Shows where a dragged item will land: a box as large as the model, or a box around the mesh that gets the material.
final class AssetLandingView: NSView {
    var lines = [(NSPoint, NSPoint)]()
    var point: NSPoint?
    var hint = ""

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }

    static func edges(of box: BoundingBox3d) -> [(SIMD3<Double>, SIMD3<Double>)] {
        func corner(_ i: Int) -> SIMD3<Double> {
            SIMD3(i & 1 == 0 ? box.min.x : box.max.x, i & 2 == 0 ? box.min.y : box.max.y, i & 4 == 0 ? box.min.z : box.max.z)
        }
        return (0..<8).flatMap { a in [1, 2, 4].filter { a & $0 == 0 }.map { (corner(a), corner(a | $0)) } }
    }

    /// Says what will happen, in the same place and shape as the hint for files.
    private func drawHint() {
        guard !hint.isEmpty else { return }
        let text = NSAttributedString(string: hint, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.labelColor])
        let size = text.size()
        let box = NSRect(x: (bounds.width - size.width) / 2 - 14, y: bounds.height - 112 - size.height - 18, width: size.width + 28, height: size.height + 18)
        let capsule = NSBezierPath(roundedRect: box, xRadius: box.height / 2, yRadius: box.height / 2)
        NSColor.windowBackgroundColor.withAlphaComponent(0.92).setFill()
        capsule.fill()
        text.draw(at: NSPoint(x: box.minX + 14, y: box.minY + 9))
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath()
        for (a, b) in lines {
            path.move(to: a)
            path.line(to: b)
        }
        path.lineCapStyle = .round
        // A dark line below keeps the box visible on light and dark surfaces.
        NSColor.black.withAlphaComponent(0.45).setStroke()
        path.lineWidth = 3.5
        path.stroke()
        NSColor.controlAccentColor.setStroke()
        path.lineWidth = 1.75
        path.stroke()
        drawHint()
        guard let point else { return }
        let dot = NSBezierPath(ovalIn: NSRect(x: point.x - 5, y: point.y - 5, width: 10, height: 10))
        NSColor.controlAccentColor.setFill()
        dot.fill()
        NSColor.white.setStroke()
        dot.lineWidth = 2
        dot.stroke()
    }
}
