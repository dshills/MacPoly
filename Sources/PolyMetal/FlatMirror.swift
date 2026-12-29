import Foundation
import Metal
import PolyCore
import PolyEvaluation
import simd

/// A true mirror for the largest flat shiny surface in view: a pond, a floor, a mirror on a wall. The scene is drawn once more, as seen
/// from the other side of that surface, so undersides and things outside of the view show as well. Everything else goes on with `ScreenMirror`.
public final class FlatMirror: @unchecked Sendable {
    /// A flat part of a mesh: four corners around it, in the mesh's own space.
    struct Side { let corners: [SIMD3<Double>], normal: SIMD3<Double>, area: Double }
    /// A mirror in the world. Its normal points to the side of the eye.
    struct Plane {
        let object: ObjectID, point, normal: SIMD3<Double>, share: Double
        /// Where the mirrored scene is cut off, measured from the plane.
        var cut = 0.0

        /// Whether all of an object lies on the plane or behind it. The mirror cannot show it, and it must not stand in the way.
        func hides(_ instance: RenderInstance, _ bounds: BoundingBox3d) -> Bool {
            guard bounds.isValid else { return false }
            return (0..<8).allSatisfy { i in
                let p = instance.worldMatrix * SIMD4(i & 1 == 0 ? bounds.min.x : bounds.max.x, i & 2 == 0 ? bounds.min.y : bounds.max.y, i & 4 == 0 ? bounds.min.z : bounds.max.z, 1)
                return simd_dot(normal, SIMD3(p.x, p.y, p.z) - point) <= abs(cut) * 0.2
            }
        }
    }
    /// The scene as seen in the mirror, ready to be looked up.
    struct Picture {
        let color, depth: any MTLTexture
        /// The plane relative to the camera, and the way from there into the picture and back.
        let plane: SIMD4<Float>, toClip, fromClip: simd_float4x4
        let jitter: SIMD2<Float>
    }

    /// Smaller mirrors than this share of the view are not worth another picture of the scene.
    static let leastShare = 0.04
    /// Neither are those that send on less light than this anywhere in view, like water seen from above. The search does for them.
    static let leastLight = 0.03
    private static let mostTriangles = 50_000

    private let lock = NSLock()
    private var sides: [String: [Side]] = [:]
    private var last: ObjectID?
    private var kept: (raw: any MTLTexture, depth: any MTLTexture, color: any MTLTexture)?
    private let evaluator = SceneEvaluator()

    // MARK: Which surface

    /// The largest flat sides of one part of a mesh. Other parts of the mesh do not count.
    static func sides(_ mesh: DisplayMeshHandle, slot: UInt32) -> [Side] {
        guard mesh.indexCount / 3 <= mostTriangles else { return [] }
        struct Group {
            let normal: SIMD3<Double>, offset: Double
            var area: Double, starts: [Int]
        }
        defer { withExtendedLifetime(mesh) {} }
        let vertices = mesh.vertices, indices = mesh.indices
        func point(_ i: Int) -> SIMD3<Double> {
            let p = vertices[Int(indices[i])].position
            return SIMD3(Double(p.x), Double(p.y), Double(p.z))
        }
        // Sort compact area/index pairs. Leave the normals in place and fetch
        // corners from the mesh only for triangles that pass the normal test.
        var triangles: [(normal: SIMD3<Double>, start: Int)] = []
        var ranked: [(area: Double, index: Int)] = []
        var low = SIMD3(repeating: Double.infinity), high = -low
        var whole = 0.0
        for part in mesh.submeshes where part.materialSlot == slot {
            let capacity = triangles.count + Int(part.indexCount) / 3
            triangles.reserveCapacity(capacity)
            ranked.reserveCapacity(capacity)
            for i in stride(from: Int(part.indexOffset), to: Int(part.indexOffset + part.indexCount) - 2, by: 3) {
                let a = point(i), b = point(i + 1), c = point(i + 2)
                let cross = simd_cross(b - a, c - a), size = simd_length(cross)
                low = simd_min(simd_min(simd_min(low, a), b), c)
                high = simd_max(simd_max(simd_max(high, a), b), c)
                if size > 0 {
                    whole += size / 2
                    ranked.append((size / 2, triangles.count))
                    triangles.append((cross / size, i))
                }
            }
        }
        // Sum whole in mesh order. The stable sort preserves which triangle
        // establishes each plane when areas tie.
        let slack = simd_length(high - low) * 1e-4
        ranked.sort { $0.area > $1.area }
        var groups: [Group] = []
        next: for (area, index) in ranked {
            let (normal, i) = triangles[index]
            for g in groups.indices {
                let n = groups[g].normal
                guard simd_dot(n, normal) > 0.9999 else { continue }
                let offset = groups[g].offset
                guard abs(simd_dot(n, point(i)) - offset) <= slack,
                      abs(simd_dot(n, point(i + 1)) - offset) <= slack,
                      abs(simd_dot(n, point(i + 2)) - offset) <= slack else { continue }
                groups[g].area += area
                groups[g].starts.append(i)
                continue next
            }
            if groups.count < 12 {
                groups.append(Group(normal: normal, offset: simd_dot(normal, point(i)),
                                    area: area, starts: [i]))
            }
        }
        // Only project the corners of groups large enough to be mirrors.
        return groups.filter { $0.area > whole * 0.08 }.map { group in
            let across = simd_normalize(simd_cross(group.normal, abs(group.normal.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0))), along = simd_cross(group.normal, across)
            var from = SIMD2(repeating: Double.infinity), to = -from
            for start in group.starts {
                for i in start..<(start + 3) {
                    let p = point(i), x = simd_dot(p, across), y = simd_dot(p, along)
                    if x < from.x { from.x = x }
                    if y < from.y { from.y = y }
                    if x > to.x { to.x = x }
                    if y > to.y { to.y = y }
                }
            }
            let corners = [from, SIMD2(to.x, from.y), to, SIMD2(from.x, to.y)].map { group.normal * group.offset + across * $0.x + along * $0.y }
            return Side(corners: corners, normal: group.normal, area: group.area)
        }
    }

    /// How much light a surface sends on that sends on `straight` when looked at from right above.
    static func light(_ straight: Double, cosine: Double) -> Double { straight + (1 - straight) * pow(1 - min(max(cosine, 0), 1), 5) }

    /// How much of the picture a flat shape fills, from 0 to 1. What stands in front of it is not known.
    static func share(_ corners: [SIMD3<Double>], _ toClip: simd_double4x4) -> Double { seen(corners, toClip).share }

    /// The same, with the corners of the part that is in the picture, in clip space.
    private static func seen(_ corners: [SIMD3<Double>], _ toClip: simd_double4x4) -> (share: Double, shape: [SIMD4<Double>]) {
        var shape = corners.map { toClip * SIMD4($0, 1) }
        for plane in [SIMD4<Double>(1, 0, 0, 1), SIMD4(-1, 0, 0, 1), SIMD4(0, 1, 0, 1), SIMD4(0, -1, 0, 1), SIMD4(0, 0, 1, 0), SIMD4(0, 0, 0, 1)] {
            var inside: [SIMD4<Double>] = []
            for (i, p) in shape.enumerated() {
                let q = shape[(i + 1) % shape.count], a = simd_dot(plane, p), b = simd_dot(plane, q)
                if a >= 0 { inside.append(p) }
                if (a >= 0) != (b >= 0) { inside.append(p + (q - p) * (a / (a - b))) }
            }
            shape = inside
            if shape.count < 3 { return (0, []) }
        }
        let flat = shape.map { SIMD2($0.x, $0.y) / max($0.w, 1e-12) }
        var area = 0.0
        for i in flat.indices { let p = flat[i], q = flat[(i + 1) % flat.count]; area += p.x * q.y - p.y * q.x }
        return (abs(area) / 8, shape)
    }

    /// The mirror worth a picture of its own. `shiny` names the parts of an object that mirror, and how much light each sends on when looked at from right above.
    func plane(in packet: RenderPacket, instances: [RenderInstance], shiny: (RenderInstance, EvaluatedRenderMesh) -> [(slot: UInt32, light: Double)]) -> Plane? {
        lock.lock()
        defer { lock.unlock() }
        let camera = packet.activeCamera, fromClip = camera.viewProjMatrix.inverse
        var best: Plane?, bestLight = 0.0
        for instance in instances {
            guard let mesh = packet.meshes[instance.contentKey] else { continue }
            for (slot, straight) in shiny(instance, mesh) {
                let key = "\(mesh.renderCacheKey)/\(slot)"
                if sides[key] == nil {
                    if sides.count > 512 { sides = [:] }
                    sides[key] = Self.sides(mesh.displayMesh, slot: slot)
                }
                for side in sides[key] ?? [] {
                    let corners = side.corners.map { p -> SIMD3<Double> in let w = instance.worldMatrix * SIMD4(p, 1); return SIMD3(w.x, w.y, w.z) }
                    let cross = simd_cross(corners[1] - corners[0], corners[3] - corners[0]), size = simd_length(cross)
                    guard size > 0 else { continue }
                    var normal = cross / size
                    // Which way the side faces, also on a mirrored object.
                    let out = instance.worldMatrix.inverse.transpose * SIMD4(side.normal, 0)
                    if simd_dot(normal, SIMD3(out.x, out.y, out.z)) < 0 { normal = -normal }
                    let above = camera.orthoWidth == nil ? simd_dot(camera.position - corners[0], normal) : -simd_dot(camera.forward, normal)
                    guard above > 1e-4 else { continue }
                    let (share, shape) = Self.seen(corners, camera.viewProjMatrix)
                    guard share >= Self.leastShare else { continue }
                    // The shallowest look at it counts.
                    let cosine = camera.orthoWidth != nil ? above : shape.map { corner -> Double in
                        let p = fromClip * corner, to = camera.position - SIMD3(p.x, p.y, p.z) / p.w
                        return simd_dot(to, normal) / max(simd_length(to), 1e-12)
                    }.min() ?? 1
                    let light = Self.light(straight, cosine: cosine)
                    guard light >= Self.leastLight else { continue }
                    // The last one stays unless another is clearly larger, so that the view does not change its mind while it turns.
                    let weight = share * light * (instance.objectID == last ? 1.3 : 1)
                    guard weight > bestLight else { continue }
                    bestLight = weight
                    // The cut lies a hair behind the mirror, or the sky would show where water meets its bank. That works only when the mirror
                    // itself can be left out. Otherwise the cut lies a hair above, so that it does not show itself.
                    let hair = 5e-4 * max(camera.orthoWidth ?? simd_distance(camera.position, corners[0]), 1e-3)
                    var plane = Plane(object: instance.objectID, point: corners[0], normal: normal, share: share, cut: -hair)
                    if !plane.hides(instance, mesh.localBounds) { plane.cut = hair }
                    best = plane
                }
            }
        }
        last = best?.object
        return best
    }

    // MARK: The picture

    /// The camera on the other side of the mirror. Its picture is the mirrored one with left and right exchanged, so that faces keep their winding.
    /// Everything behind the mirror is cut away by the near plane.
    static func camera(_ camera: EvaluatedCamera, behind plane: Plane) -> EvaluatedCamera? {
        let n = plane.normal, d = -simd_dot(n, plane.point)
        func turned(_ v: SIMD3<Double>) -> SIMD3<Double> { v - 2 * simd_dot(n, v) * n }
        let turn = simd_double4x4(SIMD4(turned([1, 0, 0]), 0), SIMD4(turned([0, 1, 0]), 0), SIMD4(turned([0, 0, 1]), 0), SIMD4(-2 * d * n, 1))
        let flip = simd_double4x4(diagonal: SIMD4(-1, 1, 1, 1))
        let position = camera.position - 2 * (simd_dot(n, camera.position) + d) * n
        let view = flip * camera.viewMatrix * turn
        var projection = flip * camera.projMatrix * flip
        let cut = view.inverse.transpose * SIMD4(n, d - plane.cut), corner = projection.inverse.transpose * cut
        let far = projection.inverse * SIMD4(corner.x < 0 ? -1 : 1, corner.y < 0 ? -1 : 1, 1, 1), scale = simd_dot(cut, far)
        guard scale > 0 else { return nil }
        let row = cut / scale
        for i in 0..<4 { projection[i][2] = row[i] }
        guard projection.isFinite, view.isFinite else { return nil }
        return EvaluatedCamera(objectID: camera.objectID, name: camera.name, position: position, forward: turned(camera.forward), up: turned(camera.up), viewMatrix: view, projMatrix: projection,
                               projection: camera.projection, near: camera.near, far: camera.far, aspectRatio: camera.aspectRatio, showSafeFrame: false, optics: camera.optics)
    }

    /// Draws the scene as `draw` does, from behind the mirror. Lamps and shadows are those of the frame itself. There is no haze in it, because this eye
    /// often lies below the ground, where haze is thickest. The lookup adds what lies between the mirror and the thing it shows.
    func picture(_ plane: Plane, packet: RenderPacket, frame: FrameUniforms, lights: [LightUniform], width: Int, height: Int, cache: GPUResourceCache, catalog: PipelineCatalog,
                 on commandBuffer: any MTLCommandBuffer, draw: (RenderPacket, FrameUniforms, [LightUniform], any MTLTexture, any MTLTexture) -> Void) -> Picture? {
        guard let camera = Self.camera(packet.activeCamera, behind: plane), let targets = targets(width: width, height: height, cache: cache) else { return nil }
        let seen = evaluator.reproject(packet, camera: camera)
        let moved = SIMD3<Float>(packet.cameraPositionWorld - camera.position)
        var toThere = matrix_identity_double4x4, back = toThere, shift = matrix_identity_float4x4
        toThere.columns.3 = SIMD4(camera.position, 1)
        back.columns.3 = SIMD4(packet.cameraPositionWorld, 1)
        shift.columns.3 = SIMD4(-moved, 1)
        func float(_ m: simd_double4x4) -> simd_float4x4 { simd_float4x4(SIMD4<Float>(m.columns.0), SIMD4<Float>(m.columns.1), SIMD4<Float>(m.columns.2), SIMD4<Float>(m.columns.3)) }
        var there = frame
        there.viewProjMatrix = float(camera.projMatrix * (camera.viewMatrix * toThere))
        there.viewMatrix = float(camera.viewMatrix * toThere)
        there.invViewProjMatrix = float((camera.projMatrix * (camera.viewMatrix * toThere)).inverse)
        there.lightViewProjMatrix = frame.lightViewProjMatrix * shift
        there.fogColorAndDensity.w = 0
        there.viewportParams = SIMD4(Float(width), Float(height), -frame.viewportParams.z, frame.viewportParams.w)
        let lamps = lights.map { light -> LightUniform in
            var light = light
            light.positionAndKind += SIMD4(moved, 0)
            return light
        }
        draw(seen, there, lamps, targets.raw, targets.depth)
        guard let encoder = commandBuffer.makeComputeCommandEncoder() else { return nil }
        encoder.label = "MacPoly.FlatMirror"
        encoder.setComputePipelineState(catalog.mirrorFlatPipeline)
        for (index, texture) in [targets.raw, targets.depth, targets.color].enumerated() { encoder.setTexture(texture, index: index) }
        encoder.dispatchThreadgroups(MTLSize(width: (width + 7) / 8, height: (height + 7) / 8, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        encoder.endEncoding()
        if targets.color.mipmapLevelCount > 1, let blit = commandBuffer.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: targets.color)
            blit.endEncoding()
        }
        let toClip = camera.projMatrix * (camera.viewMatrix * back)
        return Picture(color: targets.color, depth: targets.depth, plane: SIMD4(SIMD3<Float>(plane.normal), Float(simd_dot(plane.normal, packet.cameraPositionWorld - plane.point))),
                       toClip: float(toClip), fromClip: float(toClip.inverse), jitter: SIMD2(-frame.viewportParams.z, frame.viewportParams.w))
    }

    private func targets(width: Int, height: Int, cache: GPUResourceCache) -> (raw: any MTLTexture, depth: any MTLTexture, color: any MTLTexture)? {
        lock.lock()
        defer { lock.unlock() }
        if let kept, kept.raw.width == width, kept.raw.height == height { return kept }
        kept = nil
        func texture(_ format: MTLPixelFormat, _ label: String, _ usage: MTLTextureUsage, mipmapped: Bool = false) -> (any MTLTexture)? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: mipmapped)
            descriptor.usage = usage
            descriptor.storageMode = .private
            let made = cache.makeResidentTexture(descriptor)
            made?.label = label
            return made
        }
        guard let raw = texture(.rgba16Float, "MacPoly.FlatMirror.Scene", [.renderTarget, .shaderRead]),
              let depth = texture(.depth32Float, "MacPoly.FlatMirror.Depth", [.renderTarget, .shaderRead]),
              let color = texture(.rgba16Float, "MacPoly.FlatMirror", [.shaderRead, .shaderWrite], mipmapped: true) else { return nil }
        kept = (raw, depth, color)
        return kept
    }
}
