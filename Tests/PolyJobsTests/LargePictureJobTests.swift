import ImageIO
import Metal
import PolyCore
@testable import PolyJobs
import PolyMetal
import PolyStorage
import XCTest

final class LargePictureJobTests: XCTestCase {
    private var root = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("LargePicture-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func request(_ width: Int, _ height: Int, sequence: Bool = false) -> RenderJobRequest {
        RenderJobRequest(snapshot: .makeDefault(), settings: RenderSettings(width: width, height: height),
                         target: sequence ? .sequence(startFrame: 0, endFrame: 1, outputDirectory: root, filenamePrefix: "Frame")
                             : .singleFrame(frame: 0, outputURL: root.appendingPathComponent("Large.png")))
    }

    func testOnlySinglePicturesWithTheRightRendererMayBeLarge() throws {
        let large = RenderSettings.maxLargeDimension
        XCTAssertNoThrow(try RenderJobRunner.preflight(request: request(large, large), largestSide: large))
        XCTAssertNoThrow(try RenderJobRunner.preflight(request: request(4096, 4096)))
        XCTAssertThrowsError(try RenderJobRunner.preflight(request: request(4097, 16)))
        XCTAssertThrowsError(try RenderJobRunner.preflight(request: request(16, 4097, sequence: true), largestSide: large))
        XCTAssertThrowsError(try RenderJobRunner.preflight(request: request(large + 1, 16), largestSide: large))
        XCTAssertEqual(MockFrameRenderBackend().largestSide, 4096)
        // The memory does not grow with the picture.
        let need = try RenderJobRunner.resources(for: request(large, large), frames: 1)
        XCTAssertEqual(need.cpuScratchBytes + need.gpuResidencyBytes, 1 << 30)
    }

    func testOnlyLargePicturesNeedANewerApp() throws {
        for (width, features) in [(4096, []), (4097, ["large-pictures.v1"])] {
            var scene = DocumentSnapshot.makeDefault()
            scene.renderSettings.width = width
            let url = root.appendingPathComponent("\(width).macpoly")
            let manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
            XCTAssertEqual(manifest.requiredFeatures, features)
            XCTAssertEqual(try PackageReader().read(at: url).snapshot.renderSettings.width, width)
        }
    }

    func testALargePictureTellsItsTimeAndProgress() throws {
        guard let device = MTLCreateSystemDefaultDevice(), MetalPathTracer.isSupported(device: device) else { throw XCTSkip("Requires Metal ray tracing.") }
        let backend = try PathTracedFrameRenderBackend(settings: PathTracerSettings(samplesPerPixel: 2, maxBounces: 2)), request = request(4112, 64)
        let estimate = try RenderJobRunner.estimate(request, tracing: backend.pathTracerSettings)
        XCTAssertGreaterThan(estimate.seconds, 0)
        XCTAssertLessThan(estimate.seconds, 60)
        let plan = try RenderJobRunner.preflight(request: request, largestSide: backend.largestSide), seen = Seen()
        let done = RenderJobRunner.execute(jobID: RenderJobID(), request: request, preflight: plan, backend: backend) { seen.parts.append($0.fractionCompleted) }
        XCTAssertEqual(done.state, .completed, done.errorMessage ?? "")
        XCTAssertEqual(seen.parts, seen.parts.sorted())
        XCTAssertGreaterThan(Set(seen.parts).count, 4)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(root.appendingPathComponent("Large.png") as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil)), bytes = try XCTUnwrap(image.dataProvider?.data) as Data
        XCTAssertEqual([image.width, image.height], [4112, 64])
        XCTAssertGreaterThan(Set(bytes).count, 20)
        // The separate passes come only with pictures in one piece.
        XCTAssertEqual(try PathTracedFrameRenderBackend(settings: PathTracerSettings(enableAOVExport: true)).largestSide, 4096)
    }

    private final class Seen: @unchecked Sendable { var parts = [Double]() }

    func testTimesReadWell() {
        let times = [(20.0, "less than a minute"), (70, "about a minute"), (740, "about 12 minutes"), (5900, "about 98 minutes"), (7300, "about 2 hours"), (9100, "about 2.5 hours")]
        for (seconds, text) in times { XCTAssertEqual(LargePictureEstimate(seconds: seconds).time, text) }
        XCTAssertEqual(PictureSize(name: "8k").map { [$0.width, $0.height] }, [7680, 4320])
        XCTAssertEqual(PictureSize(name: "16K")?.width, 15360)
        XCTAssertNil(PictureSize(name: "9K"))
    }
}
