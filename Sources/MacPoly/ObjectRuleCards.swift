import PolyCore
import PolyEvaluation
import PolyMetal
import SwiftUI
import simd

/// The rules that an object can get, grouped by what they are for.
struct ObjectRuleMenu: View {
    let editor: DocumentEditorState
    let owner: ObjectID

    var body: some View {
        ForEach(ObjectRuleChoice.Group.allCases) { group in
            Section(group.rawValue) {
                ForEach(group.choices) { choice in
                    Button { editor.boneAttach.add(choice, to: owner, editor: editor) } label: {
                        Label(choice.target == .nothing ? choice.title : choice.title + "…", systemImage: choice.symbol)
                    }
                    .help(choice.help)
                    .disabled(waits(choice))
                }
            }
        }
    }

    /// Nothing to click yet. A surface can also be a level floor.
    private func waits(_ choice: ObjectRuleChoice) -> Bool {
        let scene = editor.snapshot
        return switch choice.target {
        case .nothing: false
        case .curve: !scene.objects.keys.contains { $0 != owner && scene.curveSource(for: $0) != nil }
        case .object, .objectOrBone: choice != .stayOnSurface && scene.objects.count < 2
        }
    }
}

/// What the evaluation has to say about a rule at the shown frame, and what its settings would lead to.
struct ObjectRuleRemarks: View {
    let editor: DocumentEditorState
    let owner: ObjectID
    let constraint: ObjectConstraint

    var body: some View {
        ForEach(texts, id: \.self) { MissingLinkNote($0) }
    }

    private var texts: [String] {
        guard constraint.enabled else { return [] }
        if case .rule(.move(let rule, _)) = constraint.kind, rule.passesFullCircle { return ObjectRuleSetup.warning(rule).map { [$0] } ?? [] }
        let name = "‘\(constraint.shownName)’", all = ObjectRuleSetup.remarks(on: owner, in: editor.currentPacket?.diagnostics ?? [])
        // A remark about the ground names the ground instead of the rule.
        if case .rule(.surface) = constraint.kind { return all.filter { $0.contains(name) || $0.contains("is beside") } }
        return all.filter { $0.contains(name) }
    }
}

struct ObjectRuleControls: View {
    let editor: DocumentEditorState
    let owner: SceneObject
    let constraint: ObjectConstraint
    let rule: ObjectRule
    let choices: [SceneObject]

    private func set(_ rule: ObjectRule) {
        guard editor.personMayEdit() else { return }
        do { try rule.validate() } catch { return editor.reportTransientError(error.localizedDescription) }
        var changed = constraint
        changed.kind = .rule(rule)
        guard changed != constraint else { return }
        _ = editor.commit(.updateConstraint(objectID: owner.id, constraint: changed))
    }

    private func attempt(_ work: () throws -> ObjectConstraint) {
        guard editor.personMayEdit() else { return }
        do { _ = editor.commit(.updateConstraint(objectID: owner.id, constraint: try work())) } catch { editor.reportTransientError(error.localizedDescription) }
    }

    private func target(_ title: String = "Target", nothing: String = "None") -> some View {
        ConstraintTargetMenu(editor: editor, owner: owner.id, constraint: constraint, choices: choices, title: title, nothing: nothing)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            switch rule {
            case .distance(let value, let id): distance(value, id)
            case .surface(let value, let id): surface(value, id)
            case .match: target()
            case .limitScale(let smallest, let largest):
                size("Smallest", smallest, "Off") { set(.limitScale(smallest: $0, largest: largest)) }
                size("Largest", largest, "Off") { set(.limitScale(smallest: smallest, largest: $0)) }
            case .mix(let members): mix(members)
            case .move(let value, let id): move(value, id)
            }
        }
        .font(.caption).controlSize(.mini)
    }

    // MARK: - Keep a Distance

    @ViewBuilder private func distance(_ value: DistanceRule, _ id: ObjectID?) -> some View {
        let change: ((inout DistanceRule) -> Void) -> Void = { edit in var next = value; edit(&next); set(.distance(next, to: id)) }
        target()
        Picker("Like", selection: Binding(get: { value.way }, set: { way in change { $0.way = way } })) {
            Text("Rod").tag(DistanceRule.Way.rod)
            Text("Rope").tag(DistanceRule.Way.rope)
            Text("Bumper").tag(DistanceRule.Way.bumper)
        }
        .pickerStyle(.segmented)
        .help("A rod keeps the distance exactly, a rope at most, a bumper at least.")
        HStack(spacing: 6) {
            RuleNumber(title: "Distance", unit: "m", value: value.length) { length in change { $0.length = length } }
            Button("Use Current") {
                guard let leader = ObjectRuleSetup.Leader(constraint) else { return }
                attempt {
                    var next = value, changed = constraint
                    next.length = try ObjectRuleSetup.distance(owner.id, leader, without: constraint.id, in: editor.snapshot, at: BoneAttachTool.moment(editor))
                    changed.kind = .rule(.distance(next, to: id))
                    return changed
                }
            }
            .disabled(rule.waits && constraint.targetBone == nil)
            .help("Take the distance where the object would be without this rule")
        }
        Picker("Slides", selection: Binding(get: { value.slide }, set: { axis in change { $0.slide = axis } })) {
            Text("Freely").tag(Axis3D?.none)
            ForEach(Axis3D.allCases, id: \.self) { Text("Along \($0.rawValue.uppercased())").tag(Axis3D?.some($0)) }
        }
        .help("Along one axis it moves like a piston in its cylinder.")
    }

    // MARK: - Stay on a Surface

    @ViewBuilder private func surface(_ value: SurfaceRule, _ id: ObjectID?) -> some View {
        let change: ((inout SurfaceRule) -> Void) -> Void = { edit in var next = value; edit(&next); set(.surface(next, on: id)) }
        target("Ground", nothing: "Level Floor")
        Picker("Way", selection: Binding(get: { value.way }, set: { way in
            attempt {
                var next = value, changed = constraint
                next.way = way
                changed.kind = .rule(.surface(next, on: id))
                return try FootTilt.keepingHeight(changed, after: constraint, owner.id, in: editor.snapshot, at: BoneAttachTool.moment(editor))
            }
        })) {
            Text("Rest on it").tag(SurfaceRule.Way.rest)
            Text("Never go through it").tag(SurfaceRule.Way.neverThrough)
            Text("Ride over it").tag(SurfaceRule.Way.ride)
        }
        .help("Riding keeps the object’s own ups and downs, so that a walking foot still lifts.")
        HStack(spacing: 6) {
            RuleNumber(title: "Gap", unit: "m", value: value.gap) { gap in change { $0.gap = gap } }
                .help(owner.kind.meshData == nil ? "The space between the pivot and the ground, because this has no shape of its own."
                                                 : "The space between the underside and the ground. At 0 they touch.")
            if id == nil || value.way == .ride { RuleNumber(title: "Floor", unit: "m", value: value.level) { level in change { $0.level = level } } }
        }
        if id != nil {
            Toggle("Lean with the slope", isOn: Binding(get: { value.leans }, set: { on in change { $0.leans = on } }))
            if value.leans { RuleNumber(title: "Width", unit: "m", value: value.width) { width in change { $0.width = width } }.help("How wide it stands. The slope is taken over this width.") }
            HStack(spacing: 6) {
                Toggle("Pass by roofs", isOn: Binding(get: { value.headroom != nil }, set: { on in change { $0.headroom = on ? 1 : nil } }))
                    .help("Ignore everything higher than this above the object, such as the ceiling of a house.")
                if let headroom = value.headroom { RuleNumber(title: "Above", unit: "m", value: headroom) { height in change { $0.headroom = height } } }
            }
        }
        if let id, ObjectRuleSetup.usesPlainShape(of: id, in: editor.snapshot) {
            StudioHint("“\(editor.snapshot.objects[id]?.name ?? "The ground")” is shaped by bones, nodes or other objects. Its plain shape counts as the ground.")
        }
    }

    // MARK: - Limit Scale

    private func size(_ title: String, _ value: SIMD3<Double>?, _ off: String, _ change: @escaping (SIMD3<Double>?) -> Void) -> some View {
        HStack(spacing: 6) {
            Toggle(title, isOn: Binding(get: { value != nil }, set: { change($0 ? simd_max(simd_abs(owner.transform.scale), SIMD3(repeating: 1e-3)) : nil) }))
                .frame(width: 78, alignment: .leading)
            if let value {
                ForEach(0..<3, id: \.self) { axis in
                    RuleNumber(title: ["X", "Y", "Z"][axis], unit: "", value: value[axis], spoken: "\(title) size \(["X", "Y", "Z"][axis])") { number in
                        var next = value
                        next[axis] = number
                        change(next)
                    }
                }
            } else { Text(off).foregroundStyle(.secondary) }
        }
    }

    // MARK: - Follow a Mix

    @ViewBuilder private func mix(_ members: [MixMember]) -> some View {
        let total = members.reduce(0) { $0 + $1.share }
        ForEach(Array(members.enumerated()), id: \.offset) { index, member in
            let name = member.bone.map { editor.boneAttach.name(of: $0, editor) } ?? member.objectID.flatMap { editor.snapshot.objects[$0]?.name } ?? "Deleted Object"
            HStack(spacing: 6) {
                Text(name).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                    .help(member.bone.map(editor.snapshot.boneName) ?? name)
                RuleNumber(title: "", unit: "", value: member.share, spoken: "Share of \(name)") { share in
                    var next = members
                    next[index].share = share
                    set(.mix(next))
                }
                .frame(width: 52)
                Text(total > 0 ? "\(Int((member.share / total * 100).rounded()))%" : "–").monospacedDigit().foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                Button {
                    var next = members
                    next.remove(at: index)
                    set(.mix(next))
                } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .disabled(members.count == 1)
                    .help("Take it out of the mix").accessibilityLabel("Remove \(name) from the mix")
            }
        }
        Button { editor.boneAttach.choosePart(of: constraint.id, on: owner.id, editor: editor) } label: { Label("Add by Click in Canvas", systemImage: "scope") }
            .disabled(members.count >= ObjectRule.mostMembers)
            .help("Click another object or bone that it should follow too")
        if owner.parentID != nil { StudioHint("While it follows the mix, its parent does not move it.") }
    }

    // MARK: - Move in Step With

    @ViewBuilder private func move(_ value: LinkedMovement, _ id: ObjectID?) -> some View {
        target()
        let ready = !(rule.waits && constraint.targetBone == nil)
        channel("When that", value.source, verbs: ["moves along", "turns around", "changes size in"], enabled: ready) { source in restart(value, source, value.result, id) }
        channel("this", value.result, verbs: ["moves along", "turns around", "changes size in"], enabled: ready) { result in restart(value, value.source, result, id) }
        if value.isSet {
            HStack(spacing: 6) {
                RuleNumber(title: "From", unit: "", value: value.source.start) { number in change(value, id) { $0.source.start = number } }
                RuleNumber(title: "to", unit: unit(value.source), value: value.source.end) { number in change(value, id) { $0.source.end = number } }
            }
            HStack(spacing: 6) {
                RuleNumber(title: "gives", unit: "", value: value.result.start) { number in change(value, id) { $0.result.start = number } }
                RuleNumber(title: "to", unit: unit(value.result), value: value.result.end) { number in change(value, id) { $0.result.end = number } }
            }
            Toggle("Go on past both ends", isOn: Binding(get: { value.goesOn }, set: { on in change(value, id) { $0.goesOn = on } }))
            Button("Set Positions Again") { attempt { try ObjectRuleSetup.starting(constraint, of: owner.id, in: editor.snapshot, at: BoneAttachTool.moment(editor)) } }
                .help("Begin anew from where both are now")
        } else if ready {
            StudioHint("The start is set. Now put both in their last position, then choose Set End.")
            HStack(spacing: 6) {
                Button("Set Start") { attempt { try ObjectRuleSetup.starting(constraint, of: owner.id, in: editor.snapshot, at: BoneAttachTool.moment(editor)) } }
                    .help("Take where both are now as the first position")
                Button("Set End") {
                    attempt {
                        let next = try ObjectRuleSetup.marking(true, constraint, of: owner.id, in: editor.snapshot, at: BoneAttachTool.moment(editor))
                        guard case .rule(.move(let rule, _)) = next.kind, rule.isSet else {
                            throw PolyCoreError.invalidOperation("What it moves along with has not moved in this direction yet. Move it to its last position, or choose another direction.")
                        }
                        return next
                    }
                }
                .help("Take where both are now as the last position")
            }
        }
    }

    private func unit(_ channel: LinkedMovement.Channel) -> String { channel.kind == .turn ? "°" : channel.kind == .move ? "m" : "" }

    private func change(_ value: LinkedMovement, _ id: ObjectID?, _ edit: (inout LinkedMovement) -> Void) {
        var next = value
        edit(&next)
        set(.move(next, with: id))
    }

    /// Another direction has other numbers, so both positions are taken anew.
    private func restart(_ value: LinkedMovement, _ source: LinkedMovement.Channel, _ result: LinkedMovement.Channel, _ id: ObjectID?) {
        attempt {
            var next = value, changed = constraint
            (next.source, next.result) = (source, result)
            changed.kind = .rule(.move(next, with: id))
            return try ObjectRuleSetup.starting(changed, of: owner.id, in: editor.snapshot, at: BoneAttachTool.moment(editor))
        }
    }

    private func channel(_ title: String, _ value: LinkedMovement.Channel, verbs: [String], enabled: Bool, _ change: @escaping (LinkedMovement.Channel) -> Void) -> some View {
        HStack(spacing: 4) {
            Text(title).frame(width: 58, alignment: .leading)
            Picker(title, selection: Binding(get: { value.kind }, set: { var next = value; next.kind = $0; change(next) })) {
                Text(verbs[0]).tag(LinkedMovement.Channel.Kind.move)
                Text(verbs[1]).tag(LinkedMovement.Channel.Kind.turn)
                Text(verbs[2]).tag(LinkedMovement.Channel.Kind.size)
            }
            .labelsHidden()
            Picker("\(title), axis", selection: Binding(get: { value.axis }, set: { var next = value; next.axis = $0; change(next) })) {
                ForEach(Axis3D.allCases, id: \.self) { Text($0.rawValue.uppercased()).tag($0) }
            }
            .labelsHidden().frame(width: 48)
        }
        .disabled(!enabled)
    }
}

/// A number that is applied with Return or on leaving the field.
private struct RuleNumber: View {
    let title: String, unit: String, value: Double
    var spoken: String?
    let set: (Double) -> Void

    var body: some View {
        HStack(spacing: 3) {
            if !title.isEmpty { Text(title).foregroundStyle(.secondary).fixedSize() }
            TextField(title, value: Binding(get: { value }, set: { if abs($0 - value) > 0.0005 { set($0) } }), format: .number.precision(.fractionLength(0...3)))
                .textFieldStyle(.roundedBorder).labelsHidden().monospacedDigit().frame(minWidth: 40)
                .accessibilityLabel(spoken ?? title)
            if !unit.isEmpty { Text(unit).foregroundStyle(.secondary) }
        }
    }
}

/// Quiet lines and rings in the canvas that show what the rules of the selected objects hold on to.
@MainActor enum ObjectRuleMarks {
    static func add(to sketch: inout SketchOverlayState?, editor: DocumentEditorState) {
        guard let packet = editor.currentPacket else { return }
        var lines = [SIMD3<Double>](), points = [SIMD3<Double>]()
        for id in editor.selection.selectedObjectIDs.sorted().prefix(16) {
            guard let object = editor.snapshot.objects[id], !object.constraints.isEmpty, let own = packet.worldMatrices[id]?.transformPoint(.zero) else { continue }
            for constraint in object.constraints where constraint.enabled && constraint.influence > 0 && constraint.kind.attachment == nil {
                if case .rule(.surface(let rule, let id)) = constraint.kind {
                    // The ring lies on the ground, also while the object is in the air.
                    if let ground = ObjectRuleSetup.ground(rule, on: id, below: own, in: editor.snapshot, world: id.flatMap { packet.worldMatrices[$0] }, seconds: TimeClock.ticksToSeconds(packet.evaluatedTick)) {
                        let across = (SIMD3(1, 0, 0) - ground.up * ground.up.x).normalized() ?? SIMD3(0, 1, 0)
                        lines += ring(around: ground.place, radius: max(rule.width / 2, 0.02), across, simd_cross(ground.up, across))
                    }
                    continue
                }
                let bones = constraint.links.compactMap { link in packet.skeletons.lazy.flatMap(\.bones).first { $0.jointID == link.jointID }?.headWorld }
                let ends = bones.isEmpty || constraint.kind.rule?.members.isEmpty == false
                    ? bones + (constraint.kind.dependency.map { [$0] } ?? constraint.kind.rule?.members.compactMap(\.objectID) ?? []).compactMap { packet.worldMatrices[$0]?.transformPoint(.zero) } : bones
                for end in ends {
                    lines += [own, end]
                    points += [own, end]
                }
                if case .rule(.distance(let rule, _)) = constraint.kind, let center = ends.first, rule.length > 0 {
                    // The ring stands in the plane of the line, so that the object sits on it when the distance is right.
                    let along = (own - center).normalized() ?? SIMD3(1, 0, 0), up = abs(along.y) > 0.99 ? SIMD3<Double>(1, 0, 0) : SIMD3(0, 1, 0)
                    lines += ring(around: center, radius: rule.length, along, (up - along * simd_dot(up, along)).normalized() ?? SIMD3(0, 0, 1))
                }
            }
        }
        guard !lines.isEmpty else { return }
        var result = sketch ?? SketchOverlayState()
        result.isOnTop = true
        result.lines.append(.init(lines, color: RigTool.highlight))
        if !points.isEmpty { result.points.append(.init(points, color: RigTool.highlight, size: 6)) }
        sketch = result
    }

    static func ring(around center: SIMD3<Double>, radius: Double, _ x: SIMD3<Double>, _ y: SIMD3<Double>) -> [SIMD3<Double>] {
        let count = 64
        let places = (0...count).map { step -> SIMD3<Double> in
            let angle = Double(step) / Double(count) * 2 * .pi
            return center + (x * cos(angle) + y * sin(angle)) * radius
        }
        return (0..<count).flatMap { [places[$0], places[$0 + 1]] }
    }
}

/// How far Limit Position and Limit Rotation let an object go.
struct LimitControls: View {
    let editor: DocumentEditorState
    let owner: ObjectID
    let constraint: ObjectConstraint
    let unit: String
    let low: SIMD3<Double>?, high: SIMD3<Double>?
    let make: (SIMD3<Double>?, SIMD3<Double>?) -> ObjectConstraintKind

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            row("From", low) { set($0, high) }
            row("To", high) { set(low, $0) }
        }
        .font(.caption).controlSize(.mini)
    }

    private func set(_ low: SIMD3<Double>?, _ high: SIMD3<Double>?) {
        guard editor.personMayEdit() else { return }
        if let low, let high, (0..<3).contains(where: { low[$0] > high[$0] }) { return editor.reportTransientError("The first number has to be below the second one.") }
        var changed = constraint
        changed.kind = make(low, high)
        _ = editor.commit(.updateConstraint(objectID: owner, constraint: changed))
    }

    private func row(_ title: String, _ value: SIMD3<Double>?, _ change: @escaping (SIMD3<Double>?) -> Void) -> some View {
        HStack(spacing: 6) {
            Toggle(title, isOn: Binding(get: { value != nil }, set: { change($0 ? (title == "From" ? high : low) ?? .zero : nil) })).frame(width: 52, alignment: .leading)
            if let value {
                ForEach(0..<3, id: \.self) { axis in
                    let letter = ["X", "Y", "Z"][axis]
                    RuleNumber(title: letter, unit: unit, value: value[axis], spoken: "\(title) \(letter)") { number in
                        var next = value
                        next[axis] = number
                        change(next)
                    }
                }
            } else { Text("No limit").foregroundStyle(.secondary) }
        }
    }
}
