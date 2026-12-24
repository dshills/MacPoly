import AppKit
import ImageIO
import Observation
import simd
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyJobs
import PolyMetal

/// Finished pictures, movies and share pages of the current view, with one progress message for all of them.
@MainActor
@Observable
final class StudioPhotoDesk {
    @ObservationIgnored let editor: DocumentEditorState
    var samples = 64
    /// 0 is 1280 × 720, 1 is 1920 × 1080, 2 is 3840 × 2160.
    var resolution = 1
    var status: String?
    var isBusy = false
    let resetNotice = GraphicsResetNotice()

    init(editor: DocumentEditorState) { self.editor = editor }

    /// The panel may be closed by now, so the bar at the bottom of the window says it too.
    private func failed(_ what: String, _ error: any Error) {
        let message = GraphicsResetReport.isExplained(error.localizedDescription) ? error.localizedDescription : "\(what): \(error.localizedDescription)"
        status = message
        editor.statusBannerMessage = message
    }

    func takePhoto(copyToClipboard: Bool) {
        guard let packet = editor.currentPacket else {
            status = "The scene is still loading. Try again in a moment."
            return
        }
        let spp = samples
        let (width, height): (Int, Int) = {
            switch resolution {
            case 0: return (1280, 720)
            case 2: return (3840, 2160)
            default: return (1920, 1080)
            }
        }()
        isBusy = true
        status = "Rendering \(width) × \(height)…"
        Task {
            do {
                let output = try await resetNotice.rendering {
                    let tracer = try MetalPathTracer()
                    let settings = PathTracerSettings(samplesPerPixel: spp, maxBounces: 8, enableDenoiser: true)
                    return try tracer.renderFrame(packet: packet, width: width, height: height, settings: settings)
                }
                try await MainActor.run {
                    isBusy = false
                    if copyToClipboard {
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setData(output.pngData, forType: .png)
                        status = "Copied \(width)×\(height) picture. Paste it anywhere."
                    } else {
                        let panel = NSSavePanel()
                        panel.allowedContentTypes = [.png]
                        panel.nameFieldStringValue = "\(editor.snapshot.name).png"
                        if panel.runModal() == .OK, let url = panel.url {
                            try output.pngData.write(to: url, options: .atomic)
                            status = "Saved \(url.lastPathComponent)."
                        } else {
                            status = "Rendered, but not saved."
                        }
                    }
                }
            } catch {
                await MainActor.run {
                    isBusy = false
                    failed("Render failed", error)
                }
            }
        }
    }

    func exportWebPage() {
        guard let packet = editor.currentPacket else {
            status = "The scene is still loading. Try again in a moment."
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = "\(editor.snapshot.name)_Portfolio.html"
        guard panel.runModal() == .OK, let outURL = panel.url else { return }

        let spp = samples
        let snapshot = editor.snapshot
        isBusy = true
        status = "Building the web page…"
        Task {
            do {
                let (htmlData, _) = try await resetNotice.rendering {
                    let tracer = try MetalPathTracer()
                    let out = try tracer.renderFrame(
                        packet: packet,
                        width: 1280,
                        height: 720,
                        settings: PathTracerSettings(samplesPerPixel: spp, maxBounces: 8, enableDenoiser: true)
                    )
                    let b64 = out.pngData.base64EncodedString()
                    let totalFaces = snapshot.objects.values.reduce(0) { acc, obj in
                        if case .mesh(let md) = obj.kind, let m = snapshot.meshes[md.meshID] { return acc + m.faceCount }
                        return acc
                    }
                    let shadersUsed = Array(Set(snapshot.materials.values.map(\.surfacePattern).filter { $0 != .none }.map(\.displayName))).sorted()
                    let badges = shadersUsed.isEmpty
                        ? "<span class=\"pill\">Solid PBR 2.0</span>"
                        : shadersUsed.map { "<span class=\"pill\">\(Self.escaped($0))</span>" }.joined(separator: " ")
                    let name = Self.escaped(snapshot.name)
                    let html = """
                    <!DOCTYPE html>
                    <html lang="en"><head><meta charset="utf-8" /><meta name="viewport" content="width=device-width,initial-scale=1" />
                    <title>\(name) — MacPoly Studio Portfolio</title>
                    <style>:root{color-scheme:dark}body{margin:0;font-family:-apple-system,BlinkMacSystemFont,"SF Pro Display",sans-serif;background:#0a0b0f;color:#f5f5f7}.wrap{max-width:1180px;margin:0 auto;padding:36px 24px 64px}h1{margin:0;font-size:32px;font-weight:700;letter-spacing:-.02em}.sub{color:#a1a1aa;font-size:14px;margin:6px 0 22px}.hero{border-radius:20px;overflow:hidden;border:1px solid rgba(255,255,255,.12);box-shadow:0 28px 80px rgba(0,0,0,.65);background:#000}.hero img{display:block;width:100%;height:auto}.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(210px,1fr));gap:14px;margin-top:22px}.card{background:rgba(255,255,255,.05);border:1px solid rgba(255,255,255,.10);border-radius:16px;padding:16px 18px}.k{font-size:12px;color:#a1a1aa;text-transform:uppercase;letter-spacing:.05em}.v{font-size:22px;font-weight:600;margin-top:4px}.pills{margin-top:18px;display:flex;flex-wrap:wrap;gap:8px}.pill{background:rgba(10,132,255,.16);border:1px solid rgba(10,132,255,.35);color:#7cc4ff;padding:5px 12px;border-radius:999px;font-size:12px;font-weight:500}</style>
                    </head><body><div class="wrap"><h1>\(name)</h1>
                    <div class="sub">Rendered natively on Apple Silicon Metal · Hardware Path Tracer 2.0 (\(spp) spp · \(Int(out.renderTimeMilliseconds.rounded())) ms)</div>
                    <div class="hero"><img src="data:image/png;base64,\(b64)" alt="\(name)" /></div>
                    <div class="grid">
                      <div class="card"><div class="k">Objects</div><div class="v">\(snapshot.objects.count)</div></div>
                      <div class="card"><div class="k">Polygon Faces</div><div class="v">\(totalFaces)</div></div>
                      <div class="card"><div class="k">Materials</div><div class="v">\(snapshot.materials.count)</div></div>
                      <div class="card"><div class="k">HDRI Dome</div><div class="v">\(snapshot.environment.preset.rawValue)</div></div>
                    </div><div class="pills">\(badges)</div></div></body></html>
                    """
                    return (Data(html.utf8), out.renderTimeMilliseconds)
                }
                try htmlData.write(to: outURL, options: .atomic)
                await MainActor.run {
                    isBusy = false
                    status = "Saved \(outURL.lastPathComponent)."
                }
            } catch {
                await MainActor.run {
                    isBusy = false
                    failed("Portfolio export failed", error)
                }
            }
        }
    }

    func exportTurntableMovie() {
        guard let basePacket = editor.currentPacket else {
            status = "The scene is still loading. Try again in a moment."
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = "\(editor.snapshot.name)_Turntable360.mp4"
        guard panel.runModal() == .OK, let outputURL = panel.url else { return }

        let snapshot = editor.snapshot
        let bounds = basePacket.sceneBounds
        let center = bounds.isValid ? bounds.center : SIMD3<Double>(0, 0.8, 0)
        let diag = bounds.isValid ? max(1.5, simd_length(bounds.extents)) : 4.0
        let dist = diag * 1.45
        let elev = max(diag * 0.28, 0.75)
        let frameCount = 48
        let width = 960
        let height = 540

        isBusy = true
        status = "Rendering frame 1 of \(frameCount)…"
        Task {
            do {
                let start = CFAbsoluteTimeGetCurrent()
                let frames: [Data] = try await resetNotice.rendering {
                    let evaluator = SceneEvaluator()
                    let tracer = try MetalPathTracer()
                    let settings = PathTracerSettings(samplesPerPixel: 16, maxBounces: 6, enableDenoiser: true)
                    var pngs: [Data] = []
                    pngs.reserveCapacity(frameCount)
                    for i in 0..<frameCount {
                        let angle = (Double(i) / Double(frameCount)) * 2.0 * .pi
                        let eye = center + SIMD3<Double>(sin(angle) * dist, elev, cos(angle) * dist)
                        let cam = CameraOverride.lookAt(eye: eye, target: center, aspectRatio: Double(width) / Double(height))
                        let pkt = evaluator.evaluate(snapshot: snapshot, frame: 0, quality: .full, cameraOverride: cam, aspectRatio: Double(width) / Double(height))
                        let out = try tracer.renderFrame(packet: pkt, width: width, height: height, settings: settings)
                        pngs.append(out.pngData)
                        if (i + 1) % 4 == 0 || i + 1 == frameCount {
                            let done = i + 1
                            await MainActor.run {
                                self.status = "Rendered frame \(done) of \(frameCount)…"
                            }
                        }
                    }
                    return pngs
                }

                await MainActor.run {
                    status = "Writing the movie…"
                }
                let req = MovieExportRequest(outputURL: outputURL, format: .mp4H264, width: width, height: height, fps: 24, overwrite: true)
                _ = try await MovieEncoder.encodeSequence(framePNGs: frames, request: req)
                let sec = CFAbsoluteTimeGetCurrent() - start
                await MainActor.run {
                    isBusy = false
                    status = String(format: "Saved %@ in %.1f seconds.", outputURL.lastPathComponent, sec)
                }
            } catch {
                await MainActor.run {
                    isBusy = false
                    failed("Turntable MP4 failed", error)
                }
            }
        }
    }

    func exportAllFormats() {
        guard editor.currentPacket != nil else {
            status = "The scene is still loading. Try again in a moment."
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Export Bundle Here"
        panel.message = "Choose a destination folder for the project, its 3D models and a picture."
        guard panel.runModal() == .OK, let parentDir = panel.url else { return }

        isBusy = true
        status = "Preparing showcase…"
        ExportProgress.deliver(editor.committedSnapshot, to: parentDir, showcaseSamples: samples) { [self] message in
            isBusy = false
            status = message
            editor.statusBannerMessage = message
        }
    }

    func exportContactSheet() {
        guard let basePacket = editor.currentPacket else {
            status = "The scene is still loading. Try again in a moment."
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(editor.snapshot.name)_ContactSheet2x2.png"
        guard panel.runModal() == .OK, let outputURL = panel.url else { return }

        let snapshot = editor.snapshot
        let bounds = basePacket.sceneBounds
        let center = bounds.isValid ? bounds.center : SIMD3<Double>(0, 0.8, 0)
        let diag = bounds.isValid ? max(1.2, simd_length(bounds.extents)) : 4.0
        let dist = diag * 1.45
        let qW = 600, qH = 400
        let spp = min(samples, 32)

        isBusy = true
        status = "Rendering four views…"
        Task {
            do {
                let start = CFAbsoluteTimeGetCurrent()
                let pngData: Data = try await resetNotice.rendering {
                    let evaluator = SceneEvaluator()
                    let tracer = try MetalPathTracer()
                    let settings = PathTracerSettings(samplesPerPixel: spp, maxBounces: 6, enableDenoiser: true)
                    let views: [(SIMD3<Double>, Int, Int)] = [
                        (center + SIMD3(0.0, dist * 0.25, dist), 0, qH),
                        (center + SIMD3(dist * 0.72, dist * 0.34, dist * 0.72), qW, qH),
                        (center + SIMD3(dist, dist * 0.25, 0.0), 0, 0),
                        (center + SIMD3(-dist * 0.5, dist * 0.95, dist * 0.6), qW, 0)
                    ]
                    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
                    guard let ctx = CGContext(data: nil, width: qW * 2, height: qH * 2, bitsPerComponent: 8, bytesPerRow: qW * 2 * 4, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                        throw PolyMetalError.imageEncodingFailed("Failed to allocate contact sheet canvas.")
                    }
                    for (eye, ox, oy) in views {
                        let cam = CameraOverride.lookAt(eye: eye, target: center, aspectRatio: Double(qW) / Double(qH))
                        let pkt = evaluator.evaluate(snapshot: snapshot, frame: 0, quality: .full, cameraOverride: cam, aspectRatio: Double(qW) / Double(qH))
                        let out = try tracer.renderFrame(packet: pkt, width: qW, height: qH, settings: settings)
                        if let src = CGImageSourceCreateWithData(out.pngData as CFData, nil),
                           let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                            ctx.draw(img, in: CGRect(x: ox, y: oy, width: qW, height: qH))
                        }
                    }
                    guard let composed = ctx.makeImage() else {
                        throw PolyMetalError.imageEncodingFailed("Failed to compose contact sheet.")
                    }
                    let buf = NSMutableData()
                    guard let dest = CGImageDestinationCreateWithData(buf, UTType.png.identifier as CFString, 1, nil) else {
                        throw PolyMetalError.imageEncodingFailed("Failed to encode contact sheet PNG.")
                    }
                    CGImageDestinationAddImage(dest, composed, nil)
                    guard CGImageDestinationFinalize(dest) else {
                        throw PolyMetalError.imageEncodingFailed("Failed to encode contact sheet PNG.")
                    }
                    return buf as Data
                }
                try pngData.write(to: outputURL, options: .atomic)
                let sec = CFAbsoluteTimeGetCurrent() - start
                await MainActor.run {
                    isBusy = false
                    status = String(format: "Saved %@ in %.1f seconds.", outputURL.lastPathComponent, sec)
                }
            } catch {
                await MainActor.run {
                    isBusy = false
                    failed("Contact sheet failed", error)
                }
            }
        }
    }

    /// Names typed by an artist are text, never markup, in a page that other people open.
    private nonisolated static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}
