import PolyCore
import simd
import SwiftUI

/// Settings of the Curve modifier and of an Array that follows a curve.
struct CurveModifierView: View {
    let operation: SurfaceModifier
    /// Curve objects other than the one being changed.
    let curves: [SceneObject]
    /// Why the result cannot be shown, or nil when it can.
    let problem: String?
    let update: (SurfaceModifier) -> Void
    let addCurve: () -> Void

    private func change<Value>(_ curve: WritableKeyPath<CurveDeformSettings, Value>,
                               _ array: WritableKeyPath<CurveArraySettings, Value>, _ standard: Value) -> Binding<Value> {
        Binding(get: {
            switch operation {
            case .curve(let s): s[keyPath: curve]
            case .curveArray(let s): s[keyPath: array]
            default: standard
            }
        }, set: { value in
            switch operation {
            case .curve(var s):
                s[keyPath: curve] = value
                update(.curve(s))
            case .curveArray(var s):
                s[keyPath: array] = value
                update(.curveArray(s))
            default: break
            }
        })
    }

    private func number(_ title: String, _ id: String, help: String, _ value: Binding<Double>) -> some View {
        HStack {
            Text(title)
            TextField(title, value: value, format: .number.precision(.fractionLength(0...4)))
                .labelsHidden().multilineTextAlignment(.trailing)
                .accessibilityLabel(title)
                .accessibilityIdentifier("macpoly.inspector.modifier.curve.\(id)")
        }
        .help(help)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            target
            Picker("Along", selection: change(\.axis, \.axis, .x)) {
                ForEach(Axis3D.allCases, id: \.self) { Text($0.rawValue.uppercased()).tag($0) }
            }
            .help("The axis of this object that is laid along the curve")
            .accessibilityIdentifier("macpoly.inspector.modifier.curve.axis")
            if case .curveArray(let settings) = operation { spacing(settings) }
            number("Start (m)", "offset", help: "Distance along the curve before the object starts", change(\.offset, \.offset, 0))
            number("Roll (°)", "roll", help: "Turn around the curve", change(\.rollDegrees, \.rollDegrees, 0))
            if case .curve(var settings) = operation {
                Toggle("Stretch to whole curve", isOn: Binding(get: { settings.stretch }, set: {
                    settings.stretch = $0
                    update(.curve(settings))
                }))
                .help("Scale the object along its axis so that it covers the whole curve")
                .accessibilityIdentifier("macpoly.inspector.modifier.curve.stretch")
                StudioHint("The object bends only where it has points. Put Subdivide before Curve for a smooth bend.")
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5)).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("macpoly.inspector.modifier.curve.problem")
            }
        }
        .font(.system(size: 12))
        .controlSize(.small)
    }

    @ViewBuilder private var target: some View {
        let selection = change(\.target, \.target, nil)
        let chosen = selection.wrappedValue
        if curves.isEmpty {
            StudioHint("This scene has no other curve to follow.")
        }
        if !curves.isEmpty || chosen != nil {
            Picker("Curve", selection: selection) {
                Text("None").tag(Optional<ObjectID>.none)
                if let chosen, !curves.contains(where: { $0.id == chosen }) {
                    Text("Missing curve").tag(Optional(chosen))
                }
                ForEach(curves, id: \.id) { Text($0.name).tag(Optional($0.id)) }
            }
            .help("The curve object to follow")
            .accessibilityIdentifier("macpoly.inspector.modifier.curve.target")
        }
        if chosen == nil || !curves.contains(where: { $0.id == chosen }) {
            Button("Add Curve", action: addCurve)
                .help("Add a curve that starts at this object and follow it. It is left out of renders.")
                .accessibilityIdentifier("macpoly.inspector.modifier.curve.add")
        }
    }

    @ViewBuilder private func spacing(_ settings: CurveArraySettings) -> some View {
        let array = { (next: CurveArraySettings) in update(.curveArray(next)) }
        Picker("Spacing", selection: Binding(get: { settings.spacing }, set: {
            var next = settings
            next.spacing = $0
            array(next)
        })) {
            Text("Number of copies").tag(CurveArraySettings.Spacing.count)
            Text("Fixed distance").tag(CurveArraySettings.Spacing.distance)
            Text("Fill the curve").tag(CurveArraySettings.Spacing.fit)
        }
        .help("How copies are spread along the curve")
        .accessibilityIdentifier("macpoly.inspector.modifier.curve.spacing")
        switch settings.spacing {
        case .count:
            Stepper("Copies: \(settings.count)", value: Binding(get: { settings.count }, set: {
                var next = settings
                next.count = $0
                array(next)
            }), in: 1...CurveArraySettings.maxCopies)
            .help("Copies spread evenly over the curve")
            .accessibilityIdentifier("macpoly.inspector.modifier.curve.count")
        case .distance:
            number("Distance (m)", "distance", help: "Distance along the curve between copies", Binding(get: { settings.distance }, set: {
                var next = settings
                next.distance = $0
                array(next)
            }))
        case .fit:
            number("Gap (m)", "gap", help: "Space between copies. A negative gap overlaps them, as chain links do.",
                   Binding(get: { settings.gap }, set: {
                var next = settings
                next.gap = $0
                array(next)
            }))
            StudioHint("The gap is adjusted slightly so that the copies end exactly at the end of the curve.")
        }
    }
}

/// Straight or along a curve. Changing it keeps the modifier's place, name and copy count.
struct ArrayArrangementPicker: View {
    let kind: ModifierKind
    let firstCurve: ObjectID?
    let update: (ModifierKind) -> Void

    private var followsCurve: Bool { kind.isCurveModifier }

    var body: some View {
        Picker("Arrange", selection: Binding(get: { followsCurve }, set: { curve in
            guard curve != followsCurve else { return }
            switch kind {
            case .array(let count, _, _, _, _):
                update(.surface(.curveArray(.init(target: firstCurve, count: min(count, CurveArraySettings.maxCopies)))))
            case .surface(.curveArray(let settings)):
                update(.array(count: settings.count, offset: SIMD3(2.5, 0, 0), rotationDegrees: .zero, scale: .one))
            default: break
            }
        })) {
            Text("Straight").tag(false)
            Text("Along a curve").tag(true)
        }
        .pickerStyle(.segmented)
        .controlSize(.small)
        .help("Repeat in a straight line or along a curve object")
        .accessibilityIdentifier("macpoly.inspector.modifier.array.arrange")
    }
}

extension DocumentEditorState {
    /// Curve objects that `host` can follow, in outliner order.
    func followableCurves(for host: ObjectID) -> [SceneObject] {
        snapshot.objectOrder.compactMap { id in
            id != host && snapshot.curveSource(for: id) != nil ? snapshot.objects[id] : nil
        }
    }

    /// Why this modifier has no result, in the evaluator's words.
    func modifierProblem(_ modifier: ModifierID, on object: ObjectID) -> String? {
        if let missing = currentPacket?.missingTargetWarnings.first(where: { $0.targetEntity == modifier.uuidString }) { return missing.message }
        guard currentPacket?.instances.first(where: { $0.objectID == object })?.firstFailingModifierID == modifier else { return nil }
        let message = diagnostics.first { $0.severity == .error && $0.targetEntity == modifier.uuidString }?.message
        // The card already names the modifier.
        return message.map { $0.replacing(#/^Modifier '.*?' failed: /#, with: "") }
    }

    /// Adds a guide curve that starts at the object and makes the modifier follow it, in one undo step.
    func addGuideCurve(for host: ObjectID, modifier: ModifierSpec) {
        guard let object = snapshot.objects[host], let meshID = object.kind.meshData?.meshID,
              let mesh = snapshot.meshes[meshID] else { return }
        var next = modifier
        let guide = ObjectID()
        switch modifier.kind {
        case .surface(.curve(var settings)):
            settings.target = guide
            next.kind = .surface(.curve(settings))
        case .surface(.curveArray(var settings)):
            settings.target = guide
            next.kind = .surface(.curveArray(settings))
        default: return
        }
        let world = snapshot.worldMatrix(objectID: host)
        let box = mesh.bounds
        // Long enough for the object to bend visibly, whatever its size.
        let scale = SIMD3(simd_length(world.columns.0), simd_length(world.columns.1), simd_length(world.columns.2))
        let size = box.isValid ? simd_reduce_max((box.max - box.min) * scale) : 1
        let reach = max(0.05, size) * 2
        func point(_ x: Double, _ y: Double) -> SIMD3<Double> { SIMD3(x, y, 0) * reach }
        let curve = CurveSource(points: [
            CurvePoint(point(0, 0), outgoing: point(0.5, 0)),
            CurvePoint(point(1, 0.5), incoming: point(0.5, 0.5), outgoing: point(1.5, 0.5)),
            CurvePoint(point(2, 0), incoming: point(1.5, 0))
        ], basis: .bezier, bevelRadius: reach * 0.005, profileSides: 8)
        let data = MeshObjectData(meshID: MeshID(), materialSlots: [snapshot.materials.keys.sorted().first])
        let origin = SIMD3(world.columns.3.x, world.columns.3.y, world.columns.3.z)
        let path = SceneObject(id: guide, name: makeUniqueName("Guide Curve"), collectionID: object.collectionID,
                               transform: Transform(translation: origin), renderVisible: false, kind: .mesh(data))
        _ = commit(.batch(commands: [.addGeometry(object: path, source: .curve(curve)),
                                     .updateModifier(objectID: host, modifier: next),
                                     .selectObjects(ids: [host])], label: "Add Guide Curve"))
    }
}
