import CoreGraphics
import Foundation
import ImageIO
import PolyCore
import PolyGeometry
import XCTest
import simd

/// Authored numbers shared by the GLB and FBX tests and the Blender and Godot checks.
enum GameAssetFixtures {
    /// A placed ball with two generated levels and one collision shape of every kind.
    static func prop(name: String = "Crate", levels: [DetailLevel]? = nil, collisions: [CollisionShape]? = nil) -> (DocumentSnapshot, ObjectID) {
        var doc = empty("Prop")
        let ball = MeshHandle.uvSphere(radius: 1, segments: 32, rings: 16)
        let id = add(ball, name: name, to: &doc,
                     transform: Transform(translation: [1, 2, 3], rotation: Quatd(axis: [0, 1, 0], angleRadians: .pi / 2)))
        doc.objects[id]?.gameAsset = GameAssetSpec(
            levels: levels ?? [
                .init(source: .reduced(ratio: 0.5), screenCoverage: 0.4),
                .init(source: .reduced(ratio: 0.2), screenCoverage: 0.1)
            ],
            cullCoverage: (levels?.isEmpty ?? false) ? 0 : 0.02,
            collisions: collisions ?? [
                .init(geometry: .box(size: [1, 2, 3]), transform: Transform(translation: [0, 0.5, 0], rotation: Quatd(axis: [0, 0, 1], angleRadians: .pi / 2))),
                .init(geometry: .sphere(radius: 0.75), transform: Transform(translation: [0, 0, 2])),
                .init(geometry: .capsule(radius: 0.25, height: 2)),
                .init(geometry: .convexHull(source: nil)),
                .init(geometry: .mesh(source: nil))
            ])
        return (doc, id)
    }

    struct Arm {
        var doc: DocumentSnapshot
        let object: ObjectID
        let skeleton: SkeletonResource
        let shape: ShapeKeyID
    }

    /// A two-bone cylinder from y 0 to 2. The elbow at y 1 bends 90 degrees about Z over
    /// 12 frames at 24 fps while "Flex" rises from 0 to 1 and pushes the top out by 0.5 in Z.
    static func arm(levels: Bool = false) -> Arm {
        var doc = empty("Arm")
        let mesh = cylinder(radius: 0.2, height: 2, segments: 12, rings: 8)
        let skeleton = SkeletonResource.makeTwoBoneRig(name: "ArmRig")
        doc.skeletons[skeleton.id] = skeleton
        var weights = [UInt64: VertexSkinInfluence]()
        var deltas = [UInt64: SIMD3<Double>]()
        for v in mesh.vertices {
            // Linear blend across the middle half: 0 at y 0.5, 1 at y 1.5.
            let lower = Float(min(1, max(0, v.position.y - 0.5)))
            weights[v.id] = VertexSkinInfluence(jointIndices: [0, 1, 0, 0], weights: [1 - lower, lower, 0, 0])
            if v.position.y > 1.9 { deltas[v.id] = [0, 0, 0.5] }
        }
        let flex = ShapeKey(name: "Flex", weight: 0, vertexDeltas: deltas)
        let id = add(mesh, name: "Arm", to: &doc, skin: MeshSkinBinding(skeletonID: skeleton.id, vertexWeights: weights), shapes: [flex])
        if levels {
            doc.objects[id]?.gameAsset = GameAssetSpec(levels: [.init(source: .reduced(ratio: 0.5), screenCoverage: 0.25)])
        }
        func tick(_ frame: Int) -> Int64 { TimeClock.frameToTicks(frame: frame, fps: 24) }
        let clip = AnimationClip(name: "Bend", fps: 24, startFrame: 0, endFrame: 12, tracks: [
            AnimationTrack(target: .jointRotation(skeleton.id, skeleton.joints[1].id), keyframes: [
                Keyframe(tick: tick(0), value: .quat(.identity), interpolation: .linear),
                Keyframe(tick: tick(12), value: .quat(Quatd(axis: [0, 0, 1], angleRadians: .pi / 2)), interpolation: .linear)
            ]),
            AnimationTrack(target: .shapeKeyWeight(id, flex.id), keyframes: [
                Keyframe(tick: tick(0), value: .scalar(0), interpolation: .linear),
                Keyframe(tick: tick(12), value: .scalar(1), interpolation: .linear)
            ])
        ])
        doc.clips[clip.id] = clip
        doc.renderSettings.activeClipID = clip.id
        return Arm(doc: doc, object: id, skeleton: skeleton, shape: flex.id)
    }

    /// A turned rig bound to a turned, offset mesh, and a cart that turns three quarters while
    /// its scaled wheel spins. Two clips. Nothing here is axis aligned.
    static func motion() -> DocumentSnapshot {
        var doc = empty("Motion")
        var skeleton = SkeletonResource.makeTwoBoneRig(name: "Crane", origin: [0.5, 0, 0.2])
        skeleton.joints[0].restLocalTransform.rotation = Quatd(axis: simd_normalize([1, 2, 3]), angleRadians: 0.6)
        skeleton.joints[1].restLocalTransform.rotation = Quatd(axis: [1, 0, 0], angleRadians: 0.3)
        skeleton.recomputeInverseBindMatrices()
        doc.skeletons[skeleton.id] = skeleton
        let mesh = cylinder(radius: 0.2, height: 2, segments: 12, rings: 8)
        let place = Transform(translation: [0.4, 0.1, 0.3], rotation: Quatd(axis: simd_normalize([1, 2, 2]), angleRadians: 0.5), scale: [1, 1.2, 0.8])
        add(mesh, name: "Boom", to: &doc, transform: place,
            skin: .computeAutomaticWeights(mesh: mesh, meshWorldMatrix: place.matrix, skeleton: skeleton))
        let cart = add(.cube(size: [1, 0.2, 2]), name: "Cart", to: &doc, transform: Transform(translation: [3, 0, 0]))
        let wheel = add(.cylinder(radius: 0.3, height: 0.1, segments: 12), name: "Wheel", to: &doc,
                        transform: Transform(translation: [0.6, -0.1, 0.8], rotation: Quatd(axis: [0, 0, 1], angleRadians: .pi / 2), scale: [1, 2, 1]), parent: cart)
        func tick(_ frame: Int) -> Int64 { TimeClock.frameToTicks(frame: frame, fps: 30) }
        func turn(_ target: TrackTarget, _ axis: SIMD3<Double>, _ step: Double, from base: Quatd = .identity) -> AnimationTrack {
            AnimationTrack(target: target, keyframes: (0...3).map {
                Keyframe(tick: tick(10 + $0 * 8), value: .quat(Quatd(axis: axis, angleRadians: Double($0) * step) * base), interpolation: .linear)
            })
        }
        let first = AnimationClip(name: "Drive", fps: 30, startFrame: 10, endFrame: 34, tracks: [
            turn(.objectRotation(cart), [0, 1, 0], .pi / 2),
            AnimationTrack(target: .objectTranslation(cart), keyframes: [
                Keyframe(tick: tick(10), value: .vec3([3, 0, 0]), interpolation: .linear),
                Keyframe(tick: tick(34), value: .vec3([3, 1, 4]), interpolation: .linear)]),
            turn(.objectRotation(wheel), simd_normalize([1, 1, 0]), 1),
            turn(.jointRotation(skeleton.id, skeleton.joints[0].id), simd_normalize([0, 1, 1]), 0.5, from: skeleton.joints[0].restLocalTransform.rotation),
            turn(.jointRotation(skeleton.id, skeleton.joints[1].id), simd_normalize([1, 0, 1]), 0.4)
        ])
        let second = AnimationClip(name: "Idle", fps: 30, startFrame: 10, endFrame: 34, tracks: [turn(.objectRotation(wheel), [0, 1, 0], 0.2)])
        doc.clips = [first.id: first, second.id: second]
        doc.renderSettings.activeClipID = first.id
        return doc
    }

    /// Two upright quads meeting at a right angle. The first is plain orange, the second carries a
    /// 2 by 2 texture and texture coordinates that cover the top half of the image.
    static func materials() throws -> DocumentSnapshot {
        var doc = empty("Paint")
        let pixels = Data([255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 255, 255])
        let provider = try XCTUnwrap(CGDataProvider(data: pixels as CFData))
        let picture = try XCTUnwrap(CGImage(width: 2, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 8,
            space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let bytes = NSMutableData()
        let writer = try XCTUnwrap(CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(writer, picture, nil)
        XCTAssertTrue(CGImageDestinationFinalize(writer))
        let image = ImageResource(name: "Checks", format: .png, width: 2, height: 2, encodedBytes: bytes as Data)
        doc.images[image.id] = image
        let orange = MaterialResource(name: "Orange", baseColorFactor: [0.8, 0.4, 0.1, 1], metallicFactor: 0.25, roughnessFactor: 0.4)
        let checks = MaterialResource(name: "Checks", baseColorFactor: [1, 1, 1, 1], baseColorTexture: TextureBinding(imageID: image.id))
        doc.materials = [orange.id: orange, checks.id: checks]
        let uv: [SIMD2<Float>] = [[0, 0.5], [1, 0.5], [1, 0], [0, 0]]
        let mesh = try MeshHandle.buildFromRaw(
            positions: [[0, 0, 0], [1, 0, 0], [1, 1, 0], [0, 1, 0], [1, 0, -1], [1, 1, -1]],
            faceCornerCounts: [4, 4], faceVertexIndices: [0, 1, 2, 3, 1, 4, 5, 2], cornerUVs: uv + uv, faceMaterialSlots: [0, 1]).get().mesh
        add(mesh, name: "Corner", to: &doc, slots: [orange.id, checks.id])
        return doc
    }

    static func empty(_ name: String) -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty(name: name)
        doc.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0)
        return doc
    }

    @discardableResult
    static func add(_ mesh: MeshHandle, name: String, to doc: inout DocumentSnapshot, transform: Transform = .identity,
                    parent: ObjectID? = nil, slots: [MaterialID?] = [], skin: MeshSkinBinding? = nil, shapes: [ShapeKey] = []) -> ObjectID {
        doc.meshes[mesh.meshID] = mesh
        doc.meshNames[mesh.meshID] = name
        let object = SceneObject(name: name, collectionID: doc.rootCollectionID, parentID: parent, transform: transform,
                                 kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: slots, modifiers: [],
                                                            skinBinding: skin, shapeKeys: shapes)))
        doc.objects[object.id] = object
        doc.objectOrder.append(object.id)
        doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        return object.id
    }

    static func cylinder(radius: Double, height: Double, segments: Int, rings: Int) -> MeshHandle {
        var positions = [SIMD3<Double>](), counts = [UInt32](), corners = [UInt32]()
        for r in 0...rings {
            for s in 0..<segments {
                let angle = 2 * Double.pi * Double(s) / Double(segments)
                positions.append([cos(angle) * radius, height * Double(r) / Double(rings), sin(angle) * radius])
            }
        }
        for r in 0..<rings {
            for s in 0..<segments {
                let next = (s + 1) % segments
                counts.append(4)
                corners += [r * segments + s, (r + 1) * segments + s, (r + 1) * segments + next, r * segments + next].map(UInt32.init)
            }
        }
        counts += [UInt32(segments), UInt32(segments)]
        corners += (0..<segments).map(UInt32.init)
        corners += (0..<segments).reversed().map { UInt32(rings * segments + $0) }
        return try! MeshHandle.buildFromRaw(positions: positions, faceCornerCounts: counts, faceVertexIndices: corners).get().mesh
    }

    /// Set MACPOLY_ASSET_DIR to write files for Scripts/Parity/game_assets_*.
    static func outputFolder() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["MACPOLY_ASSET_DIR"] else {
            throw XCTSkip("Set MACPOLY_ASSET_DIR to write files for the independent readers.")
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
}
