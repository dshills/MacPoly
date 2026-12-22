import AppKit
import SwiftUI
import PolyCore
import PolyEvaluation
import PolyJobs
import PolyMetal

/// Freeze the visible edit, including an uncommitted tool preview. Never change
/// document cameras, output settings, selection, or the export queue.
struct QuickRenderRequest: Sendable {
    struct Key: Equatable, Sendable {
        let revision: UInt64
        let generation: UInt64
        let transientScene: UUID?
        let frame: Int
        let settings: RenderSettings
        let engine: RenderEngineKind
        let tracing: PathTracerSettings
        let camera: ObjectID?
        let view: CameraOverride?
        let clip: ClipID?
        let blocked: Bool
    }

    let snapshot: DocumentSnapshot
    let key: Key
    let cameraName: String
    let hasCamera: Bool

    @MainActor init(editor: DocumentEditorState, useCamera: Bool, supportsTracing: Bool) {
        let scene = editor.snapshot
        snapshot = scene
        let settings = scene.renderSettings
        func camera(_ id: ObjectID) -> Bool {
            scene.belongsToSelectedScene(id) && scene.objects[id]?.kind.cameraData != nil
        }
        let shot = settings.activeCameraID.flatMap { camera($0) ? $0 : nil } ?? scene.objectOrder.first(where: camera)
        hasCamera = shot != nil
        let linked = editor.editorCamera.activeSceneCameraID.flatMap { camera($0) ? $0 : nil }
        let selected = useCamera ? shot : linked
        cameraName = selected.flatMap { scene.objects[$0]?.name } ?? "Current View"
        var tracing = editor.pathTracerSettings
        tracing.enableAOVExport = false
        key = Key(revision: scene.revision, generation: scene.generation,
                  transientScene: editor.hasTransientRenderChanges ? editor.currentPacket?.sceneIdentity : nil,
                  frame: editor.currentFrame, settings: settings,
                  engine: supportsTracing ? (editor.chosenRenderEngine ?? .pathTracer) : .raster,
                  tracing: tracing, camera: selected,
                  view: selected == nil ? editor.editorCamera.cameraOverride(aspectRatio: settings.aspectRatio) : nil,
                  clip: useCamera && shot != nil ? settings.activeClipID : editor.activeClip?.id,
                  blocked: editor.requiresRepair)
    }
}

/// Limit each preview to one GPU submission at a time and reuse the Metal
/// pipelines across edits. Full-size renders use the same backends as export.
actor QuickRenderWorker {
    private let evaluator = SceneEvaluator()
    private var raster: MetalFrameRenderBackend?
    private var traced: PathTracedFrameRenderBackend?

    func render(_ request: QuickRenderRequest, draft: Bool) throws -> Data {
        try Task.checkCancellation()
        let key = request.key
        guard !key.blocked else {
            throw PolyCoreError.invalidOperation("Repair missing or damaged images to preview this scene.")
        }
        let settings = key.settings
        try settings.validate()
        let packet = evaluator.evaluate(snapshot: request.snapshot, clipID: key.clip, frame: key.frame,
                                        quality: draft ? .viewport : .full, cameraOverride: key.view,
                                        cameraObjectID: key.camera, aspectRatio: settings.aspectRatio)
        try Task.checkCancellation()
        guard !packet.hasBlockingErrors else {
            throw RenderJobError.blockingEvaluationError(packet.diagnostics.filter { $0.severity == .error })
        }
        let backend: any FrameRenderBackend
        if draft || key.engine == .raster {
            if let raster { backend = raster }
            else {
                let renderer = try MetalFrameRenderBackend()
                raster = renderer
                backend = renderer
            }
        } else if let traced, traced.pathTracerSettings == key.tracing {
            backend = traced
        } else {
            let renderer = try PathTracedFrameRenderBackend(settings: key.tracing)
            traced = renderer
            backend = renderer
        }
        try Task.checkCancellation()
        let scale = draft ? min(1, 800 / Double(max(settings.width, settings.height))) : 1
        return try backend.renderFrame(packet: packet,
            width: max(RenderSettings.minDimension, Int((Double(settings.width) * scale).rounded())),
            height: max(RenderSettings.minDimension, Int((Double(settings.height) * scale).rounded())),
            samplesPerPixel: draft ? 1 : settings.samplesPerPixel, transparentBackground: settings.transparentBackground)
    }
}

@MainActor @Observable
final class QuickRenderSession {
    private let worker = QuickRenderWorker()
    private var pending: QuickRenderRequest?
    private var draftTask: Task<Void, Never>?
    private var fullTask: Task<Void, Never>?
    var live = true
    var useCamera: Bool
    var actualSize = false

    init(editor: DocumentEditorState) {
        useCamera = editor.workspace == .render || editor.snapshot.renderSettings.activeCameraID != nil
    }

    private(set) var image: NSImage?
    private(set) var result: Data?
    private(set) var status = "Preparing preview…"
    private(set) var error: String?
    private(set) var rendering = false

    func stop() {
        pending = nil
        draftTask?.cancel()
        draftTask = nil
        fullTask?.cancel()
        fullTask = nil
        rendering = false
    }

    func update(_ request: QuickRenderRequest) {
        fullTask?.cancel()
        result = nil
        error = nil
        rendering = true
        status = "Updating preview…"
        // Coalesce continuous drags into one pending frame. A trailing
        // full-quality pass starts only after the controls have settled.
        pending = request
        if draftTask == nil {
            draftTask = Task {
                while let next = pending, !Task.isCancelled {
                    pending = nil
                    let data = try? await worker.render(next, draft: true)
                    guard !Task.isCancelled else { return }
                    if let data, let preview = NSImage(data: data) { image = preview }
                    try? await Task.sleep(for: .milliseconds(85))
                }
                if !Task.isCancelled { draftTask = nil }
            }
        }
        fullTask = Task {
            do {
                try await Task.sleep(for: .milliseconds(350))
                // A cold Metal pipeline can take longer than the debounce.
                // Let the first image land before spending time on refinement.
                await draftTask?.value
                try Task.checkCancellation()
                status = "Rendering full resolution…"
                let data = try await worker.render(request, draft: false)
                try Task.checkCancellation()
                guard let rendered = NSImage(data: data) else {
                    throw PolyCoreError.invalidOperation("Could not display the rendered image.")
                }
                image = rendered
                result = data
                let settings = request.key.settings
                let engine = request.key.engine == .pathTracer ? "Path Trace" : "Raster"
                status = "\(settings.width) × \(settings.height)  ·  \(engine)"
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
                status = "Preview unavailable"
                image = nil
            }
            rendering = false
        }
    }
}

struct QuickRenderPreview: View {
    let editor: DocumentEditorState
    let session: QuickRenderSession
    let supportsTracing: Bool
    @Environment(\.displayScale) private var scale
    @Environment(\.colorScheme) private var scheme
    private var colors: StudioColors { editor.preferences.appearance.palette(scheme: scheme) }
    @State private var displayedCamera = ""

    init(editor: DocumentEditorState, session: QuickRenderSession) {
        self.editor = editor
        self.session = session
        supportsTracing = MetalPathTracer.isSupported()
    }

    var body: some View {
        let request = QuickRenderRequest(editor: editor, useCamera: session.useCamera, supportsTracing: supportsTracing)
        VStack(spacing: 0) {
            controls(request)
            Divider()
            ZStack {
                Color(white: 0.055)
                if let error = session.error {
                    ContentUnavailableView("Preview unavailable", systemImage: "exclamationmark.triangle",
                                           description: Text(error)).environment(\.colorScheme, .dark)
                } else if let image = session.image {
                    if session.actualSize {
                        ScrollView([.horizontal, .vertical]) {
                            Image(nsImage: image).resizable().interpolation(.none)
                                .frame(width: image.size.width / scale, height: image.size.height / scale)
                        }.defaultScrollAnchor(.center)
                    } else {
                        Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                    }
                } else {
                    ProgressView().controlSize(.large).colorScheme(.dark)
                }
            }
            .accessibilityIdentifier("macpoly.preview.image")
            Divider()
            HStack(spacing: 8) {
                if session.rendering {
                    ProgressView().controlSize(.small)
                } else if session.result != nil {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                }
                Text(session.status).monospacedDigit().layoutPriority(1)
                Spacer(minLength: 2)
                Text(displayedCamera).foregroundStyle(.secondary).truncationMode(.middle)
                Divider().frame(height: 14)
                Button {
                    if let png = session.result {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setData(png, forType: .png)
                    }
                } label: {
                    Label("Copy Image", systemImage: "doc.on.doc")
                        .padding(.vertical, 6).padding(.horizontal, 5).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(session.result == nil ? Color.secondary : colors.accent)
                .fixedSize()
                .disabled(session.result == nil)
            }
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(height: 39)
        }
        .background(colors.window)
        .tint(colors.accent)
        .frame(minWidth: 500, minHeight: 320)
        .onChange(of: request.key, initial: true) { _, _ in
            if session.live { show(request) }
        }
        .onChange(of: session.live) { _, enabled in if enabled { show(request) } }
        .onChange(of: session.useCamera) { _, _ in if !session.live { show(request) } }
        .onDisappear { session.stop() }
    }

    private func controls(_ request: QuickRenderRequest) -> some View {
        HStack(spacing: 8) {
            Button { session.live.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: session.live ? "waveform" : "pause.fill")
                    Text(session.live ? "Live" : "Paused").fixedSize()
                }
                .padding(.horizontal, 10).frame(height: 27)
                .foregroundStyle(session.live ? colors.accent : Color.primary)
                .background(session.live ? colors.accent.opacity(0.14) : Color.primary.opacity(0.07), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Live preview")
            .accessibilityValue(session.live ? "On" : "Off")
            .accessibilityIdentifier("macpoly.preview.live")
            .help(session.live ? "Pause updates to compare against your edits" : "Resume automatic updates")
            if request.hasCamera {
                HStack(spacing: 2) {
                    framingButton("Current View", symbol: "viewfinder", camera: false)
                    framingButton("Camera", symbol: "video", camera: true)
                }
                .padding(3)
                .background(colors.field, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.1), lineWidth: 0.7))
            }
            Spacer(minLength: 0)
            StudioDirectorPillButton("Refresh", systemImage: "arrow.clockwise") { show(request) }
                .help("Render the latest changes once")
            StudioDirectorPillButton(session.actualSize ? "Fit" : "100%",
                                     systemImage: session.actualSize ? "arrow.down.right.and.arrow.up.left" : "plus.magnifyingglass") {
                session.actualSize.toggle()
            }
            .accessibilityIdentifier("macpoly.preview.zoom")
            .disabled(session.image == nil)
            .help(session.actualSize ? "Fit the image to this window" : "Show one image pixel per display pixel")
        }
        .font(.system(size: 12, weight: .semibold))
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: 50)
    }

    private func framingButton(_ name: String, symbol: String, camera: Bool) -> some View {
        let selected = session.useCamera == camera
        return Button {
            session.useCamera = camera
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                Text(name)
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .foregroundStyle(selected ? Color.primary : Color.secondary)
            .background(selected ? Color.primary.opacity(0.1) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(camera ? "Use the scene’s shot camera" : "Follow the view as you orbit, pan and zoom")
    }

    private func show(_ request: QuickRenderRequest) {
        displayedCamera = request.cameraName
        session.update(request)
    }
}
