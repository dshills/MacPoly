@testable import PolyCore
@testable import PolyStorage
import XCTest
import simd

/// Objects are written by hand in two places, `SceneObject.encode(to:)` and `PackageSchema`. A setting that one of them
/// forgets would disappear without a word.
final class EffectSavingTests: XCTestCase {
    /// Every setting differs from its usual value.
    private func effects(_ source: ObjectID) -> (ParticleEmitter, ForceField) {
        (ParticleEmitter(isEnabled: false, showsEmitter: false, origin: .volume, look: .objects([source]), startFrame: 3, endFrame: 77, rate: 1000.0 / 7, burst: 12,
                         speed: .init(3.1, variation: 0.31), life: .init(1.7, variation: 0.17), size: .init(0.07, variation: 0.7), turn: .init(0.9, variation: 0.09),
                         spread: 1.0 / 3, inherit: 0.6, gravity: -0.4, drag: 2.0 / 3, bounce: 0.15, friction: 0.85, sizeOverLife: [[0, 0.5], [1, 1.5]],
                         colorOverLife: [.init(position: 0, color: [1, 0.5, 0.25, 1]), .init(position: 1, color: [0, 0.1, 0.2, 0])], hit: .stick, seed: .max, substeps: 5),
         ForceField(kind: .turbulence, strength: 1.0 / 3, radius: 7, falloff: 2.5, scale: 0.3, seed: .max, affects: [.soft, .cloth]))
    }

    private func assertNothingIsUsual<Value>(_ value: Value, _ usual: Value, line: UInt = #line) {
        for (own, other) in zip(Mirror(reflecting: value).children, Mirror(reflecting: usual).children) {
            XCTAssertNotEqual(String(describing: own.value), String(describing: other.value), "Give \(own.label ?? "") another value, so that this test sees it.", line: line)
        }
    }

    func testEveryParticleAndForceSettingSurvives() throws {
        var doc = DocumentSnapshot.makeEmpty(), ids = [ObjectID]()
        for name in ["Fountain", "Drop"] {
            let mesh = MeshHandle.cube(), object = SceneObject(name: name, collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
            doc = try DocumentReducer.apply(command: .addObject(object: object, mesh: mesh), to: doc, selection: SelectionState()).get().snapshot
            ids.append(object.id)
        }
        let (particles, force) = effects(ids[1])
        assertNothingIsUsual(particles, ParticleEmitter())
        assertNothingIsUsual(force, ForceField())
        let fan = SceneObject(name: "Swirl", collectionID: doc.rootCollectionID, kind: .empty, forceField: force)
        doc = try DocumentReducer.apply(command: .batch(commands: [.addObject(object: fan), .setParticles(settings: [ids[0]: particles])], label: "Set Up"),
                                        to: doc, selection: SelectionState()).get().snapshot

        // As a value of its own.
        for id in [ids[0], fan.id] {
            let object = try XCTUnwrap(doc.objects[id])
            XCTAssertEqual(try JSONDecoder().decode(SceneObject.self, from: JSONEncoder().encode(object)), object)
        }
        let plain = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(try XCTUnwrap(doc.objects[ids[1]]))) as? [String: Any])
        XCTAssertNil(plain["particles"])
        XCTAssertNil(plain["forceField"])

        // As a project.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("EffectSaving-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Effects.macpoly")
        _ = try PackageWriter().write(snapshot: doc, to: url)
        let opened = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(opened.objects[ids[0]]?.particles, particles)
        XCTAssertEqual(opened.objects[fan.id]?.forceField, force)
        XCTAssertEqual(opened.semanticHash(), doc.semanticHash())
    }
}
