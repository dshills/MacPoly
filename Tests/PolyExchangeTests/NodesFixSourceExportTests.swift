import XCTest
import simd
import PolyCore
import PolyEvaluation
@testable import PolyExchange

/// A host reads another object through its nodes. A file with motion must not hold a still copy of a source that changes.
final class NodesFixSourceExportTests: XCTestCase {
    private struct Scene {
        var doc = DocumentSnapshot.makeEmpty()
        var host = ObjectID(), hero = ObjectID(), other = ObjectID()
        let clip = AnimationClip(name: "Act", endFrame: 24)
        let rig = SkeletonResource.makeTwoBoneRig(origin: [0, -1, 0])
        let shape = ShapeKeyID()

        var end: Int64 { clip.tick(atFrame: 24) }

        mutating func apply(_ commands: DocumentCommand...) throws {
            doc = try DocumentReducer.apply(command: .batch(commands: commands, label: "Edit"), to: doc, selection: .init()).get().snapshot
        }

        mutating func add(_ name: String, _ size: SIMD3<Double>, at place: SIMD3<Double>, visible: Bool = false) throws -> ObjectID {
            let mesh = MeshHandle.cube(size: size)
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, transform: Transform(translation: place),
                                     renderVisible: visible, kind: .mesh(.init(meshID: mesh.meshID)))
            try apply(.addObject(object: object, mesh: mesh))
            return object.id
        }

        func reading(_ settings: [String: NodeValue], _ kind: GeometryNodeKind = .objectInfo) -> GeometryNodeGraph {
            var info = GeometryNode.fresh(kind)
            for (key, value) in settings { info.parameters[key] = value }
            info.parameters["asInstance"] = .bool(false)
            let out = GeometryNode(name: "Out", kind: .groupOutput)
            return GeometryNodeGraph(nodes: [info, out], links: [NodeLink(fromNodeID: info.id, fromSocket: "Geometry", toNodeID: out.id, toSocket: "Geometry")],
                                     formatVersion: 2)
        }

        init(clips: Bool = true) throws {
            host = try add("Host", .one, at: .zero, visible: true)
            hero = try add("Hero", [0.4, 2, 0.4], at: .zero)
            other = try add("Other", [0.5, 0.5, 0.5], at: [0.2, 0.9, 0])
            try apply(.setGeometryGraph(objectID: host, graph: reading(["object": .string(hero.uuidString)])))
            if clips {
                try apply(.createClip(clip: clip))
                doc.renderSettings.activeClipID = clip.id
            }
        }

        mutating func edit(_ id: ObjectID, _ change: (inout MeshObjectData) -> Void) {
            guard var data = doc.objects[id]?.kind.meshData else { return XCTFail("No mesh") }
            change(&data)
            doc.objects[id]?.kind = .mesh(data)
        }

        mutating func skin(posed: Bool = false) {
            var skeleton = rig
            if posed { skeleton.poseOverrides[rig.joints[1].id] = bent }
            doc.skeletons[rig.id] = skeleton
            guard let id = doc.objects[hero]?.kind.meshData?.meshID, let mesh = doc.meshes[id] else { return XCTFail("No mesh") }
            let binding = MeshSkinBinding.computeAutomaticWeights(mesh: mesh, meshWorldMatrix: matrix_identity_double4x4, skeleton: rig)
            edit(hero) { $0.skinBinding = binding }
        }

        var bent: Transform {
            var local = rig.joints[1].restLocalTransform
            local.rotation = Quatd(axis: [0, 0, 1], angleDegrees: 90)
            return local
        }

        mutating func addShape(weight: Double = 0) {
            guard let id = doc.objects[hero]?.kind.meshData?.meshID, let mesh = doc.meshes[id] else { return XCTFail("No mesh") }
            let key = ShapeKey(id: shape, name: "Wide", weight: weight,
                               vertexDeltas: Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3($0.position.x * 4, 0, 0)) }))
            edit(hero) { $0.shapeKeys = [key] }
        }

        mutating func track(_ target: TrackTarget, _ from: KeyframeValue, _ to: KeyframeValue) {
            let track = AnimationTrack(target: target, keyframes: [
                .init(tick: 0, value: from, interpolation: .linear), .init(tick: end, value: to, interpolation: .linear)])
            doc.clips[clip.id]?.tracks.append(track)
        }

        mutating func key(_ target: AnimatedPath, _ from: Double, _ to: Double) {
            var program = doc.propertyAnimation ?? .init()
            program.curves.append(.init(clipID: clip.id, target: target, keys: [
                .init(tick: 0, value: .scalar(from), interpolation: .linear), .init(tick: end, value: .scalar(to), interpolation: .linear)]))
            doc.propertyAnimation = program
        }

        func reports(alone: Bool = true) -> [(String, ExchangeConversionReport)] {
            let ids: Set<ObjectID>? = alone ? [host] : nil
            return [("GLB", preflightGLBExport(snapshot: doc, options: .init(selectedObjectIDs: ids))),
                    ("FBX", FBXExporter(doc, options: .init(selection: ids, convention: .unreal)).report),
                    ("USD", USDExporter.preflightUSDExport(snapshot: doc, options: .init(selectedObjectIDs: ids)))]
        }
    }

    private func blocks(_ name: String, _ part: String = "geometry nodes", line: UInt = #line, _ change: (inout Scene) throws -> Void) throws {
        var scene = try Scene()
        try change(&scene)
        for (format, report) in scene.reports() {
            XCTAssertTrue(report.errors.contains { $0.message.contains(part) && $0.message.contains("'Host'") && $0.targetEntity == scene.host.uuidString },
                          "\(format), \(name): \(report.errors.map(\.message))", line: line)
        }
    }

    private func passes(_ name: String, clips: Bool = true, line: UInt = #line, _ change: (inout Scene) throws -> Void) throws {
        var scene = try Scene(clips: clips)
        try change(&scene)
        for (format, report) in scene.reports() {
            XCTAssertEqual(report.errors.map(\.message), [], "\(format), \(name)", line: line)
        }
    }

    func testASourceDeformedByItsSkeletonIsNamed() throws {
        let part = "geometry nodes that read the changing object 'Hero'"
        try blocks("joint track", part) { $0.skin(); $0.track(.jointRotation($0.rig.id, $0.rig.joints[1].id), .quat(.identity), .quat($0.bent.rotation)) }
        try blocks("joint property", part) { $0.skin(); $0.key(.init($0.rig.id.rawValue, .jointX, element: $0.rig.joints[1].id.rawValue), 0, 1) }
        try blocks("moving IK target", part) { scene in
            scene.skin()
            var skeleton = scene.rig
            skeleton.ikConstraints = [IKConstraint(endEffectorJointID: scene.rig.joints[2].id, targetObjectID: scene.other)]
            scene.doc.skeletons[skeleton.id] = skeleton
            scene.track(.objectTranslation(scene.other), .vec3([0, 1, 0]), .vec3([1, 0, 0]))
        }
    }

    func testASourceWithAChangingShapeIsNamed() throws {
        let part = "geometry nodes that read the changing object 'Hero'"
        try blocks("shape track", part) { $0.addShape(); $0.track(.shapeKeyWeight($0.hero, $0.shape), .scalar(0), .scalar(1)) }
        try blocks("shape property", part) { $0.addShape(); $0.key(.init($0.hero.rawValue, .shapeWeight, element: $0.shape.rawValue), 0, 1) }
        try blocks("shape driver", part) { scene in
            scene.addShape()
            scene.doc.propertyAnimation = .init(drivers: [.init(target: .init(scene.hero.rawValue, .shapeWeight, element: scene.shape.rawValue), expression: "time")])
        }
        try blocks("keyed modifier", part) { scene in
            let bevel = ModifierSpec(kind: .bevel(width: 0.02, segments: 1, filter: .all, angleDegrees: 30))
            scene.edit(scene.hero) { $0.modifiers = [bevel] }
            scene.key(.init(scene.hero.rawValue, .bevelWidth, element: bevel.id.rawValue), 0.01, 0.05)
        }
        try blocks("particles", part) { scene in
            scene.edit(scene.hero) { $0.modifiers = [ModifierSpec(kind: .particleEmitter(
                preset: ParticlePresetKind.allCases[0], count: 4, speed: 1, spreadDegrees: 10, gravity: 1, particleSize: 0.1, lifetime: 1, seed: 1, keepBase: true))] }
        }
        try blocks("moving cutter", part) { scene in
            let target = scene.other
            scene.edit(scene.hero) { $0.modifiers = [ModifierSpec(kind: .boolean(operation: .difference, targetObjectID: target))] }
            scene.track(.objectTranslation(target), .vec3([0.2, 0.9, 0]), .vec3([0.2, 0, 0]))
        }
        try blocks("cutter moved by a property", part) { scene in
            let target = scene.other
            scene.edit(scene.hero) { $0.modifiers = [ModifierSpec(kind: .boolean(operation: .difference, targetObjectID: target))] }
            scene.key(.init(target.rawValue, .locationY), 0.9, 0)
        }
    }

    func testEveryWayToMoveASourceIsNamed() throws {
        let part = "geometry nodes that follow a moving object"
        try blocks("track", part) { $0.track(.objectTranslation($0.hero), .vec3(.zero), .vec3([1, 0, 0])) }
        try blocks("property curve", part) { $0.key(.init($0.hero.rawValue, .locationX), 0, 1) }
        try blocks("driver", part) { $0.doc.propertyAnimation = .init(drivers: [.init(target: .init($0.hero.rawValue, .scaleY), expression: "1 + time")]) }
        try blocks("constraint", part) { scene in
            let (hero, target) = (scene.hero, scene.other)
            scene.doc.objects[hero]?.constraints = [ObjectConstraint(name: "Copy", kind: .copyLocation(
                targetObjectID: target, useX: true, useY: true, useZ: true, offset: .zero))]
            scene.key(.init(scene.other.rawValue, .locationX), 0, 1)
        }
        try blocks("orbit", part) { scene in
            let (hero, target) = (scene.hero, scene.other)
            scene.doc.objects[hero]?.constraints = [ObjectConstraint(name: "Orbit", kind: .orbitAround(
                targetObjectID: target, radius: 2, speedDegreesPerSecond: 90, axis: .y, phaseDegrees: 0))]
        }
        try blocks("parent", part) { scene in
            try scene.apply(.reparentObject(objectID: scene.hero, newParentID: scene.other))
            scene.key(.init(scene.other.rawValue, .locationX), 0, 1)
        }
        try blocks("tied to the scene under a shared parent", part) { scene in
            try scene.apply(.reparentObject(objectID: scene.hero, newParentID: scene.other), .reparentObject(objectID: scene.host, newParentID: scene.other))
            let hero = scene.hero
            scene.doc.objects[hero]?.constraints = [ObjectConstraint(name: "Limit", kind: .limitLocation(min: .zero, max: .one))]
            scene.key(.init(scene.other.rawValue, .locationX), 0, 1)
        }
        try blocks("the host itself", part) { $0.key(.init($0.host.rawValue, .locationX), 0, 1) }
    }

    func testChainsAndCollectionsAreFollowed() throws {
        let part = "geometry nodes that read the changing object 'Hero'"
        try blocks("chain", part) { scene in
            try scene.apply(.setGeometryGraph(objectID: scene.other, graph: scene.reading(["object": .string(scene.hero.uuidString)])),
                            .setGeometryGraph(objectID: scene.host, graph: scene.reading(["object": .string(scene.other.uuidString)])))
            scene.addShape()
            scene.track(.shapeKeyWeight(scene.hero, scene.shape), .scalar(0), .scalar(1))
        }
        try blocks("collection", part) { scene in
            let group = CollectionID()
            try scene.apply(.createCollection(name: "Group", id: group))
            let hero = scene.hero
            scene.doc.objects[hero]?.collectionID = group
            try scene.apply(.setGeometryGraph(objectID: scene.host, graph: scene.reading(["collection": .string(group.uuidString)], .collectionInfo)))
            scene.addShape()
            scene.track(.shapeKeyWeight(scene.hero, scene.shape), .scalar(0), .scalar(1))
        }
    }

    func testStillSourcesExportAsBefore() throws {
        try passes("plain") { _ in }
        try passes("skin at rest") { $0.skin() }
        try passes("unused shape") { $0.addShape() }
        try passes("still cutter") { scene in
            let target = scene.other
            scene.edit(scene.hero) { $0.modifiers = [ModifierSpec(kind: .boolean(operation: .difference, targetObjectID: target))] }
        }
        try passes("something else moves") { scene in
            let id = try scene.add("Bird", .one, at: [9, 0, 0])
            scene.track(.objectTranslation(id), .vec3(.zero), .vec3([1, 0, 0]))
            scene.key(.init(scene.other.rawValue, .locationX), 0, 1)
        }
        try passes("carried by a shared parent") { scene in
            try scene.apply(.reparentObject(objectID: scene.hero, newParentID: scene.other), .reparentObject(objectID: scene.host, newParentID: scene.other))
            scene.key(.init(scene.other.rawValue, .locationX), 0, 1)
        }
        try passes("carried by the host") { scene in
            try scene.apply(.reparentObject(objectID: scene.hero, newParentID: scene.host))
            scene.key(.init(scene.host.rawValue, .locationX), 0, 1)
        }
        // In its own space only the shape counts.
        try passes("own space") { scene in
            try scene.apply(.setGeometryGraph(objectID: scene.host, graph: scene.reading(["object": .string(scene.hero.uuidString), "space": .string("original")])))
            scene.track(.objectTranslation(scene.hero), .vec3(.zero), .vec3([1, 0, 0]))
        }
    }

    /// Files with a rig hold base shapes, so a still pose of a source would vanish as well.
    func testAStillPoseOfASourceIsNamedWhereTheFileWouldDropIt() throws {
        for shaped in [false, true] {
            var scene = try Scene(clips: false)
            if shaped { scene.addShape(weight: 1) } else { scene.skin(posed: true) }
            for (format, report) in scene.reports() {
                let named = report.errors.contains { $0.message.contains("geometry nodes that read the posed object 'Hero' on 'Host'") }
                XCTAssertEqual(named, format != "USD", "\(format), shaped \(shaped): \(report.errors.map(\.message))")
                XCTAssertEqual(report.isBlocked, format != "USD", "\(format), shaped \(shaped)")
            }
        }
    }

    func testASinglePoseHoldsTheSourceAtThatFrame() throws {
        for shaped in [false, true] {
            var scene = try Scene()
            if shaped {
                scene.addShape()
                scene.track(.shapeKeyWeight(scene.hero, scene.shape), .scalar(0), .scalar(1))
            } else {
                scene.skin()
                scene.track(.jointRotation(scene.rig.id, scene.rig.joints[1].id), .quat(.identity), .quat(scene.bent.rotation))
            }
            let packet = SceneEvaluator().evaluate(snapshot: scene.doc, clipID: scene.clip.id, frame: 12, quality: .full)
            let shown = try XCTUnwrap(packet.instances.first { $0.objectID == scene.host }.flatMap { packet.meshes[$0.contentKey]?.meshHandle.bounds })
            XCTAssertGreaterThan(shown.max.x - shown.min.x, 0.6, "The pose at frame 12 is not the base shape")
            func check(_ found: BoundingBox3d?, _ format: String) throws {
                let box = try XCTUnwrap(found, format)
                XCTAssertLessThan(simd_distance(box.min, shown.min) + simd_distance(box.max, shown.max), 1e-4, "\(format), shaped \(shaped)")
            }
            let all = Set(ExchangeLossCode.allCases)
            let glb = try importGLB(data: exportGLB(snapshot: scene.doc, options: .init(selectedObjectIDs: [scene.host], currentPoseFrame: 12, approvedLosses: all)).data)
            try check(glb.snapshot.meshes.values.first?.bounds, "GLB")
            let fbx = FBXExporter(scene.doc, options: .init(selection: [scene.host], frame: 12, convention: .unreal))
            XCTAssertEqual(fbx.report.errors.map(\.message), [])
            let points = try XCTUnwrap(fbx.scene.geometries.first?.points)
            try check(BoundingBox3d(min: points.reduce(points[0], simd_min), max: points.reduce(points[0], simd_max)), "FBX")
            let usd = try USDExporter.exportUSDA(snapshot: scene.doc, options: .init(selectedObjectIDs: [scene.host], currentPoseFrame: 12, approvedLosses: all)).usdaString
            let line = try XCTUnwrap(usd.components(separatedBy: "\n").first { $0.contains("point3f[] points = [") })
            let numbers = line.components(separatedBy: CharacterSet(charactersIn: "0123456789.-+eE").inverted).dropFirst().compactMap(Double.init).filter { $0 != 3 }
            let extent = numbers.map(abs).max() ?? 0
            XCTAssertEqual(extent, max(simd_abs(shown.min).max(), simd_abs(shown.max).max()), accuracy: 1e-4, "USD, shaped \(shaped)")
        }
    }
}
