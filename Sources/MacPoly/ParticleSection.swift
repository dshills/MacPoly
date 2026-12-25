import PolyCore
import PolyEvaluation
import SwiftUI

/// Particles that the selected shapes give off.
struct ParticleSection: View {
    let editor: DocumentEditorState
    var showsMore = false

    var body: some View {
        let chosen = editor.particleSelection
        StudioSection("Particles", systemImage: "sparkles", open: chosen.isUsed, identifier: "macpoly.inspector.particles") {
            if chosen.isUsed {
                Toggle("Gives off particles", isOn: Binding(get: { chosen.common(\.isEnabled) ?? false },
                                                           set: { on in editor.setParticles(chosen.changing { $0.isEnabled = on }) }))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                    .disabled(chosen.locked != nil)
                    .help("Off, no particles are made and the settings stay")
                    .accessibilityLabel("Gives off particles")
                    .accessibilityIdentifier("macpoly.particles.enabled")
            }
        } content: {
            ParticleSettings(editor: editor, chosen: chosen, showsMore: showsMore).id(chosen.ids)
        }
    }
}

private struct ParticleSettings: View {
    let editor: DocumentEditorState
    let chosen: EffectSelection<ParticleEmitter>
    let showsMore: Bool

    private var hasLoop: Bool {
        chosen.objects.contains { object in
            object.kind.meshData?.modifiers.contains { if case .particleEmitter = $0.kind { true } else { false } } == true
        }
    }

    var body: some View {
        if let locked = chosen.locked {
            StudioHint("‘\(locked)’ is locked. Unlock it in the scene panel to change its particles.")
        }
        Group {
            if !chosen.isUsed {
                StudioHint(chosen.objects.count > 1 ? "What should these \(chosen.objects.count) objects give off? You can change everything afterwards."
                           : "What should \(chosen.objects.first?.name ?? "it") give off? You can change everything afterwards.")
            }
            let compact = chosen.isUsed
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: compact ? 6 : 8), count: compact ? 3 : 2), spacing: compact ? 6 : 8) {
                ForEach(ParticleStarter.allCases, id: \.self) { item in
                    EffectTile(title: item.title, line: item.line, symbol: item.symbol, compact: compact, isChosen: chosen.starter == item,
                               identifier: "macpoly.particles.starter.\(item.rawValue)") { editor.chooseParticles(item) }
                }
            }
            if let note = chosen.note { StudioHint(note) }
        }
        .disabled(chosen.locked != nil)
        if hasLoop {
            StudioHint("This shape also has a Particle Loop under Modifiers. That is a ready-made loop, which ignores forces and obstacles.")
        }
        if chosen.isUsed {
            if chosen.common(\.isEnabled) == false {
                StudioHint("Particles are off for \(chosen.objects.count == 1 ? "this object" : "these objects"). Turn them on with the switch above.")
            } else { ParticleRunCard(editor: editor) }
            Group {
                main
                look
                EffectChoices(title: "When They Hit Something", values: ParticleEmitter.Hit.allCases, isChosen: { chosen.common(\.hit) == $0 },
                              name: \.title, line: \.line, identifier: { "macpoly.particles.hit.\($0.rawValue)" }) { hit in change { $0.hit = hit } }
                if chosen.common(\.hit) == .bounce {
                    row(.percent("Bounce"), \.bounce, "bounce", slider: 0...1).help("0% lands dead. 100% bounces back with all its speed.")
                    row(.init(name: "Friction", range: 0...10), \.friction, "friction", slider: 0...1).help("0 slides like ice. 1 grips like rubber.")
                }
                Divider()
                row(.percent("Gravity", range: -100...100), \.gravity, "gravity", slider: -1...1)
                    .help("100% falls as everything else does. 0% floats, and less than that rises.")
                row(.init(name: "Air drag", range: 0...1_000), \.drag, "drag", title: "Air Drag", slider: 0...5)
                    .help("How quickly particles take on the speed of the air. With 0, wind does not move them.")
                PhysicsMore(identifier: "macpoly.particles.more", isOpen: showsMore) { more }
            }
            .disabled(chosen.locked != nil)
            Divider()
            HStack(spacing: 8) {
                Menu("Add Force") {
                    ForEach(ForceField.Kind.allCases, id: \.self) { kind in
                        Button(kind.title, systemImage: kind.symbol) { editor.addForce(kind) }
                    }
                }
                .fixedSize()
                .help("Adds wind, a vortex, a pull or turbulence next to this object")
                .accessibilityIdentifier("macpoly.particles.addForce")
                Spacer(minLength: 0)
                Button("Remove Particles", role: .destructive) { editor.setParticles(chosen.removing) }
                    .disabled(chosen.locked != nil)
                    .help("The shape stays and gives off nothing")
                    .accessibilityIdentifier("macpoly.particles.remove")
            }
            .controlSize(.small)
        }
    }

    // MARK: - Settings

    private func change(_ edit: (inout ParticleEmitter) -> Void) { editor.setParticles(chosen.changing(edit)) }

    private func row(_ quantity: PhysicsQuantity, _ path: WritableKeyPath<ParticleEmitter, Double>, _ name: String,
                     title: String? = nil, slider: ClosedRange<Double>? = nil) -> PhysicsRow {
        PhysicsRow(quantity: quantity, value: chosen.common(path), title: title, slider: slider, identifier: "macpoly.particles.\(name)") { value in
            change { $0[keyPath: path] = value }
        }
    }

    private func whole(_ quantity: PhysicsQuantity, _ path: WritableKeyPath<ParticleEmitter, Int>, _ name: String, title: String? = nil,
                       slider: ClosedRange<Double>? = nil) -> PhysicsRow {
        PhysicsRow(quantity: quantity, value: chosen.common(path).map(Double.init), title: title, slider: slider,
                   identifier: "macpoly.particles.\(name)") { value in change { $0[keyPath: path] = Int(value.rounded()) } }
    }

    private func toggle(_ title: String, _ path: WritableKeyPath<ParticleEmitter, Bool>, _ name: String, help: String) -> PhysicsToggle {
        PhysicsToggle(title: title, value: chosen.common(path), help: help, identifier: "macpoly.particles.\(name)") { on in
            change { $0[keyPath: path] = on }
        }
    }

    /// What matters first: how many, how fast, how big, how long and how wide.
    @ViewBuilder private var main: some View {
        let isBurst = !chosen.settings.isEmpty && chosen.settings.allSatisfy { $0.rate == 0 }
        if isBurst {
            whole(.init(name: "Amount", range: 0...Double(ParticleEmitter.maximumAlive), isWhole: true), \.burst, "burst", slider: 0...5_000)
                .help("How many are born at once, in the first frame")
        } else {
            row(.init(name: "Amount", unit: "/s", range: 0...10_000_000), \.rate, "rate", slider: 0...1_000).help("How many are born every second")
        }
        row(.init(name: "Speed", unit: "m/s", range: 0...10_000), \.speed.value, "speed", slider: 0...15).help("How fast they leave the surface")
        row(.length("Size", in: editor.snapshot.displayUnit, range: 0.00001...10_000), \.size.value, "size", slider: 0.005...0.5)
            .help("How large they are across")
        row(.init(name: "Life", unit: "s", range: 0.001...100_000), \.life.value, "life", slider: 0.1...10).help("How long they last")
        row(.degrees("Spread", range: 0...(.pi)), \.spread, "spread", slider: 0...(.pi))
            .help("0° leaves straight out of the surface. 180° leaves in every direction.")
        if let warning { Label(warning, systemImage: "exclamationmark.triangle").font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
    }

    private var warning: String? {
        let most = chosen.settings.map { $0.expectedAlive(fps: editor.physicsFPS) }.max() ?? 0
        guard most > Double(ParticleEmitter.maximumAlive) else { return nil }
        return "About \(Int(min(most, 1e12)).formatted()) would be alive at once. The most is \(ParticleEmitter.maximumAlive.formatted()). Lower Amount or Life."
    }

    private var look: some View {
        VStack(alignment: .leading, spacing: 10) {
            PhysicsLabeled(title: "Looks Like") {
                Menu(lookTitle) {
                    Button("Ball", systemImage: "circle.fill") { change { $0.look = .ball } }
                    if !shapes.isEmpty {
                        Section("Shapes in the Scene") {
                            ForEach(shapes) { shape in
                                Toggle(shape.name, isOn: Binding(get: { shownObjects.contains(shape.id) }, set: { show(shape.id, $0) }))
                            }
                        }
                    }
                    if !collections.isEmpty {
                        Section("Everything in a Collection") {
                            ForEach(collections) { item in Button(item.name, systemImage: "folder") { change { $0.look = .collection(item.id) } } }
                        }
                    }
                }
                .controlSize(.small)
                .help("Each particle is a ball in this object's material, or a copy of a shape with its own material")
                .accessibilityIdentifier("macpoly.particles.look")
            }
            EffectChoices(title: "Come From", values: ParticleEmitter.Origin.allCases, isChosen: { chosen.common(\.origin) == $0 },
                          name: \.title, line: \.line, identifier: { "macpoly.particles.origin.\($0.rawValue)" }) { origin in change { $0.origin = origin } }
        }
    }

    private var shapes: [SceneObject] {
        editor.snapshot.objectOrder.compactMap { editor.snapshot.objects[$0] }.filter { $0.kind.meshData != nil && !chosen.ids.contains($0.id) }
    }
    private var collections: [CollectionNode] {
        editor.snapshot.collections.values.filter { $0.id != editor.snapshot.rootCollectionID }.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }
    private var shownObjects: [ObjectID] { if case .objects(let ids)? = chosen.common(\.look) { ids } else { [] } }

    private func show(_ id: ObjectID, _ on: Bool) {
        var ids = shownObjects.filter { $0 != id }
        if on {
            guard ids.count < ParticleEmitter.maximumSources else { return editor.reportTransientError("Particles can look like up to 64 shapes. Use a collection for more.") }
            ids.append(id)
        }
        change { $0.look = ids.isEmpty ? .ball : .objects(ids) }
    }

    private var lookTitle: String {
        switch chosen.common(\.look) {
        case nil: "Mixed"
        case .ball: "Ball"
        case .objects(let ids): ids.count == 1 ? editor.snapshot.objects[ids[0]]?.name ?? "1 shape" : "\(ids.count) shapes"
        case .collection(let id): editor.snapshot.collections[id]?.name ?? "Collection"
        }
    }

    // MARK: - More

    private func caption(_ text: String) -> some View { Text(text).font(.system(size: 12, weight: .semibold)) }

    @ViewBuilder private var more: some View {
        caption("Color Over Life")
        if let stops = chosen.common(\.colorOverLife) {
            if stops.isEmpty {
                StudioHint("Particles keep the color of their material.")
                Button("Change Color Over Life") {
                    change { $0.colorOverLife = [.init(position: 0, color: [1, 1, 1, 1]), .init(position: 1, color: [1, 1, 1, 0])] }
                }
                .controlSize(.small).accessibilityIdentifier("macpoly.particles.color.add")
            } else {
                LifeColorEditor(stops: stops) { stops in change { $0.colorOverLife = stops } }
                Button("Use Material Color") { change { $0.colorOverLife = [] } }
                    .controlSize(.small).accessibilityIdentifier("macpoly.particles.color.remove")
            }
        } else { StudioHint("These objects have different colors. Select one to change its colors.") }
        EffectChoices(title: "Size Over Life", values: ParticleGrowth.allCases, isChosen: { chosen.common(\.sizeOverLife).flatMap(ParticleGrowth.matching) == $0 },
                      name: \.title, line: \.line, identifier: { "macpoly.particles.growth.\($0.rawValue)" }) { shape in change { $0.sizeOverLife = shape.points } }
        if let points = chosen.common(\.sizeOverLife) { LifeSizeEditor(points: points) { points in change { $0.sizeOverLife = points } } }
        Divider()
        caption("Differences Between Particles")
        row(.percent("Speed differs by"), \.speed.variation, "speedVariation", title: "Speed", slider: 0...1)
        row(.percent("Size differs by"), \.size.variation, "sizeVariation", title: "Size", slider: 0...1)
        row(.percent("Life differs by"), \.life.variation, "lifeVariation", title: "Life", slider: 0...1)
        row(.degrees("Turning", range: 0...1_000, unit: "°/s"), \.turn.value, "turn", slider: 0...(4 * .pi)).help("How fast each particle turns about an axis of its own")
        if chosen.settings.contains(where: { $0.turn.value > 0 }) {
            row(.percent("Turning differs by"), \.turn.variation, "turnVariation", title: "Turning Varies", slider: 0...1)
        }
        PhysicsLabeled(title: "Pattern") {
            Button("Shuffle", systemImage: "shuffle") { change { $0.seed = $0.seed == 9_999 ? 1 : $0.seed % 9_999 + 1 } }
                .controlSize(.small).help("The same settings with other random numbers").accessibilityIdentifier("macpoly.particles.shuffle")
        }
        Divider()
        caption("Timing")
        frame("First Frame", \.startFrame, "startFrame") { emitter, frame in
            emitter.startFrame = frame
            emitter.endFrame = min(max(emitter.endFrame, frame), frame + ParticleEmitter.maximumFrames - 1)
        }
        .help("Particles are born from here on. Start before the first frame to have some in the air already.")
        frame("Last Frame", \.endFrame, "endFrame") { emitter, frame in
            emitter.endFrame = frame
            emitter.startFrame = max(min(emitter.startFrame, frame), frame - ParticleEmitter.maximumFrames + 1)
        }
        .help("No more are born after this. The ones in the air live on.")
        if !chosen.settings.allSatisfy({ $0.rate == 0 }) {
            whole(.init(name: "Extra burst", range: 0...Double(ParticleEmitter.maximumAlive), isWhole: true), \.burst, "burst", title: "Extra at Start")
                .help("Born all at once in the first frame, on top of the steady amount")
        }
        Divider()
        row(.percent("Keep motion", range: -10...10), \.inherit, "inherit", title: "Keep Motion", slider: 0...1)
            .help("How much of the moving shape's own speed the particles keep")
        whole(.init(name: "Steps per frame", range: 1...64, isWhole: true), \.substeps, "substeps", title: "Steps per Frame", slider: 1...16)
            .help("More steps keep fast particles from slipping through thin things. It takes longer.")
        toggle("Show the Shape Itself", \.showsEmitter, "showsEmitter", help: "Off, only the particles are drawn. An outline on the canvas keeps the shape within reach.")
    }

    private func frame(_ title: String, _ path: KeyPath<ParticleEmitter, Int>, _ name: String,
                       set: @escaping (inout ParticleEmitter, Int) -> Void) -> PhysicsRow {
        PhysicsRow(quantity: .init(name: title, range: -1_000_000...1_000_000, isWhole: true), value: chosen.common(path).map(Double.init),
                   identifier: "macpoly.particles.\(name)") { value in change { set(&$0, Int(value)) } }
    }
}
