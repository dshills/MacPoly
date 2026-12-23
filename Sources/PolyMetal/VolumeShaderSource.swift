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

    // Light removed per metre at a place in the box.
    inline float smokeDensity(constant SmokeVolume& v, uint index, float3 q, SmokeMaps density) {
        if (v.cells.w > 0.5f) return v.color.w * smokeFog(v, q);
        float now = density[index * 2u].sample(smokeSampler, q, level(0)).r;
        if (v.cool.w > 0.0f) now = mix(now, density[index * 2u + 1u].sample(smokeSampler, q, level(0)).r, v.cool.w);
        // A damaged bake can hold infinity or NaN.
        return now > 0.0f ? v.color.w * min(now, 65504.0f) : 0.0f;
    }

    inline bool smokeGlows(constant SmokeVolume& v) { return any(v.hot.rgb > 0.0f); }

    // Light given off per metre.
    inline float3 smokeGlow(constant SmokeVolume& v, uint index, float3 q, SmokeMaps heat) {
        float2 now = heat[index * 2u].sample(smokeSampler, q, level(0)).rg;
        if (v.cool.w > 0.0f) now = mix(now, heat[index * 2u + 1u].sample(smokeSampler, q, level(0)).rg, v.cool.w);
        return now.y * mix(v.cool.rgb, v.hot.rgb, now.x);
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
                depth += smokeDensity(set.volumes[i], i, span.start + span.step * t, density) * size;
                if (depth > 24.0f) return 0.0f;
            }
        }
        return exp(-depth);
    }

    struct SmokeHit { float distance; int index; float3 glow; };

    // Chooses where a ray scatters, in proportion to the light removed there, and adds up the glow on its way. The volumes
    // are independent, so the nearest of their events is the event of all of them together.
    inline SmokeHit smokeTravel(constant SmokeSet& set, SmokeMaps density, SmokeMaps heat, float3 origin, float3 direction,
                                float limit, thread uint& random) {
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
                float removed = smokeDensity(set.volumes[i], i, span.start + span.step * t, density);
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
            float size = (span.to - span.from) / float(steps), offset = smokeRandom(random), through = 1.0f;
            for (uint s = 0u; s < steps && through > 1e-4f; ++s) {
                float3 q = span.start + span.step * (span.from + (float(s) + offset) * size);
                float removed = smokeDensity(set.volumes[i], i, q, density), passes = exp(-removed * size);
                float share = removed * size > 1e-4f ? (1.0f - passes) / removed : size;
                hit.glow += smokeGlow(set.volumes[i], i, q, heat) * (through * share);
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
                    if (b > a) depth += smokeDensity(set.volumes[i], i, spans[i].start + spans[i].step * (0.5f * (a + b)), density) * (b - a);
                }
                if (half_ == 0u) map.write(float4(exp(-min(depth, 24.0f))), uint3(column, z));
            }
        }
    }

    struct SmokeVaryings { float4 position [[position]]; };

    vertex SmokeVaryings smoke_vertex(uint vid [[vertex_id]]) {
        SmokeVaryings out;
        out.position = float4(vid == 1u ? 3.0f : -1.0f, vid == 2u ? 3.0f : -1.0f, 0.0f, 1.0f);
        return out;
    }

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
            power /= square;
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
                                   texture2d<float> hdri [[texture(34)]],
                                   texture3d<float> shadeMap [[texture(35)]],
                                   sampler shadowSampler [[sampler(0)]],
                                   sampler hdriSampler [[sampler(1)]]) {
        float2 ndc = float2(in.position.x / frame.viewportParams.x * 2.0f - 1.0f, 1.0f - in.position.y / frame.viewportParams.y * 2.0f)
            - frame.viewportParams.zw;
        float4 a = frame.invViewProjMatrix * float4(ndc, 0.0f, 1.0f), b = frame.invViewProjMatrix * float4(ndc, 1.0f, 1.0f);
        float3 origin = a.xyz / a.w, direction = safeNormalize(b.xyz / b.w - origin, float3(0, 0, -1));
        float surface = depthMap.read(uint2(in.position.xy)), limit = 1e6f;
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

        bool calibrated = (frame.flags & 8u) != 0u;
        float ambientPower = frame.hdriParams.w;
        float3 above = 0.0f, below = 0.0f;
        if (ambientPower > 0.0f) {
            above = sampleHDRIIrradiance(hdri, hdriSampler, float3(0, 1, 0), frame.hdriParams.x);
            below = sampleHDRIIrradiance(hdri, hdriSampler, float3(0, -1, 0), frame.hdriParams.x);
        }
        float3 ambient = 0.5f * (above + below) * ambientPower;
        uint lightCount = min(frame.lightCount, kMaxLights);
        float offset = fract(interleavedGradientNoise(in.position.xy) + pass.shift.x);
        float3 light = 0.0f;
        float through = 1.0f;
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
                float3 source = 0.0f;
                for (uint i = 0u; i < min(set.info.x, 8u); ++i) {
                    removed[i] = 0.0f;
                    if (!crosses[i] || spans[i].from > middle || middle >= spans[i].to) continue;
                    float3 q = spans[i].start + spans[i].step * t;
                    removed[i] = smokeDensity(set.volumes[i], i, q, density);
                    total += removed[i];
                    source += set.volumes[i].color.rgb * ambient * removed[i];
                    if (smokeGlows(set.volumes[i])) source += smokeGlow(set.volumes[i], i, q, heat);
                }
                if (total > 1e-6f) {
                    bool shaded = false;
                    for (uint l = 0u; l < lightCount; ++l) {
                        float3 toLight;
                        float3 arrives = smokeArrives(lights[l], calibrated, position, toLight);
                        if (!any(arrives > 0.0f)) continue;
                        if (!shaded && uint(lights[l].positionAndKind.w + 0.5f) == 0u && lights[l].spotParams.z > 0.5f) {
                            shaded = true;
                            arrives *= smokeShade(shade, shadeMap, position);
                            if (frame.shadowParams.x > 0.5f) {
                                float4 clip = frame.lightViewProjMatrix * float4(position, 1.0f);
                                float3 p = clip.xyz / clip.w;
                                float2 uv = float2(p.x * 0.5f + 0.5f, 0.5f - p.y * 0.5f);
                                if (all(uv >= 0.0f) && all(uv <= 1.0f) && p.z >= 0.0f && p.z <= 1.0f)
                                    arrives *= shadowMap.sample_compare(shadowSampler, uv, p.z - frame.shadowParams.z, level(0));
                            }
                        }
                        float along = dot(direction, toLight);
                        for (uint i = 0u; i < min(set.info.x, 8u); ++i) {
                            if (removed[i] > 0.0f && (set.volumes[i].mask.x & (1u << l)) != 0u)
                                source += set.volumes[i].color.rgb * arrives * (removed[i] * smokePhase(set.volumes[i].hot.w, along));
                        }
                    }
                }
                float passes = exp(-total * size);
                light += source * (through * (total * size > 1e-4f ? (1.0f - passes) / total : size));
                through *= passes;
            }
        }
        if (!all(isfinite(light))) light = 0.0f;
        return float4(light, 1.0f - through);
    }
    """#
}
