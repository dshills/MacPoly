import AppKit
import SwiftUI
import PolyCore
import PolyEvaluation

/// Watch Escape only during this slider's mouse tracking. Ignore any
/// subsequent tracking samples until release, even outside the control.
private struct DynamicsSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let editing: (Bool) -> Void
    let cancel: () -> Void
    @State private var monitor: Any?
    @State private var initial: Double?
    @State private var cancelled = false

    private func finish() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if initial != nil && !cancelled { editing(false) }
        initial = nil
        cancelled = false
    }

    var body: some View {
        Slider(value: Binding(get: { value }, set: { if !cancelled { value = $0 } }), in: range, onEditingChanged: { active in
            guard active else { finish(); return }
            guard initial == nil else { return }
            initial = value
            editing(true)
            let window = NSApp.keyWindow
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard event.window === window, event.keyCode == 53, let original = initial else { return event }
                if !cancelled {
                    cancelled = true
                    value = original
                    cancel()
                }
                return nil
            }
        }).onDisappear { finish() }
    }
}

/// SwiftUI may publish several valid prefixes while the user types.
/// Keep them local until Return or focus loss. Escape drops the draft.
private struct DynamicsNumber: View {
    let title: String
    @Binding var value: Double
    @State private var draft: String?
    @FocusState private var focused: Bool

    private let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...3))

    private func commit() {
        guard let text = draft else { return }
        draft = nil
        if let number = try? format.parseStrategy.parse(text) { value = number }
    }

    var body: some View {
        TextField(title, text: Binding(get: { draft ?? format.format(value) }, set: { draft = $0 }))
            .textFieldStyle(.roundedBorder).frame(width: 70).multilineTextAlignment(.trailing)
            .focused($focused)
            .onSubmit { commit() }
            .onChange(of: focused) { _, active in if !active { commit() } }
            .onChange(of: value) { _, _ in draft = nil }
            .onExitCommand { draft = nil; focused = false }
    }
}

/// The same units and limits for a custom joint and a Studio profile.
struct BoneResponseEditor: View {
    @Binding var value: DynamicBone
    var editing: (Bool) -> Void = { _ in }
    var cancel: () -> Void = {}

    private func number(_ title: String, _ path: WritableKeyPath<DynamicBone, Double>,
                        _ range: ClosedRange<Double>, scale: Double = 1) -> some View {
        let field = Binding<Double>(get: { value[keyPath: path] * scale }, set: {
            if $0.isFinite { value[keyPath: path] = max(range.lowerBound, min(range.upperBound, $0)) / scale }
        })
        return VStack(spacing: 1) {
            HStack {
                Text(title)
                Spacer()
                DynamicsNumber(title: title, value: field)
            }
            DynamicsSlider(value: field, range: range, editing: editing, cancel: cancel)
                .accessibilityLabel(title).accessibilityIdentifier("studio.dynamics.\(title)")
        }.controlSize(.small)
    }

    var body: some View {
        number("Response (Hz)", \.frequency, 0.5...16)
        number("Damping ratio", \.damping, 0.1...3)
        number("Inertia", \.inertia, 0...2)
        number("Gravity response", \.gravityResponse, 0...2)
        number("Support", \.support, 0...1)
        DisclosureGroup("Travel and tilt") {
            number("X travel (mm)", \.travel.x, 0...500, scale: 1000)
            number("Y travel (mm)", \.travel.y, 0...500, scale: 1000)
            number("Z travel (mm)", \.travel.z, 0...500, scale: 1000)
            number("Tilt (°)", \.tiltDegrees, 0...60)
        }
        Button("Reset response") { value = DynamicBone() }
    }
}

struct StudioBodyDynamicsView: View {
    @Bindable var session: CharacterStudioSession
    @State private var left = true
    private var settings: BreastDynamics { session.recipe.breastDynamics ?? .init() }

    private func change(_ operation: (inout BreastDynamics) -> Void) {
        var next = settings
        operation(&next)
        session.field(\.breastDynamics).wrappedValue = next
    }

    private func field<T>(_ path: WritableKeyPath<BreastDynamics, T>) -> Binding<T> {
        Binding(get: { settings[keyPath: path] }, set: { input in change { $0[keyPath: path] = input } })
    }

    private func slider(_ title: String, _ path: WritableKeyPath<BreastDynamics, Double>,
                        _ range: ClosedRange<Double> = -1...1) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack {
                Text(title)
                Spacer()
                Text(field(path).wrappedValue, format: .number.precision(.fractionLength(2))).monospacedDigit()
            }
            DynamicsSlider(value: field(path), range: range, editing: session.editing, cancel: session.cancelDynamicsGesture)
                .accessibilityLabel(title).accessibilityIdentifier("studio.dynamics.\(title)")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Body Dynamics").font(.headline)
            if session.recipe.breastDynamics == nil {
                Text("Add independent chest controls to a detailed adult character. Choose the resting shape and test it in a clip.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Add Breast Dynamics") { change { $0 = BreastDynamics() } }
                    .accessibilityIdentifier("studio.dynamics.add")
            } else {
                Toggle("Breast motion", isOn: field(\.enabled)).accessibilityIdentifier("studio.dynamics.enabled")
                Text("Switch motion off to compare the same cut. Shape changes apply to the body and fitted top.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                DisclosureGroup("Rest shape") {
                    slider("Projection", \.shape.projection, 0...1)
                    slider("Spacing", \.shape.spacing)
                    slider("Vertical placement", \.shape.placement)
                    slider("Fullness", \.shape.fullness)
                    Button("Reset shape") { change { $0.shape = .init() } }
                }
                Group {
                    Toggle("Arm contact", isOn: field(\.armContact))
                    slider("Garment support", \.garmentSupport, 0...1)
                        .disabled(session.recipe.fittings.outerwear == .none)
                    if session.recipe.fittings.outerwear == .none {
                        Text("Choose a fitted top in Wardrobe to apply garment support.").font(.caption)
                    }
                    if settings.right == nil {
                        Button("Unlink left and right") { change { $0.right = $0.left } }
                    } else {
                        Picker("Side", selection: $left) {
                            Text("Left").tag(true)
                            Text("Right").tag(false)
                        }.pickerStyle(.segmented)
                        Button(left ? "Link using left" : "Link using right") {
                            change {
                                if !left, let right = $0.right { $0.left = right }
                                $0.right = nil
                            }
                            left = true
                        }
                    }
                    BoneResponseEditor(value: Binding(get: { left ? settings.left : settings.right ?? settings.left },
                        set: { new in change { if left || $0.right == nil { $0.left = new } else { $0.right = new } } }),
                        editing: session.editing, cancel: session.cancelDynamicsGesture)
                        .id(left)
                }.disabled(!settings.enabled)
                Button("Remove setup") { session.field(\.breastDynamics).wrappedValue = nil }
            }
        }.accessibilityElement(children: .contain)
    }
}

struct RigDynamicsView: View {
    @Bindable var editor: DocumentEditorState
    let rigID: SkeletonID
    let joint: JointID
    @State private var settings = DynamicBone()
    @State private var job: Task<Void, Never>?
    @State private var message = ""

    var body: some View {
        DisclosureGroup("Dynamic bone") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Use a disconnected leaf joint. Bake creates a new clip and keeps the source keys.").font(.caption)
                BoneResponseEditor(value: $settings).disabled(job != nil)
                if job != nil {
                    Button("Cancel bake") { job?.cancel() }
                } else {
                    Button("Bake Dynamics to New Clip") { bake() }
                        .disabled(editor.activeClip == nil)
                }
                if !message.isEmpty { Text(message).font(.caption).textSelection(.enabled) }
            }
        }.onAppear {
            settings = editor.snapshot.skeletons[rigID]?.bodyDynamics?.first { $0.joint == joint }?.settings ?? .init()
        }.onDisappear { job?.cancel() }
    }

    private func bake() {
        guard let clip = editor.activeClip?.id else { return }
        let scene = editor.snapshot, id = rigID, driven = joint, input = settings
        let request = editor.history.request
        message = ""
        job = Task {
            defer { job = nil }
            let work = Task.detached(priority: .userInitiated) {
                try DynamicMotion.bakeCommand(in: scene, rigID: id, clipID: clip, joint: driven, settings: input)
            }
            do {
                let command = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                try Task.checkCancellation()
                guard editor.history.accepts(request), !editor.hasActivePreview, editor.activePaintStroke == nil,
                      editor.activeClip?.id == clip else { message = "Scene changed. Bake again."; return }
                message = editor.commit(command) ? "Created an editable clip." : (editor.statusBannerMessage ?? "Could not bake.")
            } catch is CancellationError { message = "Bake cancelled." }
            catch { message = error.localizedDescription }
        }
    }
}
