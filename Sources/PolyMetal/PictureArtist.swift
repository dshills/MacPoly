import CoreGraphics
import Foundation
import ImageIO
import PolyCore
import PolyEvaluation
import simd

/// What a small picture shows.
public enum PictureSubject: Sendable {
    /// Clay in a deep tone stands out on a light tile, and in a pale tone on a dark one.
    case mesh(@Sendable () throws -> MeshHandle, deep: Bool = false)
    /// One shape of a face, seen from the front and framed around the part that changes.
    case shape(@Sendable () throws -> MeshHandle, around: BoundingBox3d, slots: [MaterialResource?], images: [ImageID: PolyCore.ImageResource])
    case material(MaterialResource, images: [ImageID: ImageResource] = [:])
    case sky(EnvironmentPreset)
    /// Two balls, one matte and one like a mirror, that show what light a world gives.
    case world(EnvironmentSettings, images: [ImageID: ImageResource])
    case scene(@Sendable () throws -> DocumentSnapshot)
    /// A scene that fills a tile of this shape, width by height, such as a standing person on a tall one.
    case filling(@Sendable () throws -> DocumentSnapshot, aspect: Double, frame: Int = 0, azimuth: Double? = nil, region: BoundingBox3d? = nil)
    /// A scene through its own camera, in evening light.
    case photo(@Sendable () throws -> DocumentSnapshot, aspect: Double)
    /// A scene with one ball, seen as closely as a material.
    case ball(@Sendable () throws -> DocumentSnapshot)
}

/// Draws small pictures of shapes, materials, worlds and assets, for the app and for agents.
public actor PictureArtist {
    private var renderer: OffscreenRenderer?
    private let evaluator = SceneEvaluator()

    public init() {}

    public func draw(_ subject: PictureSubject, side: Int = 224) throws -> CGImage? {
        let renderer = try self.renderer ?? OffscreenRenderer()
        self.renderer = renderer
        if case .photo(let make, let shape) = subject {
            let plain = try make(), scene = ViewLight.lit(plain, named: "goldenHour") ?? plain
            let width = 560, height = Int(560 / shape)
            let packet = evaluator.evaluate(snapshot: scene, frame: 0, quality: .full, cameraObjectID: scene.renderSettings.activeCameraID, aspectRatio: shape)
            let output = try renderer.renderFrame(packet: packet, settings: RenderSettings(width: width, height: height, samplesPerPixel: 4), shadingMode: .sceneLit)
            return CGImageSourceCreateWithData(output.pngData as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        }
        var scene = DocumentSnapshot.makeEmpty(name: "Picture")
        var size = (width: side, height: side)
        var shading = ShadingMode.materialPreview
        var eye = SIMD3<Double>(0.52, 0.40, 0.82)
        var target = SIMD3<Double>.zero
        var lens = 60.0
        var margin = 1.02
        var transparent = true
        var part: BoundingBox3d?
        var frame = 0

        func add(_ mesh: MeshHandle, _ material: MaterialResource) {
            let object = SceneObject(name: "Subject", collectionID: scene.rootCollectionID,
                                     kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material.id])))
            scene.meshes[mesh.meshID] = mesh
            scene.materials[material.id] = material
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
        }

        switch subject {
        case .mesh(let make, let deep):
            add(try make(), MaterialResource(name: "Clay", baseColorFactor: deep ? SIMD4(0.075, 0.11, 0.18, 1) : SIMD4(0.62, 0.66, 0.74, 1),
                                             metallicFactor: 0, roughnessFactor: 0.55))
        case .shape(let make, let region, let slots, let images):
            let mesh = try make()
            // A mesh without a material gets a warm tone, so that the face still reads as a face.
            let plain = MaterialResource(name: "Plain", baseColorFactor: SIMD4(0.86, 0.62, 0.50, 1), metallicFactor: 0, roughnessFactor: 0.5)
            let worn = slots.isEmpty ? [plain] : slots.map { $0 ?? plain }
            scene.images = images
            for material in worn { scene.materials[material.id] = material }
            let object = SceneObject(name: "Subject", collectionID: scene.rootCollectionID,
                                     kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: worn.map { $0.id })))
            scene.meshes[mesh.meshID] = mesh
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            eye = SIMD3(0.16, 0.05, 1)
            part = region
        case .material(let material, let images):
            scene.images = images
            // The picture stands for all copies, not for one that happens to be dark.
            var material = material
            material.copyVariety = nil
            add(MeshHandle.uvSphere(radius: 1, segments: 64, rings: 32), material)
            lens = 70
            margin = 0.66 // Bounds are a box around the ball, so the ball itself is smaller.
        case .scene(let make): scene = try make()
        case .photo: return nil // Drawn above.
        case .filling(let make, let shape, let sample, let azimuth, let region):
            part = region
            scene = try make()
            frame = sample
            if let azimuth, azimuth.isFinite {
                let angle = azimuth * .pi / 180
                eye = SIMD3(sin(angle), 0.08, cos(angle))
            } else { eye = SIMD3(0.30, 0.16, 1) }
            size = shape < 1 ? (Int(Double(side) * shape), side) : (side, Int(Double(side) / shape))
        case .ball(let make):
            scene = try make()
            lens = 70
            margin = 0.66
        case .world(let environment, let images):
            scene.environment = environment
            scene.images = images
            add(MeshHandle.uvSphere(radius: 1, segments: 64, rings: 32),
                MaterialResource(name: "Matte", baseColorFactor: SIMD4(0.7, 0.7, 0.7, 1), metallicFactor: 0, roughnessFactor: 0.7))
            let mirror = MeshHandle.uvSphere(radius: 0.6, segments: 64, rings: 32), chrome = MaterialResource(name: "Mirror", metallicFactor: 1, roughnessFactor: 0.04)
            let ball = SceneObject(name: "Mirror", collectionID: scene.rootCollectionID, transform: Transform(translation: SIMD3(0.9, -0.4, 0.9)),
                                   kind: .mesh(MeshObjectData(meshID: mirror.meshID, materialSlots: [chrome.id])))
            scene.meshes[mirror.meshID] = mirror
            scene.materials[chrome.id] = chrome
            scene.objects[ball.id] = ball
            scene.objectOrder.append(ball.id)
            shading = .sceneLit
            transparent = false
            lens = 50
            margin = 0.8
        case .sky(let preset):
            scene.environment.preset = preset
            scene.environment.softAurora = preset == .auroraNight
            scene.environment.hdriVisibleInBackground = true
            size = (256, 144)
            shading = .sceneLit
            transparent = false
            eye = .zero
            target = SIMD3(0.35, 0.16, -1)
            lens = 18
        }
        let aspect = Double(size.width) / Double(size.height)
        if case .sky = subject {} else {
            // Keep the camera still across all frames of a preview.
            let bounds = part ?? evaluator.evaluate(snapshot: scene, frame: 0).sceneBounds
            guard bounds.isValid else { return nil }
            target = bounds.center
            let half = CameraMath.verticalFOVRadians(focalLengthMM: lens, aspectRatio: aspect) / 2
            var reach = max(simd_length(bounds.extents) / 2, 0.01) * margin / sin(half)
            var isFilled = false
            if case .shape = subject { isFilled = true }
            if case .filling = subject { isFilled = true }
            if isFilled {
                // Seen from the front, a face can fill the picture.
                reach = max(bounds.extents.y, bounds.extents.x / aspect, 0.01) / 2 * 1.12 / tan(half) + bounds.extents.z / 2
            }
            eye = target + simd_normalize(eye) * reach
        }
        let distance = simd_length(eye - target)
        let camera = CameraOverride.lookAt(eye: eye, target: target, projection: .perspective(focalLengthMM: lens),
                                           near: max(distance * 0.01, 0.01), far: distance * 4 + 100, aspectRatio: aspect)
        let packet = evaluator.evaluate(snapshot: scene, frame: frame, quality: .full, cameraOverride: camera, aspectRatio: aspect)
        let output = try renderer.renderFrame(
            packet: packet,
            settings: RenderSettings(width: size.width, height: size.height, transparentBackground: transparent),
            shadingMode: shading)
        guard let source = CGImageSourceCreateWithData(output.pngData as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// The picture an asset is kept with.
    public func assetPicture(_ target: AssetTarget, in scene: DocumentSnapshot) throws -> ImageResource {
        let subject: PictureSubject
        if target.kind == .material {
            guard let material = scene.materials[MaterialID(target.id)] else { throw LibraryError("This material is gone.") }
            subject = .material(material, images: scene.images)
        } else if target.kind == .world {
            subject = .world(scene.environment, images: scene.images)
        } else {
            subject = .scene {
                var shown = try AssetExtract(target, from: scene).snapshot
                if target.kind == .pose, shown.objects.isEmpty { try shown.showBones() }
                return shown
            }
        }
        guard let image = try draw(subject, side: 384) else { throw LibraryError("There is nothing to see.") }
        return try .assetPicture(image)
    }
}

public extension ImageResource {
    static func assetPicture(_ image: CGImage) throws -> Self {
        let data = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { throw LibraryError("The picture could not be stored.") }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { throw LibraryError("The picture could not be stored.") }
        return Self(name: "Asset Picture.png", format: .png, width: image.width, height: image.height, encodedBytes: data as Data)
    }
}

extension DocumentSnapshot {
    /// Solid bones for the picture of an armature that no mesh wears yet.
    mutating func showBones() throws {
        guard let rig = skeletons.values.first else { return }
        let worlds = SkinningEvaluator.evaluateSkeleton(rig).jointWorldMatrices
        let material = MaterialResource(name: "Bones", baseColorFactor: SIMD4(0.86, 0.74, 0.55, 1), metallicFactor: 0, roughnessFactor: 0.45)
        var points = [SIMD3<Double>](), corners = [UInt32]()
        for bone in rig.joints {
            guard let world = worlds[bone.id] else { continue }
            let length = max(bone.boneLength, 0.01), width = length * 0.12, base = UInt32(points.count)
            let shape: [SIMD3<Double>] = [.zero, SIMD3(width, length * 0.16, 0), SIMD3(0, length * 0.16, width), SIMD3(-width, length * 0.16, 0),
                                         SIMD3(0, length * 0.16, -width), SIMD3(0, length, 0)]
            points += shape.map { let p = world * SIMD4($0, 1); return SIMD3(p.x, p.y, p.z) }
            for side in 0..<UInt32(4) {
                let a = base + 1 + side, b = base + 1 + (side + 1) % 4
                corners += [base, a, b, base + 5, b, a]
            }
        }
        let mesh = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 3, count: corners.count / 3), faceVertexIndices: corners).get().mesh
        let object = SceneObject(name: "Bones", collectionID: rootCollectionID, kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material.id])))
        meshes[mesh.meshID] = mesh
        materials[material.id] = material
        objects[object.id] = object
        objectOrder.append(object.id)
    }
}
