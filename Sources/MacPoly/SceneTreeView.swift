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
    typealias ID = SceneListItem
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

    /// `showsHelpers` lists the points that hands and feet follow, below their figure. Without it only a search or a selection brings them up.
    init(_ scene: DocumentSnapshot, filter: SceneTreeFilter, selected: Set<ObjectID>, showsHelpers: Bool = true) {
        let helpers = scene.quietHelpers
        func isQuiet(_ id: ObjectID) -> Bool { helpers[id] != nil && !showsHelpers && !filter.isActive && !selected.contains(id) }
        /// The figure that a helper is listed under.
        func figure(_ id: ObjectID) -> ObjectID? {
            guard let owner = helpers[id] ?? nil, scene.objects[owner]?.collectionID == scene.objects[id]?.collectionID else { return nil }
            return owner
        }
        var children: [ObjectID: [ObjectID]] = [:]
        var counts: [MeshID: Int] = [:]
        for object in scene.objects.values {
            if let parent = object.parentID, scene.objects[parent]?.collectionID == object.collectionID {
                if !isQuiet(object.id) { children[parent, default: []].append(object.id) }
            } else if let owner = figure(object.id), !isQuiet(object.id) { children[owner, default: []].append(object.id) }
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
                    if isQuiet(oid) || figure(oid) != nil { continue }
                    stack.append((.object(oid), depth + 1, rest))
                }
            case .object(let oid):
                guard let object = scene.objects[oid] else { continue }
                // Without a search, a figure counts as one thing even while the points that its hands and feet follow are listed.
                let counts = filter.isActive || helpers[oid] == nil
                if counts { objectCount += 1 }
                let rest = remaining.filter { !object.name.localizedStandardContains($0) }
                matches = rest.isEmpty && filter.kind.matches(object.kind)
                    && (!filter.selectedOnly || selected.contains(oid))
                    && filter.visibility.matches(oid, in: scene)
                if matches, counts { matchCount += 1 }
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

    @State private var showsLayers = false
    @State private var showsNumbers = false
    @State private var renameText: String = ""

    /// Scenes and layers take room only when the project uses them.
    private var hasLayers: Bool {
        guard let layout = editorState.snapshot.sceneLayout, let scene = layout.activeScene else { return false }
        return layout.scenes.count > 1 || scene.layers.count > 1 || scene.activeLayer?.isolatedCollectionID != nil
    }
    @State private var showingNewCollectionPopover: Bool = false
    @State private var newCollectionName: String = ""

    public init(editorState: DocumentEditorState) {
        self.editorState = editorState
    }

    /// Rows that are being dragged.
    private var drag: SceneListDrag { editorState.sceneDrag }

    public var body: some View {
        let index = SceneTreeIndex(editorState.snapshot, filter: filter, selected: Set(editorState.selection.selectedObjectIDs), showsHelpers: editorState.rig.isPosing(editorState))
        VStack(spacing: 0) {
            // Header + Search
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Text("Scene")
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
                            .help("Rename the selected objects together")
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
                            .foregroundStyle(drag.makesCollection ? colors.onAccent : .secondary)
                            .padding(3)
                            .background(drag.makesCollection ? colors.accent : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.borderless)
                    .onDrop(of: [SceneListDrag.type], delegate: SceneListGroupDrop(editor: editorState, drag: drag, done: rename))
                    .help("New Collection: a folder for objects that belong together. Drag rows here to put them into a new one.")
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
                                    .buttonStyle(.studioPrimary)
                            }
                        }
                        .padding(12)
                    }
                    moreMenu(index)
                }

                if showsLayers || hasLayers { SceneLayoutControls(editorState: editorState) }

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("Find an object", text: $filter.query)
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
                    filterMenu
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5.5)
                .background(colors.field, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.09)))
                if filter.isActive { filterResult(index) }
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
            let rows = index.visibleRows(collapsed: collapsed), below = SceneListDrag.firstBelow(rows)
            List(rows) { row in
                treeRow(row, index: index)
                    .modifier(dragging(row, first: below[row.id]))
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
            .overlay(alignment: .bottom) { SceneListDragHint(drag: drag, scene: editorState.snapshot) }

            ReferenceList(editor: editorState)

            // Edit-mode Searchable Component List by ID (UI-03 keyboard & VoiceOver access)
            if editorState.selection.mode == .edit, !editorState.curve.owns(editorState), let mesh = editorState.activeMeshHandle {
                Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.75)
                DisclosureGroup(isExpanded: $showsNumbers) {
                    componentListSection(mesh: mesh)
                } label: {
                    Text("Find a Point, Edge or Face by Number").font(.system(size: 11.5, weight: .medium))
                        .contentShape(Rectangle()).onTapGesture { showsNumbers.toggle() }
                        // On the group it would replace the identifiers of the search field and the count.
                        .accessibilityIdentifier("macpoly.componentList")
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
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

    private var filterMenu: some View {
        Menu {
            Picker("Show", selection: $filter.kind) {
                ForEach(SceneTreeFilter.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Picker("State", selection: $filter.visibility) {
                ForEach(SceneTreeFilter.Visibility.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Toggle("Selected Only", isOn: $filter.selectedOnly)
            Button("Clear Filters") { filter = SceneTreeFilter() }.disabled(!filter.isActive)
        } label: {
            Image(systemName: filter.hasRestrictions ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                .foregroundStyle(filter.hasRestrictions ? colors.accent : Color.secondary)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Scene filters")
        .accessibilityValue(filter.hasRestrictions ? filter.summary : "All objects")
        .help(filter.hasRestrictions ? "Showing only: \(filter.summary)" : "Show only some kinds of object")
        .accessibilityIdentifier("macpoly.sceneTree.filters")
    }

    private func moreMenu(_ index: SceneTreeIndex) -> some View {
        Menu {
            Button("Open All Collections") { setCollapsed([]) }
            Button("Close All Collections") { setCollapsed(Set(index.rows.lazy.filter(\.hasChildren).map(\.id))) }
            Divider()
            Toggle("Scenes and View Layers", isOn: $showsLayers)
        } label: {
            Image(systemName: "ellipsis").accessibilityLabel("Scene panel options")
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("More for this panel")
        .accessibilityIdentifier("macpoly.sceneTree.branches")
    }

    private func filterResult(_ index: SceneTreeIndex) -> some View {
        HStack(spacing: 6) {
            Text("\(index.matched) of \(index.total)")
                .monospacedDigit()
                .accessibilityLabel("\(index.matched) of \(index.total) objects match")
                .accessibilityIdentifier("macpoly.sceneTree.count")
            if filter.hasRestrictions { Text(filter.summary).lineLimit(1) }
            Spacer(minLength: 0)
            Button("Clear") { filter = SceneTreeFilter() }
                .buttonStyle(.plain).foregroundStyle(colors.accent)
                .accessibilityLabel("Clear search and filters")
                .accessibilityIdentifier("macpoly.sceneTree.clearFilters")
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
                    collectionHeaderRow(collection, row, index)
                }
            case .object(let id):
                if let object = editorState.snapshot.objects[id] {
                    branch(row, name: object.name)
                    let instances = object.kind.meshData.flatMap { index.instances[$0.meshID] } ?? 1
                    SceneObjectHover { hovering in
                        objectRow(object: object, isHovered: hovering, instanceCount: instances, context: !row.matches, row, index)
                    }
                }
            }
        }
        .padding(.leading, indent(row))
        .overlay(alignment: .leading) { margin(row, index) }
    }

    /// The space left of an object works like its name. An arrow in it stays a button. Ends where the row's own handle begins.
    @ViewBuilder private func margin(_ row: SceneTreeIndex.Row, _ index: SceneTreeIndex) -> some View {
        let width = indent(row) + (row.hasChildren ? 0 : 16)
        if width > 0, case .object(let id) = row.id, let object = editorState.snapshot.objects[id] {
            handle(row, index) { click(object, $0) }.frame(width: width)
        }
    }

    private func indent(_ row: SceneTreeIndex.Row) -> CGFloat { CGFloat(min(row.depth, 6)) * 9 }

    private func dragging(_ row: SceneTreeIndex.Row, first: SceneListItem?) -> SceneListRowDrag {
        var isTop = false
        if case .collection = row.id { isTop = row.depth == 0 }
        return SceneListRowDrag(editor: editorState, drag: drag,
                                row: .init(item: row.id, first: first, isTop: isTop, isClosed: row.hasChildren && collapsed.contains(row.id), indent: indent(row)),
                                open: { var ids = collapsed; ids.remove(row.id); setCollapsed(ids) })
    }

    /// Lies over a row and takes both its clicks and its drags. Objects that cannot be dragged now still take clicks.
    @ViewBuilder private func handle(_ row: SceneTreeIndex.Row, _ index: SceneTreeIndex, click: ((NSEvent.ModifierFlags) -> Void)? = nil) -> some View {
        let scene = editorState.snapshot
        let (title, symbol, isFree, isNamed) = switch row.id {
        case .collection(let id):
            (scene.collections[id]?.name ?? "", "folder.fill", row.depth > 0 && !scene.collectionChainLocked(id), renamingCollectionID == id)
        case .object(let id):
            (scene.objects[id]?.name ?? "", scene.objects[id].map(iconName) ?? "cube.fill", !scene.effectiveLocked(objectID: id), renamingObjectID == id)
        }
        let canMove = isFree && SceneListDrag.mayArrange(editorState)
        if !isNamed, canMove || click != nil {
            SceneListHandle(drag: drag, title: title, symbol: symbol,
                            items: { canMove ? SceneListDrag.items(from: row.id, rows: index.rows, selected: editorState.selection.selectedObjectIDs) : [] },
                            click: click ?? { _ in })
                .accessibilityHidden(true)
        }
    }

    private func click(_ object: SceneObject, _ keys: NSEvent.ModifierFlags) {
        guard !editorState.snapshot.effectiveLocked(objectID: object.id) else { return }
        let additive = !keys.isDisjoint(with: [.shift, .command])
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
        // The click left the keyboard with this list, which would swallow Tab and the other modeling keys.
        editorState.workspaceSplit.focusViewport()
    }

    /// The same with the menu, for the keyboard and screen readers.
    @ViewBuilder private func arrangeMenu(_ item: SceneListItem) -> some View {
        let scene = editorState.snapshot
        Menu("Arrange") {
            ForEach([true, false], id: \.self) { up in
                let place = SceneListDrag.step(item, up: up, in: scene)
                Button(up ? "Move Up" : "Move Down") { if let place { SceneListDrag.arrange([item], at: place, in: editorState) } }
                    .disabled(place == nil)
            }
            Divider()
            Button("Put into New Collection") {
                let items = SceneListDrag.items(from: item, rows: SceneTreeIndex(scene, filter: SceneTreeFilter(), selected: []).rows, selected: editorState.selection.selectedObjectIDs)
                if let id = SceneListDrag.group(items, in: editorState) { rename(id) }
            }
        }
        .disabled(!SceneListDrag.mayArrange(editorState))
    }

    /// A new collection starts with its name open for typing.
    private func rename(_ id: CollectionID) {
        collectionName = editorState.snapshot.collections[id]?.name ?? ""
        renamingCollectionID = id
    }

    /// A button on a selected row stands for the whole selection.
    private func flagged(_ object: SceneObject) -> [ObjectID] {
        let selected = editorState.selection.selectedObjectIDs
        return selected.contains(object.id) ? selected : [object.id]
    }

    private func collectionHeaderRow(_ col: CollectionNode, _ row: SceneTreeIndex.Row, _ index: SceneTreeIndex) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "folder.fill")
                .foregroundStyle(.secondary)
            if renamingCollectionID == col.id {
                RenameField("Collection", name: collectionName) { name in
                    if let name { _ = editorState.commit(.renameCollection(collectionID: col.id, name: name)) }
                    if renamingCollectionID == col.id { renamingCollectionID = nil }
                }
            } else {
                Text(col.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
        }
        .overlay { handle(row, index).padding(.vertical, -4) }
        .followed(spacing: 4) {
            // Independent Viewport Visibility / Render Inclusion / Lock toggles (SCN-02)
            Button {
                _ = editorState.commit(.setCollectionFlags(collectionID: col.id, viewportVisible: !col.viewportVisible))
            } label: {
                Image(systemName: col.viewportVisible ? "eye" : "eye.slash")
                    .font(.caption2)
                    .foregroundStyle(col.viewportVisible ? Color.primary : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(col.viewportVisible ? "Hide while working" : "Show while working")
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
            .help(col.renderVisible ? "Leave out of final pictures" : "Include in final pictures")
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
            .help(col.locked ? "Unlock" : "Lock so it cannot be changed")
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
            if col.parentID != nil { arrangeMenu(.collection(col.id)) }
            if col.parentID != nil { AssetMenuButton(editor: editorState, target: .collection(col.id)) }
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

    private func objectRow(object: SceneObject, isHovered: Bool, instanceCount: Int, context: Bool,
                           _ row: SceneTreeIndex.Row, _ index: SceneTreeIndex) -> some View {
        let isSelected = editorState.selection.selectedObjectIDs.contains(object.id)
        let isActive = editorState.selection.activeObjectID == object.id
        let effectiveVis = editorState.snapshot.effectiveViewportVisible(objectID: object.id)
        let effectiveRender = editorState.snapshot.effectiveRenderVisible(objectID: object.id)
        let effectiveLocked = editorState.snapshot.effectiveLocked(objectID: object.id)
        let showFlags = isHovered || isSelected || !object.viewportVisible || !object.renderVisible || object.locked

        return HStack(spacing: 6) {
            Image(systemName: iconName(for: object))
                .foregroundStyle(isActive ? colors.accent : iconTint(for: object.kind))
                .font(.system(size: 12, weight: .medium))
                .frame(width: 18)

            if renamingObjectID == object.id {
                RenameField("Name", name: renameText) { name in
                    if let name { _ = editorState.commit(.renameObject(objectID: object.id, newName: name)) }
                    if renamingObjectID == object.id { renamingObjectID = nil }
                }
                .font(.system(size: 12))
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

            if let bone = heldBone(object) {
                // A cut name says nothing, so a narrow row shows the link alone.
                ViewThatFits(in: .horizontal) {
                    Label(bone.shown, systemImage: "link").labelStyle(.titleAndIcon).fixedSize()
                    Image(systemName: "link")
                }
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .layoutPriority(-1)
                .help("Attached to the bone “\(bone.exact)”")
            }

            Spacer(minLength: 2)
        }
        // The whole row up to the buttons, or up to its end when it shows none.
        .overlay { handle(row, index) { click(object, $0) }.padding(.vertical, -3.5).padding(.leading, -6).padding(.trailing, showFlags ? 0 : -6) }
        .followed(spacing: 6) {
            // Serene hover-reveal visibility / render / lock flags (always visible if overridden!)
            if showFlags {
                objectFlagButtons(
                    object: object,
                    effectiveVis: effectiveVis,
                    effectiveRender: effectiveRender,
                    effectiveLocked: effectiveLocked
                )
                // The space around the buttons selects too. It ends where the handle begins, so a press never counts twice.
                .background {
                    Color.clear.contentShape(Rectangle()).onTapGesture { click(object, NSEvent.modifierFlags) }
                        .padding(.horizontal, -6).padding(.vertical, -3.5)
                }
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
        .contextMenu {
            Button("Rename") {
                renameText = object.name
                renamingObjectID = object.id
            }
            if isSelected && editorState.canBatchRename {
                Button("Batch Rename…", action: editorState.beginBatchRename)
            }
            Button("Duplicate") {
                editorState.duplicate([object.id], linked: false)
            }
            Button("Duplicate Linked") {
                editorState.duplicate([object.id], linked: true)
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
            arrangeMenu(.object(object.id))
            Button(isSelected && editorState.selection.selectedObjectIDs.count > 1
                   ? "Move Selection to Collection…" : "Move to Collection…") {
                editorState.beginCollectionMove(isSelected ? nil : [object.id])
            }
            .disabled(editorState.selection.mode != .object || editorState.hasActivePreview || effectiveLocked || editorState.snapshot.isReadOnly)
            AssetMenuButton(editor: editorState, target: .object(object.id))
            Divider()
            Button("Delete", role: .destructive) {
                editorState.requestObjectDeletion([object.id])
            }
            .disabled(editorState.selection.mode != .object || editorState.hasActivePreview || effectiveLocked || editorState.snapshot.isReadOnly)
        }
        .accessibilityElement(children: renamingObjectID == object.id ? .contain : .combine)
        .accessibilityLabel("\(object.name), \(kindLabel(for: object))" + (heldBone(object).map { ", attached to \($0.shown)" } ?? ""))
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
        .accessibilityIdentifier("macpoly.sceneTree.object.\(object.name)")
    }

    private func heldBone(_ object: SceneObject) -> (shown: String, exact: String)? {
        object.constraints.last { $0.enabled && $0.kind.attachment != nil }?.kind.attachment.map {
            (editorState.boneAttach.name(of: $0.bone, editorState), editorState.snapshot.boneName($0.bone))
        }
    }

    private func objectFlagButtons(
        object: SceneObject,
        effectiveVis: Bool,
        effectiveRender: Bool,
        effectiveLocked: Bool
    ) -> some View {
        HStack(spacing: 4) {
            Button {
                _ = editorState.commit(.setVisibility(objectIDs: flagged(object), viewportVisible: !object.viewportVisible))
            } label: {
                Image(systemName: object.viewportVisible ? "eye" : "eye.slash")
                    .font(.caption2)
                    .foregroundStyle(effectiveVis ? Color.primary : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(object.viewportVisible ? "Hide while working" : "Show while working")
            .accessibilityLabel("\(object.name) Viewport Visibility")
            .accessibilityValue(object.viewportVisible ? "Visible" : "Hidden")

            Button {
                _ = editorState.commit(.setRenderIncluded(objectIDs: flagged(object), renderVisible: !object.renderVisible))
            } label: {
                Image(systemName: object.renderVisible ? "camera" : "camera.badge.ellipsis")
                    .font(.caption2)
                    .foregroundStyle(effectiveRender ? Color.primary : Color.orange)
            }
            .buttonStyle(.plain)
            .help(object.renderVisible ? "Leave out of final pictures" : "Include in final pictures")
            .accessibilityLabel("\(object.name) Render Inclusion")
            .accessibilityValue(object.renderVisible ? "Included" : "Excluded")

            Button {
                _ = editorState.commit(.setLocked(objectIDs: flagged(object), locked: !object.locked))
            } label: {
                Image(systemName: object.locked ? "lock.fill" : "lock.open")
                    .font(.caption2)
                    .foregroundStyle(effectiveLocked ? Color.orange : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(object.locked ? "Unlock" : "Lock so it cannot be changed")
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
            TextField("Number", text: $componentSearchQuery)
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

    private func iconName(for object: SceneObject) -> String {
        if let volume = object.volume { return volume.kind.symbol }
        if let force = object.forceField { return force.kind.symbol }
        switch object.kind {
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

    private func kindLabel(for object: SceneObject) -> String {
        if let volume = object.volume { return volume.kind.title }
        if object.forceField != nil { return "Force" }
        switch object.kind {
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
