import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyEvaluation
import PolyMetal

/// V8.3 Signature Apple Pro Studio Interactive Split-Wipe Render Comparator:
/// Compares MacPoly's Real-Time Metal Rasterizer (4x MSAA) against Hardware Ray-Traced Path Tracer 2.0
/// with a smooth draggable Liquid Glass wipe handle, live GPU timing badges, and 1-click export.
public struct RenderCompareSheetView: View {
    @Bindable var editorState: DocumentEditorState
    @Environment(\.dismiss) private var dismiss

    @State private var splitRatio: CGFloat = 0.50
    @State private var samplesPerPixel: Int = 64
    @State private var isRendering: Bool = false
    @State private var rasterImage: NSImage? = nil
    @State private var pathTracedImage: NSImage? = nil
    @State private var pathTracedPNG: Data? = nil
    @State private var rasterMs: Double? = nil
    @State private var pathTracedMs: Double? = nil
    @State private var errorMessage: String? = nil
    @State private var statusBanner: String? = nil

    private let compareWidth: Int = 1120
    private let compareHeight: Int = 630

    public init(editorState: DocumentEditorState) {
        self.editorState = editorState
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header Bar
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "rectangle.split.2x1.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Live Render Comparator")
                            .font(.headline)
                        Text("Sweep between Real-Time Metal Raster & Hardware Ray-Traced Path Tracer 2.0")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                Picker("Samples", selection: $samplesPerPixel) {
                    Text("32 spp").tag(32)
                    Text("64 spp").tag(64)
                    Text("128 spp").tag(128)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 196)
                .onChange(of: samplesPerPixel) { _, _ in
                    runComparison()
                }

                Button {
                    runComparison()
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
                .help("Close Comparator")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.bar)

            Divider()

            // Interactive Split-Wipe Canvas
            ZStack {
                Color.black.opacity(0.92)

                if let ptImg = pathTracedImage, let rastImg = rasterImage {
                    GeometryReader { geo in
                        let w = max(1, geo.size.width)
                        let h = max(1, geo.size.height)
                        let dividerX = w * splitRatio

                        ZStack {
                            // Right layer: Path Tracer 2.0 (full frame)
                            Image(nsImage: ptImg)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: w, height: h)

                            // Left layer: Metal Rasterizer masked up to dividerX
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

                            // Vertical crisp split line + Apple Liquid Glass draggable handle
                            ZStack {
                                Rectangle()
                                    .fill(Color.white.opacity(0.92))
                                    .frame(width: 2, height: h)
                                    .shadow(color: .black.opacity(0.6), radius: 3)

                                Circle()
                                    .fill(.ultraThinMaterial)
                                    .frame(width: 34, height: 34)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(Color.white.opacity(0.65), lineWidth: 1)
                                    )
                                    .overlay(
                                        Image(systemName: "chevron.left.and.right")
                                            .font(.system(size: 12, weight: .bold))
                                            .foregroundStyle(.white)
                                    )
                                    .shadow(color: .black.opacity(0.45), radius: 8, y: 2)
                            }
                            .position(x: dividerX, y: h * 0.5)

                            // Corner timing badges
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
                } else if let err = errorMessage {
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.largeTitle)
                            .foregroundStyle(.orange)
                        Text(err)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .padding()
                }

                if isRendering {
                    VStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.large)
                        Text("Rendering Metal Raster + \(samplesPerPixel) spp Hardware Path Tracer…")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 16)
                    .studioGlassPanel(cornerRadius: 16)
                }
            }
            .frame(minHeight: 440)

            Divider()

            // Footer action bar
            HStack(spacing: 10) {
                Text("Drag anywhere across the viewport to sweep • \(compareWidth)×\(compareHeight)")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let status = statusBanner {
                    Text(status)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                }

                Spacer()

                Button {
                    splitRatio = 0.50
                } label: {
                    Text("Center Split")
                }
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
                    guard let png = pathTracedPNG else { return }
                    let panel = NSSavePanel()
                    panel.allowedContentTypes = [.png]
                    panel.nameFieldStringValue = "\(editorState.snapshot.name)_PathTraced_\(samplesPerPixel)spp.png"
                    if panel.runModal() == .OK, let url = panel.url {
                        try? png.write(to: url, options: .atomic)
                        statusBanner = "Saved \(url.lastPathComponent)"
                    }
                } label: {
                    Label("Save Path-Traced PNG…", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(pathTracedPNG == nil)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .background(.bar)
        }
        .frame(width: 980, height: 640)
        .onAppear {
            if rasterImage == nil && !isRendering {
                runComparison()
            }
        }
    }

    private func runComparison() {
        guard let packet = editorState.currentPacket else {
            errorMessage = "Scene packet is not evaluated yet."
            return
        }
        isRendering = true
        errorMessage = nil
        statusBanner = nil
        let w = compareWidth
        let h = compareHeight
        let spp = samplesPerPixel
        let envRender = editorState.snapshot.renderSettings

        Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) {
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
                }.value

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
}
