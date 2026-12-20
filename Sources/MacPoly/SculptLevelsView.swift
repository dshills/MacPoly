import SwiftUI
import PolyCore

struct SculptLevelsView: View {
    @Bindable var editor: DocumentEditorState
    @State private var levelCount = 4
    @State private var brushName = "Detail"
    @State private var setName = "Protected"
    @State private var searchRadius = 0.05

    var body: some View {
        GroupBox("Sculpt surface") {
            VStack(alignment: .leading, spacing: 7) {
                if let id = editor.activeMeshObjectData?.meshID, let cage = editor.snapshot.meshes[id] {
                    if let sculpt = editor.snapshot.sculpts[id] {
                        Picker("Level", selection: Binding(get: { sculpt.activeLevel }, set: { value in
                            editor.changeSculpt { _, mesh in try sculpt.switching(to: value, cage: mesh) }
                        })) {
                            Text("Cage").tag(0)
                            ForEach(1...sculpt.levels, id: \.self) { Text("\($0)").tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("macpoly.sculpt.level")
                        Text("\(sculpt.activeMesh.faceCount) quads · \(sculpt.current?.patches.count ?? 0) detail points")
                            .foregroundStyle(.secondary)
                        Button(sculpt.levels >= 6 ? "Maximum level reached" : "Subdivide to level \(sculpt.levels + 1)") {
                            do {
                                _ = editor.commit(try editor.snapshot.subdivideSculpt(meshID: id))
                            } catch { editor.reportTransientError(error.localizedDescription) }
                        }
                        .disabled(sculpt.levels >= 6 || editor.hasActivePreview)
                        .help("Add one level above the highest detailed surface. Keep existing levels and masks.")
                        .accessibilityIdentifier("macpoly.sculpt.subdivide")
                        if sculpt.activeLevel == 0 {
                            Text("Use Edit mode to move cage points. Keep their connectivity to retain higher levels.")
                        } else {
                            controls(sculpt, cage)
                        }
                    } else if editor.dynamicSculptID != id {
                        Stepper("Levels   \(levelCount)", value: $levelCount, in: 1...6)
                        Button("Build multiresolution") {
                            editor.changeSculpt { _, mesh in try MultiresSculpt(cage: mesh, levels: levelCount) }
                        }
                        .disabled(cage.faces.contains { $0.cornerCount != 4 })
                        .accessibilityIdentifier("macpoly.sculpt.multires")
                    }
                    Divider()
                    if editor.dynamicSculptID == id {
                        Text("Dynamic topology · object-space edge length")
                        Slider(value: $editor.dynamicEdgeLength, in: 0.005...0.25)
                        Text(editor.snapshot.displayUnit.format(editor.dynamicEdgeLength))
                        Button("Return to fixed resolution") { editor.dynamicSculptID = nil }
                    } else {
                        Text("Dynamic topology changes connectivity. Work on a separate copy and keep this source.")
                        Button("Create dynamic copy") { editor.createDynamicSculptCopy() }
                            .accessibilityIdentifier("macpoly.sculpt.dynamicCopy")
                    }
                } else {
                    Text("Select a mesh to begin.")
                }
            }
            .font(.caption)
            .controlSize(.small)
        }
    }

    @ViewBuilder
    private func controls(_ sculpt: MultiresSculpt, _ cage: MeshHandle) -> some View {
        HStack {
            TextField("Brush name", text: $brushName)
            Button("Save brush") {
                editor.changeSculpt { _, mesh in
                    try sculpt.savingBrush(editor.currentSculptBrush, name: brushName, cage: mesh)
                }
            }
        }
        if !sculpt.record.brushes.isEmpty {
            Menu("Brush assets") {
                ForEach(sculpt.record.brushes.keys.sorted(), id: \.self) { name in
                    Button(name) {
                        if let brush = sculpt.record.brushes[name] {
                            editor.currentSculptBrush = brush
                        }
                    }
                }
            }
        }
        DisclosureGroup("Face sets") {
            TextField("Set name", text: $setName)
            Button("Group masked faces") {
                let mesh = sculpt.activeMesh
                let masked = Set(mesh.vertices.filter { $0.mask >= 0.5 }.map(\.id))
                let indices = mesh.faces.indices.filter { i in
                    let start = Int(mesh.faces[i].cornerStart)
                    return (start..<(start + 4)).contains { masked.contains(mesh.corners[$0].vertexID) }
                }.map(UInt32.init)
                guard !indices.isEmpty else { editor.reportTransientError("Mask some vertices first."); return }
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
        DisclosureGroup("Rebuild and transfer") {
            Button("Rebuild active level") {
                editor.changeSculpt { _, _ in try sculpt.switching(to: sculpt.activeLevel, cage: cage) }
            }
            TextField("Search radius", value: $searchRadius, format: .number)
            Menu("Reproject onto cage") {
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
                          invert: sculptSettings.invert, frontFaceOnly: sculptSettings.frontFaceOnly)
        }
        set {
            sculptSettings.brush = newValue.kind
            sculptSettings.radiusMeters = newValue.radius
            sculptSettings.strength = newValue.strength
            sculptSettings.symmetryX = newValue.symmetryX
            sculptSettings.invert = newValue.invert
            sculptSettings.frontFaceOnly = newValue.frontFaceOnly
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
        let copy = (snapshot.sculpts[data.meshID]?.activeMesh ?? cage).clone(withNewID: MeshID())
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
