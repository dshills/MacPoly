import Metal
import os
import PolyCore
import PolyEvaluation
import simd

/// The space of the live view's shadow pictures. The first picture always covers the whole scene, as seen from the light.
/// Its corners are 0 and 1, and the sharper pictures are smaller squares in it with the same depth.
struct ShadowSpace {
    let direction, center: SIMD3<Double>
    let radius: Double
    private let right, up: SIMD3<Double>

    var width: Double { radius * 2.4 }
    /// The distance between depth 0 and depth 1.
    var depth: Double { radius * 5 + 1.9 }

    init(direction: SIMD3<Double>, bounds: BoundingBox3d) {
        let direction = direction.normalized() ?? SIMD3(0, -1, 0)
        self.direction = direction
        center = bounds.isValid ? bounds.center : .zero
        radius = bounds.isValid ? max(bounds.diagonal * 0.55, 2.5) : 5
        right = simd_normalize(simd_cross(direction, Self.upward(direction)))
        up = simd_cross(right, direction)
    }

    static func upward(_ direction: SIMD3<Double>) -> SIMD3<Double> { abs(direction.y) < 0.95 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0) }

    func place(_ point: SIMD3<Double>) -> SIMD2<Double> {
        let offset = point - center
        return SIMD2(0.5 + simd_dot(offset, right) / width, 0.5 - simd_dot(offset, up) / width)
    }

    func matrix(from camera: SIMD3<Double>) -> simd_float4x4 {
        let middle = center - camera, eye = middle - direction * (radius * 2 + 1)
        let made = CameraMath.orthographic(width: width, aspectRatio: 1, near: 0.1, far: radius * 5 + 2)
            * CameraMath.lookAt(eye: eye, target: middle, up: Self.upward(direction))
        return simd_float4x4(SIMD4<Float>(made.columns.0), SIMD4<Float>(made.columns.1), SIMD4<Float>(made.columns.2), SIMD4<Float>(made.columns.3))
    }
}

/// Decides where the sharper pictures lie. In a wide landscape one pixel of the first picture is as large as a paw.
/// A picture stays where it is until the view leaves it, so shadows do not crawl and a turning view draws nothing again.
enum ShadowWindows {
    static let most = 2
    /// How much larger than needed a new picture is, so that it lasts for a while.
    private static let slack = 1.25

    struct Need: Equatable { var middle: SIMD2<Double>, half: Double }

    /// The squares that hold what the camera sees, the nearest first. Empty when the first picture is sharp enough.
    static func needs(_ packet: RenderPacket, space: ShadowSpace, forRender: Bool) -> [Need] {
        let bounds = packet.sceneBounds, camera = packet.activeCamera
        guard bounds.isValid else { return [] }
        let corners = (0..<8).map { i in
            SIMD3(i & 1 == 0 ? bounds.min.x : bounds.max.x, i & 2 == 0 ? bounds.min.y : bounds.max.y, i & 4 == 0 ? bounds.min.z : bounds.max.z)
        }
        let view = camera.viewMatrix
        func away(_ point: SIMD3<Double>) -> Double { -(view * SIMD4(point, 1)).z }
        let last = min(corners.map(away).max() ?? 0, camera.far)
        guard last > camera.near, let first = nearest(packet, away: away, before: last, forRender: forRender) else { return [] }
        let near = min(max(first, last / 256), last / 2), middle = min(near * 2, last)

        let places = corners.map(space.place)
        let low = places.reduce(places[0], simd_min), high = places.reduce(places[0], simd_max)
        var needs: [Need] = []
        for end in [middle, (middle * last).squareRoot()] {
            let ball = seen(camera, from: near, to: end), at = space.place(ball.center), size = ball.radius / space.width
            // Nothing outside the scene can catch a shadow.
            let from = simd_max(at - size, low), to = simd_min(at + size, high)
            guard all(from .< to) else { continue }
            let need = Need(middle: (from + to) / 2, half: max(to.x - from.x, to.y - from.y) / 2)
            guard scale(need) >= 1.9 else { continue }
            if let other = needs.last, scale(other) < scale(need) * 1.9 { continue }
            needs.append(need)
        }
        return needs
    }

    /// Where a tenth of what the picture shows has begun, measured along the view. Ground that runs under the camera does not count.
    private static func nearest(_ packet: RenderPacket, away: (SIMD3<Double>) -> Double, before last: Double, forRender: Bool) -> Double? {
        let camera = packet.activeCamera
        var found: [(at: Double, weight: Double)] = []
        // Enough to tell, also in scenes with very many objects.
        for index in stride(from: 0, to: packet.instances.count, by: max(1, packet.instances.count / 2048)) {
            let instance = packet.instances[index], bounds = instance.worldBounds
            guard forRender ? instance.renderVisible : instance.viewportVisible, bounds.isValid else { continue }
            let size = bounds.diagonal / 2, middle = away(bounds.center), clip = camera.viewProjMatrix * SIMD4(bounds.center, 1)
            guard middle > size, middle - size > camera.near, clip.w > 1e-9 || camera.orthoWidth != nil else { continue }
            let reach = size / middle * max(abs(camera.projMatrix[0][0]), abs(camera.projMatrix[1][1])) + 1
            guard abs(clip.x / clip.w) < reach, abs(clip.y / clip.w) < reach else { continue }
            found.append((middle - size, min(size * size / (middle * middle), 1)))
        }
        guard !found.isEmpty else { return last / 16 }
        found.sort { $0.at < $1.at }
        var left = found.reduce(0) { $0 + $1.weight } * 0.1
        for one in found {
            left -= one.weight
            if left <= 0 { return one.at }
        }
        return found.last?.at
    }

    /// The smallest ball around the part of the view between two distances.
    private static func seen(_ camera: EvaluatedCamera, from near: Double, to far: Double) -> (center: SIMD3<Double>, radius: Double) {
        let projection = camera.projMatrix
        if camera.orthoWidth != nil {
            let half = hypot(1 / max(abs(projection[0][0]), 1e-9), 1 / max(abs(projection[1][1]), 1e-9))
            return (camera.position + camera.forward * ((near + far) / 2), hypot((far - near) / 2, half))
        }
        // A shifted lens looks past the middle on one side.
        let slope = hypot((1 + abs(projection[2][0])) / max(abs(projection[0][0]), 1e-9), (1 + abs(projection[2][1])) / max(abs(projection[1][1]), 1e-9))
        let middle = min((near + far) * (1 + slope * slope) / 2, far)
        return (camera.position + camera.forward * middle, hypot(far - middle, far * slope))
    }

    private static func scale(_ need: Need) -> Double {
        let ideal = 1 / (2 * slack * max(need.half, 1e-6))
        return exp2((2 * log2(ideal)).rounded(.down) / 2)
    }

    /// A square for each need: xy = its corner in the first picture, z = how much sharper it is.
    /// Those of the last frame stay as long as they still serve. New ones lie on whole pixels, so equal views get equal shadows.
    static func fit(_ needs: [Need], kept: [SIMD4<Float>]) -> [SIMD4<Float>] {
        needs.enumerated().map { index, need in
            if index < kept.count {
                let old = SIMD4<Double>(kept[index]), corner = SIMD2(old.x, old.y)
                if old.z > 0.4 / (2 * need.half), all(corner .<= need.middle - need.half), all(corner + 1 / old.z .>= need.middle + need.half) { return kept[index] }
            }
            let scale = scale(need), step = 1 / (scale * Double(ShaderConstants.shadowMapSize))
            let corner = ((need.middle - 0.5 / scale) / step).rounded(.toNearestOrAwayFromZero) * step
            return SIMD4(Float(corner.x), Float(corner.y), Float(scale), 0)
        }
    }

    /// Turns the matrix of the first picture into that of a sharper one.
    static func matrix(_ window: SIMD4<Float>, _ whole: simd_float4x4) -> simd_float4x4 {
        var zoom = matrix_identity_float4x4
        zoom[0][0] = window.z
        zoom[1][1] = window.z
        zoom[3][0] = window.z * (1 - 2 * window.x) - 1
        zoom[3][1] = 1 - window.z * (1 - 2 * window.y)
        return zoom * whole
    }
}

/// The sharper pictures that a view has already drawn for this scene and light.
public final class KeptShadows {
    let windows: [SIMD4<Float>]
    /// While the view moves, pictures that no longer fit quite well stay for a moment. They are still right, and drawing them again
    /// in every frame would slow the view down. Places outside them use the first picture.
    let waits: Bool
    /// True when better ones are due.
    fileprivate(set) var isBehind = false
    static let time = 0.25

    init(windows: [SIMD4<Float>], waits: Bool) {
        self.windows = windows
        self.waits = waits
    }
}

extension FrameUniforms {
    /// Places the shadow pictures of a light.
    mutating func placeShadows(_ space: ShadowSpace, packet: RenderPacket, forRender: Bool, kept: KeptShadows?) {
        lightViewProjMatrix = space.matrix(from: packet.cameraPositionWorld)
        let pixel = Float(space.width) / Float(ShaderConstants.shadowMapSize)
        shadowUse.x = 1 / Float(space.depth)
        shadowUse.y = pixel
        // Smoke looks up only the first picture. Its margin is three pixels, or less in small scenes.
        shadowParams.z = min(0.0018, 3 * pixel * shadowUse.x)
        var windows = ShadowWindows.fit(ShadowWindows.needs(packet, space: space, forRender: forRender), kept: kept?.windows ?? [])
        for index in windows.indices { windows[index].w = pixel / windows[index].z }
        if let kept, kept.waits, !kept.windows.isEmpty, kept.windows != windows {
            windows = kept.windows
            kept.isBehind = true
        }
        shadowWindow0 = windows.first ?? .zero
        shadowWindow1 = windows.count > 1 ? windows[1] : .zero
    }

    var shadowWindows: [SIMD4<Float>] { [shadowWindow0, shadowWindow1].filter { $0.z > 0 } }
}

extension MTLTextureDescriptor {
    /// One layer for the whole scene and one for each sharper picture.
    static func shadows(_ frame: FrameUniforms) -> MTLTextureDescriptor {
        let made = MTLTextureDescriptor()
        made.textureType = .type2DArray
        made.pixelFormat = .depth32Float
        made.width = ShaderConstants.shadowMapSize
        made.height = ShaderConstants.shadowMapSize
        made.arrayLength = 1 + frame.shadowWindows.count
        made.usage = [.renderTarget, .shaderRead]
        made.storageMode = .private
        return made
    }
}

extension MTLTexture {
    /// The same shadow pictures for shaders that expect layers, or only the first one for those that do not.
    func asShadows(layered: Bool) -> any MTLTexture {
        let wanted: MTLTextureType = layered ? .type2DArray : .type2D
        guard textureType != wanted else { return self }
        return makeTextureView(pixelFormat: pixelFormat, textureType: wanted, levels: 0..<1, slices: 0..<1) ?? self
    }
}

/// How much light glass, water and see-through surfaces let pass on its way from the light, by the same rule as in Realistic.
/// Kept next to the shadow pictures. Scenes without such surfaces never compile or draw any of it.
final class ClearShadows: @unchecked Sendable {
    static let size = 1024
    struct Pictures {
        /// The light that is left, and the depth of the first surface that takes some.
        let light, depth: any MTLTexture
    }

    private let library: any MTLLibrary
    private let state = OSAllocatedUnfairLock<(pipeline: (any MTLRenderPipelineState)?, pictures: Pictures?, none: Pictures?)>(uncheckedState: (nil, nil, nil))

    init(library: any MTLLibrary) { self.library = library }

    static func lets(_ material: MaterialResource) -> Bool { SurfaceBinding.fades(material) || SurfaceBinding.isClear(material) }

    private func make(_ size: Int, layers: Int) -> Pictures? {
        func texture(_ format: MTLPixelFormat, _ label: String) -> (any MTLTexture)? {
            let descriptor = MTLTextureDescriptor()
            descriptor.textureType = .type2DArray
            descriptor.pixelFormat = format
            descriptor.width = size
            descriptor.height = size
            descriptor.arrayLength = layers
            descriptor.usage = [.renderTarget, .shaderRead]
            descriptor.storageMode = .private
            let made = library.device.makeTexture(descriptor: descriptor)
            made?.label = label
            return made
        }
        guard let light = texture(.rgba8Unorm, "MacPoly.ClearShadow"), let depth = texture(.r32Float, "MacPoly.ClearShadow.Depth") else { return nil }
        return Pictures(light: light, depth: depth)
    }

    /// The pictures to draw into. The view looks up the same ones until the shadows are drawn again.
    func pictures(layers: Int) -> Pictures? {
        state.withLockUnchecked { state in
            if let ready = state.pictures, ready.light.arrayLength >= layers { return ready }
            state.pictures = make(Self.size, layers: layers)
            return state.pictures
        }
    }

    func pipeline() throws -> any MTLRenderPipelineState {
        try state.withLockUnchecked { state in
            if let ready = state.pipeline { return ready }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = "MacPoly.ClearShadow"
            descriptor.vertexFunction = library.makeFunction(name: "shadow_vertex")
            descriptor.fragmentFunction = library.makeFunction(name: "clear_shadow_fragment")
            let light = descriptor.colorAttachments[0]!, depth = descriptor.colorAttachments[1]!
            light.pixelFormat = .rgba8Unorm
            light.isBlendingEnabled = true
            light.sourceRGBBlendFactor = .zero
            light.destinationRGBBlendFactor = .sourceColor
            // Alpha marks water, and the mark stays whatever else lies in the way.
            light.alphaBlendOperation = .min
            depth.pixelFormat = .r32Float
            depth.isBlendingEnabled = true
            depth.rgbBlendOperation = .min
            depth.alphaBlendOperation = .min
            let made = try library.device.makeRenderPipelineState(descriptor: descriptor)
            state.pipeline = made
            return made
        }
    }

    /// Textures must always be bound. Without clear surfaces these are never read.
    private func current(_ used: Bool) -> Pictures? {
        state.withLockUnchecked { state in
            if used, let ready = state.pictures { return ready }
            if state.none == nil { state.none = make(1, layers: 1) }
            return state.none
        }
    }

    func bind(_ used: Bool, to encoder: any MTLComputeCommandEncoder) {
        let pictures = current(used)
        encoder.setTexture(pictures?.light, index: ShaderTextureIndex.clearShadow)
        encoder.setTexture(pictures?.depth, index: ShaderTextureIndex.clearShadowDepth)
    }

    func bind(_ used: Bool, to encoder: any MTLRenderCommandEncoder, light: Int, depth: Int) {
        let pictures = current(used)
        encoder.setFragmentTexture(pictures?.light, index: light)
        encoder.setFragmentTexture(pictures?.depth, index: depth)
    }

    func pass(_ pictures: Pictures, layer: Int) -> MTLRenderPassDescriptor {
        let pass = MTLRenderPassDescriptor()
        for (index, texture) in [pictures.light, pictures.depth].enumerated() {
            pass.colorAttachments[index].texture = texture
            pass.colorAttachments[index].slice = layer
            pass.colorAttachments[index].loadAction = .clear
            pass.colorAttachments[index].clearColor = MTLClearColor(red: 1, green: 1, blue: 1, alpha: 1)
            pass.colorAttachments[index].storeAction = .store
        }
        return pass
    }
}
