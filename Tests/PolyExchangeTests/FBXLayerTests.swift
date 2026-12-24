import Foundation
import PolyCore
import PolyEvaluation
import XCTest
import simd
@testable import PolyExchange

/// Animation layers, and cameras and lights.
final class FBXLayerTests: XCTestCase {
    private typealias File = FBXFixture

    /// One object with a base layer from 0 to 1 s, and a second layer on top of it.
    private func layered(_ properties: [FBXNode], base: (inout FBXFixture) -> Void, top: (inout FBXFixture) -> Void, model: [FBXNode] = []) throws -> ExchangeImportResult {
        var file = FBXFixture()
        file.settings = [File.property("UnitScaleFactor", 100.0), File.property("TimeMode", Int32(11))]
        file.addMesh(1)
        file.add("Model", 2, "Box", "Mesh", model)
        file.link(1, 2)
        file.link(2, 0)
        file.addTake(100, "Take", stop: File.second)
        file.add("AnimationLayer", 102, "Top", "", properties)
        file.link(102, 100)
        base(&file)
        top(&file)
        return try file.imported()
    }

    private func world(_ result: ExchangeImportResult, at seconds: Double) throws -> simd_double4x4 {
        let doc = result.snapshot, clip = try XCTUnwrap(doc.clips.values.first)
        let packet = SceneEvaluator().evaluate(snapshot: doc, clipID: clip.id, frame: Int((seconds * clip.preciseFPS).rounded()), quality: .full)
        return try XCTUnwrap(packet.instances.first { $0.name == "Box" }).worldMatrix
    }

    private func position(_ result: ExchangeImportResult, at seconds: Double) throws -> SIMD3<Double> { try world(result, at: seconds).transformPoint(.zero) }

    private func assertClose(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ tolerance: Double = 1e-5, _ message: String = "", line: UInt = #line) {
        XCTAssertLessThan(simd_distance(a, b), tolerance, "\(a) is not \(b) \(message)", line: line)
    }

    func testAdditiveLayerAddsByWeight() throws {
        let result = try layered([File.property("Weight", 50.0)], base: { $0.animate(200, layer: 101, 2, "Lcl Translation", ["X": [0, 10], "Y": [1, 1], "Z": [2, 2]]) },
                                 top: { $0.animate(300, layer: 102, 2, "Lcl Translation", ["Y": [0, 4]]) })
        try assertClose(position(result, at: 0), [0, 1, 2])
        try assertClose(position(result, at: 0.5), [5, 2, 2])
        try assertClose(position(result, at: 1), [10, 3, 2])
    }

    func testLayerWeightCanFade() throws {
        let result = try layered([], base: { $0.animate(200, layer: 101, 2, "Lcl Translation", ["X": [0, 10]]) }, top: {
            $0.animate(300, layer: 102, 2, "Lcl Translation", ["Y": [4, 4]])
            $0.animate(400, layer: 102, 102, "Weight", ["Weight": [0, 100]])
        })
        try assertClose(position(result, at: 0), [0, 0, 0])
        try assertClose(position(result, at: 0.5), [5, 2, 0])
        try assertClose(position(result, at: 1), [10, 4, 0])
    }

    func testOverrideReplacesAndPassthroughMixes() throws {
        func result(_ mode: Int32) throws -> ExchangeImportResult {
            try layered([File.property("BlendMode", mode), File.property("Weight", 25.0)], base: { $0.animate(200, layer: 101, 2, "Lcl Translation", ["X": [0, 8]]) },
                        top: { $0.animate(300, layer: 102, 2, "Lcl Translation", ["X": [4, 4]]) })
        }
        try assertClose(position(result(1), at: 1), [4, 0, 0])
        try assertClose(position(result(2), at: 1), [7, 0, 0])
        try assertClose(position(result(2), at: 0), [1, 0, 0])
    }

    func testRotationLayersComposeInEveryOrder() throws {
        for order in Int32(0)...5 {
            let lower = SIMD3<Double>(30, 40, 50), upper = SIMD3<Double>(-20, 70, 15)
            let result = try layered([], base: { $0.animate(200, layer: 101, 2, "Lcl Rotation", ["X": [0, lower.x], "Y": [0, lower.y], "Z": [0, lower.z]]) },
                                     top: { $0.animate(300, layer: 102, 2, "Lcl Rotation", ["X": [0, upper.x], "Y": [0, upper.y], "Z": [0, upper.z]]) },
                                     model: [File.property("RotationActive", Int32(1)), File.property("RotationOrder", order)])
            let expected = FBXTransform.matrix(lower, order: Int(order)) * FBXTransform.matrix(upper, order: Int(order)), made = try world(result, at: 1)
            for axis in 0..<3 { assertClose(made.upperLeft3x3[axis], expected[axis], 1e-5, "order \(order)") }
        }
    }

    func testScaleLayersMultiplyOrAdd() throws {
        func scale(_ mode: Int32) throws -> Double {
            let result = try layered([File.property("ScaleAccumulationMode", mode)], base: { $0.animate(200, layer: 101, 2, "Lcl Scaling", ["X": [1, 3], "Y": [1, 1], "Z": [1, 1]]) },
                                     top: { $0.animate(300, layer: 102, 2, "Lcl Scaling", ["X": [1, 2]]) })
            return simd_length(try world(result, at: 1).upperLeft3x3.columns.0)
        }
        XCTAssertEqual(try scale(0), 6, accuracy: 1e-5)
        XCTAssertEqual(try scale(1), 5, accuracy: 1e-5)
    }

    func testMutedLayersAndLayersThatStandAlone() throws {
        let muted = try layered([File.property("Mute", Int32(1))], base: { $0.animate(200, layer: 101, 2, "Lcl Translation", ["X": [0, 8]]) },
                                top: { $0.animate(300, layer: 102, 2, "Lcl Translation", ["X": [4, 4]]) })
        try assertClose(position(muted, at: 1), [8, 0, 0])
        // The lowest layer says nothing about this value, so the top one adds to where the object stands.
        let alone = try layered([], base: { _ in }, top: { $0.animate(300, layer: 102, 2, "Lcl Translation", ["X": [0, 4]]) }, model: [File.property("Lcl Translation", SIMD3(1, 2, 3))])
        try assertClose(position(alone, at: 1), [5, 2, 3])
    }

    func testAnglesComeBackFromMatrices() {
        for order in 0..<6 {
            for angles in [SIMD3<Double>(10, 20, 30), [-170, 60, 130], [45, 90, 0], [90, 0, 90], [0, 0, 90], [90, 90, 90], [12, -90, 40]] {
                let matrix = FBXTransform.matrix(angles, order: order), again = FBXTransform.matrix(FBXTransform.degrees(matrix, order: order), order: order)
                for axis in 0..<3 { assertClose(again[axis], matrix[axis], 1e-6, "\(angles) in order \(order)") }
            }
        }
    }

    // MARK: - Cameras and lights

    func testBlenderCamerasAndLightsMatchAtSeveralFrames() throws {
        struct Place: Decodable { var position, forward, up: [Double]; var lens: Double }
        let expected = try JSONDecoder().decode([String: [String: Place]].self, from: Data(contentsOf: File.folder.appendingPathComponent("optics.json")))
        let result = try FBXImporter.importFBX(data: Data(contentsOf: File.folder.appendingPathComponent("optics.fbx")), name: "Optics")
        let doc = result.snapshot, clip = try XCTUnwrap(doc.clips.values.first)
        XCTAssertEqual(expected.count, 5)
        for (key, places) in expected {
            let frame = try XCTUnwrap(Int(key)), at = clip.startFrame + frame - 1
            let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: clip.id, frame: at), matrices = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: doc, pose: pose)
            for (name, place) in places {
                let object = try XCTUnwrap(doc.objects.values.first { $0.name == name })
                let world = try XCTUnwrap(matrices[object.id])
                func vector(_ v: [Double]) -> SIMD3<Double> { .init(v[0], v[1], v[2]) }
                assertClose(world.transformPoint(.zero), vector(place.position), 1e-4, "\(name) at \(key)")
                assertClose(-SIMD3(world.columns.2.x, world.columns.2.y, world.columns.2.z), vector(place.forward), 1e-4, "\(name) at \(key)")
                assertClose(SIMD3(world.columns.1.x, world.columns.1.y, world.columns.1.z), vector(place.up), 1e-4, "\(name) at \(key)")
                if name == "Zoom" {
                    // The file has its own sensor. The list gives the same view on 36 millimetres.
                    let width = try XCTUnwrap(object.kind.cameraData?.optics.pictureWidthMM)
                    XCTAssertEqual(try XCTUnwrap(pose.cameraFocalLengths[object.id]) * 36 / width, place.lens, accuracy: 1e-3)
                }
            }
        }
        func object(_ name: String) throws -> SceneObject { try XCTUnwrap(doc.objects.values.first { $0.name == name }) }
        let zoom = try XCTUnwrap(object("Zoom").kind.cameraData)
        XCTAssertEqual(zoom.nearClip, 0.2, accuracy: 1e-5)
        XCTAssertEqual(zoom.farClip, 250, accuracy: 1e-2)
        XCTAssertEqual(try object("Plan").kind.cameraData?.projection, .orthographic(width: 7))
        guard case .light(let sun) = try object("Sun").kind, case .light(let bulb) = try object("Bulb").kind, case .light(let beam) = try object("Beam").kind,
              case .light(let panel) = try object("Panel").kind else { return XCTFail("The lights did not come in") }
        XCTAssertEqual(sun.kind, .directional)
        XCTAssertEqual(sun.intensity, 2, accuracy: 1e-5)
        XCTAssertEqual(bulb.kind, .point)
        XCTAssertEqual(bulb.intensity, 150, accuracy: 1e-3)
        assertClose(bulb.color, [1, 0.5, 0.25])
        guard case .spot(let inner, let outer) = beam.kind, case .area = panel.kind else { return XCTFail("Wrong kinds") }
        XCTAssertEqual(outer, 25, accuracy: 1e-3)
        XCTAssertEqual(inner, 20, accuracy: 1e-3)
        XCTAssertTrue(result.report.warnings.contains { $0.message.contains("size of an area light") && $0.message.contains("Panel") })
    }

    func testChildrenOfACameraDoNotTurnWithTheLens() throws {
        var file = FBXFixture()
        file.addMesh(1)
        file.add("Model", 2, "Marker", "Mesh", [File.property("Lcl Translation", SIMD3(0, 100, 0))])
        file.add("Model", 3, "Rig", "Camera", [File.property("Lcl Translation", SIMD3(100, 0, 0)), File.property("Lcl Scaling", SIMD3(2, 2, 2))])
        file.add("NodeAttribute", 4, "", "Camera", [File.property("ApertureMode", Int32(1)), File.property("FieldOfView", 90.0), File.property("FilmOffsetX", 0.1)])
        file.link(1, 2); file.link(2, 3); file.link(3, 0); file.link(4, 3)
        let result = try file.imported(), doc = result.snapshot
        let camera = try XCTUnwrap(doc.objects.values.first { $0.kind.cameraData != nil }), marker = try XCTUnwrap(doc.objects.values.first { $0.name == "Marker" })
        assertClose(doc.worldMatrix(objectID: marker.id).transformPoint(.zero), [1, 2, 0])
        let world = doc.worldMatrix(objectID: camera.id)
        assertClose(world.transformPoint([0, 0, -1]), [2, 0, 0])
        XCTAssertEqual(doc.objects[try XCTUnwrap(camera.parentID)]?.name, "Rig")
        XCTAssertEqual(doc.renderSettings.activeCameraID, camera.id)
        guard case .perspective(let focal)? = camera.kind.cameraData?.projection else { return XCTFail("Not a perspective camera") }
        // Ninety degrees across the 0.816 inches of film that FBX assumes.
        XCTAssertEqual(focal, 0.816 * 25.4 / 2, accuracy: 1e-3)
        XCTAssertEqual(try XCTUnwrap(camera.kind.cameraData?.optics.shiftX), 0.1 / 0.816, accuracy: 1e-5)
    }
}
