import SwiftUI
import PolyCore

// MARK: - Scene Tree & Searchable Edit-Mode Component List (SCN-02 / UI-01 / UI-03)

public struct SceneTreeView: View {
    @Bindable var editorState: DocumentEditorState
    @State private var searchQuery: String = ""
    @State private var componentSearchQuery: String = ""
    @State private var renamingObjectID: ObjectID?
    @State private var renameText: String = ""
    @State private var showingNewCollectionPopover: Bool = false
    @State private var newCollectionName: String = ""

    public init(editorState: DocumentEditorState) {
        self.editorState = editorState
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header + Search
            VStack(spacing: 6) {
                HStack {
                    Text(editorState.selection.mode == .edit ? "Scene & Components" : "Scene Tree")
                        .font(.headline)
                    Spacer()
                    Button {
                        newCollectionName = "Collection \(editorState.snapshot.collections.count + 1)"
                        showingNewCollectionPopover = true
                    } label: {
                        Image(systemName: "folder.badge.plus")
                    }
                    .buttonStyle(.borderless)
                    .help("New Collection")
                    .accessibilityLabel("New Collection")
                    .accessibilityIdentifier("macpoly.sceneTree.addCollection")
                    .popover(isPresented: $showingNewCollectionPopover) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Create Collection").font(.headline)
                            TextField("Collection Name", text: $newCollectionName)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 200)
                                .onSubmit { createCollection() }
                            HStack {
                                Spacer()
                                Button("Cancel") { showingNewCollectionPopover = false }
                                Button("Create") { createCollection() }
                                    .buttonStyle(.borderedProminent)
                            }
                        }
                        .padding(12)
                    }
                }

                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Filter objects…", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .accessibilityIdentifier("macpoly.sceneTree.search")
                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            }
            .padding(8)

            Divider()

            // Main Scene Tree List
            List {
                collectionTreeSection(collectionID: editorState.snapshot.rootCollectionID, depth: 0)
            }
            .listStyle(.sidebar)
            .accessibilityIdentifier("macpoly.sceneTree.list")

            // Edit-mode Searchable Component List by ID (UI-03 keyboard & VoiceOver access)
            if editorState.selection.mode == .edit, let mesh = editorState.activeMeshHandle {
                Divider()
                componentListSection(mesh: mesh)
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    // MARK: - Collections & Object Hierarchy

    private func collectionTreeSection(collectionID: CollectionID, depth: Int) -> AnyView {
        guard let col = editorState.snapshot.collections[collectionID] else {
            return AnyView(EmptyView())
        }
        let colObjects = filteredObjects(in: col)
        return AnyView(
            Section {
                ForEach(colObjects, id: \.id) { obj in
                    objectRowWithChildren(object: obj, depth: depth)
                }

                ForEach(col.childCollectionIDs, id: \.self) { childCID in
                    collectionTreeSection(collectionID: childCID, depth: depth + 1)
                }
            } header: {
                collectionHeaderRow(col)
            }
        )
    }

    private func collectionHeaderRow(_ col: CollectionNode) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "folder.fill")
                .foregroundStyle(.secondary)
            Text(col.name)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 4)

            // Independent Viewport Visibility / Render Inclusion / Lock toggles (SCN-02)
            Button {
                _ = editorState.commit(.setCollectionFlags(collectionID: col.id, viewportVisible: !col.viewportVisible))
            } label: {
                Image(systemName: col.viewportVisible ? "eye" : "eye.slash")
                    .font(.caption2)
                    .foregroundStyle(col.viewportVisible ? Color.primary : Color.secondary)
            }
            .buttonStyle(.plain)
            .help("Toggle Collection Viewport Visibility")
            .accessibilityLabel("Collection \(col.name) Viewport Visibility")
            .accessibilityValue(col.viewportVisible ? "Visible" : "Hidden")

            Button {
                _ = editorState.commit(.setCollectionFlags(collectionID: col.id, renderVisible: !col.renderVisible))
            } label: {
                Image(systemName: col.renderVisible ? "camera" : "camera.badge.ellipsis")
                    .font(.caption2)
                    .foregroundStyle(col.renderVisible ? Color.primary : Color.orange)
            }
            .buttonStyle(.plain)
            .help("Toggle Collection Render Inclusion")
            .accessibilityLabel("Collection \(col.name) Render Inclusion")
            .accessibilityValue(col.renderVisible ? "Included" : "Excluded")

            Button {
                _ = editorState.commit(.setCollectionFlags(collectionID: col.id, locked: !col.locked))
            } label: {
                Image(systemName: col.locked ? "lock.fill" : "lock.open")
                    .font(.caption2)
                    .foregroundStyle(col.locked ? Color.orange : Color.secondary)
            }
            .buttonStyle(.plain)
            .help("Toggle Collection Lock")
            .accessibilityLabel("Collection \(col.name) Lock")
            .accessibilityValue(col.locked ? "Locked" : "Unlocked")
        }
        .accessibilityIdentifier("macpoly.sceneTree.collection.\(col.name)")
    }

    private func objectRowWithChildren(object: SceneObject, depth: Int) -> AnyView {
        let children = editorState.snapshot.childObjectIDs(of: object.id)
            .compactMap { editorState.snapshot.objects[$0] }
            .filter { matchesSearch($0) }

        return AnyView(
            Group {
                objectRow(object: object, depth: depth)
                ForEach(children, id: \.id) { child in
                    objectRowWithChildren(object: child, depth: depth + 1)
                }
            }
        )
    }

    private func objectRow(object: SceneObject, depth: Int) -> some View {
        let isSelected = editorState.selection.selectedObjectIDs.contains(object.id)
        let isActive = editorState.selection.activeObjectID == object.id
        let effectiveVis = editorState.snapshot.effectiveViewportVisible(objectID: object.id)
        let effectiveRender = editorState.snapshot.effectiveRenderVisible(objectID: object.id)
        let effectiveLocked = editorState.snapshot.effectiveLocked(objectID: object.id)

        return HStack(spacing: 5) {
            if depth > 0 {
                Spacer()
                    .frame(width: CGFloat(depth) * 12)
            }

            Image(systemName: iconName(for: object.kind))
                .foregroundStyle(isActive ? Color.accentColor : .secondary)
                .font(.caption)

            if renamingObjectID == object.id {
                TextField("Name", text: $renameText)
                    .textFieldStyle(.roundedBorder)
                    .font(.callout)
                    .onSubmit {
                        _ = editorState.commit(.renameObject(objectID: object.id, newName: renameText))
                        renamingObjectID = nil
                    }
            } else {
                Text(object.name)
                    .font(isActive ? .callout.weight(.semibold) : .callout)
                    .foregroundStyle(effectiveVis ? .primary : .secondary)
                    .lineLimit(1)
            }

            if case .mesh(let mData) = object.kind {
                let count = editorState.snapshot.meshInstanceCount(meshID: mData.meshID)
                if count > 1 {
                    Text("×\(count)")
                        .font(.caption2.monospacedDigit())
                        .padding(.horizontal, 4)
                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                        .help("Linked mesh shared by \(count) instances")
                }
            }

            Spacer(minLength: 2)

            // Independent visibility / render / lock controls (SCN-02)
            objectFlagButtons(
                object: object,
                effectiveVis: effectiveVis,
                effectiveRender: effectiveRender,
                effectiveLocked: effectiveLocked
            )
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(isSelected ? Color.accentColor.opacity(isActive ? 0.28 : 0.16) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .stroke(isActive ? Color.accentColor : Color.clear, lineWidth: editorState.preferences.effectiveHighContrast ? 2 : 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            let additive = NSEvent.modifierFlags.contains(.shift) || NSEvent.modifierFlags.contains(.command)
            editorState.updateSelection { sel in
                if additive {
                    if let idx = sel.selectedObjectIDs.firstIndex(of: object.id) {
                        sel.selectedObjectIDs.remove(at: idx)
                        if sel.activeObjectID == object.id {
                            sel.activeObjectID = sel.selectedObjectIDs.last
                        }
                    } else {
                        sel.selectedObjectIDs.append(object.id)
                        sel.activeObjectID = object.id
                    }
                } else {
                    sel.selectSingleObject(object.id)
                }
            }
        }
        .contextMenu {
            Button("Rename") {
                renameText = object.name
                renamingObjectID = object.id
            }
            Button("Duplicate") {
                _ = editorState.commit(.duplicateObjects(objectIDs: [object.id], linked: false, offset: SIMD3<Double>(0.5, 0, 0)))
            }
            Button("Duplicate Linked") {
                _ = editorState.commit(.duplicateObjects(objectIDs: [object.id], linked: true, offset: SIMD3<Double>(0.5, 0, 0)))
            }
            if case .mesh(let mData) = object.kind, editorState.snapshot.meshInstanceCount(meshID: mData.meshID) > 1 {
                Button("Make Mesh Unique") {
                    _ = editorState.commit(.makeMeshUnique(objectID: object.id))
                }
            }
            Divider()
            if object.parentID != nil {
                Button("Unparent (Keep World Transform)") {
                    _ = editorState.commit(.reparentObject(objectID: object.id, newParentID: nil, preserveWorld: true))
                }
            }
            if let activeID = editorState.selection.activeObjectID, activeID != object.id {
                Button("Parent Under '\(editorState.snapshot.objects[activeID]?.name ?? "Active")'") {
                    _ = editorState.commit(.reparentObject(objectID: object.id, newParentID: activeID, preserveWorld: true))
                }
            }
            Menu("Move to Collection") {
                ForEach(Array(editorState.snapshot.collections.values).sorted(by: { $0.name < $1.name }), id: \.id) { col in
                    Button(col.name) {
                        _ = editorState.commit(.moveObjectToCollection(objectIDs: [object.id], targetCollectionID: col.id))
                    }
                }
            }
            Divider()
            Button("Delete", role: .destructive) {
                _ = editorState.commit(.deleteObjects(objectIDs: [object.id], keepChildren: false))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(object.name), \(kindLabel(for: object.kind))")
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
        .accessibilityIdentifier("macpoly.sceneTree.object.\(object.name)")
    }

    private func objectFlagButtons(
        object: SceneObject,
        effectiveVis: Bool,
        effectiveRender: Bool,
        effectiveLocked: Bool
    ) -> some View {
        HStack(spacing: 4) {
            Button {
                _ = editorState.commit(.setVisibility(objectIDs: [object.id], viewportVisible: !object.viewportVisible))
            } label: {
                Image(systemName: object.viewportVisible ? "eye" : "eye.slash")
                    .font(.caption2)
                    .foregroundStyle(effectiveVis ? Color.primary : Color.secondary)
            }
            .buttonStyle(.plain)
            .help("Toggle Viewport Visibility")
            .accessibilityLabel("\(object.name) Viewport Visibility")
            .accessibilityValue(object.viewportVisible ? "Visible" : "Hidden")

            Button {
                _ = editorState.commit(.setRenderIncluded(objectIDs: [object.id], renderVisible: !object.renderVisible))
            } label: {
                Image(systemName: object.renderVisible ? "camera" : "camera.badge.ellipsis")
                    .font(.caption2)
                    .foregroundStyle(effectiveRender ? Color.primary : Color.orange)
            }
            .buttonStyle(.plain)
            .help("Toggle Render Inclusion")
            .accessibilityLabel("\(object.name) Render Inclusion")
            .accessibilityValue(object.renderVisible ? "Included" : "Excluded")

            Button {
                _ = editorState.commit(.setLocked(objectIDs: [object.id], locked: !object.locked))
            } label: {
                Image(systemName: object.locked ? "lock.fill" : "lock.open")
                    .font(.caption2)
                    .foregroundStyle(effectiveLocked ? Color.orange : Color.secondary)
            }
            .buttonStyle(.plain)
            .help("Toggle Edit Lock")
            .accessibilityLabel("\(object.name) Edit Lock")
            .accessibilityValue(object.locked ? "Locked" : "Unlocked")
        }
    }

    // MARK: - Edit-Mode Searchable Component List by ID (UI-03)

    private func componentListSection(mesh: MeshHandle) -> some View {
        let allIDs: [UInt64] = {
            switch editorState.selection.domain {
            case .vertex: return mesh.vertices.map(\.id)
            case .edge: return mesh.edges.map(\.id)
            case .face: return mesh.faces.map(\.id)
            }
        }()

        let trimmed = componentSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filteredIDs: [UInt64]
        if trimmed.isEmpty {
            filteredIDs = Array(allIDs.prefix(200))
        } else {
            filteredIDs = allIDs.filter { String($0).contains(trimmed) }.prefix(200).map { $0 }
        }

        return VStack(spacing: 6) {
            HStack {
                Text("Components (\(editorState.selection.domain.rawValue.capitalized)s: \(allIDs.count))")
                    .font(.caption.weight(.semibold))
                Spacer()
                Picker("", selection: Binding(
                    get: { editorState.selection.domain },
                    set: { editorState.setComponentDomain($0) }
                )) {
                    Text("V").tag(ComponentDomain.vertex)
                    Text("E").tag(ComponentDomain.edge)
                    Text("F").tag(ComponentDomain.face)
                }
                .pickerStyle(.segmented)
                .frame(width: 90)
                .accessibilityLabel("Component Domain")
            }

            TextField("Search component by ID…", text: $componentSearchQuery)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .accessibilityIdentifier("macpoly.componentList.search")

            List(filteredIDs, id: \.self) { elemID in
                let isSelected = isComponentSelected(elemID)
                HStack {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                        .font(.caption2)
                    Text("\(editorState.selection.domain.rawValue.prefix(1).uppercased())#\(elemID)")
                        .font(.caption.monospacedDigit())
                    Spacer()
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    let additive = NSEvent.modifierFlags.contains(.shift) || NSEvent.modifierFlags.contains(.command)
                    toggleComponentSelection(elemID, additive: additive)
                }
                .accessibilityLabel("\(editorState.selection.domain.rawValue) ID \(elemID)")
                .accessibilityValue(isSelected ? "Selected" : "Unselected")
                .accessibilityIdentifier("macpoly.componentList.item.\(elemID)")
            }
            .listStyle(.plain)
            .frame(minHeight: 110, maxHeight: 190)
            .accessibilityIdentifier("macpoly.componentList.list")
        }
        .padding(8)
    }

    private func isComponentSelected(_ id: UInt64) -> Bool {
        switch editorState.selection.domain {
        case .vertex: return editorState.selection.selectedVertexIDs.contains(id)
        case .edge: return editorState.selection.selectedEdgeIDs.contains(id)
        case .face: return editorState.selection.selectedFaceIDs.contains(id)
        }
    }

    private func toggleComponentSelection(_ id: UInt64, additive: Bool) {
        editorState.updateSelection { sel in
            func apply(_ set: inout Set<UInt64>) {
                if additive {
                    if set.contains(id) { set.remove(id) } else { set.insert(id) }
                } else {
                    set = [id]
                }
            }
            switch sel.domain {
            case .vertex: apply(&sel.selectedVertexIDs)
            case .edge: apply(&sel.selectedEdgeIDs)
            case .face: apply(&sel.selectedFaceIDs)
            }
            sel.activeElementID = id
        }
    }

    // MARK: - Helpers

    private func createCollection() {
        let trimmed = newCollectionName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        _ = editorState.commit(.createCollection(name: trimmed, parentID: editorState.snapshot.rootCollectionID))
        showingNewCollectionPopover = false
    }

    private func filteredObjects(in col: CollectionNode) -> [SceneObject] {
        col.objectIDs.compactMap { editorState.snapshot.objects[$0] }
            .filter { obj in
                // Show top-level objects in this collection (children are indented under their parent)
                if let pid = obj.parentID, let parentObj = editorState.snapshot.objects[pid], parentObj.collectionID == col.id {
                    return false
                }
                return matchesSearch(obj)
            }
    }

    private func matchesSearch(_ obj: SceneObject) -> Bool {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return true }
        if obj.name.lowercased().contains(q) { return true }
        return editorState.snapshot.descendantObjectIDs(of: obj.id).contains { descID in
            editorState.snapshot.objects[descID]?.name.lowercased().contains(q) == true
        }
    }

    private func iconName(for kind: ObjectKind) -> String {
        switch kind {
        case .mesh: return "cube"
        case .empty: return "plus.viewfinder"
        case .camera: return "video"
        case .light: return "sun.max"
        }
    }

    private func kindLabel(for kind: ObjectKind) -> String {
        switch kind {
        case .mesh: return "Mesh"
        case .empty: return "Empty"
        case .camera: return "Camera"
        case .light: return "Light"
        }
    }
}
