import SwiftUI
import PolyCore

/// One scene and one layer are active. Changes follow the document undo stack.
struct SceneLayoutControls: View {
    @Bindable var editorState: DocumentEditorState
    @State private var editing = false

    var body: some View {
        let snapshot = editorState.snapshot
        let layout = snapshot.editableSceneLayout()
        let collections = snapshot.collections.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if let scene = layout.activeScene, let layer = scene.activeLayer {
            HStack(spacing: 6) {
                Menu {
                    ForEach(layout.scenes) { item in
                        Button {
                            var next = layout
                            next.activeSceneID = item.id
                            _ = editorState.commit(.setSceneLayout(next))
                        } label: {
                            Label(item.name, systemImage: item.id == scene.id ? "checkmark" : "square.stack.3d.up")
                        }
                    }
                    Divider()
                    Menu("New Scene from Collection") {
                        ForEach(collections) { item in
                            Button(item.name) {
                                var next = layout
                                let created = SceneDefinition(name: "\(item.name) \(next.scenes.count + 1)",
                                                              placements: [item.id: .identity])
                                next.scenes.append(created)
                                next.activeSceneID = created.id
                                _ = editorState.commit(.setSceneLayout(next))
                            }
                        }
                    }
                    Button("Remove Scene") {
                        var next = layout
                        next.scenes.removeAll { $0.id == scene.id }
                        guard let first = next.scenes.first else { return }
                        next.activeSceneID = first.id
                        _ = editorState.commit(.setSceneLayout(next))
                    }
                    .disabled(layout.scenes.count == 1)
                } label: {
                    Text(scene.name)
                }
                .help("Select a scene or share a collection with another scene")
                .accessibilityIdentifier("macpoly.sceneTree.scenes")
                Menu {
                    ForEach(scene.layers) { item in
                        Button {
                            var next = layout
                            next.updateScene { $0.activeLayerID = item.id }
                            _ = editorState.commit(.setSceneLayout(next))
                        } label: {
                            Label(item.name, systemImage: item.id == layer.id ? "checkmark" : "square.3.layers.3d")
                        }
                    }
                    Divider()
                    Button("New View Layer") {
                        let created = SceneViewLayer(name: "Layer \(scene.layers.count + 1)")
                        var next = layout
                        next.updateScene {
                            $0.layers.append(created)
                            $0.activeLayerID = created.id
                        }
                        _ = editorState.commit(.setSceneLayout(next))
                    }
                    Button("Remove View Layer") {
                        var next = layout
                        next.updateScene { current in
                            current.layers.removeAll { $0.id == layer.id }
                            if let first = current.layers.first { current.activeLayerID = first.id }
                        }
                        _ = editorState.commit(.setSceneLayout(next))
                    }
                    .disabled(scene.layers.count == 1)
                    if layer.isolatedCollectionID != nil {
                        Button("Exit Local View") {
                            var next = layout
                            next.updateScene { $0.updateLayer { $0.isolatedCollectionID = nil } }
                            _ = editorState.commit(.setSceneLayout(next))
                        }
                    }
                } label: {
                    if layer.isolatedCollectionID == nil {
                        Text(layer.name)
                    } else {
                        Label(layer.name, systemImage: "scope")
                    }
                }
                .help("Choose a view layer")
                .accessibilityIdentifier("macpoly.sceneTree.layers")
                Button { editing = true } label: { Image(systemName: "slider.horizontal.3") }
                    .buttonStyle(.borderless)
                    .help("Scene membership, placement and layer visibility")
                    .accessibilityLabel("Scene and layer settings")
                    .popover(isPresented: $editing) {
                        SceneLayerEditor(editorState: editorState, layout: layout, scene: scene, layer: layer,
                                         collections: collections)
                    }
            }
            .controlSize(.small)
            .lineLimit(1)
            .onChange(of: snapshot.revision) { editing = false }
        }
    }
}

private struct SceneLayerEditor: View {
    @Bindable var editorState: DocumentEditorState
    let layout: SceneLayout
    let scene: SceneDefinition
    let layer: SceneViewLayer
    let collections: [CollectionNode]
    @Environment(\.dismiss) private var dismiss
    @State private var sceneName: String
    @State private var layerName: String
    @State private var collectionID: CollectionID
    @State private var membership: Bool
    @State private var position: SIMD3<Double>
    @State private var degrees: SIMD3<Double>
    @State private var scale: SIMD3<Double>
    @State private var visibility: LayerCollectionState
    @State private var isolated: Bool

    init(editorState: DocumentEditorState, layout: SceneLayout, scene: SceneDefinition,
         layer: SceneViewLayer, collections: [CollectionNode]) {
        self.editorState = editorState
        self.layout = layout
        self.scene = scene
        self.layer = layer
        self.collections = collections
        let root = scene.placements.keys.sorted().first ?? editorState.snapshot.rootCollectionID
        let pose = scene.placements[root] ?? .identity
        _sceneName = State(initialValue: scene.name)
        _layerName = State(initialValue: layer.name)
        _collectionID = State(initialValue: root)
        _membership = State(initialValue: true)
        _position = State(initialValue: pose.translation)
        _degrees = State(initialValue: pose.rotation.toEulerXYZDegrees())
        _scale = State(initialValue: pose.scale)
        _visibility = State(initialValue: layer.collections[root] ?? .init())
        _isolated = State(initialValue: layer.isolatedCollectionID == root)
    }

    private var inherited: Bool {
        editorState.snapshot.placementRoot(for: collectionID) != nil && scene.placements[collectionID] == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Scene and view layer").font(.headline)
            LabeledContent("Scene") { TextField("Name", text: $sceneName) }
            LabeledContent("View layer") { TextField("Name", text: $layerName) }
            Divider()
            Picker("Collection", selection: $collectionID) {
                ForEach(collections) { Text($0.name).tag($0.id) }
            }
            .onChange(of: collectionID) { _, id in
                let pose = scene.placements[id] ?? .identity
                membership = scene.placements[id] != nil
                position = pose.translation
                degrees = pose.rotation.toEulerXYZDegrees()
                scale = pose.scale
                visibility = layer.collections[id] ?? .init()
                isolated = layer.isolatedCollectionID == id
            }
            if inherited {
                Text("Placed with its parent collection").foregroundStyle(.secondary)
            } else {
                Toggle("Share this collection in the scene", isOn: $membership)
                    .disabled(scene.placements[collectionID] != nil && scene.placements.count == 1)
                if membership {
                    vector("Offset (m)", $position)
                    vector("Rotation (°)", $degrees)
                    vector("Scale", $scale)
                }
            }
            if inherited || membership {
                Divider()
                Text("This view layer").font(.subheadline.bold())
                Toggle("Visible in viewport", isOn: $visibility.viewportVisible)
                Toggle("Included in renders", isOn: $visibility.renderVisible)
                Toggle("Lock selection", isOn: $visibility.locked)
                Toggle("Isolate in viewport", isOn: $isolated)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Apply") { apply() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .textFieldStyle(.roundedBorder)
        .frame(width: 350)
    }

    private func vector(_ title: String, _ value: Binding<SIMD3<Double>>) -> some View {
        HStack {
            Text(title).frame(width: 84, alignment: .leading)
            ForEach(0..<3, id: \.self) { i in
                TextField(["X", "Y", "Z"][i], value: Binding(
                    get: { value.wrappedValue[i] }, set: { value.wrappedValue[i] = $0 }
                ), format: .number.precision(.fractionLength(0...6)))
            }
        }
    }

    private func apply() {
        var next = layout
        next.updateScene { current in
            current.name = sceneName
            if membership {
                let original = current.placements[collectionID] ?? .identity
                let rotation = degrees == original.rotation.toEulerXYZDegrees()
                    ? original.rotation : Quatd.fromEulerXYZDegrees(degrees)
                current.placements[collectionID] = Transform(translation: position, rotation: rotation, scale: scale)
            } else if !inherited {
                current.placements[collectionID] = nil
                let doc = editorState.snapshot
                for i in current.layers.indices {
                    current.layers[i].collections = current.layers[i].collections.filter {
                        !doc.isCollection($0.key, inside: collectionID)
                    }
                    if let id = current.layers[i].isolatedCollectionID, doc.isCollection(id, inside: collectionID) {
                        current.layers[i].isolatedCollectionID = nil
                    }
                }
            }
            current.updateLayer { item in
                item.name = layerName
                if membership || inherited {
                    item.collections[collectionID] = visibility == .init() ? nil : visibility
                    if isolated { item.isolatedCollectionID = collectionID }
                    else if item.isolatedCollectionID == collectionID { item.isolatedCollectionID = nil }
                }
            }
        }
        if editorState.commit(.setSceneLayout(next)) { dismiss() }
    }
}
