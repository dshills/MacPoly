import PolyCore
@testable import PolyStorage
import XCTest

final class OutfitStorageTests: XCTestCase {
    func testAnOutfitSurvivesSavingAndDeclaresItsFeature() throws {
        func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID()
        let bare = try run(empty.characterCommand(CharacterBody(.tall), name: "Hero", objectID: hero, moves: .init(moves: [])).command, empty)
        XCTAssertFalse(try PackageFeature.requirements(for: bare, limits: .default).features.contains("outfits.v1"))
        let scene = try run(bare.dressCommand(Outfit.rider.pieces, on: hero, triangles: 900).command, bare)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        XCTAssertTrue(manifest.requiredFeatures.contains("outfits.v1"))
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        let reopened = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(reopened.wardrobe(on: hero), scene.wardrobe(on: hero))
        XCTAssertEqual(reopened.semanticHash(), scene.semanticHash())
        XCTAssertFalse(reopened.isReadOnly)
        // It is still adjustable, and still comes off.
        var pieces = reopened.wardrobe(on: hero)
        pieces[0].looseness = 0.9
        XCTAssertNoThrow(try run(reopened.dressCommand(pieces, on: hero).command, reopened))
        let off = try run(reopened.dressCommand([], on: hero).command, reopened)
        XCTAssertEqual(off.objects[hero]?.kind.meshData?.modifiers.count, 0)
        XCTAssertEqual(off.garments(on: hero), [])
    }

    /// A version without gloves says that it is too old, instead of calling the project broken.
    func testGlovesHaveAFeatureNameOfTheirOwn() throws {
        func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID()
        let bare = try run(empty.characterCommand(CharacterBody(.tall), name: "Hero", objectID: hero, moves: .init(moves: [])).command, empty)
        XCTAssertFalse(try PackageFeature.requirements(for: run(bare.dressCommand([Garment(.boots)], on: hero).command, bare), limits: .default).features.contains("gloves.v1"))
        let scene = try run(bare.dressCommand([Garment(.gloves)], on: hero).command, bare), url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        var manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        XCTAssertTrue(manifest.requiredFeatures.contains("gloves.v1"))
        XCTAssertEqual(try PackageReader().read(at: url).snapshot.semanticHash(), scene.semanticHash())
        // Projects that were saved before the name existed still open. Nothing else may be missing.
        manifest.requiredFeatures.removeAll { $0 == "gloves.v1" }
        XCTAssertNoThrow(try PackageFeature.validate(manifest: manifest, snapshot: scene, limits: .default))
        manifest.requiredFeatures.removeAll { $0 == "outfits.v1" }
        XCTAssertThrowsError(try PackageFeature.validate(manifest: manifest, snapshot: scene, limits: .default))
    }

    func testButtonFrontIsEditableAfterSaving() throws {
        func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
            try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
        }
        let start = DocumentSnapshot.makeEmpty(), id = ObjectID()
        let bare = try run(start.characterCommand(CharacterBody(.realistic, detail: .medium), name: "Figure", objectID: id, moves: .init(moves: [])).command, start)
        let dressed = try run(bare.dressCommand([Garment(.shirt, shirt: .blouse)], on: id).command, bare)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let manifest = try PackageWriter().write(snapshot: dressed, to: url).manifest
        XCTAssertTrue(manifest.requiredFeatures.contains("shirt-shapes.v1"))
        let reopened = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(reopened.semanticHash(), dressed.semanticHash())
        XCTAssertFalse(reopened.isReadOnly)
        XCTAssertEqual(reopened.wardrobe(on: id).first?.shirtShape, .blouse)
        let plain = try run(reopened.dressCommand([Garment(.shirt)], on: id).command, reopened)
        XCTAssertEqual(plain.wardrobe(on: id).first?.shirtShape, .plain)
    }

    func testBlockHeelsSurviveSavingAndDeclareTheirFeature() throws {
        func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID()
        let bare = try run(empty.characterCommand(CharacterBody(.hero), name: "Hero", objectID: hero, moves: .init(moves: [])).command, empty)
        let scene = try run(bare.dressCommand([Garment(.boots, boot: .heeled)], on: hero).command, bare), url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        XCTAssertTrue(manifest.requiredFeatures.contains("boot-shapes.v1"))
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        let reopened = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(reopened.wardrobe(on: hero).first?.bootShape, .heeled)
        XCTAssertEqual(reopened.semanticHash(), scene.semanticHash())
        XCTAssertFalse(reopened.isReadOnly)
    }
}
