import AppKit
import PolyCore
import PolyEvaluation
import PolyMetal
import SwiftUI
import UniformTypeIdentifiers

/// Traces, shows and saves away from the main thread, one picture at a time.
actor LightLayersWorker {
    private struct Made { let key: QuickRenderRequest.Key, size: SIMD2<Int>, picture: LightLayerPicture, packet: RenderPacket }
    private let evaluator = SceneEvaluator()
    private var tracer: MetalPathTracer?
    private var made: Made?

    private func trace(_ request: QuickRenderRequest, scale: Double, progress: @Sendable (Double) -> Void) throws -> (Made, MetalPathTracer) {
        let key = request.key, settings = key.settings
        guard !key.blocked else { throw PolyCoreError.invalidOperation("Repair missing or damaged images first.") }
        let tracer = try tracer ?? MetalPathTracer()
        self.tracer = tracer
        func side(_ length: Int) -> Int { max(RenderSettings.minDimension, Int((Double(length) * scale).rounded())) }
        let size = SIMD2(side(settings.width), side(settings.height))
        if let made, made.key == key, made.size == size { return (made, tracer) }
        made = nil // Makes room for the next one.
        let packet = evaluator.evaluate(snapshot: request.snapshot, clipID: key.clip, frame: key.frame, quality: .full, cameraOverride: key.view,
                                        cameraObjectID: key.camera, aspectRatio: settings.aspectRatio)
        let picture = try LightLayerPicture.trace(packet, width: size.x, height: size.y, settings: key.tracing, transparentBackground: settings.transparentBackground,
                                                  with: tracer, isCancelled: { Task.isCancelled }, progress: progress)
        let next = Made(key: key, size: size, picture: picture, packet: packet)
        made = next
        return (next, tracer)
    }

    /// The whole picture under nil, and every layer that shows something.
    func pictures(_ request: QuickRenderRequest, scale: Double, progress: @Sendable (Double) -> Void) throws -> (images: [LightLayer?: Data], shares: [LightLayer: Double]) {
        let (made, tracer) = try trace(request, scale: scale, progress: progress)
        var images = [LightLayer?: Data]()
        for layer in [nil] + made.picture.filled.map(Optional.some) {
            try Task.checkCancellation()
            images[layer] = try tracer.finishedPNG(made.picture, layer: layer, look: made.packet, sceneGlow: request.key.tracing.sceneGlow, transparentBackground: request.key.settings.transparentBackground)
        }
        return (images, made.picture.shares)
    }

    /// Writes the full size: one EXR file, or a folder of PNG files.
    func save(_ request: QuickRenderRequest, layers: [LightLayer], to url: URL, asPictures: Bool, progress: @Sendable (Double) -> Void) throws {
        let (made, tracer) = try trace(request, scale: 1, progress: progress)
        try Task.checkCancellation()
        if asPictures {
            _ = try tracer.writePictures(made.picture, layers: layers, to: url, look: made.packet, sceneGlow: request.key.tracing.sceneGlow, transparentBackground: request.key.settings.transparentBackground)
        } else { try CompositeIO.write(made.picture.film(layers), to: url, color: made.packet.filmColor) }
    }
}

@MainActor @Observable
final class LightLayersSession {
    private let worker = LightLayersWorker()
    private var work: Task<Void, Never>?

    private(set) var images = [LightLayer?: NSImage]()
    private(set) var shares = [LightLayer: Double]()
    private(set) var progress: Double?
    private(set) var isSaving = false
    private(set) var message: String?
    /// The file or folder that was saved last.
    private(set) var saved: URL?
    /// Nil shows the whole picture.
    var shown: LightLayer?
    var leftOut: Set<LightLayer> = []
    var asPictures = false

    var filled: [LightLayer] { LightLayer.allCases.filter { images[$0] != nil } }
    var chosen: [LightLayer] { filled.filter { !leftOut.contains($0) } }

    func render(_ request: QuickRenderRequest, scale: Double) {
        start(saving: false) { [worker] report in
            let result = try await worker.pictures(request, scale: scale, progress: report)
            try Task.checkCancellation()
            self.images = result.images.compactMapValues { NSImage(data: $0) }
            self.shares = result.shares
            if let shown = self.shown, self.images[shown] == nil { self.shown = nil }
        }
    }

    func save(_ request: QuickRenderRequest, to url: URL) {
        let layers = chosen, asPictures = asPictures
        start(saving: true) { [worker] report in
            try await worker.save(request, layers: layers, to: url, asPictures: asPictures, progress: report)
            self.message = "Saved \(url.lastPathComponent)."
            self.saved = url
        }
    }

    private func start(saving: Bool, _ job: @escaping @MainActor (@escaping @Sendable (Double) -> Void) async throws -> Void) {
        let before = work
        before?.cancel()
        progress = 0
        isSaving = saving
        message = nil
        saved = nil
        work = Task {
            await before?.value
            do {
                try Task.checkCancellation()
                try await job { part in Task { @MainActor [weak self] in if self?.progress != nil { self?.progress = part } } }
                progress = nil
            } catch {
                guard !Task.isCancelled else { return }
                progress = nil
                message = error.localizedDescription
            }
        }
    }

    func stop() {
        work?.cancel()
        progress = nil
    }
}

/// Shows the light of a finished picture in layers and saves them for compositing.
struct LightLayersSheet: View {
    let editor: DocumentEditorState
    @State var session = LightLayersSession()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 0) {
            picture
            Divider()
            VStack(spacing: 0) {
                Text("Light Layers").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                Divider()
                ScrollView { list.padding(12) }
                Divider()
                footer
            }
            .frame(width: 330)
            .background(editor.preferences.appearance.palette(scheme: scheme).sidebar)
        }
        .frame(minWidth: 900, idealWidth: 1120, minHeight: 560, idealHeight: 700)
        .onAppear { if session.images.isEmpty, session.progress == nil { render() } }
        .onDisappear { session.stop() }
        .accessibilityIdentifier("macpoly.lightLayers")
    }

    private var picture: some View {
        ZStack {
            Color(white: 0.055)
            if let image = session.images[session.shown] {
                VStack(spacing: 10) {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                        .accessibilityLabel(session.shown?.title ?? "Whole Picture")
                    Text(session.shown.map { "\($0.title): \($0.summary.prefix(1).lowercased() + $0.summary.dropFirst())" } ?? "Whole Picture")
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
                }
                .padding(16).opacity(session.progress != nil && !session.isSaving ? 0.45 : 1)
            }
            if let progress = session.progress {
                VStack(spacing: 8) {
                    ProgressView(value: progress).frame(width: 190)
                    Text(session.isSaving ? "Rendering the full size, \(Int(progress * 100)) percent" : "Splitting the light, \(Int(progress * 100)) percent")
                        .font(.system(size: 12).monospacedDigit())
                }
                .padding(14).background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous)).environment(\.colorScheme, .dark)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Layers

    private var list: some View {
        VStack(alignment: .leading, spacing: 6) {
            row(nil)
            section("What the light does", [.matte, .reflections, .throughGlass, .glow, .fog], note: "Together these are the picture.")
            section("Where it comes from", [.direct, .bounced], note: "The first three layers in another split.")
            section("Extra", [.shadow])
        }
    }

    @ViewBuilder private func section(_ title: String, _ layers: [LightLayer], note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            StudioCaption(title)
            if let note { Text(note).font(.system(size: 11)).foregroundStyle(.secondary) }
        }
        .padding(.top, 10).padding(.horizontal, 4)
        ForEach(layers) { row($0) }
    }

    private func row(_ layer: LightLayer?) -> some View {
        let image = session.images[layer], isShown = session.shown == layer && image != nil
        let isEmpty = image == nil && !session.images.isEmpty
        return HStack(spacing: 10) {
            Button { session.shown = layer } label: {
                HStack(spacing: 10) {
                    ZStack {
                        Color.black
                        if let image { Image(nsImage: image).resizable().scaledToFill() }
                    }
                    .frame(width: 72, height: 42).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(layer?.title ?? "Whole Picture").font(.system(size: 13, weight: .medium)).lineLimit(1)
                        Text(isEmpty ? "None in this picture" : layer?.summary ?? "As Render saves it").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(image == nil)
            .accessibilityAddTraits(isShown ? .isSelected : [])
            .accessibilityIdentifier("macpoly.lightLayers.show.\(layer?.rawValue ?? "picture")")
            if let layer, !isEmpty {
                Toggle("Save \(layer.title)", isOn: Binding(get: { !session.leftOut.contains(layer) }, set: { on in
                    if on { session.leftOut.remove(layer) } else { session.leftOut.insert(layer) }
                }))
                .labelsHidden().toggleStyle(.checkbox).help("Save this layer")
                .accessibilityIdentifier("macpoly.lightLayers.save.\(layer.rawValue)")
            }
        }
        .padding(6)
        .background(isShown ? Color.accentColor.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .opacity(isEmpty ? 0.5 : 1)
    }

    // MARK: Saving

    private var footer: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let message = session.message {
                HStack {
                    Text(message).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if let saved = session.saved {
                        Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([saved]) }.buttonStyle(.link).font(.system(size: 11.5))
                    }
                }
            }
            Picker("Save as", selection: $session.asPictures) {
                Text("One file for compositing (EXR)").tag(false)
                Text("A folder of pictures (PNG)").tag(true)
            }
            .font(.system(size: 12))
            .help("The EXR file keeps the full range of light, so its layers add up exactly. PNG files are easy to look at.")
            .accessibilityIdentifier("macpoly.lightLayers.format")
            HStack(spacing: 8) {
                Button("Save Layers…") { save() }.buttonStyle(.studioPrimary).disabled(session.chosen.isEmpty || session.progress != nil)
                    .help("Renders the picture once more in its full size and saves the ticked layers")
                    .accessibilityIdentifier("macpoly.lightLayers.save")
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .controlSize(.large)
        }
        .padding(14)
    }

    private var request: QuickRenderRequest { QuickRenderRequest(editor: editor, useCamera: true, supportsTracing: true) }

    private func render() {
        let request = request, settings = request.key.settings
        session.render(request, scale: min(1, 960 / Double(max(settings.width, settings.height))))
    }

    private func save() {
        let panel = NSSavePanel(), name = editor.committedSnapshot.name
        panel.title = "Save the Light Layers"
        if session.asPictures {
            panel.nameFieldStringValue = "\(name) Layers"
            panel.message = "Choose a name for the folder."
        } else {
            panel.allowedContentTypes = [UTType(filenameExtension: "exr") ?? .image]
            panel.nameFieldStringValue = "\(name) Layers.exr"
        }
        if panel.runModal() == .OK, let url = panel.url { session.save(request, to: url) }
    }
}
