import SwiftUI
import PolyCore

struct SculptLevelsView: View {
    @Bindable var editor: DocumentEditorState
    @State private var levelCount = 4
    @State private var brushName = "Detail"
    @State private var setName = "Protected"
    @State private var searchRadius = 0.05

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let id = editor.activeMeshObjectData?.meshID, let cage = editor.snapshot.meshes[id] {
                if let sculpt = editor.snapshot.sculpts[id] {
                    // A segmented picker can give every level the width of "Base", which is too wide for the panel.
                    StudioSegments(items: (0...sculpt.levels).map {
                        .init(value: $0, title: $0 == 0 ? "Base" : "\($0)", systemImage: nil, help: $0 == 0 ? "The simple base shape" : "Detail level \($0)",
                              label: $0 == 0 ? "Base level" : "Detail level \($0)", identifier: "macpoly.sculpt.level.\($0)")
                    }, selection: sculpt.activeLevel, height: 22, fill: true) { value in
                        guard value != sculpt.activeLevel else { return }
                        editor.changeSculpt { _, mesh in try sculpt.switching(to: value, cage: mesh) }
                    }
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Detail level")
                    .accessibilityIdentifier("macpoly.sculpt.level")
                    StudioHint(sculpt.activeLevel == 0
                        ? "You see the simple base shape. Use Edit mode to move its points without losing the detail."
                        : "Low levels change the big shape, high levels hold fine detail. This level has \(sculpt.activeMesh.faceCount.formatted()) faces.")
                    Button(sculpt.levels >= 6 ? "Finest Level Reached" : "Add a Finer Level") {
                        do {
                            _ = editor.commit(try editor.snapshot.subdivideSculpt(meshID: id))
                        } catch { editor.reportTransientError(error.localizedDescription) }
                    }
                    .disabled(sculpt.levels >= 6 || editor.hasActivePreview)
                    .help("Adds level \(sculpt.levels + 1) above the others. Existing levels and protected areas stay.")
                    .accessibilityIdentifier("macpoly.sculpt.subdivide")
                    if sculpt.activeLevel > 0 { controls(sculpt, cage) }
                    detailCopy
                } else if editor.dynamicSculptID == id {
                    StudioHint("Brushes add detail where you work. Smaller pieces hold finer detail.")
                    StudioSlider(title: "Piece size", value: editor.dynamicEdgeLength, range: 0.005...0.25,
                                 format: { editor.snapshot.displayUnit.format($0) }) { editor.dynamicEdgeLength = $0 }
                    Button("Stop Adding Detail") { editor.dynamicSculptID = nil }
                } else {
                    let ready = cage.faces.allSatisfy { $0.cornerCount == 4 }
                    StudioHint(ready ? "Give the shape more pieces so that brushes can show fine detail. The base shape is kept."
                                     : "Detail levels need a shape made only of four-sided faces. Use a detail copy for this one.")
                    if ready {
                        Stepper("\(levelCount) \(levelCount == 1 ? "level" : "levels") of detail", value: $levelCount, in: 1...6)
                        Button("Add Detail Levels") {
                            editor.changeSculpt { _, mesh in try MultiresSculpt(cage: mesh, levels: levelCount) }
                        }
                        .accessibilityIdentifier("macpoly.sculpt.multires")
                    }
                    detailCopy
                }
            } else {
                StudioHint("Select a shape to begin.")
            }
        }
    }

    private var detailCopy: some View {
        Button("Make a Detail Copy") { editor.createDynamicSculptCopy() }
            .help("Makes a copy where brushes add detail as you draw. The original stays as it is.")
            .accessibilityIdentifier("macpoly.sculpt.dynamicCopy")
    }

    @ViewBuilder
    private func controls(_ sculpt: MultiresSculpt, _ cage: MeshHandle) -> some View {
        HStack {
            TextField("Brush name", text: $brushName)
            Button("Save Brush") {
                editor.changeSculpt { _, mesh in
                    // A picture of the artist's own is not part of the file.
                    var brush = editor.currentSculptBrush
                    if editor.sculptSettings.stampPicture != nil { brush.options?.stamp = nil; brush.options?.spacing = nil }
                    return try sculpt.savingBrush(brush, name: brushName, cage: mesh)
                }
            }
        }
        if !sculpt.record.brushes.isEmpty {
            Menu("Saved Brushes") {
                ForEach(sculpt.record.brushes.keys.sorted(), id: \.self) { name in
                    Button(name) {
                        if let brush = sculpt.record.brushes[name] {
                            editor.currentSculptBrush = brush
                        }
                    }
                }
            }
        }
        DisclosureGroup("Hide Parts of the Surface") {
            TextField("Part name", text: $setName)
            Button("Make a Part from the Protected Area") {
                let mesh = sculpt.activeMesh
                let masked = Set(mesh.vertices.filter { $0.mask >= 0.5 }.map(\.id))
                let indices = mesh.faces.indices.filter { i in
                    let start = Int(mesh.faces[i].cornerStart)
                    return (start..<(start + 4)).contains { masked.contains(mesh.corners[$0].vertexID) }
                }.map(UInt32.init)
                guard !indices.isEmpty else { editor.reportTransientError("Paint an area with the Mask brush first."); return }
                editor.changeSculpt { _, _ in try sculpt.settingFaceSet(setName, indices: indices, hidden: false, cage: cage) }
            }
            ForEach(sculpt.current?.faceSets ?? [], id: \.name) { region in
                HStack {
                    Button(region.hidden ? "Show \(region.name)" : "Hide \(region.name)") {
                        editor.changeSculpt { _, _ in
                            try sculpt.settingFaceSet(region.name, indices: region.faces, hidden: !region.hidden, cage: cage)
                        }
                    }
                    Button("Remove") {
                        editor.changeSculpt { _, _ in try sculpt.settingFaceSet(region.name, indices: [], hidden: false, cage: cage) }
                    }
                }
            }
        }
        DisclosureGroup("Copy Detail from Another Object") {
            Button("Refresh This Level") {
                editor.changeSculpt { _, _ in try sculpt.switching(to: sculpt.activeLevel, cage: cage) }
            }
            TextField("Search distance in meters", value: $searchRadius, format: .number)
            Menu("Copy Detail From") {
                ForEach(editor.snapshot.objectOrder, id: \.self) { id in
                    if let obj = editor.snapshot.objects[id], let other = obj.kind.meshData?.meshID,
                       other != cage.meshID, let target = editor.snapshot.meshes[other] {
                        Button(obj.name) {
                            do {
                                let action = try editor.snapshot.reprojectSculpt(meshID: cage.meshID,
                                                                                 onto: target, tolerance: searchRadius)
                                _ = editor.commit(action)
                            } catch { editor.reportTransientError(error.localizedDescription) }
                        }
                    }
                }
            }
        }
    }
}

extension DocumentEditorState {
    var currentSculptBrush: MultiresBrush {
        get {
            MultiresBrush(kind: sculptSettings.brush, radius: sculptSettings.radiusMeters,
                          strength: sculptSettings.strength, symmetryX: sculptSettings.symmetryX,
                          invert: sculptSettings.invert, frontFaceOnly: sculptSettings.frontFaceOnly,
                          options: sculptSettings.activeOptions)
        }
        set {
            sculptSettings.brush = newValue.kind
            sculptSettings.radiusMeters = newValue.radius
            sculptSettings.strength = newValue.strength
            sculptSettings.symmetryX = newValue.symmetryX
            sculptSettings.invert = newValue.invert
            sculptSettings.frontFaceOnly = newValue.frontFaceOnly
            sculptSettings.options = newValue.options ?? .init()
            sculptSettings.stampPicture = nil
        }
    }

    func changeSculpt(_ action: (MultiresSculpt?, MeshHandle) throws -> MultiresSculpt) {
        guard let id = activeMeshObjectData?.meshID, let mesh = snapshot.meshes[id] else { return }
        do {
            let sculpt = try action(snapshot.sculpts[id], mesh)
            _ = commit(.setMultires(meshID: id, sculpt: sculpt))
        } catch { reportTransientError(error.localizedDescription) }
    }

    func createDynamicSculptCopy() {
        guard let source = activeObject, let data = source.kind.meshData, let cage = snapshot.meshes[data.meshID] else { return }
        guard data.skinBinding == nil, data.shapeKeys.isEmpty, data.geometryGraph == nil, data.modifiers.isEmpty else {
            reportTransientError("Apply the source stack and remove rig or shape bindings on a separate copy first.")
            return
        }
        let copy = (snapshot.sculpts[data.meshID]?.surface ?? cage).clone(withNewID: MeshID())
        var transform = source.transform
        transform.translation.x += max(0.1, copy.bounds.extents.x * abs(transform.scale.x) * 1.1)
        let object = SceneObject(name: source.name + " Dynamic", collectionID: source.collectionID,
            parentID: source.parentID, transform: transform, kind: .mesh(.init(meshID: copy.meshID, materialSlots: data.materialSlots)))
        if commit(.addObject(object: object, mesh: copy)) {
            dynamicSculptID = copy.meshID
            setInteractionMode(.sculpt)
        }
    }

    func commitSculptSurface(_ mesh: MeshHandle, id: MeshID, label: String) {
        if let sculpt = snapshot.sculpts[id], sculpt.activeLevel > 0 {
            changeSculpt { _, cage in try sculpt.reshaped(to: mesh, cage: cage) }
        } else {
            _ = commit(.replaceMesh(meshID: id, newMesh: mesh, label: label))
        }
    }
}
