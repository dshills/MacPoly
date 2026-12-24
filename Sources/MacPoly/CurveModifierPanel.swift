import SwiftUI
import PolyCore

/// The kinds a curve can add, with values that show at once on that curve.
enum CurveModifierKind: CaseIterable {
    case noise, wave, stepped, affine, limit

    static func allowed(on curve: AnimationCurve) -> [CurveModifierKind] { curve.isRotation ? [.stepped] : allCases }

    func starter(for curve: AnimationCurve, clip: AnimationClip, seed: Int64 = .random(in: 1...999_999)) -> ActionModifier {
        let values = curve.keys.flatMap { $0.value.components }
        let low = values.min() ?? 0, high = values.max() ?? 1
        let part = max((high - low) * 0.1, max(abs(high), abs(low)) * 0.02, 0.01)
        let amount = (part * 1000).rounded() / 1000
        switch self {
        case .noise: return .noise(amplitude: max(amount, 0.001), hertz: 2, seed: seed)
        case .wave: return .wave(amplitude: max(amount, 0.001), hertz: 1)
        case .stepped: return .stepped(ticks: clip.tick(atFrame: 2) - clip.tick(atFrame: 0))
        case .affine: return .affine(scale: 1, offset: 0)
        case .limit: return .limit(minimum: low, maximum: high)
        }
    }
}

extension ActionModifier {
    var kind: CurveModifierKind {
        switch self {
        case .affine: .affine
        case .limit: .limit
        case .wave: .wave
        case .noise: .noise
        case .stepped: .stepped
        }
    }
}

extension CurveModifierKind {
    var title: String {
        switch self {
        case .noise: "Noise"
        case .wave: "Wave"
        case .stepped: "Stepped Time"
        case .affine: "Scale and Offset"
        case .limit: "Limit"
        }
    }
    var symbol: String {
        switch self {
        case .noise: "waveform.path"
        case .wave: "water.waves"
        case .stepped: "stairs"
        case .affine: "arrow.up.and.down"
        case .limit: "arrow.down.to.line.compact"
        }
    }
    var hint: String {
        switch self {
        case .noise: "Shakes the motion at random"
        case .wave: "Swings up and down evenly"
        case .stepped: "Holds each pose, like drawn animation"
        case .affine: "Makes the motion larger, smaller or moves it"
        case .limit: "Keeps the values inside a range"
        }
    }
}

extension TrackExtrapolation {
    var hint: String {
        switch self {
        case .constant: "Stays where the first and last key are"
        case .cycle: "Repeats the keys from the start"
        case .pingPong: "Plays the keys forwards, then backwards"
        case .continueSlope: "Keeps going at the last speed"
        case .cycleOffset: "Repeats, and each run starts where the last one ended"
        }
    }
}

/// What happens to one curve after its keys: extrapolation and an ordered list of modifiers.
struct CurveModifierPanel: View {
    @Environment(\.studioColors) private var colors
    let editor: DocumentEditorState

    private var keys: KeyEditSession { editor.keys }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let curve = keys.focusCurve, let clip = keys.clip {
                Text(editor.snapshot.curveName(curve.target)).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                outside(curve)
                Divider()
                list(curve, clip)
            } else {
                Text("Modifiers").font(.system(size: 13, weight: .semibold))
                StudioHint("Click the name of one channel on the left. Its modifiers show here.")
            }
        }
        .padding(14)
        .frame(width: 310, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.timeline.modifierPanel")
    }

    private func outside(_ curve: AnimationCurve) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Before and after the keys").font(.system(size: 12))
                Spacer()
                Picker("Before and after the keys", selection: Binding(get: { curve.extrapolation }, set: { mode in
                    keys.apply(.extrapolation(curve.id, mode), to: refs(curve), host: editor)
                })) {
                    ForEach(TrackExtrapolation.allCases.filter { !curve.isRotation || $0.worksOnRotation }, id: \.self) { Text($0.displayName).tag($0) }
                }
                .labelsHidden().fixedSize()
                .accessibilityIdentifier("macpoly.timeline.extrapolation")
            }
            Text(curve.extrapolation.hint).font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    /// The lock check needs the curve only, so one key stands for all.
    private func refs(_ curve: AnimationCurve) -> Set<KeyRef> { Set(curve.keys.prefix(1).map { .init(curve: curve.id, key: $0.id) }) }

    private func set(_ modifiers: [ActionModifier], _ curve: AnimationCurve) {
        keys.apply(.modifiers(curve.id, modifiers), to: refs(curve), host: editor)
    }

    @ViewBuilder private func list(_ curve: AnimationCurve, _ clip: AnimationClip) -> some View {
        let modifiers = curve.channel?.modifiers ?? []
        HStack {
            Text("Modifiers").font(.system(size: 12, weight: .semibold))
            Spacer()
            Menu("Add", systemImage: "plus") {
                ForEach(CurveModifierKind.allowed(on: curve), id: \.self) { kind in
                    Button { set(modifiers + [kind.starter(for: curve, clip: clip)], curve) } label: {
                        Label { Text(kind.title); Text(kind.hint) } icon: { Image(systemName: kind.symbol) }
                    }
                }
            }
            .fixedSize()
            .disabled(modifiers.count >= 32)
            .accessibilityIdentifier("macpoly.timeline.addModifier")
        }
        if modifiers.isEmpty {
            Text(curve.isRotation ? "Rotation takes only Stepped Time, because its axes turn together."
                 : "Shake, swing or hold the motion without touching its keys.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
            let cards = VStack(spacing: 8) {
                ForEach(Array(modifiers.enumerated()), id: \.offset) { i, modifier in
                    ModifierCard(modifier: modifier, clip: clip, isFirst: i == 0, isLast: i == modifiers.count - 1) { change in
                        var next = modifiers
                        switch change {
                        case .set(let new): next[i] = new
                        case .up: next.swapAt(i, i - 1)
                        case .down: next.swapAt(i, i + 1)
                        case .remove: next.remove(at: i)
                        }
                        set(next, curve)
                    }
                }
            }
            if modifiers.count > 4 { ScrollView { cards }.frame(height: 400) } else { cards }
            if modifiers.count > 1 { Text("They work from top to bottom.").font(.system(size: 11)).foregroundStyle(.secondary) }
        }
    }
}

private struct ModifierCard: View {
    enum Change { case set(ActionModifier), up, down, remove }
    let modifier: ActionModifier
    let clip: AnimationClip
    let isFirst: Bool, isLast: Bool
    let change: (Change) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: modifier.kind.symbol).frame(width: 18).foregroundStyle(.secondary)
                Text(modifier.kind.title).font(.system(size: 12, weight: .medium))
                Spacer()
                button("Move Up", "chevron.up") { change(.up) }.disabled(isFirst)
                button("Move Down", "chevron.down") { change(.down) }.disabled(isLast)
                button("Remove", "xmark") { change(.remove) }
            }
            HStack(spacing: 12) { fields }
        }
        .padding(10)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(modifier.kind.title)
    }

    private func button(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).frame(width: 20, height: 20).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(title).accessibilityLabel(title)
    }

    @ViewBuilder private var fields: some View {
        switch modifier {
        case .affine(let scale, let offset):
            MotionNumber("Scale", scale) { change(.set(.affine(scale: $0, offset: offset))) }
            MotionNumber("Offset", offset) { change(.set(.affine(scale: scale, offset: $0))) }
        case .limit(let low, let high):
            MotionNumber("Lowest", low) { change(.set(.limit(minimum: $0, maximum: high))) }
            MotionNumber("Highest", high) { change(.set(.limit(minimum: low, maximum: $0))) }
        case .wave(let height, let hertz):
            MotionNumber("Height", height) { change(.set(.wave(amplitude: $0, hertz: hertz))) }
            MotionNumber("A second", hertz) { change(.set(.wave(amplitude: height, hertz: $0))) }
        case .noise(let height, let hertz, let seed):
            MotionNumber("Height", height) { change(.set(.noise(amplitude: $0, hertz: hertz, seed: seed))) }
            MotionNumber("A second", hertz) { change(.set(.noise(amplitude: height, hertz: $0, seed: seed))) }
            button("Try Another Pattern", "dice") { change(.set(.noise(amplitude: height, hertz: hertz, seed: .random(in: 1...999_999)))) }
        case .stepped(let ticks):
            MotionNumber("Hold for", clip.frame(atTick: ticks), unit: "frames") { frames in
                let ticks = frames.isFinite ? (min(max(frames, 0), 1e6) / clip.preciseFPS * Double(TimeClock.ticksPerSecond)).rounded() : 0
                change(.set(.stepped(ticks: max(1, Int64(ticks)))))
            }
        }
    }
}

/// A number that becomes one edit when the artist leaves the field or presses Return.
private struct MotionNumber: View {
    let title: String
    let value: Double
    let unit: String?
    let commit: (Double) -> Void
    @State private var draft: Double
    @FocusState private var isFocused: Bool

    init(_ title: String, _ value: Double, unit: String? = nil, commit: @escaping (Double) -> Void) {
        self.title = title
        self.value = value
        self.unit = unit
        self.commit = commit
        _draft = State(initialValue: value)
    }

    var body: some View {
        HStack(spacing: 5) {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
            TextField(title, value: $draft, format: .number.precision(.fractionLength(0...4)).grouping(.never))
                .textFieldStyle(.roundedBorder).labelsHidden().multilineTextAlignment(.trailing)
                .font(.system(size: 12).monospacedDigit()).frame(minWidth: 46, maxWidth: 70)
                .focused($isFocused)
                .onSubmit(save)
                .onChange(of: isFocused) { _, now in if !now { save() } }
                .onChange(of: value) { _, now in draft = now }
            if let unit { Text(unit).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize() }
        }
    }

    private func save() {
        guard draft != value else { return }
        commit(draft)
        // A refused number goes back to what the curve has.
        if draft != value { draft = value }
    }
}
