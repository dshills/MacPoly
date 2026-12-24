import SwiftUI
import simd
import PolyCore
import PolyEvaluation

/// Capture the evaluated selection once. Changing the sheet controls never writes
/// a preview into the document or samples a different animation frame.
struct ArrangeSelection: Identifiable {
    struct Item {
        let id: ObjectID
        let name: String
        let bounds: BoundingBox3d
        let transform: Transform
        let worldToParent: simd_double4x4
    }

    let id = UUID()
    let stamp: HistoryRequest
    let selection: SelectionState
    let frame: Int
    let items: [Item]

    @MainActor init(editor: DocumentEditorState) throws {
        guard editor.canArrangeObjects else {
            throw PolyCoreError.invalidOperation("Select at least two mesh objects and finish the active edit first.")
        }
        let scene = editor.snapshot
        stamp = editor.history.request
        selection = editor.selection
        frame = editor.currentFrame
        let selected = Set(selection.selectedObjectIDs)
        let ids = scene.objectOrder.filter(selected.contains)
        guard ids.count == selected.count else {
            throw PolyCoreError.invalidOperation("Select objects in the current scene.")
        }

        var driven = Set<ObjectID>()
        for clip in scene.clips.values {
            for target in clip.actionTargets(in: scene) where target.isTransformChannel {
                driven.insert(target.objectID)
            }
        }
        if let animation = scene.propertyAnimation {
            for path in animation.curves.map(\.target) + animation.drivers.map(\.target) {
                switch path.channel {
                case .locationX, .locationY, .locationZ, .scaleX, .scaleY, .scaleZ, .constraintInfluence:
                    driven.insert(ObjectID(path.owner))
                default: break
                }
            }
        }
        for id in ids {
            var ancestor: ObjectID? = id
            var visited = Set<ObjectID>()
            while let node = ancestor {
                guard let object = scene.objects[node], visited.insert(node).inserted else {
                    throw PolyCoreError.invalidOperation("Repair the object hierarchy before arranging this selection.")
                }
                if node != id, selected.contains(node) {
                    throw PolyCoreError.invalidOperation("Select a parent or its child separately to avoid moving a mesh twice.")
                }
                guard !driven.contains(node), !object.constraints.contains(where: \.enabled) else {
                    throw PolyCoreError.invalidOperation("“\(object.name)” has animation or constraints. Arrange static meshes with static parents.")
                }
                ancestor = object.parentID
            }
        }

        let bounds = try Self.evaluateBounds(scene, ids: selected, editor: editor)
        items = try ids.map { id in
            guard let obj = scene.objects[id], let box = bounds[id], box.isValid else {
                throw PolyCoreError.invalidOperation("Every selected mesh needs valid evaluated bounds.")
            }
            // A root's local coordinates are in the scene placement. A nested
            // object's parent matrix already includes the placement exactly once.
            let parent = obj.parentID.map { scene.worldMatrix(objectID: $0) }
                ?? scene.placementTransform(for: obj.collectionID)?.matrix ?? matrix_identity_double4x4
            let inverse = parent.inverse
            guard inverse.isFinite else {
                throw PolyCoreError.invalidOperation("“\(obj.name)” has a non-invertible parent or scene placement.")
            }
            return Item(id: id, name: obj.name, bounds: box, transform: obj.transform, worldToParent: inverse)
        }
    }

    @MainActor func isCurrent(in editor: DocumentEditorState) -> Bool {
        editor.arrangeSelection?.id == id && editor.canArrangeObjects && editor.history.accepts(stamp)
            && editor.selection == selection && editor.currentFrame == frame
    }

    @MainActor fileprivate static func evaluateBounds(
        _ scene: DocumentSnapshot, ids: Set<ObjectID>, editor: DocumentEditorState
    ) throws -> [ObjectID: BoundingBox3d] {
        let packet = editor.evaluator.evaluate(snapshot: scene, clipID: editor.activeClip?.id,
                                               frame: editor.currentFrame, quality: .viewportFull)
        guard !packet.hasBlockingErrors else {
            throw PolyCoreError.invalidOperation("Resolve scene evaluation errors before arranging meshes.")
        }
        var bounds: [ObjectID: BoundingBox3d] = [:]
        // Procedural copies and generated strands can extend beyond the base instance.
        for instance in packet.instances + packet.instanceBatches.map(\.prototype) where ids.contains(instance.objectID) {
            guard instance.worldBounds.isValid, !instance.hasInvalidModifier else {
                throw PolyCoreError.invalidOperation("Check the evaluated geometry of “\(instance.name)”.")
            }
            bounds[instance.objectID] = (bounds[instance.objectID] ?? .empty).union(instance.worldBounds)
        }
        return bounds
    }
}

struct ArrangeObjects {
    enum Mode: String, CaseIterable { case align = "Align", centers = "Even Centers", gaps = "Equal Gaps" }
    enum Edge: String, CaseIterable { case minimum = "Minimum", center = "Center", maximum = "Maximum" }
    enum Reference: String, CaseIterable { case active = "Active Object", selection = "Selection Bounds" }

    var mode = Mode.align
    var axis = Axis3D.x
    var edge = Edge.center
    var reference = Reference.active

    struct Row: Identifiable, Equatable {
        let id: ObjectID
        let name: String
        let originalBounds: BoundingBox3d
        let offset: Double
        let transform: Transform
    }

    struct Preview: Equatable {
        var rows: [Row] = []
        var issue: String?
        var changes: [Row] { rows.filter { $0.offset != 0 } }
    }

    func preview(_ target: ArrangeSelection) -> Preview {
        let i = axis == .x ? 0 : axis == .y ? 1 : 2
        var items = target.items
        var offsets = Array(repeating: 0.0, count: items.count)
        switch mode {
        case .align:
            func coordinate(_ bounds: BoundingBox3d) -> Double {
                switch edge {
                case .minimum: bounds.min[i]
                case .center: bounds.center[i]
                case .maximum: bounds.max[i]
                }
            }
            let referenceBox: BoundingBox3d
            if reference == .active {
                guard let active = items.first(where: { $0.id == target.selection.activeObjectID }) else {
                    return Preview(issue: "Choose an active object or use selection bounds.")
                }
                referenceBox = active.bounds
            } else {
                referenceBox = items.reduce(.empty) { $0.union($1.bounds) }
            }
            offsets = items.map { coordinate(referenceBox) - coordinate($0.bounds) }
        case .centers, .gaps:
            guard items.count >= 3 else { return Preview(issue: "Select at least three meshes to distribute.") }
            // Stable sorting preserves document order for coincident centers.
            items.sort { $0.bounds.center[i] < $1.bounds.center[i] }
            let first = items[0].bounds
            let last = items[items.count - 1].bounds
            let intervals = Double(items.count - 1)
            let inner = 1..<(items.count - 1)
            if mode == .centers {
                let step = (last.center[i] - first.center[i]) / intervals
                for j in inner {
                    offsets[j] = first.center[i] + step * Double(j) - items[j].bounds.center[i]
                }
            } else {
                let widths = inner.reduce(0.0) { $0 + items[$1].bounds.extents[i] }
                let gap = (last.min[i] - first.max[i] - widths) / intervals
                guard gap >= -1e-10 else {
                    return Preview(issue: "Move the outer objects farther apart to fit without overlap.")
                }
                var start = first.max[i] + max(0, gap)
                for j in inner {
                    offsets[j] = start - items[j].bounds.min[i]
                    start += items[j].bounds.extents[i] + max(0, gap)
                }
            }
        }
        var rows: [Row] = []
        for (item, amount) in zip(items, offsets) {
            let offset = abs(amount) < 1e-10 ? 0 : amount
            var transform = item.transform
            transform.translation += item.worldToParent.transformDirection(axis.unitVector * offset)
            guard transform.isValid else { return Preview(issue: "The proposed transform is out of range.") }
            rows.append(Row(id: item.id, name: item.name, originalBounds: item.bounds, offset: offset, transform: transform))
        }
        return Preview(rows: rows, issue: rows.contains { $0.offset != 0 } ? nil : "No positions would change.")
    }
}

extension DocumentEditorState {
    var canArrangeObjects: Bool {
        let ids = selection.selectedObjectIDs
        return !snapshot.isReadOnly && !hasActivePreview && !isPlaying && selection.mode == .object
            && selection.activePlacementID == nil && ids.count >= 2 && Set(ids).count == ids.count
            && ids.allSatisfy { id in
                snapshot.objects[id]?.kind.meshData != nil && snapshot.belongsToSelectedScene(id)
                    && !snapshot.effectiveLocked(objectID: id)
            }
    }

    func beginArrangeObjects() {
        do { arrangeSelection = try ArrangeSelection(editor: self) }
        catch { reportTransientError(error.localizedDescription) }
    }

    func applyArrangeObjects(_ settings: ArrangeObjects, target: ArrangeSelection, preview: ArrangeObjects.Preview) -> Bool {
        guard target.isCurrent(in: self), preview.issue == nil, settings.preview(target) == preview else { return false }
        var trial = snapshot
        var transforms: [ObjectID: Transform] = [:]
        for row in preview.changes {
            trial.objects[row.id]?.transform = row.transform
            transforms[row.id] = row.transform
        }
        // World-dependent modifiers can change a mesh's shape as it moves.
        // Recheck a detached copy and commit only if every predicted bound holds.
        guard let actual = try? ArrangeSelection.evaluateBounds(trial, ids: Set(target.selection.selectedObjectIDs), editor: self) else {
            return false
        }
        for row in preview.rows {
            guard let box = actual[row.id] else { return false }
            let delta = settings.axis.unitVector * row.offset
            guard simd_distance(box.min, row.originalBounds.min + delta) < 1e-7,
                  simd_distance(box.max, row.originalBounds.max + delta) < 1e-7 else { return false }
        }
        guard let move = try? moveCommand(transforms, label: settings.mode == .align ? "Align Objects" : "Distribute Objects") else { return false }
        return commit(move)
    }
}

struct ArrangeObjectsSheet: View {
    @Bindable var editor: DocumentEditorState
    let target: ArrangeSelection
    @Environment(\.dismiss) private var dismiss
    @State private var settings = ArrangeObjects()
    @State private var failed = false

    var body: some View {
        let preview = settings.preview(target)
        let current = target.isCurrent(in: editor)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Align & Distribute").font(.title2.weight(.semibold))
                Spacer()
                Text("\(target.items.count) meshes").foregroundStyle(.secondary)
            }
            Picker("Operation", selection: $settings.mode) {
                ForEach(ArrangeObjects.Mode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .accessibilityIdentifier("macpoly.arrange.operation")

            HStack {
                Picker("World axis", selection: $settings.axis) {
                    ForEach(Axis3D.allCases, id: \.self) { axis in Text(axis.rawValue.uppercased()).tag(axis) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("macpoly.arrange.axis")
                if settings.mode == .align {
                    Picker("Match", selection: $settings.edge) {
                        ForEach(ArrangeObjects.Edge.allCases, id: \.self) { edge in Text(edge.rawValue).tag(edge) }
                    }
                    .pickerStyle(.segmented)
                }
            }
            if settings.mode == .align {
                Picker("Align to", selection: $settings.reference) {
                    ForEach(ArrangeObjects.Reference.allCases, id: \.self) { ref in Text(ref.rawValue).tag(ref) }
                }
                .pickerStyle(.segmented)
            } else {
                Text("The first and last centers along this axis stay fixed.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            HStack {
                Text("Object")
                Spacer()
                Text("World \(settings.axis.rawValue.uppercased()) offset")
            }
            .foregroundStyle(.secondary)
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 12)
            List(preview.rows) { row in
                HStack {
                    Text(verbatim: row.name).lineLimit(1).truncationMode(.middle)
                    if row.id == target.selection.activeObjectID {
                        Text("Active").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(row.offset == 0 ? "Fixed" : editor.snapshot.displayUnit.format(row.offset, maxFractionDigits: 6))
                        .monospacedDigit()
                        .foregroundStyle(row.offset == 0 ? Color.secondary : Color.accentColor)
                }
            }
            .frame(height: 180)
            .accessibilityLabel("World \(settings.axis.rawValue.uppercased()) offsets")
            Group {
                if !current {
                    Text("The scene, selection or frame changed. Reopen Align & Distribute.")
                } else if failed {
                    Text("Evaluated bounds changed. Check modifiers and the current selection.")
                } else {
                    Text(preview.issue ?? (preview.changes.count == 1
                        ? "One object will move."
                        : "\(preview.changes.count) objects will move. Undo restores them together."))
                }
            }
            .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") {
                    if editor.applyArrangeObjects(settings, target: target, preview: preview) { dismiss() }
                    else { failed = true }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!current || preview.issue != nil)
                .accessibilityIdentifier("macpoly.arrange.apply")
            }
        }
        .padding(20)
        .frame(width: 520)
        .onChange(of: preview) { _, _ in failed = false }
    }
}
