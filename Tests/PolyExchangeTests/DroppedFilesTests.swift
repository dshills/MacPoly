import Foundation
import XCTest
@testable import PolyExchange

final class DroppedFilesTests: XCTestCase {
    private func sort(_ names: [String], folders: Set<String> = [], missing: Set<String> = []) -> DroppedFiles {
        DroppedFiles(names.map { URL(fileURLWithPath: "/drop/\($0)") }) { url in
            (!missing.contains(url.lastPathComponent), folders.contains(url.lastPathComponent))
        }
    }

    func testMixedDropIsSortedByUse() {
        let drop = sort(["Side.PNG", "a.jpg", "b.jpeg", "c.HEIC", "d.tif", "e.tiff", "Shot.macpoly", "Chair.glb", "Notes.txt"],
                        folders: ["Shot.macpoly"])
        XCTAssertEqual(drop.pictures.map(\.lastPathComponent), ["Side.PNG", "a.jpg", "b.jpeg", "c.HEIC", "d.tif", "e.tiff"])
        XCTAssertEqual(drop.projects.map(\.lastPathComponent), ["Shot.macpoly"])
        XCTAssertEqual(drop.models.map(\.route), [.glb])
        XCTAssertEqual(drop.refusals.map(\.reason), ["“Notes.txt” is not a picture, model or project that MacPoly can open."])
        XCTAssertFalse(drop.isEmpty)
    }

    func testModelFilesLeadWhereTheirMenuCommandsLead() {
        let routes: [String: DroppedFiles.ModelRoute] = [
            "glb": .glb, "OBJ": .obj, "usdz": .usd, "usda": .usd, "usdc": .usd, "usd": .usd, "stl": .stl, "blend": .blender, "bvh": .motionCapture, "mp4": .video, "MOV": .video, "m4v": .video,
            "gltf": .profile(.gltf), "FBX": .fbx, "ply": .profile(.ply), "svg": .profile(.svg), "spz": .profile(.spz)]
        for (ext, route) in routes { XCTAssertEqual(DroppedFiles.route(ext), route, ext) }
        for ext in ["", "txt", "pdf", "gif", "macpoly", "png"] { XCTAssertNil(DroppedFiles.route(ext), ext) }
        for format in ExchangeFormat.allCases {
            XCTAssertNotNil(DroppedFiles.route(format.rawValue), "Every exchange format has a place to go")
            guard case .profile(let kept)? = DroppedFiles.route(format.rawValue) else { continue }
            let drop = sort(["Model.\(format.rawValue)"])
            if ExchangeRegistry.profile(kept, direction: .read).available {
                XCTAssertEqual(drop.models.map(\.route), [.profile(kept)])
            } else {
                XCTAssertTrue(drop.isEmpty)
                XCTAssertTrue(drop.refusalText?.contains("cannot be imported here") == true)
            }
        }
    }

    func testRefusalsSayWhy() {
        func reason(_ drop: DroppedFiles) -> String { drop.refusalText ?? "" }
        XCTAssertTrue(reason(sort(["Textures"], folders: ["Textures"])).contains("is a folder"))
        XCTAssertTrue(reason(sort(["Fake.png"], folders: ["Fake.png"])).contains("is a folder"))
        XCTAssertTrue(reason(sort(["Gone.png"], missing: ["Gone.png"])).contains("could not be found"))
        XCTAssertTrue(reason(sort(["Sky.hdr"])).contains("Lighting panel"))
        XCTAssertTrue(reason(DroppedFiles([URL(string: "https://example.com/Side.png")!])).contains("Only files"))
        XCTAssertEqual(sort(["a.txt", "b.txt", "c.txt"]).refusalText,
                       "“a.txt” is not a picture, model or project that MacPoly can open. 2 more files were not used.")
        XCTAssertNil(sort(["a.png"]).refusalText)
        XCTAssertTrue(sort([]).isEmpty)
    }

    func testRepeatsAndVeryLargeDropsAreBounded() {
        XCTAssertEqual(sort(["a.png", "a.png"]).pictures.count, 1)
        let drop = sort((0..<70).map { "\($0).png" })
        XCTAssertEqual(drop.pictures.count, 64)
        XCTAssertEqual(drop.refusals.count, 6)
        XCTAssertTrue(drop.refusalText?.contains("at most 64") == true)
    }

    func testLooksAtRealFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Side.png")
        try Data([1]).write(to: file)
        let drop = DroppedFiles([file, folder, folder.appendingPathComponent("Absent.obj")])
        XCTAssertEqual(drop.pictures, [file])
        XCTAssertEqual(drop.refusals.count, 2)
    }
}
