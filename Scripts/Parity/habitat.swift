// P16 • A gust on Copper Hill. Rehearse an edit, preserve the original and publish a new shot.
import Foundation
import PolyCore
import PolyEvaluation
import PolyJobs
import PolyStorage
import PolyGeometry
import simd

private typealias V = SIMD3<Double>
private let last = 47
private let hero = 20
private let clock = SimulationBakeOptions(fps: 24, substeps: 3)
private struct Failure: Error, CustomStringConvertible {
    var description: String
    init(_ text: String) { description = text }
}

private func write<T: Encodable>(_ value: T, to url: URL) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    try encoder.encode(value).write(to: url, options: .atomic)
}

private struct Hill {
    var scene: DocumentSnapshot
    mutating func color(_ name: String, _ rgb: V) -> MaterialID {
        let mat = MaterialResource(name: name, baseColorFactor: SIMD4(rgb, 1), metallicFactor: 0,
                                   roughnessFactor: 0.98, doubleSided: true)
        scene.materials[mat.id] = mat
        return mat.id
    }

    @discardableResult
    mutating func part(_ name: String, _ mesh: MeshHandle, _ materials: [MaterialID],
                       at point: V = .zero, graph: GeometryNodeGraph? = nil, hidden: Bool = false) -> ObjectID {
        let root = scene.rootCollectionID
        let data = MeshObjectData(meshID: mesh.meshID, materialSlots: materials, geometryGraph: graph)
        let object = SceneObject(name: name, collectionID: root, childOrder: scene.objectOrder.count,
            transform: .init(translation: point), viewportVisible: !hidden, renderVisible: !hidden, kind: .mesh(data))
        scene.meshes[mesh.meshID] = mesh
        scene.meshNames[mesh.meshID] = name
        scene.objects[object.id] = object
        scene.objectOrder.append(object.id)
        scene.collections[root]?.objectIDs.append(object.id)
        return object.id
    }

    mutating func oval(_ name: String, _ size: V, _ position: V, _ mat: MaterialID) throws {
        let raw = MeshHandle.uvSphere(segments: 48, rings: 24)
        let points = raw.vertices.map { V(pgVec3d: $0.position) * size }
        let round = try raw.rebuildingWithPositions(points).get()
        let smooth = try round.setFaceAttributes(faceIDs: round.faces.map(\.id), smooth: true).get().mesh
        part(name, smooth, [mat], at: position)
    }

    mutating func landscape() throws {
        let grass = color("Thyme", [0.175, 0.307, 0.104])
        let fir = color("Needles", [0.73, 0.72, 0.81])
        let ochre = color("Honey", [1, 0.52, 0.059])
        let foam = color("Cloud", [0.998, 0.932, 0.828])
        let distant = color("Distant blue", [0.086, 0.368, 0.337])
        try oval("Rise", [12, 0.44, 10], [0,-0.615,0], grass)
        for (i, x) in [-5.8, -2.3, 2.7, 5.8].enumerated() {
            try oval("High pastures", [3.9, [3.15,2.47,2.36,3.32][i],2.7], [x,-0.35,-10.7], distant)
        }
        try oval("Harvest sun", [0.81,0.81,0.13], [2.65,3.95,-12.8], ochre)
        for (x, y) in [(-7.03,3.41), (-4.64,3.64), (3.49,3.17)] {
            for j in -1...1 {
                let h = j == 0 ? 0.33 : 0.205
                try oval("Cirrus", [0.55,h,0.24], [x+0.453*Double(j),y+h,-11.63], foam)
            }
        }

        // A low saddle keeps the line of sight clear around the ears.
        var points = [V](), indices = [UInt32]()
        for row in 0...12 {
            for col in 0...24 {
                let x = Double(col-12) * 0.61, t = Double(row) * 0.5
                let rise = 0.58 * (1 - exp(-x*x/16)) + 0.043*t
                let y = -0.24 + rise + 0.19*sin(x*1.64+t*0.65)
                points.append([x,y,-2.56-t])
                if row == 0 || col == 0 { continue }
                let n = UInt32(points.count-1)
                indices += [n-26, n-25, n, n-26, n, n-1]
            }
        }
        let ground = try MeshHandle.buildFromRaw(positions: points,
            faceCornerCounts: Array(repeating: 3, count: indices.count/3), faceVertexIndices: indices,
            faceMaterialSlots: Array(repeating: 1, count: indices.count/3)).get().mesh
        var graph = GeometryNodeGraph.makeForestPreset(seed: 649, count: 112, coverage: 1)
        var palette = GeometryFieldProgram.scatter(seed: 243, coverage: 1)
        try palette.editSocket(id: "low", label: "Deep spruce", value: .color([0.006,0.119,0.121,1]))
        try palette.editSocket(id: "high", label: "Sage", value: .color([0.104,0.402,0.224,1]))
        palette.nodes += [
            .init("copper", .constant, value: .color([0.962,0.278,0.019,1])),
            .init("honey", .constant, value: .color([0.995,0.612,0.052,1])),
            .init("first", .constant, value: .float(0.185)), .init("second", .constant, value: .float(0.085)),
            .init("warm", .lessThan, inputs: ["a":"noise","b":"first"]),
            .init("hot", .lessThan, inputs: ["a":"noise","b":"second"]),
            .init("maple", .select, inputs: ["condition":"hot","a":"copper","b":"honey"]),
            .init("canopy", .select, inputs: ["condition":"warm","a":"maple","b":"tint"])
        ]
        palette.outputs["color"] = "canopy"
        for i in graph.nodes.indices {
            if graph.nodes[i].kind == .instanceOnPoints {
                graph.nodes[i].fields = palette
                graph.nodes[i].parameters["minScale"] = .float(0.62)
                graph.nodes[i].parameters["maxScale"] = .float(1.205)
                graph.nodes[i].parameters["alignNormal"] = .bool(false)
            }
        }
        try graph.validateForEvaluation()
        part("Copper Hill", ground, [fir,grass], graph: graph)
    }

    // Double the shared silhouette once. The seed, host geometry and sockets stay unchanged.
    static func prototype(_ draft: DocumentSnapshot) throws -> DocumentCommand {
        guard let hill = draft.objects.values.first(where: { $0.name == "Copper Hill" }),
              var graph = hill.kind.meshData?.geometryGraph,
              let tree = graph.nodes.first(where: { $0.name == "Tree" }),
              let crown = graph.nodes.first(where: { $0.name == "Crown height" }),
              let cone = graph.nodes.firstIndex(where: { $0.kind == .primitiveCone }) else {
            throw Failure("Missing forest graph.")
        }
        graph.nodes[cone].parameters["radius"] = .float(0.47)
        let tip = GeometryNode(name: "Leader", kind: .transform, canvasPosition: [550,670],
            parameters: ["scale":.vec3([0.76,0.78,0.76]), "translation":.vec3([0,0.716,0])])
        let branches = GeometryNode(name: "Boughs", kind: .joinGeometry, canvasPosition: [820,510])
        graph.links.removeAll { $0.toNodeID == tree.id && $0.fromNodeID == crown.id }
        for (a,b,input) in [(crown,tip,"Geometry"), (crown,branches,"GeometryA"),
                            (tip,branches,"GeometryB"), (branches,tree,"GeometryB")] {
            graph.links.append(NodeLink(fromNodeID: a.id, fromSocket: "Geometry", toNodeID: b.id, toSocket: input))
        }
        for i in graph.nodes.indices where graph.nodes[i].canvasPosition.x >= 560 {
            graph.nodes[i].canvasPosition.x += 535
        }
        graph.nodes += [tip, branches]
        try graph.validateForEvaluation()
        return .setGeometryGraph(objectID: hill.id, graph: graph)
    }

    mutating func rig() throws {
        guard let id = scene.objectOrder.first(where: {
            scene.objects[$0]?.name == "Paw" && (scene.objects[$0]?.transform.translation.x ?? 0) > 0
        }), var data = scene.objects[id]?.kind.meshData, let mesh = scene.meshes[data.meshID],
              let center = scene.objects[id]?.transform.translation else { throw Failure("Right paw missing.") }
        let pivot = V(0.676,0.81,0.817)
        let shoulder = JointNode(name: "Swing", restLocalTransform: .init(translation: pivot), boneLength: 0.32)
        let hand = JointNode(name: "Wave", parentJointID: shoulder.id,
            restLocalTransform: .init(translation: center-pivot), boneLength: 0.26)
        var rig = SkeletonResource(name: "Hazel • greeting", joints: [shoulder, hand], rigAuthoring: .init(mode: .pose))
        rig.recomputeInverseBindMatrices()
        scene.skeletons[rig.id] = rig
        let weights = mesh.vertices.map { ($0.id, VertexSkinInfluence(jointIndices: [1,0,0,0])) }
        data.skinBinding = MeshSkinBinding(skeletonID: rig.id, vertexWeights: Dictionary(uniqueKeysWithValues: weights))
        scene.objects[id]?.kind = .mesh(data)
        scene.objects[id]?.name = "Waving paw"
        part("Paw collider", .uvSphere(radius: 0.233, segments: 12, rings: 8),
             data.materialSlots.compactMap { $0 }, at: center, hidden: true)

        func track(_ joint: JointNode, _ axis: V, _ angles: [(Int,Double)]) -> AnimationTrack {
            .init(target: .jointRotation(rig.id,joint.id), keyframes: angles.map { f, angle in
                Keyframe(tick: TimeClock.frameToTicks(frame: f,fps: 24), value: .quat(Quatd(axis: axis,angleDegrees: angle)))
            })
        }
        let swing = track(shoulder, [0,1,0], [(0,0),(8,0),(16,-45),(20,-56),(28,-32),(33,-47),(44,0),(48,0)])
        let roll = track(hand, [0,0,1], [(0,0),(8,8),(15,40),(21,7),(28,48),(33,10),(38,23),(48,0)])
        var clip = AnimationClip(name: "A gust on Copper Hill", fps: 24, startFrame: 0, endFrame: last, terminalKeyFrame: 48)
        scene.clips.removeAll()
        var layers = [ActionLayer]()
        for (name, curve, mix) in [("Reach",swing,ActionMix.replace), ("Greeting",roll,.add)] {
            let source = AnimationClip(name: name, fps: 24, startFrame: 0, endFrame: last, terminalKeyFrame: 48, tracks: [curve])
            scene.clips[source.id] = source
            layers.append(.init(name: name, strips: [.init(clip: source,mix: mix)]))
        }
        clip.action = .init(layers: layers)
        scene.clips[clip.id] = clip
        scene.renderSettings.activeClipID = clip.id
    }

    static func extendReach(_ draft: DocumentSnapshot) throws -> DocumentCommand {
        guard var rig = draft.skeletons.values.first, rig.joints.count == 2 else { throw Failure("Lost rig.") }
        // Move only the shoulder. Keep the hand's rest-world origin and refresh both inverse binds.
        rig.joints[0].restLocalTransform.translation.x -= 0.218
        rig.joints[1].restLocalTransform.translation.x += 0.218
        rig.recomputeInverseBindMatrices()
        try rig.validateRig()
        return .updateSkeleton(skeleton: rig)
    }

    mutating func scarf() throws {
        guard let silk = scene.materials.values.first(where: { $0.name == "Peacock" })?.id,
              let gold = scene.materials.values.first(where: { $0.name == "Golden thread" })?.id else {
            throw Failure("Missing scarf materials.")
        }
        let teal = color("Lagoon", [0.008,0.525,0.488])
        var points = [V](), indices = [UInt32](), slots = [UInt32]()
        for i in 0...20 {
            let t = Double(i)/20
            for j in 0...6 {
                let s = Double(j)/6
                points.append([0.506+0.906*t, 0.795+(s-0.5)*(0.128+0.175*t)-0.165*t,
                               1.381+0.041*sin(t * .pi*2)+0.007*cos(2 * .pi*s)])
                guard i > 0, j > 0 else { continue }
                let n = UInt32(points.count-1)
                indices += [n-8,n-1,n,n-8,n,n-7]
                let stripe: UInt32 = (i == 15 || i == 18) ? 1 : ((i/3+j/3)%2 == 0 ? 0 : 2)
                slots += [stripe,stripe]
            }
        }
        let grid = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 3,count: slots.count),
            faceVertexIndices: indices, faceMaterialSlots: slots).get().mesh
        let smooth = try grid.setFaceAttributes(faceIDs: grid.faces.map(\.id), smooth: true).get().mesh
        part("Woven tail", smooth, [silk,gold,teal])
    }

    mutating func compose() throws {
        scene.name = "A gust on Copper Hill"
        guard let camera = scene.renderSettings.activeCameraID else { throw Failure("Missing camera.") }
        for id in scene.objectOrder {
            guard let obj = scene.objects[id] else { continue }
            if ["Stitch", "Knotted end"].contains(obj.name) {
                scene.objects[id]?.viewportVisible = false
                scene.objects[id]?.renderVisible = false
            }
            if obj.name == "Turntable" { scene.objects[id]?.name = "Glade" }
        }
        scene.objects[camera]?.transform = CameraMath.cameraWorldTransform(eye: [2.38,2.36,10.16], target: [0,1.42,0])
        scene.renderSettings.width = 1600
        scene.renderSettings.height = 960
        try landscape()
        try rig()
        try scarf()
    }
}

// Use the center of the actual skinned vertices. Quantize below one micron to prevent
// floating-point bind noise at rest from invalidating the independent prefix.
private struct Wind {
    let solver: SolidSolver
    let track: SimulationDelivery.Track
    let keys: [ColliderKey]

    init(_ scene: DocumentSnapshot) throws {
        guard let scarf = scene.objects.values.first(where: { $0.name == "Woven tail" }),
              let meshID = scarf.kind.meshData?.meshID, let grid = scene.meshes[meshID],
              let collider = scene.objects.values.first(where: { $0.name == "Paw collider" }),
              let arm = scene.objects.values.first(where: { $0.name == "Waving paw" }),
              let data = arm.kind.meshData, let paw = scene.meshes[data.meshID],
              let binding = data.skinBinding, let rig = scene.skeletons[binding.skeletonID],
              let clip = scene.renderSettings.activeClipID, scene.clips[clip]?.action?.layers.count == 2 else {
            throw Failure("Incomplete shot.")
        }
        var curve = [ColliderKey]()
        for frame in 1...last {
            let anim = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip, frame: frame)
            let world = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: anim.pose)
            let pose = SkinningEvaluator.evaluateSkeleton(rig, pose: anim.pose, objectWorldMatrices: world)
            guard !anim.hasErrors, pose.failure == nil, let matrix = world[arm.id] else {
                throw Failure("Cannot sample the paw at frame \(frame).")
            }
            let skin = SkinningEvaluator.deformMesh(baseMesh: paw, meshWorldMatrix: matrix, shapeKeys: [],
                skinBinding: binding, evaluatedSkeleton: pose, pose: anim.pose, skeleton: rig)
            let verts = skin.vertices
            let center = matrix.transformPoint(verts.reduce(V.zero) { $0 + V(pgVec3d: $1.position) } / Double(verts.count))
            let rounded = (center*1e7).rounded(.toNearestOrEven) / 1e7
            curve.append(.init(collider.id, frame: frame, translation: rounded))
        }
        keys = curve
        let objects = [scarf.id,collider.id]
        var body = RigidBodyConfig(objectID: collider.id, isStatic: true)
        body.shape = .sphere
        var settings = SolidSettings(gravity: [0,-1.49,0], wind: [4.19,0,0.05], groundY: nil,
            damping: 0.76, stiffness: 0.985, iterations: 9, selfCollision: true,
            pinTopFraction: 0, thickness: 0.002, seed: 421)
        settings.pinnedVertexIDs = grid.vertices.prefix(7).map(\.id)
        solver = try SolidSolver(snapshot: scene, objectIDs: objects, mode: .cloth,
            settings: settings, bodies: [body], colliderKeys: curve)
        track = .init(directory: "Wind", options: clock, source: .solid(mode: .cloth, objects: objects,
            settings: settings, bodies: [body], keys: curve))
    }
}

private struct Report: Codable {
    let hashes: [String]
    let originalPrototype, finalPrototype: String
    let trees, guides, firstInvalid, reused, computed: Int
    let pawDelta, scarfDelta, pinError: Double
}

@main private enum Habitat {
    static func save(_ scene: DocumentSnapshot, _ url: URL) throws -> DocumentSnapshot {
        _ = try PackageWriter().write(snapshot: scene, to: url)
        let opened = try PackageReader().read(at: url).snapshot
        guard scene.semanticHash() == opened.semanticHash(), scene.sculpts == opened.sculpts,
              scene.grooms == opened.grooms, scene.skeletons == opened.skeletons,
              scene.clips == opened.clips else { throw Failure("Reopen mismatch for \(url.lastPathComponent).") }
        return opened
    }

    static func evaluate(_ scene: DocumentSnapshot, _ evaluator: SceneEvaluator) throws -> (RenderInstanceBatch,String) {
        let packet = evaluator.evaluate(snapshot: scene, clipID: scene.renderSettings.activeClipID, frame: hero, quality: .full)
        guard !packet.hasBlockingErrors,
              let grove = packet.instanceBatches.first(where: { scene.objects[$0.prototype.objectID]?.name == "Copper Hill" }),
              grove.placements.count > 70, Set(grove.placements.map(\.stableID)).count == grove.placements.count,
              Set(grove.placements.map(\.color)).count > 24,
              packet.instanceBatches.contains(where: { scene.grooms[$0.prototype.objectID] != nil }),
              let paw = packet.instances.first(where: { scene.objects[$0.objectID]?.name == "Waving paw" }) else {
            throw Failure("Incomplete evaluated shot. \(packet.diagnostics.prefix(3))")
        }
        return (grove,paw.contentKey)
    }

    static func run(_ input: URL, _ root: URL) throws {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: root.path) else { throw Failure("Use a new output directory.") }
        func path(_ name: String) -> URL { root.appendingPathComponent(name) }
        var hill = Hill(scene: try PackageReader().read(at: input).snapshot)
        try hill.compose()
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let original = try save(hill.scene, path("Draft.macpoly"))
        let history = TransactionHistory(initialSnapshot: original)
        func edit(_ command: DocumentCommand) throws -> DocumentSnapshot {
            let result = history.commit(command: command)
            if case .failed(let error) = result { throw error }
            guard case .committed = result else { throw Failure("Edit exceeds history budget.") }
            return history.committedSnapshot
        }
        let evaluator = SceneEvaluator()
        let (oldForest,oldPaw) = try evaluate(original,evaluator)
        let before = try Wind(original)
        let cache = try SimulationCache(directory: path("Wind"), diskQuotaBytes: 32<<20)
        _ = try cache.bake(before.solver, through: last, options: clock)
        guard let initial = try cache.inspect() else { throw Failure("Missing draft simulation.") }
        try fm.copyItem(at: path("Wind"), to: path("Original"))
        let rest = try cache.read(before.solver, frame: hero, options: clock)
        let revised = try edit(Hill.prototype(original))
        let (trees,paw) = try evaluate(revised,evaluator)
        let proto = try Wind(revised)
        let retained = try cache.bake(proto.solver, through: last, options: clock)
        guard trees.prototype.contentKey != oldForest.prototype.contentKey, oldForest.placements == trees.placements,
              paw == oldPaw, retained.statistics.computedFrames == 0, try cache.inspect() == initial else {
            throw Failure("A prototype edit changed placements, the paw or the cloth cache.")
        }
        let final = try edit(Hill.extendReach(revised))
        let expected = [original, revised, final].map { $0.semanticHash() }
        guard Set(expected).count == 3 else { throw Failure("Missing semantic change.") }
        var hashes = [expected[0], expected[1], expected[2]]
        for (i,undo) in [(1,true),(0,true),(1,false),(2,false)] {
            _ = try (undo ? history.undo() : history.redo()).get()
            hashes.append(history.committedSnapshot.semanticHash())
            guard hashes.last == expected[i] else { throw Failure("Undo or redo diverged.") }
        }
        let scene = try save(history.committedSnapshot,path("CopperHill.macpoly"))
        let (grove,hand) = try evaluate(scene,SceneEvaluator())
        guard hand != oldPaw, grove.prototype.contentKey == trees.prototype.contentKey,
              grove.placements == trees.placements, let guides = scene.grooms.values.first?.guides.count,
              guides == 10_000 else { throw Failure("Reopened deformation, grooming or scattering changed.") }

        let after = try Wind(scene)
        let invalid = zip(before.keys, after.keys).first { $0.translation != $1.translation }?.0.frame
        guard invalid == 9 else { throw Failure("Unexpected first affected frame \(String(describing: invalid)).") }
        let replay = try SimulationCache(directory: path("Wind"), diskQuotaBytes: 32<<20)
        _ = try replay.read(after.solver, frame: 8, options: clock)
        do {
            _ = try replay.read(after.solver, frame: 9, options: clock)
            throw Failure("Stale dependency was accepted.")
        } catch is SimulationCacheError {}
        let baked = try replay.bake(after.solver, through: last, options: clock)
        let stats = baked.statistics
        let fresh = try SimulationCache(directory: path("Independent"), diskQuotaBytes: 32<<20)
        let control = try fresh.bake(after.solver, through: last, options: clock)
        guard stats.restoredFrame == 8, stats.invalidatedFrom == 9, stats.computedFrames == last-8,
              baked.state == control.state, let edited = try replay.inspect(), edited == (try fresh.inspect()),
              initial.chunks.prefix(9) == edited.chunks.prefix(9), edited.chunks.count == last+1 else {
            throw Failure("Reused or regenerated frames diverged. \(stats)")
        }
        let state = try replay.read(after.solver, frame: hero, options: clock)
        // Index zero is the collision proxy. Measure the actual cloth independently.
        let delta = zip(rest.positions.dropFirst(),state.positions.dropFirst()).map { simd_distance($0,$1) }.max() ?? 0
        let reach = simd_distance(rest.positions[0],state.positions[0])
        guard delta > 0.01, reach > 0.1, state.maxPinDrift < 1e-5 else {
            throw Failure("No visible scarf contact or pin drift. Paw \(reach) m, cloth \(delta) m, pin \(state.maxPinDrift) m.")
        }
        let frame = try DocumentReducer.apply(command: .batch(commands: after.solver.commands(for: state), label: "Wind"),
                                               to: scene, selection: .init()).get().snapshot
        let stillFrame = try save(frame,path("CopperHill-20.macpoly"))
        _ = try evaluate(stillFrame,evaluator)
        let report = Report(hashes: hashes, originalPrototype: oldForest.prototype.contentKey,
            finalPrototype: grove.prototype.contentKey, trees: grove.placements.count, guides: guides, firstInvalid: 9,
            reused: edited.chunks.count-stats.computedFrames, computed: stats.computedFrames,
            pawDelta: reach, scarfDelta: delta, pinError: state.maxPinDrift)
        try write(report, to: path("changes.json"))
        try write(SimulationDelivery(tracks: [after.track]), to: path("cache.json"))
        var movie = DeliveryShot(name: "Gust", start: 0, end: last, clip: scene.renderSettings.activeClipID,
                                 movie: .mp4H264, transfer: .rec709)
        movie.simulation = "cache.json"
        let job = DeliveryPlan(package: "CopperHill.macpoly", generation: "Flight", width: 960, height: 576,
            shots: [movie], rate: try RationalRate(24), samples: 4)
        try write(job,to: path("job.json"))
        var still = DeliveryShot(name: "Woven", start: hero, end: hero, clip: movie.clip)
        var pilot = DeliveryPlan(package: job.package, generation: "Contact", width: 1600, height: 960,
            shots: [still], rate: job.rate, samples: 4)
        pilot.shots[0].name = "Unbaked"
        still.simulation = movie.simulation
        pilot.shots.append(still)
        try write(pilot,to: path("still.json"))
        print("PASS \(guides) guides, \(report.trees) trees, restored through 8, \(stats.computedFrames) computed")
        print("At frame \(hero), paw delta \(reach) m, cloth delta \(delta) m, pin error \(state.maxPinDrift) m")
    }

    static func main() {
        do {
            guard CommandLine.arguments.count == 3 else { throw Failure("Usage: habitat P08-Hazel.macpoly new-directory") }
            try run(URL(fileURLWithPath: CommandLine.arguments[1]),URL(fileURLWithPath: CommandLine.arguments[2]))
        } catch {
            print("FAIL",error,error.localizedDescription)
            exit(1)
        }
    }
}
