import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PolyCore

struct FilmSettingsView: View {
    @Bindable var editor: DocumentEditorState

    @State private var showingGraph = false

    var body: some View {
        Group {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Real-world light units", isOn: Binding(
                    get: { editor.snapshot.calibratedLighting },
                    set: { _ = editor.commit(.setCalibratedLighting($0)) }))
                Text(editor.snapshot.calibratedLighting
                     ? "Directional lights use W/m². Point, spot and area lights use watts."
                     : "Lights use simple brightness values.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Realistic surfaces", isOn: Binding(
                    get: { editor.snapshot.realisticSurfaces || editor.snapshot.calibratedLighting },
                    set: { _ = editor.commit(.setRealisticSurfaces($0)) }))
                    .disabled(editor.snapshot.calibratedLighting)
                Text(editor.snapshot.calibratedLighting
                     ? "Always on with real-world light units."
                     : "Metal, cloth and glass reflect as much light as real ones in final pictures. The live view always shows them this way. Turn it off to keep the look of an older project.")
                    .font(.caption).foregroundStyle(.secondary)
                if let film = editor.snapshot.filmColor {
                    Text("\(film.display) · \(film.view) · \(film.workingSpace)").font(.callout)
                    Stepper("Exposure \(film.exposure, specifier: "%.2f") EV", value: Binding(
                        get: { film.exposure },
                        set: { value in
                            var updated = film
                            updated.exposure = value
                            _ = editor.commit(.setFilmColor(updated))
                        }), in: -32...32, step: 0.25)
                    Text("OCIO \(film.configDigest.prefix(16)) · \(film.dimension)³ LUT")
                        .font(.caption.monospaced()).textSelection(.enabled)
                } else {
                    Text("Color: standard").font(.callout)
                }
                HStack {
                    Button("Load Color Profile…", action: load)
                    if editor.snapshot.filmColor != nil {
                        Button("Use Standard Color") { _ = editor.commit(.setFilmColor(nil)) }
                    }
                }
                Button("Compositor…") { showingGraph = true }
                    .sheet(isPresented: $showingGraph) { CompositeStudio(editor: editor) }
                Text("Renders use the color profile saved in the project. EXR files keep the raw light values.")
                    .font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }

    private func load() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = "Choose an OCIO display profile compiled with Scripts/Parity/film_color.py."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let film = try FilmColorConfiguration.load(from:url)
            _ = editor.commit(.setFilmColor(film))
        } catch {
            editor.reportTransientError("Could not load the display profile. \(error.localizedDescription)")
        }
    }
}
