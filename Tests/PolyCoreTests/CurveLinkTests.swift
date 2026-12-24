import XCTest
import simd
@testable import PolyCore

final class CurveLinkTests: XCTestCase {
    private func adding(_ name: String, _ source: GeometrySource, to scene: DocumentSnapshot) throws -> (scene: DocumentSnapshot, object: ObjectID, mesh: MeshID) {
        let id = MeshID(), object = SceneObject(name: name, collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: id)))
        return (try applied(.addGeometry(object: object, source: source), to: scene), object.id, id)
    }

    private func applied(_ command: DocumentCommand, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    private func bent(_ x: Double) -> CurveSource {
        CurveSource(points: [CurvePoint([0, 0, 0]), CurvePoint([x, 1, 0]), CurvePoint([6, 0, 0])], bevelRadius: 0.1)
    }

    /// A shape curve, a tube that sweeps it, and text that runs along the tube.
    private func linked() throws -> (scene: DocumentSnapshot, shape: ObjectID, shapeMesh: MeshID, tube: ObjectID, tubeMesh: MeshID, text: ObjectID, textMesh: MeshID) {
        let shape = try adding("Shape", .curve(.circle(radius: 0.2)), to: .makeEmpty())
        var path = bent(3)
        path.profile = try shape.scene.linkedProfile(from: shape.object, tubeRadius: path.bevelRadius)
        let tube = try adding("Tube", .curve(path), to: shape.scene)
        let label = TextSource(text: "abc", heightMeters: 0.4, depth: 0.05, bevelSize: 0, baseline: path.baselineCopy, baselineLink: tube.mesh)
        let text = try adding("Label", .text(label), to: tube.scene)
        return (text.scene, shape.object, shape.mesh, tube.object, tube.mesh, text.object, text.mesh)
    }

    func testRoundTubesKeepTheirExactMeshes() throws {
        let id = try XCTUnwrap(MeshID(uuidString: "11111111-2222-3333-4444-555555555555"))
        // Made with the build before the sweep moved.
        var disc = CurveSource.circle()
        disc.fill = true
        for (curve, hash) in [
            (CurveSource.circle(), "3ce0e60004daca1e6764924af97dfba26eb48703f328f5ef30876069aace50cc"),
            (CurveSource(points: [CurvePoint(.zero), CurvePoint([2, 0, 0])]), "7c3e75c89b8d0b0646e22b4121f54c96dab79f72981be35befa142646ed52d0a"),
            (CurveSource(points: [CurvePoint(.zero), CurvePoint([0, 2, 0])]), "6cb261c419e4f56c4222c1f3d950dbaf16bcdb474993ed295d83bee06d17df01"),
            (disc, "5398bc10b8a79331de5e8048e321d3b87d122ac30296602d36ba08dd5233022d")
        ] { XCTAssertEqual(try curve.generateMesh(id: id).contentHashHex, hash) }
    }

    func testProfilesSweepOutwardAndCapped() throws {
        for shape in CurveProfile.Shape.allCases {
            var curve = bent(3)
            curve.profile = CurveProfile(shape)
            let mesh = try curve.generateMesh()
            XCTAssertTrue(mesh.validate().isValid, shape.rawValue)
            XCTAssertEqual(mesh.vertexCount, 3 * CurveProfile(shape).sideCount)
            if shape != .ribbon { XCTAssertGreaterThan(mesh.signedVolume, 0, shape.rawValue) }
            // Drawn the other way round it looks the same.
            var turned = CurveProfile(shape)
            turned.points = turned.points.reversed().map { point in
                var point = point
                (point.incoming, point.outgoing) = (point.outgoing, point.incoming)
                return point
            }
            curve.profile = turned
            if shape != .ribbon { XCTAssertEqual(try curve.generateMesh().signedVolume, mesh.signedVolume, accuracy: 1e-9, shape.rawValue) }
        }
        var square = CurveSource(points: [CurvePoint([0, 0, 0]), CurvePoint([0, 0, 2])], bevelRadius: 0.5)
        square.profile = CurveProfile(.square)
        XCTAssertEqual(try square.generateMesh().signedVolume, 2, accuracy: 1e-9)
        square.taperEnd = 0.5
        XCTAssertLessThan(try square.generateMesh().signedVolume, 1.5)
        var bad = CurveProfile(.square)
        for scale in [0, -1, Double.nan] { bad.scale = scale; XCTAssertThrowsError(try bad.validate()) }
        XCTAssertThrowsError(try CurveProfile(points: [CurvePoint(.zero)]).validate())
        XCTAssertThrowsError(try CurveProfile(points: Array(CurveProfile(.star).points), basis: .bezier, resolution: 128).validate())
        XCTAssertThrowsError(try CurveProfile(points: [CurvePoint(.zero), CurvePoint(.zero), CurvePoint(.zero)]).outline())
    }

    func testCopiedProfileKeepsItsSizeFromEverySide() throws {
        for turn in [Quatd.identity, Quatd(axis: [1, 0, 0], angleDegrees: 90), Quatd(axis: [0, 1, 0], angleDegrees: 90)] {
            let circle = try CurveSource.circle(radius: 0.3).transformed(by: Transform(rotation: turn).matrix)
            var tube = CurveSource(points: [CurvePoint(.zero), CurvePoint([0, 0, 1])], bevelRadius: 0.05)
            tube.profile = try CurveProfile(copying: circle, tubeRadius: 0.05)
            XCTAssertEqual(try tube.generateMesh().signedVolume, .pi * 0.09, accuracy: 0.001)
        }
        let line = CurveSource(points: [CurvePoint(.zero), CurvePoint([0, 0, 1])])
        XCTAssertNoThrow(try CurveProfile(copying: line, tubeRadius: 0.1))
        var fine = CurveSource.circle()
        fine.resolution = 128
        fine.points = try fine.applying(.insert(segment: 0, at: 0.5), to: .init()).0.points
        XCTAssertLessThanOrEqual(try CurveProfile(copying: fine, tubeRadius: 1).sideCount, CurveProfile.sideLimit)
        fine.trimEnd = 0.5
        XCTAssertFalse(try CurveProfile(copying: fine, tubeRadius: 1).cyclic)
    }

    func testUsersFollowWithinOneCommandAndUndo() throws {
        let made = try linked()
        let history = TransactionHistory(initialSnapshot: made.scene)
        guard history.commit(command: .reviseGeometry(objectID: made.shape, source: .curve(.circle(radius: 0.4)))).isCommitted else { return XCTFail("commit") }
        let wide = history.currentSnapshot
        XCTAssertEqual(try XCTUnwrap(wide.meshes[made.tubeMesh]).signedVolume / XCTUnwrap(made.scene.meshes[made.tubeMesh]).signedVolume, 4, accuracy: 0.01)
        XCTAssertEqual(wide.geometrySources[made.textMesh], made.scene.geometrySources[made.textMesh], "Text follows only the path.")
        var path = try XCTUnwrap(wide.curveSource(for: made.tube))
        path.points[1].position.y = 2
        XCTAssertTrue(history.commit(command: .reviseGeometry(objectID: made.tube, source: .curve(path))).isCommitted)
        guard case .text(let text) = history.currentSnapshot.geometrySources[made.textMesh] else { return XCTFail("text") }
        XCTAssertEqual(text.baseline, path.baselineCopy)
        XCTAssertNotEqual(history.currentSnapshot.meshes[made.textMesh]?.contentHashHex, wide.meshes[made.textMesh]?.contentHashHex)
        _ = try history.undo().get()
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), made.scene.semanticHash())
        // A name change elsewhere leaves copies alone.
        let renamed = try applied(.renameObject(objectID: made.shape, newName: "Other"), to: made.scene)
        XCTAssertEqual(renamed.meshes[made.tubeMesh]?.contentHashHex, made.scene.meshes[made.tubeMesh]?.contentHashHex)
    }

    func testUserThatCannotFollowKeepsItsShapeAndIsNamed() throws {
        let made = try linked()
        let short = CurveSource(points: [CurvePoint(.zero), CurvePoint([0.1, 0, 0])], bevelRadius: 0.1)
        let outcome = try DocumentReducer.apply(command: .reviseGeometry(objectID: made.tube, source: .curve(short)), to: made.scene, selection: .init()).get()
        let note = try XCTUnwrap(outcome.diagnostics.first { $0.code == "CURVE_LINK_KEPT" })
        XCTAssertTrue(note.message.contains("Label"))
        XCTAssertEqual(outcome.snapshot.meshes[made.textMesh]?.contentHashHex, made.scene.meshes[made.textMesh]?.contentHashHex)
        XCTAssertEqual(outcome.snapshot.geometrySources[made.textMesh], made.scene.geometrySources[made.textMesh])
        // It catches up as soon as it can again.
        let long = try applied(.reviseGeometry(objectID: made.tube, source: .curve(bent(4))), to: outcome.snapshot)
        guard case .text(let text) = long.geometrySources[made.textMesh] else { return XCTFail("text") }
        XCTAssertEqual(text.baseline, bent(4))
        let locked = try applied(.setLocked(objectIDs: [made.tube], locked: true), to: made.scene)
        let kept = try DocumentReducer.apply(command: .reviseGeometry(objectID: made.shape, source: .curve(.circle(radius: 0.4))), to: locked, selection: .init()).get()
        XCTAssertEqual(kept.diagnostics.map(\.code), ["CURVE_LINK_KEPT"])
        XCTAssertEqual(kept.snapshot.geometrySources[made.tubeMesh], made.scene.geometrySources[made.tubeMesh])
    }

    func testDeletingTheSourceKeepsTheLastShape() throws {
        let made = try linked()
        let after = try applied(.deleteObjects(objectIDs: [made.shape], keepChildren: false), to: made.scene)
        let tube = try XCTUnwrap(after.curveSource(for: made.tube)?.profile)
        XCTAssertNil(tube.link)
        XCTAssertEqual(tube.points, made.scene.curveSource(for: made.tube)?.profile?.points)
        XCTAssertEqual(after.meshes[made.tubeMesh]?.contentHashHex, made.scene.meshes[made.tubeMesh]?.contentHashHex)
        let converted = try applied(.convertGeometry(objectID: made.tube, duplicate: false), to: made.scene)
        guard case .text(let text) = converted.geometrySources[made.textMesh] else { return XCTFail("text") }
        XCTAssertNil(text.baselineLink)
        XCTAssertNotNil(text.baseline)
    }

    func testCurvesThatFollowEachOtherDoNotLoop() throws {
        let made = try linked()
        var shape = try XCTUnwrap(made.scene.curveSource(for: made.shape))
        shape.profile = try made.scene.linkedProfile(from: made.tube, tubeRadius: shape.bevelRadius * 20)
        let ring = try applied(.reviseGeometry(objectID: made.shape, source: .curve(shape)), to: made.scene)
        XCTAssertNil(ring.curveSource(for: made.tube)?.profile?.points.first { $0.incomingKind != nil })
        XCTAssertEqual(ring.curveSource(for: made.shape)?.profile?.link, made.tubeMesh)
        XCTAssertEqual(ring.curveSource(for: made.tube)?.profile?.link, made.shapeMesh)
        XCTAssertNoThrow(try applied(.reviseGeometry(objectID: made.tube, source: .curve(XCTUnwrap(ring.curveSource(for: made.tube)).applying(.tilt(radians: 1), to: .init(points: [1])).0)), to: ring))
    }

    func testCopiesMadeTogetherFollowEachOther() throws {
        let made = try linked()
        let outcome = try DocumentReducer.apply(command: .duplicateObjects(objectIDs: [made.text, made.tube, made.shape], linked: false), to: made.scene, selection: .init()).get()
        let after = outcome.snapshot, ids = outcome.createdObjectIDs.map { after.objects[$0]!.kind.meshData!.meshID }
        XCTAssertEqual(after.geometrySources[ids[0]]?.curveLink, ids[1])
        XCTAssertEqual(after.geometrySources[ids[1]]?.curveLink, ids[2])
        XCTAssertEqual(after.geometrySources[made.textMesh]?.curveLink, made.tubeMesh)
        let alone = try DocumentReducer.apply(command: .duplicateObjects(objectIDs: [made.tube], linked: false), to: made.scene, selection: .init()).get()
        XCTAssertEqual(alone.snapshot.geometrySources[alone.snapshot.objects[alone.createdObjectIDs[0]]!.kind.meshData!.meshID]?.curveLink, made.shapeMesh)
    }

    func testLibrariesMapLinksOnLinkAppendAndPack() throws {
        let made = try linked()
        func check(_ shot: DocumentSnapshot, _ line: UInt = #line) throws {
            let tube = try XCTUnwrap(shot.geometrySources.first { if case .curve(let c) = $0.value { return c.profile != nil }; return false }, line: line)
            let text = try XCTUnwrap(shot.geometrySources.first { if case .text = $0.value { return true }; return false }, line: line)
            XCTAssertEqual(text.value.curveLink, tube.key, line: line)
            let shape = try XCTUnwrap(tube.value.curveLink, line: line)
            XCTAssertNotEqual(shape, made.shapeMesh, line: line)
            XCTAssertNotNil(shot.geometrySources[shape], line: line)
        }
        for mode in [LibraryImport.append, .appendReuse, .link] {
            let plan = try LibraryService.prepare(mode, source: made.scene, path: "Library.macpoly", destination: .makeEmpty())
            XCTAssertTrue(plan.conflicts.isEmpty)
            let empty = plan.transition.before
            let shot = try applied(plan.command(), to: empty)
            try check(shot)
            guard case .link = mode else { continue }
            try check(applied(plan.packedImportCommand(), to: empty))
            // An untouched library has nothing to update, and an edited shape arrives with its users.
            let id = shot.libraryLinks[0].id
            XCTAssertEqual(try LibraryService.prepare(.resync(id), source: made.scene, path: "Library.macpoly", destination: shot).changes.updated, 0)
            var edited = made.scene
            edited.generation += 1
            edited = try applied(.reviseGeometry(objectID: made.shape, source: .curve(.circle(radius: 0.4))), to: edited)
            let update = try LibraryService.prepare(.resync(id), source: edited, path: "Library.macpoly", destination: shot)
            XCTAssertTrue(update.conflicts.isEmpty)
            let after = try applied(update.command(), to: shot)
            try check(after)
            let volume = after.meshes.values.map(\.signedVolume).sorted(), wanted = edited.meshes.values.map(\.signedVolume).sorted()
            for (a, b) in zip(volume, wanted) { XCTAssertEqual(a, b, accuracy: 1e-9) }
        }
    }

    func testSplitAndJoinObjects() throws {
        let path = CurveSource(points: (0..<5).map { CurvePoint([Double($0), 0, 0]) }, bevelRadius: 0.1)
        let made = try adding("Path", .curve(path), to: .makeEmpty())
        let split = try made.scene.splitCurve(made.object, at: 2)
        let history = TransactionHistory(initialSnapshot: made.scene)
        XCTAssertTrue(history.commit(command: split.command).isCommitted)
        let two = history.currentSnapshot, second = try XCTUnwrap(split.created)
        XCTAssertEqual(two.objects[second]?.name, "Path Part 2")
        XCTAssertEqual(two.curveSource(for: second)?.points.count, 3)
        // Move the second part away and make it larger. Joining keeps it where it is.
        let placed = try applied(.setTransform(objectID: second, transform: Transform(translation: [1, 1, 0], scale: [2, 2, 2])), to: two)
        let joined = try applied(placed.joinCurves(made.object, end: true, to: second, otherEnd: false), to: placed)
        XCTAssertNil(joined.objects[second])
        let whole = try XCTUnwrap(joined.curveSource(for: made.object))
        XCTAssertEqual(whole.points.map(\.position.x), [0, 1, 2, 5, 7, 9])
        XCTAssertEqual(try XCTUnwrap(whole.points.last).radius, 2, accuracy: 1e-9)
        let ring = try adding("Bent", .curve(bent(3)), to: .makeEmpty())
        XCTAssertEqual(try applied(ring.scene.joinCurves(ring.object, end: true, to: ring.object, otherEnd: false), to: ring.scene).curveSource(for: ring.object)?.cyclic, true)
        XCTAssertThrowsError(try made.scene.joinCurves(made.object, end: true, to: made.object, otherEnd: true))
        let twin = try DocumentReducer.apply(command: .duplicateObjects(objectIDs: [made.object], linked: true), to: made.scene, selection: .init()).get()
        XCTAssertThrowsError(try twin.snapshot.joinCurves(made.object, end: true, to: twin.createdObjectIDs[0], otherEnd: false))
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), made.scene.semanticHash())
    }

    /// A drag reuses faces and UVs of the last mesh. The result must not show it.
    func testDraggedTubesEqualFreshOnes() throws {
        var curves = [CurveSource(points: (0..<8).map { CurvePoint([Double($0), sin(Double($0)), 0], tilt: Double($0) * 0.1) }, basis: .bezier, bevelRadius: 0.1), .circle()]
        for shape in CurveProfile.Shape.allCases { curves.append(curves[0]); curves[curves.count - 1].profile = CurveProfile(shape) }
        for curve in curves {
            let id = MeshID()
            var last = try curve.generateMesh(id: id)
            for step in 1...3 {
                let next = try curve.applying(.transform(MeshEditTransform(.move([0, 0.1 * Double(step), 0.05]), pivot: .zero), world: matrix_identity_double4x4), to: .init(points: [1])).0
                let dragged = try next.generateMesh(id: id)
                // Another ID has nothing to reuse.
                let other = MeshID()
                let fresh = try next.generateMesh(id: other)
                XCTAssertEqual(dragged.vertices.map(\.position.x), fresh.vertices.map(\.position.x))
                XCTAssertEqual(dragged.clone(withNewID: other).contentHashHex, fresh.contentHashHex)
                XCTAssertTrue(dragged.validate().isValid)
                XCTAssertNotEqual(dragged.contentHashHex, last.contentHashHex)
                last = dragged
            }
            // Same point count, other faces.
            var open = curve
            open.capEnds = false
            XCTAssertEqual(try open.generateMesh(id: id).faceCount, last.faceCount - (curve.closed || curve.profile?.cyclic == false ? 0 : 2))
            withExtendedLifetime(last) {}
        }
        var bad = curves[0]
        let id = MeshID(), good = try bad.generateMesh(id: id)
        bad.points[3].position = bad.points[2].position
        XCTAssertThrowsError(try bad.generateMesh(id: id))
        withExtendedLifetime(good) {}
    }

    /// A tube wider than its bend used to be refused. Only the faces that fold become triangles.
    func testTightBendsStillMakeAMesh() throws {
        var hairpin = CurveSource(points: [CurvePoint(.zero), CurvePoint([1, 0, 0]), CurvePoint([1, 0.1, 0]), CurvePoint([0, 0.1, 0])], bevelRadius: 0.2)
        let id = MeshID(), folded = try hairpin.generateMesh(id: id)
        XCTAssertTrue(folded.validate().isValid)
        XCTAssertEqual(folded.vertexCount, 48)
        XCTAssertGreaterThan(folded.faceCount, 3 * 12 + 2)
        XCTAssertLessThan(folded.faceCount, 3 * 24 + 2)
        // Into the bend and out again, dragged or at once, gives the same meshes.
        hairpin.points[2].position.y = 2; hairpin.points[3].position.y = 2
        let wide = try hairpin.generateMesh(id: id)
        XCTAssertEqual(wide.faceCount, 3 * 12 + 2)
        hairpin.points[2].position.y = 0.1; hairpin.points[3].position.y = 0.1
        XCTAssertEqual(try hairpin.generateMesh(id: id).contentHashHex, folded.contentHashHex)
        withExtendedLifetime(wide) {}
        // Caps stay whole, also with as many corners as two triangles have.
        for sides in [4, 6] {
            hairpin.profileSides = sides
            let mesh = try hairpin.generateMesh()
            XCTAssertEqual(mesh.faces.suffix(2).map { Int($0.cornerCount) }, [sides, sides])
            XCTAssertGreaterThan(mesh.faceCount, 3 * sides + 2)
        }
        // Every step of a drag through many tight bends has a shape.
        var zigzag = CurveSource(points: (0..<20).map { CurvePoint([Double($0) * 0.1, $0 % 2 == 0 ? 0 : 0.3, 0]) }, basis: .bezier, bevelRadius: 0.1)
        zigzag = try zigzag.applying(.handles(.smooth), to: .all(of: zigzag)).0
        for step in 0..<100 {
            let move = MeshEditTransform(.move([0, 0.3 * sin(Double(step) * 0.05) + 0.001, 0.002 * Double(step)]), pivot: .zero)
            var next = try zigzag.applying(.transform(move, world: matrix_identity_double4x4), to: .init(points: [10])).0
            XCTAssertNoThrow(try next.generateMesh(), "round \(step)")
            next.profile = CurveProfile(.star)
            XCTAssertNoThrow(try next.generateMesh(), "star \(step)")
        }
    }

    /// The tangent at a sharp corner beside a longer side used to point backwards, and the curve was refused.
    func testSharpCornersSweepAndStayClosed() throws {
        func check(_ curve: CurveSource, _ name: String, line: UInt = #line) throws {
            for shape in [nil, CurveProfile.Shape.square, .star, .channel] {
                var curve = curve
                curve.profile = shape.map(CurveProfile.init)
                let mesh = try curve.generateMesh()
                XCTAssertTrue(mesh.validate().isValid, name, line: line)
                let report = try mesh.inspect().get()
                XCTAssertTrue(report.isWatertight, "\(name) \(String(describing: shape))", line: line)
                XCTAssertTrue(report.nonManifoldEdges.isEmpty, name, line: line)
            }
        }
        let zigzag: [SIMD3<Double>] = [[0, 0, 0], [1, 1, 0], [2, 0, 0], [3, 1, 0]]
        for radius in [0.01, 0.2] {
            for cyclic in [true, false] {
                try check(CurveSource(points: zigzag.map { CurvePoint($0) }, cyclic: cyclic, bevelRadius: radius), "polyline \(cyclic)")
                let bezier = CurveSource(points: zigzag.map { CurvePoint($0) }, basis: .bezier, cyclic: cyclic, bevelRadius: radius)
                try check(bezier.applying(.handles(.straight), to: .all(of: bezier)).0, "straight handles \(cyclic)")
            }
            try check(CurveSource(points: [CurvePoint(.zero), CurvePoint([2, 0, 0]), CurvePoint([1, 0.4, 0])], cyclic: true, bevelRadius: radius), "triangle")
            for height in [0.1, 0.01] {
                let points = [CurvePoint(.zero), CurvePoint([1, 0, 0]), CurvePoint([-1, height, 0])]
                try check(CurveSource(points: points, bevelRadius: radius), "hairpin \(height)")
                try check(CurveSource(points: points, basis: .bezier, bevelRadius: radius), "Bézier hairpin \(height)")
            }
        }
        // These have no shape.
        XCTAssertThrowsError(try CurveSource(points: [CurvePoint(.zero), CurvePoint([1, 0, 0]), CurvePoint([-1, 0, 0])]).generateMesh()) {
            XCTAssertTrue($0.localizedDescription.contains("collapsed or reversed"), $0.localizedDescription)
        }
        var crossed = CurveSource(points: [CurvePoint(.zero), CurvePoint([1, 0, 0])])
        crossed.profile = CurveProfile(points: [CurvePoint([0, 0, 0]), CurvePoint([1, 1, 0]), CurvePoint([1, 0, 0]), CurvePoint([0, 1, 0])])
        XCTAssertThrowsError(try crossed.generateMesh()) { XCTAssertTrue($0.localizedDescription.contains("profile crosses itself"), $0.localizedDescription) }
        crossed.capEnds = false
        XCTAssertNoThrow(try crossed.generateMesh())
    }

    func testPreviewsUseFewerSamplesOnlyWhenHeavy() throws {
        let heavy = CurveEditingTests.wavy()
        XCTAssertEqual(heavy.simplified(maxVertices: 40_000), heavy)
        let light = heavy.simplified(maxVertices: 10_000)
        XCTAssertEqual(light.points, heavy.points)
        XCTAssertLessThanOrEqual(light.resolution * light.profileSides * 199, 10_000)
        XCTAssertNoThrow(try light.validate())
    }
}
