import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyJobs
import PolyMetal

// MARK: - Render Workspace Panel & Global Job Queue (REND-02 / REND-03)

struct RenderWorkspaceView: View {
    @Environment(\.studioColors) private var colors
    @Bindable var editorState: DocumentEditorState
    @Bindable var jobManager: RenderJobManager
    @Bindable var chrome: StudioChrome

    @State private var rangeStart: Int = 0
    @State private var rangeEnd: Int = 47
    @State private var filenamePrefix: String = "Frame"
    @State private var outputFormat: MovieOutputFormat = .mp4H264
    @State private var collisionPolicy: RenderCollisionPolicy = .refuseExisting
    /// A message of its own, such as an error before a render starts.
    @State private var submissionFeedback: String?
    /// The render started last. Its line follows the job.
    @State private var notice: (line: RenderNotice, job: NoticeJob)?

    private enum NoticeJob { case render(RenderJobID), movie(UUID) }

    /// Nothing once the job is cleared from the list.
    private var noticeText: String? {
        guard let notice else { return nil }
        switch notice.job {
        case .render(let id): return jobManager.jobs.first { $0.id == id }.map { notice.line.text($0.state.noticeStage) }
        case .movie(let id): return jobManager.movieExports.first { $0.id == id }.map { notice.line.text($0.phase.noticeStage) }
        }
    }

    private func announce(_ text: String, file: URL, job: NoticeJob, note: String? = nil) {
        submissionFeedback = nil
        notice = (RenderNotice(file: file.lastPathComponent, working: text, note: note), job)
    }
    @State private var showTracking = false
    @State private var showTimeline = false
    @State private var showingShaderPasses = false
    @State private var measuring: Task<Void, Never>?
    @State private var showingLightMix = false
    @State private var showingLightLayers = false

    private var settings: RenderSettings { editorState.snapshot.renderSettings }

    private var cameras: [SceneObject] {
        editorState.snapshot.objectOrder.compactMap { id in
            guard editorState.snapshot.belongsToSelectedScene(id),
                  let object = editorState.snapshot.objects[id], object.kind.cameraData != nil else { return nil }
            return object
        }
    }

    private var renderBlocker: String? {
        if !editorState.isMetalAvailable { return "This Mac cannot render because Metal is not available." }
        if editorState.requiresRepair { return "Fix the missing or damaged images first." }
        if cameras.isEmpty { return "Add a camera first. It decides what the picture shows." }
        if settings.isLarge {
            if isMovie { return "Movies can have up to 4,096 pixels a side. Choose a smaller size." }
            if editorState.renderEngine != .pathTracer { return "This size needs Realistic quality. Quick pictures can have up to 4,096 pixels a side." }
            if editorState.pathTracerSettings.enableAOVExport { return "This size cannot save color, normal and depth layers. Turn them off under More Options." }
            if editorState.snapshot.compositeGraph?.isActive == true { return "Compositing works on pictures of up to 4,096 pixels a side. Choose a smaller size, or turn off Use in Renders under Compositing." }
            if editorState.renderRegion != nil { return "This size cannot be rendered in part. Clear the render region first." }
        }
        return nil
    }

    private var isMovie: Bool { chrome.rendersMovie }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    StudioSegments(items: [
                        .init(value: false, title: "Image", systemImage: "photo", help: "Render one picture", identifier: "macpoly.render.image"),
                        .init(value: true, title: "Movie", systemImage: "film", help: "Render the animation", identifier: "macpoly.render.movie")
                    ], selection: isMovie, height: 30, fill: true) { chrome.rendersMovie = $0 }
                    .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    activity
                    StudioSection("Shot", systemImage: "video", open: true) { shotControls }
                    StudioSection("Quality", systemImage: "sparkles", open: true) { qualityControls }
                    StudioSection("Compositing", systemImage: "camera.filters", open: true) { CompositePanel(editor: editorState, chrome: chrome) }
                    StudioSection("Size and File", systemImage: "aspectratio", open: true) { fileControls }
                    StudioSection("More Options", systemImage: "slider.horizontal.3") { advancedControls }
                    StudioSection("Finish the Footage", systemImage: "wand.and.stars") { finishingControls }
                    StudioSection("Render Several Shots", systemImage: "square.stack.3d.up") {
                        DeliveryPanel(queue: jobManager.deliveries, editor: editorState)
                    }
                }
                .font(.system(size: 12))
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            renderFooter
                .fixedSize(horizontal: false, vertical: true)
        }
        .background(colors.sidebar)
        .onAppear {
            if let clip = editorState.activeClip { configureSequence(for: clip) }
        }
        .sheet(isPresented: $showingShaderPasses) { ShaderAOVPanel(editor: editorState) }
        .sheet(isPresented: $showingLightMix) { LightMixSheet(editor: editorState) }
        .sheet(isPresented: $showingLightLayers) { LightLayersSheet(editor: editorState) }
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
            Text(title)
                .frame(width: 72, alignment: .leading)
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
            if let first = available.first {
                row("Camera") {
                    Picker("Shot Camera", selection: Binding<ObjectID?>(
                        get: { settings.activeCameraID },
                        set: { _ = editorState.commit(.setActiveCamera($0)) }
                    )) {
                        Text("Automatic: \(first.name)").tag(ObjectID?.none)
                        ForEach(available, id: \.id) { camera in
                            Text(camera.name).tag(ObjectID?.some(camera.id))
                        }
                    }
                    .lineLimit(1)
                    .accessibilityLabel("Shot Camera")
                    .accessibilityIdentifier("macpoly.render.cameraPicker")
                }
                if let note = CameraCutNote.text(in: editorState.snapshot, clipID: settings.activeClipID) {
                    StudioHint(note).accessibilityIdentifier("macpoly.render.cameraCuts")
                }
            } else {
                Button("Add a Camera Here", systemImage: "video.badge.plus") {
                    editorState.addCameraHere(takingShot: true)
                }
                .accessibilityIdentifier("macpoly.render.createCamera")
            }

            if !clips.isEmpty {
                row("Animation") {
                    Picker("Animation Clip", selection: Binding<ClipID?>(
                        get: { settings.activeClipID },
                        set: { id in
                            editorState.showClip(id)
                            if let id, let clip = editorState.snapshot.clips[id] {
                                configureSequence(for: clip)
                            }
                        }
                    )) {
                        Text("None").tag(ClipID?.none)
                        ForEach(clips, id: \.id) { clip in
                            Text(clip.name).tag(ClipID?.some(clip.id))
                        }
                    }
                    .lineLimit(1)
                    .accessibilityLabel("Animation Clip")
                    .accessibilityIdentifier("macpoly.render.clipPicker")
                }
            }

            if isMovie {
                row("Frames") {
                    HStack(spacing: 6) {
                        TextField("First Frame", value: $rangeStart, format: .number.grouping(.never)).accessibilityLabel("First Frame")
                        Text("to").foregroundStyle(.secondary)
                        TextField("Last Frame", value: $rangeEnd, format: .number.grouping(.never)).accessibilityLabel("Last Frame")
                    }
                    .monospacedDigit().textFieldStyle(.roundedBorder)
                }
            } else {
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
            }
        }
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
                    $0[keyPath: key] = min(max(pixels, RenderSettings.minDimension), RenderSettings.maxLargeDimension)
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

    private var qualityControls: some View {
        VStack(alignment: .leading, spacing: 9) {
            StudioSegments(items: [
                .init(value: RenderEngineKind.raster, title: "Quick", systemImage: "hare"),
                .init(value: RenderEngineKind.pathTracer, title: "Realistic", systemImage: "rays")
            ], selection: editorState.renderEngine, fill: true) { engine in
                editorState.renderEngine = engine
                editorState.reevaluateScene()
            }
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityIdentifier("macpoly.render.enginePicker")
            if editorState.renderEngine == .raster {
                StudioHint("Ready in a moment. Reflections and soft light are approximate.")
                Toggle("Smooth edges", isOn: Binding(
                    get: { settings.samplesPerPixel > 1 },
                    set: { on in updateSettings { $0.samplesPerPixel = on ? 4 : 1 } }
                ))
                .accessibilityIdentifier("macpoly.render.samplesPicker")
            } else {
                StudioHint("Follows real light for true shadows, glass and reflections. Takes longer.")
                pathSampling
            }
            MotionBlurControl(editor: editorState)
            ViewLightToggle(editor: editorState)
        }
    }

    private static let sizes: [(name: String, width: Int, height: Int)] = [
        ("HD, 1920 × 1080", 1920, 1080), ("4K, 3840 × 2160", 3840, 2160),
        ("8K, 7680 × 4320", 7680, 4320), ("16K, 15360 × 8640", 15360, 8640),
        ("Square, 1080 × 1080", 1080, 1080), ("Vertical, 1080 × 1920", 1080, 1920), ("Small, 1280 × 720", 1280, 720)
    ]

    private var fileControls: some View {
        VStack(alignment: .leading, spacing: 9) {
            row("Size") {
                Picker("Size", selection: Binding<Int>(
                    get: { Self.sizes.firstIndex { $0.width == settings.width && $0.height == settings.height } ?? -1 },
                    set: { index in
                        guard Self.sizes.indices.contains(index) else { return }
                        setResolution(width: Self.sizes[index].width, height: Self.sizes[index].height)
                    }
                )) {
                    ForEach(Self.sizes.indices, id: \.self) { Text(Self.sizes[$0].name).tag($0) }
                    if !Self.sizes.contains(where: { $0.width == settings.width && $0.height == settings.height }) {
                        Text("Custom").tag(-1)
                    }
                }
                .accessibilityIdentifier("macpoly.render.sizePicker")
            }
            row("Pixels") {
                HStack(spacing: 5) {
                    dimension("Width", \.width)
                    Text("×").foregroundStyle(.secondary)
                    dimension("Height", \.height)
                }
            }
            if !isMovie { RenderRegionControl(editor: editorState) }
            if isMovie {
                row("File") {
                    Picker("Output Format", selection: $outputFormat) {
                        Text("MP4, plays anywhere").tag(MovieOutputFormat.mp4H264)
                        Text("MP4, smaller file (HEVC)").tag(MovieOutputFormat.mp4HEVC)
                        Text("ProRes 422, for editing").tag(MovieOutputFormat.proRes422)
                        Text("ProRes 4444, can be see-through").tag(MovieOutputFormat.proRes4444)
                        Text("A folder of PNG images").tag(MovieOutputFormat.pngSequence)
                    }
                    .accessibilityLabel("Output Format")
                    .accessibilityIdentifier("macpoly.render.outputFormatPicker")
                }
                row("Name") {
                    TextField("Name", text: $filenamePrefix).textFieldStyle(.roundedBorder).accessibilityLabel("File Name")
                }
            }
            if !isMovie || outputFormat == .pngSequence || outputFormat == .proRes4444 {
                Toggle("See-through background", isOn: Binding(
                    get: { settings.transparentBackground },
                    set: { value in updateSettings { $0.transparentBackground = value } }
                ))
                .help("Leaves the background empty, so that you can place the picture over something else")
                .accessibilityIdentifier("macpoly.render.transparentToggle")
            }
        }
    }

    private var pathSampling: some View {
        VStack(alignment: .leading, spacing: 6) {
            RealisticPresetPicker(editor: editorState)
            StudioSlider(title: "Passes", value: Double(min(max(editorState.pathTracerSettings.samplesPerPixel, 8), 256)), range: 8...256,
                         labelWidth: 72, format: { "\(Int($0))" }) { value in
                editorState.pathTracerSettings.samplesPerPixel = max(8, min(256, Int((value / 8).rounded()) * 8))
            }
            .help("More passes give a cleaner picture and take longer")
            .accessibilityIdentifier("macpoly.render.pathTracer.sppSlider")
            Toggle("Clean up grain", isOn: $editorState.pathTracerSettings.enableDenoiser)
                .help("Smooths the speckles that are left after the last pass")
                .accessibilityIdentifier("macpoly.render.pathTracer.denoiserToggle")
            Toggle("Scene glow", isOn: $editorState.pathTracerSettings.sceneGlow)
                .help("Shows the glow around bright areas as the live view does. Its strength and reach are in the scene's look.")
                .accessibilityIdentifier("macpoly.render.pathTracer.glowToggle")
            // Cleaning up grain removes these dots by itself, and better.
            if !editorState.pathTracerSettings.enableDenoiser {
                Toggle("Tame bright dots", isOn: Binding(
                    get: { editorState.pathTracerSettings.bounceLimit > 0 },
                    set: { editorState.pathTracerSettings.bounceLimit = $0 ? PathTracerSettings.usualBounceLimit : 0 }
                ))
                .help("Removes most stray bright dots from pictures that keep their grain. Clean up grain removes them by itself, so this shows only without it.")
                .accessibilityIdentifier("macpoly.render.pathTracer.tameDotsToggle")
            }
        }
        .accessibilityIdentifier("macpoly.render.pathTracerControls")
    }

    /// The camera that takes the picture. Its own focus replaces the shared fields.
    private var shot: SceneObject? {
        settings.activeCameraID.flatMap { editorState.snapshot.objects[$0] }
    }

    private var advancedControls: some View {
            VStack(alignment: .leading, spacing: 9) {
                Toggle("Simple preview while I set up", isOn: Binding(
                    get: { editorState.usesDraftRenderPreview },
                    set: { editorState.usesDraftRenderPreview = $0; editorState.reevaluateScene() }
                ))
                .help("Shows materials without the scene's lights. The finished render does not change.")
                .accessibilityIdentifier("macpoly.render.previewShading")
                if editorState.renderEngine == .pathTracer {
                    Stepper("Light bounces: \(editorState.pathTracerSettings.maxBounces)", value: Binding(
                        get: { min(max(editorState.pathTracerSettings.maxBounces, 1), 12) },
                        set: { editorState.pathTracerSettings.maxBounces = max(1, min(12, $0)) }
                    ), in: 1...12)
                    .monospacedDigit()
                    .accessibilityIdentifier("macpoly.render.pathTracer.bouncesStepper")

                    if let shot, case .camera(let camera) = shot.kind {
                        CameraFocusControls(editor: editorState, objectID: shot.id, camera: camera)
                    } else {
                        row("Blur (f-stop)") {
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
                        StudioHint("Small f-stops blur what is not in focus. Zero keeps everything sharp.")
                    }
                    Button("Separate Layers for Compositing…") { showingShaderPasses = true }
                        .accessibilityIdentifier("macpoly.render.shaderPasses")
                    Toggle("Also save color, normal and depth layers", isOn: $editorState.pathTracerSettings.enableAOVExport)
                        .help("Puts the plain colors, surface directions, distances and the full-range picture in a folder next to the image, for a compositing app.")
                        .accessibilityIdentifier("macpoly.render.pathTracer.aovExportToggle")
                }
                Picker("If the file exists", selection: $collisionPolicy) {
                    Text("Keep It").tag(RenderCollisionPolicy.refuseExisting)
                    Text("Continue Where It Stopped").tag(RenderCollisionPolicy.resume)
                    Text("Replace It").tag(RenderCollisionPolicy.overwrite)
                }
                .accessibilityIdentifier("macpoly.render.collisionPolicy")
                .help("Continuing works for a folder of PNG images. Movies and single images are kept unless you choose to replace them.")
                FilmSettingsView(editor: editorState)
            }
            .textFieldStyle(.roundedBorder)
    }

    private var finishingControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            if editorState.renderEngine == .pathTracer {
                Button("Mix Lights…") { showingLightMix = true }
                    .help("Change the strength and color of lights in a finished picture")
                    .accessibilityIdentifier("macpoly.render.mixLights")
                Button("Light Layers…") { showingLightLayers = true }
                    .help("See and save the reflections, glow, shadows and other light of a picture one by one")
                    .accessibilityIdentifier("macpoly.render.lightLayers")
            }
            Button("Track or Steady a Video…") { showTracking = true }
            DrawingStudioButton(editor: editorState)
            Button("Edit Video and Audio…") { showTimeline = true }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var activity: some View {
        if !jobManager.movieExports.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                StudioCaption("Movies")
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(jobManager.movieExports) { exportJob in
                        movieExportRow(exportJob)
                        Divider()
                    }
                    if jobManager.movieExports.contains(where: \.isTerminal) {
                        Button("Clear Finished") { jobManager.clearFinishedMovieExports() }
                            .accessibilityIdentifier("macpoly.render.clearMovies")
                    }
                }
            }
            .padding(12)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("macpoly.render.movieExportList")
        }

        if !jobManager.jobs.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                StudioCaption("Renders")
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(jobManager.jobs, id: \.id) { job in
                        renderJobRow(job)
                        Divider()
                    }
                    if jobManager.jobs.contains(where: { $0.state.isTerminal }) {
                        Button("Clear Finished") { jobManager.clearFinishedJobs() }
                    }
                }
            }
            .padding(12)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("macpoly.render.jobList")
        }
    }

    private var renderFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let issue = renderBlocker {
                Label(issue, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            } else if editorState.hasActivePreview {
                Label("The change you are making now is not included yet.", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let feedback = submissionFeedback ?? noticeText {
                HStack(alignment: .firstTextBaseline) {
                    Text(feedback)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .help(feedback)
                    Spacer(minLength: 0)
                    Button { submissionFeedback = nil; notice = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Dismiss render message")
                }
            }
            Text(summary).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary)
            Button(action: submission.action) {
                Label(submission.title, systemImage: isMovie ? "film" : "photo").frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .buttonStyle(.studioPrimary)
            .disabled(renderBlocker != nil || measuring != nil)
            .accessibilityLabel(submission.label)
            .accessibilityIdentifier(submission.identifier)
        }
        .padding(12)
    }

    private var submission: (title: String, label: String, identifier: String, action: () -> Void) {
        if !isMovie { return ("Render Image…", "Render Current Frame", "macpoly.render.submitFrame", settings.isLarge ? submitLargePicture : submitSingleFrame) }
        if outputFormat == .pngSequence {
            return ("Render Images…", "Render PNG Sequence", "macpoly.render.submitSequence", submitSequence)
        }
        return ("Render Movie…", "Render and Export Movie", "macpoly.render.submitMovie", submitMovieExport)
    }

    private var summary: String {
        let size = "\(settings.width) × \(settings.height)"
        guard isMovie else { return "Frame \(editorState.currentFrame), \(size), PNG" }
        let count = abs(Double(rangeEnd) - Double(rangeStart)) + 1
        let fps = settings.activeClipID.flatMap { editorState.snapshot.clips[$0]?.preciseFPS } ?? 24
        return "\(count.formatted()) \(count == 1 ? "frame" : "frames"), \(String(format: "%.1f", count / max(fps, 0.001))) seconds, \(size)"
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
            GraphicsResetLine(notice: jobManager.resetNotices[job.id], size: 10.5)

            HStack {
                Text(job.pictureProgress > 0 && !job.state.isTerminal
                    ? "\(Int(job.fractionCompleted * 100)) percent · \(String(format: "%.0fs", job.elapsedSeconds))"
                    : "\(job.completedFrames)/\(job.totalFrames) frames · \(String(format: "%.1fs", job.elapsedSeconds))")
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
                Button("Show in Finder") {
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
                GraphicsResetLine(notice: exportJob.renderJobID.flatMap { jobManager.resetNotices[$0] }, size: 10.5)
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
                    Button("Show in Finder") {
                        jobManager.revealInFinder(url: exportJob.outputURL)
                    }
                    .controlSize(.mini)
                    .buttonStyle(.studioPrimary)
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

        let snapshot = editorState.inViewLight(editorState.committedSnapshot)
        let overwrite = collisionPolicy == .overwrite
        let clipID = snapshot.renderSettings.activeClipID
        let fps = clipID.flatMap { snapshot.clips[$0]?.fps } ?? 24
        let start = min(rangeStart, rangeEnd)
        let end = max(rangeStart, rangeEnd)

        let engine = editorState.renderEngine
        let ptSettings = editorState.pathTracerSettings

        Task {
            do {
                let id = try await jobManager.submitMovieExport(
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
                announce("Rendering frames \(start)…\(end) for \(url.lastPathComponent) (\(chosenFormat.displayName), \(engine == .pathTracer ? "Realistic" : "Quick")).",
                         file: url, job: .movie(id))
            } catch {
                submissionFeedback = error.localizedDescription
            }
        }
    }

    private func moviePhaseLabel(_ phase: MovieExportJobState.Phase) -> String {
        switch phase {
        case .renderingFrames(let done, let total): return "Rendering \(done)/\(total)"
        case .encodingMovie: return "Encoding…"
        case .completed: return "Done"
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

    /// Says how long a large picture takes before it starts.
    private func submitLargePicture() {
        let request = RenderJobRequest(
            snapshot: editorState.committedSnapshot,
            target: .singleFrame(frame: editorState.currentFrame, outputURL: FileManager.default.temporaryDirectory.appendingPathComponent("Estimate.png")))
        let tracing = editorState.pathTracerSettings, size = "\(settings.width) × \(settings.height)"
        submissionFeedback = "Working out how long this picture takes…"
        measuring = Task {
            defer { measuring = nil }
            do {
                let estimate = try await Task.detached(priority: .userInitiated) { try RenderJobRunner.estimate(request, tracing: tracing) }.value
                submissionFeedback = nil
                let alert = NSAlert()
                alert.messageText = "Render a picture of \(size) pixels?"
                alert.informativeText = estimate.summary + (RenderNotice.leftOut(request.settings, tracing).map { " " + $0 } ?? "") + " You can keep working meanwhile, but keep MacPoly open: quitting it loses the unfinished picture."
                alert.addButton(withTitle: "Render…")
                alert.addButton(withTitle: "Cancel")
                if alert.runModal() == .alertFirstButtonReturn { submitSingleFrame() }
            } catch {
                submissionFeedback = error.localizedDescription
            }
        }
    }

    private func submitSingleFrame() {
        let panel = NSSavePanel()
        panel.title = "Render Current Frame as PNG"
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(editorState.committedSnapshot.name)-\(String(format: "%04d", editorState.currentFrame)).png"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let frame = editorState.currentFrame
        var request = RenderJobRequest(
            snapshot: editorState.inViewLight(editorState.committedSnapshot),
            target: .singleFrame(frame: frame, outputURL: url),
            collisionPolicy: collisionPolicy == .resume ? .refuseExisting : collisionPolicy
        )
        request.region = FilmRegion(part: editorState.renderRegion, width: settings.width, height: settings.height)
        let engine = editorState.renderEngine
        let ptSettings = editorState.pathTracerSettings
        let aovDir: URL? = (engine == .pathTracer && ptSettings.enableAOVExport)
            ? url.deletingLastPathComponent().appendingPathComponent(
                "\(url.deletingPathExtension().lastPathComponent)-Layers",
                isDirectory: true
            )
            : nil

        Task {
            do {
                let id = try await jobManager.submit(
                    request,
                    engine: engine,
                    pathTracerSettings: ptSettings,
                    aovDirectory: aovDir
                )
                if let aovDir {
                    announce("Rendering frame \(frame) to \(url.lastPathComponent). Its layers go into the folder “\(aovDir.lastPathComponent)”.", file: url, job: .render(id))
                } else {
                    announce("Rendering frame \(frame) to \(url.lastPathComponent) (\(engine == .pathTracer ? "Realistic" : "Quick")).", file: url, job: .render(id),
                             note: engine == .pathTracer ? RenderNotice.leftOut(request.settings, ptSettings) : nil)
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

        let first = min(rangeStart, rangeEnd), last = max(rangeStart, rangeEnd)
        let request = RenderJobRequest(
            snapshot: editorState.inViewLight(editorState.committedSnapshot),
            target: .sequence(
                startFrame: first,
                endFrame: last,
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
                let id = try await jobManager.submit(
                    request,
                    engine: engine,
                    pathTracerSettings: ptSettings,
                    aovDirectory: nil
                )
                announce("Rendering frames \(first)…\(last) to \(dirURL.lastPathComponent) (\(engine == .pathTracer ? "Realistic" : "Quick")).", file: dirURL, job: .render(id))
            } catch {
                submissionFeedback = error.localizedDescription
            }
        }
    }

    private func stateLabel(_ state: RenderJobState) -> String {
        switch state {
        case .queued: return "Queued"
        case .preflighting: return "Checking"
        case .running: return "Rendering"
        case .cancelling: return "Cancelling…"
        case .completed: return "Done"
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
