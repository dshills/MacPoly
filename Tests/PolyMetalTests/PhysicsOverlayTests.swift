import Metal
import PolyCore
import PolyEvaluation
import XCTest
import simd
@testable import PolyMetal

/// Set MACPOLY_PHYSICS_IMAGES to a folder to keep the pictures.
@MainActor
final class PhysicsOverlayTests: XCTestCase {
    private struct Stage {
        var snapshot: DocumentSnapshot
        let root: CollectionID
        init() {
            root = CollectionID()
            snapshot = DocumentSnapshot(rootCollectionID: root, collections: [root: CollectionNode(id: root, name: "Scene")])
        }
        @discardableResult
        mutating func add(_ name: String, _ mesh: MeshHandle, at place: SIMD3<Double> = .zero, turn: Quatd = .identity, scale: SIMD3<Double> = .one,
                          physics: ObjectPhysics? = nil, asset: GameAssetSpec? = nil) -> ObjectID {
            var object = SceneObject(name: name, collectionID: root, transform: Transform(translation: place, rotation: turn, scale: scale),
                                     kind: .mesh(MeshObjectData(meshID: mesh.meshID)))
            object.physics = physics
            object.gameAsset = asset
            snapshot.objects[object.id] = object
            snapshot.objectOrder.append(object.id)
            snapshot.collections[root]?.objectIDs.append(object.id)
            snapshot.meshes[mesh.meshID] = mesh
            return object.id
        }
        @discardableResult
        mutating func join(_ joint: PhysicsJoint) -> UUID {
            if snapshot.physics == nil { snapshot.physics = ScenePhysics() }
            snapshot.physics?.joints.append(joint)
            return joint.id
        }
        func packet(eye: SIMD3<Double> = [0, 0, 10], target: SIMD3<Double> = .zero, frame: Int = 0, clip: ClipID? = nil) -> RenderPacket {
            SceneEvaluator().evaluate(snapshot: snapshot, clipID: clip, frame: frame, cameraOverride: CameraOverride(
                position: eye, viewMatrix: CameraMath.lookAt(eye: eye, target: target, up: [0, 1, 0]),
                projection: .perspective(focalLengthMM: 50), aspectRatio: 1))
        }
    }

    private let light = ViewportBackdrop(top: [0.8, 0.82, 0.85], bottom: [0.6, 0.62, 0.65])
    private let dark = ViewportBackdrop(top: [0.05, 0.055, 0.065], bottom: [0.02, 0.022, 0.026])

    private func selection(_ ids: [ObjectID], mode: InteractionMode = .object) -> SelectionState {
        var state = SelectionState()
        state.selectedObjectIDs = ids
        state.activeObjectID = ids.last
        state.mode = mode
        return state
    }

    private func overlay(_ stage: Stage, _ packet: RenderPacket, _ chosen: [ObjectID] = [], joint: UUID? = nil, mode: InteractionMode = .object,
                         points: Double = 400, style: PhysicsOverlayStyle = .init()) -> PhysicsOverlayState? {
        PhysicsOverlayBuilder().overlay(of: stage.snapshot, packet: packet, selection: selection(chosen, mode: mode), selectedJoint: joint,
                                        view: PhysicsView(camera: packet.activeCamera, size: [points, points]), style: style)
    }

    /// The scene as the viewport draws it, with physics on top. `size` is in points, at two pixels each.
    private func draw(_ packet: RenderPacket, _ state: PhysicsOverlayState?, size points: Int = 400, backdrop: ViewportBackdrop? = nil,
                      name: String? = nil) throws -> [UInt8] {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let size = points * 2, offscreen = try OffscreenRenderer(device: device), encoder = offscreen.sceneEncoder
        func texture(_ format: MTLPixelFormat) throws -> any MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: size, height: size, mipmapped: false)
            d.storageMode = format == .depth32Float ? .private : .shared
            d.usage = [.renderTarget, .shaderRead]
            return try XCTUnwrap(device.makeTexture(descriptor: d))
        }
        let linear = try texture(.rgba16Float), depth = try texture(.depth32Float), screen = try texture(.bgra8Unorm)
        let command = try XCTUnwrap(offscreen.commandQueue.makeCommandBuffer())
        let setup = encoder.buildLightingAndFrame(packet: packet, width: size, height: size, shadingMode: .solid)
        _ = encoder.encodeScenePass(commandBuffer: command, packet: packet, frameUniforms: setup.frame, lights: setup.lights,
            colorTarget: linear, depthTarget: depth, shadowMap: nil, shadingMode: .solid, xRay: false, forRender: false,
            includeSelectionTint: false, backdrop: backdrop)
        encoder.encodeResolvePass(commandBuffer: command, linearSource: linear, outputTarget: screen, exposureStops: 0,
            transparentBackground: false, applyToneMap: true, encodeSRGB: true)
        if let state {
            PhysicsOverlayRenderer(cache: encoder.cache).encode(state, camera: packet.activeCamera, commandBuffer: command, color: screen,
                depth: depth, pixelsPerPoint: 2, halo: PhysicsOverlayStyle(backdrop: backdrop).halo)
        }
        command.commit()
        command.waitUntilCompleted()
        XCTAssertEqual(command.status, .completed)
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        screen.getBytes(&pixels, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
        if let name, let folder = ProcessInfo.processInfo.environment["MACPOLY_PHYSICS_IMAGES"] {
            var rgba = pixels
            for i in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(i, i + 2); rgba[i + 3] = 255 }
            try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: rgba, width: size, height: size, transparentBackground: false)
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        }
        return pixels
    }

    /// Pixels closer to one color than to another by a clear margin.
    private func count(_ pixels: [UInt8], like color: SIMD4<Float>, within: Float = 60) -> Int {
        let wanted = SIMD3(color.z, color.y, color.x) * 255
        return stride(from: 0, to: pixels.count, by: 4).count {
            simd_distance(SIMD3(Float(pixels[$0]), Float(pixels[$0 + 1]), Float(pixels[$0 + 2])), wanted) < within
        }
    }

    /// Every kind of joint between two blocks, in a row.
    private func gallery(limits: Bool) -> (stage: Stage, joints: [UUID], objects: [ObjectID]) {
        var stage = Stage(), ids = [UUID](), objects = [ObjectID]()
        for (i, kind) in PhysicsJoint.Kind.allCases.enumerated() {
            let x = Double(i % 3) * 3.2 - 3.2, y = i < 3 ? 1.7 : -1.7
            let a = stage.add("A\(i)", .cube(size: [0.7, 0.7, 0.7]), at: [x - 0.95, y, 0], physics: .init())
            let b = stage.add("B\(i)", .cube(size: [0.7, 0.7, 0.7]), at: [x + 0.95, y - 0.3, 0.2], physics: .init())
            let spans = kind == .spring || kind == .distance
            var joint = PhysicsJoint(name: kind.rawValue, kind: kind, first: a, second: b, position: spans ? [0.35, 0, 0] : [0.95, 0, 0],
                                     rotation: kind == .hinge ? Quatd(axis: [0, 0, 1], angleRadians: .pi / 2) : .identity,
                                     secondPosition: spans ? [-0.35, 0, 0] : nil)
            if limits {
                switch kind {
                case .hinge: (joint.lowerLimit, joint.upperLimit) = (-0.6, 1.4)
                case .ball: joint.upperLimit = 0.6
                case .slider: (joint.lowerLimit, joint.upperLimit) = (-0.5, 0.75)
                case .distance: (joint.lowerLimit, joint.upperLimit) = (0.8, 1.4)
                default: break
                }
            }
            ids.append(stage.join(joint))
            objects += [a, b]
        }
        return (stage, ids, objects)
    }

    // MARK: - Pictures

    func testEveryJointKindIsDrawnInDarkAndLight() throws {
        let (stage, ids, objects) = gallery(limits: true), packet = stage.packet(eye: [1.8, 2.6, 13.5])
        for (name, backdrop) in [("dark", dark), ("light", light)] {
            let style = PhysicsOverlayStyle(backdrop: backdrop)
            let faint = try draw(packet, overlay(stage, packet, points: 800, style: style), size: 800, backdrop: backdrop, name: "joints-faint-\(name)")
            let chosen = try draw(packet, overlay(stage, packet, objects, points: 800, style: style), size: 800, backdrop: backdrop, name: "joints-\(name)")
            XCTAssertGreaterThan(count(chosen, like: style.joint), count(faint, like: style.joint) + 4_000, name)
            XCTAssertGreaterThan(count(chosen, like: style.body), 1_000, name)
            for id in ids {
                let one = overlay(stage, packet, joint: id, points: 800, style: style)
                XCTAssertGreaterThan(try XCTUnwrap(one).symbols.count, 0)
            }
            var single = overlay(stage, packet, points: 800, style: style)
            single = PhysicsOverlayBuilder().overlay(of: stage.snapshot, packet: packet, selection: selection([objects[0]]), selectedJoint: ids[0],
                view: PhysicsView(camera: packet.activeCamera, size: [800, 800]), style: style)
            let marked = try draw(packet, single, size: 800, backdrop: backdrop, name: "joints-selected-\(name)")
            XCTAssertGreaterThan(count(marked, like: style.selected), 1_000, name)
        }
    }

    func testEveryShapeIsDrawnInDarkAndLight() throws {
        var stage = Stage(), objects = [ObjectID]()
        let asset = GameAssetSpec(collisions: [CollisionShape(geometry: .box(size: [1, 0.3, 0.5]), transform: Transform(translation: [0, -0.4, 0])),
                                               CollisionShape(geometry: .sphere(radius: 0.4), transform: Transform(translation: [0, 0.3, 0]))])
        let vase = MeshHandle.cone(radiusBottom: 0.6, radiusTop: 0.25, height: 1.2)
        let list: [(MeshHandle, ObjectPhysics.Shape, ObjectPhysics.Kind, SIMD3<Double>)] = [
            (vase, .box, .rigid, .one), (.uvSphere(radius: 0.6), .sphere, .rigid, .one), (.cylinder(radius: 0.3, height: 1.2), .capsule, .rigid, .one),
            (.cylinder(radius: 0.4, height: 1.2), .cylinder, .rigid, [1, 1, 1]), (.torus(majorRadius: 0.5, minorRadius: 0.18), .hull, .rigid, .one),
            (.uvSphere(radius: 0.5), .gameAsset, .rigid, .one), (.torus(majorRadius: 0.5, minorRadius: 0.18), .automatic, .obstacle, .one),
            (vase, .box, .obstacle, [1.3, 0.7, 1]), (.cube(size: .one), .hull, .obstacle, .one)]
        for (i, item) in list.enumerated() {
            objects.append(stage.add(item.1.rawValue, item.0, at: [Double(i % 3) * 2 - 2, 2 - Double(i / 3) * 2, 0],
                                     turn: Quatd(axis: [0.2, 1, 0.1], angleRadians: 0.5), scale: item.3,
                                     physics: .init(kind: item.2, shape: item.1), asset: item.1 == .gameAsset ? asset : nil))
        }
        let packet = stage.packet(eye: [2, 3, 11])
        for (name, backdrop) in [("dark", dark), ("light", light)] {
            let style = PhysicsOverlayStyle(backdrop: backdrop), state = try XCTUnwrap(overlay(stage, packet, objects, points: 800, style: style))
            XCTAssertEqual(state.shapes.count, 9)
            let shown = try draw(packet, state, size: 800, backdrop: backdrop, name: "shapes-\(name)")
            XCTAssertGreaterThan(count(shown, like: style.body), 5_000, name)
            XCTAssertGreaterThan(count(shown, like: style.obstacle), 1_500, name)
        }
    }

    func testPinsStandOnTheClothInObjectAndEditMode() throws {
        var stage = Stage()
        let sheet = MeshHandle.uvSphere(radius: 1, segments: 16, rings: 8), ids = sheet.vertices.map(\.id).sorted()
        var fabric = PhysicsFabric()
        fabric.pinnedVertexIDs = Array(ids.prefix(20))
        let cloth = stage.add("Cloth", sheet, scale: [2, 1, 1], physics: .init(kind: .cloth, fabric: fabric))
        let packet = stage.packet(eye: [2, 2, 7])
        for mode in [InteractionMode.object, .edit] {
            let state = try XCTUnwrap(overlay(stage, packet, [cloth], mode: mode))
            XCTAssertEqual(state.pins.count, 20 * 4)
            let first = try XCTUnwrap(sheet.findVertex(id: ids[0])).position
            XCTAssertTrue(state.pins.contains { simd_distance($0.a, SIMD3(first.x * 2, first.y, first.z)) < 1e-6 })
        }
        XCTAssertNil(overlay(stage, packet), "Only while the cloth is selected")
        XCTAssertNil(overlay(stage, packet, [cloth], mode: .sculpt))
        let shown = try draw(packet, overlay(stage, packet, [cloth]), backdrop: dark, name: "pins")
        XCTAssertGreaterThan(count(shown, like: PhysicsOverlayStyle().pin), 300)

        // A pin for every point would hide a dense sheet.
        var many = PhysicsOverlayState()
        many.addPins(.init(repeating: .zero, count: 100_000), view: PhysicsView(camera: packet.activeCamera, size: [400, 400]), style: .init())
        XCTAssertLessThanOrEqual(many.pins.count, PhysicsOverlayState.pinLimit * 4)
    }

    // MARK: - Depth

    func testCoveredLinesAreFaintAndJointsAreNot() throws {
        var stage = Stage()
        let inner = stage.add("Inner", .cube(size: [0.5, 0.5, 0.5]), physics: .init(shape: .box)), packet = stage.packet()
        let open = try draw(packet, overlay(stage, packet, [inner]))
        stage.add("Cover", .cube(size: [4, 4, 0.1]), at: [0, 0, 3])
        let covered = stage.packet(), hidden = try draw(covered, overlay(stage, covered, [inner])), style = PhysicsOverlayStyle()
        XCTAssertGreaterThan(count(open, like: style.body), 200)
        // Only where the ends of three faint lines meet.
        XCTAssertLessThan(count(hidden, like: style.body), count(open, like: style.body) / 10)
        XCTAssertNotEqual(hidden, try draw(covered, nil), "Still visible, faintly")
        let id = stage.join(.init(name: "Lock", kind: .fixed, first: inner))
        XCTAssertGreaterThan(count(try draw(covered, overlay(stage, covered, [inner], joint: id)), like: style.selected), 300)
    }

    /// Lines that run past the camera are cut off, not thrown across the picture.
    func testLinesBehindTheCameraAreCut() throws {
        let stage = Stage(), packet = stage.packet(), style = PhysicsOverlayStyle()
        var state = PhysicsOverlayState()
        state.symbols = [.init(a: [0, 0, 5], b: [0, 0.5, 40], color: style.joint, width: 3, isRound: false),
                         .init(a: [0, 0, 20], b: [9, 0, 30], color: style.joint, width: 3, isRound: true)]
        let shown = try draw(packet, state), empty = try draw(packet, nil), size = 800
        let changed = stride(from: 0, to: shown.count, by: 4).filter { shown[$0..<$0 + 3] != empty[$0..<$0 + 3] }.map { $0 / 4 }
        XCTAssertFalse(changed.isEmpty)
        XCTAssertTrue(changed.allSatisfy { abs($0 % size - size / 2) <= 4 && $0 / size <= size / 2 + 4 }, "One line, straight up")
    }

    // MARK: - Symbols

    private func symbol(_ stage: Stage, _ packet: RenderPacket, _ id: UUID, points: Double = 400) throws -> PhysicsJointSymbol {
        let view = PhysicsView(camera: packet.activeCamera, size: [points, points])
        return try XCTUnwrap(PhysicsOverlayBuilder().symbols(of: stage.snapshot, packet: packet, selection: selection([]), selectedJoint: id, view: view,
                                                            style: .init()).first { $0.id == id })
    }

    func testSymbolsKeepTheirSizeOnScreen() throws {
        var stage = Stage()
        let block = stage.add("Block", .cube(size: [0.1, 0.1, 0.1]))
        let ids = [PhysicsJoint.Kind.hinge, .ball, .slider, .fixed].map { stage.join(.init(name: $0.rawValue, kind: $0, first: block)) }
        for id in ids {
            let spans = try [4.0, 40, 400].map { distance -> Double in
                let packet = stage.packet(eye: [0, 0, distance]), view = PhysicsView(camera: packet.activeCamera, size: [400, 400])
                let points = try symbol(stage, packet, id).strokes.flatMap { [$0.a, $0.b] }.compactMap(view.screen)
                return points.map { simd_distance($0, [200, 200]) }.max() ?? 0
            }
            XCTAssertGreaterThan(spans[0], 15)
            XCTAssertEqual(spans[1], spans[0], accuracy: 3)
            XCTAssertEqual(spans[2], spans[1], accuracy: 1)
        }
    }

    /// Stops stand where the block ends in the world, whatever the zoom, and follow the scale only for the place of the joint.
    func testLimitsAreDrawnAtTheirRealPlace() throws {
        var stage = Stage()
        let block = stage.add("Block", .cube(), scale: [2, 2, 2])
        let slider = stage.join(.init(name: "Slider", kind: .slider, first: block, position: [1, 0, 0], lowerLimit: -1, upperLimit: 3))
        let rod = stage.join(.init(name: "Rod", kind: .distance, first: block, second: stage.add("Far", .cube(size: [0.1, 0.1, 0.1]), at: [0, 6, 0]),
                                   lowerLimit: 2, upperLimit: 8))
        let packet = stage.packet(eye: [0, 3, 30])
        let stops = try symbol(stage, packet, slider).strokes.map { ($0.a + $0.b) / 2 }
        for x in [1.0, 5] { XCTAssertTrue(stops.contains { abs($0.x - x) < 1e-9 }, "\(x)") }
        let bars = try symbol(stage, packet, rod).strokes.map { ($0.a + $0.b) / 2 }
        for y in [2.0, 8] { XCTAssertTrue(bars.contains { simd_distance($0, [0, y, 0]) < 1e-9 }, "\(y)") }
    }

    func testAJointConnectsToBothObjectsOrToTheWorld() throws {
        var stage = Stage()
        let a = stage.add("A", .cube(size: .one), at: [-2, 0, 0]), b = stage.add("B", .cube(size: .one), at: [2, 1, 0])
        let id = stage.join(.init(name: "Ball", kind: .ball, first: a, second: b, position: [2, 0, 0])), packet = stage.packet()
        let ends = try symbol(stage, packet, id).strokes.map(\.b)
        for end in [SIMD3(-2.0, 0, 0), [2, 1, 0]] { XCTAssertTrue(ends.contains { simd_distance($0, end) < 1e-6 }) }
        let alone = stage.join(.init(name: "World", kind: .ball, first: a, position: [2, 0, 0]))
        XCTAssertGreaterThan(try symbol(stage, packet, alone).strokes.count, try symbol(stage, packet, id).strokes.count, "The sign for solid ground")
    }

    // MARK: - Clicking

    func testClicksFindTheClosestJoint() throws {
        let (stage, ids, objects) = gallery(limits: true), packet = stage.packet(eye: [0, 0, 13]), size = SIMD2(800.0, 800)
        let view = PhysicsView(camera: packet.activeCamera, size: size)
        for chosen in [[], objects] {
            let symbols = PhysicsOverlayBuilder().symbols(of: stage.snapshot, packet: packet, selection: selection(chosen), view: view, style: .init())
            XCTAssertEqual(Set(symbols.map(\.id)), Set(ids))
            for item in symbols {
                let middle = try XCTUnwrap(view.screen(item.position))
                XCTAssertEqual(PhysicsJointSymbol.pick(symbols, at: middle, view: view), item.id)
                XCTAssertEqual(PhysicsJointSymbol.pick(symbols, at: middle + [8, -8], view: view), item.id)
            }
            XCTAssertNil(PhysicsJointSymbol.pick(symbols, at: [3, 3], view: view))
        }
        // The line to an object only points at it. A click there means the object.
        let ball = try XCTUnwrap(stage.snapshot.physics?.joints.first { $0.kind == .ball })
        let middle = try XCTUnwrap(view.screen(packet.worldMatrices[ball.first]!.transformPoint(.zero)))
        let symbols = PhysicsOverlayBuilder().symbols(of: stage.snapshot, packet: packet, selection: selection(objects), view: view, style: .init())
        XCTAssertNil(PhysicsJointSymbol.pick(symbols, at: middle, view: view))
        // A spring can be taken anywhere along it.
        let spring = try XCTUnwrap(stage.snapshot.physics?.joints.first { $0.kind == .spring }), other = try XCTUnwrap(spring.second)
        let from = try XCTUnwrap(symbols.first { $0.id == spring.id }).position, to = packet.worldMatrices[other]!.transformPoint([-0.35, 0, 0])
        XCTAssertEqual(PhysicsJointSymbol.pick(symbols, at: try XCTUnwrap(view.screen(simd_mix(from, to, .init(repeating: 0.5)))), view: view), spring.id)
    }

    /// Both ends of a spring can be held, also one that is fixed to the world.
    func testClicksTellTheTwoEndsApart() throws {
        var stage = Stage()
        let a = stage.add("A", .cube(size: .one), at: [-2, 0, 0]), b = stage.add("B", .cube(size: .one), at: [2, 0, 0], scale: [2, 1, 1])
        let id = stage.join(.init(name: "Spring", kind: .spring, first: a, second: b, position: [0.5, 0, 0], secondPosition: [-0.5, 0.5, 0]))
        let packet = stage.packet(), view = PhysicsView(camera: packet.activeCamera, size: [400, 400]), item = try symbol(stage, packet, id)
        let near = try XCTUnwrap(view.screen([-1.5, 0, 0])), far = try XCTUnwrap(view.screen([1, 0.5, 0]))
        XCTAssertLessThan(simd_distance(try XCTUnwrap(item.end), [1, 0.5, 0]), 1e-9, "In the second object's space, with its scale")
        XCTAssertTrue(item.isOnEnd(far, view: view))
        for other in [near, (near + far) / 2, far + [40, 0]] { XCTAssertFalse(item.isOnEnd(other, view: view)) }
        let rope = stage.join(.init(name: "Rope", kind: .distance, first: a, secondPosition: [0, 3, 0]))
        XCTAssertEqual(try symbol(stage, stage.packet(), rope).end, [0, 3, 0])
        let slack = stage.join(.init(name: "Slack", kind: .spring, first: a, position: [0, 1, 0]))
        XCTAssertEqual(try symbol(stage, stage.packet(), slack).end, [-2, 1, 0], "Where it starts")
        let bolt = stage.join(.init(name: "Bolt", kind: .fixed, first: a, second: b))
        XCTAssertNil(try symbol(stage, stage.packet(), bolt).end)
    }

    /// Of two joints in one place on screen, the nearer one is taken.
    func testTheNearerOfTwoJointsWins() throws {
        var stage = Stage()
        let block = stage.add("Block", .cube(size: .one))
        let far = stage.join(.init(name: "Far", kind: .ball, first: block, position: [0, 0, -3]))
        let near = stage.join(.init(name: "Near", kind: .ball, first: block, position: [0, 0, 3]))
        let packet = stage.packet(), view = PhysicsView(camera: packet.activeCamera, size: [400, 400])
        let symbols = PhysicsOverlayBuilder().symbols(of: stage.snapshot, packet: packet, selection: selection([block]), view: view, style: .init())
        XCTAssertEqual(PhysicsJointSymbol.pick(symbols, at: [200, 200], view: view), near)
        XCTAssertEqual(PhysicsJointSymbol.pick(symbols.filter { $0.id == far }, at: [200, 200], view: view), far)
    }

    // MARK: - Following the scene

    func testShapesAndJointsFollowTheEvaluatedPose() throws {
        var stage = Stage()
        let block = stage.add("Block", .cube(size: .one), physics: .init(shape: .sphere))
        let id = stage.join(.init(name: "Ball", kind: .ball, first: block, position: [0, 1, 0]))
        func key(_ frame: Int, _ x: Double) -> Keyframe { Keyframe(tick: TimeClock.frameToTicks(frame: frame, fps: 24), value: .vec3([x, 0, 0]), interpolation: .linear) }
        let track = AnimationTrack(target: .objectTranslation(block), keyframes: [key(0, 0), key(24, 4)])
        let clip = AnimationClip(name: "Slide", endFrame: 24, tracks: [track])
        stage.snapshot.clips[clip.id] = clip
        let builder = PhysicsOverlayBuilder()
        var lines: PhysicsOverlayState.Lines?
        for (frame, x) in [(0, 0.0), (12, 2), (24, 4)] {
            let packet = stage.packet(frame: frame, clip: clip.id), view = PhysicsView(camera: packet.activeCamera, size: [400, 400])
            let state = try XCTUnwrap(builder.overlay(of: stage.snapshot, packet: packet, selection: selection([block]), selectedJoint: id, view: view, style: .init()))
            XCTAssertEqual(state.shapes[0].place.columns.3.x, x, accuracy: 1e-6)
            let symbol = try XCTUnwrap(builder.symbols(of: stage.snapshot, packet: packet, selection: selection([block]), view: view, style: .init()).first)
            XCTAssertLessThan(simd_distance(symbol.position, [x, 1, 0]), 1e-6)
            // The same lines move, so a playing scene uploads nothing.
            if let lines { XCTAssertTrue(lines === state.shapes[0].lines) }
            lines = state.shapes[0].lines
        }
    }

    /// The outline of a large mesh is made in the background, and the canvas is told when it is there.
    func testLargeMeshesDoNotHoldUpTheCanvas() async throws {
        var stage = Stage()
        let ball = stage.add("Ball", .uvSphere(radius: 1, segments: 128, rings: 64), physics: .init(shape: .hull)), packet = stage.packet()
        let builder = PhysicsOverlayBuilder(), view = PhysicsView(camera: packet.activeCamera, size: [400, 400]), ready = expectation(description: "Outline")
        builder.onReady = { ready.fulfill() }
        XCTAssertNil(builder.overlay(of: stage.snapshot, packet: packet, selection: selection([ball]), view: view, style: .init()))
        await fulfillment(of: [ready], timeout: 20)
        let state = try XCTUnwrap(builder.overlay(of: stage.snapshot, packet: packet, selection: selection([ball]), view: view, style: .init()))
        XCTAssertFalse(state.shapes[0].lines.isEmpty)
    }

    func testHiddenAndSwitchedOffPartsStayAway() throws {
        var stage = Stage()
        let a = stage.add("A", .cube(size: .one), physics: .init(isEnabled: false)), b = stage.add("B", .cube(size: .one), at: [2, 0, 0], physics: .init())
        stage.join(.init(name: "Hinge", kind: .hinge, first: b, second: a))
        XCTAssertTrue(try XCTUnwrap(overlay(stage, stage.packet(), [a])).shapes.isEmpty, "Takes no part")
        stage.snapshot.objects[b]?.viewportVisible = false
        XCTAssertNil(overlay(stage, stage.packet(), [a, b]))
    }

    func testCollisionForGameEnginesShowsWithoutPhysics() throws {
        var stage = Stage()
        let block = stage.add("Block", .cube(size: .one)), corners: [SIMD3<Double>] = [[0, 0, 0], [1, 0, 0], [0, 1, 0], [0, 0, 1]]
        stage.snapshot.objects[block]?.gameAsset = GameAssetSpec(collisions: [.init(geometry: .fittedHull(points: corners))])
        let shown = try XCTUnwrap(overlay(stage, stage.packet(), [block])).shapes
        XCTAssertEqual(shown.count, 1)
        XCTAssertEqual(shown[0].lines.points.count, 12, "the six edges of the hull")
        XCTAssertNil(overlay(stage, stage.packet(), []))
    }

    // MARK: - UI-07

    func testRendersPreviewsAndBoundsNeverChange() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let (marked, ids, objects) = gallery(limits: true)
        var plain = marked
        plain.snapshot.physics = nil
        for id in plain.snapshot.objects.keys { plain.snapshot.objects[id]?.physics = nil }
        let before = plain.packet(eye: [2, 3, 13]), after = marked.packet(eye: [2, 3, 13])
        XCTAssertEqual(before.sceneBounds, after.sceneBounds)
        XCTAssertEqual(before.stats.visibleTriangleCount, after.stats.visibleTriangleCount)

        let offscreen = try OffscreenRenderer(device: device)
        for mode in [ShadingMode.solid, .materialPreview, .sceneLit] {
            for final in [true, false] {
                XCTAssertEqual(try offscreen.renderRGBA8SRGB(packet: before, width: 128, height: 128, shadingMode: mode, forRender: final),
                               try offscreen.renderRGBA8SRGB(packet: after, width: 128, height: 128, shadingMode: mode, forRender: final))
            }
        }
        if MetalPathTracer.isSupported(device: device) {
            let tracer = try MetalPathTracer(device: device), settings = PathTracerSettings(samplesPerPixel: 2)
            XCTAssertEqual(try tracer.renderFrame(packet: before, width: 64, height: 64, settings: settings).rgba8SRGBBytes,
                           try tracer.renderFrame(packet: after, width: 64, height: 64, settings: settings).rgba8SRGBBytes)
        }

        let viewport = MetalViewportRenderer(device: device)
        viewport.overlayContext.physics = overlay(marked, after, objects, joint: ids[0])
        XCTAssertNotNil(viewport.visiblePhysics)
        viewport.overlayContext.options.showPhysics = false
        XCTAssertNil(viewport.visiblePhysics)
        viewport.overlayContext.options.showPhysics = true
        XCTAssertEqual(try viewport.renderCameraPreviewRGBA8(packet: before, width: 128, height: 128),
                       try viewport.renderCameraPreviewRGBA8(packet: after, width: 128, height: 128))
        viewport.isShotPreview = true
        XCTAssertNil(viewport.visiblePhysics, "A shot shows what the camera records")
        XCTAssertFalse(OverlayOptions.none.showPhysics)
    }

    /// Set MACPOLY_PHYSICS_TIMES to print what the canvas pays for each frame.
    func testTimes() throws {
        guard ProcessInfo.processInfo.environment["MACPOLY_PHYSICS_TIMES"] != nil else { throw XCTSkip("Only on request") }
        for count in [0, 10, 500] {
            var stage = Stage(), ids = [ObjectID]()
            for i in 0..<max(count, 500) {
                ids.append(stage.add("\(i)", .cube(size: .one), at: [Double(i % 25) * 2, Double(i / 25) * 2, 0], physics: i < count ? .init() : nil))
                if i > 0, i < count { stage.join(.init(name: "\(i)", kind: .allCases[i % 6], first: ids[i], second: ids[i - 1])) }
            }
            let packet = stage.packet(eye: [25, 20, 90], target: [25, 20, 0]), view = PhysicsView(camera: packet.activeCamera, size: [1200, 900])
            let builder = PhysicsOverlayBuilder(), chosen = selection(ids)
            _ = builder.overlay(of: stage.snapshot, packet: packet, selection: chosen, view: view, style: .init())
            let clock = ContinuousClock(), time = clock.measure {
                for _ in 0..<20 { _ = builder.overlay(of: stage.snapshot, packet: packet, selection: chosen, view: view, style: .init()) }
            }
            print("PHYSICS TIME \(count) of \(ids.count) selected objects: \(time / 20) a frame")
        }
    }

    func testASceneWithoutPhysicsHasNothingToDraw() {
        var stage = Stage()
        let block = stage.add("Block", .cube(size: .one)), packet = stage.packet()
        XCTAssertNil(overlay(stage, packet, [block]))
        XCTAssertNil(ViewportOverlayContext().physics)
        stage.snapshot.physics = ScenePhysics()
        XCTAssertNil(overlay(stage, packet, [block]), "World settings alone show nothing")
    }
}
