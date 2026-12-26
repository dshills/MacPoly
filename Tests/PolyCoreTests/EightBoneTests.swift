@testable import PolyCore
import XCTest
import simd

/// Points that follow more than four bones.
final class EightBoneTests: XCTestCase {
    private typealias Point = VertexSkinInfluence

    private func made(_ shares: [(bone: UInt16, share: Float)], limit: Int = 8) -> Point? { Point(shares: shares, limit: limit) }

    /// A flat sheet, and an armature with ten loose bones around it.
    private func sheet(_ n: Int = 6) throws -> MeshHandle {
        var places = [SIMD3<Double>](), corners = [UInt32]()
        for y in 0...n { for x in 0...n { places.append([Double(x) / Double(n) - 0.5, Double(y) / Double(n), 0]) } }
        for y in 0..<n { for x in 0..<n { let a = UInt32(y * (n + 1) + x), b = a + UInt32(n) + 1; corners += [a, a + 1, b + 1, b] } }
        return try MeshHandle.buildFromRaw(id: MeshID(), positions: places, faceCornerCounts: Array(repeating: 4, count: n * n), faceVertexIndices: corners,
                                           cornerUVs: nil, faceMaterialSlots: nil).get().mesh
    }

    private func rig() -> SkeletonResource {
        var rig = SkeletonResource(name: "Face", joints: (0..<10).map { i in
            JointNode(name: "Bone \(i)", restLocalTransform: Transform(translation: [Double(i) / 9 - 0.5, 0.5, 0.1], rotation: .identity, scale: [1, 1, 1]), boneLength: 0.1)
        })
        rig.recomputeInverseBindMatrices()
        return rig
    }

    private let eight = Point(shares: (0..<8).map { (UInt16($0), Float(8 - $0)) }, limit: 8)!

    private func bound(_ mesh: MeshHandle, _ rig: SkeletonResource) -> MeshSkinBinding {
        MeshSkinBinding(skeletonID: rig.id, vertexWeights: Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, eight) }))
    }

    func testSharesAreAddedSortedAndBroughtToOne() throws {
        let one = try XCTUnwrap(made([(7, 1), (3, 1), (7, 2), (1, 1), (9, 0), (0, 1), (5, 0.5), (2, 0.25)]))
        XCTAssertEqual(one.shares.map(\.bone), [7, 0, 1, 3, 5, 2], "Bone 7 came twice, equal shares go by number, and an empty share is left out.")
        XCTAssertEqual(one.weights.sum() + one.moreWeights.sum(), 1, accuracy: 1e-7)
        XCTAssertEqual(one.total(of: 7), 3 / 6.75, accuracy: 1e-6)
        XCTAssertTrue(one.usesMore)
        XCTAssertEqual(one.slots, 0..<8)
        let backward = made([(2, 0.25), (5, 0.5), (0, 1), (1, 1), (7, 2), (3, 1), (7, 1)])
        XCTAssertEqual(backward, one, "The order in which shares arrive does not matter.")
        XCTAssertEqual(made((0..<12).map { (UInt16($0), 1) }, limit: 20)?.shares.count, 8)
        XCTAssertNil(made([(1, 0)]))

        let four = one.four
        XCTAssertFalse(four.usesMore)
        XCTAssertEqual(four.shares.map(\.bone), [7, 0, 1, 3])
        XCTAssertEqual(four.weights.sum(), 1, accuracy: 1e-7)
        XCTAssertEqual(four.four, four)
    }

    /// Four bones are stored in memory and in JSON as before, with room for the rest behind them.
    func testFourBonesStayAsTheyWere() throws {
        XCTAssertEqual(MemoryLayout<Point>.stride, 48)
        let four = Point(jointIndices: [3, 1, 0, 0], weights: [3, 1, 0, 0])
        let coder = JSONEncoder()
        coder.outputFormatting = .sortedKeys
        XCTAssertEqual(String(data: try coder.encode(four), encoding: .utf8), #"{"jointIndices":[3,1,0,0],"weights":[0.75,0.25,0,0]}"#)
        XCTAssertEqual(four.slots, 0..<4)
        for one in [four, eight] { XCTAssertEqual(try JSONDecoder().decode(Point.self, from: coder.encode(one)), one) }
        let packed = try MeshSkinBinding.pack([0: 0.1, 1: 0.2, 2: 0.3, 3: 0.4, 4: 0.5, 5: 0.6], original: four, locked: [])
        XCTAssertEqual(packed.shares.map(\.bone), [5, 4, 3, 2], "A point with four bones keeps room for four.")
    }

    /// Every tool that writes weights is given points with eight bones, and must not drop any without being asked.
    func testNoToolDropsBones() throws {
        let mesh = try sheet(), rig = rig(), binding = bound(mesh, rig), world = matrix_identity_double4x4
        func check(_ name: String, _ next: MeshSkinBinding, on mesh: MeshHandle, least: Int = 8, line: UInt = #line) {
            XCTAssertTrue(next.weightReport(mesh: mesh, skeleton: rig).isValid, name, line: line)
            for vertex in mesh.vertices { XCTAssertGreaterThanOrEqual(next.vertexWeights[vertex.id]?.shares.count ?? 0, least, name, line: line) }
        }
        check("normalize", try binding.normalized(mesh: mesh, skeleton: rig), on: mesh)
        for (name, tool) in [(String, WeightTool)]([("smooth", .smooth(strength: 0.5, repeats: 3)), ("sharpen", .sharpen(strength: 0.2, repeats: 1)), ("clean", .clean(below: 0.01))]) {
            check(name, try binding.applying(tool, mesh: mesh, world: world, skeleton: rig).binding, on: mesh)
        }
        let limited = try binding.applying(.limit(bones: 4), mesh: mesh, world: world, skeleton: rig).binding
        check("limit", limited, on: mesh, least: 4)
        XCTAssertFalse(limited.usesMoreBones, "Asked for four, it leaves four.")

        let finer = try sheet(9)
        let bare = MeshSkinBinding(skeletonID: rig.id)
        check("transfer", try bare.transferringWeights(from: binding, sourceMesh: mesh, sourceWorld: world, to: finer, world: world, skeleton: rig), on: finer)

        // A ninth bone takes the place of the weakest one.
        let old = binding.paintingWeights(mesh: mesh, worldMatrix: world, jointIndex: 9, jointCount: 10, centerWorld: [0, 0.5, 0], radiusMeters: 3, strength: 0.3, mode: .add)
        XCTAssertGreaterThan(old.result.affectedVertexCount, 0)
        check("paint", old.binding, on: mesh)
        let stroke = try WeightStroke(binding: binding, mesh: mesh, world: world, skeleton: rig)
        XCTAssertFalse(stroke.dab(at: [0, 0.5, 0], joint: 6, brush: .init(radius: 2, strength: 0.4)).isEmpty)
        check("brush", stroke.finished(), on: mesh)

        var scene = DocumentSnapshot.makeEmpty(name: "Face")
        scene.skeletons[rig.id] = rig
        let object = ObjectID()
        scene.objects[object] = SceneObject(id: object, name: "Skin", collectionID: scene.rootCollectionID, kind: .mesh(MeshObjectData(meshID: mesh.meshID, skinBinding: binding)))
        scene.objectOrder = [object]
        scene.meshes[mesh.meshID] = mesh
        let sources = zip(finer.vertices, 0...).flatMap { vertex, i in [MeshVertexSource(vertexID: vertex.id, sourceID: mesh.vertices[i % mesh.vertexCount].id, weight: 0.5),
                                                                        MeshVertexSource(vertexID: vertex.id, sourceID: mesh.vertices[(i + 1) % mesh.vertexCount].id, weight: 0.5)] }
        let commands = scene.carryingVertexData(mesh.meshID, from: mesh, to: finer, sources: sources)
        guard case .bindMeshToSkeleton(_, let carried?)? = commands.first else { return XCTFail("Modeling carries the weights along.") }
        check("modeling", carried, on: finer)

        let exact = try scene.exactWeightsCommand(Array(repeating: Point(shares: (0..<8).map { (UInt16(9 - $0), Float($0 + 1)) }, limit: 8)!, count: mesh.vertexCount), on: object, rig: rig.id)
        XCTAssertEqual(exact.changed, mesh.vertexCount)
        guard case .batch(let list, _) = exact.command, case .bindMeshToSkeleton(_, let set?)? = list.first else { return XCTFail("Exact weights bind the mesh.") }
        check("exact", set, on: mesh)
        XCTAssertEqual(try scene.exactWeightsCommand(Array(repeating: eight, count: mesh.vertexCount), on: object, rig: rig.id).changed, 0, "The same weights change nothing.")

        let level = try MultiresSculpt.subdivide(mesh)
        let rule = try XCTUnwrap(SculptLevelRule(cage: mesh, levels: [level]))
        check("sculpt", MeshSkinBinding(skeletonID: rig.id, vertexWeights: rule.carry(binding.vertexWeights)), on: level)
        XCTAssertEqual(Garment.mix(eight, Point(jointIndices: [9, 0, 0, 0]), 0.1).shares.count, 8, "Clothes follow the skin with as many bones.")
    }

    func testLocksHoldWithEightBones() throws {
        let packed = try MeshSkinBinding.pack([8: 1, 9: 0.5], original: eight, locked: [0, 3], painted: 9, requested: 0.2)
        XCTAssertEqual(packed.total(of: 0), eight.total(of: 0))
        XCTAssertEqual(packed.total(of: 3), eight.total(of: 3))
        XCTAssertEqual(packed.total(of: 9), 0.2, accuracy: 1e-6)
        XCTAssertEqual(packed.weights.sum() + packed.moreWeights.sum(), 1, accuracy: 1e-6)
    }

    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }

    /// A skirt brings bones and takes them away again, which gives later bones other numbers. Every point has to go with its own bones.
    func testASkirtThatGoesLeavesAllEightBonesInPlace() throws {
        let empty = DocumentSnapshot.makeEmpty(), id = ObjectID()
        let bare = try run(empty.characterCommand(CharacterBody(.hero, detail: .lowPoly), name: "Hero", objectID: id, moves: .init(moves: [])).command, empty)
        let plain = try bare.ruffleCommand(Ruffle(.waist).swinging(0.6, 0.35), on: id)
        var scene = try run(plain.command, bare)
        XCTAssertEqual(scene.objects[plain.id]?.kind.meshData?.skinBinding?.usesMoreBones, false, "A skirt on a figure with four bones stays at four.")

        // A bone behind those of the skirt, which only the second half of a point names.
        guard case .mesh(var data)? = scene.objects[id]?.kind, let rigID = data.skinBinding?.skeletonID, var rig = scene.skeletons[rigID] else { return XCTFail("no figure") }
        let count = try XCTUnwrap(bare.skeletons[rigID]).joints.count
        XCTAssertGreaterThan(rig.joints.count, count, "The skirt has bones of its own.")
        rig.joints.append(JointNode(name: "Later", parentJointID: rig.joints[0].id, restLocalTransform: Transform(translation: [0, 0.1, 0]), boneLength: 0.1))
        rig.recomputeInverseBindMatrices()
        scene.skeletons[rigID] = rig
        let vertex = try XCTUnwrap(data.skinBinding?.vertexWeights.keys.min()), later = UInt16(rig.joints.count - 1)
        let point = try XCTUnwrap(made((0..<7).map { (UInt16($0), Float(9 - $0)) } + [(later, 1)]))
        XCTAssertEqual(point.moreJoints[3], later)
        data.skinBinding?.vertexWeights[vertex] = point
        scene.objects[id]?.kind = .mesh(data)

        let after = try run(scene.ruffleRemovalCommand(plain.id), scene), left = try XCTUnwrap(after.skeletons[rigID])
        XCTAssertEqual(left.joints.count, count + 1)
        let kept = try XCTUnwrap(after.objects[id]?.kind.meshData?.skinBinding?.vertexWeights[vertex])
        XCTAssertEqual(kept.shares.map { left.joints[Int($0.bone)].id }, point.shares.map { rig.joints[Int($0.bone)].id })
        XCTAssertEqual(kept.shares.map(\.share), point.shares.map(\.share))
    }

    func testClothOnAFigureWithEightBonesFollowsThemToo() throws {
        let empty = DocumentSnapshot.makeEmpty(), id = ObjectID()
        var scene = try run(empty.characterCommand(CharacterBody(.hero, detail: .lowPoly), name: "Hero", objectID: id, moves: .init(moves: [])).command, empty)
        guard case .mesh(var data)? = scene.objects[id]?.kind, let binding = data.skinBinding, let rig = scene.skeletons[binding.skeletonID] else { return XCTFail("no figure") }
        for (vertex, pull) in binding.vertexWeights {
            let more = (0..<UInt16(rig.joints.count)).filter { pull.total(of: $0) == 0 }.prefix(8 - pull.shares.count).enumerated().map { (bone: $1, share: 0.01 + Float($0) * 0.002) }
            data.skinBinding?.vertexWeights[vertex] = try XCTUnwrap(Point(shares: pull.shares + more, limit: 8))
        }
        scene.objects[id]?.kind = .mesh(data)
        var unlined = Ruffle(.waist)
        unlined.hasBloomers = false
        for ruffle in [unlined, Ruffle(.waist), Ruffle(.neck), Ruffle(.waist).swinging(0.6, 0.35)] {
            let made = try scene.ruffleCommand(ruffle, on: id), next = try run(made.command, scene)
            let cloth = try XCTUnwrap(next.objects[made.id]?.kind.meshData), skin = try XCTUnwrap(cloth.skinBinding)
            // The collar and the lining follow the skin. The outer skirt follows hips, legs and its own bones.
            if ruffle.place == .waist {
                let lining = cloth.vertexGroups.first { $0.name == MeshObjectData.bloomersGroup }?.weights.ids ?? []
                XCTAssertEqual(!lining.isEmpty, ruffle.hasBloomers)
                let extra = Set(skin.vertexWeights.compactMap { $0.value.usesMore ? $0.key : nil })
                XCTAssertEqual(!extra.isEmpty, ruffle.hasBloomers)
                XCTAssertTrue(extra.isSubset(of: lining))
            } else {
                XCTAssertTrue(skin.usesMoreBones)
            }
            XCTAssertTrue(skin.weightReport(mesh: try XCTUnwrap(next.meshes[cloth.meshID]), skeleton: try XCTUnwrap(next.skeletons[skin.skeletonID])).isValid, "\(ruffle.place)")
        }
    }

    /// The hash tells the second half apart, and leaves points with four bones alone.
    func testHashSeesTheSecondHalf() throws {
        let mesh = try sheet(1), rig = rig(), id = ObjectID()
        let base = DocumentSnapshot.makeEmpty(name: "Face")
        func hash(_ point: Point) -> String {
            var scene = base
            scene.skeletons[rig.id] = rig
            scene.meshes[mesh.meshID] = mesh
            scene.objects[id] = SceneObject(id: id, name: "Skin", collectionID: scene.rootCollectionID, kind: .mesh(MeshObjectData(meshID: mesh.meshID, skinBinding: MeshSkinBinding(skeletonID: rig.id, vertexWeights: [mesh.vertices[0].id: point]))))
            scene.objectOrder = [id]
            return scene.semanticHash()
        }
        let half = SIMD8<Float>(0.3, 0.2, 0.1, 0.1, 0.1, 0.1, 0.05, 0.05), joints = SIMD8<UInt16>(0, 1, 2, 3, 4, 5, 6, 7)
        var other = joints
        other[7] = 9
        XCTAssertNotEqual(hash(Point(exactly: joints, weights: half)), hash(Point(exactly: other, weights: half)))
        // A bone without a share is no difference in how the point moves, and an empty half is not hashed.
        XCTAssertEqual(hash(Point(exactly: joints, weights: [0.4, 0.3, 0.2, 0.1, 0, 0, 0, 0])), hash(Point(exactly: other, weights: [0.4, 0.3, 0.2, 0.1, 0, 0, 0, 0])))
    }
}
