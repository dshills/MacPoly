import AppKit
import PolyCore
import PolyExchange
import SwiftUI
import UniformTypeIdentifiers

struct SplatStudioView: View {
    let source: SPZSource
    @Environment(\.dismiss) private var dismiss
    @State private var yaw = 0.0
    @State private var pitch = 15.0
    @State private var zoom = 1.0
    @State private var width = 768
    @State private var image: CGImage?
    @State private var raster: SplatPreview?
    @State private var failure: String?
    @State private var active: Task<Void, Never>?
    @State private var serial = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Gaussian Splats").font(.title2.bold())
                Spacer()
                Text("SPZ v\(source.info.version) · \(source.info.count) points · SH \(source.info.degree)")
                    .foregroundStyle(.secondary)
            }
            ZStack {
                Color(white: 0.1)
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                }
                if active != nil { ProgressView().padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10)) }
            }
            .frame(width: 720, height: 405).clipShape(RoundedRectangle(cornerRadius: 6))
            Text("This view uses the original splats in object space. The viewport and regular renders use an opaque overview mesh.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                control("Yaw", $yaw, -180...180)
                control("Pitch", $pitch, -89...89)
                control("Zoom", $zoom, 0.05...6)
            }
            if let failure { Text(failure).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Picker("Width", selection: $width) {
                    ForEach([512, 768, 1280, 1920], id: \.self) { Text("\($0) px").tag($0) }
                }.frame(width: 148).onChange(of: width) { render() }
                Button("Reset") { yaw = 0; pitch = 15; zoom = 1; render() }
                Spacer()
                Button("Extract SPZ…") { save(original: true) }
                Button("Save PNG…") { save(original: false) }.disabled(raster == nil || active != nil)
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(20)
            .onAppear { render() }.onDisappear { active?.cancel() }
            .accessibilityIdentifier("macpoly.splat.studio")
    }

    private func control(_ name: String, _ value: Binding<Double>, _ bounds: ClosedRange<Double>) -> some View {
        HStack {
            Slider(value: value, in: bounds) { Text(name) } onEditingChanged: { if !$0 { render() } }
            TextField(name, value: value, format: .number.precision(.fractionLength(0...2)))
                .frame(width: 54).onSubmit { render() }.accessibilityLabel(name)
        }
    }

    private func render() {
        active?.cancel()
        serial += 1
        let id = serial
        failure = nil
        raster = nil
        let task = Task.detached { [source, width, yaw, pitch, zoom] in
            try SplatPreview(cloud: source.cloud(), width: width, height: width * 9 / 16,
                             yaw: Float(yaw), pitch: Float(pitch), zoom: Float(zoom))
        }
        active = Task {
            defer { if id == serial { active = nil } }
            do {
                let output = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
                guard id == serial else { return }
                image = try output.image()
                raster = output
            } catch {
                if id == serial && !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }

    private func save(original: Bool) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [original ? (UTType(filenameExtension: "spz") ?? .data) : .png]
        panel.nameFieldStringValue = original ? "Original.spz" : "Splats.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            if original { try source.packed.write(to: url, options: .atomic) }
            else { try raster?.writePNG(to: url, overwrite: true) }
        } catch { failure = error.localizedDescription }
    }
}
