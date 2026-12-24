import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyEvaluation
import PolyMetal

// MARK: - V9.5 Interactive Post-Render Node Compositor & Live AOV Render Pass Studio

public enum AOVViewerChannel: String, CaseIterable, Identifiable {
    case composite = "Composite"
    case beauty = "Beauty (Raw)"
    case albedo = "Albedo AOV"
    case normal = "Normal AOV"
    case depth = "Depth AOV"

    public var id: String { rawValue }
}

public struct CompositorStudioSheetView: View {
    @Bindable var editorState: DocumentEditorState
    @Environment(\.dismiss) private var dismiss

    @State private var selectedChannel: AOVViewerChannel = .composite
    @State private var pipeline: CompositorPipeline = .studioDefault
    @State private var renderSPP: Int = 32
    @State private var isRendering: Bool = false
    @State private var renderFailure: String?
    @State private var resetNotice = GraphicsResetNotice()
    @State private var statusMessage: String = "Click Render Passes to capture Beauty + Albedo + Normal + Depth AOVs."
    @State private var renderMs: Double = 0
    @State private var compositeMs: Double = 0

    @State private var beautyPNG: Data?
    @State private var albedoPNG: Data?
    @State private var normalPNG: Data?
    @State private var depthPNG: Data?
    @State private var compositedPNG: Data?

    @State private var beautyImage: NSImage?
    @State private var albedoImage: NSImage?
    @State private var normalImage: NSImage?
    @State private var depthImage: NSImage?
    @State private var compositedImage: NSImage?

    public init(editorState: DocumentEditorState) {
        self.editorState = editorState
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                Label("Compositor & AOV Pass Studio", systemImage: "square.stack.3d.up.fill")
                    .font(.headline)

                Picker("Pass", selection: $selectedChannel) {
                    ForEach(AOVViewerChannel.allCases) { ch in
                        Text(ch.rawValue).tag(ch)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 460)

                Spacer()

                Picker("SPP", selection: $renderSPP) {
                    Text("16 spp").tag(16)
                    Text("32 spp").tag(32)
                    Text("64 spp").tag(64)
                }
                .labelsHidden()
                .frame(width: 82)
                .controlSize(.small)

                Button {
                    Task { await renderAllPasses() }
                } label: {
                    Label(isRendering ? "Rendering…" : "Render Passes", systemImage: "rays")
                }
                .buttonStyle(.studioPrimary)
                .controlSize(.small)
                .disabled(isRendering || !editorState.isMetalAvailable)

                Button("Export PNG…") { exportActiveImage() }
                    .controlSize(.small)
                    .disabled(activePNGData == nil)

                Button("Done") { dismiss() }
                    .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.bar)

            Divider()

            HStack(spacing: 0) {
                // Main AOV / Composite Preview Canvas
                ZStack {
                    Color.black.opacity(0.92)
                    if let img = activeNSImage {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .padding(12)
                    } else if isRendering {
                        VStack(spacing: 10) {
                            ProgressView().controlSize(.large)
                            Text("Hardware Path Tracing Beauty + Albedo + Normal + Depth AOVs…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: "photo.stack")
                                .font(.system(size: 32, weight: .light))
                                .foregroundStyle(.secondary)
                            Text("No Passes Rendered Yet")
                                .font(.headline)
                            Text(statusMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .top) {
                    if resetNotice.isShown || renderFailure != nil {
                        Group {
                            // Beside a picture that is already there, or it would never be seen.
                            if let renderFailure {
                                Label(renderFailure, systemImage: "exclamationmark.triangle").font(.system(size: 11.5))
                                    .foregroundStyle(.primary)
                                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 460)
                            } else { GraphicsResetLine(notice: resetNotice) }
                        }
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .padding(12)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    HStack(spacing: 10) {
                        Text(selectedChannel.rawValue)
                            .font(.caption.weight(.semibold))
                        if renderMs > 0 {
                            Text(String(format: "PT: %.0f ms", renderMs))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        if compositeMs > 0 {
                            Text(String(format: "Comp: %.1f ms", compositeMs))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(12)
                }
                .environment(\.colorScheme, .dark) // The canvas is black in every look.

                Divider()

                // Right Panel: Interactive Compositor Node Stack
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Compositor Nodes")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Toggle("Active", isOn: $pipeline.enabled)
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .labelsHidden()
                            .onChange(of: pipeline.enabled) { _, _ in recomposite() }
                    }
                    .padding(10)

                    // 1-Click Presets
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach([("Studio", "default"), ("Teal & Orange", "tealorange"), ("Crisp Arch", "crisp"), ("Dreamy Bloom", "dreamy"), ("Noir", "noir")], id: \.1) { title, key in
                                Button(title) {
                                    pipeline = CompositorPipeline.preset(key)
                                    recomposite()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.bottom, 8)
                    }

                    Divider()

                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(pipeline.nodes.enumerated()), id: \.element.id) { idx, node in
                                compositorNodeCard(index: idx, node: node)
                            }

                            Menu {
                                Button("Color Balance (Lift / Gamma / Gain)") {
                                    pipeline.nodes.append(CompositorNode(kind: .colorBalance(lift: .zero, gamma: SIMD3(1, 1, 1), gain: SIMD3(1, 1, 1))))
                                    recomposite()
                                }
                                Button("Hue / Saturation / Value") {
                                    pipeline.nodes.append(CompositorNode(kind: .hueSaturation(hueDegrees: 0, saturation: 1.1, value: 1.0)))
                                    recomposite()
                                }
                                Button("Glare / Bloom") {
                                    pipeline.nodes.append(CompositorNode(kind: .glareBloom(threshold: 0.75, intensity: 0.30, radius: 6)))
                                    recomposite()
                                }
                                Button("Sharpen") {
                                    pipeline.nodes.append(CompositorNode(kind: .sharpen(intensity: 0.25)))
                                    recomposite()
                                }
                                Button("Lens Distortion") {
                                    pipeline.nodes.append(CompositorNode(kind: .lensDistortion(barrel: 0.02, dispersion: 0.008)))
                                    recomposite()
                                }
                                Button("Optical Vignette") {
                                    pipeline.nodes.append(CompositorNode(kind: .vignette(intensity: 0.22, softness: 0.55)))
                                    recomposite()
                                }
                                Button("Exposure / Contrast") {
                                    pipeline.nodes.append(CompositorNode(kind: .exposureContrast(exposureEV: 0.0, contrast: 1.1)))
                                    recomposite()
                                }
                            } label: {
                                Label("Add Compositor Node", systemImage: "plus.circle.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .controlSize(.small)
                            .padding(.top, 4)
                        }
                        .padding(10)
                    }
                }
                .frame(width: 300)
                .background(.regularMaterial)
            }
        }
        .frame(width: 1080, height: 680)
        .task {
            if beautyPNG == nil {
                await renderAllPasses()
            }
        }
    }

    private var activeNSImage: NSImage? {
        switch selectedChannel {
        case .composite: return compositedImage ?? beautyImage
        case .beauty: return beautyImage
        case .albedo: return albedoImage
        case .normal: return normalImage
        case .depth: return depthImage
        }
    }

    private var activePNGData: Data? {
        switch selectedChannel {
        case .composite: return compositedPNG ?? beautyPNG
        case .beauty: return beautyPNG
        case .albedo: return albedoPNG
        case .normal: return normalPNG
        case .depth: return depthPNG
        }
    }

    @ViewBuilder
    private func compositorNodeCard(index: Int, node: CompositorNode) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Toggle("", isOn: Binding(
                    get: { pipeline.nodes[index].enabled },
                    set: { on in pipeline.nodes[index].enabled = on; recomposite() }
                ))
                .toggleStyle(.checkbox)
                .labelsHidden()
                Text(node.name).font(.caption.weight(.semibold))
                Spacer()
                Button {
                    pipeline.nodes.remove(at: index)
                    recomposite()
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            switch node.kind {
            case .exposureContrast(let ev, let con):
                sliderRow("Exposure", value: ev, range: -2.0...2.0, fmt: "%+.2f EV") { v in
                    pipeline.nodes[index].kind = .exposureContrast(exposureEV: v, contrast: con); recomposite()
                }
                sliderRow("Contrast", value: con, range: 0.5...1.8, fmt: "%.2f×") { v in
                    pipeline.nodes[index].kind = .exposureContrast(exposureEV: ev, contrast: v); recomposite()
                }
            case .hueSaturation(let h, let s, let val):
                sliderRow("Hue", value: h, range: -180...180, fmt: "%.0f°") { v in
                    pipeline.nodes[index].kind = .hueSaturation(hueDegrees: v, saturation: s, value: val); recomposite()
                }
                sliderRow("Saturation", value: s, range: 0.0...2.0, fmt: "%.2f") { v in
                    pipeline.nodes[index].kind = .hueSaturation(hueDegrees: h, saturation: v, value: val); recomposite()
                }
                sliderRow("Value", value: val, range: 0.3...1.8, fmt: "%.2f") { v in
                    pipeline.nodes[index].kind = .hueSaturation(hueDegrees: h, saturation: s, value: v); recomposite()
                }
            case .glareBloom(let thresh, let inten, let rad):
                sliderRow("Threshold", value: thresh, range: 0.2...1.0, fmt: "%.2f") { v in
                    pipeline.nodes[index].kind = .glareBloom(threshold: v, intensity: inten, radius: rad); recomposite()
                }
                sliderRow("Intensity", value: inten, range: 0.0...1.2, fmt: "%.2f") { v in
                    pipeline.nodes[index].kind = .glareBloom(threshold: thresh, intensity: v, radius: rad); recomposite()
                }
            case .sharpen(let inten):
                sliderRow("Amount", value: inten, range: 0.0...1.0, fmt: "%.2f") { v in
                    pipeline.nodes[index].kind = .sharpen(intensity: v); recomposite()
                }
            case .lensDistortion(let bar, let disp):
                sliderRow("Barrel", value: bar, range: -0.1...0.1, fmt: "%+.3f") { v in
                    pipeline.nodes[index].kind = .lensDistortion(barrel: v, dispersion: disp); recomposite()
                }
                sliderRow("Dispersion", value: disp, range: 0.0...0.03, fmt: "%.3f") { v in
                    pipeline.nodes[index].kind = .lensDistortion(barrel: bar, dispersion: v); recomposite()
                }
            case .vignette(let inten, let soft):
                sliderRow("Intensity", value: inten, range: 0.0...0.85, fmt: "%.2f") { v in
                    pipeline.nodes[index].kind = .vignette(intensity: v, softness: soft); recomposite()
                }
            case .colorBalance(let lift, let gamma, let gain):
                sliderRow("Warm/Cool Gain", value: gain.x - gain.z, range: -0.3...0.3, fmt: "%+.2f") { v in
                    let g = SIMD3<Double>(1.0 + v * 0.5, 1.0, 1.0 - v * 0.5)
                    pipeline.nodes[index].kind = .colorBalance(lift: lift, gamma: gamma, gain: g); recomposite()
                }
                sliderRow("Midtone Gamma", value: gamma.y, range: 0.6...1.5, fmt: "%.2f") { v in
                    pipeline.nodes[index].kind = .colorBalance(lift: lift, gamma: SIMD3(v, v, v), gain: gain); recomposite()
                }
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func sliderRow(_ label: String, value: Double, range: ClosedRange<Double>, fmt: String, onChange: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.caption2).foregroundStyle(.secondary).frame(width: 74, alignment: .leading)
            Slider(value: Binding(get: { value }, set: onChange), in: range)
            Text(String(format: fmt, value)).font(.caption2.monospacedDigit()).frame(width: 44, alignment: .trailing)
        }
    }

    private func renderAllPasses() async {
        guard !isRendering else { return }
        isRendering = true
        renderFailure = nil
        let snap = editorState.snapshot
        let frame = editorState.currentFrame
        let spp = renderSPP
        do {
            let out: PathTraceOutput = try await resetNotice.rendering {
                let eval = SceneEvaluator()
                let packet = eval.evaluate(snapshot: snap, frame: frame, quality: .full)
                let tracer = try MetalPathTracer()
                return try tracer.renderFrame(
                    packet: packet,
                    width: 800,
                    height: 450,
                    settings: PathTracerSettings(samplesPerPixel: spp, maxBounces: 6, enableDenoiser: true, enableAOVExport: true)
                )
            }
            beautyPNG = out.pngData
            beautyImage = NSImage(data: out.pngData)
            albedoPNG = out.aovs?.albedoPNG
            albedoImage = out.aovs.flatMap { NSImage(data: $0.albedoPNG) }
            normalPNG = out.aovs?.normalPNG
            normalImage = out.aovs.flatMap { NSImage(data: $0.normalPNG) }
            depthPNG = out.aovs?.depthPNG
            depthImage = out.aovs.flatMap { NSImage(data: $0.depthPNG) }
            renderMs = out.renderTimeMilliseconds
            statusMessage = "Captured Beauty + Albedo + Normal + Depth AOVs."
            recomposite()
        } catch is CancellationError {
            // Nobody waits for this picture any more.
        } catch {
            renderFailure = error.localizedDescription
        }
        isRendering = false
    }

    private func recomposite() {
        guard let raw = beautyPNG else { return }
        let currentPipe = pipeline
        if let res = try? CompositorProcessor.process(pngData: raw, pipeline: currentPipe) {
            compositedPNG = res.pngData
            compositedImage = NSImage(data: res.pngData)
            compositeMs = res.elapsedMilliseconds
        }
    }

    private func exportActiveImage() {
        guard let data = activePNGData else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(editorState.snapshot.name)_\(selectedChannel.rawValue.replacingOccurrences(of: " ", with: "_")).png"
        if panel.runModal() == .OK, let url = panel.url {
            try? data.write(to: url, options: .atomic)
        }
    }
}
