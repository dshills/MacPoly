import PolyCore
import PolyAutomation
import PolyEvaluation
import SwiftUI

/// The one place for hair. On a character: pictures of the styles, and the settings of the hair it has, and combing by hand. On any other mesh: hair and fur by hand.
struct HairSection: View {
    let editor: DocumentEditorState
    let object: SceneObject
    @Environment(\.studioColors) private var colors
    @State private var isDragging = false

    /// Who wears the hair, and the hair, if there is any.
    private var pair: (wearer: ObjectID, hair: ObjectID?)? {
        let scene = editor.snapshot
        if object.hair != nil { return scene.wearer(ofHair: object.id).map { ($0, object.id) } }
        guard let rig = object.kind.meshData?.skinBinding?.skeletonID, scene.wearer(following: rig) == object.id,
              let bones = scene.skeletons[rig], (try? HumanBones.found(in: bones)) != nil else { return nil }
        return (object.id, scene.hair(on: object.id).first)
    }

    var body: some View {
        if let pair {
            let style = pair.hair.flatMap { editor.snapshot.objects[$0]?.hair }
            StudioSection("Hair", systemImage: "comb", identifier: "macpoly.inspector.hair") {
                VStack(alignment: .leading, spacing: 10) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(HairStyle.Cut.allCases) { cut in
                            StudioTile(title: cut.title, key: "hair.\(cut.rawValue)", symbol: "comb", height: 54, chosen: style?.cut == cut && style?.layers == nil, help: "Give the character \(cut.title.lowercased()) hair") {
                                .scene { try HairSample.scene(cut) }
                            } action: { choose(cut) }
                            .accessibilityIdentifier("macpoly.hair.\(cut.rawValue)")
                        }
                    }
                    DrawnHairTiles(chosen: style?.layers == nil ? nil : style?.drawn) { cut in
                        apply(pair) { try $0.drawnStyle(cut, on: pair.wearer, from: style) }
                    }
                    if let style { settings(style, pair) } else { StudioHint("The hair fits the head, moves with it and goes into game files with the character.") }
                    DisclosureGroup(object.hair == nil ? "Fur on the Body" : "Comb by Hand") { GroomInspector(editor: editor, host: object.id).id(object.id).padding(.top, 6) }
                        .accessibilityIdentifier("macpoly.hair.groom")
                }
                .disabled(object.locked)
            }
        } else {
            StudioSection("Hair and Fur", systemImage: "comb") { GroomInspector(editor: editor, host: object.id).id(object.id) }
        }
    }

    /// A character finds its hair near the top. On other meshes hair is a detail further down.
    var isOnCharacter: Bool { pair != nil }

    @ViewBuilder private func settings(_ style: HairStyle, _ pair: (wearer: ObjectID, hair: ObjectID?)) -> some View {
        if let layers = style.layers {
            let swing = style.swing ?? HairSwing()
            slider("Swing", swing.swing, 0...1) { $0.swing = HairSwing(swing: $1, stiffness: swing.stiffness) }.help("How far braids and long locks swing behind the head")
            slider("Stiffness", swing.stiffness, 0...1) { $0.swing = HairSwing(swing: swing.swing, stiffness: $1) }.help("From loose and slow to springy and quick")
            slider("Over the Eyes", style.overEyes, 0...1) { $0.overEyes = $1 }.help("How much of the eyes the hair may cover. At 0 it ends above them or falls around them")
            slider("Shine Height", style.tones.shineHeight, 0...1) { $0.tones.shineHeight = $1 }.help("How high the band of light runs, from just over the fringe to the top of the head")
            slider("Shine Strength", style.tones.shineStrength, 0...1) { $0.tones.shineStrength = $1 }.help("How bright the band of light is, from the color of the hair to white")
            slider("Dark Tone", style.tones.darkness, 0...1) { $0.tones.darkness = $1 }.help("How dark the gaps between locks, the roots and the undersides are")
            if layers.contains(where: \.hasRibbon) { ribbon(style, pair) }
            if let hair = pair.hair { HairDrawButton(editor: editor, hair: hair) }
            HairLayerList(layers: layers, dragging: { drag($0) }, picked: Binding(get: { editor.hairShape.layer }, set: { editor.hairShape.choose($0, editor: editor) })) { edit in change { edit(&$0.layers) } }
        } else { plainSettings(style) }
        colorsAndCount(style, pair)
    }

    private func ribbon(_ style: HairStyle, _ pair: (wearer: ObjectID, hair: ObjectID?)) -> some View {
        let slots = pair.hair.flatMap { editor.snapshot.objects[$0]?.kind.meshData?.materialSlots } ?? []
        let shown = slots.count > 1 ? slots[1].flatMap { editor.snapshot.materials[$0]?.baseColorFactor } : nil
        return ColorPicker("Ribbon", selection: Binding(get: { Color(.sRGBLinear, red: shown?.x ?? 0.27, green: shown?.y ?? 0.008, blue: shown?.z ?? 0.02) }, set: { picked in
            let now = picked.resolve(in: EnvironmentValues())
            change { $0.ribbonColor = [min(1, max(0, Double(now.linearRed))), min(1, max(0, Double(now.linearGreen))), min(1, max(0, Double(now.linearBlue)))] }
        }), supportsOpacity: false).help("The color of the ribbons").accessibilityIdentifier("macpoly.hair.ribbon")
    }

    @ViewBuilder private func plainSettings(_ style: HairStyle) -> some View {
        StudioSegments(items: HairStyle.Finish.allCases.map { .init(value: $0, title: $0.title, systemImage: nil, help: $0.hint, identifier: "macpoly.hair.finish.\($0.rawValue)") },
                       selection: style.finish, fill: true) { finish in change { $0.finish = finish } }
        slider("Length", style.length, 0.3...3) { $0.length = $1 }
        slider("Volume", style.volume, 0.3...2.5) { $0.volume = $1 }
        slider("Curl", style.curl, 0...1) { $0.curl = $1 }
        slider("Mess", style.mess, 0...1) { $0.mess = $1 }
        if ![.ponytail, .bun, .braid, .spiky, .curly].contains(style.cut) {
            StudioSlider(title: "Part", value: style.part, range: -1...1, dragging: { drag($0) },
                         format: { abs($0) < 0.05 ? "Middle" : $0 < 0 ? "Right" : "Left" }) { value in change { $0.part = value } }
        }
        slider("Density", style.density, 0.3...4) { $0.density = $1 }
    }

    @ViewBuilder private func colorsAndCount(_ style: HairStyle, _ pair: (wearer: ObjectID, hair: ObjectID?)) -> some View {
        HStack(spacing: 6) {
            ForEach(HairSample.colors, id: \.name) { tone in
                Button { change { $0.color = tone.color } } label: {
                    Circle().fill(Color(.sRGBLinear, red: tone.color.x, green: tone.color.y, blue: tone.color.z)).frame(width: 20, height: 20)
                        .overlay { Circle().strokeBorder(style.color == tone.color ? colors.accent : Color.primary.opacity(0.18), lineWidth: style.color == tone.color ? 2.5 : 1) }
                }
                .buttonStyle(.plain).help(tone.name).accessibilityLabel(tone.name)
            }
            Spacer(minLength: 0)
            ColorPicker("Hair Color", selection: Binding(get: { Color(.sRGBLinear, red: style.color.x, green: style.color.y, blue: style.color.z) }, set: { picked in
                let now = picked.resolve(in: EnvironmentValues())
                change { $0.color = [min(1, max(0, Double(now.linearRed))), min(1, max(0, Double(now.linearGreen))), min(1, max(0, Double(now.linearBlue)))] }
            }), supportsOpacity: false).labelsHidden().help("Any other color").accessibilityIdentifier("macpoly.hair.color")
        }
        HStack {
            Button { change { $0.seed = $0.seed % 9999 + 1 } } label: { Label("Shuffle", systemImage: "shuffle") }
                .help("Lay the locks a little differently").accessibilityIdentifier("macpoly.hair.shuffle")
            Spacer()
            if let hair = pair.hair {
                Text("\(triangles(hair).formatted()) triangles").monospacedDigit().foregroundStyle(.secondary).font(.system(size: 11))
                Button(role: .destructive) { remove(hair, pair.wearer) } label: { Image(systemName: "trash") }
                    .help("Remove the hair").accessibilityLabel("Remove Hair").accessibilityIdentifier("macpoly.hair.remove")
            }
        }
        .controlSize(.small)
        StudioHint((style.layers == nil ? style.finish.hint : "Pointed locks in layers. They follow the guides around the head.") + (style.finish == .strands ? "" : " Changing a setting makes the hair anew, so shape it by hand last."))
    }

    private func slider(_ title: String, _ value: Double, _ range: ClosedRange<Double>, _ set: @escaping (inout HairStyle, Double) -> Void) -> some View {
        StudioSlider(title: title, value: value, range: range, dragging: { drag($0) }, format: { "\(Int(($0 * 100).rounded()))%" }) { value in change { set(&$0, value) } }
    }

    private func triangles(_ id: ObjectID) -> Int {
        if let groom = editor.snapshot.grooms[id] { return groom.segmentCount * 6 }
        return editor.snapshot.objects[id]?.kind.meshData.flatMap { editor.snapshot.meshes[$0.meshID] }.map { $0.cornerCount - 2 * $0.faceCount } ?? 0
    }

    func choose(_ cut: HairStyle.Cut) {
        guard let pair else { return }
        guard pair.hair == nil else { return change { $0 = .changing($0, to: cut) } }
        var style = HairStyle(cut)
        if let own = editor.snapshot.hairColor(of: pair.wearer) { style.color = own }
        apply(style, pair)
    }

    func change(_ edit: (inout HairStyle) -> Void) {
        guard let pair, let hair = pair.hair, var style = editor.snapshot.objects[hair]?.hair else { return }
        let old = style
        edit(&style)
        if style != old { apply(style, pair) }
    }

    /// While a slider moves, only the shape follows. The clips get their new swing when it is let go, still in the same undo step.
    private func drag(_ moves: Bool) {
        if moves { isDragging = true } else if isDragging {
            isDragging = false
            if let pair, let hair = pair.hair, let style = editor.snapshot.objects[hair]?.hair, style != editor.committedSnapshot.objects[hair]?.hair { apply(style, pair) }
        }
        editor.sharing.drag(moves, in: editor)
    }

    private func remove(_ hair: ObjectID, _ wearer: ObjectID) {
        do { _ = editor.commit(.batch(commands: [try editor.committedSnapshot.hairRemovalCommand(hair), .selectObjects(ids: [wearer])], label: "Remove Hair")) }
        catch { editor.reportTransientError(error.localizedDescription) }
    }

    private func apply(_ style: HairStyle, _ pair: (wearer: ObjectID, hair: ObjectID?)) { apply(pair) { _ in style } }

    private func apply(_ pair: (wearer: ObjectID, hair: ObjectID?), _ style: (DocumentSnapshot) throws -> HairStyle) {
        do {
            let style = try style(editor.committedSnapshot)
            // Worked out from the stored scene, so that the steps of a drag do not add up.
            let made = try editor.committedSnapshot.hairCommand(style, on: pair.wearer, replacing: pair.hair)
            let rig = editor.committedSnapshot.objects[pair.wearer]?.kind.meshData?.skinBinding?.skeletonID
            let command = try isDragging ? made.command : rig.map { try HairMotion.adding(to: made.command, of: $0, in: editor.committedSnapshot) } ?? made.command
            let isDone = editor.sharing.run(.batch(commands: [command, .selectObjects(ids: [object.id])], label: made.command.undoLabel), in: editor)
            if isDone, !isDragging, let message = made.newBones.message { editor.reportTransientError(message) }
        } catch { editor.reportTransientError(error.localizedDescription) }
    }
}

private extension HairStyle.Finish {
    var hint: String {
        switch self {
        case .locks: "Solid shapes that suit low-poly characters."
        case .cards: "Strips with a picture of strands, for detailed game characters."
        case .strands: "Fine hairs for close-ups and pictures. Game files get only the scalp."
        }
    }
}

/// A head that shows how a style looks.
enum HairSample {
    static let colors: [(name: String, color: SIMD3<Double>)] = [
        ("Black", [0.012, 0.010, 0.010]), ("Dark Brown", [0.045, 0.019, 0.010]), ("Brown", [0.13, 0.055, 0.03]), ("Chestnut", [0.23, 0.07, 0.025]),
        ("Copper", [0.42, 0.11, 0.025]), ("Blond", [0.55, 0.32, 0.10]), ("Silver", [0.52, 0.54, 0.58])
    ]

    static func scene(_ cut: HairStyle.Cut) throws -> DocumentSnapshot { try scene(CharacterBody(.hero)) { _, _ in HairStyle(cut, color: [0.23, 0.085, 0.035]) } }

    static func scene(_ body: CharacterBody, _ style: (DocumentSnapshot, ObjectID) throws -> HairStyle) throws -> DocumentSnapshot {
        let start = DocumentSnapshot.makeEmpty(name: "Hair"), id = ObjectID(), hairID = ObjectID()
        var scene = start
        func run(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        try run(start.characterCommand(body, name: "Head", objectID: id, moves: .init(moves: [])).command)
        try run(scene.hairCommand(style(scene, id), on: id, objectID: hairID).command)
        // Only the head stays, seen from close by.
        guard var data = scene.objects[id]?.kind.meshData, let mesh = scene.meshes[data.meshID], let binding = data.skinBinding, let rig = scene.skeletons[binding.skeletonID],
              let head = rig.joints.firstIndex(where: { $0.name == "Head" }) else { return scene }
        let isHead = Set(binding.vertexWeights.filter { pull in pull.value.slots.contains { Int(pull.value.joint($0)) == head && pull.value.share($0) > 0.6 } }.keys)
        let faces = mesh.faces.filter { face in mesh.corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)].allSatisfy { isHead.contains($0.vertexID) } }
        let numbers = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, UInt32($0)) })
        let corners = faces.flatMap { face in mesh.corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)].compactMap { numbers[$0.vertexID] } }, used = Array(Set(corners)).sorted()
        let places = Dictionary(uniqueKeysWithValues: used.enumerated().map { ($1, UInt32($0)) })
        scene.meshes[data.meshID] = try MeshHandle.buildFromRaw(id: data.meshID, positions: used.map { SIMD3(pgVec3d: mesh.vertices[Int($0)].position) }, faceCornerCounts: faces.map(\.cornerCount),
                                                                faceVertexIndices: corners.compactMap { places[$0] }, faceMaterialSlots: faces.map(\.materialSlot)).get().mesh
        data.skinBinding = nil
        scene.objects[id]?.kind = .mesh(data)
        if var hair = scene.objects[hairID]?.kind.meshData {
            hair.skinBinding = nil
            scene.objects[hairID]?.kind = .mesh(hair)
        }
        return scene
    }
}
