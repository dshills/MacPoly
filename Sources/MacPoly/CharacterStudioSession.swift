import AppKit
import Observation
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyMetal
import Metal
import SwiftUI
import simd
import UniformTypeIdentifiers

extension MacPolyDocumentController {
    @objc func openCharacterStudio(_ sender: Any?) {
        if let studio = NSApp.keyWindow?.windowController as? CharacterStudioWindow {
            studio.showWindow(nil)
            return
        }
        let doc: MacPolyDocument
        if let current = currentDocument as? MacPolyDocument {
            doc = current
        } else {
            doc = MacPolyDocument(template: .emptyScene)
            addDocument(doc)
            presentDocument(doc, forceNewWindow: true)
        }
        guard let owner = doc.windowControllers.first as? StudioWindowController else { return }
        if let studio = owner.characterStudio { studio.showWindow(nil); return }
        let studio = CharacterStudioWindow(owner: owner)
        owner.characterStudio = studio
        studio.showWindow(nil)
    }
}

@MainActor final class CharacterStudioWindow: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    let session = CharacterStudioSession()
    weak var host: StudioWindowController?

    init(owner: StudioWindowController) {
        host = owner
        let panel = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
        super.init(window: panel)
        session.owner = owner
        panel.title = "Character Studio"
        panel.tabbingMode = .disallowed
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentViewController = NSHostingController(rootView: CharacterStudioView(session: session))
        panel.contentMinSize = NSSize(width: 940, height: 630)
        let available = owner.window?.screen?.visibleFrame.size ?? NSSize(width: 1400, height: 900)
        panel.setContentSize(NSSize(width: min(1300, available.width - 52), height: min(840, available.height - 76)))
        panel.center()
        panel.delegate = self
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func windowShouldClose(_ sender: NSWindow) -> Bool { !session.busy && session.mayDiscard() }

    @objc func saveDocument(_ sender: Any?) { session.save() }
    @objc func saveDocumentAs(_ sender: Any?) { session.save(asCopy: true) }
    @objc func performStudioUndo(_ sender: Any?) { session.undo() }
    @objc func performStudioRedo(_ sender: Any?) { session.redo() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard !session.busy else { return false }
        if item.action == #selector(performStudioUndo(_:)) { item.title = "Undo Studio Edit"; return session.canUndo }
        if item.action == #selector(performStudioRedo(_:)) { item.title = "Redo Studio Edit"; return session.canRedo }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        session.stop()
        host?.characterStudio = nil
    }

    #if DEBUG
    static func checkWorkspace(_ controller: StudioWindowController) async throws {
        let studio = CharacterStudioWindow(owner: controller)
        guard let window = studio.window, let folder = InterfaceSnapshots.folder else { throw CocoaError(.fileWriteUnknown) }
        controller.characterStudio = studio
        window.setFrame(NSRect(origin: InterfaceSnapshots.origin, size: NSSize(width: 1300, height: 850)), display: true)
        studio.showWindow(nil)
        let session = studio.session
        func settle() async throws {
            let limit = ContinuousClock.now + .seconds(120)
            while (session.image == nil || session.updating || session.busy) && session.error.isEmpty && ContinuousClock.now < limit {
                try await Task.sleep(for: .milliseconds(100))
            }
            guard session.image != nil, !session.updating, !session.busy, session.error.isEmpty else {
                throw PolyCoreError.invalidOperation("Studio preview failed or timed out. \(session.error)")
            }
            try await Task.sleep(for: .milliseconds(400))
        }
        session.select(.body)
        session.field(\.height).wrappedValue = 1.79
        try await settle()
        try InterfaceSnapshots.save(window, as: "character-studio-body")
        session.select(.face)
        try await settle()
        let initial = session.image?.dataProvider?.data
        var face = session.recipe.face
        face[.jaw] = -0.15
        face[.eyeSpacing] = 0.12
        session.field(\.face).wrappedValue = face
        try await settle()
        guard let initial, let changed = session.image?.dataProvider?.data,
              !CFEqual(initial, changed), session.recipe.face == face else {
            throw PolyCoreError.invalidOperation("The face edit did not refresh.")
        }
        try InterfaceSnapshots.save(window, as: "character-studio-face")
        let url = folder.appendingPathComponent("Mira.mpcharacter")
        try session.recipe.encoded().write(to: url, options: .atomic)
        guard try StudioCharacter.read(Data(contentsOf: url)) == session.recipe else {
            throw PolyCoreError.invalidOperation("Studio recipe changed on disk.")
        }
        session.select(.pose)
        session.field(\.motion).wrappedValue = .wave
        session.step = 10
        try await settle()
        guard session.frameCount > 0 else { throw PolyCoreError.invalidOperation("No motion frames.") }
        try InterfaceSnapshots.save(window, as: "character-studio-wave")
        print("STUDIO height \(session.recipe.height) jaw \(face[.jaw]) joints \(session.joints) morphs \(session.keys) vertices \(session.vertices) wave frames \(session.frameCount)")
        session.insert()
        try await settle()
        guard controller.state.snapshot.objects.values.contains(where: { $0.figure?.face == face }) else {
            throw PolyCoreError.invalidOperation("Studio character missing from scene.")
        }
        studio.showWindow(nil)
        session.select(.face)
        try await settle()
        InterfaceSnapshots.subject = window
        InterfaceSnapshots.isReady = { session.image != nil && !session.updating && session.error.isEmpty }
    }
    #endif
}

/// A renderer belongs to one draft. Frames are bounded and keyed by all settings
/// affecting their appearance. No generated mesh is shared with a live document.
private actor CharacterStudioPreview {
    private let artist = PictureArtist()
    private var model = StudioCharacter.Preview()
    private var cached: StudioCharacter.Preview.FrameSource?
    private let useSoftware = MTLCreateSystemDefaultDevice() == nil
    private var previous: StudioCharacter?
    private var images: [Int: CGImage] = [:]
    private var lastView: Viewpoint?
    struct Viewpoint: Equatable, Sendable {
        var azimuth: Int
        var portrait: Bool
        var animated: Bool
        var zoom: Double
    }
    struct Frame: Sendable {
        let image: CGImage
        let layers: [HairLayer]
        let joints: Int, vertices: Int, keys: Int, last: Int
        let arm: Double, leg: Double
    }
    private var measure: BodyMeasure?

    func draw(_ recipe: StudioCharacter, view: Viewpoint, step: Int) async throws -> Frame {
        try Task.checkCancellation()
        if previous != recipe || lastView?.animated != view.animated || cached == nil {
            let result = try model.prepare(recipe, animated: view.animated)
            try Task.checkCancellation()
            cached = result
            previous = recipe
            images.removeAll()
            if let rig = result.scene.skeletons[result.skeletonID] {
                measure = BodyMeasure(try HumanBones(rig))
            }
        }
        if view != lastView {
            images.removeAll()
            lastView = view
        }
        guard let result = cached, let rig = result.scene.skeletons[result.skeletonID] else {
            throw PolyCoreError.invalidOperation("No Studio skeleton.")
        }
        let scene = result.scene
        let end = result.clipID.flatMap { scene.clips[$0]?.endFrame } ?? 0
        let sample = min(end, step * end / 24)
        let image: CGImage
        if let existing = images[sample] {
            image = existing
        } else {
            let h = recipe.height, u = recipe.head * h
            var middle = SIMD3<Double>(0, h * 0.51, 0)
            var radius = SIMD3(0.36, 0.51, 0.18) * h
            if view.portrait {
                middle.y = h - 0.67 * u
                let head = try HumanBones(rig).head
                let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: result.clipID, frame: sample).pose
                if let rest = rig.restWorldMatrices()[head],
                   let moved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, inOwnSpace: true).jointWorldMatrices[head] {
                    middle = (moved * rest.inverse).transformPoint(middle)
                }
                radius = SIMD3(0.68, 0.81, 0.4) * u
            }
            radius /= view.zoom
            let region = BoundingBox3d(min: middle - radius, max: middle + radius)
            let side = view.animated ? 656 : 1024
            if useSoftware {
                image = try StudioSoftwarePreview.draw(scene, frame: sample, azimuth: Double(view.azimuth),
                                                       region: region, width: side, height: side)
            } else if let rendered = try await artist.draw(.filling({ scene }, aspect: 1, frame: sample,
                                                                     azimuth: Double(view.azimuth), region: region), side: side) {
                image = rendered
            } else { throw PolyCoreError.invalidOperation("No image was returned by the preview renderer.") }
            try Task.checkCancellation()
            if lastView == view, previous == recipe { images[sample] = image }
        }
        let layers = scene.objects.values.lazy.compactMap { $0.hair?.layers }.first ?? []
        return Frame(image: image, layers: layers, joints: rig.joints.count, vertices: scene.meshes.values.reduce(0) { $0 + $1.vertexCount },
                     keys: scene.objects[result.bodyID]?.kind.meshData?.shapeKeys.count ?? 0, last: end,
                     arm: measure?.arm ?? 0, leg: measure?.leg ?? 0)
    }
}

@MainActor @Observable final class CharacterStudioSession {
    enum Section: String, CaseIterable, Identifiable {
        case body = "Body", face = "Face", expression = "Expression", surface = "Surface"
        case hair = "Hair", outfit = "Wardrobe", pose = "Motion"
        var id: Self { self }
        var icon: String {
            switch self {
            case .body: "figure.stand"
            case .face: "face.dashed"
            case .expression: "face.smiling"
            case .surface: "paintpalette"
            case .hair: "comb"
            case .outfit: "tshirt"
            case .pose: "figure.walk.motion"
            }
        }
        var closeUp: Bool { [.face, .expression, .hair, .surface].contains(self) }
    }

    weak var owner: StudioWindowController?
    var recipe = StudioCharacter()
    var section = Section.face
    var portrait = true
    var playing = false
    var animated = false
    var angle = 12
    var step = 0
    var zoom = 1.0
    var busy = false
    var updating = false
    var error = ""
    var notice = ""
    var image: CGImage?
    var hairLayers = [HairLayer]()
    var joints = 0
    var vertices = 0
    var keys = 0
    var frameCount = 0
    var arm = 0.0
    var leg = 0.0
    private var saved = StudioCharacter()
    private var recipeURL: URL?
    var isEdited: Bool { recipe != saved }
    private var previous = [StudioCharacter]()
    private var next = [StudioCharacter]()
    private var lastChange = Date.distantPast
    private var changeKey: AnyKeyPath?
    private let preview = CharacterStudioPreview()
    @ObservationIgnored private var drawing: Task<Void, Never>?
    @ObservationIgnored private var delivery: Task<Void, Never>?
    var canUndo: Bool { !previous.isEmpty }
    var canRedo: Bool { !next.isEmpty }

    func select(_ target: Section) {
        section = target
        portrait = target.closeUp
        zoom = 1
        playing = false
        animated = target == .pose
        step = animated && recipe.motion != .idle ? 10 : 0
        refresh()
    }

    func field<T>(_ path: WritableKeyPath<StudioCharacter, T>) -> Binding<T> {
        Binding(get: { self.recipe[keyPath: path] }, set: { value in
            var copy = self.recipe
            copy[keyPath: path] = value
            self.edit(copy, key: path)
        })
    }

    func edit(_ value: StudioCharacter, key: AnyKeyPath? = nil) {
        guard !busy, value != recipe else { return }
        let now = Date()
        if key == nil || key != changeKey || now.timeIntervalSince(lastChange) > 0.4 {
            previous.append(recipe)
            if previous.count > 80 { previous.removeFirst() }
        }
        changeKey = key
        lastChange = now
        next.removeAll()
        if recipe.layers != value.layers { hairLayers.removeAll() }
        recipe = value
        notice = ""
        playing = false
        refresh(debounce: key != nil)
    }

    func undo() {
        guard let old = previous.popLast() else { return }
        next.append(recipe)
        restore(old)
    }

    func redo() {
        guard let new = next.popLast() else { return }
        previous.append(recipe)
        restore(new)
    }

    private func restore(_ value: StudioCharacter) {
        changeKey = nil
        if recipe.layers != value.layers { hairLayers.removeAll() }
        recipe = value
        playing = false
        notice = ""
        refresh()
    }

    func refresh(debounce: Bool = false) {
        drawing?.cancel()
        let view = CharacterStudioPreview.Viewpoint(azimuth: angle, portrait: portrait, animated: animated, zoom: zoom)
        let value = recipe
        updating = true
        error = ""
        drawing = Task { [weak self, preview] in
            do {
                if debounce { try await Task.sleep(for: .milliseconds(140)) }
                repeat {
                    let start = ContinuousClock.now
                    let index = self?.step ?? 0
                    let frame = try await preview.draw(value, view: view, step: index)
                    try Task.checkCancellation()
                    guard let self else { return }
                    image = frame.image
                    if hairLayers != frame.layers { hairLayers = frame.layers }
                    joints = frame.joints; vertices = frame.vertices; keys = frame.keys; frameCount = frame.last
                    arm = frame.arm; leg = frame.leg
                    updating = false
                    guard playing else { return }
                    try await Task.sleep(until: start + .milliseconds(max(42, frame.last * 1000 / (30 * 24))), clock: .continuous)
                    step = (index + 1) % 24
                } while !Task.isCancelled
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                self?.error = error.localizedDescription
                self?.updating = false
                self?.playing = false
            }
        }
    }

    func stop() {
        drawing?.cancel()
        delivery?.cancel()
        playing = false
        owner = nil
    }

    func mayDiscard() -> Bool {
        guard isEdited else { return true }
        let alert = NSAlert()
        alert.messageText = "Save changes to \(recipe.name)?"
        alert.informativeText = "A Studio file keeps all editable settings. Characters already added to scenes are separate."
        for button in ["Save…", "Cancel", "Discard"] { alert.addButton(withTitle: button) }
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    @discardableResult func save(asCopy: Bool = false) -> Bool {
        let url: URL
        if !asCopy, let recipeURL, FileManager.default.fileExists(atPath: recipeURL.path) {
            url = recipeURL
        } else {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [UTType(filenameExtension: "mpcharacter") ?? .json]
            panel.nameFieldStringValue = recipe.name + ".mpcharacter"
            guard panel.runModal() == .OK, let destination = panel.url else { return false }
            url = destination
        }
        do {
            try recipe.encoded().write(to: url, options: .atomic)
            recipeURL = url
            saved = recipe
            changeKey = nil
            notice = "Saved \(url.lastPathComponent)"
            return true
        } catch { self.error = error.localizedDescription; return false }
    }

    func open() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "mpcharacter") ?? .json, .json]
        guard panel.runModal() == .OK, let url = panel.url, mayDiscard() else { return }
        do {
            let value = try StudioCharacter.read(Data(contentsOf: url, options: .mappedIfSafe))
            previous.removeAll(); next.removeAll()
            restore(value)
            recipeURL = url.pathExtension.lowercased() == "mpcharacter" ? url : nil
            saved = value
            notice = "Opened \(url.lastPathComponent)"
        } catch { self.error = error.localizedDescription }
    }

    func exportGLB() {
        guard !busy else { return }
        let value = recipe
        busy = true
        playing = false
        error = ""
        notice = "Preparing and reopening the GLB…"
        delivery = Task { [weak self] in
            defer { self?.busy = false }
            do {
                let task = Task.detached(priority: .userInitiated) {
                    let graph = try value.make()
                    return try StudioDelivery.export(graph.scene, bodyID: graph.bodyID)
                }
                let output = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
                try Task.checkCancellation()
                guard let self else { return }
                notice = ""
                let alert = NSAlert()
                alert.messageText = "Review GLB delivery"
                alert.informativeText = output.report
                alert.addButton(withTitle: "Save GLB…")
                alert.addButton(withTitle: "Cancel")
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                let panel = NSSavePanel()
                panel.nameFieldStringValue = value.name + ".glb"
                panel.allowedContentTypes = [UTType(filenameExtension: "glb") ?? .data]
                guard panel.runModal() == .OK, let url = panel.url else { return }
                try output.data.write(to: url, options: .atomic)
                notice = "Saved and verified \(url.lastPathComponent)"
            } catch { self?.notice = ""; self?.error = error.localizedDescription }
        }
    }

    func insert() {
        guard !busy, let editor = owner?.state, editor.personMayEdit(), !editor.hasActivePreview else {
            error = "Finish the current scene edit before adding a character."
            return
        }
        var value = recipe
        let base = editor.committedSnapshot
        value.name = NumberedName.counted(value.name, among: Set(base.objects.values.map(\.name)))
        let place = editor.freePlace(height: value.height)
        busy = true
        playing = false
        notice = "Fitting to the scene…"
        delivery = Task { [weak self, weak editor, value] in
            defer { self?.busy = false }
            do {
                let task = Task.detached(priority: .userInitiated) { try value.make(in: base, at: place).command }
                let command = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
                try Task.checkCancellation()
                guard let self, let editor, owner?.state === editor, editor.personMayEdit(),
                      !editor.hasActivePreview, editor.commit(command) else {
                    throw PolyCoreError.invalidOperation("The scene changed. Review it and try again.")
                }
                editor.references.deselect()
                if editor.shadingMode == .solid { editor.shadingMode = .materialPreview; editor.reevaluateScene() }
                editor.frameSelection()
                notice = "Added \(value.name) to the scene"
                owner?.window?.makeKeyAndOrderFront(nil)
            } catch { self?.notice = ""; self?.error = error.localizedDescription }
        }
    }
}
