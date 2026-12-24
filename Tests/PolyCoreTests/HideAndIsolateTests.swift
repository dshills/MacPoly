import PolyCore
import XCTest
import simd

final class HideAndIsolateTests: XCTestCase {
    private func grid(_ n: Int = 4) -> (scene: DocumentSnapshot, object: ObjectID, mesh: MeshID) {
        var scene = DocumentSnapshot.makeDefault()
        let object = scene.objectOrder.first { scene.objects[$0]?.kind.meshData != nil }!
        let mesh = scene.objects[object]!.kind.meshData!.meshID
        scene.meshes[mesh] = MeshHandle.plane(id: mesh, width: 4, depth: 4, segX: UInt32(n), segZ: UInt32(n))
        return (scene, object, mesh)
    }

    private func editing(_ object: ObjectID, _ domain: ComponentDomain = .face, _ ids: Set<UInt64> = []) -> SelectionState {
        var selection = SelectionState(mode: .edit, domain: domain, selectedObjectIDs: [object], activeObjectID: object)
        var parts = MeshComponentSelection()
        parts[domain] = ids
        parts.active = ids.min()
        selection.setComponents(parts, for: object)
        return selection
    }

    private func run(_ action: VisibilityAction, _ history: TransactionHistory) throws {
        let command = try history.committedSnapshot.visibilityCommand(action, selection: history.currentSelection)
        let result = history.commit(command: command)
        guard case .committed = result else { return XCTFail("\(result)") }
    }

    private func positions(_ mesh: MeshHandle) -> [UInt64: SIMD3<Double>] {
        Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3(pgVec3d: $0.position)) })
    }

    /// Whatever a tool does, hidden faces keep their place and their shape, or the tool says no.
    func testToolsWithAPreviewLeaveHiddenPartsAlone() throws {
        let (scene, object, id) = grid()
        var worked: Set<MeshTool> = []
        for tool in MeshTool.allCases { for domain in tool.domains {
            let history = TransactionHistory(initialSnapshot: scene, initialSelection: editing(object, .face, Set(scene.meshes[id]!.faces.prefix(8).map(\.id))))
            try run(.hide, history)
            let start = history.currentSnapshot, mesh = start.meshes[id]!, shown = try XCTUnwrap(mesh.visibleComponents())
            let hidden = mesh.hiddenComponents(in: .face), fixed = mesh.hiddenComponents(in: .vertex), before = positions(mesh)
            // A tool may start the corners of a face at another one, but not turn the face over.
            func corners(_ mesh: MeshHandle) -> [UInt64: [UInt64]] {
                let all = mesh.corners
                return Dictionary(uniqueKeysWithValues: mesh.faces.filter { hidden.contains($0.id) }.map { face in
                    let loop = all[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)].map(\.vertexID).filter(fixed.contains)
                    let first = loop.firstIndex(of: loop.min()!)!
                    return (face.id, Array(loop[first...] + loop[..<first]))
                })
            }
            for ids in [shown[domain], Set(shown[domain].sorted().prefix(1))] {
                guard let output = try? MeshEditOperation.tool(tool, start.startingValues(tool, for: editing(object, domain, ids)))
                    .prepare(label: tool.title, snapshot: start, selection: editing(object, domain, ids)) else { continue }
                history.updateSelection(editing(object, domain, ids))
                guard history.commit(command: output.command).isCommitted else { continue }
                worked.insert(tool)
                let after = history.currentSnapshot.meshes[id]!, now = positions(after)
                if tool == .collapse, after.faceCount == hidden.count {
                    XCTAssertEqual(after.hiddenFaceCount, 0, "Nothing else is left, so the rest comes back instead of an empty view.")
                } else { XCTAssertEqual(after.hiddenComponents(in: .face), hidden, "\(tool) \(domain)") }
                for face in hidden { XCTAssertGreaterThan(simd_dot(after.faceNormal(faceID: face), mesh.faceNormal(faceID: face)), 0.999, "\(tool) \(domain)") }
                XCTAssertEqual(corners(after), corners(mesh), "\(tool) \(domain)")
                for vertex in fixed { XCTAssertEqual(now[vertex], before[vertex], "\(tool) \(domain)") }
                _ = history.undo()
            }
        } }
        XCTAssertTrue(worked.isSuperset(of: [.pushPull, .shear, .solidifyFaces, .rip]), "\(worked)")
    }

    // MARK: - Objects

    func testHidingAnObjectIsOneUndoStepAndRevealSelectsIt() throws {
        let (scene, object, _) = grid()
        let history = TransactionHistory(initialSnapshot: scene, initialSelection: SelectionState(selectedObjectIDs: [object], activeObjectID: object))
        try run(.hide, history)
        XCTAssertFalse(history.committedSnapshot.effectiveViewportVisible(objectID: object))
        XCTAssertTrue(history.committedSnapshot.effectiveRenderVisible(objectID: object), "Hiding only concerns the view.")
        XCTAssertTrue(history.currentSelection.selectedObjectIDs.isEmpty)
        XCTAssertEqual(history.undoCount, 1)

        try run(.reveal, history)
        XCTAssertTrue(history.committedSnapshot.effectiveViewportVisible(objectID: object))
        XCTAssertEqual(history.currentSelection.selectedObjectIDs, [object])
        XCTAssertThrowsError(try run(.reveal, history))

        _ = history.undo(); _ = history.undo()
        XCTAssertTrue(history.committedSnapshot.effectiveViewportVisible(objectID: object))
        XCTAssertEqual(history.currentSelection.selectedObjectIDs, [object])
    }

    func testHideUnselectedKeepsTheSelection() throws {
        let (scene, object, _) = grid()
        let history = TransactionHistory(initialSnapshot: scene, initialSelection: SelectionState(selectedObjectIDs: [object], activeObjectID: object))
        try run(.hideOthers, history)
        XCTAssertEqual(scene.objectOrder.filter { history.committedSnapshot.effectiveViewportVisible(objectID: $0) }, [object])
        XCTAssertEqual(history.currentSelection.selectedObjectIDs, [object])
        XCTAssertEqual(history.undoCount, 1)
    }

    func testIsolationTogglesTakesNewObjectsInAndIsNotPartOfTheProject() throws {
        let (scene, object, _) = grid()
        let history = TransactionHistory(initialSnapshot: scene, initialSelection: SelectionState(selectedObjectIDs: [object], activeObjectID: object))
        try run(.isolate, history)
        let alone = history.committedSnapshot
        XCTAssertEqual(scene.objectOrder.filter { alone.effectiveViewportVisible(objectID: $0) }, [object])
        XCTAssertEqual(alone.semanticHash(), scene.semanticHash())
        for id in scene.objectOrder {
            XCTAssertEqual(alone.viewportVisibleIgnoringIsolation(objectID: id), scene.effectiveViewportVisible(objectID: id))
            XCTAssertEqual(alone.effectiveRenderVisible(objectID: id), scene.effectiveRenderVisible(objectID: id))
        }

        let added = ObjectID()
        guard case .committed = history.commit(command: .addPrimitive(kind: .cube(size: SIMD3(1, 1, 1)), objectID: added)) else { return XCTFail() }
        XCTAssertTrue(history.committedSnapshot.effectiveViewportVisible(objectID: added))

        try run(.isolate, history)
        XCTAssertNil(history.committedSnapshot.isolatedObjectIDs)
        XCTAssertTrue(history.committedSnapshot.objectOrder.allSatisfy { history.committedSnapshot.effectiveViewportVisible(objectID: $0) })
        _ = history.undo()
        XCTAssertEqual(history.committedSnapshot.isolatedObjectIDs, [object, added])
    }

    func testDeletingTheIsolatedObjectShowsTheSceneAgain() throws {
        let (scene, object, _) = grid()
        let history = TransactionHistory(initialSnapshot: scene, initialSelection: SelectionState(selectedObjectIDs: [object], activeObjectID: object))
        try run(.isolate, history)
        guard case .committed = history.commit(command: .deleteObjects(objectIDs: [object], keepChildren: false)) else { return XCTFail() }
        XCTAssertNil(history.committedSnapshot.isolatedObjectIDs)
    }

    // MARK: - Mesh parts

    func testHiddenFacesCannotBeSelectedAndComeBackSelected() throws {
        let (scene, object, id) = grid()
        let faces = scene.meshes[id]!.faces.map(\.id), hidden = Set(faces.prefix(5))
        let history = TransactionHistory(initialSnapshot: scene, initialSelection: editing(object, .face, hidden))
        try run(.hide, history)
        XCTAssertEqual(history.undoCount, 1)
        XCTAssertEqual(history.currentSelection.mode, .edit)
        XCTAssertEqual(history.currentSelection.totalComponentCount, 0)
        XCTAssertEqual(history.committedSnapshot.meshes[id]!.hiddenComponents(in: .face), hidden)

        history.updateSelection(editing(object, .face, Set(faces)))
        XCTAssertEqual(history.currentSelection.selectedFaceIDs, Set(faces).subtracting(hidden))
        for domain in ComponentDomain.allCases {
            var all = editing(object, domain)
            all.selectAllComponents(in: history.committedSnapshot)
            history.updateSelection(all)
            XCTAssertTrue(history.currentSelection.components(for: object)[domain]
                .isDisjoint(with: history.committedSnapshot.meshes[id]!.hiddenComponents(in: domain)))
            XCTAssertGreaterThan(history.currentSelection.totalComponentCount, 0)
        }

        history.updateSelection(SelectionState(selectedObjectIDs: [object], activeObjectID: object))
        XCTAssertTrue(history.committedSnapshot.meshes[id]!.hasHiddenFaces, "Leaving Edit mode keeps the parts hidden.")
        history.updateSelection(editing(object))
        try run(.reveal, history)
        XCTAssertFalse(history.committedSnapshot.meshes[id]!.hasHiddenFaces)
        XCTAssertEqual(history.currentSelection.selectedFaceIDs, hidden)
    }

    func testHidingPointsAndEdgesHidesTheFacesThatUseThem() throws {
        let mesh = grid().scene.meshes.values.first!
        let corner = mesh.corners[Int(mesh.faces[5].cornerStart)]
        let around = Set(mesh.faces.filter { face in
            (0..<Int(face.cornerCount)).contains { mesh.corners[Int(face.cornerStart) + $0].vertexID == corner.vertexID }
        }.map(\.id))
        XCTAssertEqual(try mesh.hidingParts([corner.vertexID], in: .vertex).hiddenComponents(in: .face), around)
        let beside = try mesh.hidingParts([corner.edgeID], in: .edge).hiddenComponents(in: .face)
        XCTAssertTrue((1...2).contains(beside.count) && beside.contains(mesh.faces[5].id))
        let used = Set((0..<Int(mesh.faces[5].cornerCount)).map { mesh.corners[Int(mesh.faces[5].cornerStart) + $0].vertexID })
        XCTAssertEqual(try mesh.hidingParts(used, in: .vertex, others: true).visibleComponents()?.faces, [mesh.faces[5].id])
        XCTAssertThrowsError(try mesh.hidingParts(Set(mesh.faces.map(\.id)), in: .face))
        XCTAssertThrowsError(try mesh.hidingParts([corner.vertexID], in: .vertex, others: true))
    }

    func testEditsLeaveHiddenPartsAlone() throws {
        let (scene, object, id) = grid(8)
        let mesh = scene.meshes[id]!
        let hidden = Set(mesh.faces.suffix(24).map(\.id)), shown = Set(mesh.faces.map(\.id)).subtracting(hidden)
        var folded = scene
        folded.meshes[id] = try mesh.hidingParts(hidden, in: .face)
        let still = folded.meshes[id]!.hiddenComponents(in: .vertex), before = positions(mesh)
        XCTAssertFalse(still.isEmpty)

        func edit(_ operation: MeshEditOperation, _ selection: SelectionState) throws -> MeshHandle {
            let output = try operation.prepare(label: "Test", snapshot: folded, selection: selection)
            return try DocumentReducer.apply(command: output.command, to: folded, selection: selection).get().snapshot.meshes[id]!
        }
        // A wide soft falloff reaches over the border.
        let near = editing(object, .face, [shown.max()!])
        let moved = try edit(.transform(.init(.move(SIMD3(0, 1, 0)), pivot: .zero, proportionalRadius: 10)), near)
        let after = positions(moved)
        for vertex in still { XCTAssertEqual(after[vertex], before[vertex]) }
        XCTAssertTrue(after.contains { $0.value != before[$0.key] })
        XCTAssertEqual(moved.hiddenComponents(in: .vertex), still)
        XCTAssertGreaterThanOrEqual(moved.hiddenComponents(in: .face).count, hidden.count)

        // Without a selection these act on everything one can see.
        let smooth = positions(try edit(.shrinkFatten(distance: 0.1), editing(object)))
        for vertex in still { XCTAssertEqual(smooth[vertex], before[vertex]) }
        let refined = try edit(.subdivide(cuts: 1), editing(object))
        XCTAssertEqual(refined.hiddenComponents(in: .face), hidden)
        XCTAssertGreaterThan(refined.faceCount, mesh.faceCount)

        XCTAssertThrowsError(try edit(.triangulate, editing(object)))
        XCTAssertThrowsError(try edit(.extrude(distance: 1, individual: false), editing(object, .face, hidden)))
        let extruded = try edit(.extrude(distance: 1, individual: false), near)
        XCTAssertEqual(extruded.hiddenComponents(in: .face), hidden)
    }

    func testDeletingEverythingVisibleBringsTheRestBack() throws {
        let (scene, object, id) = grid()
        let faces = scene.meshes[id]!.faces.map(\.id), hidden = Set(faces.prefix(4))
        var folded = scene
        folded.meshes[id] = try scene.meshes[id]!.hidingParts(hidden, in: .face)
        let selection = editing(object, .face, Set(faces).subtracting(hidden))
        let output = try MeshEditOperation.delete.prepare(label: "Delete", snapshot: folded, selection: selection)
        let left = try DocumentReducer.apply(command: output.command, to: folded, selection: selection).get().snapshot.meshes[id]!
        XCTAssertEqual(Set(left.faces.map(\.id)), hidden)
        XCTAssertFalse(left.hasHiddenFaces)
    }

    /// Two visible faces that touch in one point have two points in the view and one in the mesh.
    func testCopiesOfATouchingPointStandForTheRealPoint() throws {
        let (scene, object, id) = grid(2)
        let mesh = scene.meshes[id]!
        let center = Dictionary(grouping: mesh.corners, by: \.vertexID).first { $0.value.count == 4 }!.key
        let first = mesh.faces[0]
        func points(_ face: Int) -> Set<UInt64> {
            Set((0..<Int(mesh.faces[face].cornerCount)).map { mesh.corners[Int(mesh.faces[face].cornerStart) + $0].vertexID })
        }
        let across = (1..<4).first { points($0).intersection(points(0)) == [center] }!
        var folded = scene
        folded.meshes[id] = try mesh.hidingParts([first.id, mesh.faces[across].id], in: .face, others: true)
        let real = folded.meshes[id]!, part = try real.hidingSculptedFaces()
        let copies = Set(part.vertices.map(\.id)).subtracting(mesh.vertices.map(\.id))
        XCTAssertEqual(copies.count, 1)
        XCTAssertEqual(real.originalComponents(copies, in: .vertex), [center])
        let edges = Set(part.edges.map(\.id))
        XCTAssertTrue(real.originalComponents(edges, in: .edge).isSubset(of: Set(mesh.edges.map(\.id))))
        XCTAssertEqual(real.originalComponents(edges, in: .edge).count, 8)

        let history = TransactionHistory(initialSnapshot: folded, initialSelection: SelectionState())
        history.updateSelection(editing(object, .vertex, copies))
        XCTAssertEqual(history.currentSelection.selectedVertexIDs, [center])
        XCTAssertEqual(history.currentSelection.activeElementID, center)
    }

    func testCopiesThatShareAMeshHideTheirPartsTogether() throws {
        var (scene, object, id) = grid()
        var copy = scene.objects[object]!
        copy = SceneObject(name: "Copy", collectionID: copy.collectionID, kind: copy.kind)
        scene.objects[copy.id] = copy
        scene.objectOrder.append(copy.id)
        scene.collections[copy.collectionID]?.objectIDs.append(copy.id)
        let faces = scene.meshes[id]!.faces.map(\.id)
        for (action, hidden) in [(VisibilityAction.hide, Set(faces[0...1])), (.hideOthers, Set(faces[2...]))] {
            var selection = editing(object, .face, [faces[0]])
            selection.selectedObjectIDs.append(copy.id)
            var parts = MeshComponentSelection()
            parts.faces = [faces[1]]
            selection.setComponents(parts, for: copy.id)
            let history = TransactionHistory(initialSnapshot: scene, initialSelection: selection)
            try run(action, history)
            XCTAssertEqual(history.committedSnapshot.meshes[id]!.hiddenComponents(in: .face), hidden)
        }
    }
}
