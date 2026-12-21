import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyJobs

// MARK: - Render Workspace Panel & Global Job Queue (REND-02 / REND-03)

public struct RenderWorkspaceView: View {
    @Environment(\.studioColors) private var colors
    @Bindable var editorState: DocumentEditorState
    @Bindable var jobManager: RenderJobManager

    @State private var rangeStart: Int = 0
    @State private var rangeEnd: Int = 47
    @State private var filenamePrefix: String = "Frame"
    @State private var outputFormat: MovieOutputFormat = .mp4H264
    @State private var collisionPolicy: RenderCollisionPolicy = .refuseExisting
    @State private var submissionFeedback: String?
    @State private var showTracking = false
    @State private var showTimeline = false
    @State private var showingShaderPasses = false
    @State private var showingCompositorStudio: Bool = false

    public init(editorState: DocumentEditorState, jobManager: RenderJobManager = .shared) {
        self.editorState = editorState
        self.jobManager = jobManager
    }

    private var settings: RenderSettings { editorState.snapshot.renderSettings }

    private var cameras: [SceneObject] {
        editorState.snapshot.objectOrder.compactMap { id in
            guard editorState.snapshot.belongsToSelectedScene(id),
                  let object = editorState.snapshot.objects[id], object.kind.cameraData != nil else { return nil }
            return object
        }
    }

    private var renderBlocker: String? {
        if !editorState.isMetalAvailable { return "Rendering requires Metal." }
        if editorState.requiresRepair { return "Repair missing or damaged images to render." }
        if cameras.isEmpty { return "Create a shot camera to render." }
        return nil
    }

    public var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    shotControls
                    Divider()
                    outputControls
                    Divider()
                    advancedControls
                    DisclosureGroup {
                        sequenceControls
                            .padding(.vertical, 8)
                    } label: {
                        Label("Sequence & Movie", systemImage: "film")
                    }
                    DisclosureGroup {
                        finishingControls
                            .padding(.vertical, 8)
                    } label: {
                        Label("Finishing", systemImage: "wand.and.stars")
                    }
                    DeliveryPanel(queue: jobManager.deliveries, editor: editorState)
                    activity
                }
                .controlSize(.small)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            renderFooter
                .fixedSize(horizontal: false, vertical: true)
        }
        .groupBoxStyle(AppleStudioGroupBoxStyle())
        .background(colors.sidebar)
        .onAppear {
            if let clip = editorState.activeClip {
                configureSequence(for: clip)
            }
        }
        .sheet(isPresented: $showingShaderPasses) { ShaderAOVPanel(editor: editorState) }
        .sheet(isPresented: $showingCompositorStudio) { CompositorStudioSheetView(editorState: editorState) }
        .sheet(isPresented: $showTracking) { TrackingWorkspaceView(editor: editorState) }
        .sheet(isPresented: $showTimeline) { SequenceSheet(editorState: editorState) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.render.panel")
    }

    private func configureSequence(for clip: AnimationClip) {
        rangeStart = clip.startFrame
        rangeEnd = clip.endFrame
        filenamePrefix = clip.name
    }

    private func updateSettings(_ change: (inout RenderSettings) -> Void) {
        var next = settings
        change(&next)
        if next != settings { _ = editorState.commit(.updateRenderSettings(next)) }
    }

    private func row<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.callout).foregroundStyle(.secondary)
                .frame(width: 54, alignment: .leading)
                .accessibilityHidden(true)
            control()
                .labelsHidden()
                .frame(maxWidth: .infinity)
        }
    }

    private var shotControls: some View {
        let available = cameras
        let clips = editorState.snapshot.clips.values.sorted { $0.name < $1.name }
        let frame = Binding<Int>(
            get: { editorState.currentFrame },
            set: {
                editorState.stopPlayback()
                editorState.currentFrame = min(1_000_000_000, max(0, $0))
            }
        )
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("Render Studio", systemImage: "camera.aperture")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Button("Model", systemImage: "cube") { editorState.setWorkspace(.model) }
                    .help("Return to the modeling workspace")
            }

            if let first = available.first {
                row("Camera") {
                    Picker("Shot Camera", selection: Binding<ObjectID?>(
                        get: { settings.activeCameraID },
                        set: { _ = editorState.commit(.setActiveCamera($0)) }
                    )) {
                        Text("Auto · \(first.name)").tag(ObjectID?.none)
                        ForEach(available, id: \.id) { camera in
                            Text(camera.name).tag(ObjectID?.some(camera.id))
                        }
                    }
                    .lineLimit(1)
                    .accessibilityLabel("Shot Camera")
                    .accessibilityIdentifier("macpoly.render.cameraPicker")
                }
            } else {
                Button("Create Camera from View", systemImage: "camera.badge.ellipsis") {
                    editorState.createCameraFromView()
                }
                .accessibilityIdentifier("macpoly.render.createCamera")
            }

            if !clips.isEmpty {
                row("Clip") {
                    Picker("Animation Clip", selection: Binding<ClipID?>(
                        get: { settings.activeClipID },
                        set: { id in
                            updateSettings { $0.activeClipID = id }
                            if let id, let clip = editorState.snapshot.clips[id] {
                                configureSequence(for: clip)
                            }
                        }
                    )) {
                        Text("Rest Pose").tag(ClipID?.none)
                        ForEach(clips, id: \.id) { clip in
                            Text("\(clip.name) (\(clip.startFrame)…\(clip.endFrame))").tag(ClipID?.some(clip.id))
                        }
                    }
                    .lineLimit(1)
                    .accessibilityLabel("Animation Clip")
                    .accessibilityIdentifier("macpoly.render.clipPicker")
                }
            }

            row("Frame") {
                HStack(spacing: 5) {
                    TextField("Current Frame", value: frame, format: .number.grouping(.never))
                        .monospacedDigit()
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Current Frame")
                        .accessibilityIdentifier("macpoly.render.currentFrameField")
                    Stepper("Current Frame", value: frame, in: 0...1_000_000_000)
                        .accessibilityLabel("Step Current Frame")
                }
            }

            Text("Viewport Preview").font(.subheadline.weight(.semibold))
            ViewThatFits(in: .horizontal) {
                previewPicker.pickerStyle(.segmented).fixedSize()
                previewPicker.pickerStyle(.menu)
            }
            .labelsHidden()
            .frame(maxWidth: .infinity)
            .help("Preview shading changes the viewport only. Choose the output engine below.")
        }
    }

    private var previewPicker: some View {
        Picker("Viewport Preview", selection: Binding(
            get: { editorState.renderPreviewShading },
            set: { mode in
                editorState.renderPreviewShading = mode
                editorState.reevaluateScene()
            }
        )) {
            Text("Material").tag(ShadingMode.materialPreview)
            Text("Scene Lit").tag(ShadingMode.sceneLit)
            Text("Path Trace").tag(ShadingMode.pathTraced)
        }
        .accessibilityLabel("Viewport Preview")
        .accessibilityIdentifier("macpoly.render.previewShading")
    }

    private func setResolution(width: Int, height: Int) {
        updateSettings {
            $0.width = width
            $0.height = height
        }
    }

    private func dimension(_ name: String, _ key: WritableKeyPath<RenderSettings, Int>) -> some View {
        TextField(name, value: Binding(
            get: { settings[keyPath: key] },
            set: { pixels in
                updateSettings {
                    $0[keyPath: key] = min(max(pixels, RenderSettings.minDimension), RenderSettings.maxDimension)
                }
            }
        ), format: .number.grouping(.never))
        .monospacedDigit()
        .multilineTextAlignment(.trailing)
        .textFieldStyle(.roundedBorder)
        .accessibilityLabel(Text(name + " in pixels"))
        .accessibilityIdentifier(key == \.width ? "macpoly.render.widthField" : "macpoly.render.heightField")
        .help(name + " in pixels")
    }

    private var outputControls: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("Output", systemImage: "photo")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Button("1080p") { setResolution(width: 1920, height: 1080) }
                    .help("1920 × 1080 pixels")
                Button("4K") { setResolution(width: 3840, height: 2160) }
                    .help("3840 × 2160 pixels")
            }
            row("Size") {
                HStack(spacing: 5) {
                    dimension("Width", \.width)
                    Text("×").foregroundStyle(.secondary)
                    dimension("Height", \.height)
                    Text("px").foregroundStyle(.secondary)
                }
            }
            row("Engine") {
                Picker("Render Engine", selection: $editorState.renderEngine) {
                    Text("Raster").tag(RenderEngineKind.raster)
                    Text("Path Trace").tag(RenderEngineKind.pathTracer)
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("Render Engine")
                .accessibilityIdentifier("macpoly.render.enginePicker")
            }
            if editorState.renderEngine == .raster {
                row("Samples") {
                    Picker("Spatial Samples", selection: Binding(
                        get: { settings.samplesPerPixel },
                        set: { count in updateSettings { $0.samplesPerPixel = count } }
                    )) {
                        Text("1× Fast").tag(1)
                        Text("4× Fine").tag(4)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityLabel("Spatial Samples")
                    .accessibilityIdentifier("macpoly.render.samplesPicker")
                }
            } else {
                pathSampling
            }
            Toggle("Transparent Background", isOn: Binding(
                get: { settings.transparentBackground },
                set: { value in updateSettings { $0.transparentBackground = value } }
            ))
            .help("Save PNG files with straight alpha.")
            .accessibilityIdentifier("macpoly.render.transparentToggle")
        }
    }

    private var pathSampling: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Samples per pixel")
                Spacer()
                Text("\(editorState.pathTracerSettings.samplesPerPixel)")
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(
                value: Binding(
                    get: { Double(min(max(editorState.pathTracerSettings.samplesPerPixel, 8), 256)) },
                    set: { editorState.pathTracerSettings.samplesPerPixel = max(8, min(256, Int($0.rounded()))) }
                ),
                in: 8...256,
                step: 8
            )
            .accessibilityLabel("Path Tracer Samples Per Pixel")
            .accessibilityIdentifier("macpoly.render.pathTracer.sppSlider")
            Toggle("Denoise", isOn: $editorState.pathTracerSettings.enableDenoiser)
                .help("Use the à-trous wavelet denoiser.")
                .accessibilityIdentifier("macpoly.render.pathTracer.denoiserToggle")
        }
        .accessibilityIdentifier("macpoly.render.pathTracerControls")
    }

    private var advancedControls: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 9) {
                if editorState.renderEngine == .pathTracer {
                    Stepper("Max Bounces  \(editorState.pathTracerSettings.maxBounces)", value: Binding(
                        get: { min(max(editorState.pathTracerSettings.maxBounces, 1), 12) },
                        set: { editorState.pathTracerSettings.maxBounces = max(1, min(12, $0)) }
                    ), in: 1...12)
                    .monospacedDigit()
                    .accessibilityIdentifier("macpoly.render.pathTracer.bouncesStepper")

                    row("f-stop") {
                        TextField("f-stop", value: Binding(
                            get: { editorState.pathTracerSettings.apertureFStop },
                            set: { editorState.pathTracerSettings.apertureFStop = max(0, $0) }
                        ), format: .number.precision(.fractionLength(0...2)))
                        .accessibilityLabel("Aperture f-stop")
                        .accessibilityIdentifier("macpoly.render.pathTracer.fStopField")
                    }
                    row("Focus") {
                        HStack {
                            TextField("Focus", value: Binding(
                                get: { editorState.pathTracerSettings.focusDistance },
                                set: { editorState.pathTracerSettings.focusDistance = max(0.05, $0) }
                            ), format: .number.precision(.fractionLength(0...2)))
                            .accessibilityLabel("Focus distance in meters")
                            .accessibilityIdentifier("macpoly.render.pathTracer.focusDistanceField")
                            Text("m").foregroundStyle(.secondary)
                        }
                    }
                    Text("Set f-stop to zero to keep the entire scene in focus.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Shader Passes & EXR…") { showingShaderPasses = true }
                        .accessibilityIdentifier("macpoly.render.shaderPasses")
                    Toggle("Save passes and HDR TIFF", isOn: $editorState.pathTracerSettings.enableAOVExport)
                        .help("Save albedo, normal, depth and 32-bit linear beauty passes alongside the current frame.")
                        .accessibilityIdentifier("macpoly.render.pathTracer.aovExportToggle")
                }
                Picker("Existing Files", selection: $collisionPolicy) {
                    Text("Keep Existing").tag(RenderCollisionPolicy.refuseExisting)
                    Text("Resume Sequence").tag(RenderCollisionPolicy.resume)
                    Text("Overwrite").tag(RenderCollisionPolicy.overwrite)
                }
                .accessibilityIdentifier("macpoly.render.collisionPolicy")
                .help("Resume verifies PNG sequences. Movies and individual frames keep existing files unless you choose Overwrite.")
                FilmSettingsView(editor: editorState)
            }
            .textFieldStyle(.roundedBorder)
            .padding(.vertical, 8)
        } label: {
            Label("Advanced", systemImage: "slider.horizontal.3")
        }
    }

    private var sequenceControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Output Format", selection: $outputFormat) {
                Text("PNG Sequence").tag(MovieOutputFormat.pngSequence)
                Text("MP4 · H.264").tag(MovieOutputFormat.mp4H264)
                Text("MP4 · HEVC").tag(MovieOutputFormat.mp4HEVC)
                Text("MOV · ProRes 422").tag(MovieOutputFormat.proRes422)
                Text("MOV · ProRes 4444").tag(MovieOutputFormat.proRes4444)
            }
            .labelsHidden()
            .accessibilityLabel("Output Format")
            .accessibilityIdentifier("macpoly.render.outputFormatPicker")

            if outputFormat == .proRes4444 && !settings.transparentBackground {
                Text("Enable Transparent Background to include alpha in ProRes 4444.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            HStack(spacing: 5) {
                Text("Start")
                TextField("Start", value: $rangeStart, format: .number.grouping(.never))
                Text("End")
                TextField("End", value: $rangeEnd, format: .number.grouping(.never))
            }
            row("Prefix") {
                TextField("Prefix", text: $filenamePrefix)
                    .accessibilityLabel("Filename Prefix")
            }
            if outputFormat == .pngSequence {
                Button("Render PNG Sequence…", action: submitSequence)
                    .accessibilityLabel("Render PNG Sequence")
                    .accessibilityIdentifier("macpoly.render.submitSequence")
            } else {
                Text(collisionPolicy == .overwrite
                     ? "Overwrite will replace the selected movie after encoding."
                     : "Existing movies are kept. Choose a new filename or select Overwrite in Advanced.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Export Movie…", systemImage: "film", action: submitMovieExport)
                    .accessibilityLabel("Render and Export Movie")
                    .accessibilityIdentifier("macpoly.render.submitMovie")
            }
        }
        .textFieldStyle(.roundedBorder)
        .disabled(renderBlocker != nil)
    }

    private var finishingControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            if editorState.renderEngine == .pathTracer {
                Button("Compositor & Pass Viewer…") { showingCompositorStudio = true }
                    .accessibilityIdentifier("macpoly.render.openCompositorButton")
            }
            Button("Track and Stabilize…") { showTracking = true }
            DrawingStudioButton(editor: editorState)
            Button("Edit Video and Audio…") { showTimeline = true }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var activity: some View {
        if !jobManager.movieExports.isEmpty {
            GroupBox("Movie Exports (\(jobManager.movieExports.count))") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(jobManager.movieExports) { exportJob in
                        movieExportRow(exportJob)
                        Divider()
                    }
                    if jobManager.movieExports.contains(where: \.isTerminal) {
                        Button("Clear Completed Movies") { jobManager.clearFinishedMovieExports() }
                            .accessibilityIdentifier("macpoly.render.clearMovies")
                    }
                }
            }
            .accessibilityIdentifier("macpoly.render.movieExportList")
        }

        if !jobManager.jobs.isEmpty {
            GroupBox("Render Jobs (\(jobManager.jobs.count))") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(jobManager.jobs, id: \.id) { job in
                        renderJobRow(job)
                        Divider()
                    }
                    if jobManager.jobs.contains(where: { $0.state.isTerminal }) {
                        Button("Clear Completed Jobs") { jobManager.clearFinishedJobs() }
                    }
                }
            }
            .accessibilityIdentifier("macpoly.render.jobList")
        }
    }

    private var renderFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let issue = renderBlocker {
                Label(issue, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            } else if editorState.hasActivePreview {
                Label("Rendering uses the last committed edit.", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let feedback = submissionFeedback {
                HStack(alignment: .firstTextBaseline) {
                    Text(feedback)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .help(feedback)
                    Spacer(minLength: 0)
                    Button { submissionFeedback = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Dismiss render message")
                }
            }
            HStack {
                Text("Frame \(editorState.currentFrame)")
                Spacer(minLength: 4)
                Text("\(settings.width, format: .number.grouping(.never)) × \(settings.height, format: .number.grouping(.never)) · PNG")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)

            Button(action: submitSingleFrame) {
                Label("Render Current Frame…", systemImage: "photo")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .disabled(renderBlocker != nil)
            .accessibilityLabel("Render Current Frame")
            .accessibilityIdentifier("macpoly.render.submitFrame")
        }
        .padding(12)
    }

    private func renderJobRow(_ job: RenderJobProgress) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(job.documentName)
                    .font(.caption.weight(.semibold))
                Spacer()
                Text(stateLabel(job.state))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(stateColor(job.state))
            }

            ProgressView(value: job.fractionCompleted)
                .controlSize(.small)

            HStack {
                Text("\(job.completedFrames)/\(job.totalFrames) frames · \(String(format: "%.1fs", job.elapsedSeconds))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                if !job.state.isTerminal {
                    Button("Cancel") {
                        jobManager.cancel(jobID: job.id)
                    }
                    .controlSize(.mini)
                    .accessibilityIdentifier("macpoly.render.cancelJob")
                }
                Button("Reveal in Finder") {
                    jobManager.revealInFinder(url: job.destinationURL)
                }
                .controlSize(.mini)
                .accessibilityIdentifier("macpoly.render.revealJob")
            }

            if let err = job.errorMessage {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(.red)
            }
        }
    }

    private func movieExportRow(_ exportJob: MovieExportJobState) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Image(systemName: "film")
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                Text(exportJob.title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Text(moviePhaseLabel(exportJob.phase))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(moviePhaseColor(exportJob.phase))
            }

            if !exportJob.isTerminal {
                ProgressView(value: exportJob.fractionCompleted)
                    .controlSize(.small)
            }

            HStack {
                Text(movieDetailText(exportJob))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if !exportJob.isTerminal {
                    Button("Cancel") {
                        jobManager.cancelMovieExport(id: exportJob.id)
                    }
                    .controlSize(.mini)
                    .accessibilityIdentifier("macpoly.render.cancelMovie")
                }
                if case .completed = exportJob.phase {
                    Button("Reveal in Finder") {
                        jobManager.revealInFinder(url: exportJob.outputURL)
                    }
                    .controlSize(.mini)
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel("Reveal \(exportJob.title) in Finder")
                    .accessibilityIdentifier("macpoly.render.revealMovie")
                }
            }

            if case .failed(let message) = exportJob.phase {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(.red)
            }
        }
    }

    private func submitMovieExport() {
        let chosenFormat: MovieOutputFormat = (outputFormat == .pngSequence) ? .mp4H264 : outputFormat
        let ext = chosenFormat.fileExtension
        let panel = NSSavePanel()
        panel.title = "Render & Export \(chosenFormat.displayName)"
        panel.allowedContentTypes = (ext == "mov") ? [.quickTimeMovie] : [.mpeg4Movie]
        let baseName = filenamePrefix.isEmpty ? editorState.committedSnapshot.name : filenamePrefix
        panel.nameFieldStringValue = "\(baseName).\(ext)"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let snapshot = editorState.committedSnapshot
        let overwrite = collisionPolicy == .overwrite
        let clipID = snapshot.renderSettings.activeClipID
        let fps = clipID.flatMap { snapshot.clips[$0]?.fps } ?? 24
        let start = min(rangeStart, rangeEnd)
        let end = max(rangeStart, rangeEnd)

        let engine = editorState.renderEngine
        let ptSettings = editorState.pathTracerSettings

        Task {
            do {
                _ = try await jobManager.submitMovieExport(
                    snapshot: snapshot,
                    clipID: clipID,
                    startFrame: start,
                    endFrame: end,
                    fps: fps,
                    format: chosenFormat,
                    outputURL: url,
                    overwrite: overwrite,
                    engine: engine,
                    pathTracerSettings: ptSettings
                )
                submissionFeedback = "Rendering frames \(start)…\(end) for \(url.lastPathComponent) (\(chosenFormat.displayName), \(engine.displayName))."
            } catch {
                submissionFeedback = error.localizedDescription
            }
        }
    }

    private func moviePhaseLabel(_ phase: MovieExportJobState.Phase) -> String {
        switch phase {
        case .renderingFrames(let done, let total): return "Rendering \(done)/\(total)"
        case .encodingMovie: return "Encoding…"
        case .completed: return "Completed"
        case .cancelled: return "Cancelled"
        case .failed: return "Failed"
        }
    }

    private func moviePhaseColor(_ phase: MovieExportJobState.Phase) -> Color {
        switch phase {
        case .completed: return .green
        case .failed: return .red
        case .cancelled: return .orange
        case .renderingFrames, .encodingMovie: return .accentColor
        }
    }

    private func movieDetailText(_ exportJob: MovieExportJobState) -> String {
        switch exportJob.phase {
        case .renderingFrames(let done, let total):
            return "\(exportJob.format.displayName) · \(done)/\(total) frames"
        case .encodingMovie:
            return "Encoding \(exportJob.format.displayName)…"
        case .completed(let frameCount, let duration, let bytes):
            let sizeStr = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            return "\(frameCount) frames · \(String(format: "%.1fs", duration)) · \(sizeStr)"
        case .cancelled:
            return "Cancelled"
        case .failed:
            return exportJob.format.displayName
        }
    }

    private func submitSingleFrame() {
        let panel = NSSavePanel()
        panel.title = "Render Current Frame as PNG"
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(editorState.committedSnapshot.name)-\(String(format: "%04d", editorState.currentFrame)).png"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let request = RenderJobRequest(
            snapshot: editorState.committedSnapshot,
            target: .singleFrame(frame: editorState.currentFrame, outputURL: url),
            collisionPolicy: collisionPolicy == .resume ? .refuseExisting : collisionPolicy
        )
        let engine = editorState.renderEngine
        let ptSettings = editorState.pathTracerSettings
        let aovDir: URL? = (engine == .pathTracer && ptSettings.enableAOVExport)
            ? url.deletingLastPathComponent().appendingPathComponent(
                "\(url.deletingPathExtension().lastPathComponent)-AOVs",
                isDirectory: true
            )
            : nil

        Task {
            do {
                _ = try await jobManager.submit(
                    request,
                    engine: engine,
                    pathTracerSettings: ptSettings,
                    aovDirectory: aovDir
                )
                if let aovDir {
                    submissionFeedback = "Submitted path-traced frame \(editorState.currentFrame) to \(url.lastPathComponent) (+ AOVs in \(aovDir.lastPathComponent)/)."
                } else {
                    submissionFeedback = "Submitted frame \(editorState.currentFrame) to \(url.lastPathComponent) (\(engine.displayName))."
                }
            } catch {
                submissionFeedback = error.localizedDescription
            }
        }
    }

    private func submitSequence() {
        let panel = NSOpenPanel()
        panel.title = "Choose Output Folder for PNG Sequence"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let dirURL = panel.url else { return }

        let request = RenderJobRequest(
            snapshot: editorState.committedSnapshot,
            target: .sequence(
                startFrame: min(rangeStart, rangeEnd),
                endFrame: max(rangeStart, rangeEnd),
                outputDirectory: dirURL,
                filenamePrefix: filenamePrefix.isEmpty ? "Frame" : filenamePrefix
            ),
            collisionPolicy: collisionPolicy
        )
        let engine = editorState.renderEngine
        var ptSettings = editorState.pathTracerSettings
        ptSettings.enableAOVExport = false

        Task {
            do {
                _ = try await jobManager.submit(
                    request,
                    engine: engine,
                    pathTracerSettings: ptSettings,
                    aovDirectory: nil
                )
                submissionFeedback = "Submitted sequence \(rangeStart)…\(rangeEnd) to \(dirURL.lastPathComponent) (\(engine.displayName))."
            } catch {
                submissionFeedback = error.localizedDescription
            }
        }
    }

    private func stateLabel(_ state: RenderJobState) -> String {
        switch state {
        case .queued: return "Queued"
        case .preflighting: return "Preflighting"
        case .running: return "Rendering"
        case .cancelling: return "Cancelling…"
        case .completed: return "Completed"
        case .cancelled: return "Cancelled"
        case .failed: return "Failed"
        }
    }

    private func stateColor(_ state: RenderJobState) -> Color {
        switch state {
        case .completed: return .green
        case .failed: return .red
        case .cancelled, .cancelling: return .orange
        default: return .accentColor
        }
    }
}
