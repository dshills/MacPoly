import Foundation
import XCTest
import PolyCore
import PolyAutomation
import PolyExchange

final class ExtensionExportTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func contents() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path) }

    private func plan() throws -> CollectionExportPlan {
        let scene = DocumentSnapshot.makeDefault()
        return try .init(snapshot: scene, recipe: .init(jobs: [.init(collection: scene.rootCollectionID.uuidString, stem: "prop", format: .obj)]))
    }

    func testFormatsMatchTheBatchExporter() {
        XCTAssertEqual(Set(ExtensionExport.formats), Set(CollectionExportRecipe.formats.map(\.rawValue)))
    }

    func testStageIsInvisibleUntilPublishedAndCanBeWithdrawn() throws {
        let plan = try plan(), losses = plan.report.combined.requiredLossCodes
        let target = folder.appending(path: "Out")
        var stage: CollectionExportStage? = try plan.stage(for: target, approved: losses)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        try stage?.publish()
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.appending(path: "prop.obj").path))
        XCTAssertThrowsError(try stage?.publish())
        stage?.withdraw()
        XCTAssertEqual(try contents(), [])
        XCTAssertThrowsError(try stage?.publish(), "A withdrawn stage is spent")
        stage = try plan.stage(for: target, approved: losses)
        XCTAssertEqual(try contents().count, 1)
        stage = nil
        XCTAssertEqual(try contents(), [], "An unpublished stage removes itself")
    }

    func testWithdrawLeavesAReplacementAlone() throws {
        let plan = try plan(), target = folder.appending(path: "Out")
        let stage = try plan.stage(for: target, approved: plan.report.combined.requiredLossCodes)
        try stage.publish()
        try FileManager.default.moveItem(at: target, to: folder.appending(path: "Moved"))
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        stage.withdraw()
        XCTAssertEqual(try contents().sorted(), ["Moved", "Out"])
    }

    func testPublishNeverReplacesWhatAppearedMeanwhile() throws {
        let plan = try plan(), losses = plan.report.combined.requiredLossCodes
        let target = folder.appending(path: "Out")
        var stage: CollectionExportStage? = try plan.stage(for: target, approved: losses)
        // A dangling link raced into place must not be followed or replaced.
        try FileManager.default.createSymbolicLink(at: target, withDestinationURL: folder.appending(path: "Elsewhere"))
        XCTAssertThrowsError(try stage?.publish())
        stage?.withdraw()
        stage = nil
        XCTAssertEqual(try contents(), ["Out"])
    }
}
