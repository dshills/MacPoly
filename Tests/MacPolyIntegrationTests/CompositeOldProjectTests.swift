import Foundation
import PolyCore
import PolyMetal
import PolyStorage
import XCTest

/// Projects of the older "Linear compositor" window, saved by the program before the canvas. Scripts/Parity/old_compositing.swift made them.
final class CompositeOldProjectTests: XCTestCase {
    private let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/Compositing")

    func testEveryKindOpensUnchangedAndRendersTheSamePicture() throws {
        let scenes = ["SceneA": "SceneA.exr", "SceneB": "SceneB.exr", "Plate": "Plate.png"]
        for (name, files, output) in [("TwoScenes", scenes, "Preview"), ("DenoiseImage", ["Render": "SceneA.exr"], "Preview"), ("DenoisePasses", ["Render": "SceneA.exr"], "Preview"),
                                      ("StudioGrade", ["Image": "Plate.png"], "Result"), ("OwnGraph", scenes, "Beauty"), ("OwnGraph", scenes, "Preview")] {
            let project = try PackageReader().read(at: folder.appendingPathComponent(name + ".macpoly")).snapshot, graph = try XCTUnwrap(project.compositeGraph)
            XCTAssertNil(graph.isActive, "Renders of an old project stay as they were.")
            XCTAssertFalse(graph.usesCanvasFeatures, "\(name) can go back to the older program.")
            var inputs: [CompositeInput: LinearFilm] = [:]
            for source in Set(graph.inputs.map(\.source)) { inputs[CompositeInput(source)] = try CompositeIO.read(from: folder.appendingPathComponent(XCTUnwrap(files[source]))) }
            let made = try CompositeProcessor().render(graph: graph, frame: 2, inputs: inputs), expected = try Data(contentsOf: folder.appendingPathComponent("\(name)-\(output).png"))
            XCTAssertEqual(try CompositeIO.image(CompositeIO.png(XCTUnwrap(made[output]))).channels, try CompositeIO.image(expected).channels, "\(name) \(output)")

            // Opening and saving leaves the graph as it was.
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
            defer { try? FileManager.default.removeItem(at: copy) }
            _ = try PackageWriter().write(snapshot: project, to: copy)
            XCTAssertEqual(try PackageReader().read(at: copy).snapshot.compositeGraph, graph)
        }
    }

    /// Without an EXR, a picture becomes part of the project, and then renders show it too.
    func testAStudioGradeRendersFromAPictureInTheProject() throws {
        var project = try PackageReader().read(at: folder.appendingPathComponent("StudioGrade.macpoly")).snapshot
        let image = ImageResource(name: "Plate.png", format: .png, width: 48, height: 27, encodedBytes: try Data(contentsOf: folder.appendingPathComponent("Plate.png")))
        project.images[image.id] = image
        project.compositeGraph?.sources = ["Image": .picture(image.id)]
        let graph = try XCTUnwrap(project.compositeGraph)
        let request = FrameFilmRequest(snapshot: project, clip: nil, tick: 0, camera: project.objectOrder.first { project.objects[$0]?.kind.cameraData != nil },
                                       width: 48, height: 27, engine: .raster, tracing: PathTracerSettings(), isTransparent: false)
        let png = try CompositeRenderer().png(graph, of: request)
        XCTAssertEqual(try CompositeIO.image(png).channels, try CompositeIO.image(Data(contentsOf: folder.appendingPathComponent("StudioGrade-Result.png"))).channels)
    }
}
