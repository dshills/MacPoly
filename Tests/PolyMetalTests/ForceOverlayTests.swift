import PolyCore
import PolyEvaluation
@testable import PolyMetal
import simd
import XCTest

/// Forces on the canvas, without a graphics device.
@MainActor
final class ForceOverlayTests: XCTestCase {
    private var doc = DocumentSnapshot.makeEmpty()

    @discardableResult
    private func add(_ kind: ObjectKind, at place: SIMD3<Double>, turn: Quatd = .identity, scale: SIMD3<Double> = .one, _ change: (inout SceneObject) -> Void) -> ObjectID {
        var object = SceneObject(name: "Object", collectionID: doc.rootCollectionID, transform: Transform(translation: place, rotation: turn, scale: scale), kind: kind)
        change(&object)
        doc.objects[object.id] = object
        doc.objectOrder.append(object.id)
        doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        return object.id
    }

    private func shot(eye: SIMD3<Double> = [0, 0, 10]) throws -> (RenderPacket, PhysicsView) {
        let packet = SceneEvaluator(particles: .hidden).evaluate(snapshot: doc, frame: 0, cameraOverride: CameraOverride(
            position: eye, viewMatrix: CameraMath.lookAt(eye: eye, target: .zero, up: [0, 1, 0]), projection: .perspective(focalLengthMM: 50), aspectRatio: 1))
        return (packet, PhysicsView(camera: packet.activeCamera, size: [800, 800]))
    }

    private func selecting(_ ids: [ObjectID], mode: InteractionMode = .object) -> SelectionState {
        var state = SelectionState()
        state.selectedObjectIDs = ids
        state.activeObjectID = ids.last
        state.mode = mode
        return state
    }

    func testEveryForceIsPickedWhereItIsDrawn() throws {
        var ids = [ObjectID]()
        for (i, kind) in ForceField.Kind.allCases.enumerated() {
            ids.append(add(.empty, at: [Double(i) * 1.6 - 2.4, 0, 0]) { $0.forceField = ForceField(kind: kind, radius: 20) })
        }
        let (packet, view) = try shot(), symbols = EffectSymbol.symbols(of: doc, packet: packet, selection: selecting([]), view: view)
        XCTAssertEqual(symbols.compactMap(\.id), ids)
        for symbol in symbols {
            XCTAssertFalse(symbol.strokes.isEmpty)
            XCTAssertTrue(symbol.strokes.allSatisfy { $0.a.isFinite && $0.b.isFinite })
            XCTAssertEqual(EffectSymbol.pick(symbols, at: try XCTUnwrap(view.screen(symbol.position)), view: view), symbol.id)
        }
        XCTAssertNil(EffectSymbol.pick(symbols, at: [400, 60], view: view), "the wide reach takes no clicks")
    }

    func testWindPointsWhereItBlowsAndAVortexTurnsAsTheAirDoes() throws {
        // A quarter turn about Y sends −Z to −X.
        let id = add(.empty, at: .zero, turn: Quatd(axis: [0, 1, 0], angleDegrees: 90), scale: [3, 3, 3]) { $0.forceField = ForceField(kind: .wind, strength: 15) }
        let (packet, view) = try shot(), world = try XCTUnwrap(packet.worldMatrices[id])
        func ends(_ strength: Double) throws -> ClosedRange<Double> {
            let symbol = try XCTUnwrap(EffectSymbol(ForceField(kind: .wind, strength: strength), id: id, world: world, isSelected: false, view: view))
            let x = symbol.strokes.flatMap { [$0.a.x, $0.b.x] }
            return x.min()!...x.max()!
        }
        let forward = try ends(15), back = try ends(-15)
        XCTAssertGreaterThan(-forward.lowerBound, forward.upperBound * 1.5)
        XCTAssertGreaterThan(back.upperBound, -back.lowerBound * 1.5, "less than zero blows the other way")
        func swirl(_ strength: Double) throws -> Double {
            let symbol = try XCTUnwrap(EffectSymbol(ForceField(kind: .vortex, strength: strength), id: id, world: matrix_identity_double4x4, isSelected: false, view: view))
            return symbol.strokes.reduce(0) { $0 + simd_cross($1.a, $1.b).y }
        }
        XCTAssertGreaterThan(try swirl(5), 0, "counterclockwise from above")
        XCTAssertLessThan(try swirl(-5), 0)
        XCTAssertLessThan(forward.upperBound - forward.lowerBound, 2, "the scale of the object does not count")
    }

    func testTheReachIsDrawnAtItsRealSize() throws {
        let id = add(.empty, at: .zero) { $0.forceField = ForceField(kind: .attraction, radius: 3) }
        let (packet, view) = try shot(), world = try XCTUnwrap(packet.worldMatrices[id])
        let near = try XCTUnwrap(EffectSymbol(ForceField(kind: .attraction, radius: 3), id: id, world: world, isSelected: false, view: view))
        XCTAssertEqual(near.strokes.map { simd_length($0.a) }.max() ?? 0, 3, accuracy: 1e-6)
        let endless = try XCTUnwrap(EffectSymbol(ForceField(kind: .attraction), id: id, world: world, isSelected: false, view: view))
        XCTAssertLessThan(endless.strokes.map { simd_length($0.a) }.max() ?? 9, 1.5)
        XCTAssertNil(EffectSymbol(ForceField(), id: id, world: simd_double4x4(diagonal: [.nan, 1, 1, 1]), isSelected: false, view: view))
    }

    func testWhatIsShown() throws {
        let mesh = MeshHandle.cube()
        doc.meshes[mesh.meshID] = mesh
        let force = add(.empty, at: [2, 0, 0]) { $0.forceField = ForceField() }
        let hidden = add(.empty, at: [1, 0, 0]) { $0.forceField = ForceField(); $0.viewportVisible = false }
        add(.empty, at: [0, 2, 0]) { _ in }
        add(.mesh(.init(meshID: mesh.meshID)), at: [-2, 0, 0]) { $0.particles = ParticleEmitter() }
        let unseen = add(.mesh(.init(meshID: mesh.meshID)), at: [0, 0, 0]) { $0.particles = ParticleEmitter(showsEmitter: false) }
        let (packet, view) = try shot()
        XCTAssertEqual(EffectSymbol.symbols(of: doc, packet: packet, selection: selecting([]), view: view).compactMap(\.id), [force, unseen])
        XCTAssertEqual(EffectSymbol.symbols(of: doc, packet: packet, selection: selecting([force]), view: view).compactMap(\.id), [unseen, force], "the selection lies on top")
        XCTAssertTrue(EffectSymbol.symbols(of: doc, packet: packet, selection: selecting([], mode: .edit), view: view).isEmpty)
        XCTAssertFalse(EffectSymbol.symbols(of: doc, packet: packet, selection: selecting([]), view: view).contains { $0.id == hidden })
    }

    func testARenderHasNoForces() throws {
        add(.empty, at: .zero) { $0.forceField = ForceField(radius: 2) }
        let packet = SceneEvaluator().evaluate(snapshot: doc, frame: 0)
        XCTAssertTrue(packet.instances.isEmpty && packet.instanceBatches.isEmpty, "a force has nothing that a render or an export could draw")
        XCTAssertNil(ViewportOverlayContext().physics)
    }
}
