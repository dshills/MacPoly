import PolyCore
@testable import PolyEvaluation
import simd
import Synchronization
import XCTest

/// What the particle, force and shatter controls decide, and shattering and solving as they show it, with the real engines except where a test has to hold one still.
@MainActor
final class EffectsEditingTests: XCTestCase {
    private final class Host: EffectsHost {
        let history: TransactionHistory
        var isEffectsBlocked = false
        var asked = 0
        init(_ snapshot: DocumentSnapshot) { history = TransactionHistory(initialSnapshot: snapshot) }
        var effectsDocument: DocumentSnapshot { history.committedSnapshot }
        func applyEffects(_ command: DocumentCommand) -> Bool { history.commit(command: command).isCommitted }
        func askForParticles() { asked += 1 }
    }

    private final class Box<Value: Sendable>: Sendable {
        private let store: Mutex<Value>
        init(_ value: Value) { store = Mutex(value) }
        var value: Value { get { store.withLock { $0 } } set { store.withLock { $0 = newValue } } }
    }

    private func scene(_ count: Int = 1, _ change: (Int, inout SceneObject) -> Void = { _, _ in }) throws -> (DocumentSnapshot, [ObjectID]) {
        var doc = DocumentSnapshot.makeEmpty(), ids = [ObjectID]()
        for i in 0..<count {
            let mesh = MeshHandle.cube()
            var object = SceneObject(name: "Box \(i)", collectionID: doc.rootCollectionID, transform: Transform(translation: [Double(i) * 5, 0, 0]), kind: .mesh(.init(meshID: mesh.meshID)))
            change(i, &object)
            doc = try DocumentReducer.apply(command: .addObject(object: object, mesh: mesh), to: doc, selection: SelectionState()).get().snapshot
            ids.append(object.id)
        }
        return (doc, ids)
    }

    /// Two halves at once, where a test looks at the timing or the settings and not at the pieces.
    nonisolated private static func halves(_ doc: DocumentSnapshot, _ id: ObjectID, _ settings: ShatterSettings) -> ShatterResult {
        let meshes = [MeshHandle.cube(size: [1, 2, 2]), .cube(size: [1, 2, 2])]
        let pieces = meshes.enumerated().map { i, mesh in
            SceneObject(name: "Piece \(i)", collectionID: doc.rootCollectionID, transform: Transform(translation: [Double(i) - 0.5, 0, 0]),
                        kind: .mesh(.init(meshID: mesh.meshID)), physics: ObjectPhysics())
        }
        return ShatterResult(original: id, pieces: pieces, meshes: meshes, group: settings.holds
            ? ShatterGroup(original: id, bonds: [.init(a: pieces[0].id, b: pieces[1].id, area: 4)], strength: settings.strength) : nil)
    }

    private func controller(shatter: @escaping @Sendable (DocumentSnapshot, ObjectID, ShatterSettings) throws -> ShatterResult = EffectsService.live.shatter,
                            progress: @escaping @Sendable (DocumentID) -> [ParticleStore.Progress] = { _ in [] },
                            cancel: @escaping @Sendable (DocumentID) -> Void = { _ in },
                            resume: @escaping @Sendable (DocumentID) -> Void = { _ in }) -> EffectsController {
        let result = EffectsController()
        result.service = EffectsService(shatter: shatter, particles: { _, _, _, _ in ParticleFrame() }, progress: progress, cancel: cancel, resume: resume)
        return result
    }

    private func wait(_ what: String, until done: () -> Bool) async throws {
        for _ in 0..<1000 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Timed out waiting for \(what)")
    }

    // MARK: - Editing

    func testOneChangeReachesEverySelectedEmitterAndNothingElse() throws {
        let (doc, ids) = try scene(3) { i, object in if i < 2 { object.particles = ParticleEmitter(rate: Double(i + 1) * 10) } }
        let chosen = EffectSelection(particles: doc, selected: ids, active: ids[0])
        XCTAssertTrue(chosen.isUsed)
        XCTAssertNil(chosen.common(\.rate), "different values are shown as mixed")
        XCTAssertEqual(chosen.common(\.hit), .bounce)
        XCTAssertEqual(chosen.note, "2 of 3 objects have this. Choose one above to make them all the same.")
        let changed = chosen.changing { $0.rate = 20 }
        XCTAssertEqual(Set(changed.keys), [ids[0]], "an object that has the value already is left alone")
        XCTAssertEqual(Set(chosen.removing.keys), Set(ids.prefix(2)))
        XCTAssertNil(chosen.starter)
        let all = chosen.choosing(.sparks, in: doc, frames: 0...100, fps: 24)
        XCTAssertEqual(all.count, 3)
        let next = try DocumentReducer.apply(command: .setParticles(settings: all), to: doc, selection: SelectionState()).get().snapshot
        XCTAssertEqual(EffectSelection(particles: next, selected: ids, active: nil).starter, .sparks)
        XCTAssertTrue(EffectSelection(forces: next, selected: ids, active: nil).objects.isEmpty, "a mesh is no force")
    }

    func testAForceSaysWhyNothingMoves() throws {
        let (plain, _) = try scene(), (emitting, _) = try scene { $1.particles = ParticleEmitter() }
        let (falling, _) = try scene { $1.physics = ObjectPhysics() }, (still, _) = try scene { $1.physics = ObjectPhysics(kind: .obstacle) }
        let wind = ForceField.starting(as: .wind)
        XCTAssertNotNil(wind.problem(in: plain))
        XCTAssertNotNil(wind.problem(in: still), "an obstacle never moves")
        XCTAssertNil(wind.problem(in: emitting))
        XCTAssertNil(wind.problem(in: falling))
        XCTAssertNotNil(ForceField(affects: [.cloth]).problem(in: falling))
        XCTAssertNotNil(ForceField(affects: []).problem(in: falling))
        XCTAssertNotNil(ForceField(strength: 0).problem(in: falling))
    }

    func testNewForcesPointAtWhatTheyAreFor() throws {
        let (doc, ids) = try scene { $1.transform.translation = [4, 2, 1] }
        let wind = EffectPlacement.force(.wind, name: "Wind", near: ids[0], in: doc)
        let blows = wind.transform.matrix * SIMD4(0, 0, -1, 0), way = simd_normalize(SIMD3(4, 2, 1) - wind.transform.translation)
        XCTAssertGreaterThan(simd_dot(SIMD3(blows.x, blows.y, blows.z), way), 0.999)
        for kind in ForceField.Kind.allCases {
            let force = EffectPlacement.force(kind, name: "Force", near: nil, in: doc)
            XCTAssertNoThrow(try DocumentReducer.apply(command: .addObject(object: force), to: doc, selection: SelectionState()).get())
            if let radius = EffectPlacement.force(kind, name: "Force", near: ids[0], in: doc).forceField?.radius {
                let near = EffectPlacement.force(kind, name: "Force", near: ids[0], in: doc).transform.translation
                XCTAssertLessThan(simd_distance(near, [4, 2, 1]), radius, "\(kind) reaches the object it was added for")
            }
        }
        for starter in ParticleStarter.allCases {
            let made = EffectPlacement.emitter(starter, name: starter.title, in: doc, frames: 0...119, fps: 24)
            XCTAssertNoThrow(try DocumentReducer.apply(command: .addObject(object: made.object, mesh: made.mesh), to: doc, selection: SelectionState()).get(), "\(starter)")
        }
        let sheet = EffectPlacement.emitter(.snow, name: "Snow", in: doc, frames: 0...119, fps: 24).object
        XCTAssertLessThan((sheet.transform.matrix * SIMD4(0, 1, 0, 0)).y, -0.999, "snow leaves the sheet downwards")
    }

    func testCurvesStayInOrder() throws {
        let points = [SIMD2(0.0, 1.0), [0.5, 0.5], [1, 0]]
        XCTAssertEqual(LifeCurve.value(points, at: 0.25), 0.75)
        XCTAssertEqual(LifeCurve.value([], at: 0.3), 1)
        let pushed = LifeCurve.moving(points, 1, to: [5, 9], top: 2)
        XCTAssertLessThan(pushed[1].x, 1)
        XCTAssertEqual(pushed[1].y, 2)
        XCTAssertEqual(LifeCurve.moving(points, 1, to: [.nan, 0], top: 2), points)
        XCTAssertEqual(LifeCurve.adding(points, at: 0.25)?.index, 1)
        XCTAssertNil(LifeCurve.adding(points, at: 0.5))
        XCTAssertEqual(LifeCurve.adding([], at: 0.5)?.points.count, 3)
        // Color stops that touch are pulled apart, also at the ends.
        for places in [[0.5, 0.5, 0.5], [1, 1, 1], [0, 0, 0]] {
            let stops = LifeCurve.stops(ShaderColorRamp(stops: places.map { .init($0, [1, 2, 0, 1]) }))
            let (doc, ids) = try scene()
            XCTAssertNoThrow(try DocumentReducer.apply(command: .setParticles(settings: [ids[0]: ParticleEmitter(colorOverLife: stops)]), to: doc, selection: SelectionState()).get(), "\(places)")
        }
        for growth in ParticleGrowth.allCases { XCTAssertEqual(ParticleGrowth.matching(growth.points), growth) }
    }

    func testStrengthInWords() {
        for feel in ShatterFeel.allCases {
            XCTAssertEqual(ShatterFeel.matching(ShatterFeel.strength(at: ShatterFeel.position(of: feel.strength))), feel)
        }
        XCTAssertEqual(ShatterFeel.position(of: 0), 2)
        XCTAssertEqual(ShatterFeel.position(of: 1e12), 8)
        XCTAssertNil(ShatterFeel.matching(123))
    }

    // MARK: - Particles

    func testProgressInWords() {
        let a = ObjectID(), b = ObjectID()
        XCTAssertEqual(ParticleRunState([], wasStopped: false), .waiting)
        XCTAssertEqual(ParticleRunState([.init(emitter: a, fraction: 1, isSolving: false), .init(emitter: b, fraction: 0.5, isSolving: true)], wasStopped: false), .solving(0.75))
        XCTAssertEqual(ParticleRunState([.init(emitter: a, fraction: 1, isSolving: false)], wasStopped: false), .ready)
        XCTAssertEqual(ParticleRunState([.init(emitter: a, fraction: 0.4, isSolving: false)], wasStopped: true), .stopped(0.4))
        XCTAssertEqual(ParticleRunState([.init(emitter: a, fraction: .nan, isSolving: true)], wasStopped: false), .solving(0))
        XCTAssertEqual(ParticleRunState([.init(emitter: a, fraction: 0, isSolving: true), .init(emitter: b, fraction: 0, isSolving: false, problem: "Open")], wasStopped: false),
                       .failed(.init(message: "Open", objectID: b)))
        XCTAssertEqual(ParticleRunState.percent(0.999), "99%", "100% means done")
    }

    func testSolvingCanBeFollowedStoppedAndResumed() async throws {
        let (doc, ids) = try scene { $1.particles = ParticleEmitter() }
        let host = Host(doc), items = Box([ParticleStore.Progress]()), calls = Box([String]())
        let effects = controller(progress: { _ in items.value }, cancel: { _ in
            calls.value.append("cancel")
            items.value = items.value.map { var item = $0; item.isSolving = false; return item }
        }, resume: { _ in calls.value.append("resume") })
        func post() { NotificationCenter.default.post(name: ParticleStore.didChange, object: nil) }
        effects.follow(host)
        XCTAssertEqual(effects.state(in: doc), .waiting)
        items.value = [.init(emitter: ids[0], fraction: 0.5, isSolving: true)]
        post()
        try await wait("the news") { effects.state(in: doc) == .solving(0.5) }
        XCTAssertEqual(host.asked, 0, "following never asks for a frame, or drawing would go on forever")

        effects.stopParticles()
        XCTAssertEqual(effects.state(in: doc), .stopped(0.5))
        effects.resumeParticles()
        XCTAssertEqual(calls.value, ["cancel", "resume"])
        XCTAssertEqual(host.asked, 1)
        items.value = [.init(emitter: ids[0], fraction: 1, isSolving: false)]
        post()
        try await wait("the end") { effects.state(in: doc) == .ready }
        var off = doc
        off.objects[ids[0]]?.particles?.isEnabled = false
        XCTAssertEqual(effects.state(in: off), .waiting, "an emitter that is off counts no longer")
        effects.close()
        items.value = []
        post()
        XCTAssertEqual(effects.items.count, 1, "a closed document follows nothing")
    }

    /// The real engine, through the same controller.
    func testEveryStarterReallyMakesParticles() async throws {
        let (doc, ids) = try scene()
        for starter in ParticleStarter.allCases {
            let settings = starter.settings(scale: doc.emitterScale(of: ids[0]), frames: 0...47, fps: 24)
            let next = try DocumentReducer.apply(command: .setParticles(settings: [ids[0]: settings]), to: doc, selection: SelectionState()).get().snapshot
            let tick = AnimationClip(name: "Frames", fps: 24).tick(atFrame: starter.flows ? 0 : 6)
            let frame = try await EffectsService.live.frame(of: ids[0], in: next, clip: nil, tick: tick)
            XCTAssertTrue(frame.isExact)
            XCTAssertGreaterThan(frame.count, 40, "\(starter)")
        }
    }

    // MARK: - Shattering

    func testAutomaticTrialIsReusedOnlyForThatCommit() async throws {
        let (doc, ids) = try scene(), host = Host(doc), effects = controller()
        effects.shatter.pieces = 4
        effects.shatter(ids[0], in: host)
        try await wait("the pieces") { effects.breaking == nil }
        var after = host.effectsDocument
        let group = try XCTUnwrap(after.shatterGroups.first)
        let trial = try XCTUnwrap(effects.initialFooting(of: group, in: after))
        XCTAssertEqual(trial.strength, group.strength)
        after.revision += 1
        XCTAssertNil(effects.initialFooting(of: group, in: after))
        after = host.effectsDocument
        after.documentID = DocumentID()
        XCTAssertNil(effects.initialFooting(of: group, in: after))
        effects.close()
        XCTAssertNil(effects.initialFooting(of: group, in: host.effectsDocument))
    }

    func testShatteringIsOneUndoStep() async throws {
        let (doc, ids) = try scene(), host = Host(doc), effects = controller()
        effects.shatter.strength = 5_000
        effects.shatter(ids[0], in: host)
        XCTAssertEqual(effects.breaking, ids[0])
        try await wait("the pieces") { effects.breaking == nil }
        XCTAssertNil(effects.failure)
        let after = host.effectsDocument
        XCTAssertGreaterThanOrEqual(after.objects.count, 21)
        XCTAssertEqual(after.objects[ids[0]]?.viewportVisible, false)
        XCTAssertEqual(after.shatterGroups.first?.strength, 5_000)
        _ = host.history.undo()
        XCTAssertEqual(host.effectsDocument.objects.count, 1)
        XCTAssertTrue(host.effectsDocument.shatterGroups.isEmpty)
        XCTAssertEqual(host.effectsDocument.objects[ids[0]]?.viewportVisible, true)
    }

    func testAPointBelongsToTheObjectItWasClickedOn() async throws {
        let (doc, ids) = try scene(2), host = Host(doc), used = Box(SIMD3<Double>?.none)
        let effects = controller(shatter: { used.value = $2.focus; return Self.halves($0, $1, $2) })
        effects.aim(at: [1, 0, 0], on: ids[0])
        XCTAssertNil(effects.settings(for: ids[1]).focus)
        XCTAssertEqual(effects.settings(for: ids[0]).focus, [1, 0, 0])
        effects.shatter(ids[0], in: host)
        try await wait("the pieces") { effects.breaking == nil }
        XCTAssertEqual(used.value, [1, 0, 0])
        XCTAssertNil(effects.shatter.focus, "the next object starts without one")
    }

    func testFailureCancelAndChangesLeaveTheDocumentAlone() async throws {
        let (doc, ids) = try scene(2), host = Host(doc)
        var effects = controller(shatter: { _, _, _ in throw PolyCoreError.invalidOperation("The mesh is open.") })
        effects.shatter(ids[0], in: host)
        try await wait("the failure") { effects.breaking == nil }
        XCTAssertTrue(effects.failure(for: ids[0])?.message.contains("The mesh is open.") == true)
        XCTAssertNil(effects.failure(for: ids[1]))
        effects.shatter.pieces = 9
        XCTAssertNil(effects.failure, "another setting may work")

        let go = Box(false), started = Box(false), ended = Box(false)
        effects = controller(shatter: { doc, id, settings in
            started.value = true
            defer { ended.value = true }
            while !go.value { try Task.checkCancellation(); Thread.sleep(forTimeInterval: 0.002) }
            return Self.halves(doc, id, settings)
        })
        effects.shatter(ids[0], in: host)
        try await wait("the engine to start") { started.value }
        effects.cancelShatter()
        XCTAssertNil(effects.breaking)
        try await wait("the engine to stop") { ended.value }
        XCTAssertEqual(host.effectsDocument.revision, doc.revision)

        effects.shatter(ids[0], in: host)
        XCTAssertTrue(host.applyEffects(.setObjectPhysics(settings: [ids[1]: ObjectPhysics()])))
        go.value = true
        try await wait("the refusal") { effects.breaking == nil }
        XCTAssertNotNil(effects.failure(for: ids[0]))
        XCTAssertEqual(host.effectsDocument.objects.count, 2, "pieces of an older scene are not applied")

        host.isEffectsBlocked = true
        effects.shatter(ids[0], in: host)
        XCTAssertNil(effects.breaking)
        XCTAssertNotNil(effects.failure)
    }

    /// Physics that was on, off or not there at all comes back exactly as it was.
    func testPuttingBackRestoresTheOriginal() async throws {
        var off = ObjectPhysics(mass: 3)
        off.isEnabled = false
        for physics in [ObjectPhysics(mass: 7), off, nil] {
            let (doc, ids) = try scene(1) { _, object in object.physics = physics }
            let host = Host(doc), effects = controller()
            effects.shatter.pieces = 6
            effects.shatter(ids[0], in: host)
            try await wait("the pieces") { effects.breaking == nil }
            XCTAssertNil(effects.failure?.message)
            let after = host.effectsDocument, group = try XCTUnwrap(after.shatterGroups.first)
            XCTAssertGreaterThanOrEqual(group.pieces.count, 6)
            XCTAssertEqual(after.objects.count, group.pieces.count + 1)
            XCTAssertNotEqual(after.objects[ids[0]]?.physics?.isEnabled, true)
            XCTAssertEqual(after.materials.count, doc.materials.count + 1)
            XCTAssertTrue(host.applyEffects(.batch(commands: group.puttingBack(try XCTUnwrap(after.objects[ids[0]]), in: after), label: "Put Back Together")))
            let back = host.effectsDocument
            XCTAssertEqual(back.objects, doc.objects)
            XCTAssertEqual(back.materials, doc.materials)
            XCTAssertTrue(back.shatterGroups.isEmpty)
        }
    }

    /// The material of the broken faces stays when the user chose it, or gave it to something else since.
    func testPuttingBackKeepsAMaterialThatIsStillUsed() async throws {
        func breakAndPutBack(chosen: Bool = false, _ change: (DocumentSnapshot, MaterialID, ObjectID) throws -> DocumentCommand?) async throws -> (DocumentSnapshot, MaterialID) {
            var (doc, ids) = try scene(2)
            let mine = MaterialResource(name: "Mine")
            if chosen { doc = try DocumentReducer.apply(command: .createMaterial(material: mine), to: doc, selection: SelectionState()).get().snapshot }
            let host = Host(doc), effects = controller()
            effects.shatter.pieces = 4
            if chosen { effects.shatter.insideMaterial = mine.id }
            effects.shatter(ids[0], in: host)
            try await wait("the pieces") { effects.breaking == nil }
            XCTAssertNil(effects.failure?.message)
            let group = try XCTUnwrap(host.effectsDocument.shatterGroups.first)
            XCTAssertEqual(group.before?.insideMaterial == nil, chosen)
            let inside = try chosen ? mine.id : XCTUnwrap(group.before?.insideMaterial)
            if let command = try change(host.effectsDocument, inside, ids[1]) { XCTAssertTrue(host.applyEffects(command)) }
            let now = host.effectsDocument
            XCTAssertTrue(host.applyEffects(.batch(commands: group.puttingBack(try XCTUnwrap(now.objects[ids[0]]), in: now), label: "Put Back Together")))
            // Copies of the pieces keep a group of their own.
            XCTAssertEqual(host.effectsDocument.shatterGroups, now.shatterGroups.filter { $0.id != group.id })
            return (host.effectsDocument, inside)
        }
        var (doc, inside) = try await breakAndPutBack { _, _, _ in nil }
        XCTAssertNil(doc.materials[inside], "nothing uses it any more")
        (doc, inside) = try await breakAndPutBack(chosen: true) { _, _, _ in nil }
        XCTAssertNotNil(doc.materials[inside], "the user chose it")
        (doc, inside) = try await breakAndPutBack { _, inside, other in .assignMaterial(objectID: other, slotIndex: 0, materialID: inside) }
        XCTAssertNotNil(doc.materials[inside], "another object wears it")
        (doc, inside) = try await breakAndPutBack { doc, _, _ in .duplicateObjects(objectIDs: doc.shatterGroups[0].pieces, linked: false, offset: .zero) }
        XCTAssertNotNil(doc.materials[inside], "copies of the pieces wear it")
        (doc, inside) = try await breakAndPutBack { _, inside, other in
            .setPropertyAnimation(PropertyAnimation(drivers: [PropertyDriver(target: .init(other.rawValue, .locationX), expression: "r", variables: ["r": .init(inside.rawValue, .roughness)])]))
        }
        XCTAssertNotNil(doc.materials[inside], "a driver reads it")
        (doc, inside) = try await breakAndPutBack { _, inside, _ in .setShaderAOVs([ShaderAOV(name: "BrokenFaces", kind: .color, source: .baseColor, materialID: inside)]) }
        XCTAssertNotNil(doc.materials[inside], "a shader pass shows it")
        // One that was deleted already is no obstacle.
        (doc, inside) = try await breakAndPutBack { doc, inside, _ in
            let slots = doc.shatterGroups[0].pieces.flatMap { piece in
                (doc.objects[piece]?.kind.meshData?.materialSlots ?? []).enumerated().filter { $0.element == inside }.map { DocumentCommand.assignMaterial(objectID: piece, slotIndex: $0.offset, materialID: nil) }
            }
            return .batch(commands: slots + [.deleteMaterial(materialID: inside)], label: "Delete the Inside")
        }
        XCTAssertNil(doc.materials[inside])
    }

    // MARK: Shattering, then simulating

    /// One object with the ground at height 0, shattered as the button does it, with the settings it starts with.
    private func shattered(_ mesh: MeshHandle, _ physics: ObjectPhysics?, at place: SIMD3<Double>, strength: Double = ShatterGroup.defaultStrength) async throws -> (DocumentSnapshot, ShatterGroup) {
        var doc = DocumentSnapshot.makeEmpty()
        doc.physics = ScenePhysics(world: PhysicsWorld(endFrame: 48), joints: [])
        let object = SceneObject(name: "Vase", collectionID: doc.rootCollectionID, transform: Transform(translation: place), kind: .mesh(.init(meshID: mesh.meshID)), physics: physics)
        doc = try DocumentReducer.apply(command: .addObject(object: object, mesh: mesh), to: doc, selection: SelectionState()).get().snapshot
        let host = Host(doc), effects = controller()
        effects.shatter.strength = strength
        effects.shatter(object.id, in: host)
        try await wait("the pieces") { effects.breaking == nil }
        XCTAssertNil(effects.failure?.message)
        return (host.effectsDocument, try XCTUnwrap(host.effectsDocument.shatterGroups.first))
    }

    /// Half a metre across, at 43 km/h. Of stone it weighs 157 kg, of iron 510.
    private func throwBall(at place: SIMD3<Double>, mass: Double = 157, into doc: DocumentSnapshot) throws -> DocumentSnapshot {
        let mesh = MeshHandle.uvSphere(radius: 0.25, segments: 16, rings: 10)
        let ball = SceneObject(name: "Thrown", collectionID: doc.rootCollectionID, transform: Transform(translation: place - [4, 0, 0]), kind: .mesh(.init(meshID: mesh.meshID)),
                               physics: ObjectPhysics(mass: mass, linearDamping: 0, velocity: [12, 1.5, 0]))
        return try DocumentReducer.apply(command: .addObject(object: ball, mesh: mesh), to: doc, selection: SelectionState()).get().snapshot
    }

    private struct Motion {
        let bake: PhysicsBake, group: ShatterGroup
        func place(_ id: ObjectID, _ frame: Int) throws -> SIMD3<Double> {
            let track = try XCTUnwrap(bake.clip.tracks.first { $0.target == .objectTranslation(id) }), tick = TimeClock.frameToTicks(frame: frame, fps: 24)
            guard case .vec3(let value)? = track.keyframes.last(where: { $0.tick <= tick })?.value else { throw CancellationError() }
            return value
        }
        /// How many separate lumps are left, counting pieces that kept their distance as one.
        func lumps(_ frame: Int, within slack: Double = 0.03) throws -> Int {
            var lump = Dictionary(uniqueKeysWithValues: group.pieces.map { ($0, $0) })
            for bond in group.bonds {
                let before = simd_distance(try place(bond.a, 0), try place(bond.b, 0)), now = simd_distance(try place(bond.a, frame), try place(bond.b, frame))
                guard abs(before - now) < slack, let a = lump[bond.a], let b = lump[bond.b], a != b else { continue }
                for (id, own) in lump where own == b { lump[id] = a }
            }
            return Set(lump.values).count
        }
        func farthest(_ frame: Int) throws -> Double { try group.pieces.map { simd_distance(try place($0, 0), try place($0, frame)) }.max() ?? 0 }
    }

    /// The first thing anyone tries: Falls, Shatter, Simulate.
    func testAFallingBallFallsAsOneAndBreaksWhereItLands() async throws {
        let (doc, group) = try await shattered(.uvSphere(radius: 0.6, segments: 48, rings: 24), ObjectPhysics(), at: [0, 2.6, 0])
        let motion = Motion(bake: try PhysicsRun.bake(doc), group: group)
        // Two metres take about 15 frames.
        for frame in [6, 12] { XCTAssertEqual(try motion.lumps(frame), 1, "\(frame)") }
        XCTAssertEqual(try motion.place(group.pieces[0], 12).y - motion.place(group.pieces[0], 0).y, -9.81 / 8, accuracy: 0.06)
        XCTAssertGreaterThanOrEqual(try motion.lumps(48), 3)
        for id in group.pieces { XCTAssertLessThan(try motion.place(id, 48).y, 1.2) }
    }

    /// One setting has to feel the same on a cup and on a statue. Both are dropped from their own height or a metre.
    func testSmallAndLargeThingsBreakWhenDroppedAndHoldWhenSetDown() async throws {
        for (shape, make) in shapes { for size in [0.1, 3.0] {
            let mesh = make(size), name = "\(shape) of \(size) m"
            var physics = ObjectPhysics()
            let (dropped, broken) = try await shattered(mesh, physics, at: [0, size / 2 + max(size, 1), 0])
            XCTAssertEqual(broken.strength, ShatterGroup.defaultStrength)
            XCTAssertGreaterThanOrEqual(try Motion(bake: PhysicsRun.bake(dropped), group: broken).lumps(48, within: 0.02 * size), 3, "\(name) dropped")
            physics.velocity = [0, -0.1, 0]
            let (set, whole) = try await shattered(mesh, physics, at: [0, size / 2 + 0.002, 0])
            XCTAssertEqual(try Motion(bake: PhysicsRun.bake(set), group: whole).lumps(48, within: 0.02 * size), 1, "\(name) set down")
        } }
    }

    private let shapes: [(String, (Double) -> MeshHandle)] = [
        ("cup", { .cylinder(radius: $0 * 0.4, height: $0) }), ("statue", { .cylinder(radius: $0 * 0.18, height: $0) }),
        ("ball", { .uvSphere(radius: $0 / 2, segments: 32, rings: 16) }), ("block", { .cube(size: [$0, $0, $0]) })]

    /// The picker says that something crumbly breaks at a light bump.
    func testSomethingCrumblyBreaksWhenItDropsFiveCentimetres() async throws {
        for (shape, make) in shapes { for size in [0.1, 3.0] {
            // Something that lands flat cracks all through, but most of its pieces stay beside each other. Pieces that still
            // hold are one rigid body and keep their distance far more exactly than this, as the second drop shows.
            let slack = 0.0001 * size, place = SIMD3(0, size / 2 + 0.05, 0)
            let (doc, group) = try await shattered(make(size), ObjectPhysics(), at: place, strength: ShatterFeel.crumbly.strength)
            XCTAssertGreaterThanOrEqual(try Motion(bake: PhysicsRun.bake(doc), group: group).lumps(48, within: slack), 2, "\(shape) of \(size) m")
            let (firm, whole) = try await shattered(make(size), ObjectPhysics(), at: place, strength: 1e9)
            XCTAssertEqual(try Motion(bake: PhysicsRun.bake(firm), group: whole).lumps(48, within: slack), 1, "\(shape) of \(size) m, held firmly")
        } }
    }

    func testTheMassComesFromTheSizeUnlessTheObjectHasOne() async throws {
        let box = MeshHandle.cube(size: [0.5, 0.5, 0.5])
        for (physics, mass) in [(nil, 300), (ObjectPhysics(), 300), (ObjectPhysics(mass: 7), 7), (ObjectPhysics(kind: .obstacle, mass: 9), 9), (ObjectPhysics(isEnabled: false, mass: 5), 5)] as [(ObjectPhysics?, Double)] {
            let (doc, group) = try await shattered(box, physics, at: [0, 3, 0])
            XCTAssertEqual(group.mass(in: doc), mass, accuracy: mass * 1e-6)
            let original = try XCTUnwrap(group.original.flatMap { doc.objects[$0] })
            XCTAssertEqual(try XCTUnwrap(Shatter.mass(of: original, in: doc, settings: .init())), mass, accuracy: mass * 1e-6, "the panel says so before")
        }
        // The strength does not change what it weighs.
        let (doc, group) = try await shattered(box, nil, at: .zero), original = try XCTUnwrap(group.original.flatMap { doc.objects[$0] })
        for feel in ShatterFeel.allCases { XCTAssertEqual(try XCTUnwrap(Shatter.mass(of: original, in: doc, settings: .init(strength: feel.strength))), 300, accuracy: 1e-3) }
        for (size, mass) in [(0.01, 0.05), (10, 100_000)] {
            let (doc, group) = try await shattered(.cube(size: [size, size, size]), ObjectPhysics(), at: .zero)
            XCTAssertEqual(group.mass(in: doc), mass, accuracy: mass * 1e-6)
        }
    }

    func testAMassTypedInTheShatterPanelCountsForThatObjectOnly() async throws {
        let (doc, ids) = try scene(2), host = Host(doc), effects = controller()
        effects.weigh(12, on: ids[0])
        XCTAssertEqual(effects.settings(for: ids[0]).mass, 12)
        XCTAssertNil(effects.settings(for: ids[1]).mass)
        effects.shatter(ids[0], in: host)
        try await wait("the pieces") { effects.breaking == nil }
        let broken = host.effectsDocument, group = try XCTUnwrap(broken.shatterGroups.first)
        XCTAssertEqual(group.mass(in: broken), 12, accuracy: 1e-9)
        // Afterwards every piece keeps its share.
        XCTAssertTrue(host.applyEffects(.setShatterMass(group: group.id, mass: 24)))
        XCTAssertEqual(host.effectsDocument.shatterGroups[0].holdingStrength, 2 * group.holdingStrength, accuracy: group.holdingStrength * 1e-9, "heavier, but no easier to break")
        for id in group.pieces { XCTAssertEqual(host.effectsDocument.objects[id]!.physics!.mass, 2 * broken.objects[id]!.physics!.mass, accuracy: 1e-9) }
        _ = host.history.undo(); _ = host.history.undo()
        XCTAssertEqual(host.effectsDocument.objects, doc.objects, "breaking and its mass are one step")
    }

    func testAStandingVaseWaitsForAHit() async throws {
        let (doc, group) = try await shattered(.cylinder(radius: 0.4, height: 1.2), nil, at: [0, 0.6, 0])
        XCTAssertEqual(try Motion(bake: PhysicsRun.bake(doc), group: group).farthest(48), 0, accuracy: 1e-9)
        let hit = Motion(bake: try PhysicsRun.bake(try throwBall(at: [0, 0.8, 0], into: doc)), group: group)
        XCTAssertEqual(try hit.farthest(4), 0, accuracy: 1e-9, "the ball is still on its way")
        XCTAssertGreaterThanOrEqual(try hit.lumps(48), 3)
    }

    func testAnObjectThatWaitsForATouchKeepsWaiting() async throws {
        let (doc, group) = try await shattered(.cube(), ObjectPhysics(startsAsleep: true), at: [0, 3, 0])
        XCTAssertEqual(try Motion(bake: PhysicsRun.bake(doc), group: group).farthest(48), 0, accuracy: 1e-9)
    }

    /// A wall that nothing could move stays up on its own, and breaks when it is hit. That is why anyone shatters a wall.
    func testAnObstacleStaysUntilItIsHit() async throws {
        let (doc, group) = try await shattered(.cube(size: [0.4, 2, 2]), ObjectPhysics(kind: .obstacle), at: [0, 3, 0])
        XCTAssertEqual(try Motion(bake: PhysicsRun.bake(doc), group: group).farthest(48), 0, accuracy: 1e-9, "even in the air")
        let hit = Motion(bake: try PhysicsRun.bake(try throwBall(at: [0, 3, 0], mass: 510, into: doc)), group: group)
        // The ball arrives at frame 8. Set free, the wall would land at frame 23 and break there too, which proves nothing.
        XCTAssertGreaterThanOrEqual(try hit.lumps(18), 3)
    }

    /// Without Hold there is no group, so the pieces are ordinary objects that offer no way back but Undo.
    func testLoosePiecesOfferNoWayBackButUndo() async throws {
        let (doc, ids) = try scene(1) { _, object in object.physics = ObjectPhysics(mass: 7) }
        let host = Host(doc), effects = controller()
        effects.shatter.holds = false
        effects.shatter(ids[0], in: host)
        try await wait("the pieces") { effects.breaking == nil }
        XCTAssertNil(effects.failure?.message)
        let after = host.effectsDocument
        XCTAssertGreaterThanOrEqual(after.objects.count, 21)
        XCTAssertTrue(after.shatterGroups.isEmpty)
        XCTAssertTrue(after.objects.keys.allSatisfy { after.shatterGroup(of: $0) == nil })
        _ = host.history.undo()
        XCTAssertEqual(host.effectsDocument.objects, doc.objects)
    }

    func testTheUsualStrengthIsInTheMiddle() {
        XCTAssertEqual(ShatterSettings().strength, ShatterGroup.defaultStrength)
        XCTAssertEqual(EffectsController().shatter.strength, ShatterGroup.defaultStrength)
        XCTAssertEqual(ShatterFeel.position(of: ShatterGroup.defaultStrength), (ShatterFeel.slider.lowerBound + ShatterFeel.slider.upperBound) / 2, accuracy: 1e-9)
        XCTAssertEqual(ShatterFeel.matching(ShatterGroup.defaultStrength), .brittle)
    }

    func testRepairIsOfferedOnlyWhereItHelps() async throws {
        let sheet = MeshHandle.plane()
        var doc = DocumentSnapshot.makeEmpty()
        let object = SceneObject(name: "Sheet", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: sheet.meshID)))
        doc = try DocumentReducer.apply(command: .addObject(object: object, mesh: sheet), to: doc, selection: SelectionState()).get().snapshot
        let host = Host(doc), effects = controller()
        effects.shatter(object.id, in: host)
        try await wait("the refusal") { effects.breaking == nil }
        XCTAssertEqual(effects.failure(for: object.id)?.isRepairable, true, effects.failure?.message ?? "no refusal")
        XCTAssertEqual(host.effectsDocument.revision, doc.revision)
        XCTAssertFalse(PhysicsFailure(message: "This mesh has more than 200,000 triangles. Simplify it with Decimate, then shatter it.", objectID: object.id).isRepairable)
    }

    func testPicturesOfEveryStarterCanBeDrawn() throws {
        for starter in ParticleStarter.allCases {
            let scene = try ParticlePictures.scene(starter)
            let bounds = SceneEvaluator(particles: .hidden).evaluate(snapshot: scene, frame: 0).sceneBounds
            XCTAssertTrue(bounds.isValid && bounds.extents.max() < 12, "\(starter) \(bounds.extents)")
            XCTAssertGreaterThan(scene.objects.count, 15)
        }
    }
}
