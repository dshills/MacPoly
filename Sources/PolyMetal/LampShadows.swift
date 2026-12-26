import Metal
import PolyCore
import PolyEvaluation
import simd

/// Which lamps throw a shadow in the live view, and where their pictures lie. A bulb sees the scene through the six sides of a cube,
/// an area light through the five in front of it, and a narrow spot through one. Sides with nothing in reach are left out.
public struct LampShadowPlan: Equatable {
    /// The most lamps with a shadow at a time.
    static let most = 4
    static let empty: UInt32 = .max

    struct Lamp: Equatable {
        let id: ObjectID
        /// The place in the list of lights that the shaders get.
        let light: Int
        let position: SIMD3<Double>
        let right, up, ahead: SIMD3<Double>
        /// Half the width of a side at a distance of 1.
        let slope: Double
        let near, far: Double
        /// 6 for a cube, 1 for a narrow spot.
        let sides: UInt32
        /// Half the size of what glows. The edge of the shadow gets softer with it.
        let radius: Double
        /// The picture of each side, or `empty`.
        var pictures: [UInt32]

        /// Right, up and ahead for a side of the cube, as the shader reads it back.
        func axes(_ side: Int) -> (right: SIMD3<Double>, up: SIMD3<Double>, ahead: SIMD3<Double>) {
            switch side {
            case 0: (right, up, ahead)
            case 1: (-right, up, -ahead)
            case 2: (-ahead, up, right)
            case 3: (ahead, up, -right)
            case 4: (right, -ahead, up)
            default: (right, ahead, -up)
            }
        }

        func matrix(_ side: Int, from camera: SIMD3<Double>) -> simd_float4x4 {
            let (r, u, a) = axes(side), at = position - camera, depth = far / (far - near)
            func row(_ v: SIMD3<Double>, _ scale: Double, _ shift: Double) -> SIMD4<Float> {
                SIMD4(Float(v.x * scale), Float(v.y * scale), Float(v.z * scale), Float(-simd_dot(v, at) * scale + shift))
            }
            return simd_float4x4(rows: [row(r, 1 / slope, 0), row(u, 1 / slope, 0), row(a, depth, -near * depth), row(a, 1, 0)])
        }

        /// Whether something this large can show on a side.
        func sees(_ bounds: BoundingBox3d, side: Int) -> Bool {
            guard bounds.isValid else { return false }
            let (r, u, a) = axes(side), away = bounds.center - position, size = bounds.diagonal / 2
            let deep = simd_dot(away, a), edge = max(deep, 0) * slope + size * (1 + slope * slope).squareRoot()
            return deep > -size && deep - size < far && abs(simd_dot(away, r)) < edge && abs(simd_dot(away, u)) < edge
        }
    }

    let scene: UUID
    let forRender: Bool
    /// In the order of the scene, so that a turning view keeps its pictures when only the ranking changes.
    let lamps: [Lamp]
    let count: Int
    /// Places in `lamps`, the strongest first.
    let ranking: [Int]

    public static func == (a: Self, b: Self) -> Bool { a.scene == b.scene && a.forRender == b.forRender && a.lamps == b.lamps }

    /// Fewer pixels for each when there are many, so that they never take more than 60 MB.
    var size: Int { count <= 12 ? 1024 : 768 }

    /// Nil when no lamp of the scene throws a shadow. `kept` holds the lamps that have one already. They stay until another is clearly stronger.
    init?(_ packet: RenderPacket, forRender: Bool, kept: [ObjectID] = []) {
        let shown = packet.instances.filter { (forRender ? $0.renderVisible : $0.viewportVisible) && $0.worldBounds.isValid }
        var found: [(lamp: Lamp, power: Double)] = [], light = 0
        // The same lights in the same order as `buildLightingAndFrame`.
        for lamp in packet.lights where (forRender ? lamp.renderVisible : lamp.viewportVisible) && lamp.intensity > 0 {
            defer { light += 1 }
            guard light < ShaderConstants.maxLights else { break }
            guard lamp.castsShadows, lamp.kind != .directional, let place = Self.place(lamp, light: light, packet: packet) else { continue }
            let power = Self.power(lamp, on: shown, packet: packet) * (kept.contains(lamp.objectID) ? 1.4 : 1)
            if power > 0 { found.append((place, power)) }
        }
        guard !found.isEmpty else { return nil }
        // Equal lamps keep the order of the scene, so equal views choose the same ones.
        let strongest = found.enumerated().sorted { ($0.element.power, $1.offset) > ($1.element.power, $0.offset) }.prefix(Self.most).map(\.element.lamp)
        let chosen = strongest.sorted { $0.light < $1.light }
        ranking = strongest.compactMap { lamp in chosen.firstIndex { $0.light == lamp.light } }
        var next: UInt32 = 0
        let batches = packet.instanceBatches.isEmpty ? nil : packet.sceneBounds
        lamps = chosen.map { lamp in
            var lamp = lamp
            for side in lamp.pictures.indices where lamp.pictures[side] != Self.empty {
                guard shown.contains(where: { lamp.sees($0.worldBounds, side: side) }) || batches.map({ lamp.sees($0, side: side) }) == true else {
                    lamp.pictures[side] = Self.empty
                    continue
                }
                lamp.pictures[side] = next
                next += 1
            }
            return lamp
        }
        guard next > 0 else { return nil }
        count = Int(next)
        scene = packet.sceneIdentity
        self.forRender = forRender
    }

    private static func place(_ lamp: EvaluatedLight, light: Int, packet: RenderPacket) -> Lamp? {
        guard let ahead = lamp.worldDirection.normalized() else { return nil }
        let across = simd_cross(ahead, abs(ahead.y) < 0.95 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0))
        let right = simd_normalize(across), up = simd_cross(right, ahead)
        var slope = 1.0, count: UInt32 = 6, sides = [UInt32](repeating: 0, count: 6), radius = lamp.shaping.sourceRadius
        switch lamp.kind {
        case .directional: return nil
        case .point: break
        case .spot:
            // Up to 100 degrees fit one side well.
            if lamp.outerCosine > 0.643 {
                slope = max((1 - lamp.outerCosine * lamp.outerCosine).squareRoot() / lamp.outerCosine * 1.04, 0.01)
                count = 1
                sides = [0] + [UInt32](repeating: empty, count: 5)
            }
        case .area(let width, let height):
            radius = (max(width, 1e-3) * max(height, 1e-3)).squareRoot() / 2
            sides[1] = empty
        }
        let bounds = packet.sceneBounds
        let farthest = bounds.isValid ? simd_distance(bounds.center, lamp.worldPosition) + bounds.diagonal / 2 : 100
        let far = max(min(lamp.range.flatMap { $0 > 0 ? $0 : nil } ?? farthest, farthest), 0.1)
        return Lamp(id: lamp.objectID, light: light, position: lamp.worldPosition, right: right, up: up, ahead: ahead, slope: slope,
                    near: min(max(far / 4000, 0.005), far / 4), far: far, sides: count, radius: radius, pictures: sides)
    }

    /// Roughly how much light the lamp brings into the picture: on each shape in view, by how large the shape looks.
    private static func power(_ lamp: EvaluatedLight, on shown: [RenderInstance], packet: RenderPacket) -> Double {
        let camera = packet.activeCamera, wide = max(abs(camera.projMatrix[0][0]), abs(camera.projMatrix[1][1]))
        var sum = 0.0
        for index in stride(from: 0, to: shown.count, by: max(1, shown.count / 512)) {
            let bounds = shown[index].worldBounds, size = max(bounds.diagonal / 2, 1e-3)
            let away = bounds.center - camera.position, deep = simd_dot(away, camera.forward)
            guard deep > -size else { continue }
            let clip = camera.viewProjMatrix * SIMD4(bounds.center, 1)
            if clip.w > size, max(abs(clip.x), abs(clip.y)) / clip.w > 1 + size / clip.w * wide { continue }
            let looks = min(size * size / max(simd_length_squared(away), 1e-6), 1)
            // From its nearest point: a lamp next to a long wall lights a part of it well.
            let square = max(simd_distance_squared(simd_clamp(lamp.worldPosition, bounds.min, bounds.max), lamp.worldPosition), 0.05)
            var light = 1 / square
            if let range = lamp.range, range > 0 {
                let part = max(1 - square * square / (range * range * range * range), 0)
                light *= part * part
            }
            sum += looks * light
        }
        let area = lamp.areaWidth > 0 && lamp.areaHeight > 0 && !packet.calibratedLighting ? lamp.areaWidth * lamp.areaHeight : 1
        return sum * lamp.intensity * area * max(simd_dot(lamp.linearColor, SIMD3(0.2126, 0.7152, 0.0722)), 0)
    }

    func descriptor() -> MTLTextureDescriptor {
        let made = MTLTextureDescriptor()
        made.textureType = .type2DArray
        made.pixelFormat = .depth32Float
        made.width = size
        made.height = size
        made.arrayLength = count
        made.usage = [.renderTarget, .shaderRead]
        made.storageMode = .private
        return made
    }
}

/// Same layout as `LampShadow` in the shaders.
struct LampShadowPlace {
    var place = SIMD4<Float>.zero, right = SIMD4<Float>.zero, up = SIMD4<Float>.zero, ahead = SIMD4<Float>.zero
    var pictures0 = SIMD4<UInt32>(repeating: LampShadowPlan.empty), pictures1 = SIMD4<UInt32>(repeating: LampShadowPlan.empty)
}

/// Same layout as `LampShadows` in the shaders.
struct LampShadowUniforms {
    /// x = the size of a pixel for a side that is 1 wide, y = samples to find what is in the way, z = samples of the edge
    var use = SIMD4<Float>.zero
    var lamps = (LampShadowPlace(), LampShadowPlace(), LampShadowPlace(), LampShadowPlace())
}

/// Finished shadow pictures of the lamps in `plan`.
public struct LampShadows {
    let plan: LampShadowPlan
    let texture: any MTLTexture
    /// How much of each shadow shows, from 0 to 1.
    var strength = [Float](repeating: 1, count: LampShadowPlan.most)
    /// A moving view takes fewer samples.
    var fewer = false

    func uniforms(from camera: SIMD3<Double>, turn: Float = 0) -> LampShadowUniforms {
        var made = LampShadowUniforms()
        made.use = SIMD4(1 / Float(plan.size), fewer ? 5 : 8, fewer ? 5 : 10, turn)
        func place(_ index: Int) -> LampShadowPlace {
            guard index < plan.lamps.count else { return LampShadowPlace() }
            let lamp = plan.lamps[index], p = lamp.pictures
            return LampShadowPlace(place: SIMD4(SIMD3<Float>(lamp.position - camera), Float(lamp.radius)),
                                   right: SIMD4(SIMD3<Float>(lamp.right), Float(lamp.slope)),
                                   up: SIMD4(SIMD3<Float>(lamp.up), Float(lamp.near)), ahead: SIMD4(SIMD3<Float>(lamp.ahead), Float(lamp.far)),
                                   pictures0: SIMD4(p[0], p[1], p[2], p[3]), pictures1: SIMD4(p[4], p[5], lamp.sides, strength[index].bitPattern))
        }
        made.lamps = (place(0), place(1), place(2), place(3))
        return made
    }

    /// Tells each light which of the shadows is its own.
    func mark(_ lights: [LightUniform]) -> [LightUniform] {
        var lights = lights
        for (index, lamp) in plan.lamps.enumerated() where lamp.light < lights.count && strength[index] > 0 { lights[lamp.light].spotParams.z = Float(index + 1) }
        return lights
    }
}

/// Takes shadows of lamps away while a moving view or a playing scene is too slow, before the picture gets smaller.
struct LampShadowBrake {
    /// What a frame was drawn with.
    struct Frame: Equatable { let allowed, used: Int; let isSettled: Bool }

    private(set) var allowed = LampShadowPlan.most
    /// What was given up: how many were allowed, and how long frames took before and after.
    private var given: [(allowed: Int, before: Double, after: Double?)] = []
    private var slow = 0, fast = 0

    /// Learns from a frame. Returns true when nothing else needs to give way. `inFull` tells whether the picture has its full detail.
    mutating func record(milliseconds: Double, _ frame: Frame, inFull: Bool) -> Bool {
        guard milliseconds.isFinite, milliseconds > 0 else { return true }
        // Frames that were on their way before a change, or show a shadow that still fades, say nothing about the new state.
        guard frame.allowed == allowed, frame.isSettled else { return true }
        if let last = given.indices.last, given[last].after == nil { given[last].after = milliseconds }
        if milliseconds > MotionDetail.limit, frame.used > 0 {
            fast = 0
            slow += 1
            // Two in a row must agree, because other work can hold up a single one.
            guard slow >= 2 else { return true }
            slow = 0
            given.append((allowed, milliseconds, nil))
            allowed = milliseconds > MotionDetail.limit * 2 ? 0 : frame.used > 2 ? 2 : frame.used - 1
            return true
        }
        slow = 0
        if inFull, let last = given.last, let after = last.after, milliseconds + max(last.before - after, 0) <= MotionDetail.budget {
            fast += 1
            guard fast >= 12 else { return false }
            fast = 0
            allowed = last.allowed
            given.removeLast()
        } else {
            fast = 0
        }
        return false
    }
}

/// The pictures a view has already drawn. Turning the camera needs no new ones while the same lamps matter most.
final class KeptLampShadows {
    /// How long a shadow takes to come or go.
    static let fade = 0.2
    private static let together = 0.25

    private var texture: (any MTLTexture)?
    private var drawn: LampShadowPlan?
    /// The places in `drawn` whose pictures are finished.
    private var finished: Set<Int> = []
    private(set) var brake = LampShadowBrake()
    private var strength: [ObjectID: Double] = [:]
    private var scene: UUID?
    private var sceneChanged = -Double.infinity, time = -Double.infinity
    private var plays = false
    private(set) var isBusy = false
    /// What the last frame was drawn with. Nil without such shadows.
    private(set) var frame: LampShadowBrake.Frame?
    /// Whether the last frame had to draw new pictures.
    private(set) var drewPictures = false

    func record(milliseconds: Double, _ frame: LampShadowBrake.Frame, inFull: Bool) -> Bool {
        brake.record(milliseconds: milliseconds, frame, inFull: inFull)
    }

    /// Call once before a frame. Returns true when its lamps get less than at rest, so that it needs a last frame in full.
    func begin(_ packet: RenderPacket, moves: Bool, adapts: Bool, at now: Double) -> Bool {
        if scene != packet.sceneIdentity {
            plays = scene != nil && now - sceneChanged < Self.together
            (scene, sceneChanged) = (packet.sceneIdentity, now)
        }
        isBusy = adapts && (moves || plays && now - sceneChanged < Self.together)
        time = isBusy ? now : -.infinity
        if !isBusy { strength = [:] }
        (frame, drewPictures) = (nil, false)
        return isBusy && drawn != nil
    }

    /// Seconds until a scene that plays or is being changed counts as still.
    func untilRest(at now: Double) -> Double { plays ? max(0, sceneChanged + Self.together - now) : 0 }

    /// What this frame needs, or nil without such lamps.
    func prepare(_ packet: RenderPacket, forRender: Bool, frame uniforms: FrameUniforms, encoder: SceneRenderEncoder, commandBuffer: any MTLCommandBuffer,
                 table: ViewportDrawTable?) -> LampShadows? {
        guard let plan = LampShadowPlan(packet, forRender: forRender, kept: drawn?.lamps.map(\.id) ?? []) else {
            forget()
            return nil
        }
        var shown = [Float](repeating: 1, count: LampShadowPlan.most), settled = true
        if isBusy {
            var next: [ObjectID: Double] = [:]
            for (rank, index) in plan.ranking.enumerated() {
                let id = plan.lamps[index].id, wanted = rank < brake.allowed ? 1.0 : 0
                let now = strength[id].map { $0 + min(max(wanted - $0, -step), step) } ?? 1
                next[id] = now
                shown[index] = Float(now)
                settled = settled && now == wanted
            }
            strength = next
            last = time
        } else {
            last = -.infinity
        }
        // A brush paints into pictures that belong to no scene yet.
        let paints = table?.paintMaps != nil
        if drawn != plan || paints { (drawn, finished) = (plan, []) }
        let used = plan.lamps.indices.filter { shown[$0] > 0 }
        frame = .init(allowed: brake.allowed, used: used.count, isSettled: settled)
        guard !used.isEmpty else { return nil }
        if texture == nil || texture!.arrayLength < plan.count || texture!.width != plan.size {
            texture = encoder.cache.makeResidentTexture(plan.descriptor())
            texture?.label = "MacPoly.Viewport.LampShadows"
            finished = []
        }
        guard let texture else { drawn = nil; return nil }
        let missing = used.filter { !finished.contains($0) }
        if !missing.isEmpty {
            drewPictures = true
            if encoder.encodeLampShadows(plan, only: missing, texture: texture, commandBuffer: commandBuffer, packet: packet, frameUniforms: uniforms, viewportTable: table), !paints {
                finished.formUnion(missing)
            }
        }
        return LampShadows(plan: plan, texture: texture, strength: shown, fewer: isBusy)
    }

    /// The time of the last frame of the same move, to know how far a shadow has faded since.
    private var last = -Double.infinity
    private var step: Double { last.isFinite ? max(time - last, 0) / Self.fade : 0 }

    /// A lost frame may have taken its pictures with it.
    func lost() { finished = [] }

    func forget() { (texture, drawn, finished) = (nil, nil, []) }
}
