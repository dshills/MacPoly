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
        let light: String?
        let blocked: Bool
        /// The part of the picture to render, in output pixels. Nil renders all of it.
        var region: FilmRegion?
    }

    let snapshot: DocumentSnapshot
    let key: Key
    let cameraName: String
    let hasCamera: Bool

    @MainActor init(editor: DocumentEditorState, useCamera: Bool, supportsTracing: Bool) {
        let scene = editor.shapes.stage == nil ? editor.snapshot : editor.committedSnapshot
        snapshot = editor.inViewLight(scene)
        let settings = scene.renderSettings
        func camera(_ id: ObjectID) -> Bool {
            scene.belongsToSelectedScene(id) && scene.objects[id]?.kind.cameraData != nil
        }
        let shot = scene.shotCamera(clipID: settings.activeClipID, frame: editor.currentFrame).flatMap { camera($0) ? $0 : nil } ?? scene.objectOrder.first(where: camera)
        hasCamera = shot != nil
        let linked = editor.editorCamera.activeSceneCameraID.flatMap { camera($0) ? $0 : nil }
        let selected = useCamera ? shot : linked
        cameraName = selected.flatMap { scene.objects[$0]?.name } ?? "Current View"
        var tracing = editor.pathTracerSettings
        tracing.enableAOVExport = false
        // The picture itself is made in tiles without motion blur, and the preview should show the same.
        if editor.snapshot.renderSettings.isLarge { tracing.motionBlurShutter = 0 }
        key = Key(revision: scene.revision, generation: scene.generation,
                  transientScene: editor.hasTransientRenderChanges ? editor.currentPacket?.sceneIdentity : nil,
                  frame: editor.currentFrame, settings: settings,
                  engine: supportsTracing ? (editor.chosenRenderEngine ?? .pathTracer) : .raster,
                  tracing: tracing, camera: selected,
                  view: selected == nil ? editor.editorCamera.cameraOverride(aspectRatio: settings.aspectRatio) : nil,
                  clip: useCamera && shot != nil ? settings.activeClipID : editor.activeClip?.id,
                  light: editor.viewLightInUse, blocked: editor.requiresRepair,
                  region: FilmRegion(part: editor.renderRegion, width: settings.width, height: settings.height))
    }
}

/// Limit each preview to one GPU submission at a time and reuse the Metal
/// pipelines across edits. Full-size renders use the same backends as export.
actor QuickRenderWorker {
    private let evaluator: SceneEvaluator
    private let films: SceneFilmSource
    private var raster: CompositedFrameBackend?
    private var traced: CompositedFrameBackend?

    init() {
        let shared = SceneEvaluator()
        evaluator = shared
        films = SceneFilmSource(evaluator: shared)
    }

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
        let backend: CompositedFrameBackend
        if draft || key.engine == .raster {
            if let raster { backend = raster }
            else {
                let renderer = CompositedFrameBackend(wrapping: try MetalFrameRenderBackend(), source: films)
                raster = renderer
                backend = renderer
            }
        } else if let traced, traced.tracing == key.tracing {
            backend = traced
        } else {
            let renderer = CompositedFrameBackend(wrapping: try PathTracedFrameRenderBackend(settings: key.tracing), source: films)
            traced = renderer
            backend = renderer
        }
        try Task.checkCancellation()
        // The preview of a large picture is smaller, because the picture itself can take hours.
        let scale = min(1, Double(draft ? 800 : key.settings.isLarge ? 2048 : RenderSettings.maxDimension) / Double(max(settings.width, settings.height)))
        func scaled(_ length: Int) -> Int { Int((Double(length) * scale).rounded()) }
        let width = max(RenderSettings.minDimension, scaled(settings.width)), height = max(RenderSettings.minDimension, scaled(settings.height))
        var frame = FrameFilmRequest(snapshot: request.snapshot, clip: key.clip, tick: packet.evaluatedTick, camera: key.camera, width: width, height: height,
                                     isTransparent: settings.transparentBackground)
        frame.view = key.view
        frame.quality = draft ? .viewport : .full
        if let region = key.region {
            let x = min(width - 1, max(0, scaled(region.x))), y = min(height - 1, max(0, scaled(region.y)))
            frame.region = FilmRegion(x: x, y: y, width: max(1, min(width - x, scaled(region.width))), height: max(1, min(height - y, scaled(region.height))))
        }
        return try backend.renderFrame(request: frame, packet: packet, samplesPerPixel: draft ? 1 : settings.samplesPerPixel,
                                       cancellationToken: RenderCancellationToken())
    }
}

@MainActor @Observable
final class QuickRenderSession {
    private let worker = QuickRenderWorker()
    private var pending: QuickRenderRequest?
    private var draftTask: Task<Void, Never>?
    private var fullTask: Task<Void, Never>?
    private var nextDraft: ContinuousClock.Instant?
    var live = true
    var useCamera: Bool
    var actualSize = false

    init(editor: DocumentEditorState) {
        useCamera = editor.workspace == .render || editor.snapshot.shotCamera(clipID: editor.snapshot.renderSettings.activeClipID, frame: editor.currentFrame) != nil
    }

    private(set) var image: NSImage?
    private(set) var result: Data?
    private(set) var status = "Preparing preview…"
    private(set) var error: String?
    private(set) var rendering = false
    let resetNotice = GraphicsResetNotice()

    func stop() {
        pending = nil
        nextDraft = nil
        draftTask?.cancel()
        draftTask = nil
        fullTask?.cancel()
        fullTask = nil
        rendering = false
        resetNotice.end()
    }

    func update(_ request: QuickRenderRequest) {
        // Allow a short window for a second input. Once a gesture is in
        // flight, keep the longer debounce so refinement doesn't starve drafts.
        let settle: Duration = rendering ? .milliseconds(350) : .milliseconds(100)
        fullTask?.cancel()
        let listener = resetNotice.begin()
        result = nil
        error = nil
        rendering = true
        status = "Updating preview…"
        // Coalesce continuous drags into one pending frame. A trailing
        // full-quality pass starts only after the controls have settled.
        pending = request
        if draftTask == nil {
            draftTask = Task {
                while pending != nil, !Task.isCancelled {
                    // Throttle the next submission, not completion of the last
                    // draft. Keep coalescing input while we wait.
                    if let deadline = nextDraft, deadline > .now {
                        try? await Task.sleep(until: deadline, clock: .continuous)
                    }
                    guard !Task.isCancelled, let next = pending else { return }
                    pending = nil
                    let data = try? await worker.render(next, draft: true)
                    guard !Task.isCancelled else { return }
                    if let data, let preview = NSImage(data: data) { image = preview }
                    nextDraft = .now.advanced(by: .milliseconds(85))
                }
                if !Task.isCancelled { draftTask = nil }
            }
        }
        fullTask = Task {
            do {
                try await Task.sleep(for: settle)
                // A cold Metal pipeline can take longer than the debounce.
                // Let the first image land before spending time on refinement.
                await draftTask?.value
                try Task.checkCancellation()
                status = "Drawing the sharp picture…"
                let data = try await GraphicsResetReport.listening(listener) { try await worker.render(request, draft: false) }
                try Task.checkCancellation()
                guard let rendered = NSImage(data: data) else {
                    throw PolyCoreError.invalidOperation("Could not display the rendered image.")
                }
                image = rendered
                result = data
                let settings = request.key.settings
                let quality = request.key.engine == .pathTracer ? "Realistic" : "Quick"
                status = settings.isLarge ? "Smaller preview, \(quality)" : "\(settings.width) × \(settings.height), \(quality)"
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
                status = "Preview unavailable"
                image = nil
            }
            rendering = false
            resetNotice.end()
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
            if session.resetNotice.isShown {
                GraphicsResetLine(notice: session.resetNotice)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.top, 9)
            }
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
        .environment(\.studioColors, colors)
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
                StudioSegments(items: [
                    .init(value: true, title: "Shot Camera", systemImage: "video", help: "Shows what the camera in your scene sees. Renders use this.",
                          identifier: "macpoly.preview.shotCamera"),
                    .init(value: false, title: "My View", systemImage: "cursorarrow.motionlines", help: "Follows the main window as you look around.",
                          identifier: "macpoly.preview.myView")
                ], selection: session.useCamera) { session.useCamera = $0 }
                .background(colors.field, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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

    private func show(_ request: QuickRenderRequest) {
        displayedCamera = request.cameraName
        session.update(request)
    }
}
