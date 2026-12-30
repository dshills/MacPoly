import Foundation
import PolyCore
import PolyEvaluation
import PolyMetal
import simd

/// The surface-1 adapter. Coordinates, textures and geometry cross this boundary as values.
/// No project file, Metal acceleration structure or resource cache key crosses with them.
public enum DistributedMetal {
    private static func unsupported(_ detail: String) -> PolyCoreError {
        .invalidOperation("UNSUPPORTED_FEATURE: \(detail) Render locally or use the surface-1 profile.")
    }

    private static func flatten(_ matrix: simd_double4x4) -> [Double] {
        (0..<16).map { matrix[$0 / 4][$0 % 4] }
    }

    private static func matrix(_ values: [Double]) -> simd_double4x4 {
        func column(_ i: Int) -> SIMD4<Double> {
            SIMD4(values[i], values[i+1], values[i+2], values[i+3])
        }
        return simd_double4x4(columns: (column(0), column(4), column(8), column(12)))
    }

    /// Convert only features representable without approximating the shader.
    /// Emit each visible resource once, in first-use order, regardless of dictionary order.
    public static func export(_ packet: RenderPacket, shot: String, frame: Int, fps: [Int],
                              width: Int, height: Int, samples: Int, bounces: Int, transparent: Bool) throws -> DistributedPackage {
        guard packet.quality == .full, !packet.hasBlockingErrors, !packet.awaitsParticles else {
            throw unsupported("A complete, full-quality evaluation is required.")
        }
        guard packet.instanceBatches.isEmpty, packet.volumes.isEmpty, packet.shaderAOVs.isEmpty,
              !packet.calibratedLighting, !packet.realisticSurfaces else {
            throw unsupported("Batched placements, volumes, extra passes and alternate shading models require another profile.")
        }
        let env = packet.environment
        guard env.ambientIntensity == 0, !env.studioPreviewOverride, env.hdriImageID == nil,
              !env.hdriVisibleInBackground, env.hdriRotationDegrees == 0, env.atmosphere.fogDensity == 0, env.sunSky == nil,
              env.weather == nil, env.preset == .studio || env.preset == .transparent else {
            throw unsupported("Use a constant studio background, zero sky intensity and rotation, and no fog or weather.")
        }
        let camera = packet.activeCamera
        guard let focal = camera.focalLengthMM, camera.optics.focus == nil else {
            throw unsupported("Camera \(camera.name) needs perspective projection and pinhole focus.")
        }
        let lights = try packet.lights.filter { $0.renderVisible && $0.intensity > 0 }.map { lamp -> DistributedScene.Light in
            guard lamp.kind == .point, lamp.shaping == .standard, lamp.castsShadows, lamp.range == nil else {
                throw unsupported("Light \(lamp.objectID) must be an unshaped point source with shadows and unlimited range.")
            }
            let p = lamp.worldPosition, c = lamp.linearColor
            return .init(position: [p.x, p.y, p.z], color: [c.x, c.y, c.z], intensity: lamp.intensity)
        }

        var blobs = [String: Data]()
        func save(_ bytes: Data) -> String {
            let digest = DistributedPackage.digest(bytes)
            blobs[digest] = bytes
            return digest
        }
        var materials = [DistributedScene.Material]()
        var slots = [MaterialID?: Int]()
        func materialIndex(_ id: MaterialID?) throws -> Int {
            if let existing = slots[id] { return existing }
            var surface = MaterialResource()
            if let id {
                guard let resource = packet.materials[id] else { throw unsupported("Missing material \(id).") }
                surface = resource
            }
            let color = surface.baseColorFactor
            let expected = MaterialResource(id: surface.id, name: surface.name, baseColorFactor: color,
                                            baseColorTexture: surface.baseColorTexture)
            guard expected == surface, color.w == 1 else {
                throw unsupported("Material \(surface.id) needs an opaque base color and default surface parameters.")
            }
            var texture: DistributedScene.Texture?
            if let binding = surface.baseColorTexture {
                guard binding == TextureBinding(imageID: binding.imageID),
                      let image = packet.images[binding.imageID], !image.isMissingOrCorrupt,
                      let rgba = ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: true),
                      rgba.width == image.width, rgba.height == image.height else {
                    throw unsupported("Image \(binding.imageID) must be available with linear repeat sampling on the render UVs.")
                }
                texture = .init(width: rgba.width, height: rgba.height, rgba: save(Data(rgba.bytes)))
            }
            slots[id] = materials.count
            materials.append(.init(color: [color.x, color.y, color.z], texture: texture))
            return materials.count - 1
        }

        var meshes = [DistributedScene.Mesh]()
        var keys = [String: Int]()
        var instances = [DistributedScene.Instance]()
        for instance in packet.instances where instance.renderVisible {
            guard !instance.hasInvalidModifier, !instance.usedReducedViewportLevel,
                  let mesh = packet.meshes[instance.contentKey], !mesh.isReadOnlyPreview,
                  mesh.meshHandle.cornerColors()?.contains(where: { $0 != .one }) != true else {
                throw unsupported("Object \(instance.objectID) needs finished geometry without vertex colors.")
            }
            let display = mesh.displayMesh
            guard display.submeshCount == 1, let group = display.submeshes.first,
                  group.indexOffset == 0, Int(group.indexCount) == display.indexCount, display.indexCount % 3 == 0 else {
                throw unsupported("Object \(instance.objectID) needs one material group.")
            }
            let slot = Int(group.materialSlot)
            let material = try materialIndex(instance.materialSlots.indices.contains(slot) ? instance.materialSlots[slot] : nil)
            let index: Int
            if let prior = keys[instance.contentKey] {
                index = prior
            } else {
                index = meshes.count
                keys[instance.contentKey] = index
                // SIMD3<Float> has padding. Store exactly three little-endian floats per vertex.
                var positions = [Float](), normals = [Float](), uvs = [Float]()
                positions.reserveCapacity(display.vertexCount * 3)
                normals.reserveCapacity(display.vertexCount * 3)
                uvs.reserveCapacity(display.vertexCount * 2)
                for vertex in display.vertices {
                    positions += [vertex.position.x, vertex.position.y, vertex.position.z]
                    normals += [vertex.normal.x, vertex.normal.y, vertex.normal.z]
                    uvs += [vertex.uv.x, vertex.uv.y]
                }
                meshes.append(.init(count: display.vertexCount, positions: save(positions.withUnsafeBytes { Data($0) }),
                                    normals: save(normals.withUnsafeBytes { Data($0) }),
                                    uvs: save(uvs.withUnsafeBytes { Data($0) }), triangles: display.indexCount / 3,
                                    indices: save(Data(buffer: display.indices))))
            }
            instances.append(.init(mesh: index, material: material, transform: flatten(instance.worldMatrix)))
        }
        let background = env.backgroundColor
        let scene = DistributedScene(version: 1, profile: "surface-1", shot: shot, frame: frame,
                                     tick: String(packet.evaluatedTick), fps: fps, width: width, height: height,
                                     samples: samples, bounces: bounces, transparent: transparent || env.preset == .transparent,
                                     camera: .init(view: flatten(camera.viewMatrix), projection: flatten(camera.projMatrix),
                                                   focalMM: focal, near: camera.near, far: camera.far),
                                     environment: [background.x, background.y, background.z],
                                     lights: lights, materials: materials, meshes: meshes, instances: instances)
        let package = DistributedPackage(scene: scene, blobs: blobs)
        try checkBudget(scene)
        try package.validate()
        return package
    }

    /// Rebuild triangle corners with the exact per-corner UVs and normals used for display.
    private static func geometry(_ mesh: DistributedScene.Mesh, key: String,
                                 blobs: [String: Data]) throws -> EvaluatedRenderMesh {
        guard let points = blobs[mesh.positions], let normals = blobs[mesh.normals],
              let uv = blobs[mesh.uvs], let indices = blobs[mesh.indices] else {
            throw unsupported("Missing mesh buffers.")
        }
        let positions = points.withUnsafeBytes { bytes in
            (0..<mesh.count).map { i -> SIMD3<Double> in
                let p = bytes.loadUnaligned(fromByteOffset: i * 12, as: SIMD2<Float>.self)
                let z = bytes.loadUnaligned(fromByteOffset: i * 12 + 8, as: Float.self)
                return SIMD3<Double>(SIMD3<Float>(p, z))
            }
        }
        let corners = indices.withUnsafeBytes { bytes in
            (0..<mesh.triangles * 3).map { bytes.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self) }
        }
        let texcoords = uv.withUnsafeBytes { bytes in
            corners.map { bytes.loadUnaligned(fromByteOffset: Int($0) * 8, as: SIMD2<Float>.self) }
        }
        let directions = normals.withUnsafeBytes { bytes in
            corners.map { index -> SIMD3<Float> in
                let offset = Int(index) * 12
                return SIMD3(bytes.loadUnaligned(fromByteOffset: offset, as: SIMD2<Float>.self),
                             bytes.loadUnaligned(fromByteOffset: offset + 8, as: Float.self))
            }
        }
        let raw = try MeshHandle.buildFromRaw(positions: positions, faceCornerCounts: Array(repeating: 3, count: mesh.triangles),
                                              faceVertexIndices: corners, cornerUVs: texcoords, cornerNormals: directions).get().mesh
        let display = try raw.triangulateDisplay().get().displayMesh
        guard display.indexCount == corners.count else { throw unsupported("A triangle was lost during reconstruction.") }
        return .init(contentKey: key, evaluatedMeshHash: raw.contentHashHex, meshHandle: raw, displayMesh: display,
                     localBounds: raw.bounds, triangleCount: mesh.triangles, vertexCount: positions.count, isReadOnlyPreview: false)
    }

    /// The wire budget counts each blob once. The mesh builder expands corners and the texture
    /// atlas sizes every slice to the widest and tallest input. Bound both before reconstruction.
    private static func checkBudget(_ scene: DistributedScene) throws {
        _ = try DistributedPackage.inventory(scene)
        // Larger light sets use clusters with object-ID tie breakers. These IDs remain local.
        guard scene.lights.count <= ShaderConstants.maxLights else {
            throw unsupported("Use at most \(ShaderConstants.maxLights) unclustered point lights.")
        }
        let textures = scene.materials.compactMap(\.texture)
        let w = textures.map(\.width).max() ?? 0, h = textures.map(\.height).max() ?? 0
        guard textures.count <= 2048, w * h * textures.count * 4 <= 512 << 20,
              scene.meshes.reduce(0, { $0 + $1.triangles }) <= 2_000_000,
              scene.meshes.reduce(0, { $0 + $1.count }) <= 6_000_000 else {
            throw unsupported("This scene exceeds the Metal worker's geometry or texture budget.")
        }
    }

    public static func packet(_ package: DistributedPackage) throws -> RenderPacket {
        let scene = package.scene
        try checkBudget(scene)
        try package.validate()
        let view = matrix(scene.camera.view), projection = matrix(scene.camera.projection)
        let pose = view.inverse
        guard pose.isFinite, projection.inverse.isFinite, let tick = Int64(scene.tick) else {
            throw unsupported("Invalid camera or tick.")
        }
        let eye = pose.transformPoint(.zero)
        let camera = EvaluatedCamera(objectID: nil, name: "Camera", position: eye,
                                     forward: pose.transformDirection([0, 0, -1]), up: pose.transformDirection([0, 1, 0]),
                                     viewMatrix: view, projMatrix: projection,
                                     projection: .perspective(focalLengthMM: scene.camera.focalMM),
                                     near: scene.camera.near, far: scene.camera.far,
                                     aspectRatio: Double(scene.width) / Double(scene.height), showSafeFrame: false)
        var images = [ImageID: ImageResource](), materials = [MaterialID: MaterialResource]()
        var ordered = [MaterialID]()
        for entry in scene.materials {
            var binding: TextureBinding?
            if let map = entry.texture {
                guard let rgba = package.blobs[map.rgba] else { throw unsupported("Missing texture pixels.") }
                let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: rgba, width: map.width, height: map.height).get()
                let image = ImageResource(name: "Base Color", format: .png, width: map.width, height: map.height, encodedBytes: png)
                images[image.id] = image
                binding = TextureBinding(imageID: image.id)
            }
            let rgb = entry.color
            let material = MaterialResource(baseColorFactor: [rgb[0], rgb[1], rgb[2], 1], baseColorTexture: binding)
            materials[material.id] = material
            ordered.append(material.id)
        }
        var meshes = [String: EvaluatedRenderMesh]()
        for (i, source) in scene.meshes.enumerated() {
            let key = "surface-1/\(i)"
            meshes[key] = try geometry(source, key: key, blobs: package.blobs)
        }
        var instances = [RenderInstance](), picks = [UInt32: ObjectID]()
        var bounds = BoundingBox3d.empty
        for item in scene.instances {
            let key = "surface-1/\(item.mesh)", world = matrix(item.transform)
            let basis = world.upperLeft3x3
            let determinant = simd_determinant(basis)
            guard let mesh = meshes[key], determinant.isFinite, abs(determinant) > 1e-18 else {
                throw unsupported("Invalid mesh or singular transform.")
            }
            let box = mesh.localBounds.transformed(by: world)
            bounds = bounds.union(box)
            let id = ObjectID(), pickID = UInt32(instances.count + 1)
            picks[pickID] = id
            var relative = world
            relative.columns.3 -= SIMD4(eye, 0)
            let transform = simd_float4x4((0..<4).map { SIMD4<Float>(relative[$0]) })
            let inverseTranspose = basis.inverse.transpose
            let normal = simd_float3x3((0..<3).map { SIMD3<Float>(inverseTranspose[$0]) })
            guard box.isValid, (0..<4).allSatisfy({ SIMD4<Double>(transform[$0]).isFinite }),
                  (0..<3).allSatisfy({ SIMD3<Double>(normal[$0]).isFinite }) else {
                throw unsupported("Object geometry exceeds render precision.")
            }
            instances.append(.init(objectID: id, pickID: pickID, name: "Instance", contentKey: key,
                                   worldMatrix: world, cameraRelativeModelMatrix: transform, normalMatrix: normal,
                                   hasNegativeScale: determinant < 0, worldBounds: box, materialSlots: [ordered[item.material]],
                                   viewportVisible: true, renderVisible: true, locked: false, isSelected: false,
                                   isActive: false, hasInvalidModifier: false, firstFailingModifierID: nil,
                                   usedReducedViewportLevel: false, editCageContentKey: nil))
        }
        let lights = scene.lights.map { light -> EvaluatedLight in
            let p = SIMD3<Double>(light.position)
            return EvaluatedLight(objectID: ObjectID(), name: "Point", kind: .point, worldPosition: p,
                                  cameraRelativePosition: SIMD3<Float>(p - eye), worldDirection: [0, 0, -1],
                                  linearColor: SIMD3<Double>(light.color), intensity: light.intensity, range: nil,
                                  innerCosine: 1, outerCosine: 1, castsShadows: true, viewportVisible: true, renderVisible: true)
        }
        let environment = EnvironmentSettings(backgroundColor: SIMD3<Double>(scene.environment), ambientIntensity: 0)
        return RenderPacket(documentID: DocumentID(), documentRevision: 0, packetSerial: 1, evaluatedTick: tick,
                            clipID: nil, quality: .full, cameraPositionWorld: eye, activeCamera: camera, lights: lights,
                            environment: environment, meshes: meshes, instances: instances, pickIDToObjectID: picks,
                            materials: materials, images: images, sceneBounds: bounds, hasBlockingErrors: false,
                            diagnostics: [], stats: .init(), evaluatedPose: .init(evaluatedTick: tick))
    }

    public static func render(_ package: DistributedPackage, isCancelled: @Sendable () -> Bool = { false }) throws -> Data {
        guard !isCancelled() else { throw CancellationError() }
        let scene = package.scene
        let film = try trace(packet(package), width: scene.width, height: scene.height, samples: scene.samples,
                             bounces: scene.bounces, transparent: scene.transparent, isCancelled: isCancelled)
        try package.validateFilm(film)
        return film
    }

    /// Shared by direct local controls and replay. Read raw unclipped linear light before display processing.
    public static func trace(_ packet: RenderPacket, width: Int, height: Int, samples: Int, bounces: Int,
                             transparent: Bool, isCancelled: @Sendable () -> Bool = { false }) throws -> Data {
        guard (1...4096).contains(width), (1...4096).contains(height), (1...4096).contains(samples),
              (1...16).contains(bounces) else { throw unsupported("Invalid frame dimensions or sample budget.") }
        guard !isCancelled() else { throw CancellationError() }
        let tracer = try MetalPathTracer()
        var data = Data(count: width * height * 16)
        // The shader may stop a quiet pixel once 16 local samples are complete. Restart its
        // accumulator in blocks of at most 16 while advancing the absolute sample sequence.
        for base in stride(from: 0, to: samples, by: 16) {
            let count = min(16, samples - base)
            let settings = PathTracerSettings(samplesPerPixel: count, maxBounces: bounces, enableDenoiser: false, sceneGlow: false)
            let plan = PathTraceTilePlan(width: width, height: height, sampleStart: base, transparentBackground: transparent)
            let share = Float(count) / Float(base + count)
            try data.withUnsafeMutableBytes { (output: UnsafeMutableRawBufferPointer) in
                _ = try tracer.renderTiles(packet: packet, settings: settings, plan: plan, isCancelled: isCancelled) { tile in
                    try tile.beauty.withUnsafeBytes { bytes in
                        for row in 0..<tile.height {
                            guard !isCancelled() else { throw CancellationError() }
                            let start = ((row + tile.y) * width + tile.x) * 16
                            let input = row * tile.width * 16
                            if base == 0 {
                                output[start..<start + tile.width * 16].copyBytes(from: bytes[input..<input + tile.width * 16])
                            } else {
                                for i in stride(from: 0, to: tile.width * 16, by: 16) {
                                    let previous = output.loadUnaligned(fromByteOffset: start + i, as: SIMD4<Float>.self)
                                    let next = bytes.loadUnaligned(fromByteOffset: input + i, as: SIMD4<Float>.self)
                                    let mean = previous + (next - previous) * share
                                    output.storeBytes(of: mean, toByteOffset: start + i, as: SIMD4<Float>.self)
                                }
                            }
                        }
                    }
                }
            }
        }
        return data
    }
}
