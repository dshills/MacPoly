import PolyCore
import SwiftUI

/// The drawn styles, each with a picture.
struct DrawnHairTiles: View {
    let chosen: LayeredCut?
    let choose: (LayeredCut) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            StudioCaption("Drawn in Layers")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                ForEach(LayeredCut.allCases) { cut in
                    StudioTile(title: cut.title, key: "hair.drawn.\(cut.rawValue)", symbol: "comb", height: 78, chosen: chosen == cut, help: "Give the character \(cut.title.lowercased()) hair, in layers of pointed locks") {
                        .scene {
                            var body = CharacterBody(.realistic)
                            body.detail = .medium
                            return try HairSample.scene(body) { scene, id in
                                var style = try scene.drawnStyle(cut, on: id)
                                style.color = [0.90, 0.60, 0.22]
                                return style
                            }
                        }
                    } action: { choose(cut) }
                    .accessibilityIdentifier("macpoly.hair.drawn.\(cut.rawValue)")
                }
            }
        }
    }
}

/// The layers of drawn hair. One is chosen, and its settings show below the list.
struct HairLayerList: View {
    typealias Change = (inout [HairLayer]?) -> Void
    let layers: [HairLayer]
    let dragging: @MainActor (Bool) -> Void
    let change: (@escaping Change) -> Void
    @State private var picked: HairLayer.ID?
    @State private var renamed = ""
    @FocusState private var isNaming: Bool
    @Environment(\.studioColors) private var colors

    private var layer: HairLayer? { layers.first { $0.id == picked } ?? layers.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                StudioCaption("Layers")
                Spacer()
                add
            }
            VStack(spacing: 2) { ForEach(layers) { row($0) } }
            if let layer { settings(layer) }
        }
        .accessibilityIdentifier("macpoly.hair.layers")
    }

    private var add: some View {
        Menu {
            Section("New Layer Like") { ForEach(layers) { from in Button(from.name) { copy(from) } } }
        } label: { Label("Add Layer", systemImage: "plus") }
            .menuStyle(.borderlessButton).fixedSize().controlSize(.small)
            .disabled(layers.count >= HairStyle.mostLayers)
            .help("Add a layer that starts like one of these").accessibilityIdentifier("macpoly.hair.layer.add")
    }

    private func row(_ item: HairLayer) -> some View {
        let isPicked = item.id == layer?.id
        return HStack(spacing: 6) {
            Button { picked = item.id } label: {
                HStack(spacing: 6) {
                    Image(systemName: item.kind == .braid ? "point.topleft.down.to.point.bottomright.curvepath" : "line.3.horizontal.decrease").font(.system(size: 11)).frame(width: 16)
                    Text(item.name).font(.system(size: 12, weight: isPicked ? .semibold : .regular)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(isPicked ? colors.onAccent : Color.primary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel(item.name).accessibilityValue(item.kind.title).accessibilityAddTraits(isPicked ? .isSelected : [])
            .accessibilityIdentifier("macpoly.hair.layer.\(item.name)")
            if isPicked {
                Button { copy(item) } label: { Image(systemName: "plus.square.on.square") }
                    .disabled(layers.count >= HairStyle.mostLayers).help("Duplicate \(item.name)").accessibilityLabel("Duplicate \(item.name)").accessibilityIdentifier("macpoly.hair.layer.duplicate")
                Button { remove(item) } label: { Image(systemName: "trash") }
                    .disabled(layers.count < 2).help(layers.count < 2 ? "Hair keeps at least one layer" : "Remove \(item.name)")
                    .accessibilityLabel("Remove \(item.name)").accessibilityIdentifier("macpoly.hair.layer.remove")
            }
        }
        .buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(isPicked ? colors.onAccent : Color.primary)
        .padding(.horizontal, 8).frame(height: 26)
        .background(isPicked ? colors.accent : Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    @ViewBuilder private func settings(_ layer: HairLayer) -> some View {
        HStack(spacing: 8) {
            Text("Name").font(.system(size: 12)).frame(width: 84, alignment: .leading)
            TextField("Name", text: $renamed).textFieldStyle(.roundedBorder).controlSize(.small).focused($isNaming).labelsHidden()
                .onSubmit { rename(layer) }.accessibilityLabel("Name of the layer").accessibilityIdentifier("macpoly.hair.layer.name")
        }
        .onAppear { renamed = layer.name }
        .onChange(of: layer.id) { renamed = layer.name }
        .onChange(of: layer.name) { renamed = layer.name }
        .onChange(of: isNaming) { if !isNaming { rename(layer) } }
        // Guides are dragged in the view from here, once that tool exists.
        ForEach(layer.settings) { setting in
            StudioSlider(title: setting.title, value: setting.get(layer), range: setting.range, dragging: dragging, format: { text($0, setting) }) { value in
                edit(layer) { try? setting.set(setting.isWhole ? value.rounded() : value, on: &$0) }
            }
            .help(setting.words).accessibilityIdentifier("macpoly.hair.layer.\(setting.key)")
        }
        Toggle("On Both Sides", isOn: Binding(get: { layer.isMirrored }, set: { on in edit(layer) { $0.isMirrored = on } }))
            .help("Also grows on the other side of the head").accessibilityIdentifier("macpoly.hair.layer.mirrored")
        Toggle("Ribbon", isOn: Binding(get: { layer.hasRibbon }, set: { on in edit(layer) { $0.hasRibbon = on } }))
            .help(layer.kind == .braid ? "Tie the end of the braid with a ribbon and a bow" : "Tie the roots with a ribbon and a bow, as on a ponytail").accessibilityIdentifier("macpoly.hair.layer.ribbon")
    }

    private func text(_ value: Double, _ setting: HairLayerSetting) -> String {
        if setting.isWhole { return "\(Int(value.rounded()))" }
        return setting.range == 0...1 || setting.range.upperBound < 1 || setting.key == "tuft" ? "\(Int((value * 100).rounded()))%" : value.formatted(.number.precision(.fractionLength(1)))
    }

    private func edit(_ layer: HairLayer, _ set: @escaping (inout HairLayer) -> Void) {
        change { all in
            guard let at = all?.firstIndex(where: { $0.id == layer.id }) else { return }
            all?[at].change(set)
        }
    }

    private func rename(_ layer: HairLayer) {
        let wanted = renamed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty, wanted != layer.name else { return renamed = layer.name }
        edit(layer) { $0.name = String(wanted.prefix(HairLayer.longestName)) }
    }

    private func copy(_ layer: HairLayer) {
        var new = layer
        (new.id, new.name, new.seed) = (UUID(), HairStyle.freeName(layer.name, in: layers), layer.seed &+ 1)
        picked = new.id
        change { all in
            let at = all?.firstIndex { $0.id == layer.id } ?? 0
            all?.insert(new, at: at + 1)
        }
    }

    private func remove(_ layer: HairLayer) {
        picked = nil
        change { $0?.removeAll { $0.id == layer.id } }
    }
}

private extension HairLayer {
    mutating func change(_ set: (inout HairLayer) -> Void) { set(&self) }
}

private extension HairLayer.Kind {
    var title: String { self == .braid ? "Braid" : "Locks" }
}
