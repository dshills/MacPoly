import PolyCore
@testable import PolyStorage
import XCTest

final class ImportSourceStorageTests: XCTestCase {
    func testTheFileOfAnImportSurvivesSavingAndDeclaresItsFeature() throws {
        func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        let id = ObjectID(), bare = try run(.addPrimitive(name: "Crate", kind: .cube(), objectID: id), .makeEmpty(name: "Stage"))
        XCTAssertFalse(try PackageFeature.requirements(for: bare, limits: .default).features.contains("import-sources.v1"))
        let file = URL(fileURLWithPath: "/Users/someone/Private/Crate.glb"), scene = bare.rememberingImport(of: file)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        XCTAssertTrue(manifest.requiredFeatures.contains("import-sources.v1"))
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        let reopened = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(reopened.objects[id]?.importSource, scene.objects[id]?.importSource)
        XCTAssertEqual(reopened.semanticHash(), scene.semanticHash())
        XCTAssertFalse(reopened.isReadOnly)
        // The mesh still counts as untouched after saving and opening.
        XCTAssertEqual(reopened.rememberingImport(of: file).objects[id]?.importSource?.mesh, scene.objects[id]?.importSource?.mesh)
        let text = try String(decoding: PackageCodec.encodeScene(from: scene), as: UTF8.self)
        XCTAssertTrue(text.contains("Crate.glb"))
        XCTAssertFalse(text.contains("someone") || text.contains("Private"))
        XCTAssertNotNil(ImportSource(file: "a", place: String(repeating: "x", count: 2000), part: "b").problem)
    }
}
