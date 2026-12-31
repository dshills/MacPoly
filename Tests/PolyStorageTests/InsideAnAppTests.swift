import XCTest
import PolyCore
@testable import PolyStorage

final class InsideAnAppTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("InsideAnApp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Studio.app/Contents/Resources/Examples"), withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testPlacesInsideAnAppAreFound() throws {
        let examples = folder.appendingPathComponent("Studio.app/Contents/Resources/Examples")
        XCTAssertTrue(examples.appendingPathComponent("Windmill.macpoly").isInsideAnApp)
        XCTAssertTrue(URL(fileURLWithPath: "/Applications/MacPoly.APP/Contents/x.macpoly").isInsideAnApp)
        XCTAssertFalse(folder.appendingPathComponent("My.apple/Windmill.macpoly").isInsideAnApp)
        XCTAssertFalse(folder.appendingPathComponent("Windmill.macpoly").isInsideAnApp)
        let link = folder.appendingPathComponent("Shortcut")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: examples)
        XCTAssertTrue(link.appendingPathComponent("New.macpoly").isInsideAnApp, "A link into the app counts as well")
    }

    /// Opening an example and saving it must leave the app as it was, also when an agent or a script saves.
    func testAnExampleIsNeverWrittenBackIntoTheApp() throws {
        let outside = folder.appendingPathComponent("Start.macpoly")
        let scene = DocumentSnapshot.makeDefault(name: "Example")
        _ = try PackageWriter().write(snapshot: scene, to: outside)
        let example = folder.appendingPathComponent("Studio.app/Contents/Resources/Examples/Start.macpoly")
        try FileManager.default.copyItem(at: outside, to: example)
        let manifest = example.appendingPathComponent("manifest.json")
        let before = try Data(contentsOf: manifest)
        let opened = try PackageReader().read(at: example, recoveryAvailable: false).snapshot

        XCTAssertThrowsError(try PackageWriter().write(snapshot: opened, to: example)) {
            guard case StorageError.readOnlyDocument = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(try Data(contentsOf: manifest), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: example.deletingLastPathComponent().path), ["Start.macpoly"])

        let own = folder.appendingPathComponent("Mine.macpoly")
        _ = try PackageWriter().write(snapshot: opened, to: own)
        XCTAssertEqual(try PackageReader().read(at: own, recoveryAvailable: false).snapshot.objects.count, scene.objects.count)
    }
}

extension InsideAnAppTests {
    func testLocalGalleryMastersRequireSaveAs() {
        let cover = "Last Train.macpoly"
        XCTAssertTrue(ExampleGallery.localFolder.appending(path: cover).isProtectedExample)
        XCTAssertFalse(folder.appending(path: cover).isProtectedExample)
        XCTAssertFalse(ExampleGallery.localFolder.appending(path: "My version.macpoly").isProtectedExample)
    }
}
