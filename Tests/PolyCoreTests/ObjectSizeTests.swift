import PolyCore
import XCTest

/// Debug builds keep every copy that a function makes on its stack, and background threads have only 544 KB.
/// Building the windmill once needed 515 KB. With these sizes it needs about 270 KB.
/// Put larger settings behind a reference, as `surfaceWear`, `physics` and `volume` are, instead of raising a limit.
final class ObjectSizeTests: XCTestCase {
    func testValuesThatEditsCopyStaySmall() {
        XCTAssertLessThanOrEqual(MemoryLayout<ObjectKind>.size, max(MemoryLayout<MeshObjectData>.size, MemoryLayout<LightData>.size) + 1)
        XCTAssertLessThanOrEqual(MemoryLayout<SceneObject>.stride, 512)
        XCTAssertLessThanOrEqual(MemoryLayout<DocumentCommand>.stride, 16)
        XCTAssertLessThanOrEqual(MemoryLayout<TransactionOutcome>.stride, 640)
    }

    func testWearAndPhysicsAreWrittenOnlyWhenPresent() throws {
        var object = SceneObject(name: "Crate", collectionID: CollectionID(), kind: .empty)
        var keys = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(object)) as? [String: Any]).keys
        XCTAssertFalse(keys.contains("physics") || keys.contains("surfaceWear") || keys.contains("volume") || keys.contains("particles") || keys.contains("forceField") || keys.contains("hair") || keys.contains("garment") || keys.contains("parentID"))
        object.parentID = ObjectID()
        object.gameAsset = GameAssetSpec()
        object.physics = ObjectPhysics()
        object.surfaceWear = SurfaceWear(recipe: .init(), slots: [], slotCount: 0, uvLayerID: 0, source: "")
        object.volume = SceneVolume(kind: .smoke)
        object.particles = ParticleEmitter()
        object.forceField = ForceField()
        object.hair = HairStyle(.short)
        object.garment = Garment(.shirt)
        object.strap = Strap(route: .init(around: .waist))
        object.figure = FigureShape(CharacterBody())
        object.ruffle = Ruffle(.waist)
        let data = try JSONEncoder().encode(object)
        keys = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys
        // A new property of SceneObject needs a line in its `encode(to:)`.
        XCTAssertEqual(keys.count, Mirror(reflecting: object).children.count)
        XCTAssertEqual(try JSONDecoder().decode(SceneObject.self, from: data), object)
    }
}
