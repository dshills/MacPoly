import PolyCore
import SwiftUI
import UniformTypeIdentifiers

/// Rows of the scene list that are being dragged, and where they would go.
@MainActor @Observable
final class SceneListDrag {
    /// Rows stay inside their window, so the pasteboard only says that there are some.
    static let type = UTType(exportedAs: "com.macpoly.scene-rows")
    private static let openAfter = Duration.milliseconds(700)

    @ObservationIgnored private(set) var items: [SceneListItem] = []
    private(set) var place: SceneListPlace?
    /// The rows would go into a new collection.
    private(set) var makesCollection = false
    /// Why they cannot go there.
    private(set) var problem: String?
    @ObservationIgnored private var opening: Task<Void, Never>?

    /// What a row lets go and takes in.
    struct Row {
        let item: SceneListItem
        /// The row right below it, when that one belongs to it and shows.
        var first: SceneListItem?
        var isTop = false
        var isClosed = false
        /// Where its line starts, so that the level shows.
        var indent: CGFloat = 0
    }

    static func mayArrange(_ editor: DocumentEditorState) -> Bool {
        editor.selection.mode == .object && !editor.hasActivePreview && !editor.snapshot.isReadOnly
    }

    /// A selected row takes the whole selection along, in the order of the list.
    static func items(from item: SceneListItem, rows: [SceneTreeIndex.Row], selected: [ObjectID]) -> [SceneListItem] {
        guard case .object(let id) = item, selected.contains(id) else { return [item] }
        let chosen = Set(selected.map(SceneListItem.object))
        return rows.map(\.id).filter(chosen.contains)
    }

    /// The row right below each open branch.
    static func firstBelow(_ rows: [SceneTreeIndex.Row]) -> [SceneListItem: SceneListItem] {
        var found: [SceneListItem: SceneListItem] = [:]
        for (row, next) in zip(rows, rows.dropFirst()) where next.depth > row.depth { found[row.id] = next.id }
        return found
    }

    func begin(_ items: [SceneListItem]) -> NSItemProvider {
        clear()
        self.items = items
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: Self.type.identifier, visibility: .ownProcess) { done in done(Data(), nil); return nil }
        return provider
    }

    /// The upper and lower edge of a row put things beside it, the middle puts them inside.
    func place(over row: Row, at y: CGFloat, height: CGFloat) -> SceneListPlace {
        let part = y / max(height, 1)
        guard !row.isTop else { return .inside(row.item) }
        // A collection does not fit under an object.
        var beside = 0.27
        if case .object = row.item, items.contains(where: { if case .collection = $0 { true } else { false } }) { beside = 0.5 }
        if part < beside { return .before(row.item) }
        guard part >= 1 - beside else { return .inside(row.item) }
        return row.first.map { .before($0) } ?? .after(row.item)
    }

    func move(over row: Row, at y: CGFloat, height: CGFloat, in editor: DocumentEditorState, open: @escaping @MainActor () -> Void) {
        let next = place(over: row, at: y, height: height)
        guard next != place || makesCollection else { return }
        opening?.cancel()
        (place, makesCollection, problem) = (next, false, nil)
        do { _ = try editor.snapshot.arranging(items, at: next) } catch { problem = error.localizedDescription }
        guard row.isClosed, case .inside = next else { return }
        opening = Task {
            guard (try? await Task.sleep(for: Self.openAfter)) != nil, place == next else { return }
            open()
        }
    }

    func moveOverNewCollection() {
        opening?.cancel()
        (place, makesCollection, problem) = (nil, true, nil)
    }

    /// The pointer left a row. It may be over the next one already.
    func leave(_ item: SceneListItem?, first: SceneListItem? = nil) {
        if item == nil ? makesCollection : place.map({ $0.target == item || $0.target == first }) ?? false { stop() }
    }

    private func stop() {
        opening?.cancel()
        (place, makesCollection, problem) = (nil, false, nil)
    }

    private func clear() { stop(); items = [] }

    @discardableResult
    func drop(in editor: DocumentEditorState) -> Bool {
        defer { clear() }
        guard let place, !items.isEmpty else { return false }
        return Self.arrange(items, at: place, in: editor)
    }

    /// Nothing to change makes no undo step.
    @discardableResult
    static func arrange(_ items: [SceneListItem], at place: SceneListPlace, in editor: DocumentEditorState) -> Bool {
        do {
            guard try editor.snapshot.arranging(items, at: place) != editor.snapshot else { return false }
            return editor.commit(.arrangeScene(items: items, place: place))
        } catch {
            editor.reportTransientError(error.localizedDescription)
            return false
        }
    }

    /// Puts the rows into a new collection where the first of them is, as one undo step. Gives back the collection.
    func dropIntoNewCollection(in editor: DocumentEditorState) -> CollectionID? {
        defer { clear() }
        return Self.group(items, in: editor)
    }

    static func group(_ items: [SceneListItem], in editor: DocumentEditorState) -> CollectionID? {
        let scene = editor.snapshot
        let home: CollectionID? = switch items.first {
        case .object(let id): scene.objects[id]?.collectionID
        case .collection(let id): scene.collections[id]?.parentID
        case nil: nil
        }
        guard let home else { return nil }
        let id = CollectionID(), names = Set(scene.collections.values.map(\.name))
        var number = scene.collections.count + 1
        while names.contains("Collection \(number)") { number += 1 }
        let edits: [DocumentCommand] = [.createCollection(name: "Collection \(number)", parentID: home, id: id), .arrangeScene(items: items, place: .inside(.collection(id)))]
        return editor.commit(.batch(commands: edits, label: "Group into Collection")) ? id : nil
    }

    /// The place one step up or down among the rows beside it. Nil at the end.
    static func step(_ item: SceneListItem, up: Bool, in scene: DocumentSnapshot) -> SceneListPlace? {
        var beside: [SceneListItem]
        switch item {
        case .collection(let id):
            beside = (scene.collections[id]?.parentID).flatMap { scene.collections[$0]?.childCollectionIDs.map(SceneListItem.collection) } ?? []
        case .object(let id):
            guard let object = scene.objects[id] else { return nil }
            if let parent = scene.listParent(of: id) {
                beside = scene.childObjectIDs(of: parent).filter { scene.objects[$0]?.collectionID == object.collectionID }.map(SceneListItem.object)
            } else {
                beside = (scene.collections[object.collectionID]?.objectIDs ?? []).filter { scene.listParent(of: $0) == nil }.map(SceneListItem.object)
            }
        }
        guard let index = beside.firstIndex(of: item), beside.indices.contains(index + (up ? -1 : 1)) else { return nil }
        return up ? .before(beside[index - 1]) : .after(beside[index + 1])
    }

    /// Says what letting go does.
    func hint(in scene: DocumentSnapshot) -> String? {
        if let problem { return problem }
        func name(_ item: SceneListItem) -> String {
            switch item {
            case .object(let id): scene.objects[id]?.name ?? ""
            case .collection(let id): scene.collections[id]?.name ?? ""
            }
        }
        let what = items.count == 1 ? "“\(name(items[0]))”" : "\(items.count) rows"
        if makesCollection { return "Put \(what) into a new collection" }
        return switch place {
        case .inside(.object(let id)): "Make “\(name(.object(id)))” the parent of \(what)"
        case .inside(.collection(let id)): "Put \(what) into “\(name(.collection(id)))”"
        case .before(let item): "Put \(what) before “\(name(item))”"
        case .after(let item): "Put \(what) after “\(name(item))”"
        case nil: nil
        }
    }

    #if DEBUG
    /// For pictures of the interface.
    func show(_ items: [SceneListItem], at place: SceneListPlace, in scene: DocumentSnapshot) {
        (self.items, self.place, problem) = (items, place, nil)
        do { _ = try scene.arranging(items, at: place) } catch { problem = error.localizedDescription }
    }
    #endif
}

/// Lets a row be dragged and take others in.
struct SceneListRowDrag: ViewModifier {
    let editor: DocumentEditorState
    let drag: SceneListDrag
    let row: SceneListDrag.Row
    let title: String
    let symbol: String
    let canMove: Bool
    /// Called when the drag starts.
    let items: () -> [SceneListItem]
    let open: @MainActor () -> Void
    @State private var height: CGFloat = 26
    @Environment(\.studioColors) private var colors

    func body(content: Content) -> some View {
        Group {
            if canMove {
                content.onDrag { drag.begin(items()) } preview: {
                    let count = items().count
                    Label(count > 1 ? "\(count) rows" : title, systemImage: count > 1 ? "square.stack" : symbol)
                        .font(.system(size: 12, weight: .medium)).padding(.horizontal, 10).padding(.vertical, 5)
                        .background(.regularMaterial, in: Capsule())
                }
            } else { content }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .overlay { marker }
        .onDrop(of: [SceneListDrag.type], delegate: Drop(editor: editor, drag: drag, row: row, height: height, open: open))
    }

    @ViewBuilder private var marker: some View {
        let color = drag.problem == nil ? colors.accent : Color.orange
        switch drag.place {
        case .inside(row.item):
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(color.opacity(0.16))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(color, lineWidth: 1.5)).allowsHitTesting(false)
        case .before(row.item): line(color, .top)
        case .after(row.item): line(color, .bottom)
        default: EmptyView()
        }
    }

    private func line(_ color: Color, _ edge: VerticalAlignment) -> some View {
        HStack(spacing: 0) {
            Circle().strokeBorder(color, lineWidth: 2).frame(width: 8, height: 8)
            Rectangle().fill(color).frame(height: 2)
        }
        .frame(maxHeight: .infinity, alignment: Alignment(horizontal: .leading, vertical: edge))
        .padding(.leading, row.indent)
        .offset(y: edge == .top ? -5 : 5)
        .allowsHitTesting(false)
    }

    private struct Drop: DropDelegate {
        let editor: DocumentEditorState
        let drag: SceneListDrag
        let row: SceneListDrag.Row
        let height: CGFloat
        let open: @MainActor () -> Void

        func validateDrop(info: DropInfo) -> Bool { !drag.items.isEmpty && SceneListDrag.mayArrange(editor) }
        func dropEntered(info: DropInfo) { update(info) }
        func dropUpdated(info: DropInfo) -> DropProposal? {
            update(info)
            return DropProposal(operation: drag.problem == nil ? .move : .forbidden)
        }
        func dropExited(info: DropInfo) { drag.leave(row.item, first: row.first) }
        func performDrop(info: DropInfo) -> Bool { drag.drop(in: editor) }
        private func update(_ info: DropInfo) { drag.move(over: row, at: info.location.y, height: height, in: editor, open: open) }
    }
}

/// Takes rows on the New Collection button.
struct SceneListGroupDrop: DropDelegate {
    let editor: DocumentEditorState
    let drag: SceneListDrag
    let done: @MainActor (CollectionID) -> Void

    func validateDrop(info: DropInfo) -> Bool { !drag.items.isEmpty && SceneListDrag.mayArrange(editor) }
    func dropEntered(info: DropInfo) { drag.moveOverNewCollection() }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func dropExited(info: DropInfo) { drag.leave(nil) }
    func performDrop(info: DropInfo) -> Bool {
        guard let id = drag.dropIntoNewCollection(in: editor) else { return false }
        done(id)
        return true
    }
}

/// Says at the bottom of the list what letting go does.
struct SceneListDragHint: View {
    let drag: SceneListDrag
    let scene: DocumentSnapshot

    var body: some View {
        if let text = drag.hint(in: scene) {
            Label(text, systemImage: drag.problem == nil ? "arrow.turn.down.right" : "nosign")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(drag.problem == nil ? Color.primary : Color.orange)
                .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 11).padding(.vertical, 7)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(8)
                .allowsHitTesting(false)
                .accessibilityIdentifier("macpoly.sceneTree.dragHint")
        }
    }
}
