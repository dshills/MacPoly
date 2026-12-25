import AppKit
import simd
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyEvaluation
import PolyMetal

/// Compares three things: the quick picture (rasterized) with the realistic one (path traced), four film looks, and four views of the scene.
public struct RenderCompareSheetView: View {
    public enum PreviewMode: String, CaseIterable, Identifiable {
        case splitWipe = "Quick | Realistic"
        case lookboard = "Four Looks"
        case studioSheet = "Four Angles"
        public var id: String { rawValue }
    }

    /// The words for the number of samples.
    static let qualities = [(name: "Draft", samples: 24), (name: "Good", samples: 32), (name: "High", samples: 64)]
#if DEBUG
    /// Interface pictures fill the window with quick pictures, so that nothing is traced.
    static var isStaged = false
#endif

    private struct LookboardTile: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let look: ColorGradeLook
        let image: NSImage
        let rgbaBytes: [UInt8]
        let renderMs: Double
    }

    private struct AngleTile: Identifiable {
        let id: String
        let title: String
        let image: NSImage
        let rgbaBytes: [UInt8]
        let renderMs: Double
        /// None for the view on screen, where nobody has to go.
        let camPosition: SIMD3<Double>?
        let camTarget: SIMD3<Double>
    }

    @Bindable var editorState: DocumentEditorState
    @Environment(\.dismiss) private var dismiss

    @State private var mode: PreviewMode
    @State private var splitRatio: CGFloat = 0.50
    @State private var samplesPerPixel: Int = 32
    @State private var isRendering: Bool = false

    // Split Wipe state
    @State private var rasterImage: NSImage? = nil
    @State private var pathTracedImage: NSImage? = nil
    @State private var pathTracedPNG: Data? = nil
    @State private var rasterMs: Double? = nil
    @State private var pathTracedMs: Double? = nil

    // 4-Up Lookboard state
    @State private var lookboardTiles: [LookboardTile] = []

    // 4-Angle Studio Sheet state
    @State private var angleTiles: [AngleTile] = []

    @State private var errorMessage: String? = nil
    @State private var resetNotice = GraphicsResetNotice()
    @State private var statusBanner: String? = nil

    private let compareWidth: Int = 1080
    private let compareHeight: Int = 608
    private let tileWidth: Int = 520
    private let tileHeight: Int = 292

    public init(editorState: DocumentEditorState, mode: PreviewMode = .splitWipe) {
        self.editorState = editorState
        _mode = State(initialValue: mode)
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header Bar
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Compare").font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    Text(modeSubtitle).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Picker("Mode", selection: $mode) {
                    ForEach(PreviewMode.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("macpoly.compare.mode")
                .onChange(of: mode) { _, _ in
                    triggerRenderForActiveMode(force: false)
                }

                Picker("Quality", selection: $samplesPerPixel) {
                    ForEach(Self.qualities, id: \.samples) { Text($0.name).tag($0.samples) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help("A higher quality takes longer and shows less grain. Compare uses fewer samples than Take a Picture, so that all its pictures appear quickly.")
                .accessibilityIdentifier("macpoly.compare.quality")
                .onChange(of: samplesPerPixel) { _, _ in
                    triggerRenderForActiveMode(force: true)
                }

                Button {
                    triggerRenderForActiveMode(force: true)
                } label: {
                    Label("Render Again", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                }
                .help("Render Again")
                .disabled(isRendering)

                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.bar)

            Divider()

            // Main Canvas Surface
            ZStack {
                Color.black.opacity(0.92)

                switch mode {
                case .splitWipe:
                    splitWipeSurface
                case .lookboard:
                    lookboardSurface
                case .studioSheet:
                    studioSheetSurface
                }

                if let err = errorMessage, !isRendering {
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.largeTitle)
                            .foregroundStyle(.orange)
                        Text(err)
                            .font(.callout)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.center)
                            .textSelection(.enabled)
                            .frame(maxWidth: 460)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(20)
                    .studioGlassPanel(cornerRadius: 14)
                }

                if isRendering {
                    VStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.large)
                        Text(renderingStatusText)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.white)
                        GraphicsResetLine(notice: resetNotice).foregroundStyle(.white)
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 16)
                    .studioGlassPanel(cornerRadius: 16)
                }
            }
            .frame(minHeight: 480)
            .environment(\.colorScheme, .dark) // The canvas is black in every look.

            Divider()

            // Footer Bar
            HStack(spacing: 10) {
                Text(statusBanner ?? footerHint)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)

                Spacer()

                ViewLightToggle(editor: editorState)
                    .onChange(of: editorState.viewLightInUse) { _, _ in triggerRenderForActiveMode(force: true) }
                    .disabled(isRendering)

                if mode == .splitWipe {
                    Button("Center") { splitRatio = 0.50 }
                        .help("Put the divider in the middle")

                    Button {
                        guard let png = pathTracedPNG else { return }
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setData(png, forType: .png)
                        statusBanner = "Copied. Paste it anywhere."
                    } label: {
                        Text("Copy Picture")
                    }
                    .help("Copy the realistic picture")
                    .disabled(pathTracedPNG == nil)

                    Button {
                        savePNGData(pathTracedPNG, defaultName: "\(editorState.snapshot.name) Realistic.png")
                    } label: {
                        Text("Save Picture…")
                    }
                    .help("Save the realistic picture")
                    .buttonStyle(.studioPrimary)
                    .disabled(pathTracedPNG == nil)
                } else if mode == .lookboard {
                    Button {
                        saveStitched2x2(bytesList: lookboardTiles.map(\.rgbaBytes), defaultName: "\(editorState.snapshot.name) Four Looks.png")
                    } label: {
                        Text("Save All Four…")
                    }
                    .help("Save the four looks as one picture")
                    .buttonStyle(.studioPrimary)
                    .disabled(lookboardTiles.count < 4)
                } else {
                    Button {
                        saveStitched2x2(bytesList: angleTiles.map(\.rgbaBytes), defaultName: "\(editorState.snapshot.name) Four Angles.png")
                    } label: {
                        Text("Save All Four…")
                    }
                    .help("Save the four angles as one picture")
                    .buttonStyle(.studioPrimary)
                    .disabled(angleTiles.count < 4)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .background(.bar)
        }
        .frame(width: 960, height: 660)
        .onAppear {
            triggerRenderForActiveMode(force: false)
        }
    }

    // MARK: - Mode Surfaces

    @ViewBuilder
    private var splitWipeSurface: some View {
        if let ptImg = pathTracedImage, let rastImg = rasterImage {
            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let h = max(1, geo.size.height)
                let dividerX = w * splitRatio

                ZStack {
                    Image(nsImage: ptImg)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: w, height: h)

                    Image(nsImage: rastImg)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: w, height: h)
                        .mask(
                            HStack(spacing: 0) {
                                Rectangle().frame(width: max(0, dividerX))
                                Spacer(minLength: 0)
                            }
                        )

                    ZStack {
                        Rectangle()
                            .fill(Color.white.opacity(0.92))
                            .frame(width: 2, height: h)
                            .shadow(color: .black.opacity(0.6), radius: 3)

                        Circle()
                            .fill(.ultraThinMaterial)
                            .frame(width: 34, height: 34)
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.65), lineWidth: 1))
                            .overlay(
                                Image(systemName: "chevron.left.and.right")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.white)
                            )
                            .shadow(color: .black.opacity(0.45), radius: 8, y: 2)
                    }
                    .position(x: dividerX, y: h * 0.5)

                    VStack {
                        HStack {
                            HStack(spacing: 6) {
                                Text("Quick")
                                    .font(.caption.weight(.semibold))
                                if let rms = rasterMs {
                                    Text(Self.time(rms))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .studioGlassCapsule()

                            Spacer()

                            HStack(spacing: 6) {
                                Text("Realistic")
                                    .font(.caption.weight(.semibold))
                                if let pms = pathTracedMs {
                                    Text(Self.time(pms))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .studioGlassCapsule()
                        }
                        .padding(14)
                        Spacer()
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            splitRatio = min(max(value.location.x / w, 0.04), 0.96)
                        }
                )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Quick picture on the left, realistic picture on the right")
                .accessibilityValue("\(Int((splitRatio * 100).rounded())) percent quick")
                .accessibilityAdjustableAction { direction in
                    splitRatio = min(max(splitRatio + (direction == .increment ? 0.1 : -0.1), 0.04), 0.96)
                }
            }
        }
    }

    private var lookboardSurface: some View {
        let post = editorState.snapshot.environment.postProcess
        return pictureGrid(lookboardTiles) { tile in
            let isCurrent = post.colorLook == tile.look && post.toneMapper == .agx
            pictureTile(tile.image, isCurrent: isCurrent) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(tile.title).font(.caption.weight(.semibold))
                    Text(tile.subtitle).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Button(isCurrent ? "In Use" : "Use Look") {
                    var env = editorState.snapshot.environment
                    env.postProcess.toneMapper = .agx
                    env.postProcess.colorLook = tile.look
                    _ = editorState.commit(.updateEnvironment(env))
                    statusBanner = "The scene now uses \(tile.title)."
                }
                .disabled(isCurrent)
            }
        }
    }

    private var studioSheetSurface: some View {
        pictureGrid(angleTiles) { tile in
            pictureTile(tile.image, isCurrent: false) {
                Text("From \(tile.title)").font(.caption.weight(.semibold))
                Spacer()
                if let eye = tile.camPosition {
                    Button("Go Here") { jumpViewportCamera(to: eye, target: tile.camTarget, label: tile.title) }
                }
            }
        }
    }

    private func pictureGrid<Tile: Identifiable>(_ tiles: [Tile], @ViewBuilder _ content: @escaping (Tile) -> some View) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(Self.tileSize.width), spacing: 16), count: 2), spacing: 10) {
            ForEach(tiles) { content($0) }
        }
        .padding(.vertical, 12)
    }

    /// The words stand below the picture, so that they cover nothing of it.
    private func pictureTile(_ image: NSImage, isCurrent: Bool, @ViewBuilder caption: () -> some View) -> some View {
        VStack(spacing: 6) {
            Image(nsImage: image)
                .resizable()
                .frame(width: Self.tileSize.width, height: Self.tileSize.height)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(isCurrent ? Color.accentColor : Color.white.opacity(0.16), lineWidth: isCurrent ? 2.5 : 1)
                )
            HStack { caption() }
                .foregroundStyle(.white)
                .buttonStyle(.studioPrimary)
                .controlSize(.small)
                .padding(.horizontal, 4)
                .frame(height: 30)
        }
    }

    private static let tileSize = CGSize(width: 384, height: 216)

    private var renderingStatusText: String {
        switch mode {
        case .splitWipe: return "Rendering both pictures…"
        case .lookboard: return "Rendering four looks…"
        case .studioSheet: return "Rendering four angles…"
        }
    }

    private var footerHint: String {
        switch mode {
        case .splitWipe: return "Drag across the picture to compare."
        case .lookboard: return "Use Look changes the whole scene. You can undo it."
        case .studioSheet: return "Go Here turns your view to that side."
        }
    }

    // MARK: - Rendering Pipelines

    private func triggerRenderForActiveMode(force: Bool) {
#if DEBUG
        if Self.isStaged { return stagePictures() }
#endif
        switch mode {
        case .splitWipe:
            if force || rasterImage == nil { runSplitWipe() }
        case .lookboard:
            if force || lookboardTiles.isEmpty { runLookboard() }
        case .studioSheet:
            if force || angleTiles.isEmpty { runStudioSheet() }
        }
    }

    private func runSplitWipe() {
        guard editorState.currentPacket != nil else {
            errorMessage = "The scene is still loading. Try again in a moment."
            return
        }
        let view = CompareView(editor: editorState)
        isRendering = true
        errorMessage = nil
        statusBanner = nil
        let w = compareWidth, h = compareHeight, spp = samplesPerPixel
        let envRender = editorState.snapshot.renderSettings

        Task {
            do {
                let result = try await resetNotice.rendering {
                    let packet = view.packet(SceneEvaluator(), aspect: Double(w) / Double(h))
                    var rastSettings = envRender
                    rastSettings.width = w
                    rastSettings.height = h
                    rastSettings.samplesPerPixel = 4
                    let offscreen = try OffscreenRenderer()
                    let rastOut = try offscreen.renderFrame(packet: packet, settings: rastSettings, shadingMode: .sceneLit)
                    let tracer = try MetalPathTracer()
                    let ptOut = try tracer.renderFrame(
                        packet: packet,
                        width: w,
                        height: h,
                        settings: PathTracerSettings(samplesPerPixel: spp, maxBounces: 8, enableDenoiser: true)
                    )
                    return (rastOut, ptOut)
                }
                await MainActor.run {
                    rasterImage = NSImage(data: result.0.pngData)
                    pathTracedImage = NSImage(data: result.1.pngData)
                    pathTracedPNG = result.1.pngData
                    rasterMs = result.0.renderTimeMilliseconds
                    pathTracedMs = result.1.renderTimeMilliseconds
                    isRendering = false
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isRendering = false
                }
            }
        }
    }

    private static func time(_ milliseconds: Double) -> String {
        milliseconds < 1000 ? String(format: "%.2f s", milliseconds / 1000) : String(format: "%.1f s", milliseconds / 1000)
    }

    private var modeSubtitle: String {
        switch mode {
        case .splitWipe: "The quick picture beside the one with real light and shadow."
        case .lookboard: "The same view in four film looks."
        case .studioSheet: "The scene from four sides."
        }
    }

    private nonisolated static let looks: [(String, String, ColorGradeLook)] = [
        ("Kodak 2383", "Warm film print", .kodak2383), ("Fuji Velvia 50", "Vivid colors", .fujiVelvia),
        ("Golden Hour", "Amber sunlight", .goldenHour), ("Moonlight Teal", "Cool night", .moonlightTeal)
    ]
    /// Beside the view on screen. `turn` goes around the scene from there.
    private nonisolated static let angles: [(title: String, turn: Double, pitch: Double)] = [
        ("the Left", -42 * .pi / 180, 0.24), ("the Right", 42 * .pi / 180, 0.24), ("Above", 18 * .pi / 180, 0.72)
    ]

    private func runLookboard() {
        let view = CompareView(editor: editorState)
        let w = tileWidth, h = tileHeight, spp = samplesPerPixel
        isRendering = true
        errorMessage = nil
        statusBanner = nil

        Task {
            do {
                let rawTiles = try await resetNotice.rendering {
                    let tracer = try MetalPathTracer()
                    let eval = SceneEvaluator()
                    let settings = PathTracerSettings(samplesPerPixel: spp, maxBounces: 6, enableDenoiser: true)
                    var outList: [(String, String, ColorGradeLook, Data, [UInt8], Double)] = []
                    for (title, sub, look) in Self.looks {
                        let pkt = view.packet(eval, aspect: Double(w) / Double(h)) { scene in
                            scene.environment.postProcess.toneMapper = .agx
                            scene.environment.postProcess.colorLook = look
                        }
                        let out = try tracer.renderFrame(packet: pkt, width: w, height: h, settings: settings)
                        outList.append((title, sub, look, out.pngData, out.rgba8SRGBBytes, out.renderTimeMilliseconds))
                    }
                    return outList
                }

                await MainActor.run {
                    lookboardTiles = rawTiles.compactMap { item in
                        guard let img = NSImage(data: item.3) else { return nil }
                        return LookboardTile(id: item.0, title: item.0, subtitle: item.1, look: item.2, image: img, rgbaBytes: item.4, renderMs: item.5)
                    }
                    isRendering = false
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isRendering = false
                }
            }
        }
    }

    private func jumpViewportCamera(to eye: SIMD3<Double>, target: SIMD3<Double>, label: String) {
        let diff = eye - target
        let dist = max(0.5, simd_length(diff))
        let yaw = atan2(diff.x, diff.z)
        let pitch = asin(max(-0.98, min(0.98, diff.y / dist)))
        editorState.editorCamera.activeSceneCameraID = nil
        editorState.editorCamera.target = target
        editorState.editorCamera.distance = dist
        editorState.editorCamera.yaw = yaw
        editorState.editorCamera.pitch = pitch
        editorState.reevaluateScene()
        statusBanner = "Your view now shows the scene from \(label)."
    }

    private func runStudioSheet() {
        let view = CompareView(editor: editorState)
        let w = tileWidth, h = tileHeight, spp = samplesPerPixel
        let aspect = Double(w) / Double(h)
        isRendering = true
        errorMessage = nil
        statusBanner = nil

        Task {
            do {
                let rawTiles = try await resetNotice.rendering {
                    let evaluator = SceneEvaluator()
                    let tracer = try MetalPathTracer()
                    let settings = PathTracerSettings(samplesPerPixel: spp, maxBounces: 6, enableDenoiser: true)
                    let here = try tracer.renderFrame(packet: view.packet(evaluator, aspect: aspect), width: w, height: h, settings: settings)
                    var outList: [(String, Data, [UInt8], Double, SIMD3<Double>?, SIMD3<Double>)] =
                        [("Here", here.pngData, here.rgba8SRGBBytes, here.renderTimeMilliseconds, nil, view.target)]
                    for (title, turn, pitch) in Self.angles {
                        let camPos = view.eye(turn: turn, pitch: pitch)
                        let pkt = view.packet(evaluator, from: camPos, aspect: aspect)
                        let out = try tracer.renderFrame(packet: pkt, width: w, height: h, settings: settings)
                        outList.append((title, out.pngData, out.rgba8SRGBBytes, out.renderTimeMilliseconds, camPos, view.target))
                    }
                    return outList
                }

                await MainActor.run {
                    angleTiles = rawTiles.compactMap { item in
                        guard let img = NSImage(data: item.1) else { return nil }
                        return AngleTile(id: item.0, title: item.0, image: img, rgbaBytes: item.2, renderMs: item.3, camPosition: item.4, camTarget: item.5)
                    }
                    isRendering = false
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isRendering = false
                }
            }
        }
    }

#if DEBUG
    private func stagePictures() {
        do {
            let renderer = try OffscreenRenderer(), evaluator = SceneEvaluator(), view = CompareView(editor: editorState)
            func quick(_ width: Int, _ height: Int, _ mode: ShadingMode = .sceneLit, look: ColorGradeLook? = nil, from eye: SIMD3<Double>? = nil) throws -> OffscreenRenderOutput {
                var settings = view.snapshot.renderSettings
                (settings.width, settings.height, settings.samplesPerPixel) = (width, height, 4)
                let aspect = Double(width) / Double(height)
                let packet = eye.map { view.packet(evaluator, from: $0, aspect: aspect) } ?? view.packet(evaluator, aspect: aspect) { scene in
                    if let look { (scene.environment.postProcess.toneMapper, scene.environment.postProcess.colorLook) = (.agx, look) }
                }
                return try renderer.renderFrame(packet: packet, settings: settings, shadingMode: mode)
            }
            let left = try quick(compareWidth, compareHeight, .solid), right = try quick(compareWidth, compareHeight)
            (rasterImage, pathTracedImage, pathTracedPNG) = (NSImage(data: left.pngData), NSImage(data: right.pngData), right.pngData)
            (rasterMs, pathTracedMs) = (12, 2400)
            lookboardTiles = try Self.looks.compactMap { title, subtitle, look in
                NSImage(data: try quick(tileWidth, tileHeight, look: look).pngData).map {
                    LookboardTile(id: title, title: title, subtitle: subtitle, look: look, image: $0, rgbaBytes: [], renderMs: 0)
                }
            }
            angleTiles = try ([("Here", nil)] + Self.angles.map { ($0.title, view.eye(turn: $0.turn, pitch: $0.pitch)) }).compactMap { (title: String, eye: SIMD3<Double>?) in
                NSImage(data: try quick(tileWidth, tileHeight, from: eye).pngData).map {
                    AngleTile(id: title, title: title, image: $0, rgbaBytes: [], renderMs: 0, camPosition: eye, camTarget: view.target)
                }
            }
        } catch { errorMessage = error.localizedDescription }
    }
#endif

    // MARK: - Export Helpers

    private func savePNGData(_ data: Data?, defaultName: String) {
        guard let data else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = defaultName
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try data.write(to: url, options: .atomic)
                statusBanner = "Saved \(url.lastPathComponent)."
            } catch { statusBanner = "Could not save the picture. \(error.localizedDescription)" }
        }
    }

    private func saveStitched2x2(bytesList: [[UInt8]], defaultName: String) {
        guard bytesList.count >= 4 else { return }
        let fullW = tileWidth * 2
        let fullH = tileHeight * 2
        var stitched = [UInt8](repeating: 255, count: fullW * fullH * 4)
        for idx in 0..<4 {
            let src = bytesList[idx]
            guard src.count == tileWidth * tileHeight * 4 else { continue }
            let ox = (idx % 2) * tileWidth
            let oy = (idx / 2) * tileHeight
            for row in 0..<tileHeight {
                let sOff = row * tileWidth * 4
                let dOff = ((oy + row) * fullW + ox) * 4
                for b in 0..<(tileWidth * 4) {
                    stitched[dOff + b] = src[sOff + b]
                }
            }
        }
        if let png = try? OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: stitched, width: fullW, height: fullH, transparentBackground: false) {
            savePNGData(png, defaultName: defaultName)
        }
    }
}
