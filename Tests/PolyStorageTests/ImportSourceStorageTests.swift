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
        XCTAssertFalse(manifest.requiredFeatures.contains("import-figures.v1"))
        // A character remembers more.
        let figure = ImportSource.Figure(skin: "a1", bones: ["Hips": "b2", "Hand/L": "c3"], moves: ["Walk": "d4"])
        var hero = scene
        hero.objects[id]?.importSource?.figure = figure
        hero.objects[id]?.importSource?.shapes = ["Smile": "e5"]
        XCTAssertNotEqual(hero.semanticHash(), scene.semanticHash())
        let other = url.appendingPathExtension("macpoly")
        defer { try? FileManager.default.removeItem(at: other) }
        XCTAssertTrue(try PackageWriter().write(snapshot: hero, to: other).manifest.requiredFeatures.contains("import-figures.v1"))
        let again = try PackageReader().read(at: other).snapshot
        XCTAssertEqual(again.objects[id]?.importSource?.figure, figure)
        XCTAssertEqual(again.objects[id]?.importSource?.shapes, ["Smile": "e5"])
        XCTAssertFalse(again.isReadOnly)
        XCTAssertNotNil(ImportSource(file: "a", place: String(repeating: "x", count: 2000), part: "b").problem)
    }
}
