import AppKit
import PolyCore
import PolyEvaluation
import PolyMetal
import simd
import SwiftUI
import UniformTypeIdentifiers

/// Renders and mixes away from the main thread, one picture at a time.
actor LightMixWorker {
    private let evaluator = SceneEvaluator()
    private var tracer: MetalPathTracer?
    private var picture: LightMixPicture?
    private var packet: RenderPacket?
    private var denoise = true, sceneGlow = true, transparent = false

    /// Returns the names of the groups in the picture.
    func trace(_ request: QuickRenderRequest, scale: Double, progress: @Sendable (Double) -> Void) throws -> [String] {
        let key = request.key, settings = key.settings
        guard !key.blocked else { throw PolyCoreError.invalidOperation("Repair missing or damaged images first.") }
        let next = evaluator.evaluate(snapshot: request.snapshot, clipID: key.clip, frame: key.frame, quality: .full, cameraOverride: key.view,
                                      cameraObjectID: key.camera, aspectRatio: settings.aspectRatio)
        let tracer = try tracer ?? MetalPathTracer()
        self.tracer = tracer
        picture = nil // Makes room for the next one.
        func side(_ length: Int) -> Int { max(RenderSettings.minDimension, Int((Double(length) * scale).rounded())) }
        let made = try LightMixPicture.trace(next, width: side(settings.width), height: side(settings.height), settings: key.tracing,
                                             transparentBackground: settings.transparentBackground, with: tracer,
                                             isCancelled: { Task.isCancelled }, progress: progress)
        (picture, packet, denoise, sceneGlow, transparent) = (made, next, key.tracing.enableDenoiser, key.tracing.sceneGlow, settings.transparentBackground)
        return made.names
    }

    func png(_ mixes: [String: LightMix]) throws -> Data {
        guard let picture, let packet, let tracer else { throw PolyCoreError.invalidOperation("Render the picture first.") }
        return try tracer.finishedPNG(picture, mixes: mixes, look: packet, denoise: denoise, sceneGlow: sceneGlow, transparentBackground: transparent)
    }

    func save(_ mixes: [String: LightMix], to url: URL) throws {
        if url.pathExtension.lowercased() == "exr", let picture, let packet {
            try CompositeIO.write(picture.film(mixes), to: url, color: packet.filmColor)
        } else { try png(mixes).write(to: url, options: .atomic) }
    }
}

@MainActor @Observable
final class LightMixSession {
    private let worker = LightMixWorker()
    private var tracing: Task<Void, Never>?
    private var showing: Task<Void, Never>?
    private var isStale = false

    private(set) var names = [String]()
    private(set) var image: NSImage?
    private(set) var progress: Double?
    private(set) var message: String?
    var mixes = [String: LightMix]() { didSet { if mixes != oldValue { refresh() } } }

    var isRendering: Bool { progress != nil }
    var isChanged: Bool { mixes.values.contains { !$0.isNeutral } }

    func render(_ request: QuickRenderRequest, scale: Double) {
        tracing?.cancel()
        progress = 0
        message = nil
        tracing = Task {
            do {
                let found = try await worker.trace(request, scale: scale) { part in
                    Task { @MainActor [weak self] in if self?.progress != nil { self?.progress = part } }
                }
                try Task.checkCancellation()
                names = found
                mixes = mixes.filter { found.contains($0.key) }
                progress = nil
                refresh()
            } catch {
                guard !Task.isCancelled else { return }
                progress = nil
                message = error.localizedDescription
            }
        }
    }

    /// Follows a slider: while one mix is worked out, only the newest change waits.
    private func refresh() {
        guard !names.isEmpty else { return }
        isStale = true
        guard showing == nil else { return }
        showing = Task {
            while isStale, !Task.isCancelled {
                isStale = false
                do { image = NSImage(data: try await worker.png(mixes)) } catch { if !isRendering { message = error.localizedDescription } }
            }
            showing = nil
        }
    }

    func save(to url: URL) {
        let mixes = mixes
        Task {
            do {
                try await worker.save(mixes, to: url)
                message = "Saved \(url.lastPathComponent)."
            } catch { message = error.localizedDescription }
        }
    }

    func say(_ text: String) { message = text }

    func stop() {
        tracing?.cancel()
        showing?.cancel()
        progress = nil
    }
}

/// Changes the strength and color of light groups in a finished picture. Nothing renders again.
struct LightMixSheet: View {
    let editor: DocumentEditorState
    @State var session = LightMixSession()
    @State private var isFullSize = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    private var groups: [String: [ObjectID]] { LightMix.lights(in: editor.committedSnapshot) }

    var body: some View {
        HStack(spacing: 0) {
            picture
            Divider()
            VStack(spacing: 0) {
                header
                Divider()
                ScrollView {
                    if groups.isEmpty { start.padding(16) } else { cards.padding(12) }
                }
                Divider()
                footer
            }
            .frame(width: 316)
            .background(editor.preferences.appearance.palette(scheme: scheme).sidebar)
        }
        .frame(minWidth: 900, idealWidth: 1080, minHeight: 560, idealHeight: 660)
        .onAppear { if session.names.isEmpty, !session.isRendering, !groups.isEmpty { render() } }
        .onDisappear { session.stop() }
        .accessibilityIdentifier("macpoly.lightMix")
    }

    private var picture: some View {
        ZStack {
            Color(white: 0.055)
            if let image = session.image {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit().padding(14).opacity(session.isRendering ? 0.45 : 1)
                    .accessibilityLabel("The picture with the lights mixed")
            } else if !session.isRendering {
                VStack(spacing: 8) {
                    Image(systemName: "slider.horizontal.below.sun.max").font(.system(size: 34, weight: .light))
                    Text(groups.isEmpty ? "Your picture appears here" : "Render the picture to start").font(.system(size: 13))
                }
                .foregroundStyle(.white.opacity(0.6))
            }
            if let progress = session.progress {
                VStack(spacing: 8) {
                    ProgressView(value: progress).frame(width: 190)
                    Text("Rendering once, \(Int(progress * 100)) percent").font(.system(size: 12).monospacedDigit())
                }
                .padding(14).background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous)).environment(\.colorScheme, .dark)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Mix Lights").font(.system(size: 15, weight: .semibold))
            Spacer()
            if session.isChanged {
                Button("Reset") { session.mixes = [:] }.buttonStyle(.link).font(.system(size: 12)).help("Go back to the picture as it was rendered")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    // MARK: Without groups

    @ViewBuilder private var start: some View {
        let lights = editor.committedSnapshot.objects.values.filter { $0.kind.lightData != nil }
        VStack(alignment: .leading, spacing: 12) {
            Text("Make a lamp brighter, warmer or turn it off after the picture is done, without waiting for a new one.").font(.system(size: 13))
            if lights.isEmpty {
                StudioHint("Add a light to the scene first. Then come back here.")
            } else if let command = LightMix.commandToGroupEachLight(in: editor.committedSnapshot) {
                Button { if editor.commit(command) { render() } } label: { Label("Mix Each Light", systemImage: "lightbulb.2").frame(maxWidth: .infinity) }
                    .buttonStyle(.studioPrimary).controlSize(.large)
                    .accessibilityIdentifier("macpoly.lightMix.groupEach")
                StudioHint("Gives each light a group of its own. To mix several lights together, give them the same group in the Light settings.")
            } else {
                StudioHint("A picture can hold \(LightGroupPasses.limit) groups. Select the lights that belong together and give them the same group in the Light settings.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Groups

    private var cards: some View {
        VStack(spacing: 10) {
            ForEach(session.names.isEmpty ? groups.keys.sorted() : session.names, id: \.self) { name in card(name) }
                .disabled(session.names.isEmpty)
        }
    }

    private func change(_ name: String, _ edit: (inout LightMix) -> Void) {
        var mix = session.mixes[name] ?? LightMix()
        edit(&mix)
        session.mixes[name] = mix.isNeutral ? nil : mix
    }

    private func detail(_ name: String) -> String {
        if name == LightGroupPasses.other { return "The sky and everything else" }
        let lamps = (groups[name] ?? []).compactMap { editor.committedSnapshot.objects[$0]?.name }
        return lamps.count == 1 ? lamps[0] : "\(lamps.count) lights"
    }

    private func card(_ name: String) -> some View {
        let mix = session.mixes[name] ?? LightMix()
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    if detail(name) != name { Text(detail(name)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail) }
                }
                Spacer(minLength: 4)
                Button("Only") {
                    let isAlone = mix.isOn && session.names.allSatisfy { $0 == name || session.mixes[$0]?.isOn == false }
                    for other in session.names { change(other) { $0.isOn = isAlone || other == name } }
                }
                .buttonStyle(.link).font(.system(size: 11)).help("Show only this light. Click again to turn the others back on.")
                Toggle("On", isOn: Binding(get: { mix.isOn }, set: { on in change(name) { $0.isOn = on } }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.mini).accessibilityLabel("\(name) on")
            }
            Group {
                StudioSlider(title: "Brightness", value: mix.stops, range: -4...4, labelWidth: 68,
                             format: { abs($0) < 0.05 ? "0" : String(format: "%+.1f", $0) }) { value in change(name) { $0.stops = abs(value) < 0.05 ? 0 : value } }
                    .help("Each step up doubles the light. Each step down halves it.")
                HStack {
                    Text("Color").font(.system(size: 12)).frame(width: 68, alignment: .leading)
                    ColorPicker("Color of \(name)", selection: Binding(get: { Color(linear: mix.tint) }, set: { value in
                        change(name) { $0.tint = simd_clamp(value.linearRGB, .zero, .one) }
                    }), supportsOpacity: false).labelsHidden()
                    if mix.tint != .one { Button("Clear") { change(name) { $0.tint = .one } }.buttonStyle(.link).font(.system(size: 11)) }
                    Spacer()
                }
                .help("White keeps the color that was rendered")
            }
            .disabled(!mix.isOn).opacity(mix.isOn ? 1 : 0.45)
        }
        .padding(11)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .accessibilityElement(children: .contain).accessibilityIdentifier("macpoly.lightMix.\(name)")
    }

    // MARK: Results

    private var footer: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let message = session.message { Text(message).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true) }
            if !groups.isEmpty {
                Toggle("Full size", isOn: $isFullSize).font(.system(size: 12)).controlSize(.small)
                    .help("Off renders a smaller picture to mix quickly. On renders the size of the finished picture.")
                    .onChange(of: isFullSize) { render() }
                    .disabled(session.isRendering)
                HStack(spacing: 8) {
                    Button("Save Picture…") { save() }.disabled(session.image == nil || session.isRendering)
                    Button("Use in Scene") { apply() }.disabled(!session.isChanged || session.isRendering)
                        .help("Gives the lights this strength and color. Undo brings the old ones back. Other light stays as it is.")
                        .accessibilityIdentifier("macpoly.lightMix.apply")
                }
                .controlSize(.regular)
            }
            Button { dismiss() } label: { Text("Done").frame(maxWidth: .infinity) }.buttonStyle(.studioPrimary).controlSize(.large).keyboardShortcut(.cancelAction)
        }
        .padding(14)
    }

    private func render() {
        let request = QuickRenderRequest(editor: editor, useCamera: true, supportsTracing: true)
        let settings = request.key.settings
        session.render(request, scale: isFullSize ? 1 : min(1, 960 / Double(max(settings.width, settings.height))))
    }

    private func apply() {
        do {
            guard let command = try LightMix.command(for: session.mixes, in: editor.committedSnapshot) else {
                dismiss()
                return
            }
            if editor.commit(command) { dismiss() }
        } catch { session.say(error.localizedDescription) }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.title = "Save the Mixed Picture"
        panel.allowedContentTypes = [.png, UTType(filenameExtension: "exr") ?? .image]
        panel.nameFieldStringValue = "\(editor.committedSnapshot.name) mix.png"
        if panel.runModal() == .OK, let url = panel.url { session.save(to: url) }
    }
}
