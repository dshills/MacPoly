import AppKit
import SwiftUI
import simd
import PolyCore

struct MeshLayerControls: View {
    @Bindable var editor: DocumentEditorState
    @Binding var tile: Int
    @State private var showLayers = false
    @State private var color = false
    @State private var name = ""
    @State private var fill = Color.orange

    var body: some View {
        if let mesh = editor.activeMeshHandle {
            Picker("Map", selection: Binding(get: { mesh.activeUVLayerID }, set: { id in
                edit("Change Edit Map") { try $0.activatingUVLayer(id) }
            })) {
                ForEach(mesh.uvLayers) { item in Text(item.name).tag(item.id) }
            }.frame(width: 145).accessibilityIdentifier("macpoly.uv.editMap")
            Button("Layers", systemImage: "square.3.layers.3d") { showLayers.toggle() }
                .popover(isPresented: $showLayers) { layers(mesh) }
                .accessibilityIdentifier("macpoly.uv.layers")
            Stepper("Tile \(String(tile))", value: $tile, in: 1001...2000)
                .monospacedDigit().accessibilityIdentifier("macpoly.uv.tile")
            Menu("Arrange") {
                Button("Select Whole Pieces") {
                    do {
                        let picked = try mesh.linkedUVSelection(faceIDs: editor.selection.selectedFaceIDs,
                                                                cornerIDs: editor.selection.selectedCornerIDs)
                        editor.updateSelection { $0.selectUV(picked, on: mesh, additive: false) }
                    } catch { editor.reportTransientError(error.localizedDescription) }
                }
                Divider()
                Button("Move to Tile \(String(tile))") { move(mesh, rotate: false) }
                Button("Rotate 90°") { move(mesh, rotate: true) }
                ForEach(UVSelectionTransform.allCases, id: \.self) { action in
                    Button(action.rawValue) {
                        arrange(action.rawValue) { source in
                            try source.transformingUVSelection(action, cornerIDs: selectedCorners(source))
                        }
                    }.disabled(action.isAlignment && (!editor.selection.selectedFaceIDs.isEmpty ||
                                                       editor.selection.selectedCornerIDs.count < 2))
                }
            }.fixedSize().accessibilityIdentifier("macpoly.uv.tools")
        }
    }

    private func layers(_ mesh: MeshHandle) -> some View {
        let list = color ? mesh.colorLayers : mesh.uvLayers
        return VStack(alignment: .leading, spacing: 10) {
            Picker("Layers", selection: $color) {
                Text("UV Maps").tag(false)
                Text("Color Layers").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            ForEach(Array(list.enumerated()), id: \.element.id) { index, item in
                HStack {
                    Button {
                        edit("Activate Layer") { source in
                            if color { return try source.activatingColorLayer(item.id) }
                            return try source.activatingUVLayer(item.id)
                        }
                    } label: {
                        Label(item.name, systemImage: item.active ? "checkmark.circle.fill" : "circle")
                    }.buttonStyle(.plain).lineLimit(1).help("Edit this layer")
                    Spacer()
                    Button {
                        edit("Use Layer for Rendering") { source in
                            if color { return try source.settingRenderColorLayer(item.id) }
                            return try source.settingRenderUVLayer(item.id)
                        }
                    } label: { Image(systemName: item.render ? "camera.fill" : "camera") }
                    .help("Use this layer when rendering")
                    Button { moveLayer(item.id, to: index-1) } label: { Image(systemName: "chevron.up") }
                        .disabled(index == 0).help("Move up")
                    Button { moveLayer(item.id, to: index+1) } label: { Image(systemName: "chevron.down") }
                        .disabled(index+1 == list.count).help("Move down")
                    Button {
                        if color { editor.colorPaint.removeLayer(item.id, editor: editor) } else { edit("Remove Layer") { try $0.removingLayer(item.id) } }
                    } label: { Image(systemName: "minus.circle") }
                    .disabled(!color && list.count == 1).help("Remove this layer")
                }
            }
            HStack {
                TextField("Layer name", text: $name)
                Button("Rename") {
                    if let id = list.first(where: \.active)?.id {
                        edit("Rename Layer") { try $0.renamingLayer(id, color: color, name: name) }
                    }
                }.disabled(name.isEmpty || list.isEmpty)
                Button(color ? "New" : "Duplicate") {
                    edit("Add Layer") { source in
                        if color {
                            let added = try source.addingColorLayer(name: name)
                            return try added.activatingColorLayer(added.colorLayers.last!.id)
                        }
                        let added = try source.addingUVLayer(name: name)
                        return try added.activatingUVLayer(added.uvLayers.last!.id)
                    }
                }.disabled(name.isEmpty || list.count >= 8 || color && !mesh.canAddColorLayer)
            }
            if color, let layer = mesh.activeColorLayerID {
                HStack {
                    ColorPicker("Fill", selection: $fill)
                    Spacer()
                    Button("Fill Selection") { fillColor(layer: layer, selectionOnly: true) }
                    Button("Fill All") { fillColor(layer: layer, selectionOnly: false) }
                }
            } else if !color {
                Text("The checkmark marks the edit map. The camera marks the default render map.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.frame(width: 350).padding().controlSize(.small)
    }

    private func moveLayer(_ id: UInt32, to index: Int) {
        edit("Move Layer") { try $0.movingLayer(id, color: color, to: index) }
    }

    /// An edit that moves the map, and any paint on it.
    private func arrange(_ label: String, transform: @escaping (MeshHandle) throws -> MeshHandle) {
        guard let id = editor.activeMeshHandle?.meshID,
              editor.mayMovePaint(on: [id], change: { arrange(label, transform: transform) }) else { return }
        edit(label, transform: transform)
    }

    private func edit(_ label: String, transform: (MeshHandle) throws -> MeshHandle) {
        guard let mesh = editor.activeMeshHandle, editor.snapshot.meshes[mesh.meshID] == mesh else { return }
        do {
            let changed = try transform(mesh)
            if changed != mesh, editor.commit(.replaceMesh(meshID: mesh.meshID, newMesh: changed, label: label)) {
                name = ""
                editor.refreshUVAnalysis()
            }
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    private func selectedCorners(_ mesh: MeshHandle) -> Set<UInt64> {
        if !editor.selection.selectedCornerIDs.isEmpty { return editor.selection.selectedCornerIDs }
        let corners = mesh.corners
        var ids = Set<UInt64>()
        for face in mesh.faces where editor.selection.selectedFaceIDs.contains(face.id) {
            for i in 0..<Int(face.cornerCount) { ids.insert(corners[Int(face.cornerStart)+i].id) }
        }
        return ids
    }

    private func fillColor(layer: UInt32, selectionOnly: Bool) {
        guard let linear = CGColorSpace(name: CGColorSpace.linearSRGB),
              let space = NSColorSpace(cgColorSpace: linear),
              let color = NSColor(fill).usingColorSpace(space) else { return }
        let rgba = SIMD4(Float(color.redComponent), Float(color.greenComponent), Float(color.blueComponent), Float(color.alphaComponent))
        guard let object = editor.selection.activeObjectID, let shown = editor.activeMeshHandle else { return }
        do {
            let ids = selectedCorners(shown)
            guard !selectionOnly || !ids.isEmpty else { throw PolyCoreError.invalidOperation("Select faces or corners to fill.") }
            // The plain color of the material goes under the paint, so the fill is the color that was picked.
            let shapes = try ColorPainting.shapes([object], in: editor.committedSnapshot)
            guard let shape = shapes.first, var colors = shape.mesh.cornerColors(layerID: layer) else { return }
            let corners = shape.mesh.corners
            for index in colors.indices where !selectionOnly || ids.contains(corners[index].id) { colors[index] = rgba }
            let filled = try shape.mesh.replacingColorLayer(layer, colors: colors)
            _ = editor.commit(.batch(commands: try ColorPainting.whitening(shapes, in: editor.committedSnapshot)
                + [.replaceMesh(meshID: shape.meshID, newMesh: filled, label: "Fill Corner Colors")], label: "Fill Corner Colors"))
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    private func move(_ mesh: MeshHandle, rotate: Bool) {
        let selection = selectedCorners(mesh)
        let points = mesh.corners.filter { selection.contains($0.id) }.map { SIMD2($0.uv.x, $0.uv.y) }
        guard let first = points.first else { editor.reportTransientError("Select UV corners or faces."); return }
        let center = (points.reduce(first, simd_min) + points.reduce(first, simd_max)) * 0.5
        let tileOrigin = SIMD2<Float>(Float((tile-1001)%10), Float((tile-1001)/10))
        let delta = tileOrigin - SIMD2(center.x.rounded(.down), center.y.rounded(.down))
        arrange(rotate ? "Rotate UVs" : "Move UVs to Tile") {
            try $0.uvTransformCorners(cornerIDs: selection.sorted(), translate: rotate ? .zero : delta,
                                      rotationRadians: rotate ? .pi/2 : 0, scale: .one, pivot: center).get().mesh
        }
    }
}
