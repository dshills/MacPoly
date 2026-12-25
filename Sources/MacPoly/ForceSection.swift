import PolyCore
import PolyEvaluation
import SwiftUI

/// The force that the selected empty objects put into the scene.
struct ForceSection: View {
    let editor: DocumentEditorState

    var body: some View {
        let chosen = editor.forceSelection
        StudioSection("Force", systemImage: "wind", open: chosen.isUsed, identifier: "macpoly.inspector.force") {
            ForceSettings(editor: editor, chosen: chosen).id(chosen.ids)
        }
    }
}

private struct ForceSettings: View {
    let editor: DocumentEditorState
    let chosen: EffectSelection<ForceField>

    var body: some View {
        if let locked = chosen.locked {
            StudioHint("‘\(locked)’ is locked. Unlock it in the scene panel to change its force.")
        }
        Group {
            if !chosen.isUsed { StudioHint("Turn this empty object into a force that moves things around it.") }
            let compact = chosen.isUsed
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: compact ? 6 : 8), count: compact ? 4 : 2), spacing: 8) {
                ForEach(ForceField.Kind.allCases, id: \.self) { item in
                    EffectTile(title: compact && item == .attraction ? "Attract" : item.title, line: item.line, symbol: item.symbol, compact: compact,
                               isChosen: chosen.kind == item, identifier: "macpoly.force.kind.\(item.rawValue)") {
                        if chosen.kind != item { editor.setForces(chosen.choosing(item)) }
                    }
                }
            }
            if let note = chosen.note { StudioHint(note) }
            if chosen.isUsed { settings }
        }
        .disabled(chosen.locked != nil)
        if chosen.isUsed {
            if let problem = chosen.settings.lazy.compactMap({ $0.problem(in: editor.snapshot) }).first {
                EffectCard(symbol: "info.circle", tint: .orange, title: "Nothing moves yet", detail: problem, identifier: "macpoly.force.problem") {}
            }
            if chosen.settings.contains(where: { !$0.affects.isDisjoint(with: [.rigid, .cloth, .soft]) }), editor.physics.state != .empty {
                PhysicsRunCard(editor: editor)
            }
            Divider()
            Button("Remove Force", role: .destructive) { editor.setForces(chosen.removing) }
                .controlSize(.small)
                .disabled(chosen.locked != nil)
                .help("Leaves a plain empty object. Press Delete to take that out as well.")
                .accessibilityIdentifier("macpoly.force.remove")
        }
    }

    // MARK: - Settings

    private func change(_ edit: (inout ForceField) -> Void) { editor.setForces(chosen.changing(edit)) }

    private func row(_ quantity: PhysicsQuantity, _ path: WritableKeyPath<ForceField, Double>, _ name: String, title: String? = nil,
                     slider: ClosedRange<Double>? = nil) -> PhysicsRow {
        PhysicsRow(quantity: quantity, value: chosen.common(path), title: title, slider: slider, identifier: "macpoly.force.\(name)") { value in
            change { $0[keyPath: path] = value }
        }
    }

    @ViewBuilder private var settings: some View {
        let kind = chosen.kind
        if let kind {
            if kind == .attraction {
                let pushes: Bool? = chosen.common(\.strength).map { $0 < 0 }
                EffectChoices(title: "Direction", values: [false, true], isChosen: { pushes == $0 }, name: { $0 ? "Push Away" : "Pull In" },
                              line: { $0 ? "Everything flies away from it" : "Everything flies toward it" },
                              identifier: { "macpoly.force.\($0 ? "push" : "pull")" }) { push in change { $0.strength = abs($0.strength) * (push ? -1 : 1) } }
                PhysicsRow(quantity: .init(name: "Strength", unit: kind.unit, range: 0...10_000), value: chosen.common(\.strength).map(abs),
                           slider: 0...kind.sliderEnd, identifier: "macpoly.force.strength") { value in
                    change { $0.strength = $0.strength < 0 ? -value : value }
                }
                .help("Gravity on Earth is 9.8")
            } else {
                row(.init(name: "Strength", unit: kind.unit, range: -10_000...10_000), \.strength, "strength", slider: 0...kind.sliderEnd)
                    .help(kind == .wind ? "The speed of the air. 5 is a breeze and 20 is a storm. Less than 0 blows backwards."
                          : kind == .vortex ? "The speed of the air. Less than 0 spins the other way." : "The speed of the swirling air")
            }
            if kind == .turbulence {
                row(.length("Swirl size", in: editor.snapshot.displayUnit, range: 0.001...10_000), \.scale, "scale", title: "Swirl Size", slider: 0.1...10)
                    .help("Small swirls look like smoke, large ones like gusts")
                PhysicsLabeled(title: "Pattern") {
                    Button("Shuffle", systemImage: "shuffle") { change { $0.seed = $0.seed % 9_999 + 1 } }
                        .controlSize(.small).help("Other swirls with the same strength").accessibilityIdentifier("macpoly.force.shuffle")
                }
            }
        } else if chosen.isUsed {
            StudioHint("These forces are of different kinds. Choose one above to make them the same.")
        }
        let limited: Bool? = {
            let all = Set(chosen.settings.map { $0.radius != nil })
            return all.count == 1 ? all.first : nil
        }()
        PhysicsToggle(title: "Reaches Everywhere", value: limited.map { !$0 }, help: "On, distance does not matter. Off, the circle on the canvas shows how far it reaches.",
                      identifier: "macpoly.force.endless") { endless in change { $0.radius = endless ? nil : $0.radius ?? 5 } }
        if limited == true {
            PhysicsRow(quantity: .length("Reach", in: editor.snapshot.displayUnit, range: 0.001...1_000_000), value: chosen.common(\.radius).flatMap { $0 },
                       slider: 0.1...20, identifier: "macpoly.force.radius") { value in change { $0.radius = value } }
                .help("Nothing is felt further away than this")
            row(.init(name: "Fade", range: 0...10), \.falloff, "falloff", title: "Fade to Edge", slider: 0...4)
                .help("0 is equally strong up to the edge. More fades sooner.")
        }
        targets
        if let turning = kind?.turning { StudioHint("Move places it. \(turning)") }
    }

    private var targets: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Moves").font(.system(size: 12))
            HStack(spacing: 6) {
                ForEach(ForceField.Target.shown, id: \.self) { target in
                    let isOn = chosen.settings.allSatisfy { $0.affects.contains(target) }
                    PhysicsChip(title: target.title, isChosen: isOn) {
                        change { if isOn { $0.affects.remove(target) } else { $0.affects.insert(target) } }
                    }
                    .help(target.line)
                    .accessibilityIdentifier("macpoly.force.affects.\(target.rawValue)")
                }
            }
        }
    }
}
