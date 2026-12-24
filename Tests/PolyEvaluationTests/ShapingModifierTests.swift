import CoreGraphics
import ImageIO
import XCTest
import simd
import PolyCore
@testable import PolyEvaluation

final class ShapingModifierTests: XCTestCase {
    private func grid(_ levels: UInt32 = 4) throws -> MeshHandle {
        try MeshHandle.plane().applySubdivide(levels: levels, preserveBoundaries: true, pinBoundaryCorners: true).get().mesh
    }

    /// A 16-bit gray ramp from black on the left to white on the right.
    private func ramp(_ size: Int = 64) throws -> PolyCore.ImageResource {
        let values = (0..<size * size).map { UInt16(Double($0 % size) / Double(size - 1) * 65535).bigEndian }
        let data = values.withUnsafeBytes { Data($0) }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue | CGBitmapInfo.byteOrder16Big.rawValue)
        let image = try XCTUnwrap(CGImage(width: size, height: size, bitsPerComponent: 16, bitsPerPixel: 16, bytesPerRow: size * 2,
            space: CGColorSpace(name: CGColorSpace.linearGray)!, bitmapInfo: info, provider: XCTUnwrap(CGDataProvider(data: data as CFData)),
            decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let bytes = NSMutableData()
        let file = try XCTUnwrap(CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(file, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(file))
        return PolyCore.ImageResource(name: "Ramp", format: .png, width: size, height: size, encodedBytes: bytes as Data)
    }

    private struct Scene { var snapshot: DocumentSnapshot; let host: ObjectID }

    private func scene(_ mesh: MeshHandle, _ modifiers: [ModifierSpec], images: [PolyCore.ImageResource] = [], groups: [VertexGroup] = []) throws -> Scene {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        scene.meshes[data.meshID] = mesh.clone(withNewID: data.meshID)
        data.modifiers = modifiers
        data.vertexGroups = groups
        for image in images { scene.images[image.id] = image }
        scene.objects[id]?.kind = .mesh(data)
        return Scene(snapshot: scene, host: id)
    }

    private func evaluate(_ scene: Scene, places: [ObjectID: simd_double4x4] = [:], seconds: Double = 0) throws -> EvaluatedStackResult {
        let data = try XCTUnwrap(scene.snapshot.objects[scene.host]?.kind.meshData), mesh = try XCTUnwrap(scene.snapshot.meshes[data.meshID])
        let context = ModifierStackEvaluator.sceneContext(snapshot: scene.snapshot, host: scene.host, data: data, world: matrix_identity_double4x4,
                                                          matrices: places, seconds: seconds)
        return ModifierStackEvaluator.evaluate(baseMesh: mesh, modifiers: data.modifiers, sceneContext: context)
    }

    private func points(_ mesh: MeshHandle) -> [SIMD3<Double>] { mesh.vertices.map { SIMD3(pgVec3d: $0.position) } }

    func testReliefRaisesByTheTypedHeightWithoutSteps() throws {
        let mesh = try grid(5), image = try ramp()
        let relief = ModifierKind.shape(.relief(.init(image: image.id, height: 0.4, direction: .y)))
        let result = try evaluate(scene(mesh, [ModifierSpec(kind: relief)], images: [image]))
        XCTAssertTrue(result.isValid, "\(result.allDiagnostics)")
        let uv = try XCTUnwrap(mesh.uvCoordinates()), before = points(mesh), after = points(result.mesh)
        var checked = 0, heights = Set<Int>()
        for (corner, place) in zip(mesh.corners, uv) where place.x > 0.03 && place.x < 0.97 {
            let i = try XCTUnwrap(mesh.index(ofVertex: corner.vertexID))
            // Pixel centers hold the ramp, so the line through them reaches a little past both ends.
            let expected = (Double(place.x) * 64 - 0.5) / 63 * 0.4
            XCTAssertEqual(after[i].y - before[i].y, expected, accuracy: 2e-5)
            heights.insert(Int(((after[i].y - before[i].y) * 1e6).rounded()))
            checked += 1
        }
        XCTAssertGreaterThan(checked, 1000)
        XCTAssertGreaterThan(heights.count, 25)
    }

    /// Colors painted on the shape itself come through every modifier that keeps its surface.
    func testPaintedColorsComeAlong() throws {
        let plain = try grid(3), image = try ramp(), owners = plain.corners.map(\.vertexID)
        let place = Dictionary(uniqueKeysWithValues: plain.vertices.map { ($0.id, SIMD3<Double>(pgVec3d: $0.position)) })
        // Red on one side and blue on the other, with a hard line between.
        let red = SIMD4<Float>(1, 0, 0, 1), blue = SIMD4<Float>(0, 0, 1, 1)
        let mesh = try plain.addingColorLayer(name: "Paint", colors: owners.map { place[$0]!.x < 0 ? red : blue })
        let half = ModifierReach(.height(.init(axis: .z, from: 0, to: 0.1)))
        let kinds: [(ShapingModifier, ModifierReach?)] = [(.relief(.init(image: image.id)), nil), (.waves(.init(height: 0.1, length: 1)), half), (.triangulate, nil),
                                                          (.hide, half), (.build(.init(progress: 0.5)), nil)]
        for (operation, reach) in kinds {
            var modifier = ModifierSpec(kind: .shape(operation))
            modifier.reach = reach
            let result = try evaluate(scene(mesh, [modifier], images: [image]))
            XCTAssertTrue(result.isValid, "\(operation.name): \(result.allDiagnostics)")
            let layer = try XCTUnwrap(result.mesh.activeColorLayerID, operation.name), colors = try XCTUnwrap(result.mesh.cornerColors(layerID: layer), operation.name)
            let found = Dictionary(uniqueKeysWithValues: result.mesh.vertices.map { ($0.id, SIMD3<Double>(pgVec3d: $0.position)) })
            for (corner, color) in zip(result.mesh.corners, colors) {
                let x = try XCTUnwrap(found[corner.vertexID]).x
                if abs(x) > 0.05 { XCTAssertEqual(color, x < 0 ? red : blue, operation.name) }
            }
        }
    }

    func testReliefNeedsAPictureAndSaysSo() throws {
        let result = try evaluate(scene(grid(), [ModifierSpec(kind: .shape(.relief(.init(image: nil))))]))
        XCTAssertFalse(result.isValid)
        XCTAssertEqual(result.allDiagnostics.first?.message.contains("Choose a picture"), true)
    }

    func testWavesMoveWithTimeAndStayInsideTheirHeight() throws {
        let mesh = try grid(), waves = ModifierSpec(kind: .shape(.waves(.init(height: 0.1, length: 0.5, speed: 0.5))))
        let world = try scene(mesh, [waves])
        let start = try evaluate(world), half = try evaluate(world, seconds: 0.5), round = try evaluate(world, seconds: 1)
        XCTAssertNotEqual(start.contentKey, half.contentKey)
        XCTAssertLessThanOrEqual(points(start.mesh).map { abs($0.y) }.max()!, 0.1 + 1e-9)
        for ((a, b), c) in zip(zip(points(start.mesh), points(half.mesh)), points(round.mesh)) {
            XCTAssertEqual(a.y, -b.y, accuracy: 1e-9)
            XCTAssertEqual(a.y, c.y, accuracy: 1e-9)
        }
    }

    func testHideLeavesOutTheAreaAndNothingElse() throws {
        let mesh = try grid(3)
        let right = VertexWeights(Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, $0.position.x > -0.001 ? Float(1) : 0) }))
        let group = VertexGroup(name: "Right", weights: right)
        func hidden(_ inverted: Bool) throws -> MeshHandle {
            let result = try evaluate(scene(mesh, [ModifierSpec(kind: .shape(.hide), reach: .init(.group(group.id), inverted: inverted))], groups: [group]))
            XCTAssertTrue(result.isValid, "\(result.allDiagnostics)")
            return result.mesh
        }
        let left = try hidden(false), other = try hidden(true)
        XCTAssertGreaterThan(left.faceCount, 0)
        XCTAssertEqual(left.faceCount + other.faceCount, mesh.faceCount, accuracy: 8)
        XCTAssertLessThan(points(left).map(\.x).max()!, 0.2)
        let untouched = try evaluate(scene(mesh, [ModifierSpec(kind: .shape(.hide))]))
        XCTAssertEqual(untouched.mesh.faceCount, mesh.faceCount)
    }

    func testHidingEverythingLeavesAnEmptyMesh() throws {
        let area = ModifierReach(.height(.init(from: -10, to: -9)))
        let result = try evaluate(scene(.cube(), [ModifierSpec(kind: .shape(.hide), reach: area)]))
        XCTAssertTrue(result.isValid, "\(result.allDiagnostics)")
        XCTAssertEqual(result.mesh.faceCount, 0)
    }

    func testTriangulateLeavesOnlyTriangles() throws {
        let result = try evaluate(scene(.cube(), [ModifierSpec(kind: .shape(.triangulate))]))
        XCTAssertEqual(result.mesh.faceCount, 12)
        XCTAssertTrue(result.mesh.faces.allSatisfy { $0.cornerCount == 3 })
    }

    func testBuildUpRisesWithTheTimeline() throws {
        let mesh = try MeshHandle.cube().applySubdivide(levels: 3, preserveBoundaries: true).get().mesh
        let world = try scene(mesh, [ModifierSpec(kind: .shape(.build(.init(seconds: 2, start: 1))))])
        let counts = try [0, 1, 1.5, 2, 2.5, 3, 9].map { try evaluate(world, seconds: $0).mesh.faceCount }
        XCTAssertEqual(counts, counts.sorted())
        XCTAssertEqual(counts[1], 0)
        XCTAssertEqual(counts[3], mesh.faceCount / 2)
        XCTAssertEqual(counts.last, mesh.faceCount)
        let middle = try evaluate(world, seconds: 2).mesh
        XCTAssertLessThan(points(middle).map(\.y).max()!, 0.3)
    }

    func testBuildUpKeepsPartsWhole() throws {
        let bricks = try MeshHandle.cube().applyArray(count: 6, offset: [3, 0, 0], rotationDegrees: .zero, scale: [1, 1, 1]).get().mesh
        for order in BuildSettings.Order.allCases {
            let result = try evaluate(scene(bricks, [ModifierSpec(kind: .shape(.build(.init(order: order, wholeParts: true, progress: 0.5))))]))
            XCTAssertEqual(result.mesh.faceCount, 18, order.rawValue)
            XCTAssertTrue(try result.mesh.inspect().get().isWatertight)
        }
    }

    func testBendBetweenReachesBothObjectsAndFollowsThem() throws {
        let hose = try MeshHandle.cube().applySubdivide(levels: 4, preserveBoundaries: true).get().mesh
        var world = try scene(hose, [])
        let a = SceneObject(name: "A", collectionID: world.snapshot.rootCollectionID, kind: .empty)
        let b = SceneObject(name: "B", collectionID: world.snapshot.rootCollectionID, kind: .empty)
        for object in [a, b] { world.snapshot.objects[object.id] = object }
        guard case .mesh(var data) = world.snapshot.objects[world.host]!.kind else { return XCTFail() }
        data.modifiers = [ModifierSpec(kind: .shape(.span(.init(from: a.id, to: b.id, sag: 1))))]
        world.snapshot.objects[world.host]!.kind = .mesh(data)
        for end in [SIMD3<Double>(6, 2, 0), SIMD3(4, -1, 3)] {
            let places = [a.id: Transform(translation: [-2, 1, 0]).matrix, b.id: Transform(translation: end).matrix]
            let result = try evaluate(world, places: places)
            XCTAssertTrue(result.isValid, "\(result.allDiagnostics)")
            let moved = points(result.mesh)
            XCTAssertLessThan(moved.map { simd_distance($0, [-2, 1, 0]) }.min()!, 1.2)
            XCTAssertLessThan(moved.map { simd_distance($0, end) }.min()!, 1.2)
            XCTAssertLessThan(moved.map(\.y).min()!, min(1, end.y))
        }
        let lost = try evaluate(world, places: [a.id: matrix_identity_double4x4])
        XCTAssertFalse(lost.isValid)
    }

    func testASnowLineStaysInPlaceWhenTheShapeChanges() throws {
        let area = ModifierReach(.height(.init(from: 0, to: 0)))
        let push = ModifierSpec(kind: .displace(strength: 0.3, scale: 2, octaves: 2, seed: 3), reach: area)
        for levels in [UInt32(2), 4] {
            let mesh = try MeshHandle.cube().applySubdivide(levels: levels, preserveBoundaries: true).get().mesh
            let result = try evaluate(scene(mesh, [push]))
            XCTAssertTrue(result.isValid, "\(result.allDiagnostics)")
            var moved = 0
            for (before, after) in zip(points(mesh), points(result.mesh)) {
                if before.y < 0 { XCTAssertEqual(simd_distance(before, after), 0, accuracy: 1e-9) } else if before != after { moved += 1 }
            }
            XCTAssertGreaterThan(moved, 4)
        }
    }

    func testAreasNearAnObjectAndFromAPicture() throws {
        let mesh = try grid(), image = try ramp()
        var world = try scene(mesh, [], images: [image])
        let marker = SceneObject(name: "Marker", collectionID: world.snapshot.rootCollectionID, kind: .empty)
        world.snapshot.objects[marker.id] = marker
        guard case .mesh(var data) = world.snapshot.objects[world.host]!.kind else { return XCTFail() }
        let raise = ModifierKind.shape(.waves(.init(height: 0.2, length: 100, speed: 0, shift: 0.75)))
        func lift(_ source: ModifierReach.Source) throws -> [Double] {
            data.modifiers = [ModifierSpec(kind: raise, reach: .init(source))]
            world.snapshot.objects[world.host]!.kind = .mesh(data)
            let result = try evaluate(world, places: [marker.id: Transform(translation: [0.5, 0, 0.5]).matrix])
            XCTAssertTrue(result.isValid, "\(result.allDiagnostics)")
            return points(result.mesh).map(\.y)
        }
        for (point, y) in zip(points(mesh), try lift(.near(.init(object: marker.id, full: 0.1, end: 0.4)))) {
            let distance = simd_distance(point, [0.5, 0, 0.5])
            if distance > 0.41 { XCTAssertEqual(y, 0, accuracy: 1e-9) } else if distance < 0.1 { XCTAssertEqual(y, 0.2, accuracy: 0.01) }
        }
        let bright = try lift(.picture(.init(image: image.id)))
        XCTAssertGreaterThan(bright.max()!, 0.18)
        XCTAssertLessThan(bright.min()!, 0.02)
    }

    func testEveryNumberCanBeReadSetAndKeyed() throws {
        let kinds: [ShapingModifier] = [.relief(.init(image: nil)), .waves(.init()), .span(.init(from: nil, to: nil)), .build(.init()), .hide, .triangulate]
        for kind in kinds {
            var spec = ModifierSpec(kind: .shape(kind))
            for number in spec.numbers {
                let middle = min(number.range.upperBound, max(number.range.lowerBound, 0.25))
                spec[number: number.key] = middle
                XCTAssertEqual(spec[number: number.key], middle, "\(kind.name) \(number.key)")
            }
        }
        let build = ModifierSpec(kind: .shape(.build(.init())))
        var world = try scene(.cube(), [build])
        let path = AnimatedPath(world.host.rawValue, .modifierNumber, element: build.id.rawValue, key: "progress")
        XCTAssertEqual(try path.defaultValue(in: world.snapshot, custom: []), 0.5)
        world.snapshot.propertyAnimation = PropertyAnimation(drivers: [.init(target: path, expression: "time * 2 + 0.25")])
        let packet = SceneEvaluator().evaluate(snapshot: world.snapshot, clipID: nil, tick: 0)
        let shown = try XCTUnwrap(packet.instances.first { $0.objectID == world.host })
        XCTAssertEqual(packet.meshes[shown.contentKey]?.displayMesh.indexCount, 12) // two of the six faces
    }

    func testCommandsRefuseWhatCannotWork() throws {
        let world = try scene(.cube(), [])
        func add(_ spec: ModifierSpec) throws { _ = try DocumentReducer.apply(command: .addModifier(objectID: world.host, modifier: spec), to: world.snapshot, selection: .init()).get() }
        XCTAssertNoThrow(try add(ModifierSpec(kind: .shape(.waves(.init())))))
        XCTAssertThrowsError(try add(ModifierSpec(kind: .shape(.waves(.init(length: 0))))))
        XCTAssertThrowsError(try add(ModifierSpec(kind: .shape(.relief(.init(image: ImageID()))))))
        XCTAssertThrowsError(try add(ModifierSpec(kind: .shape(.span(.init(from: world.host, to: nil))))))
        XCTAssertThrowsError(try add(ModifierSpec(kind: .shape(.triangulate), reach: .init(.mask))))
        XCTAssertThrowsError(try add(ModifierSpec(kind: .shape(.hide), reach: .init(.near(.init(object: ObjectID()))))))
    }

    // MARK: Following, bodies and projected pictures

    private func adding(_ objects: [SceneObject], to world: inout Scene, _ modifiers: [ModifierSpec]) throws {
        for object in objects { world.snapshot.objects[object.id] = object }
        guard case .mesh(var data)? = world.snapshot.objects[world.host]?.kind else { return XCTFail("no mesh") }
        data.modifiers = modifiers
        world.snapshot.objects[world.host]!.kind = .mesh(data)
    }

    func testFollowMovesClothingWithABodyAndKeepsItsDistance() throws {
        let body = try MeshHandle.cube().applySubdivide(levels: 3, preserveBoundaries: true).get().mesh
        let shirt = try body.moving(to: points(body).map { $0 * 1.1 }).get()
        // The body bends sideways, more the higher it is.
        let posed = try body.moving(to: points(body).map { p in
            let turn = simd_quatd(angle: 0.6 * (p.y + 0.5), axis: [0, 0, 1])
            return turn.act(p)
        }).get()
        for manner in [FollowSettings.Manner.surface, .cage] {
            let settings = FollowSettings(target: ObjectID(), manner: manner, place: matrix_identity_double4x4, smoothing: 0)
            let still = try FollowEvaluation.positions(of: shirt, settings: settings, place: matrix_identity_double4x4, rest: body, posed: body)
            for (a, b) in zip(points(shirt), still) { XCTAssertEqual(simd_distance(a, b), 0, accuracy: 1e-5) }
            let moved = try FollowEvaluation.positions(of: shirt, settings: settings, place: matrix_identity_double4x4, rest: body, posed: posed)
            let gaps = zip(moved, points(posed)).map { simd_distance($0, $1) }, before = zip(points(shirt), points(body)).map { simd_distance($0, $1) }
            for (gap, old) in zip(gaps, before) { XCTAssertEqual(gap, old, accuracy: 0.06, manner.rawValue) }
            XCTAssertGreaterThan(zip(moved, points(shirt)).map { simd_distance($0, $1) }.max()!, 0.2)
        }
    }

    func testFollowKeepsTheShapeAtRestWhateverTheSmoothing() throws {
        let body = try MeshHandle.cube().applySubdivide(levels: 3, preserveBoundaries: true).get().mesh
        let shirt = try body.moving(to: points(body).map { $0 * 1.1 }).get()
        for smoothing in [1, 10] {
            let settings = FollowSettings(target: ObjectID(), place: matrix_identity_double4x4, smoothing: smoothing)
            let still = try FollowEvaluation.positions(of: shirt, settings: settings, place: matrix_identity_double4x4, rest: body, posed: body)
            for (a, b) in zip(points(shirt), still) { XCTAssertEqual(simd_distance(a, b), 0, accuracy: 1e-6) }
        }
    }

    func testFollowWholeObjectAndReach() throws {
        let mesh = try grid(3), place = Transform(translation: [1, 2, 3]).matrix
        let whole = FollowSettings(target: ObjectID(), manner: .object, place: matrix_identity_double4x4)
        for (a, b) in zip(points(mesh), try FollowEvaluation.positions(of: mesh, settings: whole, place: place, rest: nil, posed: nil)) {
            XCTAssertEqual(simd_distance(a + SIMD3(1, 2, 3), b), 0, accuracy: 1e-9)
        }
        let far = try MeshHandle.cube().moving(to: points(.cube()).map { $0 + SIMD3(50, 0, 0) }).get()
        let near = FollowSettings(target: ObjectID(), place: matrix_identity_double4x4, reach: 0.5)
        XCTAssertThrowsError(try FollowEvaluation.positions(of: mesh, settings: near, place: place, rest: far, posed: far))
    }

    func testFollowGoesThroughTheWholeSceneWithShapeKeys() throws {
        let body = try MeshHandle.cube().applySubdivide(levels: 2, preserveBoundaries: true).get().mesh
        var world = try scene(try body.moving(to: points(body).map { $0 * 1.1 }).get(), [])
        let meshID = MeshID(), key = ShapeKey(name: "Up", weight: 1, vertexDeltas: Dictionary(uniqueKeysWithValues: body.vertices.map { ($0.id, SIMD3<Double>(0, 2, 0)) }))
        world.snapshot.meshes[meshID] = body.clone(withNewID: meshID)
        var data = MeshObjectData(meshID: meshID)
        data.shapeKeys = [key]
        let target = SceneObject(name: "Body", collectionID: world.snapshot.rootCollectionID, kind: .mesh(data))
        world.snapshot.objects[target.id] = target
        let follow = FollowSettings.fitted(to: target.id, host: world.host, in: world.snapshot)
        try adding([], to: &world, [ModifierSpec(kind: .shape(.follow(follow)))])
        let packet = SceneEvaluator().evaluate(snapshot: world.snapshot, clipID: nil, tick: 0)
        let shown = try XCTUnwrap(packet.instances.first { $0.objectID == world.host })
        let heights = try XCTUnwrap(packet.meshes[shown.contentKey]?.displayMesh).vertices.map { Double($0.position.y) } // kept by the packet
        XCTAssertEqual((heights.min()! + heights.max()!) / 2, 2, accuracy: 0.05)
    }

    /// Balls of growing size around each other, each following the one inside. The innermost rises by its shape key.
    private func layers(_ count: Int, innermost: [ModifierSpec] = [], extra: [ModifierSpec] = [], up: Double = 2) throws -> (snapshot: DocumentSnapshot, ids: [ObjectID]) {
        var scene = DocumentSnapshot.makeEmpty(), ids = [ObjectID]()
        let ball = try MeshHandle.cube().applySubdivide(levels: 2, preserveBoundaries: true).get().mesh
        for i in 0..<count {
            let mesh = try ball.moving(to: points(ball).map { $0 * (1 + 0.1 * Double(i)) }).get().clone(withNewID: MeshID())
            var data = MeshObjectData(meshID: mesh.meshID)
            scene.meshes[mesh.meshID] = mesh
            if i == 0 {
                data.modifiers = innermost
                data.shapeKeys = [ShapeKey(name: "Up", weight: 1, vertexDeltas: Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3<Double>(0, up, 0)) }))]
            }
            let object = SceneObject(name: "Layer \(i)", collectionID: scene.rootCollectionID, kind: .mesh(data))
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
            if i > 0 {
                data.modifiers = [ModifierSpec(kind: .shape(.follow(.fitted(to: ids[i - 1], host: object.id, in: scene))))] + extra
                scene.objects[object.id]?.kind = .mesh(data)
            }
            ids.append(object.id)
        }
        return (scene, ids)
    }

    private func shown(_ id: ObjectID, in scene: DocumentSnapshot, frame: Int = 0) throws -> [SIMD3<Double>] {
        let packet = try SceneEvaluator().evaluate(snapshot: scene, frame: frame, quality: .full)
        return points(try XCTUnwrap(packet.instances.first { $0.objectID == id }.flatMap { packet.meshes[$0.contentKey] }).meshHandle)
    }

    /// A coat over a jacket over a shirt over a body.
    func testClothingFollowsClothingThatFollowsABody() throws {
        for extra in [[], [ModifierSpec(kind: .subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true))]] {
            let (scene, ids) = try layers(4, extra: extra), still = try layers(4, extra: extra, up: 0)
            for i in 1..<4 {
                let rest = try shown(still.ids[i], in: still.snapshot), moved = try shown(ids[i], in: scene)
                XCTAssertEqual(rest.count, moved.count)
                XCTAssertLessThan(zip(rest, moved).map { simd_distance($0 + [0, 2, 0], $1) }.max() ?? 1, 1e-6, "layer \(i)")
            }
        }
    }

    /// What the body's own modifiers do to it carries the clothing along.
    func testClothingFollowsTheModifiersOfABody() throws {
        func waves(_ height: Double) -> [ModifierSpec] { [ModifierSpec(kind: .shape(.waves(.init(height: height, length: 3, speed: 1))))] }
        // Hardly any waves instead of none, so that the points of both bodies come in the same order.
        let calm = try layers(2, innermost: waves(1e-9), up: 0), (scene, ids) = try layers(2, innermost: waves(0.3), up: 0)
        let body = zip(try shown(calm.ids[0], in: calm.snapshot, frame: 7), try shown(ids[0], in: scene, frame: 7)).map { $1 - $0 }
        let shirt = zip(try shown(calm.ids[1], in: calm.snapshot, frame: 7), try shown(ids[1], in: scene, frame: 7)).map { $1 - $0 }
        XCTAssertGreaterThan(body.map { simd_length($0) }.max()!, 0.05)
        XCTAssertLessThan(zip(body, shirt).map { simd_distance($0, $1) }.max()!, 0.1)
        XCTAssertGreaterThan(shirt.map { simd_length($0) }.max()!, 0.05)
    }

    /// Thick cloth on a bent knee folds a face here and there. It stays thick, and what is worn over it stays in place.
    func testThicknessKeepsGoingWhereClothFolds() throws {
        let flat = try grid(4)
        let creased = try flat.moving(to: points(flat).enumerated().map { i, p in p + [0, 0.06 * sin(Double(i * i) * 1.7), 0] }).get()
        func thick(_ mesh: MeshHandle) throws -> MeshHandle { try mesh.applySolidify(thickness: 1, offset: 0, createRim: true).get().mesh }
        let calm = try thick(flat), folded = try thick(creased)
        XCTAssertGreaterThan(folded.faceCount, calm.faceCount, "nothing folded, so this tests nothing")
        XCTAssertEqual(folded.vertexCount, calm.vertexCount)
        XCTAssertTrue(try folded.inspect().get().isWatertight)
        XCTAssertTrue(FollowedMesh.isAlike(calm, folded))
        XCTAssertTrue(FollowedMesh.isAlike(flat, try flat.commitTriangulate().get().mesh))
        XCTAssertFalse(FollowedMesh.isAlike(calm, flat))
        let part = try creased.applySolidify(thickness: 1, offset: 0, createRim: true, within: [Float](repeating: 1, count: creased.vertexCount)).get().mesh
        XCTAssertEqual(part.faceCount, folded.faceCount)
    }

    func testTwoObjectsThatFollowEachOtherStillShow() throws {
        var (scene, ids) = try layers(3)
        guard case .mesh(var data)? = scene.objects[ids[1]]?.kind else { return XCTFail() }
        data.modifiers = [ModifierSpec(kind: .shape(.follow(.fitted(to: ids[2], host: ids[1], in: scene))))]
        scene.objects[ids[1]]?.kind = .mesh(data)
        for id in ids { XCTAssertTrue(try shown(id, in: scene).allSatisfy { $0.x.isFinite && $0.y.isFinite }) }
    }

    func testBodyFromEdgesIsOneClosedRoundShape() throws {
        let frame = try MeshHandle.cube()
        let result = try evaluate(scene(frame, [ModifierSpec(kind: .shape(.body(.init(radius: 0.1, detail: 10, smoothing: 4))))]))
        XCTAssertTrue(result.isValid, "\(result.allDiagnostics)")
        XCTAssertTrue(try result.mesh.inspect().get().isWatertight)
        let low = points(frame).map(\.x).min()!, shown = points(result.mesh).map(\.x).min()!
        XCTAssertEqual(low - shown, 0.1, accuracy: 0.03)
        let thin = try evaluate(scene(frame, [ModifierSpec(kind: .shape(.body(.init(radius: 0.0001))))]))
        XCTAssertFalse(thin.isValid)
    }

    func testProjectedPictureStaysInPlaceWhenTheMeshChanges() throws {
        let projector = ObjectID()
        for levels in [UInt32(1), 4] {
            let mesh = try grid(levels)
            var world = try scene(mesh, [])
            let object = SceneObject(id: projector, name: "Projector", collectionID: world.snapshot.rootCollectionID, kind: .empty)
            try adding([object], to: &world, [ModifierSpec(kind: .shape(.project(.init(source: projector, width: 2))))])
            // Turned to look down on the plane.
            let place = simd_double4x4(simd_quatd(angle: -.pi / 2, axis: [1, 0, 0]))
            let result = try evaluate(world, places: [projector: place])
            XCTAssertTrue(result.isValid, "\(result.allDiagnostics)")
            let uv = try XCTUnwrap(result.mesh.uvCoordinates())
            for (corner, place) in zip(result.mesh.corners, uv) {
                let p = try XCTUnwrap(result.mesh.index(ofVertex: corner.vertexID).map { points(result.mesh)[$0] })
                XCTAssertEqual(Double(place.x), p.x / 2 + 0.5, accuracy: 1e-5)
                XCTAssertEqual(Double(place.y), -p.z / 2 + 0.5, accuracy: 1e-5)
            }
        }
    }
}

extension ShapingModifierTests {
    func testTheAreaPreviewFollowsTheStackBelowIt() throws {
        var world = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(world.objects.values.first { $0.kind.meshData != nil }?.id)
        var data = try XCTUnwrap(world.objects[id]?.kind.meshData)
        world.meshes[data.meshID] = MeshHandle.cube().clone(withNewID: data.meshID)
        let limited = ModifierSpec(kind: .smooth(factor: 0.5, iterations: 1), reach: .init(.height(.init(from: 0, to: 0))))
        let whole = ModifierSpec(kind: .shape(.triangulate))
        data.modifiers = [ModifierSpec(kind: .subdivide(levels: 2, viewportLevels: nil, preserveBoundaries: true)), limited, whole]
        world.objects[id]?.kind = .mesh(data)
        let packet = SceneEvaluator().evaluate(snapshot: world, clipID: nil, tick: 0)
        let area = try XCTUnwrap(ModifierAreaPreview.make(limited.id, on: id, snapshot: world, packet: packet))
        XCTAssertGreaterThan(area.positions.count, 50)
        for (p, weight) in zip(area.positions, area.weights) { XCTAssertEqual(weight, p.y >= 0 ? 1 : 0) }
        XCTAssertNil(try ModifierAreaPreview.make(whole.id, on: id, snapshot: world, packet: packet))
    }
}

final class ApplyingShapingTests: XCTestCase {
    /// Takes the mesh whole: `vertices` is a view that does not keep it.
    private func points(_ mesh: MeshHandle) -> [SIMD3<Double>] { mesh.vertices.map { SIMD3(pgVec3d: $0.position) } }

    /// Applying keeps the shape on screen, with the body posed by its bones.
    func testApplyingFollowKeepsThePose() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID, body = try PrimitiveKind.cylinder().makeMesh(id: MeshID()), cloth = body.clone(withNewID: MeshID())
        let bone = JointID(), rig = SkeletonResource(name: "Rig", joints: [JointNode(id: bone, name: "Arm")])
        let binding = MeshSkinBinding(skeletonID: rig.id, vertexWeights: Dictionary(uniqueKeysWithValues: body.vertices.map { ($0.id, VertexSkinInfluence()) }))
        let person = SceneObject(name: "Body", collectionID: root, kind: .mesh(.init(meshID: body.meshID, skinBinding: binding)))
        var shirt = SceneObject(name: "Shirt", collectionID: root, kind: .mesh(.init(meshID: cloth.meshID)))
        scene.meshes = [body.meshID: body, cloth.meshID: cloth]
        scene.skeletons = [rig.id: rig]
        scene.objects = [person.id: person, shirt.id: shirt]
        scene.objectOrder = [person.id, shirt.id]
        scene.collections[root]?.objectIDs = scene.objectOrder
        let follow = ModifierSpec(kind: .shape(.follow(.fitted(to: person.id, host: shirt.id, in: scene))))
        guard case .mesh(var data) = shirt.kind else { return XCTFail() }
        data.modifiers = [follow]
        shirt.kind = .mesh(data)
        scene.objects[shirt.id] = shirt
        scene.skeletons[rig.id]?.joints[0].restLocalTransform = Transform(rotation: Quatd(axis: [0, 0, 1], angleRadians: 0.6))
        let shown = try SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full)
        let live = points(try XCTUnwrap(shown.instances.first { $0.objectID == shirt.id }.flatMap { shown.meshes[$0.contentKey] }).meshHandle)
        let applied = points(try ModifierStackEvaluator.applyThrough(modifierID: follow.id, on: shirt.id, snapshot: scene, clipID: nil, frame: 0).mesh)
        XCTAssertGreaterThan(zip(applied, cloth.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }).map { simd_distance($0, $1) }.max() ?? 0, 0.1, "the shirt moved with the body")
        XCTAssertLessThan(zip(applied, live).map { simd_distance($0, $1) }.max() ?? 1, 1e-9)
    }
}

final class BuildUpTests: XCTestCase {
    /// Loose faces may touch at one corner on the way. Every moment still has to show.
    func testEveryMomentOfEveryOrderIsValid() throws {
        for mesh in [try MeshHandle.cube().subdivideFaces(faceIDs: nil, cuts: 7).get(), try PrimitiveKind.uvSphere().makeMesh(id: MeshID())] {
            for order in BuildSettings.Order.allCases {
                for progress in [0.0, 0.1, 0.35, 0.6, 0.9, 1] {
                    let result = ModifierStackEvaluator.evaluate(baseMesh: mesh, modifiers: [ModifierSpec(kind: .shape(.build(.init(order: order, seed: 3, progress: progress))))])
                    XCTAssertTrue(result.isValid, "\(order) at \(progress): \(result.allDiagnostics.map(\.message))")
                    XCTAssertEqual(Double(result.mesh.faceCount), Double(mesh.faceCount) * progress, accuracy: 1)
                }
            }
        }
    }

    /// A painted area can leave parts that touch in one point.
    func testHidingScatteredFacesKeepsTheRest() throws {
        let mesh = try PrimitiveKind.plane(width: 2, depth: 2, segX: 2, segZ: 2).makeMesh(id: MeshID())
        let kept = try mesh.removing(faces: [mesh.faces[0].id, mesh.faces[3].id])
        XCTAssertEqual(Set(kept.faces.map(\.id)), [mesh.faces[1].id, mesh.faces[2].id])
        XCTAssertEqual(kept.vertexCount, 8, "the shared corner is split")
        XCTAssertTrue(kept.validate().isValid)
    }
}
