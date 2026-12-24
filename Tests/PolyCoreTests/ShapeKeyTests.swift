import PolyCore
import XCTest
import simd

final class ShapeKeyTests: XCTestCase {
    private typealias V = SIMD3<Double>

    private func scene(_ mesh: MeshHandle = .cube(size: [2, 2, 2])) -> (doc: DocumentSnapshot, id: ObjectID, mesh: MeshHandle) {
        var doc = DocumentSnapshot.makeEmpty(name: "Face")
        doc.meshes[mesh.meshID] = mesh
        let object = SceneObject(name: "Head", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [nil])))
        doc.objects[object.id] = object
        doc.objectOrder = [object.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [object.id]
        return (doc, object.id, mesh)
    }
    private func apply(_ command: DocumentCommand, _ doc: inout DocumentSnapshot) throws {
        doc = try DocumentReducer.apply(command: command, to: doc, selection: .init()).get().snapshot
    }
    @discardableResult
    private func run(_ action: ShapeKeyAction, _ doc: inout DocumentSnapshot, _ id: ObjectID) throws -> ShapeKeyEdit {
        let edit = try doc.prepareShapeKeys(action, on: id)
        try apply(edit.command, &doc)
        return edit
    }
    private func keys(_ doc: DocumentSnapshot, _ id: ObjectID) -> [ShapeKey] { doc.objects[id]?.kind.meshData?.shapeKeys ?? [] }
    private func points(_ mesh: MeshHandle?) -> [V] { mesh?.vertices.map { V(pgVec3d: $0.position) } ?? [] }
    private func corner(_ mesh: MeshHandle, _ sign: V) -> UInt64 { mesh.vertices.first { V(pgVec3d: $0.position) * sign == V(1, 1, 1) }!.id }

    func testEditingAKeyLeavesTheBaseShapeAlone() throws {
        var (doc, id, mesh) = scene()
        let key = try XCTUnwrap(run(.add(name: "Smile", mix: [:]), &doc, id).created.first)
        let stage = ShapeKeyStage(objectID: id, keyID: key)
        for step in 1...2 {
            let staged = try XCTUnwrap(stage.staging(doc)), shown = try XCTUnwrap(staged.meshes[stage.meshID])
            var moved = points(shown)
            XCTAssertEqual(moved[0], points(mesh)[0] + V(0, 0.25, 0) * Double(step - 1))
            moved[0].y += 0.25
            let edited = try shown.rebuildingWithPositions(moved).get()
            let command = try stage.redirecting(.replaceMesh(meshID: stage.meshID, newMesh: edited, label: "Move", newSelection: nil), in: doc)
            try apply(command, &doc)
        }
        XCTAssertEqual(points(doc.meshes[mesh.meshID]), points(mesh))
        XCTAssertNil(doc.meshes[stage.meshID])
        XCTAssertEqual(keys(doc, id).first?.vertexDeltas, [mesh.vertices[0].id: V(0, 0.5, 0)])
        // Adding points is refused with a way forward.
        let shown = try XCTUnwrap(stage.staging(doc)?.meshes[stage.meshID])
        let cut = try shown.commitTriangulate().get().mesh
        XCTAssertThrowsError(try stage.redirecting(.replaceMesh(meshID: stage.meshID, newMesh: cut, label: "Cut", newSelection: nil), in: doc))
        try run(.remove([key]), &doc, id)
        XCTAssertNil(stage.staging(doc))
    }

    /// The arrows on the canvas take this path, with a preview for every step of the drag.
    @MainActor func testTheArrowsMoveThePointsOfAKey() throws {
        let ball = MeshHandle.uvSphere(radius: 1, segments: 64, rings: 48), corners = ball.corners
        let place = Dictionary(uniqueKeysWithValues: ball.vertices.enumerated().map { ($1.id, UInt32($0)) })
        let raw = try MeshHandle.buildFromRaw(positions: points(ball), faceCornerCounts: ball.faces.map(\.cornerCount),
            faceVertexIndices: ball.faces.flatMap { f in (f.cornerStart..<(f.cornerStart + f.cornerCount)).map { place[corners[Int($0)].vertexID]! } }).get().mesh
        let smooth = try raw.setFaceAttributes(faceIDs: raw.faces.map(\.id), smooth: true).get().mesh
        for shape in [MeshHandle.uvSphere(radius: 1, segments: 8, rings: 6), ball, raw, smooth] {
            var (doc, id, mesh) = scene(shape)
            let key = try XCTUnwrap(run(.add(name: "Smile", mix: [:]), &doc, id).created.first)
            let stage = ShapeKeyStage(objectID: id, keyID: key), chosen = Set(mesh.vertices.prefix(5).map(\.id))
            var selection = SelectionState(mode: .edit, selectedObjectIDs: [id], activeObjectID: id)
            selection.domain = .vertex
            selection.selectedVertexIDs = chosen
            let history = TransactionHistory(initialSnapshot: doc, initialSelection: selection)
            try history.beginPreview(label: "Move").get()
            for step in 1...3 {
                _ = try MeshEditOperation.transform(.init(.move(V(0, 0.1 * Double(step), 0)), pivot: .zero)).preview(in: history, stage: stage)
            }
            XCTAssertTrue(history.commitPreview().isCommitted)
            let made = try XCTUnwrap(keys(history.committedSnapshot, id).first)
            XCTAssertEqual(Set(made.vertexDeltas.keys), chosen)
            for d in made.vertexDeltas.values { XCTAssertLessThan(simd_distance(d, V(0, 0.3, 0)), 1e-12) }
            XCTAssertEqual(points(history.committedSnapshot.meshes[mesh.meshID]), points(mesh))

            // The bent shape stays open for the next tool, with every face of the base.
            let open = try XCTUnwrap(stage.staging(history.committedSnapshot)?.meshes[stage.meshID])
            XCTAssertEqual(open.faces.map(\.id), mesh.faces.map(\.id))
            stage.usesTriangles = true
            XCTAssertTrue(try XCTUnwrap(stage.staging(history.committedSnapshot)?.meshes[stage.meshID]).faces.allSatisfy { $0.cornerCount == 3 })
            stage.usesTriangles = false
            // Blending it into the base cuts only the faces that it bends.
            var blended = history.committedSnapshot
            _ = try run(.blend(key, into: nil, amount: 1), &blended, id)
            let merged = try XCTUnwrap(blended.meshes[mesh.meshID])
            XCTAssertEqual(merged.vertices.map(\.id), mesh.vertices.map(\.id))
            XCTAssertTrue(merged.validate().isValid)
            if mesh.faceCount > 1_000 { XCTAssertGreaterThan(merged.faces.filter { $0.cornerCount == 4 }.count, 2_000) }

            // A second drag that ends where it began changes nothing, although the faces are bent by now.
            try history.beginPreview(label: "Move").get()
            for step in [0.1, 0] {
                _ = try MeshEditOperation.transform(.init(.move(V(0, step, 0)), pivot: .zero)).preview(in: history, stage: stage)
            }
            _ = history.commitPreview()
            XCTAssertEqual(try XCTUnwrap(keys(history.committedSnapshot, id).first).vertexDeltas, made.vertexDeltas)
            // Cutting faces is still an edit of the base.
            try history.beginPreview(label: "Triangulate").get()
            XCTAssertEqual(points(history.committedSnapshot.meshes[mesh.meshID]), points(mesh))
            XCTAssertThrowsError(try MeshEditOperation.triangulate.preview(in: history, stage: stage))
            history.cancelPreview()
        }
    }

    func testAMarkOnTheStandInGoesToTheBase() throws {
        var (doc, id, mesh) = scene()
        let key = try XCTUnwrap(run(.add(name: nil, mix: [:]), &doc, id).created.first)
        try run(.movePoints(key, [mesh.vertices[0].id: V(0, 1, 0)]), &doc, id)
        let stage = ShapeKeyStage(objectID: id, keyID: key), shown = try XCTUnwrap(stage.staging(doc)?.meshes[stage.meshID])
        let marked = try shown.setEdgeFlags(edgeIDs: [shown.edges[0].id], setFlags: 1).get().mesh
        try apply(stage.redirecting(.replaceMesh(meshID: stage.meshID, newMesh: marked, label: "Mark", newSelection: nil), in: doc), &doc)
        let base = try XCTUnwrap(doc.meshes[mesh.meshID])
        XCTAssertEqual(points(base), points(mesh))
        XCTAssertEqual(base.edges[0].flags & 1, 1)
        XCTAssertEqual(keys(doc, id).first?.vertexDeltas.count, 1)
    }

    func testManagingKeys() throws {
        var (doc, id, _) = scene()
        let a = try run(.add(name: "Smile", mix: [:]), &doc, id).created[0], b = try run(.add(name: "Smile", mix: [:]), &doc, id).created[0]
        XCTAssertEqual(keys(doc, id).map(\.name), ["Smile", "Smile 2"])
        try run(.rename(b, "Blink"), &doc, id)
        try run(.move(b, to: 0), &doc, id)
        try run(.duplicate(a), &doc, id)
        XCTAssertEqual(keys(doc, id).map(\.name), ["Blink", "Smile", "Smile 2"])
        try run(.setRange(a, -1...2), &doc, id)
        try apply(.setShapeKeyWeight(objectID: id, shapeKeyID: a, weight: 5), &doc)
        XCTAssertEqual(keys(doc, id).key(a)?.weight, 2)
        try run(.mute(a, true), &doc, id)
        XCTAssertEqual(keys(doc, id).effective([0.5, 2, 0.25]), [0.5, 0, 0.25])
        try run(.solo(a, true), &doc, id)
        try run(.solo(b, true), &doc, id)
        XCTAssertEqual(keys(doc, id).filter(\.isSolo).map(\.id), [b])
        XCTAssertEqual(keys(doc, id).effective([0.5, 2, 0.25]), [1, 0, 0])
        XCTAssertThrowsError(try run(.rename(a, "  "), &doc, id))
        XCTAssertThrowsError(try run(.setRange(a, 0...11), &doc, id))
        try run(.remove([a, b]), &doc, id)
        XCTAssertEqual(keys(doc, id).map(\.name), ["Smile 2"])
    }

    func testMirrorMakesTheOtherSide() throws {
        var (doc, id, mesh) = scene()
        let left = corner(mesh, V(-1, 1, 1)), right = corner(mesh, V(1, 1, 1))
        let key = try run(.add(name: "Smile Left", mix: [:]), &doc, id).created[0]
        try run(.movePoints(key, [left: V(-0.2, 0.3, 0.1)]), &doc, id)
        let other = try run(.mirror(key), &doc, id).created[0], made = try XCTUnwrap(keys(doc, id).key(other))
        XCTAssertEqual(made.name, "Smile Right")
        XCTAssertEqual(made.vertexDeltas, [right: V(0.2, 0.3, 0.1)])
        // A mesh without a matching side says what to do.
        let off = try mesh.rebuildingWithPositions(points(mesh).map { $0 + V(3, 0, 0) }).get()
        var moved = scene(off)
        let lone = try run(.add(name: "A", mix: [:]), &moved.doc, moved.id).created[0]
        try run(.movePoints(lone, [off.vertices[0].id: V(0, 1, 0)]), &moved.doc, moved.id)
        XCTAssertThrowsError(try run(.mirror(lone), &moved.doc, moved.id))
    }

    /// Imported meshes often hold a point twice where two parts meet. A mirrored shape must not pull them apart.
    func testMirrorKeepsSeamsClosed() throws {
        // A cube with every corner three times, once for each face that meets there.
        let cube = MeshHandle.cube(size: [2, 2, 2]), places = Dictionary(uniqueKeysWithValues: cube.vertices.map { ($0.id, V(pgVec3d: $0.position)) })
        let corners = cube.corners.compactMap { places[$0.vertexID] }
        let mesh = try MeshHandle.buildFromRaw(positions: corners, faceCornerCounts: cube.faces.map { UInt32($0.cornerCount) },
                                               faceVertexIndices: corners.indices.map(UInt32.init)).get().mesh
        XCTAssertEqual(mesh.vertexCount, 24)
        var (doc, id, _) = scene(mesh)
        let left = mesh.vertices.filter { V(pgVec3d: $0.position) == V(-1, 1, 1) }.map(\.id)
        let right = mesh.vertices.filter { V(pgVec3d: $0.position) == V(1, 1, 1) }.map(\.id)
        XCTAssertEqual(left.count, 3)
        let key = try run(.add(name: "Smile Left", mix: [:]), &doc, id).created[0]
        try run(.movePoints(key, Dictionary(uniqueKeysWithValues: left.map { ($0, V(-0.2, 0.3, 0.1)) })), &doc, id)
        let edit = try run(.mirror(key), &doc, id), made = try XCTUnwrap(keys(doc, id).key(edit.created[0]))
        XCTAssertNil(edit.note)
        XCTAssertEqual(made.vertexDeltas, Dictionary(uniqueKeysWithValues: right.map { ($0, V(0.2, 0.3, 0.1)) }))
    }

    func testAKeyOnAnotherAddsOnlyItsDifference() throws {
        var (doc, id, mesh) = scene()
        let p = mesh.vertices[0].id, q = mesh.vertices[1].id
        let smile = try run(.add(name: "Smile", mix: [:]), &doc, id).created[0], grin = try run(.add(name: "Grin", mix: [:]), &doc, id).created[0]
        try run(.movePoints(smile, [p: V(0, 1, 0)]), &doc, id)
        try run(.movePoints(grin, [p: V(0, 1, 0), q: V(0, 0, 1)]), &doc, id)
        try run(.build(grin, on: smile), &doc, id)
        XCTAssertEqual(keys(doc, id).key(grin)?.vertexDeltas, [q: V(0, 0, 1)])
        XCTAssertEqual(keys(doc, id).fullShape(grin), [p: V(0, 1, 0), q: V(0, 0, 1)])
        XCTAssertThrowsError(try run(.build(smile, on: grin), &doc, id))
        try run(.build(grin, on: nil), &doc, id)
        XCTAssertEqual(keys(doc, id).key(grin)?.vertexDeltas, [p: V(0, 1, 0), q: V(0, 0, 1)])
    }

    func testBlendAndCopy() throws {
        var (doc, id, mesh) = scene()
        let p = mesh.vertices[0].id
        let key = try run(.add(name: "Smile", mix: [:]), &doc, id).created[0]
        try run(.movePoints(key, [p: V(0, 1, 0)]), &doc, id)
        let mixed = try run(.add(name: "Mix", mix: [key: 0.5]), &doc, id).created[0]
        XCTAssertEqual(keys(doc, id).key(mixed)?.vertexDeltas, [p: V(0, 0.5, 0)])
        try run(.blend(key, into: mixed, amount: 0.5), &doc, id)
        XCTAssertEqual(keys(doc, id).key(mixed)?.vertexDeltas, [p: V(0, 1, 0)])

        let twin = mesh.clone(withNewID: MeshID()), ball = MeshHandle.uvSphere(radius: 1, segments: 8, rings: 6)
        var ids = [ObjectID]()
        for (name, shape) in [("Twin", twin), ("Ball", ball)] {
            doc.meshes[shape.meshID] = shape
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: shape.meshID, materialSlots: [nil])))
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
            ids.append(object.id)
        }
        try run(.copy([], to: [ids[0]]), &doc, id)
        XCTAssertEqual(keys(doc, ids[0]).map(\.name), ["Smile", "Mix"])
        XCTAssertEqual(keys(doc, ids[0])[0].vertexDeltas, [twin.vertices[0].id: V(0, 1, 0)])
        XCTAssertTrue(Set(keys(doc, ids[0]).map(\.id)).isDisjoint(with: keys(doc, id).map(\.id)))
        XCTAssertThrowsError(try run(.copy([key], to: [ids[1]]), &doc, id))

        try run(.blend(key, into: nil, amount: 1), &doc, id)
        XCTAssertEqual(points(doc.meshes[mesh.meshID])[0], points(mesh)[0] + V(0, 1, 0))
        XCTAssertEqual(points(doc.meshes[twin.meshID]), points(twin))
    }

    func testFaceSlidersFollowTheirKeys() throws {
        var (doc, id, mesh) = scene()
        let clip = AnimationClip(name: "Talk", fps: 24, startFrame: 0, endFrame: 24)
        doc.clips[clip.id] = clip
        let left = try run(.add(name: "Smile Left", mix: [:]), &doc, id).created[0]
        try run(.movePoints(left, [corner(mesh, V(-1, 1, 1)): V(0, 0.3, 0)]), &doc, id)
        let right = try run(.mirror(left), &doc, id).created[0], jaw = try run(.add(name: "Jaw", mix: [:]), &doc, id).created[0]
        let data = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        let made = data.suggestedFaceControls(for: data.shapeKeys.map(\.id), mesh: mesh)
        XCTAssertEqual(made.map(\.name), ["Smile", "Jaw"])
        XCTAssertEqual(made[0].links.first { $0.direction == .left }?.shapeKeyID, left)
        XCTAssertEqual(made[0].links.first { $0.direction == .right }?.shapeKeyID, right)
        try apply(.setFaceControls(objectID: id, controls: made, label: "Add"), &doc)
        try apply(doc.movingFaceControl(made[1].id, of: id, to: [0.7, 4], key: (clip.id, 10)), &doc)
        XCTAssertEqual(doc.objects[id]?.kind.meshData?.faceControls[1].value, [0, 1])
        XCTAssertTrue(doc.isFaceControlKeyed(made[1].id, of: id, clip: clip.id, tick: 10))
        // A removed key takes its links along, and a removed slider its keyframes.
        try run(.remove([jaw]), &doc, id)
        XCTAssertEqual(doc.objects[id]?.kind.meshData?.faceControls[1].links, [])
        try apply(.setFaceControls(objectID: id, controls: [made[0]], label: "Remove"), &doc)
        XCTAssertNil(doc.propertyAnimation)
    }

    func testTheTimelineEditsSlidersAndShapesInsideTheirRange() throws {
        var (doc, id, mesh) = scene()
        let smile = try run(.add(name: "Smile", mix: [:]), &doc, id).created[0]
        try run(.movePoints(smile, [corner(mesh, V(-1, 1, 1)): V(0, 0.3, 0)]), &doc, id)
        try run(.setRange(smile, -0.5...1.5), &doc, id)
        let clip = AnimationClip(name: "Talk", fps: 24, startFrame: 0, endFrame: 24,
                                 tracks: [.init(target: .shapeKeyWeight(id, smile), keyframes: [Keyframe(tick: 0, value: .scalar(0.5))])])
        doc.clips[clip.id] = clip
        let slider = try XCTUnwrap(XCTUnwrap(doc.objects[id]?.kind.meshData).suggestedFaceControls(for: [smile], mesh: mesh).first)
        try apply(.setFaceControls(objectID: id, controls: [slider], label: "Add"), &doc)
        try apply(doc.movingFaceControl(slider.id, of: id, to: [0, 0.5], key: (clip.id, 10)), &doc)
        // A shape that also goes below zero gets a slider that moves both ways.
        for (label, low, high) in [("Smile Weight", -0.5, 1.5), ("Smile", -1, 1.0)] {
            for (delta, end) in [(9.0, high), (-9, low)] {
                let curve = try XCTUnwrap(doc.animationCurves(clipID: clip.id).first { $0.label == label }, label)
                let next = try doc.applying(.move([.init(curve: curve.id, key: curve.keys[0].id)], ticks: 0, value: delta, axes: [0]), clipID: clip.id)
                XCTAssertEqual(next.animationCurves(clipID: clip.id).first { $0.id == curve.id }?.keys[0].value, .scalar(end), label)
            }
        }
    }

    func testACopiedFaceKeepsItsShapesSlidersAndMotion() throws {
        var (doc, id, mesh) = scene()
        let smile = try run(.add(name: "Smile", mix: [:]), &doc, id).created[0]
        try run(.movePoints(smile, [corner(mesh, V(-1, 1, 1)): V(0, 0.3, 0)]), &doc, id)
        try run(.setRange(smile, -0.5...1.5), &doc, id)
        let clip = AnimationClip(name: "Talk", fps: 24, startFrame: 0, endFrame: 24,
                                 tracks: [.init(target: .shapeKeyWeight(id, smile), keyframes: [Keyframe(tick: 0, value: .scalar(0.2))])])
        doc.clips[clip.id] = clip
        let slider = try XCTUnwrap(XCTUnwrap(doc.objects[id]?.kind.meshData).suggestedFaceControls(for: [smile], mesh: mesh).first)
        try apply(.setFaceControls(objectID: id, controls: [slider], label: "Add"), &doc)
        try apply(doc.movingFaceControl(slider.id, of: id, to: [0, 0.5], key: (clip.id, 10)), &doc)

        let copied = try doc.copyObjects([id]), original = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        for target in [doc, DocumentSnapshot.makeEmpty()] {
            var after = target
            let paste = try after.paste(copied)
            try apply(paste.command, &after)
            let copy = try XCTUnwrap(paste.objects.first), data = try XCTUnwrap(after.objects[copy]?.kind.meshData)
            XCTAssertNotEqual(copy, id)
            let shape = try XCTUnwrap(data.shapeKeys.first)
            XCTAssertEqual(shape.name, "Smile")
            XCTAssertEqual(shape.range, -0.5...1.5)
            XCTAssertEqual(shape.vertexDeltas, original.shapeKeys[0].vertexDeltas)
            // A pose names shapes by identity alone, so beside the original the copy needs one of its own.
            if target.objects[id] != nil { XCTAssertNotEqual(shape.id, smile) }
            XCTAssertEqual(data.faceControls.map(\.name), original.faceControls.map(\.name))
            XCTAssertEqual(data.faceControls[0].links.map(\.shapeKeyID), [shape.id, shape.id])
            XCTAssertEqual(data.faceControls[0].links.map(\.direction), [.up, .down])
            XCTAssertTrue(after.clips.values.contains { $0.tracks.contains { $0.target == .shapeKeyWeight(copy, shape.id) } })
            let points = Set(try XCTUnwrap(after.meshes[data.meshID]).vertices.map(\.id))
            XCTAssertTrue(points.isSuperset(of: data.shapeKeys[0].vertexDeltas.keys))
            let curves = after.propertyAnimation?.curves.filter { $0.target.owner == copy.rawValue } ?? []
            let source = doc.propertyAnimation?.curves.filter { $0.target.owner == id.rawValue } ?? []
            XCTAssertFalse(source.isEmpty)
            XCTAssertEqual(curves.map(\.keys), source.map(\.keys))
            XCTAssertTrue(after.isFaceControlKeyed(slider.id, of: copy, clip: try XCTUnwrap(curves.first).clipID, tick: 10))
        }
    }

    func testADuplicateHasItsOwnFace() throws {
        var (doc, id, _) = scene()
        let key = try run(.add(name: "Smile", mix: [:]), &doc, id).created[0]
        try apply(.duplicateObjects(objectIDs: [id], linked: false), &doc)
        let copy = try XCTUnwrap(doc.objectOrder.first { $0 != id })
        XCTAssertEqual(keys(doc, copy).map(\.name), ["Smile"])
        XCTAssertNotEqual(keys(doc, copy)[0].id, key)
    }
}
