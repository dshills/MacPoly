import AVFoundation
import Metal
import PolyCore
import PolyStorage
import XCTest

final class RenderFileEndingCLITests: XCTestCase {
    private func run(_ arguments: [String]) throws -> (code: Int32, reply: String) {
        let process = Process(), output = Pipe()
        process.executableURL = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("macpoly")
        process.arguments = arguments + ["--json"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("EndingCLI-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testMismatchesAreRefusedAndLeaveNothingBehind() throws {
        let folder = try folder()
        for (name, more, code) in [
            ("X.mp4", ["--range", "0:3", "--format", "png"], "cli.format_mismatch"), ("X.mp4", ["--range", "0:3", "--format", "prores"], "cli.format_mismatch"),
            ("X.mp4", ["--range", "0:3", "--format", "prores4444"], "cli.format_mismatch"), ("X.mov", ["--range", "0:3", "--format", "mp4"], "cli.format_mismatch"),
            ("X.mov", ["--range", "0:3", "--format", "hevc"], "cli.format_mismatch"), ("X.png", ["--frame", "0", "--format", "mp4"], "cli.format_mismatch"),
            ("X.webm", ["--range", "0:3"], "cli.format_mismatch"), ("X.jpg", ["--frame", "0"], "cli.format_mismatch"),
            ("X.png", ["--range", "0:3"], "cli.sequence_needs_folder"), ("X.mp4", ["--frame", "0"], "cli.movie_requires_range"),
            ("X.mov", ["--range", "0:3", "--resume"], "cli.mutually_exclusive_flags")
        ] {
            let done = try run(["render", "Nothing.macpoly", "--output", folder.appendingPathComponent(name).path] + more)
            XCTAssertEqual(done.code, 2, "\(name) \(more)")
            XCTAssertTrue(done.reply.contains(code), "\(name) \(more): \(done.reply)")
        }
        let edit = try run(["sequence", "Nothing.mpsequence", "--output", folder.appendingPathComponent("X.mp4").path])
        XCTAssertEqual(edit.code, 2)
        XCTAssertTrue(edit.reply.contains("cli.sequence_needs_folder"), edit.reply)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    func testEachEndingMakesItsKindOfFile() async throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Metal unavailable.") }
        let folder = try folder(), package = folder.appendingPathComponent("Scene.macpoly")
        _ = try PackageWriter().write(snapshot: .makeDefault(), to: package)
        let movies: [(name: String, more: [String], codec: FourCharCode)] = [
            ("A.mp4", [], kCMVideoCodecType_H264), ("B.MOV", [], kCMVideoCodecType_AppleProRes422),
            ("C.mp4", ["--format", "hevc"], kCMVideoCodecType_HEVC), ("D.mov", ["--format", "prores4444"], kCMVideoCodecType_AppleProRes4444)
        ]
        for (name, more, codec) in movies {
            let url = folder.appendingPathComponent(name)
            let done = try run(["render", package.path, "--range", "0:1", "--width", "256", "--height", "144", "--output", url.path] + more)
            XCTAssertEqual(done.code, 0, done.reply)
            let track = try await AVURLAsset(url: url).loadTracks(withMediaType: .video).first
            let kind = try await XCTUnwrap(track, name).load(.formatDescriptions).first.map(CMFormatDescriptionGetMediaSubType)
            XCTAssertEqual(kind, codec, name)
        }
        let still = folder.appendingPathComponent("E.png"), frames = folder.appendingPathComponent("Shot.v2")
        XCTAssertEqual(try run(["render", package.path, "--frame", "0", "--width", "64", "--height", "48", "--output", still.path]).code, 0)
        XCTAssertEqual(try Data(contentsOf: still).prefix(4), Data([0x89, 0x50, 0x4E, 0x47]))
        XCTAssertEqual(try run(["render", package.path, "--range", "0:1", "--width", "64", "--height", "48", "--output", frames.path]).code, 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: frames.path).filter { $0.hasSuffix(".png") }.count, 2)
    }
}
