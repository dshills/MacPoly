@testable import PolyCore
@testable import PolyEvaluation
import XCTest
import simd

/// Small bakes with the real solver.
final class VolumeBakeTests: XCTestCase {
    private struct Scene {
        var doc = DocumentSnapshot.makeEmpty()
        let smoke: ObjectID

        /// A box 2 m wide and 3 m high that stands on the ground.
        init(cells: Int = 24, frames: Int = 24, size: SIMD3<Double> = [2, 3, 2], turned: Quatd = .identity, edit: (inout GasSettings) -> Void = { _ in }) {
            var volume = SceneVolume(kind: .smoke, size: size)
            volume.simulation = GasSettings(cells: cells, endFrame: frames, swirl: 0, turbulence: 0, fade: 0)
            edit(&volume.simulation!)
            let object = SceneObject(name: "Plume", collectionID: doc.rootCollectionID, transform: Transform(translation: [0, 1.5, 0], rotation: turned, scale: .one),
                                     kind: .empty, volume: volume)
            smoke = object.id
            insert(object)
        }

        mutating func insert(_ object: SceneObject) {
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        }

        @discardableResult
        mutating func add(_ name: String, _ mesh: MeshHandle, at place: SIMD3<Double> = .zero, turned: Quatd = .identity, visible: Bool = true,
                          modifiers: [ModifierSpec] = [], shapeKeys: [ShapeKey] = []) -> ObjectID {
            doc.meshes[mesh.meshID] = mesh
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, transform: Transform(translation: place, rotation: turned, scale: .one),
                                     viewportVisible: visible, renderVisible: visible,
                                     kind: .mesh(.init(meshID: mesh.meshID, modifiers: modifiers, shapeKeys: shapeKeys)))
            insert(object)
            return object.id
        }

        mutating func emit(_ id: ObjectID, _ edit: (inout GasEmitter) -> Void = { _ in }) {
            var emitter = GasEmitter(objectID: id)
            edit(&emitter)
            doc.objects[smoke]!.volume!.simulation!.emitters.append(emitter)
        }

        mutating func block(_ id: ObjectID) { doc.objects[smoke]!.volume!.simulation!.obstacles.append(GasObstacle(objectID: id)) }

        mutating func play(_ tracks: [AnimationTrack]) {
            let clip = AnimationClip(name: "Moves", fps: 24, startFrame: 0, endFrame: 48, tracks: tracks)
            doc.clips[clip.id] = clip
            doc.renderSettings.activeClipID = clip.id
        }

        func bake(threads: Int = 4) throws -> VolumeBake { try VolumeRun.bake(smoke, in: doc, threads: threads) }
    }

    private func track(_ target: TrackTarget, _ keys: [(Int, KeyframeValue)]) -> AnimationTrack {
        AnimationTrack(target: target, keyframes: keys.map { Keyframe(tick: TimeClock.frameToTicks(frame: $0.0, fps: 24), value: $0.1, interpolation: .linear) })
    }

    private func mesh(_ points: [SIMD3<Double>], _ faces: [[UInt32]]) throws -> MeshHandle {
        try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: faces.map { UInt32($0.count) }, faceVertexIndices: faces.flatMap { $0 }).get().mesh
    }

    private func turn(_ degrees: Double, about axis: SIMD3<Double>) -> Quatd {
        let half = degrees * .pi / 360, v = axis * sin(half)
        return Quatd(x: v.x, y: v.y, z: v.z, w: cos(half))
    }

    /// A flat square of two triangles that anyone can pass at its edges.
    private func sheet(_ side: Double) throws -> MeshHandle {
        let s = side / 2
        return try mesh([[-s, 0, -s], [s, 0, -s], [s, 0, s], [-s, 0, s]], [[0, 1, 2, 3]])
    }

    private struct Gas {
        var smoke = 0.0, flame = 0.0
        var middle = SIMD3<Double>.zero
    }

    /// Adds up one frame. Places run from 0 to 1 along each side.
    private func gas(_ bake: VolumeBake, _ frame: Int, where inside: (SIMD3<Double>) -> Bool = { _ in true }) throws -> Gas {
        var cells = [UInt32](repeating: 0, count: bake.cellCount), result = Gas(), index = 0
        try cells.withUnsafeMutableBytes { try bake.decode(frame: frame, into: $0) }
        let d = bake.dimensions, size = SIMD3(Double(d.x), Double(d.y), Double(d.z))
        for z in 0..<d.z {
            for y in 0..<d.y {
                for x in 0..<d.x {
                    let cell = cells[index], place = (SIMD3(Double(x), Double(y), Double(z)) + 0.5) / size
                    index += 1
                    guard cell != 0, inside(place) else { continue }
                    let density = Double(Float16(bitPattern: UInt16(cell & 0xFFFF)))
                    result.smoke += density
                    result.flame += Double(cell >> 24) / 255
                    result.middle += place * density
                }
            }
        }
        if result.smoke > 0 { result.middle /= result.smoke }
        return result
    }

    func testSmokeRisesFromItsEmitterAndTheResultIsCurrent() throws {
        var scene = Scene(frames: 30)
        scene.emit(scene.add("Coal", .cube(size: [0.5, 0.3, 0.5]), at: [0, 0.3, 0]))
        var heard = [Double]()
        let bake = try VolumeRun.bake(scene.smoke, in: scene.doc) { heard.append($0) }
        XCTAssertEqual(bake.dimensions, [16, 24, 16])
        XCTAssertEqual([bake.startFrame, bake.frameCount], [0, 31])
        XCTAssertEqual(heard.count, 31)
        XCTAssertEqual(heard.last, 1)
        XCTAssertEqual(heard, heard.sorted())
        XCTAssertEqual(try gas(bake, 0).smoke, 0)
        let early = try gas(bake, 8), late = try gas(bake, 30)
        XCTAssertGreaterThan(late.smoke, early.smoke)
        XCTAssertGreaterThan(late.middle.y, early.middle.y + 0.1)
        // Nothing in the scene pushes to a side.
        XCTAssertEqual(late.middle.x, 0.5, accuracy: 0.01)
        XCTAssertEqual(late.middle.z, 0.5, accuracy: 0.01)

        let kept = try DocumentReducer.apply(command: .setVolumeBake(objectID: scene.smoke, bake), to: scene.doc, selection: .init()).get().snapshot
        XCTAssertEqual(VolumeRun.status(of: scene.smoke, in: kept), .current)
        let shown = try XCTUnwrap(SceneEvaluator().evaluate(snapshot: kept, tick: TimeClock.frameToTicks(frame: 21, fps: 24) / 2).volumes.first)
        XCTAssertEqual(shown.frame, 10.5)
        XCTAssertEqual(shown.bake, bake)
    }

    func testEveryNumberOfThreadsGivesTheSameBytes() throws {
        var scene = Scene(cells: 20, frames: 14) { ($0.swirl, $0.turbulence, $0.burn, $0.seed) = (0.5, 2, 3, 7) }
        let coal = scene.add("Coal", .cube(size: [0.5, 0.3, 0.5]), at: [0, 0.4, 0]), fan = scene.add("Fan", .cube(size: [1.2, 0.1, 0.3]), at: [0, 1.2, 0])
        scene.emit(coal) { ($0.fuel, $0.speed) = (8, 1) }
        scene.block(fan)
        scene.block(scene.add("Sheet", try sheet(0.8), at: [0.2, 1.7, 0.1], turned: turn(25, about: [0, 0, 1])))
        scene.play([track(.objectRotation(fan), [(0, .quat(.identity)), (14, .quat(turn(170, about: [0, 1, 0])))]),
                    track(.objectTranslation(coal), [(0, .vec3([-0.3, 0.4, 0])), (14, .vec3([0.4, 0.4, 0.1]))])])
        let one = try scene.bake(threads: 1)
        XCTAssertGreaterThan(try gas(one, 14).smoke, 10)
        for threads in [1, 3, 8, 14] { XCTAssertEqual(try scene.bake(threads: threads).encoded, one.encoded, "\(threads) threads") }
        // The seed and nothing else gives another plume.
        scene.doc.objects[scene.smoke]!.volume!.simulation!.seed = 8
        XCTAssertNotEqual(try scene.bake().encoded.suffix(4_000), one.encoded.suffix(4_000))
    }

    func testClosedMeshesFillAndOpenOnesAreShells() throws {
        func early(_ mesh: MeshHandle) throws -> (inside: Double, all: Double) {
            var scene = Scene(cells: 24, frames: 1, size: [2, 2, 2]) { ($0.buoyancy, $0.weight) = (0, 0) }
            scene.emit(scene.add("Coal", mesh, at: [0.01, 1.51, 0.02]))
            let bake = try scene.bake()
            return (try gas(bake, 1) { simd_reduce_max(simd_abs($0 - 0.5)) < 0.15 }.smoke, try gas(bake, 1).smoke)
        }
        let cube = MeshHandle.cube(size: [1, 1, 1])
        // The same cube without its top.
        let s = 0.5
        let bowl = try mesh([[-s, -s, -s], [s, -s, -s], [s, -s, s], [-s, -s, s], [-s, s, -s], [s, s, -s], [s, s, s], [-s, s, s]],
                            [[0, 1, 2, 3], [0, 4, 5, 1], [1, 5, 6, 2], [2, 6, 7, 3], [3, 7, 4, 0]])
        let full = try early(cube), hollow = try early(bowl)
        XCTAssertGreaterThan(full.inside, 1)
        XCTAssertEqual(hollow.inside, 0)
        XCTAssertGreaterThan(hollow.all, 1)
        // A plane on the floor of the box still counts.
        let s2 = 0.4
        var floor = Scene(cells: 16, frames: 1, size: [2, 2, 2])
        for (index, faces) in [[[UInt32(0), 1, 2, 3]], [[UInt32(3), 2, 1, 0]]].enumerated() {
            floor.doc.objects[floor.smoke]!.volume!.simulation!.emitters = []
            floor.emit(floor.add("Plane \(index)", try mesh([[-s2, 0, -s2], [s2, 0, -s2], [s2, 0, s2], [-s2, 0, s2]], faces), at: [0, 0.5, 0]))
            XCTAssertGreaterThan(try gas(floor.bake(), 1).smoke, 1)
        }
        // About a cubic metre of cells at 4 per second for one frame.
        XCTAssertEqual(full.all, 4.0 / 24 * pow(12.5, 3), accuracy: 4.0 / 24 * 500)
    }

    func testNothingGetsThroughAWallOfOneSheet() throws {
        for angle in [0.0, 12, 33] {
            var scene = Scene(frames: 36)
            scene.emit(scene.add("Coal", .cube(size: [0.5, 0.3, 0.5]), at: [0, 0.3, 0])) { $0.speed = 1 }
            scene.block(scene.add("Lid", try sheet(6), at: [0, 1.6, 0], turned: turn(angle, about: [0, 0, 1])))
            let bake = try scene.bake(), slope = tan(angle * .pi / 180)
            let above = try gas(bake, 36) { ($0.y * 3) - 1.6 - ($0.x * 2 - 1) * slope > 0.25 / cos(angle * .pi / 180) }
            XCTAssertEqual(above.smoke, 0, "\(angle) degrees")
            XCTAssertGreaterThan(try gas(bake, 36) { $0.y > 0.35 }.smoke, 1, "It gets as far as the lid.")
        }
    }

    func testMovingMeshesCarryAndPushSmoke() throws {
        // An emitter that slides leaves smoke along its way.
        var scene = Scene(frames: 12) { $0.buoyancy = 0 }
        let coal = scene.add("Coal", .cube(size: [0.3, 0.3, 0.3]))
        scene.emit(coal) { $0.inheritsMotion = 0 }
        scene.play([track(.objectTranslation(coal), [(0, .vec3([-0.7, 1.5, 0])), (12, .vec3([0.7, 1.5, 0]))])])
        var bake = try scene.bake()
        XCTAssertLessThan(try gas(bake, 2).middle.x, 0.3)
        XCTAssertGreaterThan(try gas(bake, 12) { $0.x > 0.7 }.smoke, 1)
        XCTAssertGreaterThan(try gas(bake, 12) { $0.x < 0.3 }.smoke, 1)

        // It takes the gas along when asked to.
        scene.doc.objects[scene.smoke]!.volume!.simulation!.emitters[0].endFrame = 5
        let left = try gas(scene.bake(), 12).middle.x
        scene.doc.objects[scene.smoke]!.volume!.simulation!.emitters[0].inheritsMotion = 1
        XCTAssertGreaterThan(try gas(scene.bake(), 12).middle.x, left + 0.05)

        // A paddle that sweeps through pushes the smoke ahead of it.
        func swept(_ moves: Bool) throws -> Double {
            var scene = Scene(frames: 16) { $0.buoyancy = 0 }
            scene.emit(scene.add("Coal", .cube(size: [0.4, 0.4, 0.4]), at: [-0.2, 1.5, 0])) { $0.endFrame = 1 }
            let paddle = scene.add("Paddle", .cube(size: [0.15, 1.2, 1.2]), at: [-0.8, 1.5, 0])
            scene.block(paddle)
            if moves { scene.play([track(.objectTranslation(paddle), [(2, .vec3([-0.8, 1.5, 0])), (16, .vec3([0.3, 1.5, 0]))])]) }
            return try gas(scene.bake(), 16).middle.x
        }
        XCTAssertGreaterThan(try swept(true), try swept(false) + 0.1)

        // A mesh that changes its shape gives off smoke where it is now, also when it is hidden.
        scene = Scene(frames: 10) { $0.buoyancy = 0 }
        let mesh = MeshHandle.cube(size: [0.3, 0.3, 0.3])
        let lift = ShapeKey(name: "Up", vertexDeltas: Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3<Double>(0, 1, 0)) }))
        let blob = scene.add("Blob", mesh, at: [0, 0.8, 0], visible: false, shapeKeys: [lift])
        scene.emit(blob)
        scene.play([track(.shapeKeyWeight(blob, lift.id), [(0, .scalar(0)), (10, .scalar(1))])])
        bake = try scene.bake()
        XCTAssertLessThan(try gas(bake, 1).middle.y, 0.35)
        XCTAssertGreaterThan(try gas(bake, 10) { $0.y > 0.52 }.smoke, 1)
    }

    func testWhatStopsNoLongerPushesOrDrags() throws {
        // Each moves alone over the first frames, so that neither can hide the other. Then both rest.
        for (paddleMoves, coalMoves) in [(true, false), (false, true), (true, true)] {
            var scene = Scene(cells: 20, frames: 18) { $0.buoyancy = 0 }
            let coal = scene.add("Coal", .cube(size: [0.4, 0.4, 0.4]), at: [0.2, 1.5, 0])
            let paddle = scene.add("Paddle", .cube(size: [0.2, 1.2, 1.2]), at: [-0.8, 1.5, 0])
            scene.emit(coal)
            scene.block(paddle)
            var tracks = [AnimationTrack]()
            if paddleMoves { tracks.append(track(.objectTranslation(paddle), [(0, .vec3([-0.8, 1.5, 0])), (5, .vec3([-0.3, 1.5, 0]))])) }
            if coalMoves { tracks.append(track(.objectTranslation(coal), [(0, .vec3([0.2, 1.1, 0])), (5, .vec3([0.2, 1.5, 0]))])) }
            scene.play(tracks)
            let setup = try VolumeSetup(scene.smoke, in: scene.doc), inputs = String(repeating: "0", count: 64)
            func bake(_ always: Bool) throws -> VolumeBake {
                try VolumeSolver(setup, placesAlways: always).bake(inputs: inputs, limit: VolumeBake.maximumBytes) { _ in }
            }
            let usual = try bake(false), always = try bake(true)
            XCTAssertGreaterThan(try gas(usual, 18).smoke, 1)
            XCTAssertEqual(usual.encoded, always.encoded, "paddle moves: \(paddleMoves), coal moves: \(coalMoves)")
        }
    }

    func testOnlyTheFacesOfTwoFramesAreKept() throws {
        var scene = Scene(cells: 12, frames: 16)
        let cutter = scene.add("Cutter", .cube(size: [0.5, 0.5, 0.5]))
        let coal = scene.add("Coal", .cube(size: [1, 1, 1]), at: [0, 1.5, 0], modifiers: [
            ModifierSpec(kind: .subdivide(levels: 2, viewportLevels: nil, preserveBoundaries: true)),
            ModifierSpec(kind: .boolean(operation: .difference, targetObjectID: cutter))])
        scene.emit(coal)
        scene.block(scene.add("Wall", try sheet(1), at: [0, 2.5, 0]))
        scene.play([track(.objectTranslation(cutter), [(0, .vec3([-1.2, 1.93, 0.11])), (16, .vec3([1.2, 1.97, 0.13]))])])
        var shapes = try VolumeShapes(VolumeSetup(scene.smoke, in: scene.doc)), before = Set<Int>(), seen = Set<Int>()
        for frame in 0...16 {
            let used = Set(try shapes.frame(frame).shapes.map(\.topology))
            XCTAssertTrue(used.union(before).isSubset(of: shapes.topologies.keys))
            XCTAssertLessThanOrEqual(shapes.topologies.count, 3, "The wall, and the coal of this frame and the one before.")
            before = used
            seen.formUnion(used)
        }
        XCTAssertGreaterThan(seen.count, 5, "The cut must change the faces, or this shows nothing.")
        XCTAssertNoThrow(try scene.bake())
    }

    /// A figure that gives off smoke goes on with its own clip while the scene shows another. Every key of its bones counts, scale too.
    func testSmokeFollowsTheOwnClipOfAFigure() throws {
        var scene = Scene()
        let cube = MeshHandle.cube(size: .one), figure = scene.add("Figure", cube, at: [0, 1, 0])
        var rig = SkeletonResource.makeTwoBoneRig(), stranger = SkeletonResource.makeTwoBoneRig(name: "Stranger")
        func clip(_ id: ClipID, _ rig: SkeletonResource, up: Double, size: Double) -> AnimationClip {
            let bone = rig.joints[0].id
            return AnimationClip(id: id, name: "Own", fps: 24, startFrame: 0, endFrame: 10, tracks: [
                track(.jointTranslation(rig.id, bone), [(0, .vec3([0, up, 0]))]), track(.jointScale(rig.id, bone), [(0, .vec3([size, size, size]))])])
        }
        let own = ClipID(), theirs = ClipID()
        rig.carrier = RigCarrier(objectID: figure, clipID: own)
        stranger.carrier = RigCarrier(objectID: figure, clipID: theirs)
        (scene.doc.skeletons[rig.id], scene.doc.skeletons[stranger.id]) = (rig, stranger)
        scene.doc.objects[figure]?.kind = .mesh(.init(meshID: cube.meshID, skinBinding: MeshSkinBinding(skeletonID: rig.id,
            vertexWeights: Dictionary(uniqueKeysWithValues: cube.vertices.map { ($0.id, VertexSkinInfluence()) }))))
        scene.emit(figure)
        scene.play([])
        func look(up: Double = 0, size: Double = 1, stranger other: Double = 0) throws -> (digest: String, low: Double, high: Double) {
            var doc = scene.doc
            (doc.clips[own], doc.clips[theirs]) = (clip(own, rig, up: up, size: size), clip(theirs, stranger, up: other, size: 1))
            let setup = try VolumeSetup(scene.smoke, in: doc)
            var shapes = try VolumeShapes(setup)
            let heights = try XCTUnwrap(shapes.frame(0).shapes.first).points.map(\.y)
            return (try setup.digest(), try XCTUnwrap(heights.min()), try XCTUnwrap(heights.max()))
        }
        let still = try look(), raised = try look(up: 0.5), grown = try look(size: 2), beside = try look(stranger: 0.5)
        XCTAssertEqual(raised.high - still.high, 4, accuracy: 1e-3, "Half a metre, in cells: 24 of them on 3 metres")
        XCTAssertEqual(grown.high - grown.low, 2 * (still.high - still.low), accuracy: 1e-3)
        XCTAssertEqual(Set([still.digest, raised.digest, grown.digest]).count, 3)
        XCTAssertEqual(beside.digest, still.digest, "Bones that shape nothing here")
        XCTAssertEqual(beside.high, still.high)
    }

    /// Smoke rises from what the node graph of its source reads.
    func testSmokeNoticesWhatANodeGraphReads() throws {
        var scene = Scene()
        let coal = scene.add("Coal", .cube(size: .one), at: [0, 1, 0]), pot = scene.add("Pot", .cube(size: .one))
        let mesh = scene.doc.objects[pot]!.kind.meshData!.meshID
        func read(_ settings: [String: NodeValue]) {
            scene.doc.objects[pot]?.kind = .mesh(.init(meshID: mesh, geometryGraph: GraphSketch(
                nodes: [("Read", .objectInfo, ["object": .string(coal.uuidString), "asInstance": .bool(false)].merging(settings) { $1 }, nil), ("Out", .groupOutput, [:], nil)],
                links: ["Read.Geometry > Out.Geometry"]).graph()))
        }
        read([:])
        scene.emit(pot)
        func top() throws -> Double {
            var shapes = try VolumeShapes(VolumeSetup(scene.smoke, in: scene.doc))
            return try XCTUnwrap(shapes.frame(0).shapes.first?.points.map(\.y).max())
        }
        let before = try VolumeSetup(scene.smoke, in: scene.doc).digest(), low = try top()
        scene.doc.objects[coal]?.transform.translation.y = 2
        XCTAssertNotEqual(try VolumeSetup(scene.smoke, in: scene.doc).digest(), before)
        XCTAssertEqual(try top() - low, 8, accuracy: 1e-6, "One metre, in cells: 24 of them on 3 metres")

        // In its own space, the coal may stand anywhere, but its shape counts.
        read(["space": .string("original")])
        let own = try VolumeSetup(scene.smoke, in: scene.doc).digest(), still = try top()
        scene.doc.objects[coal]?.transform.translation = [7, 1, 0]
        XCTAssertEqual(try VolumeSetup(scene.smoke, in: scene.doc).digest(), own)
        XCTAssertEqual(try top(), still)
        let wide = MeshHandle.cube(size: [1, 2, 1])
        scene.doc.meshes[wide.meshID] = wide
        scene.doc.objects[coal]?.kind = .mesh(.init(meshID: wide.meshID))
        XCTAssertNotEqual(try VolumeSetup(scene.smoke, in: scene.doc).digest(), own)
    }

    /// Smoke leaves out meshes that it does not need. The ground is needed, or what stands on it would sink, and so would a hole that it cuts.
    func testSmokeKeepsTheGround() throws {
        var scene = Scene()
        let ground = scene.add("Ground", .cube(size: [6, 0.8, 6]))
        func stand(_ name: String, _ size: SIMD3<Double>, at place: SIMD3<Double> = .zero) -> ObjectID {
            let id = scene.add(name, .cube(size: size), at: place)
            scene.doc.objects[id]?.constraints = [ObjectConstraint(kind: .rule(.surface(.init(), on: ground)))]
            return id
        }
        let post = stand("Post", [0.4, 0.4, 0.4]), crate = stand("Crate", [0.3, 0.3, 0.3], at: [0.6, 0, 0.6])
        let wall = scene.add("Wall", .cube(size: [1, 1, 0.6]), at: [0, 1, 0], modifiers: [ModifierSpec(kind: .boolean(operation: .difference, targetObjectID: post))])
        scene.emit(wall)
        scene.emit(crate)
        func check(_ note: String) throws {
            let setup = try VolumeSetup(scene.smoke, in: scene.doc), packet = SceneEvaluator().evaluate(snapshot: scene.doc, frame: 0, quality: .full)
            var shapes = try VolumeShapes(setup)
            let found = try shapes.frame(0).shapes
            XCTAssertEqual(setup.sources, [wall, crate])
            for (id, shape) in zip(setup.sources, found) {
                let instance = try XCTUnwrap(packet.instances.first { $0.objectID == id }), mesh = try XCTUnwrap(packet.meshes[instance.contentKey]?.meshHandle)
                let world = try XCTUnwrap(packet.worldMatrices[id])
                // In cells: 24 of them on 3 metres, counted from the corner of the box.
                let shown = withExtendedLifetime(mesh) { mesh.vertices.map { (world.transformPoint(SIMD3($0.position.x, $0.position.y, $0.position.z)) - SIMD3(-1, 0, -1)) * 8 } }
                for p in shown { XCTAssertLessThan(shape.points.map { simd_distance($0, p) }.min() ?? .infinity, 1e-4, "\(note), \(scene.doc.objects[id]!.name)") }
                for p in shape.points { XCTAssertLessThan(shown.map { simd_distance($0, p) }.min() ?? .infinity, 1e-4, "\(note), \(scene.doc.objects[id]!.name)") }
            }
            XCTAssertGreaterThan(found[0].points.count, found[1].points.count, "The post must cut something, or this test shows nothing.")
        }
        try check("low ground")
        let digest = try VolumeSetup(scene.smoke, in: scene.doc).digest()
        let taller = MeshHandle.cube(size: [6, 1.2, 6])
        scene.doc.meshes[taller.meshID] = taller
        scene.doc.objects[ground]?.kind = .mesh(.init(meshID: taller.meshID))
        try check("higher ground")
        XCTAssertNotEqual(try VolumeSetup(scene.smoke, in: scene.doc).digest(), digest, "Finished smoke is out of date once the ground has another shape.")
    }

    func testSmokeRisesInTheWorldWhenTheBoxLiesOnItsSide() throws {
        // Local x points up.
        var scene = Scene(cells: 20, size: [2, 2, 2], turned: turn(90, about: [0, 0, 1])) { $0.openSides = [] }
        scene.emit(scene.add("Coal", .cube(size: [0.5, 0.3, 0.5]), at: [0, 0.9, 0]))
        let end = try gas(scene.bake(), 24)
        XCTAssertGreaterThan(end.middle.x, 0.35)
        XCTAssertEqual(end.middle.y, 0.5, accuracy: 0.02)
    }

    func testClosedSidesKeepSmokeAndOpenOnesLetItOut() throws {
        func left(_ open: Set<GasSettings.Side>) throws -> (start: Double, end: Double) {
            var scene = Scene(cells: 20, frames: 60, size: [1.5, 1.5, 1.5]) { $0.openSides = open; $0.buoyancy = 12 }
            scene.emit(scene.add("Coal", .cube(size: [0.6, 0.3, 0.6]), at: [0, 1.2, 0])) { $0.endFrame = 5 }
            let bake = try scene.bake()
            return (try gas(bake, 7).smoke, try gas(bake, 60).smoke)
        }
        let shut = try left([]), open = try left([.top])
        XCTAssertEqual(shut.end, shut.start, accuracy: shut.start * 0.25)
        XCTAssertLessThan(open.end, open.start * 0.6)
    }

    func testFireBurnsOnlyWithFuelAndHeat() throws {
        func flame(fuel: Double, heat: Double, burn: Double) throws -> Double {
            var scene = Scene(cells: 16, frames: 12) { $0.burn = burn }
            scene.emit(scene.add("Coal", .cube(size: [0.6, 0.4, 0.6]), at: [0, 0.4, 0])) { ($0.smoke, $0.fuel, $0.heat) = (0.2, fuel, heat) }
            return try gas(scene.bake(), 12).flame
        }
        XCTAssertGreaterThan(try flame(fuel: 8, heat: 6, burn: 3), 5)
        XCTAssertEqual(try flame(fuel: 0, heat: 6, burn: 3), 0)
        XCTAssertEqual(try flame(fuel: 8, heat: 0, burn: 3), 0)
        XCTAssertEqual(try flame(fuel: 8, heat: 6, burn: 0), 0)
    }

    func testRefusalsNameTheReason() throws {
        var scene = Scene(cells: 16, frames: 4)
        func refuses(_ text: String, _ doc: DocumentSnapshot, line: UInt = #line) {
            XCTAssertThrowsError(try VolumeRun.bake(scene.smoke, in: doc), line: line) { XCTAssertTrue($0.localizedDescription.contains(text), $0.localizedDescription, line: line) }
        }
        refuses("Pick a mesh as an emitter", scene.doc)
        let coal = scene.add("Coal", .cube(size: [0.5, 0.3, 0.5]), at: [0, 0.3, 0])
        scene.emit(coal)
        XCTAssertNoThrow(try scene.bake())

        // Scales multiply down a chain until nothing is left.
        var flat = scene
        let tiny = flat.add("Tiny", .cube(size: [1, 1, 1]))
        flat.doc.objects[tiny]!.transform.scale = [1e-4, 1e-4, 1e-4]
        flat.doc.objects[scene.smoke]!.transform.scale = [1e-4, 1e-4, 1e-4]
        flat.doc.objects[scene.smoke]!.parentID = tiny
        refuses("has no size at frame 0", flat.doc)
        var bad = scene.doc
        bad.objects[coal]!.kind = .empty
        refuses("‘Coal’ has no mesh", bad)
        bad = scene.doc
        bad.objects[coal] = nil
        bad.objects[scene.smoke]!.volume!.simulation!.emitters[0].name = "Coal"
        refuses("‘Coal’ is missing", bad)
        XCTAssertThrowsError(try VolumeRun.bake(coal, in: scene.doc))

        // The project is nearly full.
        XCTAssertThrowsError(try VolumeSolver(VolumeSetup(scene.smoke, in: scene.doc)).bake(inputs: String(repeating: "0", count: 64), limit: 3_000) { _ in }) {
            XCTAssertTrue($0.localizedDescription.contains("larger than the project has room for"), $0.localizedDescription)
        }
        let estimate = try XCTUnwrap(VolumeRun.estimate(of: scene.smoke, in: scene.doc))
        XCTAssertEqual(estimate.cellCount, 11 * 16 * 11)
        XCTAssertGreaterThanOrEqual(estimate.maximumBytes, try scene.bake().byteCount)
        XCTAssertTrue(estimate.surelyFits)
    }

    func testExtremeSettingsAndPlacesNeverTrap() throws {
        for sign in [1.0, -1] {
            var scene = Scene(cells: 12, frames: 6) {
                ($0.buoyancy, $0.weight, $0.swirl, $0.turbulence) = (1_000 * sign, -1_000 * sign, 10, 1_000)
                ($0.fade, $0.cooling, $0.burn, $0.openSides) = (0, 100, 100, sign > 0 ? [] : Set(GasSettings.Side.allCases))
            }
            scene.emit(scene.add("Coal", .cube(size: [0.5, 0.3, 0.5]), at: [0, 0.3, 0])) { ($0.smoke, $0.heat, $0.fuel, $0.speed) = (1_000, 1_000, 1_000, 100 * sign) }
            scene.emit(scene.add("Speck", .cube(size: [1e-4, 1e-4, 1e-4]), at: [0.01, 2, 0.01]))
            scene.emit(scene.add("Far", .cube(size: [1, 1, 1]), at: [1e9, -1e9, 0]))
            let runner = scene.add("Runner", .cube(size: [0.2, 2, 2]))
            scene.block(runner)
            scene.block(scene.add("Everything", try sheet(1e6), at: [0, 1.5, 0]))
            scene.play([track(.objectTranslation(runner), [(0, .vec3([-1e6, 1, 0])), (6, .vec3([1e6, 1, 0]))])])
            // A result or a message with a remedy, both are fine.
            do {
                let bake = try scene.bake()
                XCTAssertEqual(bake.frameCount, 7)
                for frame in 0..<7 { XCTAssertTrue(try gas(bake, frame).smoke.isFinite) }
            } catch { XCTAssertTrue(error.localizedDescription.contains("Lower the rise"), error.localizedDescription) }
        }
    }

    /// What all threads of this process have carried out so far. Unlike time, it does not grow when other programs slow the Mac down.
    private static func instructions() -> UInt64 {
        var usage = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        XCTAssertEqual(status, 0)
        return usage.ri_instructions
    }

    func testCancelStopsWithinHalfASecond() async throws {
        // As many cells as a project may have, without optimization.
        var scene = Scene(cells: 128, frames: 200, size: [2, 2, 2])
        scene.emit(scene.add("Coal", .cube(size: [1, 0.3, 1]), at: [0, 0.9, 0]))
        // About half a second of one fast core on an M4 Pro, which gets through 19.6 billion instructions of this solver per second.
        // Instructions are counted because time also grows with whatever else the Mac is doing.
        let halfASecond = 9.8e9
        for (threads, wait) in [(14, 400), (14, 1_500), (1, 900)] {
            let doc = scene.doc, smoke = scene.smoke
            let work = Task.detached { try VolumeRun.bake(smoke, in: doc, threads: threads) }
            try await Task.sleep(for: .milliseconds(wait))
            let clock = ContinuousClock.now, before = Self.instructions()
            work.cancel()
            let result = await work.result
            // The threads share the work. Whatever only one of them can do shows in the case with one thread.
            let worked = Double(Self.instructions() - before) / Double(threads)
            XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError, "\($0)") }
            XCTAssertLessThan(worked, halfASecond, "\(threads) threads, after \(wait) ms")
            // A cancel that only waits carries out nothing.
            XCTAssertLessThan(ContinuousClock.now - clock, .seconds(10), "\(threads) threads, after \(wait) ms")
        }
    }
}
