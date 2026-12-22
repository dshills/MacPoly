import SwiftUI
import PolyCore

struct SceneTreeFilter: Equatable {
    enum Kind: String, CaseIterable {
        case all = "All Types", mesh = "Mesh", camera = "Camera", light = "Light", empty = "Empty"
        func matches(_ kind: ObjectKind) -> Bool {
            switch (self, kind) {
            case (.all, _), (.mesh, .mesh), (.camera, .camera), (.light, .light), (.empty, .empty): true
            default: false
            }
        }
    }
    enum Visibility: String, CaseIterable {
        case all = "Any State", visible = "Visible", hidden = "Hidden", excluded = "Render Off", locked = "Locked"
        func matches(_ id: ObjectID, in scene: DocumentSnapshot) -> Bool {
            switch self {
            case .all: true
            case .visible: scene.effectiveViewportVisible(objectID: id)
            case .hidden: !scene.effectiveViewportVisible(objectID: id)
            case .excluded: !scene.effectiveRenderVisible(objectID: id)
            case .locked: scene.effectiveLocked(objectID: id)
            }
        }
    }

    var query = ""
    var kind: Kind = .all
    var visibility: Visibility = .all
    var selectedOnly = false
    var hasRestrictions: Bool { kind != .all || visibility != .all || selectedOnly }
    var isActive: Bool { hasRestrictions || query.contains { !$0.isWhitespace } }
    var summary: String {
        [kind == .all ? nil : kind.rawValue, visibility == .all ? nil : visibility.rawValue,
         selectedOnly ? "Selected" : nil].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Flat preorder keeps List lazy. Search terms can match different parts of a path.
/// A non-matching parent is retained for context but excluded from the result count.
struct SceneTreeIndex {
    enum ID: Hashable {
        case collection(CollectionID)
        case object(ObjectID)
    }
    struct Row: Identifiable {
        let id: ID
        let depth: Int
        let matches: Bool
        var hasChildren = false
    }

    let rows: [Row]
    let total: Int
    let matched: Int
    let instances: [MeshID: Int]

    init(_ scene: DocumentSnapshot, filter: SceneTreeFilter, selected: Set<ObjectID>) {
        var children: [ObjectID: [ObjectID]] = [:]
        var counts: [MeshID: Int] = [:]
        for object in scene.objects.values {
            if let parent = object.parentID, scene.objects[parent]?.collectionID == object.collectionID {
                children[parent, default: []].append(object.id)
            }
            if let mesh = object.kind.meshData { counts[mesh.meshID, default: 0] += 1 }
        }
        instances = counts
        let roots = scene.sceneLayout?.activeScene?.placements.keys.sorted() ?? [scene.rootCollectionID]
        let terms = filter.query.split(whereSeparator: \.isWhitespace).map(String.init)
        var stack = roots.reversed().map { (ID.collection($0), 0, terms) }
        var seen = Set<ID>()
        var tree: [Row] = []
        var objectCount = 0
        var matchCount = 0

        // Iterate rather than recursively walking descendants for each ancestor.
        while let (id, depth, remaining) = stack.popLast() {
            guard seen.insert(id).inserted else { continue }
            let matches: Bool
            switch id {
            case .collection(let cid):
                guard let collection = scene.collections[cid] else { continue }
                let rest = remaining.filter { !collection.name.localizedStandardContains($0) }
                matches = rest.isEmpty && !filter.hasRestrictions
                for child in collection.childCollectionIDs.reversed() {
                    stack.append((.collection(child), depth + 1, rest))
                }
                for oid in collection.objectIDs.reversed() {
                    if let parent = scene.objects[oid]?.parentID, scene.objects[parent]?.collectionID == cid { continue }
                    stack.append((.object(oid), depth + 1, rest))
                }
            case .object(let oid):
                guard let object = scene.objects[oid] else { continue }
                objectCount += 1
                let rest = remaining.filter { !object.name.localizedStandardContains($0) }
                matches = rest.isEmpty && filter.kind.matches(object.kind)
                    && (!filter.selectedOnly || selected.contains(oid))
                    && filter.visibility.matches(oid, in: scene)
                if matches { matchCount += 1 }
                if let childIDs = children[oid] {
                    let sorted = childIDs.sorted { lhs, rhs in
                        let a = scene.objects[lhs]?.childOrder ?? 0
                        let b = scene.objects[rhs]?.childOrder ?? 0
                        return a == b ? lhs < rhs : a < b
                    }
                    for child in sorted.reversed() { stack.append((.object(child), depth + 1, rest)) }
                }
            }
            tree.append(Row(id: id, depth: depth, matches: matches))
        }
        total = objectCount
        matched = matchCount

        var retained: [Row] = []
        for var row in tree.reversed() {
            row.hasChildren = (retained.last?.depth ?? -1) > row.depth
            if row.matches || row.hasChildren { retained.append(row) }
        }
        rows = retained.reversed()
    }

    func selectableMatches(in scene: DocumentSnapshot) -> [ObjectID] {
        rows.compactMap { row in
            guard row.matches, case .object(let id) = row.id,
                  !scene.effectiveLocked(objectID: id) else { return nil }
            return id
        }
    }

    func visibleRows(collapsed: Set<ID>) -> [Row] {
        guard !collapsed.isEmpty else { return rows }
        var hiddenBelow = Int.max
        return rows.filter { row in
            guard row.depth <= hiddenBelow else { return false }
            hiddenBelow = collapsed.contains(row.id) ? row.depth : .max
            return true
        }
    }
}

/// Keep unfiltered reads bounded even for million-element mesh buffers.
struct ComponentIDPage {
    static let size = 200
    let ids: [UInt64]
    let total: Int
    let page: Int
    var start: Int { page * Self.size }
    var hasNext: Bool { start + ids.count < total }

    init<C: RandomAccessCollection>(_ source: C, query: String, page: Int) where C.Element == UInt64 {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            self.init(matches: source, page: page)
        } else {
            var matches = source.filter { String($0).contains(text) }
            // An exact ID should be immediately reachable even among thousands of partial hits.
            if let exact = UInt64(text), let index = matches.firstIndex(of: exact), index != 0 {
                matches.insert(matches.remove(at: index), at: 0)
            }
            self.init(matches: matches, page: page)
        }
    }

    private init<C: RandomAccessCollection>(matches: C, page: Int) where C.Element == UInt64 {
        total = matches.count
        self.page = min(max(0, page), max(0, total - 1) / Self.size)
        ids = Array(matches.dropFirst(self.page * Self.size).prefix(Self.size))
    }
}

// MARK: - Scene Tree & Searchable Edit-Mode Component List (SCN-02 / UI-01 / UI-03)

public struct SceneTreeView: View {
    @Environment(\.studioColors) private var colors
    @Bindable var editorState: DocumentEditorState
    @State private var filter = SceneTreeFilter()
    @State private var collapsedBranches: Set<SceneTreeIndex.ID> = []
    @State private var collapsedResults: Set<SceneTreeIndex.ID> = []
    @State private var componentPage = 0
    @State private var componentSearchQuery: String = ""
    @State private var renamingObjectID: ObjectID?
    @State private var renamingCollectionID: CollectionID?
    @State private var collectionName: String = ""

    private var sceneRootIDs: [CollectionID] {
        editorState.snapshot.sceneLayout?.activeScene?.placements.keys.sorted() ?? [editorState.snapshot.rootCollectionID]
    }

    @State private var renameText: String = ""
    @State private var showingNewCollectionPopover: Bool = false
    @State private var newCollectionName: String = ""

    public init(editorState: DocumentEditorState) {
        self.editorState = editorState
    }

    public var body: some View {
        let index = SceneTreeIndex(editorState.snapshot, filter: filter, selected: Set(editorState.selection.selectedObjectIDs))
        VStack(spacing: 0) {
            // Header + Search
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Text(editorState.selection.mode == .edit ? "Scene & Components" : "Scene")
                        .font(.system(size: 13, weight: .semibold))
                    Text("\(index.total)")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                    Spacer()
                    if editorState.canBatchRename {
                        Button("Rename…", systemImage: "pencil", action: editorState.beginBatchRename)
                            .labelStyle(.iconOnly)
                            .controlSize(.small)
                            .buttonStyle(.borderless)
                            .help("Batch Rename selected objects")
                            .accessibilityLabel("Batch Rename")
                            .accessibilityIdentifier("macpoly.sceneTree.batchRename")
                    }
                    if editorState.canMoveSelection {
                        Button {
                            editorState.beginCollectionMove()
                        } label: {
                            Image(systemName: "folder")
                                .frame(width: 18, height: 18)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .help("Move selection to a collection")
                        .accessibilityLabel("Move to Collection")
                        .accessibilityIdentifier("macpoly.sceneTree.move")
                    }
                    SelectionSetsButton(editor: editorState)
                    Button {
                        newCollectionName = "Collection \(editorState.snapshot.collections.count + 1)"
                        showingNewCollectionPopover = true
                    } label: {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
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

                SceneLayoutControls(editorState: editorState)

                let shortcuts = editorState.preferences.keymap.commandPaletteShortcuts
                Button {
                    editorState.isCommandPalettePresented = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "command")
                            .foregroundStyle(colors.accent)
                        Text("Find Command")
                            .fontWeight(.medium)
                        Spacer(minLength: 2)
                        if let shortcut = shortcuts.first {
                            Text(shortcut.displayString)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 9)
                .frame(height: 28)
                .foregroundStyle(colors.accent)
                .background(colors.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                .help("Search commands by name, category or shortcut")
                .accessibilityLabel("Find Command")
                .accessibilityHint(shortcuts.map(\.displayString).joined(separator: " or "))
                .accessibilityIdentifier("macpoly.sceneTree.findCommand")

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("Search scene…", text: $filter.query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .help("Search collection, parent and object names together")
                        .accessibilityIdentifier("macpoly.sceneTree.search")
                    if !filter.query.isEmpty {
                        Button {
                            filter.query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear scene search")
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5.5)
                .background(colors.field, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.09)))
                filterBar(index)
                if filter.isActive && editorState.selection.mode == .object && index.matched > 0 {
                    let matches = index.selectableMatches(in: editorState.snapshot)
                    Button {
                        editorState.updateSelection {
                            $0.selectedObjectIDs = matches
                            $0.activeObjectID = matches.last
                        }
                    } label: {
                        Label(matches.isEmpty ? "All Matches Locked" : "Select Matches (\(matches.count))",
                              systemImage: "checkmark.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                    .disabled(matches.isEmpty || editorState.hasActivePreview)
                    .help("Replace the selection with all unlocked results, including collapsed branches")
                    .accessibilityIdentifier("macpoly.sceneTree.selectMatches")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)

            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.75)

            // Main Scene Tree List
            List(index.visibleRows(collapsed: collapsed)) { row in
                treeRow(row, index: index)
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .overlay {
                if index.rows.isEmpty {
                    VStack(spacing: 6) {
                        Text(filter.isActive ? "No matches" : "Empty scene").font(.callout.weight(.medium))
                        if filter.isActive {
                            Button("Clear Filters") { filter = SceneTreeFilter() }
                                .controlSize(.small)
                        }
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .onChange(of: filter) { _, _ in collapsedResults.removeAll() }
            .onChange(of: editorState.selection.selectedObjectIDs) { _, _ in
                if filter.selectedOnly { collapsedResults.removeAll() }
            }
            .accessibilityIdentifier("macpoly.sceneTree.list")

            // Edit-mode Searchable Component List by ID (UI-03 keyboard & VoiceOver access)
            if editorState.selection.mode == .edit, let mesh = editorState.activeMeshHandle {
                Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.75)
                componentListSection(mesh: mesh)
            }
        }
        .background(colors.sidebar)
    }

    // MARK: - Collections & Object Hierarchy

    private var collapsed: Set<SceneTreeIndex.ID> {
        filter.isActive ? collapsedResults : collapsedBranches
    }

    private func setCollapsed(_ ids: Set<SceneTreeIndex.ID>) {
        if filter.isActive { collapsedResults = ids }
        else { collapsedBranches = ids }
    }

    private func filterBar(_ index: SceneTreeIndex) -> some View {
        HStack(spacing: 6) {
            Menu {
                Picker("Object Type", selection: $filter.kind) {
                    ForEach(SceneTreeFilter.Kind.allCases, id: \.self) { type in
                        Text(type.rawValue).tag(type)
                    }
                }
                Picker("Visibility", selection: $filter.visibility) {
                    ForEach(SceneTreeFilter.Visibility.allCases, id: \.self) { state in
                        Text(state.rawValue).tag(state)
                    }
                }
                Toggle("Selected Only", isOn: $filter.selectedOnly)
                Divider()
                Button("Clear Filters") { filter = SceneTreeFilter() }.disabled(!filter.isActive)
            } label: {
                Label(filter.hasRestrictions ? filter.summary : "Filters", systemImage: filter.hasRestrictions
                      ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    .foregroundStyle(filter.hasRestrictions ? colors.accent : Color.secondary)
                    .lineLimit(1)
            }
            .menuStyle(.borderlessButton)
            .accessibilityLabel("Scene filters")
            .accessibilityValue(filter.hasRestrictions ? filter.summary : "All objects")
            .help(filter.hasRestrictions ? filter.summary : "Filter by type, visibility or selection")
            .accessibilityIdentifier("macpoly.sceneTree.filters")

            Spacer(minLength: 0)
            if filter.isActive {
                Text("\(index.matched) of \(index.total)")
                    .monospacedDigit()
                    .layoutPriority(1)
                    .lineLimit(1)
                    .accessibilityLabel("\(index.matched) of \(index.total) objects match")
                    .accessibilityIdentifier("macpoly.sceneTree.count")
                Button {
                    filter = SceneTreeFilter()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search and filters")
                .accessibilityIdentifier("macpoly.sceneTree.clearFilters")
                .help("Clear search and filters")
            }
            Menu {
                Button("Expand All") { setCollapsed([]) }
                Button("Collapse All") {
                    setCollapsed(Set(index.rows.lazy.filter(\.hasChildren).map(\.id)))
                }
            } label: {
                Image(systemName: "chevron.up.chevron.down")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Expand or collapse branches")
            .accessibilityIdentifier("macpoly.sceneTree.branches")
            .help("Expand or collapse branches")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func branch(_ row: SceneTreeIndex.Row, name: String) -> some View {
        let hidden = collapsed.contains(row.id)
        return Group {
            if row.hasChildren {
                Button {
                    var ids = collapsed
                    if hidden { ids.remove(row.id) } else { ids.insert(row.id) }
                    setCollapsed(ids)
                } label: {
                    Image(systemName: hidden ? "chevron.right" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 14, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(hidden ? "Expand" : "Collapse") \(name)")
                .accessibilityValue(hidden ? "Collapsed" : "Expanded")
                .accessibilityIdentifier("macpoly.sceneTree.branch.\(name)")
            } else {
                Color.clear.frame(width: 14, height: 1).accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder
    private func treeRow(_ row: SceneTreeIndex.Row, index: SceneTreeIndex) -> some View {
        HStack(spacing: 2) {
            switch row.id {
            case .collection(let id):
                if let collection = editorState.snapshot.collections[id] {
                    branch(row, name: collection.name)
                    collectionHeaderRow(collection)
                }
            case .object(let id):
                if let object = editorState.snapshot.objects[id] {
                    branch(row, name: object.name)
                    let instances = object.kind.meshData.flatMap { index.instances[$0.meshID] } ?? 1
                    SceneObjectHover { hovering in
                        objectRow(object: object, isHovered: hovering, instanceCount: instances, context: !row.matches)
                    }
                }
            }
        }
        .padding(.leading, CGFloat(min(row.depth, 6)) * 9)
    }

    private func collectionHeaderRow(_ col: CollectionNode) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "folder.fill")
                .foregroundStyle(.secondary)
            if renamingCollectionID == col.id {
                TextField("Collection", text: $collectionName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        if editorState.commit(.renameCollection(collectionID: col.id, name: collectionName)) {
                            renamingCollectionID = nil
                        }
                    }
                    .onExitCommand { renamingCollectionID = nil }
            } else {
                Text(col.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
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
        .contextMenu {
            Button("Rename Collection") {
                collectionName = col.name
                renamingCollectionID = col.id
            }
            if col.parentID != nil {
                Menu("Move Collection Into") {
                    ForEach(editorState.snapshot.collections.values.sorted { $0.name < $1.name }) { candidate in
                        if candidate.id != col.parentID && !editorState.snapshot.isCollection(candidate.id, inside: col.id) {
                            Button(candidate.name) {
                                _ = editorState.commit(.reparentCollection(collectionID: col.id, parentID: candidate.id))
                            }
                        }
                    }
                }
            }
            let isolated = editorState.snapshot.sceneLayout?.activeScene?.activeLayer?.isolatedCollectionID == col.id
            Button(isolated ? "Exit Local View" : "Isolate Collection") {
                var layout = editorState.snapshot.editableSceneLayout()
                layout.updateScene { $0.updateLayer { $0.isolatedCollectionID = isolated ? nil : col.id } }
                _ = editorState.commit(.setSceneLayout(layout))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.sceneTree.collection.\(col.name)")
    }

    private func objectRow(object: SceneObject, isHovered: Bool, instanceCount: Int, context: Bool) -> some View {
        let isSelected = editorState.selection.selectedObjectIDs.contains(object.id)
        let isActive = editorState.selection.activeObjectID == object.id
        let effectiveVis = editorState.snapshot.effectiveViewportVisible(objectID: object.id)
        let effectiveRender = editorState.snapshot.effectiveRenderVisible(objectID: object.id)
        let effectiveLocked = editorState.snapshot.effectiveLocked(objectID: object.id)
        let showFlags = isHovered || isSelected || !object.viewportVisible || !object.renderVisible || object.locked

        return HStack(spacing: 6) {
            Image(systemName: iconName(for: object.kind))
                .foregroundStyle(isActive ? colors.accent : iconTint(for: object.kind))
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 16)

            if renamingObjectID == object.id {
                TextField("Name", text: $renameText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .onSubmit {
                        _ = editorState.commit(.renameObject(objectID: object.id, newName: renameText))
                        renamingObjectID = nil
                    }
            } else {
                Text(object.name)
                    .font(.system(size: 12, weight: isActive ? .semibold : .regular))
                    .foregroundStyle(effectiveVis && !context ? .primary : .secondary)
                    .lineLimit(1)
            }

            if instanceCount > 1 {
                Text("×\(instanceCount)")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(colors.accent)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(colors.accent.opacity(0.14), in: Capsule())
                    .help("Linked mesh shared by \(instanceCount) instances")
            }

            Spacer(minLength: 2)

            // Serene hover-reveal visibility / render / lock flags (always visible if overridden!)
            if showFlags {
                objectFlagButtons(
                    object: object,
                    effectiveVis: effectiveVis,
                    effectiveRender: effectiveRender,
                    effectiveLocked: effectiveLocked
                )
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .padding(.vertical, 3.5)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(
                    isSelected
                        ? colors.accent.opacity(isActive ? 0.22 : 0.12)
                        : (isHovered ? Color.primary.opacity(0.05) : Color.clear)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(isActive ? colors.accent.opacity(0.65) : Color.clear, lineWidth: editorState.preferences.effectiveHighContrast ? 2 : 0.9)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            guard !effectiveLocked else { return }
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
            if isSelected && editorState.canBatchRename {
                Button("Batch Rename…", action: editorState.beginBatchRename)
            }
            Button("Duplicate") {
                _ = editorState.commit(.duplicateObjects(objectIDs: [object.id], linked: false, offset: SIMD3<Double>(0.5, 0, 0)))
            }
            Button("Duplicate Linked") {
                _ = editorState.commit(.duplicateObjects(objectIDs: [object.id], linked: true, offset: SIMD3<Double>(0.5, 0, 0)))
            }
            if instanceCount > 1 {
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
            Button(isSelected && editorState.selection.selectedObjectIDs.count > 1
                   ? "Move Selection to Collection…" : "Move to Collection…") {
                editorState.beginCollectionMove(isSelected ? nil : [object.id])
            }
            .disabled(editorState.selection.mode != .object || editorState.hasActivePreview || effectiveLocked || editorState.snapshot.isReadOnly)
            Divider()
            Button("Delete", role: .destructive) {
                editorState.requestObjectDeletion([object.id])
            }
            .disabled(editorState.selection.mode != .object || editorState.hasActivePreview || effectiveLocked || editorState.snapshot.isReadOnly)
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
        let page: ComponentIDPage
        switch editorState.selection.domain {
        case .vertex: page = ComponentIDPage(mesh.vertices.lazy.map(\.id), query: componentSearchQuery, page: componentPage)
        case .edge: page = ComponentIDPage(mesh.edges.lazy.map(\.id), query: componentSearchQuery, page: componentPage)
        case .face: page = ComponentIDPage(mesh.faces.lazy.map(\.id), query: componentSearchQuery, page: componentPage)
        }

        return VStack(spacing: 6) {
            HStack {
                Text("Components").font(.caption.weight(.semibold))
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
                .onChange(of: componentSearchQuery) { _, _ in componentPage = 0 }
                .onChange(of: editorState.selection.domain) { _, _ in componentPage = 0 }
                .onChange(of: mesh.meshID) { _, _ in componentPage = 0 }

            HStack(spacing: 5) {
                Text(page.total == 0 ? "No components" : "\(page.start + 1)–\(page.start + page.ids.count) of \(page.total)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("macpoly.componentList.range")
                Spacer(minLength: 0)
                if page.total > ComponentIDPage.size {
                    Button { componentPage = page.page - 1 } label: { Image(systemName: "chevron.left") }
                        .disabled(page.page == 0)
                        .accessibilityLabel("Previous component page")
                        .accessibilityIdentifier("macpoly.componentList.previous")
                    Button { componentPage = page.page + 1 } label: { Image(systemName: "chevron.right") }
                        .disabled(!page.hasNext)
                        .accessibilityLabel("Next component page")
                        .accessibilityIdentifier("macpoly.componentList.next")
                }
            }
            .controlSize(.small)

            List(page.ids, id: \.self) { elemID in
                let isSelected = isComponentSelected(elemID)
                HStack {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? colors.accent : .secondary)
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
            .frame(minHeight: 85, maxHeight: 170)
            .id(page.page)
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
        _ = editorState.commit(.createCollection(name: trimmed, parentID: sceneRootIDs.first))
        showingNewCollectionPopover = false
    }

    private func iconName(for kind: ObjectKind) -> String {
        switch kind {
        case .mesh: return "cube.fill"
        case .empty: return "plus.viewfinder"
        case .camera: return "video.fill"
        case .light: return "sun.max.fill"
        }
    }

    private func iconTint(for kind: ObjectKind) -> Color {
        switch kind {
        case .mesh: return AppleStudioPalette.meshTint
        case .empty: return AppleStudioPalette.emptyTint
        case .camera: return AppleStudioPalette.cameraTint
        case .light: return AppleStudioPalette.lightTint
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

/// Keep pointer movement local to the leaf instead of rebuilding the tree index.
private struct SceneObjectHover<Content: View>: View {
    @State private var hovering = false
    let content: (Bool) -> Content

    var body: some View {
        content(hovering).onHover { hovering = $0 }
    }
}
