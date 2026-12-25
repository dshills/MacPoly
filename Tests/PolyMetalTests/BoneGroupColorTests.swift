import PolyCore
import PolyEvaluation
@testable import PolyMetal
import XCTest
import simd

final class BoneGroupColorTests: XCTestCase {
    /// Machado, Oliveira and Fernandes 2009, full strength, on linear light.
    private static let visions: [(String, simd_float3x3)] = [
        ("normal", matrix_identity_float3x3),
        ("protanopia", simd_float3x3(rows: [[0.152286, 1.052583, -0.204868], [0.114503, 0.786281, 0.099216], [-0.003882, -0.048116, 1.051998]])),
        ("deuteranopia", simd_float3x3(rows: [[0.367322, 0.860646, -0.227968], [0.280085, 0.672501, 0.047413], [-0.01182, 0.04294, 0.968881]])),
        ("tritanopia", simd_float3x3(rows: [[1.255528, -0.076749, -0.178779], [-0.078411, 0.930809, 0.147602], [0.004733, 0.691367, 0.3039]]))
    ]

    private func lab(_ color: SIMD3<Float>, _ vision: simd_float3x3) -> SIMD3<Float> {
        let linear = SIMD3((0..<3).map { color[$0] <= 0.04045 ? color[$0] / 12.92 : powf((color[$0] + 0.055) / 1.055, 2.4) })
        let seen = simd_clamp(vision * linear, .zero, .one)
        let cones = simd_float3x3(rows: [[0.4122214708, 0.5363325363, 0.0514459929], [0.2119034982, 0.6806995451, 0.1073969566], [0.0883024619, 0.2817188376, 0.6299787005]]) * seen
        return simd_float3x3(rows: [[0.2104542553, 0.793617785, -0.0040720468], [1.9779984951, -2.428592205, 0.4505937099], [0.0259040371, 0.7827717662, -0.808675766]])
            * SIMD3(cbrtf(cones.x), cbrtf(cones.y), cbrtf(cones.z))
    }

    func testEveryoneCanTellTheColorsApart() {
        let orange = SolidBone.selected
        for (name, vision) in Self.visions {
            for (i, a) in BoneGroupColor.allCases.enumerated() {
                XCTAssertGreaterThanOrEqual(100 * simd_distance(lab(a.shade, vision), lab(orange, vision)), 12, "\(name): \(a) and the selection")
                for b in BoneGroupColor.allCases.dropFirst(i + 1) {
                    XCTAssertGreaterThanOrEqual(100 * simd_distance(lab(a.shade, vision), lab(b.shade, vision)), 12, "\(name): \(a) and \(b)")
                }
            }
        }
    }

    func testHiddenSelectedAndPlainBones() {
        let ids = (0..<4).map { _ in JointID() }
        let bones = ids.enumerated().map { EvaluatedBoneSegment(jointID: $1, name: "\($0)", headWorld: [Double($0), 0, 0], tailWorld: [Double($0), 1, 0], isEndEffector: false) }
        let rig = EvaluatedSkeleton(id: SkeletonID(), name: "Rig", bones: bones, jointWorldMatrices: [:])
        func draw(_ change: (inout ViewportOverlayContext) -> Void) -> (triangles: [OverlayVertex], lines: [OverlayVertex], points: [OverlayVertex]) {
            var context = ViewportOverlayContext(), result: ([OverlayVertex], [OverlayVertex], [OverlayVertex]) = ([], [], [])
            change(&context)
            SceneRenderEncoder.appendSkeletonOverlays(triangles: &result.0, lines: &result.1, points: &result.2, skeletons: [rig], context: context, cameraPos: .zero)
            return result
        }
        let plain = draw { _ in }
        XCTAssertTrue(plain.triangles.isEmpty, "Without colors, bones look as before.")
        XCTAssertEqual(plain.lines.count, 4 * 24)
        XCTAssertEqual(plain.points.count, 4 * 4)
        let hidden = draw { $0.hiddenBones = [ids[0]] }
        XCTAssertEqual(hidden.lines.count, 3 * 24)
        XCTAssertTrue(hidden.points.allSatisfy { $0.position.x > 0.5 }, "Nothing of a hidden bone is left.")
        XCTAssertEqual(draw { $0.hiddenBones = [ids[0]]; $0.quietSkeletons = [rig.id] }.lines.count, 3 * 2)
        let colored = draw { $0.boneColors = [ids[1]: .teal, ids[2]: .red]; $0.selectedBones = [ids[2]] }
        XCTAssertEqual(colored.triangles.count, 48, "Only bones with a color are filled.")
        for vertex in colored.triangles {
            // The second tone is the same color, a little darker. So the parts keep their proportions.
            let shade = abs(vertex.position.x - 1) < 0.2 ? BoneGroupColor.teal.shade : SolidBone.selected
            XCTAssertLessThan(simd_distance(simd_normalize(SIMD3(vertex.color.x, vertex.color.y, vertex.color.z)), simd_normalize(shade)), 1e-4, "A selected bone is orange, whatever its group.")
        }
    }
}
