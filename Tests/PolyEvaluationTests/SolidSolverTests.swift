import Foundation
import simd
import XCTest
import PolyCore
@testable import PolyEvaluation

final class SolidSolverTests: XCTestCase {
    private func scene(_ mesh: MeshHandle, _ transforms: [Transform]) -> DocumentSnapshot {
        var snapshot = DocumentSnapshot.makeEmpty()
        snapshot.meshes[mesh.meshID] = mesh
        for t in transforms {
            let item = SceneObject(name: "Body", collectionID: snapshot.rootCollectionID,
                                   transform: t, kind: .mesh(.init(meshID: mesh.meshID)))
            snapshot.objectOrder.append(item.id)
            snapshot.objects[item.id] = item
        }
        return snapshot
    }

    private func advance(_ solver: SolidSolver, frames: Int, steps: Int = 4) throws -> SolidState {
        var state = solver.initialState()
        for frame in 1...frames {
            try solver.step(&state, clock: .init(frame: frame, fps: 24, substeps: steps))
        }
        return state
    }

    func testFreeFallGroundAndJointPendulum() throws {
        let scene = scene(.cube(size: [1,1,1]), [.init(translation: [1,10,0])])
        let settings = SolidSettings(groundY: 0, damping: 0)
        let solver = try SolidSolver(snapshot: scene, objectIDs: scene.objectOrder, mode: .rigid, settings: settings)
        let oneSecond = try advance(solver, frames: 24, steps: 1)
        XCTAssertEqual(oneSecond.positions[0].y, 10 - 9.81/2, accuracy: 0.00001)
        let settled = try advance(solver, frames: 120)
        XCTAssertEqual(settled.positions[0].y, 0.5, accuracy: 0.01)
        XCTAssertGreaterThan(settled.contacts, 0)
        var swing = settings
        let anchor = SIMD3<Double>(0,10,0)
        swing.joints = [.init(first: scene.objectOrder[0], anchor: anchor, distance: 1)]
        let pendulum = try SolidSolver(snapshot: scene, objectIDs: scene.objectOrder, mode: .rigid, settings: swing)
        let swung = try advance(pendulum, frames: 12)
        XCTAssertLessThan(swung.positions[0].y, 9.5)
        XCTAssertEqual(simd_distance(swung.positions[0], anchor), 1, accuracy: 1e-6)
    }

    func testOrientedBoxesSphereAndCollisionGroups() throws {
        let angle = Quatd(axis: [0,0,1], angleRadians: .pi/4)
        let beams = scene(.cube(size: [4,0.2,0.2]), [.init(rotation: angle),
            .init(translation: [-0.3,0.3,0], rotation: angle)])
        let noGravity = SolidSettings(gravity: .zero, groundY: nil)
        let boxes = try SolidSolver(snapshot: beams, objectIDs: beams.objectOrder, mode: .rigid, settings: noGravity)
        let separated = try advance(boxes, frames: 1)
        XCTAssertGreaterThan(separated.broadPhasePairs, 0)
        XCTAssertEqual(separated.contacts, 0)
        let floor = scene(.cube(size: [1,1,1]), [.init(translation: [0,2,0]),
            .init(translation: [0,0,0], scale: [5,1,5])])
        var body = RigidBodyConfig(objectID: floor.objectOrder[0], restitution: 0)
        body.shape = .sphere
        body.collisionGroup = 1
        var slab = RigidBodyConfig(objectID: floor.objectOrder[1], isStatic: true)
        slab.collisionGroup = 1
        func run() throws -> SolidState {
            let test = try SolidSolver(snapshot: floor, objectIDs: floor.objectOrder, mode: .rigid,
                settings: .init(groundY: nil), bodies: [body,slab])
            return try advance(test, frames: 36)
        }
        XCTAssertEqual(try run().positions[0].y, 1, accuracy: 0.01)
        slab.collisionGroup = 2
        XCTAssertLessThan(try run().positions[0].y, 0)
    }

    func testClothPinsSelfContactAndSoftBodyVolume() throws {
        let vertical = Transform(translation: [0,2.5,0], rotation: Quatd(axis: [1,0,0], angleRadians: .pi/2))
        let sheet = MeshHandle.plane(width: 2, depth: 2, segX: 8, segZ: 8)
        let fabric = scene(sheet, [vertical])
        let cloth = try SolidSolver(snapshot: fabric, objectIDs: fabric.objectOrder, mode: .cloth,
            settings: .init(wind: [0,0,3.5], iterations: 6))
        var state = cloth.initialState()
        let start = state.positions
        state.positions[38] = state.positions[42]
        try cloth.step(&state, clock: .init(frame: 1))
        XCTAssertGreaterThan(state.broadPhasePairs, 0)
        XCTAssertGreaterThan(simd_distance(state.positions[38], state.positions[42]), 0.019)
        let end = try advance(cloth, frames: 24, steps: 2)
        XCTAssertEqual(end.maxPinDrift, 0, accuracy: 0.0001)
        XCTAssertTrue(zip(start,end.positions).contains { simd_distance($0,$1) > 0.05 })
        XCTAssertEqual(try cloth.commands(for: end).count, 1)
        let closed = scene(.cube(size: [1,1,1]), [.init(translation: [0,1.5,0])])
        let soft = try SolidSolver(snapshot: closed, objectIDs: closed.objectOrder, mode: .soft,
            settings: .init(iterations: 10, pinTopFraction: 0))
        let squashed = try advance(soft, frames: 40)
        XCTAssertGreaterThan(squashed.contacts, 0)
        XCTAssertEqual(abs(squashed.volume), 1, accuracy: 0.01)
        XCTAssertThrowsError(try SolidSolver(snapshot: fabric, objectIDs: fabric.objectOrder, mode: .soft))
    }

    func testGroomWindAndInteractingSeededParticles() throws {
        let plane = MeshHandle.plane(width: 1, depth: 1, segX: 2, segZ: 2)
        var doc = scene(plane, [.identity])
        let groom = try GroomResource.bind(to: plane, count: 4, length: 0.5, radius: 0.001)
        doc.grooms[doc.objectOrder[0]] = groom
        let wind = SolidSettings(gravity: .zero, wind: [2,0,0], groundY: nil)
        let solver = try SolidSolver(snapshot: doc, objectIDs: doc.objectOrder, mode: .groom, settings: wind)
        let end = try advance(solver, frames: 16)
        XCTAssertEqual(end.maxPinDrift, 0)
        guard case .setGroom(_, let updated) = try solver.commands(for: end).first, let updated else {
            return XCTFail("Missing solved groom")
        }
        XCTAssertNotEqual(updated.contentHash, groom.contentHash)
        XCTAssertEqual(updated.guides.map(\.root), groom.guides.map(\.root))
        var spray = wind
        spray.thickness = 0.26
        spray.seed = 34
        spray.vortexForce = 1
        let particles = try SolidSolver(snapshot: doc, objectIDs: doc.objectOrder, mode: .particles, settings: spray)
        let output = try advance(particles, frames: 2)
        XCTAssertGreaterThan(output.contacts, 0)
        XCTAssertEqual(output, try advance(particles, frames: 2))
        XCTAssertEqual(try particles.commands(for: output).count, 1)
        spray.seed += 1
        let other = try SolidSolver(snapshot: doc, objectIDs: doc.objectOrder, mode: .particles, settings: spray)
        XCTAssertNotEqual(other.initialState().velocities, particles.initialState().velocities)
    }

    func testTurn240CacheAndMidShotColliderEdit() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let doc = scene(.cube(size: [1,1,1]), [.init(translation: [0,1,0]), .init(translation: [0,0,0])])
        let platform = RigidBodyConfig(objectID: doc.objectOrder[1], isStatic: true)
        func make(_ keys: [ColliderKey] = []) throws -> SolidSolver {
            try .init(snapshot: doc, objectIDs: doc.objectOrder, mode: .rigid, settings: .init(groundY: nil),
                      bodies: [platform], colliderKeys: keys)
        }
        let cache = try SimulationCache(directory: directory)
        let solver = try make()
        let options = SimulationBakeOptions(substeps: 4, checkpointInterval: 10)
        let start = try cache.bake(solver, through: 240, options: options)
        XCTAssertEqual(start.state, try advance(solver, frames: 240))
        let updated = try make([.init(platform.objectID, frame: 120, translation: [2,0,0])])
        XCTAssertEqual(try cache.read(updated, frame: 77, options: options), try advance(solver, frames: 77))
        XCTAssertThrowsError(try cache.read(updated, frame: 120, options: options))
        let repaired = try cache.bake(updated, through: 240, options: options)
        XCTAssertEqual(repaired.statistics.invalidatedFrom, 120)
        XCTAssertEqual(repaired.state, try advance(updated, frames: 240))
        XCTAssertNotEqual(start.state, repaired.state)
        let reopened = try SimulationCache(directory: directory)
        XCTAssertEqual(repaired.state, try reopened.read(updated, frame: 240, options: options))
        print("W08 solids 240 frames · initial \(start.statistics) · revised \(repaired.statistics)")
    }

    func testContactGeneratesSpinAndRejectsInconsistentCheckpoints() throws {
        let doc = scene(.cube(size: [1,1,1]), [.init(translation: [0,0.51,0])])
        var rolling = RigidBodyConfig(objectID: doc.objectOrder[0], initialVelocity: [2,-1,0])
        rolling.shape = .sphere
        let solver = try SolidSolver(snapshot: doc, objectIDs: doc.objectOrder, mode: .rigid, bodies: [rolling])
        var state = try advance(solver, frames: 1)
        XCTAssertLessThan(state.angularVelocities[0].z, -0.001)
        XCTAssertLessThan(state.velocities[0].x, 2)
        XCTAssertGreaterThan(state.kineticEnergy, 0)
        XCTAssertEqual(state, try solver.restore(solver.checkpoint(state)))
        XCTAssertThrowsError(try solver.step(&state, clock: .init(frame: 3)))
        state.contacts = Int.max
        XCTAssertThrowsError(try solver.restore(solver.checkpoint(state)))
        state.positions.removeAll()
        XCTAssertThrowsError(try solver.commands(for: state))
    }
}
