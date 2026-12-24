import Foundation
import PolyCore
import PolyEvaluation
import PolyGeometry
import simd

/// Writes a scene as Alembic: hierarchy, evaluated meshes with moving points, and cameras, frame by frame.
struct AlembicExporter {
    private let snapshot: DocumentSnapshot
    private let clip: AnimationClip?
    /// Objects with content, and those with everything above them.
    private let shown: [ObjectID], placed: [ObjectID]
    private let frames: ClosedRange<Int>
    private(set) var report = ExchangeConversionReport()

    init(_ source: DocumentSnapshot, selection: Set<ObjectID>?, expandSelection: Bool, frame: Int?) {
        snapshot = source
        clip = source.renderSettings.activeClipID.flatMap { source.clips[$0] }
        var wanted = selection ?? Set(source.objectOrder)
        if expandSelection, let selection { for id in selection { wanted.formUnion(source.descendantObjectIDs(of: id)) } }
        shown = source.objectOrder.filter { id in
            wanted.contains(id) && source.effectiveRenderVisible(objectID: id) && source.objects[id]?.name.hasPrefix(StudioStageBuilder.objectNamePrefix) == false
        }
        var all = Set<ObjectID>()
        for id in shown { var next: ObjectID? = id; while let current = next, all.insert(current).inserted { next = source.objects[current]?.parentID } }
        placed = source.objectOrder.filter(all.contains)
        frames = frame.map { $0...$0 } ?? clip.map { $0.startFrame...max($0.startFrame, $0.endFrame) } ?? 0...0
        report.informationalNotes = AdditionalExchange.profile(.abc, direction: .write).notes
        check(selection: selection, frame: frame)
    }

    private mutating func check(selection: Set<ObjectID>?, frame: Int?) {
        func fail(_ message: String) { report.errors.append(.init(code: "exchange.abc", severity: .error, message: message)); report.isBlocked = true }
        guard shown.contains(where: { snapshot.objects[$0]?.kind.meshData != nil || snapshot.objects[$0]?.kind.cameraData != nil }) else { return fail("No visible geometry in scope.") }
        guard frames.count <= MotionClip.maximumFrames else { return fail("The clip is longer than 100,000 frames. Shorten it, or export one frame.") }
        let packet = SceneEvaluator().evaluate(snapshot: snapshot, clipID: clip?.id, frame: frames.lowerBound, quality: .full)
        report.warnings = packet.diagnostics.filter { $0.severity == .warning }
        let errors = packet.diagnostics.filter { $0.severity == .error }
        guard errors.isEmpty else { report.errors = errors; report.isBlocked = true; return }
        let ids = Set(shown)
        if packet.instances.contains(where: { ids.contains($0.objectID) && ($0.hasInvalidModifier || packet.meshes[$0.contentKey]?.isReadOnlyPreview == true) }) { return fail("Resolve invalid geometry or modifiers before exchange.") }

        func loss(_ code: ExchangeLossCode, _ message: String, _ names: [String]) {
            guard !names.isEmpty else { return }
            report.losses.append(.init(code: code, message: message, affectedEntities: names))
            report.requiredLossCodes.insert(code)
        }
        let objects = shown.compactMap { snapshot.objects[$0] }
        loss(.lighting, "Lighting and environment omitted.", objects.filter { $0.kind.lightData != nil }.map(\.name) + (selection == nil && snapshot.environment.preset != .transparent ? ["Environment"] : []))
        loss(.materials, "Alembic has no materials. Shapes, normals and texture maps are kept.", objects.filter { $0.kind.meshData?.materialSlots.contains { $0 != nil } == true }.map(\.name))
        loss(.optics, "Alembic cannot say whether depth of field is on. The focus distance and f-stop are written, but check them in the other app.",
             objects.filter { if case .perspective? = $0.kind.cameraData?.projection { return $0.kind.cameraData?.optics.focus?.isEnabled == true }; return false }.map(\.name))
        loss(.optics, "Orthographic cameras are omitted, because Alembic has none.", objects.filter { if case .orthographic? = $0.kind.cameraData?.projection { return true }; return false }.map(\.name))
        var lights = [String]()
        if frame == nil, let clip { for case .lightIntensity(let id) in clip.actionTargets(in: snapshot) where ids.contains(id) { lights.append(snapshot.objects[id]?.name ?? "") } }
        loss(.animation, "Changing light was omitted.", Set(lights).sorted())
        let rigs = objects.filter { $0.kind.meshData?.skinBinding != nil || $0.kind.meshData?.shapeKeys.isEmpty == false }.map(\.name)
        if frame != nil {
            loss(.animation, "Animation sampled at frame \(frames.lowerBound).", snapshot.clips.values.map(\.name).sorted())
            MeshMotionExport.appendLoss(snapshot, ids: ids, format: "Alembic", frame: frames.lowerBound, to: &report.losses)
        } else {
            loss(.animation, "Bones and shape keys become moving points. They look the same but can no longer be posed.", rigs)
            loss(.animation, "Alembic holds one animation. Only ‘\(clip?.name ?? "")’ is written.", snapshot.clips.values.filter { $0.id != clip?.id }.map(\.name).sorted())
        }
        var extras = ExchangeRegistry.authoringResources(snapshot)
        if snapshot.propertyAnimation != nil { extras.append("Property drivers and curves (their result is written)") }
        loss(.hierarchy, "These editing resources cannot be represented in this file.", extras)
        for item in report.losses { report.requiredLossCodes.insert(item.code) }
    }

    // MARK: - Writing

    /// Everything that gets a sample for each frame.
    private final class Track {
        let values: AlembicWriter.Property?
        let camera: AlembicWriter.Property?
        let object: AlembicWriter.Object
        var shapes = [Shape]()
        init(values: AlembicWriter.Property?, camera: AlembicWriter.Property?, object: AlembicWriter.Object) { (self.values, self.camera, self.object) = (values, camera, object) }
    }

    private final class Shape {
        let points, counts, corners, normals, maps, bounds: AlembicWriter.Property
        init(_ geometry: AlembicWriter.Property) {
            bounds = geometry.scalar(".selfBnds", .double, extent: 6, metadata: "interpretation=box")
            points = geometry.array("P", .float, extent: 3, metadata: "geoScope=vtx;interpretation=point")
            corners = geometry.array(".faceIndices", .int32)
            counts = geometry.array(".faceCounts", .int32)
            normals = geometry.array("N", .float, extent: 3, metadata: "arrayExtent=1;geoScope=fvr;interpretation=normal;isGeomParam=true;podExtent=3;podName=float32_t")
            maps = geometry.array("uv", .float, extent: 2, metadata: "arrayExtent=1;geoScope=fvr;interpretation=vector;isGeomParam=true;podExtent=2;podName=float32_t")
        }
    }

    func write(to url: URL, overwrite: Bool, progress: (Double) -> Void = { _ in }) throws {
        try ExchangeFiles(url).publish(overwrite: overwrite) { temporary in
            guard FileManager.default.createFile(atPath: temporary.path, contents: nil) else { throw ExchangeError.ioFailure("The folder of ‘\(url.lastPathComponent)’ cannot be written to.") }
            let handle = try FileHandle(forWritingTo: temporary)
            defer { try? handle.close() }
            let writer = try AlembicWriter(handle)
            var tracks = [ObjectID: Track](), used = [ObjectID?: UniqueNameAllocator]()
            // Parents come first, whatever the order in the outliner is.
            func track(_ id: ObjectID) throws -> Track? {
                if let known = tracks[id] { return known }
                guard let object = snapshot.objects[id] else { return nil }
                let above = try object.parentID.flatMap(track)
                let name = used[object.parentID, default: UniqueNameAllocator()].allocate(object.name.replacingOccurrences(of: "/", with: "_"), fallback: "Object")
                let (node, form) = (above?.object ?? writer.top).child(name, schema: "AbcGeom_Xform_v3", title: ".xform")
                let inherits = form.scalar(".inherits", .bool, animated: false), ops = form.scalar(".ops", .uint8, metadata: "", animated: false)
                let values = form.scalar(".vals", .double, extent: 16)
                try writer.add([1], to: inherits)
                // One operation: a whole matrix.
                try writer.add([0x30], to: ops)
                try writer.add([1], to: form.scalar("isNotConstantIdentity", .bool, animated: false))
                var lens: AlembicWriter.Property?
                if shown.contains(id), case .perspective? = object.kind.cameraData?.projection {
                    lens = node.child(name + "Shape", schema: "AbcGeom_Camera_v1", title: ".geom").content.scalar(".core", .double, extent: 16)
                }
                let made = Track(values: values, camera: lens, object: node)
                tracks[id] = made
                return made
            }
            for id in placed { _ = try track(id) }

            let evaluator = SceneEvaluator(), wanted = Set(shown), fps = clip?.preciseFPS ?? 24
            for frame in frames {
                try Task.checkCancellation()
                try autoreleasepool {
                    let tick = clip?.tick(atFrame: frame) ?? TimeClock.frameToTicks(frame: frame, fps: 24)
                    let packet = evaluator.evaluate(snapshot: snapshot, clipID: clip?.id, tick: tick, quality: .full)
                    if let error = packet.diagnostics.first(where: { $0.severity == .error }) { throw ExchangeError.invalidInput("Frame \(frame): \(error.message)") }
                    let pose = AnimationEvaluator.evaluate(snapshot: snapshot, clipID: clip?.id, tick: tick)
                    let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: snapshot, pose: pose)
                    for id in placed {
                        guard let track = tracks[id], let world = worlds[id], let object = snapshot.objects[id] else { continue }
                        let above = object.parentID.flatMap { worlds[$0] } ?? matrix_identity_double4x4, m = above.inverse * world
                        guard m.isFinite else { throw ExchangeError.invalidInput("‘\(object.name)’ is below an object without size in frame \(frame), so its place cannot be written.") }
                        try writer.add((0..<4).flatMap { c in (0..<4).map { m[c][$0] } }, to: track.values!)
                        if let lens = track.camera, let camera = object.kind.cameraData, case .perspective(let rest) = camera.projection {
                            let aspect = max(0.01, snapshot.renderSettings.aspectRatio)
                            let optics = CameraOptics.evaluated(camera.optics, of: id, pose: pose, worldMatrices: worlds)
                            // Film and focus are in centimetres.
                            let film = optics.horizontalSpanMM(aspectRatio: aspect) / 10, shift = optics.pictureShift(aspectRatio: aspect)
                            let focus = optics.focus.flatMap { $0.isEnabled ? $0 : nil }
                            let gate = [film / optics.squeeze, shift.x * film, film / aspect, shift.y * film / aspect, optics.squeeze], sharp = [focus?.fStop ?? 5.6, (focus?.distance).map { $0 * 100 } ?? 5]
                            try writer.add([pose.cameraFocalLengths[id] ?? rest] + gate + [0, 0, 0, 0] + sharp + [0, 1 / fps / 2, camera.nearClip, camera.farClip], to: lens)
                        }
                    }
                    var number = [ObjectID: Int]()
                    func add(_ mesh: EvaluatedRenderMesh, _ id: ObjectID, matrices: [simd_double4x4]) throws {
                        guard let track = tracks[id] else { return }
                        let index = number[id, default: 0]
                        number[id] = index + 1
                        if index == track.shapes.count {
                            let name = (snapshot.objects[id]?.name.replacingOccurrences(of: "/", with: "_") ?? "Mesh") + "Shape" + (index == 0 ? "" : "\(index + 1)")
                            let shape = Shape(track.object.child(name, schema: "AbcGeom_PolyMesh_v1", title: ".geom", base: "AbcGeom_GeomBase_v1").content)
                            track.shapes.append(shape)
                            // Shapes that appear later were empty until now.
                            for _ in frames.lowerBound..<frame { try Self.add(nil, [], to: shape, writer) }
                        }
                        try Self.add(mesh, matrices, to: track.shapes[index], writer)
                    }
                    for instance in packet.instances where wanted.contains(instance.objectID) && instance.renderVisible {
                        if let mesh = packet.meshes[instance.contentKey], let world = worlds[instance.objectID] {
                            let own = world.inverse * instance.worldMatrix
                            try add(mesh, instance.objectID, matrices: [own.distance(to: matrix_identity_double4x4) < 1e-9 || !own.isFinite ? matrix_identity_double4x4 : own])
                        }
                    }
                    for batch in packet.instanceBatches where wanted.contains(batch.prototype.objectID) && batch.prototype.renderVisible && !batch.placements.isEmpty {
                        if let mesh = packet.meshes[batch.prototype.contentKey] { try add(mesh, batch.prototype.objectID, matrices: batch.placements.map { ProfileMesh.doubleMatrix($0.localMatrix) }) }
                    }
                    // In the order of the scene. That of a dictionary would give every run another file.
                    for id in placed {
                        guard let track = tracks[id] else { continue }
                        for shape in track.shapes.dropFirst(number[id] ?? 0) { try Self.add(nil, [], to: shape, writer) }
                    }
                }
                progress(Double(frame - frames.lowerBound + 1) / Double(frames.count))
            }
            let start = clip.map { TimeClock.ticksToSeconds($0.tick(atFrame: frames.lowerBound)) } ?? 0
            try writer.finish(rate: fps, start: start, samples: frames.count)
        }
    }

    /// One frame of a mesh, once for each matrix. Without a mesh the frame is empty.
    private static func add(_ mesh: EvaluatedRenderMesh?, _ matrices: [simd_double4x4], to shape: Shape, _ writer: AlembicWriter) throws {
        var points = [Float](), counts = [Int32](), corners = [Int32](), normals = [Float](), maps = [Float]()
        var low = SIMD3<Double>(repeating: .infinity), high = -low
        if let mesh {
            let handle = mesh.meshHandle, shading = mesh.displayMesh
            defer { withExtendedLifetime((handle, shading)) {} }
            struct Corner: Hashable { let face, vertex: UInt64 }
            var smooth = [Corner: SIMD3<Float>](minimumCapacity: shading.vertices.count)
            for vertex in shading.vertices { smooth[Corner(face: vertex.faceID, vertex: vertex.vertexID)] = SIMD3(vertex.normal.x, vertex.normal.y, vertex.normal.z) }
            var index = [UInt64: Int32](minimumCapacity: handle.vertexCount)
            for (i, vertex) in handle.vertices.enumerated() { index[vertex.id] = Int32(i) }
            let all = handle.corners, hasMaps = all.contains { $0.uv.x != 0 || $0.uv.y != 0 }
            for matrix in matrices {
                let offset = Int32(points.count / 3), linear = matrix.upperLeft3x3, turn = linear.inverse.transpose, isMirrored = linear.determinant < 0
                let isPlain = matrix == matrix_identity_double4x4
                for vertex in handle.vertices {
                    let p = isPlain ? SIMD3<Double>(pgVec3d: vertex.position) : matrix.transformPoint(SIMD3(pgVec3d: vertex.position))
                    low = simd_min(low, p); high = simd_max(high, p)
                    points += [Float(p.x), Float(p.y), Float(p.z)]
                }
                for face in handle.faces {
                    counts.append(Int32(face.cornerCount))
                    let range = Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount)
                    // The format turns its faces the other way round.
                    for i in isMirrored ? Array(range) : range.reversed() {
                        let corner = all[i]
                        corners.append(offset + (index[corner.vertexID] ?? 0))
                        var normal = smooth[Corner(face: face.id, vertex: corner.vertexID)] ?? .zero
                        if !isPlain { normal = SIMD3<Float>((turn * SIMD3<Double>(normal)).normalized() ?? .zero) }
                        normals += [normal.x, normal.y, normal.z]
                        if hasMaps { maps += [Float(corner.uv.x), 1 - Float(corner.uv.y)] }
                    }
                }
            }
        }
        func bytes<T>(_ list: [T]) -> Data { list.withUnsafeBytes { Data($0) } }
        if points.isEmpty { (low, high) = (.zero, .zero) }
        try writer.add([low.x, low.y, low.z, high.x, high.y, high.z], to: shape.bounds)
        try writer.add(bytes(points), to: shape.points)
        try writer.add(bytes(corners), to: shape.corners)
        try writer.add(bytes(counts), to: shape.counts)
        try writer.add(bytes(normals), to: shape.normals)
        try writer.add(bytes(maps), to: shape.maps)
    }
}
