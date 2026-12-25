import PolyCore
import PolyEvaluation
import SwiftUI

/// Physics of the selected objects: what they do, how they feel, what holds them, and the run.
struct PhysicsSection: View {
    let editor: DocumentEditorState
    var showsMore = false

    var body: some View {
        let chosen = editor.physicsSelection
        StudioSection("Physics", systemImage: "atom", open: chosen.hasPhysics, identifier: "macpoly.inspector.physics") {
            if chosen.hasPhysics {
                Toggle("Takes part", isOn: Binding(get: { chosen.common(\.isEnabled) ?? false },
                                                  set: { on in editor.setPhysics(chosen.changing { $0.isEnabled = on }) }))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                    .disabled(chosen.locked != nil)
                    .help("Off, physics ignores the object and keeps its settings")
                    .accessibilityLabel("Takes part in physics")
                    .accessibilityIdentifier("macpoly.physics.enabled")
            }
        } content: {
            PhysicsSettings(editor: editor, chosen: chosen, showsMore: showsMore)
                // Another selection starts with fresh fields, so half-typed text never lands on the wrong object.
                .id(chosen.ids)
        }
    }
}

private struct PhysicsSettings: View {
    let editor: DocumentEditorState
    let chosen: PhysicsSelection
    let showsMore: Bool

    private var kind: ObjectPhysics.Kind? { chosen.kind }

    /// Joints hold solid objects. One that was made before an object turned to cloth stays in sight.
    private var hasJoints: Bool {
        guard chosen.settings.allSatisfy(\.isDeformable) else { return true }
        return editor.snapshot.physics?.joints.contains { chosen.ids.contains($0.first) || $0.second.map(chosen.ids.contains) == true } == true
    }

    var body: some View {
        if let locked = chosen.locked {
            StudioHint("‘\(locked)’ is locked. Unlock it in the scene panel to change its physics.")
        }
        Group {
            if !chosen.hasPhysics {
                StudioHint(chosen.objects.count > 1 ? "What should these \(chosen.objects.count) objects do when the scene plays?"
                           : "What should \(chosen.objects.first?.name ?? "it") do when the scene plays?")
            }
            kinds
            if let note = chosen.note { StudioHint(note) }
        }
        .disabled(chosen.locked != nil)
        if chosen.hasPhysics {
            if chosen.common(\.isEnabled) == false {
                StudioHint("Physics is off for \(chosen.objects.count == 1 ? "this object" : "these objects"). Turn it on with the switch above.")
            }
            PhysicsRunCard(editor: editor)
            if let kind {
                Group { settings(kind) }.disabled(chosen.locked != nil)
            }
            if hasJoints {
                Divider()
                PhysicsJointsOfSelection(editor: editor, chosen: chosen)
            }
            Divider()
            Button("Remove Physics", role: .destructive) { editor.setPhysics(chosen.removing) }
                .controlSize(.small)
                .disabled(chosen.locked != nil)
                .help(chosen.objects.count == 1 ? "Takes this object out of physics" : "Takes these objects out of physics")
                .accessibilityIdentifier("macpoly.physics.remove")
        }
    }

    // MARK: - Kind

    @ViewBuilder private var kinds: some View {
        let compact = chosen.hasPhysics
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: compact ? 6 : 8), count: compact ? 4 : 2), spacing: 8) {
            ForEach(ObjectPhysics.Kind.allCases, id: \.self) { item in
                PhysicsKindButton(kind: item, compact: compact, isChosen: kind == item) {
                    if kind != item { editor.choosePhysics(item) }
                }
            }
        }
    }

    // MARK: - Settings

    private func change(_ edit: (inout ObjectPhysics) -> Void) { editor.setPhysics(chosen.changing(edit)) }

    private func row(_ quantity: PhysicsQuantity, _ path: WritableKeyPath<ObjectPhysics, Double>, _ name: String,
                     title: String? = nil, slider: ClosedRange<Double>? = nil) -> PhysicsRow {
        PhysicsRow(quantity: quantity, value: chosen.common(path), title: title, slider: slider, identifier: "macpoly.physics.\(name)") { value in
            change { $0[keyPath: path] = value }
        }
    }

    private func toggle(_ title: String, _ path: WritableKeyPath<ObjectPhysics, Bool>, _ name: String, help: String) -> PhysicsToggle {
        PhysicsToggle(title: title, value: chosen.common(path), help: help, identifier: "macpoly.physics.\(name)") { on in
            change { $0[keyPath: path] = on }
        }
    }

    @ViewBuilder private func settings(_ kind: ObjectPhysics.Kind) -> some View {
        switch kind {
        case .rigid:
            mass
            bounce
            friction
            shape(kind)
            PhysicsMore(identifier: "macpoly.physics.more", isOpen: showsMore) {
                vector("Starting Speed", .init(name: "Starting speed", unit: "m/s", range: -1e5...1e5), \.velocity, "velocity")
                vector("Starting Spin", .degrees("Starting spin", range: -1e4...1e4, unit: "°/s"), \.angularVelocity, "spin")
                row(.percent("Air resistance"), \.linearDamping, "linearDamping", title: "Air Resistance", slider: 0...1)
                    .help("The share of its speed that the object loses every second")
                row(.percent("Spin resistance"), \.angularDamping, "angularDamping", title: "Spin Resistance", slider: 0...1)
                    .help("The share of its spin that the object loses every second")
                toggle("Wait for a Touch", \.startsAsleep, "startsAsleep", help: "The object stays still until something hits it, or a force is strong enough to move it")
                release
                groups
            }
        case .obstacle:
            bounce
            friction
            shape(kind)
            PhysicsMore(identifier: "macpoly.physics.more", isOpen: showsMore) { groups }
        case .cloth, .soft:
            if let note = chosen.coarseNote(in: editor.snapshot) {
                VStack(alignment: .leading, spacing: 8) {
                    StudioHint(note)
                    Button("Make It Finer") { editor.refineForPhysics() }
                        .controlSize(.small)
                        .disabled(editor.hasActivePreview)
                        .help("Splits the faces so that it can fold. The outline stays the same.")
                        .accessibilityIdentifier("macpoly.physics.refine")
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            fabrics
            if kind == .soft {
                row(.percent("Volume", range: 0.05...20), \.fabric.volume, "volume", slider: 0.5...2)
                    .help("100% keeps the size it has. More inflates it, less lets air out.")
            }
            row(.percent("Stretch stiffness"), \.fabric.stretch, "stretch", title: "Stretch Stiffness", slider: 0...1).help("0% stretches like chewing gum. 100% keeps its length.")
            row(.percent("Bend stiffness"), \.fabric.bend, "bend", title: "Bend Stiffness", slider: 0...1).help("0% folds like silk. 100% stays flat like card.")
            mass
            PhysicsPinControls(editor: editor, chosen: chosen)
            PhysicsMore(identifier: "macpoly.physics.more", isOpen: showsMore) {
                row(.percent("Slant stiffness"), \.fabric.shear, "shear", title: "Slant Stiffness", slider: 0...1).help("How well squares keep from slanting into diamonds")
                row(.percent("Settling"), \.fabric.damping, "damping", slider: 0...1).help("How soon ripples and wobbles die down")
                row(.init(name: "Air drag", range: 0...10), \.fabric.airDrag, "airDrag", title: "Air Drag", slider: 0...1)
                    .help("How strongly wind and air catch the surface")
                friction
                row(.length("Thickness", in: editor.snapshot.displayUnit, range: 1e-5...10), \.fabric.thickness, "thickness")
                    .help("The gap kept between the surface and anything it touches")
                toggle("Collide With Itself", \.fabric.selfCollision, "selfCollision", help: "Keeps folds from passing through each other. It takes longer.")
                groups
            }
        }
    }

    private var mass: some View { row(.mass, \.mass, "mass").help("The weight of the whole object. Heavier objects push lighter ones around.") }
    private var bounce: some View {
        row(.percent("Bounce"), \.bounce, "bounce", slider: 0...1).help("0% lands dead. 100% bounces back to the same height.")
    }
    private var friction: some View {
        row(.init(name: "Friction", range: 0...10), \.friction, "friction", slider: 0...1).help("0 slides like ice. 1 grips like rubber.")
    }

    private func vector(_ title: String, _ quantity: PhysicsQuantity, _ path: WritableKeyPath<ObjectPhysics, SIMD3<Double>>, _ name: String) -> some View {
        PhysicsVectorRow(title: title, quantity: quantity, values: [\SIMD3<Double>.x, \.y, \.z].map { chosen.common(path.appending(path: $0)) },
                         identifier: "macpoly.physics.\(name)") { axis, value in
            change { $0[keyPath: path][axis] = value }
        }
    }

    private func shape(_ kind: ObjectPhysics.Kind) -> some View {
        let hasAsset = chosen.objects.allSatisfy { $0.gameAsset?.collisions.isEmpty == false }
        let shapes = ObjectPhysics.Shape.allCases.filter { ($0 != .mesh || kind == .obstacle) && ($0 != .gameAsset || hasAsset) }
        let current = chosen.common(\.shape)
        return VStack(alignment: .leading, spacing: 4) {
            PhysicsLabeled(title: "Shape") {
                Picker("Shape", selection: Binding(get: { current }, set: { new in if let new { change { $0.shape = new } } })) {
                    if current == nil { Text("Mixed").tag(ObjectPhysics.Shape?.none) }
                    ForEach(shapes, id: \.self) { Text($0.title).tag(ObjectPhysics.Shape?.some($0)) }
                }
                .labelsHidden().controlSize(.small)
                .help(kind == .obstacle ? "The simple shape that others hit" : "The simple shape that hits others. The exact surface is for obstacles only.")
                .accessibilityIdentifier("macpoly.physics.shape")
            }
            if let text = Self.hint(current, kind) { StudioHint(text) }
        }
    }

    private static func hint(_ shape: ObjectPhysics.Shape?, _ kind: ObjectPhysics.Kind) -> String? {
        switch shape {
        case .automatic: kind == .obstacle ? "Others hit the surface you see." : "A tight wrap. Holes and dents are filled."
        case .capsule, .cylinder: "Lies along the longest side."
        case .hull: "A tight wrap. Holes and dents are filled."
        case .gameAsset: "Uses the collision shapes from Game Asset."
        default: nil
        }
    }

    @ViewBuilder private var release: some View {
        let held = chosen.common(\.releaseFrame)
        let isHeld: Bool? = held.map { $0 != nil } ?? (chosen.settings.allSatisfy { $0.releaseFrame != nil } ? true : nil)
        let start = editor.snapshot.physics?.world.startFrame ?? 0
        PhysicsToggle(title: "Follow Keys First", value: isHeld, help: "The object plays its own animation until a frame you choose, then falls with the speed it has",
                      identifier: "macpoly.physics.held") { on in change { $0.releaseFrame = on ? start + 24 : nil } }
        if isHeld == true {
            PhysicsRow(quantity: .init(name: "Release frame", range: -1e6...1e6, isWhole: true), value: held.flatMap { $0 }.map(Double.init),
                       title: "Let Go at Frame", identifier: "macpoly.physics.releaseFrame") { value in change { $0.releaseFrame = Int(value) } }
        }
    }

    private var groups: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Collision Groups").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                ForEach(0..<8, id: \.self) { index in
                    PhysicsGroupButton(number: index + 1, isOn: chosen.settings.allSatisfy { $0.collisionGroups & (1 << index) != 0 }) { on in
                        change { if on { $0.collisionGroups |= 1 << index } else { $0.collisionGroups &= ~(1 << index) } }
                    }
                }
            }
            StudioHint(chosen.settings.contains { $0.collisionGroups == 0 } ? "In no group, so it passes through everything."
                       : "Objects collide when they share a group.")
        }
    }

    private var fabrics: some View {
        let presets = chosen.settings.map(\.fabric.preset)
        let current = presets.allSatisfy { $0 == presets.first } ? presets.first ?? nil : nil
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Material").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                if current == nil { Text("Custom").font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(PhysicsFabric.Preset.allCases, id: \.self) { preset in
                    PhysicsChip(title: preset.rawValue.capitalized, isChosen: current == preset) { change { $0.fabric = $0.fabric.applying(preset) } }
                        .help("Sets the stiffness and air drag of \(preset.rawValue)")
                        .accessibilityIdentifier("macpoly.physics.fabric.\(preset.rawValue)")
                }
            }
        }
    }
}

/// A large card with a sentence while nothing is chosen, a small tile afterwards.
private struct PhysicsKindButton: View {
    @Environment(\.studioColors) private var colors
    @Environment(\.isEnabled) private var isEnabled
    let kind: ObjectPhysics.Kind
    let compact: Bool
    let isChosen: Bool
    let action: () -> Void
    @State private var hovering = false

    /// A choice that cannot be changed is gray, so that its name stays readable.
    private var isFilled: Bool { isChosen && isEnabled }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 8 : 10, style: .continuous)
        Button(action: action) {
            Group {
                if compact {
                    VStack(spacing: 4) {
                        Image(systemName: kind.symbol).font(.system(size: 14, weight: .semibold)).frame(height: 17)
                        Text(kind.title).font(.system(size: 11, weight: isChosen ? .semibold : .medium)).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity).frame(height: 46)
                    .foregroundStyle(isFilled ? colors.onAccent : Color.primary.opacity(0.85))
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Image(systemName: kind.symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(colors.accent)
                            .frame(width: 32, height: 32)
                            .background(colors.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        Text(kind.title).font(.system(size: 13, weight: .semibold))
                        Text(kind.line).font(.system(size: 11)).foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading).lineLimit(3, reservesSpace: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background(isFilled ? colors.accent : Color.primary.opacity(isChosen ? 0.22 : hovering ? 0.11 : 0.055), in: shape)
            .overlay { shape.strokeBorder(Color.primary.opacity(isChosen ? 0 : hovering ? 0.22 : 0.07), lineWidth: 1) }
            .opacity(isEnabled ? 1 : isChosen ? 0.75 : 0.4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(kind.line)
        .accessibilityLabel(kind.title)
        .accessibilityHint(kind.line)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier("macpoly.physics.kind.\(kind.rawValue)")
    }
}

/// A small named choice, filled when chosen.
struct PhysicsChip: View {
    @Environment(\.studioColors) private var colors
    @Environment(\.isEnabled) private var isEnabled
    let title: String
    let isChosen: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 11.5, weight: isChosen ? .semibold : .medium)).lineLimit(1)
                .foregroundStyle(isChosen ? colors.onAccent : Color.primary.opacity(0.85))
                .frame(maxWidth: .infinity).frame(height: 24)
                .background(isChosen ? colors.accent : Color.primary.opacity(hovering ? 0.11 : 0.055), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .opacity(isEnabled ? 1 : 0.4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

private struct PhysicsGroupButton: View {
    let number: Int
    let isOn: Bool
    let set: (Bool) -> Void

    var body: some View {
        PhysicsChip(title: "\(number)", isChosen: isOn) { set(!isOn) }
            .help(isOn ? "In group \(number). Click to leave it." : "Click to join group \(number)")
            .accessibilityLabel("Collision group \(number)")
            .accessibilityIdentifier("macpoly.physics.group.\(number)")
    }
}

/// Points of cloth and soft bodies that hold still or follow another object.
private struct PhysicsPinControls: View {
    let editor: DocumentEditorState
    let chosen: PhysicsSelection

    private enum Holder: Hashable { case mixed, own, object(ObjectID) }

    private var count: Int { chosen.settings.reduce(0) { $0 + $1.fabric.pinnedVertexIDs.count } }

    var body: some View {
        let editing = editor.selection.mode == .edit
        let points = editing ? chosen.ids.reduce(0) { $0 + PhysicsPins.chosen(on: $1, selection: editor.selection, in: editor.snapshot).count } : 0
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: count > 0 ? "pin.fill" : "pin").font(.system(size: 11)).foregroundStyle(.secondary)
                Text(PhysicsPins.countText(count)).font(.system(size: 12, weight: .medium))
                    .accessibilityIdentifier("macpoly.physics.pinCount")
                Spacer(minLength: 4)
                if count > 0 {
                    Button("Unpin All") { editor.setPhysics(chosen.changing { $0.fabric.pinnedVertexIDs = [] }) }
                        .controlSize(.mini)
                        .help("Lets every point move freely")
                        .accessibilityIdentifier("macpoly.physics.unpinAll")
                }
            }
            if editing {
                HStack(spacing: 8) {
                    Button("Pin Selected Points") { editor.setPhysicsPins(true) }
                        .buttonStyle(.studioPrimary)
                        .help(points == 0 ? "Select points on the shape first" : "The selected points hold still")
                        .accessibilityIdentifier("macpoly.physics.pin")
                    Button("Unpin") { editor.setPhysicsPins(false) }
                        .help(points == 0 ? "Select points on the shape first" : "The selected points move freely again")
                        .accessibilityIdentifier("macpoly.physics.unpin")
                }
                .controlSize(.small)
                .disabled(points == 0)
                StudioHint(points == 0 ? "Click points on the shape. Hold Shift to select more." : points == 1 ? "1 point selected." : "\(points.formatted()) points selected.")
            } else {
                if count == 0 { StudioHint("Pin points to hang it up, like a flag on its pole.") }
                Button("Choose Points…") {
                    editor.setInteractionMode(.edit)
                    editor.setComponentDomain(.vertex)
                }
                .controlSize(.small)
                .help("Opens Edit mode, where you select the points to pin")
                .accessibilityIdentifier("macpoly.physics.choosePoints")
            }
            if count > 0 { holder }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var holder: some View {
        let target = chosen.common(\.fabric.pinTarget)
        let current: Holder = target == nil ? .mixed : target!.map(Holder.object) ?? .own
        let others = editor.snapshot.objectOrder.compactMap { editor.snapshot.objects[$0] }.filter { !chosen.ids.contains($0.id) }
        return HStack(spacing: 8) {
            Text("Pinned To").font(.system(size: 12))
            Picker("Pinned To", selection: Binding(get: { current }, set: { new in
                switch new {
                case .mixed: break
                case .own: editor.setPhysics(chosen.changing { $0.fabric.pinTarget = nil })
                case .object(let id): editor.setPhysics(chosen.changing { $0.fabric.pinTarget = id })
                }
            })) {
                if current == .mixed { Text("Mixed").tag(Holder.mixed) }
                Text("Its Own Place").tag(Holder.own)
                if !others.isEmpty { Divider() }
                ForEach(others, id: \.id) { Text($0.name).tag(Holder.object($0.id)) }
            }
            .labelsHidden().controlSize(.small)
            .help("Choose an object, such as a flagpole, and the pinned points move with it")
            .accessibilityIdentifier("macpoly.physics.pinTarget")
        }
    }
}
