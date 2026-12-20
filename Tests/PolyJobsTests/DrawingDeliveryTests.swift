import Foundation
import PolyCore
import PolyEvaluation
import PolyJobs
import PolyMetal
import PolyStorage
import XCTest

final class DrawingDeliveryTests: XCTestCase {
    func testDrawingOverlayShotAndGraphInputRetime() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var doc = DocumentSnapshot.makeDefault()
        var drawing = DrawingProject(width: 64, height: 64, rate: try .init(12))
        drawing.materials[0].color = [1,0,0,1]
        drawing.layers[0].exposures = [.init(frame: 1, strokes: [
            .init(material: drawing.materials[0].id, points: [.init([4,24,0]),.init([57,24,0])])
        ])]
        doc.drawing = drawing
        _ = try PackageWriter().write(snapshot: doc, to: folder.appendingPathComponent("Plate.macpoly"))
        try drawing.encoded().write(to: folder.appendingPathComponent("Overlay.mpdraw"))
        let input = CompositeNode(.input(.init("Ink")))
        let graph = CompositeGraph(canvas: .init(width: 64, height: 64), nodes: [input], links: [],
            outputs: [.init("Overlay", node: input.id, format: .png)])
        try graph.encoded().write(to: folder.appendingPathComponent("Graph.json"))
        let plan = DeliveryPlan(package: "Plate.macpoly", generation: "V1", width: 64, height: 64, shots: [
            .init(name: "Plate", start: 0, end: 2, includeDrawing: true),
            .init(name: "Graph", start: 0, end: 2, graph: "Graph.json", output: "Overlay",
                  files: ["Ink": "Overlay.mpdraw"])
        ], rate: try .init(24))
        let result = try DeliveryRunner.run(plan, root: folder, backend: MockFrameRenderBackend())
        XCTAssertEqual(result.frames, 6)
        for shot in ["Plate","Graph"] {
            let image = try CompositeIO.read(from: folder.appendingPathComponent("V1/\(shot)-0002.png"))
            guard case .float(let red) = image.channels["ViewLayer.Combined.R"],
                  case .float(let green) = image.channels["ViewLayer.Combined.G"] else {
                return XCTFail("Missing drawing image")
            }
            XCTAssertEqual(red[24 * 64 + 20], 1, accuracy: 0.01)
            XCTAssertEqual(green[24 * 64 + 20], 0, accuracy: 0.01)
        }
        let early = try CompositeIO.read(from: folder.appendingPathComponent("V1/Graph-0000.png"))
        guard case .float(let alpha) = early.channels["ViewLayer.Combined.A"] else { return XCTFail("Missing alpha") }
        XCTAssertEqual(alpha[24 * 64 + 20], 0)
    }

    func testNativeCameraWorldPlacementMatchesDepthUnits() throws {
        let snapshot = DocumentSnapshot.makeDefault()
        let packet = SceneEvaluator().evaluate(snapshot: snapshot, quality: .full,
            cameraObjectID: snapshot.renderSettings.activeCameraID, aspectRatio: 1.5)
        let camera = DrawingCamera(packet.activeCamera, width: 96, height: 64)
        let sample = SIMD3<Double>(15.5, 31.5, 4.75)
        let p = try camera.unproject(sample)
        let back = try camera.project(p)
        XCTAssertEqual(back.x, sample.x, accuracy: 1e-5)
        XCTAssertEqual(back.y, sample.y, accuracy: 1e-5)
        XCTAssertEqual(back.z, sample.z, accuracy: 1e-5)
    }
}

extension DrawingDeliveryTests {
    func testSavedMaskControlsDrawingAcrossDeliveryFrames() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let rate = try RationalRate(24)
        var scene = DocumentSnapshot.makeDefault()
        var drawing = DrawingProject(width: 64, height: 64, rate: rate)
        drawing.layers[0].mask = .inside
        drawing.layers[0].exposures = [.init(frame: 0, strokes: [
            .init(material: drawing.materials[0].id, points: [.init([1,25,0]),.init([60,25,0])])
        ])]
        scene.drawing = drawing
        let mask = TrackingMask(name: "Window", reference: 0, markerIDs: [], shapes: [
            .init(frame: 0, vertices: [[2,2],[30,2],[30,60],[2,60]]),
            .init(frame: 1, vertices: [[32,2],[61,2],[61,60],[32,60]])
        ])
        scene.tracking = .init(camera: .init(width:64,height:64,focal:32), rate: rate, masks: [mask])
        _ = try PackageWriter().write(snapshot: scene, to: folder.appendingPathComponent("Matte.macpoly"))
        let plan = DeliveryPlan(package: "Matte.macpoly", generation: "Frames", width: 64, height: 64,
            shots: [.init(name: "Mask",start: 0,end: 1,includeDrawing: true)], rate: rate, transparent: true)
        _ = try DeliveryRunner.run(plan, root: folder, backend: MockFrameRenderBackend())
        for i in 0...1 {
            let result = try CompositeIO.read(from: folder.appendingPathComponent("Frames/Mask-000\(i).png"))
            guard case .float(let samples) = result.channels["ViewLayer.Combined.A"] else {
                return XCTFail("Alpha is missing")
            }
            XCTAssertEqual(samples[25 * 64 + 16], i == 0 ? 1 : 0)
            XCTAssertEqual(samples[25 * 64 + 48], i == 0 ? 0 : 1)
        }
    }
}
