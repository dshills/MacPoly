@testable import PolyCore
import PolyAutomation
import simd
import XCTest

final class ParticleStarterTests: XCTestCase {
    private func scene(_ mesh: MeshHandle = .cube(), scale: SIMD3<Double> = .one) throws -> (DocumentSnapshot, ObjectID) {
        let empty = DocumentSnapshot.makeEmpty()
        let box = SceneObject(name: "Box", collectionID: empty.rootCollectionID, transform: Transform(translation: [3, 1, 0], scale: scale), kind: .mesh(.init(meshID: mesh.meshID)))
        return (try DocumentReducer.apply(command: .addObject(object: box, mesh: mesh), to: empty, selection: SelectionState()).get().snapshot, box.id)
    }

    func testEveryStarterFitsTheDocumentAtAnySize() throws {
        for starter in ParticleStarter.allCases {
            for size in [0.0001, 0.05, 1, 40, 5000, .nan, .infinity] {
                let (doc, id) = try scene(), settings = starter.settings(scale: size, frames: 10...130, fps: 24)
                XCTAssertNoThrow(try DocumentReducer.apply(command: .setParticles(settings: [id: settings]), to: doc, selection: SelectionState()).get(), "\(starter) \(size)")
                XCTAssertLessThan(settings.expectedAlive(fps: 24), 2_000, "a first click must not be slow")
                XCTAssertGreaterThan(settings.expectedAlive(fps: 24), 50, "nor too thin to see")
            }
        }
    }

    func testWhatFlowsIsInTheAirInTheFirstFrameAndABurstStartsThere() {
        for starter in ParticleStarter.allCases {
            let settings = starter.settings(scale: 1, frames: 10...130, fps: 24)
            XCTAssertEqual(settings.endFrame, 130)
            if starter.flows {
                XCTAssertGreaterThanOrEqual(Double(10 - settings.startFrame) / 24, settings.life.value * (1 + settings.life.variation), "\(starter)")
            } else { XCTAssertEqual(settings.startFrame, 10) }
        }
        XCTAssertLessThan(ParticleStarter.snow.settings(scale: 1, frames: 0...500_000, fps: 24).endFrame, ParticleEmitter.maximumFrames)
    }

    func testAStarterKeepsWhatBelongsToTheEmitter() {
        let other = ObjectID()
        let old = ParticleEmitter(isEnabled: false, showsEmitter: false, origin: .volume, look: .objects([other]), seed: 77, substeps: 5)
        let next = ParticleStarter.snow.settings(scale: 1, frames: 0...10, fps: 24, keeping: old)
        XCTAssertEqual(next.look, .objects([other]))
        XCTAssertEqual(next.origin, .volume)
        XCTAssertEqual(next.seed, 77)
        XCTAssertEqual(next.substeps, 5)
        XCTAssertFalse(next.isEnabled || next.showsEmitter)
    }

    func testAStarterIsRecognizedAtAnySizeUntilSomethingChanges() {
        for starter in ParticleStarter.allCases {
            for size in [0.02, 1, 7.3] {
                var settings = starter.settings(scale: size, frames: 0...100, fps: 30)
                XCTAssertEqual(ParticleStarter.matching(settings), starter, "\(starter) \(size)")
                settings.seed = 9
                settings.look = .objects([ObjectID()])
                XCTAssertEqual(ParticleStarter.matching(settings), starter)
                settings.gravity += 0.01
                XCTAssertNil(ParticleStarter.matching(settings))
                settings.gravity -= 0.01
                settings = starter.settings(scale: size, frames: 0...100, fps: 30)
                settings.speed.value *= 1.5
                XCTAssertNil(ParticleStarter.matching(settings))
            }
        }
        XCTAssertNil(ParticleStarter.matching(ParticleEmitter()))
    }

    func testSizesFollowTheObjectInTheWorld() throws {
        let (doc, id) = try scene(.cube(size: [2, 1, 1]), scale: [3, 1, 1])
        XCTAssertEqual(doc.emitterScale(of: id), 3, accuracy: 1e-9)
        XCTAssertEqual(doc.authoredBounds(of: id)?.center.x ?? 0, 3, accuracy: 1e-9)
        XCTAssertEqual(doc.emitterScale(of: ObjectID()), 1)
        let small = ParticleStarter.sparks.settings(scale: 0.25, frames: 0...10, fps: 24), large = ParticleStarter.sparks.settings(scale: 1, frames: 0...10, fps: 24)
        XCTAssertEqual(small.size.value * 4, large.size.value, accuracy: 0.05 * large.size.value)
        XCTAssertEqual(small.speed.value * 2, large.speed.value, accuracy: 0.05 * large.speed.value)
        XCTAssertEqual(ParticleStarter.sparks.settings(scale: 0.9, frames: 0...10, fps: 24).speed.value, 3.2, "a plain number")
    }

    func testForcesStartUsefulAndKeepWhatStillFits() throws {
        var doc = DocumentSnapshot.makeEmpty()
        for kind in ForceField.Kind.allCases {
            let place = SceneObject(name: "Force", collectionID: doc.rootCollectionID, kind: .empty)
            doc = try DocumentReducer.apply(command: .addObject(object: place), to: doc, selection: SelectionState()).get().snapshot
            let field = ForceField.starting(as: kind)
            doc = try DocumentReducer.apply(command: .setForceField(settings: [place.id: field]), to: doc, selection: SelectionState()).get().snapshot
            XCTAssertEqual(doc.objects[place.id]?.forceField?.kind, kind)
            XCTAssertNotEqual(field.strength, 0)
            XCTAssertEqual(field.changing(to: kind), field)
        }
        let old = ForceField(kind: .wind, strength: 22, radius: 7, falloff: 2, affects: [.cloth])
        let next = old.changing(to: .attraction)
        XCTAssertEqual([next.strength, next.radius ?? 0, next.falloff], [12, 7, 2], "a pull is not measured like wind")
        XCTAssertEqual(next.affects, [.cloth])
    }

    func testThePaletteOffersEffects() {
        let registry = CommandRegistry.makeStandard(), ids = Set(registry.allCommands.map(\.id))
        for starter in ParticleStarter.allCases { XCTAssertTrue(ids.contains("effects.emit.\(starter.rawValue)")) }
        for kind in ForceField.Kind.allCases { XCTAssertTrue(ids.contains("effects.force.\(kind.rawValue)")) }
        XCTAssertTrue(ids.isSuperset(of: ["effects.shatter", "effects.removeParticles"]))
    }
}
