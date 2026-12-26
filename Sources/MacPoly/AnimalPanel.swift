import PolyCore
import PolyEvaluation
import SwiftUI

extension DocumentEditorState {
    /// Adds an animal that can already stand, walk, trot, gallop and turn, beside the figures that are there.
    func addAnimal(_ kind: AnimalBody.Kind) {
        let isFirst = snapshot.clips.isEmpty, id = ObjectID(), body = AnimalBody(kind)
        // Animals are longer than they are tall.
        let place = freePlace(height: body.height, long: body.height * (body.shape.length + body.shape.head + 0.7))
        do {
            let command = try snapshot.animalCommand(body, name: uniqueObjectName(kind.title), objectID: id, at: place).command
            let isAlone = !snapshot.objects.values.contains { $0.kind.meshData?.skinBinding != nil }
            guard commit(.batch(commands: [command, .selectObjects(ids: [id])], label: "Add \(kind.title)")) else { return }
            if isAlone, shadingMode == .solid { shadingMode = .materialPreview; reevaluateScene() }
            if isFirst, !isPlaying { startPlayback() }
        } catch { reportTransientError(error.localizedDescription) }
    }
}

/// The shape of an animal: start from one of the three, then pull the sliders.
struct AnimalSection: View {
    let editor: DocumentEditorState
    let object: SceneObject
    @State private var showsMore = false

    var body: some View {
        if let animal = editor.snapshot.animal(object.id) {
            let body = animal.record.body
            StudioSection("Animal", systemImage: "pawprint", identifier: "macpoly.inspector.animal") {
                VStack(alignment: .leading, spacing: 10) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(AnimalBody.Kind.allCases) { kind in
                            StudioTile(title: kind.title, key: "animal.\(kind.rawValue)", symbol: "pawprint", height: 54, chosen: body.kind == kind, help: "Start from the usual shape and colors of a \(kind.rawValue)") {
                                .scene { try AnimalSample.scene(kind) }
                            } action: { change { $0 = AnimalBody(kind) } }
                            .accessibilityIdentifier("macpoly.animal.\(kind.rawValue)")
                        }
                    }
                    slider("Height", body.height, 0.15...3, { String(format: "%.2f m", $0) }) { $0.height = $1 }
                    share("Body", body, \.length, 0.5...1.4)
                    share("Legs", body, \.legs, 0.32...0.68)
                    share("Neck", body, \.neck, 0.12...0.9)
                    share("Head", body, \.head, 0.18...0.6)
                    share("Ears", body, \.ears, 0.03...0.45)
                    share("Tail", body, \.tail, 0.05...1)
                    share("Width", body, \.width, 0.6...1.8)
                    HStack(spacing: 14) {
                        Toggle("Hooves", isOn: flag(body, \.hooves)).help("Hooves in place of paws").accessibilityIdentifier("macpoly.animal.hooves")
                        Toggle("Mane", isOn: flag(body, \.mane)).help("A mane and a tail of long hair").accessibilityIdentifier("macpoly.animal.mane")
                        Toggle("Antlers", isOn: flag(body, \.antlers)).help("Antlers on the head").accessibilityIdentifier("macpoly.animal.antlers")
                    }
                    .toggleStyle(.checkbox).controlSize(.small)
                    DisclosureGroup("More Shape", isExpanded: $showsMore) {
                        VStack(alignment: .leading, spacing: 10) {
                            angle("Neck Rise", body, \.neckAngle, 0...80)
                            angle("Nose Down", body, \.headAngle, -20...75)
                            share("Snout", body, \.snout, 0.25...0.7)
                            share("Tail Width", body, \.tailWidth, 0.3...3)
                            angle("Tail Down", body, \.tailAngle, -80...85)
                            share("Lower Legs", body, \.cannon, 0.3...0.65)
                        }
                        .padding(.top, 6)
                    }
                    .accessibilityIdentifier("macpoly.animal.more")
                    colors(body)
                    StudioHint("The walk, trot, gallop and turns are worked out again for the new legs. Changing the shape makes the mesh anew, so shape it by hand last.")
                }
                .disabled(object.locked)
            }
        }
    }

    private func slider(_ title: String, _ value: Double, _ range: ClosedRange<Double>, _ format: @escaping (Double) -> String, _ set: @escaping (inout AnimalBody, Double) -> Void) -> some View {
        StudioSlider(title: title, value: value, range: range, dragging: drag, format: format) { value in change { set(&$0, value) } }
    }
    private func share(_ title: String, _ body: AnimalBody, _ path: WritableKeyPath<AnimalBody.Shape, Double>, _ range: ClosedRange<Double>) -> some View {
        slider(title, body.shape[keyPath: path], range, { "\(Int(($0 * 100).rounded()))%" }) { $0.shape[keyPath: path] = $1 }
    }
    private func angle(_ title: String, _ body: AnimalBody, _ path: WritableKeyPath<AnimalBody.Shape, Double>, _ range: ClosedRange<Double>) -> some View {
        slider(title, body.shape[keyPath: path], range, { "\(Int($0.rounded()))°" }) { $0.shape[keyPath: path] = $1 }
    }
    private func flag(_ body: AnimalBody, _ path: WritableKeyPath<AnimalBody.Shape, Bool>) -> Binding<Bool> {
        Binding(get: { body.shape[keyPath: path] }, set: { value in change { $0.shape[keyPath: path] = value } })
    }

    private func colors(_ body: AnimalBody) -> some View {
        let parts: [AnimalBody.Part] = [.coat, .belly, .feet, .nose] + (body.shape.mane ? [.hair] : []) + (body.shape.antlers ? [.horn] : [])
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3), alignment: .leading, spacing: 8) {
            ForEach(parts, id: \.self) { part in
                let color = body.colors[part] ?? .one, title = part == .hair ? "Mane" : part.title
                HStack(spacing: 6) {
                    ColorPicker("\(title) Color", selection: Binding(get: { Color(.sRGBLinear, red: color.x, green: color.y, blue: color.z) }, set: { picked in
                        let now = picked.resolve(in: EnvironmentValues())
                        change { $0.colors[part] = [min(1, max(0, Double(now.linearRed))), min(1, max(0, Double(now.linearGreen))), min(1, max(0, Double(now.linearBlue)))] }
                    }), supportsOpacity: false).labelsHidden().accessibilityIdentifier("macpoly.animal.color.\(part.rawValue)")
                    Text(title).font(.system(size: 11.5)).lineLimit(1)
                }
            }
        }
    }

    /// While a slider moves, only the body follows. The moves come when it is let go, in the same undo step.
    private func drag(_ moving: Bool) {
        if !moving, editor.history.hasActivePreview, let body = editor.snapshot.animal(object.id)?.record.body { apply(body, moves: true) }
        editor.sharing.drag(moving, in: editor)
        isSliding.value = moving
    }

    @State private var isSliding = Flag()
    @MainActor private final class Flag { var value = false }

    func change(_ edit: (inout AnimalBody) -> Void) {
        guard let old = editor.snapshot.animal(object.id)?.record.body else { return }
        var body = old
        edit(&body)
        if body != old { apply(body, moves: !isSliding.value) }
    }

    private func apply(_ body: AnimalBody, moves: Bool) {
        do {
            // Worked out from the stored scene, so that the steps of a drag do not add up.
            let command = try editor.committedSnapshot.animalShapeCommand(body, objectID: object.id, moves: moves)
            _ = editor.sharing.run(command, in: editor)
        } catch { editor.reportTransientError(error.localizedDescription) }
    }
}

/// An animal that shows how a tile looks.
enum AnimalSample {
    static func scene(_ kind: AnimalBody.Kind) throws -> DocumentSnapshot {
        let start = DocumentSnapshot.makeEmpty(name: "Animal")
        return try DocumentReducer.apply(command: start.animalCommand(AnimalBody(kind), name: kind.title, moves: .init(moves: [])).command, to: start, selection: .init()).get().snapshot
    }
}

/// Moves for the chosen animal, and a look at how well its clips move.
struct AnimalMovesPanel: View {
    @Bindable var editor: DocumentEditorState
    let rig: SkeletonResource
    @State private var moves = Set(AnimalMove.allCases)
    @State private var speed = 1.0
    @State private var checks: [MotionCheck]?
    @State private var revision: UInt64?

    var body: some View {
        let busy = editor.rig.job != nil
        StudioCaption("Moves for \(rig.name)")
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 8) {
            ForEach(AnimalMove.allCases) { move in
                StudioSymbolTile(title: move.title, symbol: move.symbol, height: 34, chosen: moves.contains(move), help: move.hint) {
                    if moves.remove(move) == nil { moves.insert(move) }
                }
                .accessibilityIdentifier("macpoly.animal.move.\(move.rawValue)")
            }
        }
        StudioSlider(title: "Pace", value: speed, range: 0.5...1.8, format: { "\(Int(($0 * 100).rounded()))%" }) { speed = $0 }
        HStack {
            Button("Add Moves") { add() }.buttonStyle(.studioPrimary).disabled(moves.isEmpty || busy)
                .help(moves.isEmpty ? "Choose at least one move" : "Write one clip for each chosen move").accessibilityIdentifier("macpoly.animal.addMoves")
            Button("Check Motion") { check() }.disabled(busy)
                .help("Look for sliding feet, loops that jump and gaps at joints").accessibilityIdentifier("macpoly.animal.check")
        }
        if let checks, revision == editor.snapshot.revision { MotionResults(checks: checks) }
        else { StudioHint("Each move is worked out for these legs, so the feet stay where they step. Clips with the same names are made anew.") }
    }

    private func add() {
        let settings = AnimalMoveSettings(moves: AnimalMove.allCases.filter(moves.contains), speed: speed, replaces: true), scene = editor.committedSnapshot, id = rig.id
        editor.rig.calculate("Making Moves", editor: editor) { _, _ in try scene.animalMovesCommand(settings, skeletonID: id) } then: { made in
            guard editor.addMoves(made.command, made.moves.map { ($0.clipID, $0.name) }) else { return }
            check()
        }
    }

    private func check() {
        let scene = editor.committedSnapshot
        guard let rig = scene.skeletons[rig.id] else { return }
        editor.rig.calculate("Checking Motion", editor: editor) { work, report in
            let clips = MotionCheck.clips(of: rig, in: scene), figure = try MotionCheck.Figure(rig.id, in: scene)
            return try clips.enumerated().map { index, clip in
                report(Double(index) / Double(clips.count))
                return try MotionCheck(clip, of: figure, in: scene, cancelled: { work.isCancelled })
            }
        } then: { found in
            checks = found
            revision = scene.revision
        }
    }
}

private extension AnimalMove {
    var symbol: String {
        switch self {
        case .idle: "pawprint"
        case .walk: "tortoise"
        case .trot: "hare"
        case .run: "bolt"
        case .turnLeft: "arrow.counterclockwise"
        case .turnRight: "arrow.clockwise"
        }
    }
    var hint: String {
        switch self {
        case .idle: "Stand, breathe and look around"
        case .walk: "Walk on the spot, for the game to move along"
        case .trot: "Trot on the spot, for the game to move along"
        case .run: "Gallop on the spot, for the game to move along"
        case .turnLeft: "A quarter turn to the left"
        case .turnRight: "A quarter turn to the right"
        }
    }
}
