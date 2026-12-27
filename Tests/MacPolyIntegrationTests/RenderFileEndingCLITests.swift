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

final class CPUSkinNoticeCLITests: XCTestCase {
    private func check(_ arguments: [String], json: Bool, expectNotice: Bool) throws {
        let process = Process(), output = Pipe(), errors = Pipe()
        process.executableURL = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("macpoly")
        process.arguments = arguments + (json ? ["--json"] : [])
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let stderr = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        let stdout = String(decoding: data, as: UTF8.self)
        XCTAssertEqual(process.terminationStatus, 0, stdout + stderr)
        let code = "RENDER_CPU_SKIN_APPROXIMATION"
        let expected = expectNotice ? 1 : 0
        if json {
            let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let warnings = try XCTUnwrap(reply["warnings"] as? [[String: Any]])
            XCTAssertEqual(warnings.filter { $0["code"] as? String == code }.count, expected, stdout)
            XCTAssertFalse(stderr.contains(code))
        } else {
            XCTAssertEqual(stderr.components(separatedBy: "warning [\(code)]").count - 1, expected, stderr)
            XCTAssertFalse(stdout.contains(code))
        }
    }

    private func scene(_ root: URL, profile: Bool, strength: Double) throws -> URL {
        var doc = DocumentSnapshot.makeDefault()
        let material = try XCTUnwrap(doc.materials.keys.first)
        doc.materials[material]?.skinProfile = profile ? .standard : nil
        doc.materials[material]?.subsurfaceFactor = strength
        let package = root.appendingPathComponent("\(UUID()).macpoly")
        _ = try PackageWriter().write(snapshot: doc, to: package)
        return package
    }

    func testCPUTilesReportOnceAcrossTilesAndShutterSamples() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for (profile, strength) in [(true, 0.45), (false, 0.45), (true, 0.0), (false, 0.0)] {
            let package = try scene(root, profile: profile, strength: strength)
            for shutter in ["0", "0.5"] {
                for json in [false, true] {
                    let url = root.appendingPathComponent("\(UUID()).png")
                    try check(["render-tiles", package.path, "--output", url.path, "--engine", "cpu",
                               "--width", "32", "--height", "32", "--tile-size", "16", "--spp", "2",
                               "--bounces", "1", "--no-denoise", "--shutter", shutter, "--strata", "2"],
                              json: json, expectNotice: profile && strength > 0)
                    XCTAssertEqual(try Data(contentsOf: url).prefix(4), Data([0x89, 0x50, 0x4e, 0x47]))
                }
            }
        }
    }

    func testSequenceReportsOnceForDecodedSceneStripsOnly() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let package = try scene(root, profile: true, strength: 0.45)
        let asset = SequenceAsset(package.lastPathComponent, kind: .scene)
        for muted in [false, true] {
            var strip = SequenceStrip("Portrait", source: .asset(asset.id), start: 0, duration: 2)
            strip.muted = muted
            let edit = SequenceTimeline(width: 64, height: 64, rate: try RationalRate(24),
                root: .init(name: "Scene", duration: 2, strips: [strip]), assets: [asset])
            let file = root.appendingPathComponent("Edit.mpsequence")
            try edit.encoded().write(to: file)
            for json in [false, true] {
                let output = root.appendingPathComponent(UUID().uuidString)
                try check(["sequence", file.path, "--output", output.path], json: json, expectNotice: !muted)
            }
        }
    }
}
