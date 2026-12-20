import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyJobs

// MARK: - Render Workspace Panel & Global Job Queue (REND-02 / REND-03)

public struct RenderWorkspaceView: View {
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

    public var body: some View {
        let settings = editorState.snapshot.renderSettings
        let cameras = editorState.snapshot.objectOrder.compactMap { oid -> SceneObject? in
            guard let o = editorState.snapshot.objects[oid], o.kind.cameraData != nil else { return nil }
            return o
        }
        let clips = Array(editorState.snapshot.clips.values).sorted { $0.name < $1.name }

        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Final Render Output")
                    .font(.headline)

                if editorState.requiresRepair {
                    Label("Resolve missing or corrupt image resources before rendering final outputs.", systemImage: "exclamationmark.octagon.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                if editorState.hasActivePreview {
                    Label("Active live preview will be excluded — render always uses the last committed revision.", systemImage: "info.circle")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }

                FilmSettingsView(editor: editorState)
                GroupBox("Finishing") {
                    VStack(alignment: .leading, spacing: 8) {
                        Button("Track and stabilize…") { showTracking = true }
                            .sheet(isPresented: $showTracking) { TrackingWorkspaceView(editor: editorState) }
                        DrawingStudioButton(editor: editorState)
                        Button("Edit video and audio…") { showTimeline = true }
                            .sheet(isPresented: $showTimeline) { SequenceSheet(editorState: editorState) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }

                GroupBox("Render Engine & Sampling (REND-02 / V1.4)") {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Render Engine", selection: $editorState.renderEngine) {
                            ForEach(RenderEngineKind.allCases, id: \.self) { kind in
                                Text(kind.displayName).tag(kind)
                            }
                        }
                        .controlSize(.small)
                        .accessibilityLabel("Render Engine")
                        .accessibilityIdentifier("macpoly.render.enginePicker")

                        Divider()

                        HStack(spacing: 6) {
                            Button("1080p (1920×1080)") {
                                var next = settings; next.width = 1920; next.height = 1080
                                _ = editorState.commit(.updateRenderSettings(next))
                            }
                            .controlSize(.small)
                            Button("4K UHD (3840×2160)") {
                                var next = settings; next.width = 3840; next.height = 2160
                                _ = editorState.commit(.updateRenderSettings(next))
                            }
                            .controlSize(.small)
                        }

                        HStack {
                            Text("Width").font(.caption)
                            TextField("Width", value: Binding(
                                get: { settings.width },
                                set: { w in
                                    var next = settings
                                    next.width = min(max(w, RenderSettings.minDimension), RenderSettings.maxDimension)
                                    _ = editorState.commit(.updateRenderSettings(next))
                                }
                            ), format: .number)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                            .accessibilityIdentifier("macpoly.render.widthField")

                            Text("Height").font(.caption)
                            TextField("Height", value: Binding(
                                get: { settings.height },
                                set: { h in
                                    var next = settings
                                    next.height = min(max(h, RenderSettings.minDimension), RenderSettings.maxDimension)
                                    _ = editorState.commit(.updateRenderSettings(next))
                                }
                            ), format: .number)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                            .accessibilityIdentifier("macpoly.render.heightField")
                        }

                        if editorState.renderEngine == .raster {
                            Picker("Spatial Samples", selection: Binding(
                                get: { settings.samplesPerPixel },
                                set: { s in
                                    var next = settings; next.samplesPerPixel = s
                                    _ = editorState.commit(.updateRenderSettings(next))
                                }
                            )) {
                                Text("1× (Fast)").tag(1)
                                Text("4× Rotated Grid (Full)").tag(4)
                            }
                            .pickerStyle(.segmented)
                            .controlSize(.small)
                            .accessibilityIdentifier("macpoly.render.samplesPicker")
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text("Samples Per Pixel (SPP)").font(.caption)
                                        Spacer()
                                        Text("\(editorState.pathTracerSettings.samplesPerPixel) spp")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    Slider(
                                        value: Binding(
                                            get: { Double(min(max(editorState.pathTracerSettings.samplesPerPixel, 8), 256)) },
                                            set: { editorState.pathTracerSettings.samplesPerPixel = max(8, min(256, Int($0.rounded()))) }
                                        ),
                                        in: 8...256,
                                        step: 8
                                    )
                                    .controlSize(.small)
                                    .accessibilityLabel("Path Tracer Samples Per Pixel")
                                    .accessibilityIdentifier("macpoly.render.pathTracer.sppSlider")
                                }

                                Stepper(
                                    value: Binding(
                                        get: { min(max(editorState.pathTracerSettings.maxBounces, 1), 12) },
                                        set: { editorState.pathTracerSettings.maxBounces = max(1, min(12, $0)) }
                                    ),
                                    in: 1...12
                                ) {
                                    HStack {
                                        Text("Max Bounces").font(.caption)
                                        Spacer()
                                        Text("\(editorState.pathTracerSettings.maxBounces)")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .controlSize(.small)
                                .accessibilityIdentifier("macpoly.render.pathTracer.bouncesStepper")

                                Toggle("À-Trous Wavelet Denoiser", isOn: $editorState.pathTracerSettings.enableDenoiser)
                                    .font(.caption)
                                    .accessibilityIdentifier("macpoly.render.pathTracer.denoiserToggle")

                                Divider()

                                Text("Thin-Lens Depth of Field (0 = Sharp Pinhole)")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)

                                HStack {
                                    Text("f-stop").font(.caption)
                                    TextField("f-stop", value: Binding(
                                        get: { editorState.pathTracerSettings.apertureFStop },
                                        set: { editorState.pathTracerSettings.apertureFStop = max(0.0, $0) }
                                    ), format: .number.precision(.fractionLength(0...2)))
                                    .textFieldStyle(.roundedBorder)
                                    .controlSize(.small)
                                    .accessibilityIdentifier("macpoly.render.pathTracer.fStopField")

                                    Text("Focus (m)").font(.caption)
                                    TextField("Focus", value: Binding(
                                        get: { editorState.pathTracerSettings.focusDistance },
                                        set: { editorState.pathTracerSettings.focusDistance = max(0.05, $0) }
                                    ), format: .number.precision(.fractionLength(0...2)))
                                    .textFieldStyle(.roundedBorder)
                                    .controlSize(.small)
                                    .accessibilityIdentifier("macpoly.render.pathTracer.focusDistanceField")
                                }

                                Button("Shader AOVs & Multilayer EXR…") { showingShaderPasses = true }
                                    .sheet(isPresented: $showingShaderPasses) { ShaderAOVPanel(editor: editorState) }
                                    .accessibilityIdentifier("macpoly.render.shaderPasses")

                                Toggle("Export AOV Passes + 32-bit Linear HDR TIFF", isOn: $editorState.pathTracerSettings.enableAOVExport)
                                    .font(.caption)
                                    .help("Saves albedo.png, normal.png, depth.png, and beauty-linear.tiff into a sibling folder for single-frame renders.")
                                    .accessibilityIdentifier("macpoly.render.pathTracer.aovExportToggle")

                                Button {
                                    showingCompositorStudio = true
                                } label: {
                                    Label("Open Compositor & Live AOV Viewer…", systemImage: "square.stack.3d.up.fill")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .accessibilityIdentifier("macpoly.render.openCompositorButton")
                            }
                            .accessibilityIdentifier("macpoly.render.pathTracerControls")
                            .sheet(isPresented: $showingCompositorStudio) {
                                CompositorStudioSheetView(editorState: editorState)
                            }
                        }

                        Toggle("Transparent Background (Straight Alpha PNG)", isOn: Binding(
                            get: { settings.transparentBackground },
                            set: { t in
                                var next = settings; next.transparentBackground = t
                                _ = editorState.commit(.updateRenderSettings(next))
                            }
                        ))
                        .font(.caption)
                        .accessibilityIdentifier("macpoly.render.transparentToggle")

                        Picker("Shot Camera", selection: Binding<ObjectID?>(
                            get: { settings.activeCameraID },
                            set: { cid in _ = editorState.commit(.setActiveCamera(cid)) }
                        )) {
                            Text("Auto (First Camera)").tag(ObjectID?.none)
                            ForEach(cameras, id: \.id) { cam in
                                Text(cam.name).tag(ObjectID?.some(cam.id))
                            }
                        }
                        .controlSize(.small)

                        Picker("Animation Clip", selection: Binding<ClipID?>(
                            get: { settings.activeClipID },
                            set: { cid in
                                var next = settings; next.activeClipID = cid
                                _ = editorState.commit(.updateRenderSettings(next))
                                if let c = cid.flatMap({ editorState.snapshot.clips[$0] }) {
                                    rangeStart = c.startFrame
                                    rangeEnd = c.endFrame
                                    filenamePrefix = c.name
                                }
                            }
                        )) {
                            Text("Rest Pose (No Clip)").tag(ClipID?.none)
                            ForEach(clips, id: \.id) { c in
                                Text("\(c.name) (\(c.startFrame)…\(c.endFrame))").tag(ClipID?.some(c.id))
                            }
                        }
                        .controlSize(.small)

                        Text(
                            editorState.renderEngine == .pathTracer
                                ? "Pipeline: Hardware Metal ray-traced path tracer (PBR GGX, global illumination, soft shadows, thin-lens DoF, À-Trous denoiser, and optional AOV/32-bit HDR TIFF export)."
                                : "Pipeline: Full-quality Metal raster PBR (color-tagged 8-bit sRGB PNG) with real-time IBL & directional shadow map."
                        )
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                GroupBox("Sequence, Movie & Submission (REND-03 / V1.1)") {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Output Format", selection: $outputFormat) {
                            ForEach(MovieOutputFormat.allCases, id: \.self) { fmt in
                                Text(fmt.displayName).tag(fmt)
                            }
                        }
                        .controlSize(.small)
                        .accessibilityLabel("Output Format")
                        .accessibilityIdentifier("macpoly.render.outputFormatPicker")

                        if outputFormat == .proRes4444 && !settings.transparentBackground {
                            Text("Tip: Enable 'Transparent Background' above to include straight alpha in ProRes 4444.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Divider()

                        HStack {
                            Text("Start").font(.caption)
                            TextField("Start", value: $rangeStart, format: .number)
                                .textFieldStyle(.roundedBorder).controlSize(.small)
                            Text("End").font(.caption)
                            TextField("End", value: $rangeEnd, format: .number)
                                .textFieldStyle(.roundedBorder).controlSize(.small)
                        }

                        HStack {
                            Text("Prefix").font(.caption)
                            TextField("Prefix", text: $filenamePrefix)
                                .textFieldStyle(.roundedBorder).controlSize(.small)
                        }

                        Picker("Existing Output", selection: $collisionPolicy) {
                            Text("Refuse Existing (Safe)").tag(RenderCollisionPolicy.refuseExisting)
                            Text("Resume Verified Sequence").tag(RenderCollisionPolicy.resume)
                            Text("Overwrite Existing").tag(RenderCollisionPolicy.overwrite)
                        }
                        .controlSize(.small)

                        HStack(spacing: 8) {
                            Button("Render Current Frame…") {
                                submitSingleFrame()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(!editorState.isMetalAvailable || editorState.requiresRepair)
                            .accessibilityLabel("Render Current Frame")
                            .accessibilityIdentifier("macpoly.render.submitFrame")

                            Button("Render Sequence…") {
                                submitSequence()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(!editorState.isMetalAvailable || editorState.requiresRepair)
                            .accessibilityLabel("Render PNG Sequence")
                            .accessibilityIdentifier("macpoly.render.submitSequence")
                        }

                        Button {
                            submitMovieExport()
                        } label: {
                            Label(
                                outputFormat == .pngSequence
                                    ? "Render & Export Movie (MP4)…"
                                    : "Render & Export Movie (\(outputFormat.fileExtension.uppercased()))…",
                                systemImage: "film"
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(!editorState.isMetalAvailable || editorState.requiresRepair)
                        .accessibilityLabel("Render and Export Movie")
                        .accessibilityIdentifier("macpoly.render.submitMovie")

                        if let feedback = submissionFeedback {
                            Text(feedback)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // Direct Movie Exports Progress & Finder Reveal (V1.1)
                if !jobManager.movieExports.isEmpty {
                    GroupBox("Movie Exports (\(jobManager.movieExports.count))") {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(jobManager.movieExports) { exportJob in
                                movieExportRow(exportJob)
                                Divider()
                            }
                            if jobManager.movieExports.contains(where: \.isTerminal) {
                                Button("Clear Completed Movies") {
                                    jobManager.clearFinishedMovieExports()
                                }
                                .controlSize(.mini)
                                .accessibilityIdentifier("macpoly.render.clearMovies")
                            }
                        }
                    }
                    .accessibilityIdentifier("macpoly.render.movieExportList")
                }

                DeliveryPanel(queue: jobManager.deliveries, editor: editorState)

                // Global Render Job Queue (Survives closing document window per REND-03)
                GroupBox("Render Jobs (\(jobManager.jobs.count))") {
                    VStack(alignment: .leading, spacing: 8) {
                        if jobManager.jobs.isEmpty {
                            Text("No render jobs submitted yet. Queued jobs continue running even if you close this document.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(jobManager.jobs, id: \.id) { job in
                                renderJobRow(job)
                                Divider()
                            }
                            if jobManager.jobs.contains(where: { $0.state.isTerminal }) {
                                Button("Clear Completed Jobs") {
                                    jobManager.clearFinishedJobs()
                                }
                                .controlSize(.mini)
                            }
                        }
                    }
                }
                .accessibilityIdentifier("macpoly.render.jobList")
            }
            .padding(10)
        }
        .groupBoxStyle(AppleStudioGroupBoxStyle())
        .background(.regularMaterial)
        .onAppear {
            if let clip = editorState.activeClip {
                rangeStart = clip.startFrame
                rangeEnd = clip.endFrame
                filenamePrefix = clip.name
            }
        }
        .accessibilityIdentifier("macpoly.render.panel")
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

        let fps = editorState.activeClip?.fps ?? 24
        let clipID = editorState.committedSnapshot.renderSettings.activeClipID ?? editorState.activeClip?.id
        let start = min(rangeStart, rangeEnd)
        let end = max(rangeStart, rangeEnd)

        let engine = editorState.renderEngine
        let ptSettings = editorState.pathTracerSettings

        Task {
            do {
                _ = try await jobManager.submitMovieExport(
                    snapshot: editorState.committedSnapshot,
                    clipID: clipID,
                    startFrame: start,
                    endFrame: end,
                    fps: fps,
                    format: chosenFormat,
                    outputURL: url,
                    overwrite: true,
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
