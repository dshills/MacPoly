import Foundation
import Metal
import os
import PolyCore
import simd

/// Decides how much detail the scene gets while the view moves. A view that keeps up is drawn in full.
struct MotionDetail {
    struct Step: Equatable {
        /// Part of the full width and height.
        var scale: Double
        /// Soft shadows and darkened corners take half as many samples. Hard to see in a moving picture, so this goes first.
        var fewerSamples: Bool
    }

    /// Most detail first.
    static let steps = [Step(scale: 1, fewerSamples: false)] + [1, 0.85, 0.78, 0.7, 0.6, 0.5].map { Step(scale: $0, fewerSamples: true) }
    /// Graphics time that leaves room for 60 frames a second.
    static let budget = 12.5
    /// Slower than this is worth less detail. The gap to `budget` keeps the detail from going back and forth.
    static let limit = 14.5
    /// The view stands still when its camera has not changed for this long.
    static let rest = 0.15
    /// Two changes further apart are separate jumps, such as Front View and then Top View. Each is drawn at full size.
    private static let together = 0.25

    private(set) var step = 0
    /// Whether the view has soft effects. Without them only a smaller picture saves time.
    var hasSoftEffects = false
    private var lastChange = -Double.infinity
    private var isMoving = false
    private var slowFrames = 0
    private var fastFrames = 0

    var scale: Double { Self.steps[step].scale }
    var fewerSamples: Bool { Self.steps[step].fewerSamples }

    mutating func cameraChanged(at time: Double) {
        isMoving = time - lastChange < Self.together
        lastChange = time
    }

    /// Anything but a camera move is shown in full.
    mutating func stop() { isMoving = false; lastChange = -.infinity }

    func moves(at time: Double) -> Bool { isMoving && time - lastChange < Self.rest }
    /// Seconds until the view counts as still.
    func untilRest(at time: Double) -> Double { max(0, lastChange + Self.rest - time) }

    /// Expected frame time compared with full detail. Fewer samples save at least a tenth on an M1 Pro. Counting on
    /// too little is safe: the next frames show whether it was enough.
    private func cost(_ index: Int) -> Double {
        let step = Self.steps[index]
        return step.scale * step.scale * (step.fewerSamples && hasSoftEffects ? 0.9 : 1)
    }

    /// Learns from a frame of a moving view. Two in a row must agree, because other work can hold up a single one.
    mutating func record(milliseconds: Double, step drawn: Int) {
        guard milliseconds.isFinite, milliseconds > 0, drawn == step else { return }
        let expected = { [self] (index: Int) in milliseconds * cost(index) / cost(drawn) }
        let fits = { (index: Int) in expected(index) <= Self.budget }
        if milliseconds > Self.limit, step < Self.steps.count - 1 {
            fastFrames = 0
            slowFrames += 1
            guard slowFrames >= 2 else { return }
            // A sharp picture is worth keeping as long as it is fast enough at all.
            step = (step + 1..<Self.steps.count).first { fits($0) || Self.steps[$0].scale == 1 && expected($0) <= Self.limit }
                ?? Self.steps.count - 1
            slowFrames = 0
        } else if step > 0, fits(step - 1) {
            slowFrames = 0
            fastFrames += 1
            guard fastFrames >= 12 else { return }
            step -= 1
            fastFrames = 0
        } else {
            slowFrames = 0
            fastFrames = 0
        }
    }
}

/// A ray traced view that is slow to draw shows each change at half size first. Without that, every step of a slider
/// would wait for a full picture of the step before it.
struct TraceLook {
    struct Picture: Equatable { let packet: UUID, generation: UInt64, width: Int, height: Int }

    static let scale = 0.5
    /// A full pass that is faster than this comes at once.
    static let patience = 0.05
    /// The full picture waits until nothing has changed for this long.
    static let rest = 0.1

    private var shown: Picture?
    private var lastChange = -Double.infinity
    /// Expected time of a pass at full size. The first pass in a scene is not known, so it is taken to be slow.
    private var fullPass = Double.infinity

    mutating func show(_ picture: Picture, at time: Double) {
        guard shown != picture else { return }
        shown = picture
        lastChange = time
    }

    mutating func record(seconds: Double) { if seconds.isFinite, seconds > 0 { fullPass = seconds } }

    func isWanted(at time: Double) -> Bool { fullPass > Self.patience && untilRest(at: time) > 0 }
    func untilRest(at time: Double) -> Double { max(0, lastChange + Self.rest - time) }
}

/// Frame times on their way from the graphics chip to the next frame. They do not wait for a busy main thread.
final class MotionTimes: Sendable {
    private let times = OSAllocatedUnfairLock(initialState: [Frame]())
    /// `step` is nil for a scene that plays. `lamps` is nil without shadows of lamps.
    struct Frame { let milliseconds: Double, step: Int?, lamps: LampShadowBrake.Frame? }
    func add(milliseconds: Double, step: Int?, lamps: LampShadowBrake.Frame? = nil) {
        times.withLock { $0.append(Frame(milliseconds: milliseconds, step: step, lamps: lamps)) }
    }
    func take() -> [Frame] { times.withLock { let all = $0; $0 = []; return all } }
}

/// The smaller pictures of a moving view, and the pass that brings color and depth back to full size.
@MainActor
final class MotionTargets {
    let cache: GPUResourceCache
    let color, depth, postA, postB, bloomA, bloomB: any MTLTexture
    private let pipeline: any MTLRenderPipelineState
    private let depthState: any MTLDepthStencilState

    var width: Int { color.width }
    var height: Int { color.height }

    init?(width: Int, height: Int, cache: GPUResourceCache, reusing old: MotionTargets?) {
        func texture(_ format: MTLPixelFormat, _ usage: MTLTextureUsage, glow: Bool = false, _ name: String) -> (any MTLTexture)? {
            let size: (width: Int, height: Int) = glow ? SceneGlow.viewSize(width: width, height: height) : (width, height)
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: size.width, height: size.height, mipmapped: false)
            descriptor.usage = usage
            descriptor.storageMode = .private
            let texture = cache.makeResidentTexture(descriptor)
            texture?.label = "MacPoly.Motion.\(name)"
            return texture
        }
        guard let shaders = old.map({ ($0.pipeline, $0.depthState) }) ?? Self.makeShaders(cache),
              let color = texture(.rgba16Float, [.renderTarget, .shaderRead], "Color"),
              let depth = texture(.depth32Float, [.renderTarget, .shaderRead], "Depth"),
              let postA = texture(.rgba16Float, [.shaderRead, .shaderWrite], "PostA"),
              let postB = texture(.rgba16Float, [.shaderRead, .shaderWrite], "PostB"),
              let bloomA = texture(.rgba16Float, [.shaderRead, .shaderWrite], glow: true, "BloomA"),
              let bloomB = texture(.rgba16Float, [.shaderRead, .shaderWrite], glow: true, "BloomB") else { return nil }
        self.cache = cache
        (pipeline, depthState) = shaders
        (self.color, self.depth, self.postA, self.postB, self.bloomA, self.bloomB) = (color, depth, postA, postB, bloomA, bloomB)
    }

    /// Fills the full size color and depth, so that everything drawn after the scene works as it does in a still view.
    func enlarge(_ source: any MTLTexture, commandBuffer: any MTLCommandBuffer, color target: any MTLTexture, depth targetDepth: any MTLTexture) -> Bool {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = targetDepth
        pass.depthAttachment.loadAction = .dontCare
        pass.depthAttachment.storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        encoder.label = "MacPoly.Motion.Enlarge"
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depthState)
        encoder.setFragmentTexture(source, index: 0)
        encoder.setFragmentTexture(depth, index: 1)
        var size = SIMD2(Float(target.width), Float(target.height))
        encoder.setFragmentBytes(&size, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return true
    }

    private static func makeShaders(_ cache: GPUResourceCache) -> (any MTLRenderPipelineState, any MTLDepthStencilState)? {
        do {
            let library = try cache.device.makeLibrary(source: source, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = "MacPoly.Motion.Enlarge"
            descriptor.vertexFunction = library.makeFunction(name: "enlarge_vertex")
            descriptor.fragmentFunction = library.makeFunction(name: "enlarge_fragment")
            descriptor.colorAttachments[0].pixelFormat = .rgba16Float
            descriptor.depthAttachmentPixelFormat = .depth32Float
            let depth = MTLDepthStencilDescriptor()
            depth.depthCompareFunction = .always
            depth.isDepthWriteEnabled = true
            guard let state = cache.device.makeDepthStencilState(descriptor: depth) else { return nil }
            return (try cache.device.makeRenderPipelineState(descriptor: descriptor), state)
        } catch {
            cache.recordFailure("The moving view cannot be drawn smaller: \(error.localizedDescription)")
            return nil
        }
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    vertex float4 enlarge_vertex(uint id [[vertex_id]]) { return float4(id == 1 ? 3.0 : -1.0, id == 2 ? 3.0 : -1.0, 0, 1); }

    // Weighs bright pixels less, so that a lamp or a glint keeps a clean edge.
    inline float3 squeeze(float3 c) { c = max(c, 0.0); return c / (1.0 + max(c.r, max(c.g, c.b))); }
    inline float3 release(float3 c) { return c / max(1.0 - max(c.r, max(c.g, c.b)), 1e-4); }
    inline float light(float3 c) { return dot(c, float3(0.3, 0.6, 0.1)); }
    // A smooth bump with a slight dip around it, by squared distance. Reaches two pixels.
    inline float bump(float d) {
        d = min(d, 4.0);
        float a = 0.4 * d - 1.0, b = 0.25 * d - 1.0;
        return (1.5625 * a * a - 0.5625) * b * b;
    }

    struct Enlarged { float4 color [[color(0)]]; float depth [[depth(any)]]; };

    fragment Enlarged enlarge_fragment(float4 at [[position]], constant float2& size [[buffer(0)]],
                                       texture2d<float> picture [[texture(0)]], depth2d<float> depths [[texture(1)]]) {
        int2 last = int2(picture.get_width(), picture.get_height()) - 1;
        float2 place = at.xy / size * float2(last + 1) - 0.5;
        int2 base = int2(floor(place));
        float2 part = place - float2(base);
        float3 c[4][4];
        float l[4][4];
        for (int y = 0; y < 4; ++y) for (int x = 0; x < 4; ++x) {
            c[y][x] = squeeze(picture.read(uint2(clamp(base + int2(x, y) - 1, int2(0), last))).rgb);
            l[y][x] = light(c[y][x]);
        }
        // Which way brightness changes around the four nearest pixels, and how clearly.
        float2 slope = 0.0;
        float change = 1e-4;
        for (int y = 1; y < 3; ++y) for (int x = 1; x < 3; ++x) {
            float near = (x == 1 ? 1.0 - part.x : part.x) * (y == 1 ? 1.0 - part.y : part.y);
            float2 g = float2(l[y][x + 1] - l[y][x - 1], l[y + 1][x] - l[y - 1][x]);
            slope += g * near;
            change += (abs(l[y][x + 1] - l[y][x]) + abs(l[y][x] - l[y][x - 1]) + abs(l[y + 1][x] - l[y][x]) + abs(l[y][x] - l[y - 1][x])) * near;
        }
        float size2 = dot(slope, slope);
        float2 across = size2 > 1e-8 ? slope / sqrt(size2) : float2(1.0, 0.0);
        // A clean edge changes in one direction only. Fine texture goes back and forth and is left alone.
        float edge = saturate(sqrt(size2) / change * 1.4) * smoothstep(0.02, 0.08, change);
        float2 stretch = float2(1.0 + 0.3 * edge, 1.0 - 0.5 * edge);
        float3 sum = 0.0, low = INFINITY, high = 0.0;
        float total = 0.0;
        for (int y = 0; y < 4; ++y) for (int x = 0; x < 4; ++x) {
            float2 away = float2(x - 1, y - 1) - part;
            float2 turned = float2(dot(away, across), away.y * across.x - away.x * across.y) * stretch;
            float w = bump(dot(turned, turned));
            sum += c[y][x] * w;
            total += w;
            // The result may not reach past the four pixels around this one, or edges get halos.
            if ((x == 1 || x == 2) && (y == 1 || y == 2)) { low = min(low, c[y][x]); high = max(high, c[y][x]); }
        }
        sum /= total;
        float alpha = picture.read(uint2(clamp(base, int2(0), last))).a;
        Enlarged out;
        out.color = float4(release(clamp(sum, low, high)), alpha);
        // The farthest of the four, so that lines lying on a surface never sink into it.
        float d = 0.0;
        for (int y = 0; y < 2; ++y) for (int x = 0; x < 2; ++x)
            d = max(d, depths.read(uint2(clamp(base + int2(x, y), int2(0), last))));
        out.depth = d;
        return out;
    }
    """
}
