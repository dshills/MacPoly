import PolyCore
import SwiftUI

/// Switches a material to the look of a hand-drawn film and sets its tones and lines.
struct AnimeLookSection: View {
    let material: MaterialResource
    /// Draws everything that belongs to the chosen character. Nil when no object is chosen.
    var drawFigure: (@MainActor () -> Void)?
    let change: @MainActor (MaterialResource) -> Void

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
        ForEach(AnimeLook.tints.indices, id: \.self) { index in
            let tint = AnimeLook.tints[index]
            ColorPicker(tint.title, selection: Binding(
                get: { Color(linear: look[keyPath: tint.path]) },
                set: { color in
                    let rgb = color.linearRGB
                    update { $0[keyPath: tint.path] = SIMD3(rgb.x, rgb.y, rgb.z).clamped(lowerBound: .zero, upperBound: .one) }
                }), supportsOpacity: false)
                .help(tint.help)
        }
        Picker("Shine", selection: Binding(get: { look.shine }, set: { value in update { $0.shine = value } })) {
            Text("None").tag(AnimeLook.Shine.none)
            Text("Spot").tag(AnimeLook.Shine.spot)
            Text("Hair Band").tag(AnimeLook.Shine.band)
            Text("Metal").tag(AnimeLook.Shine.metal)
        }
        ForEach(AnimeLook.settings.filter { look.shine != .none || !$0.key.hasPrefix("shine") }, id: \.key) { setting in
            StudioSlider(title: setting.title, value: look[keyPath: setting.path], range: setting.key == "foldSize" ? 0.001...0.2 : setting.meters ? 0...100 : setting.range,
                         format: { setting.key == "foldSize" ? String(format: "%.1f cm", $0 * 100) : setting.meters ? ($0 > 0 ? String(format: "%.0f m", $0) : "Never") : "\(Int(($0 * 100).rounded()))%" }) { value in update { $0[keyPath: setting.path] = value } }
                .help(setting.help)
                .accessibilityIdentifier("macpoly.materials.anime.\(setting.key)")
        }
        ForEach(AnimeLook.switches, id: \.key) { mark in
            Toggle(mark.title, isOn: Binding(get: { look[keyPath: mark.path] }, set: { on in update { $0[keyPath: mark.path] = on } }))
                .help(mark.help)
                .accessibilityIdentifier("macpoly.materials.anime.\(mark.key)")
        }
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
