import CoreGraphics
import Foundation
import PolyCore
import PolyEvaluation
import simd

/// An offscreen portrait using only the evaluated triangles and CPU memory.
public enum StudioSoftwarePreview {
    // At 20 bytes per sample the two render buffers together stay within 160 MiB.
    private static let sampleLimit = 8_388_608

    /// Azimuth is in degrees, looking from +Z at zero. The crop stays fixed as the pose changes.
    public static func draw(_ scene: DocumentSnapshot, frame: Int, azimuth: Double, region: BoundingBox3d,
                            width: Int, height: Int) throws -> CGImage {
        try render(scene, frame: frame, azimuth: azimuth, region: region, width: width, height: height,
                   body: nil, candidates: [:]).image
    }

    /// Frame the palm, not the moving fingertips. The camera follows the evaluated
    /// wrist through a motion but stays fixed as a joint bends.
    public static func hand(_ source: StudioCharacter.Preview.FrameSource, frame: Int, left: Bool,
                            angle: Double, side: Int) throws -> (image: CGImage, pins: [[SIMD2<Double>]]) {
        let scene = source.scene
        guard side > 0, side <= sampleLimit / side, angle.isFinite,
              let rig = scene.skeletons[source.skeletonID],
              let hand = try HumanBones(rig).side(isLeft: left).fullHand,
              hand.digits.count == 5, hand.digits.allSatisfy({ $0.count == 3 }) else {
            throw PolyCoreError.invalidOperation("The hand needs three joints on each digit.")
        }
        let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: source.clipID, frame: frame)
        let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
        let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: worlds, curves: scene.rigCurves)
        func point(_ id: JointID) throws -> SIMD3<Double> {
            guard let matrix = solved.jointWorldMatrices[id] else { throw PolyCoreError.invalidOperation("Missing hand joint.") }
            return matrix.transformPoint(.zero)
        }
        let wrist = try point(hand.hand)
        let roots = try hand.digits.dropFirst().map { try point($0[0]) }
        let center = roots.reduce(.zero, +) / 4
        let up = simd_normalize(center - wrist)
        let across = roots[0] - roots[3]
        let thumb = simd_normalize(across - up * simd_dot(across, up))
        let back = simd_cross(thumb, up) * (left ? 1.0 : -1.0)
        let direction = back * cos(angle) + thumb * sin(angle)
        let length = hand.model.chains.map { ($0.length(0) + $0.length(1) + $0.length(2)) * hand.unit }.max() ?? 0
        let radius = max(simd_distance(wrist, center), length, simd_length(across))
        let reach = radius * 1.18 / tan(CameraMath.verticalFOVRadians(focalLengthMM: 60, aspectRatio: 1) / 2)
        let eye = center + direction * reach
        guard eye.isFinite, reach > 0 else { throw PolyCoreError.invalidOperation("Cannot frame the hand.") }
        let camera = CameraOverride.lookAt(eye: eye, target: center, up: up, projection: .perspective(focalLengthMM: 60),
                                           near: 0.005, far: reach + 100, aspectRatio: 1)
        try Task.checkCancellation()
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: frame, quality: .full,
                                               cameraOverride: camera, aspectRatio: 1)
        var film = Film(camera: packet.activeCamera, width: side, height: side)
        try film.render(packet, omitting: [])
        let matrices = packet.skeletons.first { $0.id == rig.id }?.jointWorldMatrices
        let pins = try hand.digits.map { chain in
            try chain.map { id -> SIMD2<Double> in
                guard let p = matrices?[id]?.transformPoint(.zero) else {
                    throw PolyCoreError.invalidOperation("Could not project a finger joint.")
                }
                let local = SIMD3<Float>(p - packet.cameraPositionWorld)
                let v = packet.activeCamera.cameraRelativeViewMatrix * SIMD4(local, 1)
                let xy = film.center + film.focal * XY(v.x, v.y) * (-1 / v.z)
                return SIMD2<Double>(xy / (2 * film.center))
            }
        }
        return (try film.image(), pins)
    }

    public struct FaceMark: Sendable, Equatable {
        public let vertexID: UInt64
        /// Unit image coordinates. Origin is the top left, before AppKit layout.
        public let point: SIMD2<Double>
        public let position: SIMD3<Double>
        public let occluded: Bool
    }

    public struct WidthMarkers: Sendable, Equatable {
        public let negative, positive: SIMD2<Double>
    }

    public struct Portrait: Sendable {
        public let image: CGImage
        public let marks: [StudioCharacter.FacePin: FaceMark]
        public let widths: [StudioCharacter.BodyFeature: WidthMarkers]
    }

    public static func figure(_ source: StudioCharacter.Preview.FrameSource,
                              measurements: StudioCharacter.BodyMeasurements, region: BoundingBox3d,
                              side: Int) throws -> Portrait {
        try render(source.scene, frame: 0, azimuth: 0, region: region, width: side, height: side,
                   body: source.bodyID, candidates: [:], measurements: measurements)
    }

    /// Front and profile editing use the same evaluated vertices, film and occlusion
    /// buffer as the image. Profile depth is anchored to one vertex even
    /// when it passes behind the silhouette. Mark it as occluded.
    public static func portrait(_ source: StudioCharacter.Preview.FrameSource,
                                candidates: [StudioCharacter.FacePin: [UInt64]],
                                region: BoundingBox3d, side: Int, azimuth: Double = 0,
                                hideHair: Bool = false, clay: Bool = false) throws -> Portrait {
        var scene = source.scene
        if clay, let body = scene.objects[source.bodyID]?.kind.meshData {
            for case let id? in body.materialSlots {
                guard let surface = scene.materials[id], surface.baseColorFactor.w > 0 else { continue }
                scene.materials[id] = MaterialResource(id: id, name: surface.name,
                    baseColorFactor: [0.41, 0.36, 0.32, 1], roughnessFactor: 0.74)
            }
        }
        var omitted = hideHair ? Set(source.scene.objects.values.filter { $0.hair != nil }.map(\.id)) : []
        if hideHair, let strands = source.scene.strandHair(on: source.bodyID) { omitted.insert(strands) }
        return try render(scene, frame: 0, azimuth: azimuth, region: region, width: side, height: side,
                          body: source.bodyID, candidates: candidates, omitted: omitted)
    }

    private static func render(_ scene: DocumentSnapshot, frame: Int, azimuth: Double, region: BoundingBox3d,
                               width: Int, height: Int, body: ObjectID?,
                               candidates: [StudioCharacter.FacePin: [UInt64]], omitted: Set<ObjectID> = [],
                               measurements: StudioCharacter.BodyMeasurements? = nil) throws -> Portrait {
        guard width > 0, height > 0, width <= sampleLimit / height,
              region.isValid, region.center.isFinite, region.extents.isFinite, region.extents.min() >= 0,
              azimuth.isFinite else { throw PolyCoreError.invalidOperation("Invalid studio preview size or framing.") }

        // Keep the lens, elevation and padding in step with PictureArtist's filling subject.
        let aspect = Double(width) / Double(height)
        let angle = azimuth.truncatingRemainder(dividingBy: 360) * .pi / 180
        let direction = simd_normalize(SIMD3(sin(angle), 0.08, cos(angle)))
        let half = CameraMath.verticalFOVRadians(focalLengthMM: 60, aspectRatio: aspect) / 2
        let size = region.extents
        let reach = max(size.y, size.x / aspect, 0.01) / 2 * 1.12 / tan(half) + size.z / 2
        let eye = region.center + direction * reach
        guard eye.isFinite, Float(reach * 4).isFinite else {
            throw PolyCoreError.invalidOperation("Studio camera is out of range.")
        }
        let camera = CameraOverride.lookAt(eye: eye, target: region.center, projection: .perspective(focalLengthMM: 60),
                                           near: max(reach * 0.01, 0.01), far: reach * 4 + 100, aspectRatio: aspect)
        try Task.checkCancellation()
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: frame, quality: .full,
                                               cameraOverride: camera, aspectRatio: aspect)
        var film = Film(camera: packet.activeCamera, width: width, height: height)
        try film.render(packet, omitting: omitted)
        var marks = [StudioCharacter.FacePin: FaceMark]()
        var widths = [StudioCharacter.BodyFeature: WidthMarkers]()
        if let body, let measurements {
            let points = measurements.posedEndpoints(in: scene, bodyID: body, packet: packet)
            if let object = packet.instances.first(where: { $0.objectID == body }) {
                let view = packet.activeCamera.cameraRelativeViewMatrix * object.cameraRelativeModelMatrix
                func project(_ id: UInt64) -> SIMD2<Double>? {
                    guard let p = points[id] else { return nil }
                    let eye = view * SIMD4(SIMD3<Float>(p), 1)
                    guard -eye.z > film.near else { return nil }
                    let xy = film.center + film.focal * XY(eye.x, eye.y) * (-1 / eye.z)
                    let uv = SIMD2<Double>(xy / (film.center * 2))
                    return uv.min() > 0 && uv.max() < 1 ? uv : nil
                }
                for part in StudioCharacter.BodyFeature.figure {
                    if let ids = measurements.endpoints[part], let a = project(ids.x), let b = project(ids.y), a.x < b.x {
                        widths[part] = WidthMarkers(negative: a, positive: b)
                    }
                }
            }
        } else if let body {
            marks = film.landmarks(packet, body: body, candidates: candidates)
        }
        return Portrait(image: try film.image(), marks: marks, widths: widths)
    }

    private typealias RGB = SIMD3<Float>
    private typealias RGBA = SIMD4<Float>
    private typealias XY = SIMD2<Float>

    /// The base map is also the cutout for hair cards. Interpolate in linear light.
    private struct Texture {
        static let linear = (0...255).map { ColorService.sRGBToLinear(Float($0) / 255) }
        let bytes: [UInt8]
        let width, height: Int

        init?(_ image: ImageResource) {
            guard !image.isMissingOrCorrupt,
                  let decoded = ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: true) else { return nil }
            (bytes, width, height) = (decoded.bytes, decoded.width, decoded.height)
        }

        func sample(_ uv: XY, _ map: TextureBinding) -> RGBA {
            guard uv.x.isFinite, uv.y.isFinite else { return .one }
            func address(_ u: Float, _ wrap: SamplerWrap, _ count: Int) -> (Int, Int, Float) {
                let unit: Float
                switch wrap {
                case .repeat: unit = u - floorf(u)
                case .clampToEdge: unit = min(1, max(0, u))
                case .mirroredRepeat: unit = 1 - abs(abs(u.truncatingRemainder(dividingBy: 2)) - 1)
                }
                let p = unit * Float(count) - 0.5
                let i = Int(floorf(p))
                let low = i < 0 ? (wrap == .repeat ? count - 1 : 0) : i
                let high = i + 1 >= count ? (wrap == .repeat ? 0 : count - 1) : i + 1
                return (low, high, p - Float(i))
            }
            let (x, u, dx) = address(uv.x, map.wrapS, width)
            let (y, v, dy) = address(uv.y, map.wrapT, height)
            func pixel(_ x: Int, _ y: Int) -> RGBA {
                let i = 4 * (y * width + x)
                return RGBA(Self.linear[Int(bytes[i])], Self.linear[Int(bytes[i + 1])],
                            Self.linear[Int(bytes[i + 2])], Float(bytes[i + 3]) / 255)
            }
            if map.magFilter == .nearest { return pixel(dx < 0.5 ? x : u, dy < 0.5 ? y : v) }
            let top = pixel(x, y) * (1 - dx) + pixel(u, y) * dx
            let bottom = pixel(x, v) * (1 - dx) + pixel(u, v) * dx
            return top * (1 - dy) + bottom * dy
        }
    }

    private struct Surface {
        let base: RGBA
        let emission: RGB
        let metal, exponent, shine: Float
        let alpha: AlphaMode
        let map: TextureBinding?
        let texture: Texture?

        init(_ material: MaterialResource?, texture: Texture?, painted: Bool) {
            base = material.map { RGBA($0.baseColorFactor) } ?? (painted ? .one : RGBA(0.58, 0.56, 0.54, 1))
            emission = material.map { RGB($0.emissiveFactor) } ?? .zero
            metal = Float(material?.metallicFactor ?? 0)
            let rough = Float(material?.roughnessFactor ?? 0.65)
            let ior = Float(material?.ior ?? 1.5)
            let reflection = (ior - 1) / (ior + 1)
            exponent = 6 + 1.5 / max(0.0015, rough * rough * rough * rough)
            shine = reflection * reflection * (0.23 + 0.038 * exponent)
            alpha = material?.alphaMode ?? .opaque
            map = material?.baseColorTexture
            self.texture = texture
        }

        // A broad warm key, cool fill and a light behind the hair, all relative to the camera.
        func light(_ albedo: RGB, normal: RGB, view: RGB) -> RGB {
            let n = simd_dot(normal, view) < 0 ? -normal : normal
            let key = RGB(-0.48, 0.56, 0.68)
            let soft = max(0, (simd_dot(n, key) + 0.18) / 1.18)
            let fill = max(0, simd_dot(n, RGB(0.76, 0.1, 0.64)))
            let edge = max(0, simd_dot(n, RGB(0.77, 0.48, -0.42)))
            var diffuse = RGB(0.22, 0.205, 0.21) + 0.055 * n.y
            diffuse += RGB(0.93, 0.88, 0.82) * soft + RGB(0.18, 0.22, 0.29) * fill
            diffuse += RGB(0.94, 1.02, 1.16) * (edge * edge)
            let highlight = powf(max(0, simd_dot(n, simd_normalize(key + view))), exponent)
            let specular = RGB(repeating: shine * (1 - metal)) + albedo * metal
            return albedo * diffuse * (1 - 0.65 * metal) + specular * highlight + emission
        }
    }

    private struct Corner {
        let position, normal: SIMD3<Float>
        let color: RGBA
        let uv: XY

        func clipped(to other: Corner, near: Float) -> Corner {
            let t = (-near - position.z) / (other.position.z - position.z)
            return Corner(position: position + (other.position - position) * t,
                          normal: normal + (other.normal - normal) * t,
                          color: color + (other.color - color) * t, uv: uv + (other.uv - uv) * t)
        }
    }

    private struct Film {
        let width, height, scale: Int
        let center, focal: XY
        let near, farInverse: Float
        var depth: [Float]
        var pixels: [RGBA]

        init(camera: EvaluatedCamera, width: Int, height: Int) {
            // Four samples per pixel at portrait sizes. Bound scratch space for larger exports.
            let scale = width * height <= sampleLimit / 4 ? 2 : 1
            self.scale = scale
            self.width = width * scale
            self.height = height * scale
            center = XY(Float(self.width), Float(self.height)) * 0.5
            let projection = camera.projMatrixFloat
            focal = XY(projection.columns.0.x, -projection.columns.1.y) * center
            near = Float(camera.near)
            farInverse = 1 / Float(camera.far)
            depth = [Float](repeating: 0, count: self.width * self.height)
            pixels = [RGBA](repeating: .zero, count: self.width * self.height)
        }

        mutating func render(_ packet: RenderPacket, omitting omitted: Set<ObjectID>) throws {
            let objects = packet.frustumCulledInstances(forRender: true)
            var textures = [ImageID: Texture]()
            // Give see-through surfaces the opaque background to composite against.
            for blend in [false, true] {
                if blend && !packet.materials.values.contains(where: { $0.alphaMode == .blend }) { break }
                for object in objects where !omitted.contains(object.objectID) {
                    try draw(object, in: packet, blend: blend, textures: &textures)
                }
                for batch in packet.instanceBatches where batch.prototype.renderVisible && !omitted.contains(batch.prototype.objectID) {
                    try draw(batch.prototype, in: packet, blend: blend, textures: &textures, placements: batch.placements)
                }
            }
        }

        func landmarks(_ packet: RenderPacket, body: ObjectID, candidates: [StudioCharacter.FacePin: [UInt64]])
            -> [StudioCharacter.FacePin: FaceMark] {
            guard let object = packet.frustumCulledInstances(forRender: true).first(where: { $0.objectID == body }),
                  let mesh = packet.meshes[object.contentKey] else { return [:] }
            let display = mesh.displayMesh
            defer { withExtendedLifetime(display) {} }
            let view = packet.activeCamera.cameraRelativeViewMatrix * object.cameraRelativeModelMatrix
            let chosen = Set(candidates.values.joined())
            var marks = [UInt64: FaceMark]()
            for v in display.vertices where chosen.contains(v.vertexID) && marks[v.vertexID] == nil {
                let p = v.position
                let eye = view * SIMD4(p.x, p.y, p.z, 1)
                guard -eye.z > near else { continue }
                let xy = center + focal * XY(eye.x, eye.y) * (-1 / eye.z)
                guard xy.x >= 1, xy.x < Float(width-1), xy.y >= 1, xy.y < Float(height-1) else { continue }
                // A vertex lies between samples. Require a neighboring depth
                // on its surface within two supersampled pixel footprints.
                let epsilon = max(0.0005, -2 * eye.z / focal.x)
                let x = Int(xy.x), y = Int(xy.y)
                var visible = false
                for j in (y-1)...(y+1) {
                    for i in (x-1)...(x+1) {
                        let inverse = depth[j * width + i]
                        if inverse > 0, abs(1 / inverse + eye.z) <= epsilon { visible = true }
                    }
                }
                let point = SIMD2<Double>(xy / (center * 2))
                let local = SIMD3(Double(p.x), Double(p.y), Double(p.z))
                marks[v.vertexID] = FaceMark(vertexID: v.vertexID, point: point, position: object.worldMatrix.transformPoint(local), occluded: !visible)
            }
            var result = [StudioCharacter.FacePin: FaceMark]()
            for (pin, ids) in candidates {
                let options = ids.lazy.compactMap { marks[$0] }
                result[pin] = pin.profile ? options.first : options.first { !$0.occluded }
            }
            return result
        }

        mutating func draw(_ object: RenderInstance, in packet: RenderPacket, blend: Bool,
                           textures: inout [ImageID: Texture], placements: [RenderPlacement]? = nil) throws {
            guard let mesh = packet.meshes[object.contentKey] else { return }
            let display = mesh.displayMesh
            defer { withExtendedLifetime(display) {} }
            let vertices = display.vertices, indices = display.indices
            let paint = mesh.meshHandle.cornerColors()
            // Every display vertex corresponds to a face corner, including both sides of a paint seam.
            let colors = paint?.count == vertices.count ? paint : nil
            let modelView = packet.activeCamera.cameraRelativeViewMatrix * object.cameraRelativeModelMatrix
            for part in display.submeshes {
                let slot = Int(part.materialSlot)
                let id = slot < object.materialSlots.count ? object.materialSlots[slot] : nil
                let material = id.flatMap { packet.materials[$0] }
                guard (material?.alphaMode == .blend) == blend else { continue }
                let start = Int(part.indexOffset), end = start + Int(part.indexCount)
                guard end <= indices.count, part.indexCount.isMultiple(of: 3) else {
                    throw PolyCoreError.invalidOperation("Invalid studio preview triangle range.")
                }
                var texture: Texture?, coordinates: [XY]?
                if let map = material?.baseColorTexture, let image = packet.images[map.imageID] {
                    if textures[map.imageID] == nil { textures[map.imageID] = Texture(image) }
                    texture = textures[map.imageID]
                    if let layer = map.uvLayerID, layer != mesh.meshHandle.renderUVLayerID {
                        coordinates = mesh.meshHandle.uvCoordinates(layerID: layer)
                        if coordinates?.count != vertices.count { texture = nil; coordinates = nil }
                    }
                }
                let surface = Surface(material, texture: texture, painted: colors != nil)
                for copy in 0..<(placements?.count ?? 1) {
                    try Task.checkCancellation()
                    let placement = placements?[copy]
                    let transform = placement.map { modelView * $0.localMatrix } ?? modelView
                    let tint = surface.base * (placement?.color ?? .one)
                    func xyz(_ p: SIMD4<Float>) -> SIMD3<Float> { SIMD3(p.x, p.y, p.z) }
                    let basis = simd_float3x3(xyz(transform.columns.0), xyz(transform.columns.1), xyz(transform.columns.2))
                    let normals = basis.inverse.transpose
                    func corner(_ i: Int) -> Corner {
                        let v = vertices[i], p = v.position, n = v.normal
                        let position = xyz(transform * SIMD4(p.x, p.y, p.z, 1))
                        let normal = simd_normalize(normals * SIMD3(n.x, n.y, n.z))
                        return Corner(position: position, normal: normal, color: tint * (colors?[i] ?? .one),
                                      uv: coordinates?[i] ?? XY(v.uv.x, v.uv.y))
                    }
                    for i in stride(from: start, to: end, by: 3) {
                        if i.isMultiple(of: 4096) { try Task.checkCancellation() }
                        let a = Int(indices[i]), b = Int(indices[i + 1]), c = Int(indices[i + 2])
                        guard max(a, b, c) < vertices.count else {
                            throw PolyCoreError.invalidOperation("Invalid studio preview vertex index.")
                        }
                        triangle(corner(a), corner(b), corner(c), surface)
                    }
                }
            }
        }

        mutating func triangle(_ a: Corner, _ b: Corner, _ c: Corner, _ surface: Surface) {
            // Clip before dividing by depth, including when the eye is inside the subject.
            if max(a.position.z, b.position.z, c.position.z) <= -near {
                rasterize(a, b, c, surface)
            } else if min(a.position.z, b.position.z, c.position.z) <= -near {
                var polygon = [Corner]()
                var previous = c
                for current in [a, b, c] {
                    if (previous.position.z <= -near) != (current.position.z <= -near) {
                        polygon.append(previous.clipped(to: current, near: near))
                    }
                    if current.position.z <= -near { polygon.append(current) }
                    previous = current
                }
                for i in 2..<polygon.count { rasterize(polygon[0], polygon[i - 1], polygon[i], surface) }
            }
        }

        mutating func rasterize(_ a: Corner, _ b: Corner, _ c: Corner, _ surface: Surface) {
            let inverse = -1 / SIMD3(a.position.z, b.position.z, c.position.z)
            let p = center + focal * XY(a.position.x, a.position.y) * inverse.x
            let q = center + focal * XY(b.position.x, b.position.y) * inverse.y
            let r = center + focal * XY(c.position.x, c.position.y) * inverse.z
            func cross(_ s: XY, _ t: XY) -> Float { s.x * t.y - s.y * t.x }
            let area = cross(q - p, r - p)
            guard area.isFinite, abs(area) > 1e-8 else { return }
            let low = simd_max(.zero, (simd_min(p, simd_min(q, r)) - 0.5).rounded(.up))
            let high = simd_min(center * 2 - 1, (simd_max(p, simd_max(q, r)) - 0.5).rounded(.down))
            guard low.x <= high.x, low.y <= high.y else { return }

            for y in Int(low.y)...Int(high.y) {
                for x in Int(low.x)...Int(high.x) {
                    let point = XY(Float(x) + 0.5, Float(y) + 0.5)
                    let weights = SIMD3(cross(q - point, r - point), cross(r - point, p - point),
                                        cross(p - point, q - point)) / area
                    guard weights.min() >= 0 else { continue }
                    // Reciprocal distance is linear in screen space. The same terms correct the
                    // interpolation of normals, painted colors and the map on a receding surface.
                    let weighted = weights * inverse
                    let z = weighted.sum(), i = y * width + x
                    guard z > depth[i], z >= farInverse else { continue }
                    let w = weighted / z
                    var color = a.color * w.x + b.color * w.y + c.color * w.z
                    if let texture = surface.texture, let map = surface.map {
                        color *= texture.sample(a.uv * w.x + b.uv * w.y + c.uv * w.z, map)
                    }
                    let alpha: Float
                    switch surface.alpha {
                    case .opaque: alpha = 1
                    case .mask(let cutoff):
                        guard color.w >= Float(cutoff) else { continue }
                        alpha = 1
                    case .blend:
                        guard color.w > 0 else { continue }
                        alpha = min(1, color.w)
                    }
                    var normal = simd_normalize(a.normal * w.x + b.normal * w.y + c.normal * w.z)
                    if !normal.z.isFinite {
                        normal = simd_normalize(simd_cross(b.position - a.position, c.position - a.position))
                    }
                    let view = simd_normalize(SIMD3((center - point) / focal, 1))
                    let light = surface.light(RGB(color.x, color.y, color.z), normal: normal, view: view)
                    pixels[i] = RGBA(light, 1) * alpha + pixels[i] * (1 - alpha)
                    depth[i] = z
                }
            }
        }

        // Opposite slopes cancel on a flat surface. Close, concave details such as eyelids
        // receive less light. Ignore empty pixels and large jumps to unrelated surfaces.
        func contact(_ i: Int, x: Int, y: Int, radius: Int) -> Float {
            guard depth[i] > 0, x >= radius, x + radius < width, y >= radius, y + radius < height else { return 1 }
            let span = focal.x / depth[i]
            func pair(_ step: Int, _ distance: Float) -> Float {
                let a = (depth[i + step] - depth[i]) * span
                let b = (depth[i - step] - depth[i]) * span
                let fade = max(0, 1 - max(abs(a), abs(b)) / Float(5 * radius))
                let slope = a / sqrtf(a * a + distance * distance) + b / sqrtf(b * b + distance * distance)
                return max(0, slope - 0.06) * fade
            }
            func ring(_ r: Int) -> Float {
                let d = Float(r)
                return pair(r, d) + pair(width * r, d)
                    + pair((width + 1) * r, d * 1.414) + pair((width - 1) * r, d * 1.414)
            }
            return 1 - 0.04 * (ring(max(1, radius / 3)) + ring(radius))
        }

        func image() throws -> CGImage {
            let w = width / scale, h = height / scale
            var bytes = [UInt8](repeating: 0, count: w * h * 4)
            let dither = FineDither(width: w), radius = max(1, min(width, height) / 72)
            for y in 0..<h {
                try Task.checkCancellation()
                for x in 0..<w {
                    let i = (y * width + x) * scale
                    var sum = pixels[i]
                    if scale == 2 { sum += pixels[i + 1] + pixels[i + width] + pixels[i + width + 1] }
                    guard sum.w > 0 else { continue }
                    // Resolve premultiplied samples in linear light, then encode straight sRGB.
                    var color = RGB(sum.x, sum.y, sum.z) / sum.w
                    color *= contact(i, x: x * scale, y: y * scale, radius: radius)
                    let peak = color.max()
                    if peak > 0.82 { color *= (1 - 0.18 * 0.18 / (peak - 0.64)) / peak }
                    let index = y * w + x, shift = dither.shift(index)
                    bytes[4 * index] = ColorService.linearToSRGB8(color.x, shift: shift)
                    bytes[4 * index + 1] = ColorService.linearToSRGB8(color.y, shift: shift)
                    bytes[4 * index + 2] = ColorService.linearToSRGB8(color.z, shift: shift)
                    bytes[4 * index + 3] = ColorService.linearToUInt8(sum.w / Float(scale * scale))
                }
            }
            let format = CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
            guard let space = CGColorSpace(name: CGColorSpace.sRGB), let data = CGDataProvider(data: Data(bytes) as CFData),
                  let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
                                      bytesPerRow: 4 * w, space: space, bitmapInfo: format, provider: data,
                                      decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
                throw PolyCoreError.invalidOperation("Could not create the studio preview image.")
            }
            return image
        }
    }
}
