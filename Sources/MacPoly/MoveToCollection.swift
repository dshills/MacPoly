import SwiftUI
import PolyCore

struct CollectionMove: Identifiable {
    let id = UUID()
    let stamp: HistoryRequest
    let objects: [ObjectID]
    let destinations: [Destination]
    let initial: CollectionID

    struct Destination: Identifiable {
        let id: CollectionID
        let path: String
        let locked: Bool
    }

    @MainActor init?(editor: DocumentEditorState, ids: [ObjectID]) {
        let scene = editor.snapshot
        let selected = Set(ids)
        let ordered = scene.objectOrder.filter(selected.contains)
        guard !scene.isReadOnly, !editor.hasActivePreview, editor.selection.mode == .object,
              ordered.count == selected.count, let first = ordered.first, let object = scene.objects[first],
              ordered.allSatisfy({ scene.belongsToSelectedScene($0) }) else { return nil }
        stamp = editor.history.request
        objects = ordered
        initial = object.collectionID
        // A path distinguishes nested collections with the same name.
        let options = scene.collections.values.compactMap { collection -> Destination? in
            guard scene.placementRoot(for: collection.id) != nil else { return nil }
            var path = [collection.name]
            var next = collection.parentID
            var seen: Set<CollectionID> = [collection.id]
            while let parent = next, seen.insert(parent).inserted, let node = scene.collections[parent] {
                path.append(node.name)
                next = node.parentID
            }
            return Destination(id: collection.id, path: path.reversed().joined(separator: " / "),
                               locked: scene.collectionChainLocked(collection.id))
        }
        let occurrences = Dictionary(grouping: options, by: \.path)
        destinations = options.map { item in
            guard (occurrences[item.path]?.count ?? 0) > 1 else { return item }
            return Destination(id: item.id, path: "\(item.path) · \(item.id.uuidString.prefix(8))", locked: item.locked)
        }.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    struct Plan {
        let command: DocumentCommand
        let count: Int
        let visibilityChanges: Int
    }

    func plan(in scene: DocumentSnapshot, destination: CollectionID, newName: String?) throws -> Plan {
        guard let collection = scene.collections[destination], scene.placementRoot(for: destination) != nil,
              !scene.collectionChainLocked(destination) else {
            throw PolyCoreError.invalidOperation("Choose an unlocked collection in this scene.")
        }
        let moving = objects.filter { newName != nil || scene.objects[$0]?.collectionID != destination }
        guard !moving.isEmpty else {
            throw PolyCoreError.invalidOperation("These objects are already in this collection.")
        }
        var commands: [DocumentCommand] = []
        var target = destination
        if let newName {
            let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 256, name.rangeOfCharacter(from: .controlCharacters) == nil else {
                throw PolyCoreError.invalidOperation("Enter a collection name of 1–256 characters.")
            }
            guard !collection.childCollectionIDs.contains(where: { scene.collections[$0]?.name.lowercased() == name.lowercased() }) else {
                throw PolyCoreError.invalidOperation("A collection with this name already exists here.")
            }
            target = CollectionID()
            commands.append(.createCollection(name: name, parentID: destination, id: target))
        }
        var checked = Set<CollectionID>()
        var changed = 0
        for id in moving {
            guard let obj = scene.objects[id], scene.belongsToSelectedScene(id), !scene.effectiveLocked(objectID: id) else {
                throw PolyCoreError.invalidOperation("Select unlocked objects in the active scene.")
            }
            if checked.insert(obj.collectionID).inserted, let layout = scene.sceneLayout {
                // A collection may be shared by several scenes. Never reinterpret
                // local transforms under a different placement or drop membership.
                for other in layout.scenes {
                    func placement(_ collection: CollectionID) -> Transform? {
                        var current: CollectionID? = collection
                        var visited = Set<CollectionID>()
                        while let key = current, visited.insert(key).inserted {
                            if let transform = other.placements[key] { return transform }
                            current = scene.collections[key]?.parentID
                        }
                        return nil
                    }
                    guard placement(obj.collectionID) == placement(destination) else {
                        throw PolyCoreError.invalidOperation("This move changes placement or membership in “\(other.name)”. Choose a collection with the same placement.")
                    }
                }
            }
            if (obj.viewportVisible && scene.collectionChainViewportVisible(destination)) != scene.effectiveViewportVisible(objectID: id)
                || (obj.renderVisible && scene.collectionChainRenderVisible(destination)) != scene.effectiveRenderVisible(objectID: id) {
                changed += 1
            }
        }
        commands.append(.moveObjectToCollection(objectIDs: moving, targetCollectionID: target))
        return Plan(command: .batch(commands: commands, label: "Move to Collection"),
                    count: moving.count, visibilityChanges: changed)
    }
}

extension DocumentEditorState {
    var canMoveSelection: Bool {
        selection.mode == .object && selection.activePlacementID == nil && !selection.selectedObjectIDs.isEmpty
            && !snapshot.isReadOnly && !hasActivePreview
    }

    func beginCollectionMove(_ ids: [ObjectID]? = nil) {
        guard let move = CollectionMove(editor: self, ids: ids ?? selection.selectedObjectIDs) else {
            reportTransientError("Select objects in an editable scene and finish any active preview.")
            return
        }
        collectionMove = move
    }

    func applyCollectionMove(_ move: CollectionMove, destination: CollectionID, newName: String?) throws -> Bool {
        guard move.id == collectionMove?.id, history.request == move.stamp, !hasActivePreview else {
            throw PolyCoreError.invalidOperation("The selection changed. Reopen Move to Collection.")
        }
        return commit(try move.plan(in: snapshot, destination: destination, newName: newName).command)
    }
}

struct CollectionMoveSheet: View {
    @Bindable var editor: DocumentEditorState
    let move: CollectionMove
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: CollectionID?
    @State private var query = ""
    @State private var create = false
    @State private var name = ""
    @State private var failure: String?

    var body: some View {
        let id = chosen ?? move.initial
        let result = Result { try move.plan(in: editor.snapshot, destination: id, newName: create ? name : nil) }
        let rows = move.destinations.filter { query.isEmpty || $0.path.localizedStandardContains(query) }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Move to Collection").font(.title2.weight(.semibold))
                Spacer()
                Text("\(move.objects.count) objects").foregroundStyle(.secondary)
            }
            Toggle("Create a new collection inside the destination", isOn: $create)
                .accessibilityIdentifier("macpoly.move.create")
            if create {
                TextField("New collection name", text: $name).accessibilityIdentifier("macpoly.move.name")
            }
            TextField("Search destination paths", text: $query)
            List(rows) { row in
                Button {
                    chosen = row.id
                } label: {
                    HStack {
                        Image(systemName: row.locked ? "lock" : "folder")
                        Text(row.path).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if row.id == id { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(row.locked).help(row.path)
                .accessibilityAddTraits(row.id == id ? .isSelected : [])
            }
            .frame(height: 174)
            .overlay { if rows.isEmpty { Text("No matching collections").foregroundStyle(.secondary) } }
            if let path = move.destinations.first(where: { $0.id == id })?.path {
                Label(path, systemImage: "folder.fill").lineLimit(2).truncationMode(.middle).help(path)
            }
            if let failure {
                Text(failure).foregroundStyle(.red)
            } else {
                switch result {
                case .failure(let error): Text(error.localizedDescription).foregroundStyle(.secondary)
                case .success(let plan):
                    Text("Move \(plan.count) with their transforms and parent links intact.").foregroundStyle(.secondary)
                    if plan.visibilityChanges > 0 {
                        Text("Viewport or render visibility will change for \(plan.visibilityChanges) objects.").foregroundStyle(.orange)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(create ? "Create & Move" : "Move") {
                    do {
                        if try editor.applyCollectionMove(move, destination: id, newName: create ? name : nil) {
                            dismiss()
                        } else {
                            failure = editor.statusBannerMessage ?? "The scene could not be updated."
                        }
                    } catch { failure = error.localizedDescription }
                }
                .disabled((try? result.get()) == nil || !rows.contains(where: { $0.id == id }))
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("macpoly.move.apply")
            }
        }
        .onChange(of: chosen) { _, _ in failure = nil }
        .onChange(of: name) { _, _ in failure = nil }
        .onChange(of: create) { _, _ in failure = nil }
        .textFieldStyle(.roundedBorder)
        .padding(20).frame(width: 460)
    }
}
