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
                DrawFigureButton(action: drawFigure)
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
            } label: {
                Button { if open.contains(group.title) { open.remove(group.title) } else { open.insert(group.title) } } label: {
                    Text(group.title).font(.system(size: 12, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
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
        AnimeSettingRow(setting: setting, value: look[keyPath: setting.path]) { value in update { $0[keyPath: setting.path] = value } }
            .help(setting.help)
    }
}

/// A slider with its number beside it. The number can be typed too.
private struct AnimeSettingRow: View {
    let setting: AnimeLook.Setting
    let value: Double
    let change: @MainActor (Double) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text(setting.title).font(.system(size: 12)).frame(width: 84, alignment: .leading).lineLimit(1)
            Slider(value: Binding(get: { setting.position(value) }, set: { change(setting.value(at: $0)) }), in: 0...1)
                .controlSize(.small)
                .accessibilityLabel(setting.title)
                .accessibilityValue(setting.shown(value))
                .accessibilityIdentifier("macpoly.materials.anime.\(setting.key)")
            TextField(setting.title, text: $text)
                .textFieldStyle(.plain).labelsHidden().multilineTextAlignment(.trailing)
                .font(.system(size: 11.5).monospacedDigit())
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(.primary.opacity(focused ? 0.12 : 0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .frame(width: 60)
                .focused($focused)
                .onSubmit(send)
                .accessibilityLabel("\(setting.title), number")
                .accessibilityIdentifier("macpoly.materials.anime.\(setting.key).number")
        }
        .onAppear { text = setting.shown(value) }
        .onChange(of: value) { text = setting.shown(value) }
        .onChange(of: focused) { if !focused { send() } }
    }

    private func send() {
        if text != setting.shown(value), let typed = setting.typed(text), typed != value { change(typed) }
        // What cannot be read goes back to the present value. A new value writes itself when it arrives.
        else { text = setting.shown(value) }
    }
}

/// Draws a whole character as in a hand-drawn film.
struct DrawFigureButton: View {
    var identifier = "macpoly.materials.anime.figure"
    let action: @MainActor () -> Void

    var body: some View {
        Button(action: action) { Label("Draw Whole Character", systemImage: "paintbrush.pointed").frame(maxWidth: .infinity) }
            .help("Gives skin, eyes, hair, clothes and gear of the chosen character the look that fits each of them. Your colors stay, and parts that are drawn already keep their settings.")
            .accessibilityIdentifier(identifier)
    }
}

extension DocumentEditorState {
    /// Whether the active object is a character with bones.
    var hasActiveFigure: Bool { activeObject?.kind.meshData?.skinBinding.map { snapshot.skeletons[$0.skeletonID] != nil } ?? false }

    /// Draws everything that belongs to the chosen objects.
    func drawChosenFigure() {
        do {
            let figure = AnimeFigure(of: selection.selectedObjectIDs, in: snapshot)
            if let command = try snapshot.animeFigureCommand(figure), !commit(command) { return }
            statusBannerMessage = figure.summary
        } catch { reportTransientError(error.localizedDescription) }
    }
}
