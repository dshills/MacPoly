import PolyCore
import XCTest
@testable import PolyExchange

final class HairExportTests: XCTestCase {
    /// Hair is a second skinned mesh on the same bones in the same file.
    func testHairGoesOutWithTheCharacter() throws {
        func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID()
        let plain = try run(empty.characterCommand(CharacterBody(.hero), name: "Hero", objectID: hero, moves: .init(moves: [.walk])).command, empty)
        for finish in [HairStyle.Finish.locks, .cards] {
            let scene = try run(plain.hairCommand(HairStyle(.ponytail, finish: finish), on: hero).command, plain)
            // Losses that the character has without hair, such as its other moves and the light, are not about hair.
            let options = GLBExportOptions(approvedLosses: [.animation, .lighting])
            let (data, report) = try GLBExporter.exportGLB(snapshot: scene, options: options)
            XCTAssertEqual(Set(report.losses.map(\.code)), Set(try GLBExporter.exportGLB(snapshot: plain, options: options).1.losses.map(\.code)), "hair loses nothing more")
            let length = data.subdata(in: 12..<16).withUnsafeBytes { Int($0.loadUnaligned(as: UInt32.self)) }
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data.subdata(in: 20..<(20 + length))) as? [String: Any])
            let nodes = try XCTUnwrap(json["nodes"] as? [[String: Any]]), skins = try XCTUnwrap(json["skins"] as? [[String: Any]])
            let body = try XCTUnwrap(nodes.first { $0["name"] as? String == "Hero" }), hair = try XCTUnwrap(nodes.first { $0["name"] as? String == "Hero Hair" })
            let a = try XCTUnwrap(body["skin"] as? Int), b = try XCTUnwrap(hair["skin"] as? Int)
            XCTAssertEqual(skins[a]["joints"] as? [Int], skins[b]["joints"] as? [Int], "both follow the same bones")
            let materials = try XCTUnwrap(json["materials"] as? [[String: Any]])
            XCTAssertEqual(materials.contains { $0["alphaMode"] as? String == "MASK" && $0["doubleSided"] as? Bool == true }, finish == .cards)
        }
    }
}
