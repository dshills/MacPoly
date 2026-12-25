import PolyCore
import PolyEvaluation
import SwiftUI

/// A number that is checked while it is typed. Return or leaving the field applies it, Escape puts the old one back.
struct PhysicsInput: View {
    @Environment(\.studioColors) private var colors
    let quantity: PhysicsQuantity
    /// Nil shows the placeholder instead.
    let value: Double?
    var placeholder = "Mixed"
    var alignment = TextAlignment.trailing
    var showsUnit = true
    let identifier: String
    @Binding var problem: String?
    let set: @MainActor (Double) -> Void
    @State private var draft: String?
    @FocusState private var focused: Bool

    private var shown: String { value.map(quantity.text) ?? "" }

    var body: some View {
        HStack(spacing: 4) {
            TextField(quantity.name, text: Binding(get: { draft ?? shown }, set: { type($0) }), prompt: Text(value == nil ? placeholder : ""))
                .textFieldStyle(.plain)
                .labelsHidden()
                .font(.system(size: 11.5).monospacedDigit())
                .multilineTextAlignment(alignment)
                .focused($focused)
                .onSubmit(apply)
                .onExitCommand { reset() }
                .onChange(of: focused) { if !focused { apply(); reset() } }
                .onChange(of: value) { reset() }
                .accessibilityLabel(quantity.unit.isEmpty ? quantity.name : "\(quantity.name) in \(quantity.unit)")
                .accessibilityIdentifier(identifier)
            if showsUnit, !quantity.unit.isEmpty, value != nil || draft != nil {
                Text(quantity.unit).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize().accessibilityHidden(true)
                    .onTapGesture { focused = true }
            }
        }
            .padding(.horizontal, 6).padding(.vertical, 3.5)
            .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(problem != nil && draft != nil ? Color.red : focused ? colors.accent : Color.primary.opacity(0.08),
                                  lineWidth: focused || draft != nil ? 1.5 : 0.6)
            }
    }

    private func type(_ text: String) {
        guard text != (draft ?? shown) else { return }
        draft = text
        if case .failure(let issue) = quantity.check(text) { problem = issue.message } else { problem = nil }
    }

    private func apply() {
        guard let draft, case .success(let new) = quantity.check(draft) else { return }
        // Text that reads the same must not round the stored value.
        if draft != shown, value != new { set(new) }
        reset()
    }

    private func reset() {
        guard draft != nil else { return }
        draft = nil
        problem = nil
    }
}

struct PhysicsProblemText: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "exclamationmark.circle.fill")
            .font(.system(size: 11, weight: .medium)).foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("macpoly.physics.problem")
    }
}

/// The width of names in every physics row, so that all controls line up.
enum PhysicsMetrics {
    static let label: CGFloat = 104
    static let field: CGFloat = 112
    static let fieldBesideSlider: CGFloat = 60
}

/// A name, an optional slider, a number and its unit.
struct PhysicsRow: View {
    let quantity: PhysicsQuantity
    let value: Double?
    var title: String?
    var placeholder = "Mixed"
    var slider: ClosedRange<Double>?
    let identifier: String
    let set: @MainActor (Double) -> Void
    @State private var problem: String?
    @State private var dragged: Double?
    @State private var isDragging = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(title ?? quantity.name).font(.system(size: 12)).lineLimit(1).frame(width: PhysicsMetrics.label, alignment: .leading)
                if let slider {
                    let range = slider.lowerBound...max(slider.upperBound, value ?? 0)
                    Slider(value: Binding(get: { dragged ?? value ?? range.lowerBound }, set: { move($0) }), in: range) { editing in
                        isDragging = editing
                        if !editing, let new = dragged { dragged = nil; if new != value { set(new) } }
                    }
                    .controlSize(.small)
                    .opacity(value == nil && dragged == nil ? 0.5 : 1)
                    .accessibilityLabel(quantity.name)
                } else { Spacer(minLength: 0) }
                PhysicsInput(quantity: quantity, value: dragged ?? value, placeholder: placeholder, identifier: identifier, problem: $problem, set: set)
                    .frame(width: slider == nil ? PhysicsMetrics.field : PhysicsMetrics.fieldBesideSlider)
            }
            if let problem { PhysicsProblemText(text: problem) }
        }
    }

    /// One drag is one undo step. The arrow keys change the value directly.
    private func move(_ new: Double) {
        let step = quantity.unit == "%" ? quantity.scale : quantity.scale * 0.01
        let rounded = (new / step).rounded() * step
        if isDragging { dragged = rounded } else if rounded != value { set(rounded) }
    }
}

/// Three numbers along the colored axes.
struct PhysicsVectorRow: View {
    let title: String
    let quantity: PhysicsQuantity
    /// An axis is nil when objects differ on it.
    let values: [Double?]
    let identifier: String
    let set: @MainActor (Int, Double) -> Void
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(title) (\(quantity.unit))").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { axis in
                    HStack(spacing: 4) {
                        StudioAxisTag(["X", "Y", "Z"][axis], color: [AppleStudioPalette.axisX, AppleStudioPalette.axisY, AppleStudioPalette.axisZ][axis])
                        PhysicsInput(quantity: named(axis), value: values[axis], alignment: .leading, showsUnit: false,
                                     identifier: "\(identifier).\(["x", "y", "z"][axis])", problem: $problem) { set(axis, $0) }
                    }
                }
            }
            if let problem { PhysicsProblemText(text: problem) }
        }
    }

    private func named(_ axis: Int) -> PhysicsQuantity {
        PhysicsQuantity(name: "\(title) \(["X", "Y", "Z"][axis])", unit: quantity.unit, scale: quantity.scale, range: quantity.range,
                        others: quantity.others)
    }
}

/// A name with any control at its right, aligned with the number rows.
struct PhysicsLabeled<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12)).lineLimit(1).frame(width: PhysicsMetrics.label, alignment: .leading)
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A switch that can show that objects differ.
struct PhysicsToggle: View {
    let title: String
    let value: Bool?
    let help: String
    let identifier: String
    let set: @MainActor (Bool) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12))
            Spacer(minLength: 8)
            if value == nil { Text("Mixed").font(.system(size: 11.5)).foregroundStyle(.secondary) }
            Toggle(title, isOn: Binding(get: { value ?? false }, set: { set($0) }))
                .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                .accessibilityIdentifier(identifier)
        }
        .help(help)
    }
}

/// Settings that are needed less often. It opens like a section and forgets when the window closes.
struct PhysicsMore<Content: View>: View {
    var title = "More Settings"
    let identifier: String
    @State var isOpen = false
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { isOpen.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: 10)
                    Text(title).font(.system(size: 12, weight: .medium))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? "Open" : "Closed")
            .accessibilityIdentifier(identifier)
            if isOpen { content }
        }
    }
}

extension PhysicsRunState {
    func tint(_ colors: StudioColors) -> Color {
        switch self {
        case .empty: .secondary
        case .neverRun, .running: colors.accent
        case .current: .green
        case .outOfDate: .orange
        case .failed: .red
        }
    }

    var isAlert: Bool {
        switch self {
        case .outOfDate, .failed: true
        default: false
        }
    }
}

/// The buttons that fit the present state, shared by the inspector and the timeline.
struct PhysicsRunButtons: View {
    let editor: DocumentEditorState
    /// The inspector and the timeline can be on screen together, so each names its own controls.
    let identifier: String

    private var state: PhysicsRunState { editor.physics.state }

    var body: some View {
        if case .running(let progress) = state {
            ProgressView(value: progress).frame(minWidth: 80).accessibilityLabel("Simulating physics")
                .accessibilityIdentifier("\(identifier).progress")
            Text("\(Int((progress * 100).rounded()))%").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 34, alignment: .trailing)
            Button("Cancel") { editor.physics.cancel() }
                .help("Stops and changes nothing")
                .accessibilityIdentifier("\(identifier).cancel")
        } else {
            if case .failed(let failure) = state, let id = failure.objectID, let object = editor.snapshot.objects[id],
               editor.selection.selectedObjectIDs != [id] {
                Button { editor.selectForPhysics(id) } label: { Text("Select \(object.name)").lineLimit(1).truncationMode(.middle) }
                    .help("Shows the object that stopped the run")
                    .accessibilityIdentifier("\(identifier).selectProblem")
            }
            if let title = state.runTitle {
                Button { editor.physics.simulate(in: editor) } label: { Label(title, systemImage: title == "Simulate" ? "play.fill" : "arrow.clockwise") }
                    .buttonStyle(.studioPrimary)
                    .help("Works out the motion of the whole scene and plays it. One Undo takes it out again.")
                    .accessibilityIdentifier("\(identifier).simulate")
            } else if state == .current {
                Button { editor.physics.play(in: editor) } label: { Label("Play", systemImage: "play.fill") }
                    .buttonStyle(.studioPrimary)
                    .help("Plays the motion from its first frame")
                    .accessibilityIdentifier("\(identifier).play")
            }
            if editor.snapshot.physics?.result != nil {
                Button("Remove Result") { editor.removePhysicsResult() }
                    .help("Takes out the solved motion and brings your own animation back. The settings stay.")
                    .accessibilityIdentifier("\(identifier).removeResult")
                if state == .current, let solid = editor.snapshot.objects.values.first(where: { $0.physics?.isEnabled == true && $0.physics?.kind == .rigid })?.id {
                    Button("Turn into Keys…") { editor.beginMotionKeys([solid]) }
                        .help("Makes an ordinary animation of the solid objects, whose keys you can edit")
                        .accessibilityIdentifier("\(identifier).motionToKeys")
                }
            }
        }
    }
}

/// How the scene's physics is doing and what to do about it.
struct PhysicsRunCard: View {
    let editor: DocumentEditorState
    @Environment(\.studioColors) private var colors

    private var state: PhysicsRunState { editor.physics.state }

    /// What the engine would say, except for what the card says already.
    private var notes: [PhysicsProblem] {
        guard !editor.physics.isRunning else { return [] }
        return editor.physics.problems.filter { $0.message != editor.physics.failure?.message }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: state.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(state.tint(colors)).frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.title).font(.system(size: 12.5, weight: .semibold))
                    StudioHint(state.detail)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("macpoly.physics.status")
            if state != .empty || editor.snapshot.physics?.result != nil {
                HStack(spacing: 8) { PhysicsRunButtons(editor: editor, identifier: "macpoly.physics") }
            }
            ForEach(Array(notes.prefix(3).enumerated()), id: \.offset) { _, note in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: note.isWarning ? "exclamationmark.triangle" : "exclamationmark.circle.fill")
                        .font(.system(size: 11)).foregroundStyle(note.isWarning ? .orange : .red).frame(width: 18)
                    StudioHint(note.message)
                    Spacer(minLength: 0)
                    if let id = note.objectID, editor.selection.selectedObjectIDs != [id] {
                        Button("Select") { editor.selectForPhysics(id) }.controlSize(.mini)
                            .accessibilityLabel("Select \(editor.snapshot.objects[id]?.name ?? "the object")")
                    }
                }
            }
            if notes.count > 3 { StudioHint("And \(notes.count - 3) more.") }
        }
        .controlSize(.small)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(state.isAlert ? state.tint(colors).opacity(0.13) : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .task(id: editor.snapshot.revision) { editor.physics.refresh(from: editor) }
    }
}

/// The same, as one line above the keys. Scenes without physics do not show it.
struct PhysicsTimelineStrip: View {
    let editor: DocumentEditorState
    @Environment(\.studioColors) private var colors

    var body: some View {
        let state = editor.physics.state
        if state != .empty || editor.snapshot.physics?.result != nil {
            HStack(spacing: 8) {
                Image(systemName: state.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(state.tint(colors))
                Text("Physics").font(.system(size: 12, weight: .semibold))
                Text(state.title).font(.system(size: 12)).lineLimit(1).fixedSize()
                Text(state.detail).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail).help(state.detail)
                Spacer(minLength: 8)
                HStack(spacing: 8) { PhysicsRunButtons(editor: editor, identifier: "macpoly.timeline.physics") }
                    .frame(maxWidth: editor.physics.isRunning ? 260 : nil)
                    .fixedSize(horizontal: !editor.physics.isRunning, vertical: false)
            }
            .controlSize(.small)
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(state.isAlert ? state.tint(colors).opacity(0.13) : Color.primary.opacity(0.04))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("macpoly.timeline.physics")
        }
    }
}
