import PolyCore
import SwiftUI

/// Your own Realistic qualities, kept on this Mac for every project.
@MainActor
enum RealisticPresetStore {
    static let key = "macpoly.render.realisticPresets"
    static let chosenKey = "macpoly.render.chosenRealisticPreset"
    static var own: [RealisticPreset] {
        get {
            UserPreferences.shared.defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([RealisticPreset].self, from: $0) } ?? []
        }
        set { UserPreferences.shared.defaults.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    static func choose(_ preset: RealisticPreset) { UserPreferences.shared.defaults.set(preset.name, forKey: chosenKey) }

    /// Saves under a name of your choice. A built-in name gets a number, and your own name is replaced.
    static func save(_ name: String, _ settings: PathTracerSettings) {
        let wanted = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return }
        let taken = RealisticPreset.builtIn.contains { $0.name.caseInsensitiveCompare(wanted) == .orderedSame }
        let preset = RealisticPreset(name: taken ? wanted + " 2" : wanted, from: settings)
        own = own.filter { $0.name != preset.name } + [preset]
        choose(preset)
    }
}

/// Draft, Good, Final or your own, with a menu to keep the present settings.
struct RealisticPresetPicker: View {
    @Bindable var editor: DocumentEditorState
    @State private var own = RealisticPresetStore.own
    @AppStorage(RealisticPresetStore.chosenKey, store: UserPreferences.shared.defaults) private var chosen = ""
    @State private var naming = false
    @State private var name = ""

    private var all: [RealisticPreset] { RealisticPreset.builtIn + own }
    private var current: String { RealisticPreset.shown(for: editor.pathTracerSettings, in: all, chosen: chosen)?.name ?? "" }

    var body: some View {
        HStack(spacing: 6) {
            Text("Level").frame(width: 72, alignment: .leading).accessibilityHidden(true)
            Picker("Realistic quality", selection: Binding(get: { current }, set: { name in
                guard let preset = all.first(where: { $0.name == name }) else { return }
                RealisticPresetStore.choose(preset)
                editor.pathTracerSettings = preset.applied(to: editor.pathTracerSettings)
            })) {
                Text("Draft, fast").tag("Draft")
                Text("Good").tag("Good")
                Text("Final, slow").tag("Final")
                if !own.isEmpty {
                    Divider()
                    ForEach(own) { Text($0.name).tag($0.name) }
                }
                if current.isEmpty { Text("Custom").tag("") }
            }
            .labelsHidden()
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("macpoly.render.realisticPreset")
            Menu {
                Button("Save as My Quality…") { name = ""; naming = true }
                if !own.isEmpty {
                    Divider()
                    ForEach(own) { mine in
                        Button("Delete “\(mine.name)”", role: .destructive) {
                            RealisticPresetStore.own = own.filter { $0.name != mine.name }
                            own = RealisticPresetStore.own
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Quality Options")
            .accessibilityIdentifier("macpoly.render.realisticPresetMenu")
        }
        .alert("Save as My Quality", isPresented: $naming) {
            TextField("Name", text: $name)
            Button("Save") {
                RealisticPresetStore.save(name, editor.pathTracerSettings)
                own = RealisticPresetStore.own
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Keeps the passes, light bounces and grain clean-up for all your projects.")
        }
    }
}
