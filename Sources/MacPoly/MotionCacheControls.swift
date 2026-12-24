import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyEvaluation
import PolyExchange

/// Records motion, and reads and writes motion files, beside the interface. One job runs at a time.
@MainActor
@Observable
final class MotionCacheController {
    private(set) var progress: Double?
    private(set) var activity = ""
    /// What went wrong, and with which object.
    private(set) var failure: (objectID: ObjectID, text: String)?
    @ObservationIgnored private var job: Task<Void, Never>?

    func cancel() { job?.cancel() }
    func forgetFailure() { failure = nil }

    /// `work` runs away from the main thread and reports how far it is. `finish` gets its result.
    func run<Value: Sendable>(_ activity: String, for objectID: ObjectID, work: @escaping @Sendable ((Double) -> Void) throws -> Value,
                              finish: @escaping @MainActor (Value) throws -> Void) {
        guard job == nil else { return }
        self.activity = activity
        (progress, failure) = (0, nil)
        let (steps, step) = AsyncStream.makeStream(of: Double.self, bufferingPolicy: .bufferingNewest(1))
        let worker = Task.detached(priority: .userInitiated) {
            defer { step.finish() }
            return try work { step.yield($0) }
        }
        job = Task {
            await withTaskCancellationHandler {
                for await value in steps { progress = value }
                do {
                    let value = try await worker.value
                    if !Task.isCancelled { try finish(value) }
                } catch {
                    if !Task.isCancelled { failure = (objectID, ExchangeError.plainText(error)) }
                }
            } onCancel: { worker.cancel() }
            (job, progress) = (nil, nil)
        }
    }
}

extension DocumentEditorState {
    private static let motionTypes = ["pc2", "mdd"].compactMap { UTType(filenameExtension: $0) }

    private var motionTarget: SceneObject? {
        guard let object = selection.activeObjectID.flatMap({ snapshot.objects[$0] }), object.kind.meshData != nil else { return nil }
        return object
    }

    func runMotionCommand(_ name: String) {
        guard let object = motionTarget else { return reportTransientError("Select a shape first.") }
        switch name {
        case "record": recordMotion(of: object.id)
        // Let the command palette finish dismissing.
        case "open": Task { @MainActor [weak self] in await Task.yield(); self?.openMotionFile(for: object.id) }
        case "save": Task { @MainActor [weak self] in await Task.yield(); self?.saveMotionFile(of: object.id) }
        case "remove": commit(.setMeshCaches([object.id: nil]))
        default: break
        }
    }

    /// Commits only to the scene that the work started from.
    private func putMotion(_ cache: MeshCache, on id: ObjectID, requested: HistoryRequest) throws {
        guard history.accepts(requested), !hasActivePreview else {
            throw PolyCoreError.invalidOperation("The scene changed in the meantime, so nothing was added. Try again.")
        }
        guard commit(cache.command(for: id, in: committedSnapshot)) else { return }
        stopPlayback()
        if let clip = activeClip { currentFrame = clip.startFrame }
        startPlayback()
    }

    func recordMotion(of id: ObjectID) {
        let scene = committedSnapshot, requested = history.request, name = scene.objects[id]?.name ?? "Motion"
        motionCache.run("Recording the motion…", for: id) { try MotionRecording(scene, objectID: id).motion(progress: $0) } finish: { [weak self] motion in
            try self?.putMotion(MeshCache(motion: motion, name: "Recorded from \(name)"), on: id, requested: requested)
        }
    }

    func openMotionFile(for id: ObjectID) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.motionTypes
        panel.message = "Choose a PC2 or MDD file that was made from this shape."
        panel.prompt = "Play"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openMotionFile(url, for: id)
    }

    func openMotionFile(_ url: URL, for id: ObjectID) {
        let scene = committedSnapshot, requested = history.request, fps = activeClip?.preciseFPS ?? 24
        guard let object = scene.objects[id], let mesh = object.kind.meshData.flatMap({ scene.meshes[$0.meshID] }) else { return }
        motionCache.run("Reading \(url.lastPathComponent)…", for: id) { try PointCacheFile.load(url, onto: mesh, named: object.name, fps: fps, progress: $0) } finish: { [weak self] loaded in
            try self?.putMotion(loaded.cache, on: id, requested: requested)
            if let warning = loaded.warnings.first { self?.statusBannerMessage = warning }
        }
    }

    func saveMotionFile(of id: ObjectID) {
        let scene = committedSnapshot, panel = NSSavePanel()
        panel.allowedContentTypes = Self.motionTypes
        panel.nameFieldStringValue = (scene.objects[id]?.name ?? "Motion") + ".pc2"
        panel.message = "Saves where every point of this shape goes. PC2 and MDD files open in most 3D programs."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        motionCache.run("Writing \(url.lastPathComponent)…", for: id) { try PointCacheFile.write(MotionRecording(scene, objectID: id), to: url, progress: $0) } finish: { [weak self] in
            self?.statusBannerMessage = "Saved the motion as \(url.lastPathComponent)."
        }
    }
}

/// Motion that is stored point by point: record it here, or play a file from another program.
struct MotionCacheSection: View {
    let editor: DocumentEditorState
    let object: SceneObject

    private var cache: MeshCache? { editor.snapshot.meshCaches[object.id] }
    private var controller: MotionCacheController { editor.motionCache }

    var body: some View {
        StudioSection("Recorded Motion", systemImage: "waveform.path", open: cache != nil, identifier: "macpoly.inspector.motionCache") {
            if let cache {
                Toggle("Plays", isOn: Binding(get: { cache.isPlaying }, set: { on in change { $0.isPlaying = on } }))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden().disabled(object.locked)
                    .help("Off, bones and shape keys move this shape again")
                    .accessibilityLabel("Plays recorded motion").accessibilityIdentifier("macpoly.motionCache.plays")
            }
        } content: {
            if object.locked { StudioHint("‘\(object.name)’ is locked. Unlock it in the scene panel to change its motion.") }
            if let progress = controller.progress { running(progress) } else {
                Group { if let cache { settings(cache) } else { start } }.disabled(object.locked || editor.hasActivePreview)
            }
            if let failure = controller.failure, failure.objectID == object.id {
                Label(failure.text, systemImage: "exclamationmark.triangle.fill").font(.system(size: 11.5)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("macpoly.motionCache.failure")
            }
        }
    }

    @ViewBuilder
    private var start: some View {
        StudioHint(editor.activeClip == nil ? "Nothing moves yet. Animate this shape or its bones to record it, or play a motion file from another program."
                   : "Record how this shape moves, so that it plays without its bones or physics. Or play a motion file from another program.")
        Button { editor.recordMotion(of: object.id) } label: { Label("Record Motion", systemImage: "record.circle").frame(maxWidth: .infinity) }
            .disabled(editor.activeClip == nil)
            .help(editor.activeClip == nil ? "Animate the shape or its bones first" : "Records every frame of the animation that is playing")
            .accessibilityIdentifier("macpoly.motionCache.record")
        HStack {
            wide("Play a File…", "macpoly.motionCache.open") { editor.openMotionFile(for: object.id) }.help("Opens a PC2 or MDD file")
            wide("Save as File…", "macpoly.motionCache.save") { editor.saveMotionFile(of: object.id) }.disabled(editor.activeClip == nil).help("Writes the motion of this shape to a PC2 or MDD file")
        }
    }

    private func running(_ progress: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(controller.activity).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
            HStack {
                ProgressView(value: min(1, max(0, progress))).accessibilityLabel(controller.activity)
                Button("Stop") { controller.cancel() }.controlSize(.small).accessibilityIdentifier("macpoly.motionCache.stop")
            }
        }
    }

    @ViewBuilder
    private func settings(_ cache: MeshCache) -> some View {
        let seconds = Double(cache.motion.frameCount - 1) / cache.motion.fps
        VStack(alignment: .leading, spacing: 2) {
            Text(cache.name).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
            StudioHint("\(cache.motion.frameCount.formatted()) frames, \(seconds.formatted(.number.precision(.fractionLength(0...1)))) seconds")
        }
        MotionCacheNumbers(cache: cache, change: change).id(cache.motion.digest)
        Toggle("Start again at the end", isOn: Binding(get: { cache.repeats }, set: { on in change { $0.repeats = on } })).font(.system(size: 12))
            .accessibilityIdentifier("macpoly.motionCache.repeats")
        HStack {
            wide("Save as File…", "macpoly.motionCache.save") { editor.saveMotionFile(of: object.id) }.disabled(editor.activeClip == nil)
            wide("Remove", "macpoly.motionCache.remove") { editor.runMotionRemoval(object.id) }.help("Bones and shape keys move this shape again")
        }
    }

    private func wide(_ title: String, _ identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).lineLimit(1).frame(maxWidth: .infinity) }.accessibilityIdentifier(identifier)
    }

    private func change(_ edit: (inout MeshCache) -> Void) {
        guard var cache else { return }
        edit(&cache)
        if cache != self.cache { editor.commit(.setMeshCaches([object.id: cache])) }
    }
}

extension DocumentEditorState {
    func runMotionRemoval(_ id: ObjectID) { commit(.setMeshCaches([id: nil])) }
}

/// Speed and start. One change is one undo step, made when the field is left.
private struct MotionCacheNumbers: View {
    let cache: MeshCache
    let change: ((inout MeshCache) -> Void) -> Void

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
            row("Speed", cache.speed, suffix: "times", "speed") { value in change { $0.speed = min(1000, max(0.001, value)) } }
            row("Starts at", cache.delay, suffix: "seconds", "delay") { value in change { $0.delay = min(1_000_000, max(-1_000_000, value)) } }
        }
    }

    private func row(_ title: String, _ value: Double, suffix: String, _ id: String, set: @escaping (Double) -> Void) -> some View {
        GridRow {
            Text(title).font(.system(size: 12))
            HStack(spacing: 6) {
                TextField(title, value: Binding(get: { value }, set: { if $0.isFinite { set($0) } }), format: .number.precision(.fractionLength(0...3)))
                    .textFieldStyle(.roundedBorder).labelsHidden().frame(width: 72).accessibilityLabel(title).accessibilityIdentifier("macpoly.motionCache.\(id)")
                Text(suffix).font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
        }
    }
}
