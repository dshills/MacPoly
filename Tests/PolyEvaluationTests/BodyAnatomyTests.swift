import XCTest
import simd
import PolyCore
import PolyEvaluation

final class BodyAnatomyTests: XCTestCase {
    func testToneIsBoundedAndKeepsTheBaseRigAndFace() throws {
        var body = CharacterBody(.realistic)
        body.muscleTone = 1
        XCTAssertNotNil(body.problem)
        body.detail = .medium
        for value in [Double.nan, -.infinity, -0.1, 1.01] {
            body.muscleTone = value
            XCTAssertThrowsError(try body.make(name: "Invalid"))
        }
        for style in [FaceShape.Style.natural, .anime] {
            body = CharacterBody(.realistic, detail: .medium, face: FaceShape(style))
            body.bareLegs = style == .anime
            let original = try body.make(name: "Ordinary")
            body.muscleTone = 1
            let changed = try body.make(name: "Athletic")
            XCTAssertTrue(changed.mesh.validate().isValid)
            XCTAssertEqual(changed.skeleton.joints.map(\.name), original.skeleton.joints.map(\.name))
            XCTAssertEqual(changed.mesh.vertexCount, original.mesh.vertexCount)
            let delta = withExtendedLifetime((changed.mesh, original.mesh)) {
                zip(changed.mesh.vertices, original.mesh.vertices).compactMap { a, b -> SIMD3<Double>? in
                    let p = SIMD3(pgVec3d: a.position), q = SIMD3(pgVec3d: b.position)
                    return simd_distance(p, q) > 0.0001 ? q : nil
                }
            }
            XCTAssertTrue(delta.contains { $0.y < 0.45 })
            XCTAssertTrue(delta.contains { $0.y > 1.2 && abs($0.x) < 0.4 })
            XCTAssertTrue(delta.contains { abs($0.x) > 0.80 })
            XCTAssertFalse(delta.contains { $0.y > 1.55 && abs($0.x) < 0.10 })
        }
    }

    func testOneBendRestoresTheOuterArcWithoutMovingTheOtherJoints() throws {
        var body = CharacterBody(.realistic, detail: .medium)
        body.muscleTone = 1
        body.bareLegs = true
        let initial = DocumentSnapshot.makeEmpty(name: "Anatomy")
        let id = ObjectID()
        let made = try initial.characterCommand(body, name: "Runner", objectID: id,
                                                expressions: false, moves: .init(moves: []))
        let scene = try DocumentReducer.apply(command: made.command, to: initial, selection: .init()).get().snapshot
        let data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        let mesh = try XCTUnwrap(scene.meshes[data.meshID])
        var rig = try XCTUnwrap(scene.skeletons[made.skeletonID])
        let drivers = try XCTUnwrap(rig.rigAuthoring?.correctives)
        XCTAssertEqual(drivers.count, 4)
        XCTAssertEqual(Set(drivers.map(\.shapeKeyID)), Set(data.shapeKeys.map(\.id)))
        rig.ikConstraints = []
        let rest = SkinningEvaluator.evaluateSkeleton(rig)
        XCTAssertNil(rest.failure)
        let resting = SkinningEvaluator.correctedWeights(shapeKeys: data.shapeKeys, skeleton: rig, evaluated: rest, pose: .init())
        XCTAssertTrue(resting.allSatisfy { $0 == 0 })
        let knee = try XCTUnwrap(rig.joints.first { $0.name == "Shin.L" })
        let driver = try XCTUnwrap(drivers.first { $0.jointID == knee.id })
        let center = try XCTUnwrap(rest.jointWorldMatrices[knee.id]).transformPoint(.zero)
        var bend = knee.restLocalTransform
        bend.rotation = driver.rotation
        rig.poseOverrides[knee.id] = bend
        let bent = SkinningEvaluator.evaluateSkeleton(rig)
        XCTAssertNil(bent.failure)
        let weights = SkinningEvaluator.correctedWeights(shapeKeys: data.shapeKeys, skeleton: rig, evaluated: bent, pose: .init())
        let active = try XCTUnwrap(data.shapeKeys.firstIndex { $0.id == driver.shapeKeyID })
        XCTAssertEqual(weights[active], 1, accuracy: 0.00001)
        XCTAssertEqual(weights.filter { $0 > 0 }.count, 1)
        let changes = data.shapeKeys[active].vertexDeltas
        let cap = try XCTUnwrap(changes.max { $0.value.z < $1.value.z }?.key)
        func distance(_ mesh: MeshHandle) throws -> Double {
            let point = try withExtendedLifetime(mesh) { try XCTUnwrap(mesh.vertices.first { $0.id == cap }) }
            let v = SIMD3(pgVec3d: point.position) - center
            return hypot(v.y, v.z)
        }
        func result(_ keys: [ShapeKey]) throws -> Double {
            try distance(SkinningEvaluator.deformMesh(baseMesh: mesh, meshWorldMatrix: matrix_identity_double4x4,
                                                      shapeKeys: keys, skinBinding: data.skinBinding,
                                                      evaluatedSkeleton: bent, pose: .init(), skeleton: rig))
        }
        let target = try distance(mesh)
        XCTAssertLessThan(try result([]), target * 0.85)
        XCTAssertEqual(try result(data.shapeKeys), target, accuracy: 0.002)
    }
}
