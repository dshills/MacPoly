import PolyCore
import XCTest
import simd

/// Face sets, mask edits, the extracted shell and trimming.
final class SculptSurfaceTests: XCTestCase {
    private typealias V = SIMD3<Double>
    private let bits: UInt32 = 0xFFFF00, hidden: UInt32 = 1 << 24

    private func ball(_ segments: UInt32 = 48, _ rings: UInt32 = 32) throws -> MeshHandle {
        try MeshHandle.uvSphere(radius: 1, segments: segments, rings: rings).commitTriangulate().get().mesh
    }
    private func positions(_ mesh: MeshHandle) -> [V] { mesh.vertices.map { V(pgVec3d: $0.position) } }
    private func centers(_ mesh: MeshHandle) -> [V] {
        let index = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, V(pgVec3d: $0.position)) }), corners = mesh.corners
        return mesh.faces.map { f in (f.cornerStart..<(f.cornerStart + f.cornerCount)).reduce(V.zero) { $0 + index[corners[Int($1)].vertexID]! } / Double(f.cornerCount) }
    }
    /// Looking down -Z without perspective. The view shows -2 to 2.
    private func flatView(_ points: [SIMD2<Double>], symmetry: Bool = false) -> ScreenOutline {
        ScreenOutline(points: points.map { $0 / 2 }, toClip: simd_double4x4(diagonal: SIMD4(0.5, 0.5, -0.1, 1)), eye: SIMD4(0, 0, 1, 0), symmetryX: symmetry)
    }
    /// A camera at `eye` that looks at the origin. `points` are in the plane through the origin.
    private func cameraView(_ points: [SIMD2<Double>], eye: V = V(1.5, 2, 4), symmetry: Bool = false) -> ScreenOutline {
        let back = simd_normalize(eye), right = simd_normalize(simd_cross(V(0, 1, 0), back)), up = simd_cross(back, right)
        let view = simd_double4x4(rows: [SIMD4(right, -simd_dot(right, eye)), SIMD4(up, -simd_dot(up, eye)), SIMD4(back, -simd_dot(back, eye)), SIMD4(0, 0, 0, 1)])
        let f = 1.5, projection = simd_double4x4(rows: [SIMD4(f, 0, 0, 0), SIMD4(0, f, 0, 0), SIMD4(0, 0, 0, 0.1), SIMD4(0, 0, -1, 0)])
        let scale = f / simd_length(eye)
        return ScreenOutline(points: points.map { $0 * scale }, toClip: projection * view, eye: SIMD4(eye, 1), symmetryX: symmetry)
    }
    private func circle(_ center: SIMD2<Double>, _ radius: Double, _ n: Int = 40) -> [SIMD2<Double>] {
        (0..<n).map { let a = 2 * Double.pi * Double($0) / Double(n); return center + radius * SIMD2(cos(a), sin(a)) }
    }

    private func assertClosed(_ mesh: MeshHandle, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) throws {
        let report = try mesh.inspect().get()
        XCTAssertTrue(report.isWatertight, "open " + message, file: file, line: line)
        XCTAssertTrue(report.nonManifoldEdges.isEmpty && report.boundaryEdges.isEmpty && report.degenerateFaces.isEmpty, message, file: file, line: line)
        XCTAssertGreaterThan(report.signedVolume, 0, message, file: file, line: line)
        // No point where two fans of faces meet.
        XCTAssertEqual(mesh.vertexCount - mesh.edgeCount + mesh.faceCount, euler(mesh), message, file: file, line: line)
    }
    /// Counted over fans instead of points. Equal to V - E + F only without pinched points.
    private func euler(_ mesh: MeshHandle) -> Int {
        var next: [UInt64: [UInt64: UInt64]] = [:]
        let corners = mesh.corners
        for f in mesh.faces {
            let ids = (f.cornerStart..<(f.cornerStart + f.cornerCount)).map { corners[Int($0)].vertexID }
            for (i, v) in ids.enumerated() { next[v, default: [:]][ids[(i + 1) % ids.count]] = ids[(i + ids.count - 1) % ids.count] }
        }
        var fans = 0
        for links in next.values {
            var open = links
            while let start = open.keys.first {
                fans += 1
                var at: UInt64? = start
                while let a = at { at = open.removeValue(forKey: a) }
            }
        }
        return fans - mesh.edgeCount + mesh.faceCount
    }

    // MARK: SCULPT-06 trimming

    func testTrimmingFromManyViewsStaysClosed() throws {
        let mesh = try ball(), volume = try mesh.inspect().get().signedVolume
        let shapes: [(String, [SIMD2<Double>])] = [
            ("corner", ScreenOutline.box(SIMD2(0.3, 0.2), SIMD2(1.8, 1.8))),
            ("hole", circle(SIMD2(0.1, 0.05), 0.4)),
            ("inside one row", circle(SIMD2(0.31, 0.17), 0.013, 7)),
            ("slot", ScreenOutline.box(SIMD2(-0.1, -1.8), SIMD2(0.17, 0.4))),
            ("star", (0..<20).map { let a = Double.pi * Double($0) / 10, r = $0 % 2 == 0 ? 0.9 : 0.35; return r * SIMD2(cos(a), sin(a)) })
        ]
        for (name, shape) in shapes {
            for (view, outline) in [("flat", flatView(shape)), ("camera", cameraView(shape))] {
                let cut = try mesh.trimming(outline, fill: false)
                try assertClosed(cut, "\(name) \(view)")
                XCTAssertLessThan(try cut.inspect().get().signedVolume, volume, "\(name) \(view)")
                let filled = try mesh.trimming(outline, fill: true)
                try assertClosed(filled, "fill \(name) \(view)")
                XCTAssertGreaterThan(try filled.inspect().get().signedVolume, volume, "fill \(name) \(view)")
            }
        }
    }

    func testTrimVolumeIsExact() throws {
        // A box seen straight on, where every side face is edge-on to the view.
        let box = try MeshHandle.cube(size: V(2, 2, 2)).commitTriangulate().get().mesh
        let cut = try box.trimming(flatView(ScreenOutline.box(SIMD2(0.5, 0.5), SIMD2(1.5, 1.5))), fill: false)
        try assertClosed(cut)
        XCTAssertEqual(try cut.inspect().get().signedVolume, 8 - 0.5, accuracy: 1e-4)
        let hole = try box.trimming(flatView(ScreenOutline.box(SIMD2(-0.5, -0.5), SIMD2(0.5, 0.5))), fill: false)
        try assertClosed(hole)
        XCTAssertEqual(try hole.inspect().get().signedVolume, 8 - 2, accuracy: 1e-4)
        XCTAssertEqual(hole.vertexCount - hole.edgeCount + hole.faceCount, 0) // one handle
        // Straight along a row of points, the worst case for exact coincidence.
        let halves = try box.applySubdivide(levels: 3, preserveBoundaries: true, pinBoundaryCorners: true).get().mesh.commitTriangulate().get().mesh
        let row = try halves.trimming(flatView(ScreenOutline.box(SIMD2(0, -1.5), SIMD2(1.5, 1.5))), fill: false)
        try assertClosed(row)
        XCTAssertEqual(try row.inspect().get().signedVolume, 0.5 * (try halves.inspect().get().signedVolume), accuracy: 1e-3)
        // Fill runs a little past the front and back.
        let filled = try box.trimming(flatView(ScreenOutline.box(SIMD2(0.5, -0.5), SIMD2(1.5, 0.5))), fill: true)
        try assertClosed(filled)
        XCTAssertEqual(try filled.inspect().get().signedVolume, 8 + 0.5 * 2.04 + 0.5 * 0.04, accuracy: 0.01)
    }

    func testRandomTrimsStayClosed() throws {
        let seed: UInt64 = 20_261_223
        var state = seed &* 6_364_136_223_846_793_005 &+ 1
        func random(_ low: Double, _ high: Double) -> Double {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return low + (high - low) * Double(state >> 11) / Double(1 << 53)
        }
        // An uneven body with a hole, so that sight lines pass through it several times.
        let ring = try MeshHandle.torus(majorRadius: 1, minorRadius: 0.4, majorSegments: 48, minorSegments: 24).commitTriangulate().get().mesh
        let body = try ring.rebuildingWithPositions(positions(ring).map { $0 * (1 + 0.1 * sin(7 * $0.x) * cos(5 * $0.z)) }).get()
        for round in 0..<60 {
            let center = SIMD2(random(-1, 1), random(-1, 1)), n = 5 + Int(random(0, 40)), size = random(0.05, 0.9)
            let loop = (0..<n).map { i in let a = 2 * Double.pi * Double(i) / Double(n); return center + size * random(0.5, 1) * SIMD2(cos(a), sin(a)) }
            let eye = V(random(-3, 3), random(-3, 3), random(2.5, 4))
            for fill in [false, true] {
                do {
                    try assertClosed(try body.trimming(cameraView(loop, eye: eye, symmetry: round % 3 == 0), fill: fill), "seed \(seed) round \(round) fill \(fill)")
                } catch let error as PolyCoreError {
                    XCTAssertTrue(error.localizedDescription.contains("does not touch"), "seed \(seed) round \(round) fill \(fill): \(error.localizedDescription)")
                }
            }
        }
    }

    func testTrimKeepsAttributesAndSymmetry() throws {
        let plain = try ball()
        let mesh = try plain.settingFaceSetValues(centers(plain).map { $0.x < 0 ? 1 << 8 : 2 << 8 })
        let result = try mesh.trimming(flatView(ScreenOutline.box(SIMD2(0.4, 0.4), SIMD2(1.5, 1.5)), symmetry: true), fill: false)
        try assertClosed(result)
        // Both sides are cut, and the cut has a set of its own.
        for p in positions(result) { XCTAssertFalse(abs(p.x) > 0.41 && p.y > 0.41, "\(p)") }
        XCTAssertEqual(Set(result.faceSetValues.map { $0 >> 8 }), [1, 2, 3])
        let kept = Set(result.faces.map(\.id)).intersection(mesh.faces.map(\.id))
        XCTAssertGreaterThan(kept.count, mesh.faceCount / 2)
        // The UV of a new point lies between its neighbours. No cut may stretch the map across the surface.
        let mapped = result.corners.filter { $0.flags & 2 == 0 }
        XCTAssertTrue(mapped.allSatisfy { (-0.01...1.01).contains($0.uv.x) && (-0.01...1.01).contains($0.uv.y) })
        // Without sets the cut makes none.
        XCTAssertFalse(try plain.trimming(flatView(circle(.zero, 0.3)), fill: false).hasFaceSets)
    }

    func testTrimRefusesWhatItCannotClose() throws {
        let mesh = try ball(24, 16)
        func refused(_ mesh: MeshHandle, _ outline: ScreenOutline, fill: Bool = false, _ words: String, line: UInt = #line) {
            let before = mesh.contentHashHex
            XCTAssertThrowsError(try mesh.trimming(outline, fill: fill), line: line) {
                XCTAssertTrue($0.localizedDescription.contains(words), $0.localizedDescription, line: line)
            }
            XCTAssertEqual(mesh.contentHashHex, before, line: line)
        }
        refused(mesh, flatView(circle(SIMD2(1.7, 1.7), 0.1)), "does not touch")
        refused(mesh, flatView(ScreenOutline.box(SIMD2(-1.9, -1.9), SIMD2(1.9, 1.9))), "whole sculpt")
        refused(mesh, flatView([SIMD2(0, 0), SIMD2(0.5, 0)]), "outline")
        refused(mesh, flatView(circle(.zero, 0.00001, 5)), "too small")
        refused(mesh, cameraView(circle(.zero, 0.2), eye: V(0, 0, 0.5)), "behind the view")
        let open = try MeshHandle.plane(width: 2, depth: 2, segX: 8, segZ: 8).commitTriangulate().get().mesh
        refused(open, cameraView(circle(.zero, 0.2)), "borders")
        refused(MeshHandle.cube(size: V(1, 1, 1)), cameraView(circle(.zero, 0.2)), "triangle")
        var values = mesh.faceSetValues
        values[0] = hidden
        refused(try mesh.settingFaceSetValues(values), flatView(circle(.zero, 0.2)), "hidden")
        let cage = MeshHandle.cube(size: V(2, 2, 2))
        let levels = SculptSurface(meshID: cage.meshID, base: cage, sculpt: try MultiresSculpt(cage: cage, levels: 2))
        XCTAssertThrowsError(try levels.trimming(flatView(circle(.zero, 0.2)), fill: false)) { XCTAssertTrue($0.localizedDescription.contains("Detail Copy")) }
        // An outline that crosses itself keeps its larger loop.
        let eight = [SIMD2(-0.6, -0.5), SIMD2(0.6, 0.5), SIMD2(0.6, -0.4), SIMD2(-0.6, 0.6)]
        try assertClosed(try mesh.trimming(flatView(eight), fill: false))
    }

    /// Points along a cut have no weights or offsets, so a posed sculpt would tear there.
    func testTrimRefusesRigsAndShapeKeys() throws {
        let mesh = try ball(24, 16), root = CollectionID(), outline = flatView(circle(SIMD2(0.8, 0), 0.4))
        func scene(_ data: MeshObjectData) -> DocumentSnapshot {
            let object = SceneObject(name: "Ball", collectionID: root, kind: .mesh(data))
            return DocumentSnapshot(rootCollectionID: root, collections: [root: CollectionNode(id: root, name: "Scene", objectIDs: [object.id])],
                                    objects: [object.id: object], objectOrder: [object.id], meshes: [mesh.meshID: mesh])
        }
        let plain = scene(MeshObjectData(meshID: mesh.meshID))
        guard case .replaceMesh(_, let cut, _, _) = try plain.trimmingSculpt(mesh.meshID, outline, fill: false, splitsFaces: false) else { return XCTFail("No cut") }
        XCTAssertFalse(Set(cut.vertices.map(\.id)).isSubset(of: Set(mesh.vertices.map(\.id))), "A cut makes points that no rig knows")
        for data in [MeshObjectData(meshID: mesh.meshID, skinBinding: MeshSkinBinding(skeletonID: SkeletonID())),
                     MeshObjectData(meshID: mesh.meshID, shapeKeys: [ShapeKey(name: "Smile")])] {
            for fill in [false, true] {
                XCTAssertThrowsError(try scene(data).trimmingSculpt(mesh.meshID, outline, fill: fill, splitsFaces: true)) {
                    XCTAssertTrue($0.localizedDescription.contains("skin weights or shape keys"), $0.localizedDescription)
                }
            }
        }
    }

    func testCancelledTrimStopsInsideTheKernel() async throws {
        let mesh = try ball(400, 300), outline = flatView(circle(SIMD2(0.5, 0), 0.4), symmetry: true)
        let whole = ContinuousClock.now
        _ = try mesh.trimming(outline, fill: false)
        let duration = ContinuousClock.now - whole
        let job = Task.detached { try mesh.trimming(outline, fill: false) }
        try await Task.sleep(for: duration / 10)
        let start = ContinuousClock.now
        job.cancel()
        let result = await job.result
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError, "\($0)") }
        XCTAssertLessThan(ContinuousClock.now - start, duration * 0.7)
    }

    // MARK: SCULPT-05 masks

    func testOutlineMasksTheFrontOrBothSides() throws {
        let mesh = try ball(), outline = flatView(circle(.zero, 0.5))
        let through = try mesh.masking(outline, frontOnly: false, erase: false), front = try mesh.masking(outline, frontOnly: true, erase: false)
        for (p, v) in zip(positions(mesh), through.vertices) { XCTAssertEqual(v.mask, hypot(p.x, p.y) < 0.5 ? 1 : 0, accuracy: hypot(p.x, p.y) > 0.48 && hypot(p.x, p.y) < 0.51 ? 1 : 0) }
        XCTAssertTrue(front.vertices.contains { $0.mask == 1 && $0.position.z > 0 })
        XCTAssertFalse(front.vertices.contains { $0.mask == 1 && $0.position.z < 0 })
        let erased = try through.masking(outline, frontOnly: false, erase: true)
        XCTAssertEqual(erased.vertexCount, through.vertexCount)
        withExtendedLifetime(erased) {
            XCTAssertFalse(erased.vertices.contains { $0.mask > 0 })
        }
        let both = try mesh.masking(flatView(circle(SIMD2(0.5, 0), 0.2), symmetry: true), frontOnly: true, erase: false)
        XCTAssertTrue(both.vertices.contains { $0.mask == 1 && $0.position.x > 0 } && both.vertices.contains { $0.mask == 1 && $0.position.x < 0 })
        XCTAssertThrowsError(try mesh.masking(flatView([.zero]), frontOnly: false, erase: false))
    }

    func testMaskEdits() throws {
        let mesh = try ball().masking(flatView(circle(.zero, 0.5)), frontOnly: true, erase: false)
        func total(_ m: MeshHandle) -> Float {
            withExtendedLifetime(m) { m.vertices.reduce(0) { $0 + $1.mask } }
        }
        XCTAssertGreaterThan(total(try mesh.editingMask(.grow)), total(mesh))
        XCTAssertLessThan(total(try mesh.editingMask(.shrink)), total(mesh))
        let blurred = try mesh.editingMask(.blur, steps: 3)
        XCTAssertGreaterThan(blurred.vertices.filter { $0.mask > 0.1 && $0.mask < 0.9 }.count, 20)
        let sharp = try blurred.editingMask(.sharpen, steps: 6)
        XCTAssertLessThan(sharp.vertices.filter { $0.mask > 0.1 && $0.mask < 0.9 }.count, 10)
        XCTAssertThrowsError(try mesh.editingMask(.grow, steps: 0))

        let ball = try ball(96, 64)
        let grooved = try ball.rebuildingWithPositions(positions(ball).map { $0 * (1 - 0.06 * exp(-pow($0.y / 0.05, 2))) }).get()
        let hollow = try grooved.editingMask(.cavities)
        for (p, v) in zip(positions(grooved), hollow.vertices) where abs(p.y) > 0.4 && abs(p.y) < 0.9 { XCTAssertLessThan(v.mask, 0.05) }
        XCTAssertTrue(zip(positions(grooved), hollow.vertices).filter { abs($0.0.y) < 0.02 }.allSatisfy { $0.1.mask > 0.9 })
        let smooth = try ball.editingMask(.cavities)
        XCTAssertEqual(smooth.vertexCount, ball.vertexCount)
        withExtendedLifetime(smooth) {
            XCTAssertFalse(smooth.vertices.contains { $0.mask > 0.01 && abs($0.position.y) < 0.95 })
        }
    }

    func testMaskedPartBecomesAClosedObject() throws {
        let mesh = try ball().masking(flatView(circle(.zero, 0.5)), frontOnly: true, erase: false)
        let shell = try mesh.extractingMask(thickness: 0.05)
        try assertClosed(shell)
        XCTAssertNotEqual(shell.meshID, mesh.meshID)
        XCTAssertFalse(shell.vertices.contains { $0.mask != 0 })
        XCTAssertEqual(positions(shell).map(simd_length).max()!, 1.05, accuracy: 0.005)
        XCTAssertGreaterThan(positions(shell).map(simd_length).min()!, 0.99)
        // Two spots that touch in a single point, on quads.
        let plate = MeshHandle.plane(width: 4, depth: 4, segX: 4, segZ: 4)
        func spot(_ m: MeshHandle, _ x: Double, _ z: Double) throws -> MeshHandle {
            let view = simd_double4x4(rows: [SIMD4(0.25, 0, 0, 0), SIMD4(0, 0, -0.25, 0), SIMD4(0, 0.1, 0, 0), SIMD4(0, 0, 0, 1)])
            return try m.masking(ScreenOutline(points: ScreenOutline.box(SIMD2(x - 0.6, -z - 0.6) / 4, SIMD2(x + 0.6, -z + 0.6) / 4), toClip: view, eye: SIMD4(0, 1, 0, 0)), frontOnly: false, erase: false)
        }
        let touching = try spot(spot(plate, -0.5, -0.5), 0.5, 0.5).extractingMask(thickness: 0.1)
        try assertClosed(touching, "touching")
        XCTAssertEqual(touching.vertexCount, 16)
        XCTAssertThrowsError(try ball().extractingMask(thickness: 0.05)) { XCTAssertTrue($0.localizedDescription.contains("masked")) }
        XCTAssertThrowsError(try mesh.extractingMask(thickness: 0))
    }

    func testExtractionAddsOneObject() throws {
        let mesh = try ball().masking(flatView(circle(.zero, 0.5)), frontOnly: true, erase: false)
        let root = CollectionID()
        let object = SceneObject(name: "Head", collectionID: root, kind: .mesh(MeshObjectData(meshID: mesh.meshID)))
        let scene = DocumentSnapshot(rootCollectionID: root, collections: [root: CollectionNode(id: root, name: "Scene", objectIDs: [object.id])],
                                     objects: [object.id: object], objectOrder: [object.id], meshes: [mesh.meshID: mesh])
        let extracted = try scene.extractMask(objectID: object.id, thickness: 0.05)
        let after = try DocumentReducer.apply(command: extracted.command, to: scene, selection: SelectionState()).get().snapshot
        XCTAssertEqual(after.objects[extracted.object]?.name, "Head Extract")
        XCTAssertEqual(after.meshes[mesh.meshID]?.contentHashHex, mesh.contentHashHex)
        XCTAssertEqual(after.meshes.count, 2)
    }

    // MARK: SCULPT-01 face sets

    private func apply(_ surface: SculptSurface, _ action: FaceSetAction) throws -> SculptSurface {
        switch try surface.editing(action) {
        case .replaceMesh(_, let mesh, _, _): SculptSurface(meshID: surface.meshID, base: mesh, sculpt: nil)
        case .setMultires(_, let sculpt): SculptSurface(meshID: surface.meshID, base: surface.base, sculpt: sculpt)
        default: throw PolyCoreError.invalidOperation("Unexpected command")
        }
    }

    func testFaceSetsFromTheSurfaceItself() throws {
        let cube = try MeshHandle.cube(size: V(2, 2, 2)).applySubdivide(levels: 2, preserveBoundaries: true, pinBoundaryCorners: true).get().mesh
        let box = try MeshHandle.cube(size: V(2, 2, 2)).commitTriangulate().get().mesh
        let sharp = try apply(SculptSurface(meshID: box.meshID, base: box, sculpt: nil), .fromSharpEdges(angle: 30))
        XCTAssertEqual(sharp.faceSets.map(\.faceCount), [2, 2, 2, 2, 2, 2])
        XCTAssertEqual(Set(sharp.faceSets.map(\.color)).count, 6)
        let two = try cube.join(secondary: ball(8, 6)).get().mesh
        XCTAssertEqual(try apply(SculptSurface(meshID: two.meshID, base: two, sculpt: nil), .fromParts).faceSets.count, 2)
        let islands = try box.uvGetIslands().get().count
        XCTAssertEqual(try apply(SculptSurface(meshID: box.meshID, base: box, sculpt: nil), .fromUVs).faceSets.count, islands)
        let masked = try ball().masking(flatView(circle(.zero, 0.5)), frontOnly: true, erase: false)
        let fromMask = try apply(SculptSurface(meshID: masked.meshID, base: masked, sculpt: nil), .fromMask)
        XCTAssertEqual(fromMask.faceSets.count, 1)
        XCTAssertThrowsError(try apply(SculptSurface(meshID: box.meshID, base: box, sculpt: nil), .fromMask))
        XCTAssertThrowsError(try apply(sharp, .grow(9)))
        XCTAssertThrowsError(try apply(sharp, .fromSharpEdges(angle: 0)))
    }

    func testAnyFacesCanBeHiddenAndTheViewFollowsAStroke() throws {
        // Every third face hidden leaves many pieces that only touch in points.
        let mesh = try ball(), marked = try mesh.settingFaceSetValues(mesh.faces.indices.map { $0 % 3 == 0 ? hidden | 2 << 8 : 1 << 8 })
        let view = try marked.hidingSculptedFaces()
        XCTAssertEqual(view.faces.map(\.id), marked.faces.filter { $0.flags & hidden == 0 }.map(\.id))
        XCTAssertEqual(view.faceSetValues, .init(repeating: 1 << 8, count: view.faceCount))
        XCTAssertTrue(try view.inspect().get().nonManifoldEdges.isEmpty)
        for f in 0..<20 { XCTAssertEqual(centers(view)[f], centers(marked)[f + f / 2 + 1], "\(f)") }
        let moved = try marked.applyTransform(Transform(translation: V(0.5, 0, 0)).matrix).get().mesh
        let followed = try moved.hidingSculptedFaces(after: view), fresh = try moved.hidingSculptedFaces()
        XCTAssertEqual(followed.contentHashHex, fresh.contentHashHex)
        XCTAssertEqual(followed.bounds, fresh.bounds)
        // Another choice of faces is built again.
        XCTAssertEqual(try moved.hidingSculptedFaces([1], after: view).faceCount, view.faceCount - 1)
        XCTAssertThrowsError(try marked.hidingSculptedFaces(marked.faces.indices.map(UInt32.init))) {
            XCTAssertTrue($0.localizedDescription.contains("visible"), $0.localizedDescription)
        }
        XCTAssertThrowsError(try marked.hidingSculptedFaces([UInt32(marked.faceCount)]))
    }

    /// Everything on the visible corners is what the sculpt has there, whatever the choice of hidden faces.
    func testVisiblePartKeepsEveryAttribute() throws {
        func check(_ mesh: MeshHandle, _ view: MeshHandle, hiding: Set<UInt32>, splits: Bool, _ name: String, line: UInt = #line) {
            let kept = mesh.faces.indices.filter { !hiding.contains(UInt32($0)) }
            XCTAssertEqual(view.meshID, mesh.meshID, name, line: line)
            XCTAssertEqual(view.faces.map(\.id), kept.map { mesh.faces[$0].id }, name, line: line)
            XCTAssertEqual(view.faceSetValues, kept.map { mesh.faceSetValues[$0] }, name, line: line)
            XCTAssertEqual(view.faces.map(\.materialSlot), kept.map { mesh.faces[$0].materialSlot }, name, line: line)
            let sources = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, $0) }), points = Dictionary(uniqueKeysWithValues: view.vertices.map { ($0.id, $0) })
            let corners = mesh.corners, seen = view.corners
            var index = 0, wrong = 0, copies = Set<UInt64>()
            for f in kept { for c in Int(mesh.faces[f].cornerStart)..<Int(mesh.faces[f].cornerStart + mesh.faces[f].cornerCount) {
                let from = corners[c], to = seen[index], a = sources[from.vertexID]!, b = points[to.vertexID]!
                index += 1
                if to.vertexID != from.vertexID { copies.insert(to.vertexID); if sources[to.vertexID] != nil { wrong += 1 } }
                if to.id != from.id || to.uv.x != from.uv.x || to.uv.y != from.uv.y || to.flags != from.flags || a.mask != b.mask ||
                    V(pgVec3d: a.position) != V(pgVec3d: b.position) { wrong += 1 }
            } }
            XCTAssertEqual(index, seen.count, name, line: line)
            XCTAssertEqual(wrong, 0, name, line: line)
            XCTAssertEqual(!copies.isEmpty, splits, "\(name): \(copies.count) split points", line: line)
        }
        let plain = try ball(24, 16), mesh = try plain.masking(flatView(circle(SIMD2(0.2, 0.1), 0.6)), frontOnly: false, erase: false)
            .settingFaceSetValues(centers(plain).map { ($0.x > 0 ? 7 : 300) << 8 })
        XCTAssertGreaterThan(Set(mesh.vertices.map(\.mask)).count, 1)
        XCTAssertGreaterThan(Set(mesh.corners.map(\.uv.x)).count, 1)
        // Two faces that share one point and no edge: the smallest pinch.
        let corners = mesh.corners, ids = mesh.faces.map { f in Set((f.cornerStart..<(f.cornerStart + f.cornerCount)).map { corners[Int($0)].vertexID }) }
        let other = try XCTUnwrap(ids.indices.dropFirst().first { ids[$0].intersection(ids[0]).count == 1 })
        let all = Set(mesh.faces.indices.map(UInt32.init)), middle = centers(mesh)
        let choices: [(String, Set<UInt32>, Bool)] = [
            ("pinch", all.subtracting([0, UInt32(other)]), true),
            ("two caps", Set(middle.indices.filter { abs(middle[$0].y) < 0.6 }.map(UInt32.init)), false),
            ("scattered", Set(all.filter { $0 % 3 == 0 }), true),
            ("one face", all.subtracting([5]), false)
        ]
        for (name, hiding, splits) in choices {
            let listed = try mesh.hidingSculptedFaces(hiding.sorted())
            check(mesh, listed, hiding: hiding, splits: splits, name)
            let flagged = try mesh.settingFaceSetValues(mesh.faceSetValues.enumerated().map { $1 | (hiding.contains(UInt32($0)) ? hidden : 0) })
            XCTAssertEqual(try flagged.hidingSculptedFaces().contentHashHex, listed.contentHashHex, "\(name): marked and listed faces agree")
            // Later previews of a stroke change masks and points.
            let changed = try mesh.invertMask().get().applyTransform(Transform(translation: V(0, 1, 0)).matrix).get().mesh
            let followed = try changed.hidingSculptedFaces(hiding.sorted(), after: listed)
            check(changed, followed, hiding: hiding, splits: splits, name + " followed")
            XCTAssertEqual(followed.contentHashHex, try changed.hidingSculptedFaces(hiding.sorted()).contentHashHex, name)
        }
        XCTAssertThrowsError(try mesh.hidingSculptedFaces(all.sorted()), "Everything hidden")
        let before = mesh.contentHashHex
        _ = try mesh.hidingSculptedFaces([1, 2])
        XCTAssertEqual(mesh.contentHashHex, before)
        XCTAssertTrue(try mesh.hidingSculptedFaces() === mesh, "Nothing hidden")
    }

    func testGrowShrinkHideAndIsolate() throws {
        let mesh = try ball()
        var surface = SculptSurface(meshID: mesh.meshID, base: try mesh.settingFaceSetValues(centers(mesh).map { $0.y > 0.5 ? 1 << 8 : 2 << 8 }), sculpt: nil)
        let start = surface.faceSets[0].faceCount
        surface = try apply(surface, .grow(1))
        XCTAssertGreaterThan(surface.faceSets[0].faceCount, start)
        XCTAssertEqual(surface.faceSets.reduce(0) { $0 + $1.faceCount }, mesh.faceCount)
        surface = try apply(surface, .shrink(1))
        XCTAssertLessThan(surface.faceSets[0].faceCount, start + 60)
        surface = try apply(surface, .hide(2))
        XCTAssertTrue(surface.hasHiddenFaces)
        XCTAssertEqual(surface.faceSets.map(\.hidden), [false, true])
        XCTAssertEqual(try surface.mesh.hidingSculptedFaces().faceCount, surface.faceSets[0].faceCount)
        XCTAssertEqual(surface.mesh.faceCount, mesh.faceCount)
        XCTAssertThrowsError(try apply(surface, .hide(1)), "Something has to stay visible")
        // Brushes leave the hidden part alone, also at its border.
        for source in [SculptStroke.Surface.mesh(surface.mesh), .dynamic(surface.mesh, edgeLength: 0.05)] {
            let stroke = try SculptStroke(source, brush: MultiresBrush(kind: .draw, radius: 0.6, strength: 1))
            try stroke.run([SculptSample(position: V(0, 0.5, 0.86), normal: V(0, 0.5, 0.86))], view: nil)
            let result = try stroke.finish().mesh
            XCTAssertNotEqual(result.contentHashHex, surface.mesh.contentHashHex)
            let before = surface.mesh.faces.filter { $0.flags & hidden != 0 }.count
            XCTAssertEqual(result.faces.filter { $0.flags & hidden != 0 }.count, before)
            let own = Dictionary(uniqueKeysWithValues: surface.mesh.vertices.map { ($0.id, V(pgVec3d: $0.position)) }), now = Dictionary(uniqueKeysWithValues: result.vertices.map { ($0.id, V(pgVec3d: $0.position)) })
            for f in surface.mesh.faces where f.flags & hidden != 0 { for k in 0..<3 {
                let id = surface.mesh.corners[Int(f.cornerStart) + k].vertexID
                XCTAssertEqual(own[id], now[id])
            } }
        }
        XCTAssertFalse(try apply(surface, .show(2)).hasHiddenFaces)
        surface = try apply(surface, .showAll)
        surface = try apply(surface, .isolate(2))
        XCTAssertEqual(surface.faceSets.map(\.hidden), [true, false])
        surface = try apply(try apply(surface, .showAll), .remove(1))
        XCTAssertEqual(surface.faceSets.map(\.id), [2])
        XCTAssertFalse(try apply(surface, .clear).mesh.hasFaceSets)
    }

    func testPaintedSetsFollowDynamicDetailRemeshingAndTrims() throws {
        let mesh = try ball()
        let paint = try SculptStroke(.dynamic(mesh, edgeLength: 0.05), brush: MultiresBrush(kind: .faceSet, radius: 0.4, strength: 1, symmetryX: true))
        try paint.run([V(0.5, 0, 0.86), V(0.5, 0.3, 0.8)].map { SculptSample(position: $0, normal: $0) }, view: nil)
        let painted = try paint.finish().mesh
        XCTAssertEqual(painted.vertexCount, mesh.vertexCount)
        let c = centers(painted), set = painted.faceSetValues
        XCTAssertTrue(zip(c, set).contains { $0.x > 0 && $1 == 1 << 8 } && zip(c, set).contains { $0.x < 0 && $1 == 1 << 8 })
        XCTAssertFalse(zip(c, set).contains { $0.z < 0 && $1 != 0 })
        // A second stroke makes the next set. An inverted one removes sets.
        let next = try SculptStroke(.mesh(painted), brush: MultiresBrush(kind: .faceSet, radius: 0.2, strength: 1))
        XCTAssertEqual(next.faceSet, 2)
        let erase = try SculptStroke(.mesh(painted), brush: MultiresBrush(kind: .faceSet, radius: 3, strength: 1, invert: true))
        try erase.run([SculptSample(position: V(0, 0, 1), normal: V(0, 0, 1))], view: nil)
        XCTAssertFalse(try erase.finish().mesh.hasFaceSets)

        let grow = try SculptStroke(.dynamic(painted, edgeLength: 0.03), brush: MultiresBrush(kind: .draw, radius: 0.4, strength: 0.5))
        try grow.run([SculptSample(position: V(0.5, 0, 0.86), normal: V(0.5, 0, 0.86))], view: nil)
        let detailed = try grow.finish().mesh
        XCTAssertGreaterThan(detailed.faceCount, painted.faceCount + 100)
        // The painted area is the same place on the finer surface.
        func share(_ m: MeshHandle) -> Double { let v = m.faceSetValues; return zip(centers(m), v).filter { $0.x > 0.3 && $0.z > 0.6 && abs($0.y) < 0.1 && $1 != 0 }.isEmpty ? 0 : 1 }
        XCTAssertEqual(share(detailed), 1)
        let rebuilt = try painted.voxelRemesh(voxelSize: 0.08, maxResolution: 64).get()
        let values = zip(centers(rebuilt), rebuilt.faceSetValues)
        XCTAssertTrue(values.contains { $0.x > 0.4 && $0.z > 0.7 && abs($0.y) < 0.1 && $1 == 1 << 8 })
        XCTAssertFalse(values.contains { $0.z < -0.3 && $1 != 0 })
    }

    func testFaceSetsOnDetailLevels() throws {
        let cage = MeshHandle.cube(size: V(2, 2, 2))
        let sculpt = try MultiresSculpt(cage: cage, levels: 3).switching(to: 2, cage: cage)
        XCTAssertFalse(sculpt.activeMesh.hasFaceSets)
        let stroke = try SculptStroke(.levels(sculpt, cage: cage), brush: MultiresBrush(kind: .faceSet, radius: 0.5, strength: 1))
        try stroke.run([SculptSample(position: V(0, 0, 0.8), normal: V(0, 0, 1))], view: nil)
        guard case .levels(let painted) = try stroke.finish() else { return XCTFail() }
        XCTAssertEqual(painted.current?.faceSets.map(\.name), ["Set 1"])
        XCTAssertEqual(painted.record.levels[1].patches, sculpt.record.levels[1].patches)
        // Other levels carry the same area.
        let fine = try painted.switching(to: 3, cage: cage)
        XCTAssertEqual(fine.current?.faceSets.first?.faces.count, 4 * painted.current!.faceSets[0].faces.count)
        XCTAssertEqual(fine.activeMesh.faceSetValues.filter { $0 == 1 << 8 }.count, fine.current!.faceSets[0].faces.count)
        // The record alone brings everything back.
        XCTAssertEqual(try MultiresSculpt(cage: cage, record: painted.record).activeMesh.contentHashHex, painted.activeMesh.contentHashHex)

        var surface = SculptSurface(meshID: cage.meshID, base: cage, sculpt: painted)
        surface = try apply(surface, .isolate(1))
        XCTAssertEqual(surface.sculpt?.visibleMesh.faceCount, painted.current!.faceSets[0].faces.count)
        XCTAssertEqual(surface.faceSets.map(\.id), [1])
        surface = try apply(surface, .showAll)
        XCTAssertEqual(surface.sculpt?.current?.faceSets.count, 1)
        XCTAssertEqual(surface.sculpt?.visibleMesh.faceCount, painted.activeMesh.faceCount)
        // Sets of a cage become sets of the levels.
        let marked = try cage.settingFaceSetValues([1, 1, 2, 2, 3, 0].map { $0 << 8 })
        let seeded = try MultiresSculpt(cage: marked, levels: 2)
        XCTAssertEqual(seeded.current?.faceSets.map(\.faces.count), [32, 32, 16])
        XCTAssertThrowsError(try apply(SculptSurface(meshID: cage.meshID, base: cage, sculpt: painted.switching(to: 0, cage: cage)), .clear))
    }

    func testEditingOperationsKeepSets() throws {
        let cube = try MeshHandle.cube(size: V(2, 2, 2)).settingFaceSetValues((1...6).map { UInt32($0) << 8 })
        XCTAssertNotEqual(cube.contentHashHex, MeshHandle.cube(size: V(2, 2, 2)).contentHashHex)
        let fine = try cube.applySubdivide(levels: 2, preserveBoundaries: true, pinBoundaryCorners: true).get().mesh
        XCTAssertEqual(Set(fine.faceSetValues.map { $0 >> 8 }), Set(1...6))
        XCTAssertEqual(try cube.commitTriangulate().get().mesh.faceSetValues.count, 12)
        XCTAssertFalse(try cube.commitTriangulate().get().mesh.faceSetValues.contains(0))
        XCTAssertThrowsError(try cube.settingFaceSetValues([1, 2, 3, 4, 5, 6]), "Other face flags stay out of reach")
        XCTAssertThrowsError(try cube.settingFaceSetValues([]))
    }
}
