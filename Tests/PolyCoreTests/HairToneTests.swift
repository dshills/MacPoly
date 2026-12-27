@testable import PolyCore
import PolyAutomation
import PolyGeometry
import simd
import XCTest

/// Dark gaps between locks, the color of the hair and a band of light.
final class HairToneTests: XCTestCase {
    private func hero() throws -> (DocumentSnapshot, ObjectID) {
        let id = ObjectID(), start = DocumentSnapshot.makeEmpty()
        return (try run(start.characterCommand(CharacterBody(.realistic), name: "Hero", objectID: id).command, start), id)
    }

    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    private func faces(_ mesh: HairLayerMesh, _ slot: UInt32) -> [[Int]] { zip(mesh.faces, mesh.slots).filter { $0.1 == slot }.map(\.0) }

    func testGapsBeginWideAtTheRootAndRunOut() throws {
        let (start, id) = try hero(), head = try start.hairHead(of: id)
        var layer = try XCTUnwrap(LayeredCut.flowing.layers(on: head).first { $0.kind == .locks })
        (layer.gaps, layer.depth) = (0, 0)
        func grown(_ gaps: Double) -> HairLayerMesh { layer.gaps = gaps; var growth = HairLayerGrowth(head); growth.grow(layer); return growth.mesh }
        /// The dark area on the outside of the locks, near their roots and near their tips.
        func dark(_ mesh: HairLayerMesh) -> (root: Double, tip: Double) {
            faces(mesh, HairLayerMesh.shade).reduce(into: (0, 0)) { sum, face in
                let p = face.map { mesh.points[$0] }, middle = p.reduce(.zero, +) / Double(p.count), share = face.map { mesh.places[$0].share }.reduce(0, +) / Double(face.count)
                let whole = (1..<(p.count - 1)).reduce(SIMD3<Double>.zero) { $0 + simd_cross(p[$1] - p[0], p[$1 + 1] - p[0]) / 2 }
                guard simd_dot(whole, HairLayerMesh.round(middle)) > 0 else { return }
                if share < 0.45 { sum.root += simd_length(whole) } else if share > 0.7 { sum.tip += simd_length(whole) }
            }
        }
        let none = dark(grown(0)), some = dark(grown(0.4)), most = dark(grown(1))
        XCTAssertLessThan(none.root, some.root)
        XCTAssertLessThan(some.root, most.root)
        XCTAssertGreaterThan(most.root, most.tip * 2)
        // Hair of an earlier version has no gaps, and nothing about them is stored.
        layer.gaps = 0
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(layer), as: UTF8.self).contains("gap"))
    }

    func testTheBandMovesUpAndDownAndAllHairStaysSound() throws {
        let (start, id) = try hero(), head = try start.hairHead(of: id)
        for cut in LayeredCut.allCases {
            var style = try start.drawnStyle(cut, on: id), heights: [Double] = []
            for i in style.layers!.indices where style.layers![i].kind == .locks { (style.layers![i].gaps, style.layers![i].shine) = (1, 0.8) }
            for high in [0.2, 0.8] {
                style.tones.shineHeight = high
                let made = try style.make(on: head)
                XCTAssertTrue(made.mesh.validate().isValid, "\(cut) \(high)")
                XCTAssertTrue(made.hasShine, "\(cut) \(high)")
                var growth = HairLayerGrowth(head)
                growth.ring = style.tones.ring
                for layer in style.layers! where layer.kind == .locks { growth.grow(layer) }
                let lit = faces(growth.mesh, HairLayerMesh.shine).flatMap { $0 }.map { simd_normalize(growth.mesh.points[$0]).y }
                heights.append(lit.reduce(0, +) / Double(max(1, lit.count)))
            }
            XCTAssertGreaterThan(heights[1], heights[0] + 0.1, "\(cut)")
        }
    }

    func testStrengthChangesOnlyTheTwoTones() throws {
        let (start, id) = try hero(), added = try start.drawnHairCommand(.layered, on: id), before = try run(added.command, start), hair = added.objectID
        var style = try XCTUnwrap(before.objects[hair]?.hair)
        XCTAssertEqual(style.tones, HairStyle.usualTones)
        style = try style.toned(shineHeight: nil, shineStrength: 0.9, darkness: 0.7)
        let after = try run(before.hairCommand(style, on: id, replacing: hair).command, before)
        func color(_ scene: DocumentSnapshot, _ slot: Int) throws -> SIMD4<Double> {
            try XCTUnwrap(scene.objects[hair]?.kind.meshData?.materialSlots[slot].flatMap { scene.materials[$0] }).baseColorFactor
        }
        XCTAssertEqual(try color(before, 0), try color(after, 0))
        XCTAssertGreaterThan(try color(after, 3).x, try color(before, 3).x)
        XCTAssertLessThan(try color(after, 4).x, try color(before, 4).x)
        // Both keep following the color of the hair.
        style.color = [0.1, 0.2, 0.6]
        let blue = try run(after.hairCommand(style, on: id, replacing: hair).command, after)
        XCTAssertEqual(try color(blue, 4).z, 0.6 * 0.3, accuracy: 1e-9)
        XCTAssertEqual(try JSONDecoder().decode(HairStyle.self, from: JSONEncoder().encode(style)).tones, style.tones)
        XCTAssertThrowsError(try style.toned(shineHeight: 1.4, shineStrength: nil, darkness: nil))
        XCTAssertThrowsError(try HairStyle(.bob).toned(shineHeight: 0.4, shineStrength: nil, darkness: nil))
    }
}
