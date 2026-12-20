import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PolyCore

struct FilmSettingsView: View {
    @Bindable var editor: DocumentEditorState

    @State private var showingGraph = false

    var body: some View {
        GroupBox("Lighting and film") {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Physical lighting units", isOn: Binding(
                    get: { editor.snapshot.calibratedLighting },
                    set: { _ = editor.commit(.setCalibratedLighting($0)) }))
                Text(editor.snapshot.calibratedLighting
                     ? "Directional lights use W/m². Point, spot and area lights use watts."
                     : "Keep the original light intensities for legacy projects.")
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
                    Text("Legacy display transform").font(.callout)
                }
                HStack {
                    Button("Load display profile…", action: load)
                    if editor.snapshot.filmColor != nil {
                        Button("Use legacy view") { _ = editor.commit(.setFilmColor(nil)) }
                    }
                }
                Button("Linear compositor…") { showingGraph = true }
                    .sheet(isPresented: $showingGraph) { CompositeStudio(editor: editor) }
                Text("Final renders use the embedded display profile. EXR data stays scene-linear.")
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
