import PolyCore
import SwiftUI

/// Switches a material to the look of a hand-drawn film and sets its tones and lines.
struct AnimeLookSection: View {
    let material: MaterialResource
    /// Draws everything that belongs to the chosen character. Nil when no object is chosen.
    var drawFigure: (@MainActor () -> Void)?
    let change: @MainActor (MaterialResource) -> Void
    /// The groups that show their settings.
    @State var open: Set<String> = ["Shadow"]

    private func set(_ look: AnimeLook?) {
        var copy = material
        copy.anime = look
        change(copy)
    }

    private func update(_ edit: (inout AnimeLook) -> Void) {
        guard var look = material.anime else { return }
        edit(&look)
        set(look)
    }

    var body: some View {
        StudioSection("Anime Look", systemImage: "paintbrush.pointed", open: material.anime != nil) {
            Toggle("Draw with clean tones and ink lines", isOn: Binding(get: { material.anime != nil }, set: { set($0 ? AnimeLook(.cloth) : nil) }))
                .accessibilityIdentifier("macpoly.materials.anime")
            if let drawFigure {
                Button("Draw Whole Character", systemImage: "figure.stand", action: drawFigure)
                    .help("Gives skin, eyes, hair, clothes and gear of the chosen character the look that fits each of them. Your colors stay, and parts that are drawn already keep their settings.")
                    .accessibilityIdentifier("macpoly.materials.anime.figure")
            }
            if let look = material.anime { controls(look) }
        }
    }

    @ViewBuilder
    private func controls(_ look: AnimeLook) -> some View {
        Menu("Start From") {
            ForEach(AnimeLook.Preset.allCases, id: \.self) { preset in
                Button(preset.title) { set(AnimeLook(preset)) }
            }
        }
        .help("Sets everything below for this kind of surface")
        .accessibilityIdentifier("macpoly.materials.anime.preset")
        HStack {
            Text("Tones").font(.system(size: 12))
            Spacer()
            StudioSegments(items: [.init(value: 1, title: "1", systemImage: nil, help: "The plain color"),
                                   .init(value: 2, title: "2", systemImage: nil, help: "Light and shadow"),
                                   .init(value: 3, title: "3", systemImage: nil, help: "Light, shadow and a deeper accent")],
                           selection: look.tones) { value in update { $0.tones = value } }
        }
        ForEach(AnimeLook.groups, id: \.title) { group in
            DisclosureGroup(isExpanded: Binding(get: { open.contains(group.title) }, set: { if $0 { open.insert(group.title) } else { open.remove(group.title) } })) {
                VStack(alignment: .leading, spacing: 8) {
                    if group.keys.contains("shineStrength") { shine(look) }
                    ForEach(group.keys.filter(look.uses), id: \.self) { key in
                        if let tint = AnimeLook.tints.first(where: { $0.key == key }) { color(tint, look) }
                        if let setting = AnimeLook.settings.first(where: { $0.key == key }) { slider(setting, look) }
                        if let mark = AnimeLook.switches.first(where: { $0.key == key }) { toggle(mark, look) }
                    }
                }
                .padding(.top, 6)
            } label: { Text(group.title).font(.system(size: 12, weight: .medium)) }
                .help(group.help)
                .accessibilityIdentifier("macpoly.materials.anime.group.\(group.title)")
        }
    }

    private func shine(_ look: AnimeLook) -> some View {
        Picker("Shine", selection: Binding(get: { look.shine }, set: { value in update { $0.shine = value } })) {
            Text("None").tag(AnimeLook.Shine.none)
            Text("Spot").tag(AnimeLook.Shine.spot)
            Text("Hair Band").tag(AnimeLook.Shine.band)
            Text("Metal").tag(AnimeLook.Shine.metal)
        }
        .help("A spot suits leather and lacquer, a band suits hair, and metal has dark, middle and bright steps.")
    }

    private func color(_ tint: AnimeLook.Tint, _ look: AnimeLook) -> some View {
        ColorPicker(tint.title, selection: Binding(
            get: { Color(linear: look[keyPath: tint.path]) },
            set: { color in
                let rgb = color.linearRGB
                update { $0[keyPath: tint.path] = SIMD3(rgb.x, rgb.y, rgb.z).clamped(lowerBound: .zero, upperBound: .one) }
            }), supportsOpacity: false)
            .help(tint.help)
    }

    private func toggle(_ mark: AnimeLook.Switch, _ look: AnimeLook) -> some View {
        Toggle(mark.title, isOn: Binding(get: { look[keyPath: mark.path] }, set: { on in update { $0[keyPath: mark.path] = on } }))
            .help(mark.help)
            .accessibilityIdentifier("macpoly.materials.anime.\(mark.key)")
    }

    private func slider(_ setting: AnimeLook.Setting, _ look: AnimeLook) -> some View {
        let value = look[keyPath: setting.path], far = setting.key == "fade"
        // Folds are centimeters wide, flecks and worn edges millimeters. A larger size from a script still fits.
        let most = far ? 100 : setting.key.hasPrefix("speckle") || setting.key.hasPrefix("wear") ? 0.05 : 0.2
        let range = !setting.meters ? setting.range : (far ? 0 : 0.001)...max(most, value)
        return StudioSlider(title: setting.title, value: value, range: range, format: { shown in
            if !setting.meters { return "\(Int((shown * 100).rounded()))%" }
            if far { return shown > 0 ? String(format: "%.0f m", shown) : "Never" }
            return shown < 1 ? String(format: "%.1f cm", shown * 100) : String(format: "%.1f m", shown)
        }) { value in update { $0[keyPath: setting.path] = value } }
            .help(setting.help)
            .accessibilityIdentifier("macpoly.materials.anime.\(setting.key)")
    }
}

extension DocumentEditorState {
    /// Draws everything that belongs to the chosen objects.
    func drawChosenFigure() {
        do {
            if let command = try snapshot.animeFigureCommand(AnimeFigure(of: selection.selectedObjectIDs, in: snapshot)) { _ = commit(command) }
            else { statusBannerMessage = "Everything here is drawn already." }
        } catch { reportTransientError(error.localizedDescription) }
    }
}
