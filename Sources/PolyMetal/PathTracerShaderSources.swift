// Auto-synced from Sources/PolyMetal/Shaders/MacPolyPathTracer.metal
import Foundation

public enum PathTracerShaderSources {
    public static let pathTracerMSL: String = #"""
#include <metal_stdlib>
#include <metal_raytracing>
using namespace metal;
using namespace metal::raytracing;

// ============================================================================
// MacPoly V1.4 Hardware Ray-Traced Path Tracer & À-Trous Wavelet Denoiser (MSL 3.1)
// Shared canonical source for MetalPathTracer and progressive viewport mode.
// ============================================================================

constant float kPTPi = 3.14159265358979323846f;
constant float kPTInvPi = 0.31830988618379067154f;
constant float kPTFireflyMax = 25.0f;

// Packed vertex (32 bytes, 16-byte aligned)
struct PTVertex {
    float4 positionAndU; // xyz = local position, w = uv.x
    float4 normalAndV;   // xyz = local normal,   w = uv.y
};

// Per-(instance, submesh) metadata (20 bytes)
struct PTSubmeshMeta {
    uint vertexOffset;
    uint indexOffset;
    uint materialIndex;
    uint pad0;
    uint lightMask;
    uint overlaps; // Where the marks for surfaces in the same place start, in words from the first record. 0 for none
};

// Per-TLAS-instance metadata (128 bytes)
struct PTInstanceMeta {
    float4x4 modelMatrix;
    float4 normalMatrixCol0;
    float4 normalMatrixCol1;
    float4 normalMatrixCol2;
    uint submeshBaseIndex;
    uint submeshCount;
    uint flags; // bit0 = hasNegativeScale
    uint pad0;
};

// ---- Copies that differ ----
// Copies that share a material each get their own tone, shine and part of the pictures. `copy` is the fixed number of the copy, 0 for none.
// `settings` holds tone and shine in 8 bits each, then whether pictures move. The same text is in both renderers.
struct CopyLook { float3 color; float roughness; float3 slide; };

inline CopyLook copyLook(uint copy, uint settings) {
    CopyLook look = { float3(1.0f), 1.0f, float3(0.0f) };
    if (copy == 0u || settings == 0u) return look;
    uint a = copy * 747796405u + 2891336453u;
    a = ((a >> ((a >> 28u) + 4u)) ^ a) * 277803737u;
    a ^= a >> 22u;
    float3 r = float3((uint3(a) >> uint3(0u, 10u, 20u)) & 1023u) / 511.5f - 1.0f;
    float tone = float(settings & 255u) / 255.0f, shine = float((settings >> 8u) & 255u) / 255.0f;
    look.color = exp2(0.9f * tone * r.x) * float3(1.0f + 0.10f * tone * r.y, 1.0f, 1.0f - 0.10f * tone * r.y);
    look.roughness = exp2(1.2f * shine * r.z);
    if ((settings & 65536u) != 0u) {
        uint b = (a ^ 0x9E3779B9u) * 2654435769u;
        b ^= b >> 15u;
        look.slide = float3((uint3(b) >> uint3(0u, 10u, 20u)) & 1023u) / 1024.0f;
    }
    return look;
}

constant float kCopySlide = 16.0f; // Pictures of a real size, and patterns, move by up to this many pictures. They never look the same twice
// ---- End of copies that differ ----

// The spare fourth lane of the matrix holds the fixed number of the copy.
inline CopyLook ptCopyLook(thread const PTInstanceMeta& inst, uint settings) { return copyLook(uint(inst.modelMatrix[0].w), settings); }

// RGB occupies the spare fourth lane of each normal column, alpha the padding word.
inline float4 ptInstanceColor(thread const PTInstanceMeta& inst, uint settings) {
    return float4(inst.normalMatrixCol0.w, inst.normalMatrixCol1.w, inst.normalMatrixCol2.w, as_type<float>(inst.pad0))
        * float4(ptCopyLook(inst, settings).color, 1.0f);
}
inline CopyLook ptCopyLook(device const PTInstanceMeta& inst, uint settings) { return copyLook(uint(inst.modelMatrix[0].w), settings); }
inline float4 ptInstanceColor(device const PTInstanceMeta& inst, uint settings) {
    return float4(inst.normalMatrixCol0.w, inst.normalMatrixCol1.w, inst.normalMatrixCol2.w, as_type<float>(inst.pad0))
        * float4(ptCopyLook(inst, settings).color, 1.0f);
}

// Shared SurfaceMapUniforms layout. All images share one repeating sampler here,
// so binding.y says how an ordinary image goes on past its edges.
// UDIM coordinates are validated per axis before calculating a tile number.
struct SurfaceMapUniforms {
    uint4 base, normal, combined, emission, occlusion, light;
    float4 closure;
    float4 skin; // xyz diffusion lengths (m), abs(w)-1 normal detail. Negative w enables the packed red mask.
    uint4 pointColor; // x = offset of the corner colors, two entries each
    uint4 drawn;      // x = one more than the index of an anime record, or 0; y = offset of the painted line weights; z = how copies differ, or 0; w = free
};

inline float4 pointColorAt(uint4 binding, uint vid, device const float2* coordinates) {
    if (binding.x >= 0xfffffffeu) return float4(1.0f);
    return float4(coordinates[binding.x + 2u * vid], coordinates[binding.x + 2u * vid + 1u]);
}

inline float2 mapUV(uint4 binding, uint vid, float2 fallback, device const float2* coordinates) {
    return binding.x < 0xfffffffeu ? coordinates[binding.x + vid] : fallback;
}

// MARK: Soft edges
// Rounds hard edges in the light and leaves the shape alone. Near an edge the surface turns toward its neighbor, and at the edge both
// sides have turned half way, so they meet without a step. HardEdges.soften does the same for baked normal maps.
struct SoftEdge { float3 from, to, first, last; float reach; };

inline float3 softUnfold(uint packed) {
    float2 p = float2(as_type<int2>(uint2(packed << 16u, packed)) >> 16) / 32767.0f;
    float3 n = float3(p, 1.0f - abs(p.x) - abs(p.y));
    if (n.z < 0.0f) n.xy = (1.0f - abs(n.yx)) * select(float2(-1.0f), float2(1.0f), n.xy >= 0.0f);
    return normalize(n);
}

inline SoftEdge softEdge(uint start, device const uint2* tiles) {
    device const uint2* r = tiles + start;
    return { as_type<float3>(uint3(r[0], r[1].x)), as_type<float3>(uint3(r[1].y, r[2])), softUnfold(r[3].x), softUnfold(r[3].y), as_type<float>(r[4].x) };
}

// `n` and the result are in the world, `at` and the edges in the space of the mesh. `pixel` is the size of a pixel on the surface in
// meters. A rounding narrower than that gets as wide as a pixel and as much weaker, so that it never sparkles.
inline float3 softEdges(float3 n, float3 at, float3 scale, float3x3 normals, uint start, uint count, float width, float pixel,
                        device const uint2* tiles) {
    float3 turn = float3(0.0f);
    const float least = min(scale.x, min(scale.y, scale.z));
    for (uint i = 0u; i < min(count, 24u); ++i) {
        SoftEdge e = softEdge(start + i * 5u, tiles);
        // The middle of a small facet stays flat.
        float radius = min(width, 0.25f * e.reach * least), wide = max(max(radius, 0.75f * pixel), 1e-9f);
        float3 along = (e.to - e.from) * scale, away = (at - e.from) * scale;
        float t = saturate(dot(away, along) / max(dot(along, along), 1e-20f));
        float near = 1.0f - length(away - along * t) / wide;
        if (near <= 0.0f) continue;
        float3 other = normalize(normals * mix(e.first, e.last, t));
        // A blade keeps some of its bite: the sharper an edge, the less of it turns. Two pieces of one long edge count once.
        float weight = 1.0f + 0.6f * min(dot(n, other), 0.0f);
        turn += other * max(0.0f, near * weight * radius / wide - dot(turn, other));
    }
    return normalize(n + turn);
}

inline float wrapAxis(float at, uint way, float size) {
    if (way == 0u) return at;
    if (way == 2u) { at -= 2.0f * floor(at * 0.5f); at = at > 1.0f ? 2.0f - at : at; }
    return clamp(at, 0.5f / size, 1.0f - 0.5f / size);
}

inline float4 sampleSurfaceMap(texture2d_array<float> image, sampler state, float2 uv,
                               uint4 binding, device const uint2* tiles) {
    uint slice = binding.w;
    if (binding.z != 0u) {
        if (!(uv.x >= 0 && uv.x < 10 && uv.y >= 0 && uv.y < 100)) return float4(1, 0, 1, 1);
        uint tile = 1001u + uint(uv.x) + uint(uv.y) * 10u;
        uint a = binding.y, b = binding.y + binding.z;
        while (a < b) {
            uint m = (a + b) / 2u;
            uint2 entry = tiles[m];
            if (entry.x < tile) a = m + 1u;
            else if (entry.x > tile) b = m;
            else { slice = entry.y; break; }
        }
        float2 border = 0.5f / float2(image.get_width(), image.get_height());
        uv = clamp(fract(uv), border, 1.0f - border);
    } else if (binding.y != 0u) {
        float2 size = float2(image.get_width(), image.get_height());
        uv = float2(wrapAxis(uv.x, binding.y & 3u, size.x), wrapAxis(uv.y, (binding.y >> 2u) & 3u, size.y));
        if ((binding.y & 16u) != 0u) uv = (floor(uv * size) + 0.5f) / size;
    }
    if (binding.x == 0xfffffffeu || slice == 0xffffffffu) return float4(1, 0, 1, 1);
    return image.sample(state, uv, slice, level(0.0f));
}

// MARK: Anime look
// Clean tones in place of soft light. This part is the same, word for word, in the shaders of the working view and of final
// pictures. The record sits in the tile table and drawn.x holds its index plus one, so other materials never come here.
struct AnimeLook {
    uint tones, shine;   // shine: 0 none, 1 spot, 2 band, 3 metal
    bool borders, illustrated, behind;   // behind: the bright edge belongs to a light behind the figure
    uint material;       // tells equal materials on different objects from other ones
    float3 shadow, accent;
    float ownHue;        // how far shadows deepen the color they fall on
    float frame;         // how firmly lines hold where something lies on this surface or hangs over it
    float glow;          // light beyond the painted color
    float innerTint;     // how far inner lines take the color of their surface
    float speckle, speckleSize, lamps, bounce, contact, contactSize, wear, wearSize;
    float shadowEdge, accentEdge, softness, received, shineStrength, shineSize, rim, rimWidth, calm, paper, line, inner, folds, fade, gradient, foldShade, foldSize;
    float3 ink, center, extent;
};

inline AnimeLook animeLook(uint index, device const uint2* tiles) {
    device const uint2* r = tiles + (index - 1u);
    AnimeLook a;
    a.tones = r[0].x & 0xFu;
    a.shine = (r[0].x >> 4u) & 0x7u;
    a.illustrated = (r[0].x & 0x80u) != 0u;
    a.borders = (r[0].x & 0x100u) != 0u;
    a.innerTint = float((r[0].x >> 16u) & 0xFFu) / 255.0f;
    a.frame = float((r[0].x >> 9u) & 0x7Fu) / 127.0f;
    a.glow = float(r[0].x >> 24u) * (4.0f / 255.0f);
    a.material = r[0].y;
    a.shadow = float3(as_type<float>(r[1].x), as_type<float>(r[1].y), as_type<float>(r[2].x));
    a.accent = float3(as_type<float>(r[2].y), as_type<float>(r[3].x), as_type<float>(r[3].y));
    a.shadowEdge = as_type<float>(r[4].x);
    a.accentEdge = as_type<float>(r[4].y);
    a.softness = as_type<float>(r[5].x);
    a.received = as_type<float>(r[5].y);
    a.shineStrength = as_type<float>(r[6].x);
    a.shineSize = as_type<float>(r[6].y);
    a.rim = as_type<float>(r[7].x);
    a.rimWidth = as_type<float>(r[7].y);
    a.calm = as_type<float>(r[8].x);
    a.paper = as_type<float>(r[8].y);
    a.line = as_type<float>(r[9].x);
    a.inner = as_type<float>(r[9].y);
    a.folds = as_type<float>(r[10].x);
    a.ink = float3(as_type<float>(r[10].y), as_type<float>(r[11].x), as_type<float>(r[11].y));
    a.center = float3(as_type<float>(r[12].x), as_type<float>(r[12].y), as_type<float>(r[13].x));
    a.extent = max(float3(as_type<float>(r[13].y), as_type<float>(r[14].x), as_type<float>(r[14].y)), 1e-6f);
    a.fade = as_type<float>(r[15].x);
    a.gradient = as_type<float>(r[15].y);
    a.foldShade = as_type<float>(r[16].x);
    a.foldSize = as_type<float>(r[16].y);
    a.speckle = as_type<float>(r[17].x);
    a.speckleSize = max(as_type<float>(r[17].y), 1e-5f);
    a.lamps = as_type<float>(r[18].x);
    a.bounce = as_type<float>(r[18].y);
    a.contact = as_type<float>(r[19].x);
    a.contactSize = as_type<float>(r[19].y);
    a.wear = as_type<float>(r[20].x);
    a.wearSize = max(as_type<float>(r[20].y), 1e-5f);
    a.ownHue = as_type<float>(r[21].x);
    a.behind = r[21].y != 0u;
    return a;
}

// A shadow tint for one color. With its own hue, blue hair gets a deeper blue and red hair a deeper red.
inline float3 animeTint(float3 tint, float3 color, float own) {
    if (own <= 0.0f) return tint;
    float most = max(color.x, max(color.y, color.z));
    return most > 1e-5f ? tint * pow(clamp(color / most, 0.01f, 1.0f), 0.25f * own) : tint;
}

// Keep the chosen ink and the local color. Pool warmer, denser pigment on the outer edge.
inline float3 animeStroke(AnimeLook a, float3 color, float edge) {
    float outer = smoothstep(0.6f, 0.95f, edge);
    float3 stroke = mix(a.ink, max(color, 0.0f) * animeTint(a.accent, color, a.ownHue), a.innerTint * mix(1.0f, 0.22f, outer));
    if (!a.illustrated) return stroke;
    return stroke * mix(float3(0.82f, 0.60f, 0.65f), float3(0.55f, 0.34f, 0.44f), outer);
}

inline float3 animeUnit(float3 v, float3 other) {
    float square = dot(v, v);
    return square > 1e-16f ? v / sqrt(square) : other;
}

inline float animeStep(float edge, float width, float x) { return smoothstep(edge - width, edge + width, x); }

inline float animeHash(int3 p) {
    uint3 v = uint3(p) * 1664525u + 1013904223u;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    v ^= v >> 16u;
    v.x += v.y * v.z;
    return float(v.x) / 4294967295.0f;
}

inline float animeNoise(float3 at) {   // -1 to 1
    float3 cell = floor(at), f = at - cell;
    f = f * f * (3.0f - 2.0f * f);
    int3 c = int3(cell);
    float a = mix(mix(animeHash(c), animeHash(c + int3(1, 0, 0)), f.x), mix(animeHash(c + int3(0, 1, 0)), animeHash(c + int3(1, 1, 0)), f.x), f.y);
    float b = mix(mix(animeHash(c + int3(0, 0, 1)), animeHash(c + int3(1, 0, 1)), f.x), mix(animeHash(c + int3(0, 1, 1)), animeHash(c + 1), f.x), f.y);
    return mix(a, b, f.z) * 2.0f - 1.0f;
}

// One light draws the shadow shape: the first sun with shadows, or else the strongest light. It is the same for the whole picture,
// so no seam runs through a surface where two lights are equally strong.
template <typename Lights>
inline int animeKey(Lights lights, uint count) {
    int best = -1;
    float most = 0.0f;
    for (uint i = 0u; i < count; ++i) {
        float power = lights[i].colorAndIntensity.w * max(lights[i].colorAndIntensity.x, max(lights[i].colorAndIntensity.y, lights[i].colorAndIntensity.z));
        if (power <= 0.0f) continue;
        bool sun = lights[i].positionAndKind.w < 0.5f;
        if (sun && lights[i].spotParams.z > 0.5f) return int(i);
        if (sun) power += 1e6f;
        if (power > most) { most = power; best = int(i); }
    }
    return best;
}

template <typename Lights>
inline float3 animeToLight(Lights lights, int key, float3 at, float3 V) {
    if (key < 0) return normalize(V + float3(0.35f, 0.8f, 0.0f));
    if (lights[key].positionAndKind.w < 0.5f) return animeUnit(-lights[key].directionAndRange.xyz, float3(0.0f, 1.0f, 0.0f));
    return animeUnit(lights[key].positionAndKind.xyz - at, float3(0.0f, 1.0f, 0.0f));
}

// A calm part takes its light as if it were a smooth egg. `local` is in the object's own space.
inline float3 animeNormal(AnimeLook a, float3 N, float3 local, float3x3 normals) {
    if (a.calm <= 0.0f) return N;
    float3 egg = animeUnit(normals * ((local - a.center) / (a.extent * a.extent)), N);
    return animeUnit(mix(N, egg, a.calm), N);
}

// Shadows from closer than this are left out on a calm part, so that a nose throws none and a fringe still does.
inline float animeReach(AnimeLook a, float3 scale) { return a.calm * 0.16f * min(a.extent.x * scale.x, a.extent.z * scale.z); }

// Flecks as in stone, bark and rough plaster: some darker, some lighter, in patches. They melt away once they are smaller than a pixel.
inline float3 animeSpeckle(AnimeLook a, float3 base, float3 grain, float seen) {
    if (a.speckle <= 0.0f) return base;
    float3 at = grain / a.speckleSize;
    float clear = smoothstep(1.2f, 0.4f, seen / a.speckleSize), broad = smoothstep(1.2f, 0.4f, seen / (a.speckleSize * 9.0f));
    float fine = animeNoise(at) * 0.65f + animeNoise(at * 2.3f + 11.0f) * 0.35f, patch = animeNoise(at / 9.0f + 5.0f);
    float dark = smoothstep(0.12f, 0.34f, fine + 0.18f * patch), light = smoothstep(0.16f, 0.42f, -fine);
    return base * max(1.0f + a.speckle * ((0.35f * light - 0.55f * dark) * clear + 0.22f * patch * broad), 0.05f);
}

// The bright edge belongs to the light that stands behind the figure: its color, its side and, next to the main light, its strength.
// Of several the strongest one makes it. Without one the edge stays as it is.
inline void animeBehind(float3 color, float3 d, float3 V, float power, thread float& most, thread float3& back, thread float3& rim) {
    float peak = max(max(color.x, max(color.y, color.z)), 1e-4f), there = smoothstep(0.1f, 0.6f, -dot(d, V)) * saturate(2.0f * power * peak);
    if (there <= most) return;
    most = there;
    rim = mix(rim, color / peak * clamp(power * peak, 0.6f, 1.8f), there);
    // Straight behind, it shines around the whole outline.
    back = animeUnit(mix(back, animeUnit(d + V * 1.2f, d), there), back);
}

// The bright edge lies where a form turns away from the eye. A floor or the side of a crate has no such place, however flat it is
// seen, so it stays out of it: 0 there, 1 on anything round. The normal turns by `turned` over `along`, in the object's own space.
inline float animeBend(AnimeLook a, float turned, float along) {
    return smoothstep(0.03f, 0.15f, turned * max(a.extent.x, max(a.extent.y, a.extent.z)) / max(along, 1e-12f));
}

// `painted` is the fourth value of a painted color: 1 leaves the light alone, less pulls the edge of the shadow over a place.
// n takes the light, N is the surface. `grain` is a place on the object in meters, `seen` the size of a pixel there, and
// `turn` how much the normal changes from one pixel to the next, or 0 when many samples share a pixel. `bend` is from animeBend.
template <typename Lights, typename Linked>
inline float3 animeSurface(AnimeLook a, float3 base, float3 n, float3 N, float3 V, float3 at, float3 grain, float seen, float turn, float bend,
                           Lights lights, uint count, int key, Linked linked, float cast, float painted) {
    base = animeSpeckle(a, base, grain, seen);
    if (a.tones <= 1u) return base * (1.0f + a.glow);
    float3 L = animeToLight(lights, key, at, V), sun = float3(1.0f), back = animeUnit(float3(-L.x, 0.5f, -L.z) - V * 0.5f, -V), lamps = float3(0.0f), rim = float3(1.0f);
    float power = 1.0f, behind = 0.0f;
    if (key >= 0) {
        float3 c = lights[key].colorAndIntensity.xyz;
        float peak = max(max(c.x, max(c.y, c.z)), 1e-4f);
        sun = mix(float3(1.0f), c / peak, 0.6f);
        power = max(lights[key].colorAndIntensity.w * peak, 1e-4f);
        // A main light that stands behind the figure makes the bright edge itself, in its full color.
        rim = mix(float3(1.0f), sun, 0.5f);
        if (a.behind) animeBehind(c, L, V, 1.0f / peak, behind, back, rim);
    }
    for (uint i = 0u; i < count; ++i) {
        if (int(i) == key || lights[i].colorAndIntensity.w <= 0.0f || !linked(i)) continue;
        float kind = lights[i].positionAndKind.w;
        if (kind < 0.5f) {
            float3 l = animeUnit(-lights[i].directionAndRange.xyz, back);
            if (dot(l, L) < 0.3f && behind <= 0.0f) back = l;
            if (a.behind) animeBehind(lights[i].colorAndIntensity.xyz, l, V, lights[i].colorAndIntensity.w / power, behind, back, rim);
            continue;
        }
        float3 d = lights[i].positionAndKind.xyz - at;
        float far = max(dot(d, d), 1e-3f);
        d /= sqrt(far);
        float reach = lights[i].colorAndIntensity.w / far;
        if (kind > 2.5f) reach *= lights[i].spotParams.x * lights[i].spotParams.y * max(dot(-d, lights[i].directionAndRange.xyz), 0.0f);
        else if (kind > 1.5f) reach *= smoothstep(lights[i].spotParams.y, max(lights[i].spotParams.x, lights[i].spotParams.y + 1e-3f), dot(-d, lights[i].directionAndRange.xyz));
        float3 c = lights[i].colorAndIntensity.xyz;
        float glow = reach * smoothstep(0.0f, 0.12f, dot(n, d));
        if (a.behind) animeBehind(c, d, V, reach / power, behind, back, rim);
        lamps += c / max(max(c.x, max(c.y, c.z)), 1e-4f) * 0.17f * a.lamps * (smoothstep(0.25f, 0.45f, glow) + smoothstep(1.2f, 1.6f, glow));
    }
    float width = max(max(turn, a.softness * 0.6f), 0.003f);
    float grey = a.paper > 0.0f ? animeNoise(grain * 60.0f) * 0.5f * smoothstep(0.012f, 0.004f, seen)
                                + animeNoise(grain * 420.0f) * 0.5f * smoothstep(0.002f, 0.0006f, seen) : 0.0f;
    float h = dot(n, L) + 0.06f * a.paper * grey + 2.0f * (saturate(painted) - 1.0f);
    float shade = mix(1.0f, smoothstep(0.35f, 0.65f, cast), a.received);
    float lit = animeStep(a.shadowEdge, width, h) * shade;
    float deep = a.tones >= 3u ? animeStep(a.accentEdge, width, h) : 1.0f;
    // Color pools at the edge of a wash. Anchor strokes on the surface and fade the two
    // frequencies independently as the footprint approaches the width of a brush mark.
    float brush = 0.0f;
    if (a.illustrated) {
        float3 stroke = grain * (a.shine == 2u ? float3(300, 54, 236) : float3(64, 152, 96));
        brush = animeNoise(stroke * 0.25f) * (1.0f - smoothstep(0.004f, 0.018f, seen)) * 0.55f
              + animeNoise(stroke + 13.0f) * (1.0f - smoothstep(0.001f, 0.005f, seen)) * 0.45f;
        brush *= 1.0f - 0.75f * a.calm;
        float sweep = h + 0.065f * brush;
        float spread = max(width, 0.42f + 0.20f * a.softness);
        lit = mix(lit, animeStep(a.shadowEdge, spread, sweep) * shade, 0.72f);
        if (a.tones >= 3u) deep = mix(deep, animeStep(a.accentEdge, spread, sweep), 0.68f);
    }
    float3 c = base * (mix(animeTint(mix(a.accent, a.shadow, deep), base, a.ownHue), sun, lit) + lamps);
    // A quiet gradient inside each tone: brighter toward the light, darker below and where the shape turns away.
    float inside = mix(mix(0.80f, 1.10f, smoothstep(-1.0f, a.shadowEdge, h)), mix(0.86f, 1.05f, smoothstep(a.shadowEdge, 0.9f, h)), lit);
    inside *= mix(0.90f, 1.03f, 0.5f + 0.5f * n.y) * mix(1.0f, 0.88f, pow(1.0f - saturate(dot(n, V)), 2.0f));
    c *= mix(1.0f, inside, a.gradient);
    // Light thrown back by the ground warms the shadow side from below.
    c += base * float3(0.34f, 0.17f, 0.10f) * a.bounce * smoothstep(0.55f, -0.75f, n.y) * (1.0f - 0.75f * lit);
    if (a.illustrated) {
        float pool = 1.0f - smoothstep(0.0f, 0.32f + width, abs(h - a.shadowEdge + 0.14f + brush * 0.04f));
        float3 wash = mix(float3(0.81f, 0.74f, 0.95f), float3(1.06f, 1.015f, 0.98f), lit);
        wash *= 1.0f - pool * float3(0.035f, 0.12f, 0.105f) + brush * 0.11f;
        // Increase chroma without subtracting light from channels already close to black.
        float peak = max(max(c.r, c.g), max(c.b, 0.00001f));
        c *= mix(wash * (0.91f + 0.11f * saturate(c / peak)), float3(1.0f), 0.52f * a.calm);
        if (a.shine != 0u) a.shineStrength *= 0.64f + 0.52f * smoothstep(-0.35f, 0.28f, brush);
    }
    if (a.shine == 1u) {
        float nh = dot(N, animeUnit(L + V, N)), edge = 1.0f - 0.22f * a.shineSize * a.shineSize - 0.003f;
        float w = max(turn * 0.6f, 0.002f + 0.1f * a.softness);
        c += base * 0.9f * lit * a.shineStrength * animeStep(1.0f - (1.0f - edge) * 2.4f, w, nh);
        c += (base * 1.8f + 0.03f) * lit * a.shineStrength * animeStep(edge, w, nh);
    } else if (a.shine == 2u) {
        // Where the light from above slides over a round head. It moves with the view, as shine does.
        float3 up = animeUnit(L * 0.5f + V * 0.35f + float3(0.0f, 0.9f, 0.0f), float3(0.0f, 1.0f, 0.0f));
        float ring = abs(dot(n, up) - 0.80f), w = max(turn * 0.7f, 0.004f + 0.1f * a.softness);
        c += (base * 0.75f + 0.12f) * mix(0.25f, 1.0f, lit) * a.shineStrength * (1.0f - animeStep(0.02f + 0.13f * a.shineSize, w, ring));
    } else if (a.shine == 3u) {
        float3 R = reflect(-V, N);
        float m = R.y * 0.75f + dot(R, L) * 0.45f, w = max(turn * 1.6f, 0.006f + 0.2f * a.softness), open = mix(0.35f, 1.0f, shade);
        // As polished brass is drawn: a warm floor, a dark band at the horizon, a middle tone, the bright color and one hard glint.
        float3 steel = mix(base * a.shadow * float3(0.95f, 0.75f, 0.62f), base * a.accent, animeStep(-0.62f, w * 2.0f, m));
        steel = mix(steel, base * a.shadow, animeStep(-0.12f, w, m));
        steel = mix(steel, base * mix(0.86f, 1.16f, smoothstep(0.22f, 0.75f, m)) * sun, animeStep(0.22f, w, m) * open);
        steel = mix(steel, mix(base, float3(1.0f, 0.97f, 0.88f), 0.85f), animeStep(1.02f - 0.8f * a.shineSize, w * 0.5f, m) * open);
        c = mix(c, steel, a.shineStrength);
    }
    if (a.illustrated && a.shine != 0u) {
        // A broken strip along the band of hair, a small glint on leather or metal.
        float3 H = animeUnit(L + V, V);
        float glint = dot(N, H);
        if (a.shine == 2u) {
            float3 band = animeUnit(L * 0.5f + V * 0.35f + float3(0.0f, 0.9f, 0.0f), H);
            glint = 1.0f - abs(dot(n, band) - 0.82f + 0.035f * brush);
        }
        float edge = 0.992f - 0.055f * a.shineSize, spread = max(0.011f, turn * 0.65f);
        float mark = animeStep(edge, spread, glint) * smoothstep(-0.24f, 0.32f, brush + 0.06f);
        c += float3(1.0f, 0.81f, 0.56f) * mark * lit * a.shineStrength * (a.shine == 2u ? 1.30f : 0.43f);
    }
    if (a.rim > 0.0f && bend > 0.0f) {
        float edge = 1.0f - max(dot(N, V), 0.0f), w = max(turn, 0.01f + 0.1f * a.softness);
        // Light from behind glances off any cloth in its own color, so little of the surface's own stays in it. It also wraps
        // further around the form.
        c += mix(base * 0.8f + 0.06f, base * 0.5f + 0.9f, behind) * rim * a.rim * animeStep(0.90f - 0.45f * a.rimWidth - 0.2f * behind, w, edge) * smoothstep(0.05f, 0.2f, dot(N, back)) * bend;
    }
    return max(c * (1.0f + 0.20f * a.paper * grey), 0.0f) * (1.0f + a.glow);
}

// MARK: Real size
// A material with a real size is laid over the object in meters, from the three
// sides, instead of along its UV map. The record sits in the tile table and
// closure.w holds its index plus one, so ordinary materials never come here.
struct RealSize {
    float meters, height;
    uint way, count, along, flags;   // way: 0 tile, 1 blend, 2 lanes, 3 courses
    float3 extent;
    float unwrapped, turn;
};

struct RealSurface {
    float4 color;
    float3 packed;
    float3 slope;    // how the relief leans, along the surface
    float spread;    // relief too small to see at this distance
    float3 across;   // across brushed lines and threads, where shine spreads widest
};

constant uint kRealGrain = 1u, kRealUnwrapped = 2u, kRealCovered = 4u, kRealPackedAO = 8u;

inline RealSize realSize(float4 closure, device const uint2* tiles) {
    device const uint2* r = tiles + (uint(closure.w) - 1u);
    RealSize s;
    s.meters = as_type<float>(r[0].x);
    s.way = r[0].y & 0xFu;
    s.flags = (r[0].y >> 4u) & 0xFu;
    s.count = max((r[0].y >> 8u) & 0xFFFu, 1u);
    s.along = max(r[0].y >> 20u, 1u);
    s.extent = float3(as_type<float>(r[1].x), as_type<float>(r[1].y), as_type<float>(r[2].x));
    s.unwrapped = as_type<float>(r[2].y);
    s.turn = as_type<float>(r[3].x);
    s.height = as_type<float>(r[3].y);
    return s;
}

inline uint3 realHash(int2 cell) {
    uint3 v = uint3(uint(cell.x), uint(cell.y), 0x9E3779B9u);
    v = v * 1664525u + 1013904223u;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    v ^= v >> 16u;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    return v;
}

inline float realNoise(float2 p) {
    float2 cell = floor(p), f = p - cell;
    f = f * f * (3.0f - 2.0f * f);
    int2 c = int2(cell);
    float4 h = float4(realHash(c).x, realHash(c + int2(1, 0)).x, realHash(c + int2(0, 1)).x, realHash(c + 1).x) / 4294967295.0f;
    return mix(mix(h.x, h.y, f.x), mix(h.z, h.w, f.x), f.y) * 2.0f - 1.0f;
}

// Up to three places in the picture whose mix stands for one place on the
// wall, so that no knot, stain or stone comes back at a regular distance.
inline int realPlaces(RealSize s, float2 p, thread float2* places, thread float* weights,
                      thread float& joint) {
    joint = 1e9f;
    places[0] = p;
    weights[0] = 1.0f;
    if (s.way == 1u) {
        float2 g = p * 2.6f;
        float2 skew = float2(g.x - 0.57735027f * g.y, 1.15470054f * g.y);
        float2 base = floor(skew);
        float3 b = float3(skew - base, 0.0f);
        b.z = 1.0f - b.x - b.y;
        bool up = b.z > 0.0f;
        int2 c = int2(base);
        int2 cells[3] = { up ? c : c + 1, up ? c + int2(0, 1) : c + int2(1, 0), up ? c + int2(1, 0) : c + int2(0, 1) };
        float3 w = up ? float3(b.z, b.y, b.x) : float3(-b.z, 1.0f - b.y, 1.0f - b.x);
        w = pow(max(w, 0.0f), 6.0f);
        w /= w.x + w.y + w.z;
        for (int i = 0; i < 3; ++i) {
            places[i] = p + float2(realHash(cells[i]).xy) / 4294967295.0f;
            weights[i] = w[i];
        }
        return 3;
    }
    if (s.way == 2u) {
        float lane = floor(p.x * float(s.count));
        // Each lane is a row of boards, end to end. Every board comes from another place.
        float along = p.y + float(realHash(int2(int(lane), 71)).y) / 4294967295.0f;
        float board = floor(along);
        uint3 h = realHash(int2(int(lane), int(board) + 4099));
        joint = min(along - board, board + 1.0f - along) * s.height;
        places[0] = float2((p.x * float(s.count) - lane + float(h.x % s.count)) / float(s.count),
                           along + float(h.y) / 4294967295.0f);
    } else if (s.way == 3u) {
        // Every second course is shifted by half a brick, so a course only
        // trades places with one of the same kind.
        float row = floor(p.y * float(s.count));
        uint3 h = realHash(int2(int(row), 72));
        uint odd = uint(int(row)) & 1u;
        uint source = s.count > 1u ? (h.x % (s.count / 2u)) * 2u + odd : 0u;
        places[0] = float2(p.x + float(h.y % s.along) / float(s.along),
                           (p.y * float(s.count) - row + float(source)) / float(s.count));
    }
    return 1;
}

// pick < 0 mixes every place, as the live view does. The path tracer passes a
// random number and reads a single place, which averages to the same picture.
inline RealSurface realSurface(RealSize s, SurfaceMapUniforms maps,
                               texture2d_array<float> colorImage, texture2d_array<float> packedImage,
                               texture2d_array<float> normalImage,
                               float3 p, float3 px, float3 py, float3 n, float3x3 frame, float3 scale,
                               float2 uv, float2 ux, float2 uy, float3 uvT, float3 uvB, float pick) {
    constexpr sampler image(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(8));
    RealSurface out;
    out.color = float4(0.0f);
    out.packed = float3(0.0f);
    out.slope = float3(0.0f);
    out.spread = 0.0f;
    out.across = float3(0.0f);
    float3 sides = float3(1.0f, 0.0f, 0.0f);
    bool unwrapped = (s.flags & kRealUnwrapped) != 0u;
    if (!unwrapped) {
        sides = pow(abs(n), 8.0f);
        sides /= max(sides.x + sides.y + sides.z, 1e-12f);
        sides = max(sides - 0.08f, 0.0f);
        sides /= max(sides.x + sides.y + sides.z, 1e-12f);
        if (pick >= 0.0f) {
            // Reuse what is left of the random number for the next choice.
            if (pick < sides.x) { pick /= sides.x; sides = float3(1, 0, 0); }
            else if (pick < sides.x + sides.y) { pick = (pick - sides.x) / sides.y; sides = float3(0, 1, 0); }
            else { pick = (pick - sides.x - sides.y) / max(sides.z, 1e-6f); sides = float3(0, 0, 1); }
        }
    }
    float cosT = cos(s.turn), sinT = sin(s.turn);
    float3 size = s.extent * scale;
    float3 normalSum = float3(0.0f);
    for (int side = 0; side < 3; ++side) {
        float share = sides[side];
        if (share <= 0.0f) continue;
        float2 q, dx, dy;
        float3 T, B;
        if (unwrapped) {
            q = uv * s.unwrapped; dx = ux * s.unwrapped; dy = uy * s.unwrapped;
            T = uvT; B = uvB;
        } else {
            // Down the picture is down the wall. On top, it is toward the front.
            int a = side == 0 ? 2 : 0, b = side == 1 ? 2 : 1;
            float down = side == 1 ? 1.0f : -1.0f;
            q = float2(p[a], p[b] * down); dx = float2(px[a], px[b] * down); dy = float2(py[a], py[b] * down);
            T = frame[a]; B = frame[b] * down;
            if ((s.flags & kRealGrain) != 0u && size[a] > size[b] * 1.05f) {
                q = float2(q.y, -q.x); dx = float2(dx.y, -dx.x); dy = float2(dy.y, -dy.x);
                float3 old = T; T = B; B = -old;
            }
            q += float(side) * float2(3.17f, 7.31f);
        }
        float2x2 turn = float2x2(float2(cosT, -sinT), float2(sinT, cosT));
        q = turn * q; dx = turn * dx; dy = turn * dy;
        float3 oldT = T;
        T = oldT * cosT + B * sinT;
        B = B * cosT - oldT * sinT;

        float2 places[3];
        float weights[3];
        float joint;
        float2 tileSize = float2(s.meters, s.height);
        int number = realPlaces(s, q / tileSize, places, weights, joint);
        if (pick >= 0.0f && number > 1) {
            int chosen = pick < weights[0] ? 0 : pick < weights[0] + weights[1] ? 1 : 2;
            places[0] = places[chosen];
            weights[0] = 1.0f;
            number = 1;
        }
        float2 gx = dx / tileSize, gy = dy / tileSize;
        float2 lean = float2(0.0f);
        for (int i = 0; i < number; ++i) {
            float w = weights[i] * share;
            if (w < 0.004f) continue;
            if (maps.base.w != 0xffffffffu)
                out.color += w * colorImage.sample(image, places[i], maps.base.w, gradient2d(gx, gy));
            if (maps.combined.w != 0xffffffffu)
                out.packed += w * packedImage.sample(image, places[i], maps.combined.w, gradient2d(gx, gy)).rgb;
            if (maps.normal.w != 0xffffffffu) {
                float3 t = normalImage.sample(image, places[i], maps.normal.w, gradient2d(gx, gy)).xyz * 2.0f - 1.0f;
                out.spread += w * max(0.98f - length(t), 0.0f);
                lean += w * t.xy / max(t.z, 0.2f);
            }
            normalSum.x += w;
        }

        // Closer than the picture has pixels, fine pores or fibers take over.
        float seen = max(length(dx), length(dy));
        float texel = s.meters / float(max(colorImage.get_width(), 1u));
        float close = saturate(log2(texel / max(seen, 1e-9f)) * 0.5f);
        if (close > 0.0f) {
            float2 fine = q / (texel * 1.7f);
            if ((s.flags & kRealGrain) != 0u) fine.y *= 0.08f;
            float2 e = float2(0.0f);
            float tone = 0.0f, size2 = 1.0f, power = 1.0f;
            for (int octave = 0; octave < 3; ++octave) {
                float2 at = fine * size2;
                float h = realNoise(at);
                e += power * (float2(realNoise(at + float2(0.35f, 0.0f)), realNoise(at + float2(0.0f, 0.35f))) - h);
                tone += power * h;
                size2 *= 2.17f; power *= 0.6f;
            }
            if ((s.flags & kRealGrain) != 0u) e.y *= 0.08f;
            float strength = close * saturate(out.packed.g / max(normalSum.x, 1e-4f));
            lean -= share * e * 0.22f * strength;
            out.color.rgb *= 1.0f + tone * 0.07f * strength;
            out.packed.g *= 1.0f + tone * 0.06f * close;
        }
        if (joint < 0.1f) {
            float width = 0.0011f, gap = (1.0f - smoothstep(0.0f, max(width, seen), joint)) * min(1.0f, width / max(seen, 1e-9f));
            out.color.rgb *= 1.0f - 0.7f * gap * share;
            out.packed.r *= 1.0f - 0.6f * gap * share;
        }
        // Slow changes over half a meter and more keep a large wall alive.
        float slow = realNoise(q * 1.3f + 11.0f) * 0.6f + realNoise(q * 3.1f + 5.0f) * 0.4f;
        out.color.rgb *= 1.0f + 0.05f * slow * share;
        out.packed.g *= 1.0f + 0.05f * slow * share;
        out.slope += T * lean.x + B * lean.y;
        out.across += B * share;
    }
    float total = max(normalSum.x, 1e-4f);
    out.color = maps.base.w != 0xffffffffu ? max(out.color / total, 0.0f) : float4(1.0f);
    out.packed = maps.combined.w != 0xffffffffu ? saturate(out.packed / total) : float3(1.0f);
    out.slope /= total;
    out.spread /= total;
    return out;
}

// Dust, dirt, marks, water and bare edges that lie over the pattern. `tint` holds their color, already multiplied
// by its strength, and in w one minus half their metal. `film` holds roughness, its strength and the color's strength.
struct RealCover { float4 tint; float3 film; };

inline void realCoverRelief(thread RealSurface& r, RealCover c) {
    float filled = 1.0f - 0.7f * c.film.g;
    r.slope *= filled;
    r.spread *= filled * filled;
}

inline void realCoverLook(RealCover c, thread float3& color, thread float& roughness, thread float& metal) {
    color = color * (1.0f - c.film.b) + c.tint.rgb;
    roughness = saturate(roughness * (1.0f - c.film.g) + c.film.r);
    metal = saturate(metal * (1.0f - c.film.b) + 2.0f * (1.0f - c.tint.w));
}

inline float3 realNormal(RealSurface r, float3 N, float amount) {
    float3 lean = (r.slope - N * dot(r.slope, N)) * amount;
    return normalize(N + lean);
}

// Relief that has shrunk below a pixel still scatters light, so it moves into
// the roughness instead of turning distant metal and stone into a mirror.
inline float realRoughness(RealSurface r, float roughness, float amount) {
    float a = roughness * roughness;
    return min(sqrt(sqrt(a * a + 2.0f * r.spread * amount * amount)), 1.0f);
}

inline float surfaceDistribution(float3 normal, float3 tangent, float3 bitangent,
                                 float3 halfVector, float roughness, float anisotropy) {
    float stretch = sqrt(max(0.1f, 1.0f - 0.9f * saturate(anisotropy)));
    float ax = max(0.0025f, roughness * roughness / stretch);
    float ay = max(0.0025f, roughness * roughness * stretch);
    float3 projected = float3(dot(tangent, halfVector) / ax, dot(bitangent, halfVector) / ay,
                              dot(normal, halfVector));
    float squared = max(dot(projected, projected), 1e-6f);
    return 1.0f / (M_PI_F * ax * ay * squared * squared);
}

constant uint kPTBlend = 1u << 2;
constant uint kPTRayPortal = 1u << 3;
constant uint kPTOpenSurface = 1u << 4; // Has no inside, like a petal or a single pane
constant uint kPTMaxPortalCrossings = 8u;
// Light inside a clear object may go on this far past the chosen number of bounces. Cut short, thick glass and water turn black.
constant uint kPTMaxClearBounces = 16u;
constant uint kPTMaxSheets = 64u; // See-through sheets, such as leaves or layers of a flame, on one straight line. The last one counts as solid
struct PTMaterial {
    float4 baseColor;                // rgb = linear base color, a = alpha
    float4 emissiveAndCutoff;        // rgb = linear emissive, w = alphaCutoff
    float4 pbrParams;                // x = metallic, y = roughness, z = occlusionStrength, w = normalScale
    float4 coatTransParams;          // x = clearcoatFactor, y = clearcoatRoughness, z = transmissionFactor, w = ior
    float4 sheenParams;              // rgb = sheenColor, w = sheenRoughness
    float4 subsurfaceColorAndFactor; // V4.1 rgb = linear SSS tint, w = subsurfaceFactor [0..1]
    int    baseColorTexIndex;        // -1 = untextured, >= 0 = slice in baseColorArray
    int    normalTexIndex;           // -1 = untextured, >= 0 = slice in normalArray
    int    metallicRoughnessTexIndex;// -1 = untextured, >= 0 = slice in metallicRoughnessArray
    int    emissiveTexIndex;         // -1 = untextured, >= 0 = slice in emissiveArray
    uint   materialFlags;            // bit0 = doubleSided, bit1 = alphaMask
    float  dispersion;               // V3.1 spectral optical dispersion strength [0..1]
    float  iridescenceFactor;        // V3.4 physical thin-film iridescence strength [0..1]
    float  iridescenceThicknessNM;   // V3.4 thin-film thickness in nanometers [100..1200]
    SurfaceMapUniforms maps;
    float4 edgeTint;
};

// Matches LightUniform in ShaderTypes.swift (64 bytes)
struct PTLightUniform {
    float4 positionAndKind;   // xyz = camera-relative pos, w = kind (0=dir, 1=point, 2=spot, 3=area)
    float4 directionAndRange; // xyz = normalized world travel dir, w = range (<= 0 infinite)
    float4 colorAndIntensity; // rgb = linear color, w = intensity
    float4 spotParams;        // spot: (innerCos, outerCos, castsShadows, 0); area: (width, height, castsShadows, rollRad)
};

// Path tracer frame uniforms (16-byte aligned)
struct PTFrameUniforms {
    float4x4 invViewProjMatrix;
    float4x4 nextInvViewProjMatrix;
    float4x4 viewProjMatrix;
    float4 camRightAndLensRadius;  // xyz = camRight, w = lensRadius (meters)
    float4 camUpAndFocusDistance;  // xyz = camUp,    w = focusDistance (meters)
    float4 camForwardAndOrthoFlag; // xyz = camForward, w = isOrthographic (0/1)
    float4 backgroundAndAlpha;     // rgb = linear bg color, w = transparentBackground (0/1)
    float4 hdriParams;             // x = rotationRadians, y = hdriVisibleInBackground (0, or 1 + number of its stars), z = ambientIntensity, w = exposureLinear
    float4 shutterParams;          // x = motionBlurShutter [0..1], y = whole surroundings in one picture (0/1), z = eye offset, w = convergence distance (meters)
    float4 fogColorAndDensity;     // rgb = linear atmospheric fog color, w = extinction density (m^-1)
    float4 fogHeightParams;        // x = heightFalloff, y = camera-relative baseHeight, z = startDist, w = maxOpacity
    uint width;
    uint height;
    uint sampleIndex;
    uint maxBounces;
    uint lightCount;
    uint hasGeometry;
    uint seed;
    uint hasAlphaMask;
    uint4 tileInfo;    // tile origin and full film dimensions
    uint4 passInfo;    // plane count, local pixels, sample offset, 1 = real-world light units, 2 = realistic surfaces
    float4 cameraWorld; // xyz: camera origin, w: optional indirect clamp (0 = off)
    float4x4 nextViewProjMatrix;
    float4 film;       // x = exposure, y = film curve, or -1 where a view of its own replaces it, z = strength of light patterns under water, w = seconds
    float4 rayOriginOffset; // xyz = cameraPositionWorld - prepared.anchorWorld (for anchored viewport TLAS)
    uint4 sampling;    // x = samples in one go, y = step between their numbers, z = 1 asks every lamp at every step, w = guide portrait denoising through clear surfaces
    float4 nightSky;   // x = how much more of a night sky reaches matte surfaces than mirrors, 0 = no more, yzw = free
    float4 air;        // x = strength of sunbeams in haze
    float2 cameraClip; // near and far measured from the eye
};

// Orthographic primary rays start on the near plane. A panorama always
// starts at the eye, including when the source camera is orthographic.
inline float2 ptCameraInterval(constant PTFrameUniforms& params) {
    if (params.camForwardAndOrthoFlag.w > 0.5f && params.shutterParams.y <= 0.5f)
        return float2(5e-5f, params.cameraClip.y - params.cameraClip.x);
    return params.cameraClip;
}

// Edge-Avoiding À-Trous Wavelet Denoiser uniforms (32 bytes)
struct PTDenoiseUniforms {
    uint width;
    uint height;
    int stepSize;
    uint passIndex;
    float phiColor;
    float phiNormal;
    float phiDepth;
    float phiAlbedo;
};

// Linear HDR -> sRGB compute resolve uniforms (32 bytes)
struct PTResolveUniforms {
    uint width;
    uint height;
    float exposureLinear;
    uint flags; // bit0 = transparentBackground, bit1 = applyToneMap, bit2 = encodeSRGB
    uint4 tileInfo;
};

constant uint kPTInstFlagNegativeScale = 1u << 0;
constant uint kPTMatFlagDoubleSided    = 1u << 0;
constant uint kPTMatFlagAlphaMask      = 1u << 1;
constant uint kPTResolveTransparent    = 1u << 0;
constant uint kPTResolveToneMap        = 1u << 1;
constant uint kPTResolveEncodeSRGB     = 1u << 2;

static inline float ptComputeHeightFogFactor(
    float3 startPosRel,
    float3 rayDir,
    float dist,
    float4 fogColorAndDensity,
    float4 fogHeightParams
) {
    float density = fogColorAndDensity.w;
    float maxOpacity = fogHeightParams.w;
    if (density <= 1e-6f || maxOpacity <= 1e-6f) {
        return 0.0f;
    }
    float startDist = max(fogHeightParams.z, 0.0f);
    float d = max(dist - startDist, 0.0f);
    if (d <= 1e-5f) {
        return 0.0f;
    }
    float falloff = max(fogHeightParams.x, 0.0f);
    float opticalDepth = density * d;
    if (falloff > 0.0f) {
        float height = startPosRel.y - fogHeightParams.y;
        float h0 = height + rayDir.y * startDist;
        float h1 = height + rayDir.y * dist;
        float low = min(h0, h1);
        float high = max(h0, h1);
        if (high > 0.0f) {
            // Below the base the density is constant. Integrate the part
            // above it from low to high so the exponential always decays.
            float bottom = max(low, 0.0f);
            float a = falloff * (high - bottom);
            // Mean of exp(-a*t) on [0,1]. Avoid cancellation near horizontal.
            float mean = a < 0.05f
                ? 1.0f - a * (0.5f - a * (1.0f / 6.0f - a / 24.0f))
                : (1.0f - exp(-a)) / a;
            mean *= exp(-falloff * bottom);
            if (low < 0.0f) {
                mean = (high * mean - low) / (high - low);
            }
            opticalDepth *= mean;
        }
    }
    return clamp(1.0f - exp(-max(opticalDepth, 0.0f)), 0.0f, maxOpacity);
}

// ============================================================================
// Math, RNG, Stratification & Color Helpers
// ============================================================================

// The fast reciprocal square root can differ across GPUs even with
// identical input. A small primary-ray error can move the next origin
// across a silhouette in a mirror reflection. Keep all camera paths in sync.
inline float3 ptCameraDirection(float3 v) {
    float lenSq = dot(v, v);
    if (lenSq > 1e-12f && isfinite(lenSq)) {
        return v * precise::rsqrt(lenSq);
    }
    return float3(0.0f, 0.0f, -1.0f);
}

inline float3 ptSafeNormalize(float3 v, float3 fallback) {
    float lenSq = dot(v, v);
    if (lenSq > 1e-12f && isfinite(lenSq)) {
        return v * rsqrt(lenSq);
    }
    return fallback;
}

inline void ptMakeOrthoBasis(float3 n, thread float3& t, thread float3& b) {
    float3 up = (abs(n.y) < 0.99f) ? float3(0.0f, 1.0f, 0.0f) : float3(1.0f, 0.0f, 0.0f);
    t = ptSafeNormalize(cross(up, n), float3(1.0f, 0.0f, 0.0f));
    b = cross(n, t);
}

inline float ptLuminance(float3 c) {
    return dot(c, float3(0.2126f, 0.7152f, 0.0722f));
}

inline uint pcgHash(uint v) {
    uint state = v * 747796405u + 2891336453u;
    uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (word >> 22u) ^ word;
}

inline float rngNextFloat(thread uint& state) {
    state = pcgHash(state);
    return float(state & 0x00FFFFFFu) * (1.0f / 16777216.0f);
}

// Independently scramble a pair of Sobol dimensions for each calibrated
// light or scattering sample. Jitter inside each of the 256 strata, then
// start a fresh digital shift for the next block at the same film pixel.
inline float2 ptSamplePair(thread uint& rng, thread uint& dimension, uint sequence, bool calibrated) {
    float u = rngNextFloat(rng);
    float v = rngNextFloat(rng);
    if (!calibrated) return float2(u,v);
    uint key = pcgHash(dimension);
    uint shift = pcgHash(dimension ^ 0x633c1ce9u);
    dimension = dimension * 747796405u + 2891336453u;
    // Scramble the reversed byte so an aligned 2^k prefix still fills
    // every Sobol stratum at 2, 4, ... 128 samples, not only at 256.
    // Odd multiplies and XOR preserve the shared prefix after reversal.
    uint index = (reverse_bits(sequence) >> 24u) ^ key;
    index *= (key >> 8u) | 1u;
    index ^= key >> 16u;
    index *= (key >> 24u) | 1u;
    index = reverse_bits(index) >> 24u;
    uint2 cell = uint2(shift >> 24u, (shift >> 16u) & 255u);
    uint2 direction(128u);
    for (uint i = 0u; i < 8u; ++i) {
        if (index & 1u) cell ^= direction;
        direction.x >>= 1u;
        direction.y ^= direction.y >> 1u;
        index >>= 1u;
    }
    return (float2(cell) + min(float2(u,v), float2(65535.0f / 65536.0f))) / 256.0f;
}

// Cranley-Patterson rotated R2 quasirandom 2D sequence for low-discrepancy subpixel stratification
inline float2 stratifiedSubpixelJitter(uint2 gid, uint sampleIndex, uint seed) {
    uint pixelHash = pcgHash(gid.x * 1973u + gid.y * 9277u + seed * 26699u + 911u);
    float2 shift = float2(
        float(pixelHash & 0xFFFFu) * (1.0f / 65536.0f),
        float((pixelHash >> 16u) & 0xFFFFu) * (1.0f / 65536.0f)
    );
    // R2 generalized golden ratio constants
    const float a1 = 0.7548776662466927f;
    const float a2 = 0.5698402909980532f;
    float n = float(sampleIndex + 1u);
    return fract(shift + float2(n * a1, n * a2));
}

// Per-ray sampling of the integrated 1.5 width Blackman-Harris response,
// using a 65-entry sqrt-warped symmetric LUT (mean error 2.5e-5, zero trig calls).
constant float kBHHalfLUT[65] = {
    -0.5000000f, -0.4432275f, -0.4138283f, -0.3922818f, -0.3748020f,
    -0.3598641f, -0.3466829f, -0.3347959f, -0.3239060f, -0.3138101f,
    -0.3043624f, -0.2954545f, -0.2870034f, -0.2789441f, -0.2712243f,
    -0.2638015f, -0.2566406f, -0.2497121f, -0.2429910f, -0.2364559f,
    -0.2300884f, -0.2238721f, -0.2177931f, -0.2118387f, -0.2059977f,
    -0.2002602f, -0.1946171f, -0.1890601f, -0.1835819f, -0.1781754f,
    -0.1728346f, -0.1675534f, -0.1623265f, -0.1571487f, -0.1520153f,
    -0.1469218f, -0.1418639f, -0.1368375f, -0.1318388f, -0.1268639f,
    -0.1219093f, -0.1169715f, -0.1120469f, -0.1071323f, -0.1022243f,
    -0.0973196f, -0.0924149f, -0.0875070f, -0.0825925f, -0.0776682f,
    -0.0727305f, -0.0677762f, -0.0628015f, -0.0578029f, -0.0527766f,
    -0.0477185f, -0.0426247f, -0.0374906f, -0.0323117f, -0.0270833f,
    -0.0217999f, -0.0164562f, -0.0110460f, -0.0055630f, -0.0000000f
};

inline float ptCameraResponse1D(float u) {
    bool flip = u > 0.5f;
    float uu = flip ? (1.0f - u) : u;
    float t = sqrt(max(0.0f, 2.0f * uu)) * 64.0f;
    uint idx = min(uint(t), 63u);
    float f = t - float(idx);
    float x = mix(kBHHalfLUT[idx], kBHHalfLUT[idx + 1u], f);
    return 0.5f + 3.0f * (flip ? -x : x);
}

inline float2 ptCameraResponse(float2 u) {
    return float2(ptCameraResponse1D(u.x), ptCameraResponse1D(u.y));
}

// Uniformly samples a 7-blade cinema diaphragm iris (radius <= 1) for authentic cinema optical bokeh.
inline float2 sampleCinemaAperture7Blade(float u1, float u2, float u3) {
    constexpr int kBlades = 7;
    int sector = min(kBlades - 1, int(u3 * float(kBlades)));
    float twoPi = 2.0f * kPTPi;
    float a0 = (float(sector) / float(kBlades)) * twoPi;
    float a1 = (float(sector + 1) / float(kBlades)) * twoPi;
    float2 v0 = float2(cos(a0), sin(a0));
    float2 v1 = float2(cos(a1), sin(a1));
    float s = sqrt(clamp(u1, 0.0f, 1.0f));
    float t = clamp(u2, 0.0f, 1.0f);
    return (v0 * (1.0f - t) + v1 * t) * s;
}

// Shirley-Chiu concentric unit disk sampling for thin-lens DoF
inline float2 sampleConcentricDisk(float u1, float u2) {
    float sx = 2.0f * u1 - 1.0f;
    float sy = 2.0f * u2 - 1.0f;
    if (sx == 0.0f && sy == 0.0f) {
        return float2(0.0f);
    }
    float r, theta;
    if (abs(sx) > abs(sy)) {
        r = sx;
        theta = (kPTPi * 0.25f) * (sy / sx);
    } else {
        r = sy;
        theta = (kPTPi * 0.5f) - (kPTPi * 0.25f) * (sx / sy);
    }
    return r * float2(cos(theta), sin(theta));
}

// Use longitude zero at either pole, including signed zeros. Sky radiance and
// the sampling density must choose the same meridian for an axial ray.
inline float ptSkyU(float3 r) {
    return all(r.xz == float2(0.0f)) ? 0.5f : atan2(r.z, r.x) * (0.5f * kPTInvPi) + 0.5f;
}

// Equirectangular HDRI sampling (exact match to MacPolyShaders.metal)
inline float3 sample_hdri_equirect(
    texture2d<float, access::sample> hdriTex,
    sampler hdriSampler,
    float3 dir,
    float rotationRadians
) {
    float3 d = ptSafeNormalize(dir, float3(0.0f, 1.0f, 0.0f));
    float c = cos(rotationRadians);
    float s = sin(rotationRadians);
    float3 r = float3(d.x * c - d.z * s, d.y, d.x * s + d.z * c);
    float u = ptSkyU(r);
    float v = acos(clamp(r.y, -1.0f, 1.0f)) * kPTInvPi;
    float3 col = hdriTex.sample(hdriSampler, float2(u, v), level(0.0f)).rgb;
    return all(isfinite(col)) ? max(col, float3(0.0f)) : float3(0.0f);
}

// ---- Night stars ----
// Computed for each pixel instead of painted into the sky's picture, so that they stay small and sharp at any size. The live view
// and final pictures hold the same lines, and a test compares them. A star depends only on its direction, so it is the same in
// every tile of a large picture.
inline uint3 starDice(uint3 v) {
    v = v * 1664525u + 1013904223u;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    v ^= v >> 16u;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    return v;
}

// `sky` is the number NightStars gives a sky, `pixel` the angle one pixel covers, and `turn` the turn of the sky. `ahead` is the way
// the camera looks, or zero for a mirror and for a picture all around.
inline float3 nightStars(float3 toward, float3 ahead, float turn, float pixel, uint sky) {
    if (sky == 0u) return float3(0.0f);
    float c = cos(turn), s = sin(turn);
    float3 way = normalize(float3(toward.x * c - toward.z * s, toward.y, toward.x * s + toward.z * c));
    // How many cells have a star, and how bright the sky lets them be.
    float amount = 0.42f, clear = smoothstep(0.01f, 0.16f, way.y);
    float3 moon = float3(0.0f);
    if (sky >= 4194304u) {
        // A calculated night: 5 bits for how far the night has come, 8 for the height of the moon and 9 for its turn from north.
        float night = float((sky >> 17u) & 31u) / 31.0f, rise = float((sky >> 9u) & 255u) / 255.0f * 1.570796327f;
        float round = float(sky & 511u) / 512.0f * 6.283185307f;
        float3 there = float3(cos(rise) * sin(round), sin(rise), -cos(rise) * cos(round));
        float3 right = normalize(float3(cos(round), 0.0f, sin(round))), over = cross(right, there);
        const float wide = 0.0135f;
        float apart = length(way - there), edge = max(pixel, 0.0004f);
        float disc = 1.0f - smoothstep(wide - edge, wide + edge, apart);
        float shade = 1.0f;
        float2 face = float2(dot(way, right), dot(way, over)) / wide;
        if (disc > 0.0f) {
            // The dark seas in about their real places, tilted as on a rising moon: x, y, width and depth of each.
            const float4 seas[9] = { float4(-0.28f, 0.48f, 0.34f, 0.44f), float4(-0.64f, 0.12f, 0.36f, 0.36f), float4(0.24f, 0.44f, 0.21f, 0.46f),
                                     float4(0.42f, 0.13f, 0.27f, 0.50f), float4(0.77f, 0.30f, 0.12f, 0.46f), float4(0.68f, -0.12f, 0.17f, 0.36f),
                                     float4(0.48f, -0.27f, 0.11f, 0.30f), float4(-0.22f, -0.30f, 0.25f, 0.34f), float4(-0.55f, -0.38f, 0.13f, 0.40f) };
            float2 at = float2(face.x * 0.86f + face.y * 0.51f, face.y * 0.86f - face.x * 0.51f);
            at += 0.045f * float2(sin(at.y * 9.0f + 1.0f), sin(at.x * 11.0f + 2.0f));
            for (int i = 0; i < 9; ++i) {
                float2 gap = at - seas[i].xy;
                float near = dot(gap, gap) / (seas[i].z * seas[i].z);
                shade *= 1.0f - seas[i].w * exp(-near * near);
            }
        }
        moon = float3(1.0f, 0.95f, 0.86f) * (disc * 1.05f * shade * (1.0f - 0.25f * min(dot(face, face), 1.0f)))
            + float3(0.62f, 0.76f, 1.0f) * ((1.0f - disc) * (0.16f * exp(-max(apart - wide, 0.0f) * 60.0f) + 0.035f * exp(-apart * 9.0f)));
        moon *= night * smoothstep(-0.004f, 0.012f, way.y);
        clear = night * smoothstep(0.02f, 0.24f, way.y) * (1.0f - disc);
    } else if (sky == 2u) {
        float band = abs(way.y * 0.82f - way.x * 0.42f + way.z * 0.38f);
        amount = 0.34f + 0.5f * exp(-band * band * 7.5f);
        clear = 1.0f;
    } else if (sky == 3u) {
        amount = 0.2f;
        clear = 0.5f * smoothstep(0.42f, 0.72f, way.y);
    } else if (sky == 4u) {
        amount = 0.3f;
        clear = 0.8f * smoothstep(0.22f, 0.52f, way.y);
    } else if (sky == 5u) {
        // Not in front of the giant moon.
        clear = smoothstep(0.02f, 0.3f, way.y) * (1.0f - smoothstep(0.985f, 0.988f, dot(way, float3(-0.24f, 0.34f, -0.91f) / 1.0007f)));
    }
    if (clear <= 0.0f) return moon;
    float3 size = abs(way);
    uint axis = size.x > size.y ? (size.x > size.z ? 0u : 2u) : (size.y > size.z ? 1u : 2u);
    float3 turned = axis == 0u ? way.yzx : axis == 1u ? way.zxy : way;
    const float cells = 72.0f, eighth = 0.785398163f;
    // Equal angles, so that stars crowd nowhere.
    float2 at = (atan2(turned.xy, float2(abs(turned.z))) / eighth * 0.5f + 0.5f) * cells;
    float2 cell = clamp(floor(at), 0.0f, cells - 1.0f);
    uint3 dice = starDice(uint3(uint2(cell), axis * 2u + (turned.z < 0.0f ? 1u : 0u)));
    if (float(dice.x >> 8u) / 16777216.0f >= amount) return moon;
    float3 r = float3(dice.y & 0xffffu, dice.y >> 16u, dice.z & 0xffffu) / 65536.0f;
    float warmth = float(dice.z >> 16u) / 65536.0f;
    float3 star = normalize(float3(tan(((cell + 0.2f + 0.6f * r.xy) / cells * 2.0f - 1.0f) * eighth), 1.0f));
    // A flat picture stretches what is far from its middle. Measured in that picture, stars stay round out to its edges.
    float3 here = float3(turned.xy, abs(turned.z)), middle = float3(ahead.x * c - ahead.z * s, ahead.y, ahead.x * s + ahead.z * c);
    middle = axis == 0u ? middle.yzx : axis == 1u ? middle.zxy : middle;
    if (turned.z < 0.0f) middle.z = -middle.z;
    float depth = dot(here, middle), starDepth = dot(star, middle);
    float away = min(depth, starDepth) > 0.02f ? length(here / depth - star / starDepth) : length(here - star);
    // Most are faint and a few are bright, as in a real sky.
    float faint = (1.0f - r.z) * (1.0f - r.z), bright = pow(1.0f - r.z, 9.0f);
    float radius = max(pixel * 0.62f, 0.00028f) * (1.0f + 0.55f * bright);
    float light = exp(-away * away / (radius * radius)) * (0.07f + 0.35f * faint + 5.0f * bright)
        + 0.125f * bright * bright * exp(-away / (radius * 3.0f));
    float3 color = warmth < 0.5f ? mix(float3(0.62f, 0.76f, 1.0f), float3(1.0f), warmth * 2.0f)
                                 : mix(float3(1.0f), float3(1.0f, 0.78f, 0.52f), warmth * 2.0f - 1.0f);
    // The glow ends before the cell does, also in very small pictures.
    return moon + color * (light * clear * (1.0f - smoothstep(0.0030f, 0.0043f, away)));
}
// ---- End of night stars ----

inline float3 ptNightStars(float3 way, bool direct, constant PTFrameUniforms& params) {
    float3 up = float3(params.viewProjMatrix[0][1], params.viewProjMatrix[1][1], params.viewProjMatrix[2][1]);
    float pixel = params.shutterParams.y > 0.5f ? kPTPi / float(params.tileInfo.w) : 2.0f / (float(params.tileInfo.w) * max(length(up), 1e-6f));
    float3 ahead = float3(params.viewProjMatrix[0][3], params.viewProjMatrix[1][3], params.viewProjMatrix[2][3]);
    if (!direct || params.shutterParams.y > 0.5f) ahead = float3(0.0f);
    return nightStars(way, ahead, params.hdriParams.x, pixel, uint(max(params.hdriParams.y - 0.5f, 0.0f)));
}

// Stars show in clear glass and in mirrors, along the way a perfect surface would send the ray. Rough surfaces scatter it, and then
// it sees only the sky's picture, so that no bright specks appear. Zero stands for a scattered ray.
inline float3 ptStarWay(float3 before, float roughness, float3 way) {
    return roughness < 0.04f && any(before != float3(0.0f)) ? way : float3(0.0f);
}

// ============================================================================
// Physically Based BRDF & Importance Sampling Helpers (GGX VNDF + Clearcoat + Glass + Sheen)
// ============================================================================

inline float3 ptFresnelSchlick(float cosTheta, float3 F0) {
    float x = saturate(1.0f - cosTheta);
    float x2 = x * x;
    return F0 + (1.0f - F0) * (x2 * x2 * x);
}

inline float ptFresnelSchlickScalar(float cosTheta, float F0) {
    float x = saturate(1.0f - cosTheta);
    float x2 = x * x;
    return F0 + (1.0f - F0) * (x2 * x2 * x);
}

// Seven ripples that cross each other on calm water: direction, 2 pi / length in meters, and share of the bending.
constant float4 kRipples[7] = {
    float4(0.93937f, 0.34290f, 12.8692f, 1.00f),
    float4(0.12050f, 0.99271f, 17.5105f, 0.90f),
    float4(-0.86703f, 0.49826f, 15.0443f, 0.95f),
    float4(-0.72593f, -0.68777f, 22.7264f, 0.75f),
    float4(0.37798f, -0.92581f, 27.3882f, 0.65f),
    float4(0.58168f, 0.81342f, 34.4561f, 0.50f),
    float4(-0.30733f, -0.95160f, 39.5609f, 0.40f)
};

// How ripples gather sunlight below the water: 1 where it falls evenly, more on the bright lines, less between them. `entry` is where
// the light went into the water, in meters of the world, and `depth` its way through the water. The two shaders share this rule.
inline float rippleLight(float2 entry, float depth, float seconds) {
    // Right below the surface the light has not come together yet.
    float focus = 0.56f * (1.0f - exp(-max(depth, 0.0f) / 0.12f));
    float2 from = entry;
    for (uint turn = 0u; turn < 3u; ++turn) {
        float2 slope = float2(0.0f);
        for (uint i = 0u; i < 7u; ++i) {
            float4 w = kRipples[i];
            slope += w.xy * (cos(w.z * dot(w.xy, from) + float(i) * 1.7f + 0.6f * sqrt(9.81f * w.z) * seconds) * w.w / w.z);
        }
        from = entry - focus * slope;
    }
    float3 bend = float3(0.0f);
    for (uint i = 0u; i < 7u; ++i) {
        float4 w = kRipples[i];
        bend -= float3(w.x * w.x, w.x * w.y, w.y * w.y) * (sin(w.z * dot(w.xy, from) + float(i) * 1.7f + 0.6f * sqrt(9.81f * w.z) * seconds) * w.w);
    }
    float spread = (1.0f + focus * bend.x) * (1.0f + focus * bend.z) - focus * focus * bend.y * bend.y;
    // The last factor keeps the average, so that the ground gets neither more nor less light.
    return (1.0f + 0.05f * focus) / sqrt(spread * spread + 0.03f);
}

inline bool isWater(float transmission, float ior) { return transmission > 0.05f && ior > 1.299f && ior < 1.361f; }

// Unpolarized reflectance. eta is the incident/transmitted index ratio,
// so the same function covers both entry and near-critical exit.
inline float ptInterfaceReflectance(float cosine, float eta) {
    float c = saturate(cosine);
    float s2 = eta * eta * (1.0f - c * c);
    if (s2 >= 1.0f) return 1.0f;
    float t = sqrt(max(0.0f, 1.0f - s2));
    float rs = (eta*c - t) / max(1e-7f,eta*c + t);
    float rp = (c - eta*t) / max(1e-7f,c + eta*t);
    return 0.5f * (rs*rs + rp*rp);
}

// 25 directional energies and one cosine average per roughness, all UNORM16.
// Generated by Scripts/Parity/window_energy_codegen.py
constant ushort ggxEnergy[650] = {
    65535, 65511, 65439, 65317, 65144, 64918, 64635, 64293, 63887, 63415, 62874, 62264, 61590, 60867, 60123, 59411, 58814, 58459, 58512, 59149, 60462, 62291, 64096, 65225, 65535, 65534,
    65535, 65511, 65439, 65318, 65146, 64920, 64639, 64298, 63895, 63425, 62886, 62279, 61608, 60888, 60146, 59433, 58831, 58465, 58497, 59103, 60383, 62192, 64012, 65185, 65532, 65520,
    65535, 65511, 65439, 65319, 65147, 64923, 64644, 64305, 63905, 63438, 62903, 62301, 61635, 60919, 60179, 59464, 58855, 58469, 58468, 59025, 60248, 62023, 63864, 65109, 65521, 65471,
    65535, 65511, 65439, 65319, 65148, 64925, 64647, 64311, 63913, 63450, 62920, 62322, 61662, 60951, 60214, 59498, 58877, 58466, 58419, 58909, 60056, 61778, 63641, 64982, 65490, 65357,
    65535, 65511, 65438, 65317, 65146, 64923, 64645, 64310, 63915, 63455, 62929, 62337, 61682, 60975, 60241, 59521, 58887, 58446, 58344, 58752, 59801, 61451, 63327, 64785, 65423, 65146,
    65535, 65510, 65435, 65312, 65139, 64914, 64635, 64299, 63904, 63446, 62922, 62334, 61683, 60980, 60247, 59523, 58873, 58396, 58231, 58544, 59477, 61031, 62907, 64492, 65297, 64808,
    65535, 65508, 65430, 65302, 65124, 64895, 64612, 64272, 63874, 63414, 62890, 62302, 61653, 60952, 60219, 59487, 58818, 58302, 58068, 58275, 59075, 60510, 62360, 64072, 65079, 64311,
    65535, 65505, 65422, 65287, 65100, 64862, 64570, 64223, 63817, 63351, 62823, 62232, 61580, 60877, 60139, 59398, 58706, 58147, 57839, 57934, 58586, 59876, 61668, 63489, 64728, 63630,
    65535, 65501, 65409, 65263, 65064, 64813, 64507, 64146, 63727, 63249, 62710, 62109, 61450, 60740, 59992, 59236, 58519, 57914, 57528, 57504, 57997, 59118, 60811, 62708, 64194, 62742,
    65535, 65496, 65392, 65231, 65014, 64742, 64416, 64034, 63596, 63098, 62541, 61925, 61251, 60525, 59763, 58986, 58238, 57582, 57116, 56968, 57293, 58223, 59774, 61693, 63418, 61631,
    65535, 65489, 65370, 65187, 64946, 64648, 64294, 63884, 63417, 62891, 62308, 61666, 60968, 60221, 59434, 58630, 57845, 57134, 56583, 56308, 56457, 57177, 58541, 60415, 62337, 60285,
    65535, 65480, 65341, 65132, 64859, 64527, 64137, 63689, 63184, 62621, 62001, 61324, 60593, 59813, 58993, 58153, 57322, 56550, 55910, 55506, 55474, 55966, 57101, 58850, 60892, 58702,
    65535, 65469, 65305, 65063, 64752, 64377, 63941, 63445, 62892, 62282, 61614, 60891, 60115, 59291, 58428, 57541, 56656, 55816, 55081, 54544, 54327, 54579, 55445, 56988, 59037, 56887,
    65535, 65455, 65262, 64980, 64622, 64195, 63703, 63150, 62538, 61868, 61141, 60360, 59528, 58648, 57729, 56784, 55835, 54917, 54082, 53408, 53003, 53005, 53572, 54828, 56749, 54853,
    65535, 65439, 65211, 64882, 64468, 63979, 63422, 62800, 62117, 61376, 60578, 59727, 58825, 57877, 56890, 55875, 54850, 53845, 52903, 52087, 51491, 51237, 51482, 52385, 54035, 52620,
    65535, 65421, 65152, 64768, 64290, 63730, 63095, 62393, 61628, 60804, 59923, 58989, 58005, 56976, 55908, 54810, 53699, 52597, 51539, 50577, 49788, 49277, 49186, 49685, 50936, 50216,
    65535, 65400, 65084, 64638, 64087, 63445, 62723, 61930, 61071, 60152, 59175, 58146, 57068, 55945, 54783, 53591, 52381, 51172, 49991, 48879, 47897, 47131, 46701, 46769, 47523, 47673,
    65535, 65376, 65008, 64492, 63858, 63125, 62305, 61410, 60446, 59420, 58336, 57200, 56016, 54787, 53520, 52223, 50904, 49578, 48267, 47002, 45829, 44814, 44054, 43686, 43889, 45029,
    65535, 65349, 64923, 64330, 63604, 62770, 61842, 60834, 59754, 58610, 57409, 56155, 54853, 53509, 52127, 50713, 49276, 47827, 46381, 44962, 43602, 42351, 41279, 40493, 40141, 42324,
    65535, 65320, 64830, 64151, 63326, 62380, 61335, 60204, 58998, 57727, 56397, 55016, 53588, 52118, 50612, 49075, 47513, 45935, 44353, 42781, 41243, 39772, 38417, 37251, 36383, 39597,
    65535, 65288, 64729, 63957, 63023, 61958, 60785, 59522, 58181, 56773, 55308, 53790, 52228, 50626, 48990, 47323, 45633, 43924, 42206, 40487, 38784, 37115, 35513, 34021, 32710, 36886,
    65535, 65253, 64619, 63747, 62696, 61503, 60195, 58791, 57307, 55756, 54146, 52487, 50785, 49045, 47274, 45476, 43656, 41818, 39968, 38112, 36259, 34420, 32612, 30860, 29199, 34225,
    65535, 65216, 64501, 63523, 62348, 61019, 59567, 58015, 56381, 54679, 52921, 51114, 49269, 47389, 45483, 43553, 41605, 39642, 37668, 35688, 33706, 31728, 29761, 27815, 25907, 31643,
    65535, 65176, 64375, 63284, 61978, 60506, 58904, 57198, 55408, 53551, 51639, 49683, 47692, 45673, 43631, 41573, 39502, 37423, 35338, 33250, 31162, 29077, 26998, 24928, 22871, 29167,
    65535, 65134, 64242, 63031, 61588, 59967, 58208, 56343, 54393, 52377, 50309, 48203, 46067, 43910, 41738, 39557, 37372, 35187, 33005, 30829, 28661, 26504, 24359, 22227, 20110, 26813,
};
// End GGX table

// Match the opaque Metal sampler's minimum alpha of 0.0025. Evaluate
// the same table as CalibratedGloss.directionalFit at that lobe width.
inline float2 ggxLossAverage(float m, float roughness) {
    roughness = max(roughness, 0.05f);
    float a = roughness * roughness;
    float x = clamp((roughness - 0.04f) * 25.0f, 0.0f, 24.0f);
    float y = 24.0f * sqrt(saturate((1.0f + a)*m / (m + a)));
    uint i = min(23u, uint(x)), j = min(23u, uint(y));
    float u = x - float(i), v = y - float(j);
    uint row = i * 26u, k = row + j;
    float2 low = float2(ggxEnergy[k], ggxEnergy[k+26u]);
    float2 high = float2(ggxEnergy[k+1u], ggxEnergy[k+27u]);
    float2 energies = mix(low, high, v) / 65535.0f;
    float loss = 1.0f / mix(energies.x, energies.y, u) - 1.0f;
    float average = mix(float(ggxEnergy[row+25u]), float(ggxEnergy[row+51u]), u) / 65535.0f;
    return float2(loss, average);
}

// GGX directional energy fit shared with the CPU. RGB compensates reflection
// for repeated microfacet scattering. The fourth lane accounts for energy
// removed by the dielectric interface above the diffuse substrate.
inline float4 ptSurfaceEnergy(float nv, float roughness, float ior, float3 color, float metallic) {
    float m = saturate(nv);
    float a = roughness * roughness;
    float c = m + 6.33f*a*a*(1.0f-m) / max(m + 3.27f*a + 9.61f*a*a + 9.19f*m*m, 1e-7f);
    float2 scattering = ggxLossAverage(m, roughness);
    float loss = scattering.x, average = scattering.y;
    float f = (ior - 1.0f) / (ior + 1.0f);
    float dielectric = f*f + (1.0f-f*f)/21.0f;
    float3 tint = mix(float3(dielectric), color + (1.0f-color)/21.0f, metallic);
    float3 gain = 1.0f + tint * (average * loss) / (1.0f - tint * (1.0f-average));
    float albedo = ptInterfaceReflectance(c, 1.0f / ior) * (1.0f + dielectric*loss) / (1.0f + loss);
    return float4(gain, albedo);
}

// Keep the artist's conductor tint, replacing only the dielectric fraction
// of the Schlick approximation. Used for both sides of the MIS estimator.
inline float3 ptSurfaceFresnel(float vh, float3 color, float metallic, float ior) {
    float dielectric = ptInterfaceReflectance(vh, 1.0f / ior);
    return mix(float3(dielectric), ptFresnelSchlick(vh, color), metallic);
}

// Alpha cutouts and blends need ordered visibility. Fibers are a separate
// flag: under physical units their shadow transmittance is multiplicative,
// so a glossy sample can use the same single walk as the diffuse sample.
inline bool ptGlossVisibilitySupported(bool units, uint flags) {
    return (flags & (units ? 1u : 5u)) == 0u;
}

inline bool ptClampedGloss(bool calibrated, float limit, float roughness, float transmission, uint masks) {
    return calibrated && limit > 0.0f && roughness < 0.32f && transmission == 0.0f && (masks & 5u) == 0u;
}

// Limit only the individual indirect estimate. Scaling all components by
// the same factor preserves hue, and leaves the path throughput untouched.
inline float3 ptIndirect(float3 value, float limit, float survival) {
    if (limit <= 0.0f) return value;
    float energy = dot(abs(value), float3(1.0f));
    float bound = 3.0f * limit * survival;
    return energy > bound ? value * (bound / energy) : value;
}

// How much of `value` ptIndirect keeps.
inline float ptIndirectShare(float3 value, float limit, float survival) {
    if (limit <= 0.0f) return 1.0f;
    float energy = dot(abs(value), float3(1.0f)), bound = 3.0f * limit * survival;
    return energy > bound ? bound / energy : 1.0f;
}

inline float ptDistributionGGX(float NdotH, float alpha, bool calibrated) {
    float a2 = alpha * alpha;
    float denom = (NdotH * NdotH) * (a2 - 1.0f) + 1.0f;
    return a2 / max(kPTPi * denom * denom, calibrated ? 1e-15f : 1e-7f);
}

inline float ptSmithLambdaGGX(float NdotX, float alpha) {
    float a2 = alpha * alpha;
    float cos2 = max(NdotX * NdotX, 1e-6f);
    float tan2 = max(1.0f - cos2, 0.0f) / cos2;
    return 0.5f * (sqrt(1.0f + a2 * tan2) - 1.0f);
}

// Reflection density for a GGX visible-normal draw in solid angle.
inline float ptGlossPDF(float nh, float nv, float a) {
    return ptDistributionGGX(saturate(nh), a, true) / (4.0f*nv*(1.0f+ptSmithLambdaGGX(nv,a)));
}

inline float ptPowerWeight(float pdf, float other) {
    float ratio = other/pdf;
    return 1.0f/(1.0f+ratio*ratio);
}

// At the horizon solve z*cos(2 theta) + x*sin(2 theta) = threshold
// for the smallest tilt back toward the geometric normal.
inline float3 ptAdjustedGlossNormal(float3 N, float3 V, float3 Ng) {
    float z = dot(V,Ng);
    float threshold = min(0.9f*z,0.01f);
    if (dot(reflect(-V,N),Ng) >= threshold && dot(V,N) > 0.0f) return N;
    float3 planar = N - Ng*dot(Ng,N);
    if (dot(planar,planar) <= 1e-12f || z <= 0.0f) return Ng;
    float3 tangent = normalize(planar);
    float x = dot(V,tangent);
    float theta = 0.5f * (atan2(x,z) + acos(saturate(threshold/sqrt(x*x+z*z))));
    return Ng*cos(theta) + tangent*sin(theta);
}

inline float ptSmithG2GGX(float NdotV, float NdotL, float alpha) {
    return 1.0f / max(1.0f + ptSmithLambdaGGX(NdotV, alpha) + ptSmithLambdaGGX(NdotL, alpha), 1e-6f);
}

inline float ptGGXG2OverG1(float NdotV, float NdotL, float alpha) {
    float lv = ptSmithLambdaGGX(NdotV, alpha);
    float ll = ptSmithLambdaGGX(NdotL, alpha);
    return (1.0f + lv) / max(1.0f + lv + ll, 1e-6f);
}

inline float ptDistributionCharlie(float NdotH, float roughness) {
    float alpha = max(roughness * roughness, 0.005f);
    float invR = 1.0f / alpha;
    float cos2h = NdotH * NdotH;
    float sin2h = max(1.0f - cos2h, 0.0078125f);
    return (2.0f + invR) * pow(sin2h, invR * 0.5f) / (2.0f * kPTPi);
}

// Direct skin diffusion at the first visible surface. Both tracing kernels use
// the same samples. Indirect bounces remain local, including wf_shade.
// Radius is exponentially distributed along a uniformly chosen azimuth.
// Inverse CDF sampling gives each channel a normalized radial distribution
// without a PDF singularity at the center. Invalid probes keep local diffuse.
struct SkinLight { float3 incident; float3 replace; };

inline SkinLight ptSkinLight(instance_acceleration_structure scene,
    device const PTVertex* vertices, device const uint* indices,
    device const PTInstanceMeta& inst, PTSubmeshMeta sm, uint instanceID, uint part,
    float3 P, float3 Ng, float3 L, float farLight, float3 radius, float3 blood,
    float amount, bool shadows, uint seed) {
    SkinLight result = { float3(0), float3(0) };
    intersector<triangle_data, curve_data, instancing> probe;
    probe.assume_geometry_type(geometry_type::triangle | geometry_type::curve);
    probe.force_opacity(forced_opacity::opaque);
    probe.accept_any_intersection(false);
    const float eps = 0.00001f;
    float angle = 2.0f * kPTPi * rngNextFloat(seed);
    float reach = -log(max(1.0f - rngNextFloat(seed), 1e-6f));
    float3 T, B;
    ptMakeOrthoBasis(Ng, T, B);
    float3 tangent = T * cos(angle) + B * sin(angle);
    float nl = dot(Ng, L);
    // First exit in the direction of a backlight. A neck opening, another
    // object or a second surface beyond the allowed thickness cannot glow.
    float3 transmitted = float3(0);
    if (nl < -0.01f && farLight > eps) {
        ray through;
        through.origin = P;
        through.direction = L;
        through.min_distance = eps;
        through.max_distance = min(farLight, 6.0f * max(radius.x, max(radius.y, radius.z)));
        auto h = probe.intersect(through, scene, 0xffu);
        if (h.type == intersection_type::triangle && h.instance_id == instanceID &&
            inst.submeshBaseIndex + h.geometry_id == part) {
            uint j = sm.indexOffset + 3u * h.primitive_id;
            float3 a = vertices[sm.vertexOffset + indices[j]].positionAndU.xyz;
            float3 b = vertices[sm.vertexOffset + indices[j+1]].positionAndU.xyz;
            float3 c = vertices[sm.vertexOffset + indices[j+2]].positionAndU.xyz;
            float3 outward = float3x3(inst.normalMatrixCol0.xyz, inst.normalMatrixCol1.xyz,
                                       inst.normalMatrixCol2.xyz) * cross(b-a, c-a);
            through.min_distance = h.distance + 2.0f * eps;
            through.max_distance = farLight;
            if (dot(outward, L) > 0.0f && through.min_distance < farLight &&
                (!shadows || probe.intersect(through, scene, 0xffu).type == intersection_type::none)) {
                transmitted = saturate(blood) * (-nl) * exp(-h.distance / radius);
            }
        }
    }
    // Launch toward the tangent disk from just inside. Check the inward
    // segment too, so the probe cannot start inside a disconnected shell.
    if (nl > -0.65f) {
        float depth = max(4.0f * eps, min(0.00075f, 0.25f * reach * max(radius.x, max(radius.y, radius.z))));
        ray inward;
        inward.origin = P;
        inward.direction = -Ng;
        inward.min_distance = eps;
        inward.max_distance = depth;
        if (probe.intersect(inward, scene, 0xffu).type == intersection_type::none) {
            for (uint ch = 0; ch < 3; ++ch) {
                float distance = radius[ch] * reach;
                if (distance > 0.025f) continue;
                float3 step = Ng * depth + tangent * distance;
                ray r;
                r.origin = P - Ng * depth;
                r.direction = normalize(step);
                r.min_distance = eps;
                r.max_distance = 1.6f * length(step);
                auto h = probe.intersect(r, scene, 0xffu);
                if (h.type != intersection_type::triangle || h.instance_id != instanceID ||
                    inst.submeshBaseIndex + h.geometry_id != part) continue;
                uint j = sm.indexOffset + 3u * h.primitive_id;
                float2 uv = h.triangle_barycentric_coord;
                float3 n = vertices[sm.vertexOffset + indices[j]].normalAndV.xyz * (1.0f-uv.x-uv.y)
                         + vertices[sm.vertexOffset + indices[j+1]].normalAndV.xyz * uv.x
                         + vertices[sm.vertexOffset + indices[j+2]].normalAndV.xyz * uv.y;
                n = ptSafeNormalize(float3x3(inst.normalMatrixCol0.xyz, inst.normalMatrixCol1.xyz,
                                             inst.normalMatrixCol2.xyz) * n, Ng);
                if (dot(n, Ng) < 0.5f) continue;
                result.replace[ch] = amount;
                float cosine = saturate(dot(n, L));
                if (cosine <= 0.0f) continue;
                float3 site = r.origin + h.distance * r.direction;
                r.origin = site + n * (3.0f * eps);
                r.direction = L;
                r.max_distance = farLight - dot(site - P, L);
                if (r.max_distance <= eps) { result.replace[ch] = 0.0f; continue; }
                if (!shadows || probe.intersect(r, scene, 0xffu).type == intersection_type::none)
                    result.incident[ch] = cosine;
            }
        }
    }
    result.incident = amount * saturate(result.incident + transmitted);
    return result;
}

// Light that skin and wax pass on to the side away from a lamp. `nl` is at most 0 there.
inline float3 ptSkinGlow(float3 N, float3 V, float3 L, float nl, float amount, float3 inner, float3 color) {
    float3 Hback = ptSafeNormalize(L + N * 0.35f, L);
    float back = pow(saturate(dot(V, -Hback)), 2.5f) * amount * 0.65f;
    float wrap = amount * 0.65f;
    float edge = pow(saturate(1.0f - abs(nl)), 2.0f) * saturate((nl + wrap) / (1.0f + wrap)) * 0.30f;
    return (inner * back + inner * color * edge) / kPTPi;
}

inline float ptVisibilityAshikhmin(float NdotV, float NdotL) {
    return 1.0f / max(4.0f * (NdotL + NdotV - NdotL * NdotV), 1e-5f);
}

// Charlie × Ashikhmin integrated against a uniform sky. Fit log(reach) with a cubic in
// centered inverse roughness and a grazing term nv^(3/4). Absolute error below 0.005
// on the sampled domain nv = 0.0001...1, roughness = 0.2...1. Match both Metal paths.
inline float ptSheenReach(float nv, float roughness) {
    float m = saturate(nv), s = sqrt(m), x = 0.5f / roughness - 1.5f;
    float4 p = float4(1.0f, x, x * x, x * x * x);
    float a = dot(p, float4( 0.2574653f,  0.5749270f, -0.1242371f,  0.0131030f));
    float b = dot(p, float4(-2.5978071f, -1.1904826f, -0.1910868f,  0.0945666f));
    float c = dot(p, float4(-0.6674977f, -0.6663346f,  0.3749082f, -0.0992974f));
    float d = dot(p, float4( 0.2758105f, -0.9999136f, -1.0904981f,  0.0960646f));
    float e = dot(p, float4(-2.3086749f, -1.2263239f,  0.9347412f,  0.2080857f));
    return exp(a + s * sqrt(s) * b + m * (c + m * (d + m * e)));
}

// x = the brake on the fiber lobe, which alone would return more light than it gets at the very edge,
// y = what the fibers leave for the surface below, z = the share of an even sky they return.
inline float3 ptSheenBalance(float nv, float roughness, float strength) {
    float reach = ptSheenReach(nv, roughness), share = min(reach, 1.0f);
    return float3(share / reach, saturate(1.0f - strength * share), share);
}

// Heitz 2018 GGX Visible Normal Distribution Function (VNDF) importance sampling in tangent space (Z = normal)
inline float3 sampleGGXVNDF(float3 Ve, float alpha, float u1, float u2) {
    float3 Vh = ptSafeNormalize(float3(alpha * Ve.x, alpha * Ve.y, max(Ve.z, 1e-5f)), float3(0.0f, 0.0f, 1.0f));
    float lensq = Vh.x * Vh.x + Vh.y * Vh.y;
    float3 T1 = (lensq > 1e-7f) ? float3(-Vh.y, Vh.x, 0.0f) * rsqrt(lensq) : float3(1.0f, 0.0f, 0.0f);
    float3 T2 = cross(Vh, T1);

    float r = sqrt(saturate(u1));
    float phi = 2.0f * kPTPi * u2;
    float t1 = r * cos(phi);
    float t2 = r * sin(phi);
    // Evaluate (1 - Vh.z) / 2 without losing the tilt of a polished lobe.
    float e = 0.5f * lensq / (1.0f + Vh.z);
    float s = 1.0f - e;
    // Preserve the sampled disk radius instead of subtracting two rounded
    // squares from one. With h^2 = 1 - t1^2, h^2 - (e*h + s*t2)^2
    // equals s * (1 - u1 + e * (h - t2)^2).
    float d = 1.0f - saturate(u1);
    float h = sqrt(d + t2 * t2);
    float gap = h - t2;
    float z2 = s * (d + e * gap * gap);
    t2 = e * h + s * t2;

    float3 Nh = t1 * T1 + t2 * T2 + sqrt(max(0.0f, z2)) * Vh;
    return ptSafeNormalize(float3(alpha * Nh.x, alpha * Nh.y, max(0.0f, Nh.z)), float3(0.0f, 0.0f, 1.0f));
}

// Cosine-weighted hemisphere sampling around local +Z
inline float3 sampleCosineHemisphere(float u1, float u2) {
    float r = sqrt(saturate(u1));
    float phi = 2.0f * kPTPi * u2;
    float x = r * cos(phi);
    float y = r * sin(phi);
    float z = sqrt(max(0.0f, 1.0f - u1));
    return float3(x, y, z);
}

static inline float3 ptEvalThinFilmIridescence(float cosThetaI, float thicknessNM, float filmIOR) {
    float sin2I = max(0.0f, 1.0f - cosThetaI * cosThetaI);
    float sin2T = sin2I / max(filmIOR * filmIOR, 1.01f);
    float cosThetaT = sqrt(max(0.0f, 1.0f - sin2T));
    float opd = 2.0f * filmIOR * thicknessNM * cosThetaT;
    float3 lambdaNM = float3(650.0f, 532.0f, 450.0f);
    float3 phase = (2.0f * 3.14159265f * opd) / lambdaNM + float3(3.14159265f);
    float3 irid = 0.5f + 0.5f * cos(phase);
    return clamp(irid * 0.92f + float3(0.08f), float3(0.05f), float3(1.0f));
}

// GroomGeometry increases V from root to tip. Recover dP/dV on either
// triangle of the tube, including mirrored UVs. A missing UV falls back
// to the geometric edge projected onto the shading plane.
inline float3 ptFiberAxis(PTVertex a, PTVertex b, PTVertex c, float3 ab, float3 ac, float3 N, float3 fallback) {
    float2 u = float2(b.positionAndU.w - a.positionAndU.w, b.normalAndV.w - a.normalAndV.w);
    float2 v = float2(c.positionAndU.w - a.positionAndU.w, c.normalAndV.w - a.normalAndV.w);
    float det = u.x * v.y - u.y * v.x;
    float3 along = abs(det) > 1e-12f ? (ac * u.x - ab * v.x) / det : ab;
    return ptSafeNormalize(abs(det) > 1e-12f ? along : along - N * dot(N, along), fallback);
}

// A strand intercepts light across its width. Integrate in sin(inclination)
// and azimuth around the tangent, independent of how the tube is tessellated.
// The Gaussian integrates to at most one over [-1,1]. At the poles the
// projected width vanishes instead of amplifying an end-on ray.
inline float ptFiberLongitudinal(float residual, float width) {
    float x = residual / width;
    return (0.39894228f / width) * exp(-0.5f * x * x);
}

// Attenuate at both walls of a closed fibre. The straight component
// decays exponentially with optical depth. Rougher fibres return more
// of the light outside the narrow forward cone. Continue to the next
// representable distance so a nearby opaque strand or skin still wins.
inline bool ptIsCurve(PTSubmeshMeta sm) { return sm.overlaps == 0xffffffffu; }

// Hair tint is a transmittance at a reference radius of 70 micrometres.
// Scale optical depth along the taper in groom space. Bound the ratio so
// subpixel ends retain a surface reflection. Triangle hair has no radius.
inline float ptFiberDepth(float radius) {
    return radius > 0.0f ? clamp(radius / 0.000070f, 0.24f, 2.25f) : 1.0f;
}

inline float3 ptFiberThrough(float3 tint, float rough, float radius = 0.0f) {
    float3 wall = sqrt(saturate(tint)) * (0.86f - 0.26f * saturate(rough));
    return radius > 0.0f ? pow(wall, float3(ptFiberDepth(radius))) : wall;
}

// Native strand materials are uniform across U. Store the two endpoint
// radii in its place and restore the original U=0.5 for all UV consumers.
inline float ptShadowRadius(PTSubmeshMeta sm, uint primitive, float t,
                            device const PTVertex* vertices, device const uint* indices) {
    if (!ptIsCurve(sm)) return 0.0f;
    uint start = sm.indexOffset + primitive * 3u;
    return mix(vertices[sm.vertexOffset + indices[start]].positionAndU.w,
               vertices[sm.vertexOffset + indices[start+1u]].positionAndU.w, t);
}


inline float3 ptFiberDirect(float3 base, float3 N, float3 V, float3 L, float3 axis, float rough,
                            float3 surface, thread float3& diffuse, float radius = 0.0f) {
    float sv = clamp(dot(axis, V), -1.0f, 1.0f);
    float sl = clamp(dot(axis, L), -1.0f, 1.0f);
    float cv = sqrt(saturate(1.0f - sv * sv));
    float cl = sqrt(saturate(1.0f - sl * sl));
    float az = clamp((dot(L, V) - sl * sv) / max(cv * cl, 1e-5f), -1.0f, 1.0f);
    float r = saturate(rough);
    bool roundHair = radius > 0.0f;
    float sigma = roundHair ? 0.028f + 0.25f * r : 0.045f + 0.30f * r;
    float tilt = 0.075f * cv;
    float sum = sl + sv;

    // Opposite cuticle shifts for white surface reflection and the broader
    // internally reflected colour. Transmission favours the far side.
    float R = ptFiberLongitudinal(sum + tilt, sigma) * (1.0f + az) / (2.0f * M_PI_F);
    float TT = ptFiberLongitudinal(sum, 1.5f * sigma) * (1.0f - az) / (2.0f * M_PI_F);
    float TRT = ptFiberLongitudinal(sum - 1.5f * tilt, 2.0f * sigma) * (1.0f + 0.85f * az) / (2.0f * M_PI_F);
    float broad = ptFiberLongitudinal(sum, 0.45f + 0.18f * r) * (1.0f + 0.55f * az) / (2.0f * M_PI_F);
    float f = 0.046f + 0.954f * pow(1.0f - cv, 5.0f);
    float3 tint = saturate(base);
    if (roundHair) {
        // The centre chord carries more colour than a glancing one. Shift
        // energy from the broad return to forward and internal scattering.
        float chord = clamp(abs(dot(N, V)) / max(cv, 1e-5f), 0.35f, 1.0f);
        float3 absorb = pow(tint, float3(ptFiberDepth(radius) * chord));
        float3 forward = sqrt(absorb);
        diffuse = (1.0f - f) * cl * forward * (0.29f * broad + 0.27f * TT);
        return diffuse + cl * (f * R + (1.0f - f) * 0.44f * absorb * TRT);
    }
    float3 trans = sqrt(tint);
    float3 pigment = (1.0f - f) * cl * (0.52f * trans * broad + 0.17f * trans * TT);
    diffuse = pigment;
    return pigment + cl * (f * R + (1.0f - f) * 0.31f * tint * TRT);
}


// Evaluate direct PBR 2.0 BRDF * NdotL for Next Event Estimation (NEE)
inline float3 evaluateDirectBRDF(
    float3 N,
    float3 V,
    float3 L,
    float3 baseColor,
    float metallic,
    float roughness,
    float clearcoatFactor,
    float clearcoatRoughness,
    float transmissionFactor,
    float ior,
    float3 sheenColor,
    float sheenRoughness,
    float iridescenceFactor,
    float iridescenceThicknessNM,
    float3 tangent,
    float anisotropy,
    bool calibrated, float4 energy, thread float3& diffuseContribution
) {
    diffuseContribution = float3(0);
    float NdotV = max(dot(N, V), 1e-4f);
    float NdotL = max(dot(N, L), 0.0f);
    if (NdotL <= 1e-5f) {
        return float3(0.0f);
    }

    float3 H = ptSafeNormalize(V + L, N);
    float NdotH = max(dot(N, H), 0.0f);
    float HdotV = max(dot(H, V), 0.0f);

    float alpha = max(roughness * roughness, 0.0025f);
    float f0Dielectric = pow((ior - 1.0f) / (ior + 1.0f), 2.0f);
    float3 F0 = mix(float3(f0Dielectric), baseColor, metallic);
    if (iridescenceFactor > 1e-4f) {
        float3 iridSpec = ptEvalThinFilmIridescence(HdotV, clamp(iridescenceThicknessNM, 100.0f, 1200.0f), 1.42f);
        float3 iridF0 = mix(iridSpec * 0.85f, F0 * iridSpec * 1.45f, metallic);
        F0 = mix(F0, clamp(iridF0, float3(0.02f), float3(1.0f)), iridescenceFactor);
    }

    float D = anisotropy > 0.0f
        ? surfaceDistribution(N, tangent, cross(N, tangent), H, roughness, anisotropy)
        : ptDistributionGGX(NdotH, alpha, calibrated);
    float G = ptSmithG2GGX(NdotV, NdotL, alpha);
    float3 F = ptFresnelSchlick(HdotV, F0);
    if (calibrated && iridescenceFactor == 0.0f)
        F = ptSurfaceFresnel(HdotV, baseColor, metallic, ior);
    if (calibrated && transmissionFactor > 1e-3f) {
        float glassF = ptInterfaceReflectance(HdotV, 1.0f / ior);
        F = mix(F, float3(glassF), transmissionFactor);
    }

    float3 diffuseF = calibrated && iridescenceFactor == 0.0f
        ? float3(energy.w) : F;
    float3 kD = (1.0f - diffuseF) * (1.0f - metallic) * (1.0f - transmissionFactor);
    float3 diffuse = (kD * baseColor) * kPTInvPi;
    float3 specular = energy.rgb * (D * G * F) / max(4.0f * NdotV * NdotL, 1e-5f);
    float3 brdf = diffuse + specular;

    float sheenMax = max(sheenColor.r, max(sheenColor.g, sheenColor.b));
    if (sheenMax > 1e-5f) {
        float Dsh = ptDistributionCharlie(NdotH, sheenRoughness);
        float Vsh = ptVisibilityAshikhmin(NdotV, NdotL);
        float3 sheenLobe = sheenColor * (Dsh * Vsh);
        float sheenScale = saturate(1.0f - sheenMax * (0.15f + 0.35f * pow(1.0f - NdotV, 2.0f)));
        if (calibrated) {
            float3 fibers = ptSheenBalance(NdotV, sheenRoughness, sheenMax);
            sheenLobe *= fibers.x;
            sheenScale = fibers.y;
        }
        brdf = brdf * sheenScale + sheenLobe;
        diffuse *= sheenScale;
    }

    float3 contrib = brdf * NdotL;

    if (clearcoatFactor > 1e-5f) {
        float alphaCC = max(clearcoatRoughness * clearcoatRoughness, 0.0025f);
        float Fc = ptFresnelSchlickScalar(HdotV, 0.04f) * clearcoatFactor;
        float Dc = ptDistributionGGX(NdotH, alphaCC, calibrated);
        float Gc = ptSmithG2GGX(NdotV, NdotL, alphaCC);
        float ccSpec = (Dc * Gc * Fc) / max(4.0f * NdotV * NdotL, 1e-5f);
        contrib = contrib * (1.0f - Fc) + float3(ccSpec) * NdotL;
        diffuse *= 1.0f - Fc;
    }

    diffuseContribution = diffuse * NdotL;
    return contrib;
}

inline float3 ptAcesFilmicToneMap(float3 x) {
    const float a = 2.51f;
    const float b = 0.03f;
    const float c = 2.43f;
    const float d = 0.59f;
    const float e = 0.14f;
    return saturate((x * (a * x + b)) / (x * (c * x + d) + e));
}

inline float3 ptAgxDefaultContrastApprox(float3 x) {
    float3 x2 = x * x;
    float3 x4 = x2 * x2;
    return 15.5f * x4 * x2
         - 40.14f * x4 * x
         + 31.96f * x4
         - 6.868f * x2 * x
         + 0.4298f * x2
         + 0.1191f * x
         - 0.00232f;
}

inline float3 ptAgxCinemaToneMap(float3 val) {
    const float3x3 agxMat = float3x3(
        float3(0.842479062253094f, 0.0423282422610123f, 0.0423756549057051f),
        float3(0.0784335999999992f, 0.878468636469772f, 0.0784336f),
        float3(0.0792237451477643f, 0.0791661274605434f, 0.879142973793104f)
    );
    const float3x3 agxMatInv = float3x3(
        float3(1.19687900512017f, -0.0528968517574562f, -0.0529716355144438f),
        float3(-0.0980208811401368f, 1.15190312990417f, -0.0980434501171241f),
        float3(-0.0990297440797205f, -0.0989611768448433f, 1.15107367264116f)
    );
    const float minEv = -12.47393f;
    const float maxEv = 4.026069f;
    val = agxMat * max(val, float3(1e-10f));
    val = clamp(log2(val), minEv, maxEv);
    val = (val - minEv) / (maxEv - minEv);
    val = ptAgxDefaultContrastApprox(val);
    val = agxMatInv * val;
    // ptAgxDefaultContrastApprox outputs display-referred (~2.2 gamma); convert back to linear before ptLinearToSRGB
    val = pow(max(val, float3(0.0f)), float3(2.32f));
    return saturate(val);
}

inline float3 ptNeutralPBRToneMap(float3 color) {
    const float startCompression = 0.76f;
    const float desaturation = 0.15f;
    float x = min(color.r, min(color.g, color.b));
    float offset = (x < 0.08f) ? (x - 6.25f * x * x) : 0.04f;
    color = max(color - offset, float3(0.0f));
    float peak = max(color.r, max(color.g, color.b));
    if (peak < startCompression) {
        return saturate(color);
    }
    float d = 1.0f - startCompression;
    float newPeak = 1.0f - (d * d) / (peak + d - startCompression);
    color *= newPeak / max(peak, 1e-6f);
    float g = 1.0f - 1.0f / (desaturation * (peak - newPeak) + 1.0f);
    return saturate(mix(color, float3(newPeak), g));
}

inline float3 ptApplySelectedToneMap(float3 linearColor, uint toneMapperCode) {
    if (toneMapperCode == 1u) {
        return ptAgxCinemaToneMap(linearColor);
    } else if (toneMapperCode == 2u) {
        return ptNeutralPBRToneMap(linearColor);
    }
    return ptAcesFilmicToneMap(linearColor);
}

inline float ptLinearToSRGBChannel(float c) {
    float v = saturate(c);
    if (v <= 0.0031308f) {
        return v * 12.92f;
    }
    return 1.055f * pow(v, 1.0f / 2.4f) - 0.055f;
}

inline float3 ptLinearToSRGB(float3 c) {
    return float3(
        ptLinearToSRGBChannel(c.x),
        ptLinearToSRGBChannel(c.y),
        ptLinearToSRGBChannel(c.z)
    );
}

// How far apart neighboring pixels look, in radians, or in meters without perspective.
inline float3 agxDefaultContrastApprox(float3 x) {
    float3 x2 = x * x;
    float3 x4 = x2 * x2;
    return 15.5f * x4 * x2
         - 40.14f * x4 * x
         + 31.96f * x4
         - 6.868f * x2 * x
         + 0.4298f * x2
         + 0.1191f * x
         - 0.00232f;
}

// The light that a film curve turns into `shown`, as in the shaders of the working view.
inline float3 beforeToneMap(float3 shown, uint toneMapperCode) {
    // Brighter than white fades to white and keeps its hue on the way.
    float peak = max(shown.r, max(shown.g, shown.b));
    if (peak > 1.0f) shown = mix(shown / peak, float3(1.0f), min(0.22f * (peak - 1.0f), 0.85f));
    float3 y = clamp(shown, 0.0f, 0.995f);
    if (toneMapperCode == 1u) {
        const float3x3 agxMat = float3x3(
            float3(0.842479062253094f, 0.0423282422610123f, 0.0423756549057051f),
            float3(0.0784335999999992f, 0.878468636469772f, 0.0784336f),
            float3(0.0792237451477643f, 0.0791661274605434f, 0.879142973793104f));
        const float3x3 agxMatInv = float3x3(
            float3(1.19687900512017f, -0.0528968517574562f, -0.0529716355144438f),
            float3(-0.0980208811401368f, 1.15190312990417f, -0.0980434501171241f),
            float3(-0.0990297440797205f, -0.0989611768448433f, 1.15107367264116f));
        float3 want = agxMat * pow(y, float3(1.0f / 2.32f)), low = float3(0.0f), high = float3(1.0f);
        for (uint k = 0u; k < 14u; ++k) {
            float3 middle = 0.5f * (low + high);
            bool3 less = agxDefaultContrastApprox(middle) < want;
            low = select(low, middle, less);
            high = select(middle, high, less);
        }
        return max(agxMatInv * exp2(0.5f * (low + high) * (4.026069f + 12.47393f) - 12.47393f), 0.0f);
    }
    if (toneMapperCode == 2u) {
        // Close to full brightness this curve always adds white. A strong color stays a little darker there and keeps its hue.
        float top = max(y.r, max(y.g, y.b)), pale = min(y.r, min(y.g, y.b)) / max(top, 1e-4f);
        float most = 1.0f - 0.0576f / (pale / (0.15f * max(1.0f - pale, 1e-3f)) + 0.24f);
        if (top > most) { y *= most / top; top = most; }
        if (top >= 0.76f) {
            float was = 0.24f * 0.24f / (1.0f - top) - 0.24f + 0.76f, g = 1.0f - 1.0f / (0.15f * (was - top) + 1.0f);
            y = max((y - top * g) / (1.0f - g), 0.0f) * was / top;
        }
        float least = min(y.r, min(y.g, y.b));
        return y + (least < 0.04f ? sqrt(least / 6.25f) - least : 0.04f);
    }
    float3 a = 2.51f - 2.43f * y, b = 0.03f - 0.59f * y;
    return (sqrt(b * b + 4.0f * a * 0.14f * y) - b) / (2.0f * a);
}

inline float ptPixelStep(constant PTFrameUniforms& params) {
    float4 a = params.invViewProjMatrix * float4(0.0f, 0.0f, 1.0f, 1.0f);
    float4 b = params.invViewProjMatrix * float4(0.0f, 2.0f / float(max(params.tileInfo.w, 1u)), 1.0f, 1.0f);
    float3 pa = a.xyz / (abs(a.w) > 1e-6f ? a.w : 1.0f), pb = b.xyz / (abs(b.w) > 1e-6f ? b.w : 1.0f);
    if (params.camForwardAndOrthoFlag.w > 0.5f) return length(pb - pa);
    return length(normalize(pb) - normalize(pa));
}

inline float2 ptInterpolateHitUV(
    uint4 binding,
    device const float2* coordinates,
    PTSubmeshMeta sm,
    uint primitiveID,
    float2 bary,
    device const PTVertex* vertices,
    device const uint* indices
) {
    uint triBase = sm.indexOffset + primitiveID * 3u;
    uint i0 = indices[triBase + 0u];
    uint i1 = indices[triBase + 1u];
    uint i2 = indices[triBase + 2u];

    PTVertex v0 = vertices[sm.vertexOffset + i0];
    PTVertex v1 = vertices[sm.vertexOffset + i1];
    PTVertex v2 = vertices[sm.vertexOffset + i2];

    float w0 = max(0.0f, 1.0f - bary.x - bary.y);
    float w1 = bary.x;
    float w2 = bary.y;

    if (ptIsCurve(sm)) v0.positionAndU.w = v1.positionAndU.w = v2.positionAndU.w = 0.5f;
    float2 uv0 = mapUV(binding, i0, float2(v0.positionAndU.w, v0.normalAndV.w), coordinates);
    float2 uv1 = mapUV(binding, i1, float2(v1.positionAndU.w, v1.normalAndV.w), coordinates);
    float2 uv2 = mapUV(binding, i2, float2(v2.positionAndU.w, v2.normalAndV.w), coordinates);
    return uv0 * w0 + uv1 * w1 + uv2 * w2;
}

inline float4 ptPointColor(uint4 binding, device const float2* coordinates, PTSubmeshMeta sm, uint primitiveID,
                           float2 bary, device const uint* indices) {
    if (binding.x >= 0xfffffffeu) return float4(1.0f);
    uint base = sm.indexOffset + primitiveID * 3u;
    return pointColorAt(binding, indices[base], coordinates) * max(0.0f, 1.0f - bary.x - bary.y)
         + pointColorAt(binding, indices[base + 1u], coordinates) * bary.x
         + pointColorAt(binding, indices[base + 2u], coordinates) * bary.y;
}

// V3.8 Built-in 3D procedural surface patterns (exact parity with real-time Metal shader)
static inline float ptProcHash3(float3 p) {
    p = fract(p * 0.1031f);
    p += dot(p, p.yzx + 33.33f);
    return fract((p.x + p.y) * p.z);
}

static inline float ptProcNoise3(float3 p) {
    float3 i = floor(p);
    float3 f = fract(p);
    f = f * f * (3.0f - 2.0f * f);
    float n000 = ptProcHash3(i + float3(0.0f, 0.0f, 0.0f));
    float n100 = ptProcHash3(i + float3(1.0f, 0.0f, 0.0f));
    float n010 = ptProcHash3(i + float3(0.0f, 1.0f, 0.0f));
    float n110 = ptProcHash3(i + float3(1.0f, 1.0f, 0.0f));
    float n001 = ptProcHash3(i + float3(0.0f, 0.0f, 1.0f));
    float n101 = ptProcHash3(i + float3(1.0f, 0.0f, 1.0f));
    float n011 = ptProcHash3(i + float3(0.0f, 1.0f, 1.0f));
    float n111 = ptProcHash3(i + float3(1.0f, 1.0f, 1.0f));
    float nx00 = mix(n000, n100, f.x);
    float nx10 = mix(n010, n110, f.x);
    float nx01 = mix(n001, n101, f.x);
    float nx11 = mix(n011, n111, f.x);
    float nxy0 = mix(nx00, nx10, f.y);
    float nxy1 = mix(nx01, nx11, f.y);
    return mix(nxy0, nxy1, f.z);
}

static inline float ptProcFBM3(float3 p) {
    float sum = 0.0f;
    float amp = 0.5f;
    for (int i = 0; i < 4; ++i) {
        sum += amp * ptProcNoise3(p);
        p = p * 2.03f + float3(17.1f, 31.7f, 11.3f);
        amp *= 0.5f;
    }
    return sum;
}

static inline float3 ptApplyProceduralSurfacePattern(
    uint patternCode,
    float scale,
    float3 metricLocalPos,
    thread float3& baseColor,
    thread float& roughness
) {
    if (patternCode == 0u) {
        return float3(0.0f);
    }
    float s = clamp(scale, 0.05f, 100.0f);
    float3 p = metricLocalPos * s + float3(0.0017f, 0.0031f, 0.0023f);

    if (patternCode == 1u) {
        float n = ptProcFBM3(p * 1.15f);
        float nFine = ptProcFBM3(p * 3.6f + float3(5.2f, 1.3f, 2.7f));
        float veinPhase = sin((p.x * 1.85f + p.y * 0.85f + p.z * 1.35f) + n * 5.4f);
        float vein = pow(1.0f - abs(veinPhase), 5.0f);
        float microVein = pow(1.0f - abs(sin((p.x * 3.1f - p.z * 2.3f) + nFine * 4.2f)), 9.0f);
        float veinMask = saturate(vein * 0.82f + microVein * 0.45f);
        float lum = dot(baseColor, float3(0.2126f, 0.7152f, 0.0722f));
        float3 veinColor = (lum > 0.18f)
            ? (baseColor * float3(0.38f, 0.40f, 0.45f))
            : mix(baseColor, float3(0.76f, 0.67f, 0.50f), 0.75f);
        baseColor = mix(baseColor * (0.93f + 0.14f * nFine), veinColor, veinMask);
        roughness = clamp(roughness + veinMask * 0.12f - (nFine - 0.5f) * 0.04f, 0.03f, 0.96f);
    } else if (patternCode == 2u) {
        float warp = ptProcFBM3(p * float3(0.65f, 1.5f, 1.5f));
        float ringCoord = length(p.yz + float2(warp * 0.48f, ptProcNoise3(p * 0.9f) * 0.32f)) * 4.0f + warp * 2.5f;
        float rFrac = fract(ringCoord);
        float grain = smoothstep(0.0f, 0.22f, rFrac) * (1.0f - smoothstep(0.72f, 1.0f, rFrac));
        float fiber = ptProcNoise3(p * float3(1.8f, 18.0f, 18.0f));
        float3 darkWood = baseColor * float3(0.44f, 0.39f, 0.34f);
        float3 lightWood = baseColor * float3(1.16f, 1.12f, 1.04f);
        baseColor = mix(darkWood, lightWood, grain) * (0.90f + 0.20f * fiber);
        roughness = clamp(roughness + (1.0f - grain) * 0.14f + (fiber - 0.5f) * 0.06f, 0.05f, 0.96f);
    } else if (patternCode == 3u) {
        float3 cell = floor(p);
        float3 f = fract(p);
        float parity = fmod(abs(cell.x + cell.y + cell.z), 2.0f);
        float marbleMicro = 0.92f + 0.16f * ptProcFBM3(p * 2.2f);
        float3 lightTile = baseColor * marbleMicro;
        float3 darkTile = (baseColor * 0.11f + float3(0.012f, 0.013f, 0.016f)) * marbleMicro;
        float3 tileCol = (parity < 0.5f) ? lightTile : darkTile;
        float edgeX = min(f.x, 1.0f - f.x);
        float edgeZ = min(f.z, 1.0f - f.z);
        float edgeY = min(f.y, 1.0f - f.y);
        float eMin1 = min(edgeX, min(edgeY, edgeZ));
        float eMax = max(edgeX, max(edgeY, edgeZ));
        float eMid = edgeX + edgeY + edgeZ - eMin1 - eMax;
        float groutDist = (eMin1 < 0.008f) ? eMid : eMin1;
        float grout = 1.0f - smoothstep(0.014f, 0.028f, groutDist);
        float3 groutCol = baseColor * 0.28f + float3(0.04f);
        baseColor = mix(tileCol, groutCol, grout);
        roughness = clamp(mix(roughness + ((parity >= 0.5f) ? 0.04f : 0.0f), 0.78f, grout), 0.03f, 0.96f);
    } else if (patternCode == 4u) {
        float streak1 = ptProcNoise3(p * float3(0.7f, 24.0f, 24.0f));
        float streak2 = ptProcNoise3(p * float3(2.1f, 52.0f, 52.0f) + float3(3.1f, 7.4f, 1.9f));
        float brush = streak1 * 0.65f + streak2 * 0.35f;
        baseColor = saturate(baseColor * (0.85f + 0.26f * brush));
        roughness = clamp(roughness + (brush - 0.5f) * 0.18f, 0.04f, 0.92f);
    } else if (patternCode == 5u) {
        float3 tp = p * 2.4f;
        float3 baseCell = floor(tp - 0.5f);
        float minDist = 10.0f;
        float bestHash = 0.0f;
        for (int dz = 0; dz <= 1; ++dz) {
            for (int dy = 0; dy <= 1; ++dy) {
                for (int dx = 0; dx <= 1; ++dx) {
                    float3 c = baseCell + float3(float(dx), float(dy), float(dz));
                    float h1 = ptProcHash3(c);
                    float h2 = ptProcHash3(c + float3(19.3f, 7.1f, 3.7f));
                    float h3 = ptProcHash3(c + float3(41.7f, 13.9f, 29.1f));
                    float3 jitterPos = c + float3(0.18f + 0.64f * h1, 0.18f + 0.64f * h2, 0.18f + 0.64f * h3);
                    float d = length(tp - jitterPos);
                    if (d < minDist) {
                        minDist = d;
                        bestHash = h1;
                    }
                }
            }
        }
        float chipEdge = 0.34f + 0.08f * ptProcNoise3(tp * 2.8f);
        float isChip = 1.0f - smoothstep(chipEdge - 0.04f, chipEdge + 0.02f, minDist);
        float3 chipPalette;
        if (bestHash < 0.22f) {
            chipPalette = float3(0.58f, 0.22f, 0.14f);
        } else if (bestHash < 0.44f) {
            chipPalette = float3(0.11f, 0.12f, 0.14f);
        } else if (bestHash < 0.66f) {
            chipPalette = float3(0.76f, 0.62f, 0.34f);
        } else if (bestHash < 0.84f) {
            chipPalette = float3(0.28f, 0.38f, 0.32f);
        } else {
            chipPalette = float3(0.86f, 0.84f, 0.80f);
        }
        float matrixSpeckle = 0.94f + 0.12f * ptProcNoise3(tp * 5.0f);
        baseColor = mix(baseColor * matrixSpeckle, chipPalette, isChip * 0.88f);
        roughness = clamp(mix(roughness + 0.08f, max(roughness - 0.10f, 0.06f), isChip), 0.04f, 0.96f);
    } else if (patternCode == 6u) {
        // V4.3 Architectural Running-Bond Ashlar Stone / Brick Masonry
        float courseY = p.y * 2.2f;
        float row = floor(courseY);
        float rowFrac = fract(courseY);
        float stagger = fmod(abs(row), 2.0f) * 0.5f;
        float horiz = (p.x + p.z) * 1.05f + stagger;
        float col = floor(horiz);
        float colFrac = fract(horiz);
        float mortarY = 1.0f - smoothstep(0.035f, 0.075f, min(rowFrac, 1.0f - rowFrac));
        float mortarX = 1.0f - smoothstep(0.025f, 0.058f, min(colFrac, 1.0f - colFrac));
        float mortar = saturate(max(mortarY, mortarX));
        float blockHash = ptProcHash3(float3(col, row, floor(p.x - p.z) * 0.25f));
        float stoneGrain = 0.86f + 0.28f * ptProcFBM3(p * 3.8f);
        float3 tintVar = mix(float3(0.82f, 0.80f, 0.77f), float3(1.16f, 1.12f, 1.05f), blockHash);
        float3 stoneCol = saturate(baseColor * tintVar * stoneGrain);
        float3 mortarCol = baseColor * 0.36f + float3(0.035f, 0.034f, 0.032f);
        baseColor = mix(stoneCol, mortarCol, mortar);
        roughness = clamp(mix(roughness + (blockHash - 0.5f) * 0.12f, 0.92f, mortar), 0.15f, 0.98f);
    } else if (patternCode == 7u) {
        // V4.3 High-Tech 2x2 Twill Woven Carbon Fiber
        float2 uvW = float2(p.x + p.y * 0.5f, p.z + p.y * 0.5f) * 4.5f;
        float2 cell = floor(uvW);
        float2 f = fract(uvW);
        float twill = fmod(abs(cell.x + cell.y), 4.0f);
        bool isWarp = (twill < 2.0f);
        float strand = isWarp ? sin(f.x * 3.14159265f) : sin(f.y * 3.14159265f);
        float micro = 0.78f + 0.36f * strand;
        float weaveShade = isWarp ? (0.85f * micro) : (1.28f * micro);
        baseColor = saturate(baseColor * weaveShade);
        roughness = clamp(isWarp ? (roughness + 0.10f) : max(roughness - 0.09f, 0.08f), 0.06f, 0.88f);
    } else if (patternCode == 8u) {
        // V4.8 Analytical Ocean / Lake Multi-Directional Capillary Wave Ripples
        float w1 = sin(p.x * 2.1f + p.z * 1.4f);
        float w2 = sin(-p.x * 1.3f + p.z * 2.7f + 1.1f);
        float w3 = sin(p.x * 4.4f - p.z * 3.1f + ptProcNoise3(p * 1.2f) * 2.5f);
        float crest = saturate(0.5f + 0.25f * w1 + 0.15f * w2 + 0.12f * w3);
        baseColor = saturate(baseColor * (0.90f + 0.22f * crest));
        roughness = clamp(roughness + (1.0f - crest) * 0.025f, 0.012f, 0.22f);
    } else if (patternCode == 9u) {
        // V4.8 Artisan Hand-Hammered Metal Planishing Dimples (3D cellular Voronoi)
        float3 cellBase = floor(p * 3.4f);
        float3 f = fract(p * 3.4f);
        float minD = 4.0f;
        for (int dx = -1; dx <= 1; ++dx) {
            for (int dy = -1; dy <= 1; ++dy) {
                for (int dz = -1; dz <= 1; ++dz) {
                    float3 nb = float3(float(dx), float(dy), float(dz));
                    float3 id = cellBase + nb;
                    float3 rnd = float3(
                        ptProcHash3(id + float3(1.1f, 3.7f, 5.3f)),
                        ptProcHash3(id + float3(7.3f, 2.9f, 1.7f)),
                        ptProcHash3(id + float3(4.1f, 8.3f, 6.1f))
                    );
                    float d = length(nb + 0.20f + 0.60f * rnd - f);
                    minD = min(minD, d);
                }
            }
        }
        float dimple = saturate(minD);
        baseColor = saturate(baseColor * (0.92f + 0.18f * dimple));
        roughness = clamp(roughness + (1.0f - dimple) * 0.08f, 0.06f, 0.65f);
    } else if (patternCode == 10u) {
        // V5.0 Architectural / Sci-Fi Hexagonal Honeycomb Tile Mosaic
        float2 uvH = float2(p.x + p.y * 0.5f, p.z + p.y * 0.8660254f) * 2.2f;
        float2 r = float2(1.0f, 1.7320508f);
        float2 h = r * 0.5f;
        float2 a = uvH - r * floor(uvH / r) - h;
        float2 b = (uvH - h) - r * floor((uvH - h) / r) - h;
        float2 gv = (dot(a, a) < dot(b, b)) ? a : b;
        float2 cellID = floor((uvH - gv) * 2.0f + 0.5f);
        float edgeDist = 0.5f - max(dot(abs(gv), normalize(r)), abs(gv.x));
        float grout = 1.0f - smoothstep(0.025f, 0.075f, edgeDist);
        float cellRand = ptProcHash3(float3(cellID.x, cellID.y, 13.7f));
        float3 tileCol = saturate(baseColor * (0.78f + 0.42f * cellRand));
        float3 groutCol = baseColor * 0.28f + float3(0.04f, 0.04f, 0.045f);
        baseColor = mix(tileCol, groutCol, grout);
        roughness = clamp(mix(roughness + (cellRand - 0.5f) * 0.10f, 0.86f, grout), 0.06f, 0.94f);
    } else if (patternCode == 11u) {
        // V5.2 Cathedral Voronoi Leaded Stained-Glass Jewel Mosaic
        float3 q = p * 2.1f;
        float3 cellBase = floor(q);
        float3 f = fract(q);
        float d1 = 8.0f;
        float d2 = 8.0f;
        float3 bestID = cellBase;
        for (int dx = -1; dx <= 1; ++dx) {
            for (int dy = -1; dy <= 1; ++dy) {
                for (int dz = -1; dz <= 1; ++dz) {
                    float3 nb = float3(float(dx), float(dy), float(dz));
                    float3 id = cellBase + nb;
                    float3 rnd = float3(
                        ptProcHash3(id + float3(2.3f, 5.1f, 1.7f)),
                        ptProcHash3(id + float3(6.7f, 1.9f, 4.3f)),
                        ptProcHash3(id + float3(3.7f, 8.1f, 2.9f))
                    );
                    float d = length(nb + 0.16f + 0.68f * rnd - f);
                    if (d < d1) {
                        d2 = d1;
                        d1 = d;
                        bestID = id;
                    } else if (d < d2) {
                        d2 = d;
                    }
                }
            }
        }
        float edge = d2 - d1;
        float lead = 1.0f - smoothstep(0.055f, 0.115f, edge);
        float h = ptProcHash3(bestID + float3(11.3f, 4.7f, 9.1f));
        float3 jewel = (h < 0.17f) ? float3(0.88f, 0.10f, 0.16f) :
                       (h < 0.34f) ? float3(0.08f, 0.30f, 0.92f) :
                       (h < 0.51f) ? float3(0.06f, 0.74f, 0.38f) :
                       (h < 0.68f) ? float3(0.98f, 0.64f, 0.08f) :
                       (h < 0.84f) ? float3(0.58f, 0.14f, 0.86f) :
                                     float3(0.06f, 0.78f, 0.84f);
        float mottle = 0.82f + 0.34f * ptProcNoise3(p * 5.2f);
        float3 paneCol = saturate(mix(jewel, baseColor * (0.70f + 0.60f * h), 0.24f) * mottle);
        float3 leadCol = float3(0.055f, 0.060f, 0.068f);
        baseColor = mix(paneCol, leadCol, lead);
        roughness = clamp(mix(roughness * 0.75f + 0.03f, 0.44f, lead), 0.02f, 0.85f);
    } else if (patternCode == 12u) {
        // V5.3 Hand-Forged Layered Damascus Steel Wave Bands (bright silver-nickel vs acid-etched dark carbon folds)
        float3 q = p * float3(2.8f, 6.2f, 6.2f);
        float w1 = ptProcFBM3(q * 0.65f);
        float w2 = ptProcFBM3(q * 1.45f + float3(w1 * 1.8f, -w1 * 1.4f, w1 * 1.2f));
        float folds = sin((q.x * 1.4f + q.y * 2.6f + q.z * 2.1f) + w1 * 7.5f + w2 * 4.2f);
        float ribbon = smoothstep(-0.25f, 0.35f, folds);
        float micro = sin((q.x * 3.8f - q.y * 4.2f) + w2 * 9.0f) * 0.5f + 0.5f;
        float band = saturate(ribbon * 0.78f + micro * 0.22f);
        float3 etchedSteel = baseColor * float3(0.32f, 0.35f, 0.40f);
        float3 brightSteel = saturate(baseColor * float3(1.18f, 1.20f, 1.24f));
        baseColor = mix(etchedSteel, brightSteel, band);
        roughness = clamp(mix(roughness + 0.14f, max(roughness * 0.58f, 0.05f), band), 0.04f, 0.65f);
    } else if (patternCode == 13u) {
        // V5.4 Cybernetic Gold-on-Substrate PCB Circuit Traces & Plated Solder Via Pads
        float2 uvC = float2(p.x + p.y * 0.7071f, p.z + p.y * 0.7071f) * 3.2f;
        float2 cell = floor(uvC);
        float2 f = fract(uvC);
        float h = ptProcHash3(float3(cell.x, cell.y, 19.3f));
        float h2 = ptProcHash3(float3(cell.x + 7.1f, cell.y - 3.3f, 5.7f));
        float dLineH = abs(f.y - 0.5f);
        float dLineV = abs(f.x - 0.5f);
        float dDiag = abs((f.x - 0.5f) + ((h > 0.5f) ? (f.y - 0.5f) : -(f.y - 0.5f))) * 0.7071f;
        float traceD = (h < 0.35f) ? min(dLineH, dLineV) : ((h < 0.70f) ? min(dLineH, dDiag) : min(dLineV, dDiag));
        float traceMask = 1.0f - smoothstep(0.045f, 0.085f, traceD);
        float padDist = length(f - float2(0.5f, 0.5f));
        float viaRing = (h2 > 0.55f) ? ((1.0f - smoothstep(0.14f, 0.19f, padDist)) * smoothstep(0.055f, 0.085f, padDist)) : 0.0f;
        float copperMask = saturate(max(traceMask, viaRing));
        float subGrid = (1.0f - smoothstep(0.015f, 0.045f, min(min(f.x, 1.0f - f.x), min(f.y, 1.0f - f.y)))) * 0.25f;
        float3 substrate = baseColor * (0.72f + 0.28f * (1.0f - subGrid));
        float3 goldTrace = float3(0.95f, 0.76f, 0.30f);
        baseColor = mix(substrate, goldTrace, copperMask);
        roughness = clamp(mix(max(roughness, 0.18f), 0.12f, copperMask), 0.05f, 0.90f);
    } else if (patternCode == 14u) {
        // V5.5 Overlapping Scalloped Fish-Scale / Slate-Roof Shingles / Dragon Armor
        float2 uvS = float2((p.x + p.z) * 2.6f, p.y * 3.4f);
        float row = floor(uvS.y);
        float2 f0 = float2(fract(uvS.x + fmod(abs(row), 2.0f) * 0.5f) - 0.5f, fract(uvS.y));
        float2 f1 = float2(fract(uvS.x + fmod(abs(row + 1.0f), 2.0f) * 0.5f) - 0.5f, fract(uvS.y) - 1.0f);
        float d0 = length(float2(f0.x * 1.15f, f0.y));
        float d1 = length(float2(f1.x * 1.15f, f1.y + 0.55f));
        bool useUpper = (d1 < 0.58f);
        float dScale = useUpper ? d1 : d0;
        float2 id = useUpper ? float2(floor(uvS.x + fmod(abs(row + 1.0f), 2.0f) * 0.5f), row + 1.0f)
                             : float2(floor(uvS.x + fmod(abs(row), 2.0f) * 0.5f), row);
        float rim = smoothstep(0.46f, 0.58f, dScale);
        float cellR = ptProcHash3(float3(id.x, id.y, 29.1f));
        float3 scaleCol = saturate(baseColor * (0.76f + 0.44f * cellR));
        baseColor = mix(scaleCol, scaleCol * 0.28f, rim * 0.85f);
        roughness = clamp(roughness + rim * 0.20f + (cellR - 0.5f) * 0.08f, 0.05f, 0.92f);
    } else if (patternCode == 15u) {
        // V5.5 Parisian Oak Herringbone / Chevron Parquetry with alternating plank grain
        float2 uvP = float2(p.x + p.y * 0.5f, p.z + p.y * 0.5f) * 2.8f;
        float2 diag = float2(uvP.x + uvP.y, uvP.x - uvP.y) * 0.7071f;
        float2 cell = floor(diag);
        float2 f = fract(diag);
        float parity = fmod(abs(cell.x + cell.y), 2.0f);
        float2 plankUV = (parity < 0.5f) ? float2(f.x * 3.0f, f.y) : float2(f.y * 3.0f, f.x);
        float plankSub = floor(plankUV.x);
        float2 pf = fract(plankUV);
        float seam = 1.0f - smoothstep(0.02f, 0.06f, min(min(pf.x, 1.0f - pf.x), min(pf.y, 1.0f - pf.y)));
        float plankRand = ptProcHash3(float3(cell.x * 3.0f + plankSub, cell.y, parity * 7.3f));
        float grain = 0.88f + 0.22f * ptProcNoise3(float3(plankUV.y * 14.0f, plankUV.x * 2.2f, plankRand * 9.0f));
        float3 woodCol = saturate(baseColor * (0.76f + 0.44f * plankRand) * grain);
        baseColor = mix(woodCol, baseColor * 0.22f, seam * 0.85f);
        roughness = clamp(mix(roughness + (plankRand - 0.5f) * 0.08f, 0.78f, seam), 0.06f, 0.92f);
    } else if (patternCode == 16u) {
        // V5.8 Baroque / Victorian Embossed Gold Filigree Scrollwork Arabesque
        float2 uvF = float2(p.x + p.z * 0.7071f, p.y + p.z * 0.7071f) * 2.4f;
        float2 tile = abs(fract(uvF) - 0.5f) * 2.0f;
        float r = length(tile - float2(0.5f, 0.5f));
        float ang = atan2(tile.y - 0.5f, tile.x - 0.5f);
        float scroll1 = 1.0f - smoothstep(0.055f, 0.125f, abs(r - (0.34f + 0.14f * sin(ang * 4.0f + sin(tile.x * 6.28318f) * 0.8f))));
        float scroll2 = 1.0f - smoothstep(0.045f, 0.105f, abs(length(tile) - (0.36f + 0.09f * cos(ang * 6.0f))));
        float rosette = 1.0f - smoothstep(0.06f, 0.14f, abs(r - 0.13f));
        float borderLine = 1.0f - smoothstep(0.035f, 0.075f, min(tile.x, tile.y));
        float filigree = saturate(max(max(scroll1, scroll2), max(rosette, borderLine * 0.85f)));
        float3 antiqueGold = float3(0.98f, 0.78f, 0.30f) * (0.88f + 0.18f * ptProcNoise3(p * 6.5f));
        float3 groundVelvet = baseColor * (0.42f + 0.12f * ptProcNoise3(p * 4.2f));
        baseColor = mix(groundVelvet, antiqueGold, filigree);
        roughness = clamp(mix(max(roughness, 0.52f), 0.14f, filigree), 0.05f, 0.92f);
    } else if (patternCode == 17u) {
        // V5.8 Fractured Glacial Ice (3D Voronoi crystalline facets + frosty crack seams)
        float3 q = p * 2.2f;
        float3 cellBase = floor(q);
        float3 f = fract(q);
        float d1 = 8.0f;
        float d2 = 8.0f;
        float3 bestID = cellBase;
        for (int dx = -1; dx <= 1; ++dx) {
            for (int dy = -1; dy <= 1; ++dy) {
                for (int dz = -1; dz <= 1; ++dz) {
                    float3 nb = float3(float(dx), float(dy), float(dz));
                    float3 id = cellBase + nb;
                    float3 rnd = float3(
                        ptProcHash3(id + float3(3.1f, 7.3f, 2.7f)),
                        ptProcHash3(id + float3(8.9f, 1.3f, 5.1f)),
                        ptProcHash3(id + float3(4.7f, 6.1f, 9.3f))
                    );
                    float d = length(nb + 0.18f + 0.64f * rnd - f);
                    if (d < d1) { d2 = d1; d1 = d; bestID = id; } else if (d < d2) { d2 = d; }
                }
            }
        }
        float crack = 1.0f - smoothstep(0.015f, 0.095f, d2 - d1);
        float cellTone = ptProcHash3(bestID + float3(11.7f, 23.1f, 5.9f));
        float frostNoise = ptProcFBM3(p * 4.8f);
        float3 deepIce = saturate(baseColor * (0.76f + 0.36f * cellTone) + float3(0.04f, 0.12f, 0.18f) * (1.0f - d1));
        float3 frostCrack = float3(0.90f, 0.97f, 1.0f);
        float frostMask = saturate(crack * 0.92f + smoothstep(0.62f, 0.88f, frostNoise) * 0.28f);
        baseColor = mix(deepIce, frostCrack, frostMask);
        roughness = clamp(mix(roughness * 0.72f + cellTone * 0.06f, 0.56f, frostMask), 0.04f, 0.88f);
    } else if (patternCode == 18u) {
        // V5.9 Interlocking Cashmere / Wool Knitted V-Stitch Fabric Weave
        float2 uvK = float2(p.x + p.z * 0.7071f, p.y + p.z * 0.7071f) * 7.5f;
        float2 cell = floor(uvK);
        float2 f = fract(uvK);
        float vx = abs(f.x - 0.5f) * 2.0f;
        float stitchY = fract(f.y + vx * 0.55f);
        float yarnLoop = sin(stitchY * 3.14159265f) * sin(vx * 3.14159265f);
        float twist = 0.86f + 0.14f * sin((f.x * 16.0f + f.y * 24.0f));
        float rowTone = 0.92f + 0.14f * ptProcHash3(float3(cell.x, cell.y, 13.7f));
        float groove = smoothstep(0.08f, 0.42f, yarnLoop);
        baseColor = saturate(baseColor * mix(0.48f, 1.12f, groove) * twist * rowTone);
        roughness = clamp(mix(0.95f, max(roughness, 0.72f), groove), 0.55f, 0.98f);
    } else if (patternCode == 19u) {
        // V5.9 Organic European Fan-Paved Cobblestone & Deep Mortar Joints
        float3 q = float3(p.x * 2.6f, p.y * 2.6f, p.z * 2.6f);
        float3 cellBase = floor(q);
        float3 f = fract(q);
        float d1 = 8.0f;
        float d2 = 8.0f;
        float3 bestID = cellBase;
        for (int dx = -1; dx <= 1; ++dx) {
            for (int dy = -1; dy <= 1; ++dy) {
                for (int dz = -1; dz <= 1; ++dz) {
                    float3 nb = float3(float(dx), float(dy), float(dz));
                    float3 id = cellBase + nb;
                    float3 rnd = float3(
                        ptProcHash3(id + float3(5.3f, 2.1f, 8.7f)),
                        ptProcHash3(id + float3(1.9f, 9.4f, 3.1f)),
                        ptProcHash3(id + float3(7.1f, 4.3f, 6.2f))
                    );
                    float d = length(nb + 0.22f + 0.56f * rnd - f);
                    if (d < d1) { d2 = d1; d1 = d; bestID = id; } else if (d < d2) { d2 = d; }
                }
            }
        }
        float stoneMask = smoothstep(0.045f, 0.14f, d2 - d1);
        float stoneR = ptProcHash3(bestID + float3(17.3f, 3.1f, 29.7f));
        float warmShift = ptProcHash3(bestID + float3(41.1f, 11.9f, 7.3f));
        float grain = 0.85f + 0.28f * ptProcNoise3(p * 11.0f);
        float3 stoneCol = saturate(baseColor * (0.68f + 0.56f * stoneR) * mix(float3(0.92f, 0.95f, 1.04f), float3(1.08f, 0.98f, 0.88f), warmShift) * grain);
        float3 mortarCol = baseColor * 0.20f;
        baseColor = mix(mortarCol, stoneCol, stoneMask);
        roughness = clamp(mix(0.92f, roughness + (stoneR - 0.5f) * 0.16f, stoneMask), 0.12f, 0.96f);
    } else if (patternCode == 20u) {
        // V6.0 20th Built-In 3D Shader: Alhambra Moroccan Zellige 8-Point Star & Cross Glazed Mosaic!
        float2 uvZ = float2(p.x + p.y * 0.5f, p.z + p.y * 0.5f) * 2.6f;
        float2 cell = floor(uvZ);
        float2 f = fract(uvZ) - 0.5f;
        float2 af = abs(f);
        float2 rf = abs(float2(f.x + f.y, f.x - f.y) * 0.70710678f);
        float dStar = min(max(af.x, af.y), max(rf.x, rf.y));
        bool inStar = (dStar < 0.34f);
        float grout = 1.0f - smoothstep(0.015f, 0.042f, abs(dStar - 0.34f));
        float tileID = ptProcHash3(float3(cell.x, cell.y, inStar ? 17.3f : 43.9f));
        float glazeVar = 0.86f + 0.28f * ptProcNoise3(p * 7.5f);
        float3 jewelStar = (tileID < 0.34f) ? float3(0.06f, 0.44f, 0.62f)
                         : ((tileID < 0.68f) ? float3(0.05f, 0.54f, 0.42f) : float3(0.86f, 0.62f, 0.16f));
        float3 crossCol = mix(baseColor, float3(0.92f, 0.90f, 0.84f), 0.65f);
        float3 tileCol = saturate((inStar ? mix(baseColor, jewelStar, 0.82f) : crossCol) * glazeVar);
        float3 groutCol = float3(0.76f, 0.72f, 0.64f);
        baseColor = mix(tileCol, groutCol, grout * 0.88f);
        roughness = clamp(mix(min(roughness, 0.14f) + (tileID - 0.5f) * 0.05f, 0.85f, grout), 0.04f, 0.92f);
    } else if (patternCode == 21u) {
        // V6.1 Self-Illuminated Volcanic Obsidian Basalt Crust & Incandescent Magma Veins!
        float3 q = p * 1.65f + float3(ptProcFBM3(p * 1.1f) * 0.65f);
        float3 cellBase = floor(q);
        float3 f = fract(q);
        float d1 = 8.0f;
        float d2 = 8.0f;
        for (int dx = -1; dx <= 1; ++dx) {
            for (int dy = -1; dy <= 1; ++dy) {
                for (int dz = -1; dz <= 1; ++dz) {
                    float3 nb = float3(float(dx), float(dy), float(dz));
                    float3 id = cellBase + nb;
                    float3 rnd = float3(
                        ptProcHash3(id + float3(4.3f, 1.7f, 6.9f)),
                        ptProcHash3(id + float3(7.1f, 8.3f, 2.5f)),
                        ptProcHash3(id + float3(2.9f, 5.7f, 9.1f))
                    );
                    float d = length(nb + 0.16f + 0.68f * rnd - f);
                    if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
                }
            }
        }
        float crackDist = d2 - d1;
        float magmaCore = 1.0f - smoothstep(0.015f, 0.085f, crackDist);
        float magmaGlow = 1.0f - smoothstep(0.04f, 0.22f, crackDist);
        float basaltGrain = 0.55f + 0.45f * ptProcFBM3(p * 5.2f);
        float3 basaltCol = baseColor * (0.14f + 0.18f * basaltGrain);
        float3 moltenCol = mix(float3(0.95f, 0.22f, 0.02f), float3(1.0f, 0.84f, 0.22f), magmaCore);
        baseColor = mix(basaltCol, moltenCol, magmaGlow);
        roughness = clamp(mix(0.76f - 0.18f * basaltGrain, 0.18f, magmaGlow), 0.10f, 0.94f);
        return float3(9.5f, 2.6f, 0.22f) * magmaCore + float3(2.8f, 0.42f, 0.03f) * (magmaGlow * (1.0f - magmaCore));
    } else if (patternCode == 22u) {
        // V6.1 Mesoamerican Aztec / Mayan Chiseled Stepped-Fret Temple Relief!
        float2 uvA = float2(p.x + p.z * 0.7071f, p.y * 1.25f) * 2.2f;
        float2 cell = floor(uvA);
        float2 f = abs(fract(uvA) - 0.5f) * 2.0f;
        float boxOuter = 1.0f - smoothstep(0.78f, 0.88f, max(f.x, f.y));
        float boxMid   = smoothstep(0.46f, 0.56f, max(f.x, f.y)) * (1.0f - smoothstep(0.62f, 0.72f, max(f.x, f.y)));
        float boxInner = 1.0f - smoothstep(0.22f, 0.30f, max(f.x, f.y));
        float crossBar = (1.0f - smoothstep(0.08f, 0.14f, min(f.x, f.y))) * boxOuter;
        float relief = saturate(max(max(boxMid, boxInner), crossBar * 0.85f));
        float stoneAge = 0.80f + 0.32f * ptProcFBM3(p * 4.4f);
        float blockTint = 0.88f + 0.24f * ptProcHash3(float3(cell.x, cell.y, 37.3f));
        float3 carvedCol = saturate(baseColor * mix(0.56f, 1.12f, relief) * stoneAge * blockTint);
        baseColor = carvedCol;
        roughness = clamp(mix(0.88f, max(roughness, 0.58f), relief), 0.35f, 0.96f);
    } else if (patternCode == 23u) {
        // V6.2 Self-Illuminated Cyber Neon Matrix (Electric Cyan & Magenta Holographic Circuit Conduits!)
        float2 uvN = float2(p.x + p.y * 0.7071f, p.z + p.y * 0.7071f) * 3.0f;
        float2 cell = floor(uvN);
        float2 f = fract(uvN);
        float h = ptProcHash3(float3(cell.x, cell.y, 61.3f));
        float h2 = ptProcHash3(float3(cell.x - 5.1f, cell.y + 9.7f, 17.9f));
        float dH = abs(f.y - 0.5f);
        float dV = abs(f.x - 0.5f);
        float dDiag = abs((f.x - 0.5f) + ((h > 0.5f) ? (f.y - 0.5f) : -(f.y - 0.5f))) * 0.7071f;
        float traceD = (h < 0.35f) ? min(dH, dV) : ((h < 0.70f) ? min(dH, dDiag) : min(dV, dDiag));
        float traceMask = 1.0f - smoothstep(0.032f, 0.068f, traceD);
        float nodeMask = (h2 > 0.52f) ? (1.0f - smoothstep(0.09f, 0.14f, length(f - float2(0.5f)))) : 0.0f;
        float glowMask = saturate(max(traceMask, nodeMask));
        float3 neonTint = (h2 > 0.78f) ? float3(1.0f, 0.16f, 0.78f) : float3(0.08f, 0.92f, 1.0f);
        float3 panelDark = baseColor * (0.16f + 0.08f * ptProcNoise3(p * 8.0f));
        baseColor = mix(panelDark, neonTint, glowMask);
        roughness = clamp(mix(0.32f, 0.08f, glowMask), 0.05f, 0.85f);
        return neonTint * (glowMask * 4.8f);
    } else if (patternCode == 24u) {
        // V6.2 Great Gatsby Art-Deco Gilded Sunburst Fan & Chevron Lacquer Inlay!
        float2 uvD = float2((p.x + p.z) * 2.2f, p.y * 2.4f);
        float row = floor(uvD.y);
        float2 f0 = float2(fract(uvD.x + fmod(abs(row), 2.0f) * 0.5f) - 0.5f, fract(uvD.y));
        float2 f1 = float2(fract(uvD.x + fmod(abs(row + 1.0f), 2.0f) * 0.5f) - 0.5f, fract(uvD.y) - 0.5f);
        float r0 = length(f0);
        float r1 = length(f1);
        bool useTop = (r1 < 0.52f && f1.y >= -0.05f);
        float2 fv = useTop ? f1 : f0;
        float rv = useTop ? r1 : r0;
        float ang = atan2(max(fv.y, 0.001f), fv.x);
        float arcOuter = 1.0f - smoothstep(0.025f, 0.060f, abs(rv - 0.49f));
        float arcMid   = 1.0f - smoothstep(0.020f, 0.050f, abs(rv - 0.34f));
        float arcInner = 1.0f - smoothstep(0.020f, 0.048f, abs(rv - 0.19f));
        float spokes   = (1.0f - smoothstep(0.05f, 0.11f, abs(sin(ang * 7.0f)))) * smoothstep(0.16f, 0.22f, rv) * (1.0f - smoothstep(0.47f, 0.51f, rv));
        float goldMask = saturate(max(max(arcOuter, arcMid), max(arcInner, spokes * 0.88f)));
        float3 gatsbyGold = float3(0.98f, 0.80f, 0.32f) * (0.90f + 0.14f * ptProcNoise3(p * 6.0f));
        float3 lacquerCol = baseColor * (0.48f + 0.14f * smoothstep(0.18f, 0.50f, rv));
        baseColor = mix(lacquerCol, gatsbyGold, goldMask);
        roughness = clamp(mix(max(roughness, 0.16f), 0.12f, goldMask), 0.04f, 0.86f);
    } else if (patternCode == 25u) {
        // V6.3 25th Built-In 3D Shader: Faceted Diffractive Holographic Prism Foil!
        float2 uvH = float2(p.x + p.y * 0.57735f, p.z + p.y * 0.57735f) * 4.2f;
        float2 skew = float2(uvH.x + uvH.y * 0.5f, uvH.y * 0.8660254f);
        float2 cell = floor(skew);
        float2 f = fract(skew);
        bool upperTri = (f.x + f.y > 1.0f);
        float facetID = ptProcHash3(float3(cell.x, cell.y, upperTri ? 31.7f : 73.1f));
        float phase = facetID * 6.283185f + (p.x * 1.4f + p.y * 1.9f + p.z * 1.1f);
        float3 spectrum = 0.52f + 0.48f * cos(phase + float3(0.0f, 2.0944f, 4.1888f));
        float edgeD = min(min(f.x, f.y), abs(1.0f - f.x - f.y));
        float bevel = smoothstep(0.02f, 0.08f, edgeD);
        baseColor = saturate(mix(baseColor, spectrum, 0.72f) * (0.78f + 0.32f * bevel));
        roughness = clamp(0.06f + facetID * 0.10f + (1.0f - bevel) * 0.16f, 0.04f, 0.42f);
    } else if (patternCode == 26u) {
        // V6.4 26th Built-In 3D Shader: Cracked Desert / Martian Desiccation Regolith & Wind-Blown Strata!
        float3 q = p * 1.85f + float3(ptProcFBM3(p * 1.4f) * 0.48f);
        float3 cellBase = floor(q);
        float3 f = fract(q);
        float d1 = 8.0f;
        float d2 = 8.0f;
        float3 bestID = cellBase;
        for (int dx = -1; dx <= 1; ++dx) {
            for (int dy = -1; dy <= 1; ++dy) {
                for (int dz = -1; dz <= 1; ++dz) {
                    float3 nb = float3(float(dx), float(dy), float(dz));
                    float3 id = cellBase + nb;
                    float3 rnd = float3(
                        ptProcHash3(id + float3(3.1f, 7.9f, 2.3f)),
                        ptProcHash3(id + float3(8.7f, 1.3f, 5.9f)),
                        ptProcHash3(id + float3(4.7f, 6.1f, 9.3f))
                    );
                    float d = length(nb + 0.18f + 0.64f * rnd - f);
                    if (d < d1) { d2 = d1; d1 = d; bestID = id; } else if (d < d2) { d2 = d; }
                }
            }
        }
        float crackDist = d2 - d1;
        float plateMask = smoothstep(0.025f, 0.115f, crackDist);
        float rimCup = smoothstep(0.08f, 0.24f, crackDist) * (1.0f - smoothstep(0.24f, 0.46f, crackDist));
        float tileVar = 0.84f + 0.30f * ptProcHash3(bestID + float3(19.1f, 5.7f, 11.3f));
        float sandRipple = 0.88f + 0.24f * sin(p.x * 11.0f + p.z * 6.5f + ptProcNoise3(p * 3.8f) * 3.2f);
        float grit = 0.86f + 0.28f * ptProcFBM3(p * 7.5f);
        float3 crustCol = saturate(baseColor * tileVar * sandRipple * grit * (0.94f + 0.14f * rimCup));
        float3 fissureCol = baseColor * 0.24f;
        baseColor = mix(fissureCol, crustCol, plateMask);
        roughness = clamp(mix(0.96f, max(roughness, 0.72f) + (tileVar - 1.0f) * 0.12f, plateMask), 0.55f, 0.98f);
    } else if (patternCode == 27u) {
        // V6.4 27th Built-In 3D Shader: Hand-Woven Natural Cane / Rattan Basketweave!
        float2 uvR = float2(p.x + p.y * 0.7071f, p.z + p.y * 0.7071f) * 5.2f;
        float2 cell = floor(uvR);
        float2 f = fract(uvR);
        bool horizOver = (fmod(abs(cell.x + cell.y), 2.0f) < 1.0f);
        float stripCoord = horizOver ? f.y : f.x;
        float alongCoord = horizOver ? f.x : f.y;
        float caneProfile = sin(clamp((stripCoord - 0.08f) / 0.84f, 0.0f, 1.0f) * 3.14159265f);
        float archLift = 0.72f + 0.28f * sin(alongCoord * 3.14159265f);
        float caneMask = smoothstep(0.06f, 0.22f, caneProfile);
        float fiber = 0.88f + 0.22f * sin(stripCoord * 38.0f + ptProcNoise3(p * 12.0f) * 2.5f);
        float caneTone = 0.88f + 0.24f * ptProcHash3(float3(horizOver ? cell.y : cell.x, horizOver ? 7.3f : 23.1f, 3.7f));
        float3 strandCol = saturate(baseColor * caneTone * fiber * (0.65f + 0.42f * caneProfile * archLift));
        float3 gapShadow = baseColor * 0.18f;
        baseColor = mix(gapShadow, strandCol, caneMask);
        roughness = clamp(mix(0.94f, max(roughness * 0.82f, 0.36f), caneMask), 0.26f, 0.96f);
    } else if (patternCode == 28u) {
        // V6.5 28th Built-In 3D Shader: Velvety Emerald Forest Moss & Lichen over Ancient Weathered Stone!
        float macro = ptProcFBM3(p * 1.65f);
        float tufts = ptProcFBM3(p * 8.5f + float3(macro * 1.4f));
        float lichen = smoothstep(0.68f, 0.86f, ptProcNoise3(p * 5.2f + float3(11.3f, 3.7f, 7.1f)));
        float mossMask = smoothstep(0.36f, 0.64f, macro + tufts * 0.26f);
        float3 darkStone = baseColor * (0.42f + 0.34f * ptProcNoise3(p * 4.0f));
        float3 deepMoss = float3(0.04f, 0.22f, 0.05f);
        float3 sunlitMoss = float3(0.24f, 0.56f, 0.10f);
        float3 mossCol = mix(deepMoss, sunlitMoss, saturate(tufts * 1.15f)) * (0.75f + 0.45f * baseColor.g);
        float3 lichenCol = float3(0.58f, 0.66f, 0.44f);
        float3 col = mix(darkStone, mossCol, mossMask);
        col = mix(col, lichenCol, lichen * 0.38f * (1.0f - mossMask * 0.5f));
        baseColor = saturate(col);
        roughness = clamp(mix(max(roughness, 0.65f), 0.95f, mossMask), 0.48f, 0.98f);
    } else if (patternCode == 29u) {
        // V6.5 29th Built-In 3D Shader: Carved Norse / Celtic Interlaced Ribbon Knotwork Relief!
        float2 uvC = float2(p.x + p.z * 0.7071f, p.y + p.z * 0.7071f) * 3.0f;
        float2 cell = floor(uvC);
        float2 f = fract(uvC) - 0.5f;
        float checker = fmod(abs(cell.x + cell.y), 2.0f);
        float2 q1 = (checker < 0.5f) ? f : float2(-f.x, f.y);
        float dA = abs(length(q1 - float2(0.5f, 0.5f)) - 0.5f);
        float dB = abs(length(q1 + float2(0.5f, 0.5f)) - 0.5f);
        float dStrand = min(dA, dB);
        float band = 1.0f - smoothstep(0.11f, 0.17f, dStrand);
        float border = (1.0f - smoothstep(0.015f, 0.040f, abs(dStrand - 0.135f))) * band;
        float braidHeight = smoothstep(0.16f, 0.03f, dStrand);
        float3 recess = baseColor * 0.24f;
        float3 ribbon = mix(baseColor * 1.15f, float3(0.96f, 0.78f, 0.32f), 0.55f + 0.35f * border) * (0.82f + 0.26f * braidHeight);
        baseColor = saturate(mix(recess, ribbon, band));
        roughness = clamp(mix(0.84f, max(roughness * 0.65f, 0.14f), band), 0.08f, 0.94f);
    } else if (patternCode == 30u) {
        // V6.5 30th Built-In 3D Shader Milestone: Lustrous Organic Nacre / Mother-of-Pearl Swirl!
        float w1 = ptProcFBM3(p * 1.8f);
        float w2 = ptProcFBM3(p * 3.4f + float3(w1 * 1.8f, -w1 * 1.4f, w1 * 1.2f));
        float phase = (w1 * 4.5f + w2 * 3.8f + dot(p, float3(0.6f, 0.9f, 0.5f)));
        float3 nacre = 0.76f + 0.24f * cos(phase + float3(0.0f, 2.05f, 4.10f));
        float sheenBand = 0.5f + 0.5f * sin(phase * 2.2f);
        float3 pearlBase = mix(baseColor, float3(0.94f, 0.92f, 0.96f), 0.45f);
        baseColor = saturate(pearlBase * nacre * (0.90f + 0.18f * sheenBand));
        roughness = clamp(0.08f + 0.10f * (1.0f - sheenBand), 0.04f, 0.28f);
    } else if (patternCode == 31u) {
        // V6.6 31st Built-In 3D Shader: Japanese Kintsugi Glazed Ceramic with 24k Liquid-Gold Repaired Fracture Seams!
        float3 q = p * 1.95f + float3(ptProcFBM3(p * 1.3f) * 0.44f);
        float3 cellBase = floor(q);
        float3 f = fract(q);
        float d1 = 8.0f;
        float d2 = 8.0f;
        float3 bestID = cellBase;
        for (int dx = -1; dx <= 1; ++dx) {
            for (int dy = -1; dy <= 1; ++dy) {
                for (int dz = -1; dz <= 1; ++dz) {
                    float3 nb = float3(float(dx), float(dy), float(dz));
                    float3 id = cellBase + nb;
                    float3 rnd = float3(
                        ptProcHash3(id + float3(2.9f, 7.1f, 4.3f)),
                        ptProcHash3(id + float3(6.3f, 1.9f, 8.5f)),
                        ptProcHash3(id + float3(9.1f, 5.3f, 2.7f))
                    );
                    float d = length(nb + 0.16f + 0.68f * rnd - f);
                    if (d < d1) { d2 = d1; d1 = d; bestID = id; } else if (d < d2) { d2 = d; }
                }
            }
        }
        float crackD = d2 - d1;
        float goldSeam = 1.0f - smoothstep(0.018f, 0.068f, crackD);
        float goldRim  = (1.0f - smoothstep(0.055f, 0.105f, crackD)) * (1.0f - goldSeam);
        float shardVar = 0.90f + 0.18f * ptProcHash3(bestID + float3(23.1f, 11.7f, 3.9f));
        float glazeSpeckle = 0.94f + 0.12f * ptProcNoise3(p * 10.0f);
        float3 ceramicCol = saturate(baseColor * shardVar * glazeSpeckle);
        float3 kintsugiGold = float3(1.0f, 0.80f, 0.24f) * (0.94f + 0.14f * ptProcNoise3(p * 14.0f));
        baseColor = mix(ceramicCol, kintsugiGold, saturate(goldSeam + goldRim * 0.35f));
        roughness = clamp(mix(min(roughness, 0.16f), 0.06f, goldSeam), 0.03f, 0.72f);
    } else if (patternCode == 32u) {
        // V6.6 32nd Built-In 3D Shader (3rd Self-Illuminated Shader!): Ancient Carved Stone with Glowing Arcane Runic Sigils!
        float2 uvR = float2(p.x + p.z * 0.7071f, p.y * 1.15f) * 2.8f;
        float2 cell = floor(uvR);
        float2 f = fract(uvR) - 0.5f;
        float h = ptProcHash3(float3(cell.x, cell.y, 83.7f));
        float h2 = ptProcHash3(float3(cell.x + 13.1f, cell.y - 7.3f, 29.9f));
        float dStaff = abs(f.x);
        float dDiag1 = abs((f.x - 0.04f) - (f.y - 0.12f) * ((h > 0.5f) ? 1.1f : -1.1f)) * 0.7071f;
        float dDiag2 = abs((f.x + 0.06f) + (f.y + 0.14f) * ((h2 > 0.5f) ? 0.95f : -0.95f)) * 0.7071f;
        float dRing  = abs(length(f) - 0.34f);
        float inGlyph = step(abs(f.x), 0.32f) * step(abs(f.y), 0.38f);
        float dRune = min(min(dStaff, (h > 0.35f) ? dDiag1 : 1.0f), (h2 > 0.30f) ? dDiag2 : dRing);
        float glyphMask = (1.0f - smoothstep(0.025f, 0.068f, dRune)) * inGlyph;
        float borderBand = (1.0f - smoothstep(0.02f, 0.055f, abs(abs(f.y) - 0.45f)));
        float glow = saturate(max(glyphMask, borderBand * 0.65f));
        float3 stoneCol = baseColor * (0.28f + 0.24f * ptProcFBM3(p * 4.5f));
        float3 runeHue = (h > 0.55f) ? float3(0.32f, 0.78f, 1.0f) : float3(1.0f, 0.76f, 0.26f);
        baseColor = mix(stoneCol, runeHue, glow);
        roughness = clamp(mix(0.82f, 0.14f, glow), 0.10f, 0.95f);
        return runeHue * (glow * 4.2f);
    } else if (patternCode == 33u) {
        // V6.7 33rd Built-In 3D Shader: Mediterranean Terracotta Curved Barrel Roof Tiles (Spanish / Tuscan Clay)!
        float2 uvT = float2((p.x + p.z * 0.7071f) * 3.8f, (p.y + p.z * 0.7071f) * 2.4f);
        float2 cell = floor(uvT);
        float2 f = fract(uvT);
        float arch = sin(f.x * 3.14159265f);
        float overlapLip = smoothstep(0.0f, 0.14f, f.y);
        float clayID = ptProcHash3(float3(cell.x, cell.y, 19.7f));
        float kilnShade = 0.80f + 0.36f * clayID;
        float sunDust = 0.92f + 0.16f * ptProcNoise3(p * 8.5f);
        float3 bakedClay = saturate(baseColor * kilnShade * sunDust * (0.68f + 0.38f * arch) * (0.72f + 0.28f * overlapLip));
        float groove = smoothstep(0.06f, 0.18f, arch) * overlapLip;
        baseColor = mix(baseColor * 0.26f, bakedClay, groove);
        roughness = clamp(mix(0.92f, max(roughness, 0.58f) + (clayID - 0.5f) * 0.14f, groove), 0.40f, 0.96f);
    } else if (patternCode == 34u) {
        // V6.7 34th Built-In 3D Shader (4th Self-Illuminated Shader!): Bioluminescent Labyrinth Brain-Coral Reef!
        float3 w = p * 2.8f + float3(ptProcFBM3(p * 1.9f) * 1.85f);
        float wave = sin(w.x * 3.6f + cos(w.y * 3.2f + sin(w.z * 3.4f)));
        float ridge = smoothstep(-0.25f, 0.45f, wave);
        float grooveGlow = 1.0f - smoothstep(0.0f, 0.38f, abs(wave));
        float huePick = ptProcNoise3(p * 1.6f);
        float3 coralBody = mix(baseColor * 0.45f, baseColor * 1.18f, ridge);
        float3 bioGlow = mix(float3(0.08f, 0.95f, 0.78f), float3(0.98f, 0.22f, 0.72f), huePick);
        baseColor = saturate(mix(coralBody, bioGlow, grooveGlow * 0.85f));
        roughness = clamp(mix(0.76f, 0.24f, grooveGlow), 0.18f, 0.92f);
        return bioGlow * (grooveGlow * 3.8f);
    } else if (patternCode == 35u) {
        // V6.8 35th Built-In 3D Shader: Burnished Venetian Marmorino Lime Plaster (Troweled Clouds & Satin Sheen)!
        float t1 = ptProcFBM3(p * 1.45f);
        float t2 = ptProcFBM3(p * 3.2f + float3(t1 * 1.6f, -t1 * 1.2f, t1 * 0.9f));
        float trowel = smoothstep(0.28f, 0.74f, t1 * 0.60f + t2 * 0.40f);
        float burnish = smoothstep(0.55f, 0.85f, t2);
        float3 warmLime = baseColor * (0.86f + 0.24f * trowel);
        float3 mineralVeil = mix(warmLime, baseColor * 1.16f + float3(0.03f, 0.025f, 0.02f), burnish * 0.55f);
        baseColor = saturate(mineralVeil);
        roughness = clamp(mix(max(roughness, 0.44f), 0.14f, burnish), 0.10f, 0.82f);
    } else if (patternCode == 36u) {
        // V6.8 36th Built-In 3D Shader: Precious Australian Black Fire-Opal Gemstone Flash!
        float2 uvO = float2(p.x + p.y * 0.57735f, p.z + p.y * 0.57735f) * 4.8f + float2(ptProcNoise3(p * 2.2f) * 0.45f);
        float2 cell = floor(uvO);
        float2 f = fract(uvO) - 0.5f;
        float id = ptProcHash3(float3(cell.x, cell.y, 91.3f));
        float id2 = ptProcHash3(float3(cell.x + 17.1f, cell.y - 11.7f, 43.1f));
        float fleck = smoothstep(0.46f, 0.12f, length(f)) * step(0.48f, id);
        float phase = id * 6.283185f + id2 * 3.14159f + dot(p, float3(1.8f, 2.2f, 1.5f));
        float3 fireFlash = 0.55f + 0.45f * cos(phase + float3(0.0f, 2.0944f, 4.1888f));
        float3 deepOpal = baseColor * (0.18f + 0.22f * ptProcFBM3(p * 3.5f)) + float3(0.01f, 0.03f, 0.08f);
        baseColor = saturate(mix(deepOpal, fireFlash * 1.15f, fleck * 0.92f));
        roughness = clamp(0.04f + (1.0f - fleck) * 0.08f, 0.02f, 0.22f);
    } else if (patternCode == 37u) {
        // V6.9 37th Built-In 3D Shader: Luxury Chesterfield Diamond-Tufted Quilted Leather with Brass Buttons!
        float2 uvQ = float2(p.x + p.z * 0.7071f, p.y + p.z * 0.7071f) * 3.8f;
        float2 rotQ = float2(uvQ.x + uvQ.y, uvQ.x - uvQ.y) * 0.70710678f;
        float2 f = fract(rotQ) - 0.5f;
        float2 af = abs(f);
        float seam = 1.0f - smoothstep(0.025f, 0.095f, min(0.5f - af.x, 0.5f - af.y));
        float tuftButton = 1.0f - smoothstep(0.045f, 0.105f, length(af - float2(0.5f, 0.5f)));
        float pillow = sin((0.5f - af.x) * 3.14159265f) * sin((0.5f - af.y) * 3.14159265f);
        float leatherPores = 0.92f + 0.16f * ptProcNoise3(p * 22.0f);
        float3 leatherCol = saturate(baseColor * (0.64f + 0.44f * pillow) * leatherPores);
        float3 creaseCol = baseColor * 0.22f;
        float3 brassStud = float3(0.95f, 0.76f, 0.28f);
        float3 col = mix(leatherCol, creaseCol, seam * 0.85f);
        baseColor = mix(col, brassStud, tuftButton * 0.88f);
        roughness = clamp(mix(mix(max(roughness, 0.34f), 0.72f, seam), 0.16f, tuftButton), 0.12f, 0.88f);
    } else if (patternCode == 38u) {
        // V6.9 38th Built-In 3D Shader: Hand-Scraped Wide-Plank Alpine Stained Oak Decking & Peg Joints!
        float plankRow = floor((p.y + p.z * 0.7071f) * 3.4f);
        float rowFrac = fract((p.y + p.z * 0.7071f) * 3.4f);
        float along = (p.x + p.z * 0.7071f) * 0.72f + ptProcHash3(float3(plankRow, 13.7f, 5.1f)) * 3.5f;
        float colIdx = floor(along);
        float colFrac = fract(along);
        float grooveY = smoothstep(0.025f, 0.085f, min(rowFrac, 1.0f - rowFrac));
        float grooveX = smoothstep(0.008f, 0.032f, min(colFrac, 1.0f - colFrac));
        float plankMask = grooveY * grooveX;
        float boardTone = 0.74f + 0.44f * ptProcHash3(float3(plankRow, colIdx, 29.3f));
        float warp = ptProcNoise3(p * float3(1.2f, 5.0f, 5.0f));
        float grain = 0.82f + 0.30f * sin((p.y * 18.0f + p.z * 14.0f) + warp * 5.2f);
        float3 oakCol = saturate(baseColor * boardTone * grain);
        baseColor = mix(baseColor * 0.18f, oakCol, plankMask);
        roughness = clamp(mix(0.92f, max(roughness, 0.38f) + (boardTone - 1.0f) * 0.12f, plankMask), 0.24f, 0.95f);
    } else if (patternCode == 39u) {
        // V7.0 39th Built-In 3D Shader: Imperial Ming Cloisonné Gold-Wire Lotus Enamelware!
        float2 uvE = float2(p.x + p.z * 0.7071f, p.y + p.z * 0.7071f) * 3.0f;
        float2 cell = floor(uvE);
        float2 f = fract(uvE) - 0.5f;
        float r = length(f);
        // At the cell center the enamel has no wire and no preferred angle.
        float ang = (f.x == 0.0f && f.y == 0.0f) ? 0.0f : atan2(f.y, f.x);
        float petalR = 0.30f + 0.11f * cos(ang * 6.0f);
        float innerR = 0.13f;
        float wireOuter = 1.0f - smoothstep(0.018f, 0.044f, abs(r - petalR));
        float wireInner = 1.0f - smoothstep(0.016f, 0.040f, abs(r - innerR));
        float wireSpoke = (1.0f - smoothstep(0.04f, 0.095f, abs(sin(ang * 3.0f)))) * smoothstep(innerR, petalR, r) * (1.0f - smoothstep(petalR - 0.02f, petalR + 0.02f, r));
        float goldWire = saturate(max(max(wireOuter, wireInner), wireSpoke * 0.85f));
        float cellR = ptProcHash3(float3(cell.x, cell.y, 47.3f));
        float3 turquoiseBg = mix(baseColor, float3(0.04f, 0.48f, 0.56f), 0.65f);
        float3 lotusEnamel = (r < innerR) ? float3(0.95f, 0.70f, 0.18f) : ((cellR > 0.5f) ? float3(0.84f, 0.16f, 0.24f) : float3(0.14f, 0.28f, 0.78f));
        float3 enamel = mix(turquoiseBg, lotusEnamel, 1.0f - smoothstep(petalR - 0.02f, petalR + 0.02f, r));
        float3 goldFillet = float3(1.0f, 0.82f, 0.28f);
        baseColor = saturate(mix(enamel * (0.90f + 0.16f * ptProcNoise3(p * 8.0f)), goldFillet, goldWire));
        roughness = clamp(mix(0.08f, 0.12f, goldWire), 0.04f, 0.36f);
    } else if (patternCode == 40u) {
        // V7.0 40TH BUILT-IN 3D SHADER MILESTONE (5th Self-Illuminated Shader!): Celestial Lapis-Lazuli Vault & Glowing Golden Star Constellations!
        float3 q = p * 5.2f;
        float3 cell = floor(q);
        float3 f = fract(q) - 0.5f;
        float starSeed = ptProcHash3(cell + float3(13.7f, 41.3f, 7.9f));
        float starGlow = 0.0f;
        if (starSeed > 0.86f) {
            float3 off = float3(ptProcHash3(cell + float3(2.1f, 9.3f, 5.7f)), ptProcHash3(cell + float3(8.3f, 3.1f, 11.9f)), ptProcHash3(cell + float3(4.9f, 17.3f, 1.7f))) - 0.5f;
            float d = length(f - off * 0.55f);
            starGlow = exp(-d * d * 52.0f) * smoothstep(0.86f, 0.99f, starSeed);
        }
        float nebula = smoothstep(0.42f, 0.82f, ptProcFBM3(p * 1.8f));
        float goldFleck = smoothstep(0.76f, 0.90f, ptProcNoise3(p * 16.0f));
        float3 lapisBase = mix(baseColor * 0.25f + float3(0.01f, 0.03f, 0.14f), float3(0.08f, 0.16f, 0.46f), nebula);
        float3 pyriteGold = float3(0.98f, 0.80f, 0.28f);
        float3 starColor = mix(float3(0.72f, 0.88f, 1.0f), float3(1.0f, 0.84f, 0.34f), ptProcHash3(cell + float3(53.1f, 19.7f, 3.3f)));
        baseColor = saturate(mix(lapisBase, pyriteGold, goldFleck * 0.65f) + starColor * starGlow);
        roughness = clamp(0.06f + (1.0f - nebula) * 0.10f, 0.03f, 0.32f);
        return starColor * (starGlow * 5.5f) + float3(0.18f, 0.32f, 0.85f) * (nebula * 0.25f);
    } else if (patternCode == 41u) {
        // V7.1 41st Built-In 3D Shader: Aged Verdigris Patinated Copper & Oxidized Statue-of-Liberty Bronze!
        float f1 = ptProcFBM3(p * 1.45f);
        float drip = ptProcFBM3(float3(p.x * 2.8f, p.y * 0.72f + f1 * 0.8f, p.z * 2.8f));
        float patinaMask = smoothstep(0.32f, 0.68f, f1 * 0.58f + drip * 0.42f);
        float fineOxide = ptProcNoise3(p * 8.5f);
        float3 agedBronze = mix(baseColor * 0.38f, float3(0.66f, 0.36f, 0.18f), smoothstep(0.30f, 0.78f, fineOxide));
        float3 verdigris = mix(float3(0.14f, 0.46f, 0.40f), float3(0.34f, 0.72f, 0.60f), smoothstep(0.25f, 0.85f, drip));
        baseColor = saturate(mix(agedBronze, verdigris, patinaMask));
        roughness = clamp(mix(max(roughness * 0.65f, 0.18f), 0.76f, patinaMask), 0.14f, 0.90f);
    } else if (patternCode == 42u) {
        // V7.1 42nd Built-In 3D Shader: Edo Seigaiha Concentric Gold-and-Indigo Ocean Wave Silk Brocade!
        float2 uvS = float2((p.x + p.z * 0.7071f) * 2.6f, (p.y + p.z * 0.5f) * 4.8f);
        float row = floor(uvS.y);
        float2 f0 = float2(fract(uvS.x + fmod(abs(row), 2.0f) * 0.5f) - 0.5f, fract(uvS.y));
        float2 f1 = float2(fract(uvS.x + fmod(abs(row + 1.0f), 2.0f) * 0.5f) - 0.5f, fract(uvS.y) - 0.5f);
        float d1 = length(float2(f1.x, f1.y * 1.0f));
        bool useUpper = (d1 < 0.50f && f1.y >= -0.02f);
        float rv = useUpper ? d1 : length(f0);
        float rings = 0.5f + 0.5f * cos(rv * 37.6991f);
        float goldArc = smoothstep(0.68f, 0.90f, rings) * (1.0f - smoothstep(0.46f, 0.51f, rv));
        float edgeTrim = 1.0f - smoothstep(0.020f, 0.055f, abs(rv - 0.485f));
        float goldMask = saturate(max(goldArc * 0.88f, edgeTrim));
        float silkSheen = 0.88f + 0.16f * sin(p.x * 48.0f + p.y * 18.0f);
        float3 indigoSilk = mix(float3(0.04f, 0.09f, 0.28f), baseColor, 0.55f) * silkSheen;
        float3 goldThread = float3(0.96f, 0.78f, 0.30f);
        baseColor = saturate(mix(indigoSilk, goldThread, goldMask));
        roughness = clamp(mix(0.42f, 0.16f, goldMask), 0.10f, 0.72f);
    } else if (patternCode == 43u) {
        // V7.2 43rd Built-In 3D Shader: Petra Nabataean Rose-Gold Desert Sandstone Strata & Carved Relief Bands!
        float warp = ptProcFBM3(p * 1.35f) * 0.55f;
        float strata = sin((p.y * 6.5f + p.x * 0.45f) + warp * 4.2f);
        float bandT = smoothstep(-0.85f, 0.85f, strata);
        float fineSed = ptProcNoise3(p * float3(3.0f, 18.0f, 3.0f));
        float friezeY = abs(fract(p.y * 1.25f) - 0.5f);
        float carvedBand = (1.0f - smoothstep(0.06f, 0.11f, friezeY)) * smoothstep(0.35f, 0.65f, sin((p.x + p.z) * 14.0f));
        float3 roseSand = mix(baseColor, float3(0.84f, 0.48f, 0.34f), 0.55f);
        float3 ochreSand = mix(baseColor * 0.72f, float3(0.76f, 0.56f, 0.32f), 0.50f);
        float3 col = mix(ochreSand, roseSand, bandT) * (0.86f + 0.24f * fineSed);
        baseColor = saturate(mix(col, col * 0.62f, carvedBand * 0.55f));
        roughness = clamp(0.68f + (1.0f - fineSed) * 0.22f, 0.45f, 0.94f);
    } else if (patternCode == 44u) {
        // V7.2 44th Built-In 3D Shader (6th Self-Illuminated Shader!): Shimmering Tropical Lagoon Underwater Caustic Light Web!
        float2 uvC = float2(p.x + p.y * 0.45f, p.z + p.y * 0.45f) * 2.1f;
        float2 w1 = float2(sin(uvC.y * 2.3f + ptProcNoise3(p * 1.4f) * 2.2f), cos(uvC.x * 2.1f - ptProcNoise3(p * 1.6f) * 2.0f));
        float2 q = uvC + w1 * 0.32f;
        float2 cellBase = floor(q);
        float2 f = fract(q);
        float d1 = 8.0f, d2 = 8.0f;
        for (int dx = -1; dx <= 1; ++dx) {
            for (int dy = -1; dy <= 1; ++dy) {
                float2 nb = float2(float(dx), float(dy));
                float2 id = cellBase + nb;
                float2 rnd = float2(ptProcHash3(float3(id.x, id.y, 17.3f)), ptProcHash3(float3(id.x, id.y, 43.9f)));
                float d = length(nb + 0.18f + 0.64f * rnd - f);
                if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
            }
        }
        float causticWeb = pow(1.0f - smoothstep(0.01f, 0.16f, d2 - d1), 2.2f);
        float shimmer = 0.72f + 0.28f * sin(p.x * 9.0f - p.z * 7.5f);
        float3 lagoonBase = mix(float3(0.03f, 0.34f, 0.46f), baseColor, 0.55f);
        float3 causticGlow = float3(0.32f, 0.98f, 0.94f);
        baseColor = saturate(mix(lagoonBase, causticGlow, causticWeb * 0.85f));
        roughness = clamp(0.05f + (1.0f - causticWeb) * 0.08f, 0.02f, 0.24f);
        return causticGlow * (causticWeb * shimmer * 2.1f);
    } else if (patternCode == 45u) {
        // V7.3 45th Built-In 3D Shader (7th Self-Illuminated Shader!): Neon Rain-Streaked Cyber Skyscraper Curtain Glass!
        float2 winUV = float2((p.x + p.z) * 2.6f, p.y * 3.4f);
        float2 cell = floor(winUV);
        float2 f = fract(winUV);
        float mullionX = smoothstep(0.05f, 0.10f, min(f.x, 1.0f - f.x));
        float mullionY = smoothstep(0.08f, 0.14f, min(f.y, 1.0f - f.y));
        float glassMask = mullionX * mullionY;
        float litSeed = ptProcHash3(float3(cell.x, cell.y, 83.7f));
        float hueSeed = ptProcHash3(float3(cell.x * 1.7f, cell.y * 2.3f, 19.1f));
        float isLit = smoothstep(0.46f, 0.56f, litSeed) * glassMask;
        float rainStreak = smoothstep(0.72f, 0.94f, ptProcNoise3(float3(p.x * 18.0f, p.y * 2.2f, p.z * 18.0f)));
        float3 darkGlass = mix(float3(0.02f, 0.04f, 0.09f), baseColor * 0.32f, 0.5f);
        float3 mullionSteel = float3(0.04f, 0.05f, 0.07f);
        float3 winColor = (hueSeed < 0.45f) ? float3(0.10f, 0.86f, 1.0f) : ((hueSeed < 0.78f) ? float3(1.0f, 0.68f, 0.24f) : float3(1.0f, 0.16f, 0.72f));
        baseColor = saturate(mix(mullionSteel, mix(darkGlass, winColor, isLit), glassMask) + float3(0.14f, 0.22f, 0.34f) * rainStreak * glassMask);
        roughness = clamp(mix(0.42f, 0.05f + rainStreak * 0.08f, glassMask), 0.03f, 0.65f);
        return winColor * (isLit * (1.2f + 1.8f * litSeed));
    } else if (patternCode == 46u) {
        // V7.3 46th Built-In 3D Shader: Aerospace Machined Titanium Hexagonal Honeycomb Armor Plating!
        float2 uvH = float2(p.x + p.y * 0.5f, p.z + p.y * 0.8660254f) * 3.2f;
        float2 r = float2(1.0f, 1.7320508f);
        float2 h = r * 0.5f;
        float2 a = uvH - r * floor(uvH / r) - h;
        float2 b = (uvH - h) - r * floor((uvH - h) / r) - h;
        float2 gv = (dot(a, a) < dot(b, b)) ? a : b;
        float2 cellId = uvH - gv;
        float edgeD = 0.5f - max(dot(abs(gv), normalize(r)), abs(gv.x));
        float panelMask = smoothstep(0.022f, 0.068f, edgeD);
        float tileTone = 0.82f + 0.30f * ptProcHash3(float3(cellId.x, cellId.y, 41.3f));
        float brush = 0.90f + 0.18f * ptProcNoise3(p * float3(2.0f, 36.0f, 36.0f));
        float3 titanium = saturate(baseColor * tileTone * brush);
        baseColor = mix(baseColor * 0.20f, titanium, panelMask);
        roughness = clamp(mix(0.68f, max(roughness, 0.16f) + (1.0f - tileTone) * 0.10f, panelMask), 0.10f, 0.82f);
    } else if (patternCode == 47u) {
        // V7.4 47th Built-In 3D Shader: Hand-Blown Venetian Murano Glass Swirl Ribbons & 24k Gold Aventurine!
        float3 q = p * 2.1f;
        float w1 = ptProcFBM3(q * 0.9f);
        float w2 = ptProcFBM3(q * 1.4f + float3(w1 * 1.8f, -w1 * 1.3f, w1 * 1.1f));
        float swirl = sin((q.x * 2.8f + q.y * 4.2f + q.z * 2.4f) + w2 * 8.5f);
        float tBand = 0.5f + 0.5f * swirl;
        float goldRibbon = pow(1.0f - abs(sin((q.y * 5.2f - q.x * 2.6f) + w1 * 7.2f)), 10.0f);
        float3 cobalt = float3(0.05f, 0.22f, 0.82f);
        float3 ruby   = float3(0.86f, 0.10f, 0.28f);
        float3 teal   = float3(0.06f, 0.72f, 0.78f);
        float3 glassCol = mix(mix(cobalt, teal, smoothstep(0.15f, 0.55f, tBand)), ruby, smoothstep(0.55f, 0.92f, tBand));
        float3 goldLeaf = float3(1.0f, 0.84f, 0.30f);
        baseColor = saturate(mix(mix(baseColor, glassCol, 0.72f), goldLeaf, goldRibbon * 0.90f));
        roughness = clamp(mix(0.04f, 0.14f, goldRibbon), 0.02f, 0.26f);
    } else if (patternCode == 48u) {
        // V7.4 48th Built-In 3D Shader: Italian Renaissance Venetian Fresco Plaster & Craquelure Patina!
        float plaster = ptProcFBM3(p * 1.8f);
        float fineLime = ptProcNoise3(p * 10.5f);
        float2 panelUV = fract(float2((p.x + p.z) * 0.85f, p.y * 0.95f));
        float borderD = min(min(panelUV.x, 1.0f - panelUV.x), min(panelUV.y, 1.0f - panelUV.y));
        float frescoTrim = (1.0f - smoothstep(0.04f, 0.08f, abs(borderD - 0.10f)));
        float3 warmOchre = saturate(baseColor * (0.82f + 0.30f * plaster));
        float3 agedSienna = saturate(baseColor * float3(0.76f, 0.54f, 0.42f));
        float3 trimCream = saturate(baseColor * 1.24f + float3(0.14f, 0.11f, 0.08f));
        float3 wall = mix(agedSienna, warmOchre, smoothstep(0.28f, 0.76f, plaster)) * (0.90f + 0.16f * fineLime);
        baseColor = saturate(mix(wall, trimCream, frescoTrim * 0.52f));
        roughness = clamp(0.72f + (1.0f - plaster) * 0.18f, 0.52f, 0.94f);
    } else if (patternCode == 49u) {
        // V7.5 49th Built-In 3D Shader: Alphonse Mucha / Vienna Secession Gilded Art-Nouveau Botanical Mosaic!
        float2 uvA = float2((p.x + p.z * 0.7071f) * 2.4f, (p.y + p.z * 0.5f) * 2.4f);
        float2 cell = floor(uvA);
        float2 f = fract(uvA) - 0.5f;
        float r = length(f);
        float ang = atan2(f.y, f.x);
        float whiplash = sin(ang * 4.0f + r * 12.0f + ptProcNoise3(p * 2.0f) * 2.4f);
        float vine = 1.0f - smoothstep(0.08f, 0.24f, abs(whiplash) * r);
        float halo = 1.0f - smoothstep(0.02f, 0.055f, abs(r - 0.42f));
        float goldMask = saturate(max(vine * 0.88f, halo));
        float jewelSeed = ptProcHash3(float3(cell.x, cell.y, 67.1f));
        float3 jewelBg = (jewelSeed > 0.5f) ? mix(baseColor, float3(0.04f, 0.24f, 0.36f), 0.60f) : mix(baseColor, float3(0.08f, 0.34f, 0.26f), 0.60f);
        float3 goldLeaf = float3(1.0f, 0.80f, 0.26f);
        baseColor = saturate(mix(jewelBg, goldLeaf, goldMask));
        roughness = clamp(mix(0.32f, 0.12f, goldMask), 0.06f, 0.55f);
    } else if (patternCode == 50u) {
        // V7.5 50TH BUILT-IN 3D METAL SHADER MILESTONE (8th Self-Illuminated Shader!): Quantum Aurora Plasma Core!
        float3 q = p * 2.2f;
        float w1 = ptProcFBM3(q * 0.85f);
        float w2 = ptProcFBM3(q * 1.45f + float3(w1 * 2.2f, -w1 * 1.8f, w1 * 1.4f));
        float rCyl = length(p.xy);
        // Match the CPU's +X reference at the axis, where Metal atan2 is undefined.
        float angle = (p.x == 0.0f && p.y == 0.0f) ? 0.0f : atan2(p.y, p.x);
        float vortex = sin(rCyl * 6.5f - angle * 3.0f + w2 * 7.5f);
        float filament = pow(0.5f + 0.5f * vortex, 3.0f);
        float corePulse = exp(-rCyl * rCyl * 0.28f);
        float3 emerald = float3(0.10f, 0.96f, 0.68f);
        float3 cyan    = float3(0.12f, 0.78f, 1.0f);
        float3 violet  = float3(0.66f, 0.22f, 1.0f);
        float3 plasma = mix(mix(violet, cyan, smoothstep(0.18f, 0.62f, w2)), emerald, smoothstep(0.45f, 0.92f, filament));
        float3 energy = saturate(mix(baseColor * 0.25f, plasma, 0.85f) + float3(0.55f, 0.95f, 1.0f) * corePulse * 0.45f);
        baseColor = energy;
        roughness = 0.04f;
        return plasma * (1.25f + filament * 3.6f + corePulse * 2.4f);
    } else if (patternCode == 51u) {
        // V7.6 51st Built-In 3D Shader: Sacsayhuaman / Machu Picchu Interlocking Polygonal Inca Granite Ashlar Masonry!
        float2 q = float2(p.x + p.z * 0.7071f, p.y * 1.15f) * 2.2f;
        float2 cellBase = floor(q);
        float2 f = fract(q);
        float d1 = 8.0f, d2 = 8.0f;
        float2 bestId = cellBase;
        for (int dx = -1; dx <= 1; ++dx) {
            for (int dy = -1; dy <= 1; ++dy) {
                float2 nb = float2(float(dx), float(dy));
                float2 id = cellBase + nb;
                float2 rnd = float2(ptProcHash3(float3(id.x, id.y, 13.7f)), ptProcHash3(float3(id.x, id.y, 57.1f)));
                float d = length(nb + 0.16f + 0.68f * rnd - f);
                if (d < d1) { d2 = d1; d1 = d; bestId = id; } else if (d < d2) { d2 = d; }
            }
        }
        float seam = smoothstep(0.022f, 0.082f, d2 - d1);
        float stoneTone = 0.74f + 0.42f * ptProcHash3(float3(bestId.x, bestId.y, 91.3f));
        float graniteSpeck = 0.86f + 0.24f * ptProcNoise3(p * 11.5f);
        float moss = smoothstep(0.58f, 0.86f, ptProcNoise3(p * 2.6f)) * (1.0f - seam * 0.75f);
        float3 granite = saturate(baseColor * stoneTone * graniteSpeck);
        float3 seamDark = mix(baseColor * 0.24f, float3(0.14f, 0.34f, 0.12f), moss);
        baseColor = saturate(mix(seamDark, granite, seam));
        roughness = clamp(mix(0.92f, 0.68f + (1.0f - graniteSpeck) * 0.18f, seam), 0.48f, 0.96f);
    } else if (patternCode == 52u) {
        // V7.6 52nd Built-In 3D Shader: Vibrant Peruvian Woven Andean Alpaca Geometric Diamond Tapestry!
        float2 uvT = float2((p.x + p.z * 0.7071f) * 3.4f, (p.y + p.z * 0.5f) * 3.4f);
        float2 f = abs(fract(uvT) - 0.5f) * 2.0f;
        float manh = f.x + f.y;
        float stepDiamond = fract(manh * 3.0f);
        float weave = 0.84f + 0.22f * sin(uvT.x * 28.0f) * sin(uvT.y * 28.0f);
        float3 crimson = float3(0.84f, 0.10f, 0.18f);
        float3 turq    = float3(0.08f, 0.68f, 0.74f);
        float3 gold    = float3(0.96f, 0.76f, 0.16f);
        float3 indigo  = float3(0.10f, 0.12f, 0.28f);
        float3 bandCol = (manh < 0.38f) ? gold : ((manh < 0.74f) ? turq : ((manh < 1.15f) ? crimson : indigo));
        float accent = smoothstep(0.42f, 0.58f, stepDiamond);
        baseColor = saturate(mix(bandCol, mix(baseColor, gold, 0.5f), accent * 0.32f) * weave);
        roughness = clamp(0.76f + (1.0f - weave) * 0.16f, 0.58f, 0.94f);
    } else if (patternCode == 53u) {
        // V7.7 53rd Built-In 3D Shader: Karnak / Luxor Carved Egyptian Limestone Hieroglyphic Cartouche Registers!
        float2 uvH = float2((p.x + p.z * 0.7071f) * 2.6f, p.y * 2.2f);
        float2 cell = floor(uvH);
        float2 f = fract(uvH);
        float registerBand = 1.0f - smoothstep(0.03f, 0.07f, min(f.y, 1.0f - f.y));
        float colDiv = 1.0f - smoothstep(0.025f, 0.06f, min(f.x, 1.0f - f.x));
        float seed = ptProcHash3(float3(cell.x, cell.y, 37.9f));
        float2 gc = abs(f - 0.5f);
        float ankhV = (1.0f - smoothstep(0.04f, 0.08f, gc.x)) * (1.0f - smoothstep(0.28f, 0.34f, gc.y));
        float ankhH = (1.0f - smoothstep(0.04f, 0.08f, abs(f.y - 0.58f))) * (1.0f - smoothstep(0.20f, 0.26f, gc.x));
        float cartRing = 1.0f - smoothstep(0.035f, 0.075f, abs(length(float2(gc.x * 1.45f, gc.y)) - 0.24f));
        float glyph = (seed < 0.35f) ? max(ankhV, ankhH) : ((seed < 0.70f) ? cartRing : max(cartRing * 0.8f, ankhV));
        float carve = saturate(max(max(registerBand, colDiv * 0.7f), glyph));
        float grain = 0.88f + 0.22f * ptProcNoise3(p * 11.0f);
        float3 lime = saturate(baseColor * grain);
        float3 incised = saturate(baseColor * float3(0.46f, 0.36f, 0.24f));
        baseColor = mix(lime, incised, carve * 0.72f);
        roughness = clamp(0.74f + carve * 0.16f, 0.54f, 0.94f);
    } else if (patternCode == 54u) {
        // V7.7 54th Built-In 3D Shader: Wind-Sculpted Sahara Erg Desert Sand Ripples & Quartz Micro-Sparkle!
        float drift = ptProcFBM3(p * 0.75f) * 1.8f;
        float r1 = 0.5f + 0.5f * sin((p.x * 5.2f + p.z * 2.8f) + drift * 2.4f);
        float r2 = 0.5f + 0.5f * sin((p.x * 11.5f + p.z * 6.2f) + drift * 3.1f);
        float crest = pow(r1, 1.8f) * 0.72f + r2 * 0.28f;
        float sparkle = smoothstep(0.86f, 0.97f, ptProcNoise3(p * 32.0f));
        float3 sunSand = saturate(baseColor * 1.16f + float3(0.10f, 0.05f, 0.01f));
        float3 troughSand = saturate(baseColor * 0.68f);
        baseColor = saturate(mix(troughSand, sunSand, crest) + float3(0.95f, 0.86f, 0.66f) * sparkle * 0.35f);
        roughness = clamp(mix(0.84f, 0.62f, crest) - sparkle * 0.42f, 0.18f, 0.94f);
    } else if (patternCode == 55u) {
        // V7.8 55th Built-In 3D Shader: Kyoto Spring Sakura Cherry Blossom Petals & Blush Canopy!
        float2 uvP = float2((p.x + p.y * 0.57735f) * 4.2f, (p.z + p.y * 0.57735f) * 4.2f);
        float2 cell = floor(uvP);
        float2 f = fract(uvP) - 0.5f;
        float seed = ptProcHash3(float3(cell.x, cell.y, 29.7f));
        float ang = atan2(f.y, f.x) + seed * 6.28318f;
        float r = length(f);
        float petalR = 0.26f + 0.12f * cos(ang * 5.0f);
        float blossom = 1.0f - smoothstep(petalR - 0.04f, petalR + 0.04f, r);
        float stamen = 1.0f - smoothstep(0.05f, 0.11f, r);
        float softVar = ptProcNoise3(p * 3.8f);
        float3 petalPink = mix(float3(0.98f, 0.72f, 0.82f), float3(1.0f, 0.92f, 0.95f), smoothstep(0.25f, 0.80f, softVar));
        float3 deepBlush = float3(0.92f, 0.42f, 0.60f);
        float3 bgCol = mix(baseColor, float3(0.95f, 0.64f, 0.76f), 0.55f);
        float3 flower = mix(petalPink, deepBlush, stamen * 0.82f);
        baseColor = saturate(mix(bgCol, flower, blossom));
        roughness = clamp(0.54f + (1.0f - blossom) * 0.24f, 0.32f, 0.88f);
    } else if (patternCode == 56u) {
        // V7.8 56th Built-In 3D Shader (9th Self-Illuminated Shader!): Warm Backlit Japanese Kumiko Shoji Paper Lattice!
        float2 uvS = float2((p.x + p.z) * 3.0f, p.y * 2.4f);
        float2 f = fract(uvS);
        float mullionX = smoothstep(0.045f, 0.085f, min(f.x, 1.0f - f.x));
        float mullionY = smoothstep(0.055f, 0.095f, min(f.y, 1.0f - f.y));
        float paperMask = mullionX * mullionY;
        float washiFiber = 0.90f + 0.16f * ptProcNoise3(p * 14.0f);
        float lanternGrad = 0.72f + 0.36f * exp(-pow(fract(p.y * 0.5f) - 0.5f, 2.0f) * 6.0f);
        float3 darkCedar = float3(0.11f, 0.06f, 0.03f);
        float3 warmWashi = mix(float3(1.0f, 0.86f, 0.58f), baseColor, 0.25f) * washiFiber;
        baseColor = saturate(mix(darkCedar, warmWashi, paperMask));
        roughness = clamp(mix(0.62f, 0.46f, paperMask), 0.28f, 0.85f);
        return float3(1.0f, 0.76f, 0.34f) * (paperMask * lanternGrad * 2.6f);
    } else if (patternCode == 57u) {
        // V7.9 57th Built-In 3D Shader: Alpine Fresh Powder Snow with Glacial Blue Shadows & Crystalline Glint Sparkles!
        float drift = ptProcFBM3(p * 1.15f);
        float windWave = 0.5f + 0.5f * sin(p.x * 2.8f + p.z * 1.9f + drift * 3.0f);
        float powder = ptProcNoise3(p * 11.5f);
        float sparkleA = smoothstep(0.84f, 0.96f, ptProcNoise3(p * 34.0f));
        float sparkleB = step(0.935f, ptProcHash3(floor(p * 42.0f)));
        float glint = saturate(sparkleA * 0.75f + sparkleB * 0.90f);
        float3 glacierShade = mix(baseColor * float3(0.76f, 0.87f, 0.99f), float3(0.74f, 0.86f, 0.99f), 0.35f);
        float3 sunSnow = saturate(mix(baseColor, float3(0.99f, 0.995f, 1.0f), 0.65f) * (0.95f + 0.08f * powder));
        baseColor = saturate(mix(glacierShade, sunSnow, smoothstep(0.18f, 0.82f, windWave * 0.65f + drift * 0.35f)) + float3(0.96f, 0.98f, 1.0f) * glint * 0.28f);
        roughness = clamp(mix(0.56f, 0.34f, powder) - glint * 0.30f, 0.06f, 0.84f);
    } else if (patternCode == 58u) {
        // V7.9 58th Built-In 3D Shader: Bavarian Medieval Fachwerk Half-Timbered Oak & Hand-Troweled Lime Plaster!
        float2 uvT = float2((p.x + p.z) * 1.35f, p.y * 1.15f);
        float2 cell = floor(uvT);
        float2 f = fract(uvT);
        float beamH = 1.0f - smoothstep(0.065f, 0.095f, min(f.y, 1.0f - f.y));
        float beamV = 1.0f - smoothstep(0.058f, 0.088f, min(f.x, 1.0f - f.x));
        float diagSign = (fmod(abs(cell.x + cell.y), 2.0f) < 1.0f) ? 1.0f : -1.0f;
        float dDiag = abs((f.x - 0.5f) + diagSign * (f.y - 0.5f)) * 0.70710678f;
        float beamDiag = (1.0f - smoothstep(0.042f, 0.068f, dDiag)) * step(0.18f, ptProcHash3(float3(cell.x, cell.y, 19.3f)));
        float timber = saturate(max(max(beamH, beamV), beamDiag));
        float woodGrain = 0.82f + 0.28f * ptProcNoise3(p * float3(16.0f, 3.5f, 16.0f));
        float trowel = 0.90f + 0.16f * ptProcFBM3(p * 4.2f);
        float3 darkOak = float3(0.16f, 0.095f, 0.055f) * woodGrain;
        float3 limePlaster = saturate(baseColor * trowel);
        baseColor = mix(limePlaster, darkOak, timber);
        roughness = clamp(mix(0.84f, 0.64f, timber), 0.42f, 0.95f);
    } else if (patternCode == 59u) {
        // V8.0 59th Built-In 3D Shader: Opulent Baroque Royal Velvet & Gold-Silk Damask Floral Medallion Brocade!
        float2 uvD = float2((p.x + p.z * 0.7071f) * 2.4f, (p.y + p.z * 0.5f) * 2.4f);
        float row = floor(uvD.y);
        float2 f = float2(fract(uvD.x + fmod(abs(row), 2.0f) * 0.5f), fract(uvD.y)) - 0.5f;
        float r = length(f);
        float ang = atan2(f.y, f.x);
        float petal = 0.22f + 0.14f * cos(ang * 4.0f) + 0.06f * cos(ang * 8.0f);
        float medallion = 1.0f - smoothstep(petal - 0.045f, petal + 0.035f, r);
        float ogee = 1.0f - smoothstep(0.025f, 0.065f, abs(r - (0.44f + 0.05f * cos(ang * 4.0f))));
        float ornament = saturate(max(medallion, ogee * 0.85f));
        float weave = 0.90f + 0.14f * sin(uvD.x * 38.0f) * sin(uvD.y * 38.0f);
        float3 deepVelvet = saturate(baseColor * 0.56f);
        float3 silkGold = saturate(mix(baseColor * 1.48f, float3(0.95f, 0.78f, 0.36f), 0.52f) * weave);
        baseColor = mix(deepVelvet, silkGold, ornament);
        roughness = clamp(mix(0.80f, 0.26f, ornament), 0.18f, 0.92f);
    } else if (patternCode == 60u) {
        // V8.0 60TH BUILT-IN 3D SHADER GRAND MILESTONE (10th Self-Illuminated 3D Shader!): Cosmic Galaxy Nebula Crystal Quartz!
        float3 w = float3(ptProcFBM3(p * 1.4f), ptProcFBM3(p * 1.4f + float3(5.2f, 1.3f, 3.7f)), ptProcFBM3(p * 1.4f + float3(2.1f, 8.4f, 6.1f)));
        float swirl = ptProcFBM3(p * 2.1f + w * 2.2f);
        float coreBand = smoothstep(0.32f, 0.78f, swirl);
        float plasmaVein = pow(saturate(1.0f - abs(sin((p.x * 2.8f + p.y * 2.2f + p.z * 2.5f) + w.x * 6.5f))), 4.5f);
        float starA = step(0.945f, ptProcHash3(floor(p * 26.0f)));
        float starB = smoothstep(0.86f, 0.97f, ptProcNoise3(p * 22.0f));
        float stars = saturate(starA * 0.95f + starB * 0.60f);
        float3 deepCosmos = float3(0.03f, 0.04f, 0.14f);
        float3 nebulaCyan = float3(0.08f, 0.82f, 0.96f);
        float3 nebulaMag  = float3(0.86f, 0.18f, 0.92f);
        float3 nebulaGold = float3(1.0f, 0.84f, 0.42f);
        float3 cloud = mix(nebulaCyan, nebulaMag, smoothstep(0.25f, 0.75f, w.y));
        baseColor = saturate(mix(deepCosmos, cloud, coreBand * 0.85f) + nebulaGold * (plasmaVein * 0.55f + stars * 0.85f));
        roughness = clamp(0.10f + (1.0f - coreBand) * 0.12f, 0.04f, 0.34f);
        return cloud * (coreBand * 2.4f + plasmaVein * 3.8f) + nebulaGold * (stars * 6.5f + plasmaVein * 1.8f);
    } else if (patternCode == 61u) {
        // V8.1 61st Built-In 3D Shader: Giant's Causeway / Icelandic Hexagonal Columnar Basalt & Volcanic Lichen!
        float2 uvH = float2(p.x, p.z) * 1.95f;
        float2 r = float2(1.0f, 1.7320508f);
        float2 h = r * 0.5f;
        float2 a = uvH - r * floor(uvH / r) - h;
        float2 b = (uvH - h) - r * floor((uvH - h) / r) - h;
        float2 gv = (dot(a, a) < dot(b, b)) ? a : b;
        float2 cellID = floor((uvH - gv) * 2.0f + 0.5f);
        float edgeDist = 0.5f - max(dot(abs(gv), normalize(r)), abs(gv.x));
        float joint = 1.0f - smoothstep(0.020f, 0.068f, edgeDist);
        float colSeed = ptProcHash3(float3(cellID.x, cellID.y, 17.3f));
        float stepBand = 1.0f - smoothstep(0.03f, 0.08f, min(fract(p.y * 1.4f + colSeed * 3.0f), 1.0f - fract(p.y * 1.4f + colSeed * 3.0f)));
        float fracture = saturate(max(joint, stepBand * 0.72f));
        float basaltGrain = 0.80f + 0.34f * ptProcFBM3(p * 5.2f);
        float mossPatch = smoothstep(0.68f, 0.86f, ptProcNoise3(p * 2.1f + float3(colSeed * 4.0f)));
        float3 rock = saturate(baseColor * (0.76f + 0.42f * colSeed) * basaltGrain);
        float3 lichen = float3(0.24f, 0.34f, 0.20f);
        float3 crevice = baseColor * 0.22f;
        baseColor = mix(mix(rock, lichen, mossPatch * 0.45f), crevice, fracture);
        roughness = clamp(mix(0.74f + (colSeed - 0.5f) * 0.14f, 0.94f, fracture), 0.46f, 0.96f);
    } else if (patternCode == 62u) {
        // V8.1 62nd Built-In 3D Shader: Hand-Laid Florentine 24k Gold Leaf Gilding with Square Leaf Seams & Crimson Bole Underlayer!
        float2 uvG = float2((p.x + p.z * 0.7071f) * 2.8f, (p.y + p.z * 0.5f) * 2.8f);
        float2 cell = floor(uvG);
        float2 f = fract(uvG);
        float seam = 1.0f - smoothstep(0.015f, 0.045f, min(min(f.x, 1.0f - f.x), min(f.y, 1.0f - f.y)));
        float leafTone = ptProcHash3(float3(cell.x, cell.y, 41.7f));
        float crackle = smoothstep(0.76f, 0.92f, ptProcFBM3(p * 9.5f));
        float burnish = 0.90f + 0.18f * ptProcNoise3(p * float3(18.0f, 4.0f, 18.0f));
        float3 goldA = float3(1.0f, 0.83f, 0.32f);
        float3 goldB = float3(0.95f, 0.72f, 0.22f);
        float3 leafCol = mix(goldA, goldB, leafTone) * burnish;
        float3 boleRed = float3(0.46f, 0.12f, 0.07f);
        baseColor = saturate(mix(leafCol, boleRed, crackle * 0.38f + seam * 0.24f));
        roughness = clamp(0.14f + leafTone * 0.10f + crackle * 0.28f + seam * 0.14f, 0.08f, 0.65f);
    } else if (patternCode == 63u) {
        // V8.3 63rd Built-In 3D Shader (11th Self-Illuminated 3D Shader!): Enchanted Bioluminescent Mycelium Vein Network!
        float3 w = float3(ptProcFBM3(p * 1.9f), ptProcFBM3(p * 1.9f + float3(4.3f, 7.1f, 2.9f)), ptProcFBM3(p * 1.9f + float3(8.7f, 1.6f, 5.4f)));
        float3 pw = p * 2.6f + w * 1.85f;
        float veinA = pow(saturate(1.0f - abs(sin(pw.x * 2.4f + cos(pw.z * 2.1f) * 1.4f + pw.y * 1.6f))), 7.0f);
        float veinB = pow(saturate(1.0f - abs(sin(pw.z * 2.8f - cos(pw.x * 1.9f) * 1.5f + pw.y * 2.2f))), 7.5f);
        float web = saturate(max(veinA, veinB * 0.90f));
        float sporeNode = pow(saturate(veinA * veinB * 3.8f), 1.6f);
        float mossTex = 0.75f + 0.35f * ptProcFBM3(p * 7.5f);
        float3 darkMoss = float3(0.035f, 0.065f, 0.085f) * mossTex;
        float3 cyanGlow = float3(0.06f, 0.95f, 0.88f);
        float3 violetGlow = float3(0.56f, 0.22f, 1.0f);
        float3 goldSpore = float3(0.86f, 1.0f, 0.42f);
        float3 glowTint = mix(cyanGlow, violetGlow, smoothstep(0.28f, 0.72f, w.y));
        baseColor = saturate(mix(darkMoss, glowTint, web * 0.88f) + goldSpore * sporeNode * 0.65f);
        roughness = clamp(mix(0.82f, 0.16f, saturate(web + sporeNode)), 0.10f, 0.92f);
        return glowTint * (web * 3.4f) + goldSpore * (sporeNode * 6.0f);
    } else if (patternCode == 64u) {
        // V8.3 64th Built-In 3D Shader: Hand-Knotted Silk Road Persian / Isfahan Medallion Carpet Weave!
        float2 uvC = float2(p.x + p.y * 0.25f, p.z + p.y * 0.25f) * 1.35f;
        float2 f = fract(uvC);
        float2 c = abs(f - 0.5f) * 2.0f;
        float diamond = c.x + c.y;
        float borderOuter = step(0.84f, max(c.x, c.y));
        float borderInner = step(0.74f, max(c.x, c.y)) * (1.0f - borderOuter);
        float medallion = 1.0f - smoothstep(0.42f, 0.48f, diamond);
        float innerStar = 1.0f - smoothstep(0.20f, 0.25f, max(c.x, c.y) * 0.72f + diamond * 0.38f);
        float floralMotif = smoothstep(0.55f, 0.72f, 0.5f + 0.5f * sin(f.x * 25.1327f) * sin(f.y * 25.1327f));
        float knot = 0.86f + 0.14f * sin(uvC.x * 160.0f) * sin(uvC.y * 160.0f);
        float3 crimson = float3(0.54f, 0.06f, 0.09f);
        float3 indigo  = float3(0.05f, 0.13f, 0.34f);
        float3 gold    = float3(0.88f, 0.68f, 0.22f);
        float3 ivory   = float3(0.92f, 0.86f, 0.72f);
        float3 col = crimson;
        col = mix(col, indigo, medallion * 0.92f);
        col = mix(col, gold, innerStar * 0.88f + borderInner * (0.45f + 0.55f * floralMotif));
        col = mix(col, indigo, borderOuter * 0.88f);
        col = mix(col, ivory, saturate(floralMotif * (0.36f * (1.0f - borderOuter) + 0.60f * borderOuter)));
        baseColor = saturate(col * knot);
        roughness = clamp(0.78f - innerStar * 0.16f - floralMotif * 0.08f, 0.45f, 0.92f);
    } else if (patternCode == 65u) {
        // V8.4 65th Built-In 3D Shader: Translucent Crystalline Himalayan Glacier Blue Ice with Deep Cerulean Crevasse Veins & Frost Sparkle!
        float3 warp = float3(ptProcFBM3(p * 1.4f), ptProcFBM3(p * 1.4f + float3(3.1f, 6.4f, 1.8f)), ptProcFBM3(p * 1.4f + float3(7.2f, 2.3f, 5.9f)));
        float3 q = p * 2.2f + warp * 1.15f;
        float striation = pow(saturate(1.0f - abs(sin(q.x * 2.6f + q.y * 1.4f - q.z * 2.1f))), 5.5f);
        float crevasse = smoothstep(0.62f, 0.90f, ptProcFBM3(p * 3.8f + warp * 0.7f));
        float frostMask = smoothstep(0.58f, 0.86f, ptProcNoise3(p * 5.2f + float3(0.0f, 1.8f, 0.0f)));
        float sparkle = step(0.955f, ptProcHash3(floor(p * 38.0f)));
        float3 deepGlacier = float3(0.04f, 0.34f, 0.68f);
        float3 cyanIce     = float3(0.32f, 0.78f, 0.96f);
        float3 frostSnow   = float3(0.90f, 0.96f, 1.0f);
        float3 col = mix(cyanIce, deepGlacier, crevasse * 0.82f);
        col = mix(col, frostSnow, saturate(striation * 0.68f + frostMask * 0.42f + sparkle * 0.9f));
        baseColor = saturate(col);
        roughness = clamp(mix(0.08f, 0.48f, frostMask) - sparkle * 0.06f, 0.03f, 0.68f);
    } else if (patternCode == 66u) {
        // V8.4 66th Built-In 3D Shader: Sacred Tibetan Repousse Gilded Mandala Filigree with Turquoise & Coral Inlays!
        float2 uvM = float2(p.x + p.z * 0.5f, p.y + p.z * 0.5f) * 1.65f;
        float2 f = fract(uvM) - 0.5f;
        float rad = length(f) * 2.0f;
        float ang = atan2(f.y, f.x);
        float petals = smoothstep(0.45f, 0.72f, 0.5f + 0.5f * cos(ang * 8.0f));
        float ringA = 1.0f - smoothstep(0.03f, 0.09f, abs(rad - 0.36f));
        float ringB = 1.0f - smoothstep(0.03f, 0.09f, abs(rad - 0.74f));
        float lotusMask = smoothstep(0.50f, 0.68f, petals * (1.0f - smoothstep(0.32f, 0.74f, rad)) * smoothstep(0.14f, 0.28f, rad));
        float jewelCenter = 1.0f - smoothstep(0.14f, 0.21f, rad);
        float cornerJewel = smoothstep(0.84f, 0.96f, max(abs(f.x), abs(f.y)) * 2.0f);
        float hammer = 0.90f + 0.14f * ptProcNoise3(p * 16.0f);
        float3 antiqueGold = float3(0.92f, 0.72f, 0.22f) * hammer;
        float3 burnishedBronze = float3(0.42f, 0.26f, 0.09f);
        float3 turquoise = float3(0.06f, 0.68f, 0.72f);
        float3 coralRed  = float3(0.78f, 0.18f, 0.12f);
        float ornament = saturate(ringA + ringB + lotusMask * 0.85f);
        float3 col = mix(burnishedBronze, antiqueGold, ornament);
        col = mix(col, turquoise, jewelCenter * 0.92f);
        col = mix(col, coralRed, cornerJewel * 0.82f);
        baseColor = saturate(col);
        roughness = clamp(mix(0.42f, 0.16f, saturate(ornament + jewelCenter)), 0.10f, 0.62f);
    } else if (patternCode == 67u) {
        // V8.5 67th Built-In 3D Shader (12th Self-Illuminated 3D Shader!): Abyssal Bioluminescent Moon-Jellyfish Filaments!
        float radial = (p.x == 0.0f && p.z == 0.0f) ? 0.0f : atan2(p.z, p.x);
        float rDist = length(float2(p.x, p.z));
        float warp = ptProcFBM3(p * 2.2f);
        float ribPulse = pow(saturate(0.5f + 0.5f * cos(radial * 16.0f + warp * 2.4f)), 4.0f);
        float marginBand = pow(saturate(0.5f + 0.5f * sin(p.y * 5.5f + rDist * 3.8f + warp * 3.0f)), 3.2f);
        float filament = saturate(ribPulse * 0.78f + marginBand * 0.65f);
        float3 deepIndigo = float3(0.05f, 0.06f, 0.24f);
        float3 neonCyan   = float3(0.08f, 0.92f, 1.0f);
        float3 neonMag    = float3(0.96f, 0.20f, 0.82f);
        float3 glowCol = mix(neonCyan, neonMag, smoothstep(0.22f, 0.78f, 0.5f + 0.5f * sin(p.y * 3.0f + warp * 4.0f)));
        baseColor = saturate(mix(deepIndigo, glowCol, filament * 0.90f));
        roughness = clamp(0.10f + (1.0f - filament) * 0.14f, 0.04f, 0.34f);
        return glowCol * (filament * 3.6f + ribPulse * marginBand * 3.2f);
    } else if (patternCode == 68u) {
        // V8.5 68th Built-In 3D Shader: Hand-Forged Parisian / Victorian Blackened Wrought-Iron Scrollwork!
        float2 uvI = float2(p.x + p.z * 0.7071f, p.y + p.z * 0.35f) * 2.4f;
        float2 f = fract(uvI) - 0.5f;
        float scrollA = 1.0f - smoothstep(0.05f, 0.12f, abs(length(f - float2(0.18f, 0.14f)) - 0.22f));
        float scrollB = 1.0f - smoothstep(0.05f, 0.12f, abs(length(f + float2(0.18f, 0.14f)) - 0.22f));
        float stem = 1.0f - smoothstep(0.03f, 0.08f, abs(f.x - sin(f.y * 6.28318f) * 0.14f));
        float relief = saturate(max(max(scrollA, scrollB), stem));
        float forgeScale = 0.82f + 0.28f * ptProcFBM3(p * 11.0f);
        float3 darkIron = float3(0.07f, 0.08f, 0.095f) * forgeScale;
        float3 burnishedRidge = float3(0.32f, 0.35f, 0.39f) * forgeScale;
        baseColor = saturate(mix(darkIron, burnishedRidge, relief * 0.75f));
        roughness = clamp(mix(0.62f, 0.28f, relief), 0.18f, 0.78f);
    }
    return float3(0.0f);
}

// V3.9 / V4.3 Analytical 3D Procedural Micro-Bump Height & Normal Perturbation (Path Tracer parity)
static inline float ptProcPatternHeight(uint patternCode, float3 p) {
    if (patternCode == 1u) {
        float n = ptProcNoise3(p * 1.15f);
        float v = pow(1.0f - abs(sin((p.x * 1.85f + p.y * 0.85f + p.z * 1.35f) + n * 4.5f)), 5.0f);
        return -0.35f * v + 0.18f * ptProcNoise3(p * 4.2f);
    } else if (patternCode == 2u) {
        float warp = ptProcNoise3(p * float3(0.65f, 1.5f, 1.5f));
        float rFrac = fract(length(p.yz + float2(warp * 0.45f, 0.0f)) * 4.0f + warp * 2.2f);
        float grain = smoothstep(0.0f, 0.22f, rFrac) * (1.0f - smoothstep(0.72f, 1.0f, rFrac));
        float fiber = ptProcNoise3(p * float3(1.8f, 18.0f, 18.0f));
        return 0.55f * grain + 0.30f * fiber;
    } else if (patternCode == 3u) {
        float3 f = fract(p);
        float edgeX = min(f.x, 1.0f - f.x);
        float edgeZ = min(f.z, 1.0f - f.z);
        float edgeY = min(f.y, 1.0f - f.y);
        float eMin1 = min(edgeX, min(edgeY, edgeZ));
        float eMax = max(edgeX, max(edgeY, edgeZ));
        float eMid = edgeX + edgeY + edgeZ - eMin1 - eMax;
        float groutDist = (eMin1 < 0.008f) ? eMid : eMin1;
        return smoothstep(0.010f, 0.032f, groutDist);
    } else if (patternCode == 4u) {
        return ptProcNoise3(p * float3(0.7f, 24.0f, 24.0f)) * 0.65f
             + ptProcNoise3(p * float3(2.1f, 52.0f, 52.0f) + float3(3.1f, 7.4f, 1.9f)) * 0.35f;
    } else if (patternCode == 5u) {
        return 0.45f * ptProcNoise3(p * 6.5f) + 0.25f * ptProcNoise3(p * 13.0f);
    } else if (patternCode == 6u) {
        float courseY = p.y * 2.2f;
        float row = floor(courseY);
        float rowFrac = fract(courseY);
        float horiz = (p.x + p.z) * 1.05f + fmod(abs(row), 2.0f) * 0.5f;
        float colFrac = fract(horiz);
        float mY = smoothstep(0.025f, 0.095f, min(rowFrac, 1.0f - rowFrac));
        float mX = smoothstep(0.018f, 0.075f, min(colFrac, 1.0f - colFrac));
        return (mY * mX) * (0.78f + 0.22f * ptProcNoise3(p * 5.2f));
    } else if (patternCode == 7u) {
        float2 uvW = float2(p.x + p.y * 0.5f, p.z + p.y * 0.5f) * 4.5f;
        float2 cell = floor(uvW);
        float2 f = fract(uvW);
        bool isWarp = (fmod(abs(cell.x + cell.y), 4.0f) < 2.0f);
        return isWarp ? sin(f.x * 3.14159265f) : (sin(f.y * 3.14159265f) * 0.85f);
    } else if (patternCode == 8u) {
        // Multi-octave capillary wave heightfield for shimmering broken sunset/sky reflections
        float n = ptProcNoise3(p * 1.15f);
        float h = 0.42f * sin(p.x * 2.1f + p.z * 1.4f + n * 1.4f)
                + 0.28f * sin(-p.x * 1.3f + p.z * 2.7f + 1.1f)
                + 0.18f * sin(p.x * 4.4f - p.z * 3.1f + n * 2.4f)
                + 0.12f * sin(p.x * 7.8f + p.z * 6.5f);
        return h;
    } else if (patternCode == 9u) {
        // V7.1 3x-Faster 9-Cell Tri-Projected Hammered Metal Micro-Bump Height!
        float2 q = float2(p.x + p.y * 0.57735f, p.z + p.y * 0.57735f) * 3.4f;
        float2 cellBase = floor(q);
        float2 f = fract(q);
        float minD = 4.0f;
        for (int dx = -1; dx <= 1; ++dx) {
            for (int dy = -1; dy <= 1; ++dy) {
                float2 nb = float2(float(dx), float(dy));
                float2 id = cellBase + nb;
                float2 rnd = float2(ptProcHash3(float3(id.x, id.y, 1.1f)), ptProcHash3(float3(id.x, id.y, 7.3f)));
                minD = min(minD, length(nb + 0.20f + 0.60f * rnd - f));
            }
        }
        return minD * minD;
    } else if (patternCode == 10u) {
        float2 uvH = float2(p.x + p.y * 0.5f, p.z + p.y * 0.8660254f) * 2.2f;
        float2 r = float2(1.0f, 1.7320508f);
        float2 h = r * 0.5f;
        float2 a = uvH - r * floor(uvH / r) - h;
        float2 b = (uvH - h) - r * floor((uvH - h) / r) - h;
        float2 gv = (dot(a, a) < dot(b, b)) ? a : b;
        float edgeDist = 0.5f - max(dot(abs(gv), normalize(r)), abs(gv.x));
        return smoothstep(0.020f, 0.085f, edgeDist);
    } else if (patternCode == 11u) {
        // V7.1 3x-Faster 9-Cell Tri-Projected Stained Glass Lead Micro-Bump!
        float2 q = float2(p.x + p.z * 0.7071f, p.y + p.z * 0.7071f) * 2.1f;
        float2 cellBase = floor(q);
        float2 f = fract(q);
        float d1 = 8.0f, d2 = 8.0f;
        for (int dx = -1; dx <= 1; ++dx) {
            for (int dy = -1; dy <= 1; ++dy) {
                float2 nb = float2(float(dx), float(dy));
                float2 id = cellBase + nb;
                float2 rnd = float2(ptProcHash3(float3(id.x, id.y, 2.3f)), ptProcHash3(float3(id.x, id.y, 6.7f)));
                float d = length(nb + 0.16f + 0.68f * rnd - f);
                if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
            }
        }
        float lead = 1.0f - smoothstep(0.055f, 0.115f, d2 - d1);
        float glassRipple = 0.18f * ptProcNoise3(p * 6.0f);
        return lead * 0.85f + glassRipple;
    } else if (patternCode == 12u) {
        float3 q = p * float3(2.8f, 6.2f, 6.2f);
        float w1 = ptProcNoise3(q * 0.65f);
        float folds = sin((q.x * 1.4f + q.y * 2.6f + q.z * 2.1f) + w1 * 7.5f);
        return smoothstep(-0.25f, 0.35f, folds);
    } else if (patternCode == 13u) {
        float2 uvC = float2(p.x + p.y * 0.7071f, p.z + p.y * 0.7071f) * 3.2f;
        float2 cell = floor(uvC);
        float2 f = fract(uvC);
        float h = ptProcHash3(float3(cell.x, cell.y, 19.3f));
        float h2 = ptProcHash3(float3(cell.x + 7.1f, cell.y - 3.3f, 5.7f));
        float dLineH = abs(f.y - 0.5f);
        float dLineV = abs(f.x - 0.5f);
        float dDiag = abs((f.x - 0.5f) + ((h > 0.5f) ? (f.y - 0.5f) : -(f.y - 0.5f))) * 0.7071f;
        float traceD = (h < 0.35f) ? min(dLineH, dLineV) : ((h < 0.70f) ? min(dLineH, dDiag) : min(dLineV, dDiag));
        float traceMask = 1.0f - smoothstep(0.045f, 0.085f, traceD);
        float padDist = length(f - float2(0.5f, 0.5f));
        float viaRing = (h2 > 0.55f) ? ((1.0f - smoothstep(0.14f, 0.19f, padDist)) * smoothstep(0.055f, 0.085f, padDist)) : 0.0f;
        return saturate(max(traceMask, viaRing));
    } else if (patternCode == 14u) {
        float2 uvS = float2((p.x + p.z) * 2.6f, p.y * 3.4f);
        float row = floor(uvS.y);
        float2 f0 = float2(fract(uvS.x + fmod(abs(row), 2.0f) * 0.5f) - 0.5f, fract(uvS.y));
        float2 f1 = float2(fract(uvS.x + fmod(abs(row + 1.0f), 2.0f) * 0.5f) - 0.5f, fract(uvS.y) - 1.0f);
        float d0 = length(float2(f0.x * 1.15f, f0.y));
        float d1 = length(float2(f1.x * 1.15f, f1.y + 0.55f));
        float dScale = (d1 < 0.58f) ? d1 : d0;
        return 1.0f - smoothstep(0.42f, 0.58f, dScale);
    } else if (patternCode == 15u) {
        float2 uvP = float2(p.x + p.y * 0.5f, p.z + p.y * 0.5f) * 2.8f;
        float2 diag = float2(uvP.x + uvP.y, uvP.x - uvP.y) * 0.7071f;
        float2 cell = floor(diag);
        float2 f = fract(diag);
        float parity = fmod(abs(cell.x + cell.y), 2.0f);
        float2 plankUV = (parity < 0.5f) ? float2(f.x * 3.0f, f.y) : float2(f.y * 3.0f, f.x);
        float2 pf = fract(plankUV);
        return smoothstep(0.02f, 0.06f, min(min(pf.x, 1.0f - pf.x), min(pf.y, 1.0f - pf.y)));
    } else if (patternCode == 16u) {
        float2 uvF = float2(p.x + p.z * 0.7071f, p.y + p.z * 0.7071f) * 2.4f;
        float2 tile = abs(fract(uvF) - 0.5f) * 2.0f;
        float r = length(tile - float2(0.5f, 0.5f));
        float ang = atan2(tile.y - 0.5f, tile.x - 0.5f);
        float scroll1 = 1.0f - smoothstep(0.055f, 0.125f, abs(r - (0.34f + 0.14f * sin(ang * 4.0f + sin(tile.x * 6.28318f) * 0.8f))));
        float scroll2 = 1.0f - smoothstep(0.045f, 0.105f, abs(length(tile) - (0.36f + 0.09f * cos(ang * 6.0f))));
        float rosette = 1.0f - smoothstep(0.06f, 0.14f, abs(r - 0.13f));
        float borderLine = 1.0f - smoothstep(0.035f, 0.075f, min(tile.x, tile.y));
        return saturate(max(max(scroll1, scroll2), max(rosette, borderLine * 0.85f)));
    } else if (patternCode == 17u) {
        // V7.1 3x-Faster 9-Cell Tri-Projected Glacial Ice Crack Micro-Bump!
        float2 q = float2(p.x + p.y * 0.57735f, p.z + p.y * 0.57735f) * 2.2f;
        float2 cellBase = floor(q);
        float2 f = fract(q);
        float d1 = 8.0f, d2 = 8.0f;
        for (int dx = -1; dx <= 1; ++dx) {
            for (int dy = -1; dy <= 1; ++dy) {
                float2 nb = float2(float(dx), float(dy));
                float2 id = cellBase + nb;
                float2 rnd = float2(ptProcHash3(float3(id.x, id.y, 3.1f)), ptProcHash3(float3(id.x, id.y, 8.9f)));
                float d = length(nb + 0.18f + 0.64f * rnd - f);
                if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
            }
        }
        return smoothstep(0.015f, 0.11f, d2 - d1) * (0.72f + 0.28f * ptProcNoise3(p * 4.5f));
    } else if (patternCode == 18u) {
        float2 uvK = float2(p.x + p.z * 0.7071f, p.y + p.z * 0.7071f) * 7.5f;
        float2 f = fract(uvK);
        float vx = abs(f.x - 0.5f) * 2.0f;
        float stitchY = fract(f.y + vx * 0.55f);
        return sin(stitchY * 3.14159265f) * sin(vx * 3.14159265f);
    } else if (patternCode == 19u) {
        // V6.8 3x-Faster 9-Cell Tri-Projected Cobblestone Micro-Bump Height!
        float2 q = float2(p.x + p.y * 0.57735f, p.z + p.y * 0.57735f) * 2.6f;
        float2 cellBase = floor(q);
        float2 f = fract(q);
        float d1 = 8.0f, d2 = 8.0f;
        for (int dx = -1; dx <= 1; ++dx) {
            for (int dy = -1; dy <= 1; ++dy) {
                float2 nb = float2(float(dx), float(dy));
                float2 id = cellBase + nb;
                float2 rnd = float2(ptProcHash3(float3(id.x, id.y, 5.3f)), ptProcHash3(float3(id.x, id.y, 19.4f)));
                float d = length(nb + 0.22f + 0.56f * rnd - f);
                if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
            }
        }
        return smoothstep(0.045f, 0.16f, d2 - d1) * (0.78f + 0.22f * ptProcNoise3(p * 8.0f));
    } else if (patternCode == 20u) {
        float2 uvZ = float2(p.x + p.y * 0.5f, p.z + p.y * 0.5f) * 2.6f;
        float2 cell = floor(uvZ);
        float2 f = fract(uvZ) - 0.5f;
        float2 af = abs(f);
        float2 rf = abs(float2(f.x + f.y, f.x - f.y) * 0.70710678f);
        float dStar = min(max(af.x, af.y), max(rf.x, rf.y));
        float tilt = (ptProcHash3(float3(cell.x, cell.y, 11.1f)) - 0.5f) * f.x * 0.35f;
        return smoothstep(0.015f, 0.045f, abs(dStar - 0.34f)) * (0.85f + tilt);
    } else if (patternCode == 21u) {
        // V7.1 3x-Faster 9-Cell Tri-Projected Volcanic Basalt Fissure Bump!
        float w = ptProcNoise3(p * 1.1f) * 0.55f;
        float2 q = float2(p.x + p.y * 0.57735f, p.z + p.y * 0.57735f) * 1.65f + float2(w);
        float2 cellBase = floor(q);
        float2 f = fract(q);
        float d1 = 8.0f, d2 = 8.0f;
        for (int dx = -1; dx <= 1; ++dx) {
            for (int dy = -1; dy <= 1; ++dy) {
                float2 nb = float2(float(dx), float(dy));
                float2 id = cellBase + nb;
                float2 rnd = float2(ptProcHash3(float3(id.x, id.y, 4.3f)), ptProcHash3(float3(id.x, id.y, 7.1f)));
                float d = length(nb + 0.16f + 0.68f * rnd - f);
                if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
            }
        }
        return smoothstep(0.02f, 0.16f, d2 - d1) * (0.68f + 0.32f * ptProcNoise3(p * 6.5f));
    } else if (patternCode == 22u) {
        float2 uvA = float2(p.x + p.z * 0.7071f, p.y * 1.25f) * 2.2f;
        float2 f = abs(fract(uvA) - 0.5f) * 2.0f;
        float boxOuter = 1.0f - smoothstep(0.78f, 0.88f, max(f.x, f.y));
        float boxMid   = smoothstep(0.46f, 0.56f, max(f.x, f.y)) * (1.0f - smoothstep(0.62f, 0.72f, max(f.x, f.y)));
        float boxInner = 1.0f - smoothstep(0.22f, 0.30f, max(f.x, f.y));
        float crossBar = (1.0f - smoothstep(0.08f, 0.14f, min(f.x, f.y))) * boxOuter;
        return saturate(max(max(boxMid, boxInner), crossBar * 0.85f));
    } else if (patternCode == 23u) {
        float2 uvN = float2(p.x + p.y * 0.7071f, p.z + p.y * 0.7071f) * 3.0f;
        float2 cell = floor(uvN);
        float2 f = fract(uvN);
        float h = ptProcHash3(float3(cell.x, cell.y, 61.3f));
        float dH = abs(f.y - 0.5f);
        float dV = abs(f.x - 0.5f);
        float dDiag = abs((f.x - 0.5f) + ((h > 0.5f) ? (f.y - 0.5f) : -(f.y - 0.5f))) * 0.7071f;
        float traceD = (h < 0.35f) ? min(dH, dV) : ((h < 0.70f) ? min(dH, dDiag) : min(dV, dDiag));
        return smoothstep(0.032f, 0.075f, traceD);
    } else if (patternCode == 24u) {
        float2 uvD = float2((p.x + p.z) * 2.2f, p.y * 2.4f);
        float row = floor(uvD.y);
        float2 f0 = float2(fract(uvD.x + fmod(abs(row), 2.0f) * 0.5f) - 0.5f, fract(uvD.y));
        float2 f1 = float2(fract(uvD.x + fmod(abs(row + 1.0f), 2.0f) * 0.5f) - 0.5f, fract(uvD.y) - 0.5f);
        bool useTop = (length(f1) < 0.52f && f1.y >= -0.05f);
        float2 fv = useTop ? f1 : f0;
        float rv = length(fv);
        float ang = atan2(max(fv.y, 0.001f), fv.x);
        float arcO = 1.0f - smoothstep(0.025f, 0.060f, abs(rv - 0.49f));
        float arcM = 1.0f - smoothstep(0.020f, 0.050f, abs(rv - 0.34f));
        float spk  = (1.0f - smoothstep(0.05f, 0.11f, abs(sin(ang * 7.0f)))) * smoothstep(0.16f, 0.22f, rv) * (1.0f - smoothstep(0.47f, 0.51f, rv));
        return saturate(max(max(arcO, arcM), spk * 0.85f));
    } else if (patternCode == 25u) {
        float2 uvH = float2(p.x + p.y * 0.57735f, p.z + p.y * 0.57735f) * 4.2f;
        float2 skew = float2(uvH.x + uvH.y * 0.5f, uvH.y * 0.8660254f);
        float2 cell = floor(skew);
        float2 f = fract(skew);
        bool upperTri = (f.x + f.y > 1.0f);
        float tilt = (ptProcHash3(float3(cell.x, cell.y, upperTri ? 31.7f : 73.1f)) - 0.5f);
        float edgeD = min(min(f.x, f.y), abs(1.0f - f.x - f.y));
        return smoothstep(0.02f, 0.09f, edgeD) * (0.75f + tilt * (f.x - f.y));
    } else if (patternCode == 26u) {
        // V7.1 3x-Faster 9-Cell Tri-Projected Cracked Earth Regolith Bump!
        float w = ptProcNoise3(p * 1.4f) * 0.42f;
        float2 q = float2(p.x + p.y * 0.57735f, p.z + p.y * 0.57735f) * 1.85f + float2(w);
        float2 cellBase = floor(q);
        float2 f = fract(q);
        float d1 = 8.0f, d2 = 8.0f;
        for (int dx = -1; dx <= 1; ++dx) {
            for (int dy = -1; dy <= 1; ++dy) {
                float2 nb = float2(float(dx), float(dy));
                float2 id = cellBase + nb;
                float2 rnd = float2(ptProcHash3(float3(id.x, id.y, 3.1f)), ptProcHash3(float3(id.x, id.y, 8.7f)));
                float d = length(nb + 0.18f + 0.64f * rnd - f);
                if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
            }
        }
        float crackDist = d2 - d1;
        float plate = smoothstep(0.025f, 0.13f, crackDist);
        float ripple = 0.15f * sin(p.x * 11.0f + p.z * 6.5f);
        return plate * (0.82f + 0.18f * ptProcNoise3(p * 6.5f) + ripple);
    } else if (patternCode == 27u) {
        float2 uvR = float2(p.x + p.y * 0.7071f, p.z + p.y * 0.7071f) * 5.2f;
        float2 cell = floor(uvR);
        float2 f = fract(uvR);
        bool horizOver = (fmod(abs(cell.x + cell.y), 2.0f) < 1.0f);
        float sCoord = horizOver ? f.y : f.x;
        float aCoord = horizOver ? f.x : f.y;
        float cane = sin(clamp((sCoord - 0.08f) / 0.84f, 0.0f, 1.0f) * 3.14159265f);
        return cane * (0.65f + 0.35f * sin(aCoord * 3.14159265f));
    } else if (patternCode == 28u) {
        float macro = ptProcNoise3(p * 1.65f);
        float tufts = ptProcNoise3(p * 9.5f + float3(macro * 1.2f));
        return smoothstep(0.32f, 0.68f, macro) * 0.60f + tufts * 0.40f;
    } else if (patternCode == 29u) {
        float2 uvC = float2(p.x + p.z * 0.7071f, p.y + p.z * 0.7071f) * 3.0f;
        float2 cell = floor(uvC);
        float2 f = fract(uvC) - 0.5f;
        float2 q1 = (fmod(abs(cell.x + cell.y), 2.0f) < 0.5f) ? f : float2(-f.x, f.y);
        float dStrand = min(abs(length(q1 - float2(0.5f, 0.5f)) - 0.5f), abs(length(q1 + float2(0.5f, 0.5f)) - 0.5f));
        return smoothstep(0.17f, 0.04f, dStrand);
    } else if (patternCode == 30u) {
        float w1 = ptProcNoise3(p * 1.8f);
        return 0.5f + 0.5f * sin(w1 * 6.0f + p.x * 2.2f + p.y * 2.6f);
    } else if (patternCode == 31u) {
        // V7.1 3x-Faster 9-Cell Tri-Projected Kintsugi Gold Seam Bump!
        float w = ptProcNoise3(p * 1.3f) * 0.40f;
        float2 q = float2(p.x + p.y * 0.57735f, p.z + p.y * 0.57735f) * 1.95f + float2(w);
        float2 cellBase = floor(q);
        float2 f = fract(q);
        float d1 = 8.0f, d2 = 8.0f;
        for (int dx = -1; dx <= 1; ++dx) {
            for (int dy = -1; dy <= 1; ++dy) {
                float2 nb = float2(float(dx), float(dy));
                float2 id = cellBase + nb;
                float2 rnd = float2(ptProcHash3(float3(id.x, id.y, 2.9f)), ptProcHash3(float3(id.x, id.y, 6.3f)));
                float d = length(nb + 0.16f + 0.68f * rnd - f);
                if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
            }
        }
        return (1.0f - smoothstep(0.018f, 0.072f, d2 - d1)) * 0.70f + 0.12f * ptProcNoise3(p * 8.0f);
    } else if (patternCode == 32u) {
        float2 uvR = float2(p.x + p.z * 0.7071f, p.y * 1.15f) * 2.8f;
        float2 f = fract(uvR) - 0.5f;
        float dRune = min(abs(f.x), abs(abs(f.y) - 0.45f));
        return smoothstep(0.025f, 0.075f, dRune) * (0.75f + 0.25f * ptProcNoise3(p * 6.0f));
    } else if (patternCode == 33u) {
        float2 uvT = float2((p.x + p.z * 0.7071f) * 3.8f, (p.y + p.z * 0.7071f) * 2.4f);
        float2 f = fract(uvT);
        return sin(f.x * 3.14159265f) * smoothstep(0.0f, 0.16f, f.y);
    } else if (patternCode == 34u) {
        float3 w = p * 2.8f + float3(ptProcNoise3(p * 1.9f) * 1.65f);
        return 0.5f + 0.5f * sin(w.x * 3.6f + cos(w.y * 3.2f + sin(w.z * 3.4f)));
    } else if (patternCode == 35u) {
        return ptProcNoise3(p * 2.4f) * 0.65f + ptProcNoise3(p * 6.5f) * 0.35f;
    } else if (patternCode == 36u) {
        return ptProcNoise3(p * 5.2f) * 0.5f;
    } else if (patternCode == 37u) {
        float2 uvQ = float2(p.x + p.z * 0.7071f, p.y + p.z * 0.7071f) * 3.8f;
        float2 rotQ = float2(uvQ.x + uvQ.y, uvQ.x - uvQ.y) * 0.70710678f;
        float2 af = abs(fract(rotQ) - 0.5f);
        return sin((0.5f - af.x) * 3.14159265f) * sin((0.5f - af.y) * 3.14159265f);
    } else if (patternCode == 38u) {
        float rowFrac = fract((p.y + p.z * 0.7071f) * 3.4f);
        float groove = smoothstep(0.025f, 0.095f, min(rowFrac, 1.0f - rowFrac));
        return groove * (0.78f + 0.22f * ptProcNoise3(p * float3(1.5f, 14.0f, 14.0f)));
    } else if (patternCode == 39u) {
        float2 uvE = float2(p.x + p.z * 0.7071f, p.y + p.z * 0.7071f) * 3.0f;
        float2 f = fract(uvE) - 0.5f;
        float r = length(f);
        float ang = (f.x == 0.0f && f.y == 0.0f) ? 0.0f : atan2(f.y, f.x);
        float petalR = 0.30f + 0.11f * cos(ang * 6.0f);
        return 1.0f - smoothstep(0.018f, 0.048f, min(abs(r - petalR), abs(r - 0.13f)));
    } else if (patternCode == 40u) {
        return ptProcNoise3(p * 4.5f) * 0.45f;
    } else if (patternCode == 41u) {
        return ptProcFBM3(p * 2.2f) * 0.60f + ptProcNoise3(p * 9.5f) * 0.40f;
    } else if (patternCode == 42u) {
        float2 uvS = float2((p.x + p.z * 0.7071f) * 2.6f, (p.y + p.z * 0.5f) * 4.8f);
        float row = floor(uvS.y);
        float2 f0 = float2(fract(uvS.x + fmod(abs(row), 2.0f) * 0.5f) - 0.5f, fract(uvS.y));
        float2 f1 = float2(fract(uvS.x + fmod(abs(row + 1.0f), 2.0f) * 0.5f) - 0.5f, fract(uvS.y) - 0.5f);
        float d1 = length(f1);
        float rv = (d1 < 0.50f && f1.y >= -0.02f) ? d1 : length(f0);
        return smoothstep(0.65f, 0.92f, 0.5f + 0.5f * cos(rv * 37.6991f));
    } else if (patternCode == 43u) {
        float warp = ptProcNoise3(p * 1.4f) * 0.55f;
        float strata = 0.5f + 0.5f * sin(p.y * 6.5f + warp * 4.2f);
        return strata * 0.55f + ptProcNoise3(p * 9.0f) * 0.45f;
    } else if (patternCode == 44u) {
        return 0.45f * sin(p.x * 3.1f + p.z * 2.4f) + 0.35f * sin(-p.x * 2.2f + p.z * 3.8f) + 0.20f * ptProcNoise3(p * 5.0f);
    } else if (patternCode == 45u) {
        float2 f = fract(float2((p.x + p.z) * 2.6f, p.y * 3.4f));
        float pane = smoothstep(0.05f, 0.10f, min(f.x, 1.0f - f.x)) * smoothstep(0.08f, 0.14f, min(f.y, 1.0f - f.y));
        return (1.0f - pane) * 0.70f + ptProcNoise3(float3(p.x * 18.0f, p.y * 2.2f, p.z * 18.0f)) * 0.30f;
    } else if (patternCode == 46u) {
        float2 uvH = float2(p.x + p.y * 0.5f, p.z + p.y * 0.8660254f) * 3.2f;
        float2 r = float2(1.0f, 1.7320508f);
        float2 h = r * 0.5f;
        float2 a = uvH - r * floor(uvH / r) - h;
        float2 b = (uvH - h) - r * floor((uvH - h) / r) - h;
        float2 gv = (dot(a, a) < dot(b, b)) ? a : b;
        float edgeD = 0.5f - max(dot(abs(gv), normalize(r)), abs(gv.x));
        return smoothstep(0.022f, 0.072f, edgeD);
    } else if (patternCode == 47u) {
        return 0.5f + 0.5f * sin(p.y * 6.0f + ptProcNoise3(p * 2.2f) * 5.0f);
    } else if (patternCode == 48u) {
        return ptProcFBM3(p * 2.0f) * 0.65f + ptProcNoise3(p * 10.5f) * 0.35f;
    } else if (patternCode == 49u) {
        float2 f = fract(float2((p.x + p.z * 0.7071f) * 2.4f, (p.y + p.z * 0.5f) * 2.4f)) - 0.5f;
        float r = length(f);
        return 1.0f - smoothstep(0.06f, 0.22f, abs(sin(atan2(f.y, f.x) * 4.0f + r * 12.0f)) * r);
    } else if (patternCode == 50u) {
        return 0.5f + 0.5f * sin(length(p.xy) * 6.5f + ptProcNoise3(p * 2.4f) * 5.0f);
    } else if (patternCode == 51u) {
        float2 q = float2(p.x + p.z * 0.7071f, p.y * 1.15f) * 2.2f;
        float2 cellBase = floor(q);
        float2 f = fract(q);
        float d1 = 8.0f, d2 = 8.0f;
        for (int dx = -1; dx <= 1; ++dx) {
            for (int dy = -1; dy <= 1; ++dy) {
                float2 nb = float2(float(dx), float(dy));
                float2 id = cellBase + nb;
                float2 rnd = float2(ptProcHash3(float3(id.x, id.y, 13.7f)), ptProcHash3(float3(id.x, id.y, 57.1f)));
                float d = length(nb + 0.16f + 0.68f * rnd - f);
                if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
            }
        }
        return smoothstep(0.022f, 0.088f, d2 - d1) * (0.76f + 0.24f * ptProcNoise3(p * 9.0f));
    } else if (patternCode == 52u) {
        float2 uvT = float2((p.x + p.z * 0.7071f) * 3.4f, (p.y + p.z * 0.5f) * 3.4f);
        return 0.5f + 0.5f * sin(uvT.x * 28.0f) * sin(uvT.y * 28.0f);
    } else if (patternCode == 53u) {
        float2 f = fract(float2((p.x + p.z * 0.7071f) * 2.6f, p.y * 2.2f));
        float groove = smoothstep(0.03f, 0.07f, min(f.y, 1.0f - f.y));
        float2 gc = abs(f - 0.5f);
        float ring = smoothstep(0.035f, 0.075f, abs(length(float2(gc.x * 1.45f, gc.y)) - 0.24f));
        return groove * ring * (0.82f + 0.18f * ptProcNoise3(p * 11.0f));
    } else if (patternCode == 54u) {
        float drift = ptProcNoise3(p * 0.8f) * 1.8f;
        return 0.65f * sin(p.x * 5.2f + p.z * 2.8f + drift * 2.4f) + 0.35f * sin(p.x * 11.5f + p.z * 6.2f + drift * 3.1f);
    } else if (patternCode == 55u) {
        return ptProcNoise3(p * 5.5f) * 0.65f + ptProcNoise3(p * 14.0f) * 0.35f;
    } else if (patternCode == 56u) {
        float2 f = fract(float2((p.x + p.z) * 3.0f, p.y * 2.4f));
        float pane = smoothstep(0.045f, 0.085f, min(f.x, 1.0f - f.x)) * smoothstep(0.055f, 0.095f, min(f.y, 1.0f - f.y));
        return (1.0f - pane) * 0.85f + ptProcNoise3(p * 14.0f) * 0.15f;
    } else if (patternCode == 57u) {
        float drift = ptProcNoise3(p * 1.15f);
        return 0.52f * sin(p.x * 2.8f + p.z * 1.9f + drift * 3.0f) + 0.30f * drift + 0.18f * ptProcNoise3(p * 14.0f);
    } else if (patternCode == 58u) {
        float2 uvT = float2((p.x + p.z) * 1.35f, p.y * 1.15f);
        float2 cell = floor(uvT);
        float2 f = fract(uvT);
        float beamH = 1.0f - smoothstep(0.065f, 0.095f, min(f.y, 1.0f - f.y));
        float beamV = 1.0f - smoothstep(0.058f, 0.088f, min(f.x, 1.0f - f.x));
        float diagSign = (fmod(abs(cell.x + cell.y), 2.0f) < 1.0f) ? 1.0f : -1.0f;
        float dDiag = abs((f.x - 0.5f) + diagSign * (f.y - 0.5f)) * 0.70710678f;
        float beamDiag = (1.0f - smoothstep(0.042f, 0.068f, dDiag)) * step(0.18f, ptProcHash3(float3(cell.x, cell.y, 19.3f)));
        float timber = saturate(max(max(beamH, beamV), beamDiag));
        return timber * 0.84f + ptProcNoise3(p * 6.5f) * 0.16f;
    } else if (patternCode == 59u) {
        float2 uvD = float2((p.x + p.z * 0.7071f) * 2.4f, (p.y + p.z * 0.5f) * 2.4f);
        float row = floor(uvD.y);
        float2 f = float2(fract(uvD.x + fmod(abs(row), 2.0f) * 0.5f), fract(uvD.y)) - 0.5f;
        float r = length(f);
        float ang = atan2(f.y, f.x);
        float petal = 0.22f + 0.14f * cos(ang * 4.0f) + 0.06f * cos(ang * 8.0f);
        return (1.0f - smoothstep(petal - 0.045f, petal + 0.035f, r)) * 0.80f + (0.5f + 0.5f * sin(uvD.x * 38.0f) * sin(uvD.y * 38.0f)) * 0.20f;
    } else if (patternCode == 60u) {
        return ptProcFBM3(p * 2.2f) * 0.65f + ptProcNoise3(p * 8.5f) * 0.35f;
    } else if (patternCode == 61u) {
        float2 uvH = float2(p.x, p.z) * 1.95f;
        float2 r = float2(1.0f, 1.7320508f);
        float2 h = r * 0.5f;
        float2 a = uvH - r * floor(uvH / r) - h;
        float2 b = (uvH - h) - r * floor((uvH - h) / r) - h;
        float2 gv = (dot(a, a) < dot(b, b)) ? a : b;
        float edgeD = 0.5f - max(dot(abs(gv), normalize(r)), abs(gv.x));
        return smoothstep(0.020f, 0.072f, edgeD) * (0.76f + 0.24f * ptProcNoise3(p * 6.5f));
    } else if (patternCode == 62u) {
        float2 f = fract(float2((p.x + p.z * 0.7071f) * 2.8f, (p.y + p.z * 0.5f) * 2.8f));
        float seam = smoothstep(0.015f, 0.045f, min(min(f.x, 1.0f - f.x), min(f.y, 1.0f - f.y)));
        return seam * 0.72f + ptProcNoise3(p * 12.0f) * 0.28f;
    } else if (patternCode == 63u) {
        float3 pw = p * 2.6f + ptProcFBM3(p * 1.9f) * 1.85f;
        float vA = pow(saturate(1.0f - abs(sin(pw.x * 2.4f + cos(pw.z * 2.1f) * 1.4f + pw.y * 1.6f))), 7.0f);
        return vA * 0.65f + ptProcNoise3(p * 8.0f) * 0.35f;
    } else if (patternCode == 64u) {
        float2 uvC = float2(p.x + p.y * 0.25f, p.z + p.y * 0.25f) * 1.35f;
        return 0.5f + 0.32f * sin(uvC.x * 120.0f) * sin(uvC.y * 120.0f) + 0.18f * ptProcNoise3(p * 14.0f);
    } else if (patternCode == 65u) {
        float3 q = p * 2.2f + ptProcFBM3(p * 1.4f) * 1.15f;
        float stri = pow(saturate(1.0f - abs(sin(q.x * 2.6f + q.y * 1.4f - q.z * 2.1f))), 5.5f);
        return stri * 0.55f + ptProcFBM3(p * 4.5f) * 0.45f;
    } else if (patternCode == 66u) {
        float2 f = fract(float2(p.x + p.z * 0.5f, p.y + p.z * 0.5f) * 1.65f) - 0.5f;
        float rad = length(f) * 2.0f;
        float ring = (1.0f - smoothstep(0.03f, 0.09f, abs(rad - 0.36f))) + (1.0f - smoothstep(0.03f, 0.09f, abs(rad - 0.74f)));
        return saturate(ring) * 0.72f + ptProcNoise3(p * 14.0f) * 0.28f;
    } else if (patternCode == 67u) {
        float radial = (p.x == 0.0f && p.z == 0.0f) ? 0.0f : atan2(p.z, p.x);
        float rib = pow(saturate(0.5f + 0.5f * cos(radial * 16.0f + ptProcFBM3(p * 2.2f) * 2.4f)), 4.0f);
        return rib * 0.65f + ptProcNoise3(p * 6.0f) * 0.35f;
    } else if (patternCode == 68u) {
        float2 f = fract(float2(p.x + p.z * 0.7071f, p.y + p.z * 0.35f) * 2.4f) - 0.5f;
        float sA = 1.0f - smoothstep(0.05f, 0.12f, abs(length(f - float2(0.18f, 0.14f)) - 0.22f));
        float sB = 1.0f - smoothstep(0.05f, 0.12f, abs(length(f + float2(0.18f, 0.14f)) - 0.22f));
        return max(sA, sB) * 0.74f + ptProcFBM3(p * 11.0f) * 0.26f;
    }
    return 0.0f;
}

static inline float3 ptApplyProceduralSurfaceBump(
    uint patternCode,
    float scale,
    float3 metricLocalPos,
    float4x4 modelMatrix,
    float3 N,
    float3 Ng,
    float3 V
) {
    if (patternCode == 0u) {
        return N;
    }
    float s = clamp(scale, 0.05f, 100.0f);
    float3 p = metricLocalPos * s + float3(0.0017f, 0.0031f, 0.0023f);
    float eps = 0.008f;
    float h0 = ptProcPatternHeight(patternCode, p);
    float3 gradLocal = float3(
        ptProcPatternHeight(patternCode, p + float3(eps, 0.0f, 0.0f)) - h0,
        ptProcPatternHeight(patternCode, p + float3(0.0f, eps, 0.0f)) - h0,
        ptProcPatternHeight(patternCode, p + float3(0.0f, 0.0f, eps)) - h0
    ) / eps;
    float3 r0 = ptSafeNormalize(modelMatrix[0].xyz, float3(1.0f, 0.0f, 0.0f));
    float3 r1 = ptSafeNormalize(modelMatrix[1].xyz, float3(0.0f, 1.0f, 0.0f));
    float3 r2 = ptSafeNormalize(modelMatrix[2].xyz, float3(0.0f, 0.0f, 1.0f));
    float3 gradWorld = r0 * gradLocal.x + r1 * gradLocal.y + r2 * gradLocal.z;
    float3 gradTangent = gradWorld - N * dot(gradWorld, N);
    float amp = (patternCode == 6u) ? 0.022f :
                (patternCode == 8u) ? 0.024f :
                (patternCode == 9u) ? 0.020f :
                (patternCode == 10u) ? 0.018f :
                (patternCode == 11u) ? 0.020f :
                (patternCode == 12u) ? 0.011f :
                (patternCode == 13u) ? 0.014f :
                (patternCode == 14u) ? 0.020f :
                (patternCode == 15u) ? 0.014f :
                (patternCode == 16u) ? 0.018f :
                (patternCode == 17u) ? 0.022f :
                (patternCode == 18u) ? 0.016f :
                (patternCode == 19u) ? 0.026f :
                (patternCode == 20u) ? 0.016f :
                (patternCode == 21u) ? 0.028f :
                (patternCode == 22u) ? 0.024f :
                (patternCode == 23u) ? 0.014f :
                (patternCode == 24u) ? 0.018f :
                (patternCode == 25u) ? 0.020f :
                (patternCode == 26u) ? 0.028f :
                (patternCode == 27u) ? 0.022f :
                (patternCode == 28u) ? 0.024f :
                (patternCode == 29u) ? 0.022f :
                (patternCode == 30u) ? 0.008f :
                (patternCode == 31u) ? 0.016f :
                (patternCode == 32u) ? 0.022f :
                (patternCode == 33u) ? 0.026f :
                (patternCode == 34u) ? 0.024f :
                (patternCode == 35u) ? 0.009f :
                (patternCode == 36u) ? 0.008f :
                (patternCode == 37u) ? 0.024f :
                (patternCode == 38u) ? 0.018f :
                (patternCode == 39u) ? 0.016f :
                (patternCode == 40u) ? 0.008f :
                (patternCode == 41u) ? 0.018f :
                (patternCode == 42u) ? 0.014f :
                (patternCode == 43u) ? 0.022f :
                (patternCode == 44u) ? 0.018f :
                (patternCode == 45u) ? 0.015f :
                (patternCode == 46u) ? 0.018f :
                (patternCode == 47u) ? 0.008f :
                (patternCode == 48u) ? 0.012f :
                (patternCode == 49u) ? 0.018f :
                (patternCode == 50u) ? 0.010f :
                (patternCode == 51u) ? 0.024f :
                (patternCode == 52u) ? 0.014f :
                (patternCode == 53u) ? 0.020f :
                (patternCode == 54u) ? 0.024f :
                (patternCode == 55u) ? 0.014f :
                (patternCode == 56u) ? 0.018f :
                (patternCode == 57u) ? 0.016f :
                (patternCode == 58u) ? 0.022f :
                (patternCode == 59u) ? 0.015f :
                (patternCode == 60u) ? 0.010f :
                (patternCode == 61u) ? 0.026f :
                (patternCode == 62u) ? 0.012f :
                (patternCode == 63u) ? 0.018f :
                (patternCode == 64u) ? 0.016f :
                (patternCode == 65u) ? 0.022f :
                (patternCode == 66u) ? 0.019f :
                (patternCode == 67u) ? 0.014f :
                (patternCode == 68u) ? 0.024f :
                (patternCode == 3u) ? 0.014f :
                (patternCode == 2u) ? 0.010f :
                (patternCode == 7u) ? 0.010f :
                (patternCode == 4u) ? 0.006f :
                (patternCode == 5u) ? 0.009f : 0.007f;
    float3 bumped = ptSafeNormalize(N - gradTangent * amp, N);
    return (dot(bumped, Ng) > 0.05f && dot(bumped, V) > 1e-4f) ? bumped : N;
}

// Only scenes with such surfaces carry this rule, because the code alone makes every ray slower. OverlappingSurfaces.swift
// finds the triangles.
constant bool kSettleTies [[function_constant(0)]];
// A light with a size still reaches a surface when its middle lies behind it. So no light gets a chance of zero.
constant float kPTUnseenLamp = 0.05f;
constant bool kPTPatterns [[function_constant(20)]];
constant bool kHasPatterns = !is_function_constant_defined(kPTPatterns) || kPTPatterns;
constant bool kPTRealSize [[function_constant(4)]];
constant bool kHasRealSize = !is_function_constant_defined(kPTRealSize) || kPTRealSize;
constant bool kPTDrawn [[function_constant(5)]];
constant bool kHasDrawn = !is_function_constant_defined(kPTDrawn) || kPTDrawn;
constant bool kPTPasses [[function_constant(6)]];
constant bool kHasPasses = !is_function_constant_defined(kPTPasses) || kPTPasses;
constant bool kPTAlphaShadow [[function_constant(7)]];
constant bool kHasAlphaShadow = !is_function_constant_defined(kPTAlphaShadow) || kPTAlphaShadow;
constant bool kPTExtendedBSDF [[function_constant(8)]];
constant bool kHasExtendedBSDF = !is_function_constant_defined(kPTExtendedBSDF) || kPTExtendedBSDF;
constant bool kPTEnvEffects [[function_constant(9)]];
constant bool kHasEnvEffects = !is_function_constant_defined(kPTEnvEffects) || kPTEnvEffects;
constant bool kPTAudit [[function_constant(10)]];
constant bool kPTBeauty [[function_constant(22)]];
constant bool kBeautyOnly = is_function_constant_defined(kPTBeauty) && kPTBeauty;
constant bool kPTReplay [[function_constant(21)]];
constant bool kReplayOnly = is_function_constant_defined(kPTReplay) && kPTReplay;
constant bool kHasAudit = !is_function_constant_defined(kPTAudit) || kPTAudit;

// The most light that a material lets through anywhere. An image can hold the metal, and then the number alone would call
// glass solid.
inline float ptMostClear(device const PTMaterial& mat) {
    return saturate(mat.coatTransParams.z) * (mat.metallicRoughnessTexIndex >= 0 ? 1.0f : 1.0f - saturate(mat.pbrParams.x));
}

// A surface's turn among those in the same place. Glass comes after everything else, because light can't leave it through
// a solid surface. The rest follows scene order.
inline uint4 ptTurn(uint instance, uint geometry, uint primitive, device const PTInstanceMeta* instances,
                    device const PTSubmeshMeta* submeshes, device const PTMaterial* materials) {
    uint part = instances[instance].submeshBaseIndex + min(geometry, max(instances[instance].submeshCount, 1u) - 1u);
    device const PTMaterial& mat = materials[submeshes[part].materialIndex];
    return uint4(ptMostClear(mat) > 0.05f ? 1u : 0u, instance, geometry, primitive);
}

inline bool ptBefore(uint4 a, uint4 b) {
    return a.x != b.x ? a.x < b.x : a.y != b.y ? a.y < b.y : a.z != b.z ? a.z < b.z : a.w < b.w;
}

// The queues carry a float2 hit coordinate. Curves interpolate the two
// endpoints with t. The submesh tag survives sorting, unlike the ray result.
using PTSurfaceHit = intersector<triangle_data, curve_data, instancing>::result_type;
inline PTSurfaceHit ptSurfaceHit(PTSurfaceHit h) {
    if (h.type == intersection_type::curve) {
        h.triangle_barycentric_coord = float2(h.curve_parameter, 0.0f);
        h.type = intersection_type::triangle;
    }
    return h;
}



// The hit is on the round surface, not its centerline. Evaluate the same
// cubic as Metal and use its derivative for the strand lighting frame.
inline void ptCurveFrame(float4x4 model, float3x3 normals, PTVertex a, PTVertex b,
                         float t, float3 contact, thread float3& worldP, thread float3& localPos,
                         thread float3& localN, thread float3& edgeA, thread float3& edgeB) {
    float3 p = mix(a.positionAndU.xyz, a.normalAndV.xyz, t);
    float3 q = mix(a.normalAndV.xyz, b.normalAndV.xyz, t);
    float3 r = mix(b.normalAndV.xyz, b.positionAndU.xyz, t);
    float3 left = mix(p, q, t), right = mix(q, r, t);
    float3 axis = ptSafeNormalize(right-left, ptSafeNormalize(b.positionAndU.xyz-a.positionAndU.xyz, float3(0,1,0)));
    worldP = contact;
    localPos = transpose(normals) * (contact - model[3].xyz);
    float3 radial = localPos - mix(left, right, t);
    float3 helper = abs(axis.y) < 0.9f ? float3(0,1,0) : float3(1,0,0);
    localN = ptSafeNormalize(radial - axis * dot(axis, radial), normalize(cross(axis,helper)));
    edgeA = (model * float4(cross(axis,localN), 0)).xyz;
    edgeB = (model * float4(axis, 0)).xyz;
}

inline bool ptOverlaps(PTSubmeshMeta sm, uint primitive, device const PTSubmeshMeta* submeshes) {
    return !ptIsCurve(sm) && sm.overlaps != 0u && ((((device const uint*)submeshes)[sm.overlaps + 2u * (primitive >> 5u)] >> (primitive & 31u)) & 1u) != 0u;
}

// Interleaved with the coplanar stack marks. Only the latter participate
// in alpha stack ordering. Either member of a mixed pair needs replay.
inline bool ptMixedCandidate(PTSubmeshMeta sm, uint primitive, device const PTSubmeshMeta* submeshes) {
    return !ptIsCurve(sm) && sm.overlaps != 0u && ((((device const uint*)submeshes)[sm.overlaps + 2u * (primitive >> 5u) + 1u] >> (primitive & 31u)) & 1u) != 0u;
}

// At a sharp edge a camera or reflected ray can hit both faces at the
// same float distance. The wider band admits thin entry/exit pairs. Two
// entering faces compete only right on the edge. Neither band changes depth.
inline float ptEdgeWeight(float2 uv) {
    return min(1.0f - uv.x - uv.y, min(uv.x, uv.y));
}

inline float ptEdgeFacing(float3 n, float3x3 normals, float3 direction) {
    float3 world = normals * n;
    float major = max(abs(world.x), max(abs(world.y), abs(world.z)));
    return dot(ptSafeNormalize(world / max(major, 1e-30f), float3(0.0f)), direction);
}

inline uint ptOppositeCorner(float2 uv) {
    float a = 1.0f - uv.x - uv.y;
    return a <= min(uv.x, uv.y) ? 0u : (uv.x <= uv.y ? 1u : 2u);
}

// Welford's sample variance after adding a value to n previous samples.
// A short moving average forgets rare bright paths and can stop too early.
// Store sigma in the half guide with deterministic stochastic rounding:
// a texture store alone always rounds down. Never advance the path RNG.
inline float ptCalibratedSigma(float sigma, float delta, uint n, uint2 pixel) {
    if (sigma >= 65504.0f) return 65504.0f;
    float retained = float(n - 1u) / float(n);
    float next = sqrt(retained * sigma * sigma + delta * delta / float(n + 1u));
    if (!isfinite(next) || next >= 65504.0f) return 65504.0f;
    half rounded = half(next);
    if (float(rounded) == next) return next;
    ushort bits = as_type<ushort>(rounded);
    if (float(rounded) > next) --bits;
    float lower = float(as_type<half>(bits));
    float upper = float(as_type<half>(ushort(bits + 1u)));
    float u = float(pcgHash(pixel.x ^ (pixel.y * 0x9e3779b9u) ^ (n * 0x85ebca6bu)) >> 8u) * 0x1p-24f;
    return next - lower > u * (upper - lower) ? upper : lower;
}

// At a crossing two triangle interiors can round to one hit distance.
// Measure the correction from the reported point in instance-relative
// coordinates so adding a large world translation cannot erase the gap.
inline float ptDepthCorrection(ray r, float at, device const PTInstanceMeta& inst,
                               PTSubmeshMeta sm, device const PTVertex* verts, device const uint* indices, uint id) {
    uint i = sm.indexOffset + 3u * id;
    float3 a = verts[sm.vertexOffset + indices[i]].positionAndU.xyz;
    float3 b = verts[sm.vertexOffset + indices[i+1]].positionAndU.xyz;
    float3 c = verts[sm.vertexOffset + indices[i+2]].positionAndU.xyz;
    float3x3 basis = float3x3(inst.modelMatrix[0].xyz, inst.modelMatrix[1].xyz, inst.modelMatrix[2].xyz);
    float3 normal = cross(basis * (b-a), basis * (c-a));
    float3 point = fma(r.direction, float3(at), r.origin - inst.modelMatrix[3].xyz);
    float offset = dot(normal, basis * a - point) / dot(normal, r.direction);
    return isfinite(offset) ? offset : INFINITY;
}

inline void ptPrimaryInterior(ray r, instance_acceleration_structure tlas, device const PTInstanceMeta& inst,
                         thread uint& part, device const PTMaterial* materials, device const PTVertex* verts, device const uint* indices,
                         device const PTSubmeshMeta* submeshes, thread PTSurfaceHit& hit) {
    PTSubmeshMeta sm = submeshes[part];
    if (ptIsCurve(sm)) return;
    float weight = ptEdgeWeight(hit.triangle_barycentric_coord);
    if (weight <= 1e-6f || ptOverlaps(sm, hit.primitive_id, submeshes)) return;
    uint depth = as_type<uint>(hit.distance);
    r.min_distance = max(r.min_distance, as_type<float>(depth - 4u));
    r.max_distance = min(r.max_distance, as_type<float>(depth + 4u));
    intersection_params rules;
    rules.assume_geometry_type(geometry_type::triangle | geometry_type::curve);
    rules.force_opacity(forced_opacity::non_opaque);
    intersection_query<triangle_data, curve_data, instancing> q;
    q.reset(r, tlas, 0xFFu, rules);
    // Some devices underreport the first depth by one Float step.
    // Track only an isolated pair. Keep the exact-depth search independent
    // of traversal order and retain its answer for more complex crossings.
    uint originalGeometry = hit.geometry_id, originalPrimitive = hit.primitive_id;
    uint originalPart = part;
    float2 originalUV = hit.triangle_barycentric_coord;
    bool observed = false;
    uint alternatives = 0u;
    uint2 alternate = uint2(0xffffffffu);
    float2 alternateUV = float2(0.0f);
    while (q.next()) {
        if (q.get_candidate_intersection_type() == intersection_type::curve) continue;
        uint id = q.get_candidate_primitive_id(), geometry = q.get_candidate_geometry_id();
        if (q.get_candidate_instance_id() != hit.instance_id || geometry >= inst.submeshCount) continue;
        uint reported = as_type<uint>(q.get_candidate_triangle_distance());
        if (geometry == originalGeometry && id == originalPrimitive) {
            if (reported == depth) observed = true;
            continue;
        }
        if (reported != depth && (reported != depth + 1u || geometry == originalGeometry)) continue;
        // A thin fold can put one face in the edge band and the other
        // outside it. Compare these only at identical depth in one slot.
        // Leave true seams and pairs inside the band to ptResolveEdge.
        float otherWeight = ptEdgeWeight(q.get_candidate_triangle_barycentric_coord());
        if (min(weight, otherWeight) <= 0.001f) {
            if (geometry != originalGeometry || otherWeight <= 1e-6f) continue;
            if (max(weight, otherWeight) <= 0.001f) {
                // Two layers can start at the same directed edge and extend
                // to the same side. Compare their interior depths. A manifold
                // seam has reversed endpoints and stays with ptResolveEdge.
                uint k = ptOppositeCorner(originalUV);
                uint l = ptOppositeCorner(q.get_candidate_triangle_barycentric_coord());
                uint i = submeshes[originalPart].indexOffset + 3u * originalPrimitive;
                uint j = submeshes[originalPart].indexOffset + 3u * id;
                if (any(verts[submeshes[originalPart].vertexOffset + indices[i + (k + 1u) % 3u]].positionAndU.xyz !=
                        verts[submeshes[originalPart].vertexOffset + indices[j + (l + 1u) % 3u]].positionAndU.xyz) ||
                    any(verts[submeshes[originalPart].vertexOffset + indices[i + (k + 2u) % 3u]].positionAndU.xyz !=
                        verts[submeshes[originalPart].vertexOffset + indices[j + (l + 2u) % 3u]].positionAndU.xyz)) continue;
            }
        }
        // Primitive indices start again at zero in each material slot.
        // Do not displace a masked or blended layer before alpha testing.
        uint candidate = inst.submeshBaseIndex + geometry;
        PTSubmeshMeta otherMesh = submeshes[candidate];
        if (ptOverlaps(otherMesh, id, submeshes)) continue;
        if (candidate != part && kHasAlphaShadow &&
            ((materials[sm.materialIndex].materialFlags | materials[otherMesh.materialIndex].materialFlags)
                & (kPTMatFlagAlphaMask | kPTBlend)) != 0u) continue;
        ++alternatives;
        float here = ptDepthCorrection(r, hit.distance, inst, sm, verts, indices, hit.primitive_id);
        float other = ptDepthCorrection(r, hit.distance, inst, otherMesh, verts, indices, id);
        if (reported != depth) {
            // Both geometric estimates must round to the competing depth.
            // A genuine one-step separation is never an equal-depth hit.
            if (other < here && as_type<uint>(hit.distance + here) == reported &&
                as_type<uint>(hit.distance + other) == reported) {
                alternate = uint2(geometry, id);
                alternateUV = q.get_candidate_triangle_barycentric_coord();
            }
            continue;
        }
        bool earlier = geometry < hit.geometry_id || (geometry == hit.geometry_id && id < hit.primitive_id);
        if (other < here || (other == here && earlier)) {
            part = candidate;
            sm = otherMesh;
            hit.geometry_id = geometry;
            hit.primitive_id = id;
            hit.triangle_barycentric_coord = q.get_candidate_triangle_barycentric_coord();
        }
    }
    if (observed && alternatives == 1u && alternate.x != 0xffffffffu) {
        part = inst.submeshBaseIndex + alternate.x;
        hit.geometry_id = alternate.x;
        hit.primitive_id = alternate.y;
        hit.triangle_barycentric_coord = alternateUV;
    }
}

// Secondary rays replay either directed edges or isolated mixed interiors.
// Within rays only compare directed edges. Share the bounded query and
// avoid duplicating traversal state for mutually exclusive cases.
inline void ptSecondaryLayers(ray r, instance_acceleration_structure tlas, device const PTInstanceMeta& inst,
                                PTSubmeshMeta sm, device const PTMaterial* materials, device const PTVertex* verts,
                                device const uint* indices, device const PTSubmeshMeta* submeshes,
                                bool allowMixed, thread PTSurfaceHit& hit) {
    if (ptIsCurve(sm)) return;
    float2 uv = hit.triangle_barycentric_coord;
    float weight = ptEdgeWeight(uv);
    bool mixed = weight > 0.001f;
    if (mixed ? (!allowMixed || !ptMixedCandidate(sm, hit.primitive_id, submeshes))
              : (weight <= 1e-6f || ptOverlaps(sm, hit.primitive_id, submeshes))) return;
    if ((materials[sm.materialIndex].materialFlags & (kPTMatFlagAlphaMask | kPTBlend)) != 0u) return;
    uint depth = as_type<uint>(hit.distance);
    r.min_distance = max(r.min_distance, as_type<float>(depth - 4u));
    r.max_distance = min(r.max_distance, as_type<float>(depth + 4u));
    intersection_params rules;
    rules.assume_geometry_type(geometry_type::triangle | geometry_type::curve);
    rules.force_opacity(forced_opacity::non_opaque);
    intersection_query<triangle_data, curve_data, instancing> q;
    q.reset(r, tlas, 0xFFu, rules);
    if (mixed) {
        uint other = 0xffffffffu;
        float2 alternateUV = 0;
        bool observed = false;
        while (q.next()) {
            if (q.get_candidate_intersection_type() == intersection_type::curve) continue;
            if (q.get_candidate_instance_id() != hit.instance_id || q.get_candidate_geometry_id() != hit.geometry_id ||
                as_type<uint>(q.get_candidate_triangle_distance()) != depth) continue;
            uint id = q.get_candidate_primitive_id();
            if (id == hit.primitive_id) { observed = true; continue; }
            if (other != 0xffffffffu) return;
            other = id;
            alternateUV = q.get_candidate_triangle_barycentric_coord();
        }
        if (!observed || other == 0xffffffffu || ptEdgeWeight(alternateUV) <= 0.001f ||
            !ptMixedCandidate(sm, other, submeshes) ||
            ptOverlaps(sm, other, submeshes) == ptOverlaps(sm, hit.primitive_id, submeshes)) return;
        float here = ptDepthCorrection(r, hit.distance, inst, sm, verts, indices, hit.primitive_id);
        float there = ptDepthCorrection(r, hit.distance, inst, sm, verts, indices, other);
        if (there < here || (there == here && isfinite(there) && other < hit.primitive_id)) {
            hit.primitive_id = other;
            hit.triangle_barycentric_coord = alternateUV;
        }
        return;
    }
    uint seed = hit.primitive_id, corner = ptOppositeCorner(uv);
    uint i = sm.indexOffset + 3u * seed;
    while (q.next()) {
        if (q.get_candidate_intersection_type() == intersection_type::curve) continue;
        uint id = q.get_candidate_primitive_id();
        if (id == seed || q.get_candidate_instance_id() != hit.instance_id || q.get_candidate_geometry_id() != hit.geometry_id ||
            as_type<uint>(q.get_candidate_triangle_distance()) != depth || ptOverlaps(sm, id, submeshes)) continue;
        float2 other = q.get_candidate_triangle_barycentric_coord();
        float w = ptEdgeWeight(other);
        if (w <= 1e-6f || w > 0.001f) continue;
        uint k = ptOppositeCorner(other), j = sm.indexOffset + 3u * id;
        if (any(verts[sm.vertexOffset + indices[i + (corner + 1u) % 3u]].positionAndU.xyz !=
                verts[sm.vertexOffset + indices[j + (k + 1u) % 3u]].positionAndU.xyz) ||
            any(verts[sm.vertexOffset + indices[i + (corner + 2u) % 3u]].positionAndU.xyz !=
                verts[sm.vertexOffset + indices[j + (k + 2u) % 3u]].positionAndU.xyz)) continue;
        float here = ptDepthCorrection(r, hit.distance, inst, sm, verts, indices, hit.primitive_id);
        float there = ptDepthCorrection(r, hit.distance, inst, sm, verts, indices, id);
        if (there < here || (there == here && isfinite(there) && id < hit.primitive_id)) {
            hit.primitive_id = id;
            hit.triangle_barycentric_coord = other;
        }
    }
}

inline void ptResolveEdge(ray r, instance_acceleration_structure tlas, device const PTInstanceMeta& inst,
                         PTSubmeshMeta sm, device const PTVertex* verts, device const uint* indices,
                         device const PTSubmeshMeta* submeshes, thread PTSurfaceHit& hit) {
    if (ptIsCurve(sm)) return;
    float2 uv = hit.triangle_barycentric_coord;
    if (ptEdgeWeight(uv) > 0.001f || ptOverlaps(sm, hit.primitive_id, submeshes)) return;
    uint corner = ptOppositeCorner(uv);
    uint base = sm.indexOffset + 3u * hit.primitive_id;
    float3 a = verts[sm.vertexOffset + indices[base + (corner + 1u) % 3u]].positionAndU.xyz;
    float3 b = verts[sm.vertexOffset + indices[base + (corner + 2u) % 3u]].positionAndU.xyz;
    float3 c = verts[sm.vertexOffset + indices[base + corner]].positionAndU.xyz;
    float3x3 normals = float3x3(inst.normalMatrixCol0.xyz, inst.normalMatrixCol1.xyz, inst.normalMatrixCol2.xyz);
    float facing = ptEdgeFacing(cross(b - a, c - a), normals, r.direction);
    bool entering = facing < 0.0f;
    if (facing == 0.0f || (entering && ptEdgeWeight(uv) > 1e-6f)) return;
    uint depth = as_type<uint>(hit.distance);
    r.min_distance = max(r.min_distance, as_type<float>(depth - 4u));
    r.max_distance = min(r.max_distance, as_type<float>(depth + 4u));
    intersection_params rules;
    rules.assume_geometry_type(geometry_type::triangle | geometry_type::curve);
    rules.force_opacity(forced_opacity::non_opaque);
    intersection_query<triangle_data, curve_data, instancing> q;
    q.reset(r, tlas, 0xFFu, rules);
    uint best = hit.primitive_id;
    while (q.next()) {
        if (q.get_candidate_intersection_type() == intersection_type::curve) continue;
        uint id = q.get_candidate_primitive_id();
        if (id == best || q.get_candidate_instance_id() != hit.instance_id || q.get_candidate_geometry_id() != hit.geometry_id ||
            as_type<uint>(q.get_candidate_triangle_distance()) != depth || ptOverlaps(sm, id, submeshes)) continue;
        float2 other = q.get_candidate_triangle_barycentric_coord();
        if (ptEdgeWeight(other) > (entering ? 1e-6f : 0.001f)) continue;
        uint k = ptOppositeCorner(other);
        uint j = sm.indexOffset + 3u * id;
        // Split normals and UV seams can give one edge two sets of vertex IDs.
        if (any(verts[sm.vertexOffset + indices[j + (k + 1u) % 3u]].positionAndU.xyz != b) ||
            any(verts[sm.vertexOffset + indices[j + (k + 2u) % 3u]].positionAndU.xyz != a)) continue;
        float3 d = verts[sm.vertexOffset + indices[j + k]].positionAndU.xyz;
        float candidate = ptEdgeFacing(cross(a - b, d - b), normals, r.direction);
        if (candidate >= 0.0f) continue;
        if (facing < 0.0f) {
            // Two entries. Evaluate which side of the shared edge contains
            // the ray. Use the same anchor in either traversal order. Keep
            // the small residual by subtracting the translation first.
            bool forward = a.x != b.x ? a.x < b.x : (a.y != b.y ? a.y < b.y : a.z < b.z);
            float3 anchor = forward ? a : b;
            float3x3 basis = float3x3(inst.modelMatrix[0].xyz, inst.modelMatrix[1].xyz, inst.modelMatrix[2].xyz);
            float3 edge = basis * (forward ? b - a : a - b);
            float3 delta = (r.origin - inst.modelMatrix[3].xyz) - basis * anchor;
            float3 offset = fma(r.direction, float3(hit.distance), delta);
            float side = dot(cross(edge, offset), r.direction);
            if (determinant(basis) < 0.0f) side = -side;
            if (!forward) side = -side;
            if (side < 0.0f || (side == 0.0f && (candidate > facing || (candidate == facing && id >= best)))) continue;
        }
        facing = candidate;
        best = id;
        hit.primitive_id = id;
        hit.triangle_barycentric_coord = other;
    }
}

// Surfaces that lie in the same place tie for the nearest hit. Structure builds differ from launch to launch, and with
// them the winner and the last digits of its distance. A fixed order decides instead, so pictures repeat.
// `passed` asks for the surface after `hit`, which let the ray through, and returns false when it was the last one there.
inline bool ptSettleTie(ray r, float at, bool passed, instance_acceleration_structure tlas, device const PTInstanceMeta* instances,
                        device const PTSubmeshMeta* submeshes, device const PTMaterial* materials,
                        thread intersector<triangle_data, curve_data, instancing>::result_type& hit) {
    // Rounding grows with the distance from the camera, where coordinates start, and not only with the length of the ray.
    float margin = 1e-5f * (length(r.origin) + at);
    r.min_distance = max(r.min_distance, at - margin);
    r.max_distance = at + margin;
    intersection_params rules;
    rules.assume_geometry_type(geometry_type::triangle | geometry_type::curve);
    rules.force_opacity(forced_opacity::non_opaque);
    intersection_query<triangle_data, curve_data, instancing> near;
    near.reset(r, tlas, 0xFFu, rules);
    uint4 last = ptTurn(hit.instance_id, hit.geometry_id, hit.primitive_id, instances, submeshes, materials), best = last;
    bool found = !passed;
    while (near.next()) {
        if (near.get_candidate_intersection_type() == intersection_type::curve) continue;
        uint4 other = ptTurn(near.get_candidate_instance_id(), near.get_candidate_geometry_id(), near.get_candidate_primitive_id(),
                             instances, submeshes, materials);
        uint part = instances[other.y].submeshBaseIndex + min(other.z, max(instances[other.y].submeshCount, 1u) - 1u);
        if (!ptOverlaps(submeshes[part], other.w, submeshes)) continue;
        if ((passed && !ptBefore(last, other)) || (found && !ptBefore(other, best))) continue;
        found = true;
        best = other;
        hit.instance_id = other.y;
        hit.geometry_id = other.z;
        hit.primitive_id = other.w;
        hit.distance = near.get_candidate_triangle_distance();
        hit.triangle_barycentric_coord = near.get_candidate_triangle_barycentric_coord();
    }
    return found;
}

inline bool ptSolid(device const PTMaterial& mat, bool calibrated) {
    return mat.maps.closure.z <= 0.0f && (mat.materialFlags & (kPTMatFlagAlphaMask | kPTBlend)) == 0u &&
        (calibrated || ptMostClear(mat) <= 0.05f);
}

// Fiber attenuation and binary cutouts commute. Ignore holes during traversal
// so a coincident blocker is still visited, regardless of candidate order.
// Blend and glass defer to the ordered walk with the original throughput.
inline bool ptFiberVisibility(ray r, bool units, instance_acceleration_structure tlas,
                              device const PTVertex* vertices, device const uint* indices,
                              device const PTSubmeshMeta* submeshes, device const PTInstanceMeta* instances,
                              device const PTMaterial* materials, device const float2* coordinates,
                              device const uint2* tiles, texture2d_array<float> colors, sampler state,
                              thread float3& transmission) {
    intersection_params rules;
    rules.assume_geometry_type(geometry_type::triangle | geometry_type::curve);
    rules.force_opacity(forced_opacity::non_opaque);
    intersection_query<triangle_data, curve_data, instancing> query;
    query.reset(r, tlas, 0xFFu, rules);
    float3 product = 1.0f;
    uint count = 0u;
    while (query.next()) {
        device const PTInstanceMeta& inst = instances[query.get_candidate_instance_id()];
        PTSubmeshMeta sm = submeshes[inst.submeshBaseIndex + min(query.get_candidate_geometry_id(), max(inst.submeshCount, 1u) - 1u)];
        device const PTMaterial& mat = materials[sm.materialIndex];
        if (ptSolid(mat, units) || ++count >= kPTMaxSheets) {
            transmission = 0.0f;
            return true;
        }
        bool mask = (mat.materialFlags & kPTMatFlagAlphaMask) != 0u;
        if ((mat.materialFlags & kPTBlend) != 0u || (!mask && mat.maps.closure.z <= 0.0f)) return false;
        uint primitive = query.get_candidate_primitive_id();
        float2 bary = query.get_candidate_intersection_type() == intersection_type::curve
            ? float2(query.get_candidate_curve_parameter(), 0.0f) : query.get_candidate_triangle_barycentric_coord();
        float4 color = mat.baseColor * ptInstanceColor(inst, mat.maps.drawn.z)
            * ptPointColor(mat.maps.pointColor, coordinates, sm, primitive, bary, indices);
        if (mat.baseColorTexIndex >= 0) {
            float2 uv = ptInterpolateHitUV(mat.maps.base, coordinates, sm, primitive, bary, vertices, indices);
            color *= sampleSurfaceMap(colors, state, uv, mat.maps.base, tiles);
        }
        if (mask && saturate(color.a) < mat.emissiveAndCutoff.w) continue;
        if (mat.maps.closure.z <= 0.0f) {
            if (!units && ptMostClear(mat) > 0.05f) return false;
            transmission = 0.0f;
            return true;
        }
        product *= ptFiberThrough(color.rgb, mat.maps.closure.z,
                                  ptShadowRadius(sm, primitive, bary.x, vertices, indices));
        if (all(product < 0.002f)) {
            transmission = 0.0f;
            return true;
        }
    }
    transmission = product;
    return true;
}

// For a stack of coincident shadows, stream the other surfaces once.
// The original hit was already counted. A fixed-size array lost sheets
// before the path's normal kPTMaxSheets limit.
struct PTShadowStack {
    uint3 first;
    bool active;

    // All sheets in one stack need the same cutoff, regardless of the
    // order in which the GPU presents blend and glass materials.
    float glassCutoff() const { return kSettleTies && active ? 0.002f : 0.01f; }

    void begin(thread intersection_query<triangle_data, curve_data, instancing>& query, ray r, instance_acceleration_structure tlas,
               thread const PTSurfaceHit& hit) {
        float margin = 1e-5f * (length(r.origin) + hit.distance);
        r.min_distance = max(r.min_distance, hit.distance - margin);
        r.max_distance = min(r.max_distance, hit.distance + margin);
        intersection_params rules;
        rules.assume_geometry_type(geometry_type::triangle | geometry_type::curve);
        rules.force_opacity(forced_opacity::non_opaque);
        query.reset(r, tlas, 0xFFu, rules);
        first = uint3(hit.instance_id, hit.geometry_id, hit.primitive_id);
        active = true;
    }

    bool next(thread intersection_query<triangle_data, curve_data, instancing>& query, device const PTInstanceMeta* instances, device const PTSubmeshMeta* submeshes,
              thread PTSurfaceHit& hit) {
        while (query.next()) {
            if (query.get_candidate_intersection_type() == intersection_type::curve) continue;
            uint3 other = uint3(query.get_candidate_instance_id(), query.get_candidate_geometry_id(), query.get_candidate_primitive_id());
            if (all(other == first)) continue;
            device const PTInstanceMeta& inst = instances[other.x];
            uint part = inst.submeshBaseIndex + min(other.y, max(inst.submeshCount, 1u) - 1u);
            if (!ptOverlaps(submeshes[part], other.z, submeshes)) continue;
            hit.instance_id = other.x;
            hit.geometry_id = other.y;
            hit.primitive_id = other.z;
            hit.triangle_barycentric_coord = query.get_candidate_triangle_barycentric_coord();
            return true;
        }
        active = false;
        return false;
    }
};

// ============================================================================
// Compute Kernel 1: Hardware Ray-Traced Path Tracer (`pathtrace_rows_kernel`)
// ============================================================================

// The smoothstep penumbra integrates to half its cosine interval. Subtract before
// adding so a narrow cone retains every step of the packed cosines.
inline float spotSolidAngle(float2 profile) {
    float omega = M_PI_F * ((1.0f - profile.x) + (1.0f - profile.y));
    // Two packed ones can also mean a positive sub-resolution cone. Keep the old Metal limit.
    return omega > 0.0f ? omega : 1e-6f;
}

inline float spotFalloff(float2 profile, float3 L, float3 axis, bool units, bool clamped) {
    float inner = profile.x, outer = profile.y, cosine = dot(-L, axis);
    if (!units || outer == 1.0f) {
        return inner > outer + 1e-5f ? smoothstep(outer, inner, cosine) : (cosine >= outer ? 1.0f : 0.0f);
    }
    // Half the squared chord is 1 - cos(angle) for unit vectors. A distance
    // floor can leave L shorter than one, so use the cosine when clamped.
    float3 chord = L + axis;
    float inside = outer >= 0.5f && !clamped ? (1.0f - outer) - 0.5f * dot(chord, chord) : cosine - outer;
    if (inner <= outer) return inside >= 0.0f ? 1.0f : 0.0f;
    float t = saturate(inside / (inner - outer));
    return t * t * (3.0f - 2.0f * t);
}

// In calibrated mode directional intensity is irradiance. Local emitters use
// total radiant power, normalized by the integral of their emission profile.
inline float radiantIntensity(uint kind, float power, float2 profile) {
    if (kind == 1u) return power / (4.0f * M_PI_F);
    if (kind == 2u) return power / spotSolidAngle(profile);
    if (kind == 3u) return power / (M_PI_F * max(profile.x, 1e-4f) * max(profile.y, 1e-4f));
    return power;
}

// Legacy brightness uses a 1 mm minimum per side. Apply it only to power:
// sample positions, glossy intersections and PDFs use the evaluated panel.
inline float ptPanelAttenuation(float cosine, float width, float height, float share, float distSq, bool units) {
    float minimum = units ? 1e-4f : 1e-3f;
    return (cosine * max(width, minimum) * max(height, minimum) * share) / (units ? distSq : max(distSq, 1e-3f));
}

inline void ptAreaFrame(float3 normal, float roll, thread float3& right, thread float3& up) {
    float3 t, b;
    ptMakeOrthoBasis(normal, t, b);
    float c = cos(roll), s = sin(roll);
    right = t * c + b * s;
    up = -t * s + b * c;
}

// ---- Light size, outline, patterns, reach and long lists of lights. Scenes without them use a kernel without this code.
constant bool kShapedLights [[function_constant(1)]];
// Records the light of each light group in planes of its own. Comes with kShapedLights.
constant bool kLightGroups [[function_constant(2)]];
constant uint kPTLightGroups = 8u;

// Matches LightShapes.swift (20 words)
struct PTLightShape {
    float size;      // point and spot: radius in meters. Sun: 1 - cosine of half its width
    uint outline;    // 1 = ellipse
    uint pattern;    // 0 = none, 1 = lamp profile, 2 = picture
    uint start;      // first word of the pattern
    uint columns;
    uint rows;
    uint group;      // counts from 1. 0 = none
    float spread;    // spot: tangent of the outer angle, which a picture fills
    packed_float3 ahead, across, above;
    float pad[3];
};

// lightExtra starts with: words in a mask row, first word of the masks, first word of the shapes, the longest list that is used whole,
// number of clusters, first word of the clusters, number of light group planes. The last plane is for all other light.
inline device const PTLightShape& ptLightShape(device const uint* extra, uint light) {
    return ((device const PTLightShape*)(extra + extra[2]))[light];
}

// `row` counts from 1. 0 receives no light.
inline bool ptReceives(device const uint* extra, uint row, uint light) {
    return row != 0u && (extra[extra[1] + (row - 1u) * extra[0] + (light >> 5u)] & (1u << (light & 31u))) != 0u;
}

// Which lights reach an object. With shaped lights or light groups the mask is the number of a row, otherwise it has one bit for each light.
struct PTLinked {
    device const uint* extra;
    uint mask;
    bool operator()(uint light) const { return kShapedLights ? ptReceives(extra, mask, light) : (mask & (1u << light)) != 0u; }
};

inline void ptAddToGroup(thread float3* parts, device const uint* extra, uint light, float3 value) {
    uint group = ptLightShape(extra, light).group;
    if (group != 0u && group <= kPTLightGroups) parts[group - 1u] += value;
}

inline float ptPanelShare(device const PTLightShape& shape) { return shape.outline == 1u ? 0.25f * M_PI_F : 1.0f; }

// `at` runs from -0.5 to 0.5 across the panel.
inline bool ptOnPanel(device const PTLightShape& shape, float2 at) { return shape.outline != 1u || dot(at, at) <= 0.25f; }

inline float2 ptPanelPoint(device const PTLightShape& shape, float2 draw) {
    if (shape.outline != 1u) return draw - 0.5f;
    float turn = 2.0f * M_PI_F * draw.y;
    return 0.5f * sqrt(draw.x) * float2(cos(turn), sin(turn));
}

// `away` points from the light. `at` is the place on a panel.
inline float3 ptLightPattern(device const uint* extra, device const PTLightShape& shape, uint kind, float3 away, float2 at) {
    if (shape.pattern == 0u) return float3(1.0f);
    float along = dot(away, float3(shape.ahead));
    float2 side = float2(dot(away, float3(shape.across)), dot(away, float3(shape.above)));
    device const uint* cells = extra + shape.start;
    int columns = int(shape.columns), rows = int(shape.rows);
    if (shape.pattern == 1u) {
        float down = acos(clamp(along, -1.0f, 1.0f)) * (float(rows - 1) / M_PI_F);
        // Use the first column at either pole. A NaN from atan2(0, 0) would discard prior radiance.
        float azimuth = columns == 1 || all(side == float2(0.0f)) ? 0.0f : atan2(side.y, side.x);
        float turn = fract(azimuth / (2.0f * M_PI_F) + 1.0f) * float(columns);
        int row = min(int(down), rows - 2), column = int(turn) % columns, next = (column + 1) % columns;
        float a = down - float(row), b = columns == 1 ? 0.0f : fract(turn);
        float top = mix(as_type<float>(cells[row * columns + column]), as_type<float>(cells[row * columns + next]), b);
        float low = mix(as_type<float>(cells[(row + 1) * columns + column]), as_type<float>(cells[(row + 1) * columns + next]), b);
        return float3(mix(top, low, a));
    }
    float2 uv;
    if (kind == 3u) {
        uv = 0.5f - at; // Seen from the side it shines to
    } else {
        if (along <= 1e-4f) return float3(0.0f);
        float2 q = side / (along * shape.spread);
        if (columns > rows) q.x *= float(rows) / float(columns); else q.y *= float(columns) / float(rows);
        if (any(abs(q) > 1.0f)) return float3(0.0f);
        uv = float2(0.5f + 0.5f * q.x, 0.5f - 0.5f * q.y);
    }
    float2 place = uv * float2(columns, rows) - 0.5f, corner = floor(place), part = place - corner;
    int2 last = int2(columns, rows) - 1, low = clamp(int2(corner), int2(0), last), high = clamp(int2(corner) + 1, int2(0), last);
    float3 top = mix(unpack_unorm4x8_srgb_to_float(cells[low.y * columns + low.x]).rgb, unpack_unorm4x8_srgb_to_float(cells[low.y * columns + high.x]).rgb, part.x);
    float3 base = mix(unpack_unorm4x8_srgb_to_float(cells[high.y * columns + low.x]).rgb, unpack_unorm4x8_srgb_to_float(cells[high.y * columns + high.x]).rgb, part.x);
    return mix(top, base, part.y);
}

// Turns L to a point of a round light that covers `cap` = 1 - cosine of half its width. The returned factor keeps
// the light on a surface that faces the middle the same for every size.
inline float ptAimInCone(thread float3& L, float cap, float2 draw) {
    float3 t, b;
    ptMakeOrthoBasis(L, t, b);
    float low = draw.x * cap, side = sqrt(max(low * (2.0f - low), 0.0f)), turn = 2.0f * M_PI_F * draw.y;
    L = normalize(t * (side * cos(turn)) + b * (side * sin(turn)) + L * (1.0f - low));
    return 2.0f / (2.0f - cap);
}

// Turns L from the middle of a ball to a point on it. Changes the distance to that of its surface.
inline float ptAimAtBall(thread float3& L, thread float& distance, float radius, float2 draw, bool clamped) {
    float ratioSquared = radius * radius / (distance * distance);
    float share = min(ratioSquared, 0.9999f);
    float cap = share / (1.0f + sqrt(1.0f - share));
    float3 middle = L;
    float factor = ptAimInCone(L, cap, draw);
    if (clamped) {
        // The surface and volume distance floors can leave a non-unit cone axis. Keep its projection.
        float along = distance * dot(L, middle);
        distance = max(along - sqrt(max(radius * radius - distance * distance + along * along, 0.0f)), 0.0f);
        return factor;
    }
    if (distance <= radius) {
        distance = 0.0f;
        return factor;
    }

    // Match LightShapes.Shape.aim. Factor sin²(rim) - sin²(sample) using the draw,
    // so a tiny cone survives rounding and a grazing ray has a vanishing chord.
    float low = draw.x * cap, along = distance * (1.0f - low);
    float halfChord;
    if (ratioSquared > share) {
        // The capped cone ends inside the silhouette.
        halfChord = sqrt(max(0.0f, along * along - (distance - radius) * (distance + radius)));
    } else {
        halfChord = radius * sqrt(max(0.0f, (1.0f - draw.x) * (1.0f - low / (2.0f - cap))));
    }
    distance = radius < distance * 0.5f ? along - halfChord : (distance - radius) * ((distance + radius) / (along + halfChord));
    return factor;
}

// Measure only the surface shadow from its actual origin. Keep the emitter sample intact.
inline float ptBallShadowLimit(float3 center, float3 p, float3 origin, float3 L,
                               float radius, float sampled, float nearRay) {
#pragma METAL fp contract(off)
    // Recover the low part of center - origin before removing the much larger
    // projection along L. An uncorrected subtraction can lose the whole rim.
    float3 d = center - origin;
    float3 z = d - center;
    float3 low = (center - (d - z)) - (origin + z);
    float a = dot(L, L);
    float t = dot(d, L) / a;
    float3 residual = fma(float3(-t), L, d) + low;
    float shift = dot(residual, L) / a;
    float3 perpendicular = residual - shift * L;
    float h2 = radius * radius - dot(perpendicular, perpendicular);
    float bias = 2.0f * nearRay;
    if (h2 < 0.0f) {
        // A shifted miss cannot see a blocker past the sampled endpoint or closest approach.
        float advance = max(0.0f, dot(origin - p, L) / a);
        return max(nearRay, min(t + shift, sampled - advance) - bias);
    }
    return max(nearRay, t + ((shift - sqrt(h2 / a)) - bias));
}

// Rough brightness at a place, to choose lights by. Never 0 for a light that can reach it.
inline float ptLightGuess(PTLightUniform light, device const PTLightShape& shape, bool calibrated, float3 place, float3 normal) {
    uint kind = uint(light.positionAndKind.w + 0.5f);
    float power = max(light.colorAndIntensity.w, 0.0f);
    if (calibrated) power = radiantIntensity(kind, power, light.spotParams.xy);
    power *= max(light.colorAndIntensity.x, max(light.colorAndIntensity.y, light.colorAndIntensity.z));
    if (kind == 0u) return power * (0.1f + saturate(-dot(normal, light.directionAndRange.xyz)));
    float3 offset = light.positionAndKind.xyz - place;
    float square = max(dot(offset, offset), 1e-4f), away = sqrt(square);
    float3 L = offset / away;
    float facing = -dot(L, light.directionAndRange.xyz);
    power *= 0.1f + saturate(dot(normal, L));
    if (light.directionAndRange.w > 0.0f) {
        float q = away / light.directionAndRange.w, w = saturate(1.0f - q * q * q * q);
        power *= w * w + 1e-3f;
    }
    if (kind == 2u) power *= 0.02f + smoothstep(light.spotParams.y, max(light.spotParams.x, light.spotParams.y + 1e-5f), facing);
    if (kind != 3u) return power / max(square, shape.size * shape.size);
    float2 size = light.spotParams.xy;
    return power * size.x * size.y * (0.1f + saturate(facing)) / (square + 0.25f * dot(size, size));
}

// Lights that hang close together. Suns have a group of their own without a place. 8 words, made by LightShapes.swift.
struct PTLightCluster {
    packed_float3 center;
    float radius;
    float power; // Negative for suns
    float range; // 0 = without end
    uint first, count;
};

// The lights that shine on one point: all of a short list, or a few of a long one. Brighter ones are chosen more often, and
// each chosen one counts for the others too, so the average stays exact.
struct PTLightChoice {
    bool some;
    uint count;
    uint light[8];
    float share[8];
};

inline float ptClusterGuess(PTLightCluster cluster, float3 place, float3 normal) {
    if (cluster.power < 0.0f) return -cluster.power;
    float3 offset = float3(cluster.center) - place;
    float away = length(offset);
    // As if the lights hung on the near side, so a point never overlooks one that is close.
    float near = max(away - cluster.radius, 0.15f * cluster.radius), guess = cluster.power / max(near * near, 1e-4f);
    if (cluster.range > 0.0f && near > cluster.range) guess *= 1e-3f;
    if (dot(normal, normal) > 0.0f && dot(normal, offset) < -cluster.radius) guess *= 0.1f;
    return guess;
}

inline PTLightChoice ptChooseLights(device const uint* extra, device const PTLightUniform* lights, uint count, uint row,
                                    bool calibrated, float3 place, float3 normal, uint wanted, float draw) {
    PTLightChoice choice;
    choice.some = count > extra[3];
    choice.count = 0u;
    if (!choice.some) return choice;
    device const PTLightCluster* clusters = (device const PTLightCluster*)(extra + extra[5]);
    uint groups = min(extra[4], 64u);
    float guesses[64], total = 0.0f;
    for (uint i = 0u; i < groups; ++i) total += guesses[i] = ptClusterGuess(clusters[i], place, normal);
    if (total <= 0.0f) return choice;
    float step = total / float(wanted), next = draw * step, sum = 0.0f;
    for (uint i = 0u; i < groups; ++i) {
        float before = sum;
        sum += guesses[i];
        if (next >= sum || guesses[i] <= 0.0f) continue;
        uint first = clusters[i].first, end = first + clusters[i].count;
        float inside = 0.0f;
        for (uint li = first; li < end; ++li) {
            if (ptReceives(extra, row, li)) inside += ptLightGuess(lights[li], ptLightShape(extra, li), calibrated, place, normal);
        }
        // The rest of the same random number picks inside the group.
        float reached = 0.0f, scale = inside / guesses[i];
        for (uint li = first; li < end && next < sum; ++li) {
            if (inside <= 0.0f || !ptReceives(extra, row, li)) continue;
            float guess = ptLightGuess(lights[li], ptLightShape(extra, li), calibrated, place, normal);
            reached += guess;
            while (guess > 0.0f && next < sum && choice.count < 8u && (next - before) * scale < reached) {
                choice.light[choice.count] = li;
                choice.share[choice.count++] = step / guesses[i] * inside / guess;
                next += step;
            }
        }
        // Rounding, or a group without light for this object.
        while (next < sum) next += step;
    }
    return choice;
}

// A transmitted ray can see an analytic emitter even though it is absent
// from the triangle acceleration structure. Its sampling density and BSDF
// are already in throughput. A rectangle contributes its radiance, with
// no additional cosine, inverse square or solid-angle factors.
inline float3 ptTransmittedRadiance(float3 origin, float3 direction, float shadowDistance,
    float surfaceDistance, float3 extinction,
    device const PTLightUniform* lights, device const uint* lightExtra, uint count, uint mask, thread float3* parts) {
    float3 sum = 0.0f;
    for (uint i = 0; i < count; ++i) {
        if (kShapedLights ? !ptReceives(lightExtra, mask, i) : (mask & (1u << i)) == 0u) continue;
        PTLightUniform light = lights[i];
        if (uint(light.positionAndKind.w + 0.5f) != 3u) continue;
        float3 axis = ptSafeNormalize(light.directionAndRange.xyz, float3(0, -1, 0));
        float incidence = -dot(direction, axis);
        if (incidence <= 1e-6f) continue;
        float3 offset = origin - light.positionAndKind.xyz;
        float t = dot(offset, axis) / incidence;
        if (t <= 5e-5f || (light.spotParams.z > 0.5f && t >= shadowDistance)) continue;
        float3 right, up;
        ptAreaFrame(axis, light.spotParams.w, right, up);
        float3 rel = offset + t * direction;
        float2 xy = float2(dot(rel, right), dot(rel, up));
        if (any(abs(xy) * 2.0f > light.spotParams.xy)) continue;
        float le = radiantIntensity(3u, light.colorAndIntensity.w, light.spotParams.xy);
        if (kShapedLights) {
            device const PTLightShape& shape = ptLightShape(lightExtra, i);
            float2 at = xy / light.spotParams.xy;
            if (!ptOnPanel(shape, at)) continue;
            le /= ptPanelShare(shape);
            light.colorAndIntensity.rgb *= ptLightPattern(lightExtra, shape, 3u, -direction, at);
        }
        if (light.directionAndRange.w > 0.0f) {
            float q = t / light.directionAndRange.w;
            float w = saturate(1.0f - q*q*q*q);
            le *= w*w;
        }
        // The panel can be inside the current dielectric. Attenuate only
        // the segment to this panel, without changing the continuing path.
        float3 value = light.colorAndIntensity.rgb * le;
        if (any(extinction > 0.0f)) value *= exp(-extinction * min(t, surfaceDistance));
        sum += value;
        if (kLightGroups) ptAddToGroup(parts, lightExtra, i, value);
    }
    return sum;
}

// Importance-resample four cosine proposals against the HDRI. Only the selected
// direction is traced. The reciprocal selection probability keeps the estimate
// unbiased even when an occluder changes the incoming light.
inline float3 ptSampleDiffuseEnvironment(float3 initial, float3 T, float3 B, float3 N,
    texture2d<float, access::sample> env, sampler state, float rotation, thread uint& rng,
    thread float3& throughput) {
    float3 pick = initial;
    float total = 0.0f;
    float chosen = 1.0f;
    for (uint i = 0; i < 4; ++i) {
        float3 proposal = initial;
        if (i > 0u) {
            float u = rngNextFloat(rng);
            float v = rngNextFloat(rng);
            proposal = sampleCosineHemisphere(u, v);
        }
        float3 world = T * proposal.x + B * proposal.y + N * proposal.z;
        float luminance = ptLuminance(sample_hdri_equirect(env, state, world, rotation));
        // Retain support for indirect illumination through dark texels.
        float score = 0.25f + sqrt(luminance);
        total += score;
        if (i == 0u || rngNextFloat(rng) * total < score) {
            pick = proposal;
            chosen = score;
        }
    }
    throughput *= total / (4.0f * chosen);
    return pick;
}

/// The sky has parts far brighter than the rest, and `skyAim` tells where they are. See SkyAim.swift.
constant bool kAimedSky [[function_constant(3)]];
constant bool kWetGround [[function_constant(12)]]; // rain makes the ground wet

// See WeatherPass.swift.
struct WeatherCover { float4 shear, range, look; };

inline float wetNoise(float2 p, uint period) {
    float2 whole = floor(p), f = p - whole;
    f = f * f * (3.0f - 2.0f * f);
    float corner[4];
    for (uint k = 0u; k < 4u; ++k) {
        uint2 at = uint2(int2(whole) + int2(k & 1u, k >> 1u)) & (period - 1u);
        uint h = (at.x * 0x8da6b343u) ^ (at.y * 0xd8163841u);
        h = (h ^ (h >> 15u)) * 0x2c1b3c6du;
        h = (h ^ (h >> 12u)) * 0x297a2d39u;
        corner[k] = float((h ^ (h >> 15u)) >> 8u) * (1.0f / 16777216.0f);
    }
    return mix(mix(corner[0], corner[1], f.x), mix(corner[2], corner[3], f.x), f.y);
}

// Makes a surface look wet: darker, shinier, and with puddles where it is level. The material stays as it is.
inline void wetSurface(constant WeatherCover& c, float open, float3 p, float3 smoothN, thread float3& N, thread float3& color, thread float& roughness,
                       float metallic) {
    const float up = smoothstep(0.3f, 0.8f, smoothN.y);
    const float wet = c.look.x * up * open;
    if (wet <= 0.0f) return;
    float2 place = p.xz / c.look.w + c.look.yz;
    float patches = 0.65f * wetNoise(place * 0.5f, 256u) + 0.35f * wetNoise(place * 2.0f, 1024u);
    float puddle = open * smoothstep(0.97f, 0.995f, smoothN.y) * smoothstep(0.76f - 0.34f * c.look.x, 0.86f - 0.34f * c.look.x, patches);
    color *= mix(1.0f, 0.5f, wet * (1.0f - metallic) * saturate(1.5f * roughness));
    roughness = mix(roughness, min(roughness, 0.34f - 0.16f * patches), wet);
    roughness = mix(roughness, min(roughness, 0.06f), puddle);
    N = normalize(mix(N, smoothN, 0.92f * puddle));
}

// The first place in a running sum that reaches u.
inline uint ptSkyFind(device const float* sums, uint count, float u) {
    float target = min(u, 0.99999994f);
    uint low = 0u, high = count - 1u;
    while (low < high) {
        uint middle = (low + high) / 2u;
        if (sums[middle] <= target) low = middle + 1u; else high = middle;
    }
    return low;
}

// Turns a direction into the frame of the sky picture, and back.
inline float3 ptIntoSky(float3 d, float turn) {
    float c = cos(turn), s = sin(turn);
    return float3(d.x * c - d.z * s, d.y, d.x * s + d.z * c);
}
inline float3 ptOutOfSky(float3 r, float turn) {
    float c = cos(turn), s = sin(turn);
    return float3(r.x * c + r.z * s, r.y, r.z * c - r.x * s);
}

// Chance per steradian that ptSkyDraw gives a direction in the frame of the sky.
inline float ptSkyDensity(device const float* sky, float3 r) {
    uint w = uint(sky[0]), h = uint(sky[1]);
    float v = acos(clamp(r.y, -1.0f, 1.0f)) * kPTInvPi;
    uint x = min(uint(ptSkyU(r) * float(w)), w - 1u), y = min(uint(v * float(h)), h - 1u);
    device const float* rows = sky + 8;
    device const float* row = rows + h + y * w;
    float chance = (rows[y] - (y > 0u ? rows[y - 1u] : 0.0f)) * (row[x] - (x > 0u ? row[x - 1u] : 0.0f));
    return chance * float(w * h) / (2.0f * kPTPi * kPTPi * max(sin(v * kPTPi), 1e-4f));
}

inline float3 ptSkyDraw(device const float* sky, float2 u) {
    uint w = uint(sky[0]), h = uint(sky[1]);
    device const float* rows = sky + 8;
    uint y = ptSkyFind(rows, h, u.x);
    device const float* row = rows + h + y * w;
    uint x = ptSkyFind(row, w, u.y);
    float top = y > 0u ? rows[y - 1u] : 0.0f, left = x > 0u ? row[x - 1u] : 0.0f;
    float v = (float(y) + saturate((u.x - top) / max(rows[y] - top, 1e-12f))) / float(h) * kPTPi;
    float a = ((float(x) + saturate((u.y - left) / max(row[x] - left, 1e-12f))) / float(w) - 0.5f) * 2.0f * kPTPi;
    return float3(sin(v) * cos(a), cos(v), sin(v) * sin(a));
}

// How often a matte surface aims at the bright parts: by the light they give it, next to that of the rest of the sky.
inline float ptSkyShareMatte(device const float* sky, float3 normal) {
    float3 middle = float3(sky[4], sky[5], sky[6]);
    float facing = max(dot(normal, middle), 0.0f) + 0.25f * (1.0f - min(length(middle), 1.0f));
    float bright = sky[2] * facing;
    return min(bright / max(bright + kPTPi * sky[3], 1e-9f), 0.85f);
}

// The same for a shiny surface, which sees the bright parts only near its mirror direction.
inline float ptSkyShareGloss(device const float* sky, float3 normal, float3 view, float nv, float alpha) {
    float3 middle = float3(sky[4], sky[5], sky[6]);
    float together = min(length(middle), 1.0f);
    float3 way = ptSafeNormalize(middle, float3(0.0f, 1.0f, 0.0f));
    if (dot(way, normal) <= 0.0f) return 0.0f;
    float bright = sky[2] * together * ptGlossPDF(dot(normal, ptSafeNormalize(view + way, normal)), nv, alpha);
    return min(bright / max(bright + sky[3], 1e-9f), 0.7f);
}

// Uniform area transformed to a density per steradian, including rays
// drawn from the competing distribution that also pass through this pane.
inline float ptPaneDensity(float3 direction, float3 axis, float depth, float3 center, float3 x, float3 y, float area) {
    float projected = dot(axis, direction), density = 0.0f;
    if (depth * projected > 0.0f) {
        float distance = depth / projected;
        float3 offset = distance * direction - center;
        if (abs(dot(offset, x)) <= 0.5f * dot(x, x) && abs(dot(offset, y)) <= 0.5f * dot(y, y))
            density = distance * distance / (area * abs(projected));
    }
    return density;
}

// Mix a uniform point on a clear pane with cosine scattering. The density of
// points per steradian is distance² / (area * projected cosine). Evaluate both
// proposals even for a ray drawn from the BSDF so sky light is never added twice.
inline bool ptAimMatte(device const float* sky, float3 position, float turn, float3 T, float3 B, float3 normal, float2 u,
                       thread uint& rng, thread float3& local, thread float& aimed) {
    if (sky[7] > 0.0f) {
        float3 center = float3(sky[10], sky[11], sky[12]) - position;
        float3 x = float3(sky[13], sky[14], sky[15]), y = float3(sky[16], sky[17], sky[18]);
        float3 axis = normalize(cross(x, y));
        float depth = dot(center, axis);
        aimed = 1.0f;
        if (abs(depth) < 1e-4f || dot(center, normal) <= 0.0f) return true;
        const float mixWeight = 0.45f;
        float3 direction;
        if (rngNextFloat(rng) < mixWeight) {
            direction = normalize(center + (u.x - 0.5f) * x + (u.y - 0.5f) * y);
            local = float3(dot(direction, T), dot(direction, B), dot(direction, normal));
            if (local.z <= 0.0f) return false;
        } else {
            direction = T * local.x + B * local.y + normal * local.z;
        }
        float density = ptPaneDensity(direction, axis, depth, center, x, y, sky[7]);
        float own = local.z * kPTInvPi;
        aimed = own / max(mixWeight * density + (1.0f - mixWeight) * own, 1e-12f);
        return true;
    }
    float aim = ptSkyShareMatte(sky, ptIntoSky(normal, turn));
    float3 way;
    if (rngNextFloat(rng) < aim) {
        way = ptSkyDraw(sky, u);
        float3 world = ptOutOfSky(way, turn);
        local = float3(dot(world, T), dot(world, B), dot(world, normal));
        if (local.z <= 1e-5f) return false;
    } else {
        way = ptIntoSky(T * local.x + B * local.y + normal * local.z, turn);
    }
    float own = local.z * kPTInvPi;
    aimed = own / max(aim * ptSkyDensity(sky, way) + (1.0f - aim) * own, 1e-12f);
    return true;
}

// Picks the next direction of a shiny surface, by its own gloss or toward the bright parts.
inline bool ptAimGloss(device const float* sky, float3 position, float turn, float3 T, float3 B, float3 N, float3 Ng, float3 V, float3 Ve, float alpha,
                       float2 u, thread uint& rng, thread float3& H, thread float3& next, thread float& aimed) {
    // A broad reflection may see only a tiny patch of sky through a pane.
    // Sample that aperture as well as the visible normals. Leave sharp mirror
    // lobes alone, since their own sampler is narrower than the pane.
    bool pane = sky[7] > 0.0f;
    float aim = 0.0f;
    float3 center = float3(0.0f), x = center, y = center, axis = center;
    float depth = 0.0f;
    if (pane) {
        center = float3(sky[10], sky[11], sky[12]) - position;
        x = float3(sky[13], sky[14], sky[15]);
        y = float3(sky[16], sky[17], sky[18]);
        axis = normalize(cross(x, y));
        depth = dot(center, axis);
        if (abs(depth) > 1e-4f && dot(center, N) > 0.0f) {
            // A small projected pane is rarely hit by GGX. Give it more
            // draws, retaining at least a quarter for other light paths.
            float range2 = max(dot(center, center), 1e-8f);
            float solidAngle = sky[7] * abs(depth) * rsqrt(range2) / range2;
            float share = mix(0.75f, 0.50f, smoothstep(0.1f, 0.6f, solidAngle));
            aim = share * smoothstep(0.04f, 0.20f, alpha);
        }
    } else {
        aim = ptSkyShareGloss(sky, ptIntoSky(N, turn), ptIntoSky(V, turn), Ve.z, alpha);
    }
    if (aim > 0.0f && rngNextFloat(rng) < aim) {
        next = pane ? normalize(center + (u.x - 0.5f) * x + (u.y - 0.5f) * y) : ptOutOfSky(ptSkyDraw(sky, u), turn);
        H = ptSafeNormalize(V + next, N);
    } else {
        float3 local = sampleGGXVNDF(Ve, alpha, u.x, u.y);
        H = ptSafeNormalize(T * local.x + B * local.y + N * local.z, N);
        next = reflect(-V, H);
    }
    if (dot(N, next) <= 1e-4f || dot(Ng, next) <= 0.0f) return false;
    if (aim > 0.0f) {
        float own = ptGlossPDF(dot(N, H), Ve.z, alpha);
        float proposal = pane ? ptPaneDensity(next, axis, depth, center, x, y, sky[7])
                              : ptSkyDensity(sky, ptIntoSky(next, turn));
        aimed = own / max(aim * proposal + (1.0f - aim) * own, 1e-12f);
    }
    return true;
}

struct PTContributions {
    float3 direct;
    float3 directTransmission;
    float3 diffuse;
    float3 emission;
    float3 volume;
    float3 shadow;
    float3 position;
    float2 motion;
    uint objectID;
    uint materialID;
    uint lobe; // 0 diffuse, 1 reflection, 2 transmission
};

inline void ptRecordPasses(device float4* planes, constant PTFrameUniforms& params,
                           uint2 gid, uint sampleIndex, thread const PTContributions& p, float3 color, float scale) {
    uint stride = params.passInfo.y;
    uint pixel = gid.y * params.width + gid.x;
    float3 direct = p.direct * scale;
    float3 emission = p.emission * scale;
    float3 volume = p.volume * scale;
    float3 indirect = color - direct - emission - volume;
    float3 diffuse = p.diffuse * scale;
    float3 transmission = p.directTransmission * scale;
    float3 glossy = direct - diffuse - transmission;
    if (p.lobe == 1u) glossy += indirect;
    else if (p.lobe == 2u) transmission += indirect;
    else diffuse += indirect;
    float4 samples[] = {
        float4(direct, 0), float4(indirect, 0), float4(glossy, 0), float4(transmission, 0),
        float4(emission, 0), float4(volume, 0), float4(p.shadow, 0), float4(diffuse, 0),
        float4(p.position, 0), float4(p.motion, 0, 0)
    };
    float weight = 1.0f / float(sampleIndex + 1u);
    for (uint i = 0u; i < 10u; ++i) {
        uint index = i * stride + pixel;
        float4 value = all(isfinite(samples[i])) ? samples[i] : float4(0);
        planes[index] = sampleIndex == 0u ? value : mix(planes[index], value, weight);
    }
    // A single-hit ID must never pass through a floating point blend.
    if (sampleIndex == 0u) {
        planes[10u * stride + pixel] = as_type<float4>(uint4(p.objectID, 0, 0, 0));
        planes[11u * stride + pixel] = as_type<float4>(uint4(p.materialID, 0, 0, 0));
    }
}

// Mirrors ShaderPassProgram.Word. Host validation bounds the instruction list
// and ensures that all operands refer to a preceding register.
struct PTShaderWord { uint4 op; float4 literal; };

inline float3 ptEvalPass(device const PTShaderWord* code, uint count,
                         float2 uv, float3 position, float3 normal) {
    float4 r[16];
    r[0] = float4(0);
    for (uint j=0u; j<count; ++j) {
        PTShaderWord word = code[j];
        uint4 op = word.op;
        float4 a = r[op.y], b = r[op.z], c = r[op.w];
        float4 v = float4(0);
        switch (op.x) {
            case 0u: v = word.literal; break;
            case 1u: v = float4(uv,0,0); break;
            case 2u: v = float4(position,0); break;
            case 3u: v = float4(normal,0); break;
            case 4u: v = a*b+c; break;
            case 5u: v.x = a.x; break;
            case 6u: v.x = a.y; break;
            case 7u: {
                float3 p = floor(a.xyz*b.x);
                v.x = abs(fmod(p.x+p.y+p.z,2.f));
                break;
            }
            case 8u: v.x = a.x+b.x; break;
            case 9u: v.x = a.x-b.x; break;
            case 10u: v.x = a.x*b.x; break;
            case 11u: v.x = abs(b.x)<1e-12f ? 0.f : a.x/b.x; break;
            case 12u: v.x = a.w; break;
            case 13u: v = a+(b-a)*saturate(c.x); break;
        }
        r[j] = v;
    }
    return r[count-1u].xyz;
}

// The last plane takes what the groups leave of `color`, so all planes add up to the picture.
inline void ptRecordGroups(device float4* planes, constant PTFrameUniforms& params, uint2 gid, uint sampleIndex, uint first, uint count,
                           thread const float3* parts, float3 color, float scale) {
    float weight = 1.0f / float(sampleIndex + 1u);
    float3 rest = color;
    for (uint i = 0u; i < count; ++i) {
        float3 part = i + 1u < count ? parts[i] * scale : rest;
        if (!all(isfinite(part))) part = float3(0.0f);
        rest -= part;
        uint index = (first + i) * params.passInfo.y + gid.y * params.width + gid.x;
        planes[index] = sampleIndex == 0u ? float4(part, 0.0f) : mix(planes[index], float4(part, 0.0f), weight);
    }
}

inline void ptShaderPasses(device float4* planes, device const PTShaderWord* code,
                           constant PTFrameUniforms& params, uint2 gid, uint sampleIndex, bool visible,
                           uint material, uint end, float3 base, float3 emission, float metallic,
                           float roughness, float2 uv, float3 position, float3 normal) {
    float weight = 1.f / float(sampleIndex+1u);
    for (uint i=12u; i<end; ++i) {
        uint4 h = code[i-12u].op;
        float4 v = float4(0);
        if (visible && (!h.y || h.y == material)) {
            v.a = 1.f;
            switch (h.x) {
                case 1u: v.rgb = base; break;
                case 2u: v.rgb = emission; break;
                case 3u: v.x = metallic; break;
                case 4u: v.x = roughness; break;
                case 5u: v.rgb = ptEvalPass(code+h.z,h.w,uv,position,normal); break;
            }
        }
        if (!all(isfinite(v))) v = float4(0);
        uint index = i*params.passInfo.y + gid.y*params.width + gid.x;
        planes[index] = sampleIndex == 0u ? v : mix(planes[index],v,weight);
    }
}

// What is left of light that comes along `r` to a place in the air. Solid things stop it and clear ones tint it.
inline float3 ptLightLeft(ray r, thread intersector<triangle_data, curve_data, instancing>& inter, bool units, constant PTFrameUniforms& params,
                          instance_acceleration_structure tlas, device const PTVertex* vertices, device const uint* indices,
                          device const PTSubmeshMeta* submeshes, device const PTInstanceMeta* instances, device const PTMaterial* materials,
                          device const float2* coordinates, device const uint2* tiles, texture2d_array<float, access::sample> baseColorArray,
                          texture2d_array<float, access::sample> metallicRoughnessArray, sampler texSampler) {
    float3 through = float3(1.0f);
    for (uint step = 0u; ; ++step) {
        if (step >= kPTMaxSheets) { through = float3(0.0f); break; }
        auto hit = ptSurfaceHit(inter.intersect(r, tlas, 0xFFu));
        if (hit.type != intersection_type::triangle) break;
        if (params.hasAlphaMask == 0u) { through = float3(0.0f); break; }
        PTInstanceMeta inst = instances[hit.instance_id];
        PTSubmeshMeta sm = submeshes[inst.submeshBaseIndex + min(hit.geometry_id, max(inst.submeshCount, 1u) - 1u)];
        PTMaterial mat = materials[sm.materialIndex];
        float4 base = mat.baseColor * ptInstanceColor(inst, mat.maps.drawn.z)
            * ptPointColor(mat.maps.pointColor, coordinates, sm, hit.primitive_id, hit.triangle_barycentric_coord, indices);
        if (mat.baseColorTexIndex >= 0) {
            base *= sampleSurfaceMap(baseColorArray, texSampler, ptInterpolateHitUV(mat.maps.base, coordinates, sm, hit.primitive_id,
                hit.triangle_barycentric_coord, vertices, indices), mat.maps.base, tiles);
        }
        float metal = saturate(mat.pbrParams.x);
        if (!units && mat.coatTransParams.z > 0.05f && mat.metallicRoughnessTexIndex >= 0) {
            metal *= sampleSurfaceMap(metallicRoughnessArray, texSampler, ptInterpolateHitUV(mat.maps.combined, coordinates, sm,
                hit.primitive_id, hit.triangle_barycentric_coord, vertices, indices), mat.maps.combined, tiles).b;
        }
        float clear = saturate(mat.coatTransParams.z) * (1.0f - saturate(metal));
        if ((mat.materialFlags & kPTBlend) != 0u) through *= 1.0f - saturate(base.a);
        else if ((mat.materialFlags & kPTMatFlagAlphaMask) != 0u && base.a < mat.emissiveAndCutoff.w) {}
        else if (!units && clear > 0.05f) {
            through *= sqrt(max(saturate(mix(float3(1.0f), base.rgb * 1.25f, 0.92f) * (0.28f + 0.72f * clear)), float3(0.005f)));
        } else through = float3(0.0f);
        if (all(through < 0.01f)) { through = float3(0.0f); break; }
        r.min_distance = hit.distance + max(1e-4f, hit.distance * 1e-4f);
    }
    return through;
}

// How strongly haze sends sunlight on toward the eye: half evenly, half forward. The live view uses the same rule (hazePhase).
inline float ptHazePhase(float cosine) {
    const float g = 0.6f;
    return (0.5f + 0.5f * (1.0f - g * g) / pow(max(1.0f + g * g - 2.0f * g * cosine, 1e-3f), 1.5f)) / (4.0f * kPTPi);
}

// What haze gains where the sun reaches it and loses where something stands in the way. `haze` is its share of the view up to
// `distance`. One place is picked at random, more often where more haze lies.
inline float3 ptSunbeams(float3 origin, float3 direction, float distance, float haze, bool units, float nearRay, thread uint& rng,
                         constant PTFrameUniforms& params, instance_acceleration_structure tlas, device const PTVertex* vertices,
                         device const uint* indices, device const PTSubmeshMeta* submeshes, device const PTInstanceMeta* instances,
                         device const PTMaterial* materials, device const PTLightUniform* lights, device const uint* lightExtra,
                         device const float2* coordinates, device const uint2* tiles, texture2d_array<float, access::sample> baseColorArray,
                         texture2d_array<float, access::sample> metallicRoughnessArray, sampler texSampler) {
    if (params.air.x <= 0.0f || haze <= 1e-5f || params.camForwardAndOrthoFlag.w > 0.5f) return float3(0.0f);
    int sun = -1;
    for (uint i = 0u; i < params.lightCount && sun < 0; ++i) {
        if (lights[i].positionAndKind.w < 0.5f && lights[i].spotParams.z > 0.5f && lights[i].colorAndIntensity.w > 0.0f) sun = int(i);
    }
    if (sun < 0) return float3(0.0f);
    const PTLightUniform light = lights[sun];
    const float wanted = rngNextFloat(rng) * haze;
    float low = 0.0f, high = distance;
    for (uint i = 0u; i < 14u; ++i) {
        const float middle = 0.5f * (low + high);
        if (ptComputeHeightFogFactor(origin, direction, middle, params.fogColorAndDensity, params.fogHeightParams) < wanted) low = middle; else high = middle;
    }
    float3 L = -ptSafeNormalize(light.directionAndRange.xyz, float3(0.0f, -1.0f, 0.0f));
    float power = units ? radiantIntensity(0u, light.colorAndIntensity.w, light.spotParams.xy) : light.colorAndIntensity.w;
    if (kShapedLights && ptLightShape(lightExtra, uint(sun)).size > 0.0f) {
        const float a = rngNextFloat(rng), b = rngNextFloat(rng);
        power *= ptAimInCone(L, ptLightShape(lightExtra, uint(sun)).size, float2(a, b));
    }
    float3 lit = float3(1.0f);
    if (params.hasGeometry != 0u) {
        ray r;
        r.origin = origin + direction * high;
        r.direction = L;
        r.min_distance = nearRay;
        r.max_distance = 1e5f;
        intersector<triangle_data, curve_data, instancing> inter;
        inter.assume_geometry_type(geometry_type::triangle | geometry_type::curve);
        inter.force_opacity(forced_opacity::opaque);
        inter.accept_any_intersection(params.hasAlphaMask == 0u);
        lit = ptLightLeft(r, inter, units, params, tlas, vertices, indices, submeshes, instances, materials, coordinates, tiles,
                          baseColorArray, metallicRoughnessArray, texSampler);
    }
    const float3 gain = light.colorAndIntensity.rgb * (power * ptHazePhase(dot(direction, L))) * lit;
    return (gain - 0.5f * params.fogColorAndDensity.rgb * (1.0f - lit)) * (haze * params.air.x);
}

#if MACPOLY_VOLUMES
// Light from every lamp that smoke at `position` scatters along a path that travels in `direction`. Surfaces and other
// smoke on the way to a lamp shade it. At most sixteen lamps, kPTMaxSheets cut-outs and `set.info.z` steps per volume.
inline float3 ptLightSmoke(constant SmokeSet& set, SmokeMaps density, uint index, float3 position, float3 direction, bool units,
                           float nearRay, constant PTFrameUniforms& params, instance_acceleration_structure tlas,
                           device const PTVertex* vertices, device const uint* indices, device const PTSubmeshMeta* submeshes,
                           device const PTInstanceMeta* instances, device const PTMaterial* materials, device const PTLightUniform* lights,
                           device const uint* lightExtra, device const float2* coordinates, device const uint2* tiles,
                           texture2d_array<float, access::sample> baseColorArray,
                           texture2d_array<float, access::sample> metallicRoughnessArray, sampler texSampler, thread uint& random, thread float3* parts) {
    intersector<triangle_data, curve_data, instancing> inter;
    inter.assume_geometry_type(geometry_type::triangle | geometry_type::curve);
    inter.force_opacity(forced_opacity::opaque);
    inter.accept_any_intersection(params.hasAlphaMask == 0u);
    float3 sum = float3(0.0f);
    PTLightChoice choice;
    if (kShapedLights) choice = ptChooseLights(lightExtra, lights, params.lightCount, set.volumes[index].mask.x, units, position, float3(0.0f), 4u, params.lightCount > lightExtra[3] ? smokeRandom(random) : 0.0f);
    const uint rounds = kShapedLights && choice.some ? choice.count : min(params.lightCount, 16u);
    for (uint n = 0u; n < rounds; ++n) {
        const uint li = kShapedLights && choice.some ? choice.light[n] : n;
        if (kShapedLights ? !ptReceives(lightExtra, set.volumes[index].mask.x, li) : (set.volumes[index].mask.x & (1u << li)) == 0u) continue;
        PTLightUniform light = lights[li];
        if (kShapedLights && choice.some) light.colorAndIntensity.rgb *= choice.share[n];
        uint kind = uint(light.positionAndKind.w + 0.5f);
        float power = light.colorAndIntensity.w;
        if (units) power = radiantIntensity(kind, power, light.spotParams.xy);
        if (power <= 0.0f) continue;
        float3 axis = ptSafeNormalize(light.directionAndRange.xyz, float3(0.0f, -1.0f, 0.0f)), L = -axis;
        float reach = 1e5f;
        if (kShapedLights && kind == 0u && ptLightShape(lightExtra, li).size > 0.0f)
            power *= ptAimInCone(L, ptLightShape(lightExtra, li).size, float2(smokeRandom(random), smokeRandom(random)));
        if (kind != 0u) {
            float2 panel = float2(0.0f);
            float3 target = light.positionAndKind.xyz;
            if (kind == 3u) {
                float3 right, up;
                ptAreaFrame(axis, light.spotParams.w, right, up);
                float2 at = float2(smokeRandom(random), smokeRandom(random));
                if (kShapedLights) {
                    device const PTLightShape& shape = ptLightShape(lightExtra, li);
                    panel = at = ptPanelPoint(shape, at);
                    if (!units) power *= ptPanelShare(shape);
                } else at -= 0.5f;
                target += right * (at.x * light.spotParams.x) + up * (at.y * light.spotParams.y);
            }
            float3 offset = target - position;
            float square = max(dot(offset, offset), 2.5e-3f), away = sqrt(square);
            L = offset / away;
            reach = max(away - 2.0f * nearRay, nearRay);
            float cosine = dot(-L, axis);
            power /= square;
            if (kind == 3u) power *= max(cosine, 0.0f) * light.spotParams.x * light.spotParams.y;
            if (kind == 2u) {
                power *= spotFalloff(light.spotParams.xy, L, axis, units, dot(offset, offset) < square);
            }
            if (light.directionAndRange.w > 0.0f) {
                float q = away / light.directionAndRange.w, w = saturate(1.0f - q * q * q * q);
                power *= w * w;
            }
            if (kShapedLights) {
                device const PTLightShape& shape = ptLightShape(lightExtra, li);
                light.colorAndIntensity.rgb *= ptLightPattern(lightExtra, shape, kind, -L, panel);
                if (kind != 3u && shape.size > 0.0f) {
                    float distance = away;
                    if (away < shape.size) power *= square / (shape.size * shape.size);
                    power *= ptAimAtBall(L, distance, shape.size, float2(smokeRandom(random), smokeRandom(random)), dot(offset, offset) < square);
                    reach = max(distance - 2.0f * nearRay, nearRay);
                }
            }
        }
        if (power <= 1e-7f) continue;
        float3 through = float3(1.0f);
        if (light.spotParams.z > 0.5f) {
            if (params.hasGeometry != 0u) {
                ray r;
                r.origin = position;
                r.direction = L;
                r.min_distance = nearRay;
                r.max_distance = reach;
                through = ptLightLeft(r, inter, units, params, tlas, vertices, indices, submeshes, instances, materials, coordinates, tiles,
                                      baseColorArray, metallicRoughnessArray, texSampler);
            }
            if (any(through > 0.0f)) through *= smokeThrough(set, density, position, L, reach, random);
        }
        float3 value = light.colorAndIntensity.rgb * through * (power * smokePhase(set.volumes[index].hot.w, dot(direction, L)));
        sum += value;
        if (kLightGroups) ptAddToGroup(parts, lightExtra, li, value);
    }
    return sum;
}

#endif
// RGBA16Float texture stores round toward zero on Apple GPUs. A half
// cast rounds to nearest, so move any overshoot one half step toward zero.
// Decrementing the sign-magnitude representation handles both signs.
inline float4 ptStoredGuide(float4 value) {
    half4 h = half4(value);
    ushort4 bits = as_type<ushort4>(h);
    bits -= ushort4(abs(float4(h)) > abs(value)) & ushort4(1);
    return float4(as_type<half4>(bits));
}

// There are at most 4096 samples. Only transport can mark an intentional
// stop, and only at the end of an uninterrupted prefix of samples.
constant uint kPTStopped = 0x80000000u;
inline void ptStopHistory(device uint2* history, uint sample) {
    if (history->x == sample) history->x = sample | kPTStopped;
}

// Record one witness in the reserved status header. Word zero still counts
// every verification dispatch even when multiple threads report failures.
inline void ptVisibilityFault(device atomic_uint* status, uint reason, uint2 gid, uint sample) {
    if ((atomic_fetch_or_explicit(status, 0x80000000u, memory_order_relaxed) & 0x80000000u) == 0u) {
        atomic_store_explicit(status + 1, reason, memory_order_relaxed);
        atomic_store_explicit(status + 2, gid.x, memory_order_relaxed);
        atomic_store_explicit(status + 3, gid.y, memory_order_relaxed);
        atomic_store_explicit(status + 4, sample, memory_order_relaxed);
    }
}

kernel void pathtrace_rows_kernel(
    uint3 localPixel [[thread_position_in_grid]],
    device uint2* visibility [[buffer(11)]],
    device atomic_uint* visibilityStatus [[buffer(12)]],
    constant uint& requestedVisibility [[buffer(13)]],
    constant uint& firstRow [[buffer(8)]],
    device float4* passes [[buffer(25)]],
    device const PTShaderWord* shaderCode [[buffer(14)]],
    device const float2* coordinates [[buffer(9)]],
    device const float* skyAim [[buffer(16), function_constant(kAimedSky)]],
    constant WeatherCover& weatherCover [[buffer(17), function_constant(kWetGround)]],
    device const uint2* tiles [[buffer(10)]],
    texture2d_array<float, access::sample> occlusionArray [[texture(12)]],
    constant PTFrameUniforms& params [[buffer(0)]],
    instance_acceleration_structure tlas [[buffer(1)]],
    device const PTVertex* vertices [[buffer(2)]],
    device const uint* indices [[buffer(3)]],
    device const PTSubmeshMeta* submeshes [[buffer(4)]],
    device const PTInstanceMeta* instances [[buffer(5)]],
    device const PTMaterial* materials [[buffer(6)]],
    device const PTLightUniform* lights [[buffer(7)]],
    device const uint* lightExtra [[buffer(15)]],
    texture2d<float, access::read_write> accumBeauty [[texture(0)]],
    texture2d<float, access::read_write> aovAlbedo [[texture(1)]],
    texture2d<float, access::read_write> aovNormal [[texture(2)]],
    texture2d<float, access::read_write> aovDepth [[texture(3)]],
    texture2d<float, access::sample> hdriTex [[texture(4)]],
    texture2d_array<float, access::sample> baseColorArray [[texture(5)]],
    texture2d_array<float, access::sample> normalArray [[texture(6)]],
    texture2d_array<float, access::sample> metallicRoughnessArray [[texture(7)]],
    texture2d_array<float, access::sample> emissiveArray [[texture(8)]],
#if MACPOLY_VOLUMES
    constant SmokeSet& smokes [[buffer(26)]],
    SmokeMaps smokeDensities [[texture(13)]],
    SmokeMaps smokeHeats [[texture(29)]],
    SmokeMaps smoothDensities [[texture(45)]],
    SmokeMaps smoothHeats [[texture(61)]],
#endif
    sampler hdriSampler [[sampler(0)]],
    sampler texSampler [[sampler(1)]]
) {
#pragma METAL fp math_mode(relaxed)
    const uint2 gid = localPixel.xy + uint2(0, firstRow);
    if (gid.x >= params.width || gid.y >= params.height) {
        return;
    }

    // At a glass interface the first few samples can all transmit and
    // appear noiseless. Allow a full stratified block before early exit.
    // Real-world light units always come with realistic surfaces, but surfaces can be realistic with simple light too.
    // Then lamps, the backdrop and shadows through glass keep the brightness of simple light.
    const bool units = (params.passInfo.w & 1u) != 0u;
    const bool calibrated = params.passInfo.w != 0u;
    uint minAdaptiveSamples = units ? 256u :
        ((kHasEnvEffects && (params.camRightAndLensRadius.w > 1e-6f || params.shutterParams.x > 1e-4f)) ? 24u : 16u);
#if MACPOLY_VOLUMES
    // Samples that all miss thin smoke look finished. Stopping there would leave dark specks.
    minAdaptiveSamples = 0xffffffffu;
#endif
    // Specialize the existing kernel for independent primary replay. The
    // compiler can discard material shading and secondary bounces while
    // sharing the exact camera, intersection and acceptance logic.
    const uint visibilityMode = kReplayOnly ? 2u : requestedVisibility;
    const bool verifying = kHasAudit && (visibilityMode == 2u);
    const uint visibilityIndex = gid.y * params.width + gid.x;
    const uint batchCount = verifying ? 1u : max(1u, params.sampling.x);
    const uint batchStep = max(1u, params.sampling.y);

    if (kHasAudit && verifying) {
        const uint verifySample = params.sampleIndex + localPixel.z;
        // Playback is a separate dispatch over the same absolute pixel/sample
        // addresses. Do not re-evaluate adaptive sampling from final exposure.
        if (all(localPixel == 0u))
            atomic_fetch_add_explicit(visibilityStatus, 1u, memory_order_relaxed);
        const uint history = visibility[visibilityIndex].x;
        const uint completed = history & ~kPTStopped;
        if (verifySample >= completed) {
            if ((history & kPTStopped) == 0u || completed < minAdaptiveSamples)
                ptVisibilityFault(visibilityStatus, 1u, gid, verifySample);
            return;
        }
    }

    float4 accBeauty = float4(0.0f);
    float4 accAlbedo = float4(0.0f, 0.0f, 0.0f, 1.0f);
    float4 accNormal = float4(0.0f);
    float accDepth = 0.0f;
    if (!verifying && params.sampleIndex > 0u) {
        accBeauty = accumBeauty.read(gid);
        if (!kBeautyOnly) {
            accAlbedo = aovAlbedo.read(gid);
            if (params.sampleIndex >= minAdaptiveSamples) {
                // Early samples deep in a crack can all be black. Give rare light paths time to arrive.
                float prevMeanLum = ptLuminance(accBeauty.rgb);
                float relStdErr = accAlbedo.a / (sqrt(float(params.sampleIndex)) * max(prevMeanLum, 0.08f));
                if (accAlbedo.a < 65504.0f && relStdErr < 0.0075f && !(prevMeanLum < 0.01f && accBeauty.a > 0.0f && params.sampleIndex < 128u)) {
                    if (kHasAudit && visibilityMode == 1u) ptStopHistory(visibility + visibilityIndex, params.sampleIndex);
                    return;
                }
            }
            accNormal = aovNormal.read(gid);
            accDepth = aovDepth.read(gid).r;
        }
    }

    const uint2 pixel = gid + params.tileInfo.xy;
    const uint2 film = params.tileInfo.zw;
    const bool isOrtho = (params.camForwardAndOrthoFlag.w > 0.5f);
    const bool transparentBg = (params.backgroundAndAlpha.w > 0.5f);
    const bool hdriVisible = (params.hdriParams.y > 0.5f);
    const float hdriRot = params.hdriParams.x;
    const float ambientIntensity = params.hdriParams.z;
    const float nearRay = calibrated ? 5e-5f : 1e-3f;
    const bool record = kHasPasses && (params.passInfo.x >= 12u);
    const uint groupCount = kLightGroups ? min(lightExtra[6], kPTLightGroups + 1u) : 0u;
    const uint groupStart = params.passInfo.x - groupCount;
    const uint maxBounces = clamp(params.maxBounces, 1u, 16u);
    const float indirectLimit = params.cameraWorld.w;

    intersector<triangle_data, curve_data, instancing> inter;
    inter.assume_geometry_type(geometry_type::triangle | geometry_type::curve);
    inter.force_opacity(forced_opacity::opaque);
    inter.accept_any_intersection(false);

    intersector<triangle_data, curve_data, instancing> shadowInter;
    shadowInter.assume_geometry_type(geometry_type::triangle | geometry_type::curve);
    shadowInter.force_opacity(forced_opacity::opaque);
    shadowInter.accept_any_intersection(true);

    // A hit is not a completed sample. Keep the batch private until the
    // accumulated beauty and all three guides have been written.
    uint2 pending = uint2(0u);
    if (kHasAudit && visibilityMode == 1u) pending = visibility[visibilityIndex];
    bool wroteAny = false;
    for (uint sIdx = 0u; sIdx < batchCount; ++sIdx) {
    const uint curSample = params.sampleIndex + sIdx;
    // Consecutive tile samples used to round-trip both guides through
    // RGBA16Float at every dispatch. Keep those rounding points, including
    // the variance estimate that determines adaptive termination.
    if (sIdx > 0u && visibilityMode == 1u && batchStep == 1u) {
        accAlbedo = ptStoredGuide(accAlbedo);
        accNormal = ptStoredGuide(accNormal);
    }
    if (!kBeautyOnly && !verifying && sIdx > 0u && curSample >= minAdaptiveSamples) {
        float prevMeanLum = ptLuminance(accBeauty.rgb);
        float relStdErr = accAlbedo.a / (sqrt(float(curSample)) * max(prevMeanLum, 0.08f));
        if (accAlbedo.a < 65504.0f && relStdErr < 0.0075f && !(prevMeanLum < 0.01f && accBeauty.a > 0.0f && curSample < 128u)) {
            if (kHasAudit && visibilityMode == 1u && pending.x == curSample) pending.x |= kPTStopped;
            break;
        }
    }

    // Random sequence and camera projection use the same absolute address,
    // independent of row batching, resident tile bounds or restart order.
    const uint sample = curSample + localPixel.z; // Checks and masks look at several samples at once, in layers.
    const uint sequence = (batchStep == 1u) ? (sample + params.passInfo.z) : (sample * batchStep + params.passInfo.z);
    uint rng = pcgHash(pixel.x + pixel.y * 4099u + sequence * 104729u + params.seed * 65537u + 17u);

    uint dimension = 0xb02952adu ^ (pixel.x * 0x316c6d29u) ^ (pixel.y * 0xa2ea4207u)
        ^ ((sequence >> 8u) * 0xb7592639u) ^ params.seed;

    // 1. Primary camera ray generation with stratified subpixel jitter + camera motion blur + thin-lens DoF
    float2 jitter = stratifiedSubpixelJitter(pixel, sequence, params.seed);
    if (units) jitter = ptCameraResponse(jitter);
    float2 uv = (float2(as_type<int2>(pixel)) + jitter) / float2(film);
    float2 ndc = float2(uv.x * 2.0f - 1.0f, 1.0f - uv.y * 2.0f);

    float4 nearH = params.invViewProjMatrix * float4(ndc, 0.0f, 1.0f);
    float4 farH  = params.invViewProjMatrix * float4(ndc, 1.0f, 1.0f);
    float3 pNear = nearH.xyz / ((abs(nearH.w) > 1e-6f) ? nearH.w : 1.0f);
    float3 pFar  = farH.xyz  / ((abs(farH.w)  > 1e-6f) ? farH.w  : 1.0f);

    if (kHasEnvEffects) {
        float shutter = params.shutterParams.x;
        if (shutter > 1e-4f) {
            float tShutter = rngNextFloat(rng) * shutter;
            float4 nearH1 = params.nextInvViewProjMatrix * float4(ndc, 0.0f, 1.0f);
            float4 farH1  = params.nextInvViewProjMatrix * float4(ndc, 1.0f, 1.0f);
            float3 pNear1 = nearH1.xyz / ((abs(nearH1.w) > 1e-6f) ? nearH1.w : 1.0f);
            float3 pFar1  = farH1.xyz  / ((abs(farH1.w)  > 1e-6f) ? farH1.w  : 1.0f);
            pNear = mix(pNear, pNear1, tShutter);
            pFar  = mix(pFar,  pFar1,  tShutter);
        }
    }

    float3 rayDir = ptCameraDirection(pFar - pNear);
    float3 rayOrigin = (isOrtho ? pNear : float3(0.0f)) + params.rayOriginOffset.xyz;

    if (kHasEnvEffects) {
        bool panorama = params.shutterParams.y > 0.5f;
        float eye = params.shutterParams.z;
        if (panorama || eye != 0.0f) {
            float3 right = params.camRightAndLensRadius.xyz;
            float3 forward = params.camForwardAndOrthoFlag.xyz;
            float focus = params.shutterParams.w / max(1e-6f, dot(forward, rayDir));
            if (panorama) {
                float longitude = (uv.x - 0.5f) * (2.0f * kPTPi);
                float latitude = (0.5f - uv.y) * kPTPi;
                float3 horizontal = forward * cos(longitude) + right * sin(longitude);
                right = right * cos(longitude) - forward * sin(longitude);
                rayDir = horizontal * cos(latitude) + params.camUpAndFocusDistance.xyz * sin(latitude);
                rayOrigin = params.rayOriginOffset.xyz;
                focus = params.shutterParams.w;
            }
            float3 shift = right * eye;
            rayOrigin += shift;
            rayDir = ptSafeNormalize(rayDir * focus - shift, rayDir);
        }

        float lensRadius = params.camRightAndLensRadius.w;
        if (!isOrtho && !panorama && lensRadius > 1e-6f) {
            float3 camRight = params.camRightAndLensRadius.xyz;
            float3 camUp = params.camUpAndFocusDistance.xyz;
            float3 camForward = params.camForwardAndOrthoFlag.xyz;
            float focusDist = params.camUpAndFocusDistance.w;
            float cosView = max(dot(rayDir, camForward), 1e-4f);
            float3 focusPoint = rayOrigin + rayDir * (focusDist / cosView);
            float2 disk = sampleCinemaAperture7Blade(rngNextFloat(rng), rngNextFloat(rng), rngNextFloat(rng)) * lensRadius;
            rayOrigin += camRight * disk.x + camUp * disk.y;
            rayDir = ptSafeNormalize(focusPoint - rayOrigin, rayDir);
        }
    }

    float3 radiance = float3(0.0f);
    float3 throughput = float3(1.0f);
    float3 inside = float3(0.0f); // What the clear material around the ray takes away in each unit of length
    float alpha = 1.0f;
    int spectralChannel = -1; // -1 = polychromatic RGB; 0 = R (650nm), 1 = G (532nm), 2 = B (450nm)

    float3 primaryAlbedo = float3(0.0f);
    float4 primaryNormal = float4(0.0f); // xyz = world normal, w = 1 if primary hit
    float primaryDepth = 0.0f;
    bool wroteShaderPasses = false;
    float3 parts[kPTLightGroups];
    if (kLightGroups) { for (uint i = 0u; i < kPTLightGroups; ++i) parts[i] = float3(0.0f); }
    PTContributions layers = {};
    bool throughClear = false;
    uint primaryLobe = 0u;

    float rouletteEta = 1.0f;
    float survival = 1.0f;
    float minAlpha = 0.0f;
    uint transmissionMask = 0u;
    float3 starWay = kHasEnvEffects ? rayDir : float3(0.0f);
    // How far the light found next has been spread by a surface: 0 = mirrored or refracted, 1 = by a matte or fully rough one.
    float matte = 0.0f;
    // Whether the last step went into, through or out of a clear object.
    bool clearStep = false;
    // Whether chance decided if the camera sees a faded surface or what lies behind it.
    bool within = false; // Did the previous ray actually enter a surface?
    bool faded = false;
    // The last refraction still needs one visibility query. It cannot shade
    // an additional surface or collect an extra environment bounce.
    uint crossings = 0u;
    float travelled = 0.0f;
    bool clearView = true; // nothing but glass and mirrors so far
#if MACPOLY_VOLUMES
    // A stream of its own keeps the draws of surfaces, which the visibility check repeats, in their places.
    uint smokeState = pcgHash(rng ^ 0x5b0c3a71u);
    // Smoke in front of the first surface waits until that surface is recorded, because passes describe surfaces.
    int smokeIndex = -1;
    // How much of the light that flames send along this path falls on a surface, and whose smoke the path met first.
    float smokeAwayShare = 0.0f;
    int smokeOwn = -1;
    float smokeDistance = 0.0f;
    float3 smokePlace = float3(0.0f), smokeWay = float3(0.0f), smokeWeight = float3(0.0f);
#endif
    for (uint bounce = 0u; bounce < maxBounces || (kHasExtendedBSDF && (transmissionMask != 0u || clearStep));) {
        bool didHit = false;
        intersector<triangle_data, curve_data, instancing>::result_type hit;
        uint hitInstIdx = 0u;
        uint hitSubmeshIdx = 0u;
        float4 hitBaseColor = float4(1.0f);

        if (params.hasGeometry != 0u) {
            ray r;
            r.origin = rayOrigin;
            r.direction = rayDir;
            float2 interval = (bounce == 0u && crossings == 0u) ? ptCameraInterval(params) : float2(nearRay, 1e6f);
            r.min_distance = interval.x;
            r.max_distance = interval.y;

            if (!kSettleTies && !kHasAlphaShadow) {
                hit = ptSurfaceHit(inter.intersect(r, tlas, 0xFFu));
                if (hit.type == intersection_type::triangle) {
                    hitInstIdx = hit.instance_id;
                    device const PTInstanceMeta& instRef = instances[hitInstIdx];
                    uint geomIdx = min(hit.geometry_id, max(instRef.submeshCount, 1u) - 1u);
                    hitSubmeshIdx = instRef.submeshBaseIndex + geomIdx;
                    if (!within && crossings == 0u) {
                        if (bounce == 0u && (visibilityMode != 2u || kHasAlphaShadow))
                            ptPrimaryInterior(r, tlas, instances[hitInstIdx], hitSubmeshIdx, materials, vertices, indices, submeshes, hit);
                        ptResolveEdge(r, tlas, instances[hitInstIdx], submeshes[hitSubmeshIdx], vertices, indices, submeshes, hit);
                    }
                    if (crossings == 0u && (within || bounce > 0u))
                        ptSecondaryLayers(r, tlas, instances[hitInstIdx], submeshes[hitSubmeshIdx], materials, vertices, indices, submeshes, false, hit);
                    PTSubmeshMeta smRef = submeshes[hitSubmeshIdx];
                    device const PTMaterial& matRef = materials[smRef.materialIndex];
                    hitBaseColor = matRef.baseColor * ptInstanceColor(instRef, matRef.maps.drawn.z)
                        * ptPointColor(matRef.maps.pointColor, coordinates, smRef, hit.primitive_id, hit.triangle_barycentric_coord, indices);
                    didHit = true;
                }
            } else {
                float tie = 0.0f; // Where surfaces lie in the same place. 0 elsewhere
                for (uint maskStep = 0u; maskStep < kPTMaxSheets; ++maskStep) {
                    // The last surface let the ray through. Another one in the same place still counts.
                    bool passed = kSettleTies && tie > 0.0f;
                    if (!passed) {
                        hit = ptSurfaceHit(inter.intersect(r, tlas, 0xFFu));
                        if (hit.type != intersection_type::triangle) {
                            break;
                        }
                    }
                    hitInstIdx = hit.instance_id;
                    uint geomIdx = min(hit.geometry_id, max(instances[hitInstIdx].submeshCount, 1u) - 1u);
                    hitSubmeshIdx = instances[hitInstIdx].submeshBaseIndex + geomIdx;
                    if (!within && crossings == 0u && maskStep == 0u) {
                        if (bounce == 0u && (visibilityMode != 2u || kHasAlphaShadow))
                            ptPrimaryInterior(r, tlas, instances[hitInstIdx], hitSubmeshIdx, materials, vertices, indices, submeshes, hit);
                        ptResolveEdge(r, tlas, instances[hitInstIdx], submeshes[hitSubmeshIdx], vertices, indices, submeshes, hit);
                    }
                    if (maskStep == 0u && crossings == 0u && (within || bounce > 0u))
                        ptSecondaryLayers(r, tlas, instances[hitInstIdx], submeshes[hitSubmeshIdx], materials, vertices, indices, submeshes, kSettleTies && !within, hit);
                    if (kSettleTies && !passed && ptOverlaps(submeshes[hitSubmeshIdx], hit.primitive_id, submeshes)) tie = hit.distance;
                    if (kSettleTies && tie > 0.0f) {
                        if (!ptSettleTie(r, tie, passed, tlas, instances, submeshes, materials, hit)) {
                            // All surfaces here let the ray through.
                            r.min_distance = tie + max(1e-4f, tie * 1e-4f);
                            tie = 0.0f;
                            --maskStep; // Finishing a stack did not visit another sheet.
                            continue;
                        }
                        hitInstIdx = hit.instance_id;
                        geomIdx = min(hit.geometry_id, max(instances[hitInstIdx].submeshCount, 1u) - 1u);
                        hitSubmeshIdx = instances[hitInstIdx].submeshBaseIndex + geomIdx;
                    }
                    PTSubmeshMeta smRef = submeshes[hitSubmeshIdx];
                    device const PTMaterial& matRef = materials[smRef.materialIndex];
                    hitBaseColor = matRef.baseColor * ptInstanceColor(instances[hitInstIdx], matRef.maps.drawn.z)
                        * ptPointColor(matRef.maps.pointColor, coordinates, smRef, hit.primitive_id, hit.triangle_barycentric_coord, indices);

                    if (kHasAlphaShadow && (matRef.materialFlags & (kPTMatFlagAlphaMask | kPTBlend)) != 0u) {
                        float2 mUV = ptInterpolateHitUV(matRef.maps.base, coordinates, smRef, hit.primitive_id, hit.triangle_barycentric_coord, vertices, indices);
                        float texAlpha = (matRef.baseColorTexIndex >= 0)
                            ? sampleSurfaceMap(baseColorArray, texSampler, mUV, matRef.maps.base, tiles).a
                            : 1.0f;
                        float hitAlpha = saturate(hitBaseColor.a * texAlpha);
                        faded = faded || (bounce == 0u && (matRef.materialFlags & kPTBlend) != 0u && hitAlpha > 0.004f && hitAlpha < 0.996f);
                        bool passes = (matRef.materialFlags & kPTBlend) != 0u ? rngNextFloat(rng) >= hitAlpha : hitAlpha < matRef.emissiveAndCutoff.w;
                        if (passes && maskStep + 1u < kPTMaxSheets) {
                            if (kSettleTies && tie > 0.0f) continue;
                            r.min_distance = hit.distance + max(1e-4f, hit.distance * 1e-4f);
                            continue;
                        }
                    }

                    didHit = true;
                    break;
                }
            }
        }

        float surfaceDistance = didHit ? hit.distance : 1e6f;
        float clearDistance = surfaceDistance;
#if MACPOLY_VOLUMES
        // Smoke can block a shadow, but does not end a segment inside glass.
        if (visibilityMode < 2u && smokeIndex < 0 && smokes.info.x > 0u) {
            // Cells show only where the camera looks straight at them. Bounces and shadows read them the quick way.
            SmokeHit event;
            if (bounce == 0u && smokes.info.w != 0u) {
                event = smokeTravel(smokes, smoothDensities, smoothHeats, true, rayOrigin, rayDir, clearDistance, smokeState);
            } else {
                event = smokeTravel(smokes, smokeDensities, smokeHeats, false, rayOrigin, rayDir, clearDistance, smokeState,
                                    smokeAwayShare, smokeOwn);
            }
            if (any(event.glow > 0.0f)) {
                float3 value = throughput * event.glow;
                radiance += ptIndirect(value, bounce == 0u ? 0.0f : indirectLimit, survival);
                if (bounce == 0u) layers.volume += value;
            }
            if (event.index >= 0) {
                smokeIndex = event.index;
                smokeDistance = event.distance;
                smokePlace = rayOrigin + rayDir * event.distance;
                smokeWay = rayDir;
                smokeWeight = throughput;
                clearDistance = event.distance;
            }
        }
#endif
        if (kHasExtendedBSDF && transmissionMask != 0u) {
            // Only score refraction here. Reflection and diffuse are already
            // estimated by the next-event sampler at the previous surface.
            float3 seen[kPTLightGroups];
            if (kLightGroups) { for (uint i = 0u; i < kPTLightGroups; ++i) seen[i] = float3(0.0f); }
            float3 incoming = ptTransmittedRadiance(rayOrigin, rayDir, clearDistance, surfaceDistance, inside,
                                                   lights, lightExtra, params.lightCount, transmissionMask, seen);
            float3 value = throughput * incoming;
            radiance += bounce == 1u ? value : ptIndirect(value, indirectLimit, survival);
            if (kLightGroups) {
                float kept = bounce == 1u ? 1.0f : ptIndirectShare(value, indirectLimit, survival);
                for (uint i = 0u; i < kPTLightGroups; ++i) parts[i] += throughput * seen[i] * kept;
            }
            if (kHasPasses && bounce == 1u) {
                layers.direct += value;
                layers.directTransmission += value;
            }
            transmissionMask = 0u;
            if (bounce >= maxBounces && !clearStep) break;
        }

        // Portal crossings use a separate transparent-ray budget. Replay
        // follows the same redirections before testing the visible surface.
        bool portal = kHasExtendedBSDF && didHit && (materials[submeshes[hitSubmeshIdx].materialIndex].materialFlags & kPTRayPortal) != 0u;
        if (kHasExtendedBSDF && portal && crossings < kPTMaxPortalCrossings) {
            device const PTMaterial& pMat = materials[submeshes[hitSubmeshIdx].materialIndex];
            ++crossings;
            float3 entry = rayOrigin + rayDir * hit.distance;
            rayOrigin = entry * pMat.pbrParams.xyz + pMat.emissiveAndCutoff.xyz;
            if (any(pMat.sheenParams.xyz != float3(0))) starWay = rayDir = pMat.sheenParams.xyz;
            throughput *= pMat.subsurfaceColorAndFactor.xyz;
            continue;
        }

        if (visibilityMode == 3u) {
            // Masks: only counts the samples that see a chosen object or material first. `visibility` starts with how many
            // objects and materials it lists, then holds one bit for each mask. The counts follow 64 words in `visibilityStatus`.
            if (all(localPixel == 0u)) atomic_fetch_add_explicit(visibilityStatus, 1u, memory_order_relaxed);
            if (!didHit || portal) return;
            const uint object = instances[hitInstIdx].flags >> 1u, material = submeshes[hitSubmeshIdx].pad0;
            uint chosen = 0u;
            if (object < visibility[0].x) chosen |= visibility[1u + object].x;
            if (material < visibility[0].y) chosen |= visibility[1u + material].y;
            while (chosen != 0u) {
                atomic_fetch_add_explicit(&visibilityStatus[64u + ctz(chosen) * params.passInfo.y + visibilityIndex], 1u, memory_order_relaxed);
                chosen &= chosen - 1u;
            }
            return;
        }

        if (bounce == 0u && visibilityMode != 0u) {
            if (kHasAudit) {
                // Compare the accepted surface (after cutout / stochastic alpha)
                // for each sample, including fully transparent pixels.
                const uint mask = 1u << (sample & 31u);
                if (verifying) {
                    const bool expected = (visibility[visibilityIndex].y & mask) != 0u;
                    if (didHit != expected)
                        ptVisibilityFault(visibilityStatus, didHit ? 2u : 3u, gid, sample);
                    return;
                }
                if (sample != pending.x)
                    ptVisibilityFault(visibilityStatus, 4u, gid, sample);
                if ((sample & 31u) == 0u) pending.y = 0u;
                pending = uint2(sample + 1u, pending.y | (didHit ? mask : 0u));
            }
        }

#if MACPOLY_VOLUMES
        // A volume needs no surface, so this comes before the ray counts as a miss.
#define PT_SCATTER_IN_SMOKE { \
            float limit = bounce == 0u ? 0.0f : indirectLimit; \
            throughput = smokeWeight * smokes.volumes[smokeIndex].color.rgb; \
            if (bounce <= 2u && params.fogColorAndDensity.w > 1e-6f) { \
                float haze = ptComputeHeightFogFactor(smokePlace - smokeWay * smokeDistance, smokeWay, smokeDistance, \
                                                      params.fogColorAndDensity, params.fogHeightParams); \
                float3 value = smokeWeight * params.fogColorAndDensity.rgb * haze; \
                radiance += ptIndirect(value, limit, survival); \
                if (bounce == 0u) layers.volume += value; \
                throughput *= 1.0f - haze; \
            } \
            if (limit > 0.0f && bounce >= 2u) { \
                float peak = max(throughput.x, max(throughput.y, throughput.z)); \
                survival = min(survival, sqrt(survival * peak * rouletteEta)); \
            } \
            float3 seen[kPTLightGroups]; \
            if (kLightGroups) { for (uint i = 0u; i < kPTLightGroups; ++i) seen[i] = float3(0.0f); } \
            float3 lit = throughput * ptLightSmoke(smokes, smokeDensities, uint(smokeIndex), smokePlace, smokeWay, units, nearRay, params, tlas, \
                vertices, indices, submeshes, instances, materials, lights, lightExtra, coordinates, tiles, baseColorArray, metallicRoughnessArray, texSampler, smokeState, seen); \
            radiance += ptIndirect(lit, limit, survival); \
            if (kLightGroups) { \
                float kept = ptIndirectShare(lit, limit, survival); \
                for (uint i = 0u; i < kPTLightGroups; ++i) parts[i] += throughput * seen[i] * kept; \
            } \
            if (bounce == 0u) layers.volume += lit; \
            float peak = max(throughput.r, max(throughput.g, throughput.b)) * rouletteEta; \
            if (peak <= 1e-5f) break; \
            if (bounce >= (calibrated ? 2u : 3u)) { \
                float chance = clamp(calibrated ? sqrt(peak) : peak, 0.05f, 0.95f); \
                if (smokeRandom(smokeState) > chance) break; \
                throughput /= chance; \
                if (indirectLimit > 0.0f) survival = min(1.0f, survival / chance); \
            } \
            if (calibrated) minAlpha = max(minAlpha, 0.4f); \
            float2 turn = float2(smokeRandom(smokeState), smokeRandom(smokeState)); \
            rayDir = smokeTurn(smokeWay, smokes.volumes[smokeIndex].hot.w, turn); \
            rayOrigin = smokePlace; \
            starWay = float3(0.0f); \
            smokeOwn = smokeIndex; \
            smokeIndex = -1; \
            clearStep = false; \
            ++bounce; \
            continue; \
        }
        if (smokeIndex >= 0 && (bounce > 0u || !didHit || portal)) PT_SCATTER_IN_SMOKE
#endif
        if (kHasExtendedBSDF && portal) break; // crossing budget exhausted, opaque black
        if (!didHit) {
            if (bounce == 0u) {
                if (transparentBg) {
                    alpha = crossings == 0u ? 0.f : 1.f - dot(throughput,float3(1.f/3.f));
                    primaryAlbedo = float3(0.0f);
                } else {
                    float3 sky = hdriVisible
                        ? sample_hdri_equirect(hdriTex, hdriSampler, rayDir, hdriRot) + (kHasEnvEffects ? ptNightStars(rayDir, true, params) : float3(0.0f))
                        : params.backgroundAndAlpha.rgb;
                    if (kHasEnvEffects && params.fogColorAndDensity.w > 1e-6f) {
                        float skyFog = ptComputeHeightFogFactor(rayOrigin, rayDir, 60.0f, params.fogColorAndDensity, params.fogHeightParams);
                        sky = mix(sky, params.fogColorAndDensity.rgb, skyFog);
                        const float3 beams = throughput * ptSunbeams(rayOrigin, rayDir, 60.0f, skyFog, units, nearRay, rng, params, tlas, vertices, indices, submeshes,
                                        instances, materials, lights, lightExtra, coordinates, tiles, baseColorArray, metallicRoughnessArray, texSampler);
                        radiance += beams;
                        if (kHasPasses) layers.volume += beams;
                    }
                    radiance += throughput * sky;
                    if (kHasPasses) layers.emission += throughput * sky;
                    primaryAlbedo = saturate(sky);
                }
                primaryNormal = float4(0.0f, 0.0f, 0.0f, 0.0f);
                primaryDepth = 0.0f;
            } else {
                // On matte surfaces the sky is as strong as the scene says, as in the live view. Mirrors and glass show the sky that is seen.
                float envScale = units ? ambientIntensity : max(ambientIntensity, hdriVisible ? 1.0f : 0.25f);
                const float matteScale = ambientIntensity * (1.0f + params.nightSky.x);
                if (calibrated || params.nightSky.x > 0.0f) envScale = mix(envScale, calibrated ? matteScale : max(envScale, matteScale), matte);
                float3 envCol = sample_hdri_equirect(hdriTex, hdriSampler, rayDir, hdriRot);
                if (kHasEnvEffects && any(starWay != float3(0.0f))) envCol += min(ptNightStars(starWay, false, params), 1.0f);
                envCol *= envScale;
                if (kHasEnvEffects && bounce <= 2u && params.fogColorAndDensity.w > 1e-6f) {
                    float skyFog = ptComputeHeightFogFactor(rayOrigin, rayDir, 60.0f, params.fogColorAndDensity, params.fogHeightParams);
                    envCol = mix(envCol, params.fogColorAndDensity.rgb, skyFog);
                }
                radiance += ptIndirect(throughput * envCol, indirectLimit, survival);
            }
            break;
        }

        travelled += hit.distance;

        device const PTInstanceMeta& inst = instances[hitInstIdx];
        PTSubmeshMeta sm = submeshes[hitSubmeshIdx];
        device const PTMaterial& mat = materials[sm.materialIndex];

        // Fetch hit triangle vertices and interpolate attributes
        uint triBase = sm.indexOffset + hit.primitive_id * 3u;
        uint i0 = indices[triBase + 0u];
        uint i1 = indices[triBase + 1u];
        uint i2 = indices[triBase + 2u];

        PTVertex v0 = vertices[sm.vertexOffset + i0];
        PTVertex v1 = vertices[sm.vertexOffset + i1];
        PTVertex v2 = vertices[sm.vertexOffset + i2];

        float2 bary = hit.triangle_barycentric_coord;
        float fiberRadius = 0.0f;
        float w0 = max(0.0f, 1.0f - bary.x - bary.y);
        float w1 = bary.x;
        float w2 = bary.y;

        float3 localPos = v0.positionAndU.xyz * w0 + v1.positionAndU.xyz * w1 + v2.positionAndU.xyz * w2;
        float3 localN   = v0.normalAndV.xyz   * w0 + v1.normalAndV.xyz   * w1 + v2.normalAndV.xyz   * w2;
        float3 worldP = (inst.modelMatrix * float4(localPos, 1.0f)).xyz;

        // A triangle cross product is measured in square meters. The unit-vector
        // cutoff in ptSafeNormalize would turn every triangle below 0.5 mm²
        // upward. Subtract locally to retain precision, then normalize at unit scale.
        float3 edgeA = (inst.modelMatrix * float4(v1.positionAndU.xyz - v0.positionAndU.xyz, 0.0f)).xyz;
        float3 edgeB = (inst.modelMatrix * float4(v2.positionAndU.xyz - v0.positionAndU.xyz, 0.0f)).xyz;
        if (ptIsCurve(sm)) {
            fiberRadius = mix(v0.positionAndU.w, v1.positionAndU.w, bary.x);
            v0.positionAndU.w = v1.positionAndU.w = v2.positionAndU.w = 0.5f;
            ptCurveFrame(inst.modelMatrix, float3x3(inst.normalMatrixCol0.xyz, inst.normalMatrixCol1.xyz, inst.normalMatrixCol2.xyz),
                         v0, v1, bary.x, rayOrigin + rayDir * hit.distance, worldP, localPos, localN, edgeA, edgeB);
        }
        float3 face = cross(edgeA, edgeB);
        float major = max(max(abs(face.x), abs(face.y)), abs(face.z));
        float3 geomN = ptSafeNormalize(face / max(major, 1e-30f), float3(0.0f, 1.0f, 0.0f));
        if ((inst.flags & kPTInstFlagNegativeScale) != 0u) {
            geomN = -geomN;
        }

        float3x3 normalMat = float3x3(
            inst.normalMatrixCol0.xyz,
            inst.normalMatrixCol1.xyz,
            inst.normalMatrixCol2.xyz
        );
        float3 smoothN = ptSafeNormalize(normalMat * localN, geomN);
        const float2 header = mat.maps.drawn.w != 0u ? coordinates[mat.maps.drawn.w - 1u] : float2(0.0f);
        const uint2 soft = mat.maps.drawn.w != 0u ? uint2(coordinates[as_type<uint>(header.x) + i0]) : uint2(0u);
        if (soft.y != 0u) {
            smoothN = softEdges(smoothN, localPos, float3(length(inst.modelMatrix[0].xyz), length(inst.modelMatrix[1].xyz), length(inst.modelMatrix[2].xyz)),
                                normalMat, soft.x, soft.y, header.y, 0.0f, tiles);
        }

        bool frontFace = (dot(rayDir, geomN) < 0.0f);
        float3 Ng = frontFace ? geomN : -geomN;
        float3 N = (dot(smoothN, Ng) >= 0.0f) ? smoothN : -smoothN;
        float3 V = -rayDir;
        if (dot(N, V) < 1e-4f && (!calibrated || (kHasExtendedBSDF && mat.coatTransParams.z > 0.0f))) {
            N = Ng;
        }

        const bool sized = kHasRealSize && mat.maps.closure.w > 0.0f;
        const CopyLook own = ptCopyLook(inst, mat.maps.drawn.z);
        const float2 slide = sized ? float2(0.0f) : own.slide.xy;
        RealSurface real;
        RealCover cover = { float4(0.0f, 0.0f, 0.0f, 1.0f), float3(0.0f) };
        bool covered = false;
        if (sized) {
            float3x3 model = float3x3(inst.modelMatrix[0].xyz, inst.modelMatrix[1].xyz, inst.modelMatrix[2].xyz);
            float3 scale = max(float3(length(model[0]), length(model[1]), length(model[2])), 1e-9f);
            float3x3 axes = float3x3(model[0] / scale.x, model[1] / scale.y, model[2] / scale.z);
            // Several samples share a pixel, so each may look a little closer.
            float seen = isOrtho ? 0.7f * ptPixelStep(params) : 0.7f * ptPixelStep(params) * travelled;
            if (bounce > 0u) seen += 0.02f * hit.distance;
            float3 sideways = ptSafeNormalize(cross(Ng, V), axes[0]) * seen;
            float3 away = cross(Ng, sideways) / max(abs(dot(Ng, V)), 0.125f);
            float2 uvA = ptInterpolateHitUV(mat.maps.base, coordinates, sm, hit.primitive_id, bary, vertices, indices);
            float2 e1 = float2(v1.positionAndU.w, v1.normalAndV.w) - float2(v0.positionAndU.w, v0.normalAndV.w);
            float2 e2 = float2(v2.positionAndU.w, v2.normalAndV.w) - float2(v0.positionAndU.w, v0.normalAndV.w);
            float det = e1.x * e2.y - e1.y * e2.x;
            float turn = abs(det) > 1e-12f ? 1.0f / det : 0.0f;
            float dense = seen * sqrt(abs(det) / max(length(cross(edgeA, edgeB)), 1e-12f));
            const RealSize size = realSize(mat.maps.closure, tiles);
            real = realSurface(size, mat.maps, baseColorArray, metallicRoughnessArray, normalArray,
                               localPos * scale + own.slide * (kCopySlide * size.meters), transpose(axes) * sideways, transpose(axes) * away,
                               normalize(transpose(axes) * N), axes, scale,
                               uvA + own.slide.xy * (kCopySlide * size.meters / max(size.unwrapped, 1e-6f)), float2(dense, 0.0f), float2(0.0f, dense),
                               ptSafeNormalize((edgeA * e2.y - edgeB * e1.y) * turn, axes[0]),
                               ptSafeNormalize((edgeB * e1.x - edgeA * e2.x) * turn, axes[1]),
                               min(rngNextFloat(rng), 0.999999f));
            covered = (size.flags & kRealCovered) != 0u;
            if (covered) {
                cover.tint = sampleSurfaceMap(emissiveArray, texSampler,
                    ptInterpolateHitUV(mat.maps.emission, coordinates, sm, hit.primitive_id, bary, vertices, indices), mat.maps.emission, tiles);
                cover.film = sampleSurfaceMap(occlusionArray, texSampler,
                    ptInterpolateHitUV(mat.maps.occlusion, coordinates, sm, hit.primitive_id, bary, vertices, indices), mat.maps.occlusion, tiles).rgb;
                realCoverRelief(real, cover);
            }
            float nScale = max(mat.pbrParams.w, 0.0f);
            if (kHasExtendedBSDF && mat.maps.skin.x > 0.0f) nScale *= abs(mat.maps.skin.w) - 1.0f;
            float3 mappedN = realNormal(real, N, nScale);
            if (dot(mappedN, Ng) > 0.0f && dot(mappedN, V) > 1e-4f) {
                N = mappedN;
            }
        }

        // V1.8 Analytical triangle UV tangent frame + tangent-space normal map perturbation
        if (!sized && mat.normalTexIndex >= 0) {
            float2 uv0 = mapUV(mat.maps.normal, i0, float2(v0.positionAndU.w, v0.normalAndV.w), coordinates);
            float2 uv1 = mapUV(mat.maps.normal, i1, float2(v1.positionAndU.w, v1.normalAndV.w), coordinates);
            float2 uv2 = mapUV(mat.maps.normal, i2, float2(v2.positionAndU.w, v2.normalAndV.w), coordinates);
            float3 dp1 = edgeA;
            float3 dp2 = edgeB;
            float2 duv1 = uv1 - uv0;
            float2 duv2 = uv2 - uv0;
            float det = duv1.x * duv2.y - duv1.y * duv2.x;
            float3 triT, triB;
            if (abs(det) > 1e-8f) {
                float invDet = 1.0f / det;
                float3 rawT = (dp1 * duv2.y - dp2 * duv1.y) * invDet;
                float3 rawB = (dp2 * duv1.x - dp1 * duv2.x) * invDet;
                triT = ptSafeNormalize(rawT - N * dot(rawT, N), float3(1.0f, 0.0f, 0.0f));
                float handedness = (dot(cross(N, triT), rawB) < 0.0f) ? -1.0f : 1.0f;
                triB = cross(N, triT) * handedness;
            } else {
                ptMakeOrthoBasis(N, triT, triB);
            }
            float3 nSample = sampleSurfaceMap(normalArray, texSampler,
                slide + ptInterpolateHitUV(mat.maps.normal, coordinates, sm, hit.primitive_id, bary, vertices, indices), mat.maps.normal, tiles).xyz;
            float nScale = max(mat.pbrParams.w, 0.0f);
            if (kHasExtendedBSDF && mat.maps.skin.x > 0.0f) nScale *= abs(mat.maps.skin.w) - 1.0f;
            float3 nTS = float3((nSample.xy * 2.0f - 1.0f) * nScale, nSample.z * 2.0f - 1.0f);
            nTS = ptSafeNormalize(nTS, float3(0.0f, 0.0f, 1.0f));
            float3 mappedN = ptSafeNormalize(triT * nTS.x + triB * nTS.y + N * nTS.z, N);
            if (dot(mappedN, Ng) > 0.0f && dot(mappedN, V) > 1e-4f) {
                N = mappedN;
            }
        }

        float4 texSample = sized ? real.color : (mat.baseColorTexIndex >= 0)
            ? sampleSurfaceMap(baseColorArray, texSampler,
                slide + ptInterpolateHitUV(mat.maps.base, coordinates, sm, hit.primitive_id, bary, vertices, indices), mat.maps.base, tiles)
            : float4(1.0f);
        float3 baseColor = saturate(hitBaseColor.rgb * texSample.rgb);
        if (mat.edgeTint.w > 0.0f) {
            float x = 1.0f - saturate(abs(dot(N, V)));
            baseColor = mix(baseColor, mat.edgeTint.rgb, x*x*x*x*x);
        }
        // Painted shade holds back light from the surroundings and from other surfaces, never the sun, lamps or the surface's own glow.
        float surroundings = 1.0f;
        if (!covered && sized && (realSize(mat.maps.closure, tiles).flags & kRealPackedAO) != 0u) {
            surroundings = mix(1.0f, real.packed.r, saturate(mat.pbrParams.z));
        } else if (!covered && (mat.maps.occlusion.z > 0u || mat.maps.occlusion.w != 0xffffffffu)) {
            float2 aoUV = slide + ptInterpolateHitUV(mat.maps.occlusion, coordinates, sm, hit.primitive_id, bary, vertices, indices);
            float ao = sampleSurfaceMap(occlusionArray, texSampler, aoUV, mat.maps.occlusion, tiles).r;
            surroundings = mix(1.0f, ao, saturate(mat.pbrParams.z));
        }
        float3 emissiveTex = (mat.emissiveTexIndex >= 0)
            ? sampleSurfaceMap(emissiveArray, texSampler,
                slide + ptInterpolateHitUV(mat.maps.emission, coordinates, sm, hit.primitive_id, bary, vertices, indices), mat.maps.emission, tiles).rgb
            : float3(1.0f);
        float3 emissive = max(mat.emissiveAndCutoff.rgb * emissiveTex, float3(0.0f));
        float skinMask = 1.0f;
        float metallic = saturate(mat.pbrParams.x);
        float roughness = clamp(mat.pbrParams.y, 0.02f, 1.0f);
        if (sized) {
            roughness = clamp(realRoughness(real, roughness * real.packed.g, max(mat.pbrParams.w, 0.0f)), 0.02f, 1.0f);
            metallic = saturate(metallic * real.packed.b);
            skinMask = real.packed.r;
            realCoverLook(cover, baseColor, roughness, metallic);
            baseColor = saturate(baseColor);
            roughness = max(roughness, 0.02f);
        } else if (mat.metallicRoughnessTexIndex >= 0) {
            float4 mrSample = sampleSurfaceMap(metallicRoughnessArray, texSampler,
                slide + ptInterpolateHitUV(mat.maps.combined, coordinates, sm, hit.primitive_id, bary, vertices, indices), mat.maps.combined, tiles);
            roughness = clamp(roughness * mrSample.g, 0.02f, 1.0f);
            metallic = saturate(metallic * mrSample.b);
            skinMask = mrSample.r;
        }
        roughness = clamp(roughness * own.roughness, 0.02f, 1.0f);
        float clearcoat = kHasExtendedBSDF ? saturate(mat.coatTransParams.x) : 0.0f;
        float clearcoatRoughness = kHasExtendedBSDF ? clamp(mat.coatTransParams.y, 0.02f, 1.0f) : 0.02f;
        float transmission = kHasExtendedBSDF ? (saturate(mat.coatTransParams.z) * (1.0f - metallic) * (1.0f - cover.film.b)) : 0.0f;
        float ior = max(mat.coatTransParams.w, 1.01f);
        float3 sheenColor = kHasExtendedBSDF ? max(mat.sheenParams.rgb, float3(0.0f)) : float3(0.0f);
        float sheenRoughness = kHasExtendedBSDF ? clamp(mat.sheenParams.w, calibrated ? 0.2f : 0.05f, 1.0f) : 0.5f;
        float iridFactor = kHasExtendedBSDF ? saturate(mat.iridescenceFactor) : 0.0f;
        float iridThicknessNM = kHasExtendedBSDF ? clamp(mat.iridescenceThicknessNM, 100.0f, 1200.0f) : 420.0f;
        float sssFactor = kHasExtendedBSDF ? (saturate(mat.subsurfaceColorAndFactor.w) * (1.0f - metallic) * (1.0f - transmission)) : 0.0f;
        float skinAmount = 0.0f;
        if (kHasExtendedBSDF && mat.maps.skin.x > 0.0f) {
            if (bounce == 0u && frontFace) skinAmount = sssFactor * (mat.maps.skin.w < 0.0f ? skinMask : 1.0f);
            sssFactor = 0.0f;
        }
        float3 sssColor = kHasExtendedBSDF ? max(mat.subsurfaceColorAndFactor.rgb, float3(0.02f)) : float3(0.02f);

        if (kHasPatterns) {
            uint ptPatternCode = (mat.materialFlags >> 8u) & 0xFFu;
            if (ptPatternCode != 0u) {
                float ptPatternScale = float(mat.materialFlags >> 16u) * 0.01f;
                float3 objScale = float3(
                    length(inst.modelMatrix[0].xyz),
                    length(inst.modelMatrix[1].xyz),
                    length(inst.modelMatrix[2].xyz)
                );
                float3 metricPos = localPos * objScale + own.slide * (kCopySlide / max(ptPatternScale, 0.01f));
                emissive += ptApplyProceduralSurfacePattern(ptPatternCode, ptPatternScale, metricPos, baseColor, roughness);
                N = ptApplyProceduralSurfaceBump(ptPatternCode, ptPatternScale, metricPos, inst.modelMatrix, N, Ng, V);
            }
        }

        if (kWetGround && transmission < 0.5f && mat.maps.drawn.x == 0u) {
            // Rain gets here if nothing stands in its way. A little chance in the direction gives a roof a soft edge.
            if (smoothN.y > 0.3f && Ng.y > 0.0f) {
                float2 sway = float2(rngNextFloat(rng), rngNextFloat(rng)) - 0.5f;
                ray above;
                above.origin = worldP + Ng * max(1e-3f, hit.distance * 1e-4f);
                above.direction = normalize(float3(weatherCover.shear.x + 0.07f * sway.x, 1.0f, weatherCover.shear.y + 0.07f * sway.y));
                above.min_distance = max(nearRay, 0.02f * weatherCover.look.w);
                above.max_distance = 1e5f;
                const float open = shadowInter.intersect(above, tlas, 0xFFu).type == intersection_type::none ? 1.0f : 0.0f;
                wetSurface(weatherCover, open, worldP, smoothN, N, baseColor, roughness, metallic);
                if (dot(N, V) < 1e-4f) N = Ng;
            }
        }

        if (calibrated && transmission == 0.0f) N = ptAdjustedGlossNormal(N,V,Ng);

        // Keep the surface normal and depth at the first hit. For portrait
        // denoising only, a clear transmitted sample can resolve the texture
        // directly below it. Reflection and sky samples keep their own guide.
        if (params.sampling.w != 0u) {
            if (bounce == 0u) throughClear = transmission >= 0.99f && roughness <= 0.12f;
            if (bounce == 1u && throughClear && primaryLobe == 2u && transmission == 0.0f)
                primaryAlbedo *= saturate(baseColor);
        }

        // Primary hit AOV recording
        if (bounce == 0u) {
            primaryAlbedo = max(baseColor, saturate(emissive));
            primaryNormal = float4(N, 1.0f);
            primaryDepth = hit.distance;
            if (kHasPasses && record) {
                layers.position = worldP + params.cameraWorld.xyz;
                layers.materialID = sm.pad0;
                layers.objectID = inst.flags >> 1u;
                if (params.passInfo.x > 12u) {
                    float2 hitUV = float2(v0.positionAndU.w,v0.normalAndV.w)*w0
                                 + float2(v1.positionAndU.w,v1.normalAndV.w)*w1
                                 + float2(v2.positionAndU.w,v2.normalAndV.w)*w2;
                    ptShaderPasses(passes,shaderCode,params,gid,curSample,true,sm.pad0,groupStart,baseColor,emissive,
                                   metallic,roughness,hitUV,layers.position,N);
                    wroteShaderPasses = true;
                }
                float4 now = params.viewProjMatrix * float4(worldP, 1);
                float4 later = params.nextViewProjMatrix * float4(worldP, 1);
                if (abs(now.w) > 1e-6f && abs(later.w) > 1e-6f) {
                    layers.motion = (later.xy / later.w - now.xy / now.w)
                        * float2(params.tileInfo.zw) * float2(0.5f, -0.5f);
                }
            }
        }

#if MACPOLY_VOLUMES
        if (smokeIndex >= 0) PT_SCATTER_IN_SMOKE

#endif
        // Beer-Lambert absorption when traveling inside a transmissive dielectric or SSS medium.
        // Behind the back of an open surface lies only air, even if the camera looks at it from there.
        const bool traveledInside = kHasExtendedBSDF && !frontFace && (mat.materialFlags & kPTOpenSurface) == 0u;
        const float tintDepth = kHasExtendedBSDF ? as_type<float>(mat.maps.pointColor.y) : 0.0f;
        if (kHasExtendedBSDF) {
            if (any(inside > 0.0f)) {
                throughput *= exp(-inside * max(hit.distance, 0.0f));
            } else if (!calibrated && traveledInside && transmission > 1e-3f && tintDepth <= 0.0f) {
                float3 sigmaA = -log(max(baseColor, float3(0.02f))) * 0.45f;
                throughput *= exp(-sigmaA * max(hit.distance, 0.0f));
            } else if (traveledInside && within && sssFactor > 1e-3f) {
                float3 sigmaS = -log(max(sssColor, float3(0.03f))) * (2.2f / max(sssFactor, 0.18f));
                throughput *= exp(-sigmaS * max(hit.distance, 0.0f));
            }
        }

        // V2.9 Physically-Based Analytical Exponential Height Fog & Aerial Perspective
        float limit = bounce == 0u ? 0.0f : indirectLimit;
        if (kHasEnvEffects && bounce <= 2u && params.fogColorAndDensity.w > 1e-6f) {
            float hitFog = ptComputeHeightFogFactor(rayOrigin, rayDir, hit.distance, params.fogColorAndDensity, params.fogHeightParams);
            if (hitFog > 1e-5f) {
                radiance += ptIndirect(throughput * params.fogColorAndDensity.rgb * hitFog, limit, survival);
                if (bounce == 0u) {
                    const float3 beams = throughput * ptSunbeams(rayOrigin, rayDir, hit.distance, hitFog, units, nearRay, rng, params, tlas, vertices, indices, submeshes,
                                instances, materials, lights, lightExtra, coordinates, tiles, baseColorArray, metallicRoughnessArray, texSampler);
                    radiance += beams;
                    if (kHasPasses) layers.volume += throughput * params.fogColorAndDensity.rgb * hitFog + beams;
                }
                throughput *= (1.0f - hitFog);
            }
        }

        // Drawn as in a hand-drawn film. The path ends here, because such a surface takes no light from others.
        if (kHasDrawn && mat.maps.drawn.x != 0u) {
            const AnimeLook look = animeLook(mat.maps.drawn.x, tiles);
            const int key = animeKey(lights, params.lightCount);
            float3 scale = max(float3(length(inst.modelMatrix[0].xyz), length(inst.modelMatrix[1].xyz), length(inst.modelMatrix[2].xyz)), 1e-9f);
            float3 n = animeNormal(look, N, localPos, normalMat);
            const float paintedShade = (mat.materialFlags & (kPTMatFlagAlphaMask | kPTBlend)) == 0u
                ? ptPointColor(mat.maps.pointColor, coordinates, sm, hit.primitive_id, hit.triangle_barycentric_coord, indices).a : 1.0f;
            float cast = 1.0f;
            if (look.tones > 1u && look.received > 0.0f && key >= 0 && lights[key].positionAndKind.w < 0.5f && lights[key].spotParams.z > 0.5f) {
                ray test;
                test.direction = animeToLight(lights, key, worldP, V);
                test.origin = worldP + Ng * max(1e-3f, hit.distance * 1e-4f);
                test.min_distance = max(nearRay, animeReach(look, scale));
                test.max_distance = 1e5f;
                cast = shadowInter.intersect(test, tlas, 0xFFu).type == intersection_type::none ? 1.0f : 0.0f;
            }
            float bend = 0.0f;
            if (look.rim > 0.0f) {
                const float3 a = v0.positionAndU.xyz, b = v1.positionAndU.xyz, c = v2.positionAndU.xyz;
                const float3 na = v0.normalAndV.xyz, nb = v1.normalAndV.xyz, nc = v2.normalAndV.xyz;
                bend = max(animeBend(look, length(nb - na), length(b - a)), max(animeBend(look, length(nc - nb), length(c - b)), animeBend(look, length(na - nc), length(a - c))));
                const uint facets = mat.maps.pointColor.w;
                if (facets != 0xffffffffu) bend = max(bend, coordinates[facets + i0].x * w0 + coordinates[facets + i1].x * w1 + coordinates[facets + i2].x * w2);
            }
            float3 color = emissive + animeSurface(look, baseColor, n, N, V, worldP, localPos * scale,
                (isOrtho ? 1.0f : travelled) * ptPixelStep(params) / sqrt(max(abs(dot(Ng, V)), 0.01f)), 0.0f, bend, lights, params.lightCount, key, PTLinked{lightExtra, sm.lightMask}, cast, paintedShade);
            // Behind glass and in a mirror the lines are found here, because the picture that the others come from is flat. A few rays
            // around this one tell whether an edge is closer than the width of a line, which lies on the surface in front.
            if (bounce > 0u && clearView && look.line > 0.0f && hit.distance > 1e-4f) {
                float pixels = 2.0f * look.line * max(0.95f * float(params.tileInfo.w) / 1080.0f, 0.55f);
                if (look.illustrated) pixels *= mix(1.18f, 0.53f, smoothstep(-0.45f, 0.90f, N.y));
                float wide = pixels * ptPixelStep(params) * (isOrtho ? 1.0f : travelled), most = 0.0f;
                float3 side, up;
                ptMakeOrthoBasis(rayDir, side, up);
                // One ring at the full width finds outlines, a smaller one the thinner lines inside. All samples of a pixel agree that way.
                const float turn = rngNextFloat(rng), thin = max(look.inner, 0.05f);
                for (uint k = 0u; k < 12u && wide > 0.0f && most < 0.999f; ++k) {
                    const bool outer = k < 8u;
                    float around = (float(k) + turn) * (outer ? 0.7853982f : 1.5707963f), far = outer ? 1.0f : thin;
                    ray probe;
                    probe.origin = rayOrigin;
                    probe.direction = normalize(worldP + (side * cos(around) + up * sin(around)) * far * wide - rayOrigin);
                    probe.min_distance = nearRay;
                    probe.max_distance = 1e6f;
                    intersector<triangle_data, curve_data, instancing>::result_type near = ptSurfaceHit(inter.intersect(probe, tlas, 0xFFu));
                    float weight = 1.0f;
                    if (near.type == intersection_type::triangle) {
                        PTInstanceMeta other = instances[near.instance_id];
                        PTSubmeshMeta part = submeshes[other.submeshBaseIndex + min(near.geometry_id, max(other.submeshCount, 1u) - 1u)];
                        // Where this surface would go on if it were flat.
                        float slope = dot(probe.direction, Ng);
                        float flat = abs(slope) > 0.08f ? dot(worldP - rayOrigin, Ng) / slope : near.distance;
                        float gap = abs(near.distance - flat) / max(isOrtho ? hit.distance : travelled, 1e-4f);
                        const uint its = materials[part.materialIndex].maps.drawn.x;
                        if (near.distance < min(flat, hit.distance) && (its == 0u || gap > 0.004f)) continue;
                        weight = mix(look.inner * smoothstep(0.0007f, 0.004f, gap), 1.0f, smoothstep(0.012f, 0.045f, gap));
                        if (part.materialIndex != sm.materialIndex) {
                            const bool agreed = look.borders && (its == 0u || animeLook(its, tiles).borders);
                            if (its != 0u && gap < 0.004f && animeLook(its, tiles).line <= 0.0f) weight = 0.0f;
                            else if (agreed) weight = max(weight, look.inner * 0.85f);
                        }
                    }
                    if (weight >= far * 0.8f) most = max(most, weight);
                }
                if (most > 0.0f) color = animeStroke(look, color, most);
            }
            // Lines and film curve of what the camera sees directly follow later. Seen through glass or in a mirror, it keeps its picked color here.
            if (bounce > 0u && clearView && params.film.y >= 0.0f) color = beforeToneMap(color * params.film.x, uint(params.film.y)) / max(params.film.x, 1e-6f);
            radiance += ptIndirect(throughput * color, limit, survival);
            if (bounce == 0u) {
                layers.emission += throughput * color;
                primaryAlbedo = saturate(color);
            }
            break;
        }

        float3 T, B;
        ptMakeOrthoBasis(N, T, B);
        float3 fiberAxis = T;
        if (kHasExtendedBSDF) {
            if (mat.maps.closure.x > 0 || mat.maps.closure.z > 0) {
                float3 direction = sized ? real.across : edgeA;
                T = ptSafeNormalize(direction - N * dot(N, direction), T);
                B = cross(N, T);
            }
            if (mat.maps.closure.y > 0) {
                float transmittance = exp(-mat.maps.closure.y / max(0.05f, abs(dot(N, V))));
                radiance += ptIndirect(throughput * baseColor * (1.0f - transmittance), limit, survival);
                if (kHasPasses && bounce == 0u) layers.volume += throughput * baseColor * (1.0f - transmittance);
                throughput *= transmittance;
            }
            if (mat.maps.closure.z > 0.0f) {
                fiberAxis = ptFiberAxis(v0, v1, v2, edgeA, edgeB, N, T);
                if (ptIsCurve(sm)) fiberAxis = ptSafeNormalize(edgeB, T);
            }
        }
        // Emissive contribution
        if (any(emissive > float3(0.0f))) {
            radiance += ptIndirect(throughput * emissive, limit, survival);
            if (kHasPasses && bounce == 0u) layers.emission += throughput * emissive;
        }

        // Next Event Estimation (NEE): Direct Lighting + Hardware Shadow Rays
        float4 energy = float4(1.0f);
        if (calibrated) {
            // Use the width actually sampled for both GGX and its energy loss.
            roughness = max(roughness, sqrt(minAlpha));
            energy = ptSurfaceEnergy(dot(V,N), roughness, ior, baseColor, metallic);
        }
        if (limit > 0.0f && bounce >= 2u) {
            // Match the effective survival probability of a path terminated
            // before this vertex's light samples. Ignore reversible eta².
            float peak = max(throughput.x, max(throughput.y, throughput.z));
            survival = min(survival, sqrt(survival * peak * rouletteEta));
        }
        float3 magnitude = abs(worldP);
        float scale = max(max(magnitude.x,magnitude.y),max(magnitude.z,hit.distance));
        float offset = calibrated ? max(nearRay, scale * 1e-6f) : max(1e-3f, hit.distance * 1e-4f);
        float insideOffset = calibrated ? offset : max(1.5e-3f, hit.distance * 1.5e-4f);
        float3 shadowOrigin = worldP + Ng * offset;
        // An open surface, such as a leaf, has air on both sides, so lamps and a clear coat show on its back as well.
        const bool outside = frontFace || ((mat.materialFlags & kPTOpenSurface) != 0u && transmission == 0.0f);
        bool allowNEE = outside && (calibrated || transmission < 0.99f || clearcoat > 1e-3f || roughness > 0.08f);
        if (allowNEE && params.lightCount > 0u) {
            PTLightChoice choice;
            if (kShapedLights) choice = ptChooseLights(lightExtra, lights, params.lightCount, sm.lightMask, units, worldP, N, bounce == 0u ? 8u : 4u,
                                                     params.lightCount > lightExtra[3] ? rngNextFloat(rng) : 0.0f);
            uint rounds = kShapedLights && choice.some ? choice.count : params.lightCount;
            // A rare light choice and a uniform panel draw can both put ordinary
            // reflections above the indirect clamp. Keep the selected lights and
            // pair each panel draw with a visible-normal draw on glossy surfaces.
            bool clampedGloss = ptClampedGloss(calibrated, limit, roughness, transmission, params.hasAlphaMask);
            bool singleIndirect = !clampedGloss && (bounce >= 1u) && !clearView && (rounds > 1u) && (rounds <= 16u) && params.sampling.z == 0u;
            uint chosenRound = 0u;
            float indirectLightWeight = 1.0f;
            if (singleIndirect) {
                float wArr[16];
                float totalW = 0.0f;
                for (uint n = 0u; n < rounds; ++n) {
                    wArr[n] = 0.0f;
                    const uint li = kShapedLights && choice.some ? choice.light[n] : n;
                    if (kShapedLights ? !ptReceives(lightExtra, sm.lightMask, li) : (sm.lightMask & (1u << li)) == 0u) continue;
                    PTLightUniform l = lights[li];
                    float pwr = l.colorAndIntensity.w;
                    if (pwr <= 0.0f) continue;
                    uint k = uint(l.positionAndKind.w + 0.5f);
                    if (units) pwr = radiantIntensity(k, pwr, l.spotParams.xy);
                    float w = ptLuminance(l.colorAndIntensity.rgb) * pwr;
                    if (kShapedLights && choice.some) w *= choice.share[n];
                    if (k == 0u) {
                        float nl = dot(N, ptSafeNormalize(-l.directionAndRange.xyz, float3(0.0f, 1.0f, 0.0f)));
                        w *= max((nl > 1e-4f) ? nl : (sssFactor > 1e-3f ? 0.15f : 0.0f), kPTUnseenLamp);
                    } else {
                        float3 toL = l.positionAndKind.xyz - worldP;
                        float d2 = max(dot(toL, toL), 1e-3f);
                        float invD = rsqrt(d2);
                        float3 dirL = toL * invD;
                        float nl = dot(N, dirL);
                        float facing = max((nl > 1e-4f) ? nl : (sssFactor > 1e-3f ? 0.15f : 0.0f), kPTUnseenLamp);
                        if (k == 3u) {
                            float areaW = max(l.spotParams.x, 1e-3f);
                            float areaH = max(l.spotParams.y, 1e-3f);
                            float cosL = max(dot(-dirL, ptSafeNormalize(l.directionAndRange.xyz, float3(0.0f, -1.0f, 0.0f))), 0.05f);
                            w *= (areaW * areaH * cosL) / max(d2, 0.25f * areaW * areaH);
                            facing = max(facing, 0.08f);
                        } else {
                            w /= d2;
                        }
                        w *= facing;
                    }
                    if (w > 0.0f) {
                        wArr[n] = w;
                        totalW += w;
                    }
                }
                if (totalW <= 0.0f) {
                    rounds = 0u;
                } else {
                    float target = rngNextFloat(rng) * totalW;
                    float acc = 0.0f;
                    float chosenW = 0.0f;
                    for (uint n = 0u; n < rounds; ++n) {
                        if (wArr[n] <= 0.0f) continue;
                        acc += wArr[n];
                        chosenRound = n;
                        chosenW = wArr[n];
                        if (target <= acc) break;
                    }
                    indirectLightWeight = totalW / max(chosenW, 1e-30f);
                    rounds = 1u;
                }
            }
            for (uint n = 0u; n < rounds; ++n) {
                const uint rn = singleIndirect ? chosenRound : n;
                const uint li = kShapedLights && choice.some ? choice.light[rn] : rn;
                if (kShapedLights ? !ptReceives(lightExtra, sm.lightMask, li) : (sm.lightMask & (1u << li)) == 0u) continue;
                PTLightUniform light = lights[li];
                uint kind = uint(light.positionAndKind.w + 0.5f);
                float3 lightColor = light.colorAndIntensity.rgb * indirectLightWeight;
                float intensity = light.colorAndIntensity.w;
                if (units) intensity = radiantIntensity(kind, intensity, light.spotParams.xy);
                float panelShare = 1.0f;
                if (kShapedLights) {
                    if (choice.some) lightColor *= choice.share[rn];
                    if (kind == 3u) panelShare = ptPanelShare(ptLightShape(lightExtra, li));
                    if (units) intensity /= panelShare;
                }
                if (intensity <= 0.0f) {
                    continue;
                }

                // Sample narrow, isotropic specular lobes from visible normals.
                // Combine with the uniform emitter sample by the power heuristic.
                float areaPDF = 0.0f;
                bool glossyRay = calibrated && ptGlossVisibilitySupported(units, params.hasAlphaMask) && kind == 3u &&
                    roughness < (bounce == 0u || clampedGloss ? 0.32f : 0.14f) &&
                    mat.maps.closure.x == 0.0f && mat.maps.closure.z == 0.0f && clearcoat == 0.0f && iridFactor == 0.0f &&
                    all(sheenColor == float3(0.0f));
                float3 L;
                float attenuation = 1.0f;
                float shadowMaxDist = 1e5f;

                if (kind == 0u) {
                    L = ptSafeNormalize(-light.directionAndRange.xyz, float3(0.0f, 1.0f, 0.0f));
                    if (kShapedLights && ptLightShape(lightExtra, li).size > 0.0f)
                        attenuation = ptAimInCone(L, ptLightShape(lightExtra, li).size, ptSamplePair(rng, dimension, sequence, calibrated));
                } else if (kind == 3u) {
                    // V1.8 Physical Rectangular Softbox Area Light (Monte Carlo emitter sampling -> soft penumbra shadows)
                    float areaW = light.spotParams.x;
                    float areaH = light.spotParams.y;
                    float rollRad = light.spotParams.w;
                    float3 areaDir = ptSafeNormalize(light.directionAndRange.xyz, float3(0.0f, -1.0f, 0.0f));
                    float3 areaRight, areaUp;
                    ptAreaFrame(areaDir, rollRad, areaRight, areaUp);
                    if (glossyRay) {
                        float nv = max(dot(V, N), 1e-4f);
                        float a = max(roughness * roughness, 0.0025f);
                        float3 view = float3(dot(V,T), dot(V,B), nv);
                        float2 draw = ptSamplePair(rng, dimension, sequence, calibrated);
                        float3 localH = sampleGGXVNDF(view, a, draw.x, draw.y);
                        float3 H = ptSafeNormalize(T * localH.x + B * localH.y + N * localH.z, N);
                        float3 R = reflect(-V,H);
                        float incidence = -dot(R,areaDir);
                        float nl = dot(R,N);
                        if (incidence > 1e-5f && nl > 0.0f && dot(R,Ng) > 0.0f) {
                            float t = dot(worldP - light.positionAndKind.xyz,areaDir) / incidence;
                            float3 rel = worldP + t * R - light.positionAndKind.xyz;
                            if (t > 3.0f * nearRay && abs(dot(rel,areaRight)) < areaW * 0.5f &&
                                abs(dot(rel,areaUp)) < areaH * 0.5f &&
                                (!kShapedLights || ptOnPanel(ptLightShape(lightExtra, li), float2(dot(rel,areaRight) / areaW, dot(rel,areaUp) / areaH)))) {
                                float3 F = ptSurfaceFresnel(saturate(dot(V,H)), baseColor, metallic, ior);
                                if (transmission > 1e-3f) {
                                    float glassF = ptInterfaceReflectance(dot(V,H), 1.0f / ior);
                                    F = mix(F, float3(glassF), transmission);
                                }
                                float weight = ptGGXG2OverG1(nv,nl,a);
                                float pdf = ptGlossPDF(dot(N,H), nv, a);
                                weight *= ptPowerWeight(pdf, t*t/(areaW*areaH*panelShare*incidence));
                                if (light.directionAndRange.w > 0.0f) {
                                    float q = t / light.directionAndRange.w;
                                    float w = saturate(1.0f - q*q*q*q);
                                    weight *= w*w;
                                }
                                float3 reflected = throughput * lightColor * intensity * F * energy.rgb * weight;
                                if (kShapedLights)
                                    reflected *= ptLightPattern(lightExtra, ptLightShape(lightExtra, li), 3u, -R, float2(dot(rel,areaRight) / areaW, dot(rel,areaUp) / areaH));
                                ray testRay;
                                testRay.origin = shadowOrigin;
                                testRay.direction = R;
                                testRay.min_distance = nearRay;
                                testRay.max_distance = t - 2.0f * nearRay;
                                float3 visibility = 1.0f;
                                if (light.spotParams.z > 0.5f) {
                                    if ((params.hasAlphaMask & 4u) != 0u) {
                                        if (!ptFiberVisibility(testRay, units, tlas, vertices, indices, submeshes,
                                                instances, materials, coordinates, tiles, baseColorArray, texSampler, visibility))
                                            visibility = 0.0f;
                                    } else if (shadowInter.intersect(testRay, tlas, 0xFFu).type != intersection_type::none) {
                                        visibility = 0.0f;
                                    }
                                }
#if MACPOLY_VOLUMES
                                if (any(visibility > 0.0f) && light.spotParams.z > 0.5f)
                                    reflected *= smokeThrough(smokes, smokeDensities, shadowOrigin, R, testRay.max_distance, smokeState);
#endif
                                float3 seen = reflected * visibility;
                                radiance += ptIndirect(seen, limit, survival);
                                if (kLightGroups) ptAddToGroup(parts, lightExtra, li, ptIndirect(seen, limit, survival));
                                if (kHasPasses && bounce == 0u) {
                                    layers.direct += seen;
                                    layers.shadow += reflected - seen;
                                }
                            }
                        }
                    }
                    float2 uvLight = ptSamplePair(rng, dimension, sequence, calibrated);
                    uvLight = kShapedLights ? ptPanelPoint(ptLightShape(lightExtra, li), uvLight) : uvLight - 0.5f;
                    float su = uvLight.x, sv = uvLight.y;
                    float3 samplePos = light.positionAndKind.xyz + areaRight * (su * areaW) + areaUp * (sv * areaH);
                    float3 toLight = samplePos - worldP;
                    float distSq = max(dot(toLight, toLight), 1e-4f);
                    float dist = sqrt(distSq);
                    L = toLight / dist;
                    shadowMaxDist = max(dist - 2.0f * nearRay, nearRay);
                    float cosLight = max(dot(-L, areaDir), 0.0f);
                    if (cosLight <= 1e-4f) {
                        continue;
                    }
                    areaPDF = distSq/(cosLight*areaW*areaH*panelShare);
                    // Solid-angle weighted radiance with physical area scaling
                    attenuation = ptPanelAttenuation(cosLight, areaW, areaH, panelShare, distSq, units);
                    float range = light.directionAndRange.w;
                    if (range > 0.0f) {
                        float ratio = dist / range;
                        float r2 = ratio * ratio;
                        float w = saturate(1.0f - r2 * r2);
                        attenuation *= w * w;
                    }
                    if (kShapedLights) lightColor *= ptLightPattern(lightExtra, ptLightShape(lightExtra, li), 3u, -L, uvLight);
                } else {
                    float3 toLight = light.positionAndKind.xyz - worldP;
                    float distSq = max(dot(toLight, toLight), 1e-4f);
                    float dist = sqrt(distSq);
                    L = toLight / dist;
                    shadowMaxDist = max(dist - 2.0f * nearRay, nearRay);
                    attenuation = 1.0f / distSq;

                    float range = light.directionAndRange.w;
                    if (range > 0.0f) {
                        float ratio = dist / range;
                        float r2 = ratio * ratio;
                        float w = saturate(1.0f - r2 * r2);
                        attenuation *= w * w;
                    }
                    if (kind == 2u) {
                        float3 spotDir = ptSafeNormalize(light.directionAndRange.xyz, float3(0.0f, -1.0f, 0.0f));
                        attenuation *= spotFalloff(light.spotParams.xy, L, spotDir, units, dot(toLight, toLight) < distSq);
                    }
                    if (kShapedLights) {
                        device const PTLightShape& shape = ptLightShape(lightExtra, li);
                        lightColor *= ptLightPattern(lightExtra, shape, kind, -L, float2(0.0f));
                        if (shape.size > 0.0f) {
                            if (dist < shape.size) attenuation *= distSq / (shape.size * shape.size);
                            bool clamped = dot(toLight, toLight) < distSq;
                            bool outsideBall = !clamped && dist > shape.size;
                            attenuation *= ptAimAtBall(L, dist, shape.size, ptSamplePair(rng, dimension, sequence, calibrated), clamped);
                            shadowMaxDist = outsideBall
                                ? ptBallShadowLimit(light.positionAndKind.xyz, worldP, shadowOrigin, L, shape.size, dist, nearRay)
                                : max(dist - 2.0f * nearRay, nearRay);
                        }
                    }
                }

                float NdotL = dot(N, L);
                float3 skinReplace = float3(0);
                if (kHasExtendedBSDF && skinAmount > 0.0f && attenuation > 1e-6f) {
                    SkinLight skin = ptSkinLight(tlas, vertices, indices, inst, sm, hitInstIdx, hitSubmeshIdx,
                        worldP, Ng, L, shadowMaxDist, mat.maps.skin.xyz, mat.subsurfaceColorAndFactor.rgb,
                        skinAmount, light.spotParams.z > 0.5f, pcgHash(rng ^ (li * 0xb5297a4du)));
                    skinReplace = skin.replace;
                    float diffuseShare = calibrated ? 1.0f - energy.w : 0.96f;
                    float3 scatter = throughput * baseColor * skin.incident * (kPTInvPi * diffuseShare)
                                   * lightColor * (intensity * attenuation);
#if MACPOLY_VOLUMES
                    if (light.spotParams.z > 0.5f)
                        scatter *= smokeThrough(smokes, smokeDensities, shadowOrigin, L, shadowMaxDist, smokeState);
#endif
                    radiance += scatter;
                    if (kLightGroups) ptAddToGroup(parts, lightExtra, li, scatter);
                    if (kHasPasses) { layers.direct += scatter; layers.diffuse += scatter; }
                }
                if (attenuation <= 1e-6f || (NdotL <= 1e-4f && sssFactor <= 1e-3f && !(kHasExtendedBSDF && mat.maps.closure.z > 0.0f))) {
                    continue;
                }

                // V4.1 Backlit Subsurface Scattering NEE (thin rim & translucent volume direct glow)
                if (NdotL <= 1e-4f && sssFactor > 1e-3f) {
                    float3 sssContrib = ptSkinGlow(N, V, L, NdotL, sssFactor, sssColor, baseColor);
                    float3 subsurface = throughput * sssContrib * lightColor * (intensity * attenuation);
#if MACPOLY_VOLUMES
                    if (light.spotParams.z > 0.5f)
                        subsurface *= smokeThrough(smokes, smokeDensities, shadowOrigin, L, shadowMaxDist, smokeState);
#endif
                    radiance += ptIndirect(subsurface, limit, survival);
                    if (kLightGroups) ptAddToGroup(parts, lightExtra, li, ptIndirect(subsurface, limit, survival));
                    if (kHasPasses && bounce == 0u) { layers.direct += subsurface; layers.diffuse += subsurface; }
                    continue;
                }

                float3 shadowTransmittance = float3(1.0f);
                float throughWater = 0.0f;
                bool occluded = false;
                if (light.spotParams.z > 0.5f) {
                    ray sRay;
                    sRay.origin = shadowOrigin;
                    sRay.direction = L;
                    sRay.min_distance = nearRay;
                    sRay.max_distance = shadowMaxDist;
                    if ((params.hasAlphaMask & 4u) != 0u && ptFiberVisibility(sRay, units, tlas, vertices, indices, submeshes,
                            instances, materials, coordinates, tiles, baseColorArray, texSampler, shadowTransmittance)) {
                        occluded = all(shadowTransmittance == 0.0f);
                    } else if (!kHasAlphaShadow || (params.hasAlphaMask & (units ? 5u : 7u)) == 0u) {
                        auto sHit = shadowInter.intersect(sRay, tlas, 0xFFu);
                        occluded = (sHit.type != intersection_type::none);
                    } else {
                        PTSurfaceHit sHit;
                        intersection_query<triangle_data, curve_data, instancing> stackQuery;
                        PTShadowStack stack;
                        stack.active = false;
                        for (uint sStep = 0u; ; ++sStep) {
                            if (sStep >= kPTMaxSheets) { occluded = true; break; }
                            bool another = kSettleTies && stack.active && stack.next(stackQuery, instances, submeshes, sHit);
                            if (!another) {
                                sHit = ptSurfaceHit(inter.intersect(sRay, tlas, 0xFFu));
                                if (sHit.type != intersection_type::triangle) {
                                    break;
                                }
                            }
                            device const PTInstanceMeta& sInst = instances[sHit.instance_id];
                            uint sGeomIdx = min(sHit.geometry_id, max(sInst.submeshCount, 1u) - 1u);
                            PTSubmeshMeta sSm = submeshes[sInst.submeshBaseIndex + sGeomIdx];
                            if (kSettleTies && !another && ptOverlaps(sSm, sHit.primitive_id, submeshes)) {
                                if (ptSolid(materials[sSm.materialIndex], units)) { occluded = true; break; }
                                stack.begin(stackQuery, sRay, tlas, sHit);
                            }
                            device const PTMaterial& sMat = materials[sSm.materialIndex];
                            float4 sBaseColor = sMat.baseColor * ptInstanceColor(sInst, sMat.maps.drawn.z)
                                * ptPointColor(sMat.maps.pointColor, coordinates, sSm, sHit.primitive_id, sHit.triangle_barycentric_coord, indices);
                            if ((sMat.materialFlags & (kPTMatFlagAlphaMask | kPTBlend)) != 0u) {
                                float2 sUV = ptInterpolateHitUV(sMat.maps.base, coordinates, sSm, sHit.primitive_id, sHit.triangle_barycentric_coord, vertices, indices);
                                float texAlpha = (sMat.baseColorTexIndex >= 0)
                                    ? sampleSurfaceMap(baseColorArray, texSampler, sUV, sMat.maps.base, tiles).a
                                    : 1.0f;
                                float sAlpha = saturate(sBaseColor.a * texAlpha);
                                if ((sMat.materialFlags & kPTBlend) != 0u) {
                                    shadowTransmittance *= 1.0f - sAlpha;
                                    if (all(shadowTransmittance < 0.002f)) { occluded = true; break; }
                                    sRay.min_distance = sHit.distance + max(1e-4f, sHit.distance * 1e-4f);
                                    continue;
                                }
                                if (sAlpha < sMat.emissiveAndCutoff.w) {
                                    // Step one float beyond the hole, without skipping nearby blockers.
                                    sRay.min_distance = as_type<float>(as_type<uint>(sHit.distance) + 1u);
                                    continue;
                                }
                            }
                            // V5.9 Physical Colored Transparent & Procedural Stained-Glass Caustic Shadow Filtering
                            if (sMat.maps.closure.z > 0.0f) {
                                float3 pigment = sBaseColor.rgb;
                                if (sMat.baseColorTexIndex >= 0) {
                                    float2 uv = ptInterpolateHitUV(sMat.maps.base, coordinates, sSm, sHit.primitive_id,
                                                                   sHit.triangle_barycentric_coord, vertices, indices);
                                    pigment *= sampleSurfaceMap(baseColorArray, texSampler, uv, sMat.maps.base, tiles).rgb;
                                }
                                shadowTransmittance *= ptFiberThrough(pigment, sMat.maps.closure.z, ptShadowRadius(sSm, sHit.primitive_id, sHit.triangle_barycentric_coord.x, vertices, indices));
                                if (all(shadowTransmittance < 0.002f)) { occluded = true; break; }
                                sRay.min_distance = as_type<float>(as_type<uint>(sHit.distance) + 1u);
                                continue;
                            }
                            float sMetal = saturate(sMat.pbrParams.x);
                            if (!units && sMat.coatTransParams.z > 0.05f && sMat.metallicRoughnessTexIndex >= 0) {
                                sMetal *= sampleSurfaceMap(metallicRoughnessArray, texSampler,
                                    ptInterpolateHitUV(sMat.maps.combined, coordinates, sSm, sHit.primitive_id, sHit.triangle_barycentric_coord, vertices, indices),
                                    sMat.maps.combined, tiles).b;
                            }
                            float sTrans = saturate(sMat.coatTransParams.z) * (1.0f - saturate(sMetal));
                            if (!units && sTrans > 0.05f) {
                                float3 sCol = sBaseColor.rgb;
                                float sRough = clamp(sMat.pbrParams.y, 0.02f, 1.0f);
                                if (sMat.baseColorTexIndex >= 0) {
                                    float2 sUV = ptInterpolateHitUV(sMat.maps.base, coordinates, sSm, sHit.primitive_id, sHit.triangle_barycentric_coord, vertices, indices);
                                    sCol *= sampleSurfaceMap(baseColorArray, texSampler, sUV, sMat.maps.base, tiles).rgb;
                                }
                                if (kHasPatterns) {
                                    uint sPat = (sMat.materialFlags >> 8u) & 0xFFu;
                                    if (sPat != 0u) {
                                        float sScale = float(sMat.materialFlags >> 16u) * 0.01f;
                                        uint sTriBase = sSm.indexOffset + sHit.primitive_id * 3u;
                                        PTVertex sv0 = vertices[sSm.vertexOffset + indices[sTriBase + 0u]];
                                        PTVertex sv1 = vertices[sSm.vertexOffset + indices[sTriBase + 1u]];
                                        PTVertex sv2 = vertices[sSm.vertexOffset + indices[sTriBase + 2u]];
                                        float2 sb = sHit.triangle_barycentric_coord;
                                        float sw0 = max(0.0f, 1.0f - sb.x - sb.y);
                                        float3 sLocalP = sv0.positionAndU.xyz * sw0 + sv1.positionAndU.xyz * sb.x + sv2.positionAndU.xyz * sb.y;
                                        float3 sObjScale = float3(
                                            length(sInst.modelMatrix[0].xyz),
                                            length(sInst.modelMatrix[1].xyz),
                                            length(sInst.modelMatrix[2].xyz)
                                        );
                                        ptApplyProceduralSurfacePattern(sPat, sScale, sLocalP * sObjScale, sCol, sRough);
                                    }
                                }
                                float colLuma = dot(sCol, float3(0.2126f, 0.7152f, 0.0722f));
                                if (colLuma < 0.08f) {
                                    occluded = true;
                                    break;
                                }
                                float3 slabTint = saturate(mix(float3(1.0f), sCol * 1.25f, 0.92f) * (0.28f + 0.72f * sTrans));
                                shadowTransmittance *= sqrt(max(slabTint, float3(0.005f)));
                                if (isWater(sMat.coatTransParams.z, sMat.coatTransParams.w)) throughWater = max(throughWater, sHit.distance);
                                if (all(shadowTransmittance < stack.glassCutoff())) {
                                    occluded = true;
                                    break;
                                }
                                sRay.min_distance = sHit.distance + max(1e-4f, sHit.distance * 1e-4f);
                                continue;
                            }
                            occluded = true;
                            break;
                        }
                    }
                }

                // Only the sun, as in the live view: its light arrives in parallel, which is what draws the lines.
                if (!occluded && throughWater > 0.0f && params.film.z > 0.0f && kind == 0u) {
                    float3 entry = shadowOrigin + L * throughWater + params.cameraWorld.xyz;
                    shadowTransmittance *= mix(1.0f, rippleLight(entry.xz, throughWater, params.film.w), params.film.z);
                }
#if MACPOLY_VOLUMES
                if (!occluded && light.spotParams.z > 0.5f)
                    shadowTransmittance *= smokeThrough(smokes, smokeDensities, shadowOrigin, L, shadowMaxDist, smokeState);
#endif
                if (!occluded || (record && bounce == 0u)) {
                    float3 diffuseBRDF;
                    float3 brdfNdotL = evaluateDirectBRDF(
                        N, V, L,
                        baseColor, metallic, roughness,
                        clearcoat, clearcoatRoughness,
                        transmission, ior,
                        sheenColor, sheenRoughness,
                        iridFactor, iridThicknessNM, T, mat.maps.closure.x, calibrated, energy, diffuseBRDF
                    );
                    if (kHasExtendedBSDF && mat.maps.closure.z > 0.0f) {
                        brdfNdotL = ptFiberDirect(baseColor, N, V, L, fiberAxis, mat.maps.closure.z, brdfNdotL, diffuseBRDF, fiberRadius);
                    }
                    // The glow just past the edge of the light fades in before the edge, or a dark line stays between them.
                    if (kHasExtendedBSDF && skinAmount > 0.0f) {
                        brdfNdotL -= skinReplace * diffuseBRDF;
                        diffuseBRDF *= 1.0f - skinReplace;
                    }
                    if (calibrated && sssFactor > 1e-3f) {
                        float edge = 1.0f - saturate(NdotL);
                        float3 glow = ptSkinGlow(N, V, L, 0.0f, sssFactor, sssColor, baseColor) * (edge * edge);
                        brdfNdotL += glow;
                        diffuseBRDF += glow;
                    }
                    if (glossyRay) {
                        float3 H = ptSafeNormalize(V + L, N);
                        float nv = max(dot(V,N),1e-4f);
                        float pdf = ptGlossPDF(dot(N,H),nv,max(roughness*roughness,0.0025f));
                        float weight = dot(L,Ng) > 0.0f ? ptPowerWeight(areaPDF,pdf) : 0.0f;
                        brdfNdotL = diffuseBRDF + weight*(brdfNdotL - diffuseBRDF);
                    }
                    float3 visibility = occluded ? float3(0) : shadowTransmittance;
                    float3 direct = throughput * brdfNdotL * lightColor * visibility * (intensity * attenuation);
                    radiance += ptIndirect(direct, limit, survival);
                    if (kLightGroups) ptAddToGroup(parts, lightExtra, li, ptIndirect(direct, limit, survival));
                    if (kHasPasses && bounce == 0u) {
                        layers.direct += direct;
                        layers.diffuse += throughput * diffuseBRDF * lightColor * visibility * (intensity * attenuation);
                        layers.shadow += throughput * brdfNdotL * lightColor * (1.0f - visibility) * (intensity * attenuation);
                    }
                }
            }
        }

        // BSDF Importance Sampling for next path vertex
        float3 Ve = float3(dot(V, T), dot(V, B), max(dot(V, N), 1e-4f));

        float NdotV = max(dot(N, V), 1e-4f);
        float f0Dielectric = pow((ior - 1.0f) / (ior + 1.0f), 2.0f);
        float3 F0 = mix(float3(f0Dielectric), baseColor, metallic);
        if (iridFactor > 1e-4f) {
            float3 iridSpec = ptEvalThinFilmIridescence(NdotV, iridThicknessNM, 1.42f);
            float3 iridF0 = mix(iridSpec * 0.85f, F0 * iridSpec * 1.45f, metallic);
            F0 = mix(F0, clamp(iridF0, float3(0.02f), float3(1.0f)), iridFactor);
        }

        float FcCoat = (outside && clearcoat > 1e-4f)
            ? (ptFresnelSchlickScalar(NdotV, 0.04f) * clearcoat)
            : 0.0f;
        float pCoat = clamp(FcCoat, 0.0f, 0.85f);

        // Stratify the choice of lobe and the dielectric branch separately
        // from the normal. Keep the original random stream for legacy jobs.
        float2 decision = calibrated ? ptSamplePair(rng, dimension, sequence, true)
                                     : float2(rngNextFloat(rng), 0.0f);
        float uLobe = decision.x;
        float2 scatter = ptSamplePair(rng, dimension, sequence, calibrated);
        float u1 = scatter.x, u2 = scatter.y;

        float3 nextDir;
        // The part of the weight that comes only from aiming at bright parts of the sky. It says nothing about how much a path matters.
        float aimed = 1.0f;
        float3 nextOrigin = shadowOrigin;
        clearStep = false;

        if (kHasExtendedBSDF && uLobe < pCoat) {
            if (bounce == 0u) { primaryLobe = 1u; if (kHasPasses) layers.lobe = 1u; }
            // 1. Clearcoat GGX VNDF reflection lobe
            if (kHasEnvEffects) starWay = ptStarWay(starWay, clearcoatRoughness, reflect(-V, N));
            matte = max(matte, smoothstep(0.3f, 0.7f, clearcoatRoughness));
#if MACPOLY_VOLUMES
            smokeAwayShare = max(smokeAwayShare, smokeAway(clearcoatRoughness));
#endif
            float alphaCC = max(clearcoatRoughness * clearcoatRoughness, 0.0025f);
            float3 Hlocal = sampleGGXVNDF(Ve, alphaCC, u1, u2);
            float3 H = ptSafeNormalize(T * Hlocal.x + B * Hlocal.y + N * Hlocal.z, N);
            nextDir = reflect(-V, H);
            float NdotL = dot(N, nextDir);
            if (NdotL <= 1e-4f || dot(Ng, nextDir) <= 0.0f) {
                break;
            }
            float VdotH = max(dot(V, H), 0.0f);
            float FcH = ptFresnelSchlickScalar(VdotH, 0.04f) * clearcoat;
            float gRatio = ptGGXG2OverG1(NdotV, NdotL, alphaCC);
            throughput *= (FcH * gRatio * surroundings) / max(pCoat, 1e-4f);
        } else {
            // Remaining probability mass after clearcoat
            float invBaseProb = kHasExtendedBSDF ? (1.0f / max(1.0f - pCoat, 1e-4f)) : 1.0f;
            float baseAtten = kHasExtendedBSDF ? ((1.0f - FcCoat) * invBaseProb) : 1.0f;
            float uBase = kHasExtendedBSDF ? ((uLobe - pCoat) * invBaseProb) : uLobe;

            if (kHasExtendedBSDF && transmission > 1e-3f && uBase < transmission) {
                // 2. Dielectric glass refraction / reflection + V3.1 Hero-Wavelength Spectral Dispersion ("Diamond Fire")
#if MACPOLY_VOLUMES
                smokeAwayShare = max(smokeAwayShare, smokeAway(roughness));
#endif
                if (bounce == 0u) { primaryLobe = 1u; if (kHasPasses) layers.lobe = 1u; }
                float dispersion = saturate(mat.dispersion);
                float effectiveIOR = ior;
                if (dispersion > 1e-4f && ior > 1.05f) {
                    if (spectralChannel < 0) {
                        spectralChannel = min(int(rngNextFloat(rng) * 3.0f), 2);
                        float3 heroWeight = (spectralChannel == 0)
                            ? float3(3.0f, 0.0f, 0.0f)
                            : ((spectralChannel == 1) ? float3(0.0f, 3.0f, 0.0f) : float3(0.0f, 0.0f, 3.0f));
                        throughput *= heroWeight;
                    }
                    float iorShift = (spectralChannel == 0) ? -1.0f : ((spectralChannel == 2) ? 1.0f : 0.0f);
                    effectiveIOR = max(1.01f, ior + iorShift * dispersion * 0.14f * (ior - 1.0f));
                }

                float alphaG = max(roughness * roughness, 0.001f);
                float3 H;
                if (roughness < 0.04f) {
                    H = N;
                } else {
                    float3 Hlocal = sampleGGXVNDF(Ve, alphaG, u1, u2);
                    H = ptSafeNormalize(T * Hlocal.x + B * Hlocal.y + N * Hlocal.z, N);
                }

                float f0Disp = pow((effectiveIOR - 1.0f) / (effectiveIOR + 1.0f), 2.0f);
                float eta = frontFace ? (1.0f / effectiveIOR) : effectiveIOR;
                float cosI = clamp(dot(V, H), 0.0f, 1.0f);
                float sin2T = eta * eta * max(0.0f, 1.0f - cosI * cosI);
                float Fr = calibrated ? ptInterfaceReflectance(cosI, eta) : ptFresnelSchlickScalar(cosI, f0Disp);

                bool tir = (sin2T >= 1.0f);
                // Match CalibratedGloss.glassProposal. Importance sample a
                // white reflection against the tinted transmission. Keep
                // the ideal interface, TIR and legacy sampling unchanged.
                // With a tint depth the color comes from the way through the inside instead.
                const bool deep = tintDepth > 0.0f && (mat.materialFlags & kPTOpenSurface) == 0u;
                float3 interfaceTint = deep ? float3(1.0f) : sqrt(max(baseColor, float3(0.0f)));
                float tintWeight = calibrated && roughness >= 0.04f && !tir
                    ? max(0.05f, dot(interfaceTint, float3(1.0f/3.0f))) : 1.0f;
                float normalization = Fr + (1.0f - Fr)*tintWeight;
                if (tir || (calibrated ? decision.y : rngNextFloat(rng)) < Fr/normalization) {
                    nextDir = reflect(-V, H);
                    if (dot(Ng, nextDir) <= 0.0f) {
                        nextDir = reflect(-V, Ng);
                    }
                    float3 reflTint = (iridFactor > 1e-4f)
                        ? mix(float3(1.0f), ptEvalThinFilmIridescence(cosI, iridThicknessNM, 1.38f) * 1.35f, iridFactor)
                        : float3(1.0f);
                    throughput *= reflTint * (calibrated ? baseAtten * normalization : baseAtten / max(transmission, 1e-4f));
                } else {
                    nextDir = refract(-V, H, eta);
                    if (dot(nextDir, nextDir) < 1e-6f) {
                        nextDir = reflect(-V, Ng);
                    } else {
                        nextDir = ptSafeNormalize(nextDir, -Ng);
                        if (bounce == 0u) { primaryLobe = 2u; if (kHasPasses) layers.lobe = 2u; }
                        if (calibrated) {
                            if (dot(nextDir, Ng) >= 0.0f) break;
                            if (units && params.lightCount > 0u) transmissionMask = sm.lightMask;
                            // Ignore reversible eta² scaling in path termination.
                            rouletteEta /= eta*eta;
                        }
                        // Step across the surface into the interior or back out into air
                        nextOrigin = worldP - Ng * insideOffset;
                        // A surface color is independent of object scale. Apply
                        // half the optical density at each dielectric interface.
                        float3 tint = calibrated ? interfaceTint * (eta * eta * normalization / tintWeight)
                                                 : (frontFace && !deep ? mix(float3(1.0f), baseColor, 0.35f) : float3(1.0f));
                        if (deep) inside = frontFace ? -log(clamp(baseColor, 1e-3f, 1.0f)) / tintDepth : float3(0.0f);
                        throughput *= tint * (calibrated ? baseAtten : baseAtten / max(transmission, 1e-4f));
                    }
                }
                starWay = ptStarWay(starWay, roughness, nextDir);
                if (calibrated && roughness >= 0.04f)
                    throughput *= ptGGXG2OverG1(NdotV, abs(dot(N, nextDir)), alphaG);
                // A mirror image on the outside is an ordinary bounce.
                clearStep = calibrated && bounce + 1u < kPTMaxClearBounces && (!frontFace || dot(Ng, nextDir) < 0.0f);
            } else {
                // 3. Opaque base layer: GGX VNDF specular vs Cosine-weighted diffuse + sheen
                float pOpaque = max(1.0f - transmission, 1e-4f);
                float uOpaque = saturate((uBase - transmission) / pOpaque);
                float opaqueWeight = (calibrated ? baseAtten : baseAtten / pOpaque) * surroundings;

                float3 Fview = calibrated && iridFactor == 0.0f
                    ? ptSurfaceFresnel(NdotV, baseColor, metallic, ior) : ptFresnelSchlick(NdotV, F0);
                float3 diffuseView = calibrated && iridFactor == 0.0f ? float3(energy.w) : Fview;
                float specW = max(ptLuminance(Fview), 1e-4f);
                float diffW = (1.0f - metallic) * max(ptLuminance(baseColor * (1.0f - diffuseView)), 1e-4f);
                float fiberPeak = calibrated ? max(sheenColor.r, max(sheenColor.g, sheenColor.b)) : 0.0f;
                bool fibrous = fiberPeak > 1e-5f;
                float3 fibers = fibrous ? ptSheenBalance(NdotV, sheenRoughness, fiberPeak) : float3(1.0f, 1.0f, 0.0f);
                if (fibrous) diffW += ptLuminance(sheenColor) * fibers.z;
                float pSpec = (metallic > 0.99f && !fibrous) ? 1.0f : clamp(specW / max(specW + diffW, 1e-5f), 0.08f, 0.95f);

                if (uOpaque < pSpec) {
#if MACPOLY_VOLUMES
                    smokeAwayShare = max(smokeAwayShare, smokeAway(roughness));
#endif
                    if (bounce == 0u) { primaryLobe = 1u; if (kHasPasses) layers.lobe = 1u; }
                    if (roughness > 0.25f) clearView = false;
                    // GGX VNDF microfacet specular reflection
                    if (kHasEnvEffects) starWay = ptStarWay(starWay, roughness, reflect(-V, N));
                    matte = max(matte, smoothstep(0.3f, 0.7f, roughness));
                    float alpha = max(roughness * roughness, 0.0025f);
                    float3 H;
                    if (kAimedSky) {
                        if (!ptAimGloss(skyAim, worldP, hdriRot, T, B, N, Ng, V, Ve, alpha, float2(u1, u2), rng, H, nextDir, aimed)) break;
                        throughput *= aimed;
                    } else {
                        float3 Hlocal = sampleGGXVNDF(Ve, alpha, u1, u2);
                        H = ptSafeNormalize(T * Hlocal.x + B * Hlocal.y + N * Hlocal.z, N);
                        nextDir = reflect(-V, H);
                    }
                    float NdotL = dot(N, nextDir);
                    if (NdotL <= 1e-4f || dot(Ng, nextDir) <= 0.0f) break;
                    float VdotH = max(dot(V, H), 0.0f);
                    float3 Fh = calibrated && iridFactor == 0.0f
                        ? ptSurfaceFresnel(VdotH, baseColor, metallic, ior) : ptFresnelSchlick(VdotH, F0);
                    float gRatio = ptGGXG2OverG1(NdotV, NdotL, alpha);
                    throughput *= (energy.rgb * Fh * gRatio) * (opaqueWeight / max(pSpec, 1e-4f));
                    if (fibrous) throughput *= fibers.y;
                } else {
                    starWay = float3(0.0f);
                    matte = 1.0f;
                    clearView = false;
#if MACPOLY_VOLUMES
                    smokeAwayShare = 1.0f;
#endif
                    // Cosine-weighted Lambertian diffuse + grazing sheen + V4.1 Monte Carlo Volumetric SSS Transmission
                    float3 Llocal = sampleCosineHemisphere(u1, u2);
                    float pSSS = sssFactor * 0.46f;
                    if (pSSS > 1e-3f && rngNextFloat(rng) < pSSS) {
                        // Scatter transmitted subsurface ray through opposite hemisphere into/out of translucent volume
                        if (kAimedSky) {
                            // Thin parts lit from behind face the bright parts with their other side.
                            if (!ptAimMatte(skyAim, worldP, hdriRot, T, B, -N, float2(u1, u2), rng, Llocal, aimed)) break;
                            throughput *= aimed;
                        }
                        nextDir = ptSafeNormalize(T * Llocal.x + B * Llocal.y - N * Llocal.z, -Ng);
                        if (dot(Ng, nextDir) >= 0.0f) {
                            nextDir = ptSafeNormalize(nextDir - Ng * (0.05f + dot(Ng, nextDir)), -Ng);
                        }
                        nextOrigin = worldP - Ng * insideOffset;
                        float3 sssTint = frontFace ? mix(baseColor, sssColor, 0.72f) : mix(float3(1.0f), sssColor, 0.45f);
                        throughput *= sssTint * (opaqueWeight / max(1.0f - pSpec, 1e-4f));
                    } else {
                        if (kAimedSky) {
                            if (!ptAimMatte(skyAim, worldP, hdriRot, T, B, N, float2(u1, u2), rng, Llocal, aimed)) break;
                            throughput *= aimed;
                        } else if (calibrated && ambientIntensity > 0 && bounce == 0u) {
                            Llocal = ptSampleDiffuseEnvironment(Llocal, T, B, N, hdriTex, hdriSampler, hdriRot, rng, throughput);
                        }
                        nextDir = ptSafeNormalize(T * Llocal.x + B * Llocal.y + N * Llocal.z, N);
                        if (dot(Ng, nextDir) <= 0.0f) {
                            nextDir = ptSafeNormalize(nextDir + Ng * (0.05f - dot(Ng, nextDir)), Ng);
                        }
                        float3 H = ptSafeNormalize(V + nextDir, N);
                        float VdotH = max(dot(V, H), 0.0f);
                        float3 diffuseF = calibrated && iridFactor == 0.0f
                            ? float3(energy.w) : ptFresnelSchlick(VdotH, F0);
                        // Regularize sharp caustics only after sampling a broad
                        // diffuse lobe. Primary surfaces keep the authored width.
                        if (calibrated)
                            minAlpha = max(minAlpha, 0.5f * sqrt(max(0.0f, 1.0f-dot(nextDir,N)*kPTInvPi)));
                        float3 kD = (1.0f - diffuseF) * (1.0f - metallic);
                        float3 diffColor = kD * baseColor;

                        float sheenMax = max(sheenColor.r, max(sheenColor.g, sheenColor.b));
                        if (fibrous) {
                            // The same lobe as for lamps, over the density of the direction drawn, dot(N, L) / pi.
                            float lobe = ptDistributionCharlie(max(dot(N, H), 0.0f), sheenRoughness)
                                * ptVisibilityAshikhmin(NdotV, max(dot(N, nextDir), 0.0f)) * kPTPi;
                            diffColor = diffColor * fibers.y + sheenColor * (lobe * fibers.x);
                        } else if (sheenMax > 1e-5f) {
                            float sheenScale = saturate(1.0f - sheenMax * (0.15f + 0.35f * pow(1.0f - NdotV, 2.0f)));
                            diffColor = diffColor * sheenScale + sheenColor * (0.25f + 0.5f * pow(1.0f - NdotV, 2.0f));
                        }
                        throughput *= diffColor * (opaqueWeight / max(1.0f - pSpec, 1e-4f));
                    }
                }
            }
        }

        // Guard against numerical instability
        if (!all(isfinite(throughput)) || max(throughput.r, max(throughput.g, throughput.b)) <= (kAimedSky ? 1e-5f * min(aimed, 1.0f) : 1e-5f)) {
            break;
        }

        // Budget an entry and exit before roulette on camera transmission.
        // Killing a pending transmitted light sample before applying the
        // nonlinear clamp would darken its expectation.
        uint rouletteStart = calibrated ? ((primaryLobe == 2u || clearStep) ? 4u : 2u) : 3u; // Earlier, and the limit for bright samples takes light away
        if (bounce >= rouletteStart && (transmissionMask == 0u || indirectLimit == 0.0f)) {
            float peak = max(throughput.r, max(throughput.g, throughput.b)) * rouletteEta;
            if (kAimedSky) peak /= max(min(aimed, 1.0f), 1e-12f);
            float pSurvive = clamp(calibrated ? sqrt(peak) : peak, 0.05f, 0.95f);
            if (rngNextFloat(rng) > pSurvive) {
                break;
            }
            throughput /= pSurvive;
            if (indirectLimit > 0.0f) survival = min(1.0f, survival / pSurvive);
        }

        within = dot(nextDir, geomN) < 0.0f;
        rayOrigin = nextOrigin;
        rayDir = nextDir;
        ++bounce;
    }

    float passScale = 1.0f;
    // Smooth firefly clamp & NaN sanitization
    if (!all(isfinite(radiance))) {
        radiance = float3(0.0f);
    } else {
        radiance = max(radiance, float3(0.0f));
        float maxC = max(radiance.r, max(radiance.g, radiance.b));
        if (!units && maxC > kPTFireflyMax) {
            passScale = kPTFireflyMax / maxC;
            radiance *= passScale;
        }
    }

    // Progressive running average accumulation into RGBA32Float beauty & AOV textures
    // aovAlbedo.a tracks the standard deviation estimate for adaptive sampling
    if (kHasPasses && !wroteShaderPasses && params.passInfo.x > 12u) {
        ptShaderPasses(passes,shaderCode,params,gid,curSample,false,0u,groupStart,float3(0),float3(0),
                       0.f,0.f,float2(0),float3(0),float3(0));
    }
    if (kHasPasses && record) ptRecordPasses(passes, params, gid, curSample, layers, radiance, passScale);
    if (kLightGroups && kHasPasses && record) ptRecordGroups(passes, params, gid, curSample, groupStart, groupCount, parts, radiance, passScale);
    // Match the wavefront tracer's per-sample half guides before averaging.
    // Rounding only on texture store moves denoiser edges when passes are enabled.
    primaryAlbedo = float3(half3(primaryAlbedo));
    primaryNormal = float4(half4(primaryNormal));
    float4 sampleBeauty = float4(radiance, alpha);
    if (curSample == 0u) {
        accBeauty = sampleBeauty;
        accAlbedo = float4(primaryAlbedo, 1.0f);
        accNormal = primaryNormal;
        accDepth = primaryDepth;
    } else {
        float w = 1.0f / float(curSample + 1u);
        float4 prevBeauty = accBeauty;
        accBeauty = mix(prevBeauty, sampleBeauty, w);

        float sampleLum = ptLuminance(radiance);
        float prevLum = ptLuminance(prevBeauty.rgb);
        float absDiff = abs(sampleLum - prevLum);
        float nextSigma = units ? ptCalibratedSigma(accAlbedo.a, absDiff, curSample, gid + params.tileInfo.xy) : (curSample == 1u)
            ? (absDiff * 1.2533f)
            : mix(accAlbedo.a, absDiff * 1.2533f, max(w, 0.10f));
        // The first samples can all meet the same layer of a cloud and look finished. Such a pixel needs about 256 of them,
        // or it stands out as a dot in the plain color of one layer.
        if (faded) nextSigma = max(nextSigma, 0.0075f * 16.0f * max(ptLuminance(accBeauty.rgb), 0.08f));
        accAlbedo = float4(mix(accAlbedo.rgb, primaryAlbedo, w), clamp(nextSigma, 0.0f, units ? 65504.0f : 128.0f));
        accNormal = mix(accNormal, primaryNormal, w);
        accDepth = mix(accDepth, primaryDepth, w);
    }
    wroteAny = true;
    }

    if (wroteAny) {
        accumBeauty.write(accBeauty, gid);
        if (!kBeautyOnly) {
            aovAlbedo.write(accAlbedo, gid);
            aovNormal.write(accNormal, gid);
            aovDepth.write(float4(accDepth, 0.0f, 0.0f, 1.0f), gid);
        }
        if (kHasAudit && visibilityMode == 1u) visibility[visibilityIndex] = pending;
    }
}

// ============================================================================
// Compute Kernel 2: Edge-Avoiding À-Trous Wavelet Denoiser (`atrous_denoise_kernel`)
// 5x5 B3-spline kernel guided by luminance variance, Albedo, World Normal & Linear Depth AOVs
// ============================================================================

kernel void atrous_denoise_kernel(
    uint2 gid [[thread_position_in_grid]],
    constant PTDenoiseUniforms& params [[buffer(0)]],
    texture2d<float, access::read> inputColor [[texture(0)]],
    texture2d<float, access::read> aovAlbedo [[texture(1)]],
    texture2d<float, access::read> aovNormal [[texture(2)]],
    texture2d<float, access::read> aovDepth [[texture(3)]],
    texture2d<float, access::write> outputColor [[texture(4)]]
) {
#pragma METAL fp math_mode(relaxed)
    if (gid.x >= params.width || gid.y >= params.height) {
        return;
    }

    float4 centerVal = inputColor.read(gid);
    float4 centerNormRaw = aovNormal.read(gid);
    bool centerHit = (centerNormRaw.w > 0.5f);

    // Leave pure background sky/transparent pixels crisp and untouched
    if (!centerHit) {
        outputColor.write(centerVal, gid);
        return;
    }

    float3 centerColor = centerVal.rgb;
    float centerLum = ptLuminance(centerColor);
    float3 centerAlbedo = aovAlbedo.read(gid).rgb;
    float3 centerN = ptSafeNormalize(centerNormRaw.xyz, float3(0.0f, 1.0f, 0.0f));
    float centerDepth = aovDepth.read(gid).r;

    // Estimate local 3x3 luminance variance on matching-surface neighbors
    float lumSum = 0.0f;
    float lumSqSum = 0.0f;
    float lumCount = 0.0f;
    int maxX = int(params.width) - 1;
    int maxY = int(params.height) - 1;

    for (int dy = -1; dy <= 1; ++dy) {
        for (int dx = -1; dx <= 1; ++dx) {
            uint2 q = uint2(clamp(int(gid.x) + dx, 0, maxX), clamp(int(gid.y) + dy, 0, maxY));
            if (aovNormal.read(q).w > 0.5f) {
                float l = ptLuminance(inputColor.read(q).rgb);
                lumSum += l;
                lumSqSum += l * l;
                lumCount += 1.0f;
            }
        }
    }
    float meanLum = lumSum / max(lumCount, 1.0f);
    float localVar = max(lumSqSum / max(lumCount, 1.0f) - meanLum * meanLum, 0.0f);
    float sigmaLum = max(params.phiColor * (sqrt(localVar) + 0.08f * max(centerLum, 0.15f)), 0.06f);

    // 5x5 B3-spline separable kernel weights: [1/16, 1/4, 3/8, 1/4, 1/16]
    const float h[5] = { 0.0625f, 0.25f, 0.375f, 0.25f, 0.0625f };
    int step = max(params.stepSize, 1);
    float depthScale = max(centerDepth * 0.06f * float(step) + 0.025f, 1e-4f);

    float3 sumColor = float3(0.0f);
    float sumAlpha = 0.0f;
    float sumWeight = 0.0f;

    for (int ky = -2; ky <= 2; ++ky) {
        int sy = clamp(int(gid.y) + ky * step, 0, maxY);
        float wy = h[ky + 2];

        for (int kx = -2; kx <= 2; ++kx) {
            int sx = clamp(int(gid.x) + kx * step, 0, maxX);
            uint2 q = uint2(sx, sy);

            float4 qNormRaw = aovNormal.read(q);
            if (qNormRaw.w <= 0.5f) {
                continue;
            }

            float4 qVal = inputColor.read(q);
            float3 qColor = qVal.rgb;
            float qLum = ptLuminance(qColor);
            float3 qAlbedo = aovAlbedo.read(q).rgb;
            float3 qN = ptSafeNormalize(qNormRaw.xyz, centerN);
            float qDepth = aovDepth.read(q).r;

            // Edge-stopping weights: Luminance, Albedo, World Normal, Linear Depth
            float dLum = abs(centerLum - qLum) / sigmaLum;
            float wLum = exp(-dLum * dLum * 0.5f);

            float3 dAlbVec = centerAlbedo - qAlbedo;
            float dAlbSq = dot(dAlbVec, dAlbVec);
            float wAlb = exp(-dAlbSq / max(2.0f * params.phiAlbedo * params.phiAlbedo, 1e-5f));

            float nDot = max(dot(centerN, qN), 0.0f);
            float wNorm = pow(nDot, params.phiNormal);

            float dDepth = abs(centerDepth - qDepth) / (depthScale * max(params.phiDepth, 1e-3f));
            float wDepth = exp(-dDepth * dDepth * 0.5f);

            float w = (wy * h[kx + 2]) * wLum * wAlb * wNorm * wDepth;
            sumColor += qColor * w;
            sumAlpha += qVal.a * w;
            sumWeight += w;
        }
    }

    if (sumWeight > 1e-6f) {
        outputColor.write(float4(sumColor / sumWeight, sumAlpha / sumWeight), gid);
    } else {
        outputColor.write(centerVal, gid);
    }
}

// ============================================================================
// Compute Kernel 3: Linear HDR -> Exposure -> ACES Filmic -> sRGB Resolve
// ============================================================================

// Pictures for the screen keep 8 bits a channel, which shows as steps in soft backdrops. Shifting every pixel by less than
// half a level hides them. The shift depends only on the place in the whole picture, so it is the same every time and in every
// tile, and colors that already are a whole level stay exact. FineDither.swift does the same on the CPU.
inline float ptFineDither(uint2 pixel) {
    uint place = (pixel.x * 118u + pixel.y * 81u) & 255u;
    return ((float(place) + 0.5f) / 256.0f - 0.5f) / 255.0f;
}

kernel void pathtrace_resolve_srgb_kernel(
    uint2 gid [[thread_position_in_grid]],
    constant PTResolveUniforms& params [[buffer(0)]],
    texture2d<float, access::read> linearHDR [[texture(0)]],
    texture2d<float, access::write> outputSRGB [[texture(1)]]
) {
#pragma METAL fp math_mode(relaxed)
    uint outW = params.width & 0xFFFFu;
    if (gid.x >= outW || gid.y >= params.height) {
        return;
    }

    float4 accum = linearHDR.read(gid);
    bool transparentBg = ((params.flags & kPTResolveTransparent) != 0u);
    bool applyToneMap  = ((params.flags & kPTResolveToneMap) != 0u);
    bool encodeSRGB    = ((params.flags & kPTResolveEncodeSRGB) != 0u);

    float alpha = transparentBg ? saturate(accum.a) : 1.0f;
    if (transparentBg && alpha <= 1e-5f) {
        outputSRGB.write(float4(0.0f, 0.0f, 0.0f, 0.0f), gid);
        return;
    }

    float3 linearColor = transparentBg ? (accum.rgb / max(alpha, 1e-5f)) : accum.rgb;

    // V4.6 Cinema Optical Lens FX: Lateral Chromatic Aberration + Panavision Anamorphic Streak Glare + Vignette
    float glareStrength = float((params.flags >> 8u) & 0xFFu) / 255.0f;
    float caStrength    = float((params.flags >> 16u) & 0xFFu) / 255.0f;
    float vigStrength   = float((params.flags >> 24u) & 0xFFu) / 255.0f;
    float grainStrength = float((params.width >> 24u) & 0xFFu) / 255.0f;
    int texW = int(outW);
    int texH = int(params.height);
    const uint2 pixel = gid + params.tileInfo.xy;
    const float2 film = float2(params.tileInfo.zw);
    float2 uv = (float2(as_type<int2>(pixel)) + 0.5f) / film;
    if (caStrength > 0.002f && !transparentBg && texW > 2 && texH > 2) {
        float2 d = uv - 0.5f;
        float r2 = dot(d, d);
        float2 shiftPx = d * (r2 * caStrength * 0.024f) * film;
        int2 cR = clamp(int2(round(float2(gid) + shiftPx)), int2(0), int2(texW - 1, texH - 1));
        int2 cB = clamp(int2(round(float2(gid) - shiftPx)), int2(0), int2(texW - 1, texH - 1));
        float rSample = linearHDR.read(uint2(cR)).r;
        float bSample = linearHDR.read(uint2(cB)).b;
        if (isfinite(rSample)) { linearColor.r = rSample; }
        if (isfinite(bSample)) { linearColor.b = bSample; }
    }

    linearColor = all(isfinite(linearColor)) ? max(linearColor, float3(0.0f)) : float3(0.0f);
    linearColor *= params.exposureLinear;

    if (glareStrength > 0.002f && texW > 4) {
        // Silky-smooth contiguous 1px-stride 28-tap horizontal Panavision anamorphic lens streak (zero stepping or combing!)
        float3 streak = float3(0.0f);
        float weightSum = 0.0f;
        for (int dx = 1; dx <= 28; ++dx) {
            float w = exp(-float(dx) * 0.105f);
            uint2 cL = uint2(uint(clamp(int(gid.x) - dx, 0, texW - 1)), gid.y);
            uint2 cR = uint2(uint(clamp(int(gid.x) + dx, 0, texW - 1)), gid.y);
            float3 sL = linearHDR.read(cL).rgb;
            float3 sR = linearHDR.read(cR).rgb;
            sL = all(isfinite(sL)) ? max(sL, float3(0.0f)) * params.exposureLinear : float3(0.0f);
            sR = all(isfinite(sR)) ? max(sR, float3(0.0f)) * params.exposureLinear : float3(0.0f);
            float3 exL = max(sL - float3(1.25f), float3(0.0f));
            float3 exR = max(sR - float3(1.25f), float3(0.0f));
            streak += (exL + exR) * w;
            weightSum += 2.0f * w;
        }
        streak /= max(weightSum * 0.28f, 1.0f);
        float3 anamTint = mix(streak, streak * float3(0.76f, 0.94f, 1.32f), 0.36f);
        // V6.0 6-Point Cinema Optical Aperture Starburst Diffraction Spikes (±60 deg on HDR peaks)
        float3 starRays = float3(0.0f);
        float starW = 0.0f;
        if (texH > 4) {
            for (int st = 1; st <= 14; ++st) {
                float w = exp(-float(st) * 0.22f);
                int ox = int(round(float(st) * 0.50f));
                int oy = int(round(float(st) * 0.866f));
                int2 pA = clamp(int2(gid) + int2( ox,  oy), int2(0), int2(texW - 1, texH - 1));
                int2 pB = clamp(int2(gid) + int2(-ox, -oy), int2(0), int2(texW - 1, texH - 1));
                int2 pC = clamp(int2(gid) + int2(-ox,  oy), int2(0), int2(texW - 1, texH - 1));
                int2 pD = clamp(int2(gid) + int2( ox, -oy), int2(0), int2(texW - 1, texH - 1));
                float3 sA = linearHDR.read(uint2(pA)).rgb; sA = all(isfinite(sA)) ? max(sA, float3(0.0f)) * params.exposureLinear : float3(0.0f);
                float3 sB = linearHDR.read(uint2(pB)).rgb; sB = all(isfinite(sB)) ? max(sB, float3(0.0f)) * params.exposureLinear : float3(0.0f);
                float3 sC = linearHDR.read(uint2(pC)).rgb; sC = all(isfinite(sC)) ? max(sC, float3(0.0f)) * params.exposureLinear : float3(0.0f);
                float3 sD = linearHDR.read(uint2(pD)).rgb; sD = all(isfinite(sD)) ? max(sD, float3(0.0f)) * params.exposureLinear : float3(0.0f);
                starRays += (max(sA - float3(2.8f), float3(0.0f)) + max(sB - float3(2.8f), float3(0.0f))
                           + max(sC - float3(2.8f), float3(0.0f)) + max(sD - float3(2.8f), float3(0.0f))) * w;
                starW += 4.0f * w;
            }
            starRays /= max(starW * 0.55f, 1.0f);
        }
        linearColor += (anamTint * 0.36f + starRays * 0.16f) * glareStrength;
    }

    if (vigStrength > 0.002f && !transparentBg) {
        float2 d = (uv - 0.5f) * 2.0f;
        float vig = saturate(1.0f - dot(d, d) * vigStrength * 0.42f);
        linearColor *= vig;
    }

    uint toneMapperCode = (params.flags >> 3u) & 3u;
    float3 mapped = applyToneMap ? ptApplySelectedToneMap(linearColor, toneMapperCode) : saturate(linearColor);

    // V5.1 Cinema Color Grading Look LUT & 35mm Filmic Grain (zero extra pass)
    uint colorLookCode = ((params.flags >> 5u) & 7u) | ((params.width >> 13u) & 8u);
    if (colorLookCode != 0u && applyToneMap) {
        float lum = dot(mapped, float3(0.2126f, 0.7152f, 0.0722f));
        if (colorLookCode == 1u) {
            // Kodak 2383 theatrical print: cool teal deep shadows, golden-amber highlights, subtle cinema S-curve
            float3 sCurve = mapped * mapped * (3.0f - 2.0f * mapped);
            mapped = mix(mapped, sCurve, 0.28f);
            float3 splitTint = mix(float3(0.91f, 1.01f, 1.10f), float3(1.08f, 1.01f, 0.90f), smoothstep(0.08f, 0.78f, lum));
            mapped *= splitTint;
            float l2 = dot(mapped, float3(0.2126f, 0.7152f, 0.0722f));
            mapped = saturate(mix(float3(l2), mapped, 1.08f));
        } else if (colorLookCode == 2u) {
            // Silver Bleach Bypass: steep contrast, crushed shadows, 38% silver desaturation
            float3 sCurve = mapped * mapped * (3.0f - 2.0f * mapped);
            mapped = mix(mapped, sCurve, 0.55f);
            float l2 = dot(mapped, float3(0.2126f, 0.7152f, 0.0722f));
            mapped = saturate(mix(mapped, float3(l2) * float3(0.97f, 1.00f, 1.04f), 0.38f));
        } else if (colorLookCode == 3u) {
            // Cyber Noir: deep indigo-cyan shadows & fiery amber-magenta highlights
            float3 splitTint = mix(float3(0.83f, 1.02f, 1.20f), float3(1.13f, 0.95f, 1.03f), smoothstep(0.10f, 0.75f, lum));
            mapped = saturate(mapped * splitTint);
            float l2 = dot(mapped, float3(0.2126f, 0.7152f, 0.0722f));
            mapped = saturate(mix(float3(l2), mapped, 1.14f));
        } else if (colorLookCode == 4u) {
            // Vintage Sepia archival print: warm parchment split tone & velvet lifted blacks
            float l2 = dot(mapped, float3(0.2126f, 0.7152f, 0.0722f));
            float3 sepia = float3(l2 * 1.10f, l2 * 0.96f, l2 * 0.78f);
            mapped = saturate(mix(mapped, sepia, 0.68f) + float3(0.014f, 0.010f, 0.006f));
        } else if (colorLookCode == 5u) {
            // V6.0 Fuji Velvia 50 slide film: rich emerald/cobalt/magenta saturation & crisp toe
            float3 sCurve = mapped * mapped * (3.0f - 2.0f * mapped);
            mapped = mix(mapped, sCurve, 0.32f);
            float l2 = dot(mapped, float3(0.2126f, 0.7152f, 0.0722f));
            mapped = saturate(mix(float3(l2), mapped, 1.24f) * float3(1.02f, 1.03f, 1.05f));
        } else if (colorLookCode == 6u) {
            // V6.0 Moonlight Teal nocturne: sculpted silver-cyan shadows, warm amber practicals
            float3 splitTint = mix(float3(0.84f, 1.02f, 1.16f), float3(1.12f, 1.02f, 0.88f), smoothstep(0.14f, 0.82f, lum));
            mapped = saturate(mapped * splitTint);
            float3 sCurve = mapped * mapped * (3.0f - 2.0f * mapped);
            mapped = mix(mapped, sCurve, 0.22f);
        } else if (colorLookCode == 8u) {
            // Storybook: quiet colors on cream paper, as if one warm light holds the picture together.
            float3 calm = mix(float3(lum), mapped, mix(0.76f, 0.92f, smoothstep(0.10f, 0.7f, lum)));
            float3 tint = mix(float3(1.06f, 0.90f, 0.96f), float3(1.10f, 0.90f, 0.79f), smoothstep(0.02f, 0.55f, lum));
            mapped = saturate(calm * tint + float3(0.006f, 0.0035f, 0.0045f) * (1.0f - lum));
        } else if (colorLookCode == 7u) {
            // V6.0 Golden Hour editorial film: champagne highlights, honey midtones, soft rose-violet shadows
            float3 splitTint = mix(float3(0.98f, 0.93f, 1.06f), float3(1.11f, 1.03f, 0.86f), smoothstep(0.06f, 0.74f, lum));
            mapped = saturate(mapped * splitTint);
            float l2 = dot(mapped, float3(0.2126f, 0.7152f, 0.0722f));
            mapped = saturate(mix(float3(l2), mapped, 1.10f));
        }
    }

    if (grainStrength > 0.002f && !transparentBg) {
        uint h1 = pixel.x * 1664525u + pixel.y * 1013904223u;
        h1 = (h1 ^ (h1 >> 13u)) * 1274126177u;
        uint h2 = (pixel.x + 17u) * 2246822519u + (pixel.y + 31u) * 3266489917u;
        h2 = (h2 ^ (h2 >> 15u)) * 668265263u;
        float triNoise = (float(h1 & 0xFFFFu) - float(h2 & 0xFFFFu)) * (1.0f / 65535.0f);
        float lumG = dot(mapped, float3(0.2126f, 0.7152f, 0.0722f));
        float midWeight = 4.0f * lumG * (1.0f - lumG) + 0.16f;
        mapped = saturate(mapped + triNoise * (0.055f * grainStrength * midWeight));
    }

    float3 finalRGB = encodeSRGB ? saturate(ptLinearToSRGB(mapped) + ptFineDither(pixel)) : mapped;

    outputSRGB.write(float4(finalRGB, alpha), gid);
}

// ============================================================================
// Viewport Overlay Depth Projection Helper (Converts Linear Depth AOV -> NDC Depth)
// ============================================================================

struct PTDepthVaryings {
    float4 position [[position]];
    float2 ndc;
};

struct PTDepthOut {
    float depth [[depth(any)]];
};

vertex PTDepthVaryings pathtrace_depth_vertex(uint vid [[vertex_id]]) {
    float2 positions[3] = {
        float2(-1.0f, -1.0f),
        float2( 3.0f, -1.0f),
        float2(-1.0f,  3.0f)
    };
    PTDepthVaryings out;
    out.position = float4(positions[vid], 0.0f, 1.0f);
    out.ndc = positions[vid];
    return out;
}

fragment PTDepthOut pathtrace_depth_fragment(
    PTDepthVaryings in [[stage_in]],
    constant PTFrameUniforms& params [[buffer(0)]],
    texture2d<float, access::read> aovDepth [[texture(0)]]
) {
    PTDepthOut out;
    uint2 coord = uint2(in.position.xy);
    if (coord.x >= params.width || coord.y >= params.height) {
        out.depth = 1.0f;
        return out;
    }

    float linearDist = aovDepth.read(coord).r;
    if (linearDist <= 1e-5f || !isfinite(linearDist)) {
        out.depth = 1.0f;
        return out;
    }

    float4 nearH = params.invViewProjMatrix * float4(in.ndc, 0.0f, 1.0f);
    float4 farH  = params.invViewProjMatrix * float4(in.ndc, 1.0f, 1.0f);
    float3 pNear = nearH.xyz / ((abs(nearH.w) > 1e-6f) ? nearH.w : 1.0f);
    float3 pFar  = farH.xyz  / ((abs(farH.w)  > 1e-6f) ? farH.w  : 1.0f);
    bool isOrtho = (params.camForwardAndOrthoFlag.w > 0.5f);
    float3 rayDir = ptCameraDirection(pFar - pNear);
    float3 rayOrigin = isOrtho ? pNear : float3(0.0f);

    float3 hitPos = rayOrigin + rayDir * linearDist;
    float4 clipPos = params.viewProjMatrix * float4(hitPos, 1.0f);
    float ndcZ = (abs(clipPos.w) > 1e-6f) ? (clipPos.z / clipPos.w) : 1.0f;
    out.depth = saturate(ndcZ);
    return out;
}

// ============================================================================
// Wavefront Path Tracer (Stream Compaction + 64-Bin Octahedral Ray Sorting)
// Separates ray intersection, shading, and shadow queries into specialized low-register
// kernels with GPU indirect dispatch to saturate Apple Silicon hardware RTUs.
// ============================================================================

struct WFChunkUniforms {
    uint stripRowStart;
    uint stripRowCount;
    uint batchCount;
    uint batchStep;
    uint maxPaths;
    uint maxShadowRays;
    uint bounceIndex;
    uint pad0;
};

struct WFRay {
    float ox, oy, oz;
    float dx, dy, dz;
};

struct WFHit {
    float dist;
    uint instIdx;       // 0xFFFFFFFFu = miss
    uint submeshIdx;
    uint primId;
    float bx, by;
};

// How far shadow rays toward a sun go. wf_shadow knows the sun by it.
constant float kPTSunReach = 1e5f;

struct WFShadowRay {
    packed_float3 origin;
    uint next;
    float4 dirAndTMax;
    packed_float3 contribution;
    uint pathId; // Only the head owns a path. Followers have ~0u.
};

static_assert(sizeof(WFShadowRay) == 48, "Wavefront shadow buffer stride");

struct WFControl {
    atomic_uint activeCount;         // offset 0
    atomic_uint nextCount;           // offset 4
    atomic_uint shadowCount;         // offset 8
    uint reserved12;                // offset 12
    uint intersectIndirect[3];       // offset 16
    uint shadeIndirect[3];           // offset 28
    uint shadowIndirect[3];          // offset 40
    uint scatterIndirect[3];         // offset 52
    uint currentActive;              // offset 64
    uint currentShadow;              // offset 68
    uint currentNext;                // offset 72
    uint reserved76;                // offset 76
    atomic_uint binCounts[64];       // offset 80
    uint binOffsets[64];             // offset 336
    atomic_uint binCursors[64];      // offset 592
    atomic_uint tieCount;            // offset 848
    uint currentTie;                 // offset 852
    uint tieIndirect[3];             // offset 856
};

// Flags packed into pathRng[pathId].w:
// bits 0..5: bounce (0..63)
// bit 6: clearStep
// bit 7: clearView
// bit 8: faded
// bits 9..10: primaryLobe (0..2)
// bits 11..12: spectralChannel + 1 (0=-1, 1=0, 2=1, 3=2)
// bits 13..16: crossings (0..15)
// bit 17: pathActive (generated by wf_raygen)
// bit 18: ray started inside the previous surface
constant uint kWFFlagWithin = 1u << 18u;
constant uint kWFFlagClearStep   = 1u << 6u;
constant uint kWFFlagClearView   = 1u << 7u;
constant uint kWFFlagFaded       = 1u << 8u;
constant uint kWFFlagPathActive  = 1u << 17u;

inline uint wfOctBin64(float3 d) {
    float invL1 = 1.0f / max(abs(d.x) + abs(d.y) + abs(d.z), 1e-8f);
    float2 p = d.xy * invL1;
    if (d.z < 0.0f) {
        float2 s = select(float2(-1.0f), float2(1.0f), p >= 0.0f);
        p = (1.0f - abs(p.yx)) * s;
    }
    float2 uv = saturate(p * 0.5f + 0.5f);
    uint bx = min(uint(uv.x * 8.0f), 7u);
    uint by = min(uint(uv.y * 8.0f), 7u);
    return (by << 3u) | bx;
}

inline void wfEmitShadowRaySIMD(
    bool emit,
    float3 origin, thread uint& tail,
    float3 dir, float tmax,
    float3 contrib, uint pathId,
    uint maxShadowRays,
    device WFControl* ctrl,
    device WFShadowRay* shadowQueue,
    uint simdLane
) {
    uint flag = emit ? 1u : 0u;
    uint laneOffset = simd_prefix_exclusive_sum(flag);
    uint groupCount = simd_sum(flag);
    uint base = 0u;
    if (groupCount > 0u && simdLane == 0u) {
        base = atomic_fetch_add_explicit(&ctrl->shadowCount, groupCount, memory_order_relaxed);
    }
    base = simd_broadcast_first(base);
    if (emit) {
        uint idx = base + laneOffset;
        if (idx < maxShadowRays) {
            WFShadowRay sr;
            sr.origin = packed_float3(origin);
            sr.next = ~0u;
            sr.dirAndTMax = float4(dir, tmax);
            sr.contribution = packed_float3(contrib);
            sr.pathId = tail == ~0u ? pathId : ~0u;
            shadowQueue[idx] = sr;
            // A single shading lane owns this path. Queue indices increase
            // in emission order, even when other SIMD groups interleave.
            if (tail != ~0u) shadowQueue[tail].next = idx;
            tail = idx;
        }
    }
}

// Reset control block before each sub-strip (1 threadgroup of 64 threads)
kernel void wf_init_strip(
    uint tid [[thread_position_in_threadgroup]],
    device WFControl* ctrl [[buffer(16)]]
) {
    if (tid == 0u) {
        atomic_store_explicit(&ctrl->activeCount, 0u, memory_order_relaxed);
        atomic_store_explicit(&ctrl->nextCount, 0u, memory_order_relaxed);
        atomic_store_explicit(&ctrl->shadowCount, 0u, memory_order_relaxed);
        atomic_store_explicit(&ctrl->tieCount, 0u, memory_order_relaxed);
        ctrl->currentActive = 0u;
        ctrl->currentShadow = 0u;
        ctrl->currentNext = 0u;
        ctrl->currentTie = 0u;
    }
    if (tid < 64u) {
        atomic_store_explicit(&ctrl->binCounts[tid], 0u, memory_order_relaxed);
    }
}

// Stage 1 (Fused Bounce 0): Primary raygen + coherent primary intersection + inline bounce-0 shadow rays +
// BSDF sampling + SIMD compaction & 64-bin octahedral bucketing of surviving bounce-1 rays.
// Eliminates ~21 GB of bounce-0 DRAM traffic and atomic shadow CAS contention!
kernel void wf_bounce0(
    uint3 tid3 [[thread_position_in_grid]],
    uint simdLane [[thread_index_in_simdgroup]],
    constant PTFrameUniforms& params [[buffer(0)]],
    instance_acceleration_structure tlas [[buffer(1)]],
    device const PTVertex* vertices [[buffer(2)]],
    device const uint* indices [[buffer(3)]],
    device const PTSubmeshMeta* submeshes [[buffer(4)]],
    device const PTInstanceMeta* instances [[buffer(5)]],
    device const PTMaterial* materials [[buffer(6)]],
    device const PTLightUniform* lights [[buffer(7)]],
    constant WFChunkUniforms& wf [[buffer(8)]],
    device const float2* coordinates [[buffer(9)]],
    device const uint2* tiles [[buffer(10)]],
    device const uint* lightExtra [[buffer(15)]],
    device const float* skyAim [[buffer(13), function_constant(kAimedSky)]],
    device WFControl* ctrl [[buffer(16)]],
    device WFRay* raysB [[buffer(18)]],
    device uint* queueB [[buffer(20)]],
    device uchar* rayBins [[buffer(21)]],
    device float4* pathRadiance [[buffer(23)]],
    device float4* pathThroughput [[buffer(24)]],
    device uint4* pathRng [[buffer(25)]],
    device float4* pathAux [[buffer(26)]],
    device float4* pathInside [[buffer(27)]],
    device half4* pathAov [[buffer(29)]],
    device float* pathDepth [[buffer(30)]],
    texture2d<float, access::read> accumBeauty [[texture(0)]],
    texture2d<float, access::read> aovAlbedo [[texture(1)]],
    texture2d<float, access::sample> hdriTex [[texture(4)]],
    texture2d_array<float, access::sample> baseColorArray [[texture(5)]],
    texture2d_array<float, access::sample> normalArray [[texture(6)]],
    texture2d_array<float, access::sample> metallicRoughnessArray [[texture(7)]],
    texture2d_array<float, access::sample> emissiveArray [[texture(8)]],
    texture2d_array<float, access::sample> occlusionArray [[texture(12)]],
    sampler hdriSampler [[sampler(0)]],
    sampler texSampler [[sampler(1)]]
) {
#pragma METAL fp math_mode(relaxed)
    const bool inBounds = (tid3.x < params.width && tid3.y < wf.stripRowCount && tid3.z < wf.batchCount);
    const uint2 gid = uint2(tid3.x, wf.stripRowStart + tid3.y);
    const uint localPixelIdx = tid3.y * params.width + tid3.x;
    const uint pathId = localPixelIdx * wf.batchCount + tid3.z;

    const bool units = (params.passInfo.w & 1u) != 0u;
    const bool calibrated = params.passInfo.w != 0u;
    const float nearRay = calibrated ? 5e-5f : 1e-3f;
    const uint maxBounces = clamp(params.maxBounces, 1u, 16u);
    const uint minAdaptiveSamples = units ? 256u :
        ((kHasEnvEffects && (params.camRightAndLensRadius.w > 1e-6f || params.shutterParams.x > 1e-4f)) ? 24u : 16u);

    bool alive = false;
    WFRay nextRayOut;
    uchar outBin = 0u;

    if (inBounds && pathId < wf.maxPaths) do {
        if (params.sampleIndex >= minAdaptiveSamples) {
            float4 accB = accumBeauty.read(gid);
            float4 accA = aovAlbedo.read(gid);
            float prevMeanLum = ptLuminance(accB.rgb);
            float relStdErr = accA.a / (sqrt(float(params.sampleIndex)) * max(prevMeanLum, 0.08f));
            if (accA.a < 65504.0f && relStdErr < 0.0075f && !(prevMeanLum < 0.01f && accB.a > 0.0f && params.sampleIndex < 128u)) {
                pathRng[pathId].w = 0u;
                break;
            }
        }

        const uint2 pixel = gid + params.tileInfo.xy;
        const uint2 film = params.tileInfo.zw;
        const bool isOrtho = (params.camForwardAndOrthoFlag.w > 0.5f);
        const bool transparentBg = (params.backgroundAndAlpha.w > 0.5f);
        const bool hdriVisible = (params.hdriParams.y > 0.5f);
        const float hdriRot = params.hdriParams.x;
        const float ambientIntensity = params.hdriParams.z;

        const uint curSample = params.sampleIndex + tid3.z;
        const uint sequence = (wf.batchStep == 1u) ? (curSample + params.passInfo.z) : (curSample * wf.batchStep + params.passInfo.z);
        uint rng = pcgHash(pixel.x + pixel.y * 4099u + sequence * 104729u + params.seed * 65537u + 17u);
        uint dimension = 0xb02952adu ^ (pixel.x * 0x316c6d29u) ^ (pixel.y * 0xa2ea4207u)
            ^ ((sequence >> 8u) * 0xb7592639u) ^ params.seed;

        float2 jitter = stratifiedSubpixelJitter(pixel, sequence, params.seed);
        if (units) jitter = ptCameraResponse(jitter);
        float2 uv = (float2(as_type<int2>(pixel)) + jitter) / float2(film);
        float2 ndc = float2(uv.x * 2.0f - 1.0f, 1.0f - uv.y * 2.0f);

        float4 nearH = params.invViewProjMatrix * float4(ndc, 0.0f, 1.0f);
        float4 farH  = params.invViewProjMatrix * float4(ndc, 1.0f, 1.0f);
        float3 pNear = nearH.xyz / ((abs(nearH.w) > 1e-6f) ? nearH.w : 1.0f);
        float3 pFar  = farH.xyz  / ((abs(farH.w)  > 1e-6f) ? farH.w  : 1.0f);

        if (kHasEnvEffects) {
            float shutter = params.shutterParams.x;
            if (shutter > 1e-4f) {
                float tShutter = rngNextFloat(rng) * shutter;
                float4 nearH1 = params.nextInvViewProjMatrix * float4(ndc, 0.0f, 1.0f);
                float4 farH1  = params.nextInvViewProjMatrix * float4(ndc, 1.0f, 1.0f);
                float3 pNear1 = nearH1.xyz / ((abs(nearH1.w) > 1e-6f) ? nearH1.w : 1.0f);
                float3 pFar1  = farH1.xyz  / ((abs(farH1.w)  > 1e-6f) ? farH1.w  : 1.0f);
                pNear = mix(pNear, pNear1, tShutter);
                pFar  = mix(pFar,  pFar1,  tShutter);
            }
        }

        float3 rayDir = ptCameraDirection(pFar - pNear);
        float3 rayOrigin = (isOrtho ? pNear : float3(0.0f)) + params.rayOriginOffset.xyz;

        if (kHasEnvEffects) {
            bool panorama = params.shutterParams.y > 0.5f;
            float eye = params.shutterParams.z;
            if (panorama || eye != 0.0f) {
                float3 right = params.camRightAndLensRadius.xyz;
                float3 forward = params.camForwardAndOrthoFlag.xyz;
                float focus = params.shutterParams.w / max(1e-6f, dot(forward, rayDir));
                if (panorama) {
                    float longitude = (uv.x - 0.5f) * (2.0f * kPTPi);
                    float latitude = (0.5f - uv.y) * kPTPi;
                    float3 horizontal = forward * cos(longitude) + right * sin(longitude);
                    right = right * cos(longitude) - forward * sin(longitude);
                    rayDir = horizontal * cos(latitude) + params.camUpAndFocusDistance.xyz * sin(latitude);
                    rayOrigin = params.rayOriginOffset.xyz;
                    focus = params.shutterParams.w;
                }
                float3 shift = right * eye;
                rayOrigin += shift;
                rayDir = ptSafeNormalize(rayDir * focus - shift, rayDir);
            }
            float lensRadius = params.camRightAndLensRadius.w;
            if (!isOrtho && !panorama && lensRadius > 1e-6f) {
                float3 camRight = params.camRightAndLensRadius.xyz;
                float3 camUp = params.camUpAndFocusDistance.xyz;
                float3 camForward = params.camForwardAndOrthoFlag.xyz;
                float focusDist = params.camUpAndFocusDistance.w;
                float cosView = max(dot(rayDir, camForward), 1e-4f);
                float3 focusPoint = rayOrigin + rayDir * (focusDist / cosView);
                float2 disk = sampleCinemaAperture7Blade(rngNextFloat(rng), rngNextFloat(rng), rngNextFloat(rng)) * lensRadius;
                rayOrigin += camRight * disk.x + camUp * disk.y;
                rayDir = ptSafeNormalize(focusPoint - rayOrigin, rayDir);
            }
        }

        intersector<triangle_data, curve_data, instancing> inter;
        inter.assume_geometry_type(geometry_type::triangle | geometry_type::curve);
        inter.force_opacity(forced_opacity::opaque);
        inter.accept_any_intersection(false);

        intersector<triangle_data, curve_data, instancing> shadowInter;
        shadowInter.assume_geometry_type(geometry_type::triangle | geometry_type::curve);
        shadowInter.force_opacity(forced_opacity::opaque);
        shadowInter.accept_any_intersection(true);

        float3 throughput = float3(1.0f);
        float3 radiance = float3(0.0f);
        float alpha = 1.0f;
        float3 starWay = kHasEnvEffects ? rayDir : float3(0.0f);
        uint crossings = 0u;
        bool faded = false;

        bool didHit = false;
        bool exhaustedPortal = false;
        intersector<triangle_data, curve_data, instancing>::result_type hit;
        uint hitInstIdx = 0u, hitSubmeshIdx = 0u;
        float4 hitBaseColor = float4(1.0f);

        uint maxPortals = kHasExtendedBSDF ? kPTMaxPortalCrossings : 0u;
        for (uint pIter = 0u; pIter <= maxPortals; ++pIter) {
            didHit = false;
            if (params.hasGeometry != 0u) {
                ray r;
                r.origin = rayOrigin;
                r.direction = rayDir;
                float2 interval = pIter == 0u ? ptCameraInterval(params) : float2(1e-4f, 1e6f);
                r.min_distance = interval.x;
                r.max_distance = interval.y;

                if (!kSettleTies && !kHasAlphaShadow) {
                    hit = ptSurfaceHit(inter.intersect(r, tlas, 0xFFu));
                    if (hit.type == intersection_type::triangle) {
                        hitInstIdx = hit.instance_id;
                        device const PTInstanceMeta& instRef = instances[hitInstIdx];
                        uint geomIdx = min(hit.geometry_id, max(instRef.submeshCount, 1u) - 1u);
                        hitSubmeshIdx = instRef.submeshBaseIndex + geomIdx;
                        if (pIter == 0u) {
                            ptPrimaryInterior(r, tlas, instances[hitInstIdx], hitSubmeshIdx, materials, vertices, indices, submeshes, hit);
                            ptResolveEdge(r, tlas, instances[hitInstIdx], submeshes[hitSubmeshIdx], vertices, indices, submeshes, hit);
                        }
                        PTSubmeshMeta smRef = submeshes[hitSubmeshIdx];
                        device const PTMaterial& matRef = materials[smRef.materialIndex];
                        hitBaseColor = matRef.baseColor * ptInstanceColor(instRef, matRef.maps.drawn.z)
                            * ptPointColor(matRef.maps.pointColor, coordinates, smRef, hit.primitive_id, hit.triangle_barycentric_coord, indices);
                        didHit = true;
                    }
                } else {
                    float tie = 0.0f;
                    for (uint maskStep = 0u; maskStep < kPTMaxSheets; ++maskStep) {
                        bool passed = kSettleTies && tie > 0.0f;
                        if (!passed) {
                            hit = ptSurfaceHit(inter.intersect(r, tlas, 0xFFu));
                            if (hit.type != intersection_type::triangle) break;
                        }
                        hitInstIdx = hit.instance_id;
                        uint geomIdx = min(hit.geometry_id, max(instances[hitInstIdx].submeshCount, 1u) - 1u);
                        hitSubmeshIdx = instances[hitInstIdx].submeshBaseIndex + geomIdx;
                        if (pIter == 0u && maskStep == 0u) {
                            ptPrimaryInterior(r, tlas, instances[hitInstIdx], hitSubmeshIdx, materials, vertices, indices, submeshes, hit);
                            ptResolveEdge(r, tlas, instances[hitInstIdx], submeshes[hitSubmeshIdx], vertices, indices, submeshes, hit);
                        }
                        if (kSettleTies && !passed && ptOverlaps(submeshes[hitSubmeshIdx], hit.primitive_id, submeshes)) tie = hit.distance;
                        if (kSettleTies && tie > 0.0f) {
                            if (!ptSettleTie(r, tie, passed, tlas, instances, submeshes, materials, hit)) {
                                r.min_distance = tie + max(1e-4f, tie * 1e-4f);
                                tie = 0.0f;
                                --maskStep; // Finishing a stack did not visit another sheet.
                                continue;
                            }
                            hitInstIdx = hit.instance_id;
                            geomIdx = min(hit.geometry_id, max(instances[hitInstIdx].submeshCount, 1u) - 1u);
                            hitSubmeshIdx = instances[hitInstIdx].submeshBaseIndex + geomIdx;
                        }
                        PTSubmeshMeta smRef = submeshes[hitSubmeshIdx];
                        device const PTMaterial& matRef = materials[smRef.materialIndex];
                        hitBaseColor = matRef.baseColor * ptInstanceColor(instances[hitInstIdx], matRef.maps.drawn.z)
                            * ptPointColor(matRef.maps.pointColor, coordinates, smRef, hit.primitive_id, hit.triangle_barycentric_coord, indices);
                        if (kHasAlphaShadow && (matRef.materialFlags & (kPTMatFlagAlphaMask | kPTBlend)) != 0u) {
                            float2 mUV = ptInterpolateHitUV(matRef.maps.base, coordinates, smRef, hit.primitive_id, hit.triangle_barycentric_coord, vertices, indices);
                            float texAlpha = (matRef.baseColorTexIndex >= 0) ? sampleSurfaceMap(baseColorArray, texSampler, mUV, matRef.maps.base, tiles).a : 1.0f;
                            float hitAlpha = saturate(hitBaseColor.a * texAlpha);
                            faded = faded || ((matRef.materialFlags & kPTBlend) != 0u && hitAlpha > 0.004f && hitAlpha < 0.996f);
                            bool passes = (matRef.materialFlags & kPTBlend) != 0u ? rngNextFloat(rng) >= hitAlpha : hitAlpha < matRef.emissiveAndCutoff.w;
                            if (passes && maskStep + 1u < kPTMaxSheets) {
                                if (kSettleTies && tie > 0.0f) continue;
                                r.min_distance = hit.distance + max(1e-4f, hit.distance * 1e-4f);
                                continue;
                            }
                        }
                        didHit = true;
                        break;
                    }
                }
            }

            if (kHasExtendedBSDF && didHit && (materials[submeshes[hitSubmeshIdx].materialIndex].materialFlags & kPTRayPortal) != 0u) {
                if (crossings < kPTMaxPortalCrossings) {
                    device const PTMaterial& pMat = materials[submeshes[hitSubmeshIdx].materialIndex];
                    ++crossings;
                    float3 entry = rayOrigin + rayDir * hit.distance;
                    rayOrigin = entry * pMat.pbrParams.xyz + pMat.emissiveAndCutoff.xyz;
                    if (any(pMat.sheenParams.xyz != float3(0.0f))) starWay = rayDir = pMat.sheenParams.xyz;
                    throughput *= pMat.subsurfaceColorAndFactor.xyz;
                    continue;
                } else {
                    exhaustedPortal = true;
                    didHit = false;
                    break;
                }
            }
            break;
        }

        if (!didHit) {
            if (exhaustedPortal) {
                pathRadiance[pathId] = float4(0.0f, 0.0f, 0.0f, 1.0f);
                pathAov[pathId * 3u + 0u] = half4(0.0h);
                pathAov[pathId * 3u + 1u] = half4(0.0h);
                pathDepth[pathId] = 0.0f;
                pathRng[pathId].w = kWFFlagPathActive;
            } else {
                float3 primaryAlbedo = float3(0.0f);
                if (transparentBg) {
                    alpha = crossings == 0u ? 0.0f : 1.0f - dot(throughput, float3(1.0f / 3.0f));
                } else {
                    float3 sky = hdriVisible
                        ? sample_hdri_equirect(hdriTex, hdriSampler, rayDir, hdriRot) + (kHasEnvEffects ? ptNightStars(rayDir, true, params) : float3(0.0f))
                        : params.backgroundAndAlpha.rgb;
                    if (kHasEnvEffects && params.fogColorAndDensity.w > 1e-6f) {
                        float skyFog = ptComputeHeightFogFactor(rayOrigin, rayDir, 60.0f, params.fogColorAndDensity, params.fogHeightParams);
                        sky = mix(sky, params.fogColorAndDensity.rgb, skyFog);
                        radiance += throughput * ptSunbeams(rayOrigin, rayDir, 60.0f, skyFog, units, nearRay, rng, params, tlas, vertices, indices, submeshes,
                                    instances, materials, lights, lightExtra, coordinates, tiles, baseColorArray, metallicRoughnessArray, texSampler);
                    }
                    radiance += throughput * sky;
                    primaryAlbedo = saturate(sky);
                }
                pathRadiance[pathId] = float4(radiance, alpha);
                pathAov[pathId * 3u + 0u] = half4(half3(primaryAlbedo), 0.0h);
                pathAov[pathId * 3u + 1u] = half4(0.0h);
                pathDepth[pathId] = 0.0f;
                pathRng[pathId].w = kWFFlagPathActive | (faded ? kWFFlagFaded : 0u);
            }
            break;
        }

        device const PTInstanceMeta& inst = instances[hitInstIdx];
        PTSubmeshMeta sm = submeshes[hitSubmeshIdx];
        device const PTMaterial& mat = materials[sm.materialIndex];
        // Copies that share a material differ, as in pathtrace_rows_kernel.
        const CopyLook own = ptCopyLook(inst, mat.maps.drawn.z);
        const float2 slide = own.slide.xy;

        uint triBase = sm.indexOffset + hit.primitive_id * 3u;
        uint i0 = indices[triBase + 0u];
        uint i1 = indices[triBase + 1u];
        uint i2 = indices[triBase + 2u];
        PTVertex v0 = vertices[sm.vertexOffset + i0];
        PTVertex v1 = vertices[sm.vertexOffset + i1];
        PTVertex v2 = vertices[sm.vertexOffset + i2];

        float2 bary = hit.triangle_barycentric_coord;
        float fiberRadius = 0.0f;
        float w0 = max(0.0f, 1.0f - bary.x - bary.y);
        float3 localPos = v0.positionAndU.xyz * w0 + v1.positionAndU.xyz * bary.x + v2.positionAndU.xyz * bary.y;
        float3 localN   = v0.normalAndV.xyz   * w0 + v1.normalAndV.xyz   * bary.x + v2.normalAndV.xyz   * bary.y;
        float3 worldP = (inst.modelMatrix * float4(localPos, 1.0f)).xyz;

        float3 edgeA = (inst.modelMatrix * float4(v1.positionAndU.xyz - v0.positionAndU.xyz, 0.0f)).xyz;
        float3 edgeB = (inst.modelMatrix * float4(v2.positionAndU.xyz - v0.positionAndU.xyz, 0.0f)).xyz;
        if (ptIsCurve(sm)) {
            fiberRadius = mix(v0.positionAndU.w, v1.positionAndU.w, bary.x);
            v0.positionAndU.w = v1.positionAndU.w = v2.positionAndU.w = 0.5f;
            ptCurveFrame(inst.modelMatrix, float3x3(inst.normalMatrixCol0.xyz, inst.normalMatrixCol1.xyz, inst.normalMatrixCol2.xyz),
                         v0, v1, bary.x, rayOrigin + rayDir * hit.distance, worldP, localPos, localN, edgeA, edgeB);
        }
        float3 face = cross(edgeA, edgeB);
        float major = max(max(abs(face.x), abs(face.y)), abs(face.z));
        float3 geomN = ptSafeNormalize(face / max(major, 1e-30f), float3(0.0f, 1.0f, 0.0f));
        if ((inst.flags & kPTInstFlagNegativeScale) != 0u) geomN = -geomN;

        float3x3 normalMat = float3x3(inst.normalMatrixCol0.xyz, inst.normalMatrixCol1.xyz, inst.normalMatrixCol2.xyz);
        float3 smoothN = ptSafeNormalize(normalMat * localN, geomN);
        bool frontFace = (dot(rayDir, geomN) < 0.0f);
        float3 Ng = frontFace ? geomN : -geomN;
        float3 N = (dot(smoothN, Ng) >= 0.0f) ? smoothN : -smoothN;
        float3 V = -rayDir;
        if (dot(N, V) < 1e-4f && (!calibrated || (kHasExtendedBSDF && mat.coatTransParams.z > 0.0f))) N = Ng;

        if (mat.normalTexIndex >= 0) {
            float2 uv0 = mapUV(mat.maps.normal, i0, float2(v0.positionAndU.w, v0.normalAndV.w), coordinates);
            float2 uv1 = mapUV(mat.maps.normal, i1, float2(v1.positionAndU.w, v1.normalAndV.w), coordinates);
            float2 uv2 = mapUV(mat.maps.normal, i2, float2(v2.positionAndU.w, v2.normalAndV.w), coordinates);
            float2 duv1 = uv1 - uv0, duv2 = uv2 - uv0;
            float det = duv1.x * duv2.y - duv1.y * duv2.x;
            float3 triT, triB;
            if (abs(det) > 1e-8f) {
                float invDet = 1.0f / det;
                float3 rawT = (edgeA * duv2.y - edgeB * duv1.y) * invDet;
                float3 rawB = (edgeB * duv1.x - edgeA * duv2.x) * invDet;
                triT = ptSafeNormalize(rawT - N * dot(rawT, N), float3(1.0f, 0.0f, 0.0f));
                triB = cross(N, triT) * ((dot(cross(N, triT), rawB) < 0.0f) ? -1.0f : 1.0f);
            } else {
                ptMakeOrthoBasis(N, triT, triB);
            }
            float3 nSample = sampleSurfaceMap(normalArray, texSampler,
                slide + ptInterpolateHitUV(mat.maps.normal, coordinates, sm, hit.primitive_id, bary, vertices, indices), mat.maps.normal, tiles).xyz;
            float nScale = max(mat.pbrParams.w, 0.0f);
            if (kHasExtendedBSDF && mat.maps.skin.x > 0.0f) nScale *= abs(mat.maps.skin.w) - 1.0f;
            float3 nTS = ptSafeNormalize(float3((nSample.xy * 2.0f - 1.0f) * nScale, nSample.z * 2.0f - 1.0f), float3(0.0f, 0.0f, 1.0f));
            float3 mappedN = ptSafeNormalize(triT * nTS.x + triB * nTS.y + N * nTS.z, N);
            if (dot(mappedN, Ng) > 0.0f && dot(mappedN, V) > 1e-4f) N = mappedN;
        }

        float4 texSample = (mat.baseColorTexIndex >= 0)
            ? sampleSurfaceMap(baseColorArray, texSampler,
                slide + ptInterpolateHitUV(mat.maps.base, coordinates, sm, hit.primitive_id, bary, vertices, indices), mat.maps.base, tiles)
            : float4(1.0f);
        float3 baseColor = saturate(hitBaseColor.rgb * texSample.rgb);
        if (mat.edgeTint.w > 0.0f) {
            float x = 1.0f - saturate(abs(dot(N, V)));
            baseColor = mix(baseColor, mat.edgeTint.rgb, x*x*x*x*x);
        }
        float surroundings = 1.0f;
        if (mat.maps.occlusion.z > 0u || mat.maps.occlusion.w != 0xffffffffu) {
            float2 aoUV = slide + ptInterpolateHitUV(mat.maps.occlusion, coordinates, sm, hit.primitive_id, bary, vertices, indices);
            surroundings = mix(1.0f, sampleSurfaceMap(occlusionArray, texSampler, aoUV, mat.maps.occlusion, tiles).r, saturate(mat.pbrParams.z));
        }
        float3 emissiveTex = (mat.emissiveTexIndex >= 0)
            ? sampleSurfaceMap(emissiveArray, texSampler,
                slide + ptInterpolateHitUV(mat.maps.emission, coordinates, sm, hit.primitive_id, bary, vertices, indices), mat.maps.emission, tiles).rgb
            : float3(1.0f);
        float3 emissive = max(mat.emissiveAndCutoff.rgb * emissiveTex, float3(0.0f));
        float skinMask = 1.0f;
        float metallic = saturate(mat.pbrParams.x);
        float roughness = clamp(mat.pbrParams.y, 0.02f, 1.0f);
        if (mat.metallicRoughnessTexIndex >= 0) {
            float4 mrSample = sampleSurfaceMap(metallicRoughnessArray, texSampler,
                slide + ptInterpolateHitUV(mat.maps.combined, coordinates, sm, hit.primitive_id, bary, vertices, indices), mat.maps.combined, tiles);
            roughness = clamp(roughness * mrSample.g, 0.02f, 1.0f);
            metallic = saturate(metallic * mrSample.b);
            skinMask = mrSample.r;
        }
        roughness = clamp(roughness * own.roughness, 0.02f, 1.0f);
        float clearcoat = kHasExtendedBSDF ? saturate(mat.coatTransParams.x) : 0.0f;
        float clearcoatRoughness = kHasExtendedBSDF ? clamp(mat.coatTransParams.y, 0.02f, 1.0f) : 0.02f;
        float transmission = kHasExtendedBSDF ? (saturate(mat.coatTransParams.z) * (1.0f - metallic)) : 0.0f;
        float ior = max(mat.coatTransParams.w, 1.01f);
        float3 sheenColor = kHasExtendedBSDF ? max(mat.sheenParams.rgb, float3(0.0f)) : float3(0.0f);
        float sheenRoughness = kHasExtendedBSDF ? clamp(mat.sheenParams.w, calibrated ? 0.2f : 0.05f, 1.0f) : 0.5f;
        float iridFactor = kHasExtendedBSDF ? saturate(mat.iridescenceFactor) : 0.0f;
        float iridThicknessNM = kHasExtendedBSDF ? clamp(mat.iridescenceThicknessNM, 100.0f, 1200.0f) : 420.0f;
        float sssFactor = kHasExtendedBSDF ? (saturate(mat.subsurfaceColorAndFactor.w) * (1.0f - metallic) * (1.0f - transmission)) : 0.0f;
        float skinAmount = 0.0f;
        if (kHasExtendedBSDF && mat.maps.skin.x > 0.0f) {
            if (frontFace) skinAmount = sssFactor * (mat.maps.skin.w < 0.0f ? skinMask : 1.0f);
            sssFactor = 0.0f;
        }
        float3 sssColor = kHasExtendedBSDF ? max(mat.subsurfaceColorAndFactor.rgb, float3(0.02f)) : float3(0.02f);

        if (kHasPatterns) {
            uint ptPatternCode = (mat.materialFlags >> 8u) & 0xFFu;
            if (ptPatternCode != 0u) {
                float ptPatternScale = float(mat.materialFlags >> 16u) * 0.01f;
                float3 objScale = float3(length(inst.modelMatrix[0].xyz), length(inst.modelMatrix[1].xyz), length(inst.modelMatrix[2].xyz));
                float3 metricPos = localPos * objScale + own.slide * (kCopySlide / max(ptPatternScale, 0.01f));
                emissive += ptApplyProceduralSurfacePattern(ptPatternCode, ptPatternScale, metricPos, baseColor, roughness);
                N = ptApplyProceduralSurfaceBump(ptPatternCode, ptPatternScale, metricPos, inst.modelMatrix, N, Ng, V);
            }
        }
        if (calibrated && transmission == 0.0f) N = ptAdjustedGlossNormal(N, V, Ng);

        // Primary AOVs
        // Alpha is private per-path scratch, resolve reads only RGB.
        bool throughClear = params.sampling.w != 0u && transmission >= 0.99f && roughness <= 0.12f;
        pathAov[pathId * 3u + 0u] = half4(half3(max(baseColor, saturate(emissive))), throughClear ? 1.0h : 0.0h);
        pathAov[pathId * 3u + 1u] = half4(half3(N), 1.0h);
        pathDepth[pathId] = hit.distance;

        const bool traveledInside = kHasExtendedBSDF && !frontFace && (mat.materialFlags & kPTOpenSurface) == 0u;
        const float tintDepth = kHasExtendedBSDF ? as_type<float>(mat.maps.pointColor.y) : 0.0f;
        if (kHasExtendedBSDF) {
            if (!calibrated && traveledInside && transmission > 1e-3f && tintDepth <= 0.0f) {
                throughput *= exp(-(-log(max(baseColor, float3(0.02f))) * 0.45f) * max(hit.distance, 0.0f));
            }
        }
        if (kHasEnvEffects && params.fogColorAndDensity.w > 1e-6f) {
            float hitFog = ptComputeHeightFogFactor(rayOrigin, rayDir, hit.distance, params.fogColorAndDensity, params.fogHeightParams);
            if (hitFog > 1e-5f) {
                radiance += throughput * params.fogColorAndDensity.rgb * hitFog;
                radiance += throughput * ptSunbeams(rayOrigin, rayDir, hit.distance, hitFog, units, nearRay, rng, params, tlas, vertices, indices, submeshes,
                            instances, materials, lights, lightExtra, coordinates, tiles, baseColorArray, metallicRoughnessArray, texSampler);
                throughput *= (1.0f - hitFog);
            }
        }

        float3 T, B;
        ptMakeOrthoBasis(N, T, B);
        float3 fiberAxis = T;
        if (kHasExtendedBSDF) {
            if (mat.maps.closure.x > 0.0f || mat.maps.closure.z > 0.0f) {
                T = ptSafeNormalize(edgeA - N * dot(N, edgeA), T);
                B = cross(N, T);
            }
            if (mat.maps.closure.y > 0.0f) {
                float tr = exp(-mat.maps.closure.y / max(0.05f, abs(dot(N, V))));
                radiance += throughput * baseColor * (1.0f - tr);
                throughput *= tr;
            }
            if (mat.maps.closure.z > 0.0f) {
                fiberAxis = ptFiberAxis(v0, v1, v2, edgeA, edgeB, N, T);
                if (ptIsCurve(sm)) fiberAxis = ptSafeNormalize(edgeB, T);
            }
        }
        if (any(emissive > float3(0.0f))) radiance += throughput * emissive;

        float4 energy = calibrated ? ptSurfaceEnergy(dot(V, N), roughness, ior, baseColor, metallic) : float4(1.0f);
        float3 magnitude = abs(worldP);
        float pScale = max(max(magnitude.x, magnitude.y), max(magnitude.z, hit.distance));
        float offset = calibrated ? max(nearRay, pScale * 1e-6f) : max(1e-3f, hit.distance * 1e-4f);
        float insideOffset = calibrated ? offset : max(1.5e-3f, hit.distance * 1.5e-4f);
        float3 shadowOrigin = worldP + Ng * offset;
        const bool outside = frontFace || ((mat.materialFlags & kPTOpenSurface) != 0u && transmission == 0.0f);
        bool allowNEE = outside && (calibrated || transmission < 0.99f || clearcoat > 1e-3f || roughness > 0.08f);

        // Inline Bounce-0 NEE with coherent hardware shadow rays (ZERO shadowQueue DRAM traffic / ZERO atomics!)
        if (allowNEE && params.lightCount > 0u) {
            PTLightChoice choice;
            if (kShapedLights) choice = ptChooseLights(lightExtra, lights, params.lightCount, sm.lightMask, units, worldP, N, 8u,
                                                       params.lightCount > lightExtra[3] ? rngNextFloat(rng) : 0.0f);
            uint rounds = kShapedLights && choice.some ? choice.count : params.lightCount;
            for (uint n = 0u; n < rounds; ++n) {
                const uint li = kShapedLights && choice.some ? choice.light[n] : n;
                if (kShapedLights ? !ptReceives(lightExtra, sm.lightMask, li) : (sm.lightMask & (1u << li)) == 0u) continue;
                PTLightUniform light = lights[li];
                uint kind = uint(light.positionAndKind.w + 0.5f);
                float3 lightColor = light.colorAndIntensity.rgb;
                float intensity = light.colorAndIntensity.w;
                if (units) intensity = radiantIntensity(kind, intensity, light.spotParams.xy);
                float panelShare = 1.0f;
                if (kShapedLights) {
                    if (choice.some) lightColor *= choice.share[n];
                    if (kind == 3u) panelShare = ptPanelShare(ptLightShape(lightExtra, li));
                    if (units) intensity /= panelShare;
                }
                if (intensity <= 0.0f) continue;

                float areaPDF = 0.0f;
                bool glossyRay = calibrated && ptGlossVisibilitySupported(units, params.hasAlphaMask) && kind == 3u && roughness < 0.32f &&
                    mat.maps.closure.x == 0.0f && mat.maps.closure.z == 0.0f && clearcoat == 0.0f && iridFactor == 0.0f && all(sheenColor == float3(0.0f));
                float3 L;
                float attenuation = 1.0f;
                float shadowMaxDist = 1e5f;

                if (kind == 0u) {
                    L = ptSafeNormalize(-light.directionAndRange.xyz, float3(0.0f, 1.0f, 0.0f));
                    if (kShapedLights && ptLightShape(lightExtra, li).size > 0.0f)
                        attenuation = ptAimInCone(L, ptLightShape(lightExtra, li).size, ptSamplePair(rng, dimension, sequence, calibrated));
                } else if (kind == 3u) {
                    float areaW = light.spotParams.x;
                    float areaH = light.spotParams.y;
                    float3 areaDir = ptSafeNormalize(light.directionAndRange.xyz, float3(0.0f, -1.0f, 0.0f));
                    float3 areaRight, areaUp;
                    ptAreaFrame(areaDir, light.spotParams.w, areaRight, areaUp);
                    if (glossyRay) {
                        float nv = max(dot(V, N), 1e-4f);
                        float a = max(roughness * roughness, 0.0025f);
                        float2 draw = ptSamplePair(rng, dimension, sequence, calibrated);
                        float3 localH = sampleGGXVNDF(float3(dot(V, T), dot(V, B), nv), a, draw.x, draw.y);
                        float3 H = ptSafeNormalize(T * localH.x + B * localH.y + N * localH.z, N);
                        float3 R = reflect(-V, H);
                        float incidence = -dot(R, areaDir);
                        float nl = dot(R, N);
                        if (incidence > 1e-5f && nl > 0.0f && dot(R, Ng) > 0.0f) {
                            float t = dot(worldP - light.positionAndKind.xyz, areaDir) / incidence;
                            float3 rel = worldP + t * R - light.positionAndKind.xyz;
                            if (t > 3.0f * nearRay && abs(dot(rel, areaRight)) < areaW * 0.5f && abs(dot(rel, areaUp)) < areaH * 0.5f &&
                                (!kShapedLights || ptOnPanel(ptLightShape(lightExtra, li), float2(dot(rel, areaRight) / areaW, dot(rel, areaUp) / areaH)))) {
                                float3 F = ptSurfaceFresnel(saturate(dot(V, H)), baseColor, metallic, ior);
                                if (transmission > 1e-3f) F = mix(F, float3(ptInterfaceReflectance(dot(V, H), 1.0f / ior)), transmission);
                                float weight = ptGGXG2OverG1(nv, nl, a) * ptPowerWeight(ptGlossPDF(dot(N, H), nv, a), t * t / (areaW * areaH * panelShare * incidence));
                                if (light.directionAndRange.w > 0.0f) {
                                    float q = t / light.directionAndRange.w;
                                    float w = saturate(1.0f - q * q * q * q);
                                    weight *= w * w;
                                }
                                float3 reflected = throughput * lightColor * intensity * F * energy.rgb * weight;
                                if (kShapedLights)
                                    reflected *= ptLightPattern(lightExtra, ptLightShape(lightExtra, li), 3u, -R, float2(dot(rel, areaRight) / areaW, dot(rel, areaUp) / areaH));
                                ray testRay;
                                testRay.origin = shadowOrigin;
                                testRay.direction = R;
                                testRay.min_distance = nearRay;
                                testRay.max_distance = t - 2.0f * nearRay;
                                float3 visibility = 1.0f;
                                if (light.spotParams.z > 0.5f) {
                                    if ((params.hasAlphaMask & 4u) != 0u) {
                                        if (!ptFiberVisibility(testRay, units, tlas, vertices, indices, submeshes,
                                                instances, materials, coordinates, tiles, baseColorArray, texSampler, visibility))
                                            visibility = 0.0f;
                                    } else if (shadowInter.intersect(testRay, tlas, 0xFFu).type != intersection_type::none) {
                                        visibility = 0.0f;
                                    }
                                }
                                radiance += reflected * visibility;
                            }
                        }
                    }
                    float2 uvLight = ptSamplePair(rng, dimension, sequence, calibrated);
                    uvLight = kShapedLights ? ptPanelPoint(ptLightShape(lightExtra, li), uvLight) : uvLight - 0.5f;
                    float3 samplePos = light.positionAndKind.xyz + areaRight * (uvLight.x * areaW) + areaUp * (uvLight.y * areaH);
                    float3 toLight = samplePos - worldP;
                    float distSq = max(dot(toLight, toLight), 1e-4f);
                    float dist = sqrt(distSq);
                    L = toLight / dist;
                    shadowMaxDist = max(dist - 2.0f * nearRay, nearRay);
                    float cosLight = max(dot(-L, areaDir), 0.0f);
                    if (cosLight <= 1e-4f) continue;
                    areaPDF = distSq / (cosLight * areaW * areaH * panelShare);
                    attenuation = ptPanelAttenuation(cosLight, areaW, areaH, panelShare, distSq, units);
                    if (light.directionAndRange.w > 0.0f) {
                        float ratio = dist / light.directionAndRange.w;
                        float r2 = ratio * ratio;
                        float w = saturate(1.0f - r2 * r2);
                        attenuation *= w * w;
                    }
                    if (kShapedLights) lightColor *= ptLightPattern(lightExtra, ptLightShape(lightExtra, li), 3u, -L, uvLight);
                } else {
                    float3 toLight = light.positionAndKind.xyz - worldP;
                    float distSq = max(dot(toLight, toLight), 1e-4f);
                    float dist = sqrt(distSq);
                    L = toLight / dist;
                    shadowMaxDist = max(dist - 2.0f * nearRay, nearRay);
                    attenuation = 1.0f / distSq;
                    if (light.directionAndRange.w > 0.0f) {
                        float ratio = dist / light.directionAndRange.w;
                        float r2 = ratio * ratio;
                        float w = saturate(1.0f - r2 * r2);
                        attenuation *= w * w;
                    }
                    if (kind == 2u) {
                        float3 spotDir = ptSafeNormalize(light.directionAndRange.xyz, float3(0.0f, -1.0f, 0.0f));
                        attenuation *= spotFalloff(light.spotParams.xy, L, spotDir, units, dot(toLight, toLight) < distSq);
                    }
                    if (kShapedLights) {
                        device const PTLightShape& shape = ptLightShape(lightExtra, li);
                        lightColor *= ptLightPattern(lightExtra, shape, kind, -L, float2(0.0f));
                        if (shape.size > 0.0f) {
                            if (dist < shape.size) attenuation *= distSq / (shape.size * shape.size);
                            bool clamped = dot(toLight, toLight) < distSq;
                            bool outsideBall = !clamped && dist > shape.size;
                            attenuation *= ptAimAtBall(L, dist, shape.size, ptSamplePair(rng, dimension, sequence, calibrated), clamped);
                            shadowMaxDist = outsideBall
                                ? ptBallShadowLimit(light.positionAndKind.xyz, worldP, shadowOrigin, L, shape.size, dist, nearRay)
                                : max(dist - 2.0f * nearRay, nearRay);
                        }
                    }
                }

                float NdotL = dot(N, L);
                float3 skinReplace = float3(0);
                if (kHasExtendedBSDF && skinAmount > 0.0f && attenuation > 1e-6f) {
                    SkinLight skin = ptSkinLight(tlas, vertices, indices, inst, sm, hitInstIdx, hitSubmeshIdx,
                        worldP, Ng, L, shadowMaxDist, mat.maps.skin.xyz, mat.subsurfaceColorAndFactor.rgb,
                        skinAmount, light.spotParams.z > 0.5f, pcgHash(rng ^ (li * 0xb5297a4du)));
                    skinReplace = skin.replace;
                    float diffuseShare = calibrated ? 1.0f - energy.w : 0.96f;
                    float3 scatter = throughput * baseColor * skin.incident * (kPTInvPi * diffuseShare)
                                   * lightColor * (intensity * attenuation);
                    radiance += scatter;
                }
                if (attenuation <= 1e-6f || (NdotL <= 1e-4f && sssFactor <= 1e-3f && !(kHasExtendedBSDF && mat.maps.closure.z > 0.0f))) continue;
                if (NdotL <= 1e-4f && sssFactor > 1e-3f) {
                    radiance += throughput * ptSkinGlow(N, V, L, NdotL, sssFactor, sssColor, baseColor) * lightColor * (intensity * attenuation);
                    continue;
                }

                float3 shadowTransmittance = float3(1.0f);
                float throughWater = 0.0f;
                bool occluded = false;
                if (light.spotParams.z > 0.5f) {
                    ray sRay;
                    sRay.origin = shadowOrigin;
                    sRay.direction = L;
                    sRay.min_distance = nearRay;
                    sRay.max_distance = shadowMaxDist;
                    if ((params.hasAlphaMask & 4u) != 0u && ptFiberVisibility(sRay, units, tlas, vertices, indices, submeshes,
                            instances, materials, coordinates, tiles, baseColorArray, texSampler, shadowTransmittance)) {
                        occluded = all(shadowTransmittance == 0.0f);
                    } else if (!kHasAlphaShadow || (params.hasAlphaMask & (units ? 5u : 7u)) == 0u) {
                        occluded = (shadowInter.intersect(sRay, tlas, 0xFFu).type != intersection_type::none);
                    } else {
                        PTSurfaceHit sHit;
                        intersection_query<triangle_data, curve_data, instancing> stackQuery;
                        PTShadowStack stack;
                        stack.active = false;
                        for (uint sStep = 0u; ; ++sStep) {
                            if (sStep >= kPTMaxSheets) { occluded = true; break; }
                            bool another = kSettleTies && stack.active && stack.next(stackQuery, instances, submeshes, sHit);
                            if (!another) {
                                sHit = ptSurfaceHit(inter.intersect(sRay, tlas, 0xFFu));
                                if (sHit.type != intersection_type::triangle) break;
                            }
                            device const PTInstanceMeta& sInst = instances[sHit.instance_id];
                            uint sGeomIdx = min(sHit.geometry_id, max(sInst.submeshCount, 1u) - 1u);
                            PTSubmeshMeta sSm = submeshes[sInst.submeshBaseIndex + sGeomIdx];
                            if (kSettleTies && !another && ptOverlaps(sSm, sHit.primitive_id, submeshes)) {
                                if (ptSolid(materials[sSm.materialIndex], units)) { occluded = true; break; }
                                stack.begin(stackQuery, sRay, tlas, sHit);
                            }
                            device const PTMaterial& sMat = materials[sSm.materialIndex];
                            float4 sBaseColor = sMat.baseColor * ptInstanceColor(sInst, sMat.maps.drawn.z)
                                * ptPointColor(sMat.maps.pointColor, coordinates, sSm, sHit.primitive_id, sHit.triangle_barycentric_coord, indices);
                            if ((sMat.materialFlags & (kPTMatFlagAlphaMask | kPTBlend)) != 0u) {
                                float2 sUV = ptInterpolateHitUV(sMat.maps.base, coordinates, sSm, sHit.primitive_id, sHit.triangle_barycentric_coord, vertices, indices);
                                float texAlpha = (sMat.baseColorTexIndex >= 0) ? sampleSurfaceMap(baseColorArray, texSampler, sUV, sMat.maps.base, tiles).a : 1.0f;
                                float sAlpha = saturate(sBaseColor.a * texAlpha);
                                if ((sMat.materialFlags & kPTBlend) != 0u) {
                                    shadowTransmittance *= 1.0f - sAlpha;
                                    if (all(shadowTransmittance < 0.002f)) { occluded = true; break; }
                                    sRay.min_distance = sHit.distance + max(1e-4f, sHit.distance * 1e-4f);
                                    continue;
                                }
                                if (sAlpha < sMat.emissiveAndCutoff.w) {
                                    // Step one float beyond the hole, without skipping nearby blockers.
                                    sRay.min_distance = as_type<float>(as_type<uint>(sHit.distance) + 1u);
                                    continue;
                                }
                            }
                            if (sMat.maps.closure.z > 0.0f) {
                                float3 pigment = sBaseColor.rgb;
                                if (sMat.baseColorTexIndex >= 0) {
                                    float2 uv = ptInterpolateHitUV(sMat.maps.base, coordinates, sSm, sHit.primitive_id,
                                                                   sHit.triangle_barycentric_coord, vertices, indices);
                                    pigment *= sampleSurfaceMap(baseColorArray, texSampler, uv, sMat.maps.base, tiles).rgb;
                                }
                                shadowTransmittance *= ptFiberThrough(pigment, sMat.maps.closure.z, ptShadowRadius(sSm, sHit.primitive_id, sHit.triangle_barycentric_coord.x, vertices, indices));
                                if (all(shadowTransmittance < 0.002f)) { occluded = true; break; }
                                sRay.min_distance = as_type<float>(as_type<uint>(sHit.distance) + 1u);
                                continue;
                            }
                            float sMetal = saturate(sMat.pbrParams.x);
                            if (!units && sMat.coatTransParams.z > 0.05f && sMat.metallicRoughnessTexIndex >= 0) {
                                sMetal *= sampleSurfaceMap(metallicRoughnessArray, texSampler,
                                    ptInterpolateHitUV(sMat.maps.combined, coordinates, sSm, sHit.primitive_id, sHit.triangle_barycentric_coord, vertices, indices),
                                    sMat.maps.combined, tiles).b;
                            }
                            float sTrans = saturate(sMat.coatTransParams.z) * (1.0f - saturate(sMetal));
                            if (!units && sTrans > 0.05f) {
                                float3 sCol = sBaseColor.rgb;
                                float sRough = clamp(sMat.pbrParams.y, 0.02f, 1.0f);
                                if (sMat.baseColorTexIndex >= 0) {
                                    float2 sUV = ptInterpolateHitUV(sMat.maps.base, coordinates, sSm, sHit.primitive_id, sHit.triangle_barycentric_coord, vertices, indices);
                                    sCol *= sampleSurfaceMap(baseColorArray, texSampler, sUV, sMat.maps.base, tiles).rgb;
                                }
                                if (kHasPatterns) {
                                    uint sPat = (sMat.materialFlags >> 8u) & 0xFFu;
                                    if (sPat != 0u) {
                                        float sScale = float(sMat.materialFlags >> 16u) * 0.01f;
                                        uint sTriBase = sSm.indexOffset + sHit.primitive_id * 3u;
                                        PTVertex sv0 = vertices[sSm.vertexOffset + indices[sTriBase + 0u]];
                                        PTVertex sv1 = vertices[sSm.vertexOffset + indices[sTriBase + 1u]];
                                        PTVertex sv2 = vertices[sSm.vertexOffset + indices[sTriBase + 2u]];
                                        float2 sb = sHit.triangle_barycentric_coord;
                                        float sw0 = max(0.0f, 1.0f - sb.x - sb.y);
                                        float3 sLocalP = sv0.positionAndU.xyz * sw0 + sv1.positionAndU.xyz * sb.x + sv2.positionAndU.xyz * sb.y;
                                        float3 sObjScale = float3(length(sInst.modelMatrix[0].xyz), length(sInst.modelMatrix[1].xyz), length(sInst.modelMatrix[2].xyz));
                                        ptApplyProceduralSurfacePattern(sPat, sScale, sLocalP * sObjScale, sCol, sRough);
                                    }
                                }
                                if (dot(sCol, float3(0.2126f, 0.7152f, 0.0722f)) < 0.08f) { occluded = true; break; }
                                float3 slabTint = saturate(mix(float3(1.0f), sCol * 1.25f, 0.92f) * (0.28f + 0.72f * sTrans));
                                shadowTransmittance *= sqrt(max(slabTint, float3(0.005f)));
                                if (isWater(sMat.coatTransParams.z, sMat.coatTransParams.w)) throughWater = max(throughWater, sHit.distance);
                                if (all(shadowTransmittance < stack.glassCutoff())) { occluded = true; break; }
                                sRay.min_distance = sHit.distance + max(1e-4f, sHit.distance * 1e-4f);
                                continue;
                            }
                            occluded = true;
                            break;
                        }
                    }
                }
                if (!occluded) {
                    float3 diffuseBRDF;
                    float3 brdfNdotL = evaluateDirectBRDF(
                        N, V, L, baseColor, metallic, roughness, clearcoat, clearcoatRoughness,
                        transmission, ior, sheenColor, sheenRoughness, iridFactor, iridThicknessNM, T, mat.maps.closure.x, calibrated, energy, diffuseBRDF
                    );
                    if (kHasExtendedBSDF && mat.maps.closure.z > 0.0f) {
                        brdfNdotL = ptFiberDirect(baseColor, N, V, L, fiberAxis, mat.maps.closure.z, brdfNdotL, diffuseBRDF, fiberRadius);
                    }
                    if (kHasExtendedBSDF && skinAmount > 0.0f) {
                        brdfNdotL -= skinReplace * diffuseBRDF;
                        diffuseBRDF *= 1.0f - skinReplace;
                    }
                    if (calibrated && sssFactor > 1e-3f) {
                        float edge = 1.0f - saturate(NdotL);
                        float3 glow = ptSkinGlow(N, V, L, 0.0f, sssFactor, sssColor, baseColor) * (edge * edge);
                        brdfNdotL += glow;
                        diffuseBRDF += glow;
                    }
                    if (glossyRay) {
                        float3 H = ptSafeNormalize(V + L, N);
                        float nv = max(dot(V, N), 1e-4f);
                        float weight = dot(L, Ng) > 0.0f ? ptPowerWeight(areaPDF, ptGlossPDF(dot(N, H), nv, max(roughness * roughness, 0.0025f))) : 0.0f;
                        brdfNdotL = diffuseBRDF + weight * (brdfNdotL - diffuseBRDF);
                    }
                    if (throughWater > 0.0f && params.film.z > 0.0f && kind == 0u) {
                        float3 entry = shadowOrigin + L * throughWater + params.cameraWorld.xyz;
                        shadowTransmittance *= mix(1.0f, rippleLight(entry.xz, throughWater, params.film.w), params.film.z);
                    }
                    radiance += throughput * brdfNdotL * lightColor * shadowTransmittance * (intensity * attenuation);
                }
            }
        }

        // Write bounce-0 radiance right away (even if maxBounces == 1 and path ends here!)
        pathRadiance[pathId] = float4(radiance, alpha);

        // If maxBounces == 1 and no extended BSDF (no glass/transmission continuation), we are completely DONE!
        if (maxBounces <= 1u && !kHasExtendedBSDF) {
            pathRng[pathId].w = kWFFlagPathActive | (faded ? kWFFlagFaded : 0u);
            break;
        }

        // BSDF importance sampling for bounce 1
        float3 Ve = float3(dot(V, T), dot(V, B), max(dot(V, N), 1e-4f));
        float NdotV = max(dot(N, V), 1e-4f);
        float f0Dielectric = pow((ior - 1.0f) / (ior + 1.0f), 2.0f);
        float3 F0 = mix(float3(f0Dielectric), baseColor, metallic);
        if (iridFactor > 1e-4f) {
            float3 iridSpec = ptEvalThinFilmIridescence(NdotV, iridThicknessNM, 1.42f);
            F0 = mix(F0, clamp(mix(iridSpec * 0.85f, F0 * iridSpec * 1.45f, metallic), float3(0.02f), float3(1.0f)), iridFactor);
        }
        float FcCoat = (outside && clearcoat > 1e-4f) ? (ptFresnelSchlickScalar(NdotV, 0.04f) * clearcoat) : 0.0f;
        float pCoat = clamp(FcCoat, 0.0f, 0.85f);
        float2 decision = calibrated ? ptSamplePair(rng, dimension, sequence, true) : float2(rngNextFloat(rng), 0.0f);
        float uLobe = decision.x;
        float2 scatter = ptSamplePair(rng, dimension, sequence, calibrated);
        float u1 = scatter.x, u2 = scatter.y;
        float aimed = 1.0f;

        float3 nextDir = float3(0.0f);
        float3 nextOrigin = shadowOrigin;
        float rouletteEta = 1.0f;
        float matte = 0.0f, minAlpha = 0.0f;
        float3 inside = float3(0.0f);
        uint transmissionMask = 0u, primaryLobe = 0u;
        int spectralChannel = -1;
        bool clearStep = false, clearView = true, validNext = true;

        if (kHasExtendedBSDF && uLobe < pCoat) {
            primaryLobe = 1u;
            if (kHasEnvEffects) starWay = ptStarWay(starWay, clearcoatRoughness, reflect(-V, N));
            matte = max(matte, smoothstep(0.3f, 0.7f, clearcoatRoughness));
            float alphaCC = max(clearcoatRoughness * clearcoatRoughness, 0.0025f);
            float3 Hlocal = sampleGGXVNDF(Ve, alphaCC, u1, u2);
            float3 H = ptSafeNormalize(T * Hlocal.x + B * Hlocal.y + N * Hlocal.z, N);
            nextDir = reflect(-V, H);
            float NdotL = dot(N, nextDir);
            if (NdotL <= 1e-4f || dot(Ng, nextDir) <= 0.0f) {
                validNext = false;
            } else {
                throughput *= (ptFresnelSchlickScalar(max(dot(V, H), 0.0f), 0.04f) * clearcoat * ptGGXG2OverG1(NdotV, NdotL, alphaCC) * surroundings) / max(pCoat, 1e-4f);
            }
        } else {
            float invBaseProb = kHasExtendedBSDF ? (1.0f / max(1.0f - pCoat, 1e-4f)) : 1.0f;
            float baseAtten = kHasExtendedBSDF ? ((1.0f - FcCoat) * invBaseProb) : 1.0f;
            float uBase = kHasExtendedBSDF ? ((uLobe - pCoat) * invBaseProb) : uLobe;

            if (kHasExtendedBSDF && transmission > 1e-3f && uBase < transmission) {
                primaryLobe = 1u;
                float dispersion = saturate(mat.dispersion);
                float effectiveIOR = ior;
                if (dispersion > 1e-4f && ior > 1.05f) {
                    spectralChannel = min(int(rngNextFloat(rng) * 3.0f), 2);
                    throughput *= (spectralChannel == 0) ? float3(3.0f, 0.0f, 0.0f) : ((spectralChannel == 1) ? float3(0.0f, 3.0f, 0.0f) : float3(0.0f, 0.0f, 3.0f));
                    effectiveIOR = max(1.01f, ior + ((spectralChannel == 0) ? -1.0f : ((spectralChannel == 2) ? 1.0f : 0.0f)) * dispersion * 0.14f * (ior - 1.0f));
                }
                float alphaG = max(roughness * roughness, 0.001f);
                float3 H = N;
                if (roughness >= 0.04f) {
                    float3 Hl = sampleGGXVNDF(Ve, alphaG, u1, u2);
                    H = ptSafeNormalize(T * Hl.x + B * Hl.y + N * Hl.z, N);
                }
                float f0Disp = pow((effectiveIOR - 1.0f) / (effectiveIOR + 1.0f), 2.0f);
                float eta = frontFace ? (1.0f / effectiveIOR) : effectiveIOR;
                float cosI = clamp(dot(V, H), 0.0f, 1.0f);
                float sin2T = eta * eta * max(0.0f, 1.0f - cosI * cosI);
                float Fr = calibrated ? ptInterfaceReflectance(cosI, eta) : ptFresnelSchlickScalar(cosI, f0Disp);
                bool tir = (sin2T >= 1.0f);
                const bool deep = tintDepth > 0.0f && (mat.materialFlags & kPTOpenSurface) == 0u;
                float3 interfaceTint = deep ? float3(1.0f) : sqrt(max(baseColor, float3(0.0f)));
                float tintWeight = calibrated && roughness >= 0.04f && !tir ? max(0.05f, dot(interfaceTint, float3(1.0f / 3.0f))) : 1.0f;
                float normalization = Fr + (1.0f - Fr) * tintWeight;
                if (tir || (calibrated ? decision.y : rngNextFloat(rng)) < Fr / normalization) {
                    nextDir = reflect(-V, H);
                    if (dot(Ng, nextDir) <= 0.0f) nextDir = reflect(-V, Ng);
                    float3 reflTint = (iridFactor > 1e-4f) ? mix(float3(1.0f), ptEvalThinFilmIridescence(cosI, iridThicknessNM, 1.38f) * 1.35f, iridFactor) : float3(1.0f);
                    throughput *= reflTint * (calibrated ? baseAtten * normalization : baseAtten / max(transmission, 1e-4f));
                } else {
                    nextDir = refract(-V, H, eta);
                    if (dot(nextDir, nextDir) < 1e-6f) {
                        nextDir = reflect(-V, Ng);
                    } else {
                        nextDir = ptSafeNormalize(nextDir, -Ng);
                        primaryLobe = 2u;
                        if (calibrated) {
                            if (dot(nextDir, Ng) >= 0.0f) validNext = false;
                            if (validNext && units && params.lightCount > 0u) transmissionMask = sm.lightMask;
                            rouletteEta /= eta * eta;
                        }
                        if (validNext) {
                            nextOrigin = worldP - Ng * insideOffset;
                            float3 tint = calibrated ? interfaceTint * (eta * eta * normalization / tintWeight)
                                                     : (frontFace && !deep ? mix(float3(1.0f), baseColor, 0.35f) : float3(1.0f));
                            if (deep) inside = frontFace ? -log(clamp(baseColor, 1e-3f, 1.0f)) / tintDepth : float3(0.0f);
                            throughput *= tint * (calibrated ? baseAtten : baseAtten / max(transmission, 1e-4f));
                        }
                    }
                }
                if (validNext) {
                    if (kHasEnvEffects) starWay = ptStarWay(starWay, roughness, nextDir);
                    if (calibrated && roughness >= 0.04f) throughput *= ptGGXG2OverG1(NdotV, abs(dot(N, nextDir)), alphaG);
                    clearStep = calibrated && 1u < kPTMaxClearBounces && (!frontFace || dot(Ng, nextDir) < 0.0f);
                }
            } else {
                float pOpaque = max(1.0f - transmission, 1e-4f);
                float uOpaque = saturate((uBase - transmission) / pOpaque);
                float opaqueWeight = (calibrated ? baseAtten : baseAtten / pOpaque) * surroundings;
                float3 Fview = calibrated && iridFactor == 0.0f ? ptSurfaceFresnel(NdotV, baseColor, metallic, ior) : ptFresnelSchlick(NdotV, F0);
                float3 diffuseView = calibrated && iridFactor == 0.0f ? float3(energy.w) : Fview;
                float specW = max(ptLuminance(Fview), 1e-4f);
                float diffW = (1.0f - metallic) * max(ptLuminance(baseColor * (1.0f - diffuseView)), 1e-4f);
                float fiberPeak = calibrated ? max(sheenColor.r, max(sheenColor.g, sheenColor.b)) : 0.0f;
                bool fibrous = fiberPeak > 1e-5f;
                float3 fibers = fibrous ? ptSheenBalance(NdotV, sheenRoughness, fiberPeak) : float3(1.0f, 1.0f, 0.0f);
                if (fibrous) diffW += ptLuminance(sheenColor) * fibers.z;
                float pSpec = (metallic > 0.99f && !fibrous) ? 1.0f : clamp(specW / max(specW + diffW, 1e-5f), 0.08f, 0.95f);

                if (uOpaque < pSpec) {
                    primaryLobe = 1u;
                    if (roughness > 0.25f) clearView = false;
                    if (kHasEnvEffects) starWay = ptStarWay(starWay, roughness, reflect(-V, N));
                    matte = max(matte, smoothstep(0.3f, 0.7f, roughness));
                    float alphaM = max(roughness * roughness, 0.0025f);
                    float3 H;
                    if (kAimedSky) {
                        validNext = ptAimGloss(skyAim, worldP, hdriRot, T, B, N, Ng, V, Ve, alphaM, float2(u1, u2), rng, H, nextDir, aimed);
                    } else {
                        float3 Hlocal = sampleGGXVNDF(Ve, alphaM, u1, u2);
                        H = ptSafeNormalize(T * Hlocal.x + B * Hlocal.y + N * Hlocal.z, N);
                        nextDir = reflect(-V, H);
                    }
                    float NdotL = dot(N, nextDir);
                    if (NdotL <= 1e-4f || dot(Ng, nextDir) <= 0.0f) {
                        validNext = false;
                    } else {
                        if (kAimedSky) throughput *= aimed;
                        float VdotH = max(dot(V, H), 0.0f);
                        float3 Fh = calibrated && iridFactor == 0.0f ? ptSurfaceFresnel(VdotH, baseColor, metallic, ior) : ptFresnelSchlick(VdotH, F0);
                        throughput *= (energy.rgb * Fh * ptGGXG2OverG1(NdotV, NdotL, alphaM)) * (opaqueWeight / max(pSpec, 1e-4f));
                        if (fibrous) throughput *= fibers.y;
                    }
                } else {
                    starWay = float3(0.0f);
                    matte = 1.0f;
                    clearView = false;
                    float3 Llocal = sampleCosineHemisphere(u1, u2);
                    float pSSS = sssFactor * 0.46f;
                    if (pSSS > 1e-3f && rngNextFloat(rng) < pSSS) {
                        if (kAimedSky) {
                            // Thin parts lit from behind face the bright parts with their other side.
                            validNext = ptAimMatte(skyAim, worldP, hdriRot, T, B, -N, float2(u1, u2), rng, Llocal, aimed);
                            throughput *= aimed;
                        }
                        nextDir = ptSafeNormalize(T * Llocal.x + B * Llocal.y - N * Llocal.z, -Ng);
                        if (dot(Ng, nextDir) >= 0.0f) nextDir = ptSafeNormalize(nextDir - Ng * (0.05f + dot(Ng, nextDir)), -Ng);
                        nextOrigin = worldP - Ng * insideOffset;
                        throughput *= (frontFace ? mix(baseColor, sssColor, 0.72f) : mix(float3(1.0f), sssColor, 0.45f)) * (opaqueWeight / max(1.0f - pSpec, 1e-4f));
                    } else {
                        if (kAimedSky) {
                            validNext = ptAimMatte(skyAim, worldP, hdriRot, T, B, N, float2(u1, u2), rng, Llocal, aimed);
                            throughput *= aimed;
                        } else if (calibrated && ambientIntensity > 0.0f) {
                            Llocal = ptSampleDiffuseEnvironment(Llocal, T, B, N, hdriTex, hdriSampler, hdriRot, rng, throughput);
                        }
                        nextDir = ptSafeNormalize(T * Llocal.x + B * Llocal.y + N * Llocal.z, N);
                        if (dot(Ng, nextDir) <= 0.0f) nextDir = ptSafeNormalize(nextDir + Ng * (0.05f - dot(Ng, nextDir)), Ng);
                        float3 H = ptSafeNormalize(V + nextDir, N);
                        float VdotH = max(dot(V, H), 0.0f);
                        float3 diffuseF = calibrated && iridFactor == 0.0f ? float3(energy.w) : ptFresnelSchlick(VdotH, F0);
                        if (calibrated) minAlpha = max(minAlpha, 0.5f * sqrt(max(0.0f, 1.0f - dot(nextDir, N) * kPTInvPi)));
                        float3 diffColor = (1.0f - diffuseF) * (1.0f - metallic) * baseColor;
                        float sheenMax = max(sheenColor.r, max(sheenColor.g, sheenColor.b));
                        if (fibrous) {
                            float lobe = ptDistributionCharlie(max(dot(N, H), 0.0f), sheenRoughness)
                                * ptVisibilityAshikhmin(NdotV, max(dot(N, nextDir), 0.0f)) * kPTPi;
                            diffColor = diffColor * fibers.y + sheenColor * (lobe * fibers.x);
                        } else if (sheenMax > 1e-5f) {
                            float sheenScale = saturate(1.0f - sheenMax * (0.15f + 0.35f * pow(1.0f - NdotV, 2.0f)));
                            diffColor = diffColor * sheenScale + sheenColor * (0.25f + 0.5f * pow(1.0f - NdotV, 2.0f));
                        }
                        throughput *= diffColor * (opaqueWeight / max(1.0f - pSpec, 1e-4f));
                    }
                }
            }
        }

        if (validNext && all(isfinite(throughput)) && max(throughput.r, max(throughput.g, throughput.b)) > (kAimedSky ? 1e-5f * min(aimed, 1.0f) : 1e-5f) &&
            (1u < maxBounces || (kHasExtendedBSDF && (transmissionMask != 0u || clearStep)))) {
            pathThroughput[pathId] = float4(throughput, rouletteEta);
            uint packedFlags = 1u
                | (dot(nextDir, geomN) < 0.0f ? kWFFlagWithin : 0u)
                | (clearStep ? kWFFlagClearStep : 0u)
                | (clearView ? kWFFlagClearView : 0u)
                | (faded ? kWFFlagFaded : 0u)
                | ((primaryLobe & 3u) << 9u)
                | ((uint(spectralChannel + 1) & 3u) << 11u)
                | ((crossings & 15u) << 13u)
                | kWFFlagPathActive;
            pathRng[pathId] = uint4(rng, dimension, sequence, packedFlags);
            pathAux[pathId] = float4(1.0f, matte, minAlpha, as_type<float>(transmissionMask));
            if (kHasExtendedBSDF) pathInside[pathId] = float4(inside, hit.distance);
            if (kHasEnvEffects) pathAov[pathId * 3u + 2u] = half4(half3(starWay), 0.0h);

            nextRayOut.ox = nextOrigin.x; nextRayOut.oy = nextOrigin.y; nextRayOut.oz = nextOrigin.z;
            nextRayOut.dx = nextDir.x;    nextRayOut.dy = nextDir.y;    nextRayOut.dz = nextDir.z;
            outBin = uchar(wfOctBin64(nextDir));
            alive = true;
        } else {
            pathRng[pathId].w = kWFFlagPathActive | (faded ? kWFFlagFaded : 0u);
        }
    } while (false);

    uint aliveFlag = alive ? 1u : 0u;
    uint laneOff = simd_prefix_exclusive_sum(aliveFlag);
    uint groupCnt = simd_sum(aliveFlag);
    uint base = 0u;
    if (groupCnt > 0u && simdLane == 0u) {
        base = atomic_fetch_add_explicit(&ctrl->nextCount, groupCnt, memory_order_relaxed);
    }
    base = simd_broadcast_first(base);
    if (alive) {
        uint dst = base + laneOff;
        raysB[dst] = nextRayOut;
        queueB[dst] = pathId;
        rayBins[dst] = outBin;
        atomic_fetch_add_explicit(&ctrl->binCounts[uint(outBin)], 1u, memory_order_relaxed);
    }
}

// Stage 2: Dedicated ultra-lean hardware RTU intersection kernel (bounces >= 1, ZERO intersection_query!).
// Queue possible edge and overlap ties before alpha sampling. Replay them once in wf_settle_ties.
kernel void wf_intersect(
    uint slot [[thread_position_in_grid]],
    constant PTFrameUniforms& params [[buffer(0)]],
    instance_acceleration_structure tlas [[buffer(1)]],
    device const PTVertex* vertices [[buffer(2)]],
    device const uint* indices [[buffer(3)]],
    device const PTSubmeshMeta* submeshes [[buffer(4)]],
    device const PTInstanceMeta* instances [[buffer(5)]],
    device const PTMaterial* materials [[buffer(6)]],
    device const float2* coordinates [[buffer(9)]],
    device const uint2* tiles [[buffer(10)]],
    device WFControl* ctrl [[buffer(16)]],
    device const WFRay* raysA [[buffer(17)]],
    device const uint* queueA [[buffer(19)]],
    device uint* queueB [[buffer(20)]],
    device WFHit* hits [[buffer(22)]],
    device uint4* pathRng [[buffer(25)]],
    texture2d_array<float, access::sample> baseColorArray [[texture(5)]],
    sampler texSampler [[sampler(1)]]
) {
#pragma METAL fp math_mode(relaxed)
    if (slot >= ctrl->currentActive) return;

    WFHit outHit;
    outHit.dist = 0.0f;
    outHit.instIdx = 0xFFFFFFFFu;
    outHit.submeshIdx = 0u;
    outHit.primId = 0u;
    outHit.bx = 0.0f;
    outHit.by = 0.0f;

    if (params.hasGeometry != 0u) {
        const bool calibrated = params.passInfo.w != 0u;
        const float nearRay = calibrated ? 5e-5f : 1e-3f;
        WFRay wr = raysA[slot];
        ray r;
        r.origin = float3(wr.ox, wr.oy, wr.oz);
        r.min_distance = nearRay;
        r.direction = float3(wr.dx, wr.dy, wr.dz);
        r.max_distance = 1e6f;

        intersector<triangle_data, curve_data, instancing> inter;
        inter.assume_geometry_type(geometry_type::triangle | geometry_type::curve);
        inter.force_opacity(forced_opacity::opaque);
        inter.accept_any_intersection(false);

        if (!kHasAlphaShadow) {
            auto hit = ptSurfaceHit(inter.intersect(r, tlas, 0xFFu));
            if (hit.type == intersection_type::triangle) {
                uint instIdx = hit.instance_id;
                device const PTInstanceMeta& instRef = instances[instIdx];
                uint geomIdx = min(hit.geometry_id, max(instRef.submeshCount, 1u) - 1u);
                uint submeshIdx = instRef.submeshBaseIndex + geomIdx;
                outHit.dist = hit.distance;
                outHit.instIdx = instIdx;
                outHit.submeshIdx = submeshIdx;
                outHit.primId = hit.primitive_id;
                outHit.bx = hit.triangle_barycentric_coord.x;
                outHit.by = hit.triangle_barycentric_coord.y;
                if ((!ptIsCurve(submeshes[submeshIdx]) && ptEdgeWeight(hit.triangle_barycentric_coord) <= 0.001f) ||
                    (kSettleTies && (ptOverlaps(submeshes[submeshIdx], hit.primitive_id, submeshes) ||
                                     ptMixedCandidate(submeshes[submeshIdx], hit.primitive_id, submeshes)))) {
                    uint tIdx = atomic_fetch_add_explicit(&ctrl->tieCount, 1u, memory_order_relaxed);
                    queueB[tIdx] = slot;
                }
            }
        } else {
            uint pathId = queueA[slot];
            uint rng = pathRng[pathId].x;
            bool rngChanged = false;
            bool queuedTie = false;
            for (uint maskStep = 0u; maskStep < kPTMaxSheets; ++maskStep) {
                auto hit = ptSurfaceHit(inter.intersect(r, tlas, 0xFFu));
                if (hit.type != intersection_type::triangle) break;
                uint instIdx = hit.instance_id;
                device const PTInstanceMeta& instRef = instances[instIdx];
                uint geomIdx = min(hit.geometry_id, max(instRef.submeshCount, 1u) - 1u);
                uint submeshIdx = instRef.submeshBaseIndex + geomIdx;
                if ((maskStep == 0u && !ptIsCurve(submeshes[submeshIdx]) && ptEdgeWeight(hit.triangle_barycentric_coord) <= 0.001f) ||
                    (kSettleTies && (ptOverlaps(submeshes[submeshIdx], hit.primitive_id, submeshes) ||
                                     ptMixedCandidate(submeshes[submeshIdx], hit.primitive_id, submeshes)))) {
                    uint tIdx = atomic_fetch_add_explicit(&ctrl->tieCount, 1u, memory_order_relaxed);
                    queueB[tIdx] = slot;
                    queuedTie = true;
                    break;
                }
                PTSubmeshMeta smRef = submeshes[submeshIdx];
                device const PTMaterial& matRef = materials[smRef.materialIndex];
                if ((matRef.materialFlags & (kPTMatFlagAlphaMask | kPTBlend)) != 0u) {
                    float4 hitBC = matRef.baseColor * ptInstanceColor(instRef, matRef.maps.drawn.z)
                        * ptPointColor(matRef.maps.pointColor, coordinates, smRef, hit.primitive_id, hit.triangle_barycentric_coord, indices);
                    float2 mUV = ptInterpolateHitUV(matRef.maps.base, coordinates, smRef, hit.primitive_id, hit.triangle_barycentric_coord, vertices, indices);
                    float texAlpha = (matRef.baseColorTexIndex >= 0) ? sampleSurfaceMap(baseColorArray, texSampler, mUV, matRef.maps.base, tiles).a : 1.0f;
                    float hitAlpha = saturate(hitBC.a * texAlpha);
                    bool passes = false;
                    if ((matRef.materialFlags & kPTBlend) != 0u) {
                        passes = rngNextFloat(rng) >= hitAlpha;
                        rngChanged = true;
                    } else {
                        passes = hitAlpha < matRef.emissiveAndCutoff.w;
                    }
                    if (passes && maskStep + 1u < kPTMaxSheets) {
                        r.min_distance = hit.distance + max(1e-4f, hit.distance * 1e-4f);
                        continue;
                    }
                }
                outHit.dist = hit.distance;
                outHit.instIdx = instIdx;
                outHit.submeshIdx = submeshIdx;
                outHit.primId = hit.primitive_id;
                outHit.bx = hit.triangle_barycentric_coord.x;
                outHit.by = hit.triangle_barycentric_coord.y;
                break;
            }
            if (rngChanged && !queuedTie) {
                pathRng[pathId].x = rng;
            }
        }
    }

    hits[slot] = outHit;
}

kernel void wf_prep_ties(
    uint tid [[thread_position_in_threadgroup]],
    device WFControl* ctrl [[buffer(16)]]
) {
    if (tid == 0u) {
        uint tc = atomic_load_explicit(&ctrl->tieCount, memory_order_relaxed);
        ctrl->currentTie = tc;
        uint groups = (tc + 63u) >> 6u;
        uint gy = groups > 0u ? 1u : 0u;
        ctrl->tieIndirect[0] = groups;
        ctrl->tieIndirect[1] = gy;
        ctrl->tieIndirect[2] = gy;
        atomic_store_explicit(&ctrl->tieCount, 0u, memory_order_relaxed);
    }
}

// Keep intersection queries for edge and layer ties out of the main intersection kernel.
kernel void wf_settle_ties(
    uint tid [[thread_position_in_grid]],
    constant PTFrameUniforms& params [[buffer(0)]],
    instance_acceleration_structure tlas [[buffer(1)]],
    device const PTVertex* vertices [[buffer(2)]],
    device const uint* indices [[buffer(3)]],
    device const PTSubmeshMeta* submeshes [[buffer(4)]],
    device const PTInstanceMeta* instances [[buffer(5)]],
    device const PTMaterial* materials [[buffer(6)]],
    device const float2* coordinates [[buffer(9)]],
    device const uint2* tiles [[buffer(10)]],
    device const WFControl* ctrl [[buffer(16)]],
    device const WFRay* raysA [[buffer(17)]],
    device const uint* queueA [[buffer(19)]],
    device const uint* queueB [[buffer(20)]],
    device WFHit* hits [[buffer(22)]],
    device uint4* pathRng [[buffer(25)]],
    texture2d_array<float, access::sample> baseColorArray [[texture(5)]],
    sampler texSampler [[sampler(1)]]
) {
#pragma METAL fp math_mode(relaxed)
    if (tid >= ctrl->currentTie) return;
    uint slot = queueB[tid];
    const bool calibrated = params.passInfo.w != 0u;
    const float nearRay = calibrated ? 5e-5f : 1e-3f;
    WFRay wr = raysA[slot];
    ray r;
    r.origin = float3(wr.ox, wr.oy, wr.oz);
    r.min_distance = nearRay;
    r.direction = float3(wr.dx, wr.dy, wr.dz);
    r.max_distance = 1e6f;

    intersector<triangle_data, curve_data, instancing> inter;
    inter.assume_geometry_type(geometry_type::triangle | geometry_type::curve);
    inter.force_opacity(forced_opacity::opaque);
    inter.accept_any_intersection(false);

    uint pathId = queueA[slot];
    uint rng = kHasAlphaShadow ? pathRng[pathId].x : 0u;
    bool rngChanged = false;
    float tie = 0.0f;
    intersector<triangle_data, curve_data, instancing>::result_type hit;

    WFHit outHit;
    outHit.dist = 0.0f;
    outHit.instIdx = 0xFFFFFFFFu;
    outHit.submeshIdx = 0u;
    outHit.primId = 0u;
    outHit.bx = 0.0f;
    outHit.by = 0.0f;

    for (uint maskStep = 0u; maskStep < kPTMaxSheets; ++maskStep) {
        bool passed = tie > 0.0f;
        if (!passed) {
            hit = ptSurfaceHit(inter.intersect(r, tlas, 0xFFu));
            if (hit.type != intersection_type::triangle) break;
        }
        uint instIdx = hit.instance_id;
        uint geomIdx = min(hit.geometry_id, max(instances[instIdx].submeshCount, 1u) - 1u);
        uint submeshIdx = instances[instIdx].submeshBaseIndex + geomIdx;
        // Match the row kernel. Portal crossings occupy bits 13 through 16.
        // Within rays use the narrower directed-layer rule.
        if (maskStep == 0u && (pathRng[pathId].w & (15u << 13u)) == 0u) {
            bool within = (pathRng[pathId].w & kWFFlagWithin) != 0u;
            if (!within)
                ptResolveEdge(r, tlas, instances[instIdx], submeshes[submeshIdx], vertices, indices, submeshes, hit);
            ptSecondaryLayers(r, tlas, instances[instIdx], submeshes[submeshIdx], materials, vertices, indices, submeshes, !within, hit);
        }
        if (!passed && ptOverlaps(submeshes[submeshIdx], hit.primitive_id, submeshes)) tie = hit.distance;
        if (tie > 0.0f) {
            if (!ptSettleTie(r, tie, passed, tlas, instances, submeshes, materials, hit)) {
                r.min_distance = tie + max(1e-4f, tie * 1e-4f);
                tie = 0.0f;
                --maskStep; // Finishing a stack did not visit another sheet.
                continue;
            }
            instIdx = hit.instance_id;
            geomIdx = min(hit.geometry_id, max(instances[instIdx].submeshCount, 1u) - 1u);
            submeshIdx = instances[instIdx].submeshBaseIndex + geomIdx;
        }
        if (kHasAlphaShadow) {
            device const PTInstanceMeta& instRef = instances[instIdx];
            PTSubmeshMeta smRef = submeshes[submeshIdx];
            device const PTMaterial& matRef = materials[smRef.materialIndex];
            if ((matRef.materialFlags & (kPTMatFlagAlphaMask | kPTBlend)) != 0u) {
                float4 hitBC = matRef.baseColor * ptInstanceColor(instRef, matRef.maps.drawn.z)
                    * ptPointColor(matRef.maps.pointColor, coordinates, smRef, hit.primitive_id, hit.triangle_barycentric_coord, indices);
                float2 mUV = ptInterpolateHitUV(matRef.maps.base, coordinates, smRef, hit.primitive_id, hit.triangle_barycentric_coord, vertices, indices);
                float texAlpha = (matRef.baseColorTexIndex >= 0) ? sampleSurfaceMap(baseColorArray, texSampler, mUV, matRef.maps.base, tiles).a : 1.0f;
                float hitAlpha = saturate(hitBC.a * texAlpha);
                bool passes = false;
                if ((matRef.materialFlags & kPTBlend) != 0u) {
                    passes = rngNextFloat(rng) >= hitAlpha;
                    rngChanged = true;
                } else {
                    passes = hitAlpha < matRef.emissiveAndCutoff.w;
                }
                if (passes && maskStep + 1u < kPTMaxSheets) {
                    if (tie > 0.0f) continue;
                    r.min_distance = hit.distance + max(1e-4f, hit.distance * 1e-4f);
                    continue;
                }
            }
        }
        outHit.dist = hit.distance;
        outHit.instIdx = instIdx;
        outHit.submeshIdx = submeshIdx;
        outHit.primId = hit.primitive_id;
        outHit.bx = hit.triangle_barycentric_coord.x;
        outHit.by = hit.triangle_barycentric_coord.y;
        break;
    }
    if (kHasAlphaShadow && rngChanged) {
        pathRng[pathId].x = rng;
    }
    hits[slot] = outHit;
}

// Stage 3: Wavefront shading + NEE shadow emission + BSDF sampling + octant bucketing (ZERO intersect calls!)
kernel void wf_shade(
    uint slot [[thread_position_in_grid]],
    uint simdLane [[thread_index_in_simdgroup]],
    constant PTFrameUniforms& params [[buffer(0)]],
    device const PTVertex* vertices [[buffer(2)]],
    device const uint* indices [[buffer(3)]],
    device const PTSubmeshMeta* submeshes [[buffer(4)]],
    device const PTInstanceMeta* instances [[buffer(5)]],
    device const PTMaterial* materials [[buffer(6)]],
    device const PTLightUniform* lights [[buffer(7)]],
    constant WFChunkUniforms& wf [[buffer(8)]],
    device const float2* coordinates [[buffer(9)]],
    device const uint2* tiles [[buffer(10)]],
    device const uint* lightExtra [[buffer(15)]],
    device const float* skyAim [[buffer(13), function_constant(kAimedSky)]],
    device WFControl* ctrl [[buffer(16)]],
    device const WFRay* raysA [[buffer(17)]],
    device WFRay* raysB [[buffer(18)]],
    device const uint* queueA [[buffer(19)]],
    device uint* queueB [[buffer(20)]],
    device uchar* rayBins [[buffer(21)]],
    device const WFHit* hits [[buffer(22)]],
    device float4* pathRadiance [[buffer(23)]],
    device float4* pathThroughput [[buffer(24)]],
    device uint4* pathRng [[buffer(25)]],
    device float4* pathAux [[buffer(26)]],
    device float4* pathInside [[buffer(27)]],
    device WFShadowRay* shadowQueue [[buffer(28)]],
    device half4* pathAov [[buffer(29)]],
    device float* pathDepth [[buffer(30)]],
    texture2d<float, access::sample> hdriTex [[texture(4)]],
    texture2d_array<float, access::sample> baseColorArray [[texture(5)]],
    texture2d_array<float, access::sample> normalArray [[texture(6)]],
    texture2d_array<float, access::sample> metallicRoughnessArray [[texture(7)]],
    texture2d_array<float, access::sample> emissiveArray [[texture(8)]],
    texture2d_array<float, access::sample> occlusionArray [[texture(12)]],
    sampler hdriSampler [[sampler(0)]],
    sampler texSampler [[sampler(1)]]
) {
#pragma METAL fp math_mode(relaxed)
    const uint totalActive = ctrl->currentActive;
    const bool validSlot = (slot < totalActive);

    // Note: we must keep SIMD-collective operations (wfEmitShadowRaySIMD and next-ray compaction)
    // reachable by all lanes in the SIMD group! So never `return` early inside the SIMD region.
    bool alive = false;
    WFRay nextRayOut;
    uint outPathId = 0u;
    uchar outBin = 0u;

    // Pending single-bounce NEE state so shadow rays can be emitted cleanly across the SIMD group
    uint pathId = 0u;
    float3 addedRad = float3(0.0f);
    float4 tpEta = float4(0.0f);
    uint4 rngPack = uint4(0u);
    float4 auxPack = float4(0.0f);
    float4 insideTrv = float4(0.0f);

    bool doShade = false;
    bool hasNextShadowCheck = false;
    uint maxRounds = 0u;
    bool singleIndirect = false;
    bool clampedGloss = false;
    uint chosenRound = 0u;
    float indirectLightWeight = 1.0f;
    PTLightChoice choice;
    choice.some = false;
    choice.count = 0u;

    // Surface shading locals preserved for SIMD-synchronized shadow emission loop
    float3 worldP = float3(0.0f), Ng = float3(0.0f), N = float3(0.0f), V = float3(0.0f);
    float3 T = float3(0.0f), B = float3(0.0f);
    float3 shadowOrigin = float3(0.0f);
    float3 baseColor = float3(0.0f), sheenColor = float3(0.0f), sssColor = float3(0.0f);
    float metallic = 0.0f, roughness = 0.5f, clearcoat = 0.0f, clearcoatRoughness = 0.02f;
    float transmission = 0.0f, ior = 1.5f, sheenRoughness = 0.5f;
    float3 fiberAxis = float3(0);
    float fiberRough = 0.0f, fiberRadius = 0.0f;
    float iridFactor = 0.0f, iridThicknessNM = 420.0f, sssFactor = 0.0f, aniso = 0.0f;
    float4 energy = float4(1.0f);
    uint smLightMask = 0u;
    float limit = 0.0f;
    float survival = 1.0f;
    uint bounce = 0u;
    uint rng = 0u, dimension = 0u, sequence = 0u;
    bool calibrated = false, units = false;
    float nearRay = 1e-3f;
    bool clearView = true;

    const bool hdriVisible = (params.hdriParams.y > 0.5f);
    const float hdriRot = params.hdriParams.x;
    const float ambientIntensity = params.hdriParams.z;
    const uint maxBounces = clamp(params.maxBounces, 1u, 16u);
    units = (params.passInfo.w & 1u) != 0u;
    calibrated = params.passInfo.w != 0u;
    nearRay = calibrated ? 5e-5f : 1e-3f;
    const float indirectLimit = params.cameraWorld.w;

    float3 rayOrigin = float3(0.0f), rayDir = float3(0.0f, 0.0f, -1.0f);
    float3 starWay = float3(0.0f);
    WFHit hit;
    hit.instIdx = 0xFFFFFFFFu;
    hit.dist = 0.0f;
    hit.submeshIdx = 0u;
    hit.primId = 0u;
    hit.bx = 0.0f;
    hit.by = 0.0f;
    bool frontFace = true;
    bool outside = true;
    float surroundings = 1.0f;
    float insideOffset = 1.5e-3f;
    float tintDepth = 0.0f;
    float matDispersion = 0.0f;
    uint matFlags = 0u;
    bool clearStep = false;
    bool within = false;
    bool faded = false;
    uint primaryLobe = 0u;
    int spectralChannel = -1;
    uint crossings = 0u;
    float matte = 0.0f;
    float minAlpha = 0.0f;
    uint transmissionMask = 0u;

    if (validSlot) do {
        pathId = queueA[slot];
        WFRay curRay = raysA[slot];
        rayOrigin = float3(curRay.ox, curRay.oy, curRay.oz);
        rayDir = float3(curRay.dx, curRay.dy, curRay.dz);
        hit = hits[slot];

        tpEta = pathThroughput[pathId];
        rngPack = pathRng[pathId];
        auxPack = pathAux[pathId];
        if (kHasExtendedBSDF) insideTrv = pathInside[pathId];

        rng = rngPack.x;
        dimension = rngPack.y;
        sequence = rngPack.z;
        uint flags = rngPack.w;
        bounce = flags & 63u;
        clearStep = (flags & kWFFlagClearStep) != 0u;
        clearView = (flags & kWFFlagClearView) != 0u;
        within = (flags & kWFFlagWithin) != 0u;
        faded = (flags & kWFFlagFaded) != 0u;
        primaryLobe = (flags >> 9u) & 3u;
        spectralChannel = int((flags >> 11u) & 3u) - 1;
        crossings = (flags >> 13u) & 15u;

        survival = auxPack.x;
        matte = auxPack.y;
        minAlpha = auxPack.z;
        transmissionMask = as_type<uint>(auxPack.w);
        if (kHasEnvEffects) {
            starWay = float3(pathAov[pathId * 3u + 2u].xyz);
        }

        bool didHit = (hit.instIdx != 0xFFFFFFFFu);

        if (kHasExtendedBSDF && transmissionMask != 0u) {
            float3 seen[kPTLightGroups];
            float surfaceDistance = didHit ? hit.dist : 1e6f;
            float3 incoming = ptTransmittedRadiance(rayOrigin, rayDir, surfaceDistance, surfaceDistance, insideTrv.rgb,
                                                   lights, lightExtra, params.lightCount, transmissionMask, seen);
            float3 val = tpEta.rgb * incoming;
            addedRad += bounce == 1u ? val : ptIndirect(val, indirectLimit, survival);
            transmissionMask = 0u;
            if (bounce >= maxBounces && !clearStep) {
                didHit = false;
                break;
            }
        }

        bool portal = kHasExtendedBSDF && didHit && (materials[submeshes[hit.submeshIdx].materialIndex].materialFlags & kPTRayPortal) != 0u;
        if (kHasExtendedBSDF && portal && crossings < kPTMaxPortalCrossings) {
            device const PTMaterial& pMat = materials[submeshes[hit.submeshIdx].materialIndex];
            ++crossings;
            float3 entry = rayOrigin + rayDir * hit.dist;
            rayOrigin = entry * pMat.pbrParams.xyz + pMat.emissiveAndCutoff.xyz;
            if (any(pMat.sheenParams.xyz != float3(0.0f))) starWay = rayDir = pMat.sheenParams.xyz;
            tpEta.rgb *= pMat.subsurfaceColorAndFactor.xyz;
            nextRayOut.ox = rayOrigin.x; nextRayOut.oy = rayOrigin.y; nextRayOut.oz = rayOrigin.z;
            nextRayOut.dx = rayDir.x;    nextRayOut.dy = rayDir.y;    nextRayOut.dz = rayDir.z;
            outPathId = pathId;
            outBin = uchar(wfOctBin64(rayDir));
            alive = true;
            break;
        }
        if (kHasExtendedBSDF && portal) {
            break;
        }

        if (!didHit) {
            float envScale = units ? ambientIntensity : max(ambientIntensity, hdriVisible ? 1.0f : 0.25f);
            const float matteScale = ambientIntensity * (1.0f + params.nightSky.x);
            if (calibrated || params.nightSky.x > 0.0f) envScale = mix(envScale, calibrated ? matteScale : max(envScale, matteScale), matte);
            float3 envCol = sample_hdri_equirect(hdriTex, hdriSampler, rayDir, hdriRot);
            if (kHasEnvEffects && any(starWay != float3(0.0f))) envCol += min(ptNightStars(starWay, false, params), 1.0f);
            envCol *= envScale;
            if (kHasEnvEffects && bounce <= 2u && params.fogColorAndDensity.w > 1e-6f) {
                float skyFog = ptComputeHeightFogFactor(rayOrigin, rayDir, 60.0f, params.fogColorAndDensity, params.fogHeightParams);
                envCol = mix(envCol, params.fogColorAndDensity.rgb, skyFog);
            }
            addedRad += ptIndirect(tpEta.rgb * envCol, indirectLimit, survival);
            break;
        }

        if (kHasExtendedBSDF) insideTrv.w += hit.dist;

        device const PTInstanceMeta& inst = instances[hit.instIdx];
        PTSubmeshMeta sm = submeshes[hit.submeshIdx];
        device const PTMaterial& mat = materials[sm.materialIndex];
        // Copies that share a material differ, as in pathtrace_rows_kernel.
        const CopyLook own = ptCopyLook(inst, mat.maps.drawn.z);
        const float2 slide = own.slide.xy;
        smLightMask = sm.lightMask;
        matFlags = mat.materialFlags;
        matDispersion = saturate(mat.dispersion);

        uint triBase = sm.indexOffset + hit.primId * 3u;
        uint i0 = indices[triBase + 0u];
        uint i1 = indices[triBase + 1u];
        uint i2 = indices[triBase + 2u];
        PTVertex v0 = vertices[sm.vertexOffset + i0];
        PTVertex v1 = vertices[sm.vertexOffset + i1];
        PTVertex v2 = vertices[sm.vertexOffset + i2];

        float2 bary = float2(hit.bx, hit.by);
        float w0 = max(0.0f, 1.0f - bary.x - bary.y);
        float w1 = bary.x;
        float w2 = bary.y;

        float3 localPos = v0.positionAndU.xyz * w0 + v1.positionAndU.xyz * w1 + v2.positionAndU.xyz * w2;
        float3 localN   = v0.normalAndV.xyz   * w0 + v1.normalAndV.xyz   * w1 + v2.normalAndV.xyz   * w2;
        worldP = (inst.modelMatrix * float4(localPos, 1.0f)).xyz;

        float3 edgeA = (inst.modelMatrix * float4(v1.positionAndU.xyz - v0.positionAndU.xyz, 0.0f)).xyz;
        float3 edgeB = (inst.modelMatrix * float4(v2.positionAndU.xyz - v0.positionAndU.xyz, 0.0f)).xyz;
        if (ptIsCurve(sm)) {
            fiberRadius = mix(v0.positionAndU.w, v1.positionAndU.w, bary.x);
            v0.positionAndU.w = v1.positionAndU.w = v2.positionAndU.w = 0.5f;
            ptCurveFrame(inst.modelMatrix, float3x3(inst.normalMatrixCol0.xyz, inst.normalMatrixCol1.xyz, inst.normalMatrixCol2.xyz),
                         v0, v1, bary.x, rayOrigin + rayDir * hit.dist, worldP, localPos, localN, edgeA, edgeB);
        }
        float3 face = cross(edgeA, edgeB);
        float major = max(max(abs(face.x), abs(face.y)), abs(face.z));
        float3 geomN = ptSafeNormalize(face / max(major, 1e-30f), float3(0.0f, 1.0f, 0.0f));
        if ((inst.flags & kPTInstFlagNegativeScale) != 0u) geomN = -geomN;

        float3x3 normalMat = float3x3(inst.normalMatrixCol0.xyz, inst.normalMatrixCol1.xyz, inst.normalMatrixCol2.xyz);
        float3 smoothN = ptSafeNormalize(normalMat * localN, geomN);
        frontFace = (dot(rayDir, geomN) < 0.0f);
        Ng = frontFace ? geomN : -geomN;
        N = (dot(smoothN, Ng) >= 0.0f) ? smoothN : -smoothN;
        V = -rayDir;
        if (dot(N, V) < 1e-4f && (!calibrated || (kHasExtendedBSDF && mat.coatTransParams.z > 0.0f))) {
            N = Ng;
        }

        if (mat.normalTexIndex >= 0) {
            float2 uv0 = mapUV(mat.maps.normal, i0, float2(v0.positionAndU.w, v0.normalAndV.w), coordinates);
            float2 uv1 = mapUV(mat.maps.normal, i1, float2(v1.positionAndU.w, v1.normalAndV.w), coordinates);
            float2 uv2 = mapUV(mat.maps.normal, i2, float2(v2.positionAndU.w, v2.normalAndV.w), coordinates);
            float2 duv1 = uv1 - uv0;
            float2 duv2 = uv2 - uv0;
            float det = duv1.x * duv2.y - duv1.y * duv2.x;
            float3 triT, triB;
            if (abs(det) > 1e-8f) {
                float invDet = 1.0f / det;
                float3 rawT = (edgeA * duv2.y - edgeB * duv1.y) * invDet;
                float3 rawB = (edgeB * duv1.x - edgeA * duv2.x) * invDet;
                triT = ptSafeNormalize(rawT - N * dot(rawT, N), float3(1.0f, 0.0f, 0.0f));
                float handedness = (dot(cross(N, triT), rawB) < 0.0f) ? -1.0f : 1.0f;
                triB = cross(N, triT) * handedness;
            } else {
                ptMakeOrthoBasis(N, triT, triB);
            }
            float3 nSample = sampleSurfaceMap(normalArray, texSampler,
                slide + ptInterpolateHitUV(mat.maps.normal, coordinates, sm, hit.primId, bary, vertices, indices), mat.maps.normal, tiles).xyz;
            float nScale = max(mat.pbrParams.w, 0.0f);
            if (kHasExtendedBSDF && mat.maps.skin.x > 0.0f) nScale *= abs(mat.maps.skin.w) - 1.0f;
            float3 nTS = ptSafeNormalize(float3((nSample.xy * 2.0f - 1.0f) * nScale, nSample.z * 2.0f - 1.0f), float3(0.0f, 0.0f, 1.0f));
            float3 mappedN = ptSafeNormalize(triT * nTS.x + triB * nTS.y + N * nTS.z, N);
            if (dot(mappedN, Ng) > 0.0f && dot(mappedN, V) > 1e-4f) N = mappedN;
        }

        float4 hitBaseColor = mat.baseColor * ptInstanceColor(inst, mat.maps.drawn.z)
            * ptPointColor(mat.maps.pointColor, coordinates, sm, hit.primId, bary, indices);
        float4 texSample = (mat.baseColorTexIndex >= 0)
            ? sampleSurfaceMap(baseColorArray, texSampler,
                slide + ptInterpolateHitUV(mat.maps.base, coordinates, sm, hit.primId, bary, vertices, indices), mat.maps.base, tiles)
            : float4(1.0f);
        baseColor = saturate(hitBaseColor.rgb * texSample.rgb);
        if (mat.edgeTint.w > 0.0f) {
            float x = 1.0f - saturate(abs(dot(N, V)));
            baseColor = mix(baseColor, mat.edgeTint.rgb, x*x*x*x*x);
        }

        if (mat.maps.occlusion.z > 0u || mat.maps.occlusion.w != 0xffffffffu) {
            float2 aoUV = slide + ptInterpolateHitUV(mat.maps.occlusion, coordinates, sm, hit.primId, bary, vertices, indices);
            float ao = sampleSurfaceMap(occlusionArray, texSampler, aoUV, mat.maps.occlusion, tiles).r;
            surroundings = mix(1.0f, ao, saturate(mat.pbrParams.z));
        }
        float3 emissiveTex = (mat.emissiveTexIndex >= 0)
            ? sampleSurfaceMap(emissiveArray, texSampler,
                slide + ptInterpolateHitUV(mat.maps.emission, coordinates, sm, hit.primId, bary, vertices, indices), mat.maps.emission, tiles).rgb
            : float3(1.0f);
        float3 emissive = max(mat.emissiveAndCutoff.rgb * emissiveTex, float3(0.0f));
        metallic = saturate(mat.pbrParams.x);
        roughness = clamp(mat.pbrParams.y, 0.02f, 1.0f);
        if (mat.metallicRoughnessTexIndex >= 0) {
            float4 mrSample = sampleSurfaceMap(metallicRoughnessArray, texSampler,
                slide + ptInterpolateHitUV(mat.maps.combined, coordinates, sm, hit.primId, bary, vertices, indices), mat.maps.combined, tiles);
            roughness = clamp(roughness * mrSample.g, 0.02f, 1.0f);
            metallic = saturate(metallic * mrSample.b);
        }
        roughness = clamp(roughness * own.roughness, 0.02f, 1.0f);
        clearcoat = kHasExtendedBSDF ? saturate(mat.coatTransParams.x) : 0.0f;
        clearcoatRoughness = kHasExtendedBSDF ? clamp(mat.coatTransParams.y, 0.02f, 1.0f) : 0.02f;
        transmission = kHasExtendedBSDF ? (saturate(mat.coatTransParams.z) * (1.0f - metallic)) : 0.0f;
        ior = max(mat.coatTransParams.w, 1.01f);
        sheenColor = kHasExtendedBSDF ? max(mat.sheenParams.rgb, float3(0.0f)) : float3(0.0f);
        sheenRoughness = kHasExtendedBSDF ? clamp(mat.sheenParams.w, calibrated ? 0.2f : 0.05f, 1.0f) : 0.5f;
        iridFactor = kHasExtendedBSDF ? saturate(mat.iridescenceFactor) : 0.0f;
        iridThicknessNM = kHasExtendedBSDF ? clamp(mat.iridescenceThicknessNM, 100.0f, 1200.0f) : 420.0f;
        sssFactor = kHasExtendedBSDF ? (saturate(mat.subsurfaceColorAndFactor.w) * (1.0f - metallic) * (1.0f - transmission)) : 0.0f;
        // As in the row kernel, secondary skin hits use local diffuse without legacy glow.
        if (kHasExtendedBSDF && mat.maps.skin.x > 0.0f) sssFactor = 0.0f;
        sssColor = kHasExtendedBSDF ? max(mat.subsurfaceColorAndFactor.rgb, float3(0.02f)) : float3(0.02f);
        fiberRough = kHasExtendedBSDF ? mat.maps.closure.z : 0.0f;
        aniso = kHasExtendedBSDF ? mat.maps.closure.x : 0.0f;

        if (kHasPatterns) {
            uint ptPatternCode = (mat.materialFlags >> 8u) & 0xFFu;
            if (ptPatternCode != 0u) {
                float ptPatternScale = float(mat.materialFlags >> 16u) * 0.01f;
                float3 objScale = float3(length(inst.modelMatrix[0].xyz), length(inst.modelMatrix[1].xyz), length(inst.modelMatrix[2].xyz));
                float3 metricPos = localPos * objScale + own.slide * (kCopySlide / max(ptPatternScale, 0.01f));
                emissive += ptApplyProceduralSurfacePattern(ptPatternCode, ptPatternScale, metricPos, baseColor, roughness);
                N = ptApplyProceduralSurfaceBump(ptPatternCode, ptPatternScale, metricPos, inst.modelMatrix, N, Ng, V);
            }
        }

        if (calibrated && transmission == 0.0f) N = ptAdjustedGlossNormal(N, V, Ng);

        if (params.sampling.w != 0u && bounce == 1u && primaryLobe == 2u && transmission == 0.0f) {
            half4 guide = pathAov[pathId * 3u];
            if (guide.w > 0.0h) pathAov[pathId * 3u] = half4(guide.rgb * half3(saturate(baseColor)), 0.0h);
        }

        const bool traveledInside = kHasExtendedBSDF && !frontFace && (matFlags & kPTOpenSurface) == 0u;
        tintDepth = kHasExtendedBSDF ? as_type<float>(mat.maps.pointColor.y) : 0.0f;
        if (kHasExtendedBSDF) {
            if (any(insideTrv.rgb > 0.0f)) {
                tpEta.rgb *= exp(-insideTrv.rgb * max(hit.dist, 0.0f));
            } else if (!calibrated && traveledInside && transmission > 1e-3f && tintDepth <= 0.0f) {
                float3 sigmaA = -log(max(baseColor, float3(0.02f))) * 0.45f;
                tpEta.rgb *= exp(-sigmaA * max(hit.dist, 0.0f));
            } else if (traveledInside && within && sssFactor > 1e-3f) {
                float3 sigmaS = -log(max(sssColor, float3(0.03f))) * (2.2f / max(sssFactor, 0.18f));
                tpEta.rgb *= exp(-sigmaS * max(hit.dist, 0.0f));
            }
        }

        limit = indirectLimit;
        if (kHasEnvEffects && bounce <= 2u && params.fogColorAndDensity.w > 1e-6f) {
            float hitFog = ptComputeHeightFogFactor(rayOrigin, rayDir, hit.dist, params.fogColorAndDensity, params.fogHeightParams);
            if (hitFog > 1e-5f) {
                addedRad += ptIndirect(tpEta.rgb * params.fogColorAndDensity.rgb * hitFog, limit, survival);
                tpEta.rgb *= (1.0f - hitFog);
            }
        }

        ptMakeOrthoBasis(N, T, B);
        fiberAxis = T;
        if (kHasExtendedBSDF) {
            if (mat.maps.closure.x > 0.0f || mat.maps.closure.z > 0.0f) {
                T = ptSafeNormalize(edgeA - N * dot(N, edgeA), T);
                B = cross(N, T);
            }
            if (mat.maps.closure.y > 0.0f) {
                float tr = exp(-mat.maps.closure.y / max(0.05f, abs(dot(N, V))));
                addedRad += ptIndirect(tpEta.rgb * baseColor * (1.0f - tr), limit, survival);
                tpEta.rgb *= tr;
            }
            if (mat.maps.closure.z > 0.0f) {
                fiberAxis = ptFiberAxis(v0, v1, v2, edgeA, edgeB, N, T);
                if (ptIsCurve(sm)) fiberAxis = ptSafeNormalize(edgeB, T);
            }
        }
        if (any(emissive > float3(0.0f))) {
            addedRad += ptIndirect(tpEta.rgb * emissive, limit, survival);
        }

        if (calibrated) {
            roughness = max(roughness, sqrt(minAlpha));
            energy = ptSurfaceEnergy(dot(V, N), roughness, ior, baseColor, metallic);
        }
        if (limit > 0.0f && bounce >= 2u) {
            float peak = max(tpEta.r, max(tpEta.g, tpEta.b));
            survival = min(survival, sqrt(survival * peak * tpEta.w));
        }

        float3 magnitude = abs(worldP);
        float pScale = max(max(magnitude.x, magnitude.y), max(magnitude.z, hit.dist));
        float offset = calibrated ? max(nearRay, pScale * 1e-6f) : max(1e-3f, hit.dist * 1e-4f);
        insideOffset = calibrated ? offset : max(1.5e-3f, hit.dist * 1.5e-4f);
        shadowOrigin = worldP + Ng * offset;
        outside = frontFace || ((matFlags & kPTOpenSurface) != 0u && transmission == 0.0f);
        bool allowNEE = outside && (calibrated || transmission < 0.99f || clearcoat > 1e-3f || roughness > 0.08f);

        doShade = true;
        if (allowNEE && params.lightCount > 0u) {
            if (kShapedLights) {
                choice = ptChooseLights(lightExtra, lights, params.lightCount, smLightMask, units, worldP, N,
                                        bounce == 0u ? 8u : 4u, params.lightCount > lightExtra[3] ? rngNextFloat(rng) : 0.0f);
            }
            uint rounds = kShapedLights && choice.some ? choice.count : params.lightCount;
            clampedGloss = ptClampedGloss(calibrated, limit, roughness, transmission, params.hasAlphaMask);
            singleIndirect = !clampedGloss && (bounce >= 1u) && !clearView && (rounds > 1u) && (rounds <= 16u);
            if (singleIndirect) {
                float wArr[16];
                float totalW = 0.0f;
                for (uint n = 0u; n < rounds; ++n) {
                    wArr[n] = 0.0f;
                    const uint li = kShapedLights && choice.some ? choice.light[n] : n;
                    if (kShapedLights ? !ptReceives(lightExtra, smLightMask, li) : (smLightMask & (1u << li)) == 0u) continue;
                    PTLightUniform l = lights[li];
                    float pwr = l.colorAndIntensity.w;
                    if (pwr <= 0.0f) continue;
                    uint k = uint(l.positionAndKind.w + 0.5f);
                    if (units) pwr = radiantIntensity(k, pwr, l.spotParams.xy);
                    float w = ptLuminance(l.colorAndIntensity.rgb) * pwr;
                    if (kShapedLights && choice.some) w *= choice.share[n];
                    if (k == 0u) {
                        float nl = dot(N, ptSafeNormalize(-l.directionAndRange.xyz, float3(0.0f, 1.0f, 0.0f)));
                        w *= max((nl > 1e-4f) ? nl : (sssFactor > 1e-3f ? 0.15f : 0.0f), kPTUnseenLamp);
                    } else {
                        float3 toL = l.positionAndKind.xyz - worldP;
                        float d2 = max(dot(toL, toL), 1e-3f);
                        float3 dirL = toL * rsqrt(d2);
                        float nl = dot(N, dirL);
                        float facing = max((nl > 1e-4f) ? nl : (sssFactor > 1e-3f ? 0.15f : 0.0f), kPTUnseenLamp);
                        if (k == 3u) {
                            float areaW = max(l.spotParams.x, 1e-3f);
                            float areaH = max(l.spotParams.y, 1e-3f);
                            float cosL = max(dot(-dirL, ptSafeNormalize(l.directionAndRange.xyz, float3(0.0f, -1.0f, 0.0f))), 0.05f);
                            w *= (areaW * areaH * cosL) / max(d2, 0.25f * areaW * areaH);
                            facing = max(facing, 0.08f);
                        } else {
                            w /= d2;
                        }
                        w *= facing;
                    }
                    if (w > 0.0f) { wArr[n] = w; totalW += w; }
                }
                if (totalW <= 0.0f) {
                    rounds = 0u;
                } else {
                    float target = rngNextFloat(rng) * totalW;
                    float acc = 0.0f, chosenW = 0.0f;
                    for (uint n = 0u; n < rounds; ++n) {
                        if (wArr[n] <= 0.0f) continue;
                        acc += wArr[n];
                        chosenRound = n;
                        chosenW = wArr[n];
                        if (target <= acc) break;
                    }
                    indirectLightWeight = totalW / max(chosenW, 1e-30f);
                    rounds = 1u;
                }
            }
            maxRounds = rounds;
            hasNextShadowCheck = (rounds > 0u);
        }
    } while (false);

    // SIMD-synchronized NEE shadow ray emission loop:
    // Reserve consecutive slots for each SIMD group and link each path in light order.
    uint simdMaxRounds = simd_max(maxRounds);
    uint shadowTail = ~0u;
    for (uint n = 0u; n < simdMaxRounds; ++n) {
        bool emitMain = false;
        float3 mainDir = float3(0.0f), mainContrib = float3(0.0f);
        float mainMaxDist = 0.0f;

        bool emitGlossy = false;
        float3 glossyDir = float3(0.0f), glossyContrib = float3(0.0f);
        float glossyMaxDist = 0.0f;

        if (doShade && hasNextShadowCheck && n < maxRounds) {
            const uint rn = singleIndirect ? chosenRound : n;
            const uint li = kShapedLights && choice.some ? choice.light[rn] : rn;
            bool receives = kShapedLights ? ptReceives(lightExtra, smLightMask, li) : ((smLightMask & (1u << li)) != 0u);
            if (receives) {
                PTLightUniform light = lights[li];
                uint kind = uint(light.positionAndKind.w + 0.5f);
                float3 lightColor = light.colorAndIntensity.rgb * indirectLightWeight;
                float intensity = light.colorAndIntensity.w;
                if (units) intensity = radiantIntensity(kind, intensity, light.spotParams.xy);
                float panelShare = 1.0f;
                if (kShapedLights) {
                    if (choice.some) lightColor *= choice.share[rn];
                    if (kind == 3u) panelShare = ptPanelShare(ptLightShape(lightExtra, li));
                    if (units) intensity /= panelShare;
                }
                if (intensity > 0.0f) {
                    float areaPDF = 0.0f;
                    bool glossyRay = calibrated && ptGlossVisibilitySupported(units, params.hasAlphaMask) && kind == 3u &&
                        roughness < (bounce == 0u || clampedGloss ? 0.32f : 0.14f) &&
                        aniso == 0.0f && fiberRough == 0.0f && clearcoat == 0.0f && iridFactor == 0.0f && all(sheenColor == float3(0.0f));
                    float3 L = float3(0.0f, 1.0f, 0.0f);
                    float attenuation = 1.0f;
                    float shadowMaxDist = kPTSunReach;
                    bool validLightSample = true;

                    if (kind == 0u) {
                        L = ptSafeNormalize(-light.directionAndRange.xyz, float3(0.0f, 1.0f, 0.0f));
                        if (kShapedLights && ptLightShape(lightExtra, li).size > 0.0f)
                            attenuation = ptAimInCone(L, ptLightShape(lightExtra, li).size, ptSamplePair(rng, dimension, sequence, calibrated));
                    } else if (kind == 3u) {
                        float areaW = light.spotParams.x;
                        float areaH = light.spotParams.y;
                        float rollRad = light.spotParams.w;
                        float3 areaDir = ptSafeNormalize(light.directionAndRange.xyz, float3(0.0f, -1.0f, 0.0f));
                        float3 areaRight, areaUp;
                        ptAreaFrame(areaDir, rollRad, areaRight, areaUp);
                        if (glossyRay) {
                            float nv = max(dot(V, N), 1e-4f);
                            float a = max(roughness * roughness, 0.0025f);
                            float3 view = float3(dot(V, T), dot(V, B), nv);
                            float2 draw = ptSamplePair(rng, dimension, sequence, calibrated);
                            float3 localH = sampleGGXVNDF(view, a, draw.x, draw.y);
                            float3 H = ptSafeNormalize(T * localH.x + B * localH.y + N * localH.z, N);
                            float3 R = reflect(-V, H);
                            float incidence = -dot(R, areaDir);
                            float nl = dot(R, N);
                            if (incidence > 1e-5f && nl > 0.0f && dot(R, Ng) > 0.0f) {
                                float t = dot(worldP - light.positionAndKind.xyz, areaDir) / incidence;
                                float3 rel = worldP + t * R - light.positionAndKind.xyz;
                                if (t > 3.0f * nearRay && abs(dot(rel, areaRight)) < areaW * 0.5f &&
                                    abs(dot(rel, areaUp)) < areaH * 0.5f &&
                                    (!kShapedLights || ptOnPanel(ptLightShape(lightExtra, li), float2(dot(rel, areaRight) / areaW, dot(rel, areaUp) / areaH)))) {
                                    float3 F = ptSurfaceFresnel(saturate(dot(V, H)), baseColor, metallic, ior);
                                    if (transmission > 1e-3f) {
                                        float glassF = ptInterfaceReflectance(dot(V, H), 1.0f / ior);
                                        F = mix(F, float3(glassF), transmission);
                                    }
                                    float weight = ptGGXG2OverG1(nv, nl, a);
                                    float pdf = ptGlossPDF(dot(N, H), nv, a);
                                    weight *= ptPowerWeight(pdf, t * t / (areaW * areaH * panelShare * incidence));
                                    if (light.directionAndRange.w > 0.0f) {
                                        float q = t / light.directionAndRange.w;
                                        float w = saturate(1.0f - q * q * q * q);
                                        weight *= w * w;
                                    }
                                    float3 reflected = tpEta.rgb * lightColor * intensity * F * energy.rgb * weight;
                                    if (kShapedLights)
                                        reflected *= ptLightPattern(lightExtra, ptLightShape(lightExtra, li), 3u, -R, float2(dot(rel, areaRight) / areaW, dot(rel, areaUp) / areaH));
                                    float3 contrib = ptIndirect(reflected, limit, survival);
                                    if (light.spotParams.z > 0.5f) {
                                        emitGlossy = true;
                                        glossyDir = R;
                                        glossyMaxDist = t - 2.0f * nearRay;
                                        glossyContrib = contrib;
                                    } else {
                                        addedRad += contrib;
                                    }
                                }
                            }
                        }
                        float2 uvLight = ptSamplePair(rng, dimension, sequence, calibrated);
                        uvLight = kShapedLights ? ptPanelPoint(ptLightShape(lightExtra, li), uvLight) : uvLight - 0.5f;
                        float3 samplePos = light.positionAndKind.xyz + areaRight * (uvLight.x * areaW) + areaUp * (uvLight.y * areaH);
                        float3 toLight = samplePos - worldP;
                        float distSq = max(dot(toLight, toLight), 1e-4f);
                        float dist = sqrt(distSq);
                        L = toLight / dist;
                        shadowMaxDist = max(dist - 2.0f * nearRay, nearRay);
                        float cosLight = max(dot(-L, areaDir), 0.0f);
                        if (cosLight <= 1e-4f) {
                            validLightSample = false;
                        } else {
                            areaPDF = distSq / (cosLight * areaW * areaH * panelShare);
                            attenuation = ptPanelAttenuation(cosLight, areaW, areaH, panelShare, distSq, units);
                            float range = light.directionAndRange.w;
                            if (range > 0.0f) {
                                float ratio = dist / range;
                                float r2 = ratio * ratio;
                                float w = saturate(1.0f - r2 * r2);
                                attenuation *= w * w;
                            }
                            if (kShapedLights) lightColor *= ptLightPattern(lightExtra, ptLightShape(lightExtra, li), 3u, -L, uvLight);
                        }
                    } else {
                        float3 toLight = light.positionAndKind.xyz - worldP;
                        float distSq = max(dot(toLight, toLight), 1e-4f);
                        float dist = sqrt(distSq);
                        L = toLight / dist;
                        shadowMaxDist = max(dist - 2.0f * nearRay, nearRay);
                        attenuation = 1.0f / distSq;
                        float range = light.directionAndRange.w;
                        if (range > 0.0f) {
                            float ratio = dist / range;
                            float r2 = ratio * ratio;
                            float w = saturate(1.0f - r2 * r2);
                            attenuation *= w * w;
                        }
                        if (kind == 2u) {
                            float3 spotDir = ptSafeNormalize(light.directionAndRange.xyz, float3(0.0f, -1.0f, 0.0f));
                            attenuation *= spotFalloff(light.spotParams.xy, L, spotDir, units, dot(toLight, toLight) < distSq);
                        }
                        if (kShapedLights) {
                            device const PTLightShape& shape = ptLightShape(lightExtra, li);
                            lightColor *= ptLightPattern(lightExtra, shape, kind, -L, float2(0.0f));
                            if (shape.size > 0.0f) {
                                if (dist < shape.size) attenuation *= distSq / (shape.size * shape.size);
                                bool clamped = dot(toLight, toLight) < distSq;
                                bool outsideBall = !clamped && dist > shape.size;
                                attenuation *= ptAimAtBall(L, dist, shape.size, ptSamplePair(rng, dimension, sequence, calibrated), clamped);
                                shadowMaxDist = outsideBall
                                    ? ptBallShadowLimit(light.positionAndKind.xyz, worldP, shadowOrigin, L, shape.size, dist, nearRay)
                                    : max(dist - 2.0f * nearRay, nearRay);
                            }
                        }
                    }

                    if (validLightSample) {
                        float NdotL = dot(N, L);
                        if (attenuation > 1e-6f && (NdotL > 1e-4f || sssFactor > 1e-3f || fiberRough > 0.0f)) {
                            if (NdotL <= 1e-4f && sssFactor > 1e-3f) {
                                float3 sssContrib = ptSkinGlow(N, V, L, NdotL, sssFactor, sssColor, baseColor);
                                addedRad += ptIndirect(tpEta.rgb * sssContrib * lightColor * (intensity * attenuation), limit, survival);
                            } else {
                                float3 diffuseBRDF;
                                float3 brdfNdotL = evaluateDirectBRDF(
                                    N, V, L,
                                    baseColor, metallic, roughness,
                                    clearcoat, clearcoatRoughness,
                                    transmission, ior,
                                    sheenColor, sheenRoughness,
                                    iridFactor, iridThicknessNM, T, aniso, calibrated, energy, diffuseBRDF
                                );
                                if (fiberRough > 0.0f) {
                                    brdfNdotL = ptFiberDirect(baseColor, N, V, L, fiberAxis, fiberRough, brdfNdotL, diffuseBRDF, fiberRadius);
                                }
                                if (calibrated && sssFactor > 1e-3f) {
                                    float edge = 1.0f - saturate(NdotL);
                                    float3 glow = ptSkinGlow(N, V, L, 0.0f, sssFactor, sssColor, baseColor) * (edge * edge);
                                    brdfNdotL += glow;
                                    diffuseBRDF += glow;
                                }
                                if (glossyRay) {
                                    float3 H = ptSafeNormalize(V + L, N);
                                    float nv = max(dot(V, N), 1e-4f);
                                    float pdf = ptGlossPDF(dot(N, H), nv, max(roughness * roughness, 0.0025f));
                                    float weight = dot(L, Ng) > 0.0f ? ptPowerWeight(areaPDF, pdf) : 0.0f;
                                    brdfNdotL = diffuseBRDF + weight * (brdfNdotL - diffuseBRDF);
                                }
                                float3 direct = tpEta.rgb * brdfNdotL * lightColor * (intensity * attenuation);
                                if (any(direct > 0.0f)) {
                                    if (light.spotParams.z > 0.5f) {
                                        emitMain = true;
                                        mainDir = L;
                                        mainMaxDist = shadowMaxDist;
                                        mainContrib = ptIndirect(direct, limit, survival);
                                    } else {
                                        addedRad += ptIndirect(direct, limit, survival);
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        if (simd_any(emitGlossy)) {
            wfEmitShadowRaySIMD(emitGlossy, shadowOrigin, shadowTail, glossyDir, glossyMaxDist, glossyContrib, pathId, wf.maxShadowRays, ctrl, shadowQueue, simdLane);
        }
        if (simd_any(emitMain)) {
            wfEmitShadowRaySIMD(emitMain, shadowOrigin, shadowTail, mainDir, mainMaxDist, mainContrib, pathId, wf.maxShadowRays, ctrl, shadowQueue, simdLane);
        }
    }
    // BSDF Importance Sampling + Russian Roulette for next bounce
    if (doShade) {
        float3 Ve = float3(dot(V, T), dot(V, B), max(dot(V, N), 1e-4f));
        float NdotV = max(dot(N, V), 1e-4f);
        float f0Dielectric = pow((ior - 1.0f) / (ior + 1.0f), 2.0f);
        float3 F0 = mix(float3(f0Dielectric), baseColor, metallic);
        if (iridFactor > 1e-4f) {
            float3 iridSpec = ptEvalThinFilmIridescence(NdotV, iridThicknessNM, 1.42f);
            float3 iridF0 = mix(iridSpec * 0.85f, F0 * iridSpec * 1.45f, metallic);
            F0 = mix(F0, clamp(iridF0, float3(0.02f), float3(1.0f)), iridFactor);
        }
        float FcCoat = (outside && clearcoat > 1e-4f) ? (ptFresnelSchlickScalar(NdotV, 0.04f) * clearcoat) : 0.0f;
        float pCoat = clamp(FcCoat, 0.0f, 0.85f);

        float2 decision = calibrated ? ptSamplePair(rng, dimension, sequence, true) : float2(rngNextFloat(rng), 0.0f);
        float uLobe = decision.x;
        float2 scatter = ptSamplePair(rng, dimension, sequence, calibrated);
        float u1 = scatter.x, u2 = scatter.y;
        float aimed = 1.0f;

        float3 nextDir = float3(0.0f);
        float3 nextOrigin = shadowOrigin;
        clearStep = false;
        bool validNext = true;

        if (kHasExtendedBSDF && uLobe < pCoat) {
            if (bounce == 0u) primaryLobe = 1u;
            if (kHasEnvEffects) starWay = ptStarWay(starWay, clearcoatRoughness, reflect(-V, N));
            matte = max(matte, smoothstep(0.3f, 0.7f, clearcoatRoughness));
            float alphaCC = max(clearcoatRoughness * clearcoatRoughness, 0.0025f);
            float3 Hlocal = sampleGGXVNDF(Ve, alphaCC, u1, u2);
            float3 H = ptSafeNormalize(T * Hlocal.x + B * Hlocal.y + N * Hlocal.z, N);
            nextDir = reflect(-V, H);
            float NdotL = dot(N, nextDir);
            if (NdotL <= 1e-4f || dot(Ng, nextDir) <= 0.0f) {
                validNext = false;
            } else {
                float VdotH = max(dot(V, H), 0.0f);
                float FcH = ptFresnelSchlickScalar(VdotH, 0.04f) * clearcoat;
                float gRatio = ptGGXG2OverG1(NdotV, NdotL, alphaCC);
                tpEta.rgb *= (FcH * gRatio * surroundings) / max(pCoat, 1e-4f);
            }
        } else {
            float invBaseProb = kHasExtendedBSDF ? (1.0f / max(1.0f - pCoat, 1e-4f)) : 1.0f;
            float baseAtten = kHasExtendedBSDF ? ((1.0f - FcCoat) * invBaseProb) : 1.0f;
            float uBase = kHasExtendedBSDF ? ((uLobe - pCoat) * invBaseProb) : uLobe;

            if (kHasExtendedBSDF && transmission > 1e-3f && uBase < transmission) {
                if (bounce == 0u) primaryLobe = 1u;
                float effectiveIOR = ior;
                if (matDispersion > 1e-4f && ior > 1.05f) {
                    if (spectralChannel < 0) {
                        spectralChannel = min(int(rngNextFloat(rng) * 3.0f), 2);
                        float3 heroWeight = (spectralChannel == 0) ? float3(3.0f, 0.0f, 0.0f)
                            : ((spectralChannel == 1) ? float3(0.0f, 3.0f, 0.0f) : float3(0.0f, 0.0f, 3.0f));
                        tpEta.rgb *= heroWeight;
                    }
                    float iorShift = (spectralChannel == 0) ? -1.0f : ((spectralChannel == 2) ? 1.0f : 0.0f);
                    effectiveIOR = max(1.01f, ior + iorShift * matDispersion * 0.14f * (ior - 1.0f));
                }
                float alphaG = max(roughness * roughness, 0.001f);
                float3 H = N;
                if (roughness >= 0.04f) {
                    float3 Hl = sampleGGXVNDF(Ve, alphaG, u1, u2);
                    H = ptSafeNormalize(T * Hl.x + B * Hl.y + N * Hl.z, N);
                }
                float f0Disp = pow((effectiveIOR - 1.0f) / (effectiveIOR + 1.0f), 2.0f);
                float eta = frontFace ? (1.0f / effectiveIOR) : effectiveIOR;
                float cosI = clamp(dot(V, H), 0.0f, 1.0f);
                float sin2T = eta * eta * max(0.0f, 1.0f - cosI * cosI);
                float Fr = calibrated ? ptInterfaceReflectance(cosI, eta) : ptFresnelSchlickScalar(cosI, f0Disp);
                bool tir = (sin2T >= 1.0f);
                const bool deep = tintDepth > 0.0f && (matFlags & kPTOpenSurface) == 0u;
                float3 interfaceTint = deep ? float3(1.0f) : sqrt(max(baseColor, float3(0.0f)));
                float tintWeight = calibrated && roughness >= 0.04f && !tir ? max(0.05f, dot(interfaceTint, float3(1.0f / 3.0f))) : 1.0f;
                float normalization = Fr + (1.0f - Fr) * tintWeight;
                if (tir || (calibrated ? decision.y : rngNextFloat(rng)) < Fr / normalization) {
                    nextDir = reflect(-V, H);
                    if (dot(Ng, nextDir) <= 0.0f) nextDir = reflect(-V, Ng);
                    float3 reflTint = (iridFactor > 1e-4f) ? mix(float3(1.0f), ptEvalThinFilmIridescence(cosI, iridThicknessNM, 1.38f) * 1.35f, iridFactor) : float3(1.0f);
                    tpEta.rgb *= reflTint * (calibrated ? baseAtten * normalization : baseAtten / max(transmission, 1e-4f));
                } else {
                    nextDir = refract(-V, H, eta);
                    if (dot(nextDir, nextDir) < 1e-6f) {
                        nextDir = reflect(-V, Ng);
                    } else {
                        nextDir = ptSafeNormalize(nextDir, -Ng);
                        if (bounce == 0u) primaryLobe = 2u;
                        if (calibrated) {
                            if (dot(nextDir, Ng) >= 0.0f) validNext = false;
                            if (validNext && units && params.lightCount > 0u) transmissionMask = smLightMask;
                            tpEta.w /= eta * eta;
                        }
                        if (validNext) {
                            nextOrigin = worldP - Ng * insideOffset;
                            float3 tint = calibrated ? interfaceTint * (eta * eta * normalization / tintWeight)
                                                     : (frontFace && !deep ? mix(float3(1.0f), baseColor, 0.35f) : float3(1.0f));
                            if (deep) insideTrv.rgb = frontFace ? -log(clamp(baseColor, 1e-3f, 1.0f)) / tintDepth : float3(0.0f);
                            tpEta.rgb *= tint * (calibrated ? baseAtten : baseAtten / max(transmission, 1e-4f));
                        }
                    }
                }
                if (validNext) {
                    if (kHasEnvEffects) starWay = ptStarWay(starWay, roughness, nextDir);
                    if (calibrated && roughness >= 0.04f) tpEta.rgb *= ptGGXG2OverG1(NdotV, abs(dot(N, nextDir)), alphaG);
                    clearStep = calibrated && bounce + 1u < kPTMaxClearBounces && (!frontFace || dot(Ng, nextDir) < 0.0f);
                }
            } else {
                float pOpaque = max(1.0f - transmission, 1e-4f);
                float uOpaque = saturate((uBase - transmission) / pOpaque);
                float opaqueWeight = (calibrated ? baseAtten : baseAtten / pOpaque) * surroundings;
                float3 Fview = calibrated && iridFactor == 0.0f ? ptSurfaceFresnel(NdotV, baseColor, metallic, ior) : ptFresnelSchlick(NdotV, F0);
                float3 diffuseView = calibrated && iridFactor == 0.0f ? float3(energy.w) : Fview;
                float specW = max(ptLuminance(Fview), 1e-4f);
                float diffW = (1.0f - metallic) * max(ptLuminance(baseColor * (1.0f - diffuseView)), 1e-4f);
                float fiberPeak = calibrated ? max(sheenColor.r, max(sheenColor.g, sheenColor.b)) : 0.0f;
                bool fibrous = fiberPeak > 1e-5f;
                float3 fibers = fibrous ? ptSheenBalance(NdotV, sheenRoughness, fiberPeak) : float3(1.0f, 1.0f, 0.0f);
                if (fibrous) diffW += ptLuminance(sheenColor) * fibers.z;
                float pSpec = (metallic > 0.99f && !fibrous) ? 1.0f : clamp(specW / max(specW + diffW, 1e-5f), 0.08f, 0.95f);

                if (uOpaque < pSpec) {
                    if (bounce == 0u) primaryLobe = 1u;
                    if (roughness > 0.25f) clearView = false;
                    if (kHasEnvEffects) starWay = ptStarWay(starWay, roughness, reflect(-V, N));
                    matte = max(matte, smoothstep(0.3f, 0.7f, roughness));
                    float alpha = max(roughness * roughness, 0.0025f);
                    float3 H;
                    if (kAimedSky) {
                        validNext = ptAimGloss(skyAim, worldP, hdriRot, T, B, N, Ng, V, Ve, alpha, float2(u1, u2), rng, H, nextDir, aimed);
                    } else {
                        float3 Hlocal = sampleGGXVNDF(Ve, alpha, u1, u2);
                        H = ptSafeNormalize(T * Hlocal.x + B * Hlocal.y + N * Hlocal.z, N);
                        nextDir = reflect(-V, H);
                    }
                    float NdotL = dot(N, nextDir);
                    if (NdotL <= 1e-4f || dot(Ng, nextDir) <= 0.0f) {
                        validNext = false;
                    } else {
                        if (kAimedSky) tpEta.rgb *= aimed;
                        float VdotH = max(dot(V, H), 0.0f);
                        float3 Fh = calibrated && iridFactor == 0.0f ? ptSurfaceFresnel(VdotH, baseColor, metallic, ior) : ptFresnelSchlick(VdotH, F0);
                        float gRatio = ptGGXG2OverG1(NdotV, NdotL, alpha);
                        tpEta.rgb *= (energy.rgb * Fh * gRatio) * (opaqueWeight / max(pSpec, 1e-4f));
                        if (fibrous) tpEta.rgb *= fibers.y;
                    }
                } else {
                    starWay = float3(0.0f);
                    matte = 1.0f;
                    clearView = false;
                    float3 Llocal = sampleCosineHemisphere(u1, u2);
                    float pSSS = sssFactor * 0.46f;
                    if (pSSS > 1e-3f && rngNextFloat(rng) < pSSS) {
                        if (kAimedSky) {
                            // Thin parts lit from behind face the bright parts with their other side.
                            validNext = ptAimMatte(skyAim, worldP, hdriRot, T, B, -N, float2(u1, u2), rng, Llocal, aimed);
                            tpEta.rgb *= aimed;
                        }
                        nextDir = ptSafeNormalize(T * Llocal.x + B * Llocal.y - N * Llocal.z, -Ng);
                        if (dot(Ng, nextDir) >= 0.0f) nextDir = ptSafeNormalize(nextDir - Ng * (0.05f + dot(Ng, nextDir)), -Ng);
                        nextOrigin = worldP - Ng * insideOffset;
                        float3 sssTint = frontFace ? mix(baseColor, sssColor, 0.72f) : mix(float3(1.0f), sssColor, 0.45f);
                        tpEta.rgb *= sssTint * (opaqueWeight / max(1.0f - pSpec, 1e-4f));
                    } else {
                        if (kAimedSky) {
                            validNext = ptAimMatte(skyAim, worldP, hdriRot, T, B, N, float2(u1, u2), rng, Llocal, aimed);
                            tpEta.rgb *= aimed;
                        } else if (calibrated && ambientIntensity > 0.0f && bounce == 0u) {
                            float3 tpTmp = tpEta.rgb;
                            Llocal = ptSampleDiffuseEnvironment(Llocal, T, B, N, hdriTex, hdriSampler, hdriRot, rng, tpTmp);
                            tpEta.rgb = tpTmp;
                        }
                        nextDir = ptSafeNormalize(T * Llocal.x + B * Llocal.y + N * Llocal.z, N);
                        if (dot(Ng, nextDir) <= 0.0f) nextDir = ptSafeNormalize(nextDir + Ng * (0.05f - dot(Ng, nextDir)), Ng);
                        float3 H = ptSafeNormalize(V + nextDir, N);
                        float VdotH = max(dot(V, H), 0.0f);
                        float3 diffuseF = calibrated && iridFactor == 0.0f ? float3(energy.w) : ptFresnelSchlick(VdotH, F0);
                        if (calibrated) minAlpha = max(minAlpha, 0.5f * sqrt(max(0.0f, 1.0f - dot(nextDir, N) * kPTInvPi)));
                        float3 kD = (1.0f - diffuseF) * (1.0f - metallic);
                        float3 diffColor = kD * baseColor;
                        float sheenMax = max(sheenColor.r, max(sheenColor.g, sheenColor.b));
                        if (fibrous) {
                            float lobe = ptDistributionCharlie(max(dot(N, H), 0.0f), sheenRoughness)
                                * ptVisibilityAshikhmin(NdotV, max(dot(N, nextDir), 0.0f)) * kPTPi;
                            diffColor = diffColor * fibers.y + sheenColor * (lobe * fibers.x);
                        } else if (sheenMax > 1e-5f) {
                            float sheenScale = saturate(1.0f - sheenMax * (0.15f + 0.35f * pow(1.0f - NdotV, 2.0f)));
                            diffColor = diffColor * sheenScale + sheenColor * (0.25f + 0.5f * pow(1.0f - NdotV, 2.0f));
                        }
                        tpEta.rgb *= diffColor * (opaqueWeight / max(1.0f - pSpec, 1e-4f));
                    }
                }
            }
        }

        if (validNext && all(isfinite(tpEta.rgb)) && max(tpEta.r, max(tpEta.g, tpEta.b)) > (kAimedSky ? 1e-5f * min(aimed, 1.0f) : 1e-5f)) {
            uint rouletteStart = calibrated ? ((primaryLobe == 2u || clearStep) ? 4u : 2u) : 3u; // Earlier, and the limit for bright samples takes light away
            if (bounce >= rouletteStart && (transmissionMask == 0u || indirectLimit == 0.0f)) {
                float peak = max(tpEta.r, max(tpEta.g, tpEta.b)) * tpEta.w;
                if (kAimedSky) peak /= max(min(aimed, 1.0f), 1e-12f);
                float pSurvive = clamp(calibrated ? sqrt(peak) : peak, 0.05f, 0.95f);
                if (rngNextFloat(rng) > pSurvive) {
                    validNext = false;
                } else {
                    tpEta.rgb /= pSurvive;
                    if (indirectLimit > 0.0f) survival = min(1.0f, survival / pSurvive);
                }
            }
        } else {
            validNext = false;
        }

        if (validNext) {
            uint nextBounce = bounce + 1u;
            if (nextBounce < maxBounces || (kHasExtendedBSDF && (transmissionMask != 0u || clearStep))) {
                within = dot(nextDir, frontFace ? Ng : -Ng) < 0.0f;
                bounce = nextBounce;
                nextRayOut.ox = nextOrigin.x; nextRayOut.oy = nextOrigin.y; nextRayOut.oz = nextOrigin.z;
                nextRayOut.dx = nextDir.x;    nextRayOut.dy = nextDir.y;    nextRayOut.dz = nextDir.z;
                outPathId = pathId;
                outBin = uchar(wfOctBin64(nextDir));
                alive = true;
            }
        }
    }

    // Write updated path state back to global memory (skip radiance/state writes when unused!)
    if (validSlot) {
        if (any(addedRad != float3(0.0f))) {
            pathRadiance[pathId].rgb += addedRad;
        }
        if (alive) {
            pathThroughput[pathId] = tpEta;
            uint packedFlags = (bounce & 63u)
                | (within ? kWFFlagWithin : 0u)
                | (clearStep ? kWFFlagClearStep : 0u)
                | (clearView ? kWFFlagClearView : 0u)
                | (faded ? kWFFlagFaded : 0u)
                | ((primaryLobe & 3u) << 9u)
                | ((uint(spectralChannel + 1) & 3u) << 11u)
                | ((crossings & 15u) << 13u)
                | kWFFlagPathActive;
            pathRng[pathId] = uint4(rng, dimension, sequence, packedFlags);
            pathAux[pathId] = float4(survival, matte, minAlpha, as_type<float>(transmissionMask));
            if (kHasExtendedBSDF) pathInside[pathId] = insideTrv;
            if (kHasEnvEffects) pathAov[pathId * 3u + 2u] = half4(half3(starWay), 0.0h);
        }
    }

    // Compact surviving next rays into raysB/queueB + increment 64-bin octahedral histogram
    uint aliveFlag = alive ? 1u : 0u;
    uint laneOff = simd_prefix_exclusive_sum(aliveFlag);
    uint groupCnt = simd_sum(aliveFlag);
    uint base = 0u;
    if (groupCnt > 0u && simdLane == 0u) {
        base = atomic_fetch_add_explicit(&ctrl->nextCount, groupCnt, memory_order_relaxed);
    }
    base = simd_broadcast_first(base);
    if (alive) {
        uint dst = base + laneOff;
        raysB[dst] = nextRayOut;
        queueB[dst] = outPathId;
        rayBins[dst] = outBin;
        atomic_fetch_add_explicit(&ctrl->binCounts[uint(outBin)], 1u, memory_order_relaxed);
    }
}

// Prepare indirect args for wf_shadow + prefix sum for 64-bin octahedral ray sort (1 TG of 64 threads)
kernel void wf_prep_next(
    uint tid [[thread_position_in_threadgroup]],
    uint simdLane [[thread_index_in_simdgroup]],
    uint simdGroup [[simdgroup_index_in_threadgroup]],
    constant WFChunkUniforms& wf [[buffer(8)]],
    device WFControl* ctrl [[buffer(16)]]
) {
    threadgroup uint sWarpSum[2];
    uint c = atomic_load_explicit(&ctrl->binCounts[tid], memory_order_relaxed);
    uint lanePrefix = simd_prefix_exclusive_sum(c);
    if (simdLane == 31u) sWarpSum[simdGroup] = lanePrefix + c;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint offset = lanePrefix + (simdGroup == 1u ? sWarpSum[0] : 0u);
    ctrl->binOffsets[tid] = offset;
    atomic_store_explicit(&ctrl->binCursors[tid], offset, memory_order_relaxed);
    atomic_store_explicit(&ctrl->binCounts[tid], 0u, memory_order_relaxed);

    if (tid == 0u) {
        uint sc = min(atomic_load_explicit(&ctrl->shadowCount, memory_order_relaxed), wf.maxShadowRays);
        uint nc = atomic_load_explicit(&ctrl->nextCount, memory_order_relaxed);
        ctrl->currentShadow = sc;
        ctrl->currentNext = nc;
        ctrl->currentActive = nc;

        uint sGroups = (sc + 127u) >> 7u;
        uint sY = sGroups > 0u ? 1u : 0u;
        ctrl->shadowIndirect[0] = sGroups;
        ctrl->shadowIndirect[1] = sY;
        ctrl->shadowIndirect[2] = sY;

        uint nGroups = (nc + 127u) >> 7u;
        uint nY = nGroups > 0u ? 1u : 0u;
        ctrl->scatterIndirect[0] = nGroups;
        ctrl->scatterIndirect[1] = nY;
        ctrl->scatterIndirect[2] = nY;
        ctrl->intersectIndirect[0] = nGroups;
        ctrl->intersectIndirect[1] = nY;
        ctrl->intersectIndirect[2] = nY;
        ctrl->shadeIndirect[0] = nGroups;
        ctrl->shadeIndirect[1] = nY;
        ctrl->shadeIndirect[2] = nY;

        atomic_store_explicit(&ctrl->nextCount, 0u, memory_order_relaxed);
        atomic_store_explicit(&ctrl->shadowCount, 0u, memory_order_relaxed);
    }
}

// Stage 4: Dedicated minimal shadow-ray RTU kernel
kernel void wf_shadow(
    uint sIdx [[thread_position_in_grid]],
    constant PTFrameUniforms& params [[buffer(0)]],
    instance_acceleration_structure tlas [[buffer(1)]],
    device const PTVertex* vertices [[buffer(2)]],
    device const uint* indices [[buffer(3)]],
    device const PTSubmeshMeta* submeshes [[buffer(4)]],
    device const PTInstanceMeta* instances [[buffer(5)]],
    device const PTMaterial* materials [[buffer(6)]],
    device const float2* coordinates [[buffer(9)]],
    device const uint2* tiles [[buffer(10)]],
    device const WFControl* ctrl [[buffer(16)]],
    device float4* pathRadiance [[buffer(23)]],
    device const WFShadowRay* shadowQueue [[buffer(28)]],
    texture2d_array<float, access::sample> baseColorArray [[texture(5)]],
    texture2d_array<float, access::sample> metallicRoughnessArray [[texture(7)]],
    sampler texSampler [[sampler(1)]]
) {
#pragma METAL fp math_mode(relaxed)
    if (sIdx >= ctrl->currentShadow) return;

    // Accumulate in shader emission order. Racing floating-point additions
    // can change the filter's input even for the same path and seed.
    uint pathId = shadowQueue[sIdx].pathId;
    if (pathId == ~0u) return;
    uint index = sIdx;
    do {
        WFShadowRay sr = shadowQueue[index];
        ray sRay;
        sRay.origin = float3(sr.origin);
        // Same near distance as wf_shade, freeing one word for the next index.
        sRay.min_distance = params.passInfo.w != 0u ? 5e-5f : 1e-3f;
        sRay.direction = sr.dirAndTMax.xyz;
        sRay.max_distance = sr.dirAndTMax.w;

        const bool units = (params.passInfo.w & 1u) != 0u;
        float3 transmittance = float3(1.0f);
        float throughWater = 0.0f;
        bool occluded = false;

        if ((params.hasAlphaMask & 4u) != 0u && ptFiberVisibility(sRay, units, tlas, vertices, indices, submeshes,
                instances, materials, coordinates, tiles, baseColorArray, texSampler, transmittance)) {
            occluded = all(transmittance == 0.0f);
        } else if (!kHasAlphaShadow || (params.hasAlphaMask & (units ? 5u : 7u)) == 0u) {
            intersector<triangle_data, curve_data, instancing> shadowInter;
            shadowInter.assume_geometry_type(geometry_type::triangle | geometry_type::curve);
            shadowInter.force_opacity(forced_opacity::opaque);
            shadowInter.accept_any_intersection(true);
            occluded = (shadowInter.intersect(sRay, tlas, 0xFFu).type != intersection_type::none);
        } else {
            intersector<triangle_data, curve_data, instancing> inter;
            inter.assume_geometry_type(geometry_type::triangle | geometry_type::curve);
            inter.force_opacity(forced_opacity::opaque);
            inter.accept_any_intersection(false);
            PTSurfaceHit sHit;
            intersection_query<triangle_data, curve_data, instancing> stackQuery;
            PTShadowStack stack;
            stack.active = false;
            for (uint sStep = 0u; ; ++sStep) {
                if (sStep >= kPTMaxSheets) { occluded = true; break; }
                bool another = kSettleTies && stack.active && stack.next(stackQuery, instances, submeshes, sHit);
                if (!another) {
                    sHit = ptSurfaceHit(inter.intersect(sRay, tlas, 0xFFu));
                    if (sHit.type != intersection_type::triangle) break;
                }
                device const PTInstanceMeta& sInst = instances[sHit.instance_id];
                uint sGeomIdx = min(sHit.geometry_id, max(sInst.submeshCount, 1u) - 1u);
                PTSubmeshMeta sSm = submeshes[sInst.submeshBaseIndex + sGeomIdx];
                if (kSettleTies && !another && ptOverlaps(sSm, sHit.primitive_id, submeshes)) {
                    if (ptSolid(materials[sSm.materialIndex], units)) { occluded = true; break; }
                    stack.begin(stackQuery, sRay, tlas, sHit);
                }
                device const PTMaterial& sMat = materials[sSm.materialIndex];
                float4 sBaseColor = sMat.baseColor * ptInstanceColor(sInst, sMat.maps.drawn.z)
                    * ptPointColor(sMat.maps.pointColor, coordinates, sSm, sHit.primitive_id, sHit.triangle_barycentric_coord, indices);
                if ((sMat.materialFlags & (kPTMatFlagAlphaMask | kPTBlend)) != 0u) {
                    float2 sUV = ptInterpolateHitUV(sMat.maps.base, coordinates, sSm, sHit.primitive_id, sHit.triangle_barycentric_coord, vertices, indices);
                    float texAlpha = (sMat.baseColorTexIndex >= 0) ? sampleSurfaceMap(baseColorArray, texSampler, sUV, sMat.maps.base, tiles).a : 1.0f;
                    float sAlpha = saturate(sBaseColor.a * texAlpha);
                    if ((sMat.materialFlags & kPTBlend) != 0u) {
                        transmittance *= 1.0f - sAlpha;
                        if (all(transmittance < 0.002f)) { occluded = true; break; }
                        sRay.min_distance = sHit.distance + max(1e-4f, sHit.distance * 1e-4f);
                        continue;
                    }
                    if (sAlpha < sMat.emissiveAndCutoff.w) {
                        // Step one float beyond the hole, without skipping nearby blockers.
                        sRay.min_distance = as_type<float>(as_type<uint>(sHit.distance) + 1u);
                        continue;
                    }
                }
                if (sMat.maps.closure.z > 0.0f) {
                    float3 pigment = sBaseColor.rgb;
                    if (sMat.baseColorTexIndex >= 0) {
                        float2 uv = ptInterpolateHitUV(sMat.maps.base, coordinates, sSm, sHit.primitive_id,
                                                       sHit.triangle_barycentric_coord, vertices, indices);
                        pigment *= sampleSurfaceMap(baseColorArray, texSampler, uv, sMat.maps.base, tiles).rgb;
                    }
                    transmittance *= ptFiberThrough(pigment, sMat.maps.closure.z, ptShadowRadius(sSm, sHit.primitive_id, sHit.triangle_barycentric_coord.x, vertices, indices));
                    if (all(transmittance < 0.002f)) { occluded = true; break; }
                    sRay.min_distance = as_type<float>(as_type<uint>(sHit.distance) + 1u);
                    continue;
                }
                float sMetal = saturate(sMat.pbrParams.x);
                if (!units && sMat.coatTransParams.z > 0.05f && sMat.metallicRoughnessTexIndex >= 0) {
                    sMetal *= sampleSurfaceMap(metallicRoughnessArray, texSampler,
                        ptInterpolateHitUV(sMat.maps.combined, coordinates, sSm, sHit.primitive_id, sHit.triangle_barycentric_coord, vertices, indices),
                        sMat.maps.combined, tiles).b;
                }
                float sTrans = saturate(sMat.coatTransParams.z) * (1.0f - saturate(sMetal));
                if (!units && sTrans > 0.05f) {
                    float3 sCol = sBaseColor.rgb;
                    float sRough = clamp(sMat.pbrParams.y, 0.02f, 1.0f);
                    if (sMat.baseColorTexIndex >= 0) {
                        float2 sUV = ptInterpolateHitUV(sMat.maps.base, coordinates, sSm, sHit.primitive_id, sHit.triangle_barycentric_coord, vertices, indices);
                        sCol *= sampleSurfaceMap(baseColorArray, texSampler, sUV, sMat.maps.base, tiles).rgb;
                    }
                    if (kHasPatterns) {
                        uint sPat = (sMat.materialFlags >> 8u) & 0xFFu;
                        if (sPat != 0u) {
                            float sScale = float(sMat.materialFlags >> 16u) * 0.01f;
                            uint sTriBase = sSm.indexOffset + sHit.primitive_id * 3u;
                            PTVertex sv0 = vertices[sSm.vertexOffset + indices[sTriBase + 0u]];
                            PTVertex sv1 = vertices[sSm.vertexOffset + indices[sTriBase + 1u]];
                            PTVertex sv2 = vertices[sSm.vertexOffset + indices[sTriBase + 2u]];
                            float2 sb = sHit.triangle_barycentric_coord;
                            float sw0 = max(0.0f, 1.0f - sb.x - sb.y);
                            float3 sLocalP = sv0.positionAndU.xyz * sw0 + sv1.positionAndU.xyz * sb.x + sv2.positionAndU.xyz * sb.y;
                            float3 sObjScale = float3(length(sInst.modelMatrix[0].xyz), length(sInst.modelMatrix[1].xyz), length(sInst.modelMatrix[2].xyz));
                            ptApplyProceduralSurfacePattern(sPat, sScale, sLocalP * sObjScale, sCol, sRough);
                        }
                    }
                    if (dot(sCol, float3(0.2126f, 0.7152f, 0.0722f)) < 0.08f) { occluded = true; break; }
                    float3 slabTint = saturate(mix(float3(1.0f), sCol * 1.25f, 0.92f) * (0.28f + 0.72f * sTrans));
                    transmittance *= sqrt(max(slabTint, float3(0.005f)));
                    if (isWater(sMat.coatTransParams.z, sMat.coatTransParams.w)) throughWater = max(throughWater, sHit.distance);
                    if (all(transmittance < stack.glassCutoff())) { occluded = true; break; }
                    sRay.min_distance = sHit.distance + max(1e-4f, sHit.distance * 1e-4f);
                    continue;
                }
                occluded = true;
                break;
            }
        }

        // Only the sun, which is the one light whose rays end at kPTSunReach.
        if (!occluded && throughWater > 0.0f && params.film.z > 0.0f && sr.dirAndTMax.w == kPTSunReach) {
            float3 entry = float3(sr.origin) + sr.dirAndTMax.xyz * throughWater + params.cameraWorld.xyz;
            transmittance *= mix(1.0f, rippleLight(entry.xz, throughWater, params.film.w), params.film.z);
        }

        if (!occluded) pathRadiance[pathId].rgb += float3(sr.contribution) * transmittance;
        index = sr.next;
    } while (index < ctrl->currentShadow);
}

// Stage 5: 64-bin octahedral directional ray sorting (TG-coalesced counting sort)
kernel void wf_scatter(
    uint gid [[thread_position_in_grid]],
    uint lid [[thread_position_in_threadgroup]],
    device WFControl* ctrl [[buffer(16)]],
    device WFRay* raysA [[buffer(17)]],
    device const WFRay* raysB [[buffer(18)]],
    device uint* queueA [[buffer(19)]],
    device const uint* queueB [[buffer(20)]],
    device const uchar* rayBins [[buffer(21)]]
) {
    threadgroup atomic_uint tgCount[64];
    threadgroup uint tgBase[64];
    if (lid < 64u) {
        atomic_store_explicit(&tgCount[lid], 0u, memory_order_relaxed);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    uint total = ctrl->currentNext;
    bool valid = (gid < total);
    uint bin = 0u;
    uint localRank = 0u;
    if (valid) {
        bin = uint(rayBins[gid]) & 63u;
        localRank = atomic_fetch_add_explicit(&tgCount[bin], 1u, memory_order_relaxed);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (lid < 64u) {
        uint cnt = atomic_load_explicit(&tgCount[lid], memory_order_relaxed);
        tgBase[lid] = (cnt > 0u) ? atomic_fetch_add_explicit(&ctrl->binCursors[lid], cnt, memory_order_relaxed) : 0u;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (valid) {
        uint dst = tgBase[bin] + localRank;
        raysA[dst] = raysB[gid];
        queueA[dst] = queueB[gid];
    }
}

// Stage 6: Per-pixel sample reduction and running-average film accumulation
kernel void wf_accumulate(
    uint2 tid [[thread_position_in_grid]],
    constant PTFrameUniforms& params [[buffer(0)]],
    constant WFChunkUniforms& wf [[buffer(8)]],
    device const float4* pathRadiance [[buffer(23)]],
    device const uint4* pathRng [[buffer(25)]],
    device const half4* pathAov [[buffer(29)]],
    device const float* pathDepth [[buffer(30)]],
    texture2d<float, access::read_write> accumBeauty [[texture(0)]],
    texture2d<float, access::read_write> aovAlbedo [[texture(1)]],
    texture2d<float, access::read_write> aovNormal [[texture(2)]],
    texture2d<float, access::read_write> aovDepth [[texture(3)]]
) {
#pragma METAL fp math_mode(relaxed)
    if (tid.x >= params.width || tid.y >= wf.stripRowCount) return;

    const uint2 gid = uint2(tid.x, wf.stripRowStart + tid.y);
    const uint localPixelIdx = tid.y * params.width + tid.x;
    const uint basePathId = localPixelIdx * wf.batchCount;
    if ((pathRng[basePathId].w & kWFFlagPathActive) == 0u) return;

    const bool units = (params.passInfo.w & 1u) != 0u;
    float4 accBeauty = float4(0.0f);
    float4 accAlbedo = float4(0.0f, 0.0f, 0.0f, 1.0f);
    float4 accNormal = float4(0.0f);
    float accDepth = 0.0f;
    if (params.sampleIndex > 0u) {
        accBeauty = accumBeauty.read(gid);
        accAlbedo = aovAlbedo.read(gid);
        accNormal = aovNormal.read(gid);
        accDepth = aovDepth.read(gid).r;
    }

    for (uint sIdx = 0u; sIdx < wf.batchCount; ++sIdx) {
        uint pathId = basePathId + sIdx;
        uint flags = pathRng[pathId].w;
        if ((flags & kWFFlagPathActive) == 0u) break;

        float4 radAlpha = pathRadiance[pathId];
        float3 radiance = radAlpha.rgb;
        float alpha = radAlpha.a;
        if (!all(isfinite(radiance))) {
            radiance = float3(0.0f);
        } else {
            radiance = max(radiance, float3(0.0f));
            float maxC = max(radiance.r, max(radiance.g, radiance.b));
            if (!units && maxC > kPTFireflyMax) {
                radiance *= (kPTFireflyMax / maxC);
            }
        }
        float3 primaryAlbedo = float3(pathAov[pathId * 3u + 0u].rgb);
        float4 primaryNormal = float4(pathAov[pathId * 3u + 1u]);
        float primaryDepth = pathDepth[pathId];
        bool faded = (flags & kWFFlagFaded) != 0u;

        uint curSample = params.sampleIndex + sIdx;
        float4 sampleBeauty = float4(radiance, alpha);
        if (curSample == 0u) {
            accBeauty = sampleBeauty;
            accAlbedo = float4(primaryAlbedo, 1.0f);
            accNormal = primaryNormal;
            accDepth = primaryDepth;
        } else {
            float w = 1.0f / float(curSample + 1u);
            float4 prevBeauty = accBeauty;
            accBeauty = mix(prevBeauty, sampleBeauty, w);

            float sampleLum = ptLuminance(radiance);
            float prevLum = ptLuminance(prevBeauty.rgb);
            float absDiff = abs(sampleLum - prevLum);
            float nextSigma = units ? ptCalibratedSigma(accAlbedo.a, absDiff, curSample, gid + params.tileInfo.xy) : (curSample == 1u)
                ? (absDiff * 1.2533f)
                : mix(accAlbedo.a, absDiff * 1.2533f, max(w, 0.10f));
            if (faded) nextSigma = max(nextSigma, 0.0075f * 16.0f * max(ptLuminance(accBeauty.rgb), 0.08f));
            accAlbedo = float4(mix(accAlbedo.rgb, primaryAlbedo, w), clamp(nextSigma, 0.0f, units ? 65504.0f : 128.0f));
            accNormal = mix(accNormal, primaryNormal, w);
            accDepth = mix(accDepth, primaryDepth, w);
        }
    }

    accumBeauty.write(accBeauty, gid);
    aovAlbedo.write(accAlbedo, gid);
    aovNormal.write(accNormal, gid);
    aovDepth.write(float4(accDepth, 0.0f, 0.0f, 1.0f), gid);
}

"""#
}
