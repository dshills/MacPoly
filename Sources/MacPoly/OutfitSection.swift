import AppKit
import PolyCore
import PolyEvaluation
import SwiftUI
import simd

/// The one place for clothes: whole outfits, single pieces, and the settings of the piece that is chosen.
struct OutfitSection: View {
    let editor: DocumentEditorState
    let object: SceneObject
    @Environment(\.studioColors) private var colors
    @State private var chosen: Garment.Kind?
    /// Shown while a slider moves on a figure that takes a moment to dress.
    @State private var draft: [Garment]?
    @State private var isBusy = false
    @State private var look: Look?

    private struct Look { let revision: UInt64, clips: Int, findings: [OutfitCheck.Finding] }

    /// Who wears the clothes. Nil on anything that is no person.
    var wearer: ObjectID? {
        let scene = editor.snapshot
        if object.garment != nil { return scene.wearer(ofGarment: object.id) }
        guard object.hair == nil, let rig = object.kind.meshData?.skinBinding?.skeletonID, scene.wearer(following: rig) == object.id,
              let bones = scene.skeletons[rig], (try? HumanBones.found(in: bones)) != nil else { return nil }
        return object.id
    }

    /// Why a figure that is almost a person gets no clothes.
    private var problem: String? {
        guard object.garment == nil, object.hair == nil, let rig = object.kind.meshData?.skinBinding?.skeletonID, editor.snapshot.wearer(following: rig) == object.id else { return nil }
        return editor.snapshot.skeletons[rig].flatMap(HumanBones.problem)
    }

    /// Takes too long to follow a slider. A detailed figure counts as slow until a fitting was quick on this Mac.
    private func isSlow(_ id: ObjectID) -> Bool { isLarge(id) && OutfitPace.seconds[id] ?? 1 > 0.07 }
    private func isLarge(_ id: ObjectID) -> Bool { editor.snapshot.objects[id]?.kind.meshData.flatMap { editor.snapshot.meshes[$0.meshID] }?.faceCount ?? 0 > 4000 }

    var body: some View {
        if let wearer {
            let worn = draft ?? editor.snapshot.wardrobe(on: wearer)
            StudioSection("Outfit", systemImage: "tshirt", count: worn.count, open: object.garment != nil, identifier: object.garment == nil ? "macpoly.inspector.outfit" : "macpoly.inspector.outfit.piece") {
                VStack(alignment: .leading, spacing: 10) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                        ForEach(Outfit.allCases) { outfit in
                            StudioTile(title: outfit.title, key: "outfit.\(outfit.rawValue)", symbol: "figure.stand", height: 88, chosen: isWorn(outfit, worn), help: "Put on: \(outfit.pieces.map { $0.kind.title.lowercased() }.joined(separator: ", ")). Click, or drag it onto a character") {
                                .filling({ try OutfitSample.scene(outfit.pieces) }, aspect: 0.58)
                            } action: { put(on: outfit.pieces, wearer) }
                            .onDrag { OutfitDrag.item(outfit.rawValue) }
                            .accessibilityIdentifier("macpoly.outfit.\(outfit.rawValue)")
                        }
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(Garment.Kind.allCases) { kind in
                            let isOn = worn.contains { $0.kind == kind }
                            StudioTile(title: kind.title, key: "garment.\(kind.rawValue)", symbol: "tshirt", height: 52, chosen: isOn, help: isOn ? "Change the \(kind.title.lowercased())" : "Put on the \(kind.title.lowercased()). Click, or drag it onto a character") {
                                .filling({ try OutfitSample.scene([Garment(kind)], alone: true) }, aspect: 0.85)
                            } action: {
                                chosen = kind
                                if !isOn { put(on: worn + [Garment(kind)], wearer) }
                            }
                            .onDrag { OutfitDrag.item(kind.rawValue) }
                            .accessibilityIdentifier("macpoly.outfit.piece.\(kind.rawValue)")
                        }
                    }
                    if worn.isEmpty { StudioHint("Clothes fit this body, bend with it and go into game files with it. The skin below them is left out.") } else { settings(worn, wearer) }
                }
                .disabled(object.locked || isBusy)
                .overlay { if isBusy { ProgressView().controlSize(.small) } }
            }
        } else if let problem {
            StudioSection("Outfit", systemImage: "tshirt", identifier: "macpoly.inspector.outfit") { StudioHint(problem) }
        }
    }

    private func isWorn(_ outfit: Outfit, _ worn: [Garment]) -> Bool {
        let own = outfit.pieces
        return own.count == worn.count && own.allSatisfy { piece in worn.contains { $0.kind == piece.kind && $0.looseness == piece.looseness && $0.length == piece.length && $0.sleeves == piece.sleeves && $0.bootShape == piece.bootShape && $0.shirtShape == piece.shirtShape } }
    }

    @ViewBuilder private func settings(_ worn: [Garment], _ wearer: ObjectID) -> some View {
        let own = object.garment?.kind, piece = worn.first { $0.kind == chosen } ?? worn.first { $0.kind == own } ?? worn[worn.count - 1]
        // One name for the piece that the settings below belong to. A click on another tile changes it.
        HStack {
            Text(piece.kind.title).font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader).accessibilityIdentifier("macpoly.outfit.settings")
            Spacer()
            Button(role: .destructive) { put(on: worn.filter { $0.kind != piece.kind }, wearer) } label: { Label("Take Off", systemImage: "xmark") }
                .controlSize(.small).help("Take off the \(piece.kind.title.lowercased())").accessibilityIdentifier("macpoly.outfit.remove")
        }
        slider("Looseness", piece.looseness, 0...1, wearer) { change(piece.kind, wearer) { $0.looseness = $1 } ($0) }
        slider(piece.kind.lengthTitle, piece.length, 0.3...1.2, wearer) { change(piece.kind, wearer) { $0.length = $1 } ($0) }
        if [.shirt, .jacket, .gloves].contains(piece.kind) { slider(piece.kind == .gloves ? "Fingers" : "Sleeves", piece.sleeves, 0...1, wearer) { change(piece.kind, wearer) { $0.sleeves = $1 } ($0) } }
        if piece.kind == .shirt {
            Picker("Cut", selection: Binding(get: { piece.shirtShape }, set: { shape in change(.shirt, wearer) { shirt, _ in shirt.shirtShape = shape } (0) })) {
                ForEach(Garment.ShirtShape.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).help("Blouse adds a gathered button front and tucks the hem up under a bodice.").accessibilityIdentifier("macpoly.outfit.shirtShape")
        }
        if piece.kind == .boots {
            Picker("Shape", selection: Binding(get: { piece.bootShape }, set: { shape in change(.boots, wearer) { boots, _ in boots.bootShape = shape } (0) })) {
                ForEach(Garment.BootShape.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).help("Soft boots follow the foot. Block Heel has a heel, a slim ankle and a worn toe.").accessibilityIdentifier("macpoly.outfit.bootShape")
        }
        HStack(spacing: 12) {
            color("Cloth", piece.color, "cloth") { value in change(piece.kind, wearer) { piece, _ in piece.color = value } (0) }
            color(piece.kind.trimTitle, piece.trim, "trim") { value in change(piece.kind, wearer) { piece, _ in piece.trim = value } (0) }
            Spacer(minLength: 0)
        }
        Divider()
        HStack {
            Button("Fit Again") { fitAgain(wearer) }.help("Fit the clothes to the body as it is now, and look for places that show through").accessibilityIdentifier("macpoly.outfit.fit")
            Spacer()
            Text("\(triangles(wearer).formatted()) triangles").monospacedDigit().foregroundStyle(.secondary).font(.system(size: 11))
            Menu("Limit") {
                Button("No Limit") { put(on: worn.map { var piece = $0; piece.triangles = nil; return piece }, wearer) }
                ForEach([500, 1_000, 2_000, 5_000], id: \.self) { limit in Button("\(limit.formatted()) Triangles") { put(on: worn, wearer, triangles: limit) } }
            }
            .fixedSize().help("The most triangles that all clothes together may have").accessibilityIdentifier("macpoly.outfit.limit")
        }
        .controlSize(.small)
        if let look, look.revision == editor.snapshot.revision { result(look) }
    }

    @ViewBuilder private func result(_ look: Look) -> some View {
        if look.findings.isEmpty {
            Label(look.clips == 0 ? "The clothes fit." : "Nothing shows through in \(look.clips == 1 ? "the clip" : "\(look.clips) clips").", systemImage: "checkmark.circle.fill")
                .font(.system(size: 12)).foregroundStyle(.secondary).accessibilityIdentifier("macpoly.outfit.result")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(look.findings.prefix(6).enumerated()), id: \.offset) { _, f in
                    Button { show(f) } label: {
                        Label("\(f.clip), frame \(f.frame): shows through the \(f.piece)", systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).lineLimit(2).multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.plain).help("Show this moment")
                }
                StudioHint(look.findings.count > 6 ? "And \(look.findings.count - 6) more. More looseness helps." : "More looseness helps.")
            }
            .accessibilityIdentifier("macpoly.outfit.result")
        }
    }

    private func slider(_ title: String, _ value: Double, _ range: ClosedRange<Double>, _ wearer: ObjectID, _ set: @escaping (Double) -> Void) -> some View {
        StudioSlider(title: title, value: value, range: range, dragging: { isMoving in
            if isMoving, isSlow(wearer) { draft = editor.snapshot.wardrobe(on: wearer) }
            guard let pieces = draft else { return editor.sharing.drag(isMoving, in: editor) }
            if !isMoving { put(on: pieces, wearer) }
        }, format: { "\(Int(($0 * 100).rounded()))%" }) { set($0) }
    }

    private func color(_ title: String, _ value: SIMD3<Double>, _ key: String, _ set: @escaping (SIMD3<Double>) -> Void) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
            ColorPicker(title, selection: Binding(get: { Color(.sRGBLinear, red: value.x, green: value.y, blue: value.z) }, set: { picked in
                let now = picked.resolve(in: EnvironmentValues())
                set([min(1, max(0, Double(now.linearRed))), min(1, max(0, Double(now.linearGreen))), min(1, max(0, Double(now.linearBlue)))])
            }), supportsOpacity: false).labelsHidden().accessibilityIdentifier("macpoly.outfit.color.\(key)")
        }
    }

    private func triangles(_ wearer: ObjectID) -> Int {
        editor.snapshot.garments(on: wearer).reduce(0) { sum, id in sum + (editor.snapshot.objects[id]?.kind.meshData.flatMap { editor.snapshot.meshes[$0.meshID] }?.triangleCount ?? 0) }
    }

    /// Changes one piece. While a slider moves on a detailed figure, only the numbers follow, and the clothes do when it is let go.
    func change(_ kind: Garment.Kind, _ wearer: ObjectID, _ edit: @escaping (inout Garment, Double) -> Void) -> (Double) -> Void {
        { value in
            var pieces = draft ?? editor.snapshot.wardrobe(on: wearer)
            guard let i = pieces.firstIndex(where: { $0.kind == kind }) else { return }
            let old = pieces[i]
            edit(&pieces[i], value)
            guard pieces[i] != old else { return }
            if draft != nil { draft = pieces } else { put(on: pieces, wearer) }
        }
    }

    func put(on pieces: [Garment], _ wearer: ObjectID, triangles: Int? = nil, refit: Bool = false, then: (@MainActor () -> Void)? = nil) {
        // Worked out from the stored scene, so that the steps of a drag do not add up.
        let scene = editor.committedSnapshot, keep = object.garment.map { own in pieces.contains { $0.kind == own.kind } } ?? true ? object.id : wearer
        editor.dress(wearer, in: pieces, triangles: triangles, refit: refit, from: scene, selecting: keep, inBackground: isSlow(wearer), busy: { isBusy = $0; if !$0 { draft = nil } }, then: then)
    }

    private func fitAgain(_ wearer: ObjectID) {
        put(on: editor.snapshot.wardrobe(on: wearer), wearer, refit: true) {
            let scene = editor.snapshot, every = isLarge(wearer) ? 6 : 2
            guard let rig = scene.objects[wearer]?.kind.meshData?.skinBinding.flatMap({ scene.skeletons[$0.skeletonID] }) else { return }
            isBusy = true
            Task {
                let clips = MotionCheck.clips(of: rig, in: scene)
                let found = try? await Task.detached(priority: .userInitiated) { try OutfitCheck.findings(for: wearer, clips: clips, every: every, in: scene) }.value
                isBusy = false
                if let found { look = Look(revision: scene.revision, clips: clips.count, findings: found) }
            }
        }
    }

    private func show(_ finding: OutfitCheck.Finding) {
        guard let clip = editor.snapshot.clips.values.first(where: { $0.name == finding.clip }) else { return }
        editor.stopPlayback()
        editor.showClip(clip.id)
        editor.currentFrame = finding.frame
        editor.reevaluateScene()
    }
}

extension DocumentEditorState {
    /// Puts clothes on a figure in one undo step. Detailed figures take a moment, and the window stays free meanwhile.
    func dress(_ wearer: ObjectID, in pieces: [Garment], triangles: Int? = nil, refit: Bool = false, from scene: DocumentSnapshot, selecting: ObjectID, inBackground: Bool, busy: @escaping @MainActor (Bool) -> Void = { _ in }, then: (@MainActor () -> Void)? = nil) {
        let make: @Sendable () throws -> DocumentCommand = {
            let start = Date(), dressed = try scene.dressCommand(pieces, on: wearer, triangles: triangles, refit: refit).command
            let command = try scene.objects[wearer]?.kind.meshData?.skinBinding.map { try HairMotion.adding(to: dressed, of: $0.skeletonID, in: scene) } ?? dressed, seconds = Date().timeIntervalSince(start)
            Task { @MainActor in OutfitPace.seconds[wearer] = seconds }
            return command
        }
        func finish(_ command: DocumentCommand) {
            guard sharing.run(.batch(commands: [command, .selectObjects(ids: [selecting])], label: command.undoLabel), in: self) else { return }
            then?()
        }
        guard inBackground else {
            do { finish(try make()) } catch { reportTransientError(error.localizedDescription) }
            return
        }
        busy(true)
        Task {
            defer { busy(false) }
            do {
                let command = try await Task.detached(priority: .userInitiated, operation: make).value
                guard committedSnapshot.revision == scene.revision else { return reportTransientError("The scene changed while the clothes were being fitted. Try again.") }
                finish(command)
            } catch { reportTransientError(error.localizedDescription) }
        }
    }
}

/// How long the last fitting of each figure took.
@MainActor
private enum OutfitPace { static var seconds = [ObjectID: Double]() }

private extension Garment.Kind {
    var lengthTitle: String {
        switch self {
        case .boots: "Height"
        case .hat: "Brim"
        case .gloves: "Cuff"
        default: "Length"
        }
    }
    var trimTitle: String {
        switch self {
        case .boots: "Sole"
        case .hat: "Band"
        case .gloves: "Edges"
        case .trousers: "Waistband"
        default: "Collar"
        }
    }
}

/// An outfit or a piece on its way from the panel to a character in the 3D view.
@MainActor
enum OutfitDrag {
    private static let mark = "macpoly-outfit:"

    static func item(_ name: String) -> NSItemProvider { NSItemProvider(object: (mark + name) as NSString) }

    static func pieces(_ board: NSPasteboard) -> [Garment]? {
        guard let text = board.string(forType: .string), text.hasPrefix(mark) else { return nil }
        let name = String(text.dropFirst(mark.count))
        return Outfit(rawValue: name)?.pieces ?? Garment.Kind(rawValue: name).map { [Garment($0)] }
    }

    /// The person under the pointer, also when that is their hair or clothes.
    static func wearer(_ id: ObjectID?, in scene: DocumentSnapshot) -> ObjectID? {
        guard let id, let rig = scene.objects[id]?.kind.meshData?.skinBinding?.skeletonID, let bones = scene.skeletons[rig], (try? HumanBones.found(in: bones)) != nil else { return nil }
        return scene.wearer(following: rig)
    }

    static func drop(_ pieces: [Garment], on wearer: ObjectID, in editor: DocumentEditorState) {
        let scene = editor.committedSnapshot, new = Set(pieces.map(\.kind)), worn = pieces.count > 1 ? [] : scene.wardrobe(on: wearer).filter { !new.contains($0.kind) }
        let faces = scene.objects[wearer]?.kind.meshData.flatMap { scene.meshes[$0.meshID] }?.faceCount ?? 0
        editor.dress(wearer, in: worn + pieces, from: scene, selecting: wearer, inBackground: faces > 4000)
    }
}

/// Clothes for a picture on a tile.
enum OutfitSample {
    static func scene(_ pieces: [Garment], alone: Bool = false) throws -> DocumentSnapshot {
        let start = DocumentSnapshot.makeEmpty(name: "Outfit"), id = ObjectID()
        var scene = start
        func run(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        try run(start.characterCommand(CharacterBody(.hero), name: "Model", objectID: id, turn: alone ? -25 : -20, moves: .init(moves: [])).command)
        try run(scene.dressCommand(pieces, on: id).command)
        // Arms hang down, so that the clothes fill the tile.
        if let binding = scene.objects[id]?.kind.meshData?.skinBinding, let rig = scene.skeletons[binding.skeletonID], let bones = try? HumanBones.found(in: rig) {
            for (side, turn) in [(bones.left, -1.25), (bones.right, 1.25)] {
                guard let arm = rig.joints.first(where: { $0.id == side.upperArm }) else { continue }
                var place = arm.restLocalTransform
                let axis = (rig.restWorldMatrices()[arm.id] ?? matrix_identity_double4x4).inverse * SIMD4(bones.forward, 0)
                let rest = simd_quatd(vector: SIMD4(place.rotation.x, place.rotation.y, place.rotation.z, place.rotation.w))
                place.rotation = Quatd(xyzw: (rest * simd_quatd(angle: turn, axis: simd_normalize(SIMD3(axis.x, axis.y, axis.z)))).vector)
                scene.skeletons[rig.id]?.poseOverrides[arm.id] = place
            }
            scene.skeletons[rig.id]?.ikConstraints = []
        }
        if alone {
            // Without the body, the skin that ends under the cloth looks like lining.
            for piece in scene.garments(on: id) {
                let slots = scene.objects[piece]?.kind.meshData?.materialSlots ?? []
                for slot in slots.indices.dropFirst(2) { try run(.assignMaterial(objectID: piece, slotIndex: slot, materialID: slots[1])) }
            }
            try run(.deleteObjects(objectIDs: [id], keepChildren: true))
        }
        return scene
    }
}
