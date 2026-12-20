import Foundation
import PolyCore
import PolyEvaluation
@testable import PolyExchange
import XCTest

final class SplatTests: XCTestCase {
    // Synthetic two-point clouds with two different opacities and one SH band.
    private let v2 = Data(base64Encoded: "H4sIAAAAAAAA//NzDw5gYmBgAGFGHkYGBhEGhhv/GWwYGF78Z3BgYFjw/3/DgYaErFnJCyZUNdXmNTQ0rGo43VPbUVnf1tCYD2cAAJN4miFIAAAA")!
    private let v3 = Data(base64Encoded: "H4sIAAAAAAAA//NzDw5gZmBgYAJiRh5GBgYRBoYb/xlsGBhe/GdwYGBY8P9/w4GGhKxZyQsmVDXV5gGVHbjE4Piop7ajsr6toTEfzgAAPVYfr0oAAAA=")!
    private let v4 = Data(base64Encoded: "TkdTUAQAAAACAAAAAQwBBiAAAAAAAAAAAAAAAAAAAAAfAAAAAAAAABIAAAAAAAAADwAAAAAAAAACAAAAAAAAABMAAAAAAAAABgAAAAAAAAATAAAAAAAAAAYAAAAAAAAAFQAAAAAAAAAIAAAAAAAAAB8AAAAAAAAAEgAAAAAAAAAotS/9JBKRAAAAFAAA2P8APAAA6P8AQAAAoP+1P9o9KLUv/SQCEQAA/4AW7tc7KLUv/SQGMQAAwIBgappjMnRIBCi1L/0kBjEAAKCQeoJ9bskQ9tYotS/9JAhBAAAAAADA0gBB4v9YwrgotS/9JBKRAACMfYh5f4aAgW+MfYh5f4aAgW8zgyPy")!

    func testPackedAttributesAndDirectionalColor() throws {
        for (version, bytes) in [(2,v2),(3,v3),(4,v4)] {
            let source = try SPZSource(packed: bytes)
            XCTAssertEqual(source.info.count, 2)
            XCTAssertEqual(source.info.version, version)
            XCTAssertTrue(source.info.antialiased)
            let cloud = try source.cloud()
            let first = try XCTUnwrap(cloud.sample(0)), second = try XCTUnwrap(cloud.sample(1))
            XCTAssertEqual(first.center, [1.25,-2.5,3.75])
            XCTAssertEqual(second.center, [-1.5,4,-6])
            XCTAssertEqual(first.sigma.y, exp(-1), accuracy: 1e-6)
            XCTAssertEqual(second.opacity, 128/255, accuracy: 1e-6)
            XCTAssertEqual(first.rotation.real, version == 2 ? 0.9999769 : 1, accuracy: 1e-6)
            XCTAssertEqual(second.rotation.imag.x, version == 2 ? 1/3 : -0.04981652, accuracy: 1e-6)
            XCTAssertEqual(cloud.coefficient(0, at: 1), [0.09375,-0.0234375,0.0625])
            XCTAssertNil(cloud.sample(2))
            XCTAssertNil(cloud.coefficient(3, at: 0))
            let up = SplatPreview.radiance(cloud, index: 0, sample: first, direction: [0,1,0])
            let down = SplatPreview.radiance(cloud, index: 0, sample: first, direction: [0,-1,0])
            XCTAssertEqual(down.x - up.x, 2 * 0.4886025 * 0.09375, accuracy: 1e-6)
        }
    }

    func testProjectedCovarianceOrientationAndBackToFrontOpacity() throws {
        func preview(_ base64: String, yaw: Float = 0) throws -> Data {
            let cloud = try SPZSource(packed: XCTUnwrap(Data(base64Encoded: base64))).cloud()
            return try SplatPreview(cloud: cloud, width: 101, height: 101, yaw: yaw, pitch: 0).rgba
        }
        let horizontal = try preview("H4sIAAAAAAAA//NzDw5gZmBgYARiBh4GBGj4ICGxoCEPyDoAAGIu1CIkAAAA")
        let vertical = try preview("H4sIAAAAAAAA//NzDw5gZmBgYARiBh4GBGj4ICGxoCHvPyPDAQCkQhP9JAAAAA==")
        let center = (50*101+50)*4
        let x = center+40+3, y = center+40*101+3
        XCTAssertEqual(horizontal[center+3], 128)
        XCTAssertGreaterThan(horizontal[x], horizontal[y])
        XCTAssertLessThan(vertical[x], vertical[y])
        let pair = "H4sIAAAAAAAA//NzDw5gZmBgYAJiBh4GGGCBMf78b2j4IAEEHxY05AERUOgACAMADgjLTjgAAAA="
        let front = try preview(pair), back = try preview(pair, yaw: 180)
        XCTAssertEqual(front[center+3], 192)
        XCTAssertGreaterThan(front[center], front[center+2])
        XCTAssertLessThan(back[center], back[center+2])
    }

    func testSPZRejectsMalformedLayoutAndOverBudgetInputs() throws {
        for bytes in [v2,v3,v4] {
            XCTAssertThrowsError(try SPZSource(packed: bytes.dropLast()))
            XCTAssertThrowsError(try SPZSource(packed: bytes + Data([0])))
            var damaged = bytes
            damaged[bytes.count-2] ^= 1
            XCTAssertThrowsError(try SPZSource(packed: damaged))
        }
        for (k, val) in [(4,5), (11,1), (12,5), (13,32), (14,2), (15,9), (16,0), (31,1), (39,255), (40,0)] {
            var data = v4
            data[k] = UInt8(val)
            XCTAssertThrowsError(try SPZSource(packed: data))
        }
        let cloud = try SPZSource(packed: v3).cloud()
        XCTAssertThrowsError(try SplatPreview(cloud: cloud, width: .max))
        XCTAssertThrowsError(try SplatPreview(cloud: cloud, pitch: .nan))
    }

    func testImportIncludesProxyAndRequiresLossReviewOnMeshDelivery() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".spz")
        try v4.write(to: path)
        defer { try? FileManager.default.removeItem(at: path) }
        let result = try ExchangeRegistry.read(.spz, from: path)
        let doc = result.snapshot
        XCTAssertFalse(result.isPartialPreview)
        XCTAssertEqual(result.report.warnings.first?.code, "SPZ_PROXY")
        let mesh = try XCTUnwrap(doc.meshes.values.first)
        XCTAssertEqual(mesh.faceCount, 16)
        XCTAssertEqual(doc.materials.count, 2)
        XCTAssertTrue(mesh.validate().isValid)
        XCTAssertTrue(SceneEvaluator().evaluate(snapshot: doc).diagnostics.contains { $0.code == "SPZ_PROXY" })
        XCTAssertTrue(ExchangeRegistry.preflight(.spz, snapshot: doc).isBlocked)
        for format in [ExchangeFormat.glb, .usdz, .obj, .ply] {
            let report = ExchangeRegistry.preflight(format, snapshot: doc)
            XCTAssertTrue(report.requiredLossCodes.contains(.hierarchy))
            XCTAssertTrue(report.losses.flatMap(\.affectedEntities).contains { $0.contains("Gaussian splats") })
        }
    }
}
