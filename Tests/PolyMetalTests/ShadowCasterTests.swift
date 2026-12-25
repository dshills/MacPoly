@testable import PolyCore
import PolyEvaluation
@testable import PolyMetal
import simd
import XCTest

/// The live view keeps its shadow pictures through changes that cannot change them, and only through those.
final class ShadowCasterTests: XCTestCase {
    private var doc = DocumentSnapshot.makeEmpty(), ball = ObjectID(), paint = MaterialID(), suns: [ObjectID] = []

    override func setUpWithError() throws {
        doc = .makeEmpty()
        let mesh = try MeshHandle.uvSphere(radius: 0.5, segments: 16, rings: 8), material = MaterialResource(name: "Paint", baseColorFactor: [0.8, 0.2, 0.2, 1])
        doc.meshes[mesh.meshID] = mesh
        doc.materials[material.id] = material
        paint = material.id
        func add(_ name: String, _ place: Transform, _ kind: ObjectKind) -> ObjectID {
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, transform: place, kind: kind)
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
            return object.id
        }
        ball = add("Ball", .identity, .mesh(.init(meshID: mesh.meshID, materialSlots: [paint])))
        suns = [0.9, 0.4].map { add("Sun", Transform(rotation: Quatd(axis: [1, 0, 0], angleRadians: -$0)), .light(LightData(kind: .directional, intensity: 3))) }
    }

    private func signature(_ change: (inout DocumentSnapshot) -> Void = { _ in }) -> UInt64 {
        var changed = doc
        change(&changed)
        return MetalViewportRenderer.shadowCasters(SceneEvaluator().evaluate(snapshot: changed, frame: 0, aspectRatio: 1), forRender: false)
    }

    private func set(_ doc: inout DocumentSnapshot, sun: Int, power: Double) {
        guard case .light(var light) = doc.objects[suns[sun]]!.kind else { return XCTFail("No light") }
        light.intensity = power
        doc.objects[suns[sun]]!.kind = .light(light)
    }

    func testANewColorOrABrighterSunKeepsTheShadows() {
        let before = signature()
        XCTAssertEqual(before, signature(), "Nothing changed")
        XCTAssertEqual(before, signature { $0.materials[self.paint]!.baseColorFactor = [0, 1, 0, 1] })
        XCTAssertEqual(before, signature { $0.materials[self.paint]!.roughnessFactor = 0.1 })
        XCTAssertEqual(before, signature { self.set(&$0, sun: 0, power: 9) })
    }

    func testWhatMovesOrShapesAShadowDrawsItAgain() {
        let before = signature()
        XCTAssertNotEqual(before, signature { $0.objects[self.ball]!.transform = Transform(translation: [0, 1, 0]) }, "Moved")
        XCTAssertNotEqual(before, signature { $0.objects[self.ball]!.viewportVisible = false }, "Hidden")
        XCTAssertNotEqual(before, signature { $0.objects[self.suns[0]]!.transform = Transform(rotation: Quatd(axis: [1, 0, 0], angleRadians: -1.2)) }, "Sun turned")
        XCTAssertNotEqual(before, signature { self.set(&$0, sun: 0, power: 0) }, "The first sun goes out, so the second one throws the shadow")
        XCTAssertNotEqual(before, signature { $0.materials[self.paint]!.doubleSided.toggle() }, "Double sided")
    }

    func testGlassAndSeeThroughSurfacesDrawAgainAfterEveryChange() {
        for transmission in [0.02, 1.0] {
            let glass = signature { $0.materials[self.paint]!.transmissionFactor = transmission }
            XCTAssertNotEqual(glass, signature { $0.materials[self.paint]!.transmissionFactor = transmission; $0.materials[self.paint]!.baseColorFactor = [0, 1, 0, 1] }, "Color of glass")
            XCTAssertNotEqual(glass, signature { $0.materials[self.paint]!.transmissionFactor = transmission; $0.materials[self.paint]!.metallicFactor = 1 }, "Metal in glass")
        }
        let veil = signature { $0.materials[self.paint]!.alphaMode = .blend }
        XCTAssertNotEqual(veil, signature { $0.materials[self.paint]!.alphaMode = .blend; $0.materials[self.paint]!.baseColorFactor.w = 0.3 }, "See-through")
    }
}
