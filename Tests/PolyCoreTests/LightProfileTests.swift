@testable import PolyCore
import XCTest

final class LightProfileTests: XCTestCase {
    private func file(_ body: String) -> Data { Data("IESNA:LM-63-2002\r\n[TEST] 1\r\nTILT=NONE\r\n\(body)".utf8) }

    func testReadsAnglesAndMirrorsMeasuredSides() throws {
        let round = try LightProfile(ies: file("1 1000 1 3 1 1 2 0 0 0\r\n1 1 50\r\n0 45, 90\r\n0\r\n200 100 0"), name: "Round")
        XCTAssertEqual(round.columns, 1)
        XCTAssertEqual(round.strength(ahead: 0, around: 0), 1, accuracy: 1e-4)
        XCTAssertEqual(round.strength(ahead: 67.5, around: 123), 0.25, accuracy: 1e-3)
        XCTAssertEqual(round.strength(ahead: 120, around: 0), 0)

        // Strength at the horizon grows with the angle, so each mirrored side is easy to check.
        func side(_ angles: [Int]) throws -> LightProfile {
            let rows = angles.map { "0 \($0 + 10)" }.joined(separator: "\n")
            return try LightProfile(ies: file("1 -1 1 2 \(angles.count) 1 2 0 0 0\n1 1 50\n0 90\n\(angles.map(String.init).joined(separator: " "))\n\(rows)"), name: "Side")
        }
        let quarter = try side([0, 45, 90]), half = try side([0, 90, 180]), turned = try side([90, 180, 270]), full = try side([0, 90, 180, 270])
        let cases: [(LightProfile, Double, Double)] = [
            (quarter, 150, 0.4), (quarter, 300, 0.7), (half, 270, 0.5263), (turned, 0, 0.6786), (turned, 300, 0.8929), (full, 270, 1), (full, 310, 0.5714)
        ]
        for (profile, around, wanted) in cases {
            XCTAssertEqual(profile.strength(ahead: 90, around: around), wanted, accuracy: 0.01, "\(around)")
        }
    }

    func testTiltTableIsSkipped() throws {
        let data = Data("TILT=INCLUDE\n1\n2\n0 90\n1 0.8\n1 1000 1 2 1 1 2 0 0 0\n1 1 50\n0 180\n0\n1 1".utf8)
        XCTAssertEqual(try LightProfile(ies: data, name: "").name, "Light Profile")
    }

    func testDamagedFilesAreRefused() {
        for body in ["", "1 1000 1 3 1 1 2 0 0 0 1 1 50 0 45", "1 1000 1 2 1 2 2 0 0 0 1 1 50 0 90 0 1 1", "1 1000 1 2 1 1 2 0 0 0 1 1 50 90 0 0 1 1",
                     "1 1000 1 1e9 1e9 1 2 0 0 0 1 1 50", "1 1000 1 2 1 1 2 0 0 0 1 1 50 0 90 0 0 0", "1 1000 1 2 1 1 2 0 0 0 1 1 50 0 90 0 x 1"] {
            XCTAssertThrowsError(try LightProfile(ies: file(body), name: "Bad"), body)
        }
        XCTAssertThrowsError(try LightProfile(ies: Data("hello".utf8), name: "Bad"))
        XCTAssertThrowsError(try LightProfile(name: "Bad", columns: 1, packed: Data([1, 2, 3])))
    }

    func testBuiltInProfilesPackAndUnpack() throws {
        XCTAssertEqual(Set(LightProfile.builtIn.map(\.name)).count, LightProfile.builtIn.count)
        for profile in LightProfile.builtIn {
            XCTAssertEqual(profile.levels.max(), 65535)
            XCTAssertEqual(try LightProfile(name: profile.name, columns: profile.columns, packed: profile.packed), profile)
        }
    }

    func testPicturesInUseAreKept() throws {
        func run(_ doc: DocumentSnapshot, _ command: DocumentCommand) throws -> DocumentSnapshot {
            try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
        }
        let bytes = Data([1, 2, 3]), image = ImageResource(name: "Leaves", format: .png, width: 1, height: 1, encodedBytes: bytes, isMissingOrCorrupt: false)
        var doc = DocumentSnapshot.makeEmpty()
        let lamp = SceneObject(name: "Lamp", collectionID: doc.rootCollectionID, kind: .light(LightData(kind: .area(width: 1, height: 1))))
        doc = try run(doc, .addObject(object: lamp))
        var light = try XCTUnwrap(lamp.kind.lightData)
        light.shaping.pattern = .picture(image.id)
        XCTAssertThrowsError(try run(doc, .updateLight(objectID: lamp.id, light: light)))
        doc = try run(try run(doc, .addImage(image: image)), .updateLight(objectID: lamp.id, light: light))
        XCTAssertNotNil(try run(doc, .removeUnusedResources).images[image.id])
        light.shaping.pattern = nil
        XCTAssertNil(try run(try run(doc, .updateLight(objectID: lamp.id, light: light)), .removeUnusedResources).images[image.id])
    }
}
