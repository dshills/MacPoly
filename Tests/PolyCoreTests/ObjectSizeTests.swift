@testable import PolyCore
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
        XCTAssertFalse(keys.contains("gameSet"))
        XCTAssertFalse(keys.contains("physics") || keys.contains("figure") || keys.contains("surfaceWear") || keys.contains("volume") || keys.contains("particles") || keys.contains("forceField") || keys.contains("hair") || keys.contains("garment") || keys.contains("parentID"))
        object.parentID = ObjectID()
        object.gameAsset = GameAssetSpec()
        let style = GameSetStyle(.storybook, in: .farm)
        object.gameSet = GameSetMember(piece: .crate, seed: 17, theme: .farm, look: style.name, shape: style.shape, glow: style.glow)
        object.physics = ObjectPhysics()
        object.surfaceWear = SurfaceWear(recipe: .init(), slots: [], slotCount: 0, uvLayerID: 0, source: "")
        object.volume = SceneVolume(kind: .smoke)
        object.particles = ParticleEmitter()
        object.forceField = ForceField()
        object.hair = HairStyle(.short)
        object.garment = Garment(.shirt)
        object.strap = Strap(route: .init(around: .waist))
        object.importSource = ImportSource(file: "crate.glb", place: "", part: "Crate")
        object.figure = FigureShape(CharacterBody(.hero))
        object.ruffle = Ruffle(.waist)
        let data = try JSONEncoder().encode(object)
        keys = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys
        XCTAssertTrue(keys.contains("gameSet"))
        // A new property of SceneObject needs a line in its `encode(to:)`.
        let children = Mirror(reflecting: object).children
        let group = try XCTUnwrap(children.first { $0.label == "rareApart" }), rare = try XCTUnwrap(Mirror(reflecting: group.value).children.first)
        XCTAssertEqual(keys.count, children.count - 1 + Mirror(reflecting: rare.value).children.count)
        XCTAssertEqual(try JSONDecoder().decode(SceneObject.self, from: data), object)
    }

    /// Force field, hair, clothes and the file of an import share one reference. Nobody may notice.
    func testRarePartsDoNotTouchEachOther() throws {
        let plain = SceneObject(name: "Scarf", collectionID: CollectionID(), kind: .empty)
        let source = ImportSource(file: "crate.glb", place: "", part: "Crate")
        var object = plain
        object.garment = Garment(.shirt)
        let before = object
        object.hair = HairStyle(.short)
        object.forceField = ForceField()
        object.importSource = source
        XCTAssertEqual(object.garment, Garment(.shirt)); XCTAssertEqual(object.hair, HairStyle(.short))
        XCTAssertEqual(object.forceField, ForceField()); XCTAssertEqual(object.importSource, source)
        XCTAssertNil(before.hair, "A copy made earlier must not change.")
        XCTAssertNotEqual(before, object)
        object.hair = nil; object.forceField = nil; object.importSource = nil
        XCTAssertEqual(object, before); XCTAssertEqual(object.hashValue, before.hashValue)
        object.garment = nil
        XCTAssertEqual(object, plain, "Taking the last one away gives a plain object again.")
        XCTAssertEqual(object.hashValue, plain.hashValue)
        var made = SceneObject(id: plain.id, name: "Scarf", collectionID: plain.collectionID, kind: .empty, hair: HairStyle(.short))
        XCTAssertEqual(try JSONDecoder().decode(SceneObject.self, from: JSONEncoder().encode(made)), made)
        made.hair = nil
        XCTAssertEqual(made, plain)
    }
}
