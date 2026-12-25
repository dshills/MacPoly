import PolyCore
import XCTest
@testable import PolyStorage

final class ViewLightStorageTests: XCTestCase {
    func testTheChoiceIsKeptAndOlderProjectsStayAsTheyAre() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for choice in [Bool?.none, true, false] {
            var scene = DocumentSnapshot.makeDefault()
            scene.renderSettings.viewLight = choice
            let file = folder.appendingPathComponent("\(String(describing: choice)).macpoly")
            _ = try PackageWriter().write(snapshot: scene, to: file)
            XCTAssertEqual(try PackageReader().read(at: file).snapshot.renderSettings.viewLight, choice)
            let manifest = try String(contentsOf: file.appendingPathComponent("manifest.json"), encoding: .utf8)
            XCTAssertEqual(manifest.contains("view-light.v1"), choice != nil)
        }
    }
}
