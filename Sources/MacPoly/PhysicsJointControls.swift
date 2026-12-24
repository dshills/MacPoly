import PolyCore
import PolyEvaluation
import SwiftUI

/// The joints that hold the selected objects, and the button that adds one.
struct PhysicsJointsOfSelection: View {
    let editor: DocumentEditorState
    let chosen: PhysicsSelection
    @State private var isAdding = false

    var body: some View {
        let ids = Set(chosen.ids)
        let joints = (editor.snapshot.physics?.joints ?? []).filter { ids.contains($0.first) || $0.second.map(ids.contains) == true }
        let ends = PhysicsJointPlacement(snapshot: editor.snapshot).ends(of: chosen, active: editor.selection.activeObjectID)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Joints").font(.system(size: 12, weight: .semibold))
                Spacer()
                Button { isAdding = true } label: { Label("Add Joint", systemImage: "plus") }
                    .controlSize(.small)
                    .disabled((try? ends.get()) == nil)
                    .help(Self.reason(ends) ?? "Hold this object with a hinge, a spring or another joint")
                    .accessibilityIdentifier("macpoly.physics.addJoint")
                    .popover(isPresented: $isAdding, arrowEdge: .leading) {
                        PhysicsJointPicker(editor: editor) { isAdding = false }
                    }
            }
            if let reason = Self.reason(ends) { StudioHint(reason) } else if joints.isEmpty {
                StudioHint(chosen.objects.count == 2 ? "Join these two objects with a hinge, a spring or another joint."
                           : "Hang this object on a point in the world, or select a second object to join the two.")
            }
            PhysicsJointList(editor: editor, joints: joints)
        }
    }

    private static func reason(_ ends: Result<(first: SceneObject, second: SceneObject?), PhysicsFailure>) -> String? {
        if case .failure(let problem) = ends { problem.message } else { nil }
    }
}

/// The kinds of joint, each with what it does.
struct PhysicsJointPicker: View {
    let editor: DocumentEditorState
    let close: () -> Void

    var body: some View {
        let placement = PhysicsJointPlacement(snapshot: editor.snapshot)
        let ends = try? placement.ends(of: editor.physicsSelection, active: editor.selection.activeObjectID).get()
        StudioPanelFrame("Add Joint", subtitle: ends.map { subtitle($0.first, $0.second) }, width: 330) {
            VStack(spacing: 2) {
                ForEach(PhysicsJoint.Kind.allCases, id: \.self) { kind in
                    PhysicsJointChoice(kind: kind) {
                        close()
                        editor.addPhysicsJoint(kind)
                    }
                }
            }
            .padding(.horizontal, -8)
        }
    }

    private func subtitle(_ first: SceneObject, _ second: SceneObject?) -> String {
        guard let second else { return "Holds \(first.name) to a fixed point in the world. Select two objects to join them to each other." }
        return "Joins \(first.name) to \(second.name)." + (first.physics == nil ? " \(first.name) will fall." : "")
            + (second.physics == nil ? " \(second.name) becomes an obstacle." : "")
    }
}

private struct PhysicsJointChoice: View {
    @Environment(\.studioColors) private var colors
    let kind: PhysicsJoint.Kind
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: kind.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(colors.accent)
                    .frame(width: 32, height: 32)
                    .background(colors.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(kind.title).font(.system(size: 12.5, weight: .semibold))
                    Text(kind.line).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .background(Color.primary.opacity(hovering ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(kind.title)
        .accessibilityHint(kind.line)
        .accessibilityIdentifier("macpoly.physics.joint.add.\(kind.rawValue)")
    }
}

/// Joints by name. The chosen one opens its settings below its row.
struct PhysicsJointList: View {
    let editor: DocumentEditorState
    let joints: [PhysicsJoint]

    var body: some View {
        ForEach(joints) { joint in
            PhysicsJointRow(editor: editor, joint: joint, isOpen: editor.selectedPhysicsJointID == joint.id)
                .id(Self.place(of: joint.id))
        }
    }

    /// Where the inspector scrolls to show a joint.
    static func place(of joint: UUID) -> String { "joint-\(joint)" }
}

private struct PhysicsJointRow: View {
    @Environment(\.studioColors) private var colors
    let editor: DocumentEditorState
    let joint: PhysicsJoint
    let isOpen: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button { editor.selectedPhysicsJointID = isOpen ? nil : joint.id } label: {
                    HStack(spacing: 8) {
                        Image(systemName: joint.kind.symbol).font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(joint.isEnabled ? colors.accent : Color.secondary).frame(width: 20)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(joint.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                            Text(joint.ends(in: editor.snapshot)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(isOpen ? 90 : 0))
                    }
                    .opacity(joint.isEnabled ? 1 : 0.55)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isOpen ? "Close the settings" : "Rename and adjust this joint")
                .accessibilityLabel("\(joint.name), \(joint.ends(in: editor.snapshot))")
                .accessibilityValue(isOpen ? "Open" : "Closed")
                .accessibilityIdentifier("macpoly.physics.joint.row")
                Toggle("Use \(joint.name)", isOn: Binding(get: { joint.isEnabled }, set: { on in change { $0.isEnabled = on } }))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                    .help(joint.isEnabled ? "Turn this joint off without losing it" : "Turn this joint on")
                    .accessibilityIdentifier("macpoly.physics.joint.enabled")
                Button { editor.setPhysicsJoints { $0.removeAll { $0.id == joint.id } } } label: {
                    Image(systemName: "trash").font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 18, height: 20).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Remove \(joint.name)")
                .accessibilityLabel("Remove \(joint.name)")
                .accessibilityIdentifier("macpoly.physics.joint.remove")
            }
            if let problem = joint.problem(in: editor.snapshot) {
                Label(problem, systemImage: "exclamationmark.triangle").font(.system(size: 11)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if isOpen {
                Divider()
                PhysicsJointEditor(editor: editor, joint: joint, change: change).id(joint.id)
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(isOpen ? colors.accent.opacity(0.6) : .clear, lineWidth: 1) }
    }

    private func change(_ edit: (inout PhysicsJoint) -> Void) {
        editor.setPhysicsJoints { joints in
            guard let index = joints.firstIndex(where: { $0.id == joint.id }) else { return }
            edit(&joints[index])
        }
    }
}

/// Only what the kind of joint uses.
private struct PhysicsJointEditor: View {
    let editor: DocumentEditorState
    let joint: PhysicsJoint
    let change: ((inout PhysicsJoint) -> Void) -> Void
    @State private var name: String
    @FocusState private var naming: Bool

    init(editor: DocumentEditorState, joint: PhysicsJoint, change: @escaping ((inout PhysicsJoint) -> Void) -> Void) {
        self.editor = editor
        self.joint = joint
        self.change = change
        _name = State(initialValue: joint.name)
    }

    private var unit: LengthUnit { editor.snapshot.displayUnit }

    var body: some View {
        PhysicsLabeled(title: "Name") {
            TextField("Name", text: $name)
                .textFieldStyle(.plain).font(.system(size: 12)).focused($naming)
                .padding(.horizontal, 6).padding(.vertical, 3.5)
                .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .onSubmit(rename)
                .onChange(of: naming) { if !naming { rename() } }
                .onChange(of: joint.name) { name = joint.name }
                .accessibilityLabel("Joint name")
                .accessibilityIdentifier("macpoly.physics.joint.name")
        }
        PhysicsLabeled(title: "Kind") {
            Picker("Kind", selection: Binding(get: { joint.kind }, set: { kind in change { $0.change(to: kind) } })) {
                ForEach(PhysicsJoint.Kind.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) }
            }
            .labelsHidden().controlSize(.small).help(joint.kind.line)
            .accessibilityIdentifier("macpoly.physics.joint.kind")
        }
        PhysicsLabeled(title: "Joined To") {
            Picker("Joined To", selection: Binding(get: { joint.second }, set: { id in change { $0.join(to: id) } })) {
                Text("The World").tag(ObjectID?.none)
                Divider()
                ForEach(others, id: \.id) { Text($0.name).tag(ObjectID?.some($0.id)) }
            }
            .labelsHidden().controlSize(.small)
            .help("What holds \(editor.snapshot.objects[joint.first]?.name ?? "the object")")
            .accessibilityIdentifier("macpoly.physics.joint.second")
        }
        // The way a ball joint points matters only to the cone that limits it.
        if let title = joint.kind.axisTitle, joint.kind != .ball { axis(title) }
        if let limits = joint.kind.limits { limitRows(limits) }
        if let title = joint.kind.axisTitle, joint.kind == .ball, joint.hasLimits { axis(title) }
        if joint.kind.hasMotor { motor }
        if joint.kind == .spring {
            PhysicsRow(quantity: .init(name: "Strength", unit: "N/m", range: 0...1e12), value: joint.springStiffness,
                       identifier: "macpoly.physics.joint.stiffness") { value in change { $0.springStiffness = value } }
                .help("How hard it pulls back. Heavy objects need more.")
            PhysicsRow(quantity: .init(name: "Damping", unit: "N·s/m", range: 0...1e12), value: joint.springDamping,
                       identifier: "macpoly.physics.joint.damping") { value in change { $0.springDamping = value } }
                .help("How soon it stops swinging. 0 swings on.")
        }
        PhysicsToggle(title: "Can Break", value: joint.breakForce != nil, help: "The joint lets go for the rest of the run when it is pulled too hard",
                      identifier: "macpoly.physics.joint.breaks") { on in change { $0.breakForce = on ? 1000 : nil } }
        if let force = joint.breakForce {
            PhysicsRow(quantity: .init(name: "Breaking force", unit: "N", range: 1e-6...1e12), value: force, title: "Breaks Above",
                       identifier: "macpoly.physics.joint.breakForce") { value in change { $0.breakForce = value } }
                .help("Holding up 1 kg on Earth takes about 10 N")
        }
        if joint.second != nil {
            PhysicsToggle(title: "Joined Objects Collide", value: joint.connectedCollide, help: "Off, the two may overlap, which hinges often need",
                          identifier: "macpoly.physics.joint.collide") { on in change { $0.connectedCollide = on } }
        }
        place
    }

    private var others: [SceneObject] {
        editor.snapshot.objectOrder.compactMap { editor.snapshot.objects[$0] }.filter { $0.id != joint.first && $0.kind.meshData != nil }
    }

    private func rename() {
        let new = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard new != joint.name else { return }
        guard !new.isEmpty, new.count <= 160 else { name = joint.name; return }
        change { $0.name = new }
    }

    private func axis(_ title: String) -> some View {
        let placement = PhysicsJointPlacement(snapshot: editor.snapshot), current = placement.axis(joint)
        return PhysicsLabeled(title: title) {
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { index in
                    PhysicsChip(title: ["X", "Y", "Z"][index], isChosen: current == index) {
                        change { $0.rotation = placement.rotation(axis: index, on: joint.first) }
                    }
                    .help("\(title) the world's \(["X", "Y", "Z"][index]) axis")
                    .accessibilityLabel("\(title) \(["X", "Y", "Z"][index])")
                    .accessibilityIdentifier("macpoly.physics.joint.axis.\(["x", "y", "z"][index])")
                }
            }
        }
    }

    @ViewBuilder private func limitRows(_ limits: PhysicsJoint.Kind.Limits) -> some View {
        PhysicsToggle(title: limits.title, value: joint.hasLimits, help: limits.help, identifier: "macpoly.physics.joint.limits") { on in
            change { $0.setLimits(on) }
        }
        if joint.hasLimits {
            if let lower = limits.lower {
                PhysicsRow(quantity: quantity(lower, limits, limits.range.lowerBound...min(joint.upperLimit ?? .infinity, limits.range.upperBound)),
                           value: joint.lowerLimit, title: lower, placeholder: "Free", identifier: "macpoly.physics.joint.lower") { value in change { $0.lowerLimit = value } }
            }
            PhysicsRow(quantity: quantity(limits.upper, limits, max(limits.lower == nil ? -.infinity : joint.lowerLimit ?? -.infinity, limits.range.lowerBound)...limits.range.upperBound),
                       value: joint.upperLimit, title: limits.upper, placeholder: "Free", identifier: "macpoly.physics.joint.upper") { value in change { $0.upperLimit = value } }
        }
    }

    private func quantity(_ title: String, _ limits: PhysicsJoint.Kind.Limits, _ range: ClosedRange<Double>) -> PhysicsQuantity {
        let name = "‘\(title)’"
        return limits.isAngle ? .degrees(name, range: range) : .length(name, in: unit, range: range)
    }

    @ViewBuilder private var motor: some View {
        let turns = joint.kind == .hinge
        PhysicsToggle(title: "Motor", value: joint.motorSpeed != nil, help: turns ? "Turns the hinge by itself" : "Moves the slider by itself",
                      identifier: "macpoly.physics.joint.motor") { on in change { $0.motorSpeed = on ? (turns ? .pi / 2 : 1) : nil } }
        if let speed = joint.motorSpeed {
            PhysicsRow(quantity: turns ? .degrees("Speed", range: -1e4...1e4, unit: "°/s") : .init(name: "Speed", unit: "m/s", range: -1e4...1e4),
                       value: speed, identifier: "macpoly.physics.joint.motorSpeed") { value in change { $0.motorSpeed = value } }
                .help("A minus sign turns it around")
            PhysicsRow(quantity: .init(name: "Greatest \(turns ? "torque" : "force")", unit: turns ? "N·m" : "N", range: 0...1e12),
                       value: joint.motorStrength, title: "Strength", identifier: "macpoly.physics.joint.motorStrength") { value in change { $0.motorStrength = value } }
                .help("The most \(turns ? "torque" : "force") the motor may use. A weak motor stalls under load.")
        }
    }

    @ViewBuilder private var place: some View {
        let placement = PhysicsJointPlacement(snapshot: editor.snapshot), first = editor.snapshot.objects[joint.first]?.name ?? "Object"
        point(joint.kind.hasSecondPoint ? "Holds \(first) At" : "Place in the World", placement.worldPosition(joint), "macpoly.physics.joint.place") { world in
            change { $0.position = placement.local(world, on: joint.first) }
        }
        if joint.kind.hasSecondPoint {
            let second = joint.second.flatMap { editor.snapshot.objects[$0]?.name }, held = placement.secondPlace(joint)
            VStack(alignment: .leading, spacing: 5) {
                Text(second.map { "Attach to \($0) At" } ?? "Attach to the World At").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                HStack(spacing: 6) {
                    PhysicsChip(title: second == nil ? "Starting Place" : "Center", isChosen: joint.secondPosition == nil) { change { $0.secondPosition = nil } }
                        .help(second.map { "The center of mass of \($0)" } ?? "Where \(first) is held when the motion starts")
                        .accessibilityIdentifier("macpoly.physics.joint.attach.center")
                    PhysicsChip(title: "Chosen Point", isChosen: joint.secondPosition != nil) {
                        if joint.secondPosition == nil { change { $0.secondPosition = held.local } }
                    }
                    .help("Shows the point, so that you can move it")
                    .accessibilityIdentifier("macpoly.physics.joint.attach.point")
                }
            }
            if joint.secondPosition != nil {
                point("Chosen Point", held.world, "macpoly.physics.joint.secondPlace") { world in
                    change { $0.secondPosition = joint.second.map { placement.local(world, on: $0) } ?? world }
                }
            }
        }
    }

    /// Every place is shown in the world, wherever it is stored.
    private func point(_ title: String, _ world: SIMD3<Double>, _ identifier: String, set: @escaping (SIMD3<Double>) -> Void) -> some View {
        PhysicsVectorRow(title: title, quantity: .length("Place", in: unit, range: -1e9...1e9), values: (0..<3).map { world[$0] }, identifier: identifier) { axis, value in
            var moved = world
            moved[axis] = value
            set(moved)
        }
        .help("Measured in the world")
    }
}
