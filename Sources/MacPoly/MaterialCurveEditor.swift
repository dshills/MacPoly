import PolyCore
import SwiftUI

/// The curves of a Color Curves node. Click the grid to add a point, drag one to move it.
struct MaterialCurveEditor: View {
    static let height: CGFloat = 214
    static let grid: CGFloat = 138

    let curves: ShaderColorCurves
    let change: @MainActor (ShaderColorCurves, MaterialNodeSession.Phase) -> Void
    @Environment(\.studioColors) private var colors
    @State private var channel = ShaderColorCurves.Channel.combined
    @State private var chosen = 0
    @State private var held: (curves: ShaderColorCurves, index: Int)?
    @FocusState private var focus: Int?

    private var points: [SIMD2<Double>] { curves[channel] }
    private var index: Int { min(chosen, points.count - 1) }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Picker("Channel", selection: $channel) {
                ForEach(ShaderColorCurves.Channel.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small)
            .help("Choose what the curve changes")
            .accessibilityIdentifier("macpoly.nodeEditor.curves.channel")
            GeometryReader { box in
                ZStack(alignment: .topLeading) {
                    chart
                        .contentShape(Rectangle())
                        .onTapGesture { point in add(SIMD2(Double(point.x / box.size.width), 1 - Double(point.y / box.size.height))) }
                        .help("Dark is on the left, light on the right. Click to add a point.")
                        .accessibilityElement()
                        .accessibilityLabel("\(channel.title) curve with \(points.count) points")
                        .accessibilityAction(named: "Add Point") { addInWidestGap() }
                    ForEach(points.indices, id: \.self) { i in handle(i, in: box.size) }
                }
                .coordinateSpace(name: "curves")
            }
            .frame(height: Self.grid)
            HStack(spacing: 5) {
                number("In", 0)
                number("Out", 1)
                Spacer(minLength: 0)
                tool("Add Point", "plus") { addInWidestGap() }.disabled(points.count >= ShaderColorCurves.limit)
                tool(points.count <= 2 ? "A curve needs two points" : "Remove Point", "minus") { remove() }.disabled(points.count <= 2)
                tool("Reset This Curve", "arrow.counterclockwise") {
                    chosen = 0
                    var next = curves
                    next[channel] = [[0, 0], [1, 1]]
                    change(next, .done)
                }
                .disabled(points == [[0, 0], [1, 1]])
            }
            .font(.system(size: 11)).controlSize(.small)
        }
        .padding(.vertical, 6)
        .onChange(of: channel) { chosen = 0 }
        .onChange(of: focus) { _, new in if let new { chosen = new } }
        .onDisappear { if held != nil { change(curves, .done) } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.nodeEditor.curves")
    }

    private var chart: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return Canvas { context, size in
            var lines = Path()
            for i in 1..<4 {
                let t = CGFloat(i) / 4
                lines.move(to: CGPoint(x: size.width * t, y: 0)); lines.addLine(to: CGPoint(x: size.width * t, y: size.height))
                lines.move(to: CGPoint(x: 0, y: size.height * t)); lines.addLine(to: CGPoint(x: size.width, y: size.height * t))
            }
            context.stroke(lines, with: .color(.primary.opacity(0.10)), lineWidth: 1)
            var straight = Path()
            straight.move(to: CGPoint(x: 0, y: size.height)); straight.addLine(to: CGPoint(x: size.width, y: 0))
            context.stroke(straight, with: .color(.primary.opacity(0.16)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            for other in ShaderColorCurves.Channel.allCases where other != channel && curves[other] != [[0, 0], [1, 1]] {
                context.stroke(path(other, size), with: .color(other.tint.opacity(0.4)), lineWidth: 1)
            }
            context.stroke(path(channel, size), with: .color(channel.tint), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        .background(colors.field, in: shape)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.primary.opacity(0.14), lineWidth: 1))
    }

    private func path(_ channel: ShaderColorCurves.Channel, _ size: CGSize) -> Path {
        Path { path in
            for i in 0...72 {
                let x = Double(i) / 72, spot = CGPoint(x: size.width * x, y: size.height * (1 - curves.value(x, channel)))
                if i == 0 { path.move(to: spot) } else { path.addLine(to: spot) }
            }
        }
    }

    private func handle(_ i: Int, in size: CGSize) -> some View {
        let point = points[i], isChosen = i == index
        return Circle()
            .fill(isChosen ? colors.accent : colors.sidebar)
            .overlay(Circle().strokeBorder(isChosen ? Color.white.opacity(0.9) : channel.tint, lineWidth: 1.5))
            .frame(width: isChosen ? 12 : 10, height: isChosen ? 12 : 10)
            .frame(width: 20, height: 20)
            .contentShape(Circle())
            .focusable()
            .focused($focus, equals: i)
            .focusEffectDisabled()
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                let step = 0.01
                let way: SIMD2<Double> = switch press.key { case .leftArrow: [-step, 0]; case .rightArrow: [step, 0]; case .upArrow: [0, step]; default: [0, -step] }
                move(curves, i, to: points[i] + way, phase: .streaming)
                return .handled
            }
            .onKeyPress(.delete) { chosen = i; remove(); return .handled }
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("curves"))
                .onChanged { drag in
                    if held == nil { held = (curves, i); chosen = i; focus = i }
                    guard let held, drag.moved || curves != held.curves else { return }
                    move(held.curves, held.index, to: target(held, drag, size), phase: .moving)
                }
                .onEnded { drag in
                    guard let start = held else { return }
                    held = nil
                    if drag.moved || curves != start.curves { move(start.curves, start.index, to: target(start, drag, size), phase: .done) }
                })
            .position(x: size.width * point.x, y: size.height * (1 - point.y))
            .zIndex(isChosen ? 1 : 0)
            .accessibilityElement()
            .accessibilityLabel("Point \(i + 1) of \(points.count)")
            .accessibilityValue("In \(Int((point.x * 100).rounded())), out \(Int((point.y * 100).rounded()))")
            .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { chosen = i }
            .accessibilityAdjustableAction { move(curves, i, to: points[i] + [0, $0 == .increment ? 0.02 : -0.02], phase: .streaming) }
    }

    private func target(_ start: (curves: ShaderColorCurves, index: Int), _ drag: DragGesture.Value, _ size: CGSize) -> SIMD2<Double> {
        start.curves[channel][start.index] + SIMD2(Double(drag.translation.width / size.width), -Double(drag.translation.height / size.height))
    }

    private func number(_ title: String, _ axis: Int) -> some View {
        HStack(spacing: 3) {
            Text(title).foregroundStyle(.secondary)
            TextField("\(title) of point \(index + 1)", value: Binding(get: { points[index][axis] * 100 }, set: { value in
                guard value.isFinite, abs(value / 100 - points[index][axis]) > 1e-6 else { return }
                var next = points[index]
                next[axis] = value / 100
                move(curves, index, to: next, phase: .done)
            }), format: .number.precision(.fractionLength(0...1)))
            .modifier(MaterialNodeField(width: 38))
            .help(axis == 0 ? "Brightness that comes in, from 0 to 100" : "Brightness that goes out, from 0 to 100")
        }
    }

    private func tool(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action).labelStyle(.iconOnly).buttonStyle(.borderless).frame(width: 18).help(title)
    }

    // MARK: - Changes

    private func move(_ start: ShaderColorCurves, _ i: Int, to point: SIMD2<Double>, phase: MaterialNodeSession.Phase) {
        var next = start
        next[channel] = start[channel].moving(i, to: point)
        chosen = i
        change(next, phase)
    }

    private func add(_ point: SIMD2<Double>) {
        guard points.count < ShaderColorCurves.limit, !points.contains(where: { abs($0.x - point.x) < 0.015 }) else { return }
        chosen = points.filter { $0.x < point.x }.count
        var next = curves
        next[channel] = points + [point]
        change(next, .done)
    }

    /// The new point lies on the curve, so adding it hardly changes anything.
    private func addInWidestGap() {
        let widest = zip(points, points.dropFirst()).max { $0.1.x - $0.0.x < $1.1.x - $1.0.x } ?? ([0, 0], [1, 1])
        let x = (widest.0.x + widest.1.x) / 2
        add([x, curves.value(x, channel)])
    }

    private func remove() {
        guard points.count > 2 else { return }
        var next = curves, kept = points
        kept.remove(at: index)
        next[channel] = kept
        chosen = max(0, index - 1)
        change(next, .done)
    }
}

private extension DragGesture.Value {
    var moved: Bool { hypot(translation.width, translation.height) >= 1 }
}

extension [SIMD2<Double>] {
    /// Points keep their order, so one stops just short of its neighbors.
    func moving(_ i: Int, to point: SIMD2<Double>) -> [SIMD2<Double>] {
        var copy = self
        let low = i > 0 ? self[i - 1].x + 0.01 : 0, high = i + 1 < count ? self[i + 1].x - 0.01 : 1
        copy[i] = SIMD2(low <= high ? Swift.min(high, Swift.max(low, point.x)) : self[i].x, Swift.min(1, Swift.max(0, point.y)))
        return copy
    }
}

extension ShaderColorCurves.Channel {
    var title: String {
        switch self { case .combined: "All"; case .red: "Red"; case .green: "Green"; case .blue: "Blue" }
    }

    var tint: Color {
        switch self {
        case .combined: .primary
        case .red: Color(red: 0.92, green: 0.30, blue: 0.28)
        case .green: Color(red: 0.20, green: 0.70, blue: 0.34)
        case .blue: Color(red: 0.26, green: 0.52, blue: 0.96)
        }
    }
}
