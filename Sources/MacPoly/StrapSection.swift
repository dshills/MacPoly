import PolyCore
import SwiftUI
import simd

/// The one place for leather gear: ready sets of straps, and the settings of the strap that is chosen.
struct StrapSection: View {
    let editor: DocumentEditorState
    let object: SceneObject
    @State private var chosen: ObjectID?
    /// What the sliders show while they move. The strap follows when they are let go, because laying it on a detailed figure takes a moment.
    @State private var draft: Strap?
    @State private var isBusy = false

    /// Who wears the straps. Nil on anything that is no person.
    var wearer: ObjectID? {
        let scene = editor.snapshot
        if object.strap != nil { return scene.wearer(ofStrap: object.id) }
        return OutfitSection(editor: editor, object: object).wearer == object.id ? object.id : nil
    }

    var body: some View {
        if let wearer {
            let worn = editor.snapshot.straps(on: wearer)
            StudioSection("Leather", systemImage: "handbag", count: worn.count, open: object.strap != nil, identifier: object.strap == nil ? "macpoly.inspector.straps" : "macpoly.inspector.straps.piece") {
                VStack(alignment: .leading, spacing: 10) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(StrapSet.allCases) { set in
                            let own = editor.snapshot.straps(of: set, on: wearer)
                            StudioTile(title: set.title, key: "straps.\(set.rawValue)", symbol: "handbag", height: 64, chosen: !own.isEmpty, help: own.isEmpty ? "Put on: \(set.title.lowercased())" : "Change the \(set.title.lowercased())") {
                                .filling({ try StrapSample.scene(set) }, aspect: 1)
                            } action: { if let first = own.first { choose(first) } else { put(on: set, wearer) } }
                            .accessibilityIdentifier("macpoly.straps.\(set.rawValue)")
                        }
                    }
                    if let id = current(worn), let strap = draft ?? editor.snapshot.objects[id]?.strap {
                        settings(id, strap, worn, wearer)
                    } else {
                        StudioHint("Choose a set. It fits this body and its clothes, and moves with them. Put clothes on first.")
                    }
                }
                .disabled(object.locked || isBusy)
                .overlay { if isBusy { ProgressView().controlSize(.small) } }
            }
        }
    }

    private func current(_ worn: [ObjectID]) -> ObjectID? {
        if object.strap != nil { return object.id }
        return chosen.flatMap { worn.contains($0) ? $0 : nil } ?? worn.first
    }

    private func name(_ id: ObjectID, _ wearer: ObjectID) -> String {
        let name = editor.snapshot.objects[id]?.name ?? "", owner = (editor.snapshot.objects[wearer]?.name ?? "") + " "
        return name.hasPrefix(owner) && name.count > owner.count ? String(name.dropFirst(owner.count)) : name
    }

    @ViewBuilder private func settings(_ id: ObjectID, _ strap: Strap, _ worn: [ObjectID], _ wearer: ObjectID) -> some View {
        HStack {
            Picker("Strap", selection: Binding(get: { id }, set: { choose($0) })) { ForEach(worn, id: \.self) { Text(name($0, wearer)).tag($0) } }
                .labelsHidden().fixedSize().help("Which strap the settings below belong to").accessibilityIdentifier("macpoly.straps.chosen")
            Spacer()
            Menu("Take Off") {
                Button("This Strap") { takeOff([id], wearer) }
                ForEach(StrapSet.allCases) { set in
                    let own = editor.snapshot.straps(of: set, on: wearer)
                    if own.count > 1, own.contains(id) { Button("The Whole Set “\(set.title)”") { takeOff(own, wearer) } }
                }
                Divider()
                Button("All Leather", role: .destructive) { takeOff(worn, wearer) }
            }
            .controlSize(.small).fixedSize().accessibilityIdentifier("macpoly.straps.remove")
        }
        if strap.route.part != nil, strap.form != .sole {
            slider("Height", strap.route.height, -0.4...1, "%", id) { $0.route.height = $1 }
            if strap.route.span == 0, strap.form == .strap { slider("Tilt", strap.route.tilt, -45...45, "°", id) { $0.route.tilt = $1 } }
            if strap.route.span == 0 { slider("Turn", strap.route.turn, -180...180, "°", id) { $0.route.turn = $1 } }
        }
        let size = max(0.1, (editor.snapshot.objects[id]?.strap?.width ?? strap.width))
        slider(strap.form == .corset || strap.form == .sole ? "Tall" : "Width", strap.width, strap.form == .corset ? 0.08...max(0.40, size) : 0.008...max(0.12, size), "cm", id) { $0.width = $1 }
        slider("Thickness", strap.thickness, 0.001...0.015, "cm", id) { $0.thickness = $1 }
        if strap.form == .corset { slider("Point in Front", strap.dip, 0...0.12, "cm", id) { $0.dip = $1 } }
        HStack(spacing: 12) {
            color("Leather", strap.leather, "leather") { value in edit(id) { $0.leather = value } }
            if strap.form == .strap || strap.form == .lacing { color("Metal", strap.metal, "metal") { value in edit(id) { $0.metal = value } } }
            if strap.form == .lacing || strap.isStitched { color("Thread", strap.thread, "thread") { value in edit(id) { $0.thread = value } } }
            Spacer(minLength: 0)
        }
        HStack {
            if strap.form == .strap || strap.form == .corset {
                Toggle("Stitches", isOn: Binding(get: { strap.isStitched }, set: { value in edit(id) { $0.isStitched = value } })).toggleStyle(.checkbox).accessibilityIdentifier("macpoly.straps.stitches")
            }
            if strap.form == .lacing {
                Toggle("Bow", isOn: Binding(get: { strap.hasBow }, set: { value in edit(id) { $0.hasBow = value } })).toggleStyle(.checkbox).accessibilityIdentifier("macpoly.straps.bow")
            }
            Spacer()
            Text("\(triangles(worn).formatted()) triangles").monospacedDigit().foregroundStyle(.secondary).font(.system(size: 11)).help("All leather of this character together")
        }
        .controlSize(.small)
    }

    private func slider(_ title: String, _ value: Double, _ range: ClosedRange<Double>, _ unit: String, _ id: ObjectID, _ set: @escaping (inout Strap, Double) -> Void) -> some View {
        StudioSlider(title: title, value: min(range.upperBound, max(range.lowerBound, value)), range: range, dragging: { isMoving in
            if isMoving { draft = editor.snapshot.objects[id]?.strap } else if let strap = draft { apply(strap, id) }
        }, format: { unit == "%" ? "\(Int(($0 * 100).rounded()))%" : unit == "°" ? "\(Int($0.rounded()))°" : String(format: "%.1f cm", $0 * 100) }) { value in
            if draft != nil { set(&draft!, value) } else { edit(id) { set(&$0, value) } }
        }
    }

    private func color(_ title: String, _ value: SIMD3<Double>, _ key: String, _ set: @escaping (SIMD3<Double>) -> Void) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
            ColorPicker(title, selection: Binding(get: { Color(.sRGBLinear, red: value.x, green: value.y, blue: value.z) }, set: { picked in
                let now = picked.resolve(in: EnvironmentValues())
                set([min(1, max(0, Double(now.linearRed))), min(1, max(0, Double(now.linearGreen))), min(1, max(0, Double(now.linearBlue)))])
            }), supportsOpacity: false).labelsHidden().accessibilityIdentifier("macpoly.straps.color.\(key)")
        }
    }

    private func triangles(_ worn: [ObjectID]) -> Int {
        worn.reduce(0) { sum, id in sum + (editor.snapshot.objects[id]?.kind.meshData.flatMap { editor.snapshot.meshes[$0.meshID] }?.triangleCount ?? 0) }
    }

    private func choose(_ id: ObjectID) {
        draft = nil
        chosen = id
        // With a strap selected, its own panel is open, so the selection moves on to the other one.
        if object.strap != nil, id != object.id { _ = editor.commit(.selectObjects(ids: [id])) }
    }

    func edit(_ id: ObjectID, _ change: (inout Strap) -> Void) {
        guard var strap = editor.committedSnapshot.objects[id]?.strap else { return }
        let old = strap
        change(&strap)
        if strap != old { apply(strap, id) }
    }

    private func apply(_ strap: Strap, _ id: ObjectID) {
        let scene = editor.committedSnapshot
        guard scene.objects[id]?.strap != strap else { draft = nil; return }
        run(from: scene, selecting: object.id) { try scene.strapEditCommand(strap, of: id) }
    }

    func put(on set: StrapSet, _ wearer: ObjectID) {
        let scene = editor.committedSnapshot
        run(from: scene, selecting: wearer) { try scene.strapSetCommand(set, on: wearer).command }
    }

    func takeOff(_ ids: [ObjectID], _ wearer: ObjectID) {
        let scene = editor.committedSnapshot
        run(from: scene, selecting: wearer) { scene.strapRemovalCommand(ids) }
    }

    /// One undo step, worked out beside the window so that it stays free.
    private func run(from scene: DocumentSnapshot, selecting: ObjectID, _ make: @escaping @Sendable () throws -> DocumentCommand) {
        isBusy = true
        Task {
            defer { isBusy = false; draft = nil }
            do {
                let command = try await Task.detached(priority: .userInitiated, operation: make).value
                guard editor.committedSnapshot.revision == scene.revision else { return editor.reportTransientError("The scene changed while the leather was being fitted. Try again.") }
                _ = editor.sharing.run(.batch(commands: [command, .selectObjects(ids: [selecting])], label: command.undoLabel), in: editor)
            } catch { editor.reportTransientError(error.localizedDescription) }
        }
    }
}

/// A set for a picture on a tile, without the body.
enum StrapSample {
    static func scene(_ set: StrapSet) throws -> DocumentSnapshot {
        let start = DocumentSnapshot.makeEmpty(name: "Leather"), id = ObjectID()
        var scene = start
        func run(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        try run(start.characterCommand(CharacterBody(.hero), name: "Model", objectID: id, turn: set == .belt ? 25 : -20, moves: .init(moves: [])).command)
        if set == .boots { try run(scene.dressCommand([Garment(.boots, color: [0.060, 0.030, 0.021], trim: [0.034, 0.018, 0.013])], on: id).command) }
        let made = try scene.strapSetCommand(set, on: id)
        try run(made.command)
        // One of a pair fills the tile better than both far apart.
        if set == .cuffs || set == .bracers {
            let right = made.objects.filter { scene.objects[$0]?.name.contains(" Right ") == true }
            try run(.deleteObjects(objectIDs: right, keepChildren: true))
        }
        try run(.deleteObjects(objectIDs: [id], keepChildren: true))
        return scene
    }
}
