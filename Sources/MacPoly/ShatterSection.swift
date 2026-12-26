import PolyCore
import PolyEvaluation
import SwiftUI

/// Breaks the active shape into solid pieces, or changes how pieces hold together.
struct ShatterSection: View {
    let editor: DocumentEditorState
    let object: SceneObject

    var body: some View {
        let group = editor.snapshot.shatterGroup(of: object.id)
        StudioSection("Shatter", systemImage: "hammer", open: group != nil, identifier: "macpoly.inspector.shatter") {
            VStack(alignment: .leading, spacing: 10) {
                if let group { ShatteredPiece(editor: editor, group: group) } else { ShatterForm(editor: editor, object: object) }
            }
            .id(object.id)
        }
    }
}

/// How hard a hit has to be, in words and as a number.
private struct ShatterStrength: View {
    let strength: Double
    var moves: @MainActor (Bool) -> Void = { _ in }
    let set: @MainActor (Double) -> Void
    @State private var dragged: Double?
    @State private var isDragging = false

    var body: some View {
        let shown = dragged.map(ShatterFeel.strength(at:)) ?? strength
        EffectChoices(title: "How Firmly", values: ShatterFeel.allCases, isChosen: { ShatterFeel.matching(shown) == $0 }, name: \.title, line: \.line,
                      identifier: { "macpoly.shatter.feel.\($0.rawValue)" }) { set($0.strength) }
        PhysicsLabeled(title: "Strength") {
            HStack(spacing: 8) {
                Slider(value: Binding(get: { dragged ?? ShatterFeel.position(of: strength) }, set: { new in
                    if isDragging { dragged = new } else { set(ShatterFeel.strength(at: new)) }
                }), in: ShatterFeel.slider) { editing in
                    isDragging = editing
                    moves(editing)
                    if !editing, let new = dragged { dragged = nil; set(ShatterFeel.strength(at: new)) }
                }
                .controlSize(.small)
                .accessibilityLabel("Strength")
                .accessibilityValue("\(shown.formatted()) newtons per square meter")
                .accessibilityIdentifier("macpoly.shatter.strength")
                Text("\(shown.formatted(.number.notation(.compactName))) N/m²").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                    .frame(width: 76, alignment: .trailing)
            }
        }
        if let feel = ShatterFeel.matching(shown) { StudioHint(feel.line + ".") }
    }
}

private struct ShatterForm: View {
    /// Up to here a run of five seconds takes about as long as it plays.
    static let comfortable = 200

    let editor: DocumentEditorState
    let object: SceneObject
    @Environment(\.studioColors) private var colors

    private var settings: ShatterSettings { editor.effects.settings(for: object.id) }
    private var isBreaking: Bool { editor.effects.breaking == object.id }

    var body: some View {
        let isLocked = editor.snapshot.effectiveLocked(objectID: object.id)
        if isLocked { StudioHint("‘\(object.name)’ is locked. Unlock it in the scene panel to shatter it.") }
        StudioHint("Breaks \(object.name) into solid pieces that fall and bump into each other. The original is hidden, and one Undo brings it back.")
        Group {
            PhysicsRow(quantity: .init(name: "Pieces", range: Double(ShatterGroup.pieceRange.lowerBound)...Double(ShatterGroup.pieceRange.upperBound), isWhole: true),
                       value: Double(settings.pieces), slider: 2...150, identifier: "macpoly.shatter.pieces") { editor.effects.shatter.pieces = Int($0.rounded()) }
                .help("From 2 to 500. More pieces take longer to break and to simulate.")
            if settings.pieces > ShatterForm.comfortable {
                StudioHint("More than \(ShatterForm.comfortable) pieces take a while to simulate, up to half a minute for 500.")
                    .accessibilityIdentifier("macpoly.shatter.many")
            }
            point
            inside
            PhysicsLabeled(title: "Pattern") {
                Button("Shuffle", systemImage: "shuffle") { editor.effects.shatter.seed = settings.seed % 9_999 + 1 }
                    .controlSize(.small).help("Breaks along other lines").accessibilityIdentifier("macpoly.shatter.shuffle")
            }
            PhysicsToggle(title: "Hold Together Until Hit", value: settings.holds,
                          help: "On, the pieces stay together until something hits them, a strong force pushes them, or they land. Off, they fall apart at once.",
                          identifier: "macpoly.shatter.holds") { editor.effects.shatter.holds = $0 }
            PhysicsRow(quantity: .mass, value: Shatter.mass(of: object, in: editor.snapshot, settings: settings), placeholder: "From Size", identifier: "macpoly.shatter.mass") {
                editor.effects.weigh($0, on: object.id)
            }
            .help("The weight of all pieces together. It comes from the size, unless the object has a mass other than the usual 1 kg. A heavier object pushes harder, but does not break sooner. How Firmly decides that.")
            if settings.holds {
                ShatterStrength(strength: settings.strength) { editor.effects.shatter.strength = $0 }
                if settings.standsByItself {
                    StudioHint("If it needs more to stand on its own, MacPoly makes it firmer.").accessibilityIdentifier("macpoly.shatter.standsByItself")
                }
            }
        }
        .disabled(isLocked || isBreaking)
        if let failure = editor.effects.failure(for: object.id) {
            EffectCard(symbol: "xmark.octagon.fill", tint: .red, title: "It could not be shattered", detail: failure.message, isAlert: true, hasActions: failure.isRepairable,
                       identifier: "macpoly.shatter.problem") {
                if failure.isRepairable {
                    Button("Repair Mesh") { if editor.autoRepairActiveMesh() != nil { editor.shatterSelected() } }
                        .help("Closes holes and joins loose points, then tries again. Undo takes it back.")
                        .accessibilityIdentifier("macpoly.shatter.repair")
                }
            }
        }
        if isBreaking {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Breaking into \(settings.pieces) pieces…").font(.system(size: 12)).accessibilityIdentifier("macpoly.shatter.progress")
                Spacer(minLength: 0)
                Button("Cancel") { editor.effects.cancelShatter() }
                    .controlSize(.small).help("Stops and changes nothing").accessibilityIdentifier("macpoly.shatter.cancel")
            }
        } else {
            Button { editor.shatterSelected() } label: { Label("Shatter", systemImage: "hammer.fill").frame(maxWidth: .infinity) }
                .buttonStyle(.studioPrimary)
                .disabled(isLocked || editor.effects.breaking != nil)
                .accessibilityIdentifier("macpoly.shatter.run")
        }
    }

    @ViewBuilder private var point: some View {
        let isChoosing = editor.effectsCanvas.isChoosingPoint(in: editor)
        EffectChoices(title: "Break", values: [false, true], isChosen: { $0 == (settings.focus != nil || isChoosing) },
                      name: { $0 ? "Around a Point" : "Evenly" },
                      line: { $0 ? "Small pieces around a point that you click, large ones further away" : "Pieces of about the same size everywhere" },
                      identifier: { "macpoly.shatter.\($0 ? "point" : "even")" }) { aimed in
            if aimed { editor.effectsCanvas.choosePoint(on: object.id, in: editor) } else {
                editor.effectsCanvas.stopChoosing(in: editor)
                editor.effects.aim(at: nil, on: object.id)
                editor.onRequestViewportRedraw?()
            }
        }
        if isChoosing {
            HStack(spacing: 8) {
                Label("Click \(object.name) on the canvas where it is hit", systemImage: "scope").font(.system(size: 11.5, weight: .medium)).foregroundStyle(colors.accent)
                Spacer(minLength: 0)
                Button("Cancel") { editor.effectsCanvas.stopChoosing(in: editor) }.controlSize(.mini).accessibilityIdentifier("macpoly.shatter.cancelPoint")
            }
        } else if settings.focus != nil {
            PhysicsRow(quantity: .percent("Focus"), value: settings.focusStrength, slider: 0...1, identifier: "macpoly.shatter.focus") {
                editor.effects.shatter.focusStrength = $0
            }
            .help("How closely the small pieces gather around the point")
            Button("Choose Another Point", systemImage: "scope") { editor.effectsCanvas.choosePoint(on: object.id, in: editor) }
                .controlSize(.small).accessibilityIdentifier("macpoly.shatter.choosePoint")
        }
    }

    private var inside: some View {
        PhysicsLabeled(title: "Inside Material") {
            Picker("Inside Material", selection: Binding(get: { settings.insideMaterial.flatMap { editor.snapshot.materials[$0] == nil ? nil : $0 } },
                                                         set: { editor.effects.shatter.insideMaterial = $0 })) {
                Text("New Material").tag(MaterialID?.none)
                ForEach(editor.snapshot.materials.values.sorted { ($0.name, $0.id) < ($1.name, $1.id) }) { Text($0.name).tag(MaterialID?.some($0.id)) }
            }
            .labelsHidden().controlSize(.small)
            .help("What the broken faces look like")
            .accessibilityIdentifier("macpoly.shatter.inside")
        }
    }
}

private struct ShatteredPiece: View {
    let editor: DocumentEditorState
    let group: ShatterGroup
    @State private var trial: (stand: Stand, footing: ShatterFooting)?
    @State private var isMoving = false

    /// What a trial depends on, besides the strength.
    private struct Stand: Hashable {
        let bonds: [ShatterGroup.Bond], factor: Double?, pieces: [Transform?], physics: [ObjectPhysics?], world: PhysicsWorld?
        let meshes: [Data?]
    }

    private var stand: Stand {
        let pieces = group.pieces.map { editor.snapshot.objects[$0] }
        let meshes = pieces.map { piece in
            piece?.kind.meshData.flatMap { editor.snapshot.meshes[$0.meshID]?.contentHashData }
        }
        return Stand(bonds: group.bonds, factor: group.sizeFactor, pieces: pieces.map { $0?.transform }, physics: pieces.map { $0?.physics },
                     world: editor.snapshot.physics?.world, meshes: meshes)
    }

    /// The strength is nil when the last trial already tells whether the pieces stand.
    private struct Question: Hashable { let stand: Stand, strength: Double? }

    var body: some View {
        let stand = self.stand, footing = trial?.stand == stand ? trial?.footing : nil, stands = footing?.stands(at: group.strength)
        let count = group.pieces.count, original = group.original.flatMap { editor.snapshot.objects[$0] }
        StudioHint("One of \(count) pieces\(original.map { " of \($0.name)" } ?? ""). They hold together until something hits or pushes them hard enough.")
        ShatterStrength(strength: group.strength, moves: { isMoving = $0 }) { value in
            if value != group.strength { editor.commit(.setShatterStrength(group: group.id, strength: value)) }
        }
        .task(id: Question(stand: stand, strength: stands == nil && !isMoving ? group.strength : nil)) {
            // A trial ends as soon as the slider moves. Only the value where it rests is worth the next one.
            guard stands == nil, !isMoving else { return }
            if trial == nil, let initial = editor.effects.initialFooting(of: group, in: editor.snapshot) {
                trial = (stand, initial)
                return
            }
            if trial != nil { try? await Task.sleep(for: .milliseconds(250)) }
            guard !Task.isCancelled, let found = await editor.effects.service.footing(of: group, in: editor.snapshot), !Task.isCancelled else { return }
            trial = (stand, found)
        }
        if let footing, stands == false {
            EffectCard(symbol: "exclamationmark.triangle.fill", tint: .orange, title: "This can't carry its own weight",
                       detail: "It falls apart when you set it down, even if nothing hits it.\(footing.enough == nil ? " Use fewer pieces." : "")", isAlert: true, hasActions: footing.enough != nil, identifier: "macpoly.shatter.tooWeak") {
                if let enough = footing.enough {
                    Button("Make It Firm Enough") { editor.commit(.setShatterStrength(group: group.id, strength: enough)) }
                        .help("Raises the strength to \(enough.formatted()) N/m², just enough to stand. A fall can still break it.")
                        .accessibilityIdentifier("macpoly.shatter.makeStand")
                }
            }
        }
        PhysicsRow(quantity: .mass, value: group.mass(in: editor.snapshot), identifier: "macpoly.shatter.mass") { value in
            editor.commit(.setShatterMass(group: group.id, mass: value))
        }
        .help("The weight of all pieces together. A heavier object pushes harder, but does not break sooner. How Firmly decides that.")
        PhysicsRunCard(editor: editor)
        HStack(spacing: 8) {
            Button("Select All Pieces") { editor.selectPieces(of: group) }.accessibilityIdentifier("macpoly.shatter.selectAll")
            if original != nil {
                Button("Put Back Together") { editor.putBackTogether(group) }
                    .help("Deletes the pieces and shows the original again").accessibilityIdentifier("macpoly.shatter.restore")
            }
        }
        .controlSize(.small)
    }
}
