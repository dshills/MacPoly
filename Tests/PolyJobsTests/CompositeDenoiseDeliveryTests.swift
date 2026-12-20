import CryptoKit
import Foundation
import Metal
import PolyCore
import PolyJobs
import PolyMetal
import PolyStorage
import XCTest

final class CompositeDenoiseDeliveryTests: XCTestCase {
    func testDeliveryUsesSourceDisplayAfterCompositingOnlyWhenRequested() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let graph = CompositeGraph.denoising(canvas: .init(width: 16, height: 16))
        try graph.encoded().write(to: root.appendingPathComponent("Graph.json"))
        var input = LinearFilm(width: 16, height: 16)
        input.setRGBA("ViewLayer.Combined", Array(repeating: [0.5,0.5,0.5,1], count: 256))
        try CompositeIO.write(input, to: root.appendingPathComponent("Source.exr"))
        var shot = DeliveryShot(name: "Display", start: 0, end: 0, graph: "Graph.json",
            output: "Preview", files: ["Render": "Source.exr"], useFilmColor: true)
        var plan = DeliveryPlan(package: "Source.macpoly", generation: "Print", width: 16, height: 16,
                                shots: [shot], rate: try .init(24))
        XCTAssertEqual(plan.version, 2)
        plan.version = 1
        XCTAssertThrowsError(try plan.validate())
        plan.version = 2
        plan.shots[0].image = .exr
        XCTAssertThrowsError(try plan.validate())
        plan.shots[0].image = .png
        plan.shots[0].graph = nil
        XCTAssertThrowsError(try plan.validate())
        plan.shots = [shot]
        var doc = DocumentSnapshot.makeDefault()
        _ = try PackageWriter().write(snapshot: doc, to: root.appendingPathComponent(plan.package))
        let raster = MockFrameRenderBackend()
        XCTAssertThrowsError(try DeliveryRunner.run(plan, root: root, backend: raster)) { error in
            XCTAssertTrue(String(describing: error).contains("embedded film"))
        }
        // A constant black test cube makes applying the transform unambiguous.
        let cube = Data(count: 17 * 17 * 17 * 12)
        let digest = SHA256.hash(data: cube).map { String(format: "%02x", $0) }.joined()
        let profile: [String: Any] = [
            "version": 1, "workingSpace": "Linear Rec.709", "display": "sRGB", "view": "Test", "look": "",
            "configDigest": digest, "dependencyDigests": ["black": digest], "dimension": 17,
            "roles": ["scene_linear": "Linear Rec.709", "data": "Non-Color"], "exposure": 0,
            "cubeDigest": digest, "cube": cube.base64EncodedString()
        ]
        doc.filmColor = try JSONDecoder().decode(FilmColorConfiguration.self,
            from: JSONSerialization.data(withJSONObject: profile))
        plan.package = "Film.macpoly"
        _ = try PackageWriter().write(snapshot: doc, to: root.appendingPathComponent(plan.package))
        shot.name = "Plain"
        shot.useFilmColor = nil
        plan.shots.append(shot)
        _ = try DeliveryRunner.run(plan, root: root, backend: raster)
        for (name, expected) in [("Display", Float.zero), ("Plain", Float(0.5))] {
            let output = try CompositeIO.read(from: root.appendingPathComponent("Print/\(name)-0000.png"))
            guard case .float(let red) = output.channels["ViewLayer.Combined.R"] else { return XCTFail("Missing R") }
            XCTAssertEqual(red[0], expected, accuracy: 0.01)
        }
        XCTAssertEqual(try DeliveryRunner.run(plan, root: root, resume: true, backend: raster).reused, 2)
        plan.shots[0].useFilmColor = nil
        XCTAssertThrowsError(try DeliveryRunner.run(plan, root: root, resume: true, backend: raster))
    }

    func testGuidedEXRSourceToReopenedGraphAndVerifiedResume() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Metal unavailable.") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var doc = DocumentSnapshot.makeDefault()
        doc.compositeGraph = .denoising(canvas: .init(width: 64, height: 64), guidance: .both)
        let package = root.appendingPathComponent("Source.macpoly")
        _ = try PackageWriter().write(snapshot: doc, to: package)
        var graph = try XCTUnwrap(PackageReader().read(at: package).snapshot.compositeGraph)
        let file = root.appendingPathComponent("Filter.json")
        try graph.encoded().write(to: file)
        let plan = DeliveryPlan(package: "Source.macpoly", generation: "Print", width: 64, height: 64, shots: [
            .init(name: "Noisy", start: 0, end: 0, image: .exr, passes: true),
            .init(name: "Clean", start: 0, end: 0, image: .exr, graph: "Filter.json",
                  output: "Beauty", inputs: ["Render": "Noisy"])
        ], rate: try .init(24))
        // EXR sources go through the path tracer directly. No PNG frame may substitute.
        let raster = MockFrameRenderBackend()
        let result = try DeliveryRunner.run(plan, root: root, backend: raster)
        XCTAssertEqual(result.frames, 2)
        XCTAssertEqual(raster.renderedCallCount, 0)
        let input = try CompositeIO.read(from: root.appendingPathComponent("Print/Noisy-0000.exr"))
        let output = try CompositeIO.read(from: root.appendingPathComponent("Print/Clean-0000.exr"))
        let reference = try XCTUnwrap(CompositeProcessor().render(graph: graph, frame: 0,
            inputs: [.init("Render"): input], tileSize: 11)["Beauty"])
        for channel in ["R", "G", "B", "A"] {
            let name = "ViewLayer.Combined." + channel
            guard case .float(let values) = output.channels[name], case .float(let truth) = reference.channels[name] else {
                return XCTFail("Missing linear EXR channel.")
            }
            XCTAssertEqual(values.count, 64 * 64)
            for (sample, expected) in zip(values, truth) {
                XCTAssertEqual(sample, expected, accuracy: channel == "A" ? 0 : 0.0001 * max(1, abs(expected)))
            }
        }
        XCTAssertEqual(try DeliveryRunner.run(plan, root: root, resume: true, backend: raster).reused, 2)
        try graph.setDenoiseGuidance(.image, on: graph.outputs[0].node, source: .init("Render"))
        try graph.encoded().write(to: file)
        XCTAssertThrowsError(try DeliveryRunner.run(plan, root: root, resume: true, backend: raster))
    }
}
