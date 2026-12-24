import SwiftUI
import PolyCore

struct SurfaceModifierView: View {
    let operation: SurfaceModifier
    let candidates: [SceneObject]
    /// The lattice point that is active on the canvas while this lattice is open there.
    var canvasPoint: Int?
    /// Makes a lattice point the chosen one on the canvas.
    var choosePoint: (Int) -> Void = { _ in }
    let update: (SurfaceModifier) -> Void
    /// The lattice point shown here when the canvas has none.
    @State private var handle = 0

    private func binding<Settings, Value>(_ source: Settings, _ key: WritableKeyPath<Settings, Value>,
                                         _ wrap: @escaping (Settings) -> SurfaceModifier) -> Binding<Value> {
        Binding(get: { source[keyPath: key] }, set: { value in
            var copy = source
            copy[keyPath: key] = value
            update(wrap(copy))
        })
    }

    private func numeric(_ title: String, _ value: Binding<Double>) -> some View {
        HStack {
            Text(title)
            TextField(title, value: value, format: .number.precision(.fractionLength(0...6)))
                .labelsHidden().multilineTextAlignment(.trailing)
        }
    }

    private func target(_ selection: Binding<ObjectID?>) -> some View {
        Picker("Target", selection: selection) {
            Text("None").tag(Optional<ObjectID>.none)
            if let chosen = selection.wrappedValue, !candidates.contains(where: { $0.id == chosen }) {
                Text("Missing target").tag(Optional(chosen))
            }
            ForEach(candidates, id: \.id) { obj in Text(obj.name).tag(Optional(obj.id)) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch operation {
            case .shrinkwrap(let settings):
                target(binding(settings, \.target, SurfaceModifier.shrinkwrap))
                Picker("Projection", selection: binding(settings, \.projectionAxis, SurfaceModifier.shrinkwrap)) {
                    Text("Nearest surface").tag(Optional<Axis3D>.none)
                    ForEach(Axis3D.allCases, id: \.self) { axis in
                        Text(axis.rawValue.uppercased()).tag(Optional(axis))
                    }
                }
                if settings.projectionAxis != nil {
                    Toggle("Both directions", isOn: binding(settings, \.bidirectional, SurfaceModifier.shrinkwrap))
                    if !settings.bidirectional {
                        Toggle("Negative direction", isOn: binding(settings, \.negativeDirection, SurfaceModifier.shrinkwrap))
                    }
                }
                numeric("Offset", binding(settings, \.offset, SurfaceModifier.shrinkwrap))
                numeric("Limit (0 = unlimited)", binding(settings, \.maxDistance, SurfaceModifier.shrinkwrap))
                numeric("Strength (0–1)", binding(settings, \.strength, SurfaceModifier.shrinkwrap))
            case .transfer(let settings):
                target(binding(settings, \.target, SurfaceModifier.transfer))
                channel("UV coordinates", .uv, settings)
                channel("Sculpt mask", .mask, settings)
                channel("Normals", .normal, settings)
                channel("Material slot indices", .materialSlot, settings)
                numeric("Limit (0 = unlimited)", binding(settings, \.maxDistance, SurfaceModifier.transfer))
            case .weightedNormal(let settings):
                Picker("Weight by", selection: binding(settings, \.mode, SurfaceModifier.weightedNormal)) {
                    Text("Face area").tag(WeightedNormalSettings.Mode.faceArea)
                    Text("Corner angle").tag(WeightedNormalSettings.Mode.cornerAngle)
                    Text("Area and angle").tag(WeightedNormalSettings.Mode.faceAreaAndAngle)
                }
                numeric("Weight (1–100)", binding(settings, \.weight, SurfaceModifier.weightedNormal))
                numeric("Threshold", binding(settings, \.threshold, SurfaceModifier.weightedNormal))
                Toggle("Keep sharp", isOn: binding(settings, \.keepSharp, SurfaceModifier.weightedNormal))
            case .weld(let settings):
                numeric("Distance", binding(settings, \.distance, SurfaceModifier.weld))
                Toggle("Connected only", isOn: binding(settings, \.connectedOnly, SurfaceModifier.weld))
            case .lattice(let settings):
                lattice(settings)
            case .curve, .curveArray, .shape:
                // CurveModifierView and ShapingModifierView show these.
                EmptyView()
            }
        }.controlSize(.small)
    }

    private func channel(_ name: String, _ flag: SurfaceTransferChannels, _ settings: AttributeTransferSettings) -> some View {
        Toggle(name, isOn: Binding(get: { settings.channels.contains(flag) }, set: { enabled in
            var copy = settings
            if enabled { copy.channels.insert(flag) } else { copy.channels.remove(flag) }
            update(.transfer(copy))
        })).disabled(settings.channels == flag)
    }

    @ViewBuilder
    private func lattice(_ settings: LatticeSettings) -> some View {
        let points = settings.source.offsets
        if !points.isEmpty {
            let index = min(canvasPoint ?? handle, points.count - 1)
            Stepper("Control point \(index + 1) of \(points.count)", value: Binding(get: { index }, set: {
                handle = $0
                choosePoint($0)
            }), in: 0...(points.count-1))
            .accessibilityIdentifier("macpoly.inspector.lattice.point")
            // Stay with the point after it is no longer chosen or the lattice closes.
            .onChange(of: canvasPoint, initial: true) { if let canvasPoint { handle = canvasPoint } }
            ForEach(0..<3, id: \.self) { i in
                let axis = ["X", "Y", "Z"][i]
                numeric("Offset " + axis, Binding(get: { points[index][i] }, set: { value in
                    var copy = settings
                    copy.source.offsets[index][i] = value
                    update(.lattice(copy))
                }))
                numeric("Spacing " + axis, Binding(get: { settings.transform.scale[i] }, set: { value in
                    var copy = settings
                    copy.transform.scale[i] = value
                    update(.lattice(copy))
                }))
            }
            numeric("Strength (0–1)", binding(settings, \.strength, SurfaceModifier.lattice))
            Button("Reset point") {
                var copy = settings
                copy.source.offsets[index] = .zero
                update(.lattice(copy))
            }
        }
    }
}
