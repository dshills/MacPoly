import AVFoundation
import Metal
import PolyCore
@testable import PolyMCP
import XCTest

final class CameraMarkerMCPTests: XCTestCase {
    func testStillsAndMoviesFollowMarkers() async throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Metal unavailable.") }
        var doc = DocumentSnapshot.makeDefault()
        let wide = try XCTUnwrap(doc.objectOrder.first { doc.objects[$0]?.kind.cameraData != nil })
        let source = try XCTUnwrap(doc.objects[wide])
        let close = SceneObject(name: "Close", collectionID: source.collectionID,
                                transform: CameraMath.cameraWorldTransform(eye: [0, 1, 3], target: .zero), kind: source.kind)
        doc.objects[close.id] = close
        doc.objectOrder.append(close.id)
        doc.collections[close.collectionID]?.objectIDs.append(close.id)
        var clip = AnimationClip(name: "Shot", fps: 24, startFrame: 0, endFrame: 5)
        clip.action = ActionSettings(markers: [.init(name: "Cut", tick: clip.tick(atFrame: 3), camera: close.id)])
        doc.clips[clip.id] = clip
        doc.renderSettings.activeCameraID = wide
        doc.renderSettings.activeClipID = clip.id
        let server = MacPolyMCPServer(host: InMemoryMCPDocumentHost(initialSnapshot: doc))
        func call(_ tool: String, _ arguments: [String: JSONValue]) async throws -> JSONValue {
            let request = JSONValue.object(["jsonrpc": .string("2.0"), "id": .int(1), "method": .string("tools/call"), "params": .object([
                "name": .string(tool), "arguments": .object(arguments)])])
            let handled = await server.handleJSONRPCMessage(request.toCompactJSONString())
            let reply = try JSONDecoder().decode(JSONValue.self, from: Data(XCTUnwrap(handled).utf8))
            let text = try XCTUnwrap(reply["result"]?["content"]?.arrayValue?.first?["text"]?.stringValue)
            return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        }
        func camera(_ frame: Int, _ extra: [String: JSONValue] = [:]) async throws -> String? {
            let arguments: [String: JSONValue] = ["frame": .int(Int64(frame)), "width": .int(64), "height": .int(48), "includeBase64Image": .bool(false)]
            return try await call("render_frame", arguments.merging(extra) { $1 })["camera"]?.stringValue
        }
        let before = try await camera(2), after = try await camera(3), chosen = try await camera(3, ["camera": .string(source.name)])
        XCTAssertEqual(before, source.name)
        XCTAssertEqual(after, "Close")
        XCTAssertEqual(chosen, source.name)

        /// The brightness of each pixel of the frames of a movie.
        func movie(_ extra: [String: JSONValue] = [:]) async throws -> [[Int]] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("CameraMarkers-\(UUID()).mov")
            defer { try? FileManager.default.removeItem(at: url) }
            let arguments: [String: JSONValue] = ["startFrame": .int(0), "endFrame": .int(5), "width": .int(64), "height": .int(48),
                                                  "format": .string("proRes422"), "outputPath": .string(url.path)]
            _ = try await call("render_movie", arguments.merging(extra) { $1 })
            let reader = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            reader.requestedTimeToleranceBefore = .zero
            reader.requestedTimeToleranceAfter = .zero
            var frames = [[Int]]()
            for frame in 0...5 {
                let image = try await reader.image(at: CMTime(value: CMTimeValue(2 * frame + 1), timescale: 48)).image
                var bytes = [UInt8](repeating: 0, count: 64 * 48)
                let context = try XCTUnwrap(CGContext(data: &bytes, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 64,
                                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
                context.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 48))
                frames.append(bytes.map(Int.init))
            }
            return frames
        }
        func difference(_ a: [Int], _ b: [Int]) -> Int { zip(a, b).map { abs($0 - $1) }.reduce(0, +) / a.count }
        let cut = try await movie(), whole = try await movie(["camera": .string(source.name)])
        for frame in 0...5 {
            if frame < 3 { XCTAssertLessThanOrEqual(difference(cut[frame], whole[frame]), 1, "Frame \(frame) comes before the cut") }
            else { XCTAssertGreaterThan(difference(cut[frame], whole[frame]), 3, "Frame \(frame) shows Close") }
        }
    }
}
