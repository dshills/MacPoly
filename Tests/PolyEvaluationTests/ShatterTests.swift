import PolyCore
import PolyGeometry
@testable import PolyEvaluation
import XCTest
import simd

/// Cutting meshes into closed pieces, and what a shatter adds to a document.
final class ShatterTests: XCTestCase {
    // MARK: Shapes

    private typealias Shape = (points: [SIMD3<Double>], faces: [[Int]])

    private func shape(of mesh: MeshHandle, _ move: (SIMD3<Double>) -> SIMD3<Double> = { $0 }) -> Shape {
        defer { withExtendedLifetime(mesh) {} }
        let indices = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) }), corners = mesh.corners
        return (mesh.vertices.map { move(SIMD3(pgVec3d: $0.position)) }, mesh.faces.map { face in
            (0..<Int(face.cornerCount)).map { indices[corners[Int(face.cornerStart) + $0].vertexID]! }
        })
    }

    private func joined(_ shapes: [Shape]) -> Shape {
        shapes.reduce(into: ([], [])) { sum, next in
            let first = sum.points.count
            sum.points += next.points
            sum.faces += next.faces.map { $0.map { $0 + first } }
        }
    }

    private func mesh(_ shape: Shape, allowReadOnlyFallback: Bool = false) throws -> MeshHandle {
        let triangles = shape.faces.flatMap { ring in (1..<ring.count - 1).map { [ring[0], ring[$0], ring[$0 + 1]] } }
        return try MeshHandle.buildFromRaw(positions: shape.points, faceCornerCounts: triangles.map { UInt32($0.count) },
                                           faceVertexIndices: triangles.flatMap { $0.map(UInt32.init) },
                                           allowReadOnlyFallback: allowReadOnlyFallback).get().mesh
    }

    /// Solid cells of a grid as one closed surface.
    private func cells(_ n: Int, size: Double, _ isSolid: (Int, Int, Int) -> Bool) -> Shape {
        var ids = [SIMD3<Int>: Int](), shape: Shape = ([], [])
        func solid(_ c: SIMD3<Int>) -> Bool { all(c .>= 0) && all(c .< n) && isSolid(c.x, c.y, c.z) }
        for i in 0..<n * n * n {
            let c = SIMD3(i % n, i / n % n, i / n / n)
            guard solid(c) else { continue }
            for axis in 0..<3 { for side in 0...1 {
                var next = c
                next[axis] += side == 1 ? 1 : -1
                guard !solid(next) else { continue }
                let ring = [[0, 0], [1, 0], [1, 1], [0, 1]].map { k -> Int in
                    var p = c
                    p[axis] += side
                    p[(axis + 1) % 3] += k[0]
                    p[(axis + 2) % 3] += k[1]
                    if let known = ids[p] { return known }
                    ids[p] = shape.points.count
                    shape.points.append((SIMD3<Double>(p) / Double(n) - 0.5) * size)
                    return shape.points.count - 1
                }
                shape.faces.append(side == 1 ? ring : ring.reversed())
            } }
        }
        return shape
    }

    private func seeds(_ count: Int, in mesh: MeshHandle, seed: UInt64 = 1) throws -> [SIMD3<Double>] {
        try ShatterSeeds(mesh).seeds(.init(pieces: count, seed: seed))
    }

    /// Every edge has exactly two faces, and the kernel accepts the mesh.
    private func assertClosed(_ mesh: MeshHandle, _ note: String, line: UInt = #line) {
        defer { withExtendedLifetime(mesh) {} }
        let uses = mesh.corners.reduce(into: [UInt64: Int]()) { $0[$1.edgeID, default: 0] += 1 }
        XCTAssertTrue(uses.values.allSatisfy { $0 == 2 }, "\(note) is open", line: line)
        XCTAssertTrue(mesh.validate().isValid, "\(note) is broken", line: line)
        XCTAssertGreaterThan(mesh.signedVolume, 0, note, line: line)
    }

    private func isShaded(_ corner: PGCornerRecord) -> Bool { corner.flags & UInt32(PG_CORNER_HAS_SPLIT_NORMAL.rawValue) != 0 }

    private func area(_ mesh: MeshHandle, slot: UInt32) -> Double {
        let shape = shape(of: mesh)
        var sum = 0.0
        for (face, ring) in zip(mesh.faces, shape.faces) where face.materialSlot == slot {
            let p = ring.map { shape.points[$0] }
            var cross = SIMD3<Double>.zero
            for k in 1..<p.count - 1 { cross += simd_cross(p[k] - p[0], p[k + 1] - p[0]) }
            sum += simd_length(cross) / 2
        }
        return sum
    }

    /// Measured from its own middle. Far from the origin, `signedVolume` loses small meshes in rounding.
    private func volume(_ mesh: MeshHandle) throws -> Double {
        var move = matrix_identity_double4x4
        move.columns.3 = SIMD4(-(mesh.bounds.min + mesh.bounds.max) / 2, 1)
        return try mesh.applyTransform(move).get().mesh.signedVolume
    }

    // MARK: Cutting

    func testPiecesOfHardShapesAreClosedAndKeepTheVolume() throws {
        let sphere = MeshHandle.uvSphere(radius: 1, segments: 40, rings: 28)
        func dent(_ p: SIMD3<Double>) -> SIMD3<Double> {
            let wave: Double = sin(6 * p.x) * cos(5 * p.y + 1) * sin(7 * p.z)
            return p * (1 + 0.35 * wave)
        }
        func spikes(_ p: SIMD3<Double>) -> SIMD3<Double> {
            let scale = 1 + 0.6 * pow(abs(sin(20 * atan2(p.z, p.x))), 8)
            return p * SIMD3(scale, 1, scale)
        }
        let slivers = SIMD3<Double>(4, 0.03, 0.4), aside = SIMD3<Double>(0.8, 0.6, 0.4), away = SIMD3<Double>(800, -300, 500)
        var hollow = shape(of: sphere) { $0 * 0.97 }
        hollow.faces = hollow.faces.map { $0.reversed() }
        let shapes: [(String, Shape, Int)] = [
            ("cube", shape(of: .cube()), 60),
            ("dented ball", shape(of: sphere, dent), 80),
            ("ring", shape(of: .torus(majorRadius: 1, minorRadius: 0.2, majorSegments: 40, minorSegments: 12)), 40),
            ("thin sheet", shape(of: .cube(size: [4, 0.004, 4])), 80),
            ("needle", shape(of: .cube(size: [0.002, 0.002, 5])), 20),
            ("slivers", shape(of: .uvSphere(radius: 1, segments: 200, rings: 12)) { $0 * slivers }, 50),
            ("spiky slivers", shape(of: .uvSphere(radius: 1, segments: 200, rings: 20), spikes), 60),
            // A cube with square tunnels both ways through it: 28 holes in the sense of topology.
            ("sponge", cells(9, size: 2) { x, y, z in [x, y, z].count { $0 % 3 == 1 } < 2 }, 60),
            ("comb", cells(12, size: 2) { x, y, z in y < 3 || (x % 2 == 0 && z < 2) }, 40),
            ("hollow ball", joined([shape(of: sphere), hollow]), 50),
            ("overlapping shells", joined([shape(of: .cube()), shape(of: sphere) { $0 + aside }]), 40),
            ("far away and small", shape(of: sphere) { $0 * 0.01 + away }, 30)
        ]
        for (name, shape, count) in shapes {
            let mesh = try mesh(shape), (pieces, bonds) = try Shatter.pieces(of: mesh, seeds: seeds(count, in: mesh), insideSlot: 3)
            for (index, piece) in pieces.enumerated() { assertClosed(piece, "\(name) piece \(index)") }
            XCTAssertGreaterThanOrEqual(pieces.count, count * 9 / 10, name)
            let sum = try pieces.reduce(0) { try $0 + volume($1) }, whole = try volume(mesh)
            XCTAssertEqual(sum, whole, accuracy: whole * 1e-3, name)
            // Both sides of every break count once for the pair.
            let inside = pieces.reduce(0) { $0 + area($1, slot: 3) }, shared = bonds.reduce(0) { $0 + $1.2 }
            XCTAssertEqual(inside, 2 * shared, accuracy: inside * 1e-3, name)
            XCTAssertTrue(bonds.allSatisfy { $0.0 < $0.1 && pieces.indices.contains($0.1) && $0.2 > 0 }, name)
        }
    }

    func testBallsShatterWhereverTheCutsPassTheirPoles() throws {
        // Dozens of thin triangles meet at a pole. A cut close to it leaves points a millionth of the size apart.
        for (segments, rings, count) in [(100, 60, 500), (200, 120, 500), (60, 40, 200)] as [(UInt32, UInt32, Int)] {
            let ball = MeshHandle.uvSphere(radius: 1, segments: segments, rings: rings)
            for seed in 1...4 {
                let seeds = try ShatterSeeds(ball).seeds(.init(pieces: count, seed: UInt64(seed))), name = "\(segments) \(seed)"
                let pieces = try Shatter.pieces(of: ball, seeds: seeds, insideSlot: 1).meshes
                XCTAssertGreaterThanOrEqual(pieces.count, count, name)
                for piece in pieces { assertClosed(piece, name) }
                XCTAssertEqual(pieces.reduce(0) { $0 + $1.signedVolume }, ball.signedVolume, accuracy: ball.signedVolume * 1e-3, name)
            }
        }
    }

    func testAPlaneThroughExistingPointsStillGivesClosedPieces() throws {
        let block = try mesh(cells(4, size: 2) { _, _, _ in true })
        for pair in [[SIMD3(-0.5, 0, 0), SIMD3(0.5, 0, 0)], [SIMD3(-0.5, -0.5, 0), SIMD3(0.5, 0.5, 0)], [SIMD3(-0.4, -0.4, -0.4), SIMD3(0.4, 0.4, 0.4)]] {
            let (pieces, bonds) = try Shatter.pieces(of: block, seeds: pair, insideSlot: 1)
            XCTAssertEqual(pieces.count, 2)
            for piece in pieces { assertClosed(piece, "\(pair)"); XCTAssertEqual(piece.signedVolume, 4, accuracy: 0.004) }
            XCTAssertEqual(bonds.count, 1)
        }
    }

    func testLoosePartsOfACellBecomePiecesOfTheirOwn() throws {
        // Two legs on one beam. The lower cell holds both legs.
        let table = try mesh(cells(6, size: 6) { x, y, _ in y == 5 || x == 0 || x == 5 })
        let (pieces, bonds) = try Shatter.pieces(of: table, seeds: [[0, 3, 0], [0, -3, 0]], insideSlot: 0)
        XCTAssertEqual(pieces.count, 3)
        for bond in bonds { XCTAssertEqual(bond.2, 6, accuracy: 1e-5) }
        XCTAssertEqual(bonds.count, 2)
        // The cut runs through existing points, so it moves aside by a hair.
        XCTAssertEqual(pieces.reduce(0) { $0 + $1.signedVolume }, table.signedVolume, accuracy: 1e-4)
    }

    func testTheOutsideKeepsItsMapMaterialAndShading() throws {
        let ball = MeshHandle.uvSphere(radius: 1, segments: 32, rings: 20)
        let (pieces, _) = try Shatter.pieces(of: ball, seeds: seeds(12, in: ball), insideSlot: 1)
        for piece in pieces {
            defer { withExtendedLifetime(piece) {} }
            let places = Dictionary(uniqueKeysWithValues: piece.vertices.map { ($0.id, SIMD3<Double>(pgVec3d: $0.position)) }), corners = piece.corners
            for face in piece.faces {
                for corner in corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)] {
                    let p = places[corner.vertexID]!
                    if face.materialSlot == 1 {
                        XCTAssertFalse(isShaded(corner))
                    } else if isShaded(corner) {
                        // Broken borders of a ball still shade as the ball.
                        let normal = SIMD3(Double(corner.splitNormal.x), Double(corner.splitNormal.y), Double(corner.splitNormal.z))
                        XCTAssertGreaterThan(simd_dot(normal, simd_normalize(p)), 0.985)
                    }
                    XCTAssertTrue(face.materialSlot == 1 || (-0.001...1.001).contains(Double(corner.uv.x)) && (-0.001...1.001).contains(Double(corner.uv.y)))
                }
            }
        }
    }

    func testCubesTouchingAtOneVertexCanOnlyBePreviewedAndCannotShatter() throws {
        // Every edge has two faces, but the two fans at the shared vertex are disconnected.
        let touching = cells(2, size: 2) { x, y, z in x == y && y == z }
        XCTAssertThrowsError(try mesh(touching)) { error in
            guard case PolyCoreError.geometryFailure(.nonManifold, _, _) = error else {
                return XCTFail("Expected a nonmanifold vertex, got \(error)")
            }
        }
        let preview = try mesh(touching, allowReadOnlyFallback: true)
        XCTAssertTrue(preview.isReadOnlyPreview)
        let centers = [SIMD3<Double>(repeating: -0.5), SIMD3<Double>(repeating: 0.5)]
        XCTAssertThrowsError(try Shatter.pieces(of: preview, seeds: centers, insideSlot: 0)) { error in
            XCTAssertTrue(error.localizedDescription.contains("preview"), error.localizedDescription)
        }
    }

    func testMeshesThatCannotShatterAreRefusedWithARemedy() throws {
        func refuses(_ shape: Shape, _ text: String, line: UInt = #line) throws {
            let mesh = try mesh(shape)
            XCTAssertThrowsError(try Shatter.pieces(of: mesh, seeds: [[-0.3, 0.01, 0], [0.3, 0, 0.02]], insideSlot: 0), line: line) {
                XCTAssertTrue($0.localizedDescription.contains(text), $0.localizedDescription, line: line)
            }
        }
        var open = shape(of: .cube())
        open.faces.removeLast()
        try refuses(open, "Solidify")
        try refuses(shape(of: .plane()), "Solidify")
        var reversed = shape(of: .cube())
        reversed.faces = reversed.faces.map { $0.reversed() }
        try refuses(reversed, "Recalculate Normals Outward")
        XCTAssertThrowsError(try Shatter.pieces(of: .uvSphere(radius: 1, segments: 500, rings: 300), seeds: [.zero, .one], insideSlot: 0)) {
            XCTAssertTrue($0.localizedDescription.contains("Decimate"), $0.localizedDescription)
        }
        for seeds in [[SIMD3<Double>.zero], [.zero, .zero], [.zero, [.nan, 0, 0]], Array(repeating: .zero, count: 501)] {
            XCTAssertThrowsError(try Shatter.pieces(of: .cube(), seeds: seeds, insideSlot: 0))
        }
    }

    // MARK: Documents

    private struct Scene {
        var doc = DocumentSnapshot.makeEmpty()

        mutating func add(_ mesh: MeshHandle, at transform: Transform = .identity, modifiers: [ModifierSpec] = [], physics: ObjectPhysics? = nil,
                          locked: Bool = false) -> ObjectID {
            doc.meshes[mesh.meshID] = mesh
            let object = SceneObject(name: "Vase", collectionID: doc.rootCollectionID, transform: transform, locked: locked,
                                     kind: .mesh(.init(meshID: mesh.meshID, modifiers: modifiers)), physics: physics)
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
            return object.id
        }

        func shatter(_ id: ObjectID, _ settings: ShatterSettings) throws -> (DocumentSnapshot, ShatterResult) {
            let result = try Shatter.result(doc, object: id, settings: settings)
            return (try DocumentReducer.apply(command: .shatter(result), to: doc, selection: SelectionState()).get().snapshot, result)
        }
    }

    func testFromTwoToFiveHundredPieces() throws {
        for count in [2, 20, 500] {
            var scene = Scene()
            let id = scene.add(.uvSphere(radius: 1, segments: 32, rings: 20)), (doc, result) = try scene.shatter(id, .init(pieces: count))
            XCTAssertEqual(result.pieces.count, count)
            XCTAssertEqual(doc.objects.count, count + 1)
            XCTAssertFalse(doc.objects[id]!.viewportVisible || doc.objects[id]!.renderVisible)
            for mesh in result.meshes { assertClosed(mesh, "\(count)") }
            let whole = scene.doc.meshes.values.first!.signedVolume
            XCTAssertEqual(result.meshes.reduce(0) { $0 + $1.signedVolume }, whole, accuracy: whole * 1e-3)
            // Like stone.
            XCTAssertEqual(result.pieces.reduce(0) { $0 + $1.physics!.mass }, whole * 2400, accuracy: whole * 2.4)
            // Everything hangs together.
            var reached: Set = [result.pieces[0].id], isGrowing = true
            while isGrowing {
                let more = result.group!.bonds.filter { reached.contains($0.a) != reached.contains($0.b) }.flatMap { [$0.a, $0.b] }
                isGrowing = !more.isEmpty
                reached.formUnion(more)
            }
            XCTAssertEqual(reached.count, count)
        }
    }

    func testPiecesStandWhereTheObjectStood() throws {
        // Turned, stretched, mirrored, with a modifier and in a placed collection.
        var scene = Scene()
        let place = Transform(translation: [3, 1, -2], rotation: .init(axis: simd_normalize([1, 2, 3]), angleDegrees: 40), scale: [-1.5, 0.5, 2])
        let id = scene.add(.cube(), at: place, modifiers: [ModifierSpec(name: "Smooth", kind: .subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true))])
        let (doc, result) = try scene.shatter(id, .init(pieces: 12, holds: false))
        XCTAssertNil(result.group)
        XCTAssertFalse(result.pieces[0].physics!.startsAsleep)
        let world = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: doc, pose: AnimationEvaluator.evaluate(snapshot: doc, clipID: nil, frame: 0))
        let source = PhysicsShapeReader.evaluated([id], in: scene.doc, clipID: nil, tick: 0)[id]!
        func bounds(_ points: [SIMD3<Double>]) -> (SIMD3<Double>, SIMD3<Double>) { (points.reduce(points[0], simd_min), points.reduce(points[0], simd_max)) }
        func placed(_ mesh: MeshHandle, _ m: simd_double4x4) -> [SIMD3<Double>] { shape(of: mesh).points.map { $0.transformed(m) } }
        // Smoothed faces are not flat, and mirroring splits them along the other diagonal. So compare in the world.
        let before = bounds(placed(source, place.matrix)), whole = try source.applyTransform(place.matrix).get().mesh.signedVolume
        let after = bounds(zip(result.pieces, result.meshes).flatMap { placed($1, world[$0.id]!) })
        XCTAssertLessThan(simd_distance(before.0, after.0) + simd_distance(before.1, after.1), 1e-9)
        XCTAssertEqual(result.meshes.reduce(0) { $0 + $1.signedVolume }, whole, accuracy: whole * 1e-6)
        for piece in result.meshes { XCTAssertLessThan(simd_length(piece.bounds.min + piece.bounds.max), simd_length(piece.bounds.max - piece.bounds.min)) }
    }

    func testThePiecesAreFinerAtThePickedPoint() throws {
        var scene = Scene()
        let id = scene.add(.cube(size: [4, 4, 0.5])), corner = SIMD3(2.0, 2, 0.25)
        func near(_ settings: ShatterSettings) throws -> Int {
            try Shatter.result(scene.doc, object: id, settings: settings).pieces.count { simd_distance($0.transform.translation, corner) < 1.5 }
        }
        let even = try near(.init(pieces: 80)), focused = try near(.init(pieces: 80, focus: corner)), most = try near(.init(pieces: 80, focus: corner, focusStrength: 1))
        XCTAssertLessThan(even, 16)
        XCTAssertGreaterThan(focused, 2 * even)
        XCTAssertGreaterThan(most, 40)
        XCTAssertEqual(try near(.init(pieces: 80, focus: corner, focusStrength: 0)), even)
    }

    func testTheSameSettingsGiveTheSamePieces() throws {
        var scene = Scene()
        let id = scene.add(.torus())
        func places(_ seed: UInt64) throws -> [SIMD3<Double>] { try Shatter.result(scene.doc, object: id, settings: .init(pieces: 30, seed: seed)).pieces.map(\.transform.translation) }
        XCTAssertEqual(try places(4), try places(4))
        XCTAssertNotEqual(try places(4), try places(5))
    }

    func testPiecesTakeOverPhysicsAndTheOriginalStops() throws {
        var scene = Scene()
        let id = scene.add(.cube(), physics: .init(mass: 30, friction: 0.9, bounce: 0.4, velocity: [1, 0, 0], angularVelocity: [0, 2, 0], collisionGroups: 6))
        let (doc, result) = try scene.shatter(id, .init(pieces: 10, strength: 5000))
        XCTAssertEqual(doc.objects[id]?.physics?.isEnabled, false)
        XCTAssertEqual(result.pieces.reduce(0) { $0 + $1.physics!.mass }, 30, accuracy: 1e-6)
        for piece in result.pieces {
            let physics = piece.physics!, p = piece.transform.translation
            XCTAssertEqual(physics.kind, .rigid)
            XCTAssertFalse(physics.startsAsleep, "it was about to move, so its pieces do too")
            XCTAssertEqual([physics.friction, physics.bounce], [0.9, 0.4])
            XCTAssertEqual(physics.collisionGroups, 6)
            XCTAssertLessThan(simd_distance(physics.velocity, [1 + 2 * p.z, 0, -2 * p.x]), 1e-9)
        }
        XCTAssertEqual(doc.shatterGroups.first?.strength, 5000)
    }

    func testTheInsideGetsItsOwnMaterialOrTheChosenOne() throws {
        var scene = Scene()
        let id = scene.add(.cube()), (doc, result) = try scene.shatter(id, .init(pieces: 5)), new = try XCTUnwrap(result.insideMaterial)
        XCTAssertNotNil(doc.materials[new.id])
        for (piece, mesh) in zip(result.pieces, result.meshes) {
            XCTAssertEqual(piece.kind.meshData?.materialSlots, [nil, new.id])
            XCTAssertEqual(Set(mesh.faces.map(\.materialSlot)).isSubset(of: [0, 1]), true)
            XCTAssertGreaterThan(area(mesh, slot: 1), 0)
        }
        let stone = MaterialResource(name: "Stone")
        scene.doc.materials[stone.id] = stone
        let chosen = try scene.shatter(id, .init(pieces: 5, insideMaterial: stone.id)).1
        XCTAssertNil(chosen.insideMaterial)
        XCTAssertEqual(chosen.pieces[0].kind.meshData?.materialSlots, [nil, stone.id])
    }

    func testMassFollowsVolumeHoweverFarAway() throws {
        func masses(_ place: SIMD3<Double>) throws -> [Double] {
            var scene = Scene()
            let id = scene.add(.uvSphere(radius: 0.05, segments: 20, rings: 12), at: Transform(translation: place, rotation: .identity, scale: .one), physics: .init(mass: 3))
            return try scene.shatter(id, .init(pieces: 10)).1.pieces.map { $0.physics!.mass }
        }
        let near = try masses(.zero), far = try masses([4000, -2000, 3000])
        XCTAssertEqual(near.count, far.count)
        XCTAssertEqual(near.reduce(0, +), 3, accuracy: 1e-9)
        for (a, b) in zip(near.sorted(), far.sorted()) { XCTAssertEqual(a, b, accuracy: a * 1e-3) }
    }

    func testThereIsOneDefaultStrength() throws {
        XCTAssertEqual(ShatterSettings().strength, ShatterGroup.defaultStrength)
        XCTAssertEqual(ShatterGroup(original: ObjectID(), bonds: []).strength, ShatterGroup.defaultStrength)
        XCTAssertTrue(ShatterGroup.strengthRange.contains(ShatterGroup.defaultStrength))
        // A file without a strength is refused, not given one in silence.
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(ShatterGroup(original: ObjectID(), bonds: []))) as? [String: Any])
        XCTAssertNoThrow(try JSONDecoder().decode(ShatterGroup.self, from: JSONSerialization.data(withJSONObject: fields)))
        fields["strength"] = nil
        XCTAssertThrowsError(try JSONDecoder().decode(ShatterGroup.self, from: JSONSerialization.data(withJSONObject: fields)))
    }

    func testRefusalsLeaveTheDocumentAlone() throws {
        var scene = Scene()
        let sheet = scene.add(.plane()), locked = scene.add(.cube(), locked: true), box = scene.add(.cube()), before = scene.doc.semanticHash()
        func refuses(_ id: ObjectID, _ text: String, _ settings: ShatterSettings = .init(), line: UInt = #line) {
            XCTAssertThrowsError(try scene.shatter(id, settings), line: line) { XCTAssertTrue($0.localizedDescription.contains(text), $0.localizedDescription, line: line) }
        }
        refuses(sheet, "Solidify")
        refuses(locked, "Unlock")
        refuses(box, "2 to 500", .init(pieces: 1))
        refuses(box, "2 to 500", .init(pieces: 501))
        refuses(box, "point", .init(focus: [.nan, 0, 0]))
        refuses(box, "Strength", .init(strength: -1))
        XCTAssertThrowsError(try scene.shatter(ObjectID(), .init()))
        XCTAssertThrowsError(try scene.shatter(box, .init(insideMaterial: MaterialID())))
        XCTAssertEqual(scene.doc.semanticHash(), before)
    }

    func testCancellingStopsWithinHalfASecond() async throws {
        var scene = Scene()
        let id = scene.add(.uvSphere(radius: 1, segments: 400, rings: 240)), doc = scene.doc
        for delay in [0, 50, 400] {
            let task = Task.detached { try Shatter.result(doc, object: id, settings: .init(pieces: 500)) }
            try await Task.sleep(for: .milliseconds(delay))
            let clock = ContinuousClock(), start = clock.now
            task.cancel()
            let result = await task.result
            XCTAssertLessThan(clock.now - start, .milliseconds(500), "after \(delay) ms")
            XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError, "\($0)") }
        }
    }
}
