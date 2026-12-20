import Foundation
@testable import PolyExchange
import XCTest

final class BlendRemapTests: XCTestCase {
    func testRemapResolvesOneLiteralTargetInBothDirections() throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Draft/Study.blend")
        let copy = root.appendingPathComponent("Release/v2/Review.blend")
        let asset = root.appendingPathComponent("Draft/Textures/Rose %2F.png")
        for url in [copy,asset] {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        try Data("fixture".utf8).write(to: asset)
        let authorization = try ExchangeRoot(root)
        let original = "//Textures/Rose %2F.png"
        let target = try BlendRelativeRemap.resolve(original,from:source,in:authorization)
        XCTAssertEqual(target.path,asset.path)
        let relative = try BlendRelativeRemap.relativePath(to:target,from:copy)
        XCTAssertEqual(relative, "//../../Draft/Textures/Rose %2F.png")
        XCTAssertEqual(try BlendRelativeRemap.resolve(relative,from:copy,in:authorization).path,asset.path)
        XCTAssertEqual(try BlendRelativeRemap.relativePath(to:target,from:source),original)
        XCTAssertThrowsError(try BlendRelativeRemap.resolve(relative, from:copy,
            in:ExchangeRoot(copy.deletingLastPathComponent())))
    }

    func testRejectsAmbiguousReferencesAndAliases() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let folder = root.appendingPathComponent("Physical")
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        let link = root.appendingPathComponent("Alias")
        try fm.createSymbolicLink(at:link,withDestinationURL:folder)
        let asset = folder.appendingPathComponent("Image.png")
        try Data("fixture".utf8).write(to:asset)
        let auth = try ExchangeRoot(root)
        let source = root.appendingPathComponent("Scene.blend")
        for name in ["//", "///x", "file:///x", "/abs", "Image.png", "//../Image.png",
                     "//Physical//Image.png", "//Physical/../Physical/Image.png", "//Alias/Image.png",
                     "//Physical/\\Image.png", "//Physical/<UDIM>.png", "//Physical", "//Physical/Missing.png"] {
            XCTAssertThrowsError(try BlendRelativeRemap.resolve(name,from:source,in:auth),name)
        }
        XCTAssertThrowsError(try BlendRelativeRemap.checkDirectory(link.appendingPathComponent("Copy.blend"),
                                                                   under:auth,supplied:root))
        XCTAssertNoThrow(try BlendRelativeRemap.checkDirectory(source,under:auth,supplied:root))
    }
}
