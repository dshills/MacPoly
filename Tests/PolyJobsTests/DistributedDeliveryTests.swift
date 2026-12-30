import AVFoundation
import Foundation
import PolyCore
import PolyJobs
import PolyMetal
import XCTest

final class DistributedDeliveryTests: XCTestCase {
    private func fixture() throws -> (DeliveryPlan, URL) {
        var document = DocumentSnapshot.makeDefault()
        document.environment.ambientIntensity = 0
        for id in document.objectOrder {
            if case .light = document.objects[id]?.kind {
                document.objects[id]?.kind = .light(.init(kind: .point, intensity: 64))
            }
        }
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: parent) }
        let plan = DeliveryPlan(package: DeliveryPlan.savedPackage, generation: "Batch", width: 192, height: 128,
                                shots: [.init(name: "Turn", start: 1, end: 2, image: .exr)],
                                rate: try .init(24_000, 1_001), samples: 4, engine: .pathTracer)
        return (plan, try plan.save(document, in: parent).deletingLastPathComponent())
    }

    /// Known linear pixels including a highlight above one. No local geometry tracer is involved.
    private func film(_ package: DistributedPackage) -> Data {
        let color = SIMD4<Float>(Float(package.scene.frame), 0.125, 0.25, 1)
        return Array(repeating: color, count: package.scene.width * package.scene.height).withUnsafeBytes { Data($0) }
    }

    func testResumeExcludesMissingReceiptsAndOtherBuilds() throws {
        let (plan, root) = try fixture()
        var fetched = [Int]()
        func lookup(_ package: DistributedPackage) -> Data {
            fetched.append(package.scene.frame)
            return film(package)
        }
        var written = 0
        XCTAssertThrowsError(try DistributedDelivery.run(plan, root: root, rendererIdentity: "metal-a", boundary: {
            if $0 == .afterFrame {
                written += 1
                if written == 2 { throw CancellationError() }
            }
        }, film: lookup))
        XCTAssertEqual(fetched, [1, 2])
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Batch").path))
        XCTAssertThrowsError(try DistributedDelivery.run(plan, root: root, rendererIdentity: "metal-b", resume: true, film: lookup))
        let finished = try DistributedDelivery.run(plan, root: root, rendererIdentity: "metal-a", resume: true, film: lookup)
        XCTAssertEqual(finished.reused, 1)
        XCTAssertEqual(fetched, [1, 2, 2])
        let frame = root.appendingPathComponent("Batch/Turn-0002.exr")
        let decoded = try EXRFilmReader.read(from: frame)
        guard case .float(let red) = decoded.channels["ViewLayer.Combined.R"] else { return XCTFail("Missing linear color") }
        XCTAssertEqual(red.first, 2)
        let verified = try DistributedDelivery.run(plan, root: root, rendererIdentity: "metal-a", resume: true, film: lookup)
        XCTAssertEqual(verified.reused, 2)
        XCTAssertEqual(fetched, [1, 2, 2])
        XCTAssertThrowsError(try DistributedDelivery.run(plan, root: root, rendererIdentity: "metal-a", film: lookup))
    }

    func testInvalidFilmAndUnsupportedRequestCannotPublish() throws {
        var (plan, root) = try fixture()
        XCTAssertThrowsError(try DistributedDelivery.run(plan, root: root, rendererIdentity: "metal-a") { _ in Data() })
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Batch").path))
        plan.generation = "Passes"
        plan.shots[0].passes = true
        XCTAssertThrowsError(try DistributedDelivery.run(plan, root: root, rendererIdentity: "metal-a") { _ in
            XCTFail("Extra passes cannot be dispatched")
            return Data()
        })
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Passes").path))
    }

    func testLocalGraphReadsOnlyCommittedSourceFrames() throws {
        var (plan, root) = try fixture()
        let source = CompositeNode(.input(.init("Base", frameOffset: -1)))
        let grade = CompositeNode(.exposure(stops: -1))
        let graph = CompositeGraph(canvas: .init(width: plan.width, height: plan.height), nodes: [source, grade],
                                   links: [source.link(to: grade)], outputs: [.init("Review", node: grade.id, format: .png)])
        try graph.encoded().write(to: root.appendingPathComponent("graph.json"))
        plan.shots.insert(.init(name: "Grade", start: 2, end: 3, graph: "graph.json", output: "Review", inputs: ["Base": "Turn"]), at: 0)
        var tasks = [String]()
        let result = try DistributedDelivery.run(plan, root: root, rendererIdentity: "metal-a") { package in
            tasks.append(package.scene.shot)
            return self.film(package)
        }
        XCTAssertEqual(tasks, ["Turn", "Turn"])
        XCTAssertEqual(result.frames, 4)
        let image = try CompositeIO.read(from: root.appendingPathComponent("Batch/Grade-0002.png"))
        guard case .float(let red) = image.channels["ViewLayer.Combined.R"] else { return XCTFail("Missing graph output") }
        XCTAssertEqual(try XCTUnwrap(red.first), 0.5, accuracy: 0.01)
    }

    func testDisplayAndMovieResolveOnCoordinator() async throws {
        guard MetalPathTracer.isSupported() else { throw XCTSkip("Requires Metal display resolve.") }
        var (plan, root) = try fixture()
        plan.shots[0].image = .png
        plan.shots[0].movie = .proRes422
        let result = try DistributedDelivery.run(plan, root: root, rendererIdentity: "metal-a", film: film)
        XCTAssertEqual(result.movies, 1)
        let image = try CompositeIO.read(from: root.appendingPathComponent("Batch/Turn-0001.png"))
        XCTAssertEqual(image.width, plan.width)
        let movie = AVURLAsset(url: root.appendingPathComponent("Batch/Turn.mov"))
        let duration = try await movie.load(.duration)
        XCTAssertEqual(CMTimeGetSeconds(duration), 2 * 1001 / 24000.0, accuracy: 0.0001)
    }
}
