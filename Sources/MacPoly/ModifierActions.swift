import AppKit
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import simd

/// Which modifier's area is lit on the mesh, and whether the chooser is open.
@MainActor @Observable
final class ModifierAreas {
    var isChoosing = false
    private(set) var lit: ModifierID?
    private struct Key: Equatable { let modifier: ModifierID; let object: ObjectID; let revision: UInt64; let frame: Int }
    @ObservationIgnored private var ready: (key: Key, surface: WeightSurfaceOverlay?)?
    @ObservationIgnored private var building: Key?

    static let commands: Set<String> = ["modifier.add", "modifier.copyToSelected", "group.add", "group.paint"]

    func run(_ command: String, editor: DocumentEditorState) {
        guard let object = editor.activeObject, let data = object.kind.meshData else { editor.reportTransientError("Select a mesh object first."); return }
        switch command {
        case "modifier.add": isChoosing = true
        case "modifier.copyToSelected": editor.copyModifiers()
        case "group.add":
            let picked = !editor.selectedPoints(of: object.id).isEmpty
            if let id = editor.addGroup(to: object.id), !picked { editor.rig.startArea(id, editor: editor) }
        case "group.paint":
            if editor.rig.stage == .area { editor.rig.stop(editor: editor) }
            else if let id = data.vertexGroups.first?.id ?? editor.addGroup(to: object.id, weights: .empty) { editor.rig.startArea(id, editor: editor) }
        default: break
        }
    }

    func light(_ id: ModifierID?, editor: DocumentEditorState) {
        lit = id
        if id == nil { ready = nil; building = nil }
        editor.onRequestViewportRedraw?()
    }

    /// The colors over the active object, or the last ones while new ones are worked out.
    func surface(in editor: DocumentEditorState) -> WeightSurfaceOverlay? {
        guard let lit, !editor.isPlaying, let object = editor.activeObject,
              object.kind.meshData?.modifiers.contains(where: { $0.id == lit && $0.reach != nil }) == true, let packet = editor.currentPacket else { return nil }
        let key = Key(modifier: lit, object: object.id, revision: editor.snapshot.revision, frame: editor.currentFrame)
        if ready?.key != key, building != key {
            building = key
            let document = editor.snapshot
            Task { [weak self, weak editor] in
                let made = await Task.detached(priority: .userInitiated) { () -> WeightSurfaceOverlay? in
                    guard let area = try? ModifierAreaPreview.make(lit, on: object.id, snapshot: document, packet: packet) else { return nil }
                    let world = packet.worldMatrices[object.id] ?? document.worldMatrix(objectID: object.id)
                    return WeightSurfaceOverlay(positions: area.positions.map { world.transformPoint($0) }, triangles: area.triangles, lift: 0.02,
                                                isMirrored: world.determinant < 0) { Self.color(area.weights[$0]) }
                }.value
                guard let self, let editor, self.building == key else { return }
                self.building = nil
                self.ready = (key, made)
                editor.onRequestViewportRedraw?()
            }
        }
        return ready?.key.modifier == lit && ready?.key.object == object.id ? ready?.surface : nil
    }

    /// Clear where nothing happens, and warm where the modifier works in full.
    nonisolated static func color(_ weight: Float) -> SIMD4<Float> { SIMD4(1, 0.55, 0.12, 0.62 * min(1, max(0, weight))) }
}

extension DocumentEditorState {
    /// Everything selected that has this modifier changes with it. Its area stays with the one object.
    func changeModifier(_ modifier: ModifierSpec, on object: ObjectID, _ edit: (inout ModifierSpec) -> Void) {
        var copy = modifier
        edit(&copy)
        if copy != modifier { sharing.change(.updateModifier(objectID: object, modifier: copy), in: self) }
    }

    /// The points of everything selected on the mesh in Edit mode.
    func selectedPoints(of object: ObjectID) -> Set<UInt64> {
        guard selection.mode == .edit, let mesh = snapshot.objects[object]?.kind.meshData.flatMap({ snapshot.meshes[$0.meshID] }) else { return [] }
        let parts = selection.components(for: object)
        var points = parts.vertices
        if !parts.edges.isEmpty { for edge in mesh.edges where parts.edges.contains(edge.id) { points.formUnion([edge.v0, edge.v1]) } }
        if !parts.faces.isEmpty {
            let corners = mesh.corners
            for face in mesh.faces where parts.faces.contains(face.id) {
                for k in 0..<Int(face.cornerCount) { points.insert(corners[Int(face.cornerStart) + k].vertexID) }
            }
        }
        return points
    }

    func groupName(_ wanted: String, in data: MeshObjectData) -> String {
        let names = Set(data.vertexGroups.map(\.name))
        guard names.contains(wanted) else { return wanted }
        return (2...).lazy.map { "\(wanted) \($0)" }.first { !names.contains($0) }!
    }

    /// Adds a group from the selection, or an empty one to paint. With a modifier, that modifier is limited to it in the same undo step.
    @discardableResult
    func addGroup(to object: ObjectID, name: String = "Group", weights: VertexWeights? = nil, limiting modifier: ModifierSpec? = nil) -> VertexGroupID? {
        guard let data = snapshot.objects[object]?.kind.meshData else { return nil }
        let chosen = weights ?? VertexWeights(Dictionary(uniqueKeysWithValues: selectedPoints(of: object).map { ($0, Float(1)) }))
        let group = VertexGroup(name: groupName(name, in: data), weights: chosen)
        var commands: [DocumentCommand] = [.setVertexGroups(objectID: object, groups: data.vertexGroups + [group])]
        if var modifier {
            modifier.reach = ModifierReach(.group(group.id), inverted: modifier.reach?.inverted ?? false)
            commands.append(.updateModifier(objectID: object, modifier: modifier))
        }
        return commit(.batch(commands: commands, label: modifier == nil ? "Add Group" : "Limit \(modifier!.name)")) ? group.id : nil
    }

    /// Gives the selected points a weight in a group. Zero takes them out.
    func assignSelection(to group: VertexGroupID, of object: ObjectID, weight: Float) {
        guard var groups = snapshot.objects[object]?.kind.meshData?.vertexGroups, let place = groups.firstIndex(where: { $0.id == group }) else { return }
        let points = selectedPoints(of: object)
        guard !points.isEmpty else { reportTransientError("Select points, edges or faces in Edit mode first."); return }
        var weights = Dictionary(uniqueKeysWithValues: zip(groups[place].weights.ids, groups[place].weights.values))
        for id in points { weights[id] = weight }
        groups[place].weights = VertexWeights(weights)
        _ = commit(.setVertexGroups(objectID: object, groups: groups, label: weight > 0 ? "Add to Group" : "Remove from Group"))
    }

    /// Lets the edge of a group fade out, and further each time.
    func softenGroup(_ group: VertexGroupID, of object: ObjectID) {
        guard let data = snapshot.objects[object]?.kind.meshData, let mesh = committedSnapshot.objects[object]?.kind.meshData.flatMap({ committedSnapshot.meshes[$0.meshID] }),
              let place = data.vertexGroups.firstIndex(where: { $0.id == group }) else { return }
        var groups = data.vertexGroups
        groups[place].weights = groups[place].weights.softer(on: mesh)
        _ = commit(.setVertexGroups(objectID: object, groups: groups, label: "Soften Edge"))
    }

    /// Takes a group away. Modifiers and shape keys that it limited work on the whole mesh again, in the same undo step.
    func removeGroup(_ group: VertexGroupID, of object: ObjectID) {
        guard let data = snapshot.objects[object]?.kind.meshData else { return }
        var commands = data.modifiers.filter { $0.reach?.source == .group(group) }.map { modifier -> DocumentCommand in
            var free = modifier
            free.reach = nil
            return .updateModifier(objectID: object, modifier: free)
        }
        if let keys = data.shapeKeys(leaving: group) { commands.append(.setShapeKeys(objectID: object, keys: keys, label: "Remove Group")) }
        commands.append(.setVertexGroups(objectID: object, groups: data.vertexGroups.filter { $0.id != group }))
        _ = commit(.batch(commands: commands, label: "Remove Group"))
    }

    /// Copies one modifier, or the whole stack, from the active object to the others that are selected.
    func copyModifiers(_ one: ModifierID? = nil) {
        guard let source = activeObject else { reportTransientError("Select the objects to copy to, then the one with the modifiers last."); return }
        let targets = snapshot.objectOrder.filter { $0 != source.id && selection.selectedObjectIDs.contains($0) }
        guard !targets.isEmpty else {
            reportTransientError("Hold Shift and select the objects that should get the modifiers. Select “\(source.name)” last.")
            return
        }
        do {
            let copy = try ModifierCopy(from: source.id, modifiers: one.map { [$0] }, to: targets, in: snapshot)
            if let command = copy.command, commit(command) {
                let count = copy.changed.count
                statusBannerMessage = (["Copied to \(count) \(count == 1 ? "object" : "objects")."] + copy.notes).joined(separator: " ")
            } else if copy.command == nil { reportTransientError(copy.notes.joined(separator: " ")) }
        } catch { reportTransientError(error.localizedDescription) }
    }

    /// Asks for a picture and hands over its ID with the command that stores it. A picture is stored once.
    func choosePicture(_ use: @escaping @MainActor (ImageID, [DocumentCommand]) -> Void) {
        let panel = NSOpenPanel()
        panel.title = "Choose a Picture"
        panel.prompt = "Use Picture"
        panel.allowedContentTypes = ReferenceImageFile.types
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { Swift.Result { try ReferenceImageFile.load(from: url) } }.value
            guard let self else { return }
            switch result {
            case .failure(let error): reportTransientError(error.localizedDescription)
            case .success(let image):
                let known = snapshot.images.values.first { $0.sha256 == image.sha256 && !$0.isMissingOrCorrupt }
                use(known?.id ?? image.id, known == nil ? [.addImage(image: image)] : [])
            }
        }
    }

    /// True when the mesh has too few points for a modifier that moves them.
    func isCoarse(for modifier: ModifierSpec, on object: ObjectID) -> Bool {
        guard modifier.kind.shaping?.needsPoints == true, let data = snapshot.objects[object]?.kind.meshData, let mesh = snapshot.meshes[data.meshID],
              let place = data.modifiers.firstIndex(where: { $0.id == modifier.id }) else { return false }
        let finer = data.modifiers[..<place].contains { if case .subdivide = $0.kind { return $0.enabled }; return false }
        return !finer && mesh.vertexCount < 400
    }

    func addDetail(before modifier: ModifierSpec, on object: ObjectID) {
        guard let source = snapshot.objects[object]?.kind.meshData else { return }
        // Only where it is needed: the others may be fine enough already.
        let edits = sharing.objects(in: self).compactMap { id -> DocumentCommand? in
            guard !snapshot.effectiveLocked(objectID: id), let data = snapshot.objects[id]?.kind.meshData, let own = data.counterpart(of: modifier, in: source),
                  isCoarse(for: own, on: id), let place = data.modifiers.firstIndex(where: { $0.id == own.id }) else { return nil }
            let subdivide = ModifierSpec(kind: .subdivide(levels: 5, viewportLevels: nil, preserveBoundaries: true, pinBoundaryCorners: true))
            return .addModifier(objectID: id, modifier: subdivide, index: place)
        }
        guard !edits.isEmpty else { return }
        _ = commit(.batch(commands: edits, label: "Add Detail"))
    }
}

extension ShapingModifier {
    var needsPoints: Bool {
        switch self {
        case .relief, .waves, .span: true
        default: false
        }
    }
}
