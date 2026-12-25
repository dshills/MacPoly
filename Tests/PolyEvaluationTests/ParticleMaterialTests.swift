import Foundation
@testable import PolyCore
@testable import PolyEvaluation
import XCTest
import simd

/// Fading particles are drawn with a copy of their material that only the packet has. Masks still ask for the one in the project.
final class ParticleMaterialTests: XCTestCase {
    func testAMaterialCoversItsParticlesInEveryColor() throws {
        var scene = ParticleScene()
        let red = MaterialResource(name: "Red", baseColorFactor: [0.8, 0.05, 0.05, 1]), blue = MaterialResource(name: "Blue", baseColorFactor: [0.05, 0.1, 0.8, 1])
        for material in [red, blue] { try scene.run(.createMaterial(material: material)) }
        // Solid at first, then see-through. New ones are born all the time, so both are there at once.
        let colors: [ParticleEmitter.ColorStop] = [.init(position: 0, color: .one), .init(position: 0.5, color: [1, 0.5, 0.2, 1]), .init(position: 1, color: [0.2, 0.2, 1, 0])]
        let shape = try scene.add("Pebble", at: [0, 50, 0])
        func emitter(_ look: ParticleEmitter.Look) -> ParticleEmitter {
            ParticleEmitter(look: look, rate: 240, speed: .init(1), life: .init(1), size: .init(0.05), gravity: 0, drag: 0, colorOverLife: colors, hit: .ignore)
        }
        let balls = try scene.add("Balls", particles: emitter(.ball)), pebbles = try scene.add("Pebbles", at: [5, 0, 0], particles: emitter(.objects([shape])))
        try scene.run(.assignMaterial(objectID: balls, slotIndex: 0, materialID: red.id))
        try scene.run(.assignMaterial(objectID: shape, slotIndex: 0, materialID: blue.id))
        let packet = SceneEvaluator().evaluate(snapshot: scene.doc, frame: 24, quality: .full)
        XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics)")
        for (id, own, other) in [(balls, red.id, blue.id), (pebbles, blue.id, red.id)] {
            let batches = packet.instanceBatches.filter { $0.isParticles && $0.prototype.objectID == id }
            XCTAssertEqual(batches.count, 2, "Solid ones and fading ones")
            XCTAssertTrue(batches.contains { $0.prototype.materialSlots.first != own }, "The fading ones have a copy.")
            for batch in batches {
                let slot = try XCTUnwrap(batch.prototype.materialSlots.first ?? nil)
                XCTAssertTrue(packet.materials(showing: [own]).contains(slot), "A mask of the material covers all its particles.")
                XCTAssertFalse(packet.materials(showing: [other]).contains(slot), "Another material does not.")
            }
        }
        XCTAssertEqual(packet.materials(showing: []), [])
    }
}
