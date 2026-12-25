import PolyCore
import PolyEvaluation
import simd
import SwiftUI

/// The settings of one light. The picture at the top shows what they do before anything is rendered.
struct LightSection: View {
    let editor: DocumentEditorState
    let object: SceneObject
    let light: LightData
    @Environment(\.shared) private var shared

    private enum Kind: Hashable { case sun, point, spot, area }
    private var kind: Kind {
        switch light.kind { case .directional: .sun; case .point: .point; case .spot: .spot; case .area: .area }
    }

    var body: some View {
        StudioSection("Light", systemImage: "sun.max", open: true) {
            LightPicture(light: light).frame(height: 92)
            StudioSegments(items: [
                .init(value: Kind.sun, title: "Sun", systemImage: nil, help: "Far away. Lights everything from one direction."),
                .init(value: .point, title: "Point", systemImage: nil, help: "Shines in every direction, like a bulb."),
                .init(value: .spot, title: "Spot", systemImage: nil, help: "Shines in a cone, like a stage light."),
                .init(value: .area, title: "Area", systemImage: nil, help: "A glowing panel, like a window or softbox.")
            ], selection: kind, fill: true, choose: setKind).shared("kind", type: true)
            brightness
            Divider()
            color
            Divider()
            shadows
            if case .spot(let inner, let outer) = light.kind { cone(inner, outer) }
            if kind != .sun { reach }
            if kind != .sun { LightPatternRow(editor: editor, object: object, light: light).shared("shaping.pattern") }
            Divider()
            LightReachRow(editor: editor, object: object, light: light) { reach in edit { $0.shaping.reach = reach } }.shared("shaping.reach")
            LightGroupRow(editor: editor, group: light.shaping.group) { name in edit { $0.shaping.group = name } }.shared("shaping.group")
        }
    }

    private func edit(_ change: (inout LightData) -> Void) {
        var next = light
        change(&next)
        guard next != light else { return }
        editor.sharing.change(.updateLight(objectID: object.id, light: next), in: editor)
    }

    private func setKind(_ next: Kind) {
        guard next != kind else { return }
        edit {
            switch next {
            case .sun: $0.kind = .directional
            case .point: $0.kind = .point
            case .spot: $0.kind = .spot(innerConeDegrees: 20, outerConeDegrees: 35)
            case .area: $0.kind = .area(width: 2, height: 1.5)
            }
        }
    }

    // MARK: Brightness

    @ViewBuilder private var brightness: some View {
        let top = max(100, light.intensity)
        // Equal steps on the slider look like equal steps in brightness.
        StudioSlider(title: "Brightness", value: (light.intensity / top).squareRoot(), range: 0...1, dragging: shared.drag, format: { _ in Self.short(light.intensity) }) { value in
            edit { $0.intensity = value * value * top }
        }
        .help(kind == .sun ? "Strength of the sun, in lux" : "Strength of the light, in candela")
        .accessibilityIdentifier("macpoly.light.brightness")
        .shared("intensity")
        StudioSlider(title: "Exposure", value: light.shaping.exposureStops, range: -6...6, dragging: shared.drag, format: { abs($0) < 0.05 ? "0" : String(format: "%+.1f", $0) }) { value in
            edit { $0.shaping.exposureStops = abs(value) < 0.05 ? 0 : value }
        }
        .help("Each step up doubles the light. Each step down halves it.")
        .accessibilityIdentifier("macpoly.light.exposure")
        .shared("shaping.exposureStops")
    }

    // MARK: Color

    private static let warmths: [(title: String, kelvin: Double)] = [("Candle", 1900), ("Bulb", 2700), ("Studio", 5000), ("Daylight", 6500), ("Shade", 8000)]

    @ViewBuilder private var color: some View {
        ColorPicker("Color", selection: Binding(get: { Color(linear: light.color) }, set: { value in
            let rgb = value.linearRGB
            edit { $0.color = simd_clamp(rgb, .zero, SIMD3(1, 1, 1)) }
        }), supportsOpacity: false)
        .font(.system(size: 12))
        .accessibilityIdentifier("macpoly.light.color")
        .shared("color")
        let kelvin = light.shaping.temperatureKelvin
        StudioSlider(title: "Warmth", value: 1e6 / (kelvin ?? LightShaping.neutralKelvin), range: 1e6 / 12_000...1e6 / 1700, dragging: shared.drag,
                     format: { _ in kelvin.map { "\(Int($0.rounded())) K" } ?? "Off" }) { value in
            edit { $0.shaping.temperatureKelvin = (1e6 / value / 50).rounded() * 50 }
        }
        .help("Warm to the right, cool to the left. 6,500 K leaves the color as it is.")
        .accessibilityIdentifier("macpoly.light.warmth")
        .shared("shaping.temperatureKelvin")
        HStack(spacing: 5) {
            ForEach(Self.warmths, id: \.kelvin) { item in
                let chosen = kelvin == item.kelvin
                Button { edit { $0.shaping.temperatureKelvin = chosen ? nil : item.kelvin } } label: {
                    VStack(spacing: 3) {
                        Circle().fill(Color(linear: LightPicture.shown(LightShaping.tint(kelvin: item.kelvin))))
                            .overlay(Circle().strokeBorder(chosen ? Color.accentColor : Color.primary.opacity(0.18), lineWidth: chosen ? 2 : 1))
                            .frame(width: 20, height: 20)
                        Text(item.title).font(.system(size: 10)).foregroundStyle(chosen ? .primary : .secondary).lineLimit(1).fixedSize()
                    }
                    .frame(maxWidth: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(chosen ? "Turn warmth off" : "\(Int(item.kelvin)) K")
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
    }

    // MARK: Shadows

    @ViewBuilder private var shadows: some View {
        Toggle("Shadows", isOn: Binding(get: { light.castsShadows }, set: { on in edit { $0.castsShadows = on } }))
            .toggleStyle(.switch).controlSize(.small).font(.system(size: 12))
            .shared("castsShadows")
        switch light.kind {
        case .directional:
            size("Softness", light.shaping.sunAngleDegrees, 0.05, 30, { $0 == 0 ? "Hard" : String(format: "%.1f°", $0) }) { $0.shaping.sunAngleDegrees = $1 }
                .help("How wide the sun looks in the sky. The real sun is about half a degree. Haze makes it wider.")
                .shared("shaping.sunAngleDegrees")
        case .point, .spot:
            size("Softness", light.shaping.sourceRadius * 2, 0.01, 4, { $0 == 0 ? "Hard" : Self.length($0) }) { $0.shaping.sourceRadius = $1 / 2 }
                .help("How wide the light itself is. Larger lights give softer shadows.")
                .shared("shaping.sourceRadius")
        case .area(let width, let height):
            size("Width", width, 0.05, 20, Self.length, hard: false) { $0.kind = .area(width: $1, height: height) }.shared("kind.area.width")
            size("Height", height, 0.05, 20, Self.length, hard: false) { $0.kind = .area(width: width, height: $1) }.shared("kind.area.height")
            StudioSegments(items: [
                .init(value: LightOutline.rectangle, title: "Rectangle", systemImage: "rectangle"),
                .init(value: .ellipse, title: "Round", systemImage: "circle")
            ], selection: light.shaping.outline, fill: true) { outline in edit { $0.shaping.outline = outline } }.shared("shaping.outline")
            StudioHint("A larger panel gives softer shadows.")
        }
    }

    /// Small sizes need the most precision, so the slider moves in equal ratios. The far left is zero when `hard`.
    private func size(_ title: String, _ value: Double, _ low: Double, _ high: Double, _ format: @escaping (Double) -> String, hard: Bool = true,
                      change: @escaping (inout LightData, Double) -> Void) -> some View {
        StudioSlider(title: title, value: value < low ? 0 : log(min(value, high) / low) / log(high / low) * 0.98 + 0.02, range: 0...1, dragging: shared.drag, format: { _ in format(value) }) { place in
            edit { change(&$0, place < 0.02 ? (hard ? 0 : low) : low * pow(high / low, (place - 0.02) / 0.98)) }
        }
        .accessibilityIdentifier("macpoly.light.\(title.lowercased())")
    }

    @ViewBuilder private func cone(_ inner: Double, _ outer: Double) -> some View {
        StudioSlider(title: "Cone", value: outer, range: 2...89, dragging: shared.drag, format: { "\(Int($0.rounded()))°" }) { value in
            edit { $0.kind = .spot(innerConeDegrees: outer > 0 ? min(inner / outer * value, value) : 0, outerConeDegrees: value) }
        }
        .shared("kind.spot.outerConeDegrees")
        StudioSlider(title: "Edge fade", value: outer > 0 ? 1 - inner / outer : 0, range: 0...1, dragging: shared.drag, format: { "\(Int(($0 * 100).rounded()))%" }) { value in
            edit { $0.kind = .spot(innerConeDegrees: outer * (1 - value), outerConeDegrees: outer) }
        }
        .shared("kind.spot.innerConeDegrees")
    }

    /// The far right is no limit.
    private var reach: some View {
        let low = 0.2, high = 100.0
        return StudioSlider(title: "Reach", value: light.range.map { log(min(max($0, low), high) / low) / log(high / low) * 0.97 } ?? 1, range: 0...1, dragging: shared.drag,
                            format: { _ in light.range.map(Self.length) ?? "No limit" }) { place in
            edit { $0.range = place > 0.985 ? nil : LightHandleLayout.tidy(low * pow(high / low, min(1, place / 0.97))) }
        }
        .help("Fades the light out at this distance. Real lights have no limit.")
        .accessibilityIdentifier("macpoly.light.reachDistance")
        .shared("range")
    }

    static func length(_ meters: Double) -> String {
        meters < 1 ? String(format: meters < 0.1 ? "%.1f cm" : "%.0f cm", meters * 100) : String(format: "%.2f m", meters)
    }

    private static func short(_ value: Double) -> String {
        value >= 10_000 ? String(format: "%.0fk", value / 1000) : String(format: value < 10 ? "%.2f" : "%.0f", value)
    }
}

/// A ball on a floor in this light. A sketch, not a render, so it follows every slider at once.
struct LightPicture: View {
    let light: LightData

    /// Fits a tint into what a screen can show.
    static func shown(_ rgb: SIMD3<Double>) -> SIMD3<Double> { rgb / max(1, rgb.max()) }

    /// 0 is a hard shadow and 1 the softest one.
    private var softness: Double {
        func place(_ value: Double, _ high: Double) -> Double { value <= 0 ? 0 : min(1, pow(value / high, 0.45)) }
        switch light.kind {
        case .directional: return place(light.shaping.sunAngleDegrees, 30)
        case .point, .spot: return place(light.shaping.sourceRadius * 2, 4)
        case .area(let width, let height): return place(max(width, height), 8)
        }
    }

    var body: some View {
        let color = Color(linear: Self.shown(light.effectiveColor))
        let level = 0.35 + 0.65 * (1 - exp(-light.effectiveIntensity / 12))
        Canvas { context, size in
            let floor = size.height * 0.74, radius = size.height * 0.25
            let ball = CGPoint(x: size.width * 0.46, y: floor - radius * 0.82)
            let lamp = CGPoint(x: size.width * 0.16, y: size.height * 0.14)
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.09)))
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(
                Gradient(colors: [color.opacity(0.62 * level), color.opacity(0.10 * level)]), center: CGPoint(x: ball.x, y: floor), startRadius: 0, endRadius: size.width * 0.62))
            if light.castsShadows {
                context.drawLayer { layer in
                    layer.addFilter(.blur(radius: 0.6 + softness * radius * 0.62))
                    let shadow = CGRect(x: ball.x - radius * 0.35, y: floor - radius * 0.24, width: radius * 3.1, height: radius * 0.62)
                    layer.fill(Path(ellipseIn: shadow), with: .color(.black.opacity(0.80 - softness * 0.32)))
                }
            }
            let circle = CGRect(x: ball.x - radius, y: ball.y - radius, width: radius * 2, height: radius * 2)
            context.fill(Path(ellipseIn: circle), with: .radialGradient(
                Gradient(stops: [.init(color: color.opacity(level), location: 0), .init(color: color.opacity(0.55 * level), location: 0.45), .init(color: Color(white: 0.05), location: 1)]),
                center: CGPoint(x: ball.x - radius * 0.42, y: ball.y - radius * 0.46), startRadius: 0, endRadius: radius * (1.65 + softness * 0.25)))
            context.drawLayer { layer in
                layer.addFilter(.blur(radius: 5 + softness * 5))
                let glow = 7 + softness * 9
                layer.fill(Path(ellipseIn: CGRect(x: lamp.x - glow, y: lamp.y - glow, width: glow * 2, height: glow * 2)), with: .color(color.opacity(level)))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityLabel(softness < 0.05 ? "Hard shadows" : softness < 0.5 ? "Slightly soft shadows" : "Soft shadows")
    }
}

/// Chooses what the light falls on.
private struct LightReachRow: View {
    let editor: DocumentEditorState
    let object: SceneObject
    let light: LightData
    let change: (LightReach) -> Void
    @State private var isChoosing = false
    @State private var search = ""

    private enum Mode: Hashable { case everything, only, except }
    private var mode: Mode { switch light.shaping.reach { case .everything: .everything; case .only: .only; case .except: .except } }

    var body: some View {
        HStack(spacing: 8) {
            Text("Falls on").font(.system(size: 12)).frame(width: 84, alignment: .leading)
            Button(title) { isChoosing = true }
                .controlSize(.small)
                .popover(isPresented: $isChoosing, arrowEdge: .leading) { chooser }
                .accessibilityIdentifier("macpoly.light.reach")
            Spacer(minLength: 0)
        }
        .help("Leave objects out of this light, or light only some of them")
    }

    private var title: String {
        let ids = light.shaping.reach.objects
        let what = ids.count == 1 ? editor.snapshot.objects[ids[0]]?.name ?? "1 object" : "\(ids.count) objects"
        switch mode {
        case .everything: return "Everything"
        case .only: return ids.isEmpty ? "Nothing" : "Only \(what)"
        case .except: return "All but \(what)"
        }
    }

    private var chooser: some View {
        let chosen = Set(light.shaping.reach.objects)
        let candidates = editor.snapshot.objectOrder.compactMap { editor.snapshot.objects[$0] }
            .filter { $0.kind.meshData != nil && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }
        return StudioPanelFrame("What \(object.name) Lights", width: 300) {
            StudioSegments(items: [
                .init(value: Mode.everything, title: "Everything", systemImage: nil), .init(value: .only, title: "Only", systemImage: nil),
                .init(value: .except, title: "All But", systemImage: nil)
            ], selection: mode, fill: true, choose: choose)
            if mode != .everything {
                StudioSearchField(prompt: "Find an object", text: $search)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(candidates) { item in
                            Toggle(item.name, isOn: Binding(get: { chosen.contains(item.id) }, set: { on in
                                let ids = Array(on ? chosen.union([item.id]) : chosen.subtracting([item.id])).sorted()
                                change(mode == .only ? .only(ids) : ids.isEmpty ? .everything : .except(ids))
                            }))
                            .font(.system(size: 12))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 200)
                if candidates.isEmpty { StudioHint(search.isEmpty ? "Add an object to the scene first." : "No object has that name.") }
            }
        }
    }

    private func choose(_ next: Mode) {
        guard next != mode else { return }
        var ids = light.shaping.reach.objects
        // Switching to a list starts from what is there, so the picture does not go dark by surprise.
        if ids.isEmpty { ids = editor.snapshot.objectOrder.filter { editor.snapshot.objects[$0]?.kind.meshData != nil } }
        switch next {
        case .everything: change(.everything)
        case .only: change(.only(ids.sorted()))
        case .except: change(.except(Array(ids.prefix(1))))
        }
    }
}

/// Lights with the same name are mixed together after rendering.
private struct LightGroupRow: View {
    let editor: DocumentEditorState
    let group: String?
    let change: (String?) -> Void
    @State private var draft = ""

    var body: some View {
        let names = Set(editor.snapshot.objects.values.compactMap { $0.kind.lightData?.shaping.group }).sorted()
        HStack(spacing: 8) {
            Text("Group").font(.system(size: 12)).frame(width: 84, alignment: .leading)
            TextField("None", text: $draft).textFieldStyle(.roundedBorder).controlSize(.small)
                .onSubmit(apply)
                .accessibilityIdentifier("macpoly.light.group")
            Menu {
                Button("None") { change(nil) }
                ForEach(names, id: \.self) { name in Button(name) { change(name) } }
            } label: { Image(systemName: "chevron.up.chevron.down") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Choose a light group")
        }
        .help("Change the strength and color of a whole group after rendering")
        .onAppear { draft = group ?? "" }
        .onChange(of: group) { draft = group ?? "" }
    }

    private func apply() {
        let name = String(draft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(LightShaping.groupLengthLimit))
        change(name.isEmpty ? nil : name)
    }
}
