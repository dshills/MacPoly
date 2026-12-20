import XCTest
import simd
import PolyCore
import PolyEvaluation

final class DeformationLayerTests: XCTestCase {
    func testCorrectiveUsesSolvedLocalPoseAndPreservesCornerData() throws {
        let cube = MeshHandle.cube(size: [1,1,1])
        let uv = (0..<cube.cornerCount).map { SIMD2<Float>(Float($0)/24,0.25) }
        let color = (0..<cube.cornerCount).map { SIMD4<Float>(0,0.5,Float($0)/24,1) }
        let mesh = try cube.addingUVLayer(name: "Cloth", coordinates: uv)
            .addingColorLayer(name: "Embroidered", colors: color)
        let deltas = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3<Double>(0,1,0)) })
        let shape = ShapeKey(name: "Raise", vertexDeltas: deltas)
        var rig = SkeletonResource.makeTwoBoneRig()
        let joint = rig.joints[1]
        var controls = RigAuthoring()
        controls.correctives = [RigCorrective(shapeKeyID: shape.id, jointID: joint.id,
            rotation: joint.restLocalTransform.rotation, falloffDegrees: 45, amplitude: 0.6)]
        rig.rigAuthoring = controls
        let pose = EvaluatedPose()
        let skeleton = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: [:])
        let result = SkinningEvaluator.deformMesh(baseMesh: mesh, meshWorldMatrix: matrix_identity_double4x4,
            shapeKeys: [shape], skinBinding: nil, evaluatedSkeleton: skeleton, pose: pose, skeleton: rig)
        XCTAssertEqual(result.bounds.max.y, 1.1, accuracy: 1e-8)
        XCTAssertEqual(result.vertices.map(\.id), mesh.vertices.map(\.id))
        XCTAssertEqual(result.faces.map(\.id), mesh.faces.map(\.id))
        XCTAssertEqual(result.uvLayers, mesh.uvLayers)
        XCTAssertEqual(result.colorLayers, mesh.colorLayers)
        XCTAssertEqual(result.uvCoordinates(layerID: try XCTUnwrap(result.uvLayers.last).id), uv)
        XCTAssertEqual(result.cornerColors(), color)
    }
}

extension DeformationLayerTests {
    func testFourLinkPoleAtNearFullExtension() throws {
        let segments = [0.17, 0.14, 0.18, 0.14]
        var bones = [JointNode(name: "Root")]
        for (index, length) in segments.enumerated() {
            bones.append(.init(name: "Segment \(index)", parentJointID: bones.last?.id,
                               restLocalTransform: .init(translation: [0,length,0])))
        }
        var rig = SkeletonResource(joints: bones)
        rig.recomputeInverseBindMatrices()
        let tip = try XCTUnwrap(bones.last).id
        for sign in [-1.0,1.0] {
            for distance in [0.623,0.628,0.62999] {
                let goal = SIMD3<Double>(0,distance,0)
                rig.ikConstraints = [.init(endEffectorJointID: tip, chainLength:4, targetWorldPosition:goal,
                    poleTargetPosition:[sign,0,0], maxIterations:32)]
                let pose = SkinningEvaluator.evaluateSkeleton(rig)
                XCTAssertNil(pose.failure)
                let points = try bones.map { try XCTUnwrap(pose.jointWorldMatrices[$0.id]).transformPoint(.zero) }
                XCTAssertLessThan(simd_distance(points[4],goal), 1e-5)
                XCTAssertGreaterThan(sign*points[1].x,0)
                for i in segments.indices {
                    XCTAssertEqual(simd_distance(points[i],points[i+1]),segments[i],accuracy:1e-9)
                }
            }
        }
    }
}
