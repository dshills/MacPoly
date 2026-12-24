import CoreGraphics
@testable import PolyCore
import PolyEvaluation
@testable import PolyMetal
import XCTest
import simd

/// One large, see-through particle in front of the camera, in a material of its own, with an emitter that is not shown.
private func particleShot(_ look: (ObjectID) -> ParticleEmitter.Look = { _ in .ball }) throws -> (request: FrameFilmRequest, emitter: ObjectID, own: MaterialID, source: MaterialID) {
    var scene = DocumentSnapshot.makeEmpty()
    func run(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
    let own = MaterialResource(name: "Own", baseColorFactor: [0.8, 0.1, 0.1, 1]), source = MaterialResource(name: "Source", baseColorFactor: [0.1, 0.1, 0.8, 1])
    for material in [own, source] { try run(.createMaterial(material: material)) }
    func add(_ name: String, _ kind: ObjectKind, _ mesh: MeshHandle?, _ place: SIMD3<Double>, scale: Double = 1) throws -> ObjectID {
        let object = SceneObject(name: name, collectionID: scene.rootCollectionID, transform: Transform(translation: place, scale: SIMD3(repeating: scale)), kind: kind)
        try run(.addObject(object: object, mesh: mesh))
        return object.id
    }
    let grain = MeshHandle.cube(size: .one), rock = try MeshHandle.uvSphere(radius: 0.5, segments: 16, rings: 8)
    let emitter = try add("Emitter", .mesh(.init(meshID: grain.meshID, materialSlots: [own.id])), grain, .zero, scale: 0.01)
    let shape = try add("Shape", .mesh(.init(meshID: rock.meshID, materialSlots: [source.id])), rock, [0, 50, 0])
    let camera = try add("Camera", .camera(.init()), nil, [0, 0, 5])
    scene.renderSettings.activeCameraID = camera
    try run(.setParticles(settings: [emitter: ParticleEmitter(showsEmitter: false, look: look(shape), rate: 0, burst: 1, speed: .init(0), life: .init(10), size: .init(2),
        gravity: 0, drag: 0, colorOverLife: [.init(position: 0, color: [1, 1, 1, 0.5]), .init(position: 1, color: [1, 0.5, 0.2, 0.5])], hit: .ignore)]))
    return (FrameFilmRequest(snapshot: scene, tick: TimeClock.frameToTicks(frame: 4, fps: 24), camera: camera, width: 48, height: 27, engine: .raster), emitter, own.id, source.id)
}

/// A click on the picture. No rays are traced on the graphics chip.
final class CompositeParticlePickTests: XCTestCase {
    func testAClickOnAFadingParticleFindsItsMaterial() throws {
        let ball = try particleShot(), spot = try XCTUnwrap(ball.request.spot(at: [0.5, 0.5]))
        XCTAssertEqual(spot.object, ball.emitter)
        XCTAssertEqual(spot.material, ball.own)
        XCTAssertNil(ball.request.spot(at: [0.01, 0.01]))
        // Particles that look like another object show the material of that object.
        let rock = try particleShot { .objects([$0]) }, found = try XCTUnwrap(rock.request.spot(at: [0.5, 0.5]))
        XCTAssertEqual(found.object, rock.emitter)
        XCTAssertEqual(found.material, rock.source)
    }
}

/// Traces rays on the graphics chip.
final class CompositeParticleRayTests: XCTestCase {
    func testAMaterialMaskCoversFadingParticles() throws {
        let shot = try particleShot(), canvas = CompositeCanvas(width: 48, height: 27)
        func cover(_ mask: CompositeMaskRequest) throws -> [Float] {
            let need = CompositeRequirement(source: "Render", frameOffset: 0, binding: .shot, passes: ["Combined"], masks: [mask])
            let film = try XCTUnwrap(CompositeFilms.gather([need], base: shot.request, from: SceneFilmSource())[CompositeInput("Render")])
            guard case .float(let values)? = film.channels["ViewLayer.\(mask.pass).X"] else { throw CompositeError("No mask") }
            return values
        }
        let middle = canvas.height / 2 * canvas.width + canvas.width / 2
        let own = try cover(.init(objects: [], materials: [shot.own])), other = try cover(.init(objects: [], materials: [shot.source])), object = try cover(.init(objects: [shot.emitter], materials: []))
        XCTAssertGreaterThan(own[middle], 0.2)
        XCTAssertEqual(own, object, "The only thing in the picture is one particle.")
        XCTAssertEqual(other.max(), 0)
        XCTAssertEqual(own[0], 0, "Beside it")
    }
}
