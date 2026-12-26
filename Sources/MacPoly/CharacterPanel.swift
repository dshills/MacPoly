import SwiftUI
import PolyCore
import PolyEvaluation

extension DocumentEditorState {
    /// Adds a figure that can already stand, walk, run, jump and attack, beside the ones that are there.
    func addCharacter(_ build: CharacterBody.Build, detail: CharacterBody.Detail = .lowPoly) { addCharacter(CharacterBody(build, detail: detail), title: build.title) }

    /// The figure whose face has sliders in the inspector.
    func addAnimeFigure() { addCharacter(CharacterBody(.hero, detail: .high, face: .init(.anime)), title: "Anime Hero") }

    func addCharacter(_ body: CharacterBody, title: String) {
        let isFirst = snapshot.clips.isEmpty, id = ObjectID()
        let scene = snapshot, name = NumberedName.counted(title, among: Set(scene.objects.values.map(\.name))), place = freePlace(height: body.height)
        let make: @Sendable () throws -> DocumentCommand = { try NewFigure.add(body, name: name, objectID: id, at: place, to: scene).command }
        func finish(_ command: DocumentCommand) {
            let isAlone = !snapshot.objects.values.contains { $0.kind.meshData?.skinBinding != nil }
            guard commit(.batch(commands: [command, .selectObjects(ids: [id])], label: "Add \(title)")) else { return }
            // Plain gray hides skin, hair and clothes. After the first figure the view stays as the person has it.
            if isAlone, shadingMode == .solid { shadingMode = .materialPreview; reevaluateScene() }
            // The first figure in a project comes alive at once. Otherwise the clip on show stays.
            if isFirst, !isPlaying { startPlayback() }
        }
        guard body.detail != .lowPoly else {
            do { finish(try make()) } catch { reportTransientError(error.localizedDescription) }
            return
        }
        // Many points take a moment, and the window stays free meanwhile.
        Task {
            do { finish(try await Task.detached(priority: .userInitiated, operation: make).value) } catch { reportTransientError(error.localizedDescription) }
        }
    }
}

extension DocumentEditorState {
    /// Shows another clip. The undo step says which.
    func showClip(_ id: ClipID?) {
        var render = snapshot.renderSettings
        guard render.activeClipID != id else { return }
        render.activeClipID = id
        _ = commit(.batch(commands: [.updateRenderSettings(render)], label: id.flatMap { snapshot.clips[$0] }.map { "Show \($0.name)" } ?? "Show No Animation"))
    }

    /// Adds ready moves and shows the first one, so that the change is seen. One step to undo.
    func addMoves(_ made: (command: DocumentCommand, moves: [MadeMove])) -> Bool { addMoves(made.command, made.moves.map { ($0.clipID, $0.name) }) }

    func addMoves(_ command: DocumentCommand, _ made: [(id: ClipID, name: String)]) -> Bool {
        // The usual moves are often made again together with one that is new, and the new one is what somebody wants to see.
        let known = Set(snapshot.clips.values.map(\.name))
        let figures = selection.selectedObjectIDs.filter { snapshot.objects[$0]?.kind.meshData?.skinBinding != nil }, wasInView = isInView(figures)
        var render = snapshot.renderSettings
        render.activeClipID = (made.first { !known.contains($0.name) } ?? made.first)?.id ?? render.activeClipID
        guard commit(.batch(commands: [command, .updateRenderSettings(render)], label: made.count == 1 ? "Add Move" : "Add Moves")) else { return false }
        // From its beginning, also when another move was playing.
        if isPlaying { stopPlayback() }
        if let clip = activeClip { currentFrame = clip.startFrame }
        startPlayback()
        makeRoomForMove(of: figures, wasInView: wasInView)
        return true
    }

    /// Where a figure can stand without touching anything: in the middle, else in a row to both sides, else anywhere near.
    func freePlace(height: Double, long: Double? = nil) -> SIMD3<Double> {
        let taken = currentPacket?.instances.filter(\.viewportVisible).map(\.worldBounds) ?? []
        return NewFigure.freePlace(height: height, long: long, among: taken, in: snapshot)
    }
}

/// Ready moves for the chosen armature, and a look at how well its clips move.
struct CharacterMovesPanel: View {
    @Bindable var editor: DocumentEditorState
    let skeletonID: SkeletonID?
    @Environment(\.studioColors) private var colors
    @State private var moves = Set(HumanMove.basic)
    @State private var style = HumanMove.Style.natural
    @State private var speed = 1.0
    @State private var givesGun = true
    @State private var carryObject: ObjectID?
    @State private var checks: [MotionCheck]?
    @State private var revision: UInt64?

    private var rig: SkeletonResource? { skeletonID.flatMap { editor.snapshot.skeletons[$0] } }

    var body: some View {
        let problem = problem, busy = editor.rig.job != nil
        StudioCaption(rig.map { "Moves for \($0.name)" } ?? "Ready Moves")
        tiles(HumanMove.allCases.filter { $0.gun == nil && !HumanMove.friendly.contains($0) }, columns: 4)
        StudioCaption("Gestures")
        tiles(HumanMove.friendly, columns: 4)
        ForEach(HumanGun.allCases, id: \.self) { gun in
            StudioCaption(gun.rawValue.capitalized)
            tiles(HumanMove.allCases.filter { $0.gun == gun }, columns: 5)
        }
        if moves.contains(where: \.isCarry) {
            Picker("Carry", selection: $carryObject) {
                Text("Pose only").tag(ObjectID?.none)
                ForEach(editor.snapshot.objectOrder, id: \.self) { id in
                    if let object = editor.snapshot.objects[id], CarryMotion.accepts(object) {
                        Text(object.name).tag(Optional(id))
                    }
                }
            }
            .help("Choose a loose mesh. Put its origin on the handle and its length along its longest axis. Only the carry clips pick it up.")
            .accessibilityIdentifier("macpoly.character.carryObject")
        }
        if !guns.isEmpty {
            Toggle(guns.count == 1 ? "Put a \(guns[0].title) in the Hand" : "Put the Guns in the Hand", isOn: $givesGun).toggleStyle(.checkbox)
                .help("Makes a simple gun that fits this body. Its slide or bolt and its magazine move in the clips").accessibilityIdentifier("macpoly.character.givesGun")
        }
        Picker("Feel", selection: $style) { ForEach(HumanMove.Style.allCases) { Text($0.title).tag($0) } }
            .pickerStyle(.segmented).accessibilityIdentifier("macpoly.character.style")
        StudioSlider(title: "Pace", value: speed, range: 0.5...1.8, format: { "\(Int(($0 * 100).rounded()))%" }) { speed = $0 }
        HStack {
            Button("Add Moves") { add() }.buttonStyle(.studioPrimary).disabled(problem != nil || moves.isEmpty || busy)
                .help(problem ?? (moves.isEmpty ? "Choose at least one move" : "Write one clip for each chosen move")).accessibilityIdentifier("macpoly.character.addMoves")
            Button("Check Motion") { check() }.disabled(rig == nil || busy)
                .help("Look for sliding feet, loops that jump and gaps at joints").accessibilityIdentifier("macpoly.character.check")
        }
        Button("Bring a Move from Elsewhere…", systemImage: "figure.walk.arrival") { NSApp.sendAction(#selector(StudioWindowController.bringMoveAction(_:)), to: nil, from: nil) }
            .disabled(rig == nil || busy).help("Use a move of another figure, or motion capture from a file").accessibilityIdentifier("macpoly.character.bring")
        if let problem { StudioHint(problem) }
        else if let checks, revision == editor.snapshot.revision { MotionResults(checks: checks) }
        else { StudioHint("Each move is worked out for this body, so its feet stay flat and do not slide. Clips with the same names are made anew.") }
    }

    private func tiles(_ all: [HumanMove], columns: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 8) {
            ForEach(all) { move in
                StudioSymbolTile(title: move.short, symbol: move.symbol, height: 34, chosen: moves.contains(move), help: move.hint) {
                    if moves.remove(move) == nil { moves.insert(move) }
                }
                .accessibilityIdentifier("macpoly.character.move.\(move.rawValue)")
            }
        }
    }

    /// The guns that the chosen moves need.
    private var guns: [HumanGun] { HumanGun.allCases.filter { gun in moves.contains { $0.gun == gun } } }

    private var problem: String? {
        guard let rig else { return "Add a character or a human rig first." }
        do { _ = try HumanBones(rig); return nil } catch { return error.localizedDescription }
    }

    private func add() {
        guard let rig else { return }
        let settings = HumanMoveSettings(moves: HumanMove.allCases.filter(moves.contains), style: style, speed: speed, replaces: true), scene = editor.committedSnapshot
        let guns = givesGun ? guns : []
        let prop = moves.contains(where: \.isCarry) ? carryObject : nil
        editor.rig.calculate("Making Moves", editor: editor) { _, _ in
            let made = try Self.make(settings, guns: guns, for: rig.id, in: scene)
            var command = try HairMotion.adding(to: made.command, of: rig.id, in: scene)
            if let prop {
                command = try CarryMotion.adding(prop, to: command, moves: made.moves, of: rig.id, in: scene).command
            }
            return (command: command, moves: made.moves)
        } then: { made in
            guard editor.addMoves(made) else { return }
            check()
        }
    }

    /// The chosen moves, and the guns for them. With both guns, the hand shows the one whose moves come first.
    private nonisolated static func make(_ settings: HumanMoveSettings, guns: [HumanGun], for rig: SkeletonID, in scene: DocumentSnapshot) throws -> (command: DocumentCommand, moves: [MadeMove]) {
        guard !guns.isEmpty else { return try scene.humanMovesCommand(settings, skeletonID: rig) }
        var now = scene, commands = [DocumentCommand](), made = [MadeMove]()
        func add(_ command: DocumentCommand) throws {
            now = try DocumentReducer.apply(command: command, to: now, selection: .init()).get().snapshot
            commands.append(command)
        }
        var others = settings
        others.moves = settings.moves.filter { move in !guns.contains { $0 == move.gun } }
        if !others.moves.isEmpty {
            let moves = try now.humanMovesCommand(others, skeletonID: rig)
            try add(moves.command)
            made += moves.moves
        }
        for gun in guns.reversed() {
            var own = settings
            own.moves = settings.moves.filter { $0.gun == gun }
            let one = try now.gunCommand(GunRequest(gun, skeletonID: rig, settings: own), attach: { try BoneAttachmentMotion.command(for: $0, in: $1) })
            try add(one.command)
            made = one.moves + made // so that the first clip shows a gun in the hand
        }
        return (.batch(commands: commands, label: "Add Moves"), made)
    }

    private func check() {
        guard let rig else { return }
        let scene = editor.committedSnapshot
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

/// How well each clip moves, with a word on what needs a look.
struct MotionResults: View {
    let checks: [MotionCheck]

    var body: some View {
        if checks.isEmpty { StudioHint("No clip moves this armature yet.") }
        ScrollView {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(checks, id: \.clipID) { check in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: check.findings.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(check.findings.isEmpty ? Color.green : Color.orange).accessibilityLabel(check.findings.isEmpty ? "Good" : "Needs a look")
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(check.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                Spacer()
                                if let speed = check.speed, speed != 0 { Text(String(format: "%.2f m/s", speed)).monospacedDigit().foregroundStyle(.secondary).help("How fast the game moves the character in this clip") }
                            }
                            ForEach(check.findings.map(\.message), id: \.self) { Text($0).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                        }
                    }
                }
            }
        }
        .frame(maxHeight: 210).fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("macpoly.character.results")
    }
}

private extension HumanMove {
    var symbol: String {
        switch self {
        case .idle: "figure.stand"
        case .walk: "figure.walk"
        case .run: "figure.run"
        case .jump: "figure.jumprope"
        case .attack: "figure.boxing"
        case .frontFlip: "arrow.clockwise"
        case .backFlip: "arrow.counterclockwise"
        case .sideFlip: "figure.gymnastics"
        case .shoulderCarry: "hammer"
        case .carryWalk: "figure.walk"
        case .wave: "hand.wave"
        case .nod: "person.fill.checkmark"
        case .shakeHead: "person.fill.xmark"
        case .point: "hand.point.right"
        case .cheer: "figure.arms.open"
        case .sitDown: "chair"
        case .talk: "person.wave.2"
        case .dance: "figure.dance"
        case .swordReady: "figure.martial.arts"
        case .swordSlash: "figure.fencing"
        case .twoHandReady: "figure.hockey"
        case .twoHandChop: "figure.baseball"
        case .bowReady: "scope"
        case .bowShot: "figure.archery"
        case .staffReady: "figure.taichi"
        case .staffStrike: "figure.lacrosse"
        case .rifleReady, .pistolReady: "shield"
        case .rifleAim, .pistolAim: "target"
        case .rifleFire, .pistolFire: "burst"
        case .rifleReload, .pistolReload: "arrow.triangle.2.circlepath"
        case .rifleRun, .pistolRun: "figure.run"
        }
    }
    var hint: String {
        switch self {
        case .idle: "Stand and breathe"
        case .walk: "Walk on the spot, for the game to move along"
        case .run: "Run on the spot, for the game to move along"
        case .jump: "Crouch, leap and land"
        case .attack: "Strike from above with the right hand"
        case .frontFlip: "Leap, tuck and turn over forward"
        case .backFlip: "Leap, tuck and turn over backward"
        case .sideFlip: "Leap, tuck and turn over to the side"
        case .shoulderCarry: "Balance a long tool across the right shoulder"
        case .carryWalk: "Walk with a long tool across the right shoulder"
        case .wave: "Wave hello with the right hand"
        case .nod: "Nod yes"
        case .shakeHead: "Shake the head for no"
        case .point: "Point straight ahead"
        case .cheer: "Throw both fists up, twice"
        case .sitDown: "Sit down on a chair and stay there"
        case .talk: "Talk with the hands, again and again"
        case .dance: "Step and touch to a beat, again and again"
        case .swordReady: "Stand ready with a sword in the right hand"
        case .swordSlash: "Slash across with a sword in the right hand"
        case .twoHandReady: "Stand ready with a long sword in both hands"
        case .twoHandChop: "Chop down with a long sword in both hands"
        case .bowReady: "Stand ready with a bow in the left hand"
        case .bowShot: "Draw the bow to the chin, aim and let go"
        case .staffReady: "Stand ready with a staff in both hands"
        case .staffStrike: "Bring the staff down in front"
        case .rifleReady: "Stand ready with a rifle held low"
        case .rifleAim: "Aim a rifle from the shoulder"
        case .rifleFire: "Fire a rifle once, with its kick"
        case .rifleReload: "Change the magazine of a rifle and load it"
        case .rifleRun: "Run with a rifle across the chest"
        case .pistolReady: "Stand ready with a pistol held low"
        case .pistolAim: "Aim a pistol with both hands"
        case .pistolFire: "Fire a pistol once, with its kick"
        case .pistolReload: "Change the magazine of a pistol and pull the slide"
        case .pistolRun: "Run with a pistol in the right hand"
        }
    }
    /// The title where there is little room.
    var short: String {
        switch self {
        case .shoulderCarry: "Carry"
        case .carryWalk: "Carry Walk"
        case .swordReady: "Sword"
        case .swordSlash: "Slash"
        case .twoHandReady: "Two Hands"
        case .twoHandChop: "Chop"
        case .bowReady: "Bow"
        case .bowShot: "Shoot"
        case .staffReady: "Staff"
        case .staffStrike: "Strike"
        case .rifleReady, .pistolReady: "Ready"
        case .rifleAim, .pistolAim: "Aim"
        case .rifleFire, .pistolFire: "Fire"
        case .rifleReload, .pistolReload: "Reload"
        case .rifleRun, .pistolRun: "Run"
        default: title
        }
    }
}
