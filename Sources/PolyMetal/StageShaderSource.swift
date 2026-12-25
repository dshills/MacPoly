import simd

/// Matches `StageUniforms` in the shader text below.
struct StageUniforms {
    var invViewProj: simd_float4x4
    var lightViewProj: simd_float4x4
    /// w = strength of the pool of light.
    var zenith: SIMD4<Float>
    /// w = sheen of the ground.
    var horizon: SIMD4<Float>
    /// w = shadow softness, in shadow map widths per meter.
    var glow: SIMD4<Float>
    /// w = height of the ground relative to the camera.
    var ground: SIMD4<Float>
    /// w = 1 when the shadow map is valid, 2 when its soft edge may use fewer samples.
    var toKey: SIMD4<Float>
    /// w = strength of the grid.
    var shadowTint: SIMD4<Float>
    /// xyz = middle of the scene relative to the camera, w = its radius.
    var center: SIMD4<Float>
    /// x and z = camera position modulo 10 m, y = turn of the shadow's pattern, w = depth range of the shadow map in meters.
    var cameraWorld: SIMD4<Float>
    /// w = size of one shadow map pixel.
    var gridColor: SIMD4<Float>
    /// x = 1 when the panorama is the sky, y = number of its stars, z = its turn, w = the angle one pixel covers.
    var dome: SIMD4<Float>
    /// The same three as in `FrameUniforms`.
    var shadowWindow0, shadowWindow1, shadowUse: SIMD4<Float>
}

/// Compiled on first use, so that a window without the stage never waits for it.
enum StageShaderSource {
    static let text = """
    #include <metal_stdlib>
    using namespace metal;

    """ + NightStars.shader + """
    // Background and ground of the working canvas. Drawn before the scene, without depth, so that
    // the ground never hides or takes clicks from an object. Positions are relative to the camera.
    struct StageUniforms {
        float4x4 invViewProj;
        float4x4 lightViewProj;
        float4 zenith;      // w = pool strength
        float4 horizon;     // w = sheen
        float4 glow;        // w = shadow softness, shadow map widths per meter
        float4 ground;      // w = height of the ground relative to the camera
        float4 toKey;       // w = 1 when the shadow map is valid, 2 for fewer samples
        float4 shadowTint;  // w = grid strength
        float4 center;      // xyz = middle of the scene, w = its radius
        float4 cameraWorld; // xz = camera position modulo 10 m for the grid, y = turn of the shadow's pattern, w = depth range of the shadow map in meters
        float4 gridColor;   // w = size of one shadow map pixel
        float4 dome;        // x = 1 when the panorama is the sky, y = number of its stars, z = its turn, w = the angle of one pixel
        float4 shadowWindows[2], shadowUse; // As in FrameUniforms.
    };

    struct StageVaryings { float4 position [[position]]; float2 ndc; };

    vertex StageVaryings stage_vertex(uint id [[vertex_id]]) {
        float2 corner = float2(id == 1u ? 3.0f : -1.0f, id == 2u ? 3.0f : -1.0f);
        return { float4(corner, 1.0f, 1.0f), corner };
    }

    static float3 stageSky(constant StageUniforms& s, float3 dir, texture2d<float> panorama) {
        if (s.dome.x > 0.5f) {
            // The lower half of the panorama is ground.
            constexpr sampler around(address::repeat, filter::linear);
            float3 d = normalize(float3(dir.x, max(dir.y, 0.012f), dir.z));
            float2 uv = float2(atan2(d.z, d.x) * (0.5f / M_PI_F) + 0.5f, acos(clamp(d.y, 0.0f, 1.0f)) / M_PI_F);
            return panorama.sample(around, uv, level(0.0f)).rgb;
        }
        float low = pow(1.0f - max(dir.y, 0.0f), 5.0f);
        float lengths = length(dir.xz) * length(s.toKey.xz);
        float facing = lengths > 1e-5f ? max(dot(dir.xz, s.toKey.xz) / lengths, 0.0f) : 0.0f;
        return mix(s.zenith.rgb, s.horizon.rgb, low) + s.glow.rgb * (low * facing * facing);
    }

    static float stageNoise(float2 p) { return fract(52.9829189f * fract(dot(p, float2(0.06711056f, 0.00583715f)))); }

    // The edge gets softer the farther the object is above the ground.
    static float3 stageShadow(constant StageUniforms& s, float3 point, float2 pixel, depth2d_array<float> map,
                              texture2d_array<float> clearLight, texture2d_array<float> clearDepth, sampler compare, sampler plain) {
        if (s.toKey.w < 0.5f) return 1.0f;
        float4 clip = s.lightViewProj * float4(point, 1.0f);
        float3 ndc = clip.xyz / clip.w;
        float2 uv = float2(ndc.x * 0.5f + 0.5f, 0.5f - ndc.y * 0.5f);
        if (any(uv < 0.0f) || any(uv > 1.0f) || ndc.z < 0.0f || ndc.z > 1.0f) return 1.0f;
        float2 border = smoothstep(0.0f, 0.06f, min(uv, 1.0f - uv));
        float softness = s.glow.w, search = max(softness * s.cameraWorld.w * 0.25f, s.gridColor.w * 3.0f), size = s.shadowUse.y;
        uint layer = 0u;
        for (uint i = 0u; i < 2u; ++i) {
            float4 one = s.shadowWindows[i];
            float wide = max(s.glow.w * one.z * s.cameraWorld.w * 0.25f, s.gridColor.w * 3.0f);
            float2 at = (uv - one.xy) * one.z;
            if (one.z > 0.0f && all(abs(at - 0.5f) < 0.5f - max(wide, s.gridColor.w * 8.0f))) {
                uv = at;
                softness *= one.z;
                search = wide;
                size = one.w;
                layer = i + 1u;
                break;
            }
        }
        // The samples spread over the ground, which is steep to a low light.
        float away = length(s.toKey.xyz), steep = min(length(s.toKey.xz) / max(abs(s.toKey.y), 0.05f * away), 8.0f);
        float turn = (stageNoise(pixel) + s.cameraWorld.y) * 2.0f * M_PI_F;
        float here = ndc.z - min(0.0012f, s.shadowUse.x * size * (1.0f + 3.0f * steep));
        float3 passes = float3(1.0f);
        if (s.shadowUse.z > 0.5f) {
            float2 at = uv * float(clearLight.get_width());
            uint2 texel = uint2(clamp(at, 0.0f, float(clearLight.get_width()) - 1.0f));
            if (clearDepth.read(texel, layer).x < here) passes = clearLight.read(texel, layer).rgb;
        }
        const int looks = 12, taps = s.toKey.w > 1.5f ? 10 : 20;
        float blockers = 0.0f, total = 0.0f;
        // Fewer looks would miss thin shapes, and their shadow would turn grainy and too light. Unrolled, this loop is slower.
        #pragma clang loop unroll(disable)
        for (int i = 0; i < looks; ++i) {
            float r = sqrt((float(i) + 0.5f) / float(looks)), a = float(i) * 2.39996323f + turn;
            float depth = map.sample(plain, uv + float2(cos(a), sin(a)) * r * search, layer);
            if (depth < here) { blockers += depth; total += 1.0f; }
        }
        if (total < 0.5f) return mix(float3(1.0f), passes, border.x * border.y);
        float gap = max(here - blockers / total, 0.0f) * s.cameraWorld.w;
        float width = clamp(gap * softness, s.gridColor.w * 1.5f, search);
        float lit = 0.0f;
        for (int i = 0; i < taps; ++i) {
            float r = sqrt((float(i) + 0.5f) / float(taps)), a = float(i) * 2.39996323f + turn;
            lit += map.sample_compare(compare, uv + float2(cos(a), sin(a)) * r * width, layer, here);
        }
        return mix(float3(1.0f), passes * (lit / float(taps)), border.x * border.y);
    }

    static float stageLine(float2 place, float2 width, float step) {
        float2 w = width / step, p = place / step;
        float2 d = abs(fract(p - 0.5f) - 0.5f) / max(w, 1e-6f);
        // Lines closer together than a few pixels would shimmer.
        return (1.0f - min(min(d.x, d.y), 1.0f)) * saturate(1.0f - 3.0f * max(w.x, w.y));
    }

    fragment float4 stage_fragment(StageVaryings in [[stage_in]], constant StageUniforms& s [[buffer(0)]],
                                   depth2d_array<float> shadowMap [[texture(0)]], texture2d<float> panorama [[texture(1)]],
                                   texture2d_array<float> clearLight [[texture(2)]], texture2d_array<float> clearDepth [[texture(3)]],
                                   sampler compare [[sampler(0)]], sampler plain [[sampler(1)]]) {
        float4 a = s.invViewProj * float4(in.ndc, 0.0f, 1.0f), b = s.invViewProj * float4(in.ndc, 1.0f, 1.0f);
        float3 start = a.xyz / a.w, dir = normalize(b.xyz / b.w - start);
        float4 nearest = s.invViewProj * float4(0.0f, 0.0f, 0.0f, 1.0f), farthest = s.invViewProj * float4(0.0f, 0.0f, 1.0f, 1.0f);
        float3 ahead = normalize(farthest.xyz / farthest.w - nearest.xyz / nearest.w);
        float3 color = stageSky(s, dir, panorama) + nightStars(dir, ahead, s.dome.z, s.dome.w, uint(s.dome.y));
        float drop = s.ground.w - start.y;
        // Work out the derivatives before branching.
        float along = drop / (abs(dir.y) > 1e-4f ? dir.y : -1e-4f);
        float3 point = start + dir * along;
        float2 place = point.xz + s.cameraWorld.xz, width = fwidth(place);
        if (dir.y < -1e-4f && drop < 0.0f) {
            float reach = length(point.xz - s.center.xz) / max(s.center.w, 0.5f);
            float3 level = stageSky(s, normalize(float3(dir.x, 0.0f, dir.z)), panorama);
            float3 floorColor = s.ground.rgb * mix(1.0f, 1.6f * exp(-0.22f * reach * reach), s.zenith.w);
            float3 shadow = stageShadow(s, point, in.position.xy, shadowMap, clearLight, clearDepth, compare, plain);
            floorColor *= mix(s.shadowTint.rgb, float3(1.0f), shadow);
            float glance = pow(1.0f - saturate(-dir.y), 5.0f);
            floorColor = mix(floorColor, stageSky(s, float3(dir.x, -dir.y, dir.z), panorama), s.horizon.w * glance);
            float lines = max(stageLine(place, width, 1.0f) * 0.5f, stageLine(place, width, 5.0f));
            floorColor = mix(floorColor, s.gridColor.rgb, lines * s.shadowTint.w * exp(-0.10f * reach * reach));
            // The ground runs into the background, so there is no edge to see.
            color = mix(floorColor, level, smoothstep(3.0f, 14.0f, reach));
        } else if (s.ground.w > 0.0f && drop > 0.0f) {
            // Seen from under the ground: a dark sheet of glass with the grid on it overhead, and dusk below.
            if (dir.y > 1e-4f) {
                float reach = length(point.xz - s.center.xz) / max(s.center.w, 0.5f);
                float lines = max(stageLine(place, width, 1.0f) * 0.5f, stageLine(place, width, 5.0f));
                float3 sheet = mix(color, s.ground.rgb * 0.25f, 0.80f);
                sheet = mix(sheet, s.ground.rgb * 1.3f, saturate(lines * s.shadowTint.w * 2.0f) * exp(-0.06f * reach * reach));
                color = mix(sheet, s.horizon.rgb * 0.20f, smoothstep(3.0f, 14.0f, reach));
            } else {
                color = s.horizon.rgb * mix(0.20f, 0.06f, smoothstep(0.0f, 0.7f, -dir.y));
            }
        }
        // Slow gradients would show bands on an 8-bit screen.
        color *= 1.0f + (stageNoise(in.position.xy + 17.0f) - 0.5f) * 0.02f;
        return float4(max(color, 0.0f), 1.0f);
    }
    """
}
