import PolyCore
import PolyEvaluation
import SwiftUI
import simd

/// Skirts, collars, sleeves and cuffs of gathered cloth: styles to click, and the settings of the piece that is chosen.
struct RuffleSection: View {
    let editor: DocumentEditorState
    let object: SceneObject
    @Environment(\.studioColors) private var colors
    @State private var chosen: ObjectID?
    /// Shown while a slider moves. The cloth follows when it is let go.
    @State private var draft: Ruffle?
    @State private var isBusy = false
    @State private var showsMore = false
    @State private var symbol: Int?

    /// Who wears the cloth. Nil on anything that is no person.
    var wearer: ObjectID? {
        let scene = editor.snapshot
        guard object.hair == nil, let rig = object.kind.meshData?.skinBinding?.skeletonID, let id = scene.wearer(following: rig), object.ruffle != nil || id == object.id,
              let bones = scene.skeletons[rig], (try? HumanBones(bones)) != nil else { return nil }
        return id
    }

    var body: some View {
        if let wearer {
            let worn = editor.snapshot.ruffles(on: wearer)
            StudioSection("Ruffles", systemImage: "water.waves", count: worn.count, open: object.ruffle != nil, identifier: object.ruffle == nil ? "macpoly.inspector.ruffles" : "macpoly.inspector.ruffles.piece") {
                VStack(alignment: .leading, spacing: 10) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(RuffleStyle.allCases) { style in
                            StudioTile(title: style.title, key: "ruffle.\(style.rawValue)", symbol: "water.waves", height: 72, help: "Add: \(style.title)", backdrop: 0.12) {
                                .filling({ try RuffleSample.scene(style.ruffle) }, aspect: 0.85)
                            } action: { add(style.ruffle, wearer) }
                            .accessibilityIdentifier("macpoly.ruffle.\(style.rawValue)")
                        }
                    }
                    if let piece = current(worn), let ruffle = draft ?? editor.snapshot.objects[piece]?.ruffle { settings(piece, ruffle, worn, wearer) } else {
                        StudioHint("Click a style to put it on. It is gathered around this body, bends with it and goes into game files with it.")
                    }
                }
                .disabled(object.locked || isBusy)
                .overlay { if isBusy { ProgressView().controlSize(.small) } }
            }
        }
    }

    private func current(_ worn: [ObjectID]) -> ObjectID? {
        if let chosen, worn.contains(chosen) { return chosen }
        return worn.contains(object.id) ? object.id : worn.last
    }

    @ViewBuilder private func settings(_ piece: ObjectID, _ ruffle: Ruffle, _ worn: [ObjectID], _ wearer: ObjectID) -> some View {
        let isSkirt = ruffle.place == .waist
        HStack {
            Picker("Piece", selection: Binding(get: { piece }, set: { (chosen, draft, symbol) = ($0, nil, nil) })) {
                ForEach(worn, id: \.self) { id in Text(editor.snapshot.objects[id]?.name ?? "").tag(id) }
            }
            .labelsHidden().accessibilityIdentifier("macpoly.ruffle.piece")
            Spacer()
            Button(role: .destructive) { remove(piece, wearer) } label: { Label("Take Off", systemImage: "xmark") }
                .controlSize(.small).help("Take off this piece").accessibilityIdentifier("macpoly.ruffle.remove")
        }
        Stepper(value: Binding(get: { ruffle.layers }, set: { value in change(piece, wearer) { $0.layers = value; $0.symbols.removeAll { $0.tier > value } } }), in: 1...8) {
            HStack { Text(ruffle.place == .sleeves ? "Puffs" : "Tiers"); Spacer(); Text("\(ruffle.layers)").monospacedDigit().foregroundStyle(.secondary) }
        }
        .font(.system(size: 12)).accessibilityIdentifier("macpoly.ruffle.layers")
        sliders(["length", "fullness", "depth", "flare"] + (isSkirt ? ["waves", "swing"] : []), piece, ruffle, wearer)
        HStack(spacing: 12) {
            color("Cloth", ruffle.color, "cloth") { value in change(piece, wearer) { $0.color = value } }
            color("Trim", ruffle.trim, "trim") { value in change(piece, wearer) { $0.trim = value } }
            Spacer(minLength: 0)
        }
        HStack(spacing: 12) {
            Picker("Print", selection: Binding(get: { ruffle.print }, set: { value in change(piece, wearer) { $0.print = value } })) { ForEach(ClothPrint.allCases) { Text($0.title).tag($0) } }
                .accessibilityIdentifier("macpoly.ruffle.print")
            Picker("Edge", selection: Binding(get: { ruffle.edge }, set: { value in change(piece, wearer) { $0.edge = value } })) { ForEach(Ruffle.Edge.allCases) { Text($0.title).tag($0) } }
                .accessibilityIdentifier("macpoly.ruffle.edge")
        }
        .font(.system(size: 12)).controlSize(.small)
        if ruffle.print == .cardSuits { symbols(piece, ruffle, wearer) }
        DisclosureGroup("More", isExpanded: $showsMore) {
            VStack(alignment: .leading, spacing: 8) {
                sliders(["evenness", "rise", "opening", "points", "facing", "slit", "spread", "top", "start", "over"] + (isSkirt ? (ruffle.layers == 1 ? ["tails"] : []) + ["gathers", "stiffness", "lift", "swirl"] : ruffle.place == .sleeves ? ["creases", "gathers"] : []) + ["border"] + (ruffle.edge == .lace ? ["laceDepth"] : []), piece, ruffle, wearer)
                Toggle("Stitches", isOn: Binding(get: { ruffle.isStitched }, set: { value in change(piece, wearer) { $0.isStitched = value } })).font(.system(size: 12))
                if ruffle.place == .waist {
                    Toggle("Bloomers", isOn: Binding(get: { ruffle.hasBloomers }, set: { value in change(piece, wearer) { $0.hasBloomers = value } })).font(.system(size: 12))
                        .help("Short bloomers under the skirt keep hips and upper thighs covered in every pose.")
                    if ruffle.hasBloomers { sliders(["bloomersLength"], piece, ruffle, wearer) }
                }
            }
            .padding(.top, 6)
        }
        .font(.system(size: 12)).accessibilityIdentifier("macpoly.ruffle.more")
        HStack {
            Button("Fit Again") { change(piece, wearer, always: true) { _ in } }.help("Gather it around the body as it is now").accessibilityIdentifier("macpoly.ruffle.fit")
            Spacer()
            Text("\(triangles(piece).formatted()) triangles").monospacedDigit().foregroundStyle(.secondary).font(.system(size: 11))
            Menu("Limit") {
                Button("No Limit") { change(piece, wearer) { $0.triangles = nil } }
                ForEach([1_000, 2_000, 5_000, 10_000, 20_000], id: \.self) { limit in Button("\(limit.formatted()) Triangles") { change(piece, wearer) { $0.triangles = limit } } }
            }
            .fixedSize().help("The most triangles this piece may have").accessibilityIdentifier("macpoly.ruffle.limit")
        }
        .controlSize(.small)
    }

    private func sliders(_ keys: [String], _ piece: ObjectID, _ ruffle: Ruffle, _ wearer: ObjectID) -> some View {
        ForEach(Ruffle.numbers.filter { keys.contains($0.key) }.sorted { keys.firstIndex(of: $0.key)! < keys.firstIndex(of: $1.key)! }, id: \.key) { setting in
            StudioSlider(title: setting.title, value: ruffle[keyPath: setting.path], range: setting.range, labelWidth: 112, dragging: { drag($0, piece, wearer) }, format: { value in
                switch setting.key {
                case "facing": "\(Int(value.rounded()))°"
                case "over": "\(Int(value.rounded()))"
                case "fullness": value.formatted(.number.precision(.fractionLength(1))) + "×"
                default: "\(Int((value * 100).rounded()))%"
                }
            }) { value in set(piece, wearer) { $0[keyPath: setting.path] = setting.key == "over" ? value.rounded() : value } }
            .help(setting.help)
        }
    }

    // MARK: Symbols

    @ViewBuilder private func symbols(_ piece: ObjectID, _ ruffle: Ruffle, _ wearer: ObjectID) -> some View {
        if ruffle.symbols.isEmpty {
            sliders(["symbolSize", "symbolRows"], piece, ruffle, wearer)
            Button("Place Symbols by Hand") { change(piece, wearer) { $0.symbols = Self.start(tiers: $0.layers) }; symbol = 0 }
                .controlSize(.small).help("Give each heart and club a place of its own").accessibilityIdentifier("macpoly.ruffle.symbols.place")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                RuffleSymbolMap(tiers: ruffle.place == .sleeves ? 1 : ruffle.layers, symbols: ruffle.symbols, chosen: $symbol) { i, moved in set(piece, wearer) { $0.symbols[i] = moved } } dragging: { drag($0, piece, wearer) }
                HStack {
                    Menu("Add") {
                        ForEach(Ruffle.Symbol.Kind.allCases, id: \.self) { kind in
                            Button(kind.rawValue.capitalized) { change(piece, wearer) { $0.symbols.append(.init(kind, size: 0.8)) }; symbol = ruffle.symbols.count }
                        }
                    }
                    .fixedSize().disabled(ruffle.symbols.count >= 60).accessibilityIdentifier("macpoly.ruffle.symbols.add")
                    Button("Remove") {
                        guard let i = symbol, ruffle.symbols.indices.contains(i) else { return }
                        symbol = nil
                        change(piece, wearer) { $0.symbols.remove(at: i) }
                    }
                    .disabled(symbol.map { !ruffle.symbols.indices.contains($0) } ?? true).accessibilityIdentifier("macpoly.ruffle.symbols.remove")
                    Spacer()
                    Button("Even") { symbol = nil; change(piece, wearer) { $0.symbols = [] } }.help("Spread the symbols evenly again").accessibilityIdentifier("macpoly.ruffle.symbols.even")
                }
                .controlSize(.small)
                if let i = symbol, ruffle.symbols.indices.contains(i) {
                    let own = ruffle.symbols[i]
                    part("Around", own.angle, -180...180, "°", 1, piece, wearer) { $0.symbols[i].angle = $1 }
                    part("Height", own.height, 0...1, "%", 100, piece, wearer) { $0.symbols[i].height = $1 }
                    part("Width", own.width, 0.4...1.5, "%", 100, piece, wearer) { $0.symbols[i].width = $1 }
                    part("Size", own.size, 0.3...2, "%", 100, piece, wearer) { $0.symbols[i].size = $1 }
                } else { StudioHint("Drag a symbol to its place on the unrolled cloth. The middle is in front.") }
            }
        }
    }

    private func part(_ title: String, _ value: Double, _ range: ClosedRange<Double>, _ unit: String, _ scale: Double, _ piece: ObjectID, _ wearer: ObjectID, _ edit: @escaping (inout Ruffle, Double) -> Void) -> some View {
        StudioSlider(title: title, value: value, range: range, dragging: { drag($0, piece, wearer) }, format: { "\(Int(($0 * scale).rounded()))\(unit)" }) { value in set(piece, wearer) { edit(&$0, value) } }
    }

    static func start(tiers: Int) -> [Ruffle.Symbol] {
        let top: [Ruffle.Symbol] = [.init(.heart, angle: -50, height: 0.8, size: 0.8), .init(.heart, angle: -16, height: 0.3, size: 0.8), .init(.heart, angle: 16, height: 0.8, size: 0.8), .init(.heart, angle: 50, height: 0.3, size: 0.8)]
        return top + (tiers > 1 ? [.init(.club, tier: 2, angle: -34, size: 0.75), .init(.diamond, tier: 2, angle: 34, size: 0.75)] : [])
    }

    // MARK: Changes

    /// Sliders show their numbers at once, and the cloth is made when they are let go.
    func drag(_ isMoving: Bool, _ piece: ObjectID, _ wearer: ObjectID) {
        if isMoving { draft = editor.snapshot.objects[piece]?.ruffle } else if let made = draft { put(made, on: wearer, replacing: piece) }
    }

    private func set(_ piece: ObjectID, _ wearer: ObjectID, _ edit: (inout Ruffle) -> Void) {
        guard var now = draft else { return change(piece, wearer, edit) }
        edit(&now)
        draft = now
    }

    func change(_ piece: ObjectID, _ wearer: ObjectID, always: Bool = false, _ edit: (inout Ruffle) -> Void) {
        guard let old = editor.committedSnapshot.objects[piece]?.ruffle else { return }
        var new = old
        edit(&new)
        if new != old || always { put(new, on: wearer, replacing: piece) }
    }

    func add(_ ruffle: Ruffle, _ wearer: ObjectID) {
        let id = ObjectID()
        put(ruffle, on: wearer, new: id) { (chosen, symbol) = (id, nil) }
    }

    private func put(_ ruffle: Ruffle, on wearer: ObjectID, new: ObjectID = ObjectID(), replacing old: ObjectID? = nil, then: @escaping @MainActor () -> Void = {}) {
        guard old == nil || editor.committedSnapshot.objects[old!]?.ruffle != ruffle || draft == nil else { return draft = nil }
        editor.gather(on: wearer, selecting: object.id, busy: { isBusy = $0; if !$0 { draft = nil } }, then: then) { let made = try $0.ruffleCommand(ruffle, on: wearer, id: new, replacing: old); return (made.command, made.newBones) }
    }

    private func remove(_ piece: ObjectID, _ wearer: ObjectID) {
        editor.gather(on: wearer, selecting: object.id == piece ? wearer : object.id, busy: { isBusy = $0 }, then: { chosen = nil }) { (try $0.ruffleRemovalCommand(piece), 0) }
    }

    private func color(_ title: String, _ value: SIMD3<Double>, _ key: String, _ set: @escaping (SIMD3<Double>) -> Void) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
            ColorPicker(title, selection: Binding(get: { Color(.sRGBLinear, red: value.x, green: value.y, blue: value.z) }, set: { picked in
                let now = picked.resolve(in: EnvironmentValues())
                set([min(1, max(0, Double(now.linearRed))), min(1, max(0, Double(now.linearGreen))), min(1, max(0, Double(now.linearBlue)))])
            }), supportsOpacity: false).labelsHidden().accessibilityIdentifier("macpoly.ruffle.color.\(key)")
        }
    }

    private func triangles(_ piece: ObjectID) -> Int { editor.snapshot.objects[piece]?.kind.meshData.flatMap { editor.snapshot.meshes[$0.meshID] }?.triangleCount ?? 0 }
}

/// The cloth unrolled, as seen from the front: one row for each tier, with the symbols where they are.
private struct RuffleSymbolMap: View {
    let tiers: Int
    let symbols: [Ruffle.Symbol]
    @Binding var chosen: Int?
    let move: (Int, Ruffle.Symbol) -> Void
    let dragging: (Bool) -> Void
    @Environment(\.studioColors) private var colors
    @State private var isDragging = false

    var body: some View {
        let row = 34.0, height = row * Double(tiers)
        GeometryReader { space in
            let wide = space.size.width
            ZStack(alignment: .topLeading) {
                ForEach(0..<tiers, id: \.self) { tier in
                    Rectangle().fill(Color.primary.opacity(tier % 2 == 0 ? 0.10 : 0.05)).frame(width: wide, height: row).offset(y: Double(tier) * row)
                }
                Rectangle().fill(Color.primary.opacity(0.18)).frame(width: 1, height: height).offset(x: wide / 2)
                ForEach(symbols.indices, id: \.self) { i in
                    let one = symbols[i], place = CGPoint(x: (one.angle + 180) / 360 * wide, y: (Double(one.tier - 1) + 0.25 + 0.5 * one.height) * row)
                    Image(systemName: "suit.\(one.kind.rawValue).fill").font(.system(size: 8 + 7 * one.size))
                        .foregroundStyle([.heart, .diamond].contains(one.kind) ? Color.red : Color.primary)
                        .padding(4).background { if chosen == i { RoundedRectangle(cornerRadius: 6).strokeBorder(colors.accent, lineWidth: 2) } }
                        .contentShape(Rectangle()).position(place)
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("ruffle.map")).onChanged { value in
                            chosen = i
                            guard isDragging || hypot(value.translation.width, value.translation.height) > 2 else { return }
                            if !isDragging { isDragging = true; dragging(true) }
                            let y = min(height - 0.01, max(0, value.location.y)) / row, tier = Int(y)
                            var next = one
                            next.angle = min(180, max(-180, (value.location.x / wide * 360 - 180).rounded()))
                            next.tier = tier + 1
                            next.height = min(1, max(0, (y - Double(tier) - 0.25) * 2))
                            move(i, next)
                        }.onEnded { _ in if isDragging { isDragging = false; dragging(false) } })
                        .accessibilityLabel("\(one.kind.rawValue), tier \(one.tier), \(Int(one.angle)) degrees").accessibilityAddTraits(.isButton).accessibilityAction { chosen = i }
                }
            }
            .coordinateSpace(name: "ruffle.map")
        }
        .frame(height: height).clipShape(RoundedRectangle(cornerRadius: 7)).accessibilityIdentifier("macpoly.ruffle.symbols.map")
    }
}

extension DocumentEditorState {
    /// Changes the ruffles of a figure in one undo step, with the swing of its skirts in every clip. The window stays free meanwhile.
    func gather(on wearer: ObjectID, selecting: ObjectID, busy: @escaping @MainActor (Bool) -> Void, then: @escaping @MainActor () -> Void, _ make: @escaping @Sendable (DocumentSnapshot) throws -> (command: DocumentCommand, newBones: Int)) {
        let scene = committedSnapshot
        guard let rig = scene.objects[wearer]?.kind.meshData?.skinBinding?.skeletonID else { return }
        busy(true)
        Task {
            defer { busy(false) }
            do {
                let (command, newBones) = try await Task.detached(priority: .userInitiated) { let made = try make(scene); return (try HairMotion.adding(to: made.command, of: rig, in: scene), made.newBones) }.value
                guard committedSnapshot.revision == scene.revision else { return reportTransientError("The scene changed while the cloth was being gathered. Try again.") }
                if sharing.run(.batch(commands: [command, .selectObjects(ids: [selecting])], label: command.undoLabel), in: self) {
                    then()
                    if newBones > 0 { reportTransientError("This change gave the skirt \(newBones) \(newBones == 1 ? "bone" : "bones") that it did not have before. Undo brings back how it was.") }
                }
            } catch { reportTransientError(error.localizedDescription) }
        }
    }
}

/// A piece on its own for a picture on a tile.
enum RuffleSample {
    static func scene(_ ruffle: Ruffle) throws -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeEmpty(name: "Ruffle")
        func run(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        let id = ObjectID()
        try run(scene.characterCommand(CharacterBody(.tall, detail: .medium), name: "Model", objectID: id, turn: -20, moves: .init(moves: [])).command)
        var still = ruffle
        still.swing = 0
        // A small picture shows no more than this, and is there sooner.
        if ruffle.place == .waist { still.triangles = 9_000 }
        let made = try scene.ruffleCommand(still, on: id)
        try run(made.command)
        try run(.deleteObjects(objectIDs: [id], keepChildren: true))
        // Two cuffs would be two dots far apart, so one of them fills the tile.
        if ruffle.place == .sleeves || ruffle.place == .wrists, let data = scene.objects[made.id]?.kind.meshData, let mesh = scene.meshes[data.meshID] {
            try run(.replaceMesh(meshID: mesh.meshID, newMesh: mesh.oneOfPair(), label: "One of a Pair"))
        }
        return scene
    }
}
