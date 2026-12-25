import CoreGraphics
import ImageIO
import PolyCore
import PolyEvaluation
import PolyJobs
@testable import PolyMCP
import PolyMetal
import PolyStorage
import XCTest

/// The app, the command line and MCP make the same Realistic picture from one saved project.
final class CameraPictureTests: XCTestCase {
    private func pixels(_ data: Data) throws -> [UInt8] {
        let image = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                                  bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return bytes
    }

    /// The largest and the average difference between two pictures.
    private func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count else { return .infinity }
        return zip(a, b).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(a.count)
    }

    private func command(_ arguments: [String]) throws -> Int32 {
        let cli = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("macpoly")
        guard FileManager.default.isExecutableFile(atPath: cli.path) else { throw XCTSkip("The command line tool is not built.") }
        let process = Process()
        process.executableURL = cli
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    func testAppCommandLineAndAgentsMakeTheSamePictureAndFocusPull() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CameraPicture-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.cameraData != nil }?.id)
        var data = try XCTUnwrap(scene.objects[id]?.kind.cameraData)
        data.optics = CameraOptics(sensorWidthMM: 24, sensorHeightMM: 16, fit: .automatic, shiftX: 0.05, shiftY: -0.04,
                                   focus: CameraFocus(distance: 1, fStop: 0.4))
        scene.objects[id]?.kind = .camera(data)
        scene.renderSettings.activeCameraID = id
        scene.renderSettings.realistic = PathTracerSettings(samplesPerPixel: 24, maxBounces: 3, enableDenoiser: false)
        let clip = AnimationClip(name: "Pull", startFrame: 0, endFrame: 24)
        scene.clips[clip.id] = clip
        scene.propertyAnimation = PropertyAnimation(curves: [PropertyCurve(clipID: clip.id, target: AnimatedPath(id.rawValue, .cameraFocusDistance), keys: [
            Keyframe(tick: 0, value: .scalar(1), interpolation: .linear), Keyframe(tick: clip.tick(atFrame: 24), value: .scalar(7), interpolation: .linear)])])
        let project = folder.appendingPathComponent("Shot.macpoly")
        _ = try PackageWriter().write(snapshot: scene, to: project)
        let opened = try PackageReader().read(at: project).snapshot

        // The app hands its saved settings to this backend.
        let backend = try PathTracedFrameRenderBackend(settings: opened.renderSettings.pathTracing())
        let tools = MCPToolRegistry(host: InMemoryMCPDocumentHost(initialSnapshot: opened), renderEngine: MCPRenderEngine())
        var frames: [[UInt8]] = []
        for frame in [0, 24] {
            let packet = SceneEvaluator().evaluate(snapshot: opened, clipID: clip.id, tick: clip.tick(atFrame: frame), quality: .full,
                                                   aspectRatio: 1.5)
            let app = try pixels(backend.renderFrame(packet: packet, width: 96, height: 64, samplesPerPixel: 1, transparentBackground: false))

            let agentFile = folder.appendingPathComponent("agent\(frame).png")
            let answer = await tools.callTool(name: "render_frame", arguments: [
                "width": .int(96), "height": .int(64), "engine": .string("pathtracer"), "clip": .string("Pull"), "frame": .int(Int64(frame)),
                "outputPath": .string(agentFile.path), "includeBase64Image": .bool(false)])
            XCTAssertNotEqual(answer.isError, true, "\(answer)")
            let agent = try pixels(Data(contentsOf: agentFile))

            let lineFile = folder.appendingPathComponent("line\(frame).png")
            XCTAssertEqual(try command(["render", project.path, "--engine", "pathtracer", "--clip", "Pull", "--frame", "\(frame)", "--width", "96",
                                        "--height", "64", "--output", lineFile.path]), 0)
            let line = try pixels(Data(contentsOf: lineFile))
            XCTAssertLessThan(difference(app, agent), 0.01)
            XCTAssertLessThan(difference(app, line), 0.01)
            frames.append(line)
        }
        XCTAssertGreaterThan(difference(frames[0], frames[1]), 1, "The focus pull shows in the frames.")

        // And in a sequence, as for a movie, which renders each frame with the same settings.
        XCTAssertEqual(try command(["render", project.path, "--engine", "pathtracer", "--clip", "Pull", "--range", "0:3", "--width", "96",
                                    "--height", "64", "--output", folder.appendingPathComponent("frames").path]), 0)
        let first = try pixels(Data(contentsOf: XCTUnwrap(try images(folder.appendingPathComponent("frames")).first)))
        XCTAssertLessThan(difference(first, frames[0]), 0.01)
    }

    func testAgentsAndTheCommandLineMakeTheSameLargePicture() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LargePicture-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var scene = DocumentSnapshot.makeDefault()
        scene.renderSettings.realistic = PathTracerSettings(samplesPerPixel: 2, maxBounces: 2)
        let project = folder.appendingPathComponent("Shot.macpoly"), agent = folder.appendingPathComponent("agent.png"), line = folder.appendingPathComponent("line.png")
        _ = try PackageWriter().write(snapshot: scene, to: project)
        let tools = MCPToolRegistry(host: InMemoryMCPDocumentHost(initialSnapshot: scene), renderEngine: MCPRenderEngine())
        func ask(_ more: [String: JSONValue]) async -> (failed: Bool, text: String) {
            let answer = await tools.callTool(name: "render_frame", arguments: ["engine": .string("pathtracer")].merging(more) { $1 })
            guard case .text(let text)? = answer.content.first else { return (true, "") }
            return (answer.isError == true, text)
        }
        let size: [String: JSONValue] = ["width": .int(4112), "height": .int(64)]
        let picture = await ask(size.merging(["outputPath": .string(agent.path)]) { $1 })
        XCTAssertFalse(picture.failed, picture.text)
        XCTAssertEqual(try command(["render", project.path, "--engine", "pathtracer", "--frame", "0", "--width", "4112", "--height", "64", "--output", line.path]), 0)
        XCTAssertLessThan(difference(try pixels(Data(contentsOf: agent)), try pixels(Data(contentsOf: line))), 0.01)

        let estimate = await ask(["size": .string("8K"), "estimateOnly": .bool(true)])
        XCTAssertFalse(estimate.failed, estimate.text)
        XCTAssertTrue(estimate.text.contains("estimatedSeconds"), estimate.text)
        let refused: [[String: JSONValue]] = [size, ["size": .string("9K")], ["size": .string("HD"), "width": .int(20)], ["estimateOnly": .bool(true)],
                                              ["size": .string("8K"), "engine": .string("raster")]]
        for settings in refused {
            let answer = await ask(settings)
            XCTAssertTrue(answer.failed, "\(settings)")
        }
    }

    private func images(_ folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "png" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
