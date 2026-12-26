import PolyCore
@testable import PolyStorage
import XCTest

/// The settings of an animal come back with the project, and need a reader that knows them.
final class AnimalStorageTests: XCTestCase {
    func testAnAnimalComesBackWithItsSettings() throws {
        let empty = DocumentSnapshot.makeEmpty()
        var body = AnimalBody(.deer, height: 1.13)
        body.shape.neck = 0.47
        body.colors[.coat] = [0.31, 0.127, 0.0533]
        let doc = try DocumentReducer.apply(command: empty.animalCommand(body, name: "Deer", moves: .init(moves: [.walk], speed: 1.1)).command, to: empty, selection: .init()).get().snapshot
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: file) }
        let written = try PackageWriter().write(snapshot: doc, to: file)
        XCTAssertTrue(written.manifest.requiredFeatures.contains("animals.v1"))
        let read = try PackageReader().read(at: file).snapshot
        XCTAssertEqual(read.skeletons.values.first?.animal, AnimalRecord(body, paces: [.walk: 1.1]))
        XCTAssertEqual(read.semanticHash(), doc.semanticHash())
    }
}
