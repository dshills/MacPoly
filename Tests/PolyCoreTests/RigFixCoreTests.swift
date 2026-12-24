import XCTest
@testable import PolyCore
import simd

final class RigFixCoreTests: XCTestCase {
    private let identity = matrix_identity_double4x4
    private func shift(_ x: Double) -> simd_double4x4 { Transform(translation: [x, 0, 0]).matrix }

    private func document(_ mesh: MeshHandle, at x: Double) -> (DocumentSnapshot, ObjectID) {
        var doc = DocumentSnapshot.makeEmpty()
        let object = SceneObject(name: "Body", collectionID: doc.rootCollectionID, transform: Transform(translation: [x, 0, 0]),
                                 kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [nil])))
        doc.objects[object.id] = object
        doc.objectOrder = [object.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [object.id]
        doc.meshes[mesh.meshID] = mesh
        return (doc, object.id)
    }

    func testHumanRigFollowsABodyAnywhereAlongX() throws {
        let mesh = try HumanRigTests.body()
        let home = try HumanRigMarkers(mesh: mesh, world: identity), rest = try home.skeleton(name: "Rig")
        for x in [3.0, -7.5, 0.4] {
            let away = try HumanRigMarkers(mesh: mesh, world: shift(x))
            XCTAssertNil(away.problem)
            for marker in HumanRigMarkers.Marker.allCases {
                XCTAssertLessThan(simd_distance(away[marker], home[marker] + [x, 0, 0]), 1e-6, "\(marker) at \(x)")
            }
            let rig = try away.skeleton(name: "Rig")
            let a = rest.restWorldMatrices(), b = rig.restWorldMatrices()
            XCTAssertEqual(rig.joints.map(\.name), rest.joints.map(\.name))
            for (old, new) in zip(rest.joints, rig.joints) {
                let p = try XCTUnwrap(a[old.id]).transformPoint([0, old.boneLength, 0]), q = try XCTUnwrap(b[new.id]).transformPoint([0, new.boneLength, 0])
                XCTAssertLessThan(simd_distance(p + [x, 0, 0], q), 1e-6, old.name)
                let bind = try XCTUnwrap(b[new.id]) * new.inverseBindMatrix
                XCTAssertLessThan(simd_distance(bind.columns.3, [0, 0, 0, 1]), 1e-9, old.name)
            }
            for (old, new) in zip(rest.ikConstraints, rig.ikConstraints) {
                XCTAssertLessThan(simd_distance(old.targetWorldPosition + [x, 0, 0], new.targetWorldPosition), 1e-6, old.name)
                XCTAssertLessThan(simd_distance(try XCTUnwrap(old.poleTargetPosition) + [x, 0, 0], try XCTUnwrap(new.poleTargetPosition)), 1e-6, old.name)
            }
            XCTAssertEqual(rig.mirroredBones().count, 21)
            XCTAssertEqual(rig.leftSide, .positiveToNegative)
        }
    }

    func testMarkersCanBeDraggedOnEitherSideOfABodyAwayFromZero() throws {
        var markers = try HumanRigMarkers(mesh: HumanRigTests.body(), world: shift(3))
        markers[.elbow] = [2.6, 1.38, 0]
        XCTAssertEqual(markers[.elbow].x, 3.4, accuracy: 1e-6)
        markers[.hips] = [3.3, 0.95, 0]
        XCTAssertEqual(markers[.hips].x, 3, accuracy: 1e-6)
    }

    /// Something held in one hand widens the outline but does not move the spine.
    func testALopsidedOutlineKeepsTheSpineInTheBody() throws {
        let mesh = try VoxelFigure.mesh(cell: 0.03, contains: { p in
            let x = abs(p.x)
            if p.x > 0.8, p.x < 1.2, p.y > 1.33, p.y < 1.45 { return abs(p.z) < 0.06 }
            if p.y > 1.52 { return simd_distance(p, [0, 1.66, 0]) < 0.14 }
            if p.y > 1.45 { return x < 0.06 && abs(p.z) < 0.06 }
            if p.y > 1.33 { return x < 0.84 && abs(p.z) < 0.06 }
            if p.y > 0.87 { return x < 0.18 && abs(p.z) < 0.11 }
            return p.y > 0 && x > 0.035 && x < 0.17 && abs(p.z) < 0.09
        }, x: -30...42, y: 0...62, z: -8...8)
        for x in [0.0, 3] { XCTAssertEqual(try HumanRigMarkers(mesh: mesh, world: shift(x))[.hips].x, x, accuracy: 0.02) }
    }

    func testHumanRigCommandBindsABodyAwayFromZero() throws {
        let mesh = try HumanRigTests.body(), (doc, id) = document(mesh, at: 3)
        let made = try doc.humanRigCommand(objectID: id, markers: HumanRigMarkers(mesh: mesh, world: shift(3)))
        XCTAssertEqual(made.weights.unsolvedVertexIDs, [])
        let next = try DocumentReducer.apply(command: made.command, to: doc, selection: .init()).get().snapshot
        let rig = try XCTUnwrap(next.skeletons[made.skeletonID]), shin = try XCTUnwrap(rig.joints.firstIndex { $0.name == "Shin.L" })
        for vertex in mesh.vertices where vertex.position.y < 0.4 && vertex.position.y > 0.2 && vertex.position.x > 0 {
            XCTAssertGreaterThan(made.weights.binding.weight(forVertexID: vertex.id, jointIndex: shin), 0.6)
        }
    }

    // MARK: - Weights

    private func legs(at x: Double) throws -> (MeshHandle, SkeletonResource, MeshSkinBinding) {
        let mesh = try VoxelFigure.legs()
        var rig = try VoxelFigure.legRig()
        rig.joints[0].restLocalTransform.translation.x = x
        rig.recomputeInverseBindMatrices()
        return (mesh, rig, try HeatWeights.solve(mesh: mesh, meshWorldMatrix: shift(x), skeleton: rig).binding)
    }

    func testMirrorWorksAboutTheArmaturesOwnCenter() throws {
        for x in [3.0, -4] {
            for named in [true, false] {
                var (mesh, rig, binding) = try legs(at: x)
                if !named { rig.joints[1].name = "One"; rig.joints[2].name = "Two" }
                XCTAssertEqual(rig.mirroredBones(), [rig.joints[0].id: rig.joints[0].id, rig.joints[1].id: rig.joints[2].id, rig.joints[2].id: rig.joints[1].id])
                XCTAssertEqual(rig.leftSide, .positiveToNegative)
                for side in [WeightMirrorSide.positiveToNegative, .negativeToPositive] {
                    let good = binding, target = side == .positiveToNegative ? -1.0 : 1
                    var damaged = binding
                    for vertex in mesh.vertices where vertex.position.x * target > 1e-6 { damaged.vertexWeights[vertex.id] = VertexSkinInfluence() }
                    let result = try damaged.applying(.mirror(side), mesh: mesh, world: shift(x), skeleton: rig)
                    XCTAssertGreaterThan(result.changedVertices, 0)
                    XCTAssertEqual(result.skippedVertexIDs, [])
                    for vertex in mesh.vertices { for joint in 0..<3 {
                        XCTAssertEqual(result.binding.weight(forVertexID: vertex.id, jointIndex: joint), good.weight(forVertexID: vertex.id, jointIndex: joint), accuracy: 0.02)
                    } }
                }
                binding.vertexWeights = [:]
            }
        }
    }

    /// A tail or rope has no left and right bones, but its skin still has two halves.
    func testMirrorWorksForASingleChainAwayFromZero() throws {
        let mesh = try VoxelFigure.mesh(cell: 0.1, contains: { abs($0.x) < 0.2 && abs($0.z) < 0.2 && $0.y > 0 && $0.y < 2 }, x: -4...4, y: 0...22, z: -4...4)
        var rig = SkeletonResource.makeTwoBoneRig()
        rig.joints.removeLast()
        rig.joints[0].restLocalTransform.translation.x = 3
        rig.recomputeInverseBindMatrices()
        let good = try HeatWeights.solve(mesh: mesh, meshWorldMatrix: shift(3), skeleton: rig).binding
        var damaged = good
        for vertex in mesh.vertices where vertex.position.x < -1e-6 { damaged.vertexWeights[vertex.id] = VertexSkinInfluence() }
        let result = try damaged.applying(.mirror(.positiveToNegative), mesh: mesh, world: shift(3), skeleton: rig)
        XCTAssertEqual(result.skippedVertexIDs, [])
        XCTAssertEqual(result.unpairedBones, [])
        for vertex in mesh.vertices {
            XCTAssertEqual(result.binding.weight(forVertexID: vertex.id, jointIndex: 1), good.weight(forVertexID: vertex.id, jointIndex: 1), accuracy: 0.02)
        }
    }

    func testMirroredStrokeWorksAboutTheArmaturesOwnCenter() throws {
        let (mesh, rig, binding) = try legs(at: 3)
        let stroke = try WeightStroke(binding: binding, mesh: mesh, world: shift(3), skeleton: rig)
        let changed = stroke.dab(at: [3.3, 0.5, 0], joint: 0, brush: .init(radius: 0.2, mirrored: true))
        XCTAssertTrue(changed.contains { stroke.nodePositions[$0].x > 3 })
        XCTAssertTrue(changed.contains { stroke.nodePositions[$0].x < 3 })
    }

    func testMirrorSaysWhyItCannotWork() throws {
        let (mesh, rig, binding) = try legs(at: 0)
        // Everything lies on the side the weights come from.
        XCTAssertThrowsError(try binding.applying(.mirror(.positiveToNegative), mesh: mesh, world: shift(3), skeleton: rig)) {
            XCTAssertTrue(($0 as? PolyCoreError)?.localizedDescription.contains("center") == true, "\($0)")
        }
        // Everything lies on the side they go to, with nothing across.
        XCTAssertThrowsError(try binding.applying(.mirror(.negativeToPositive), mesh: mesh, world: shift(3), skeleton: rig)) {
            XCTAssertTrue(($0 as? PolyCoreError)?.localizedDescription.contains("center") == true, "\($0)")
        }
        XCTAssertEqual(rig.mirroredBones().count, 3)
    }

    func testGradientNamesTheVerticesItCouldNotChange() throws {
        let mesh = try VoxelFigure.legs(), rig = try VoxelFigure.legRig()
        var binding = MeshSkinBinding(skeletonID: rig.id)
        let alone = VertexSkinInfluence(jointIndices: [1, 0, 0, 0], weights: [1, 0, 0, 0])
        let shared = VertexSkinInfluence(jointIndices: [1, 0, 0, 0], weights: [0.5, 0.5, 0, 0])
        for vertex in mesh.vertices { binding.vertexWeights[vertex.id] = vertex.position.x > 0 ? alone : shared }
        let result = try binding.applying(.gradient(bone: rig.joints[1].id, start: .zero, end: [0, 1, 0], radial: false), mesh: mesh, world: identity, skeleton: rig)
        let stuck = Set(mesh.vertices.filter { $0.position.x > 0 && $0.position.y > 0.01 }.map(\.id))
        XCTAssertFalse(stuck.isEmpty)
        XCTAssertEqual(Set(result.skippedVertexIDs), stuck)
        XCTAssertEqual(result.skippedVertexIDs.count, stuck.count)
        for vertex in mesh.vertices where !stuck.contains(vertex.id) {
            XCTAssertEqual(Double(result.binding.weight(forVertexID: vertex.id, jointIndex: 1)), 1 - min(1, max(0, vertex.position.y)), accuracy: 1e-5)
        }
        // Weight held by locked bones is out of reach as well.
        var held = rig
        held.rigAuthoring = RigAuthoring(lockedJoints: [rig.joints[0].id])
        let locked = try binding.applying(.gradient(bone: rig.joints[1].id, start: [0, 5, 0], end: [0, 9, 0], radial: false), mesh: mesh, world: identity, skeleton: held)
        XCTAssertEqual(Set(locked.skippedVertexIDs), Set(mesh.vertices.filter { $0.position.x <= 0 }.map(\.id)))
    }
}
