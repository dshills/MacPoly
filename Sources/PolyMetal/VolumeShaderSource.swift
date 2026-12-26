import Foundation

/// Shader code for smoke, fire and fog. It is compiled only when a scene has a volume, in front of the bundled shaders with
/// `MACPOLY_VOLUMES` defined. `CPUVolumeTracer` holds the same mathematics in Swift, so change both together.
enum VolumeShaderSource {
    static func tracer() -> String { "#define MACPOLY_VOLUMES 1\n" + common + PathTracerShaderSources.pathTracerMSL }
    static func raster() -> String { "#define MACPOLY_VOLUMES 1\n" + common + ShaderSources.macPolyShadersMSL + pass }

    static let common = #"""
    #include <metal_stdlib>
    using namespace metal;

    struct SmokeVolume {
        float4x4 toBox;
        float4 color, hot, cool, cells, fog, noiseScale, noiseShift;
        uint4 mask;
        float4 around;
        float4 foot;
    };
    struct SmokeSet { uint4 info; SmokeVolume volumes[8]; };
    typedef array<texture3d<float>, 16> SmokeMaps;

    constexpr sampler smokeSampler(coord::normalized, address::clamp_to_edge, filter::linear);

    inline float smokeRandom(thread uint& state) {
        state = state * 747796405u + 2891336453u;
        uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
        return float(((word >> 22u) ^ word) >> 8u) * (1.0f / 16777216.0f);
    }

    inline float smokeLattice(int3 p, uint seed) {
        uint3 u = uint3(p) & 1023u;
        uint h = (u.x * 0x8da6b343u) ^ (u.y * 0xd8163841u) ^ (u.z * 0xcb1ab31fu) ^ (seed * 0x9e3779b9u);
        h = (h ^ (h >> 15u)) * 0x2c1b3c6du;
        h = (h ^ (h >> 12u)) * 0x297a2d39u;
        return float((h ^ (h >> 15u)) >> 8u) * (1.0f / 16777216.0f);
    }

    inline float smokeNoise(float3 p, uint seed) {
        float3 base = floor(p), f = p - base;
        f = f * f * (3.0f - 2.0f * f);
        int3 i = int3(base);
        float4 near = float4(smokeLattice(i, seed), smokeLattice(i + int3(1, 0, 0), seed),
                             smokeLattice(i + int3(0, 1, 0), seed), smokeLattice(i + int3(1, 1, 0), seed));
        float4 far = float4(smokeLattice(i + int3(0, 0, 1), seed), smokeLattice(i + int3(1, 0, 1), seed),
                            smokeLattice(i + int3(0, 1, 1), seed), smokeLattice(i + int3(1, 1, 1), seed));
        float4 plane = mix(near, far, f.z);
        float2 line = mix(plane.xy, plane.zw, f.y);
        return mix(line.x, line.y, f.x);
    }

    // A loop count from any number. Zero, negative and NaN give one step, and infinity gives `cap`, itself at most 256.
    // Converting such a number to an integer is undefined, so the comparisons come first.
    inline uint smokeCount(float wanted, uint cap) {
        cap = clamp(cap, 1u, 256u);
        if (!(wanted > 1.0f)) return 1u;
        if (!(wanted < float(cap))) return cap;
        return min(uint(ceil(wanted)), cap);
    }

    inline float smokeFog(constant SmokeVolume& v, float3 q) {
        q = saturate(q);
        float amount = 1.0f;
        if (v.fog.y > 0.0f) {
            float3 e = smoothstep(0.0f, v.fog.y, 1.0f - abs(2.0f * q - 1.0f));
            amount = e.x * e.y * e.z;
        }
        if (v.fog.x > 0.0f) amount *= exp(-q.y * v.fog.x);
        if (v.fog.z > 0.0f) {
            float3 p = q * v.noiseScale.xyz + v.noiseShift.xyz;
            float n = (smokeNoise(p, v.mask.y) * 2.0f + smokeNoise(p * 2.0f + 17.0f, v.mask.y)) / 3.0f;
            amount *= 1.0f - v.fog.z * smoothstep(0.25f, 0.75f, n);
        }
        return amount;
    }

    // One place in the cells of a bake. Straight lines between cells show their steps, so pictures with time for it follow a smooth
    // curve through the nearest four cells along each side, a cubic B-spline. Eight samples between cells are enough for that.
    // It wants the sharpened cells of `VolumeTextures.sharp`.
    inline float2 smokeCells(texture3d<float> cells, float3 q, bool smooth_) {
        if (!smooth_) return cells.sample(smokeSampler, q, level(0)).rg;
        float3 size = float3(cells.get_width(), cells.get_height(), cells.get_depth());
        float3 p = saturate(q) * size - 0.5f, base = floor(p), f = p - base, n = 1.0f - f;
        float3 w0 = n * n * n / 6.0f, w1 = 2.0f / 3.0f - f * f * (1.0f - 0.5f * f), w3 = f * f * f / 6.0f;
        float3 near = w0 + w1, far = 1.0f - near;
        float3 a = (base - 0.5f + w1 / near) / size, b = (base + 1.5f + w3 / far) / size;
        float2 sum = 0.0f;
        for (uint c = 0u; c < 8u; ++c) {
            bool3 up = bool3((c & 1u) != 0u, (c & 2u) != 0u, (c & 4u) != 0u);
            float3 w = select(near, far, up);
            sum += cells.sample(smokeSampler, select(a, b, up), level(0)).rg * (w.x * w.y * w.z);
        }
        return sum;
    }

    // How high above the foot of a small flame, where 1 is its widest place.
    inline float smokeFootHeight(constant SmokeVolume& v, float3 q) {
        return (q.y - v.foot.y) * v.noiseScale.y * 6.6f / (v.foot.w * 1.3f);
    }

    // A small flame is narrow at the bottom, widest a little above, and free further up. See `VolumeFoot`.
    inline float smokeFoot(constant SmokeVolume& v, float3 q) {
        float t = max(0.0f, smokeFootHeight(v, q) + 0.05f), away = length((q.xz - v.foot.xz) * v.noiseScale.xz);
        float wide = 1.25f * v.foot.w * (t < 1.0f ? sqrt(t * (2.0f - t)) : 1.0f + 3.0f * (t - 1.0f) * (t - 1.0f));
        return 1.0f - smoothstep(0.65f, 1.2f, away / max(wide, 0.01f));
    }

    // Gas that leaves the box is gone at once. It thins out in front of open sides, sooner in some places than in others, so that no wall
    // shows where there is none.
    inline float smokeRim(constant SmokeVolume& v, float3 q) {
        float foot = v.foot.w > 0.0f ? smokeFoot(v, q) : 1.0f;
        if (v.mask.w == 0u) return foot;
        float3 wide = max(v.fog.xyz, 1e-6f), room = min(q, 1.0f - q);
        if (all(room >= wide + v.fog.w)) return foot;
        float bump = v.fog.w * smokeNoise(q * 5.0f, 7u);
        float3 low = smoothstep(0.0f, wide, q - bump), high = smoothstep(0.0f, wide, 1.0f - q - bump);
        low = select(float3(1.0f), low, (uint3(v.mask.w) & uint3(1u, 4u, 16u)) != 0u);
        high = select(float3(1.0f), high, (uint3(v.mask.w) & uint3(2u, 8u, 32u)) != 0u);
        float share = low.x * low.y * low.z * high.x * high.y * high.z;
        return share * share * foot;
    }

    // Light removed per metre at a place in the box.
    inline float smokeDensity(constant SmokeVolume& v, uint index, float3 q, SmokeMaps density, bool smooth_) {
        float full = v.color.w;
        if (v.cells.w > 0.5f) {
            full *= smokeFog(v, q);
            if (v.cells.w < 1.5f || !(full > 0.0f)) return full;
        }
        float now = smokeCells(density[index * 2u], q, smooth_).x;
        if (v.cool.w > 0.0f) now = mix(now, smokeCells(density[index * 2u + 1u], q, smooth_).x, v.cool.w);
        // A damaged bake can hold infinity or NaN. Only gas has open sides, so the rim leaves fog alone.
        return now > 0.0f ? full * min(now, 65504.0f) * smokeRim(v, q) : 0.0f;
    }

    inline bool smokeGlows(constant SmokeVolume& v) { return any(v.hot.rgb > 0.0f); }

    // Waves between about -1 and 1 that are even over a patch or two. `smokeNoise` has broad light and dark areas instead, and one of them
    // could put out a whole side of a fire.
    inline float smokeWave(float3 p) {
        float3 base = floor(p), t = p - base, f = t * t * t * (t * (t * 6.0f - 15.0f) + 10.0f);
        int3 i = int3(base);
        float corner[8];
        for (uint c = 0u; c < 8u; ++c) {
            int3 at = int3(c & 1u, (c >> 1u) & 1u, c >> 2u);
            uint3 u = uint3(i + at) & 1023u;
            uint h = (u.x * 0x8da6b343u) ^ (u.y * 0xd8163841u) ^ (u.z * 0xcb1ab31fu);
            h = (h ^ (h >> 15u)) * 0x2c1b3c6du;
            h = (h ^ (h >> 12u)) * 0x297a2d39u;
            h ^= h >> 15u;
            corner[c] = dot(float3(uint3(h, h >> 10u, h >> 20u) & 1023u) / 511.5f - 1.0f, t - float3(at));
        }
        float2 near = mix(float2(corner[0], corner[2]), float2(corner[1], corner[3]), f.x);
        float2 far = mix(float2(corner[4], corner[6]), float2(corner[5], corner[7]), f.x);
        return mix(mix(near.x, near.y, f.y), mix(far.x, far.y, f.y), f.z);
    }

    // Noise changes most along its own grid. Both layers are turned around the vertical, each by its own angle, or that grid would show as
    // straight walls through a fire whenever someone looks along the box. A wave that rises with the flames bends what is left of it. It
    // repeats after 1,024 patches, as the noise does.
    // x tells how cool it is between tongues, and y how far their lower ends stand apart, which follows the finer layer alone.
    inline float2 smokeTongues(float3 p) {
        float bend = 2.0985f * p.y;
        p.x += 0.35f * sin(bend + p.z);
        p.z += 0.35f * sin(bend + 1.7f);
        float3 a = float3(0.8253f * p.x - 0.5646f * p.z, p.y, 0.5646f * p.x + 0.8253f * p.z);
        float3 b = float3(0.3624f * p.x + 0.9320f * p.z, p.y, 0.3624f * p.z - 0.9320f * p.x);
        float fine = smokeWave(b * 2.0f + 17.0f);
        return smoothstep(0.25f, 0.75f, 0.5f + float2(0.4743f * (smokeWave(a) + fine), 0.9f * fine));
    }

    // Light given off per metre, and in w how much of the light of flames behind it a flame takes away per metre.
    // `lit` is the share that falls on other things, from 0 to 1. A picture cannot show how bright flames really are, so what they light gets
    // more than what they are drawn with, in the color of their hottest part.
    inline float4 smokeGlow(constant SmokeVolume& v, uint index, float3 q, SmokeMaps heat, bool smooth_, float lit = 0.0f) {
        float2 now = smokeCells(heat[index * 2u], q, smooth_);
        if (v.cool.w > 0.0f) now = mix(now, smokeCells(heat[index * 2u + 1u], q, smooth_), v.cool.w);
        // Cells hold their temperature times their flames, so that cold gas beside a flame does not cool it, however the cells are read.
        // Sharpened cells can lie a little outside.
        now = max(now, 0.0f);
        float warm = saturate(now.x / max(now.y, 1e-4f)), flame = clamp(now.y, 1e-3f, 1.0f);
        now.y *= smokeRim(v, q);
        if (!(now.y > 0.0f)) return 0.0f;
        // Tongues finer than the cells of a bake rise through the flames. Between them it is cooler.
        if (v.noiseScale.w > 0.0f) {
            float3 p = q * v.noiseScale.xyz + v.noiseShift.xyz;
            float2 gap = smokeTongues(p);
            // At a small foot they are even, or their ends would look like a comb.
            if (v.foot.w > 0.0f) gap *= 1.0f - float2(0.6f, 0.8f) * (1.0f - smoothstep(0.3f, 1.3f, smokeFootHeight(v, q)));
            // They grow out of a foot that is hot all through.
            warm *= 1.0f - v.noiseScale.w * smoothstep(0.0f, 0.2f, q.y) * gap.x;
            // A flame burns only where there is one a little below it, and between tongues further below. That frays the lower edge, which
            // would show the shape of the source otherwise, and makes it more orange.
            float drop = v.noiseScale.w * (0.105f + 0.595f * gap.y) / v.noiseScale.y;
            float3 a = q - float3(0.0f, drop, 0.0f), b = q - float3(0.0f, 2.5f * drop, 0.0f);
            float2 below = float2(heat[index * 2u].sample(smokeSampler, a, level(0)).g, heat[index * 2u].sample(smokeSampler, b, level(0)).g);
            if (v.cool.w > 0.0f) {
                float2 next = float2(heat[index * 2u + 1u].sample(smokeSampler, a, level(0)).g, heat[index * 2u + 1u].sample(smokeSampler, b, level(0)).g);
                below = mix(below, next, v.cool.w);
            }
            // Nothing burns under the floor of the box, so a source that stands on it frays, too.
            below = saturate(below / flame) * saturate(float2(a.y, b.y) * v.cells.y);
            now.y *= below.x;
            warm *= 0.6f + 0.4f * below.y;
        }
        warm = 0.45f + 0.55f * warm;
        // Wien's law: light fades steeply with temperature, and blue and green faster than red.
        float3 seen = v.hot.rgb * exp(-v.cool.rgb * (1.0f / warm - 1.0f));
        if (lit > 0.0f && v.around.w > 0.0f) seen = mix(seen, v.around.rgb * exp(-v.cool.r * (1.0f / warm - 1.0f)), lit);
        return float4(seen, v.noiseShift.w) * now.y;
    }

    // The share of a flame's light that gets past the flame in front of it, on average over a step. `veil` goes on to the next.
    inline float smokeVeil(float taken, thread float& veil) {
        float passes = exp(-taken), share = veil * (taken > 1e-4f ? (1.0f - passes) / taken : 1.0f);
        veil *= passes;
        return share;
    }

    struct SmokeSpan { float3 start, step; float from, to, cells; };

    // The part of a ray inside the box. `cells` is the detail it crosses per metre.
    inline bool smokeCross(constant SmokeVolume& v, float3 origin, float3 direction, float limit, thread SmokeSpan& span) {
        span.start = (v.toBox * float4(origin, 1.0f)).xyz;
        span.step = (v.toBox * float4(direction, 0.0f)).xyz;
        float3 inverse = 1.0f / select(span.step, float3(1e-12f), abs(span.step) < 1e-12f);
        float3 a = -span.start * inverse, b = (1.0f - span.start) * inverse;
        float3 low = min(a, b), high = max(a, b);
        span.from = max(0.0f, max(low.x, max(low.y, low.z)));
        span.to = min(limit, min(high.x, min(high.y, high.z)));
        float3 crossed = abs(span.step) * v.cells.xyz;
        span.cells = max(crossed.x, max(crossed.y, crossed.z));
        return span.to > span.from && isfinite(span.to) && all(isfinite(span.start)) && all(isfinite(span.step));
    }

    // Every loop below runs at most `cap` times, whatever the scene holds.
    inline uint smokeSteps(thread const SmokeSpan& span, uint cap) {
        return smokeCount((span.to - span.from) * span.cells, cap);
    }

    // The share of light that gets through every volume that the light `mask` reaches.
    inline float smokeThrough(constant SmokeSet& set, SmokeMaps density, float3 origin, float3 direction, float limit, thread uint& random) {
        float depth = 0.0f;
        for (uint i = 0u; i < min(set.info.x, 8u); ++i) {
            SmokeSpan span;
            if (!smokeCross(set.volumes[i], origin, direction, limit, span)) continue;
            uint steps = smokeSteps(span, set.info.z);
            float size = (span.to - span.from) / float(steps), offset = smokeRandom(random);
            for (uint s = 0u; s < steps; ++s) {
                float t = span.from + (float(s) + offset) * size;
                depth += smokeDensity(set.volumes[i], i, span.start + span.step * t, density, false) * size;
                if (depth > 24.0f) return 0.0f;
            }
        }
        return exp(-depth);
    }

    // Mirrors and clear glass show flames as they are. Rough surfaces are lit by them.
    inline float smokeAway(float roughness) { return smoothstep(0.15f, 0.45f, roughness); }

    // The roughness whose highlight is as wide as this one's and that of flames together. `flames` is the square of their size as seen from
    // the surface. The half vector turns by half as much as the light, so a quarter of that counts.
    inline float smokeLobe(float roughness, float flames) {
        float a = max(roughness * roughness, 0.002f);
        return pow(min(a * a + 0.25f * flames, 1.0f), 0.25f);
    }

    struct SmokeHit { float distance; int index; float3 glow; };

    // Chooses where a ray scatters, in proportion to the light removed there, and adds up the glow on its way. The volumes
    // are independent, so the nearest of their events is the event of all of them together.
    // `away` is the share of light that falls on something else than the eye. `own` is the smoke that turned a ray from the camera, which
    // sees the flames beside it as they are drawn, or -1.
    // With `smooth_` the maps have to be the sharpened ones.
    inline SmokeHit smokeTravel(constant SmokeSet& set, SmokeMaps density, SmokeMaps heat, bool smooth_, float3 origin, float3 direction,
                                float limit, thread uint& random, float away = 0.0f, int own = -1) {
        SmokeHit hit;
        hit.distance = INFINITY;
        hit.index = -1;
        hit.glow = float3(0.0f);
        float events[8];
        for (uint i = 0u; i < min(set.info.x, 8u); ++i) {
            events[i] = INFINITY;
            SmokeSpan span;
            if (!smokeCross(set.volumes[i], origin, direction, limit, span)) continue;
            uint steps = smokeSteps(span, set.info.y);
            float size = (span.to - span.from) / float(steps), offset = smokeRandom(random);
            float left = -log(max(1.0f - smokeRandom(random), 1e-8f));
            for (uint s = 0u; s < steps; ++s) {
                float t = span.from + (float(s) + offset) * size;
                float removed = smokeDensity(set.volumes[i], i, span.start + span.step * t, density, smooth_);
                if (removed * size > left) {
                    events[i] = span.from + float(s) * size + left / removed;
                    break;
                }
                left -= removed * size;
            }
            if (events[i] < hit.distance) {
                hit.distance = events[i];
                hit.index = int(i);
            }
        }
        for (uint i = 0u; i < min(set.info.x, 8u); ++i) {
            if (!smokeGlows(set.volumes[i])) continue;
            float end = limit;
            for (uint k = 0u; k < min(set.info.x, 8u); ++k) if (k != i) end = min(end, events[k]);
            SmokeSpan span;
            if (!smokeCross(set.volumes[i], origin, direction, end, span)) continue;
            uint steps = smokeSteps(span, set.info.y);
            float size = (span.to - span.from) / float(steps), offset = smokeRandom(random), through = 1.0f, veil = 1.0f;
            for (uint s = 0u; s < steps && through > 1e-4f; ++s) {
                float3 q = span.start + span.step * (span.from + (float(s) + offset) * size);
                float removed = smokeDensity(set.volumes[i], i, q, density, smooth_), passes = exp(-removed * size);
                float share = removed * size > 1e-4f ? (1.0f - passes) / removed : size;
                float4 flame = smokeGlow(set.volumes[i], i, q, heat, smooth_, own < 0 || own == int(i) ? away : 1.0f);
                hit.glow += flame.rgb * (through * share * smokeVeil(flame.w * size, veil));
                through *= passes;
            }
        }
        return hit;
    }

    // Henyey-Greenstein. `along` is the cosine between the old and the new direction of travel.
    inline float smokePhase(float g, float along) {
        float d = max(1.0f + g * g - 2.0f * g * along, 1e-6f);
        return (1.0f - g * g) / (4.0f * M_PI_F * d * sqrt(d));
    }

    inline float3 smokeTurn(float3 direction, float g, float2 u) {
        float along = 1.0f - 2.0f * u.x;
        if (abs(g) > 1e-3f) {
            float r = (1.0f - g * g) / (1.0f - g + 2.0f * g * u.x);
            along = clamp((1.0f + g * g - r * r) / (2.0f * g), -1.0f, 1.0f);
        }
        float side = sqrt(max(0.0f, 1.0f - along * along)), angle = 2.0f * M_PI_F * u.y;
        float3 x = normalize(cross(abs(direction.x) < 0.8f ? float3(1, 0, 0) : float3(0, 1, 0), direction));
        return normalize(direction * along + (x * cos(angle) + cross(direction, x) * sin(angle)) * side);
    }

    // How much light smoke lets through on its way from the one light that casts shadows in raster. It is stored along that
    // light's direction, so surfaces, smoke and fog can all look it up.
    struct SmokeLight { float4x4 toMap; float4 direction; uint4 info; };

    inline float smokeShade(constant SmokeLight& light, texture3d<float> map, float3 position) {
        if (light.info.x == 0u) return 1.0f;
        float3 q = (light.toMap * float4(position, 1.0f)).xyz;
        if (any(q.xy < 0.0f) || any(q.xy > 1.0f) || q.z <= 0.0f) return 1.0f;
        return map.sample(smokeSampler, q, level(0)).r;
    }

    """#

    static let pass = #"""

    struct SmokePass { uint4 info; float4 shift; };

    kernel void smoke_shade_kernel(uint2 column [[thread_position_in_grid]],
                                   constant SmokeSet& set [[buffer(0)]],
                                   constant SmokeLight& light [[buffer(1)]],
                                   constant float4x4& fromMap [[buffer(2)]],
                                   SmokeMaps density [[texture(0)]],
                                   texture3d<float, access::write> map [[texture(16)]]) {
        uint3 size = uint3(map.get_width(), map.get_height(), map.get_depth());
        if (column.x >= size.x || column.y >= size.y) return;
        float2 uv = (float2(column) + 0.5f) / float2(size.xy);
        float3 start = (fromMap * float4(uv, 0.0f, 1.0f)).xyz;
        float3 whole = (fromMap * float4(uv, 1.0f, 1.0f)).xyz - start;
        float metres = length(whole), slice = metres / float(size.z);
        SmokeSpan spans[8];
        bool crosses[8];
        for (uint i = 0u; i < min(set.info.x, 8u); ++i) crosses[i] = smokeCross(set.volumes[i], start, whole / metres, metres, spans[i]);
        // Two samples per slice. A texel holds what gets through up to its middle.
        float depth = 0.0f;
        for (uint z = 0u; z < size.z; ++z) {
            for (uint half_ = 0u; half_ < 2u; ++half_) {
                float from = (float(z) + 0.5f * float(half_)) * slice, to = from + 0.5f * slice;
                for (uint i = 0u; i < min(set.info.x, 8u); ++i) {
                    if (!crosses[i]) continue;
                    float a = max(from, spans[i].from), b = min(to, spans[i].to);
                    if (b > a) depth += smokeDensity(set.volumes[i], i, spans[i].start + spans[i].step * (0.5f * (a + b)), density, false) * (b - a);
                }
                if (half_ == 0u) map.write(float4(exp(-min(depth, 24.0f))), uint3(column, z));
            }
        }
    }

    // How much gets out of a volume from places all over its box: the share of light from around each of the six directions
    // that its own smoke lets through. One cube of `smokeOpenSide` places per volume, one above the other in depth.
    constant uint smokeOpenSide = 32u;

    kernel void smoke_open_kernel(uint3 at [[thread_position_in_grid]],
                                  constant SmokeSet& set [[buffer(0)]],
                                  SmokeMaps density [[texture(0)]],
                                  texture3d<float, access::write> sides [[texture(16)]],
                                  texture3d<float, access::write> depths [[texture(17)]]) {
        uint index = at.z / smokeOpenSide;
        if (index >= min(set.info.x, 8u)) return;
        float3 q = (float3(float2(at.xy), float(at.z % smokeOpenSide)) + 0.5f) / float(smokeOpenSide);
        float3 low = 0.0f, high = 0.0f;
        // The six directions, and between them the eight corners of a cube.
        for (uint d = 0u; d < 14u; ++d) {
            float3 way = 0.0f;
            if (d < 6u) way[d / 2u] = (d & 1u) != 0u ? 1.0f : -1.0f;
            else way = float3((d & 1u) != 0u ? 1.0f : -1.0f, (d & 2u) != 0u ? 1.0f : -1.0f, (d & 4u) != 0u ? 1.0f : -1.0f) * 0.57735027f;
            float3 rate = (set.volumes[index].toBox * float4(way, 0.0f)).xyz;
            rate = select(rate, float3(1e-12f), abs(rate) < 1e-12f);
            float3 ends = max(-q / rate, (1.0f - q) / rate);
            float metres = min(ends.x, min(ends.y, ends.z)), size = metres / 12.0f, depth = 0.0f;
            if (!(metres > 0.0f) || !isfinite(metres)) metres = size = 0.0f;
            for (uint s = 0u; s < 12u; ++s) depth += smokeDensity(set.volumes[index], index, q + rate * ((float(s) + 0.5f) * size), density, false) * size;
            float through = exp(-min(depth, 24.0f));
            low += pow(max(-way, 0.0f), 2.0f) * through;
            high += pow(max(way, 0.0f), 2.0f) * through;
        }
        // One direction and four corners at a third each point to every side.
        low *= 3.0f / 7.0f;
        high *= 3.0f / 7.0f;
        sides.write(float4(low.x, high.x, low.y, high.y), at);
        depths.write(float4(low.z, high.z, 0.0f, 0.0f), at);
    }

    struct SmokeOpen { float3 low, high; };

    inline SmokeOpen smokeOpen(texture3d<float> sides, texture3d<float> depths, uint index, float3 q) {
        // Stay away from the cube of the next volume.
        float edge = 0.5f / float(smokeOpenSide);
        q.z = (clamp(q.z, edge, 1.0f - edge) + float(index)) * float(smokeOpenSide) / float(sides.get_depth());
        float4 a = sides.sample(smokeSampler, q, level(0)), b = depths.sample(smokeSampler, q, level(0));
        return { float3(a.x, a.z, b.x), float3(a.y, a.w, b.y) };
    }

    // The sky from around each of the six directions. It is the same for the whole picture.
    struct SmokeVaryings {
        float4 position [[position]];
        float3 left [[flat]], right [[flat]], below [[flat]], above [[flat]], back [[flat]], front [[flat]];
    };

    vertex SmokeVaryings smoke_vertex(uint vid [[vertex_id]], constant FrameUniforms& frame [[buffer(1)]],
                                      texture2d<float> hdri [[texture(0)]], sampler hdriSampler [[sampler(0)]]) {
        SmokeVaryings out;
        out.position = float4(vid == 1u ? 3.0f : -1.0f, vid == 2u ? 3.0f : -1.0f, 0.0f, 1.0f);
        float power = max(frame.hdriParams.w, 0.0f), turn = frame.hdriParams.x;
        out.left = sampleHDRIIrradiance(hdri, hdriSampler, float3(-1, 0, 0), turn) * power;
        out.right = sampleHDRIIrradiance(hdri, hdriSampler, float3(1, 0, 0), turn) * power;
        out.below = sampleHDRIIrradiance(hdri, hdriSampler, float3(0, -1, 0), turn) * power;
        out.above = sampleHDRIIrradiance(hdri, hdriSampler, float3(0, 1, 0), turn) * power;
        out.back = sampleHDRIIrradiance(hdri, hdriSampler, float3(0, 0, -1), turn) * power;
        out.front = sampleHDRIIrradiance(hdri, hdriSampler, float3(0, 0, 1), turn) * power;
        return out;
    }

    // What the first scattering turns into when light goes on to scatter four more times, as in a finished picture. Light that
    // does not get out, the share `stays`, meets smoke again. Where smoke is thick, much of it comes back.
    inline float3 smokeAgain(float3 stays) { return 1.0f + stays * (1.0f + stays * (1.0f + stays * (1.0f + stays))); }

    // Solid and Material are for working, not for judging light. As on solid objects, form has to show there on every backdrop,
    // so smoke gets darker with depth and toward its underside.
    inline float smokeShape(SmokeOpen open, float stays) { return mix(0.18f, 0.65f, saturate(0.65f * open.high.y + 0.35f * (1.0f - stays))); }

    // Fog in the shape of a mesh shows its form by its outline, so it stays bright mist.
    inline float smokeMist(SmokeOpen open, float stays) { return mix(0.55f, 1.25f, saturate(0.65f * open.high.y + 0.35f * (1.0f - stays))); }

    // Light that arrives at a place, without any shadow. Rectangles count as their centre.
    inline float3 smokeArrives(LightUniform light, bool calibrated, float3 position, thread float3& toLight) {
        uint kind = uint(light.positionAndKind.w + 0.5f);
        float power = max(light.colorAndIntensity.w, 0.0f);
        if (calibrated) power = radiantIntensity(kind, power, light.spotParams.xy);
        float3 axis = safeNormalize(light.directionAndRange.xyz, float3(0.0f, -1.0f, 0.0f));
        if (kind == 0u) {
            toLight = -axis;
            return light.colorAndIntensity.rgb * power;
        }
        float3 offset = light.positionAndKind.xyz - position;
        float square = max(dot(offset, offset), 2.5e-3f), away = sqrt(square);
        toLight = offset / away;
        float range = light.directionAndRange.w;
        if (range > 0.0f) {
            float q = away / range, w = saturate(1.0f - q * q * q * q);
            power *= w * w;
        }
        float cosine = dot(-toLight, axis);
        if (kind == 3u) {
            float area = max(light.spotParams.x, 1e-3f) * max(light.spotParams.y, 1e-3f);
            power *= max(cosine, 0.0f) * area / (square + 0.25f * area);
        } else {
            // Flames are wide, so their light does not grow without end near the middle. For lamps w is 0.
            power /= light.spotParams.z < -0.5f ? square + light.spotParams.w : square;
            if (kind == 2u) {
                power *= light.spotParams.x > light.spotParams.y + 1e-5f ? smoothstep(light.spotParams.y, light.spotParams.x, cosine)
                                                                          : (cosine >= light.spotParams.y ? 1.0f : 0.0f);
            }
        }
        return light.colorAndIntensity.rgb * power;
    }

    fragment float4 smoke_fragment(SmokeVaryings in [[stage_in]],
                                   constant SmokeSet& set [[buffer(0)]],
                                   constant FrameUniforms& frame [[buffer(1)]],
                                   constant SmokeLight& shade [[buffer(2)]],
                                   constant SmokePass& pass [[buffer(3)]],
                                   constant LightUniform* lights [[buffer(4)]],
                                   SmokeMaps density [[texture(0)]],
                                   SmokeMaps heat [[texture(16)]],
                                   depth2d<float, access::read> depthMap [[texture(32)]],
                                   depth2d<float> shadowMap [[texture(33)]],
                                   texture3d<float> shadeMap [[texture(35)]],
                                   texture3d<float> openSides [[texture(36)]],
                                   texture3d<float> openDepths [[texture(37)]],
                                   sampler shadowSampler [[sampler(0)]]) {
        // A quick picture has a quarter of the pixels. Each stands for the first of its four.
        float2 at = pass.shift.y > 1.5f ? in.position.xy * 2.0f - 0.5f : in.position.xy;
        float2 ndc = float2(at.x / frame.viewportParams.x * 2.0f - 1.0f, 1.0f - at.y / frame.viewportParams.y * 2.0f)
            - frame.viewportParams.zw;
        float4 a = frame.invViewProjMatrix * float4(ndc, 0.0f, 1.0f), b = frame.invViewProjMatrix * float4(ndc, 1.0f, 1.0f);
        float3 origin = a.xyz / a.w, direction = safeNormalize(b.xyz / b.w - origin, float3(0, 0, -1));
        float surface = depthMap.read(uint2(at)), limit = 1e6f;
        if (surface < 1.0f) {
            float4 p = frame.invViewProjMatrix * float4(ndc, surface, 1.0f);
            limit = max(0.0f, dot(p.xyz / p.w - origin, direction));
        }

        // Cut the ray where it enters or leaves a box, so that no step runs over an edge.
        SmokeSpan spans[8];
        bool crosses[8];
        float cuts[16];
        float rates[8];
        uint count = 0u;
        for (uint i = 0u; i < min(set.info.x, 8u); ++i) {
            crosses[i] = smokeCross(set.volumes[i], origin, direction, limit, spans[i]);
            if (!crosses[i]) continue;
            rates[i] = max(spans[i].cells, float(pass.info.z) / (spans[i].to - spans[i].from));
            float ends[2] = { spans[i].from, spans[i].to };
            for (uint e = 0u; e < 2u; ++e) {
                uint at = count++;
                while (at > 0u && cuts[at - 1u] > ends[e]) { cuts[at] = cuts[at - 1u]; --at; }
                cuts[at] = ends[e];
            }
        }
        if (count == 0u) discard_fragment();
        float wanted = 0.0f;
        float paces[16];
        for (uint c = 0u; c + 1u < count; ++c) {
            float middle = 0.5f * (cuts[c] + cuts[c + 1u]), pace = 0.0f;
            for (uint i = 0u; i < min(set.info.x, 8u); ++i)
                if (crosses[i] && spans[i].from <= middle && middle < spans[i].to) pace = max(pace, rates[i]);
            paces[c] = pace;
            wanted += pace * (cuts[c + 1u] - cuts[c]);
        }
        float thrift = min(1.0f, float(set.info.y) / max(wanted, 1.0f));

        bool calibrated = (frame.flags & 8u) != 0u, working = frame.shadingMode == 1u || frame.shadingMode == 2u;
        uint lightCount = min(frame.lightCount, kMaxLights);
        // Each pixel starts its steps elsewhere. Chance looks like grain, while a regular pattern would lie over the smoke as a grid.
        float offset = fract(smokeLattice(int3(int2(in.position.xy), 0), 5u) + pass.shift.x);
        float3 light = 0.0f;
        float through = 1.0f;
        float veils[8] = { 1.0f, 1.0f, 1.0f, 1.0f, 1.0f, 1.0f, 1.0f, 1.0f };
        for (uint c = 0u; c + 1u < count && through > 1e-3f; ++c) {
            float length_ = cuts[c + 1u] - cuts[c];
            if (!(paces[c] > 0.0f) || !(length_ > 0.0f)) continue;
            uint steps = smokeCount(paces[c] * length_ * thrift, set.info.y);
            float size = length_ / float(steps), middle = 0.5f * (cuts[c] + cuts[c + 1u]);
            for (uint s = 0u; s < steps && through > 1e-3f; ++s) {
                float t = cuts[c] + (float(s) + offset) * size;
                float3 position = origin + direction * t;
                float removed[8];
                float total = 0.0f;
                float3 source = 0.0f, glow = 0.0f;
                SmokeOpen open = { float3(1.0f), float3(1.0f) };
                for (uint i = 0u; i < min(set.info.x, 8u); ++i) {
                    removed[i] = 0.0f;
                    if (!crosses[i] || spans[i].from > middle || middle >= spans[i].to) continue;
                    float3 q = spans[i].start + spans[i].step * t;
                    removed[i] = smokeDensity(set.volumes[i], i, q, density, set.info.w != 0u);
                    total += removed[i];
                    SmokeOpen own = smokeOpen(openSides, openDepths, i, q);
                    open.low *= own.low;
                    open.high *= own.high;
                    if (smokeGlows(set.volumes[i])) {
                        float4 flame = smokeGlow(set.volumes[i], i, q, heat, set.info.w != 0u);
                        glow += flame.rgb * smokeVeil(flame.w * size, veils[i]);
                    }
                }
                if (total > 1e-6f) {
                    float stays = saturate(1.0f - (dot(open.low, 1.0f) + dot(open.high, 1.0f)) / 6.0f);
                    float3 sky = (in.left * open.low.x + in.right * open.high.x + in.below * open.low.y + in.above * open.high.y
                                  + in.back * open.low.z + in.front * open.high.z) / 6.0f;
                    float3 again[8];
                    for (uint i = 0u; i < min(set.info.x, 8u); ++i) {
                        float3 kept = set.volumes[i].color.rgb * stays;
                        float3 more = smokeAgain(kept);
                        if (removed[i] > 0.0f) source += set.volumes[i].color.rgb * sky * more * removed[i];
                        again[i] = kept * more / (4.0f * M_PI_F);
                    }
                    bool shaded = false;
                    for (uint l = 0u; l < lightCount; ++l) {
                        float3 toLight;
                        float3 arrives = smokeArrives(lights[l], calibrated, position, toLight);
                        if (!any(arrives > 0.0f)) continue;
                        if (shade.info.x != 0u && !shaded && uint(lights[l].positionAndKind.w + 0.5f) == 0u && lights[l].spotParams.z > 0.5f) {
                            shaded = true;
                            arrives *= smokeShade(shade, shadeMap, position);
                            if (frame.shadowParams.x > 0.5f) {
                                float4 clip = frame.lightViewProjMatrix * float4(position, 1.0f);
                                float3 p = clip.xyz / clip.w;
                                float2 uv = float2(p.x * 0.5f + 0.5f, 0.5f - p.y * 0.5f);
                                if (all(uv >= 0.0f) && all(uv <= 1.0f) && p.z >= 0.0f && p.z <= 1.0f)
                                    arrives *= shadowMap.sample_compare(shadowSampler, uv, p.z - frame.shadowParams.z, level(0));
                            }
                        } else if ((pass.info.x & (1u << l)) == 0u) {
                            // Other lamps have no map. The six directions tell well enough how deep in the smoke this place is.
                            arrives *= dot(toLight * toLight, select(open.low, open.high, toLight > 0.0f));
                        }
                        float along = dot(direction, toLight);
                        for (uint i = 0u; i < min(set.info.x, 8u); ++i) {
                            // The smoke of a fire shows its flames already. A lamp inside it would only make a bright spot.
                            if (removed[i] > 0.0f && (set.volumes[i].mask.x & (1u << l)) != 0u && lights[l].spotParams.z != -float(i + 1u))
                                source += set.volumes[i].color.rgb * arrives * removed[i] * (smokePhase(set.volumes[i].hot.w, along) + again[i]);
                        }
                    }
                    if (working) {
                        float mist = 0.0f;
                        for (uint i = 0u; i < min(set.info.x, 8u); ++i) if (set.volumes[i].cells.w > 1.5f) mist += removed[i];
                        float shape = smokeShape(open, stays);
                        if (mist > 0.0f) shape = mix(shape, smokeMist(open, stays), saturate(mist / total));
                        source *= shape;
                    }
                }
                source += glow;
                float passes = exp(-total * size);
                light += source * (through * (total * size > 1e-4f ? (1.0f - passes) / total : size));
                through *= passes;
            }
        }
        if (!all(isfinite(light))) light = 0.0f;
        return float4(light, 1.0f - through);
    }

    vertex float4 smoke_rest_vertex(uint vid [[vertex_id]]) { return float4(vid == 1u ? 3.0f : -1.0f, vid == 2u ? 3.0f : -1.0f, 0.0f, 1.0f); }

    fragment float4 smoke_rest_fragment(float4 position [[position]], texture2d<float, access::read> average [[texture(0)]]) {
        return average.read(uint2(position.xy));
    }

    // Lays a quick picture over the scene. Of the four places around a pixel, those at another distance hardly count, so smoke
    // behind an edge does not run over it.
    fragment float4 smoke_quick_fragment(float4 position [[position]], texture2d<float, access::read> quick [[texture(0)]],
                                         depth2d<float, access::read> depthMap [[texture(1)]]) {
        float2 place = (position.xy - 0.5f) * 0.5f, part = fract(place);
        uint2 base = uint2(place), last = uint2(quick.get_width(), quick.get_height()) - 1u;
        float own = 1.0f - depthMap.read(uint2(position.xy)), weights = 0.0f;
        float4 sum = 0.0f;
        for (uint k = 0u; k < 4u; ++k) {
            uint2 step = uint2(k & 1u, k >> 1u), cell = min(base + step, last);
            float other = 1.0f - depthMap.read(cell * 2u);
            float2 near = select(1.0f - part, part, step == 1u);
            float weight = near.x * near.y * exp(-32.0f * abs(own - other) / max(max(own, other), 1e-7f)) + 1e-5f;
            sum += quick.read(cell) * weight;
            weights += weight;
        }
        return sum / weights;
    }
    """#
}
