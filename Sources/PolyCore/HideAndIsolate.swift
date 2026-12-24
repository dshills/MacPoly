import Foundation
import simd

/// Hide, reveal and isolate. In Object mode they act on whole objects, in Edit mode on the parts of a mesh.
public enum VisibilityAction: String, CaseIterable, Sendable, Codable {
    case hide = "view.hide"
    case hideOthers = "view.hideOthers"
    case reveal = "view.reveal"
    /// Shows nothing but the selected objects. The same action shows everything again.
    case isolate = "view.isolate"

    public var title: String {
        switch self {
        case .hide: "Hide Selected"
        case .hideOthers: "Hide Unselected"
        case .reveal: "Reveal Hidden"
        case .isolate: "Isolate Selected"
        }
    }

    public var tooltip: String {
        switch self {
        case .hide: "Hide the selected objects, or the selected parts in Edit mode."
        case .hideOthers: "Hide everything that is not selected."
        case .reveal: "Show hidden objects, or hidden mesh parts in Edit mode, and select them."
        case .isolate: "Show only the selected objects, or show everything again."
        }
    }
}

// MARK: - Objects

public extension DocumentSnapshot {
    /// Visible apart from the isolation, which is a way to look at the scene and not a property of it.
    func viewportVisibleIgnoringIsolation(objectID: ObjectID) -> Bool {
        guard let object = objects[objectID], object.viewportVisible else { return false }
        return collectionChainViewportVisible(object.collectionID)
    }

    /// New objects join the isolation, or they would vanish as soon as they are made.
    internal mutating func keepIsolation(from before: DocumentSnapshot) {
        guard var shown = isolatedObjectIDs else { return }
        if before.isolatedObjectIDs != nil { shown.formUnion(objects.keys.filter { before.objects[$0] == nil }) }
        shown = shown.filter { objects[$0] != nil }
        isolatedObjectIDs = shown.isEmpty ? nil : shown
    }

    /// The one undo step for an action on the selection.
    func visibilityCommand(_ action: VisibilityAction, selection: SelectionState) throws -> DocumentCommand {
        if action == .isolate { return try isolationCommand(selection) }
        if selection.mode == .edit { return try partVisibilityCommand(action, selection: selection) }
        guard selection.mode == .object else {
            throw PolyCoreError.invalidOperation("Hide and show face sets in the Sculpt panel.")
        }
        let chosen = selection.selectedObjectIDs.filter { objects[$0] != nil }
        switch action {
        case .hide:
            guard !chosen.isEmpty else { throw PolyCoreError.invalidOperation("Select objects to hide.") }
            return .batch(commands: [.setVisibility(objectIDs: chosen, viewportVisible: false), .selectObjects(ids: [])], label: action.title)
        case .hideOthers:
            guard !chosen.isEmpty else { throw PolyCoreError.invalidOperation("Select the objects to keep.") }
            let kept = Set(chosen), others = objectOrder.filter { !kept.contains($0) && effectiveViewportVisible(objectID: $0) }
            guard !others.isEmpty else { throw PolyCoreError.invalidOperation("Nothing else is visible.") }
            return .batch(commands: [.setVisibility(objectIDs: others, viewportVisible: false), .selectObjects(ids: chosen)], label: action.title)
        case .reveal, .isolate:
            let hidden = objectOrder.filter { objects[$0]?.viewportVisible == false }
            guard !hidden.isEmpty else {
                throw PolyCoreError.invalidOperation(isolatedObjectIDs == nil ? "No objects are hidden."
                    : "No objects are hidden. Choose Isolate Selected again to show everything.")
            }
            // A hidden or locked collection can still keep some of them out of reach.
            var after = self
            for id in hidden { after.objects[id]?.viewportVisible = true }
            let picked = hidden.filter { after.effectiveViewportVisible(objectID: $0) && !after.effectiveLocked(objectID: $0) }
            return .batch(commands: [.setVisibility(objectIDs: hidden, viewportVisible: true), .selectObjects(ids: picked)], label: action.title)
        }
    }

    private func isolationCommand(_ selection: SelectionState) throws -> DocumentCommand {
        if isolatedObjectIDs != nil { return .setIsolation(nil) }
        let chosen = selection.selectedObjectIDs.filter { effectiveViewportVisible(objectID: $0) }
        guard !chosen.isEmpty else { throw PolyCoreError.invalidOperation("Select visible objects to isolate.") }
        return .setIsolation(Set(chosen))
    }

    // MARK: - Parts of a mesh

    private func partVisibilityCommand(_ action: VisibilityAction, selection: SelectionState) throws -> DocumentCommand {
        var next = selection
        next.clearComponentSelection()
        var edited: [(MeshID, MeshHandle)] = []
        // Copies that share a mesh hide and show their parts together.
        var chosen: [MeshID: Set<UInt64>] = [:], done: Set<MeshID> = []
        for id in selection.selectedObjectIDs {
            if let meshID = objects[id]?.kind.meshData?.meshID { chosen[meshID, default: []].formUnion(selection.components(for: id)[selection.domain]) }
        }
        for id in selection.selectedObjectIDs {
            guard let meshID = objects[id]?.kind.meshData?.meshID, let mesh = meshes[meshID],
                  effectiveViewportVisible(objectID: id) else { continue }
            guard !effectiveLocked(objectID: id) else { throw PolyCoreError.objectLocked(id) }
            let picked = chosen[meshID] ?? []
            if action != .reveal && picked.isEmpty { continue }
            guard sculpts[meshID] == nil else {
                throw PolyCoreError.invalidOperation("This mesh has sculpt detail levels. Hide its face sets in Sculpt mode.")
            }
            let isNew = done.insert(meshID).inserted
            switch action {
            case .hide: if isNew { edited.append((meshID, try mesh.hidingParts(picked, in: selection.domain))) }
            case .hideOthers:
                if isNew { edited.append((meshID, try mesh.hidingParts(picked, in: selection.domain, others: true))) }
                next.setComponents(selection.components(for: id), for: id)
            case .reveal, .isolate:
                guard mesh.hasHiddenFaces else { continue }
                var shown = MeshComponentSelection()
                shown[selection.domain] = mesh.hiddenComponents(in: selection.domain)
                shown.active = shown[selection.domain].min()
                next.setComponents(shown, for: id)
                if isNew { edited.append((meshID, try mesh.revealingParts())) }
            }
        }
        guard !edited.isEmpty else {
            throw PolyCoreError.invalidOperation(action == .reveal ? "No parts are hidden." : "Select vertices, edges or faces first.")
        }
        return .batch(commands: edited.map { .replaceMesh(meshID: $0.0, newMesh: $0.1, label: action.title, newSelection: next) },
                      label: action.title)
    }
}

public extension MeshHandle {
    /// What the visible faces use, or nil while nothing is hidden. Loose points and edges leave the view together with
    /// the hidden faces, so they count as hidden too.
    func visibleComponents() -> MeshComponentSelection? {
        let faces = faces
        guard faces.contains(where: { $0.flags & Self.hiddenBit != 0 }) else { return nil }
        let corners = corners
        var result = MeshComponentSelection()
        for face in faces where face.flags & Self.hiddenBit == 0 {
            result.faces.insert(face.id)
            for c in Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount) {
                result.vertices.insert(corners[c].vertexID)
                result.edges.insert(corners[c].edgeID)
            }
        }
        return result
    }

    func hiddenComponents(in domain: ComponentDomain) -> Set<UInt64> {
        guard let shown = visibleComponents() else { return [] }
        return allComponents(in: domain).subtracting(shown[domain])
    }

    internal func allComponents(in domain: ComponentDomain) -> Set<UInt64> {
        switch domain {
        case .vertex: Set(vertices.lazy.map(\.id))
        case .edge: Set(edges.lazy.map(\.id))
        case .face: Set(faces.lazy.map(\.id))
        }
    }

    /// Hiding a point or an edge hides every face that uses it. `others` keeps only the faces whose parts are all picked.
    func hidingParts(_ ids: Set<UInt64>, in domain: ComponentDomain, others: Bool = false) throws -> MeshHandle {
        let corners = corners
        var values = faceSetValues, changed = false, visible = false
        for (i, face) in faces.enumerated() where values[i] & Self.hiddenBit == 0 {
            let range = Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)
            func used(_ corner: Int) -> Bool { ids.contains(domain == .vertex ? corners[corner].vertexID : corners[corner].edgeID) }
            let hides: Bool
            if domain == .face { hides = ids.contains(face.id) != others }
            else { hides = others ? !range.allSatisfy(used) : range.contains(where: used) }
            if hides { values[i] |= Self.hiddenBit; changed = true } else { visible = true }
        }
        guard visible else {
            throw PolyCoreError.invalidOperation(others && domain != .face ? "Select every point or edge of at least one face to keep it."
                : "Keep some faces visible, or hide the whole object in Object mode.")
        }
        guard changed else { throw PolyCoreError.invalidOperation(others ? "Nothing else is visible." : "The selection belongs to no face, so it cannot be hidden.") }
        return try settingFaceSetValues(values)
    }

    func revealingParts() throws -> MeshHandle { try settingFaceSetValues(faceSetValues.map { $0 & Self.faceSetBits }) }

    /// The visible part gives a point its own copy where visible faces only touch in that point. This finds the
    /// point or edge of the whole mesh that a copy stands for.
    func originalComponents(_ ids: Set<UInt64>, in domain: ComponentDomain) -> Set<UInt64> {
        guard domain != .face, !ids.isEmpty, hasHiddenFaces else { return ids }
        let missing = ids.filter { !containsComponent($0, in: domain) }
        guard !missing.isEmpty, let part = try? hidingSculptedFaces() else { return ids }
        var result = ids.subtracting(missing)
        let own = corners, copied = part.corners
        let places = Dictionary(uniqueKeysWithValues: faces.map { ($0.id, Int($0.cornerStart)) })
        for face in part.faces {
            guard let start = places[face.id] else { continue }
            for i in 0..<Int(face.cornerCount) {
                let copy = copied[Int(face.cornerStart) + i], original = own[start + i]
                if missing.contains(domain == .vertex ? copy.vertexID : copy.edgeID) {
                    result.insert(domain == .vertex ? original.vertexID : original.edgeID)
                }
            }
        }
        return result
    }

    /// Checks an edit of this mesh. Hidden faces must still be there and hidden points stay where they were. When the
    /// edit took away every visible face, the rest comes back into view. An edit that `onlyMoves` points can split a
    /// hidden face at the border that no longer lies flat, and all its pieces stay hidden.
    internal func protectingHiddenParts(in edited: MeshHandle, onlyMoves: Bool = false) throws -> MeshHandle {
        guard let shown = visibleComponents() else { return edited }
        let before = Set(faces.lazy.filter { $0.flags & Self.hiddenBit != 0 }.map(\.id))
        guard onlyMoves || before.isSubset(of: edited.faces.lazy.map(\.id)) else {
            throw PolyCoreError.invalidOperation("This would change hidden faces. Reveal them first.")
        }
        // New faces can take the mark over from a hidden neighbour, but only what was hidden stays hidden.
        var result = onlyMoves ? edited : try edited.settingFaceSetValues(zip(edited.faces, edited.faceSetValues).map { face, value in
            before.contains(face.id) ? value | Self.hiddenBit : value & Self.faceSetBits
        })
        let own = vertices
        var places: [UInt64: SIMD3<Double>] = [:]
        for vertex in own where !shown.vertices.contains(vertex.id) { places[vertex.id] = SIMD3(pgVec3d: vertex.position) }
        var moved = false
        let positions = edited.vertices.map { vertex -> SIMD3<Double> in
            let now = SIMD3<Double>(pgVec3d: vertex.position)
            guard let place = places[vertex.id], place != now else { return now }
            moved = true
            return place
        }
        if moved { result = try result.rebuildingWithPositions(positions).get() }
        return before.count == edited.faceCount ? try result.revealingParts() : result
    }
}

public extension SelectionState {
    /// Hidden parts can never be selected, however the selection was made.
    mutating func dropHiddenComponents(in scene: DocumentSnapshot) {
        guard mode == .edit else { return }
        for id in selectedObjectIDs {
            var picked = components(for: id)
            guard !(picked.vertices.isEmpty && picked.edges.isEmpty && picked.faces.isEmpty && picked.corners.isEmpty),
                  let meshID = scene.objects[id]?.kind.meshData?.meshID, scene.sculpts[meshID] == nil,
                  let mesh = scene.meshes[meshID], let shown = mesh.visibleComponents() else { continue }
            let before = picked
            for domain in ComponentDomain.allCases {
                picked[domain] = mesh.originalComponents(picked[domain], in: domain).intersection(shown[domain])
            }
            if !picked.corners.isEmpty {
                let corners = mesh.corners
                var visible = Set<UInt64>()
                for face in mesh.faces where shown.faces.contains(face.id) {
                    for c in Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount) { visible.insert(corners[c].id) }
                }
                picked.corners.formIntersection(visible)
            }
            if let active = picked.active, !picked[domain].contains(active) {
                picked.active = mesh.originalComponents([active], in: domain).first.flatMap { picked[domain].contains($0) ? $0 : nil }
                    ?? picked[domain].min()
            }
            if picked != before { setComponents(picked, for: id) }
        }
    }
}
