import PolyCore
import SwiftUI

// The parts that cards of material nodes and compositing operations share.

extension ShaderNodeSetting: NodeSetting {}
extension ShaderNodeSetting.Choice: NodeSettingChoice {}

/// The look of a number or text that can be typed on a card.
struct NodeField: ViewModifier {
    @Environment(\.studioColors) private var colors
    let width: CGFloat
    var alignment = TextAlignment.trailing
    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).labelsHidden().multilineTextAlignment(alignment).monospacedDigit()
            .font(.system(size: 11)).padding(.horizontal, 5).frame(width: width, height: 19)
            .background(colors.field, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
    }
}

/// One setting with the control that fits its type.
struct NodeSettingControl<Setting: NodeSetting>: View {
    let setting: Setting
    let value: NodeValue
    /// Identifiers start with this, such as `macpoly.nodeEditor`.
    let name: String
    /// Names of the three parts of a vector.
    var parts = ["X", "Y", "Z"]
    let change: @MainActor (NodeValue, NodeEditPhase) -> Void
    @State private var held: ClosedRange<Double>?
    @State private var latest: NodeValue?

    var body: some View {
        content
            .font(.system(size: 11)).controlSize(.small)
            .help(setting.help.isEmpty ? setting.label : setting.help)
            .accessibilityIdentifier("\(name).setting.\(setting.key)")
            .onDisappear { if let latest, held != nil { change(latest, .done) } }
    }

    @ViewBuilder private var content: some View {
        switch value {
        case .float(let x): number(x)
        case .int(let n):
            HStack(spacing: 6) {
                title
                Spacer(minLength: 0)
                field(Double(n)) { .int(Int(fit($0.rounded()))) }
                Stepper(setting.label, value: Binding(get: { n }, set: { change(.int(Int(fit(Double($0)))), .done) }),
                        in: Int(setting.range?.lowerBound ?? -1e6)...Int(setting.range?.upperBound ?? 1e6)).labelsHidden()
            }
        case .bool(let on):
            Toggle(setting.label, isOn: Binding(get: { on }, set: { change(.bool($0), .done) })).toggleStyle(.checkbox)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .color(let color):
            let peak = isBright ? max(1, color.x, color.y, color.z) : 1
            HStack(spacing: 6) {
                title
                Spacer(minLength: 0)
                if isBright {
                    // A screen cannot show light above white, so the well keeps the hue and this keeps the strength.
                    Image(systemName: "sun.max").font(.system(size: 9.5)).foregroundStyle(.secondary).accessibilityHidden(true)
                    field(peak, label: "\(setting.label) strength") { wanted in
                        let factor = min(setting.range?.upperBound ?? 1, max(1, wanted)) / peak
                        return .color(fitted(SIMD4(color.x * factor, color.y * factor, color.z * factor, color.w)))
                    }
                    .help("Strength. 1 is an ordinary color, more is brighter than white.")
                }
                ColorPicker(setting.label, selection: Binding(get: { Color(graph: SIMD4(color.x / peak, color.y / peak, color.z / peak, 1)) }, set: { picked in
                    guard let read = picked.graphColor else { return }
                    let next = fitted(SIMD4(read.x * peak, read.y * peak, read.z * peak, color.w))
                    if !next.isNear(color) { change(.color(next), .streaming) }
                }), supportsOpacity: false).labelsHidden()
            }
        case .vec3(let v):
            VStack(alignment: .leading, spacing: 3) {
                title.frame(height: 18)
                HStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { i in
                        let axis = parts[i]
                        HStack(spacing: 3) {
                            Text(axis).font(.system(size: 9.5, weight: .bold, design: .rounded))
                                .foregroundStyle([AppleStudioPalette.axisX, AppleStudioPalette.axisY, AppleStudioPalette.axisZ][i])
                            TextField("\(setting.label) \(axis)", value: Binding(get: { v[i] }, set: { typed in
                                guard typed.isFinite else { return }
                                var next = v
                                next[i] = min(setting.range?.upperBound ?? 1e6, max(setting.range?.lowerBound ?? -1e6, typed))
                                if next != v { change(.vec3(next), .done) }
                            }), format: .number.precision(.fractionLength(0...3)).grouping(.never))
                            .modifier(NodeField(width: 55))
                        }
                    }
                }
            }
        case .string(let text) where setting.choices.isEmpty:
            HStack(spacing: 6) {
                title
                NodeTextField(label: setting.label, text: text) { change(.string($0), .done) }.frame(maxWidth: .infinity, alignment: .trailing)
            }
        case .string(let text):
            HStack(spacing: 6) {
                title
                Picker(setting.label, selection: Binding(get: { text }, set: { change(.string($0), .done) })) {
                    ForEach(setting.choices, id: \.value) { Text($0.label).tag($0.value) }
                    if !setting.choices.contains(where: { $0.value == text }) { Text("Unknown").tag(text) }
                }
                .labelsHidden().frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private var title: some View { Text(setting.label).lineLimit(1).minimumScaleFactor(0.8).frame(width: 80, alignment: .leading) }

    private var isBright: Bool { (setting.range?.upperBound ?? 1) > 1 }

    private func fitted(_ color: SIMD4<Double>) -> SIMD4<Double> {
        guard let range = setting.range else { return color }
        func inside(_ x: Double) -> Double { min(range.upperBound, max(range.lowerBound, x)) }
        return SIMD4(inside(color.x), inside(color.y), inside(color.z), color.w)
    }

    private func fit(_ x: Double) -> Double {
        guard x.isFinite else { return 0 }
        // Without a range of its own a number still has to fit an Int.
        let range = setting.range ?? -1e6...1e6
        return min(range.upperBound, max(range.lowerBound, x))
    }

    /// A setting may allow a thousand, but a slider that long cannot be aimed. It grows with the value.
    private func reach(_ x: Double) -> ClosedRange<Double> {
        let range = setting.range ?? -1e6...1e6
        guard range.upperBound - range.lowerBound > 20 else { return range }
        var top = 1.0
        while top <= max(abs(x), abs(setting.standard.floatValue ?? 0)), top < 1e7 { top *= 10 }
        return max(range.lowerBound, -top)...min(range.upperBound, top)
    }

    private func number(_ x: Double) -> some View {
        let span = held ?? reach(x)
        return HStack(spacing: 6) {
            title
            Slider(value: Binding(get: { min(span.upperBound, max(span.lowerBound, x)) }, set: { moved in
                let next = NodeValue.float(fit(tidy(moved, in: span)))
                guard next != value else { return }
                latest = next
                // A click on the track or a key press has no drag around it.
                change(next, held == nil ? .streaming : .moving)
            }), in: span) { Text(setting.label) } onEditingChanged: { moving in
                if moving { (held, latest) = (span, nil) } else {
                    held = nil
                    if let latest { change(latest, .done) }
                    latest = nil
                }
            }
            .labelsHidden().controlSize(.mini).accessibilityLabel(setting.label)
            field(x) { .float(fit($0)) }
        }
    }

    /// Slider positions are rounded to what can be told apart.
    private func tidy(_ x: Double, in span: ClosedRange<Double>) -> Double {
        let step = pow(10, floor(log10(max(1e-9, span.upperBound - span.lowerBound)))) / 1000
        return (x / step).rounded() * step
    }

    private func field(_ x: Double, label: String? = nil, make: @escaping (Double) -> NodeValue) -> some View {
        TextField(label ?? "\(setting.label) value", value: Binding(get: { x }, set: { typed in
            guard typed.isFinite else { return }
            let next = make(typed)
            if next != value { change(next, .done) }
        }), format: .number.precision(.fractionLength(0...3)).grouping(.never))
        .modifier(NodeField(width: 50))
    }
}

/// Text that counts once it is complete, so that typing a word is one step to undo.
private struct NodeTextField: View {
    let label, text: String
    let change: @MainActor (String) -> Void
    @State private var typed = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(label, text: $typed)
            .modifier(NodeField(width: 128, alignment: .leading)).focused($focused)
            .onAppear { typed = text }
            .onChange(of: text) { typed = text }
            .onSubmit(send)
            .onChange(of: focused) { if !focused { send() } }
    }

    private func send() { if typed != text { change(typed) } }
}

/// A dot that a wire starts or ends at.
struct NodeDot: View {
    enum State { case idle, linked, source, target }
    static let size: CGFloat = 11
    @Environment(\.studioColors) private var colors
    let color: Color
    let state: State

    var body: some View {
        Circle()
            .fill(state == .idle || state == .target ? colors.field : color)
            .overlay(Circle().strokeBorder(color, lineWidth: 2))
            .overlay { if state == .source || state == .target { Circle().inset(by: -3).strokeBorder(colors.accent, lineWidth: 1.5) } }
            .frame(width: Self.size, height: Self.size)
            .frame(width: 24, height: 22)
            .contentShape(Rectangle())
    }
}

/// A socket on a card. Its dot can be clicked or dragged, and pressed from the keyboard in the node list.
struct NodeSocketButton: View {
    let id: NodeSocketID
    let color: Color
    /// The card, what the socket is called there, and what it carries.
    let card, label, carries: String
    let isLinked: Bool
    /// The socket that a wire is being drawn from.
    let source: NodeSocketID?
    let isListed: Bool
    let identifier: String
    let press: @MainActor (NodeSocketID) -> Void
    let pull: @MainActor (NodeSocketID, DragGesture.Value, _ ended: Bool) -> Void

    var body: some View {
        let isTarget = source.map { $0.node != id.node && $0.output != id.output } ?? false
        let state: NodeDot.State = source == id ? .source : isTarget ? .target : isLinked ? .linked : .idle
        let hint = source != nil && isTarget ? "Finish the connection" : id.output ? "Start a connection" : isLinked ? "Disconnect" : "Start a connection from here"
        Group {
            if isListed {
                Button { press(id) } label: { NodeDot(color: color, state: state) }.buttonStyle(.plain)
            } else {
                NodeDot(color: color, state: state)
                    .onTapGesture { press(id) }
                    .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named(NodeBoardState.space))
                        .onChanged { pull(id, $0, false) }.onEnded { pull(id, $0, true) })
                    .accessibilityElement()
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { press(id) }
            }
        }
        .help(id.output ? "\(label): drag to where it should go, or click it and then an input." : isLinked ? "\(label): click to disconnect, or drag the wire elsewhere." : "\(label) takes a \(carries).")
        .accessibilityLabel("\(card), \(id.output ? "output" : "input") \(label), \(carries)")
        .accessibilityValue(source == id ? "Connecting" : isLinked ? "Connected" : "Not connected")
        .accessibilityHint(hint)
        .accessibilityIdentifier(identifier)
    }
}

/// The body, border and shadow that every card has.
struct NodeCardFrame: ViewModifier {
    @Environment(\.studioColors) private var colors
    let size: CGSize
    let isChosen, hasProblem: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        content
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .background(colors.sidebar)
            .clipShape(shape)
            .overlay(shape.strokeBorder(hasProblem ? Color.red : isChosen ? colors.accent : Color.primary.opacity(colors.isLight ? 0.14 : 0.16),
                                        lineWidth: hasProblem || isChosen ? 2 : 1).allowsHitTesting(false))
            .background(shape.fill(colors.sidebar).shadow(color: .black.opacity(colors.isLight ? 0.13 : 0.38), radius: isChosen ? 11 : 6, y: 3))
    }
}

/// The colored square with the symbol of a node.
struct NodeBadge: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 20

    var body: some View {
        Image(systemName: symbol).font(.system(size: size > 20 ? 12 : 11, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size).background(tint.gradient, in: RoundedRectangle(cornerRadius: size > 20 ? 6 : 5.5, style: .continuous))
    }
}
