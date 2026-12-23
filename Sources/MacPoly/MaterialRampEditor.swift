import PolyCore
import SwiftUI

/// The stops of a Color Ramp node. Click the bar to add a stop, drag one to move it.
struct MaterialRampEditor: View {
    static let bar: CGFloat = 24

    let ramp: ShaderColorRamp
    let blend: ShaderColorRamp.Blend
    let change: @MainActor (ShaderColorRamp, MaterialNodeSession.Phase) -> Void
    @Environment(\.studioColors) private var colors
    @State private var chosen = 0
    @State private var held: (ramp: ShaderColorRamp, index: Int)?
    @FocusState private var focus: Int?
    @Environment(\.materialDeleteTarget) private var deleteTarget
    @State private var owner = UUID()

    private struct Held: Equatable { let focus: Int?, ramp: ShaderColorRamp }

    private var index: Int { min(chosen, ramp.stops.count - 1) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { box in
                let width = box.size.width
                ZStack(alignment: .topLeading) {
                    preview
                        .frame(height: Self.bar)
                        .contentShape(Rectangle())
                        .onTapGesture { point in add(at: Double(point.x / max(1, width))) }
                        .help("Click to add a color here")
                        .accessibilityElement()
                        .accessibilityLabel("Color ramp with \(ramp.stops.count) stops")
                        .accessibilityAction(named: "Add Stop") { addInWidestGap() }
                    ForEach(ramp.stops.indices, id: \.self) { i in handle(i, width: width) }
                }
                .coordinateSpace(name: "ramp")
            }
            .frame(height: Self.bar + 14)
            HStack(spacing: 6) {
                ColorPicker("Color of stop \(index + 1)", selection: Binding(get: { Color(graph: ramp.stops[index].color) }, set: recolor), supportsOpacity: true)
                    .labelsHidden().help("Color of the chosen stop")
                    .accessibilityIdentifier("macpoly.nodeEditor.ramp.color")
                TextField("Position of stop \(index + 1)", value: Binding(get: { ramp.stops[index].position * 100 }, set: { value in
                    guard value.isFinite, abs(value / 100 - ramp.stops[index].position) > 1e-6 else { return }
                    move(ramp, index, to: value / 100, phase: .done)
                }), format: .number.precision(.fractionLength(0...1)))
                    .modifier(MaterialNodeField(width: 42)).help("Position of the chosen stop, from 0 to 100")
                    .accessibilityIdentifier("macpoly.nodeEditor.ramp.position")
                Text("%").foregroundStyle(.secondary)
                Spacer(minLength: 0)
                tool("Add Stop", "plus") { addInWidestGap() }.disabled(ramp.stops.count >= ShaderColorRamp.limit)
                tool(ramp.stops.count == 1 ? "A ramp needs at least one stop" : "Remove Stop", "minus") { remove() }
                    .disabled(ramp.stops.count == 1)
                Menu {
                    Button("Space Evenly", systemImage: "arrow.left.and.right") { spread() }.disabled(ramp.stops.count < 2)
                    Button("Flip", systemImage: "arrow.left.arrow.right") { flip() }
                } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 20)
                    .help("Space evenly or flip").accessibilityLabel("More for this ramp")
            }
            .font(.system(size: 11)).controlSize(.small)
        }
        .padding(.vertical, 6)
        .onChange(of: focus) { _, new in if let new { chosen = new } }
        .onChange(of: Held(focus: focus, ramp: ramp), initial: true) { _, now in deleteTarget?.set(owner, now.focus == nil ? nil : { remove() }) }
        .onDisappear { deleteTarget?.set(owner, nil) }
        .onDisappear { if held != nil { change(ramp, .done) } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.nodeEditor.ramp")
    }

    private var preview: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        return ZStack {
            CheckerPattern()
            // Sampled, because the ramp blends in linear light and may have steps.
            Canvas { context, size in
                let count = max(2, Int(size.width))
                for i in 0..<count {
                    let color = ramp.color(at: (Double(i) + 0.5) / Double(count), blend: blend)
                    let x = size.width * CGFloat(i) / CGFloat(count)
                    context.fill(Path(CGRect(x: x, y: 0, width: size.width / CGFloat(count) + 0.6, height: size.height)), with: .color(Color(graph: color)))
                }
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.primary.opacity(0.18), lineWidth: 1))
    }

    private func handle(_ i: Int, width: CGFloat) -> some View {
        let stop = ramp.stops[i], isChosen = i == index
        return VStack(spacing: 0) {
            Rectangle().fill(isChosen ? colors.accent : Color.primary.opacity(0.55)).frame(width: isChosen ? 2 : 1, height: Self.bar - 2)
            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                .fill(Color(graph: SIMD4(stop.color.x, stop.color.y, stop.color.z, 1)))
                .overlay(RoundedRectangle(cornerRadius: 3.5, style: .continuous).strokeBorder(isChosen ? colors.accent : Color.primary.opacity(0.55), lineWidth: isChosen ? 2.5 : 1))
                .frame(width: 14, height: 14)
        }
        .frame(width: 18)
        .contentShape(Rectangle())
        .focusable()
        .focused($focus, equals: i)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { nudge(i, -0.01); return .handled }
        .onKeyPress(.rightArrow) { nudge(i, 0.01); return .handled }
        .onKeyPress(keys: [.delete, .deleteForward]) { _ in chosen = i; remove(); return .handled }
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("ramp"))
            .onChanged { drag in
                if held == nil { held = (ramp, i); chosen = i; focus = i }
                guard let held, abs(drag.translation.width) >= 1 || self.ramp != held.ramp else { return }
                move(held.ramp, held.index, to: held.ramp.stops[held.index].position + Double(drag.translation.width / max(1, width)), phase: .moving)
            }
            .onEnded { drag in
                guard let start = held else { return }
                held = nil
                if ramp != start.ramp || abs(drag.translation.width) >= 1 {
                    move(start.ramp, start.index, to: start.ramp.stops[start.index].position + Double(drag.translation.width / max(1, width)), phase: .done)
                }
            })
        .position(x: CGFloat(stop.position) * width, y: (Self.bar + 14) / 2)
        .zIndex(isChosen ? 1 : 0)
        .accessibilityElement()
        .accessibilityLabel("Stop \(i + 1) of \(ramp.stops.count)")
        .accessibilityValue("\(Int((stop.position * 100).rounded())) percent")
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { chosen = i }
        .accessibilityAdjustableAction { nudge(i, $0 == .increment ? 0.01 : -0.01) }
    }

    private func tool(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action).labelStyle(.iconOnly).buttonStyle(.borderless).frame(width: 18).help(title)
    }

    // MARK: - Changes

    /// Stops stay sorted, so a stop that passes another one gets a new number.
    private func move(_ start: ShaderColorRamp, _ i: Int, to position: Double, phase: MaterialNodeSession.Phase) {
        let (next, at) = start.moving(i, to: position)
        chosen = at
        change(next, phase)
    }

    private func nudge(_ i: Int, _ step: Double) {
        let (next, at) = ramp.moving(i, to: ramp.stops[i].position + step)
        chosen = at
        focus = at
        change(next, .streaming)
    }

    private func recolor(_ color: Color) {
        guard let color = color.graphColor, !color.isNear(ramp.stops[index].color) else { return }
        var stops = ramp.stops
        stops[index].color = color
        change(ShaderColorRamp(stops: stops), .streaming)
    }

    private func add(at x: Double) {
        guard ramp.stops.count < ShaderColorRamp.limit else { return }
        let (next, at) = ramp.adding(at: x, blend: blend)
        chosen = at
        change(next, .done)
    }

    private func addInWidestGap() {
        let edges = [0] + ramp.stops.map(\.position) + [1]
        let widest = zip(edges, edges.dropFirst()).max { $0.1 - $0.0 < $1.1 - $1.0 } ?? (0, 1)
        add(at: (widest.0 + widest.1) / 2)
    }

    private func remove() {
        guard ramp.stops.count > 1 else { return }
        var stops = ramp.stops
        stops.remove(at: index)
        chosen = max(0, index - 1)
        if focus != nil { focus = chosen }
        change(ShaderColorRamp(stops: stops), .done)
    }

    private func spread() {
        let last = Double(ramp.stops.count - 1)
        change(ShaderColorRamp(stops: ramp.stops.enumerated().map { .init(Double($0.offset) / last, $0.element.color) }), .done)
    }

    private func flip() {
        chosen = ramp.stops.count - 1 - index
        change(ShaderColorRamp(stops: ramp.stops.reversed().map { .init(1 - $0.position, $0.color) }), .done)
    }
}

extension ShaderColorRamp {
    /// The ramp with one stop somewhere else, and the new number of that stop.
    func moving(_ i: Int, to position: Double) -> (ShaderColorRamp, Int) {
        let x = min(1, max(0, position.isFinite ? position : 0))
        var all = stops
        all[i].position = x
        let at = all.indices.filter { $0 != i && (all[$0].position < x || all[$0].position == x && $0 < i) }.count
        return (ShaderColorRamp(stops: all), at)
    }

    /// A new stop takes the color that is already there, so adding one changes nothing by itself.
    func adding(at position: Double, blend: Blend) -> (ShaderColorRamp, Int) {
        let x = min(1, max(0, position))
        let grown = ShaderColorRamp(stops: stops + [Stop(x, color(at: x, blend: blend))])
        return (grown, stops.filter { $0.position <= x }.count)
    }
}

extension SIMD4<Double> {
    /// The color panel sends back the color it was given, slightly rounded.
    func isNear(_ other: Self) -> Bool { (0..<4).allSatisfy { abs(self[$0] - other[$0]) < 0.0015 } }
}
