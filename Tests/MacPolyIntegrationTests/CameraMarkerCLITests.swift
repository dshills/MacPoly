import Foundation
import Metal
import PolyCore
import PolyStorage
import XCTest

/// ANIM-03 through the command line, which is also how a delivery machine renders.
final class CameraMarkerCLITests: XCTestCase {
    private func run(_ arguments: [String]) throws -> [String: Any] {
        let products = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let process = Process(), output = Pipe()
        process.executableURL = products.appendingPathComponent("macpoly")
        process.arguments = arguments + ["--json"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: data, as: UTF8.self))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testStillsSequencesAndTilesFollowMarkers() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Metal unavailable.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CameraCLI-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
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
        doc.renderSettings = RenderSettings(width: 64, height: 48, samplesPerPixel: 1, activeCameraID: wide, activeClipID: clip.id)
        let package = folder.appendingPathComponent("Shot.macpoly")
        _ = try PackageWriter().write(snapshot: doc, to: package)

        func still(_ frame: Int, _ extra: [String] = []) throws -> (camera: String?, image: Data) {
            let url = folder.appendingPathComponent("\(UUID()).png")
            let reply = try run(["render", package.path, "--frame", "\(frame)", "--output", url.path] + extra)
            return ((reply["result"] as? [String: Any])?["cameraID"] as? String, try Data(contentsOf: url))
        }
        let before = try still(2), after = try still(3), chosen = try still(3, ["--camera", source.name])
        XCTAssertEqual(before.camera, wide.uuidString)
        XCTAssertEqual(after.camera, close.id.uuidString)
        XCTAssertEqual(chosen.camera, wide.uuidString)
        XCTAssertNotEqual(before.image, after.image)
        XCTAssertEqual(before.image, chosen.image, "Nothing moves, so only the camera makes a difference")

        let frames = folder.appendingPathComponent("Frames")
        _ = try run(["render", package.path, "--range", "1:4", "--output", frames.path])
        let pictures = try FileManager.default.contentsOfDirectory(at: frames, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "png" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.map { try Data(contentsOf: $0) }
        XCTAssertEqual(pictures, [before.image, before.image, after.image, after.image])

        func tile(_ frame: Int, _ extra: [String] = []) throws -> Data {
            let url = folder.appendingPathComponent("\(UUID()).png")
            _ = try run(["render-tiles", package.path, "--output", url.path, "--frame", "\(frame)", "--spp", "4", "--engine", "cpu"] + extra)
            return try Data(contentsOf: url)
        }
        let wideTile = try tile(2)
        XCTAssertNotEqual(wideTile, try tile(3))
        XCTAssertEqual(wideTile, try tile(3, ["--camera", source.name]))
        // The shutter of frame 2 ends exactly where Close begins, so it must look like Wide alone.
        XCTAssertEqual(try tile(2, ["--shutter", "1"]), try tile(2, ["--shutter", "1", "--camera", source.name]))
    }
}
