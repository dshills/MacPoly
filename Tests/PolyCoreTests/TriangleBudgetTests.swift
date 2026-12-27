@testable import PolyCore
import PolyAutomation
import PolyGeometry
import simd
import XCTest

/// A mesh with fewer triangles keeps what the artist put on it.
final class TriangleBudgetTests: XCTestCase {
    /// A finely divided box: hard edges, two materials and two UV maps.
    private func box() throws -> MeshHandle {
        let n = 12
        var points = [SIMD3<Double>](), faces = [UInt32](), uvs = [SIMD2<Float>](), slots = [UInt32](), known = [SIMD3<Double>: UInt32]()
        for side in 0..<6 {
            let axis = side / 2, sign = side % 2 == 0 ? 1.0 : -1.0
            func at(_ i: Int, _ j: Int) -> SIMD3<Double> {
                var p = SIMD3<Double>.zero
                p[axis] = sign
                p[(axis + 1) % 3] = Double(2 * i - n) / Double(n)
                p[(axis + 2) % 3] = Double(2 * j - n) / Double(n) * sign
                return p
            }
            for i in 0..<n { for j in 0..<n {
                for (a, b) in [(i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)] {
                    let p = at(a, b)
                    if known[p] == nil { known[p] = UInt32(points.count); points.append(p) }
                    faces.append(known[p]!)
                    uvs.append([(Float(side % 3) + Float(a) / Float(n)) / 3, (Float(side / 3) + Float(b) / Float(n)) / 2])
                }
                slots.append(axis == 1 ? 1 : 0)
            } }
        }
        let mesh = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 4, count: slots.count), faceVertexIndices: faces, cornerUVs: uvs, faceMaterialSlots: slots).get().mesh
        let place = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3<Double>(pgVec3d: $0.position)) })
        let hard = mesh.edges.filter { edge in
            let a = place[edge.v0]!, b = place[edge.v1]!
            return (0..<3).count { abs(a[$0]) == 1 && a[$0] == b[$0] } >= 2
        }
        XCTAssertEqual(hard.count, 12 * n)
        let sharp = try mesh.setEdgeFlags(edgeIDs: hard.map(\.id), setFlags: UInt32(PG_EDGE_SHARP.rawValue)).get().mesh
        return try sharp.addingUVLayer(name: "Light", coordinates: uvs.map { $0 * 0.5 })
    }

    private func scene(_ mesh: MeshHandle, _ change: (inout MeshObjectData) -> Void = { _ in }) -> (DocumentSnapshot, ObjectID) {
        var scene = DocumentSnapshot.makeEmpty(), data = MeshObjectData(meshID: mesh.meshID)
        change(&data)
        let object = SceneObject(name: "Part", collectionID: scene.rootCollectionID, kind: .mesh(data))
        scene.meshes[mesh.meshID] = mesh
        scene.objects[object.id] = object
        scene.objectOrder = [object.id]
        scene.collections[scene.rootCollectionID]?.objectIDs = [object.id]
        return (scene, object.id)
    }

    private func apply(_ command: DocumentCommand, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    /// The signed volume of every closed piece. It is negative when the faces look inwards.
    private func volumes(_ mesh: MeshHandle) throws -> [Double] {
        let corners = Array(mesh.corners), place = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3<Double>(pgVec3d: $0.position)) })
        var up = Dictionary(uniqueKeysWithValues: place.keys.map { ($0, $0) }), sides = [Set<UInt64>: Int]()
        func root(_ v: UInt64) -> UInt64 {
            var v = v
            while up[v]! != v { v = up[v]! }
            return v
        }
        let rings = mesh.faces.map { face in (0..<Int(face.cornerCount)).map { corners[Int(face.cornerStart) + $0].vertexID } }
        for ring in rings { for (i, v) in ring.enumerated() {
            let next = ring[(i + 1) % ring.count]
            sides[[v, next], default: 0] += 1
            up[root(v)] = root(next)
        } }
        let open = Set(sides.filter { $0.value != 2 }.flatMap(\.key).map(root))
        var sums = [UInt64: Double]()
        for ring in rings {
            let part = root(ring[0]), middle = place[part]!, p = ring.map { place[$0]! - middle }
            for i in 1..<ring.count - 1 { sums[part, default: 0] += simd_dot(p[0], simd_cross(p[i], p[i + 1])) / 6 }
        }
        return sums.filter { !open.contains($0.key) }.map(\.value)
    }

    private func area(_ mesh: MeshHandle, slot: UInt32) -> Double {
        let corners = Array(mesh.corners), place = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3<Double>(pgVec3d: $0.position)) })
        return mesh.faces.filter { $0.materialSlot == slot }.reduce(0) { sum, face in
            let ring = (0..<Int(face.cornerCount)).map { place[corners[Int(face.cornerStart) + $0].vertexID]! }
            return sum + (1..<ring.count - 1).reduce(0) { $0 + simd_length(simd_cross(ring[$1] - ring[0], ring[$1 + 1] - ring[0])) / 2 }
        }
    }

    func testABoxStaysABoxWithItsMapsMaterialsAndSharpEdges() throws {
        let (scene, id) = scene(try box()), made = try scene.triangleBudget(.init(triangles: 60), for: id)
        XCTAssertEqual(made.before, 1728)
        XCTAssertLessThanOrEqual(made.after, 60)
        XCTAssertGreaterThanOrEqual(made.after, 56)
        XCTAssertEqual(made.after, made.mesh.triangleCount)
        XCTAssertEqual(area(made.mesh, slot: 0), 16, accuracy: 1e-6)
        XCTAssertEqual(area(made.mesh, slot: 1), 8, accuracy: 1e-6)
        XCTAssertEqual(made.mesh.uvLayers.map(\.name), scene.meshes.values.first?.uvLayers.map(\.name))
        let place = Dictionary(uniqueKeysWithValues: made.mesh.vertices.map { ($0.id, SIMD3<Double>(pgVec3d: $0.position)) })
        let sharp = made.mesh.edges.filter { $0.flags & UInt32(PG_EDGE_SHARP.rawValue) != 0 }
        XCTAssertEqual(sharp.reduce(0) { $0 + simd_distance(place[$1.v0]!, place[$1.v1]!) }, 24, accuracy: 1e-6)
        // On a flat side a picture has to stay where it was. Side 0 maps y and z to the first third.
        let coordinates = try XCTUnwrap(made.mesh.uvCoordinates(layerID: made.mesh.uvLayers[0].id)), light = try XCTUnwrap(made.mesh.uvCoordinates(layerID: made.mesh.uvLayers[1].id))
        for face in made.mesh.faces {
            let corners = (0..<Int(face.cornerCount)).map { Int(face.cornerStart) + $0 }, all = Array(made.mesh.corners), points = corners.map { place[all[$0].vertexID]! }
            guard points.allSatisfy({ $0.x == 1 }) else { continue }
            for (corner, p) in zip(corners, points) {
                XCTAssertEqual(coordinates[corner].x, Float((p.y + 1) / 2) / 3, accuracy: 1e-4)
                XCTAssertEqual(coordinates[corner].y, Float((p.z + 1) / 2) / 2, accuracy: 1e-4)
                XCTAssertEqual(light[corner].x, coordinates[corner].x / 2, accuracy: 1e-4)
            }
        }
        XCTAssertTrue(made.mesh.validate().isValid)
    }

    /// Points on one side that have no partner on the other must not stay behind as a heap of needless triangles.
    func testPointsWithoutAPartnerGiveWay() throws {
        let even = try box(), inside = even.vertices.filter { $0.position.x == 1 && abs($0.position.y) < 0.9 && abs($0.position.z) < 0.9 }
        XCTAssertEqual(inside.count, 121)
        let moved = Dictionary(uniqueKeysWithValues: inside.enumerated().map { i, v in
            (v.id, SIMD3<Double>(1, v.position.y + 0.03 * sin(Double(i)), v.position.z + 0.03 * cos(Double(i) * 1.7)))
        })
        let (scene, id) = scene(try even.rebuildingWithPositions(even.vertices.map { moved[$0.id] ?? SIMD3(pgVec3d: $0.position) }).get())
        let made = try scene.triangleBudget(.init(triangles: 12), for: id)
        XCTAssertNotNil(made.mirroredAcross)
        XCTAssertEqual(made.after, 12)
        XCTAssertEqual(made.notes, [], "no line had to give way for them")
        XCTAssertEqual(made.mesh.vertexCount, 8)
        XCTAssertEqual(area(made.mesh, slot: 0) + area(made.mesh, slot: 1), 24, accuracy: 1e-4)
    }

    /// A tube that winds upwards, closed at both ends.
    private func spring() throws -> MeshHandle {
        let around = 4, steps = 40
        var points = [SIMD3<Double>](), counts = [Int](), index = [UInt32]()
        for i in 0...steps {
            let turn = Double(i) / 8 * 2 * .pi, out = SIMD3(cos(turn), 0, sin(turn))
            for k in 0..<around {
                let a = Double(k) / Double(around) * 2 * .pi
                points.append(out * (0.4 + 0.05 * cos(a)) + [0, Double(i) / 8 * 0.25 + 0.05 * sin(a), 0])
            }
        }
        for i in 0..<steps { for k in 0..<around {
            let a = UInt32(i * around + k), b = UInt32(i * around + (k + 1) % around), n = UInt32(around)
            counts.append(4)
            index += [a, a + n, b + n, b]
        } }
        counts += [around, around]
        index += (0..<UInt32(around)).map { $0 } + (0..<UInt32(around)).reversed().map { UInt32(steps * around) + $0 }
        let made = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: counts.map { UInt32($0) }, faceVertexIndices: index).get().mesh
        return try XCTUnwrap(volumes(made).first) > 0 ? made : made.flipNormals().get().mesh
    }

    func testALevelOfDetailKeepsItsPartsWhole() throws {
        let spring = try spring(), full = try XCTUnwrap(volumes(spring).first)
        for (ratio, coverage) in [(0.5, 0.35), (0.25, 0.15), (0.05, 0.1)] {
            let level = try spring.detailLevel(ratio: ratio, screenCoverage: coverage)
            XCTAssertEqual(level.reached, level.mesh.corners.count - 2 * level.mesh.faceCount)
            let left = try volumes(level.mesh)
            XCTAssertEqual(left.count, 1)
            // Neither pressed flat nor with a web between the coils.
            XCTAssertGreaterThan(left[0], full * 0.4)
            XCTAssertLessThan(left[0], full * 1.2)
        }
        let box = try box(), level = try box.detailLevel(ratio: 0.1, screenCoverage: 0.3)
        XCTAssertLessThanOrEqual(level.reached, level.asked)
        XCTAssertEqual(level.mesh.uvLayers.map(\.name), box.uvLayers.map(\.name))
    }

    /// Boards side by side are one surface, so none of them may go, however small they are.
    func testALevelOfDetailLeavesNoHoleInAWallOfPlanks() throws {
        var points = [SIMD3<Double>](), index = [UInt32]()
        func add(_ low: SIMD3<Double>, _ high: SIMD3<Double>) {
            let first = UInt32(points.count)
            for i in 0..<8 { points.append([i & 1 == 0 ? low.x : high.x, i & 2 == 0 ? low.y : high.y, i & 4 == 0 ? low.z : high.z]) }
            index += [0, 2, 3, 1, 4, 5, 7, 6, 0, 1, 5, 4, 2, 6, 7, 3, 0, 4, 6, 2, 1, 3, 7, 5].map { first + $0 }
        }
        add([0, -0.2, 0], [4, 0, 4])
        for i in 0..<20 { add([Double(i) * 0.2, 0.01, 0], [Double(i) * 0.2 + 0.199, 1.5, 0.1]) }
        let wall = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 4, count: index.count / 4), faceVertexIndices: index).get().mesh
        XCTAssertFalse(try volumes(wall).contains { $0 < 0 })
        let level = try wall.detailLevel(ratio: 0.1, screenCoverage: 0.1)
        XCTAssertGreaterThan(level.reached, level.asked)
        XCTAssertEqual(try volumes(level.mesh).count, 21)
    }

    /// The parts of these two turned inside out before.
    func testLevelsOfThePirateCoveStayTheRightWayOut() throws {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Examples/PirateCoveGameSet.macpoly/meshes")
        for name in ["82e6169d-9716-41a2-98c2-118ae7197484", "42bc4b93-e558-447a-8392-12e877424a17"] {
            let mesh = try MeshHandle.decodeMPMesh(data: Data(contentsOf: folder.appending(path: name + ".mpmesh"))).get().mesh
            XCTAssertFalse(try volumes(mesh).contains { $0 < 0 })
            for (ratio, coverage) in [(0.5, 0.25), (0.22, 0.1)] {
                let level = try mesh.detailLevel(ratio: ratio, screenCoverage: coverage)
                XCTAssertFalse(try volumes(level.mesh).contains { $0 < 0 }, "\(name) at \(ratio)")
                XCTAssertLessThan(level.reached, mesh.corners.count - 2 * mesh.faceCount)
                // No large surface goes missing, such as a panel of the tower's roof.
                let full = try volumes(mesh).max()!, left = try volumes(level.mesh).max()!
                XCTAssertGreaterThan(left, full * 0.4, "\(name) at \(ratio)")
            }
            // A plain budget keeps them the right way out too.
            let budget = mesh.reduce(to: (mesh.corners.count - 2 * mesh.faceCount) / 2, symmetric: false)
            XCTAssertFalse(try volumes(XCTUnwrap(budget.mesh)).contains { $0 < 0 })
        }
    }

    func testShapeKeysGroupsAndUndoKeepWorking() throws {
        let mesh = MeshHandle.uvSphere(radius: 1, segments: 48, rings: 24)
        let group = VertexGroup(name: "Top", weights: .init(Dictionary(uniqueKeysWithValues: mesh.vertices.filter { $0.position.y > 0.5 }.map { ($0.id, 1) })))
        // The key moves every point up by its height, so a joined point must do the same.
        let key = ShapeKey(name: "Tall", weight: 0, vertexDeltas: Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, [0, $0.position.y, 0]) }))
        let (scene, id) = scene(mesh) { $0.vertexGroups = [group]; $0.shapeKeys = [key] }
        let made = try scene.triangleBudget(.init(triangles: 300), for: id), after = try apply(made.command, to: scene)
        let data = try XCTUnwrap(after.objects[id]?.kind.meshData), result = try XCTUnwrap(after.meshes[data.meshID])
        XCTAssertLessThanOrEqual(result.triangleCount, 300)
        XCTAssertEqual(data.shapeKeys.count, 1)
        for vertex in result.vertices { XCTAssertEqual(data.shapeKeys[0].vertexDeltas[vertex.id]?.y ?? 0, vertex.position.y, accuracy: 0.08) }
        let weights = data.vertexGroups[0].weights.dense(on: result)
        for (vertex, weight) in zip(result.vertices, weights) {
            if vertex.position.y > 0.75 { XCTAssertGreaterThan(weight, 0.5) }
            if vertex.position.y < 0.25 { XCTAssertLessThan(weight, 0.5) }
        }
    }

    func testAProtectedPartKeepsItsPoints() throws {
        let mesh = MeshHandle.uvSphere(radius: 1, segments: 48, rings: 24), top = mesh.vertices.filter { $0.position.y > 0.5 }
        let group = VertexGroup(name: "Face", weights: .init(Dictionary(uniqueKeysWithValues: top.map { ($0.id, 1) })))
        let (scene, id) = scene(mesh) { $0.vertexGroups = [group] }
        let parts = try scene.budgetParts(named: ["face"], on: id)
        XCTAssertEqual(try scene.budgetParts(named: [group.id.uuidString], on: id), parts)
        func kept(_ protection: Double) throws -> Int {
            let made = try scene.triangleBudget(.init(triangles: 1000, protected: parts, protection: protection), for: id)
            XCTAssertLessThanOrEqual(made.after, 1000)
            return made.mesh.vertices.count { $0.position.y > 0.5 }
        }
        let none = try kept(0), some = try kept(0.8), all = try kept(1)
        XCTAssertGreaterThan(some, none)
        XCTAssertEqual(all, top.count)
    }

    func testRefusalNamesTheSmallestCountAndItWorks() throws {
        let mesh = MeshHandle.uvSphere(radius: 1, segments: 48, rings: 24)
        let group = VertexGroup(name: "Face", weights: .init(Dictionary(uniqueKeysWithValues: mesh.vertices.filter { $0.position.y > 0.5 }.map { ($0.id, 1) })))
        let (scene, id) = scene(mesh) { $0.vertexGroups = [group] }
        var budget = TriangleBudget(triangles: 50, protected: [.group(group.id)], protection: 1)
        XCTAssertThrowsError(try scene.triangleBudget(budget, for: id)) { error in
            guard let refusal = error as? TriangleBudget.Refusal else { return XCTFail("\(error)") }
            XCTAssertTrue(refusal.message.contains("\(refusal.smallest)") && refusal.message.contains("protected"), refusal.message)
            budget.triangles = refusal.smallest
        }
        XCTAssertLessThanOrEqual(try scene.triangleBudget(budget, for: id).after, budget.triangles)
        XCTAssertThrowsError(try scene.budgetParts(named: ["Nose"], on: id)) { XCTAssertTrue($0.localizedDescription.contains("Face"), "\($0)") }
        XCTAssertThrowsError(try scene.triangleBudget(.init(triangles: 2), for: id))
        XCTAssertThrowsError(try scene.triangleBudget(.init(triangles: 100_000), for: id))
    }

    func testAnOpenSheetKeepsItsBorder() throws {
        let (scene, id) = scene(MeshHandle.plane(width: 2, depth: 4, segX: 30, segZ: 30))
        let made = try scene.triangleBudget(.init(triangles: 20), for: id)
        XCTAssertLessThanOrEqual(made.after, 20)
        XCTAssertEqual(area(made.mesh, slot: 0), 8, accuracy: 1e-6)
    }

    func testALargeMeshIsQuick() throws {
        let (scene, id) = scene(MeshHandle.uvSphere(radius: 1, segments: 512, rings: 256)), start = clock()
        let made = try scene.triangleBudget(.init(triangles: 800), for: id)
        XCTAssertLessThanOrEqual(made.after, 800)
        XCTAssertGreaterThan(made.after, 780)
        // Processor time, so that a busy Mac does not count against it.
        XCTAssertLessThan(Double(clock() - start) / Double(CLOCKS_PER_SEC), 20)
    }

    /// Thin triangles crowd around the poles, and both halves meet there.
    func testThinPolesDoNotStopAMirroredMesh() throws {
        for (segments, rings) in [(256, 16), (400, 60), (96, 96)] as [(UInt32, UInt32)] {
            let (scene, id) = scene(MeshHandle.uvSphere(radius: 1, segments: segments, rings: rings)), made = try scene.triangleBudget(.init(triangles: 200), for: id)
            XCTAssertLessThanOrEqual(made.after, 200)
            XCTAssertNotNil(made.mirroredAcross)
        }
    }

    func testScriptsUseTheSameTool() throws {
        let (scene, id) = scene(try box())
        func run(_ settings: [String: Any]) throws -> (reply: [String: Any], after: DocumentSnapshot) {
            let request = try JSONSerialization.data(withJSONObject: ["version": 1, "commands": [["op": "mesh.reduce", "id": id.uuidString].merging(settings) { _, b in b }]] as [String: Any])
            let plan = try AutomationRegistry.prepare(request, snapshot: scene, services: .init())
            let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: plan.reply) as? [String: Any]), results = try XCTUnwrap(reply["results"] as? [[String: Any]])
            return (results[0], try apply(XCTUnwrap(plan.command), to: scene))
        }
        let made = try run(["triangles": 100])
        XCTAssertEqual(made.reply["before"] as? Int, 1728)
        XCTAssertEqual(made.reply["triangles"] as? Int, made.after.meshes.values.first?.triangleCount)
        for wrong in [[:], ["triangles": 100, "keep": 3], ["triangles": 100, "protect": ["Nose"]], ["triangles": 2], ["triangles": 100, "protection": 4]] as [[String: Any]] {
            XCTAssertThrowsError(try run(wrong), "\(wrong)")
        }
    }
}
