import Foundation
import PolyCore
import PolyEvaluation
import PolyGeometry
import simd

/// Translates a document into an `FBXScene`: hierarchy, meshes, skeletons, skins,
/// shape keys, sampled animation, detail levels and collision.
struct FBXExporter {
    struct Options {
        var selection: Set<ObjectID>?
        var expandSelection = true
        /// Freezes one evaluated frame. Nil keeps the rig and every clip.
        var frame: Int?
        var convention = GameAssetConvention.unreal
        var joinsColors = false
        var eightBones = false
    }

    private(set) var report = ExchangeConversionReport()
    private(set) var scene = FBXScene()

    private var snapshot: DocumentSnapshot
    private let options: Options
    private var packet: RenderPacket
    private var names = UniqueNameAllocator()
    /// Files have names of their own.
    private var imageNames = UniqueNameAllocator()
    private var bones = BoneNames(.makeEmpty(), rigs: [])
    private var nodeIndex = [ObjectID: Int]()
    private var jointIndex = [JointID: Int]()
    /// Objects below a bone.
    private var held = [ObjectID: (bone: AttachmentExport.Holder, transform: Transform)]()
    private var materialIndex = [MaterialID: Int]()
    /// How many points of an object follow more than four bones.
    private var crowdedPoints = [String: Int]()
    private var plainMaterial: Int?
    private var imageIndex = [ImageID: Int]()
    private var turnedIndex = [ImageID: Int]()
    private var relief = ReliefExport()
    private var sharedGeometry = [String: Int]()
    /// Geometries whose shapes follow the pose, with the key of each shape.
    private var shapeKeys = [(geometry: Int, keys: [ShapeKeyID])]()
    private var skinned = [(object: ObjectID, bind: simd_double4x4)]()
    private var skeletonIDs = [SkeletonID]()
    /// Written with a lens. Their nodes are turned, and what hangs from them is turned back.
    private var cameras = Set<ObjectID>()
    private var lossy = [String: [String]]()
    /// Images that FBX has no place for. They go beside the file.
    private(set) var files = [String: Data]()
    private var lights = [String: Double]()
    /// Keeps baked light on points within what colors can hold.
    private var lightScale: Float = 1
    /// Roughness, metal and occlusion, which go beside the file too.
    private(set) var surfacePlans = [SurfacePicturePlan]()
    var engine: GameAssetConvention { options.convention }
    var pictures: [ImageID: ImageResource] { snapshot.images }

    static let maximumKeys = 2_000_000

    init(_ source: DocumentSnapshot, options: Options) {
        self.options = options
        let original = source
        var source = source.withoutVisualNodes().deliveringShapeKeys().bakingRiggedSculpts(), stuck: String?
        if options.frame == nil { source = source.withoutCompanions() }
        source = ParticleExport.source(source, clipID: source.renderSettings.activeClipID, frame: options.frame)
        do { source = try source.settlingRigs() } catch { stuck = error.localizedDescription }
        snapshot = source
        packet = SceneEvaluator().evaluate(snapshot: .makeEmpty(name: ""), clipID: nil, frame: 0, quality: .full)
        if let stuck { fail(stuck) }
        do { try build(source) } catch {
            report.errors.append(.init(code: "exchange.fbx", severity: .error, message: error.localizedDescription))
        }
        report.warnings += relief.warnings
        report.informationalNotes += original.visualNodeNotes(materialIndex.keys)
        if !surfacePlans.isEmpty { report.engineStep = SurfacePacking.step(in: options.convention, ownOcclusion: surfacePlans.contains(where: \.splits)) }
        ParticleExport.appendLoss(original, ids: options.selection.map { Set($0) }, format: "FBX", frame: options.frame, to: &report.losses)
        for (name, strength) in lights.sorted(by: { $0.key < $1.key }) {
            report.informationalNotes.append("Baked light: ‘\(name)’ lies in a folder beside the file and belongs to the second UV map. Give it a strength of \(strength.formatted(.number.precision(.significantDigits(3)))) in the engine.")
        }
        report.requiredLossCodes = Set(report.losses.map(\.code))
        report.isBlocked = report.errors.contains { $0.severity == .error }
    }

    private mutating func fail(_ message: String, _ id: UUID? = nil, _ action: String? = nil) {
        report.errors.append(.init(code: "exchange.fbx", severity: .error, message: message, targetEntity: id?.uuidString, suggestedAction: action))
    }

    private mutating func lose(_ code: ExchangeLossCode, _ message: String, _ affected: [String]) {
        if !affected.isEmpty { report.losses.append(.init(code: code, message: message, affectedEntities: affected)) }
    }

    // MARK: - Scene

    private mutating func build(_ source: DocumentSnapshot) throws {
        var scope = options.selection ?? Set(source.objectOrder)
        if options.expandSelection, let selected = options.selection { scope = source.exportScope(selected) }
        var source = source
        if options.frame == nil {
            let baked = try SmoothMotion.prepare(source, ids: scope)
            source = baked.scene
            if !baked.names.isEmpty { lose(.animation, SmoothMotion.loss, baked.names) }
        }
        func exportable(_ id: ObjectID, _ scene: DocumentSnapshot) -> Bool {
            guard let object = scene.objects[id] else { return false }
            return scope.contains(id) && scene.effectiveRenderVisible(objectID: id) && !object.name.hasPrefix(StudioStageBuilder.objectNamePrefix)
        }
        let owners = Set(source.objectOrder.filter { source.objects[$0]?.gameAsset?.hasParts == true && exportable($0, source) })
        var assets = GameAssetRealization(source, owners: owners, collisionBesideOwner: options.convention.placesCollisionBesideOwner)
        report.errors += assets.errors
        if options.convention == .godot, !assets.assets.values.allSatisfy(\.levels.isEmpty) {
            // Godot has no FBX detail groups and would draw every level at once.
            lose(.hierarchy, "Godot generates its own detail levels on import. This file carries only LOD0.",
                 owners.sorted().filter { assets.assets[$0]?.levels.isEmpty == false }.compactMap { source.objects[$0]?.name })
            assets.removeLevels()
        }
        report.warnings += assets.warnings + options.convention.warnings(assets, format: .fbx)
        scope.subtract(assets.consumed)
        scope.formUnion(assets.roles.keys)
        snapshot = assets.snapshot
        lightScale = Float(1 / snapshot.pointLightPeak)

        try evaluate()
        let order = snapshot.objectOrder.filter { exportable($0, snapshot) }
        var included = Set(order.filter { id in
            switch snapshot.objects[id]?.kind {
            case .mesh, .empty, .camera: return true
            default: return false
            }
        })
        cameras = included.filter { snapshot.objects[$0]?.kind.cameraData != nil }
        guard !cameras.isEmpty || included.contains(where: { snapshot.objects[$0]?.kind.meshData != nil }) else {
            throw ExchangeError.invalidInput("No visible geometry in scope.")
        }
        if let note = snapshot.pointLightNote(included) { report.informationalNotes.append(note) }
        for id in included {
            var parent = snapshot.objects[id]?.parentID
            while let current = parent, included.insert(current).inserted { parent = snapshot.objects[current]?.parentID }
        }
        var notes = [String]()
        report.errors += PlacementExport.preflight(.fbx, snapshot: snapshot, packet: packet, ids: Set(order), frame: options.frame, notes: &notes)
        if options.frame == nil {
            // Sampled joints already contain the result of IK and bone relations.
            report.errors += ConstrainedMotion.unsupportedMotion(
                snapshot, ids: included, sampledJoints: !snapshot.clips.isEmpty, basePose: true)
            for object in included.compactMap({ snapshot.objects[$0] }) where snapshot.clips.isEmpty && ConstrainedMotion.timeDriven(object) {
                fail("Add a clip for ‘\(object.name)’ or export a single pose.", object.id.rawValue)
            }
        }

        if options.frame == nil {
            let attachments = AttachmentExport(snapshot, ids: Set(order), drawn: Set(order))
            held = attachments.held
            notes += attachments.notes
        }
        let drawn = order.filter { id in if case .collision? = assets.roles[id] { false } else { true } }
        // FBX has no picture for roughness and metal.
        let join = try MaterialJoin(packet, ids: Set(drawn), in: snapshot, surfacePicture: false, applies: options.joinsColors)
        packet = join.packet
        report.materialJoin = join.report
        join.add(to: &snapshot)
        if options.frame == nil {
            bones = BoneNames(snapshot, rigs: order.compactMap { snapshot.objects[$0]?.kind.meshData?.skinBinding?.skeletonID })
            names = UniqueNameAllocator(reserving: bones.taken)
        }
        try addNodes(included, drawing: Set(order), roles: assets)
        for (id, place) in held {
            guard let node = nodeIndex[id] else { continue }
            guard let joint = jointIndex[place.bone.jointID] else {
                throw ExchangeError.invalidInput("The bone of ‘\(snapshot.objects[id]?.name ?? "an object")’ is missing in the file.")
            }
            scene.nodes[node].parent = joint
        }
        if options.frame == nil { try sampleClips(included) }
        summarize(source, order: order, notes: notes + bones.notes)
    }

    private mutating func evaluate() throws {
        var input = snapshot
        var clip = snapshot.renderSettings.activeClipID
        if options.frame == nil {
            clip = nil
            input.renderSettings.activeClipID = nil
            if snapshot.propertyAnimation?.isEmpty == false {
                let checked = AnimationEvaluator.evaluateWithDiagnostics(snapshot: snapshot, clipID: snapshot.renderSettings.activeClipID, frame: 0)
                report.errors += checked.diagnostics.filter { $0.severity == .error }
                input.propertyAnimation = nil
            }
            // Bind-pose geometry. Skins and shapes travel as deformers.
            for (id, object) in input.objects {
                guard var data = object.kind.meshData, data.skinBinding != nil || !data.shapeKeys.isEmpty else { continue }
                data.skinBinding = nil
                data.shapeKeys = []
                input.objects[id]?.kind = .mesh(data)
            }
        }
        packet = SceneEvaluator().evaluate(snapshot: input, clipID: clip, frame: options.frame ?? 0, quality: .full).hangingParticlesOnEmitters(in: input)
        report.warnings += packet.diagnostics.filter { $0.severity == .warning }
        report.errors += packet.diagnostics.filter { $0.severity == .error }
    }

    private func localTransform(_ id: ObjectID, _ object: SceneObject) throws -> Transform {
        if let place = held[id]?.transform { return place }
        if ConstrainedMotion.requiresEvaluatedLocal(id, in: snapshot), let world = packet.worldMatrices[id] {
            return try Transform.reparent(worldMatrix: world, newParentWorld: object.parentID.flatMap { packet.worldMatrices[$0] } ?? matrix_identity_double4x4)
        }
        return options.frame == nil ? object.transform : packet.evaluatedPose.objectTransforms[id] ?? object.transform
    }

    private mutating func addNodes(_ included: Set<ObjectID>, drawing: Set<ObjectID>, roles: GameAssetRealization) throws {
        // Parents first, siblings in scene order.
        var children = [ObjectID?: [ObjectID]]()
        for id in snapshot.objectOrder where included.contains(id) { children[snapshot.objects[id]?.parentID, default: []].append(id) }
        var pending = Array((children[nil] ?? []).reversed())
        let instances = Dictionary(packet.instances.map { ($0.objectID, $0) }, uniquingKeysWith: { first, _ in first })
        let batches = Dictionary(grouping: packet.instanceBatches, by: \.prototype.objectID)
        var renderName = [ObjectID: String](), late = [(ObjectID, RenderInstance, Int)]()
        while let id = pending.popLast() {
            guard let object = snapshot.objects[id] else { continue }
            let kids = (children[id] ?? []).enumerated().sorted {
                (snapshot.objects[$0.element]?.childOrder ?? 0, $0.offset) < (snapshot.objects[$1.element]?.childOrder ?? 0, $1.offset)
            }
            pending += kids.reversed().map(\.element)
            var desired = object.name
            switch roles.roles[id] {
            case .level(let owner, let index): desired = "\(scene.nodes[nodeIndex[owner] ?? 0].name)_LOD\(index)"
            case .collision(let owner, let index):
                guard let shape = roles.assets[owner]?.collisions[index].shape else { continue }
                desired = options.convention.collisionName(render: renderName[owner] ?? object.name, index: index, geometry: shape.geometry)
            case nil: break
            }
            let levels = roles.assets[id]?.levels ?? []
            if !levels.isEmpty, desired.lowercased().hasSuffix("_lod0"), desired.count > 5 { desired.removeLast(5) }
            let transform = turned(try localTransform(id, object), id, object)
            try transform.validate()
            let name = names.allocate(desired, fallback: "Node")
            bones.gave(desired, name)
            var node = FBXScene.Node(name: name, parent: object.parentID.flatMap { nodeIndex[$0] },
                                     kind: .null, transform: transform)
            let index = scene.nodes.count
            nodeIndex[id] = index
            var mesh = index
            if !levels.isEmpty {
                if options.convention == .unreal {
                    let cull = roles.assets[id]?.cullCoverage ?? 0
                    node.kind = .detailGroup(thresholds: levels.map { $0.screenCoverage * 100 } + (cull > 0 ? [cull * 100] : []))
                }
                scene.nodes.append(node)
                mesh = scene.nodes.count
                node = .init(name: names.allocate("\(node.name)_LOD0", fallback: "LOD0"), parent: index, kind: .null, transform: .identity)
            }
            if cameras.contains(id), let camera = object.kind.cameraData { node.kind = .camera(lens(camera, of: id, pose: packet.evaluatedPose, worlds: packet.worldMatrices)) }
            renderName[id] = node.name
            scene.nodes.append(node)

            // An ancestor outside the scope only contributes its transform.
            guard object.kind.meshData != nil, drawing.contains(id) else { continue }
            if let instance = instances[id] {
                // Skins refer to joints, which follow all objects.
                late.append((id, instance, mesh))
            }
            for batch in batches[id] ?? [] {
                let geometry = try geometry(batch.prototype, object: object, name: node.name)
                guard geometry >= 0 else { continue }
                let materials = try materials(batch.prototype, geometry: geometry)
                if batch.placements.contains(where: { $0.color != .one }) { lossy["Placement tints", default: []].append(object.name) }
                for (number, placement) in batch.placements.enumerated() {
                    let local: Transform
                    do { local = try Transform.decompose(matrix: ProfileMesh.doubleMatrix(placement.localMatrix), shearTolerance: 1e-4) } catch {
                        throw ExchangeError.invalidInput("A placement of ‘\(object.name)’ has shear. Use Realize Instances first.")
                    }
                    scene.nodes.append(.init(name: names.allocate("\(node.name)_\(number + 1)", fallback: "Instance"), parent: mesh,
                                             kind: .mesh(geometry: geometry), transform: local, materials: materials))
                }
            }
        }
        for (id, instance, node) in late {
            guard let object = snapshot.objects[id] else { continue }
            if instance.hasInvalidModifier || packet.meshes[instance.contentKey]?.isReadOnlyPreview == true {
                fail("Resolve invalid geometry or modifiers on ‘\(object.name)’ before exchange.", id.rawValue)
                continue
            }
            let geometry = try geometry(instance, object: object, name: scene.nodes[node].name)
            guard geometry >= 0 else { continue }
            scene.nodes[node].kind = .mesh(geometry: geometry)
            scene.nodes[node].materials = try materials(instance, geometry: geometry)
        }
    }

    // MARK: - Cameras

    /// Turns a camera to look along +X, and undoes that turn for whatever hangs from one.
    private func turned(_ transform: Transform, _ id: ObjectID, _ object: SceneObject) -> Transform {
        let turn = FBXScene.Camera.turn
        var result = transform
        if cameras.contains(id) {
            // A quarter turn swaps two axes, so scale stays straight.
            result.rotation = result.rotation * turn
            result.scale = [result.scale.z, result.scale.y, result.scale.x]
        }
        if let parent = object.parentID, cameras.contains(parent) {
            result.translation = turn.inverse.rotate(result.translation)
            result.rotation = turn.inverse * result.rotation
        }
        return result
    }

    private func lens(_ data: CameraData, of id: ObjectID, pose: EvaluatedPose, worlds: [ObjectID: simd_double4x4]) -> FBXScene.Camera {
        let settings = snapshot.renderSettings, aspect = max(0.01, settings.aspectRatio)
        let optics = CameraOptics.evaluated(data.optics, of: id, pose: pose, worldMatrices: worlds)
        var result = FBXScene.Camera(near: data.nearClip, far: data.farClip, picture: SIMD2(Double(settings.width), Double(settings.height)))
        // On an upright picture, the longer side of the sensor stands up.
        let stands = optics.fit == .automatic && aspect < 1
        result.film = stands ? [optics.sensorHeightMM, optics.pictureWidthMM] : [optics.sensorWidthMM, optics.sensorHeightMM]
        result.squeeze = stands ? 1 : optics.squeeze
        result.fitsHeight = stands || optics.fit == .vertical
        result.offset = SIMD2(optics.shiftX, optics.shiftY) * optics.fittedSideMM
        result.focus = optics.focus.map { ($0.isEnabled, $0.distance, $0.fStop) }
        switch data.projection {
        case .perspective(let length): result.focalLength = pose.cameraFocalLengths[id] ?? length
        case .orthographic(let width): result.orthographicWidth = width
        }
        return result
    }

    /// Film has one size for the whole file, so a sensor that changes becomes a zoom.
    private func addLenses(_ samples: [Int: [FBXScene.Camera]], to clip: inout FBXScene.Clip) {
        for (node, list) in samples.sorted(by: { $0.key < $1.key }) {
            guard case .camera(let rest) = scene.nodes[node].kind else { continue }
            func side(_ camera: FBXScene.Camera) -> Double { camera.fitsHeight ? camera.film.y : camera.film.x * camera.squeeze }
            func add(_ channel: FBXScene.LensChannel, _ still: Double?, _ read: (FBXScene.Camera) -> Double?) {
                guard let still else { return }
                let values = list.map { read($0) ?? still }
                if values.contains(where: { abs($0 - still) > 1e-9 * max(1, abs(still)) }) { clip.lenses.append((node, channel, values)) }
            }
            if rest.orthographicWidth == nil { add(.focalLength, rest.focalLength) { $0.focalLength * side(rest) / side($0) } }
            add(.offsetX, rest.offset.x) { $0.offset.x * side(rest) / side($0) }
            add(.offsetY, rest.offset.y) { $0.offset.y * side(rest) / side($0) }
            add(.focusDistance, rest.focus?.distance) { $0.focus?.distance }
            add(.fStop, rest.focus?.fStop) { $0.focus?.fStop }
        }
    }

    // MARK: - Geometry

    private var slotsInUse = [Int: [Int]]()

    private mutating func geometry(_ instance: RenderInstance, object: SceneObject, name: String) throws -> Int {
        guard let evaluated = packet.meshes[instance.contentKey], let data = object.kind.meshData else {
            throw ExchangeError.invalidInput("Missing evaluated mesh for ‘\(object.name)’.")
        }
        let deforms = options.frame == nil && (data.skinBinding != nil || !data.shapeKeys.isEmpty)
        if !deforms, let known = sharedGeometry[instance.contentKey] { return known }
        let mesh = evaluated.meshHandle, display = evaluated.displayMesh
        guard display.indexCount > 0 else {
            report.warnings.append(.init(code: "FBX_EMPTY_MESH", severity: .warning, message: "‘\(object.name)’ has no triangles and exports as an empty node.",
                                         targetEntity: object.id.uuidString))
            return -1
        }
        // Display vertices are the mesh's corners in order.
        try ProfileMesh.check(display.vertexCount == mesh.cornerCount && display.indexCount % 3 == 0, "The evaluated mesh has incomplete corners.")
        var result = FBXScene.Geometry(name: name, points: [], triangles: [], corners: [], normals: [])
        var point = [UInt64: Int]()
        for vertex in display.vertices {
            if point[vertex.vertexID] == nil {
                point[vertex.vertexID] = result.points.count
                result.points.append(SIMD3(Double(vertex.position.x), Double(vertex.position.y), Double(vertex.position.z)))
            }
            let n = SIMD3(Double(vertex.normal.x), Double(vertex.normal.y), Double(vertex.normal.z)), length = simd_length(n)
            result.normals.append(length > 1e-12 ? n / length : [0, 1, 0])
        }
        try ProfileMesh.check(result.points.allSatisfy(\.isFinite))
        let vertices = display.vertices, indices = display.indices
        var ranges = display.submeshes.filter { $0.indexCount > 0 }.map { (slot: Int($0.materialSlot), start: Int($0.indexOffset), count: Int($0.indexCount)) }
        if ranges.isEmpty { ranges = [(0, 0, display.indexCount)] }
        let slots = Array(Set(ranges.map(\.slot))).sorted()
        for range in ranges {
            let slot = slots.firstIndex(of: range.slot) ?? 0
            for i in range.start..<(range.start + range.count) {
                let corner = Int(indices[i])
                result.corners.append(corner)
                result.triangles.append(point[vertices[corner].vertexID] ?? 0)
                if i % 3 == 0 { result.slots.append(slot) }
            }
        }
        // Engines use the first map for textures and look for baked light in the second one.
        let lights = snapshot.bakedLightMaps
        func rank(_ map: MeshLayerInfo) -> Int { map.render ? 0 : lights.contains(map.id) ? 1 : 2 }
        for map in mesh.uvLayers.sorted(by: { (rank($0), $0.id) < (rank($1), $1.id) }) {
            guard let values = mesh.uvCoordinates(layerID: map.id) else { continue }
            result.maps.append((map.name, values.map { SIMD2(Double($0.x), Double($0.y)) }))
        }
        if mesh.uvLayers.isEmpty { result.maps = [("UVMap", vertices.map { SIMD2(Double($0.uv.x), Double($0.uv.y)) })] }
        for color in mesh.deliveredColors(lightScale: lightScale) ?? [] {
            result.colors.append((color.name, color.values.map { SIMD4(Double($0.x), Double($0.y), Double($0.z), Double($0.w)) }))
        }

        let index = scene.geometries.count
        if deforms {
            let data = data.leavingOutHiddenPoints(of: snapshot.meshes[data.meshID], shown: mesh)
            // SmoothMotion has already replaced eligible skinned takes with evaluated poses.
            // Remaining keys address cage points, missing the new edge and face points.
            if data.hasRenderSubdivision && data.shapeKeys.contains(where: { $0.vertexDeltas.values.contains { $0 != .zero } }) {
                fail("FBX cannot keep editable shape keys on ‘\(object.name)’ with live subdivision. The offsets belong to the original mesh.",
                     object.id.rawValue, "Disable Subdivide, export a single pose or use Alembic for the animation.")
                return -1
            }
            try bind(data, to: &result, points: point, object: object, mesh: mesh, world: instance.worldMatrix)
            if !data.shapeKeys.isEmpty {
                for key in data.shapeKeys {
                    guard key.vertexDeltas.allSatisfy({ point[$0.key] != nil && $0.value.isFinite }) else {
                        throw ExchangeError.invalidInput("Repair stale or invalid shape offsets in ‘\(key.name)’ on ‘\(object.name)’.")
                    }
                    let deltas = key.vertexDeltas.compactMap { id, delta in point[id].map { ($0, delta) } }.sorted { $0.0 < $1.0 }
                    result.shapes.append(.init(name: key.name, weight: key.weight, points: deltas.map(\.0), deltas: deltas.map(\.1)))
                }
                shapeKeys.append((index, data.shapeKeys.map(\.id)))
            }
        } else { sharedGeometry[instance.contentKey] = index }
        slotsInUse[index] = slots
        scene.geometries.append(result)
        return index
    }

    private mutating func bind(_ data: MeshObjectData, to result: inout FBXScene.Geometry, points: [UInt64: Int], object: SceneObject,
                               mesh: MeshHandle, world: simd_double4x4) throws {
        guard let binding = data.skinBinding else { return }
        guard let skeleton = snapshot.skeletons[binding.skeletonID], !skeleton.joints.isEmpty else {
            throw ExchangeError.invalidInput("Missing or empty armature for ‘\(object.name)’.")
        }
        guard binding.weightReport(mesh: mesh, skeleton: skeleton).isValid else {
            throw ExchangeError.invalidInput("Repair skin weights for ‘\(object.name)’ before export.")
        }
        if binding.useDualQuaternion { lossy["Dual-quaternion skinning", default: []].append(object.name) }
        try addSkeleton(skeleton)
        result.bind = world
        skinned.append((object.id, world))
        var influence = [Int: [(Int, Double)]](), crowded = 0
        for (id, vertex) in binding.vertexWeights {
            guard let point = points[id] else { continue }
            if vertex.usesMore { crowded += 1 }
            for (bone, share) in (options.eightBones ? vertex : vertex.four).shares { influence[Int(bone), default: []].append((point, Double(share))) }
        }
        if crowded > 0 { crowdedPoints[object.name, default: 0] += crowded }
        for joint in influence.keys.sorted() {
            guard let node = jointIndex[skeleton.joints[joint].id] else { continue }
            // One vertex may name a joint twice.
            let merged = Dictionary((influence[joint] ?? []).map { ($0.0, $0.1) }, uniquingKeysWith: +).sorted { $0.key < $1.key }
            result.clusters.append(.init(node: node, points: merged.map(\.key), weights: merged.map(\.value),
                                         bind: skeleton.joints[joint].inverseBindMatrix.inverse))
        }
    }

    private mutating func addSkeleton(_ skeleton: SkeletonResource) throws {
        guard !skeletonIDs.contains(skeleton.id) else { return }
        skeletonIDs.append(skeleton.id)
        try skeleton.validateRig()
        // Engines expect one root bone. A second skeleton with the same names needs its own place, or both have the same paths.
        var root: Int?
        if bones.repeated.contains(skeleton.id) || skeleton.joints.filter({ $0.parentJointID == nil }).count > 1 {
            root = scene.nodes.count
            scene.nodes.append(.init(name: names.allocate(skeleton.name, fallback: "Armature"), parent: nil, kind: .null, transform: .identity))
        }
        var waiting = skeleton.joints, own = UniqueNameAllocator()
        while !waiting.isEmpty {
            let ready = waiting.filter { joint in joint.parentJointID.map { jointIndex[$0] != nil } ?? true }
            guard !ready.isEmpty else { throw ExchangeError.invalidInput("‘\(skeleton.name)’ has a cyclic or missing joint parent.") }
            for joint in ready {
                try joint.restLocalTransform.validate()
                jointIndex[joint.id] = scene.nodes.count
                scene.nodes.append(.init(name: own.allocate(joint.name, fallback: "Joint"), parent: joint.parentJointID.flatMap { jointIndex[$0] } ?? root,
                                         kind: .joint(length: joint.boneLength), transform: joint.restLocalTransform,
                                         rig: joint.parentJointID == nil ? skeleton.name : nil))
            }
            waiting.removeAll { jointIndex[$0.id] != nil }
        }
    }

    // MARK: - Materials

    private mutating func materials(_ instance: RenderInstance, geometry: Int) throws -> [Int] {
        guard geometry >= 0 else { return [] }
        let ids = (slotsInUse[geometry] ?? []).map { instance.materialSlots.indices.contains($0) ? instance.materialSlots[$0] : nil }
        guard ids.contains(where: { $0 != nil }) else { return [] }
        return try ids.map { id in
            guard let id else {
                if let plainMaterial { return plainMaterial }
                plainMaterial = scene.materials.count
                scene.materials.append(.init(name: "Default", color: .init(repeating: 0.5), opacity: 1, emission: .zero, metallic: 0, roughness: 0.5))
                return scene.materials.count - 1
            }
            return try material(id)
        }
    }

    private mutating func material(_ id: MaterialID) throws -> Int {
        if let known = materialIndex[id] { return known }
        guard var source = snapshot.materials[id] else { throw ExchangeError.invalidInput("An object references a missing material.") }
        if source.shaderGraph?.formatVersion == 2 { source = try MaterialIR.compile(material: source).resolvedMaterial(from: source) }
        let base = source.baseColorFactor
        var result = FBXScene.Material(name: source.name, color: [base.x, base.y, base.z], opacity: source.alphaMode.isOpaque ? 1 : base.w,
                                       emission: source.emissiveFactor, metallic: source.metallicFactor, roughness: source.roughnessFactor)
        for (property, binding) in [("DiffuseColor", source.baseColorTexture), ("NormalMap", source.normalTexture), ("EmissiveColor", source.emissiveTexture)] {
            guard let binding, let image = snapshot.images[binding.imageID] else {
                if binding != nil { throw ExchangeError.invalidInput("‘\(source.name)’ references a missing image.") }
                continue
            }
            guard !image.isMissingOrCorrupt, !image.encodedBytes.isEmpty else {
                throw ExchangeError.invalidInput("Relink or replace the image ‘\(image.name)’ before exporting.")
            }
            guard image.format != .hdr, binding.udimTiles == nil else {
                lossy["HDR and UDIM textures", default: []].append(source.name)
                continue
            }
            // Unreal reads green as we do, down the picture. Everything else reads it up.
            let turned = property == "NormalMap" && engine != .unreal ? relief.turned(image) : nil
            if turned != nil { result.reliefPointsUp = true }
            result.textures.append(.init(property: property, image: try imageNode(binding.imageID, turned ?? image, turned: turned != nil),
                                         map: binding.uvLayerID.flatMap(mapName) ?? "", repeats: (binding.wrapS != .clampToEdge, binding.wrapT != .clampToEdge)))
        }
        if let light = source.bakedLight {
            guard let image = snapshot.images[light.texture.imageID], !image.isMissingOrCorrupt, !image.encodedBytes.isEmpty else {
                throw ExchangeError.invalidInput("Bake the light of ‘\(source.name)’ again before exporting. Its image is missing.")
            }
            let file = scene.images[try imageNode(light.texture.imageID, image)]
            files[file.filename] = image.encodedBytes
            lights[file.filename] = light.strength
        }
        for binding in [source.metallicRoughnessTexture, source.occlusionTexture].compactMap({ $0 }) {
            guard let image = snapshot.images[binding.imageID] else { throw ExchangeError.invalidInput("‘\(source.name)’ references a missing image.") }
            guard !image.isMissingOrCorrupt, !image.encodedBytes.isEmpty else {
                throw ExchangeError.invalidInput("Relink or replace the image ‘\(image.name)’ before exporting.")
            }
            guard image.format != .hdr, binding.udimTiles == nil else {
                lossy["HDR and UDIM textures", default: []].append(source.name)
                if binding == source.metallicRoughnessTexture { source.metallicRoughnessTexture = nil }
                if binding == source.occlusionTexture { source.occlusionTexture = nil }
                continue
            }
        }
        let plan = SurfacePicturePlan(source, material: scene.materials.count)
        if let plan { surfacePlans.append(plan) }
        lossy[plan == nil ? "Materials" : "Materials with pictures", default: []].append(source.name)
        materialIndex[id] = scene.materials.count
        scene.materials.append(result)
        return scene.materials.count - 1
    }

    private func mapName(_ id: UInt32) -> String? {
        packet.meshes.values.lazy.compactMap { $0.meshHandle.uvLayers.first { $0.id == id }?.name }.first
    }

    private mutating func imageNode(_ id: ImageID, _ image: ImageResource, turned: Bool = false) throws -> Int {
        if let known = turned ? turnedIndex[id] : imageIndex[id] { return known }
        let stem = (image.name as NSString).lastPathComponent.replacingOccurrences(of: ".\(image.format.fileExtension)", with: "")
        if turned { turnedIndex[id] = scene.images.count } else { imageIndex[id] = scene.images.count }
        scene.images.append(.init(filename: imageNames.allocate(stem.isEmpty ? "Texture" : stem, fallback: "Texture") + ".\(image.format.fileExtension)",
                                  data: image.encodedBytes))
        return scene.images.count - 1
    }

    /// A picture that stays a file of its own, with its place in `scene.images`.
    mutating func linkedPicture(_ data: Data, name: String, folder: String) -> Int {
        let file = imageNames.allocate(name, fallback: "Surface") + ".png"
        files[file] = data
        scene.images.append(.init(filename: folder + file, data: nil))
        return scene.images.count - 1
    }

    mutating func link(_ image: Int, to material: Int, as property: String, _ binding: TextureBinding) {
        scene.materials[material].textures.append(.init(property: property, image: image, map: binding.uvLayerID.flatMap(mapName) ?? "",
                                                        repeats: (binding.wrapS != .clampToEdge, binding.wrapT != .clampToEdge)))
    }

    mutating func setSurface(of material: Int, roughness: Double, metallic: Double) {
        (scene.materials[material].roughness, scene.materials[material].metallic) = (roughness, metallic)
    }

    // MARK: - Animation

    private mutating func sampleClips(_ included: Set<ObjectID>) throws {
        let clips = snapshot.clips.values.sorted {
            let active = snapshot.renderSettings.activeClipID
            return ($0.id == active ? 0 : 1, $0.name, $0.id.uuidString) < ($1.id == active ? 0 : 1, $1.name, $1.id.uuidString)
        }
        scene.framesPerSecond = clips.first?.preciseFPS ?? 24
        if !clips.isEmpty { try snapshot.validateActions() }
        let objects = included.sorted(), skeletons = skeletonIDs.compactMap { snapshot.skeletons[$0] }
        var clipNames = UniqueNameAllocator(), moving = Set<ObjectID>()
        for clip in clips {
            let last = clip.terminalKeyFrame ?? clip.endFrame
            let count = Int128(last) - Int128(clip.startFrame) + 1
            let tracks = Int128(objects.count + skeletons.reduce(0) { $0 + $1.joints.count }) * 3 + Int128(shapeKeys.reduce(0) { $0 + $1.keys.count })
            guard count > 0, count <= 100_000, count * max(1, tracks) <= Int128(Self.maximumKeys) * 8 else {
                throw ExchangeError.invalidInput("‘\(clip.name)’ is too long to sample. Shorten the clip or export fewer objects.")
            }
            var transforms = [Int: [Transform]](), weights = shapeKeys.map { $0.keys.map { _ in [Double]() } }
            var times = [Double](), lenses = [Int: [FBXScene.Camera]]()
            for frame in clip.startFrame...last {
                try Task.checkCancellation()
                let tick = clip.tick(atFrame: frame)
                times.append(TimeClock.ticksToSeconds(tick - clip.tick(atFrame: clip.startFrame)))
                let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot: snapshot, clipID: clip.id, tick: tick)
                guard !result.hasErrors else { throw ExchangeError.invalidInput(result.diagnostics.map(\.message).joined(separator: " ")) }
                let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: snapshot, pose: result.pose)
                let pose = try SkinningEvaluator.bakingRig(snapshot: snapshot, pose: result.pose, objectWorldMatrices: worlds, inWorld: true)
                for id in objects where held[id] == nil {
                    guard let object = snapshot.objects[id], let world = worlds[id], let node = nodeIndex[id] else { continue }
                    let local = ConstrainedMotion.requiresEvaluatedLocal(id, in: snapshot)
                        ? try Transform.reparent(worldMatrix: world, newParentWorld: object.parentID.flatMap { worlds[$0] } ?? matrix_identity_double4x4)
                        : pose.objectTransforms[id] ?? object.transform
                    try local.validate()
                    transforms[node, default: []].append(turned(local, id, object))
                    if cameras.contains(id), let camera = object.kind.cameraData { lenses[node, default: []].append(lens(camera, of: id, pose: result.pose, worlds: worlds)) }
                }
                for joint in skeletons.flatMap(\.joints) {
                    guard let node = jointIndex[joint.id] else { continue }
                    let rest = joint.restLocalTransform
                    transforms[node, default: []].append(Transform(translation: pose.jointTranslations[joint.id] ?? rest.translation,
                                                                   rotation: pose.jointRotations[joint.id] ?? rest.rotation,
                                                                   scale: pose.jointScales[joint.id] ?? rest.scale))
                }
                for (i, entry) in shapeKeys.enumerated() {
                    for (k, key) in entry.keys.enumerated() {
                        weights[i][k].append(pose.shapeKeyWeights[key] ?? scene.geometries[entry.geometry].shapes[k].weight)
                    }
                }
                for (id, bind) in skinned {
                    guard let world = worlds[id] else { continue }
                    let offset = (0..<4).map { simd_length(world[$0] - bind[$0]) }.max() ?? 0
                    if offset > 1e-5 { moving.insert(id) }
                }
            }
            var result = FBXScene.Clip(name: clipNames.allocate(clip.name, fallback: "Animation"), times: times)
            for node in transforms.keys.sorted() {
                guard let samples = transforms[node] else { continue }
                let rest = scene.nodes[node].transform
                if samples.contains(where: { simd_distance($0.translation, rest.translation) > 1e-9 }) {
                    result.transforms.append((node, .translation, samples.map(\.translation)))
                }
                let q = rest.rotation
                if samples.contains(where: { s in
                    let r = s.rotation
                    return 1 - abs(r.x * q.x + r.y * q.y + r.z * q.z + r.w * q.w) > 1e-14
                }) {
                    var previous = FBXScene.euler(rest.rotation)
                    result.transforms.append((node, .rotation, samples.map {
                        previous = FBXScene.euler($0.rotation, near: previous)
                        return previous
                    }))
                }
                if samples.contains(where: { simd_distance($0.scale, rest.scale) > 1e-9 }) {
                    result.transforms.append((node, .scale, samples.map(\.scale)))
                }
            }
            for (i, entry) in shapeKeys.enumerated() {
                for (k, values) in weights[i].enumerated() where values.contains(where: { abs($0 - scene.geometries[entry.geometry].shapes[k].weight) > 1e-9 }) {
                    result.weights.append((entry.geometry, k, values))
                }
            }
            addLenses(lenses, to: &result)
            if !result.transforms.isEmpty || !result.weights.isEmpty || !result.lenses.isEmpty { scene.clips.append(result) }
        }
        lose(.animation, "The mesh object moves in addition to its skeleton. Engines follow only the joints.",
             moving.sorted().compactMap { snapshot.objects[$0]?.name })
        if !scene.clips.isEmpty {
            report.informationalNotes.append("Sampled \(scene.clips.map(\.name).joined(separator: ", ")) once per frame. Steps between frames blend over one frame.")
        }
    }

    // MARK: - Report

    private mutating func summarize(_ source: DocumentSnapshot, order: [ObjectID], notes: [String]) {
        var lights = [String]()
        for id in order {
            guard let object = source.objects[id] else { continue }
            switch object.kind {
            case .light: lights.append(object.name)
            default: break
            }
        }
        if options.selection == nil, source.environment.preset != .transparent { lights.append("Environment") }
        lose(.lighting, "Lighting and environment omitted. GLB carries punctual lights.", lights)
        let lenses = order.compactMap { id in source.objects[id].flatMap { object in object.kind.cameraData.map { (object.name, $0) } } }
        lose(.optics, "FBX has no f-stop. Focus is written, but set the blur again in the other app.", lenses.filter { $0.1.optics.focus?.isEnabled == true }.map(\.0))
        if lenses.contains(where: { if case .orthographic = $0.1.projection { true } else { false } }) {
            report.informationalNotes.append("The width of cameras without perspective follows Autodesk's programs. Check it in others.")
        }
        if options.frame == nil { report.losses += CameraCutLoss.items(source, clips: Array(source.clips.values), exporting: Set(order)) }
        lose(.materials, "FBX materials carry base color, opacity, emission, and base color, normal and emission textures. Set metallic, roughness, occlusion and other surface values again in the engine.",
             (lossy["Materials"] ?? []).sorted())
        lose(.materials, "FBX materials have no place for pictures of roughness, metal and occlusion. They go beside the file, and the engine needs one step for them. Set other surface values again in the engine.",
             (lossy["Materials with pictures"] ?? []).sorted())
        lose(.materials, "HDR and UDIM textures omitted.", (lossy["HDR and UDIM textures"] ?? []).sorted())
        lose(.materials, "Placement tints omitted.", (lossy["Placement tints"] ?? []).sorted())
        report.noteBones(crowdedPoints, eight: options.eightBones, format: "FBX")
        lose(.animation, "FBX skinning is linear here. Dual-quaternion twisting may differ.", lossy["Dual-quaternion skinning"] ?? [])
        if let frame = options.frame {
            let deformed = order.compactMap { id -> String? in
                guard let data = source.objects[id]?.kind.meshData, data.skinBinding != nil || !data.shapeKeys.isEmpty else { return nil }
                return source.objects[id]?.name
            }
            lose(.animation, "Skin and morph channels baked into geometry at frame \(frame).", deformed)
            lose(.animation, "Animation sampled at frame \(frame).", source.clips.values.map(\.name).sorted())
        } else {
            let controlled = skeletonIDs.compactMap { source.skeletons[$0] }.filter {
                $0.carrier != nil || $0.ikConstraints.contains { $0.weight > 0 } || !$0.poseOverrides.isEmpty || $0.rigAuthoring?.constraints.isEmpty == false
                    || $0.relations.contains(where: \.isActive)
                    || $0.rigAuthoring?.correctives.isEmpty == false
            }.map(\.name)
            let driven = source.propertyAnimation?.isEmpty == false ? ["Property drivers and curves"] : []
            lose(.animation, source.clips.isEmpty ? "Without an animation range only the rest rig and default shape weights are exported."
                : ExchangeLossItem.sampledForFBX, controlled + driven)
            let paths = (source.propertyAnimation?.curves.map(\.target) ?? []) + (source.propertyAnimation?.drivers.map(\.target) ?? [])
            let shaped = Set(paths.filter { $0.channel == .geometryInput }.map { ObjectID(rawValue: $0.owner) }).intersection(order)
            lose(.animation, "Keyed geometry node properties keep one shape.", shaped.compactMap { source.objects[$0]?.name }.sorted())
        }
        MeshMotionExport.appendLoss(source, ids: Set(order), format: "FBX", frame: options.frame, to: &report.losses)
        let extras = ExchangeRegistry.authoringResources(source, carriesGameAssets: true)
        lose(.hierarchy, "These editing resources cannot be represented in this file.", extras)
        report.informationalNotes += notes
        report.informationalNotes.append("Exported \(scene.geometries.count) triangulated meshes on \(scene.nodes.count) nodes with modifiers applied.")
    }
}
