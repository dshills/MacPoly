import XCTest
import simd
@testable import PolyCore

final class LastActionTests: XCTestCase {
    private func cube() -> (DocumentSnapshot, ObjectID, MeshID) {
        var scene = DocumentSnapshot.makeDefault()
        let mesh = MeshHandle.cube(size: SIMD3(repeating: 2)), id = MeshID()
        let object = SceneObject(name: "Box", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: id)))
        scene.meshes[id] = mesh
        scene.meshNames[id] = "Box"
        scene.objects[object.id] = object
        scene.objectOrder.append(object.id)
        scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        return (scene, object.id, id)
    }

    private func editing(_ object: ObjectID, _ domain: ComponentDomain, _ ids: Set<UInt64>) -> SelectionState {
        var result = SelectionState(mode: .edit, domain: domain, selectedObjectIDs: [object], activeObjectID: object)
        var parts = MeshComponentSelection()
        parts[domain] = ids
        result.setComponents(parts, for: object)
        return result
    }

    private func run(_ action: LastAction, _ history: TransactionHistory) throws {
        let command = try action.command(in: history.currentSnapshot, selection: history.currentSelection)
        let result = history.commit(command: command)
        XCTAssertTrue(result.isCommitted, "\(result)")
    }

    private func adjust(_ action: LastAction, _ history: TransactionHistory, _ changes: [String: Double]) throws -> LastAction {
        var next = action
        for (id, value) in changes { next = try next.setting(id, to: value) }
        let result = history.replaceNewestStep(try XCTUnwrap(history.newestStep)) { try next.command(in: $0, selection: $1) }
        XCTAssertTrue(result.isCommitted, "\(result)")
        return next
    }

    func testABevelIsCorrectedWithinOneStep() throws {
        let (scene, object, id) = cube()
        let edge = scene.meshes[id]!.edges[0].id
        let history = TransactionHistory(initialSnapshot: scene, initialSelection: editing(object, .edge, [edge]))
        var action = try LastAction(.bevel(width: 0.1, segments: 1), label: "Bevel Edges")
        try run(action, history)
        let first = history.currentSnapshot.meshes[id]!
        action = try adjust(action, history, ["width": 0.4, "segments": 3])
        XCTAssertEqual(history.undoCount, 1)
        XCTAssertEqual(action.fields.map(\.value), [0.4, 3, 0.5, 0], "width, steps, profile and corner")

        // The same as having used the right values at once.
        let direct = TransactionHistory(initialSnapshot: scene, initialSelection: editing(object, .edge, [edge]))
        try run(try LastAction(.bevel(width: 0.4, segments: 3), label: "Bevel Edges"), direct)
        XCTAssertEqual(history.currentSnapshot.meshes[id], direct.currentSnapshot.meshes[id])
        XCTAssertNotEqual(history.currentSnapshot.meshes[id], first)
        XCTAssertEqual(history.currentSelection, direct.currentSelection)

        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.meshes[id], scene.meshes[id])
        XCTAssertEqual(history.currentSelection.components(for: object).edges, [edge])
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.meshes[id], direct.currentSnapshot.meshes[id])
    }

    func testAFailedAdjustmentChangesNothing() throws {
        let (scene, object, id) = cube()
        let history = TransactionHistory(initialSnapshot: scene, initialSelection: editing(object, .edge, [scene.meshes[id]!.edges[0].id]))
        let action = try LastAction(.bevel(width: 0.1, segments: 1), label: "Bevel Edges")
        try run(action, history)
        let before = history.currentSnapshot
        let wide = try action.setting("width", to: 50)
        let result = history.replaceNewestStep(history.newestStep!) { try wide.command(in: $0, selection: $1) }
        XCTAssertFalse(result.isCommitted)
        XCTAssertEqual(history.currentSnapshot, before)
        XCTAssertEqual(history.undoCount, 1)
        XCTAssertThrowsError(try action.setting("wdith", to: 1)) { XCTAssertTrue($0.localizedDescription.contains("width")) }
        XCTAssertThrowsError(try action.setting("width", to: .nan))
    }

    func testOnlyTheNewestStepCanBeAdjusted() throws {
        let (scene, object, id) = cube()
        let history = TransactionHistory(initialSnapshot: scene, initialSelection: editing(object, .edge, [scene.meshes[id]!.edges[0].id]))
        let action = try LastAction(.bevel(width: 0.1, segments: 1), label: "Bevel Edges")
        try run(action, history)
        let step = try XCTUnwrap(history.newestStep)
        history.updateSelection(.init(selectedObjectIDs: [object], activeObjectID: object))
        XCTAssertEqual(history.newestStep, step, "selecting is not a step")
        let changed = try adjust(action, history, ["width": 0.3])
        XCTAssertEqual(history.currentSelection.mode, .object, "the mode stays as the person set it")
        let now = try XCTUnwrap(history.newestStep)
        XCTAssertTrue(history.commit(command: .renameObject(objectID: object, newName: "Other")).isCommitted)
        XCTAssertFalse(history.replaceNewestStep(now) { try changed.command(in: $0, selection: $1) }.isCommitted)
        _ = try history.undo().get()
        XCTAssertNil(history.newestStep, "adjusting now would lose what can be redone")
        XCTAssertEqual(history.stepLabels.undo.count, 1)
        XCTAssertEqual(history.stepLabels.redo.count, 1)
    }

    func testAnAgentsStepStaysTheAgentsAndJoinedEditsCannotBeCorrected() throws {
        let history = TransactionHistory(initialSnapshot: cube().0)
        let first = DocumentCommand.addPrimitive(kind: .cube())
        XCTAssertTrue(history.commit(command: first).isCommitted)
        history.creditLastStep(to: "Claude", label: "Claude: Add Crate", joiningPrevious: false)
        let step = try XCTUnwrap(history.newestStep)
        let action = try adjust(try XCTUnwrap(LastAction(first)), history, ["positionX": 2])
        XCTAssertEqual(history.undoAuthor, "Claude")
        XCTAssertEqual(history.undoLabel, "Claude: Add Crate")
        XCTAssertNotEqual(history.newestStep, step)

        // A second edit of the same call joins the step, so the values of the first no longer describe it.
        let single = try XCTUnwrap(history.newestStep)
        XCTAssertTrue(history.commit(command: .addPrimitive(kind: .cone())).isCommitted)
        history.creditLastStep(to: "Claude", label: "Claude: Build", joiningPrevious: true)
        XCTAssertEqual(history.undoCount, 1)
        XCTAssertFalse(history.replaceNewestStep(single) { try action.command(in: $0, selection: $1) }.isCommitted)

        XCTAssertTrue(history.commit(command: .addPrimitive(kind: .torus())).isCommitted)
        _ = try history.undo().get()
        XCTAssertEqual(history.stepAuthors.undo, ["Claude"])
        XCTAssertEqual(history.stepAuthors.redo, [nil])
    }

    func testAStandingPrimitiveStaysOnTheGround() throws {
        let history = TransactionHistory(initialSnapshot: cube().0)
        let kind = PrimitiveKind.cylinder(), low = try kind.makeMesh(id: MeshID()).bounds.min.y
        let command = DocumentCommand.addPrimitive(kind: kind, transform: Transform(translation: SIMD3(3, -low, 0)))
        XCTAssertTrue(history.commit(command: command).isCommitted)
        let id = try XCTUnwrap(history.currentSelection.activeObjectID)
        func bottom() throws -> Double {
            let object = try XCTUnwrap(history.currentSnapshot.objects[id])
            return history.currentSnapshot.meshes[object.kind.meshData!.meshID]!.bounds.min.y + object.transform.translation.y
        }
        let taller = try adjust(try XCTUnwrap(LastAction(command)), history, ["height": 5])
        XCTAssertEqual(try bottom(), 0, accuracy: 1e-9)
        XCTAssertEqual(history.currentSnapshot.objects[id]?.transform.translation.x, 3)
        // Lifted on purpose, it stays where it was put.
        let lifted = try adjust(taller, history, ["positionY": 4])
        _ = try adjust(lifted, history, ["height": 1])
        XCTAssertEqual(history.currentSnapshot.objects[id]?.transform.translation.y, 4)
    }

    func testAnAddedPrimitiveKeepsItsIdentityWhileItIsAdjusted() throws {
        let history = TransactionHistory(initialSnapshot: cube().0)
        let command = DocumentCommand.addPrimitive(kind: .cylinder())
        XCTAssertTrue(history.commit(command: command).isCommitted)
        let id = try XCTUnwrap(history.currentSelection.activeObjectID)
        let action = try adjust(try XCTUnwrap(LastAction(command)), history, ["radius": 3, "segments": 8, "positionY": 2])
        XCTAssertEqual(history.currentSelection.activeObjectID, id)
        let object = try XCTUnwrap(history.currentSnapshot.objects[id])
        XCTAssertEqual(object.transform.translation.y, 2)
        XCTAssertEqual(history.currentSnapshot.meshes[object.kind.meshData!.meshID]!.vertices.count, 16)
        XCTAssertEqual(history.undoCount, 1)

        let another = try action.again(selection: history.currentSelection)
        try run(another, history)
        XCTAssertEqual(history.undoCount, 2)
        XCTAssertNotEqual(history.currentSelection.activeObjectID, id)
        let copy = try XCTUnwrap(history.currentSnapshot.objects[history.currentSelection.activeObjectID!])
        XCTAssertEqual(copy.transform.translation.x, 6.6, accuracy: 1e-9)
    }

    func testEveryShapeKeepsStandingAndRepeats() throws {
        let shapes: [GeneratedShape] = [.roundedBox(), .gear(), .spring(), .column(), .staircase(), .tree(), .terrain()]
        for shape in shapes {
            let history = TransactionHistory(initialSnapshot: cube().0)
            let meshID = MeshID(), bark = MaterialResource(name: "Bark")
            let object = SceneObject(name: "Shape", collectionID: history.currentSnapshot.rootCollectionID,
                                     transform: Transform(translation: SIMD3(0, shape.restHeight, 0)),
                                     kind: .mesh(.init(meshID: meshID, materialSlots: [bark.id])))
            let command = DocumentCommand.batch(commands: [.createMaterial(material: bark),
                .addObject(object: object, mesh: try shape.makeMesh(id: meshID), meshName: "Shape")], label: "Add Shape")
            XCTAssertTrue(history.commit(command: command).isCommitted)
            var action = try XCTUnwrap(LastAction(command, shape: shape))
            for field in shape.fields {
                let other = field.value == field.range.upperBound ? field.range.lowerBound : min(field.range.upperBound, field.value + 1)
                let changed = shape.setting(field.id, other)
                XCTAssertNotEqual(changed, shape, "\(shape) ignores \(field.id)")
                XCTAssertEqual(changed.fields.first { $0.id == field.id }?.value, other)
            }
            if case .roundedBox = shape {
                action = try adjust(action, history, ["height": 4])
                XCTAssertEqual(history.currentSnapshot.objects[object.id]?.transform.translation.y, 2)
            } else { action = try adjust(action, history, ["positionZ": 1]) }
            try run(try action.again(selection: history.currentSelection), history)
            XCTAssertEqual(history.currentSnapshot.objects.values.filter { $0.name.hasPrefix("Shape") }.count, 2)
            XCTAssertEqual(history.currentSnapshot.materials.values.filter { $0.name == "Bark" }.count, 1)
        }
    }

    func testEveryValueOfAMeshToolChangesTheTool() throws {
        let tools: [MeshEditOperation] = [
            .transform(.init(.move(SIMD3(1, 2, 3)), pivot: .zero, proportionalRadius: 2)), .transform(.init(.rotate(degrees: 5, axis: SIMD3(0, 1, 0)), pivot: .zero)),
            .transform(.init(.scale(SIMD3(1, 2, 3)), pivot: .zero)), .extrudeEdges(worldDelta: .zero), .vertexSlide(factor: 0.2, neighborIndex: 0),
            .extrude(distance: 1), .inset(thickness: 0.1, depth: 0), .bevel(width: 0.1, segments: 2), .loopCut(count: 1, slide: 0),
            .knife(firstFraction: 0.5, secondFraction: 0.5), .slide(factor: 0.2), .gridFill(), .bridge(twist: 0), .merge(toActive: false),
            .weld(distance: 0.1), .poke(offset: 0), .subdivide(cuts: 1), .spin(axis: .y, degrees: 90, steps: 4), .shrinkFatten(distance: 0.1),
            .smooth(factor: 0.5, iterations: 2), .sphere(factor: 0.5), .edgeCrease(0.5), .mergeFaces(.init(.dissolveFaces)),
        ] + MeshTool.allCases.filter { !$0.parameters.isEmpty }.map { .tool($0) }
        for tool in tools {
            XCTAssertFalse(tool.actionFields.isEmpty, "\(tool)")
            XCTAssertEqual(Set(tool.actionFields.map(\.id)).count, tool.actionFields.count)
            for field in tool.actionFields {
                let other: Double = switch field.kind {
                case .count, .toggle, .choice: field.value + 1 <= field.range.upperBound ? field.value + 1 : field.value - 1
                default: (field.value + min(field.range.upperBound, field.value + 1)) / 2
                }
                let changed = tool.settingActionField(field.id, other)
                for now in changed.actionFields {
                    let expected = now.id == field.id ? other : tool.actionFields.first { $0.id == now.id }!.value
                    XCTAssertEqual(now.value, expected, accuracy: 1e-6, "\(tool) \(field.id)")
                }
            }
        }
    }

    func testAToolWithAPreviewIsAdjustedAndRepeated() throws {
        let (scene, object, id) = cube()
        let mesh = scene.meshes[id]!, top = mesh.faces.map(\.id).max { mesh.faceNormal(faceID: $0).y < mesh.faceNormal(faceID: $1).y }!
        let history = TransactionHistory(initialSnapshot: scene, initialSelection: editing(object, .face, [top]))
        var action = try LastAction(.tool(.solidifyFaces, .init(["thickness": 0.2])), label: "Solidify Faces")
        try run(action, history)
        action = try adjust(action, history, ["thickness": 0.5])
        XCTAssertEqual(history.undoCount, 1)
        let direct = TransactionHistory(initialSnapshot: scene, initialSelection: editing(object, .face, [top]))
        try run(try LastAction(.tool(.solidifyFaces, .init(["thickness": 0.5])), label: "Solidify Faces"), direct)
        XCTAssertEqual(history.currentSnapshot.meshes[id], direct.currentSnapshot.meshes[id])

        let bevel = TransactionHistory(initialSnapshot: scene, initialSelection: editing(object, .vertex, [mesh.vertices[0].id]))
        let points = try LastAction(.tool(.bevelVertices, .init(["width": 0.2])), label: "Bevel Points")
        try run(points, bevel)
        XCTAssertEqual(bevel.currentSnapshot.meshes[id]!.faceCount, 7)
        bevel.updateSelection(editing(object, .vertex, [mesh.vertices[6].id]))
        try run(try points.again(selection: bevel.currentSelection), bevel)
        XCTAssertEqual(bevel.currentSnapshot.meshes[id]!.faceCount, 8)
        XCTAssertEqual(bevel.undoCount, 2)
    }

    func testNewShapesCanBeAdjusted() throws {
        for (kind, change, count) in [(PrimitiveKind.circle(), ["segments": 8.0], 8), (.geoSphere(), ["detail": 1.0], 12)] {
            let history = TransactionHistory(initialSnapshot: cube().0), command = DocumentCommand.addPrimitive(kind: kind)
            XCTAssertTrue(history.commit(command: command).isCommitted)
            _ = try adjust(try XCTUnwrap(LastAction(command)), history, change)
            let object = try XCTUnwrap(history.currentSelection.activeObjectID.flatMap { history.currentSnapshot.objects[$0] })
            XCTAssertEqual(history.currentSnapshot.meshes[object.kind.meshData!.meshID]!.vertices.count, count)
            XCTAssertEqual(history.undoCount, 1)
        }
    }

    func testAnAxisLockAndTypedNumberBecomePlainValues() throws {
        let (scene, object, id) = cube()
        let request = MeshEditTransform(.move(.zero), pivot: .zero, constraint: .axis(.y), numericOverride: 0.5)
        let action = try LastAction(.transform(request), label: "Move")
        XCTAssertEqual(action.fields.map(\.value), [0, 0.5, 0])
        let selection = editing(object, .vertex, [scene.meshes[id]!.vertices[0].id])
        let plain = try MeshEditOperation.transform(request).prepare(label: "Move", snapshot: scene, selection: selection)
        let kept = try action.command(in: scene, selection: selection)
        let a = try DocumentReducer.apply(command: plain.command, to: scene, selection: selection).get().snapshot
        let b = try DocumentReducer.apply(command: kept, to: scene, selection: selection).get().snapshot
        XCTAssertEqual(a.meshes[id], b.meshes[id])
    }

    func testAWholeObjectToolWorksFromObjectModeAndRepeats() throws {
        let (scene, object, id) = cube()
        let history = TransactionHistory(initialSnapshot: scene, initialSelection: .init(selectedObjectIDs: [object], activeObjectID: object))
        let action = try LastAction(.subdivide(cuts: 1), label: "Subdivide Faces", wholeObject: true)
        try run(action, history)
        XCTAssertEqual(history.currentSnapshot.meshes[id]!.faceCount, 24)
        XCTAssertEqual(history.currentSelection.mode, .object)
        _ = try adjust(action, history, ["cuts": 2])
        XCTAssertEqual(history.currentSnapshot.meshes[id]!.faceCount, 54)
        try run(try action.again(selection: history.currentSelection), history)
        XCTAssertEqual(history.currentSnapshot.meshes[id]!.faceCount, 216)
        XCTAssertThrowsError(try action.again(selection: editing(object, .face, [])))
    }

    func testRepeatingADuplicateMakesARow() throws {
        let (scene, object, _) = cube()
        let history = TransactionHistory(initialSnapshot: scene, initialSelection: .init(selectedObjectIDs: [object], activeObjectID: object))
        let command = DocumentCommand.duplicateObjects(objectIDs: [object], linked: true, offset: SIMD3(3, 0, 0))
        XCTAssertTrue(history.commit(command: command).isCommitted)
        var action = try XCTUnwrap(LastAction(command))
        action = try adjust(action, history, ["moveX": 4])
        for _ in 0..<2 {
            action = try action.again(selection: history.currentSelection)
            try run(action, history)
        }
        XCTAssertEqual(history.currentSnapshot.objects.values.filter { $0.name.hasPrefix("Box") }.map(\.transform.translation.x).sorted(), [0, 4, 8, 12])
        XCTAssertNil(LastAction(.renameObject(objectID: object, newName: "A")))
    }
}
