import AppKit
import simd
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyEvaluation
import PolyMetal

/// V8.3 / V8.5 Signature Apple Pro Studio 3-Mode Interactive Previewer:
/// 1. Split Wipe: Real-Time Metal Raster (4x MSAA) vs Hardware Path Tracer 2.0 with draggable Liquid Glass wipe handle.
/// 2. 4-Up Cinema Lookboard: Live 2x2 A/B/C/D Cinema Film Look comparison with 1-click Apply Look to live document.
/// 3. 4-Angle Studio Sheet: Live 2x2 automatic multi-angle turntable contact sheet with 1-click camera jump & PNG export.
public struct RenderCompareSheetView: View {
    public enum PreviewMode: String, CaseIterable, Identifiable {
        case splitWipe = "Split Wipe"
        case lookboard = "4-Up Lookboard"
        case studioSheet = "4-Angle Sheet"
        public var id: String { rawValue }
    }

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
        let azimuthDeltaDeg: Double
        let elevationDeg: Double
        let image: NSImage
        let rgbaBytes: [UInt8]
        let renderMs: Double
        let camPosition: SIMD3<Double>
        let camTarget: SIMD3<Double>
    }

    @Bindable var editorState: DocumentEditorState
    @Environment(\.dismiss) private var dismiss

    @State private var mode: PreviewMode = .splitWipe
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

    public init(editorState: DocumentEditorState) {
        self.editorState = editorState
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header Bar
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: modeIcon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("MacPoly Studio Previewer")
                            .font(.headline)
                        Text(modeSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                Picker("Mode", selection: $mode) {
                    ForEach(PreviewMode.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 320)
                .onChange(of: mode) { _, _ in
                    triggerRenderForActiveMode(force: false)
                }

                Picker("Samples", selection: $samplesPerPixel) {
                    Text("24 spp").tag(24)
                    Text("32 spp").tag(32)
                    Text("64 spp").tag(64)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 174)
                .onChange(of: samplesPerPixel) { _, _ in
                    triggerRenderForActiveMode(force: true)
                }

                Button {
                    triggerRenderForActiveMode(force: true)
                } label: {
                    Label("Re-Render", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(isRendering)

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Close Studio Previewer")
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
                Text(footerHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let status = statusBanner {
                    Text(status)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                }

                Spacer()

                if mode == .splitWipe {
                    Button("Center Split") { splitRatio = 0.50 }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                    Button {
                        guard let png = pathTracedPNG else { return }
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setData(png, forType: .png)
                        statusBanner = "Copied Path-Traced PNG to clipboard!"
                    } label: {
                        Label("Copy Path-Traced", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(pathTracedPNG == nil)

                    Button {
                        savePNGData(pathTracedPNG, defaultName: "\(editorState.snapshot.name)_PathTraced_\(samplesPerPixel)spp.png")
                    } label: {
                        Label("Save Path-Traced PNG…", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.studioPrimary)
                    .controlSize(.small)
                    .disabled(pathTracedPNG == nil)
                } else if mode == .lookboard {
                    Button {
                        saveStitched2x2(bytesList: lookboardTiles.map(\.rgbaBytes), defaultName: "\(editorState.snapshot.name)_Lookboard_2x2.png")
                    } label: {
                        Label("Save 2×2 Lookboard PNG…", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.studioPrimary)
                    .controlSize(.small)
                    .disabled(lookboardTiles.count < 4)
                } else {
                    Button {
                        saveStitched2x2(bytesList: angleTiles.map(\.rgbaBytes), defaultName: "\(editorState.snapshot.name)_4AngleSheet.png")
                    } label: {
                        Label("Save 4-Angle Sheet PNG…", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.studioPrimary)
                    .controlSize(.small)
                    .disabled(angleTiles.count < 4)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .background(.bar)
        }
        .frame(width: 1040, height: 680)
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
                                Circle().fill(Color.cyan).frame(width: 7, height: 7)
                                Text("Metal Raster · 4× MSAA")
                                    .font(.caption.weight(.semibold))
                                if let rms = rasterMs {
                                    Text(String(format: "%.1f ms", rms))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .studioGlassCapsule()

                            Spacer()

                            HStack(spacing: 6) {
                                Circle().fill(Color.orange).frame(width: 7, height: 7)
                                Text("Path Tracer 2.0 · \(samplesPerPixel) spp")
                                    .font(.caption.weight(.semibold))
                                if let pms = pathTracedMs {
                                    Text(String(format: "%.0f ms", pms))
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
            }
        }
    }

    @ViewBuilder
    private var lookboardSurface: some View {
        let currentLook = editorState.snapshot.environment.postProcess.colorLook
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(lookboardTiles) { tile in
                let isCurrent = (currentLook == tile.look && editorState.snapshot.environment.postProcess.toneMapper == .agx)
                ZStack(alignment: .bottomLeading) {
                    Image(nsImage: tile.image)
                        .resizable()
                        .aspectRatio(16.0 / 9.0, contentMode: .fill)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(isCurrent ? Color.accentColor : Color.white.opacity(0.16), lineWidth: isCurrent ? 2.5 : 1)
                        )

                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(tile.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                            Text("\(tile.subtitle) · \(Int(tile.renderMs.rounded())) ms")
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.75))
                        }
                        Spacer()
                        Button(isCurrent ? "Active" : "Apply Look") {
                            var env = editorState.snapshot.environment
                            env.postProcess.toneMapper = .agx
                            env.postProcess.colorLook = tile.look
                            _ = editorState.commit(.updateEnvironment(env))
                            statusBanner = "Applied AgX + \(tile.title) to live scene!"
                        }
                        .buttonStyle(.studioPrimary)
                        .tint(isCurrent ? .green : .accentColor)
                        .controlSize(.mini)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(8)
                }
            }
        }
        .padding(14)
    }

    @ViewBuilder
    private var studioSheetSurface: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(angleTiles) { tile in
                ZStack(alignment: .bottomLeading) {
                    Image(nsImage: tile.image)
                        .resizable()
                        .aspectRatio(16.0 / 9.0, contentMode: .fill)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                        )

                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(tile.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                            Text("\(Int(tile.renderMs.rounded())) ms")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.white.opacity(0.75))
                        }
                        Spacer()
                        Button("Jump Camera") {
                            jumpViewportCamera(to: tile.camPosition, target: tile.camTarget, label: tile.title)
                        }
                        .buttonStyle(.studioPrimary)
                        .controlSize(.mini)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(8)
                }
            }
        }
        .padding(14)
    }

    // MARK: - Metadata Helpers

    private var modeIcon: String {
        switch mode {
        case .splitWipe: return "rectangle.split.2x1.fill"
        case .lookboard: return "paintpalette.fill"
        case .studioSheet: return "square.grid.2x2.fill"
        }
    }

    private var modeSubtitle: String {
        switch mode {
        case .splitWipe: return "Sweep between Real-Time Metal Raster & Hardware Path Tracer 2.0"
        case .lookboard: return "Compare 4 AgX Cinema Film Looks live — click any tile to apply"
        case .studioSheet: return "4 automatic orbit viewpoints — jump camera or export 2×2 contact sheet"
        }
    }

    private var renderingStatusText: String {
        switch mode {
        case .splitWipe: return "Rendering Metal Raster + \(samplesPerPixel) spp Hardware Path Tracer…"
        case .lookboard: return "Rendering 4-Up AgX Cinema Lookboard (\(samplesPerPixel) spp)…"
        case .studioSheet: return "Rendering 4-Angle Studio Orbit Contact Sheet (\(samplesPerPixel) spp)…"
        }
    }

    private var footerHint: String {
        switch mode {
        case .splitWipe: return "Drag anywhere across the canvas to sweep • \(compareWidth)×\(compareHeight)"
        case .lookboard: return "Click 'Apply Look' on any quadrant to grade your live scene with full Undo"
        case .studioSheet: return "Click 'Jump Camera' on any quadrant to snap the 3D viewport to that angle"
        }
    }

    // MARK: - Rendering Pipelines

    private func triggerRenderForActiveMode(force: Bool) {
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
        guard let packet = editorState.currentPacket else {
            errorMessage = "Scene packet is not evaluated yet."
            return
        }
        isRendering = true
        errorMessage = nil
        statusBanner = nil
        let w = compareWidth, h = compareHeight, spp = samplesPerPixel
        let envRender = editorState.snapshot.renderSettings

        Task {
            do {
                let result = try await resetNotice.rendering {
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

    private func runLookboard() {
        let baseSnapshot = editorState.committedSnapshot
        let w = tileWidth, h = tileHeight, spp = samplesPerPixel
        isRendering = true
        errorMessage = nil
        statusBanner = nil

        let specs: [(String, String, ColorGradeLook)] = [
            ("Kodak 2383", "Warm Cinema Print", .kodak2383),
            ("Fuji Velvia 50", "Vivid Botanical Slide", .fujiVelvia),
            ("Golden Hour", "Amber Sunlit Glow", .goldenHour),
            ("Moonlight Teal", "Moody Twilight", .moonlightTeal)
        ]

        Task {
            do {
                let rawTiles = try await resetNotice.rendering {
                    let tracer = try MetalPathTracer()
                    let eval = SceneEvaluator()
                    let settings = PathTracerSettings(samplesPerPixel: spp, maxBounces: 6, enableDenoiser: true)
                    var outList: [(String, String, ColorGradeLook, Data, [UInt8], Double)] = []
                    for (title, sub, look) in specs {
                        var snap = baseSnapshot
                        snap.environment.postProcess.toneMapper = .agx
                        snap.environment.postProcess.colorLook = look
                        let pkt = eval.evaluate(snapshot: snap)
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
        editorState.editorCamera.target = target
        editorState.editorCamera.distance = dist
        editorState.editorCamera.yaw = yaw
        editorState.editorCamera.pitch = pitch
        editorState.reevaluateScene()
        statusBanner = "Snapped viewport camera to \(label)!"
    }

    private func runStudioSheet() {
        let snapshot = editorState.committedSnapshot
        let target = editorState.editorCamera.target
        let dist = max(1.5, editorState.editorCamera.distance)
        let baseYaw = editorState.editorCamera.yaw
        let basePitch = editorState.editorCamera.pitch
        let w = tileWidth, h = tileHeight, spp = samplesPerPixel
        let aspect = Double(w) / Double(h)
        isRendering = true
        errorMessage = nil
        statusBanner = nil

        let angleSpecs: [(String, Double, Double)] = [
            ("Hero Angle", 0.0, max(0.08, basePitch)),
            ("Left 3/4 Orbit", -42.0 * .pi / 180.0, 0.24),
            ("Right 3/4 Orbit", 42.0 * .pi / 180.0, 0.24),
            ("High Bird's-Eye", 18.0 * .pi / 180.0, 0.72)
        ]

        Task {
            do {
                let rawTiles = try await resetNotice.rendering {
                    let evaluator = SceneEvaluator()
                    let tracer = try MetalPathTracer()
                    let settings = PathTracerSettings(samplesPerPixel: spp, maxBounces: 6, enableDenoiser: true)
                    var outList: [(String, Double, Double, Data, [UInt8], Double, SIMD3<Double>, SIMD3<Double>)] = []
                    for (title, yawDelta, pitch) in angleSpecs {
                        let yaw = baseYaw + yawDelta
                        let cosP = cos(pitch)
                        let camPos = target + SIMD3<Double>(sin(yaw) * cosP * dist, sin(pitch) * dist, cos(yaw) * cosP * dist)
                        let camOverride = CameraOverride.lookAt(eye: camPos, target: target, aspectRatio: aspect)
                        let pkt = evaluator.evaluate(snapshot: snapshot, frame: 0, quality: .full, cameraOverride: camOverride, aspectRatio: aspect)
                        let out = try tracer.renderFrame(packet: pkt, width: w, height: h, settings: settings)
                        outList.append((title, yawDelta * 180.0 / .pi, pitch * 180.0 / .pi, out.pngData, out.rgba8SRGBBytes, out.renderTimeMilliseconds, camPos, target))
                    }
                    return outList
                }

                await MainActor.run {
                    angleTiles = rawTiles.compactMap { item in
                        guard let img = NSImage(data: item.3) else { return nil }
                        return AngleTile(id: item.0, title: item.0, azimuthDeltaDeg: item.1, elevationDeg: item.2, image: img, rgbaBytes: item.4, renderMs: item.5, camPosition: item.6, camTarget: item.7)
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

    // MARK: - Export Helpers

    private func savePNGData(_ data: Data?, defaultName: String) {
        guard let data else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = defaultName
        if panel.runModal() == .OK, let url = panel.url {
            try? data.write(to: url, options: .atomic)
            statusBanner = "Saved \(url.lastPathComponent)"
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
