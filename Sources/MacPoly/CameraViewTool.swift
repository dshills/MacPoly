import AVFoundation
import AppKit
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import UniformTypeIdentifiers
import simd

/// What the canvas does while it looks through a camera: shows the whole picture, sets focus by clicking,
/// moves the camera along with the view and shows the camera's backgrounds.
@MainActor @Observable
final class CameraViewTool {
    /// The camera whose focus the next click sets.
    private(set) var focusing: ObjectID?
    /// Where focus was set last, so that the view can show it for a moment.
    private(set) var focusMark: (point: SIMD3<Double>, id: Int)?
    /// Shows depth of field while editing.
    var showsBlur = true

    /// The camera as evaluated, before the view added room around the picture.
    @ObservationIgnored private(set) var camera: EvaluatedCamera?
    @ObservationIgnored private var framed: EvaluatedCamera?
    @ObservationIgnored private var move: Move?
    @ObservationIgnored private var finish: Task<Void, Never>?
    @ObservationIgnored let movies = MovieBackdrops()

    private struct Move {
        let camera: ObjectID
        let start: simd_double4x4
        let handleStart: simd_double4x4
        var handle: EditorCameraState
        var world: simd_double4x4 { handle.toWorldTransform().matrix * handleStart.inverse * start }
    }

    // MARK: - Picture

    /// The camera that the canvas looks through.
    func active(in editor: DocumentEditorState) -> ObjectID? {
        guard editor.workspace != .render, let id = editor.editorCamera.activeSceneCameraID,
              editor.snapshot.objects[id]?.kind.cameraData != nil else { return nil }
        return id
    }

    func framing(_ packet: RenderPacket, in editor: DocumentEditorState) -> RenderPacket {
        guard let id = active(in: editor), packet.activeCamera.objectID == id else {
            (camera, framed) = (nil, nil)
            return packet
        }
        if packet.activeCamera != framed { camera = packet.activeCamera }
        guard let camera else { return packet }
        let placed = move.map { $0.camera == id ? camera.moved(to: $0.world) : camera } ?? camera
        let view = placed.viewfinder(pictureAspect: editor.snapshot.renderSettings.aspectRatio, viewAspect: editor.viewportAspectRatio)
        framed = view
        return editor.evaluator.reproject(packet, camera: view)
    }

    // MARK: - Focus

    func chooseFocus(for id: ObjectID, in editor: DocumentEditorState) {
        guard editor.snapshot.objects[id]?.kind.cameraData != nil else { return }
        if editor.selection.mode != .object { editor.setInteractionMode(.object) }
        focusing = id
        editor.statusBannerMessage = "Click what should be sharp. Esc to stop."
    }

    func stopChoosing(in editor: DocumentEditorState) {
        guard focusing != nil else { return }
        focusing = nil
        editor.statusBannerMessage = nil
    }

    /// Focuses on the clicked point. It stays on the object, or becomes a key when the focus distance is animated.
    func focus(on hit: ObjectPickHit?, in editor: DocumentEditorState) {
        guard let id = focusing, case .camera(var data)? = editor.snapshot.objects[id]?.kind else { return }
        guard let hit else { return editor.reportTransientError("There is nothing to focus on there. Click an object.") }
        guard let distance = distance(to: hit.worldPoint, from: id, in: editor), distance > 0 else {
            return editor.reportTransientError("That is behind the camera. Click something in front of it.")
        }
        let aspect = editor.snapshot.renderSettings.aspectRatio
        var focus = data.optics.focus ?? CameraFocus(fStop: softStop(data, distance: distance, aspect: aspect))
        focus.isEnabled = true
        focus.distance = min(max(distance, CameraFocus.distanceRange.lowerBound), CameraFocus.distanceRange.upperBound)
        let keyed = keyFocus(id, focus.distance, in: editor)
        focus.objectID = nil
        if keyed == nil, hit.objectID != id, let world = editor.currentPacket?.worldMatrices[hit.objectID], abs(world.determinant) > 1e-12 {
            let local = world.inverse * SIMD4(hit.worldPoint, 1)
            focus.objectID = hit.objectID
            focus.localPoint = SIMD3(local.x, local.y, local.z)
        }
        data.optics.focus = focus
        let commands = [DocumentCommand.updateCamera(objectID: id, camera: data)] + (keyed.map { [$0] } ?? [])
        guard editor.commit(.batch(commands: commands, label: "Set Focus")) else { return }
        focusing = nil
        focusMark = (hit.worldPoint, (focusMark?.id ?? 0) + 1)
        let name = editor.snapshot.objects[hit.objectID]?.name ?? "that point"
        editor.statusBannerMessage = keyed == nil ? "“\(name)” stays in focus." : "Focus is on “\(name)” at frame \(editor.currentFrame)."
    }

    func softStop(_ camera: CameraData, distance: Double, aspect: Double) -> Double {
        guard case .perspective(let length) = camera.projection else { return 2.8 }
        return camera.optics.softFStop(focalLengthMM: length, distance: distance, aspectRatio: aspect)
    }

    /// Meters in front of the camera, along the way it looks.
    func distance(to point: SIMD3<Double>, from id: ObjectID, in editor: DocumentEditorState) -> Double? {
        guard let eye = editor.currentPacket?.worldMatrices[id] else { return nil }
        let back = simd_normalize(SIMD3(eye.columns.2.x, eye.columns.2.y, eye.columns.2.z))
        let distance = simd_dot(SIMD3(eye.columns.3.x, eye.columns.3.y, eye.columns.3.z) - point, back)
        return distance.isFinite ? distance : nil
    }

    func focusCurve(_ id: ObjectID, in editor: DocumentEditorState) -> PropertyCurve? {
        guard let clip = editor.activeClip?.id else { return nil }
        return editor.snapshot.propertyAnimation?.curves.first {
            $0.clipID == clip && $0.target == AnimatedPath(id.rawValue, .cameraFocusDistance)
        }
    }

    /// A key for the focus distance at the current frame, once the distance has keys.
    private func keyFocus(_ id: ObjectID, _ distance: Double, in editor: DocumentEditorState) -> DocumentCommand? {
        focusCurve(id, in: editor) == nil ? nil : focusKey(id, distance, in: editor)
    }

    private func focusKey(_ id: ObjectID, _ distance: Double, in editor: DocumentEditorState, clip fresh: AnimationClip? = nil) -> DocumentCommand? {
        guard let clip = fresh ?? editor.activeClip else { return nil }
        var animation = editor.snapshot.propertyAnimation ?? .init()
        let tick = clip.tick(atFrame: editor.currentFrame)
        let target = AnimatedPath(id.rawValue, .cameraFocusDistance)
        var curve = animation.curves.first { $0.target == target && $0.clipID == clip.id }
            ?? PropertyCurve(clipID: clip.id, target: target, keys: [])
        if let index = curve.keys.firstIndex(where: { $0.tick == tick }) {
            curve.keys[index].value = .scalar(distance)
        } else {
            curve.keys.append(.init(tick: tick, value: .scalar(distance), interpolation: .cubicHermite))
            curve.keys.sort { $0.tick < $1.tick }
        }
        animation.curves.removeAll { $0.id == curve.id }
        animation.curves.append(curve)
        return .setPropertyAnimation(animation)
    }

    /// Focus at a plain distance, or a key when the distance is animated.
    func setDistance(_ distance: Double, for id: ObjectID, in editor: DocumentEditorState) {
        guard case .camera(var data)? = editor.snapshot.objects[id]?.kind, data.optics.focus != nil else { return }
        data.optics.focus?.distance = distance
        data.optics.focus?.objectID = nil
        let commands = [DocumentCommand.updateCamera(objectID: id, camera: data)] + (keyFocus(id, distance, in: editor).map { [$0] } ?? [])
        _ = editor.commit(.batch(commands: commands, label: "Set Focus"))
    }

    /// Starts or continues a focus pull with a key at this frame.
    func addFocusKey(_ id: ObjectID, in editor: DocumentEditorState) {
        guard case .camera(let camera)? = editor.snapshot.objects[id]?.kind, camera.optics.focus != nil else {
            return editor.reportTransientError("This camera has no focus yet. Choose Set Focus and click what should be sharp.")
        }
        // The first key brings its own clip, as it does for objects.
        let fresh = editor.activeClip == nil ? AnimationClip(name: "Main", fps: 24, startFrame: 0, endFrame: 47, terminalKeyFrame: 48) : nil
        guard case .camera(var data)? = editor.snapshot.objects[id]?.kind, let focus = data.optics.focus,
              let distance = liveDistance(id, in: editor), let key = focusKey(id, distance, in: editor, clip: fresh) else { return }
        // Keys hold a distance, so let go of the object.
        data.optics.focus?.distance = distance
        data.optics.focus?.objectID = nil
        var commands: [DocumentCommand] = fresh.map { [.createClip(clip: $0)] } ?? []
        if focus.objectID != nil { commands.append(.updateCamera(objectID: id, camera: data)) }
        commands.append(key)
        guard editor.commit(.batch(commands: commands, label: "Key Focus")) else { return }
        editor.statusBannerMessage = "Focus key at frame \(editor.currentFrame). Go to another frame and set focus again."
    }

    /// The focus distance at the current frame, from keys or the object in focus.
    func liveDistance(_ id: ObjectID, in editor: DocumentEditorState) -> Double? {
        guard case .camera(let data)? = editor.snapshot.objects[id]?.kind, let packet = editor.currentPacket else { return nil }
        return CameraOptics.evaluated(data.optics, of: id, pose: packet.evaluatedPose, worldMatrices: packet.worldMatrices).focus?.distance
    }

    // MARK: - Settings

    /// A slider or pad is being dragged. Each step shows at once, and the whole drag is one undo step.
    @ObservationIgnored private var isDragging = false

    func change(_ id: ObjectID, to camera: CameraData, in editor: DocumentEditorState) {
        let command = DocumentCommand.updateCamera(objectID: id, camera: camera)
        guard isDragging else { _ = editor.commit(command); return }
        if !editor.history.hasActivePreview {
            guard !editor.hasActivePreview, editor.personMayEdit(), case .success = editor.history.beginPreview(label: "Change Camera") else { return }
        }
        if case .failure(let error) = editor.history.updatePreview(command: command) { editor.reportTransientError(error.localizedDescription) }
        editor.reevaluateScene()
    }

    func drag(_ moving: Bool, in editor: DocumentEditorState) {
        // Another tool's unfinished change is not this drag's to keep.
        if moving { isDragging = !editor.hasActivePreview; return }
        guard isDragging else { return }
        isDragging = false
        guard editor.history.hasActivePreview else { return }
        let result = editor.history.commitPreview(policy: .warn)
        if !editor.handleHistoryCommitResult(result, retryCommand: nil) {
            editor.history.cancelPreview()
            editor.reevaluateScene()
        }
    }

    // MARK: - Moving the camera from its view

    /// Applies a navigation step. True when it moves the camera that the canvas looks through.
    func navigate(in editor: DocumentEditorState, _ change: (inout EditorCameraState) -> Void) -> Bool {
        guard let id = active(in: editor), let object = editor.snapshot.objects[id], object.kind.cameraData?.lockedToView == true else {
            return false
        }
        if object.locked || editor.snapshot.hasAnimationTracks(for: id) {
            editor.reportTransientError(object.locked ? "“\(object.name)” is locked. Unlock it in the scene list to move it."
                : "“\(object.name)” is animated. Move it with keys in the timeline, or turn off Move Camera with View to look around.")
            return true
        }
        finish?.cancel()
        if move?.camera != id {
            guard let world = editor.currentPacket?.worldMatrices[id], let camera, let data = object.kind.cameraData else { return false }
            let subject = liveDistance(id, in: editor).map { camera.position + camera.forward * $0 }
                ?? editor.currentPacket?.sceneBounds.center ?? .zero
            guard let handle = EditorCameraState(from: world, camera: data, subject: subject) else { return false }
            move = Move(camera: id, start: world, handleStart: handle.toWorldTransform().matrix, handle: handle)
        }
        guard var current = move else { return false }
        change(&current.handle)
        move = current
        // Wheels and trackpads never say when they stop.
        finish = Task { [weak self, weak editor] in
            guard (try? await Task.sleep(for: .milliseconds(400))) != nil, let self, let editor else { return }
            self.endMove(in: editor)
        }
        return true
    }

    var isMoving: Bool { move != nil }

    func endMove(in editor: DocumentEditorState) {
        finish?.cancel()
        guard let done = move else { return }
        guard editor.snapshot.objects[done.camera] != nil else { return move = nil }
        var world = done.world
        if let parent = editor.snapshot.objects[done.camera]?.parentID, let matrix = editor.currentPacket?.worldMatrices[parent] {
            world = matrix.inverse * world
        }
        let scale = editor.snapshot.objects[done.camera]?.transform.scale ?? .one
        move = nil
        guard var transform = try? Transform.decompose(matrix: world) else {
            editor.reevaluateScene()
            return editor.reportTransientError("The camera's parent is stretched, so the view can't move it. Unparent the camera first.")
        }
        transform.scale = scale
        if !editor.commit(.setTransform(objectID: done.camera, transform: transform)) { editor.reevaluateScene() }
    }

    // MARK: - Backgrounds

    func overlays(in editor: DocumentEditorState) -> [ReferenceOverlay] {
        guard let id = active(in: editor), let view = editor.snapshot.objects[id]?.kind.cameraData?.viewfinder,
              !view.backdrops.isEmpty, let camera = editor.currentPacket?.activeCamera, camera.objectID == id else {
            movies.forgetAll()
            return []
        }
        let aspect = editor.snapshot.renderSettings.aspectRatio
        let shown = view.backdrops.filter { $0.isVisible && $0.opacity > 0 }
        movies.keep(shown)
        return shown.compactMap { item in
            let image: PolyCore.ImageResource?
            switch item.source {
            case .picture(let id): image = editor.snapshot.images[id]
            case .movie: image = movies.image(for: item, frame: editor.currentFrame, framesPerSecond: Double(editor.activeClip?.fps ?? 24),
                                              project: editor.mediaDirectory?()) { [weak editor] in editor?.onRequestViewportRedraw?() }
            }
            guard let image, image.height > 0 else { return nil }
            let extent = item.extent(aspectRatio: Double(image.width) / Double(image.height), pictureAspect: aspect)
            var overlay = ReferenceOverlay(picture: item.card(extent: extent, pictureAspect: aspect, camera: camera), image: image)
            overlay.isOnTop = item.isInFront
            if case .movie = item.source { overlay.isMovie = true }
            return overlay
        }
    }

    static let movieTypes: [UTType] = [.movie, .mpeg4Movie, .quickTimeMovie]

    func chooseBackdrop(for id: ObjectID, in editor: DocumentEditorState) {
        let panel = NSOpenPanel()
        panel.title = "Add a Background"
        panel.message = "A picture or movie to line the shot up with. It shows in the camera view only, never in renders."
        panel.prompt = "Add"
        panel.allowedContentTypes = ReferenceImageFile.types + Self.movieTypes
        guard panel.runModal() == .OK, let url = panel.url else { return }
        addBackdrop(url, to: id, in: editor)
    }

    @discardableResult
    func addBackdrop(_ url: URL, to id: ObjectID, in editor: DocumentEditorState) -> Task<Void, Never> {
        Task { [weak editor] in
            let name = String(url.deletingPathExtension().lastPathComponent.prefix(40))
            do {
                let isMovie = UTType(filenameExtension: url.pathExtension).map { type in Self.movieTypes.contains { type.conforms(to: $0) } } ?? false
                var commands: [DocumentCommand] = [], source = CameraBackdrop.Source.movie(path: url.standardizedFileURL.path)
                if isMovie {
                    guard try await AVURLAsset(url: url).load(.isReadable), try await !AVURLAsset(url: url).loadTracks(withMediaType: .video).isEmpty else {
                        throw PolyCoreError.invalidOperation("“\(url.lastPathComponent)” has no video that this Mac can play. Save it as MP4 or MOV.")
                    }
                } else {
                    let image = try await Task.detached(priority: .userInitiated) { try ReferenceImageFile.load(from: url) }.value
                    guard let editor else { return }
                    if editor.snapshot.images[image.id] == nil { commands.append(.addImage(image: image)) }
                    source = .picture(image.id)
                }
                guard let editor, case .camera(var data)? = editor.committedSnapshot.objects[id]?.kind else { return }
                data.viewfinder.backdrops.append(CameraBackdrop(name: name, source: source, startFrame: editor.activeClip?.startFrame ?? 0))
                guard editor.commit(.batch(commands: commands + [.updateCamera(objectID: id, camera: data)], label: "Add Background")) else { return }
                if editor.editorCamera.activeSceneCameraID != id { editor.lookThrough(id) }
                editor.statusBannerMessage = "Added “\(name)” behind the picture."
            } catch { editor?.reportTransientError(error.localizedDescription) }
        }
    }
}

/// Reads frames of one movie. The generator is set up once, and `MovieBackdrops` asks for one frame at a time.
private struct MovieFrames: @unchecked Sendable {
    let generator: AVAssetImageGenerator
    func duration() async throws -> Double { try await generator.asset.load(.duration).seconds }
    func image(at seconds: Double) async throws -> CGImage {
        try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 6000)).image
    }
}

/// The current frame of each background movie.
@MainActor
final class MovieBackdrops {
    private struct Entry {
        let url: URL
        let frames: MovieFrames
        var duration: Double?
        var shown: (time: Double, image: PolyCore.ImageResource)?
        var loading: Task<Void, Never>?
    }
    private var entries: [UUID: Entry] = [:]
    private var missing: Set<UUID> = []

    func isMissing(_ id: UUID) -> Bool { missing.contains(id) }

    func forgetAll() {
        for entry in entries.values { entry.loading?.cancel() }
        entries = [:]
    }

    func keep(_ items: [CameraBackdrop]) {
        let ids = Set(items.map(\.id))
        for (id, entry) in entries where !ids.contains(id) {
            entry.loading?.cancel()
            entries[id] = nil
        }
        missing.formIntersection(ids)
    }

    /// The file where it was, or next to the project after both have moved.
    static func locate(_ path: String, project: URL?) -> URL? {
        let url = URL(fileURLWithPath: path)
        let nearby = project?.appendingPathComponent(url.lastPathComponent)
        return [url, nearby].compactMap { $0 }.first { FileManager.default.isReadableFile(atPath: $0.path) }
    }

    /// The best frame so far. `ready` runs when a better one arrives.
    func image(for item: CameraBackdrop, frame: Int, framesPerSecond: Double, project: URL?,
               ready: @escaping @MainActor () -> Void) -> PolyCore.ImageResource? {
        guard case .movie(let path) = item.source else { return nil }
        if entries[item.id] == nil || entries[item.id]?.url.lastPathComponent != URL(fileURLWithPath: path).lastPathComponent {
            guard let url = Self.locate(path, project: project) else {
                missing.insert(item.id)
                return nil
            }
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 1280, height: 1280)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5 / max(framesPerSecond, 1), preferredTimescale: 6000)
            entries[item.id] = Entry(url: url, frames: MovieFrames(generator: generator))
        }
        missing.remove(item.id)
        guard let entry = entries[item.id] else { return nil }
        let wanted = item.movieTime(frame: Double(frame), framesPerSecond: framesPerSecond, duration: entry.duration ?? .greatestFiniteMagnitude)
        if entry.loading == nil, entry.shown.map({ abs($0.time - wanted) > 0.25 / max(framesPerSecond, 1) }) ?? true {
            let frames = entry.frames, known = entry.duration, name = item.name
            entries[item.id]?.loading = Task { [weak self] in
                let length: Double
                if let known { length = known } else {
                    length = (try? await frames.duration()).map { max($0 - 1 / max(framesPerSecond, 1), 0) } ?? 0
                }
                let time = min(wanted, length)
                let picture = try? await frames.image(at: time)
                let image = await Task.detached(priority: .userInitiated) { picture.flatMap { Self.encode($0, name: name) } }.value
                guard !Task.isCancelled, let self, self.entries[item.id] != nil else { return }
                self.entries[item.id]?.duration = length
                self.entries[item.id]?.loading = nil
                if let image {
                    self.entries[item.id]?.shown = (time, image)
                    ready()
                }
            }
        }
        return entry.shown?.image
    }

    private nonisolated static func encode(_ image: CGImage, name: String) -> PolyCore.ImageResource? {
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { return nil }
        return PolyCore.ImageResource(name: name, format: .jpeg, width: image.width, height: image.height, encodedBytes: data as Data)
    }
}

extension DocumentEditorState {
    /// Every orbit, pan and zoom of the canvas passes through here.
    func navigateCamera(_ change: (inout EditorCameraState) -> Void) {
        if !cameraView.navigate(in: self, change) { change(&editorCamera) }
    }

    func lookThrough(_ id: ObjectID) {
        guard snapshot.objects[id]?.kind.cameraData != nil else { return }
        editorCamera.activeSceneCameraID = id
        reevaluateScene()
    }

    /// The camera that commands act on: the one in view, the selected one, or the one that takes the final shot.
    var commandCamera: ObjectID? {
        [editorCamera.activeSceneCameraID, selection.activeObjectID, snapshot.renderSettings.activeCameraID].compactMap { $0 }
            .first { snapshot.objects[$0]?.kind.cameraData != nil }
    }

    /// Commands from the palette, without the "camera." in front.
    func runCameraCommand(_ name: String) {
        if name == "fromView" { return addCameraHere() }
        if let preset = RealisticPreset.builtIn.first(where: { name == "quality.\($0.name)" }) {
            RealisticPresetStore.choose(preset)
            pathTracerSettings = preset.applied(to: pathTracerSettings)
            renderEngine = .pathTracer
            statusBannerMessage = "Realistic pictures now use \(preset.name.lowercased()) quality."
            return
        }
        guard let id = commandCamera, case .camera(var data)? = snapshot.objects[id]?.kind else {
            return reportTransientError("There is no camera yet. Choose Add, then Camera.")
        }
        switch name {
        case "setFocus":
            if editorCamera.activeSceneCameraID == nil { lookThrough(id) }
            cameraView.chooseFocus(for: id, in: self)
        case "keyFocus": cameraView.addFocusKey(id, in: self)
        case "addBackground": cameraView.chooseBackdrop(for: id, in: self)
        case "moveWithView":
            data.lockedToView.toggle()
            guard commit(.updateCamera(objectID: id, camera: data)) else { return }
            if data.lockedToView { lookThrough(id) }
            statusBannerMessage = data.lockedToView ? "The camera now moves with your view." : "The camera stays where it is."
        case "guides":
            data.viewfinder.guides = data.viewfinder.guides.isEmpty ? [.thirds] : []
            _ = commit(.updateCamera(objectID: id, camera: data))
        default: break
        }
    }

    /// A camera that sees what the canvas shows now. It takes the final shot when asked to, or when no camera does yet.
    func addCameraHere(takingShot: Bool = false) {
        var data = editorCamera.cameraData
        if editorCamera.isOrthographic { data.projection = .perspective(focalLengthMM: 50) }
        var place = editorCamera.toWorldTransform()
        if let current = cameraView.active(in: self), let seen = cameraView.camera, let other = snapshot.objects[current]?.kind.cameraData,
           let seenPlace = try? Transform.decompose(matrix: seen.viewMatrix.inverse) {
            (data, place) = (other, seenPlace)
            data.optics.focus = nil
        }
        let object = SceneObject(name: makeUniqueName("Camera"), collectionID: snapshot.rootCollectionID,
                                 transform: place, kind: .camera(data))
        var commands: [DocumentCommand] = [.addObject(object: object), .selectObjects(ids: [object.id])]
        if takingShot || snapshot.renderSettings.activeCameraID == nil { commands.append(.setActiveCamera(object.id)) }
        guard commit(.batch(commands: commands, label: "Add Camera")) else { return }
        lookThrough(object.id)
    }
}
