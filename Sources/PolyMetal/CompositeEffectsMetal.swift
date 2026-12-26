import Foundation
import Metal
import os
import PolyCore
import simd

/// Follows the same passes as `CompositeEffectsCPU` on the graphics processor. Compiled on first use.
final class CompositeEffectsMetal: @unchecked Sendable {
    private let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let pipeline: any MTLComputePipelineState
    private let broker: ResourceBroker

    init(device: any MTLDevice, queue: any MTLCommandQueue, broker: ResourceBroker) throws {
        let options = MTLCompileOptions()
        options.languageVersion = .version2_4
        options.mathMode = .safe
        let library = try device.makeLibrary(source: Self.source, options: options)
        guard let function = library.makeFunction(name: "composite_effect") else { throw CompositeError("Missing Metal compositor effects.") }
        self.device = device
        self.queue = queue
        self.pipeline = try device.makeComputePipelineState(function: function)
        self.broker = broker
    }

    private struct Parameters {
        var area = SIMD4<Int32>.zero
        var canvas = SIMD4<Int32>.zero
        /// Code, two modes, number of sources.
        var pass = SIMD4<Int32>.zero
        /// First and number of table entries, reach.
        var table = SIMD4<Int32>.zero
        var windows = (SIMD4<Int32>.zero, SIMD4<Int32>.zero, SIMD4<Int32>.zero, SIMD4<Int32>.zero)
        var p = (SIMD4<Float>.zero, SIMD4<Float>.zero, SIMD4<Float>.zero, SIMD4<Float>.zero)
    }

    struct Result {
        var pixels: [SIMD4<Float>]
        var dispatches: Int
        var bytes: Int
    }

    func render(_ effect: CompositeEffect, inputs: [CompositeTile], region: FilmRegion, canvas: CompositeCanvas, frame: Int) throws -> Result {
        let program = CompositeEffectProgram(effect, canvas: canvas, frame: frame)
        try program.check(inputs, region: region)
        let areas = program.regions(for: region).passes
        let last = program.passes.count - 1
        // How long each intermediate result is needed, so that buffers can be used again.
        var lastUse = [Int](repeating: 0, count: program.passes.count)
        for (i, pass) in program.passes.enumerated() { for s in pass.sources where s >= inputs.count { lastUse[s - inputs.count] = i } }
        func length(_ area: FilmRegion) -> Int { area.width * area.height * stride }
        var live = 0, most = 0
        for i in 0...last {
            if let area = areas[i] { live += length(area) }
            most = max(most, live)
            for j in 0..<i where lastUse[j] == i { live -= areas[j].map(length) ?? 0 }
        }
        let bytes = inputs.reduce(0) { $0 + $1.pixels.count * stride } + most + program.table.count * stride
        guard areas.allSatisfy({ $0.map { length($0) <= device.maxBufferLength } ?? true }) else {
            throw CompositeError("The picture is too large for the graphics processor. Render it smaller.")
        }
        let lease = try broker.acquire(.init(cpuScratchBytes: region.width * region.height * stride, gpuResidencyBytes: bytes))
        defer { lease.release() }

        var dispatches = 0
        let size = region.width * region.height
        return Result(pixels: try [SIMD4<Float>](unsafeUninitializedCapacity: size) { target, made in
            try withShared(inputs) { sources in
                if let shared = share(UnsafeRawBufferPointer(target)) {
                    dispatches = try follow(program, areas: areas, inputs: inputs, sources: sources, table: filled(program.table), output: shared, canvas: canvas, lastUse: lastUse)
                } else {
                    let own = try buffer(size * stride)
                    dispatches = try follow(program, areas: areas, inputs: inputs, sources: sources, table: filled(program.table), output: (own, 0), canvas: canvas, lastUse: lastUse)
                    UnsafeMutableRawPointer(target.baseAddress!).copyMemory(from: own.contents(), byteCount: size * stride)
                }
            }
            made = size
        }, dispatches: dispatches, bytes: bytes)
    }

    private typealias Bound = (buffer: any MTLBuffer, offset: Int)
    private let stride = MemoryLayout<SIMD4<Float>>.stride

    /// Lets the graphics processor work on the memory of a large array in place. Metal wants whole memory pages, so the buffer begins at
    /// the page that holds the first pixel. Only valid while the array is pinned.
    private func share(_ memory: UnsafeRawBufferPointer) -> Bound? {
        guard let base = memory.baseAddress, memory.count >= 1 << 20 else { return nil }
        let page = UInt(getpagesize()), start = UInt(bitPattern: base) / page * page, end = (UInt(bitPattern: base) + UInt(memory.count) + page - 1) / page * page
        guard let made = device.makeBuffer(bytesNoCopy: UnsafeMutableRawPointer(bitPattern: start)!, length: Int(end - start), options: .storageModeShared, deallocator: nil) else { return nil }
        return (made, Int(UInt(bitPattern: base) - start))
    }

    private func buffer(_ length: Int) throws -> any MTLBuffer {
        guard let buffer = device.makeBuffer(length: max(stride, length), options: .storageModeShared) else { throw CompositeError("Unable to allocate compositor memory.") }
        return buffer
    }

    private func filled(_ pixels: [SIMD4<Float>]) throws -> any MTLBuffer {
        let made = try buffer(pixels.count * stride)
        pixels.withUnsafeBytes { if let base = $0.baseAddress { made.contents().copyMemory(from: base, byteCount: $0.count) } }
        return made
    }

    private func withShared(_ tiles: [CompositeTile], _ made: [Bound] = [], _ body: ([Bound]) throws -> Void) throws {
        guard made.count < tiles.count else { return try body(made) }
        let pixels = tiles[made.count].pixels
        try pixels.withUnsafeBytes { memory in try withShared(tiles, made + [try share(memory) ?? (filled(pixels), 0)], body) }
    }

    private func follow(_ program: CompositeEffectProgram, areas: [FilmRegion?], inputs: [CompositeTile], sources: [Bound], table: any MTLBuffer, output final: Bound,
                        canvas: CompositeCanvas, lastUse: [Int]) throws -> Int {
        let last = program.passes.count - 1
        var results = [Bound?](repeating: nil, count: last + 1), dispatches = 0
        // Passes run in order, so a later one can write where an earlier result is no longer needed.
        var free = [Bound]()
        func window(_ r: FilmRegion) -> SIMD4<Int32> { [Int32(r.x), Int32(r.y), Int32(r.width), Int32(r.height)] }

        // Work goes out in portions, so that a large picture never holds the graphics processor for long.
        let portion = 200_000_000
        var command: (any MTLCommandBuffer)?, queued = 0
        func finish() throws {
            guard let now = command else { return }
            command = nil
            queued = 0
            now.commit()
            now.waitUntilCompleted()
            guard now.status == .completed else { throw CompositeError(now.error?.localizedDescription ?? "Metal compositor command failed.") }
            guard !Task.isCancelled else { throw CancellationError() }
        }
        for (i, pass) in program.passes.enumerated() {
            guard let area = areas[i] else { continue }
            let output: Bound
            if i == last { output = final } else if let k = free.firstIndex(where: { $0.buffer.length >= area.width * area.height * stride }) { output = free.remove(at: k) } else {
                output = (try buffer(area.width * area.height * stride), 0)
            }
            results[i] = output
            var params = Parameters()
            params.canvas = [Int32(canvas.width), Int32(canvas.height), 0, 0]
            params.pass = [pass.code.rawValue, pass.mode.x, pass.mode.y, Int32(pass.sources.count)]
            params.table = [Int32(pass.table.lowerBound), Int32(pass.table.count), 0, 0]
            params.p = (pass.p[0], pass.p[1], pass.p[2], pass.p[3])
            let read = pass.sources.map { s in s < inputs.count ? (sources[s], inputs[s].region) : (results[s - inputs.count]!, areas[s - inputs.count]!) }
            withUnsafeMutableBytes(of: &params.windows) { raw in
                let windows = raw.bindMemory(to: SIMD4<Int32>.self)
                for (k, item) in read.enumerated() { windows[k] = window(item.1) }
            }
            let rows = max(8, min(area.height, portion / max(1, area.width * pass.work)))
            var y = 0
            while y < area.height {
                let count = min(rows, area.height - y)
                if queued > 0, queued + area.width * count * pass.work > portion { try finish() }
                params.area = [Int32(area.x), Int32(area.y + y), Int32(area.width), Int32(count)]
                if command == nil {
                    command = queue.makeCommandBuffer()
                    command?.label = "MacPoly.CompositeEffect"
                }
                guard let encoder = command?.makeComputeCommandEncoder() else { throw CompositeError("Cannot encode compositor effect.") }
                encoder.setComputePipelineState(pipeline)
                encoder.setBytes(&params, length: MemoryLayout<Parameters>.stride, index: 0)
                encoder.setBuffer(output.buffer, offset: output.offset + y * area.width * stride, index: 1)
                encoder.setBuffer(table, offset: 0, index: 2)
                for k in 0..<4 { encoder.setBuffer(k < read.count ? read[k].0.buffer : table, offset: k < read.count ? read[k].0.offset : 0, index: 3 + k) }
                let width = pipeline.threadExecutionWidth, height = max(1, min(8, pipeline.maxTotalThreadsPerThreadgroup / width))
                encoder.dispatchThreads(MTLSize(width: area.width, height: count, depth: 1), threadsPerThreadgroup: MTLSize(width: width, height: height, depth: 1))
                encoder.endEncoding()
                dispatches += 1
                queued += area.width * count * pass.work
                y += count
                if queued >= portion { try finish() }
            }
            for j in 0..<i where lastUse[j] == i {
                if let done = results[j] { free.append(done) }
                results[j] = nil
            }
        }
        try finish()
        return dispatches
    }

    /// Functions have the names of their twins in `CompositeEffectsCPU.swift`. Multiplications and additions stay separate, as they are there.
    static let source = """
    #include <metal_stdlib>
    #pragma METAL fp contract(off)
    using namespace metal;

    struct Parameters { int4 area, canvas, pass, table; int4 windows[4]; float4 p[4]; };
    typedef device const float4 *Pixels;

    static float unit(float x) { return x > 0 ? (x < 1 ? x : 1) : 0; }
    static float smooth(float x) { float t = unit(x); return t * t * (3 - 2 * t); }
    static float positive(float x) { return x > 0 ? x : 0; }
    static float3 positive(float3 c) { return float3(positive(c.x), positive(c.y), positive(c.z)); }
    static float highest(float3 c) { return max(max(c.x, c.y), c.z); }
    static float lowest(float3 c) { return min(min(c.x, c.y), c.z); }
    static float luma(float3 c) { return c.x * 0.2126f + c.y * 0.7152f + c.z * 0.0722f; }
    static float power(float x, float e) { return x > 0 ? pow(x, e) : 0; }
    static float3 power(float3 c, float3 e) { return float3(power(c.x, e.x), power(c.y, e.y), power(c.z, e.z)); }
    static float3 straight(float4 p) { return p.w > 1e-6f ? p.xyz / p.w : p.xyz; }
    static float4 covered(float3 c, float w) { return float4(w > 1e-6f ? c * w : c, w); }

    static float3 hsv(float3 c) {
        float v = highest(c), range = v - lowest(c), h;
        if (!(range > 0 && v > 0)) return float3(0, 0, v);
        if (v == c.x) h = (c.y - c.z) / range; else if (v == c.y) h = (c.z - c.x) / range + 2; else h = (c.x - c.y) / range + 4;
        if (h < 0) h += 6;
        return float3(h, range / v, v);
    }
    static float part(float3 c, float n) {
        float k = n + c.x;
        k -= 6 * floor(k / 6);
        return c.z - c.z * c.y * unit(min(k, 4 - k));
    }
    static float3 colors(float3 c) { return float3(part(c, 5), part(c, 3), part(c, 1)); }

    static float hash(int x, int y, uint seed) {
        uint h = (as_type<uint>(x) * 0x9E3779B1u) ^ (as_type<uint>(y) * 0x85EBCA77u) ^ seed;
        h = (h ^ (h >> 15)) * 0x2C1B3C6Du;
        h = (h ^ (h >> 12)) * 0x297A2D39u;
        h ^= h >> 15;
        return float(h >> 8) / 8388608.0f - 1;
    }

    struct Offset { int x, y; float distance; };

    struct Shader {
        constant Parameters &q;
        device const float4 *table;
        Pixels s0, s1, s2, s3;

        float4 at(int i, int x, int y) const {
            int4 r = q.windows[i];
            int n = clamp(y - r.y, 0, r.w - 1) * r.z + clamp(x - r.x, 0, r.z - 1);
            return i == 0 ? s0[n] : i == 1 ? s1[n] : i == 2 ? s2[n] : s3[n];
        }
        bool inside(int x, int y) const { return x >= 0 && y >= 0 && x < q.canvas.x && y < q.canvas.y; }
        float4 entry(int i) const { return table[q.table.x + i]; }

        float4 read(int i, int x, int y, bool isEmptyOutside) const { return isEmptyOutside && !inside(x, y) ? float4(0) : at(i, x, y); }
        float4 sample(int i, float x, float y, bool isEmptyOutside) const {
            x = max(-2.0f, min(16386.0f, x)); y = max(-2.0f, min(16386.0f, y));
            float l = floor(x), t = floor(y), fx = x - l, fy = y - t;
            int ix = int(l), iy = int(t);
            float4 a = read(i, ix, iy, isEmptyOutside) * (1 - fx) + read(i, ix + 1, iy, isEmptyOutside) * fx;
            float4 b = read(i, ix, iy + 1, isEmptyOutside) * (1 - fx) + read(i, ix + 1, iy + 1, isEmptyOutside) * fx;
            return a * (1 - fy) + b * fy;
        }
        Offset offset(int i, float scale) const {
            float4 e = entry(i);
            float dx = floor(e.x * scale + 0.5f), dy = floor(e.y * scale + 0.5f);
            return { int(dx), int(dy), sqrt(dx * dx + dy * dy) };
        }

        float curve(float value, int channel) const {
            float x = power(value, 1 / 2.2f), y;
            int last = q.table.y - 1;
            if (x < 1) {
                float at = x * float(last);
                int i = min(last - 1, int(at));
                float t = at - float(i);
                y = entry(i)[channel] * (1 - t) + entry(i + 1)[channel] * t;
            } else { y = entry(last)[channel] * x; }
            return power(y, 2.2f);
        }
        float4 ramp(float x) const {
            int count = q.table.y / 2;
            if (!(x > entry(0).x)) return entry(1);
            for (int i = 1; i < count; i++) {
                if (x < entry(2 * i).x) {
                    float start = entry(2 * i - 2).x, t = (x - start) / (entry(2 * i).x - start);
                    float k = q.pass.y == 2 ? 0 : q.pass.y == 1 ? smooth(t) : t;
                    return entry(2 * i - 1) * (1 - k) + entry(2 * i + 1) * k;
                }
            }
            return entry(2 * count - 1);
        }
        static float overlay(float b, float s) { return b >= 1 ? b : b <= 0.5f ? 2 * b * s : 1 - 2 * (1 - b) * (1 - s); }
        float3 mixed(float3 b, float3 s) const {
            switch (q.pass.y) {
            case 1: return b * s;
            case 2: return b + s * float3(1 - unit(b.x), 1 - unit(b.y), 1 - unit(b.z));
            case 3: return positive(float3(overlay(b.x, s.x), overlay(b.y, s.y), overlay(b.z, s.z)));
            case 4: return b + s;
            case 5: return positive(b - s);
            case 6: {
                float l = luma(b);
                float3 c = s + (l - luma(s));
                float low = lowest(c);
                return low < 0 && l > low ? l + (c - l) * (positive(l) / (l - low)) : c;
            }
            default: return s;
            }
        }

        // Distance and coverage.
        float2 surface(int x, int y) const {
            float d = at(0, x, y).x, most = d;
            if (!(d > 0) || !isfinite(d)) return float2(0);
            bool isEdge = false;
            for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
                float n = at(0, x + i, y + j).x;
                if (n > 0 && isfinite(n)) most = max(most, n); else isEdge = true;
            }
            return isEdge ? float2(most, d / most) : float2(d, 1);
        }
        float4 gather(int x, int y) const {
            float4 own = at(0, x, y);
            float size = at(1, x, y).x * q.p[0].x;
            if (!(size > 0)) return own;
            float4 sum = own;
            float total = 1;
            for (int i = 0; i < q.table.y; i++) {
                Offset o = offset(i, size);
                if (!inside(x + o.x, y + o.y)) continue;
                float w = unit(at(1, x + o.x, y + o.y).x - o.distance + 1);
                sum += at(0, x + o.x, y + o.y) * w;
                total += w;
            }
            return sum / total;
        }
        float4 near(int x, int y, int color, int sizes, int widest) const {
            float reach = at(widest, x, y).x;
            if (!(reach > 0)) return float4(0);
            float radius = reach + 1, area = 3.1415927f * radius * radius / float(q.table.y);
            float4 sum = float4(0);
            for (int i = 0; i < q.table.y; i++) {
                Offset o = offset(i, radius);
                float s = at(sizes, x + o.x, y + o.y).y;
                if (!(s > 0)) continue;
                float w = unit(s - o.distance + 1) * area / (3.1415927f * (s * s + s + 0.33333334f));
                sum += (color >= 0 ? at(color, x + o.x, y + o.y) : float4(1)) * w;
            }
            return sum;
        }
        float grain(int x, int y, uint seed) const {
            float u = (float(x) + 0.5f) / q.p[0].y, v = (float(y) + 0.5f) / q.p[0].y, l = floor(u), t = floor(v);
            float fx = smooth(u - l), fy = smooth(v - t);
            int i = int(l), j = int(t);
            float a = hash(i, j, seed) * (1 - fx) + hash(i + 1, j, seed) * fx, b = hash(i, j + 1, seed) * (1 - fx) + hash(i + 1, j + 1, seed) * fx;
            return a * (1 - fy) + b * fy;
        }
        // Color and how much of it lies inside the picture.
        float4 lens(float qx, float qy, float r2, float fringe, thread float &cover) const {
            float w = float(q.canvas.x), h = float(q.canvas.y);
            float k = (1 + q.p[0].x * r2) * (1 + fringe * r2), sx = qx * k / q.p[0].w + w / 2, sy = qy * k + h / 2;
            float edge = min(min(sx, w - sx), min(sy, h - sy));
            cover = unit(edge + 1);
            return sample(0, max(0.0f, min(w - 1, sx - 0.5f)), max(0.0f, min(h - 1, sy - 0.5f)), false);
        }

        float4 pixel(int x, int y) const {
            float4 p0 = q.p[0], p1 = q.p[1], p2 = q.p[2];
            int mode = q.pass.y, more = q.pass.z;
            switch (q.pass.x) {
            CASES
            }
            return float4(0);
        }
    };

    kernel void composite_effect(constant Parameters &q [[buffer(0)]], device float4 *out [[buffer(1)]], device const float4 *table [[buffer(2)]],
                                 Pixels s0 [[buffer(3)]], Pixels s1 [[buffer(4)]], Pixels s2 [[buffer(5)]], Pixels s3 [[buffer(6)]],
                                 uint2 at [[thread_position_in_grid]]) {
        Shader shader = { q, table, s0, s1, s2, s3 };
        out[at.y * uint(q.area.z) + at.x] = shader.pixel(q.area.x + int(at.x), q.area.y + int(at.y));
    }
    """.replacingOccurrences(of: "CASES", with: cases.map { "case \($0.rawValue): { \($1) }" }.joined(separator: "\n"))

    private static let cases: [(CompositePassCode, String)] = [
        (.copy, "return at(0, x, y);"),
        (.liftGammaGain, """
            float4 a = at(0, x, y);
            return float4(power(((a.rgb - 1) * p0.xyz + 1) * p2.xyz, p1.xyz), a.w);
            """),
        (.offsetPowerSlope, """
            float4 a = at(0, x, y);
            return float4(power(a.rgb * p2.xyz + p0.xyz, p1.xyz), a.w);
            """),
        (.colorBalance, """
            float4 a = at(0, x, y);
            float3 c = power(straight(a), float3(1 / 2.2f));
            return covered(power(((c - 1) * p0.xyz + 1) * p1.xyz, p2.xyz), a.w);
            """),
        (.hueSaturation, """
            float4 a = at(0, x, y);
            float3 c = positive(straight(a));
            if (p0.x != 0) {
                float3 h = hsv(c);
                h.x += p0.x;
                h.x -= 6 * floor(h.x / 6);
                c = colors(h);
            }
            float l = luma(c);
            return covered(positive(l + (c - l) * p0.y) * p0.z, a.w);
            """),
        (.contrast, "float4 a = at(0, x, y); return covered(power(positive(straight(a)) * p0.x / 0.18f, float3(p0.y)) * 0.18f, a.w);"),
        (.curves, "float4 a = at(0, x, y); float3 c = straight(a); return covered(float3(curve(c.x, 0), curve(c.y, 1), curve(c.z, 2)), a.w);"),
        (.ramp, "float4 c = ramp(more == 1 ? (float(x) + 0.5f) / float(q.canvas.x) : at(0, x, y).x); return float4(c.xyz * c.w, c.w);"),
        (.blend, """
            float amount = unit(p0.x * (more == 1 ? unit(at(2, x, y).x) : 1));
            float4 b = at(0, x, y), s = at(1, x, y) * amount;
            float3 sharp = mixed(straight(b), straight(s));
            return float4(b.xyz * (1 - s.w) + s.xyz * (1 - b.w) + sharp * (s.w * b.w), s.w + b.w - s.w * b.w);
            """),
        (.blurLine, """
            float4 sum = at(0, x, y) * entry(0).x;
            for (int i = 1; i < q.table.y; i++) sum += (at(0, x + i * mode, y + i * more) + at(0, x - i * mode, y - i * more)) * entry(i).x;
            return sum;
            """),
        (.filter, """
            float4 original = at(0, x, y), a = 0, b = 0;
            float amount = q.p[3].x * (more == 1 ? unit(at(1, x, y).x) : 1);
            for (int row = 0; row < 3; row++) {
                for (int col = 0; col < 3; col++) {
                    float4 value = at(0, x + col - 1, y + 1 - row);
                    a += value * q.p[row][col];
                    if (mode == 1) b += value * q.p[col][row];
                }
            }
            if (mode == 1) return float4(mix(original.xyz, sqrt(a.xyz * a.xyz + b.xyz * b.xyz), amount), original.w);
            return max(float4(0), mix(original, a, amount));
            """),
        (.sharpen, "float4 a = at(0, x, y), soft = at(1, x, y); return float4(positive(a.xyz + (a.xyz - soft.xyz) * p0.x), a.w);"),
        (.vignette, """
            float4 a = at(0, x, y);
            float dx = (float(x) + 0.5f - p0.x) * p0.z, dy = float(y) + 0.5f - p0.y, ex = dx * p1.x, ey = dy * p1.y;
            float oval = sqrt(ex * ex + ey * ey), circle = sqrt(dx * dx + dy * dy) * p1.z;
            float d = oval * (1 - p0.w) + circle * p0.w, dark = 1 - p1.w * smooth((d - p2.x) / max(1e-4f, p2.y - p2.x));
            return float4(a.xyz * dark, a.w);
            """),
        (.lens, """
            float w = float(q.canvas.x), h = float(q.canvas.y);
            float qx = (float(x) + 0.5f - w / 2) * p0.w * p0.z, qy = (float(y) + 0.5f - h / 2) * p0.z, r2 = (qx * qx + qy * qy) * p1.x, cover, other;
            float4 g = lens(qx, qy, r2, 0, cover), r = lens(qx, qy, r2, p0.y, other), b = lens(qx, qy, r2, -p0.y, other);
            return float4(r.x, g.y, b.z, g.w) * cover;
            """),
        (.brightPart, "float3 a = positive(at(0, x, y).xyz); float m = highest(a); return m > p0.x ? float4(a * ((m - p0.x) / m) * p1.xyz, 0) : float4(0);"),
        (.sum, "float4 sum = float4(0); for (int i = 0; i < q.pass.w; i++) sum += at(i, x, y) * p0[i]; return sum;"),
        (.addLight, "float4 a = at(0, x, y); return float4(a.xyz + at(1, x, y).xyz * p0.x, a.w);"),
        (.streak, """
            float4 sum = at(0, x, y) * p1.x;
            for (int i = 1; i < 4; i++) sum += sample(0, float(x) - p0.x * float(i), float(y) - p0.y * float(i), true) * p1[i];
            return sum;
            """),
        (.blurSize, """
            float d = surface(x, y).x;
            if (!(d > 0)) return float4(min(p0.z, p0.w), 0, 0, 0);
            float away = d - p0.x, size = min(p0.w, p0.z * positive(abs(away) - p0.y) / d);
            return away > 0 ? float4(size, 0, 0, 0) : float4(0, size, 0, 0);
            """),
        (.widest, """
            float most = 0;
            int reach = int(p0.x);
            for (int i = -reach; i <= reach; i++) {
                int nx = x + i * mode, ny = y + i * more;
                if (!inside(nx, ny)) continue;
                float s = more == 0 ? at(0, nx, ny).y : at(0, nx, ny).x;
                most = max(most, s * unit(s - float(abs(i)) + 1));
            }
            return float4(most, 0, 0, 0);
            """),
        (.gather, "return gather(x, y);"),
        (.gatherNear, "return near(x, y, 0, 1, 2);"),
        (.coverNear, "return float4(near(x, y, -1, 0, 1).x, 0, 0, 0);"),
        (.fillNear, """
            float size = at(2, x, y).x * p0.x;
            float4 sum = float4(0);
            for (int i = 0; i < q.table.y; i++) { Offset o = offset(i, size); sum += at(0, x + o.x, y + o.y); }
            return sum / float(q.table.y);
            """),
        (.layNear, "float4 far = at(0, x, y), front = at(1, x, y); float cover = at(2, x, y).x; return cover < 1 ? far * (1 - cover) + front : front / cover;"),
        (.greenScreen, """
            float4 a = at(0, x, y);
            float3 c = positive(straight(a)), root = float3(sqrt(c.x), sqrt(c.y), sqrt(c.z));
            float l = root.x * 0.25f + root.y * 0.5f + root.z * 0.25f, bright = l + 0.1f;
            float u = (root.z - l) / bright - p0.x, v = (root.x - l) / bright - p0.y;
            float keep = smooth((sqrt(u * u + v * v) - p0.z) / p0.w);
            float others = max(c[(mode + 1) % 3], c[(mode + 2) % 3]);
            c[mode] -= p1.x * positive(c[mode] - others);
            return covered(c, a.w) * keep;
            """),
        (.brightnessKey, "float4 a = at(0, x, y); float t = smooth((luma(straight(a)) - p0.x) / p0.y); return a * (mode == 1 ? 1 - t : t);"),
        (.combineMasks, "float a = unit(at(0, x, y).x), b = unit(at(1, x, y).x); return float4(mode == 0 ? max(a, b) : mode == 1 ? a * (1 - b) : mode == 2 ? min(a, b) : abs(a - b));"),
        (.extreme, """
            float now = at(0, x, y).x;
            for (int i = 0; i < q.table.y; i++) {
                float4 e = entry(i);
                float v = at(0, x + int(e.x), y + int(e.y)).x;
                now = mode == 1 ? max(now, v) : min(now, v);
            }
            return float4(now);
            """),
        (.separate, """
            float4 a = at(0, x, y);
            float3 c = straight(a);
            switch (mode) {
            case 0: case 1: case 2: return float4(c[mode]);
            case 3: return float4(a.w);
            case 5: return float4(hsv(positive(c)).x / 6);
            case 6: return float4(hsv(positive(c)).y);
            default: return float4(luma(c));
            }
            """),
        (.combineChannels, """
            float4 c = p0;
            int next = 0;
            for (int i = 0; i < 4; i++) { if (mode & (1 << i)) { c[i] = at(next, x, y).x; next++; } }
            float w = unit(c.w);
            return float4(c.xyz * w, w);
            """),
        (.grain, """
            float4 a = at(0, x, y);
            uint seed = as_type<uint>(mode);
            float n = grain(x, y, seed);
            float3 noise = more == 1 ? float3(n, grain(x, y, seed ^ 0x51F15E31u), grain(x, y, seed ^ 0xA3C59AC3u)) : float3(n);
            return float4(a.xyz * positive(1 + noise * p0.x), a.w);
            """),
        (.depthMask, "float2 s = surface(x, y); float t = unit((s.x - p0.x) / p0.y) * s.y + (1 - s.y); return float4(mode == 1 ? 1 - t : t);"),
        (.even, "return float4(p0.x);"),
        (.invert, "return float4(1 - unit(at(0, x, y).x));"),
        (.limit, "float t = unit(p0.x) * (mode == 1 ? unit(at(2, x, y).x) : 1); float4 a = at(0, x, y), b = at(1, x, y); return all(a == b) ? a : a * (1 - t) + b * t;"),
        (.show, """
            float4 a = at(0, x, y);
            switch (mode) {
            case 1: return float4(float3(a.x > 0 && isfinite(a.x) ? 5 / (a.x + 5) : 0), 1);
            case 2: return a.x == 0 && a.y == 0 && a.z == 0 ? float4(0, 0, 0, 1) : float4(a.xyz * 0.5f + 0.5f, 1);
            case 3: return float4(a.xyz, 1);
            case 4: return float4(0.5f + a.x / (abs(a.x) + 8) * 0.5f, 0.5f + a.y / (abs(a.y) + 8) * 0.5f, 0.5f, 1);
            case 5: {
                if (!(a.x > 0)) return float4(0, 0, 0, 1);
                int id = as_type<int>(uint(min(a.x, 4294967040.0f)));
                return float4(hash(id, 0, 1) * 0.4f + 0.5f, hash(id, 0, 2) * 0.4f + 0.5f, hash(id, 0, 3) * 0.4f + 0.5f, 1);
            }
            default: return float4(float3(unit(a.x)), 1);
            }
            """),
    ]
}
