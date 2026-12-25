import Metal
@testable import PolyCore
@testable import PolyEvaluation
@testable import PolyExchange
import PolyMetal
import PolyStorage
import XCTest
import simd

/// Geometry nodes, paint layers, sculpt data, bone constraints and edited UVs in one project.
final class ArtistToolTests: XCTestCase {
    private struct Project {
        var scene: DocumentSnapshot
        let body, fence, path, aim: ObjectID
        let rig: SkeletonID
        let clip: ClipID
        let clay: MaterialID
    }

    private func apply(_ commands: [DocumentCommand], _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: commands.count == 1 ? commands[0] : .batch(commands: commands, label: "Set up"), to: scene, selection: .init()).get().snapshot
    }

    private func reopen(_ scene: DocumentSnapshot) throws -> (DocumentSnapshot, PackageManifest) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        return (try PackageReader().read(at: url).snapshot, manifest)
    }

    /// A closed tube of triangles from the ground up, with enough rings to bend.
    private func tube() throws -> MeshHandle {
        let sides = 16, rings = 13
        var points = [SIMD3<Double>](), faces = [UInt32]()
        for r in 0..<rings {
            for s in 0..<sides {
                let a = Double(s) / Double(sides) * 2 * .pi
                points.append([cos(a) * 0.3, Double(r) / Double(rings - 1) * 2, sin(a) * 0.3])
            }
        }
        points += [[0, 0, 0], [0, 2, 0]]
        for r in 0..<(rings - 1) {
            for s in 0..<sides {
                let a = UInt32(r * sides + s), b = UInt32(r * sides + (s + 1) % sides), up = UInt32(sides)
                faces += [a, a + up, b, b, a + up, b + up]
            }
        }
        let low = UInt32(points.count - 2), top = UInt32((rings - 1) * sides)
        for s in 0..<sides {
            let a = UInt32(s), b = UInt32((s + 1) % sides)
            faces += [low, a, b, low + 1, top + b, top + a]
        }
        return try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: .init(repeating: 3, count: faces.count / 3), faceVertexIndices: faces).get().mesh
    }

    /// Everything goes in through document commands, in the order an artist would work.
    private func project() throws -> Project {
        let start = DocumentSnapshot.makeDefault()
        let fence = try XCTUnwrap(start.objectOrder.first { start.objects[$0]?.kind.meshData != nil })
        let path = SceneObject(name: "Path", collectionID: start.rootCollectionID, renderVisible: false, kind: .mesh(.init(meshID: MeshID())))
        let aim = SceneObject(name: "Aim", collectionID: start.rootCollectionID, transform: Transform(translation: [3, 1, 0]), kind: .empty)
        let curve = CurveSource(points: [CurvePoint([0, 0, 0], outgoing: [0, 0.7, 0]), CurvePoint([1, 1.6, 0.4], incoming: [0.2, 1.4, 0.4])], basis: .bezier)

        // UVs: unwrap, turn everything, split some faces off, pack, and pin one face.
        let flat = try tube().uvSmartUnwrap().get().mesh
        let everything = UVSelection(corners: Set(flat.corners.map(\.id)))
        var mesh = try UVEdit.transform(move: [0.05, 0], radians: 0.6, scale: [0.8, 0.8], pivot: nil).apply(to: flat, selection: everything).mesh
        mesh = try UVEdit.split.apply(to: mesh, selection: .init(corners: UVSelection.corners(of: Set(mesh.faces.prefix(8).map(\.id)), on: mesh))).mesh
        mesh = try UVEdit.pack(.init()).apply(to: mesh, selection: .init()).mesh
        XCTAssertNotEqual(mesh.uvCoordinates(), flat.uvCoordinates())
        XCTAssertGreaterThan(try UVLayout(mesh).pieceCount, try UVLayout(flat).pieceCount)
        mesh = try mesh.uvSetPins(cornerIDs: mesh.corners.prefix(3).map(\.id), pinned: true).get().mesh

        // Sculpt: a stamped stroke, then face sets.
        let brush = MultiresBrush(kind: .draw, radius: 0.35, strength: 0.4, options: .init(autoMask: [.cavities], stamp: .init(pattern: .scales)))
        let stroke = try SculptStroke(.mesh(mesh), brush: brush)
        try stroke.run([.init(position: [0.3, 0.8, 0], normal: [1, 0, 0]), .init(position: [0.3, 1.2, 0], normal: [1, 0, 0])], view: [-1, 0, 0])
        mesh = try stroke.finish().mesh
        XCTAssertNotEqual(mesh.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }, flat.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) })

        let clay = MaterialResource(name: "Clay", baseColorFactor: [0.5, 0.5, 0.5, 1])
        let body = SceneObject(name: "Body", collectionID: start.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [clay.id])))
        var scene = try apply([.addGeometry(object: path, source: .curve(curve)), .createMaterial(material: clay), .addObject(object: aim, mesh: nil),
                               .addObject(object: body, mesh: mesh),
                               .setGeometryGraph(objectID: fence, graph: GeometryStarter.fence.graph(path: .object(path.id)))], start)
        scene = try apply([try scene.sculptSurface(mesh.meshID).editing(.fromSharpEdges(angle: 40))], scene)

        // Rig: a chain along the curve whose last bone looks at a moving object.
        var joints = [JointNode]()
        for i in 0..<5 {
            joints.append(JointNode(name: "Tail\(i)", parentJointID: joints.last?.id, restLocalTransform: Transform(translation: i == 0 ? .zero : [0, 0.4, 0]), boneLength: 0.4))
        }
        var rig = SkeletonResource(name: "Tail", joints: joints)
        rig.recomputeInverseBindMatrices()
        rig.rigAuthoring = RigAuthoring()
        try rig.setRelations([
            .init(name: "Follow", jointID: joints[3].id, kind: .splineIK(curve: path.id, chainLength: 4, stretch: false, twistDegrees: 30)),
            .init(name: "Look", jointID: joints[4].id, kind: .dampedTrack(target: .object(aim.id), axis: .posY))])
        let weights = try HeatWeights.solve(mesh: XCTUnwrap(scene.meshes[mesh.meshID]), meshWorldMatrix: scene.worldMatrix(objectID: body.id), skeleton: rig)
        XCTAssertTrue(weights.unsolvedVertexIDs.isEmpty)
        let clip = AnimationClip(name: "Look", fps: 24, startFrame: 0, endFrame: 12)
        func key(_ frame: Int, _ place: SIMD3<Double>) -> DocumentCommand {
            .insertKeyframe(clipID: clip.id, target: .objectTranslation(aim.id), keyframe: .init(tick: clip.tick(atFrame: frame), value: .vec3(place)))
        }
        scene = try apply([.createSkeleton(skeleton: rig), .bindMeshToSkeleton(objectID: body.id, binding: weights.binding), .createClip(clip: clip),
                           key(0, [3, 1, 0]), key(12, [-2, 3, 2])], scene)
        scene.renderSettings.activeClipID = clip.id

        // Paint: two layers with color, finish and height.
        scene = try paint(body.id, in: scene)
        return Project(scene: scene, body: body.id, fence: fence, path: path.id, aim: aim.id, rig: rig.id, clip: clip.id, clay: clay.id)
    }

    private func paint(_ id: ObjectID, in scene: DocumentSnapshot) throws -> DocumentSnapshot {
        let target = try PaintTarget(objectID: id, slot: 0, in: scene, size: 256), surface = try target.surface(in: scene)
        let base = PaintLayer(name: "Base"), rust = PaintLayer(name: "Rust", opacity: 0.7, blend: .multiply), compositor = PaintCompositor(images: target.images)
        // Detail levels have faces of their own.
        let mesh = try XCTUnwrap(scene.objects[id]?.kind.meshData.flatMap { scene.sculpts[$0.meshID]?.activeMesh ?? scene.meshes[$0.meshID] })
        let stack = try target.stack.applying(.add(base)).applying(.add(rust))
            .filling(.object, layer: base.id, values: .init(color: [0.9, 0.1, 0.1], roughness: 0.3), surface: surface, slot: 0, compositor: compositor)
            .filling(.faces(Set(mesh.faces.prefix(mesh.faceCount / 2).map(\.id))), layer: rust.id, values: .init(color: [0.2, 0.9, 0.2], metalness: 1, height: 0.8),
                     surface: surface, slot: 0, compositor: compositor)
        return try apply([target.command("Paint", to: stack, compositor: compositor)], scene)
    }

    private func positions(_ id: ObjectID, _ scene: DocumentSnapshot, frame: Int) throws -> [SIMD3<Float>] {
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: frame)
        XCTAssertFalse(packet.diagnostics.contains { $0.severity == .error }, "\(packet.diagnostics)")
        let instance = try XCTUnwrap(packet.instances.first { $0.objectID == id })
        return points(try XCTUnwrap(packet.meshes[instance.contentKey]).displayMesh)
    }

    private func points(_ mesh: DisplayMeshHandle) -> [SIMD3<Float>] {
        withExtendedLifetime(mesh) { mesh.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) } }
    }

    private func far(_ a: [SIMD3<Float>], _ b: [SIMD3<Float>]) -> Float {
        XCTAssertEqual(a.count, b.count, "The shapes have different points.")
        return a.count == b.count ? zip(a, b).map { simd_distance($0, $1) }.max() ?? 0 : .infinity
    }

    /// Where each bone starts and points. Files do not keep the length of the last bone.
    private func bones(_ scene: DocumentSnapshot, frame: Int) throws -> [String: (head: SIMD3<Double>, aim: SIMD3<Double>)] {
        let clip = try XCTUnwrap(scene.clips.values.first), rig = try XCTUnwrap(scene.skeletons.values.first)
        let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, frame: clip.startFrame + frame).pose
        let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
        return Dictionary(uniqueKeysWithValues: try SkinningEvaluator.checkedSkeleton(rig, pose: pose, objectWorldMatrices: worlds, curves: scene.rigCurves).bones.map { ($0.name, ($0.headWorld, simd_normalize($0.tailWorld - $0.headWorld))) })
    }

    // MARK: One project

    func testOneProjectSurvivesSaveAndReopen() throws {
        let made = try project(), scene = made.scene
        let (opened, manifest) = try reopen(scene)
        XCTAssertTrue(Set(manifest.requiredFeatures).isSuperset(of: ["geometry-scene.v1", "paint-layers.v1", "sculpt-tools.v1", "bone-relations.v1"]), "\(manifest.requiredFeatures)")
        XCTAssertEqual(manifest.minimumReaderVersion, "1.14.0")
        XCTAssertFalse(opened.isReadOnly)
        XCTAssertEqual(opened.semanticHash(), scene.semanticHash())
        XCTAssertEqual(opened.paintStacks, scene.paintStacks)
        XCTAssertEqual(opened.skeletons, scene.skeletons)
        XCTAssertEqual(opened.objects[made.body]?.kind.meshData?.skinBinding, scene.objects[made.body]?.kind.meshData?.skinBinding)
        XCTAssertEqual(opened.objects[made.fence]?.kind.meshData?.geometryGraph, scene.objects[made.fence]?.kind.meshData?.geometryGraph)
        let id = try XCTUnwrap(scene.objects[made.body]?.kind.meshData?.meshID), before = try XCTUnwrap(scene.meshes[id]), after = try XCTUnwrap(opened.meshes[id])
        XCTAssertGreaterThan(Set(before.faceSetValues).count, 1)
        XCTAssertEqual(after.faceSetValues, before.faceSetValues)
        XCTAssertEqual(after.uvCoordinates(), before.uvCoordinates())
        XCTAssertEqual(after.corners.map(\.flags), before.corners.map(\.flags), "Pins stay.")
        for frame in [0, 12] {
            XCTAssertEqual(try positions(made.body, opened, frame: frame), try positions(made.body, scene, frame: frame))
            XCTAssertEqual(try positions(made.fence, opened, frame: frame), try positions(made.fence, scene, frame: frame))
        }
        XCTAssertGreaterThan(far(try positions(made.body, opened, frame: 0), try positions(made.body, opened, frame: 12)), 0.05, "The body moves.")
        // Cleaning up finds nothing that one of the features still needs.
        let clean = try apply([.removeUnusedResources], opened)
        XCTAssertEqual(clean.paintStacks, opened.paintStacks)
        XCTAssertEqual(clean.materials[made.clay], opened.materials[made.clay])
        XCTAssertTrue(opened.paintImageIDs.isSubset(of: Set(clean.images.keys)))
        XCTAssertEqual(try positions(made.fence, clean, frame: 0), try positions(made.fence, opened, frame: 0))
        // Undo in every feature's own way still works on the reopened project.
        let removal = PaintLayersChange.remove(try XCTUnwrap(opened.paintStacks[made.clay]), from: made.clay, keepingMaps: false)
        XCTAssertNil(try apply([.setPaintLayers(removal)], opened).materials[made.clay]?.baseColorTexture)
    }

    func testOneProjectRenders() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No Metal device") }
        let made = try project(), (opened, _) = try reopen(made.scene), renderer = try OffscreenRenderer()
        func picture(_ scene: DocumentSnapshot, _ frame: Int) throws -> [SIMD4<Float>] {
            let packet = SceneEvaluator().evaluate(snapshot: scene, frame: frame, aspectRatio: 1)
            XCTAssertFalse(packet.diagnostics.contains { $0.severity == .error }, "\(packet.diagnostics)")
            return try renderer.renderDiagnosticLinear(packet: packet, width: 160, height: 160, mode: .unlitBaseColor)
        }
        let first = try picture(opened, 0)
        XCTAssertEqual(first, try picture(made.scene, 0), "Reopening changes no pixel.")
        XCTAssertNotEqual(first, try picture(opened, 12), "The rig moves the body.")
        XCTAssertTrue(first.contains { $0.x > 0.5 && $0.y < 0.1 && $0.z < 0.1 } || first.contains { $0.y > $0.x * 1.5 && $0.y > $0.z * 1.5 }, "Paint shows.")
        var bare = opened
        bare.objects[made.fence]?.kind = .empty
        XCTAssertNotEqual(first, try picture(bare, 0), "The nodes show.")
    }

    func testOneProjectExports() throws {
        let made = try project(), scene = made.scene, hash = scene.semanticHash()
        let maps = try XCTUnwrap(scene.paintStacks[made.clay]).maps
        XCTAssertEqual(Set(maps.keys), Set(PaintMap.allCases))
        func painted(_ kinds: [PaintMap]) -> Set<String> { Set(kinds.flatMap { Array(maps[$0]!.values) }.map { scene.images[$0]!.sha256 }) }
        func pixels(_ image: PolyCore.ImageResource) -> [UInt8]? { ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: false)?.bytes }
        for (format, frame) in [(ExchangeFormat.glb, nil), (.fbx, nil), (.usdc, 6 as Int?)] {
            let losses = ExchangeRegistry.preflight(format, snapshot: scene, frame: frame).losses.flatMap(\.affectedEntities)
            XCTAssertTrue(losses.contains { $0.contains("Paint layers") } && losses.contains { $0.contains("Sculpt face sets") }, "\(format) \(losses)")
        }
        let report = GLBExporter.preflightGLBExport(snapshot: scene)
        XCTAssertFalse(report.isBlocked, "\(report.errors)")
        let glb = try GLBImporter.importGLB(data: GLBExporter.exportGLB(snapshot: scene, options: .init(approvedLosses: report.requiredLossCodes)).data).snapshot
        let exporter = FBXExporter(scene, options: .init())
        XCTAssertFalse(exporter.report.isBlocked, "\(exporter.report.errors)")
        let fbx = try FBXImporter.importFBX(data: exporter.scene.encoded(), name: "Artist").snapshot
        // FBX has no place for roughness and metalness, and its report says so.
        XCTAssertTrue(exporter.report.losses.contains { $0.message.contains("roughness") })
        for (name, file, kinds) in [("glb", glb, PaintMap.allCases), ("fbx", fbx, [.color, .normal])] {
            // Bumps are turned on the way out and back again, which packs the same pixels into another PNG. The others keep every byte.
            XCTAssertTrue(Set(file.images.values.map(\.sha256)).isSuperset(of: painted(kinds.filter { $0 != .normal })), "\(name) holds the painted maps.")
            let shades = Set(file.images.values.compactMap(pixels))
            for id in maps[.normal]!.values { XCTAssertTrue(shades.contains(try XCTUnwrap(pixels(scene.images[id]!))), "\(name) holds the painted bumps.") }
            for frame in [0, 6, 12] {
                let a = try bones(scene, frame: frame), b = try bones(file, frame: frame)
                for (bone, place) in a {
                    let other = try XCTUnwrap(b[bone], bone)
                    XCTAssertLessThan(max(simd_distance(place.head, other.head), simd_distance(place.aim, other.aim)), 5e-4, "\(name) \(bone) at \(frame)")
                }
            }
            let shown = try XCTUnwrap(file.objects.values.first { $0.kind.meshData?.skinBinding != nil }).id
            for frame in [0, 12] {
                let a = try span(made.body, scene, frame), b = try span(shown, file, frame)
                XCTAssertLessThan(max(simd_distance(a.low, b.low), simd_distance(a.high, b.high)), 1e-3, "\(name) body at \(frame)")
            }
            // The fence is made by nodes, so the file has far more than its base cube.
            let fence = try XCTUnwrap(file.objects.values.first { $0.name == scene.objects[made.fence]?.name }), own = file.objects.values.filter { $0.id == fence.id || $0.parentID == fence.id }
            XCTAssertGreaterThan(own.compactMap { $0.kind.meshData.flatMap { file.meshes[$0.meshID]?.faceCount } }.reduce(0, +), 12, name)
        }
        // USD carries the bones that follow others as plain motion, Blender says what it cannot store.
        let moving = USDExporter.preflightUSDExport(snapshot: scene)
        XCTAssertFalse(moving.isBlocked, "\(moving.errors)")
        let usd = try USDImporter.importUSD(data: USDExporter.exportUSDZ(snapshot: scene, options: .init(approvedLosses: moving.requiredLossCodes)).0).snapshot
        let copy = try XCTUnwrap(usd.objects.values.first { $0.kind.meshData?.skinBinding != nil }).id
        for frame in [0, 6, 12] {
            let a = try span(made.body, scene, frame), b = try span(copy, usd, frame)
            XCTAssertLessThan(max(simd_distance(a.low, b.low), simd_distance(a.high, b.high)), 1e-3, "usd body at \(frame)")
        }
        XCTAssertFalse(USDExporter.preflightUSDExport(snapshot: scene, options: .init(currentPoseFrame: 6)).isBlocked)
        let blend = BlendSave.preflight(snapshot: scene)
        XCTAssertTrue(blend.isBlocked)
        for word in ["Paint layers", "Follow", "Look", "ace sets"] { XCTAssertTrue(blend.losses.contains { $0.contains(word) }, "\(word): \(blend.losses)") }
        XCTAssertEqual(scene.semanticHash(), hash)
    }

    func testAppendingTheProjectCopiesEveryFeature() throws {
        let made = try project(), source = try apply([.removeUnusedResources], made.scene)
        var shot = DocumentSnapshot.makeEmpty()
        for mode in [LibraryImport.append, .append] {
            shot = try DocumentReducer.apply(command: LibraryService.prepare(mode, source: source, path: "Artist.macpoly", destination: shot).command(), to: shot, selection: .init()).get().snapshot
        }
        XCTAssertEqual(shot.paintStacks.count, 2)
        XCTAssertEqual(shot.skeletons.count, 2)
        for rig in shot.skeletons.values {
            XCTAssertEqual(rig.relations.count, 2)
            for id in rig.relations.compactMap(\.kind.objectID) { XCTAssertNotNil(shot.objects[id]); XCTAssertNotEqual(id, made.path); XCTAssertNotEqual(id, made.aim) }
        }
        let fences = shot.objects.values.compactMap { $0.kind.meshData?.geometryGraph }
        XCTAssertEqual(fences.count, 2)
        XCTAssertEqual(Set(fences.map(\.referencedObjects)).count, 2, "Each copy reads its own curve.")
        for body in shot.objects.values where body.kind.meshData?.skinBinding != nil {
            let data = try XCTUnwrap(body.kind.meshData), mesh = try XCTUnwrap(shot.meshes[data.meshID])
            XCTAssertTrue(mesh.hasFaceSets)
            XCTAssertNotNil(shot.paintStacks[try XCTUnwrap(data.materialSlots.first ?? nil)])
        }
        XCTAssertEqual(try reopen(shot).0.semanticHash(), shot.semanticHash())
    }

    // MARK: Pairs of features

    private func cut(_ scene: DocumentSnapshot, _ id: ObjectID, fill: Bool = false) throws -> DocumentCommand {
        let mesh = try XCTUnwrap(scene.objects[id]?.kind.meshData?.meshID)
        let outline = try ScreenOutline(around: [[-1, 1.7, 0], [1, 1.7, 0], [1, 3, 0], [-1, 3, 0]], towards: [0, 0, -1], world: scene.worldMatrix(objectID: id))
        return try scene.trimmingSculpt(mesh, outline, fill: fill, splitsFaces: true)
    }

    func testTrimmingKeepsPaintAndUVs() throws {
        var made = try project()
        made.scene = try apply([.bindMeshToSkeleton(objectID: made.body, binding: nil)], made.scene)
        let id = try XCTUnwrap(made.scene.objects[made.body]?.kind.meshData?.meshID), old = try XCTUnwrap(made.scene.meshes[id])
        let trimmed = try apply([cut(made.scene, made.body)], made.scene), mesh = try XCTUnwrap(trimmed.meshes[id])
        XCTAssertLessThan(mesh.bounds.max.y, 1.71)
        XCTAssertEqual(trimmed.paintStacks, made.scene.paintStacks)
        XCTAssertEqual(trimmed.materials[made.clay], made.scene.materials[made.clay])
        XCTAssertEqual(mesh.uvLayers.map(\.id), old.uvLayers.map(\.id))
        // Untouched faces keep their places in the painted map.
        func places(_ mesh: MeshHandle) throws -> [UInt64: [SIMD2<Float>]] {
            let uv = try XCTUnwrap(mesh.uvCoordinates())
            return Dictionary(uniqueKeysWithValues: mesh.faces.map { ($0.id, Array(uv[Int($0.cornerStart)..<Int($0.cornerStart + $0.cornerCount)])) })
        }
        let before = try places(old), after = try places(mesh), low = Set(old.vertices.filter { $0.position.y < 1.5 }.map(\.id))
        var same = 0
        for face in old.faces where old.corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)].allSatisfy({ low.contains($0.vertexID) }) {
            XCTAssertEqual(after[face.id], before[face.id])
            same += 1
        }
        XCTAssertGreaterThan(same, 100)
        // Painting goes on after the cut, and everything is still there after a save.
        let more = try paintAgain(made.body, trimmed)
        XCTAssertEqual(try reopen(more).0.semanticHash(), more.semanticHash())
    }

    private func paintAgain(_ id: ObjectID, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        let target = try PaintTarget(objectID: id, slot: 0, in: scene), compositor = PaintCompositor(images: target.images)
        let layer = try XCTUnwrap(target.stack.layers.last)
        let stack = try target.stack.filling(.object, layer: layer.id, values: .init(color: [0, 0, 1]), surface: target.surface(in: scene), slot: 0, compositor: compositor)
        return try apply([target.command("Paint", to: stack, compositor: compositor)], scene)
    }

    /// Points along a cut have no weights and would stay behind in a pose, so a rigged mesh is refused with a reason.
    func testTrimmingARiggedMeshIsRefused() throws {
        let made = try project()
        for fill in [false, true] {
            XCTAssertThrowsError(try cut(made.scene, made.body, fill: fill)) { XCTAssertTrue($0.localizedDescription.contains("skin weights"), "\($0)") }
        }
        var shaped = try apply([.bindMeshToSkeleton(objectID: made.body, binding: nil)], made.scene)
        XCTAssertNoThrow(try cut(shaped, made.body))
        guard var object = shaped.objects[made.body], case .mesh(var data) = object.kind, let point = shaped.meshes[data.meshID]?.vertices.first?.id else { return XCTFail("The body is a mesh.") }
        data.shapeKeys = [ShapeKey(name: "Smile", vertexDeltas: [point: [0, 0.1, 0]])]
        object.kind = .mesh(data)
        shaped.objects[made.body] = object
        XCTAssertThrowsError(try cut(shaped, made.body))
    }

    func testSculptingAndFaceSetsKeepWeightsAndPaint() throws {
        let made = try project(), id = try XCTUnwrap(made.scene.objects[made.body]?.kind.meshData?.meshID)
        for kind in [SculptBrushKind.blob, .layer, .faceSet] {
            let stroke = try SculptStroke(.mesh(XCTUnwrap(made.scene.meshes[id])), brush: .init(kind: kind, radius: 0.3, strength: 0.5))
            try stroke.run([.init(position: [0.3, 1, 0], normal: [1, 0, 0])], view: [-1, 0, 0])
            let scene = try apply([.replaceMesh(meshID: id, newMesh: stroke.finish().mesh, label: "Stroke")], made.scene)
            let data = try XCTUnwrap(scene.objects[made.body]?.kind.meshData), mesh = try XCTUnwrap(scene.meshes[id])
            XCTAssertNotEqual(mesh.contentHashHex, made.scene.meshes[id]?.contentHashHex, "\(kind)")
            XCTAssertTrue(mesh.vertices.allSatisfy { data.skinBinding?.vertexWeights[$0.id] != nil }, "\(kind)")
            XCTAssertEqual(mesh.uvCoordinates(), made.scene.meshes[id]?.uvCoordinates(), "\(kind)")
            XCTAssertEqual(scene.paintStacks, made.scene.paintStacks)
            XCTAssertGreaterThan(far(try positions(made.body, scene, frame: 0), try positions(made.body, scene, frame: 12)), 0.05)
        }
    }

    func testUVEditsKeepPaintSetsAndWeights() throws {
        let made = try project(), id = try XCTUnwrap(made.scene.objects[made.body]?.kind.meshData?.meshID), old = try XCTUnwrap(made.scene.meshes[id])
        let all = UVSelection(corners: Set(old.corners.map(\.id))), some = UVSelection(corners: UVSelection.corners(of: Set(old.faces.dropFirst(40).prefix(12).map(\.id)), on: old))
        let edits: [(UVEdit, UVSelection)] = [(.transform(move: [0.02, 0.01], radians: 0.2, scale: [0.9, 0.9], pivot: nil), all), (.split, some), (.stitch, all), (.weld, all),
                                              (.relax(keepBorders: true), all), (.turnToLongestEdge, all), (.turnUpright(up: [0, 1, 0]), all), (.pack(.init()), .init())]
        var meshes = [try old.uvSmartUnwrap().get().mesh, try old.uvSmartUnwrap().get().mesh.copyingUVs(from: old)]
        for (edit, selection) in edits { meshes.append(try edit.apply(to: old, selection: selection).mesh) }
        for mesh in meshes {
            let scene = try apply([.replaceMesh(meshID: id, newMesh: mesh, label: "Edit UVs")], made.scene)
            XCTAssertEqual(scene.meshes[id]?.faceSetValues, old.faceSetValues)
            XCTAssertEqual(mesh.vertices.map(\.id), old.vertices.map(\.id))
            XCTAssertEqual(scene.paintStacks, made.scene.paintStacks)
            XCTAssertTrue(mesh.vertices.allSatisfy { scene.objects[made.body]?.kind.meshData?.skinBinding?.vertexWeights[$0.id] != nil })
            let more = try paintAgain(made.body, scene)
            XCTAssertEqual(try reopen(more).0.semanticHash(), more.semanticHash())
        }
        // The map that holds the paint cannot vanish below it.
        var extra = try old.addingUVLayer(name: "Second")
        extra = try extra.activatingUVLayer(old.renderUVLayerID)
        let scene = try apply([.replaceMesh(meshID: id, newMesh: extra, label: "Add UV Map")], made.scene)
        XCTAssertEqual(scene.paintStacks, made.scene.paintStacks)
        XCTAssertEqual(scene.materials[made.clay], made.scene.materials[made.clay])
    }

    /// Another object whose nodes bring in the posed body.
    private func reader(_ made: Project) throws -> (DocumentSnapshot, ObjectID) { try reader(made.scene, made.body) }

    private func reader(_ scene: DocumentSnapshot, _ body: ObjectID) throws -> (DocumentSnapshot, ObjectID) {
        let cube = MeshHandle.cube(size: .one), host = SceneObject(name: "Copy", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: cube.meshID)))
        var info = GeometryNode.fresh(.objectInfo)
        info.parameters["object"] = .string(body.uuidString)
        info.parameters["asInstance"] = .bool(false)
        let out = GeometryNode(name: "Out", kind: .groupOutput)
        let graph = GeometryNodeGraph(nodes: [info, out], links: [NodeLink(fromNodeID: info.id, fromSocket: "Geometry", toNodeID: out.id, toSocket: "Geometry")], formatVersion: 2)
        return (try apply([.addObject(object: host, mesh: cube), .setGeometryGraph(objectID: host.id, graph: graph)], scene), host.id)
    }

    func testNodesReadThePosedAndPaintedMesh() throws {
        let made = try project(), (scene, host) = try reader(made)
        let first = try positions(host, scene, frame: 0), last = try positions(host, scene, frame: 12)
        XCTAssertGreaterThan(far(first, last), 0.05, "Nodes see the pose of each frame.")
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0), instance = try XCTUnwrap(packet.instances.first { $0.objectID == host })
        XCTAssertTrue(instance.materialSlots.contains(made.clay), "The painted material comes along.")
        // One evaluator that saw frame 0 does not hand it out for frame 12.
        let evaluator = SceneEvaluator()
        _ = evaluator.evaluate(snapshot: scene, frame: 0)
        let warm = evaluator.evaluate(snapshot: scene, frame: 12), shown = try XCTUnwrap(warm.instances.first { $0.objectID == host })
        XCTAssertEqual(points(try XCTUnwrap(warm.meshes[shown.contentKey]).displayMesh), last)
        XCTAssertEqual(try reopen(scene).0.semanticHash(), scene.semanticHash())
    }

    /// A file that plays the rig but holds a still copy of the body would lose motion without a word.
    func testExportsNameNodesThatReadAPosedMesh() throws {
        let made = try project(), (scene, host) = try reader(made)
        XCTAssertGreaterThan(far(try positions(host, scene, frame: 0), try positions(host, scene, frame: 12)), 0.05)
        let reports = [("glb", GLBExporter.preflightGLBExport(snapshot: scene)), ("fbx", FBXExporter(scene, options: .init()).report)]
        // Only a bone relation bends the body here. No joint has keys of its own.
        for (name, report) in reports {
            XCTAssertTrue(report.errors.contains { $0.message.contains("nodes that read the changing object") }, "\(name): \(report.errors.map(\.message)) \(report.losses.map(\.message))")
        }
        // The same when keyed bone scale is all that bends the body.
        var rig = try XCTUnwrap(scene.skeletons[made.rig])
        try rig.setRelations(Array(rig.relations.prefix(1)))
        let clip = try XCTUnwrap(scene.clips[made.clip]), joint = rig.joints[2].id
        let scaled = try apply([.updateSkeleton(skeleton: rig)] + [(0, 1.0), (12, 1.6)].map { frame, size in
            .insertKeyframe(clipID: clip.id, target: .jointScale(rig.id, joint), keyframe: .init(tick: clip.tick(atFrame: frame), value: .vec3([size, 1, size])))
        }, scene)
        XCTAssertGreaterThan(far(try positions(host, scaled, frame: 0), try positions(host, scaled, frame: 12)), 0.01)
        XCTAssertTrue(GLBExporter.preflightGLBExport(snapshot: scaled).errors.contains { $0.message.contains("nodes that read the changing object") })
        let still = GLBExporter.preflightGLBExport(snapshot: scene, options: .init(currentPoseFrame: 12))
        XCTAssertFalse(still.isBlocked, "\(still.errors)")
    }

    /// Runs the body's own mesh through these nodes, one after the other.
    private func running(_ nodes: [GeometryNode], _ made: Project) throws -> DocumentSnapshot {
        let row = [GeometryNode(name: "In", kind: .groupInput)] + nodes + [GeometryNode(name: "Out", kind: .groupOutput)]
        let links = zip(row, row.dropFirst()).map { NodeLink(fromNodeID: $0.id, fromSocket: "Geometry", toNodeID: $1.id, toSocket: "Geometry") }
        return try apply([.setGeometryGraph(objectID: made.body, graph: GeometryNodeGraph(nodes: row, links: links, formatVersion: 2))], made.scene)
    }

    private func moving() -> GeometryNode {
        var move = GeometryNode.fresh(.setPosition)
        move.parameters["offset"] = .vec3([0, 0.5, 0])
        return move
    }

    /// The body alone, written and read again. A frame makes a single pose.
    private func file(_ format: String, _ scene: DocumentSnapshot, _ id: ObjectID, frame: Int?) throws -> DocumentSnapshot {
        let all = Set(ExchangeLossCode.allCases)
        switch format {
        case "GLB":
            return try GLBImporter.importGLB(data: GLBExporter.exportGLB(snapshot: scene, options: .init(selectedObjectIDs: [id], currentPoseFrame: frame, approvedLosses: all)).data).snapshot
        case "FBX":
            let export = FBXExporter(scene, options: .init(selection: [id], frame: frame, convention: .unreal))
            if export.report.isBlocked { throw ExchangeError.blocked(export.report) }
            return try FBXImporter.importFBX(data: export.scene.encoded(), name: "Body").snapshot
        default:
            return try USDImporter.importUSD(data: USDExporter.exportUSDZ(snapshot: scene, options: .init(selectedObjectIDs: [id], currentPoseFrame: frame, approvedLosses: all)).0).snapshot
        }
    }

    /// How far the box around the body in the file is from the one in the scene.
    private func gap(_ scene: DocumentSnapshot, _ id: ObjectID, _ file: DocumentSnapshot, frame: Int, fileFrame: Int) throws -> Float {
        let copy = try XCTUnwrap(file.objects.values.first { $0.kind.meshData != nil }).id
        let a = try span(id, scene, frame), b = try span(copy, file, fileFrame)
        return max(simd_distance(a.low, b.low), simd_distance(a.high, b.high))
    }

    func testNodesOnThePosedAndPaintedMeshItself() throws {
        let made = try project(), scene = try running([moving()], made)
        XCTAssertGreaterThan(far(try positions(made.body, scene, frame: 0), try positions(made.body, scene, frame: 12)), 0.05)
        let more = try paintAgain(made.body, scene)
        XCTAssertNotEqual(more.paintStacks, scene.paintStacks)
        XCTAssertEqual(try reopen(more).0.semanticHash(), more.semanticHash())
        // The scene runs the nodes on the bent shape. A skin in a file would bend their result instead.
        for (name, report) in [("GLB", GLBExporter.preflightGLBExport(snapshot: scene)), ("FBX", FBXExporter(scene, options: .init()).report)] {
            let found = report.errors.filter { $0.targetEntity == made.body.uuidString }
            XCTAssertEqual(found.map(\.message), ["Cannot export geometry nodes that change the posed shape on 'Body' as animated TRS."], name)
            XCTAssertEqual(found.first?.suggestedAction, "Export a single evaluated pose.")
        }
        for format in ["GLB", "FBX", "USD"] {
            for frame in [0, 12] {
                XCTAssertLessThan(try gap(scene, made.body, file(format, scene, made.body, frame: frame), frame: frame, fileFrame: 0), 1e-3, "\(format) at \(frame)")
            }
        }
        // No skeleton can carry these nodes, so USD holds the finished shape of every frame and says so.
        var rig = try XCTUnwrap(scene.skeletons[made.rig])
        try rig.setRelations([])
        let clip = try XCTUnwrap(scene.clips[made.clip]), joint = rig.joints[2].id
        let keyed = try apply([.updateSkeleton(skeleton: rig)] + [(0, 40.0), (12, -70)].map { frame, angle in
            .insertKeyframe(clipID: clip.id, target: .jointRotation(rig.id, joint), keyframe: .init(tick: clip.tick(atFrame: frame), value: .quat(Quatd(axis: [0, 0, 1], angleDegrees: angle))))
        }, scene)
        XCTAssertGreaterThan(far(try positions(made.body, keyed, frame: 0), try positions(made.body, keyed, frame: 12)), 0.05)
        let whole = try file("USD", keyed, made.body, frame: nil)
        for frame in [0, 5, 12] { XCTAssertLessThan(try gap(keyed, made.body, whole, frame: frame, fileFrame: frame), 1e-3, "USD at \(frame)") }
        XCTAssertTrue(USDExporter.preflightUSDExport(snapshot: keyed).losses.contains { $0.code == .animation && $0.affectedEntities == ["Body"] && $0.message.contains("change the posed shape") })
        XCTAssertTrue(GLBExporter.preflightGLBExport(snapshot: keyed).errors.contains { $0.message.contains("change the posed shape on 'Body'") })
    }

    /// Nodes that leave the points in place give the same shape before and after the bones, so the file keeps its skin.
    func testNodesThatKeepThePosedPointsStillExportWithASkin() throws {
        let made = try project()
        var smooth = GeometryNode.fresh(.shadeSmooth), muted = moving()
        smooth.parameters["smooth"] = .bool(true)
        muted.muted = true
        var paint = GeometryNode.fresh(.storeValue)
        paint.parameters.merge(["name": .string("Coat"), "pointColors": .bool(true)]) { $1 }
        paint.fields = .init(nodes: [.init("red", .constant, value: .color(SIMD4(1, 0, 0, 1)))], outputs: ["value": "red"])
        let scene = try running([smooth, muted, paint], made)
        for format in ["GLB", "FBX"] {
            let copy = try file(format, scene, made.body, frame: nil)
            XCTAssertTrue(copy.objects.values.contains { $0.kind.meshData?.skinBinding != nil }, format)
            XCTAssertTrue(copy.meshes.values.contains { mesh in mesh.colorLayers.contains { mesh.cornerColors(layerID: $0.id)?.first == SIMD4(1, 0, 0, 1) } }, "\(format) keeps the stored color")
            for frame in [0, 12] {
                XCTAssertLessThan(try gap(scene, made.body, copy, frame: frame, fileFrame: frame), 2e-3, "\(format) at \(frame)")
            }
        }
    }

    /// A box sculpted at four levels, with faces that a stroke folded over themselves.
    private func folded() throws -> (scene: DocumentSnapshot, box: ObjectID, cage: MeshHandle, sculpt: MultiresSculpt) {
        let start = DocumentSnapshot.makeDefault(), box = try XCTUnwrap(start.objectOrder.first { start.objects[$0]?.kind.meshData != nil })
        let cage = try XCTUnwrap(start.objects[box]?.kind.meshData.flatMap { start.meshes[$0.meshID] }), flat = try MultiresSculpt(cage: cage, levels: 4)
        let points = flat.activeMesh.vertices.map { SIMD3<Double>($0.position.x, $0.position.y, $0.position.z) }
        let top = points.max { $0.z + 0.2 * $0.x < $1.z + 0.2 * $1.x }!, size = simd_length(top)
        let sculpt = try flat.applying(MultiresBrush(kind: .twist, radius: 0.4 * size, strength: 1),
                                       samples: .init(repeating: SculptSample(position: top, normal: top / size, pressure: 1), count: 30), cage: cage)
        XCTAssertTrue(sculpt.activeMesh.hasFolds)
        return (try apply([.setMultires(meshID: cage.meshID, sculpt: sculpt)], start), box, cage, sculpt)
    }

    func testPaintUVsWeightsAndNodesWorkOnAFoldedLevel() throws {
        let made = try folded(), level = made.sculpt, id = made.cage.meshID
        let shown = try positions(made.box, made.scene, frame: 0)
        // Paint covers the split faces too.
        let painted = try paint(made.box, in: made.scene)
        XCTAssertEqual(painted.sculpts[id], level)
        let more = try paintAgain(made.box, painted)
        XCTAssertNotEqual(more.paintStacks, painted.paintStacks)
        XCTAssertEqual(try reopen(more).0.semanticHash(), more.semanticHash())
        // New UVs go on the cage. The levels either follow or the edit says why not.
        let box = made.cage, all = UVSelection(corners: Set(box.corners.map(\.id)))
        let turned = try UVEdit.transform(move: [0.02, 0], radians: 0.4, scale: [0.7, 0.7], pivot: nil).apply(to: box, selection: all).mesh
        do {
            let scene = try apply([.replaceMesh(meshID: id, newMesh: turned, label: "Rotate UVs")], painted)
            XCTAssertEqual(try positions(made.box, scene, frame: 0).count, shown.count)
            XCTAssertEqual(scene.sculpts[id]?.activeMesh.hasFolds, true)
        } catch { XCTAssertTrue(error.localizedDescription.contains("sculpt"), "\(error)") }
        // Bones may move live levels. Every point follows them, also on the folded faces.
        let rig = SkeletonResource.makeTwoBoneRig(origin: [0, -1, 0]), turn = Quatd(axis: [0, 0, 1], angleDegrees: 40)
        for mesh in [made.cage, level.surface] {
            let binding = MeshSkinBinding.computeAutomaticWeights(mesh: mesh, meshWorldMatrix: made.scene.worldMatrix(objectID: made.box), skeleton: rig)
            let bound = try apply([.createSkeleton(skeleton: rig), .bindMeshToSkeleton(objectID: made.box, binding: binding)], painted)
            XCTAssertEqual(bound.sculpts[id], level)
            XCTAssertLessThan(far(try positions(made.box, bound, frame: 0), shown), 1e-5)
            let turned = try apply([.poseJoint(skeletonID: rig.id, jointID: rig.joints[0].id, transform: Transform(translation: [0, -1, 0], rotation: turn))], bound)
            let whole = shown.map { p in SIMD3<Float>(SIMD3<Double>(0, -1, 0) + turn.rotate(SIMD3<Double>(p) - SIMD3(0, -1, 0))) }
            XCTAssertLessThan(far(try positions(made.box, turned, frame: 0), whole), 1e-5, "A point stayed behind when everything turned.")
            let bent = try apply([.poseJoint(skeletonID: rig.id, jointID: rig.joints[1].id, transform: Transform(translation: [0, 1, 0], rotation: turn))], bound)
            XCTAssertGreaterThan(far(try positions(made.box, bent, frame: 0), shown), 0.1)
            XCTAssertEqual(try reopen(bent).0.semanticHash(), bent.semanticHash())
        }
        // Nodes never go on live levels, folded or not. The reason says what to do instead.
        let row = [GeometryNode(name: "In", kind: .groupInput), moving(), GeometryNode(name: "Out", kind: .groupOutput)]
        let links = zip(row, row.dropFirst()).map { NodeLink(fromNodeID: $0.id, fromSocket: "Geometry", toNodeID: $1.id, toSocket: "Geometry") }
        XCTAssertThrowsError(try apply([.setGeometryGraph(objectID: made.box, graph: GeometryNodeGraph(nodes: row, links: links, formatVersion: 2))], painted)) {
            XCTAssertTrue($0.localizedDescription.contains("Use a separate mesh copy"), "\($0)")
        }
        // Nodes on another object read the split surface.
        let (scene, host) = try reader(painted, made.box)
        XCTAssertEqual(try positions(host, scene, frame: 0).count, shown.count)
        XCTAssertEqual(try reopen(scene).0.semanticHash(), scene.semanticHash())
    }

    /// What a detail copy adds is the split surface. It has to stand on its own, without the levels.
    func testADetailCopyOfAFoldedLevelIsAnOrdinaryMesh() throws {
        let made = try folded(), copy = made.sculpt.surface.clone(withNewID: MeshID())
        XCTAssertTrue(copy.validate().isValid && !copy.hasFolds)
        let object = SceneObject(name: "Copy", collectionID: made.scene.rootCollectionID, kind: .mesh(.init(meshID: copy.meshID)))
        let scene = try apply([.addObject(object: object, mesh: copy)], made.scene)
        let some = copy.faces.prefix(4).map(\.id)
        let edits: [(String, () throws -> MeshHandle)] = [
            ("triangulate", { try copy.commitTriangulate().get().mesh }),
            ("extrude", { try copy.extrudeRegion(faceIDs: some, distance: 0.05).get().mesh }),
            ("delete", { try copy.deleteElements(domain: .face, elementIDs: some).get().mesh }),
            ("move", { try copy.rebuildingWithPositions(copy.vertices.map { SIMD3($0.position.x, $0.position.y * 1.1, $0.position.z) }).get() }),
            ("unwrap", { try copy.uvSmartUnwrap().get().mesh })
        ]
        for (name, edit) in edits {
            do {
                let mesh = try edit()
                XCTAssertTrue(mesh.validate().isValid, name)
                _ = try apply([.replaceMesh(meshID: copy.meshID, newMesh: mesh.clone(withNewID: copy.meshID), label: name)], scene)
            } catch { XCTFail("\(name): \(error)") }
        }
        // Subdividing rounds the creases of strong folds into crossing faces. It may refuse, never return a broken mesh.
        switch copy.applySubdivide(levels: 1, preserveBoundaries: true) {
        case .success(let result): XCTAssertTrue(result.mesh.validate().isValid)
        case .failure(let error): XCTAssertTrue(error.localizedDescription.contains("crosses itself"), "\(error)")
        }
        // Applying modifiers, painting and saving treat it like any mesh.
        let bend = ModifierSpec(kind: .simpleDeform(mode: .twist, axis: .y, angleDegrees: 20, factor: 0.2))
        let shaped = try apply([.addModifier(objectID: object.id, modifier: bend)], scene)
        let applied = try ModifierStackEvaluator.applyThrough(modifierID: bend.id, on: object.id, snapshot: shaped, clipID: nil, frame: 0)
        XCTAssertNoThrow(try apply([.applyModifiersThrough(objectID: object.id, modifierID: bend.id, evaluatedMesh: applied.mesh)], shaped))
        let painted = try paint(object.id, in: scene)
        XCTAssertEqual(try reopen(painted).0.semanticHash(), painted.semanticHash())
    }

    /// Folds alone ask for the newer reader. Levels without them are stored as before.
    func testOnlyFoldedLevelsAskForTheNewReader() throws {
        let made = try folded()
        let manifest = try reopen(made.scene).1
        XCTAssertEqual(manifest.minimumReaderVersion, "1.14.0")
        XCTAssertTrue(manifest.requiredFeatures.contains(PackageFeature.sculptTools.rawValue))
        let flat = try MultiresSculpt(cage: made.cage, levels: 4), plain = try reopen(apply([.setMultires(meshID: made.cage.meshID, sculpt: flat)], made.scene)).1
        XCTAssertEqual(plain.minimumReaderVersion, "1.6.0")
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(flat.record), as: UTF8.self).contains("folded"))
    }

    /// The corners of the box around an object, in the space of the scene.
    private func span(_ id: ObjectID, _ scene: DocumentSnapshot, _ frame: Int) throws -> (low: SIMD3<Float>, high: SIMD3<Float>) {
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: frame)
        let instance = try XCTUnwrap(packet.instances.first { $0.objectID == id })
        let all = points(try XCTUnwrap(packet.meshes[instance.contentKey]).displayMesh).map { SIMD3<Float>(instance.worldMatrix.transformPoint(SIMD3<Double>($0))) }
        return (all.reduce(all[0]) { simd_min($0, $1) }, all.reduce(all[0]) { simd_max($0, $1) })
    }

    func testTheCurveOfBonesAndNodesCannotVanish() throws {
        let made = try project()
        XCTAssertThrowsError(try apply([.deleteObjects(objectIDs: [made.path], keepChildren: false)], made.scene))
        XCTAssertThrowsError(try apply([.deleteObjects(objectIDs: [made.aim], keepChildren: false)], made.scene))
        // Moving one point bends both.
        guard case .curve(var source)? = made.scene.geometrySources[try XCTUnwrap(made.scene.objects[made.path]?.kind.meshData?.meshID)] else { return XCTFail("The path is a curve.") }
        source.points[1].position += [0, 0, 0.6]
        let bent = try apply([.reviseGeometry(objectID: made.path, source: .curve(source))], made.scene)
        XCTAssertGreaterThan(far(try positions(made.body, bent, frame: 0), try positions(made.body, made.scene, frame: 0)), 0.05)
        XCTAssertGreaterThan(far(try positions(made.fence, bent, frame: 0), try positions(made.fence, made.scene, frame: 0)), 0.05)
    }

    func testDuplicatingTheBodyKeepsEverything() throws {
        let made = try project()
        let scene = try apply([.duplicateObjects(objectIDs: [made.body], linked: false, offset: [2, 0, 0])], made.scene)
        let copy = try XCTUnwrap(scene.objects.values.first { made.scene.objects[$0.id] == nil }), data = try XCTUnwrap(copy.kind.meshData), old = try XCTUnwrap(made.scene.objects[made.body]?.kind.meshData)
        XCTAssertEqual(data.materialSlots, old.materialSlots)
        XCTAssertEqual(data.skinBinding, old.skinBinding)
        XCTAssertEqual(scene.meshes[data.meshID]?.faceSetValues, made.scene.meshes[old.meshID]?.faceSetValues)
        XCTAssertEqual(try reopen(scene).0.semanticHash(), scene.semanticHash())
    }

    func testUVEditsOnTheCageOfADetailSculptKeepShapeSetsAndPaint() throws {
        var scene = DocumentSnapshot.makeEmpty(name: "Levels")
        let clay = MaterialResource(name: "Clay"), cage = try MeshHandle.cube(size: .one).uvSmartUnwrap().get().mesh
        let host = SceneObject(name: "Host", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: cage.meshID, materialSlots: [clay.id])))
        scene = try apply([.createMaterial(material: clay), .addObject(object: host, mesh: cage), .setMultires(meshID: cage.meshID, sculpt: MultiresSculpt(cage: cage, levels: 3))], scene)
        for kind in [SculptBrushKind.draw, .faceSet] {
            let stroke = try SculptStroke(.levels(XCTUnwrap(scene.sculpts[cage.meshID]), cage: cage), brush: .init(kind: kind, radius: 0.3, strength: 0.6))
            try stroke.run([.init(position: [0, 0.5, 0], normal: [0, 1, 0])], view: [0, -1, 0])
            guard case .levels(let result) = try stroke.finish() else { return XCTFail("Levels stay levels.") }
            scene = try apply([.setMultires(meshID: cage.meshID, sculpt: result)], scene)
        }
        scene = try paint(host.id, in: scene)
        let before = try XCTUnwrap(scene.sculpts[cage.meshID]), all = UVSelection(corners: Set(cage.corners.map(\.id)))
        XCTAssertGreaterThan(Set(before.activeMesh.faceSetValues).count, 1)
        let turned = try UVEdit.transform(move: .zero, radians: 0.3, scale: [0.7, 0.7], pivot: nil).apply(to: cage, selection: all).mesh
        let edited = try apply([.replaceMesh(meshID: cage.meshID, newMesh: turned, label: "Move UVs")], scene), after = try XCTUnwrap(edited.sculpts[cage.meshID])
        XCTAssertEqual(after.activeMesh.faceSetValues, before.activeMesh.faceSetValues)
        XCTAssertNotEqual(after.activeMesh.uvCoordinates(), before.activeMesh.uvCoordinates(), "The levels follow the cage.")
        XCTAssertEqual(try span(host.id, edited, 0).high, try span(host.id, scene, 0).high)
        // Levels round the cube, so its plain top is lower than the cage.
        let plain = try apply([.setMultires(meshID: cage.meshID, sculpt: MultiresSculpt(cage: turned, levels: 3))], edited)
        XCTAssertGreaterThan(try span(host.id, edited, 0).high.y, try span(host.id, plain, 0).high.y + 0.01, "The stroke stays.")
        XCTAssertEqual(edited.paintStacks, scene.paintStacks)
        XCTAssertEqual(try reopen(edited).0.semanticHash(), edited.semanticHash())
    }

    func testShowingAFaceSetShowsItOnEveryLevel() throws {
        var scene = DocumentSnapshot.makeEmpty(name: "Levels")
        let cage = MeshHandle.cube(size: .one)
        let host = SceneObject(name: "Host", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: cage.meshID)))
        let plain = try MultiresSculpt(cage: cage, levels: 3), half = plain.activeMesh.faceCount / 2
        let split = try plain.settingFaceSetValues((0..<2 * half).map { UInt32($0 < half ? 1 : 2) << MeshHandle.faceSetShift })
        scene = try apply([.addObject(object: host, mesh: cage), .setMultires(meshID: cage.meshID, sculpt: split)], scene)
        func hidden(_ scene: DocumentSnapshot) throws -> [Bool] {
            try XCTUnwrap(scene.sculpts[cage.meshID]).record.levels.map { $0.faceSets.contains(where: \.hidden) }
        }
        XCTAssertEqual(try hidden(scene), [false, false, false])
        scene = try apply([scene.sculptSurface(cage.meshID).editing(.hide(2))], scene)
        XCTAssertEqual(try hidden(scene), [true, true, true])
        scene = try apply([scene.sculptSurface(cage.meshID).editing(.show(2))], scene)
        XCTAssertEqual(try hidden(scene), [false, false, false])
        XCTAssertEqual(scene.sculpts[cage.meshID]?.faceSetValues, split.faceSetValues)
    }

    func testUndoAndRedoCrossEveryFeature() throws {
        let made = try project(), id = try XCTUnwrap(made.scene.objects[made.body]?.kind.meshData?.meshID)
        let history = TransactionHistory(initialSnapshot: made.scene)
        var hashes = [made.scene.semanticHash()]
        func step(_ name: String, _ make: (DocumentSnapshot) throws -> DocumentCommand) throws {
            let result = history.commit(command: try make(history.currentSnapshot))
            XCTAssertTrue(result.isCommitted, "\(result)")
            let hash = history.currentSnapshot.semanticHash()
            XCTAssertFalse(hashes.contains(hash), "‘\(name)’ changed nothing.")
            hashes.append(hash)
        }
        func paintStep(_ color: SIMD3<Double>) throws {
            try step("paint") { scene in
                let target = try PaintTarget(objectID: made.body, slot: 0, in: scene), compositor = PaintCompositor(images: target.images), layer = try XCTUnwrap(target.stack.layers.last)
                return try target.command("Paint", to: target.stack.filling(.object, layer: layer.id, values: .init(color: color), surface: target.surface(in: scene), slot: 0, compositor: compositor), compositor: compositor)
            }
        }
        try paintStep([0, 0, 1])
        try step("pack") { scene in
            let mesh = try XCTUnwrap(scene.meshes[id])
            // The map is packed already. Packing alone would give the same layout again.
            let all = UVSelection(corners: Set(mesh.corners.map(\.id)))
            let turned = try UVEdit.transform(move: .zero, radians: 0.5, scale: [1, 0.6], pivot: nil).apply(to: mesh, selection: all).mesh
            return .replaceMesh(meshID: id, newMesh: try UVEdit.pack(.init()).apply(to: turned, selection: .init()).mesh, label: "Pack UV Pieces")
        }
        try step("face sets") { try $0.sculptSurface(id).editing(.fromParts) }
        try step("relations") { scene in
            var rig = try XCTUnwrap(scene.skeletons[made.rig])
            try rig.setRelations(Array(rig.relations.prefix(1)))
            return .updateSkeleton(skeleton: rig)
        }
        try step("nodes") { _ in .setGeometryGraph(objectID: made.fence, graph: GeometryStarter.vine.graph(path: .object(made.path))) }
        try paintStep([1, 1, 0])
        try step("remove paint") { scene in .setPaintLayers(.remove(try XCTUnwrap(scene.paintStacks[made.clay]), from: made.clay, keepingMaps: false)) }
        for hash in hashes.dropLast().reversed() { XCTAssertNoThrow(try history.undo().get()); XCTAssertEqual(history.currentSnapshot.semanticHash(), hash) }
        for hash in hashes.dropFirst() { XCTAssertNoThrow(try history.redo().get()); XCTAssertEqual(history.currentSnapshot.semanticHash(), hash) }
    }
}
