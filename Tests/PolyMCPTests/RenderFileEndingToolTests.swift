import AVFoundation
import Metal
import PolyCore
@testable import PolyMCP
import XCTest

final class RenderFileEndingToolTests: XCTestCase {
    private let server = MacPolyMCPServer(host: InMemoryMCPDocumentHost(initialSnapshot: .makeDefault()))

    private func call(_ tool: String, _ arguments: [String: JSONValue]) async throws -> (failed: Bool, text: String) {
        let request = JSONValue.object(["jsonrpc": .string("2.0"), "id": .int(1), "method": .string("tools/call"), "params": .object([
            "name": .string(tool), "arguments": .object(arguments)])])
        let handled = await server.handleJSONRPCMessage(request.toCompactJSONString())
        let result = try JSONDecoder().decode(JSONValue.self, from: Data(XCTUnwrap(handled).utf8))["result"]
        return (result?["isError"]?.boolValue == true, result?["content"]?.arrayValue?.first?["text"]?.stringValue ?? "")
    }

    func testWrongEndingsAreRefusedBeforeRendering() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Endings-\(UUID())")
        var wrong: [(String, String, String?)] = [
            ("render_movie", "mp4", "proRes422"), ("render_movie", "mov", "mp4H264"), ("render_movie", "mov", "mp4HEVC"), ("render_movie", "mp4", "proRes4444"),
            ("render_movie", "png", nil), ("render_movie", "webm", nil), ("render_turntable_mp4", "mov", nil)
        ]
        wrong += ["render_frame", "render_multiview_contact_sheet", "render_pathtraced_contact_sheet", "scene_export_lookboard_contact_sheet", "bake_maps",
                  "compositor_apply_graph"].flatMap { [($0, "mp4", nil), ($0, "jpg", nil)] }
        for (tool, ending, format) in wrong {
            var arguments: [String: JSONValue] = ["outputPath": .string(folder.appendingPathComponent("X.\(ending)").path)]
            arguments["format"] = format.map { .string($0) }
            if tool == "bake_maps" { arguments.merge(["lowPolyObject": .string("Cube"), "highPolyObject": .string("Cube"), "mapType": .string("height")]) { $1 } }
            if tool == "compositor_apply_graph" { arguments["inputPath"] = .string("/nowhere.png") }
            let reply = try await call(tool, arguments)
            XCTAssertTrue(reply.failed && reply.text.contains(".\(ending)"), "\(tool) .\(ending) \(format ?? ""): \(reply.text)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testTheMovieIsWhatItsNameSays() async throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Metal unavailable.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Endings-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let cases: [(name: String, asked: String?, codec: FourCharCode)] = [("A.mp4", nil, kCMVideoCodecType_H264), ("B.mov", nil, kCMVideoCodecType_AppleProRes422),
                                                                            ("C.mp4", "mp4HEVC", kCMVideoCodecType_HEVC), ("D.mov", "proRes4444", kCMVideoCodecType_AppleProRes4444)]
        for (name, asked, codec) in cases {
            let url = folder.appendingPathComponent(name)
            var arguments: [String: JSONValue] = ["outputPath": .string(url.path), "startFrame": .int(0), "endFrame": .int(1), "width": .int(256), "height": .int(144)]
            arguments["format"] = asked.map { .string($0) }
            let reply = try await call("render_movie", arguments)
            XCTAssertFalse(reply.failed, reply.text)
            let track = try await AVURLAsset(url: url).loadTracks(withMediaType: .video).first
            let kind = try await XCTUnwrap(track).load(.formatDescriptions).first.map(CMFormatDescriptionGetMediaSubType)
            XCTAssertEqual(kind, codec, name)
        }
    }
}
