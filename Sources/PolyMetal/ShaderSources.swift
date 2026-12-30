// Auto-synced from Sources/PolyMetal/Shaders/MacPolyShaders.metal
import Foundation

public enum ShaderSources {
    public static let macPolyShadersMSL: String = #"""
#include <metal_stdlib>
using namespace metal;

// ============================================================================
// MacPoly Metal Shaders (MSL 2.4+)
// Shared canonical source for MacPoly.app, macpoly CLI, and PolyMetalTests.
// ============================================================================

constant float kPI = 3.14159265358979323846f;
constant uint kMaxLights = 16;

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
// The library is compiled with safe math, which keeps corner points and random patterns the same in every pass.
// The light math of the canvas does not need that. Relaxed, it takes about half the time on an M1 Pro, still respects infinities
// and NaN, and moved at most 163 of 3.7 million pixels, nearly all by one step of 255. New light functions want the same line.
// Surface patterns share safeNormalize with it, but only for the model's axes and the finished normal. Their colors and heights
// stay safe, and none of 13.6 million bump normals over all 68 patterns changed. Keep relaxed math out of the pattern code itself:
// there it moves strong edges.
inline float radiantIntensity(uint kind, float power, float2 profile) {
#pragma METAL fp math_mode(relaxed)
    if (kind == 1u) return power / (4.0f * M_PI_F);
    if (kind == 2u) return power / spotSolidAngle(profile);
    if (kind == 3u) return power / (M_PI_F * max(profile.x, 1e-3f) * max(profile.y, 1e-3f));
    return power;
}


// Matches PGDisplayVertex (poly_geometry.h) byte-for-byte (stride = 72 bytes).
struct PGDisplayVertexMSL {
    packed_float3 position;
    packed_float3 normal;
    packed_float4 tangent;
    packed_float2 uv;
    uint vertexIDLo;
    uint vertexIDHi;
    uint faceIDLo;
    uint faceIDHi;
    uint materialSlot;
    float mask;
};

struct FrameUniforms {
    float4x4 viewProjMatrix;
    float4x4 viewMatrix;
    float4x4 invViewProjMatrix;
    float4x4 lightViewProjMatrix;
    float4 backgroundColor;
    float4 envSkyColor; // x = how much more of a night sky reaches matte surfaces, 1 = no more, w = ambientIntensity
    float4 envGroundColor;
    float4 viewportParams;
    float4 shadowParams;
    float4 hdriParams; // x = rotationRadians, y = backgroundBlur, z = visibleInBackground (0, or 1 + number of its stars), w = ambientIntensity
    float4 fogColorAndDensity; // rgb = linear fog color, w = extinction density (m^-1)
    float4 fogHeightParams;    // x = heightFalloff, y = camera-relative baseHeight, z = startDist, w = maxOpacity
    uint lightCount;
    uint shadingMode;
    uint diagnosticMode;
    uint flags;
    float4 shadowWindows[2];   // sharper shadow pictures: xy = corner in the first one, z = how much sharper (0 = none), w = pixel in meters
    float4 shadowUse;          // x = shadow depth per meter, y = pixel of the first picture in meters, z = 1 when some surfaces let light pass, w = how fast the edge widens with depth (a sun with a width)
    float4 waterLight;         // x, y = place of the camera in the world along x and z, z = seconds, w = strength of light patterns under water
};

struct InstanceUniforms {
    float4x4 modelMatrix;
    float4 normalMatrixCol0;
    float4 normalMatrixCol1;
    float4 normalMatrixCol2;
    float4 selectionTint;
    uint pickID;
    uint flags;
    uint pickMode;
    uint pad0;
};

// Shared SurfaceMapUniforms layout. Ordinary bindings use their sampler wrap.
// UDIM coordinates are validated per axis before calculating a tile number.
struct SurfaceMapUniforms {
    uint4 base, normal, combined, emission, occlusion, light;
    float4 closure;
    float4 skin; // xyz diffusion lengths (m), abs(w)-1 normal detail. Negative w enables the packed red mask.
    uint4 pointColor; // x = offset of the corner colors, two entries each; z = one more than that of baked light, or 0; w = offset of the roundness of flat facets
    uint4 drawn;      // x = one more than the index of an anime record, or 0; y = offset of the painted line weights; z = copy variation; w = one-based soft edge header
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
template <typename Lights>
inline float3 animeSurface(AnimeLook a, float3 base, float3 n, float3 N, float3 V, float3 at, float3 grain, float seen, float turn, float bend,
                           Lights lights, uint count, int key, uint linked, float cast, float painted) {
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
        if (int(i) == key || lights[i].colorAndIntensity.w <= 0.0f || (linked & (1u << i)) == 0u) continue;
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
#pragma METAL fp math_mode(relaxed)
    float stretch = sqrt(max(0.1f, 1.0f - 0.9f * saturate(anisotropy)));
    float ax = max(0.0025f, roughness * roughness / stretch);
    float ay = max(0.0025f, roughness * roughness * stretch);
    float3 projected = float3(dot(tangent, halfVector) / ax, dot(bitangent, halfVector) / ay,
                              dot(normal, halfVector));
    float squared = max(dot(projected, projected), 1e-6f);
    return 1.0f / (M_PI_F * ax * ay * squared * squared);
}

constant uint kMatBlend = 1u << 16;
constant uint kMatBakedLight = 1u << 17;
constant uint kFrameBakedLight = 1u << 4;
constant uint kFrameSurfaceSky = 1u << 5;

struct MaterialUniforms {
    float4 baseColorFactor;
    float4 emissiveFactor;              // rgb = emissive, w = alphaCutoff
    float4 pbrParams;                   // x = metallic, y = roughness, z = normalScale, w = occlusionStrength
    float4 clearcoatTransmissionParams; // x = clearcoatFactor, y = clearcoatRoughness, z = transmissionFactor, w = ior
    float4 sheenColorAndRoughness;      // xyz = sheenColor, w = sheenRoughness
    float4 subsurfaceColorAndFactor;    // V4.1 rgb = linear SSS tint, w = subsurfaceFactor [0..1]
    uint flags;
    float iridescenceFactor;
    float iridescenceThicknessNM;
    float patternScale;
    float4 edgeTint;
};

struct LightUniform {
    float4 positionAndKind;   // xyz = camera-relative pos, w = kind (0=dir, 1=point, 2=spot)
    float4 directionAndRange; // xyz = light travel dir, w = range (<= 0 infinite)
    float4 colorAndIntensity; // rgb = linear color, w = intensity
    float4 spotParams;        // x = innerCos, y = outerCos, z = castsShadows (for lamps, one more than the index of their shadow), w = 0
};

struct ResolveUniforms {
    float exposureLinear;
    float sampleWeight;
    uint flags; // bit0=transparentBackground, bit1=applyToneMap, bit2=encodeSRGB
    uint pad0;
};

struct OverlayVertex {
    float4 position; // xyz = camera-relative pos, w = pointSize
    float4 color;
};

struct PostProcessUniforms {
    float4x4 invProjMatrix;
    float4 params0; // x = ssaoIntensity, y = ssaoRadius, z = bloomThreshold, w = bloomIntensity
    float4 params1; // x = vignetteIntensity, y = exposureLinear, z = blurDirX, w = blurDirY
    uint width;
    uint height;
    uint flags; // bit0 = ssao, bit1 = bloom, bit2 = fxaa, bit3 = isOrtho
    uint pad0;
};

constant uint kPostFlagSSAO  = 1u << 0;
constant uint kPostFlagBloom = 1u << 1;
constant uint kPostFlagFXAA  = 1u << 2;
constant uint kPostFlagOrtho = 1u << 3;
constant uint kPostFlagFewer = 1u << 4;

// Material flag bits
constant uint kMatFlagBaseColorTex         = 1u << 0;
constant uint kMatFlagMetallicRoughnessTex = 1u << 1;
constant uint kMatFlagNormalTex            = 1u << 2;
constant uint kMatFlagOcclusionTex         = 1u << 3;
constant uint kMatFlagEmissiveTex          = 1u << 4;
constant uint kMatFlagAlphaMask            = 1u << 5;
constant uint kMatFlagDoubleSided          = 1u << 6;
constant uint kMatFlagMissingTexture       = 1u << 7;

// Instance flag bits
constant uint kInstFlagNegativeScale       = 1u << 0;
constant uint kInstFlagSelected            = 1u << 1;
constant uint kInstFlagActive              = 1u << 2;
constant uint kInstFlagInvalidModifier     = 1u << 3;
constant uint kInstFlagXRay                = 1u << 4;

// Resolve flag bits
constant uint kResolveFlagTransparent      = 1u << 0;
constant uint kResolveFlagToneMap          = 1u << 1;
constant uint kResolveFlagEncodeSRGB       = 1u << 2;

// ============================================================================
// Helper Math, PBR 2.0 BRDF, HDRI Sampling & Soft Shadows
// ============================================================================

// Affine columns store the placement color in their unused fourth lanes.
struct Placement {
    float4 basisX, basisY, basisZ, translation;
    uint pickID, selected, copy, unused1;
};
constant uint kInstFlagProcedural = 1u << 5;
constant uint kInstFlagSelectionTint = 1u << 6;
constant uint kInstFlagOutlineOnly = 1u << 7;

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

// Bits 8 to 31 of the flags hold the fixed number of the copy.
inline uint copyNumber(thread const InstanceUniforms& inst) { return inst.flags >> 8u; }

inline float4 placementColor(thread const InstanceUniforms& inst) {
    if ((inst.flags & kInstFlagProcedural) == 0u) return float4(1);
    return float4(inst.normalMatrixCol0.w, inst.normalMatrixCol1.w, inst.normalMatrixCol2.w, as_type<float>(inst.pad0));
}

inline InstanceUniforms instanceAt(constant InstanceUniforms* hosts, device const Placement* placements, uint iid) {
    if ((hosts[0].flags & kInstFlagProcedural) == 0u) return hosts[iid];
    InstanceUniforms result = hosts[0];
    Placement p = placements[iid];
    float4x4 local(float4(p.basisX.xyz, 0), float4(p.basisY.xyz, 0),
                   float4(p.basisZ.xyz, 0), float4(p.translation.xyz, 1));
    result.modelMatrix = result.modelMatrix * local;
    // Inverse transpose including reflection, anisotropic scales and shear.
    float3 a = result.modelMatrix[0].xyz;
    float3 b = result.modelMatrix[1].xyz;
    float3 c = result.modelMatrix[2].xyz;
    float3 x = cross(b, c);
    float determinant = dot(a, x);
    float inverse = determinant != 0.0f ? 1.0f / determinant : 0.0f;
    result.normalMatrixCol0 = float4(x * inverse, p.basisX.w);
    result.normalMatrixCol1 = float4(cross(c, a) * inverse, p.basisY.w);
    result.normalMatrixCol2 = float4(cross(a, b) * inverse, p.basisZ.w);
    // The host carries the focused pick ID. Each copy needs this lane for alpha.
    uint focused = result.pad0;
    result.pad0 = as_type<uint>(p.translation.w);
    result.pickID = p.pickID;
    result.flags = (result.flags & 0xFEu) | (determinant < 0.0f ? kInstFlagNegativeScale : 0u) | (p.copy << 8u);
    bool selected = p.selected != 0u || (focused != 0u && focused == p.pickID);
    if (selected && (result.flags & kInstFlagSelected) == 0u) {
        result.flags |= kInstFlagSelected;
        if ((result.flags & kInstFlagSelectionTint) != 0u) {
            result.selectionTint = float4(1.0f, 0.52f, 0.04f, 0.45f);
        }
    }
    return result;
}

inline float3x3 extractNormalMatrix(thread const InstanceUniforms& inst) {
    return float3x3(inst.normalMatrixCol0.xyz, inst.normalMatrixCol1.xyz, inst.normalMatrixCol2.xyz);
}

inline float3x3 extractModel3x3(thread const InstanceUniforms& inst) {
    return float3x3(inst.modelMatrix[0].xyz, inst.modelMatrix[1].xyz, inst.modelMatrix[2].xyz);
}

inline float3 safeNormalize(float3 v, float3 fallback) {
#pragma METAL fp math_mode(relaxed)
    float lenSq = dot(v, v);
    if (lenSq > 1e-12f && isfinite(lenSq)) {
        return v * rsqrt(lenSq);
    }
    return fallback;
}

inline void makeOrthoBasis(float3 n, thread float3& t, thread float3& b) {
#pragma METAL fp math_mode(relaxed)
    float3 up = (abs(n.y) < 0.99f) ? float3(0.0f, 1.0f, 0.0f) : float3(1.0f, 0.0f, 0.0f);
    t = safeNormalize(cross(up, n), float3(1.0f, 0.0f, 0.0f));
    b = cross(n, t);
}

inline float3 fallbackCheckerLinear(float2 uv) {
    float2 cell = floor(uv * 8.0f);
    float parity = fmod(abs(cell.x + cell.y), 2.0f);
    // Magenta and neutral dark gray in linear space for missing/corrupt texture warning.
    float3 magenta = float3(0.85f, 0.04f, 0.75f);
    float3 darkGray = float3(0.10f, 0.10f, 0.12f);
    return (parity < 0.5f) ? magenta : darkGray;
}

inline float distributionGGX(float NdotH, float roughness) {
#pragma METAL fp math_mode(relaxed)
    float a = max(roughness * roughness, 0.002f);
    float a2 = a * a;
    float denom = (NdotH * NdotH) * (a2 - 1.0f) + 1.0f;
    return a2 / max(kPI * denom * denom, 1e-7f);
}

inline float geometrySchlickGGX(float NdotV, float roughness) {
#pragma METAL fp math_mode(relaxed)
    float r = roughness + 1.0f;
    float k = (r * r) * 0.125f;
    return NdotV / max(NdotV * (1.0f - k) + k, 1e-7f);
}

inline float geometrySmith(float NdotV, float NdotL, float roughness) {
#pragma METAL fp math_mode(relaxed)
    return geometrySchlickGGX(NdotV, roughness) * geometrySchlickGGX(NdotL, roughness);
}

inline float distributionCharlie(float NdotH, float roughness) {
#pragma METAL fp math_mode(relaxed)
    float alpha = max(roughness * roughness, 0.005f);
    float invR = 1.0f / alpha;
    float cos2h = NdotH * NdotH;
    float sin2h = max(1.0f - cos2h, 0.0078125f);
    return (2.0f + invR) * pow(sin2h, invR * 0.5f) / (2.0f * kPI);
}

inline float visibilityAshikhmin(float NdotV, float NdotL) {
#pragma METAL fp math_mode(relaxed)
    return 1.0f / max(4.0f * (NdotL + NdotV - NdotL * NdotV), 1e-5f);
}

// Charlie × Ashikhmin integrated against a uniform sky. Fit log(reach) with a cubic in
// centered inverse roughness and a grazing term nv^(3/4). Absolute error below 0.005
// on the sampled domain nv = 0.0001...1, roughness = 0.2...1. Match both Metal paths.
inline float sheenReach(float nv, float roughness) {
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
inline float3 sheenBalance(float nv, float roughness, float strength) {
    float reach = sheenReach(nv, roughness), share = min(reach, 1.0f);
    return float3(share / reach, saturate(1.0f - strength * share), share);
}

inline float3 fresnelSchlick(float cosTheta, float3 F0) {
#pragma METAL fp math_mode(relaxed)
    float x = saturate(1.0f - cosTheta);
    float x2 = x * x;
    return F0 + (1.0f - F0) * (x2 * x2 * x);
}

// Unpolarized reflectance of a clear surface. eta is the incident/transmitted index ratio.
inline float interfaceReflectance(float cosine, float eta) {
#pragma METAL fp math_mode(relaxed)
    float c = saturate(cosine);
    float s2 = eta * eta * (1.0f - c * c);
    if (s2 >= 1.0f) return 1.0f;
    float t = sqrt(max(0.0f, 1.0f - s2));
    float rs = (eta * c - t) / max(1e-7f, eta * c + t);
    float rp = (c - eta * t) / max(1e-7f, c + eta * t);
    return 0.5f * (rs * rs + rp * rp);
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

// The fit behind ptSurfaceEnergy in the ray tracer. Keep both alike, or live and final pictures drift apart.
// x = cosine at which a mirror reflects as much as the average facet, y = light lost between facets over light that leaves,
// z = part of the lost light that a second bounce brings back.
inline float3 facetFit(float nv, float roughness) {
    float m = saturate(nv), a = roughness * roughness;
    float c = m + 6.33f * a * a * (1.0f - m) / max(m + 3.27f * a + 9.61f * a * a + 9.19f * m * m, 1e-7f);
    return float3(c, ggxLossAverage(m, roughness));
}

// Where a rough surface looks for its share of the sky. The rougher it is, the more its facets favor light from straight above
// the surface over the mirror direction, most of all at the edge. Fitted to the lobe of the ray tracer. Smooth surfaces mirror exactly.
inline float3 skyLean(float3 R, float3 N, float nv, float roughness) {
    return mix(R, N, saturate((roughness - 0.15f) / 0.85f) * mix(1.0f, roughness * roughness, saturate(nv)));
}

// What a facet mirrors: the exact share for a clear surface, and the artist's color with a bright edge for metal. Schlick's edge is
// far too bright on what hardly bends light. The ray tracer uses the same rule for realistic surfaces (ptSurfaceFresnel).
inline float3 surfaceFresnel(float vh, float3 color, float metallic, float ior) {
#pragma METAL fp math_mode(relaxed)
    return mix(float3(interfaceReflectance(vh, 1.0f / ior)), fresnelSchlick(vh, color), metallic);
}

// How much of an even sky a surface reflects. rgb = the whole surface, w = only its clear layer, which is missing from the color below.
inline float4 skyShare(float nv, float roughness, float3 F0, float3 color, float metallic, float ior, bool film) {
    float3 fit = facetFit(nv, roughness);
    float clear = interfaceReflectance(fit.x, 1.0f / ior);
    float3 F = film ? fresnelSchlick(fit.x, F0) : surfaceFresnel(fit.x, color, metallic, ior);
    float3 average = F0 + (1.0f - F0) / 21.0f;
    float3 gain = 1.0f + average * (fit.z * fit.y) / (1.0f - average * (1.0f - fit.z));
    float f = (ior - 1.0f) / (ior + 1.0f), plain = f * f + (1.0f - f * f) / 21.0f;
    return float4(F * gain, clear * (1.0f + plain * fit.y)) / (1.0f + fit.y);
}

// Equirectangular HDRI sampling (Y-up, right-handed, wrap-S / clamp-T)
inline float2 directionToEquirectUV(float3 dir, float rotationRadians) {
    float3 d = safeNormalize(dir, float3(0.0f, 1.0f, 0.0f));
    float c = cos(rotationRadians);
    float s = sin(rotationRadians);
    float3 r = float3(d.x * c - d.z * s, d.y, d.x * s + d.z * c);
    // Match ptSkyU at both poles. Orthographic backgrounds can be entirely axial.
    float phi = all(r.xz == float2(0.0f)) ? 0.0f : atan2(r.z, r.x);
    float u = phi * (0.5f / kPI) + 0.5f;
    float v = acos(clamp(r.y, -1.0f, 1.0f)) / kPI;
    return float2(u, v);
}

inline float3 sample_hdri_equirect(
    texture2d<float> hdriTex,
    sampler hdriSampler,
    float3 dir,
    float rotationRadians
) {
    float2 uv = directionToEquirectUV(dir, rotationRadians);
    return max(hdriTex.sample(hdriSampler, uv).rgb, float3(0.0f));
}

// Roughness-driven multi-tap specular IBL cone around reflection direction R
inline float3 sampleHDRISpecular(
    texture2d<float> hdriTex,
    sampler hdriSampler,
    float3 R,
    float roughness,
    float rotationRadians
) {
    float3 dir = safeNormalize(R, float3(0.0f, 1.0f, 0.0f));
    float rClamped = saturate(roughness);
    if (rClamped <= 0.045f) {
        return sample_hdri_equirect(hdriTex, hdriSampler, dir, rotationRadians);
    }

    float3 T, B;
    makeOrthoBasis(dir, T, B);

    // Cone spread driven by roughness^2
    float spread = rClamped * rClamped * 0.92f;
    float3 accum = sample_hdri_equirect(hdriTex, hdriSampler, dir, rotationRadians) * 1.5f;
    float weightSum = 1.5f;

    const float goldenAngle = 2.39996323f;
    for (int i = 0; i < 8; ++i) {
        float frac = (float(i) + 0.5f) / 8.0f;
        float rad = sqrt(frac) * spread;
        float theta = float(i) * goldenAngle;
        float3 offsetDir = safeNormalize(dir + (T * cos(theta) + B * sin(theta)) * rad, dir);
        float w = max(dot(offsetDir, dir), 0.1f);
        accum += sample_hdri_equirect(hdriTex, hdriSampler, offsetDir, rotationRadians) * w;
        weightSum += w;
    }
    return accum / weightSum;
}

// 9-tap cosine-weighted hemisphere irradiance from equirectangular HDRI
inline float3 sampleHDRIIrradiance(
    texture2d<float> hdriTex,
    sampler hdriSampler,
    float3 N,
    float rotationRadians
) {
    float3 normal = safeNormalize(N, float3(0.0f, 1.0f, 0.0f));
    float3 T, B;
    makeOrthoBasis(normal, T, B);

    float3 accum = sample_hdri_equirect(hdriTex, hdriSampler, normal, rotationRadians) * 1.0f;
    float weightSum = 1.0f;

    // Inner ring at 36 deg elevation from normal (sin=0.588, cos=0.809)
    const float sin1 = 0.587785f;
    const float cos1 = 0.809017f;
    for (int i = 0; i < 4; ++i) {
        float a = float(i) * (kPI * 0.5f);
        float3 d = normal * cos1 + (T * cos(a) + B * sin(a)) * sin1;
        accum += sample_hdri_equirect(hdriTex, hdriSampler, d, rotationRadians) * cos1;
        weightSum += cos1;
    }

    // Outer ring at 68 deg from normal rotated 45 deg (sin=0.927, cos=0.375)
    const float sin2 = 0.927184f;
    const float cos2 = 0.374607f;
    for (int i = 0; i < 4; ++i) {
        float a = float(i) * (kPI * 0.5f) + (kPI * 0.25f);
        float3 d = normal * cos2 + (T * cos(a) + B * sin(a)) * sin2;
        accum += sample_hdri_equirect(hdriTex, hdriSampler, d, rotationRadians) * cos2;
        weightSum += cos2;
    }

    return accum / weightSum;
}

inline float interleavedGradientNoise(float2 pos) {
    return fract(52.9829189f * fract(dot(pos, float2(0.06711056f, 0.00583715f))));
}

// True only for the stage. Decided when the pipeline is built, so that other views do not carry the stage's code.
constant bool kStage [[function_constant(1)]];
constant bool kSoftSunGiven [[function_constant(16)]]; // the project's own sun has a width. Others pay nothing for it.
constant bool kSoftSun = is_function_constant_defined(kSoftSunGiven) && kSoftSunGiven && !kStage;
constant bool kSoftShadows = kStage || kSoftSun; // shadow edges get softer the farther the caster is
constant bool kPointColors [[function_constant(2)]]; // colors painted on points and faces
constant bool kSoftEdges [[function_constant(14)]]; // the scene has materials with soft edges. Others pay nothing for them.
constant bool kSoftens = is_function_constant_defined(kSoftEdges) && kSoftEdges;
constant bool kAnime [[function_constant(8)]]; // the scene has surfaces with the anime look. Others pay nothing for it.
constant bool kDrawnSurface = is_function_constant_defined(kAnime) && kAnime;
constant bool kUnderWater [[function_constant(12)]]; // the scene has water that gathers sunlight. Others pay nothing for it.
constant bool kRippled = is_function_constant_defined(kUnderWater) && kUnderWater;
constant bool kRainedOn [[function_constant(13)]]; // rain makes the ground wet. Dry scenes pay nothing for it.
constant bool kWetGround = is_function_constant_defined(kRainedOn) && kRainedOn;

// Where rain gets to. See WeatherPass.swift. The picture holds the depth of what falling rain meets first.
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

// How much rain gets to a place, from 0 below a roof to 1. The edge is soft, because the wind carries some drops in.
inline float weatherOpen(constant WeatherCover& c, depth2d<float> cover, float3 p) {
    constexpr sampler reach(coord::normalized, address::clamp_to_edge, filter::linear, compare_func::less_equal);
    float2 uv = (p.xz - c.shear.xy * p.y - c.shear.zw) * c.range.z * 0.5f + 0.5f;
    if (!all(uv > 0.0f) || !all(uv < 1.0f)) return 1.0f;
    const float depth = (c.range.x - p.y) * c.range.y - c.range.w, wide = 0.045f * c.look.w * c.range.z;
    float open = 0.0f;
    for (uint k = 0u; k < 8u; ++k) {
        float turn = 2.39996f * float(k);
        open += 0.125f * cover.sample_compare(reach, uv + float2(cos(turn), sin(turn)) * (wide * sqrt((float(k) + 0.5f) * 0.125f)), depth, level(0));
    }
    return open;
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

// Where a place lies in the first shadow picture, and its depth there. The light is parallel, so there is no perspective.
inline float3 shadowPlace(constant FrameUniforms& frame, float3 place) {
    float3 clip = (frame.lightViewProjMatrix * float4(place, 1.0f)).xyz;
    return float3(clip.x * 0.5f + 0.5f, 0.5f - clip.y * 0.5f, clip.z);
}

// How much light clear surfaces let pass on its way to a place in a shadow picture. Blended between pixels.
inline float3 clearShadow(texture2d_array<float> light, texture2d_array<float> depth, float2 uv, float here, uint layer) {
    float size = float(light.get_width());
    float2 at = uv * size - 0.5f, corner = floor(at), part = at - corner;
    float3 sum = float3(0.0f);
    for (uint k = 0u; k < 4u; ++k) {
        float2 next = float2(float(k & 1u), float(k >> 1u));
        uint2 pixel = uint2(clamp(corner + next, 0.0f, size - 1.0f));
        float2 weight = mix(1.0f - part, part, next);
        float3 left = float3(1.0f);
        if (depth.read(pixel, layer).x < here) { left = light.read(pixel, layer).rgb; }
        sum += left * (weight.x * weight.y);
    }
    return sum;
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

// The light patterns that water leaves on what lies below it. `here` is as in `clearShadow`.
inline float underWater(texture2d_array<float> light, texture2d_array<float> depth, float2 uv, float here, uint layer,
                        float3 place, float3 toLight, constant FrameUniforms& frame) {
    float size = float(light.get_width());
    float2 at = uv * size - 0.5f, corner = floor(at), part = at - corner;
    float share = 0.0f, surface = 0.0f;
    for (uint k = 0u; k < 4u; ++k) {
        float2 next = float2(float(k & 1u), float(k >> 1u));
        uint2 pixel = uint2(clamp(corner + next, 0.0f, size - 1.0f));
        float2 weight = mix(1.0f - part, part, next);
        float first = depth.read(pixel, layer).x;
        if (first < here && light.read(pixel, layer).a < 0.5f) {
            share += weight.x * weight.y;
            surface += first * weight.x * weight.y;
        }
    }
    if (share < 1e-3f) return 1.0f;
    float way = max(here - surface / share, 0.0f) / max(frame.shadowUse.x, 1e-6f);
    float3 entry = place + toLight * way;
    return mix(1.0f, rippleLight(entry.xz + frame.waterLight.xy, way, frame.waterLight.z), share * frame.waterLight.w);
}

// 16-tap Vogel-disk rotated soft PCF. All margins are counted in pixels of the picture that is used, so they stay small
// next to the shapes on screen, however large the scene is.
inline float3 sampleShadowPCF(
    float3 worldPos,
    float3 geomNormal,
    float3 lightDirToLight,
    float2 fragCoord,
    constant FrameUniforms& frame,
    depth2d_array<float> shadowMap,
    texture2d_array<float> clearLight,
    texture2d_array<float> clearDepth,
    sampler shadowSampler
) {
    if (frame.shadowParams.x < 0.5f) {
        return float3(1.0f);
    }
    float3 whole = shadowPlace(frame, worldPos);
    if (any(whole < 0.0f) || any(whole > 1.0f)) {
        return float3(1.0f);
    }
    // How far away a caster can be, as depth. Nothing stands above the top of the scene.
    float reach = 0.25f;
    if (kSoftSun) {
        reach = whole.z;
        if (lightDirToLight.y > 1e-3f) reach = min(reach, max(frame.shadowParams.w - worldPos.y, 0.0f) / lightDirToLight.y * frame.shadowUse.x);
    }
    const float widening = kSoftSun ? frame.shadowUse.w : kStage ? frame.hdriParams.y : 0.0f;
    // The sharpest picture that holds this place and all its samples.
    float4 window = float4(0.0f, 0.0f, 1.0f, frame.shadowUse.y);
    uint layer = 0u;
    for (uint i = 0u; i < 2u; ++i) {
        float4 one = frame.shadowWindows[i];
        float margin = max(frame.shadowParams.y * 8.0f, kSoftShadows ? widening * reach * one.z : 0.0f);
        // Few samples in a very wide edge would miss thin shapes. A coarser picture serves such an edge as well.
        if (kSoftSun && margin > 0.12f) { continue; }
        float2 inside = abs((whole.xy - one.xy) * one.z - 0.5f);
        if (one.z > 0.0f && all(inside < 0.5f - margin)) {
            window = one;
            layer = i + 1u;
            break;
        }
    }

    // Lifting the place off its surface by the width of the samples keeps the surface from shading itself.
    float NdotL = max(dot(geomNormal, lightDirToLight), 0.0f);
    float lift = window.w * (0.75f + 3.25f * sqrt(max(1.0f - NdotL * NdotL, 0.0f)));
    float3 place = shadowPlace(frame, worldPos + geomNormal * lift);
    float2 uv = (place.xy - window.xy) * window.z;
    float compareDepth = place.z - frame.shadowUse.x * (window.w * 0.5f + 0.0005f);
    float filterRadius = frame.shadowParams.y * 2.25f;
    float2 slope = float2(0.0f);
    float3 passes = float3(1.0f);
    if (kSoftShadows && frame.shadowUse.z > 0.5f) {
        passes = clearShadow(clearLight, clearDepth, uv, place.z - frame.shadowUse.x * window.w * 4.0f, layer);
        if (kRippled) {
            passes *= underWater(clearLight, clearDepth, uv, place.z - frame.shadowUse.x * window.w * 4.0f, layer, worldPos, lightDirToLight, frame);
        }
    }
    // The view asks for fewer samples while it turns.
    const bool fewer = kSoftShadows && frame.shadowParams.x >= 3.0f;
    const int looks = 12, taps = fewer || !kSoftShadows ? 8 : 16;

    // Only the working stage and a sun with a width ask for this: the edge gets softer the farther the caster is.
    if (kSoftShadows) {
        constexpr sampler plain(coord::normalized, address::clamp_to_edge, filter::nearest);
        float softness = widening * window.z, search = max(kSoftSun ? min(softness * reach, 0.15f) : softness * reach, filterRadius);
        float turn = (interleavedGradientNoise(fragCoord) + frame.shadowParams.x) * (2.0f * kPI), blockers = 0.0f, found = 0.0f;
        // Depth change of the surface's own plane across the map. A wide search on a slanted face would find the face itself.
        float4x4 m = frame.lightViewProjMatrix;
        float3 ax = float3(m[0][0], m[1][0], m[2][0]), ay = float3(m[0][1], m[1][1], m[2][1]), az = float3(m[0][2], m[1][2], m[2][2]);
        float facing = dot(geomNormal, az) / dot(az, az);
        if (abs(facing) > 1e-6f) {
            slope = -float2(2.0f * dot(geomNormal, ax) / dot(ax, ax), -2.0f * dot(geomNormal, ay) / dot(ay, ay)) / facing;
            // At a grazing angle the plane would run through the whole map.
            slope *= min(1.0f, 4.0f / max(length(slope), 1e-6f)) / window.z;
        }
        // Fewer looks would miss thin shapes, and their shadow would turn grainy and too light. Unrolled, this loop is slower.
        #pragma clang loop unroll(disable)
        for (int k = 0; k < looks; ++k) {
            float r = sqrt((float(k) + 0.5f) / float(looks)), a = float(k) * 2.39996323f + turn;
            float2 offset = float2(cos(a), sin(a)) * (r * search);
            float depth = shadowMap.sample(plain, uv + offset, layer);
            if (depth < compareDepth + dot(slope, offset)) { blockers += depth; found += 1.0f; }
        }
        if (found < 0.5f) { return passes; }
        filterRadius = clamp(max(compareDepth - blockers / found, 0.0f) * softness, filterRadius, search);
    }

    float rotAngle = interleavedGradientNoise(fragCoord) * (2.0f * kPI);
    if (kSoftShadows) { rotAngle += frame.shadowParams.x * (2.0f * kPI); }
    const float goldenAngle = 2.39996323f;
    float visibility = 0.0f;

    for (int n = 0; n < taps; ++n) {
        float k = float(kSoftShadows ? n : 2 * n), r = sqrt((k + 0.5f) / (kSoftShadows ? float(taps) : 16.0f));
        float theta = k * goldenAngle + rotAngle;
        float2 offset = float2(cos(theta), sin(theta)) * (r * filterRadius);
        visibility += shadowMap.sample_compare(shadowSampler, uv + offset, layer, kSoftShadows ? compareDepth + dot(slope, offset) : compareDepth);
    }
    if (kSoftShadows) { return passes * (visibility / float(taps)); }
    // Most places are all in the light or all in the shadow. The other half of the samples is only for the edges.
    if (visibility > 0.0f && visibility < float(taps)) {
        for (int k = 1; k < 16; k += 2) {
            float r = sqrt((float(k) + 0.5f) / 16.0f), theta = float(k) * goldenAngle + rotAngle;
            visibility += shadowMap.sample_compare(shadowSampler, uv + float2(cos(theta), sin(theta)) * (r * filterRadius), layer, compareDepth);
        }
        visibility *= 0.5f;
    }
    if (visibility > 0.0f && frame.shadowUse.z > 0.5f) {
        passes = clearShadow(clearLight, clearDepth, uv, place.z - frame.shadowUse.x * window.w * 4.0f, layer);
        if (kRippled) {
            passes *= underWater(clearLight, clearDepth, uv, place.z - frame.shadowUse.x * window.w * 4.0f, layer, worldPos, lightDirToLight, frame);
        }
    }
    return passes * (visibility / float(taps));
}

// A second shadow map lies close around the drawn figure, so narrow things such as lace throw their own shadow.
// It is a cutout of the large one: the same light and the same depth, with more pixels.
struct CloseShadow {
    float4 place; // how a place in the large map moves into this one: xy + offset by zw
    float4 fit;   // depth bias, distance along the normal in meters, size of a pixel in the map, 1 when there is one
};

inline float closeShadowCast(float3 at, float3 n, float3 L, constant FrameUniforms& frame, constant CloseShadow& close,
                             depth2d<float> map, sampler compare, thread bool& known) {
    known = false;
    if (close.fit.w < 0.5f) return 1.0f;
    float4 clip = frame.lightViewProjMatrix * float4(at + n * close.fit.y, 1.0f);
    float2 p = clip.xy * close.place.xy + close.place.zw;
    if (any(abs(p) > 0.99f) || clip.z < 0.0f || clip.z > 1.0f) return 1.0f;
    known = true;
    float facing = max(dot(n, L), 0.15f), depth = clip.z - close.fit.x * (1.0f + sqrt(max(1.0f - facing * facing, 0.0f)) / facing);
    float2 uv = float2(p.x, -p.y) * 0.5f + 0.5f;
    float seen = 0.0f;
    for (int y = -1; y <= 1; ++y) {
        for (int x = -1; x <= 1; ++x) seen += map.sample_compare(compare, uv + float2(x, y) * close.fit.z, depth);
    }
    return seen / 9.0f;
}

inline float3 acesFilmicToneMap(float3 x) {
    // Narkowicz 2015 ACES Filmic approximation
    const float a = 2.51f;
    const float b = 0.03f;
    const float c = 2.43f;
    const float d = 0.59f;
    const float e = 0.14f;
    return saturate((x * (a * x + b)) / (x * (c * x + d) + e));
}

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

inline float3 agxCinemaToneMap(float3 val) {
    // Troy Sobotka AgX inset/outset matrix + Punchy cinema look (matches Blender 4.x AgX!)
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
    val = agxDefaultContrastApprox(val);
    val = agxMatInv * val;
    // agxDefaultContrastApprox outputs display-referred (~2.2 gamma); convert back to linear before linearToSRGB
    val = pow(max(val, float3(0.0f)), float3(2.32f));
    return saturate(val);
}

inline float3 neutralPBRToneMap(float3 color) {
    // Khronos PBR Neutral tone mapper (exact product/e-commerce hue fidelity)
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

inline float3 applySelectedToneMap(float3 linearColor, uint toneMapperCode) {
    if (toneMapperCode == 1u) {
        return agxCinemaToneMap(linearColor);
    } else if (toneMapperCode == 2u) {
        return neutralPBRToneMap(linearColor);
    }
    return acesFilmicToneMap(linearColor);
}

// The light that a film curve turns into `shown`, so that a drawn surface keeps the color that was picked under every curve.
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

inline float linearToSRGBChannel(float c) {
    float v = saturate(c);
    if (v <= 0.0031308f) {
        return v * 12.92f;
    }
    return 1.055f * pow(v, 1.0f / 2.4f) - 0.055f;
}

inline float3 linearToSRGB(float3 c) {
    return float3(
        linearToSRGBChannel(c.x),
        linearToSRGBChannel(c.y),
        linearToSRGBChannel(c.z)
    );
}

// ============================================================================
// 1. Directional Shadow Map Pass
// ============================================================================

struct ShadowVaryings {
    float4 color;
    float4 position [[position]];
    float2 uv;
};

vertex ShadowVaryings shadow_vertex(
    uint iid [[instance_id]],
    uint vid [[vertex_id]],
    device const PGDisplayVertexMSL* vertices [[buffer(0)]],
    constant FrameUniforms& frame [[buffer(1)]],
    constant InstanceUniforms* instances [[buffer(2)]],
    device const Placement* placements [[buffer(5)]],
    device const float2* coordinates [[buffer(6)]],
    constant SurfaceMapUniforms& maps [[buffer(7)]]
) {
    InstanceUniforms inst = instanceAt(instances, placements, iid);
    PGDisplayVertexMSL v = vertices[vid];
    float4 worldPos = inst.modelMatrix * float4(float3(v.position), 1.0f);
    ShadowVaryings out;
    // The transparency painted on points counts here too. Thin dust would throw the shadow of a wall without it.
    out.color = placementColor(inst) * pointColorAt(maps.pointColor, vid, coordinates);
    out.position = frame.lightViewProjMatrix * worldPos;
    out.uv = mapUV(maps.base, vid, float2(v.uv), coordinates);
    return out;
}

fragment void shadow_fragment(
    ShadowVaryings in [[stage_in]],
    constant MaterialUniforms& mat [[buffer(3)]],
    device const uint2* tiles [[buffer(6)]],
    constant SurfaceMapUniforms& maps [[buffer(7)]],
    texture2d_array<float> baseColorTex [[texture(0)]],
    sampler baseColorSampler [[sampler(0)]]
) {
    if ((mat.flags & (kMatFlagAlphaMask | kMatBlend)) != 0u) {
        float alpha = mat.baseColorFactor.a * in.color.a;
        if ((mat.flags & kMatFlagBaseColorTex) != 0u) {
            alpha *= sampleSurfaceMap(baseColorTex, baseColorSampler, in.uv, maps.base, tiles).a;
        }
        if (alpha < ((mat.flags & kMatBlend) != 0u ? 0.001f : mat.emissiveFactor.w)) {
            discard_fragment();
        }
    }
}

// Glass, water and see-through surfaces take some of the light instead of all of it. The rule is the one of `MacPolyPathTracer`:
// each surface takes its part, so a pane with two sides takes both. Drawn with `ClearShadows.pipeline`, which multiplies.
struct ClearShadow {
    float4 light [[color(0)]];
    float4 depth [[color(1)]];
};

fragment ClearShadow clear_shadow_fragment(
    ShadowVaryings in [[stage_in]],
    constant MaterialUniforms& mat [[buffer(3)]],
    device const uint2* tiles [[buffer(6)]],
    constant SurfaceMapUniforms& maps [[buffer(7)]],
    texture2d_array<float> baseColorTex [[texture(0)]],
    sampler baseColorSampler [[sampler(0)]]
) {
    float4 color = mat.baseColorFactor * in.color;
    if ((mat.flags & kMatFlagBaseColorTex) != 0u) {
        color *= sampleSurfaceMap(baseColorTex, baseColorSampler, in.uv, maps.base, tiles);
    }
    float3 passes;
    if ((mat.flags & kMatBlend) != 0u) {
        passes = float3(1.0f - saturate(color.a));
    } else {
        if ((mat.flags & kMatFlagAlphaMask) != 0u && color.a < mat.emissiveFactor.w) discard_fragment();
        float clear = saturate(mat.clearcoatTransmissionParams.z) * (1.0f - saturate(mat.pbrParams.x));
        float3 slab = saturate(mix(float3(1.0f), color.rgb * 1.25f, 0.92f) * (0.28f + 0.72f * clear));
        bool dark = clear <= 0.05f || dot(color.rgb, float3(0.2126f, 0.7152f, 0.0722f)) < 0.08f;
        passes = dark ? float3(0.0f) : sqrt(max(slab, float3(0.005f)));
    }
    // Water is marked, because it also gathers light.
    bool water = (mat.flags & kMatBlend) == 0u && isWater(mat.clearcoatTransmissionParams.z, mat.clearcoatTransmissionParams.w);
    return { float4(passes, water ? 0.0f : 1.0f), float4(in.position.z) };
}

// ============================================================================
// 1b. Fullscreen HDRI Skybox Background Pass
// ============================================================================

struct SkyboxVaryings {
    float4 position [[position]];
    float2 ndc;
};

vertex SkyboxVaryings skybox_vertex(uint vid [[vertex_id]]) {
    float2 positions[3] = {
        float2(-1.0f, -1.0f),
        float2( 3.0f, -1.0f),
        float2(-1.0f,  3.0f)
    };
    SkyboxVaryings out;
    out.position = float4(positions[vid], 1.0f, 1.0f);
    out.ndc = positions[vid];
    return out;
}

struct BackdropUniforms {
    float4 top;
    float4 bottom;
};

// Soft gradient behind the scene in the editor. Finished pictures never use it.
fragment float4 backdrop_fragment(
    SkyboxVaryings in [[stage_in]],
    constant BackdropUniforms& colors [[buffer(0)]]
) {
    float height = saturate(in.ndc.y * 0.5f + 0.5f);
    float vignette = 1.0f - 0.16f * saturate(dot(in.ndc, in.ndc) * 0.5f);
    // Half a display step of noise keeps the slow gradient from showing bands.
    float noise = fract(sin(dot(in.position.xy, float2(12.9898f, 78.233f))) * 43758.5453f) - 0.5f;
    float3 color = mix(colors.bottom.rgb, colors.top.rgb, smoothstep(0.0f, 1.0f, height)) * vignette;
    return float4(max(color * (1.0f + noise * 0.02f), 0.0f), 1.0f);
}

static inline float computeHeightFogFactor(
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

static inline float3 evalThinFilmIridescence(float cosThetaI, float thicknessNM, float filmIOR) {
    float sin2I = max(0.0f, 1.0f - cosThetaI * cosThetaI);
    float sin2T = sin2I / max(filmIOR * filmIOR, 1.01f);
    float cosThetaT = sqrt(max(0.0f, 1.0f - sin2T));
    float opd = 2.0f * filmIOR * thicknessNM * cosThetaT;
    float3 lambdaNM = float3(650.0f, 532.0f, 450.0f);
    float3 phase = (2.0f * 3.14159265f * opd) / lambdaNM + float3(3.14159265f);
    float3 irid = 0.5f + 0.5f * cos(phase);
    return clamp(irid * 0.92f + float3(0.08f), float3(0.05f), float3(1.0f));
}

// V3.8 Built-in 3D procedural surface patterns (zero-texture, infinite resolution)
static inline float procHash3(float3 p) {
    p = fract(p * 0.1031f);
    p += dot(p, p.yzx + 33.33f);
    return fract((p.x + p.y) * p.z);
}

static inline float procNoise3(float3 p) {
    float3 i = floor(p);
    float3 f = fract(p);
    f = f * f * (3.0f - 2.0f * f);
    float n000 = procHash3(i + float3(0.0f, 0.0f, 0.0f));
    float n100 = procHash3(i + float3(1.0f, 0.0f, 0.0f));
    float n010 = procHash3(i + float3(0.0f, 1.0f, 0.0f));
    float n110 = procHash3(i + float3(1.0f, 1.0f, 0.0f));
    float n001 = procHash3(i + float3(0.0f, 0.0f, 1.0f));
    float n101 = procHash3(i + float3(1.0f, 0.0f, 1.0f));
    float n011 = procHash3(i + float3(0.0f, 1.0f, 1.0f));
    float n111 = procHash3(i + float3(1.0f, 1.0f, 1.0f));
    float nx00 = mix(n000, n100, f.x);
    float nx10 = mix(n010, n110, f.x);
    float nx01 = mix(n001, n101, f.x);
    float nx11 = mix(n011, n111, f.x);
    float nxy0 = mix(nx00, nx10, f.y);
    float nxy1 = mix(nx01, nx11, f.y);
    return mix(nxy0, nxy1, f.z);
}

static inline float procFBM3(float3 p) {
    float sum = 0.0f;
    float amp = 0.5f;
    for (int i = 0; i < 4; ++i) {
        sum += amp * procNoise3(p);
        p = p * 2.03f + float3(17.1f, 31.7f, 11.3f);
        amp *= 0.5f;
    }
    return sum;
}

static inline float3 applyProceduralSurfacePattern(
    uint patternCode,
    float scale,
    float3 localPos,
    thread float3& baseColor,
    thread float& roughness
) {
    if (patternCode == 0u) {
        return float3(0.0f);
    }
    float s = clamp(scale, 0.05f, 100.0f);
    float3 p = localPos * s + float3(0.0017f, 0.0031f, 0.0023f);

    if (patternCode == 1u) {
        // Marble: multi-octave fBm warped mineral veins
        float n = procFBM3(p * 1.15f);
        float nFine = procFBM3(p * 3.6f + float3(5.2f, 1.3f, 2.7f));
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
        // Wood Grain: concentric growth rings + fine pore streaks
        float warp = procFBM3(p * float3(0.65f, 1.5f, 1.5f));
        float ringCoord = length(p.yz + float2(warp * 0.48f, procNoise3(p * 0.9f) * 0.32f)) * 4.0f + warp * 2.5f;
        float rFrac = fract(ringCoord);
        float grain = smoothstep(0.0f, 0.22f, rFrac) * (1.0f - smoothstep(0.72f, 1.0f, rFrac));
        float fiber = procNoise3(p * float3(1.8f, 18.0f, 18.0f));
        float3 darkWood = baseColor * float3(0.44f, 0.39f, 0.34f);
        float3 lightWood = baseColor * float3(1.16f, 1.12f, 1.04f);
        baseColor = mix(darkWood, lightWood, grain) * (0.90f + 0.20f * fiber);
        roughness = clamp(roughness + (1.0f - grain) * 0.14f + (fiber - 0.5f) * 0.06f, 0.05f, 0.96f);
    } else if (patternCode == 3u) {
        // Architectural Checkerboard with subtle marble grain and grout line
        float3 cell = floor(p);
        float3 f = fract(p);
        float parity = fmod(abs(cell.x + cell.y + cell.z), 2.0f);
        float marbleMicro = 0.92f + 0.16f * procFBM3(p * 2.2f);
        float3 lightTile = baseColor * marbleMicro;
        float3 darkTile = (baseColor * 0.11f + float3(0.012f, 0.013f, 0.016f)) * marbleMicro;
        float3 tileCol = (parity < 0.5f) ? lightTile : darkTile;
        float edgeX = min(f.x, 1.0f - f.x);
        float edgeZ = min(f.z, 1.0f - f.z);
        float edgeY = min(f.y, 1.0f - f.y);
        // Use the two smallest edge distances (handles horizontal floors and vertical walls cleanly)
        float eMin1 = min(edgeX, min(edgeY, edgeZ));
        float eMax = max(edgeX, max(edgeY, edgeZ));
        float eMid = edgeX + edgeY + edgeZ - eMin1 - eMax;
        float groutDist = (eMin1 < 0.008f) ? eMid : eMin1;
        float grout = 1.0f - smoothstep(0.014f, 0.028f, groutDist);
        float3 groutCol = baseColor * 0.28f + float3(0.04f);
        baseColor = mix(tileCol, groutCol, grout);
        roughness = clamp(mix(roughness + ((parity >= 0.5f) ? 0.04f : 0.0f), 0.78f, grout), 0.03f, 0.96f);
    } else if (patternCode == 4u) {
        // Brushed Metal: stretched anisotropic micro-streaks
        float streak1 = procNoise3(p * float3(0.7f, 24.0f, 24.0f));
        float streak2 = procNoise3(p * float3(2.1f, 52.0f, 52.0f) + float3(3.1f, 7.4f, 1.9f));
        float brush = streak1 * 0.65f + streak2 * 0.35f;
        baseColor = saturate(baseColor * (0.85f + 0.26f * brush));
        roughness = clamp(roughness + (brush - 0.5f) * 0.18f, 0.04f, 0.92f);
    } else if (patternCode == 5u) {
        // Venetian Terrazzo: cellular stone chips embedded in mineral matrix
        float3 tp = p * 2.4f;
        float3 baseCell = floor(tp - 0.5f);
        float minDist = 10.0f;
        float bestHash = 0.0f;
        for (int dz = 0; dz <= 1; ++dz) {
            for (int dy = 0; dy <= 1; ++dy) {
                for (int dx = 0; dx <= 1; ++dx) {
                    float3 c = baseCell + float3(float(dx), float(dy), float(dz));
                    float h1 = procHash3(c);
                    float h2 = procHash3(c + float3(19.3f, 7.1f, 3.7f));
                    float h3 = procHash3(c + float3(41.7f, 13.9f, 29.1f));
                    float3 jitterPos = c + float3(0.18f + 0.64f * h1, 0.18f + 0.64f * h2, 0.18f + 0.64f * h3);
                    float d = length(tp - jitterPos);
                    if (d < minDist) {
                        minDist = d;
                        bestHash = h1;
                    }
                }
            }
        }
        float chipEdge = 0.34f + 0.08f * procNoise3(tp * 2.8f);
        float isChip = 1.0f - smoothstep(chipEdge - 0.04f, chipEdge + 0.02f, minDist);
        float3 chipPalette;
        if (bestHash < 0.22f) {
            chipPalette = float3(0.58f, 0.22f, 0.14f); // terracotta
        } else if (bestHash < 0.44f) {
            chipPalette = float3(0.11f, 0.12f, 0.14f); // dark basalt
        } else if (bestHash < 0.66f) {
            chipPalette = float3(0.76f, 0.62f, 0.34f); // ochre stone
        } else if (bestHash < 0.84f) {
            chipPalette = float3(0.28f, 0.38f, 0.32f); // sage marble
        } else {
            chipPalette = float3(0.86f, 0.84f, 0.80f); // ivory quartz
        }
        float matrixSpeckle = 0.94f + 0.12f * procNoise3(tp * 5.0f);
        baseColor = mix(baseColor * matrixSpeckle, chipPalette, isChip * 0.88f);
        roughness = clamp(mix(roughness + 0.08f, max(roughness - 0.10f, 0.06f), isChip), 0.04f, 0.96f);
    } else if (patternCode == 6u) {
        // V4.3 Architectural Running-Bond Ashlar Stone / Brick Masonry
        float courseY = p.y * 2.2f;
        float row = floor(courseY);
        float rowFrac = fract(courseY);
        float stagger = fmod(abs(row), 2.0f) * 0.5f;
        // Seamless tri-planar horizontal coordinate (handles X walls, Z walls & cylindrical towers cleanly!)
        float horiz = (p.x + p.z) * 1.05f + stagger;
        float col = floor(horiz);
        float colFrac = fract(horiz);
        float mortarY = 1.0f - smoothstep(0.035f, 0.075f, min(rowFrac, 1.0f - rowFrac));
        float mortarX = 1.0f - smoothstep(0.025f, 0.058f, min(colFrac, 1.0f - colFrac));
        float mortar = saturate(max(mortarY, mortarX));
        float blockHash = procHash3(float3(col, row, floor(p.x - p.z) * 0.25f));
        float stoneGrain = 0.86f + 0.28f * procFBM3(p * 3.8f);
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
        float w3 = sin(p.x * 4.4f - p.z * 3.1f + procNoise3(p * 1.2f) * 2.5f);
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
                        procHash3(id + float3(1.1f, 3.7f, 5.3f)),
                        procHash3(id + float3(7.3f, 2.9f, 1.7f)),
                        procHash3(id + float3(4.1f, 8.3f, 6.1f))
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
        float2 a = fmod(uvH, r) - h;
        float2 b = fmod(uvH - h, r) - h;
        // Handle negative fmod cleanly
        a = uvH - r * floor(uvH / r) - h;
        b = (uvH - h) - r * floor((uvH - h) / r) - h;
        float2 gv = (dot(a, a) < dot(b, b)) ? a : b;
        float2 cellID = floor((uvH - gv) * 2.0f + 0.5f);
        float edgeDist = 0.5f - max(dot(abs(gv), normalize(r)), abs(gv.x));
        float grout = 1.0f - smoothstep(0.025f, 0.075f, edgeDist);
        float cellRand = procHash3(float3(cellID.x, cellID.y, 13.7f));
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
                        procHash3(id + float3(2.3f, 5.1f, 1.7f)),
                        procHash3(id + float3(6.7f, 1.9f, 4.3f)),
                        procHash3(id + float3(3.7f, 8.1f, 2.9f))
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
        float h = procHash3(bestID + float3(11.3f, 4.7f, 9.1f));
        float3 jewel = (h < 0.17f) ? float3(0.88f, 0.10f, 0.16f) :
                       (h < 0.34f) ? float3(0.08f, 0.30f, 0.92f) :
                       (h < 0.51f) ? float3(0.06f, 0.74f, 0.38f) :
                       (h < 0.68f) ? float3(0.98f, 0.64f, 0.08f) :
                       (h < 0.84f) ? float3(0.58f, 0.14f, 0.86f) :
                                     float3(0.06f, 0.78f, 0.84f);
        float mottle = 0.82f + 0.34f * procNoise3(p * 5.2f);
        float3 paneCol = saturate(mix(jewel, baseColor * (0.70f + 0.60f * h), 0.24f) * mottle);
        float3 leadCol = float3(0.055f, 0.060f, 0.068f);
        baseColor = mix(paneCol, leadCol, lead);
        roughness = clamp(mix(roughness * 0.75f + 0.03f, 0.44f, lead), 0.02f, 0.85f);
    } else if (patternCode == 12u) {
        // V5.3 Hand-Forged Layered Damascus Steel Wave Bands (bright silver-nickel vs acid-etched dark carbon folds)
        float3 q = p * float3(2.8f, 6.2f, 6.2f);
        float w1 = procFBM3(q * 0.65f);
        float w2 = procFBM3(q * 1.45f + float3(w1 * 1.8f, -w1 * 1.4f, w1 * 1.2f));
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
        float h = procHash3(float3(cell.x, cell.y, 19.3f));
        float h2 = procHash3(float3(cell.x + 7.1f, cell.y - 3.3f, 5.7f));
        // Orthogonal + 45-degree chamfered micro-traces
        float dLineH = abs(f.y - 0.5f);
        float dLineV = abs(f.x - 0.5f);
        float dDiag = abs((f.x - 0.5f) + ((h > 0.5f) ? (f.y - 0.5f) : -(f.y - 0.5f))) * 0.7071f;
        float traceD = (h < 0.35f) ? min(dLineH, dLineV) : ((h < 0.70f) ? min(dLineH, dDiag) : min(dLineV, dDiag));
        float traceMask = 1.0f - smoothstep(0.045f, 0.085f, traceD);
        // Plated via pads at cell centers for ~45% of cells
        float padDist = length(f - float2(0.5f, 0.5f));
        float viaRing = (h2 > 0.55f) ? ((1.0f - smoothstep(0.14f, 0.19f, padDist)) * smoothstep(0.055f, 0.085f, padDist)) : 0.0f;
        float copperMask = saturate(max(traceMask, viaRing));
        // Subtle fine solar/PCB fiberglass subgrid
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
        float cellR = procHash3(float3(id.x, id.y, 29.1f));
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
        float plankRand = procHash3(float3(cell.x * 3.0f + plankSub, cell.y, parity * 7.3f));
        float grain = 0.88f + 0.22f * procNoise3(float3(plankUV.y * 14.0f, plankUV.x * 2.2f, plankRand * 9.0f));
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
        float3 antiqueGold = float3(0.98f, 0.78f, 0.30f) * (0.88f + 0.18f * procNoise3(p * 6.5f));
        float3 groundVelvet = baseColor * (0.42f + 0.12f * procNoise3(p * 4.2f));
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
                        procHash3(id + float3(3.1f, 7.3f, 2.7f)),
                        procHash3(id + float3(8.9f, 1.3f, 5.1f)),
                        procHash3(id + float3(4.7f, 6.1f, 9.3f))
                    );
                    float d = length(nb + 0.18f + 0.64f * rnd - f);
                    if (d < d1) { d2 = d1; d1 = d; bestID = id; } else if (d < d2) { d2 = d; }
                }
            }
        }
        float crack = 1.0f - smoothstep(0.015f, 0.095f, d2 - d1);
        float cellTone = procHash3(bestID + float3(11.7f, 23.1f, 5.9f));
        float frostNoise = procFBM3(p * 4.8f);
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
        float rowTone = 0.92f + 0.14f * procHash3(float3(cell.x, cell.y, 13.7f));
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
                        procHash3(id + float3(5.3f, 2.1f, 8.7f)),
                        procHash3(id + float3(1.9f, 9.4f, 3.1f)),
                        procHash3(id + float3(7.1f, 4.3f, 6.2f))
                    );
                    float d = length(nb + 0.22f + 0.56f * rnd - f);
                    if (d < d1) { d2 = d1; d1 = d; bestID = id; } else if (d < d2) { d2 = d; }
                }
            }
        }
        float stoneMask = smoothstep(0.045f, 0.14f, d2 - d1);
        float stoneR = procHash3(bestID + float3(17.3f, 3.1f, 29.7f));
        float warmShift = procHash3(bestID + float3(41.1f, 11.9f, 7.3f));
        float grain = 0.85f + 0.28f * procNoise3(p * 11.0f);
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
        float tileID = procHash3(float3(cell.x, cell.y, inStar ? 17.3f : 43.9f));
        float glazeVar = 0.86f + 0.28f * procNoise3(p * 7.5f);
        float3 jewelStar = (tileID < 0.34f) ? float3(0.06f, 0.44f, 0.62f)
                         : ((tileID < 0.68f) ? float3(0.05f, 0.54f, 0.42f) : float3(0.86f, 0.62f, 0.16f));
        float3 crossCol = mix(baseColor, float3(0.92f, 0.90f, 0.84f), 0.65f);
        float3 tileCol = saturate((inStar ? mix(baseColor, jewelStar, 0.82f) : crossCol) * glazeVar);
        float3 groutCol = float3(0.76f, 0.72f, 0.64f);
        baseColor = mix(tileCol, groutCol, grout * 0.88f);
        roughness = clamp(mix(min(roughness, 0.14f) + (tileID - 0.5f) * 0.05f, 0.85f, grout), 0.04f, 0.92f);
    } else if (patternCode == 21u) {
        // V6.1 Self-Illuminated Volcanic Obsidian Basalt Crust & Incandescent Magma Veins!
        float3 q = p * 1.65f + float3(procFBM3(p * 1.1f) * 0.65f);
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
                        procHash3(id + float3(4.3f, 1.7f, 6.9f)),
                        procHash3(id + float3(7.1f, 8.3f, 2.5f)),
                        procHash3(id + float3(2.9f, 5.7f, 9.1f))
                    );
                    float d = length(nb + 0.16f + 0.68f * rnd - f);
                    if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
                }
            }
        }
        float crackDist = d2 - d1;
        float magmaCore = 1.0f - smoothstep(0.015f, 0.085f, crackDist);
        float magmaGlow = 1.0f - smoothstep(0.04f, 0.22f, crackDist);
        float basaltGrain = 0.55f + 0.45f * procFBM3(p * 5.2f);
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
        float stoneAge = 0.80f + 0.32f * procFBM3(p * 4.4f);
        float blockTint = 0.88f + 0.24f * procHash3(float3(cell.x, cell.y, 37.3f));
        float3 carvedCol = saturate(baseColor * mix(0.56f, 1.12f, relief) * stoneAge * blockTint);
        baseColor = carvedCol;
        roughness = clamp(mix(0.88f, max(roughness, 0.58f), relief), 0.35f, 0.96f);
    } else if (patternCode == 23u) {
        // V6.2 Self-Illuminated Cyber Neon Matrix (Electric Cyan & Magenta Holographic Circuit Conduits!)
        float2 uvN = float2(p.x + p.y * 0.7071f, p.z + p.y * 0.7071f) * 3.0f;
        float2 cell = floor(uvN);
        float2 f = fract(uvN);
        float h = procHash3(float3(cell.x, cell.y, 61.3f));
        float h2 = procHash3(float3(cell.x - 5.1f, cell.y + 9.7f, 17.9f));
        float dH = abs(f.y - 0.5f);
        float dV = abs(f.x - 0.5f);
        float dDiag = abs((f.x - 0.5f) + ((h > 0.5f) ? (f.y - 0.5f) : -(f.y - 0.5f))) * 0.7071f;
        float traceD = (h < 0.35f) ? min(dH, dV) : ((h < 0.70f) ? min(dH, dDiag) : min(dV, dDiag));
        float traceMask = 1.0f - smoothstep(0.032f, 0.068f, traceD);
        float nodeMask = (h2 > 0.52f) ? (1.0f - smoothstep(0.09f, 0.14f, length(f - float2(0.5f)))) : 0.0f;
        float glowMask = saturate(max(traceMask, nodeMask));
        float3 neonTint = (h2 > 0.78f) ? float3(1.0f, 0.16f, 0.78f) : float3(0.08f, 0.92f, 1.0f);
        float3 panelDark = baseColor * (0.16f + 0.08f * procNoise3(p * 8.0f));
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
        float3 gatsbyGold = float3(0.98f, 0.80f, 0.32f) * (0.90f + 0.14f * procNoise3(p * 6.0f));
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
        float facetID = procHash3(float3(cell.x, cell.y, upperTri ? 31.7f : 73.1f));
        float phase = facetID * 6.283185f + (p.x * 1.4f + p.y * 1.9f + p.z * 1.1f);
        float3 spectrum = 0.52f + 0.48f * cos(phase + float3(0.0f, 2.0944f, 4.1888f));
        float edgeD = min(min(f.x, f.y), abs(1.0f - f.x - f.y));
        float bevel = smoothstep(0.02f, 0.08f, edgeD);
        baseColor = saturate(mix(baseColor, spectrum, 0.72f) * (0.78f + 0.32f * bevel));
        roughness = clamp(0.06f + facetID * 0.10f + (1.0f - bevel) * 0.16f, 0.04f, 0.42f);
    } else if (patternCode == 26u) {
        // V6.4 26th Built-In 3D Shader: Cracked Desert / Martian Desiccation Regolith & Wind-Blown Strata!
        float3 q = p * 1.85f + float3(procFBM3(p * 1.4f) * 0.48f);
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
                        procHash3(id + float3(3.1f, 7.9f, 2.3f)),
                        procHash3(id + float3(8.7f, 1.3f, 5.9f)),
                        procHash3(id + float3(4.7f, 6.1f, 9.3f))
                    );
                    float d = length(nb + 0.18f + 0.64f * rnd - f);
                    if (d < d1) { d2 = d1; d1 = d; bestID = id; } else if (d < d2) { d2 = d; }
                }
            }
        }
        float crackDist = d2 - d1;
        float plateMask = smoothstep(0.025f, 0.115f, crackDist);
        float rimCup = smoothstep(0.08f, 0.24f, crackDist) * (1.0f - smoothstep(0.24f, 0.46f, crackDist));
        float tileVar = 0.84f + 0.30f * procHash3(bestID + float3(19.1f, 5.7f, 11.3f));
        float sandRipple = 0.88f + 0.24f * sin(p.x * 11.0f + p.z * 6.5f + procNoise3(p * 3.8f) * 3.2f);
        float grit = 0.86f + 0.28f * procFBM3(p * 7.5f);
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
        float fiber = 0.88f + 0.22f * sin(stripCoord * 38.0f + procNoise3(p * 12.0f) * 2.5f);
        float caneTone = 0.88f + 0.24f * procHash3(float3(horizOver ? cell.y : cell.x, horizOver ? 7.3f : 23.1f, 3.7f));
        float3 strandCol = saturate(baseColor * caneTone * fiber * (0.65f + 0.42f * caneProfile * archLift));
        float3 gapShadow = baseColor * 0.18f;
        baseColor = mix(gapShadow, strandCol, caneMask);
        roughness = clamp(mix(0.94f, max(roughness * 0.82f, 0.36f), caneMask), 0.26f, 0.96f);
    } else if (patternCode == 28u) {
        // V6.5 28th Built-In 3D Shader: Velvety Emerald Forest Moss & Lichen over Ancient Weathered Stone!
        float macro = procFBM3(p * 1.65f);
        float tufts = procFBM3(p * 8.5f + float3(macro * 1.4f));
        float lichen = smoothstep(0.68f, 0.86f, procNoise3(p * 5.2f + float3(11.3f, 3.7f, 7.1f)));
        float mossMask = smoothstep(0.36f, 0.64f, macro + tufts * 0.26f);
        float3 darkStone = baseColor * (0.42f + 0.34f * procNoise3(p * 4.0f));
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
        float w1 = procFBM3(p * 1.8f);
        float w2 = procFBM3(p * 3.4f + float3(w1 * 1.8f, -w1 * 1.4f, w1 * 1.2f));
        float phase = (w1 * 4.5f + w2 * 3.8f + dot(p, float3(0.6f, 0.9f, 0.5f)));
        float3 nacre = 0.76f + 0.24f * cos(phase + float3(0.0f, 2.05f, 4.10f));
        float sheenBand = 0.5f + 0.5f * sin(phase * 2.2f);
        float3 pearlBase = mix(baseColor, float3(0.94f, 0.92f, 0.96f), 0.45f);
        baseColor = saturate(pearlBase * nacre * (0.90f + 0.18f * sheenBand));
        roughness = clamp(0.08f + 0.10f * (1.0f - sheenBand), 0.04f, 0.28f);
    } else if (patternCode == 31u) {
        // V6.6 31st Built-In 3D Shader: Japanese Kintsugi Glazed Ceramic with 24k Liquid-Gold Repaired Fracture Seams!
        float3 q = p * 1.95f + float3(procFBM3(p * 1.3f) * 0.44f);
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
                        procHash3(id + float3(2.9f, 7.1f, 4.3f)),
                        procHash3(id + float3(6.3f, 1.9f, 8.5f)),
                        procHash3(id + float3(9.1f, 5.3f, 2.7f))
                    );
                    float d = length(nb + 0.16f + 0.68f * rnd - f);
                    if (d < d1) { d2 = d1; d1 = d; bestID = id; } else if (d < d2) { d2 = d; }
                }
            }
        }
        float crackD = d2 - d1;
        float goldSeam = 1.0f - smoothstep(0.018f, 0.068f, crackD);
        float goldRim  = (1.0f - smoothstep(0.055f, 0.105f, crackD)) * (1.0f - goldSeam);
        float shardVar = 0.90f + 0.18f * procHash3(bestID + float3(23.1f, 11.7f, 3.9f));
        float glazeSpeckle = 0.94f + 0.12f * procNoise3(p * 10.0f);
        float3 ceramicCol = saturate(baseColor * shardVar * glazeSpeckle);
        float3 kintsugiGold = float3(1.0f, 0.80f, 0.24f) * (0.94f + 0.14f * procNoise3(p * 14.0f));
        baseColor = mix(ceramicCol, kintsugiGold, saturate(goldSeam + goldRim * 0.35f));
        roughness = clamp(mix(min(roughness, 0.16f), 0.06f, goldSeam), 0.03f, 0.72f);
    } else if (patternCode == 32u) {
        // V6.6 32nd Built-In 3D Shader (3rd Self-Illuminated Shader!): Ancient Carved Stone with Glowing Arcane Runic Sigils!
        float2 uvR = float2(p.x + p.z * 0.7071f, p.y * 1.15f) * 2.8f;
        float2 cell = floor(uvR);
        float2 f = fract(uvR) - 0.5f;
        float h = procHash3(float3(cell.x, cell.y, 83.7f));
        float h2 = procHash3(float3(cell.x + 13.1f, cell.y - 7.3f, 29.9f));
        // Geometric vertical staff + angled runic twigs + bounding ring arc
        float dStaff = abs(f.x);
        float dDiag1 = abs((f.x - 0.04f) - (f.y - 0.12f) * ((h > 0.5f) ? 1.1f : -1.1f)) * 0.7071f;
        float dDiag2 = abs((f.x + 0.06f) + (f.y + 0.14f) * ((h2 > 0.5f) ? 0.95f : -0.95f)) * 0.7071f;
        float dRing  = abs(length(f) - 0.34f);
        float inGlyph = step(abs(f.x), 0.32f) * step(abs(f.y), 0.38f);
        float dRune = min(min(dStaff, (h > 0.35f) ? dDiag1 : 1.0f), (h2 > 0.30f) ? dDiag2 : dRing);
        float glyphMask = (1.0f - smoothstep(0.025f, 0.068f, dRune)) * inGlyph;
        float borderBand = (1.0f - smoothstep(0.02f, 0.055f, abs(abs(f.y) - 0.45f)));
        float glow = saturate(max(glyphMask, borderBand * 0.65f));
        float3 stoneCol = baseColor * (0.28f + 0.24f * procFBM3(p * 4.5f));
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
        float clayID = procHash3(float3(cell.x, cell.y, 19.7f));
        float kilnShade = 0.80f + 0.36f * clayID;
        float sunDust = 0.92f + 0.16f * procNoise3(p * 8.5f);
        float3 bakedClay = saturate(baseColor * kilnShade * sunDust * (0.68f + 0.38f * arch) * (0.72f + 0.28f * overlapLip));
        float groove = smoothstep(0.06f, 0.18f, arch) * overlapLip;
        baseColor = mix(baseColor * 0.26f, bakedClay, groove);
        roughness = clamp(mix(0.92f, max(roughness, 0.58f) + (clayID - 0.5f) * 0.14f, groove), 0.40f, 0.96f);
    } else if (patternCode == 34u) {
        // V6.7 34th Built-In 3D Shader (4th Self-Illuminated Shader!): Bioluminescent Labyrinth Brain-Coral Reef!
        float3 w = p * 2.8f + float3(procFBM3(p * 1.9f) * 1.85f);
        float wave = sin(w.x * 3.6f + cos(w.y * 3.2f + sin(w.z * 3.4f)));
        float ridge = smoothstep(-0.25f, 0.45f, wave);
        float grooveGlow = 1.0f - smoothstep(0.0f, 0.38f, abs(wave));
        float huePick = procNoise3(p * 1.6f);
        float3 coralBody = mix(baseColor * 0.45f, baseColor * 1.18f, ridge);
        float3 bioGlow = mix(float3(0.08f, 0.95f, 0.78f), float3(0.98f, 0.22f, 0.72f), huePick);
        baseColor = saturate(mix(coralBody, bioGlow, grooveGlow * 0.85f));
        roughness = clamp(mix(0.76f, 0.24f, grooveGlow), 0.18f, 0.92f);
        return bioGlow * (grooveGlow * 3.8f);
    } else if (patternCode == 35u) {
        // V6.8 35th Built-In 3D Shader: Burnished Venetian Marmorino Lime Plaster (Troweled Clouds & Satin Sheen)!
        float t1 = procFBM3(p * 1.45f);
        float t2 = procFBM3(p * 3.2f + float3(t1 * 1.6f, -t1 * 1.2f, t1 * 0.9f));
        float trowel = smoothstep(0.28f, 0.74f, t1 * 0.60f + t2 * 0.40f);
        float burnish = smoothstep(0.55f, 0.85f, t2);
        float3 warmLime = baseColor * (0.86f + 0.24f * trowel);
        float3 mineralVeil = mix(warmLime, baseColor * 1.16f + float3(0.03f, 0.025f, 0.02f), burnish * 0.55f);
        baseColor = saturate(mineralVeil);
        roughness = clamp(mix(max(roughness, 0.44f), 0.14f, burnish), 0.10f, 0.82f);
    } else if (patternCode == 36u) {
        // V6.8 36th Built-In 3D Shader: Precious Australian Black Fire-Opal Gemstone Flash!
        float2 uvO = float2(p.x + p.y * 0.57735f, p.z + p.y * 0.57735f) * 4.8f + float2(procNoise3(p * 2.2f) * 0.45f);
        float2 cell = floor(uvO);
        float2 f = fract(uvO) - 0.5f;
        float id = procHash3(float3(cell.x, cell.y, 91.3f));
        float id2 = procHash3(float3(cell.x + 17.1f, cell.y - 11.7f, 43.1f));
        float fleck = smoothstep(0.46f, 0.12f, length(f)) * step(0.48f, id);
        float phase = id * 6.283185f + id2 * 3.14159f + dot(p, float3(1.8f, 2.2f, 1.5f));
        float3 fireFlash = 0.55f + 0.45f * cos(phase + float3(0.0f, 2.0944f, 4.1888f));
        float3 deepOpal = baseColor * (0.18f + 0.22f * procFBM3(p * 3.5f)) + float3(0.01f, 0.03f, 0.08f);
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
        float leatherPores = 0.92f + 0.16f * procNoise3(p * 22.0f);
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
        float along = (p.x + p.z * 0.7071f) * 0.72f + procHash3(float3(plankRow, 13.7f, 5.1f)) * 3.5f;
        float colIdx = floor(along);
        float colFrac = fract(along);
        float grooveY = smoothstep(0.025f, 0.085f, min(rowFrac, 1.0f - rowFrac));
        float grooveX = smoothstep(0.008f, 0.032f, min(colFrac, 1.0f - colFrac));
        float plankMask = grooveY * grooveX;
        float boardTone = 0.74f + 0.44f * procHash3(float3(plankRow, colIdx, 29.3f));
        float warp = procNoise3(p * float3(1.2f, 5.0f, 5.0f));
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
        float cellR = procHash3(float3(cell.x, cell.y, 47.3f));
        float3 turquoiseBg = mix(baseColor, float3(0.04f, 0.48f, 0.56f), 0.65f);
        float3 lotusEnamel = (r < innerR) ? float3(0.95f, 0.70f, 0.18f) : ((cellR > 0.5f) ? float3(0.84f, 0.16f, 0.24f) : float3(0.14f, 0.28f, 0.78f));
        float3 enamel = mix(turquoiseBg, lotusEnamel, 1.0f - smoothstep(petalR - 0.02f, petalR + 0.02f, r));
        float3 goldFillet = float3(1.0f, 0.82f, 0.28f);
        baseColor = saturate(mix(enamel * (0.90f + 0.16f * procNoise3(p * 8.0f)), goldFillet, goldWire));
        roughness = clamp(mix(0.08f, 0.12f, goldWire), 0.04f, 0.36f);
    } else if (patternCode == 40u) {
        // V7.0 40TH BUILT-IN 3D SHADER MILESTONE (5th Self-Illuminated Shader!): Celestial Lapis-Lazuli Vault & Glowing Golden Star Constellations!
        float3 q = p * 5.2f;
        float3 cell = floor(q);
        float3 f = fract(q) - 0.5f;
        float starSeed = procHash3(cell + float3(13.7f, 41.3f, 7.9f));
        float starGlow = 0.0f;
        if (starSeed > 0.86f) {
            float3 off = float3(procHash3(cell + float3(2.1f, 9.3f, 5.7f)), procHash3(cell + float3(8.3f, 3.1f, 11.9f)), procHash3(cell + float3(4.9f, 17.3f, 1.7f))) - 0.5f;
            float d = length(f - off * 0.55f);
            starGlow = exp(-d * d * 52.0f) * smoothstep(0.86f, 0.99f, starSeed);
        }
        float nebula = smoothstep(0.42f, 0.82f, procFBM3(p * 1.8f));
        float goldFleck = smoothstep(0.76f, 0.90f, procNoise3(p * 16.0f));
        float3 lapisBase = mix(baseColor * 0.25f + float3(0.01f, 0.03f, 0.14f), float3(0.08f, 0.16f, 0.46f), nebula);
        float3 pyriteGold = float3(0.98f, 0.80f, 0.28f);
        float3 starColor = mix(float3(0.72f, 0.88f, 1.0f), float3(1.0f, 0.84f, 0.34f), procHash3(cell + float3(53.1f, 19.7f, 3.3f)));
        baseColor = saturate(mix(lapisBase, pyriteGold, goldFleck * 0.65f) + starColor * starGlow);
        roughness = clamp(0.06f + (1.0f - nebula) * 0.10f, 0.03f, 0.32f);
        return starColor * (starGlow * 5.5f) + float3(0.18f, 0.32f, 0.85f) * (nebula * 0.25f);
    } else if (patternCode == 41u) {
        // V7.1 41st Built-In 3D Shader: Aged Verdigris Patinated Copper & Oxidized Statue-of-Liberty Bronze!
        float f1 = procFBM3(p * 1.45f);
        float drip = procFBM3(float3(p.x * 2.8f, p.y * 0.72f + f1 * 0.8f, p.z * 2.8f));
        float patinaMask = smoothstep(0.32f, 0.68f, f1 * 0.58f + drip * 0.42f);
        float fineOxide = procNoise3(p * 8.5f);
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
        float rings = 0.5f + 0.5f * cos(rv * 37.6991f); // 6 crisp concentric golden wave arcs per fan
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
        float warp = procFBM3(p * 1.35f) * 0.55f;
        float strata = sin((p.y * 6.5f + p.x * 0.45f) + warp * 4.2f);
        float bandT = smoothstep(-0.85f, 0.85f, strata);
        float fineSed = procNoise3(p * float3(3.0f, 18.0f, 3.0f));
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
        float2 w1 = float2(sin(uvC.y * 2.3f + procNoise3(p * 1.4f) * 2.2f), cos(uvC.x * 2.1f - procNoise3(p * 1.6f) * 2.0f));
        float2 q = uvC + w1 * 0.32f;
        float2 cellBase = floor(q);
        float2 f = fract(q);
        float d1 = 8.0f, d2 = 8.0f;
        for (int dx = -1; dx <= 1; ++dx) {
            for (int dy = -1; dy <= 1; ++dy) {
                float2 nb = float2(float(dx), float(dy));
                float2 id = cellBase + nb;
                float2 rnd = float2(procHash3(float3(id.x, id.y, 17.3f)), procHash3(float3(id.x, id.y, 43.9f)));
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
        float litSeed = procHash3(float3(cell.x, cell.y, 83.7f));
        float hueSeed = procHash3(float3(cell.x * 1.7f, cell.y * 2.3f, 19.1f));
        float isLit = smoothstep(0.46f, 0.56f, litSeed) * glassMask;
        float rainStreak = smoothstep(0.72f, 0.94f, procNoise3(float3(p.x * 18.0f, p.y * 2.2f, p.z * 18.0f)));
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
        float tileTone = 0.82f + 0.30f * procHash3(float3(cellId.x, cellId.y, 41.3f));
        float brush = 0.90f + 0.18f * procNoise3(p * float3(2.0f, 36.0f, 36.0f));
        float3 titanium = saturate(baseColor * tileTone * brush);
        baseColor = mix(baseColor * 0.20f, titanium, panelMask);
        roughness = clamp(mix(0.68f, max(roughness, 0.16f) + (1.0f - tileTone) * 0.10f, panelMask), 0.10f, 0.82f);
    } else if (patternCode == 47u) {
        // V7.4 47th Built-In 3D Shader: Hand-Blown Venetian Murano Glass Swirl Ribbons & 24k Gold Aventurine!
        float3 q = p * 2.1f;
        float w1 = procFBM3(q * 0.9f);
        float w2 = procFBM3(q * 1.4f + float3(w1 * 1.8f, -w1 * 1.3f, w1 * 1.1f));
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
        float plaster = procFBM3(p * 1.8f);
        float fineLime = procNoise3(p * 10.5f);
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
        float whiplash = sin(ang * 4.0f + r * 12.0f + procNoise3(p * 2.0f) * 2.4f);
        float vine = 1.0f - smoothstep(0.08f, 0.24f, abs(whiplash) * r);
        float halo = 1.0f - smoothstep(0.02f, 0.055f, abs(r - 0.42f));
        float goldMask = saturate(max(vine * 0.88f, halo));
        float jewelSeed = procHash3(float3(cell.x, cell.y, 67.1f));
        float3 jewelBg = (jewelSeed > 0.5f) ? mix(baseColor, float3(0.04f, 0.24f, 0.36f), 0.60f) : mix(baseColor, float3(0.08f, 0.34f, 0.26f), 0.60f);
        float3 goldLeaf = float3(1.0f, 0.80f, 0.26f);
        baseColor = saturate(mix(jewelBg, goldLeaf, goldMask));
        roughness = clamp(mix(0.32f, 0.12f, goldMask), 0.06f, 0.55f);
    } else if (patternCode == 50u) {
        // V7.5 50TH BUILT-IN 3D METAL SHADER MILESTONE (8th Self-Illuminated Shader!): Quantum Aurora Plasma Core!
        float3 q = p * 2.2f;
        float w1 = procFBM3(q * 0.85f);
        float w2 = procFBM3(q * 1.45f + float3(w1 * 2.2f, -w1 * 1.8f, w1 * 1.4f));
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
                float2 rnd = float2(procHash3(float3(id.x, id.y, 13.7f)), procHash3(float3(id.x, id.y, 57.1f)));
                float d = length(nb + 0.16f + 0.68f * rnd - f);
                if (d < d1) { d2 = d1; d1 = d; bestId = id; } else if (d < d2) { d2 = d; }
            }
        }
        float seam = smoothstep(0.022f, 0.082f, d2 - d1);
        float stoneTone = 0.74f + 0.42f * procHash3(float3(bestId.x, bestId.y, 91.3f));
        float graniteSpeck = 0.86f + 0.24f * procNoise3(p * 11.5f);
        float moss = smoothstep(0.58f, 0.86f, procNoise3(p * 2.6f)) * (1.0f - seam * 0.75f);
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
        float seed = procHash3(float3(cell.x, cell.y, 37.9f));
        float2 gc = abs(f - 0.5f);
        float ankhV = (1.0f - smoothstep(0.04f, 0.08f, gc.x)) * (1.0f - smoothstep(0.28f, 0.34f, gc.y));
        float ankhH = (1.0f - smoothstep(0.04f, 0.08f, abs(f.y - 0.58f))) * (1.0f - smoothstep(0.20f, 0.26f, gc.x));
        float cartRing = 1.0f - smoothstep(0.035f, 0.075f, abs(length(float2(gc.x * 1.45f, gc.y)) - 0.24f));
        float glyph = (seed < 0.35f) ? max(ankhV, ankhH) : ((seed < 0.70f) ? cartRing : max(cartRing * 0.8f, ankhV));
        float carve = saturate(max(max(registerBand, colDiv * 0.7f), glyph));
        float grain = 0.88f + 0.22f * procNoise3(p * 11.0f);
        float3 lime = saturate(baseColor * grain);
        float3 incised = saturate(baseColor * float3(0.46f, 0.36f, 0.24f));
        baseColor = mix(lime, incised, carve * 0.72f);
        roughness = clamp(0.74f + carve * 0.16f, 0.54f, 0.94f);
    } else if (patternCode == 54u) {
        // V7.7 54th Built-In 3D Shader: Wind-Sculpted Sahara Erg Desert Sand Ripples & Quartz Micro-Sparkle!
        float drift = procFBM3(p * 0.75f) * 1.8f;
        float r1 = 0.5f + 0.5f * sin((p.x * 5.2f + p.z * 2.8f) + drift * 2.4f);
        float r2 = 0.5f + 0.5f * sin((p.x * 11.5f + p.z * 6.2f) + drift * 3.1f);
        float crest = pow(r1, 1.8f) * 0.72f + r2 * 0.28f;
        float sparkle = smoothstep(0.86f, 0.97f, procNoise3(p * 32.0f));
        float3 sunSand = saturate(baseColor * 1.16f + float3(0.10f, 0.05f, 0.01f));
        float3 troughSand = saturate(baseColor * 0.68f);
        baseColor = saturate(mix(troughSand, sunSand, crest) + float3(0.95f, 0.86f, 0.66f) * sparkle * 0.35f);
        roughness = clamp(mix(0.84f, 0.62f, crest) - sparkle * 0.42f, 0.18f, 0.94f);
    } else if (patternCode == 55u) {
        // V7.8 55th Built-In 3D Shader: Kyoto Spring Sakura Cherry Blossom Petals & Blush Canopy!
        float2 uvP = float2((p.x + p.y * 0.57735f) * 4.2f, (p.z + p.y * 0.57735f) * 4.2f);
        float2 cell = floor(uvP);
        float2 f = fract(uvP) - 0.5f;
        float seed = procHash3(float3(cell.x, cell.y, 29.7f));
        float ang = atan2(f.y, f.x) + seed * 6.28318f;
        float r = length(f);
        float petalR = 0.26f + 0.12f * cos(ang * 5.0f);
        float blossom = 1.0f - smoothstep(petalR - 0.04f, petalR + 0.04f, r);
        float stamen = 1.0f - smoothstep(0.05f, 0.11f, r);
        float softVar = procNoise3(p * 3.8f);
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
        float washiFiber = 0.90f + 0.16f * procNoise3(p * 14.0f);
        float lanternGrad = 0.72f + 0.36f * exp(-pow(fract(p.y * 0.5f) - 0.5f, 2.0f) * 6.0f);
        float3 darkCedar = float3(0.11f, 0.06f, 0.03f);
        float3 warmWashi = mix(float3(1.0f, 0.86f, 0.58f), baseColor, 0.25f) * washiFiber;
        baseColor = saturate(mix(darkCedar, warmWashi, paperMask));
        roughness = clamp(mix(0.62f, 0.46f, paperMask), 0.28f, 0.85f);
        return float3(1.0f, 0.76f, 0.34f) * (paperMask * lanternGrad * 2.6f);
    } else if (patternCode == 57u) {
        // V7.9 57th Built-In 3D Shader: Alpine Fresh Powder Snow with Glacial Blue Shadows & Crystalline Glint Sparkles!
        float drift = procFBM3(p * 1.15f);
        float windWave = 0.5f + 0.5f * sin(p.x * 2.8f + p.z * 1.9f + drift * 3.0f);
        float powder = procNoise3(p * 11.5f);
        float sparkleA = smoothstep(0.84f, 0.96f, procNoise3(p * 34.0f));
        float sparkleB = step(0.935f, procHash3(floor(p * 42.0f)));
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
        float beamDiag = (1.0f - smoothstep(0.042f, 0.068f, dDiag)) * step(0.18f, procHash3(float3(cell.x, cell.y, 19.3f)));
        float timber = saturate(max(max(beamH, beamV), beamDiag));
        float woodGrain = 0.82f + 0.28f * procNoise3(p * float3(16.0f, 3.5f, 16.0f));
        float trowel = 0.90f + 0.16f * procFBM3(p * 4.2f);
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
        float3 w = float3(procFBM3(p * 1.4f), procFBM3(p * 1.4f + float3(5.2f, 1.3f, 3.7f)), procFBM3(p * 1.4f + float3(2.1f, 8.4f, 6.1f)));
        float swirl = procFBM3(p * 2.1f + w * 2.2f);
        float coreBand = smoothstep(0.32f, 0.78f, swirl);
        float plasmaVein = pow(saturate(1.0f - abs(sin((p.x * 2.8f + p.y * 2.2f + p.z * 2.5f) + w.x * 6.5f))), 4.5f);
        float starA = step(0.945f, procHash3(floor(p * 26.0f)));
        float starB = smoothstep(0.86f, 0.97f, procNoise3(p * 22.0f));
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
        float colSeed = procHash3(float3(cellID.x, cellID.y, 17.3f));
        float stepBand = 1.0f - smoothstep(0.03f, 0.08f, min(fract(p.y * 1.4f + colSeed * 3.0f), 1.0f - fract(p.y * 1.4f + colSeed * 3.0f)));
        float fracture = saturate(max(joint, stepBand * 0.72f));
        float basaltGrain = 0.80f + 0.34f * procFBM3(p * 5.2f);
        float mossPatch = smoothstep(0.68f, 0.86f, procNoise3(p * 2.1f + float3(colSeed * 4.0f)));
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
        float leafTone = procHash3(float3(cell.x, cell.y, 41.7f));
        float crackle = smoothstep(0.76f, 0.92f, procFBM3(p * 9.5f));
        float burnish = 0.90f + 0.18f * procNoise3(p * float3(18.0f, 4.0f, 18.0f));
        float3 goldA = float3(1.0f, 0.83f, 0.32f);
        float3 goldB = float3(0.95f, 0.72f, 0.22f);
        float3 leafCol = mix(goldA, goldB, leafTone) * burnish;
        float3 boleRed = float3(0.46f, 0.12f, 0.07f);
        baseColor = saturate(mix(leafCol, boleRed, crackle * 0.38f + seam * 0.24f));
        roughness = clamp(0.14f + leafTone * 0.10f + crackle * 0.28f + seam * 0.14f, 0.08f, 0.65f);
    } else if (patternCode == 63u) {
        // V8.3 63rd Built-In 3D Shader (11th Self-Illuminated 3D Shader!): Enchanted Bioluminescent Mycelium Vein Network!
        float3 w = float3(procFBM3(p * 1.9f), procFBM3(p * 1.9f + float3(4.3f, 7.1f, 2.9f)), procFBM3(p * 1.9f + float3(8.7f, 1.6f, 5.4f)));
        float3 pw = p * 2.6f + w * 1.85f;
        float veinA = pow(saturate(1.0f - abs(sin(pw.x * 2.4f + cos(pw.z * 2.1f) * 1.4f + pw.y * 1.6f))), 7.0f);
        float veinB = pow(saturate(1.0f - abs(sin(pw.z * 2.8f - cos(pw.x * 1.9f) * 1.5f + pw.y * 2.2f))), 7.5f);
        float web = saturate(max(veinA, veinB * 0.90f));
        float sporeNode = pow(saturate(veinA * veinB * 3.8f), 1.6f);
        float mossTex = 0.75f + 0.35f * procFBM3(p * 7.5f);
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
        float3 warp = float3(procFBM3(p * 1.4f), procFBM3(p * 1.4f + float3(3.1f, 6.4f, 1.8f)), procFBM3(p * 1.4f + float3(7.2f, 2.3f, 5.9f)));
        float3 q = p * 2.2f + warp * 1.15f;
        float striation = pow(saturate(1.0f - abs(sin(q.x * 2.6f + q.y * 1.4f - q.z * 2.1f))), 5.5f);
        float crevasse = smoothstep(0.62f, 0.90f, procFBM3(p * 3.8f + warp * 0.7f));
        float frostMask = smoothstep(0.58f, 0.86f, procNoise3(p * 5.2f + float3(0.0f, 1.8f, 0.0f)));
        float sparkle = step(0.955f, procHash3(floor(p * 38.0f)));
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
        float hammer = 0.90f + 0.14f * procNoise3(p * 16.0f);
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
        float warp = procFBM3(p * 2.2f);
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
        float forgeScale = 0.82f + 0.28f * procFBM3(p * 11.0f);
        float3 darkIron = float3(0.07f, 0.08f, 0.095f) * forgeScale;
        float3 burnishedRidge = float3(0.32f, 0.35f, 0.39f) * forgeScale;
        baseColor = saturate(mix(darkIron, burnishedRidge, relief * 0.75f));
        roughness = clamp(mix(0.62f, 0.28f, relief), 0.18f, 0.78f);
    }
    return float3(0.0f);
}

// V3.9 / V4.3 Analytical 3D Procedural Micro-Bump Height & Normal Perturbation
static inline float procPatternHeight(uint patternCode, float3 p) {
    if (patternCode == 1u) {
        float n = procNoise3(p * 1.15f);
        float v = pow(1.0f - abs(sin((p.x * 1.85f + p.y * 0.85f + p.z * 1.35f) + n * 4.5f)), 5.0f);
        return -0.35f * v + 0.18f * procNoise3(p * 4.2f);
    } else if (patternCode == 2u) {
        float warp = procNoise3(p * float3(0.65f, 1.5f, 1.5f));
        float rFrac = fract(length(p.yz + float2(warp * 0.45f, 0.0f)) * 4.0f + warp * 2.2f);
        float grain = smoothstep(0.0f, 0.22f, rFrac) * (1.0f - smoothstep(0.72f, 1.0f, rFrac));
        float fiber = procNoise3(p * float3(1.8f, 18.0f, 18.0f));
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
        return procNoise3(p * float3(0.7f, 24.0f, 24.0f)) * 0.65f
             + procNoise3(p * float3(2.1f, 52.0f, 52.0f) + float3(3.1f, 7.4f, 1.9f)) * 0.35f;
    } else if (patternCode == 5u) {
        return 0.45f * procNoise3(p * 6.5f) + 0.25f * procNoise3(p * 13.0f);
    } else if (patternCode == 6u) {
        float courseY = p.y * 2.2f;
        float row = floor(courseY);
        float rowFrac = fract(courseY);
        float horiz = (p.x + p.z) * 1.05f + fmod(abs(row), 2.0f) * 0.5f;
        float colFrac = fract(horiz);
        float mY = smoothstep(0.025f, 0.095f, min(rowFrac, 1.0f - rowFrac));
        float mX = smoothstep(0.018f, 0.075f, min(colFrac, 1.0f - colFrac));
        return (mY * mX) * (0.78f + 0.22f * procNoise3(p * 5.2f));
    } else if (patternCode == 7u) {
        float2 uvW = float2(p.x + p.y * 0.5f, p.z + p.y * 0.5f) * 4.5f;
        float2 cell = floor(uvW);
        float2 f = fract(uvW);
        bool isWarp = (fmod(abs(cell.x + cell.y), 4.0f) < 2.0f);
        return isWarp ? sin(f.x * 3.14159265f) : (sin(f.y * 3.14159265f) * 0.85f);
    } else if (patternCode == 8u) {
        // Multi-octave capillary wave heightfield for shimmering broken sunset/sky reflections
        float n = procNoise3(p * 1.15f);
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
                float2 rnd = float2(procHash3(float3(id.x, id.y, 1.1f)), procHash3(float3(id.x, id.y, 7.3f)));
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
                float2 rnd = float2(procHash3(float3(id.x, id.y, 2.3f)), procHash3(float3(id.x, id.y, 6.7f)));
                float d = length(nb + 0.16f + 0.68f * rnd - f);
                if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
            }
        }
        float lead = 1.0f - smoothstep(0.055f, 0.115f, d2 - d1);
        float glassRipple = 0.18f * procNoise3(p * 6.0f);
        return lead * 0.85f + glassRipple;
    } else if (patternCode == 12u) {
        float3 q = p * float3(2.8f, 6.2f, 6.2f);
        float w1 = procNoise3(q * 0.65f);
        float folds = sin((q.x * 1.4f + q.y * 2.6f + q.z * 2.1f) + w1 * 7.5f);
        return smoothstep(-0.25f, 0.35f, folds);
    } else if (patternCode == 13u) {
        float2 uvC = float2(p.x + p.y * 0.7071f, p.z + p.y * 0.7071f) * 3.2f;
        float2 cell = floor(uvC);
        float2 f = fract(uvC);
        float h = procHash3(float3(cell.x, cell.y, 19.3f));
        float h2 = procHash3(float3(cell.x + 7.1f, cell.y - 3.3f, 5.7f));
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
                float2 rnd = float2(procHash3(float3(id.x, id.y, 3.1f)), procHash3(float3(id.x, id.y, 8.9f)));
                float d = length(nb + 0.18f + 0.64f * rnd - f);
                if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
            }
        }
        return smoothstep(0.015f, 0.11f, d2 - d1) * (0.72f + 0.28f * procNoise3(p * 4.5f));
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
                float2 rnd = float2(procHash3(float3(id.x, id.y, 5.3f)), procHash3(float3(id.x, id.y, 19.4f)));
                float d = length(nb + 0.22f + 0.56f * rnd - f);
                if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
            }
        }
        return smoothstep(0.045f, 0.16f, d2 - d1) * (0.78f + 0.22f * procNoise3(p * 8.0f));
    } else if (patternCode == 20u) {
        float2 uvZ = float2(p.x + p.y * 0.5f, p.z + p.y * 0.5f) * 2.6f;
        float2 cell = floor(uvZ);
        float2 f = fract(uvZ) - 0.5f;
        float2 af = abs(f);
        float2 rf = abs(float2(f.x + f.y, f.x - f.y) * 0.70710678f);
        float dStar = min(max(af.x, af.y), max(rf.x, rf.y));
        float tilt = (procHash3(float3(cell.x, cell.y, 11.1f)) - 0.5f) * f.x * 0.35f;
        return smoothstep(0.015f, 0.045f, abs(dStar - 0.34f)) * (0.85f + tilt);
    } else if (patternCode == 21u) {
        // V7.1 3x-Faster 9-Cell Tri-Projected Volcanic Basalt Fissure Bump!
        float w = procNoise3(p * 1.1f) * 0.55f;
        float2 q = float2(p.x + p.y * 0.57735f, p.z + p.y * 0.57735f) * 1.65f + float2(w);
        float2 cellBase = floor(q);
        float2 f = fract(q);
        float d1 = 8.0f, d2 = 8.0f;
        for (int dx = -1; dx <= 1; ++dx) {
            for (int dy = -1; dy <= 1; ++dy) {
                float2 nb = float2(float(dx), float(dy));
                float2 id = cellBase + nb;
                float2 rnd = float2(procHash3(float3(id.x, id.y, 4.3f)), procHash3(float3(id.x, id.y, 7.1f)));
                float d = length(nb + 0.16f + 0.68f * rnd - f);
                if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
            }
        }
        return smoothstep(0.02f, 0.16f, d2 - d1) * (0.68f + 0.32f * procNoise3(p * 6.5f));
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
        float h = procHash3(float3(cell.x, cell.y, 61.3f));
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
        float tilt = (procHash3(float3(cell.x, cell.y, upperTri ? 31.7f : 73.1f)) - 0.5f);
        float edgeD = min(min(f.x, f.y), abs(1.0f - f.x - f.y));
        return smoothstep(0.02f, 0.09f, edgeD) * (0.75f + tilt * (f.x - f.y));
    } else if (patternCode == 26u) {
        // V7.1 3x-Faster 9-Cell Tri-Projected Cracked Earth Regolith Bump!
        float w = procNoise3(p * 1.4f) * 0.42f;
        float2 q = float2(p.x + p.y * 0.57735f, p.z + p.y * 0.57735f) * 1.85f + float2(w);
        float2 cellBase = floor(q);
        float2 f = fract(q);
        float d1 = 8.0f, d2 = 8.0f;
        for (int dx = -1; dx <= 1; ++dx) {
            for (int dy = -1; dy <= 1; ++dy) {
                float2 nb = float2(float(dx), float(dy));
                float2 id = cellBase + nb;
                float2 rnd = float2(procHash3(float3(id.x, id.y, 3.1f)), procHash3(float3(id.x, id.y, 8.7f)));
                float d = length(nb + 0.18f + 0.64f * rnd - f);
                if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
            }
        }
        float crackDist = d2 - d1;
        float plate = smoothstep(0.025f, 0.13f, crackDist);
        float ripple = 0.15f * sin(p.x * 11.0f + p.z * 6.5f);
        return plate * (0.82f + 0.18f * procNoise3(p * 6.5f) + ripple);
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
        float macro = procNoise3(p * 1.65f);
        float tufts = procNoise3(p * 9.5f + float3(macro * 1.2f));
        return smoothstep(0.32f, 0.68f, macro) * 0.60f + tufts * 0.40f;
    } else if (patternCode == 29u) {
        float2 uvC = float2(p.x + p.z * 0.7071f, p.y + p.z * 0.7071f) * 3.0f;
        float2 cell = floor(uvC);
        float2 f = fract(uvC) - 0.5f;
        float2 q1 = (fmod(abs(cell.x + cell.y), 2.0f) < 0.5f) ? f : float2(-f.x, f.y);
        float dStrand = min(abs(length(q1 - float2(0.5f, 0.5f)) - 0.5f), abs(length(q1 + float2(0.5f, 0.5f)) - 0.5f));
        return smoothstep(0.17f, 0.04f, dStrand);
    } else if (patternCode == 30u) {
        float w1 = procNoise3(p * 1.8f);
        return 0.5f + 0.5f * sin(w1 * 6.0f + p.x * 2.2f + p.y * 2.6f);
    } else if (patternCode == 31u) {
        // V7.1 3x-Faster 9-Cell Tri-Projected Kintsugi Gold Seam Bump!
        float w = procNoise3(p * 1.3f) * 0.40f;
        float2 q = float2(p.x + p.y * 0.57735f, p.z + p.y * 0.57735f) * 1.95f + float2(w);
        float2 cellBase = floor(q);
        float2 f = fract(q);
        float d1 = 8.0f, d2 = 8.0f;
        for (int dx = -1; dx <= 1; ++dx) {
            for (int dy = -1; dy <= 1; ++dy) {
                float2 nb = float2(float(dx), float(dy));
                float2 id = cellBase + nb;
                float2 rnd = float2(procHash3(float3(id.x, id.y, 2.9f)), procHash3(float3(id.x, id.y, 6.3f)));
                float d = length(nb + 0.16f + 0.68f * rnd - f);
                if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
            }
        }
        return (1.0f - smoothstep(0.018f, 0.072f, d2 - d1)) * 0.70f + 0.12f * procNoise3(p * 8.0f);
    } else if (patternCode == 32u) {
        float2 uvR = float2(p.x + p.z * 0.7071f, p.y * 1.15f) * 2.8f;
        float2 f = fract(uvR) - 0.5f;
        float dRune = min(abs(f.x), abs(abs(f.y) - 0.45f));
        return smoothstep(0.025f, 0.075f, dRune) * (0.75f + 0.25f * procNoise3(p * 6.0f));
    } else if (patternCode == 33u) {
        float2 uvT = float2((p.x + p.z * 0.7071f) * 3.8f, (p.y + p.z * 0.7071f) * 2.4f);
        float2 f = fract(uvT);
        return sin(f.x * 3.14159265f) * smoothstep(0.0f, 0.16f, f.y);
    } else if (patternCode == 34u) {
        float3 w = p * 2.8f + float3(procNoise3(p * 1.9f) * 1.65f);
        return 0.5f + 0.5f * sin(w.x * 3.6f + cos(w.y * 3.2f + sin(w.z * 3.4f)));
    } else if (patternCode == 35u) {
        return procNoise3(p * 2.4f) * 0.65f + procNoise3(p * 6.5f) * 0.35f;
    } else if (patternCode == 36u) {
        return procNoise3(p * 5.2f) * 0.5f;
    } else if (patternCode == 37u) {
        float2 uvQ = float2(p.x + p.z * 0.7071f, p.y + p.z * 0.7071f) * 3.8f;
        float2 rotQ = float2(uvQ.x + uvQ.y, uvQ.x - uvQ.y) * 0.70710678f;
        float2 af = abs(fract(rotQ) - 0.5f);
        return sin((0.5f - af.x) * 3.14159265f) * sin((0.5f - af.y) * 3.14159265f);
    } else if (patternCode == 38u) {
        float rowFrac = fract((p.y + p.z * 0.7071f) * 3.4f);
        float groove = smoothstep(0.025f, 0.095f, min(rowFrac, 1.0f - rowFrac));
        return groove * (0.78f + 0.22f * procNoise3(p * float3(1.5f, 14.0f, 14.0f)));
    } else if (patternCode == 39u) {
        float2 uvE = float2(p.x + p.z * 0.7071f, p.y + p.z * 0.7071f) * 3.0f;
        float2 f = fract(uvE) - 0.5f;
        float r = length(f);
        float ang = (f.x == 0.0f && f.y == 0.0f) ? 0.0f : atan2(f.y, f.x);
        float petalR = 0.30f + 0.11f * cos(ang * 6.0f);
        return 1.0f - smoothstep(0.018f, 0.048f, min(abs(r - petalR), abs(r - 0.13f)));
    } else if (patternCode == 40u) {
        return procNoise3(p * 4.5f) * 0.45f;
    } else if (patternCode == 41u) {
        return procFBM3(p * 2.2f) * 0.60f + procNoise3(p * 9.5f) * 0.40f;
    } else if (patternCode == 42u) {
        float2 uvS = float2((p.x + p.z * 0.7071f) * 2.6f, (p.y + p.z * 0.5f) * 4.8f);
        float row = floor(uvS.y);
        float2 f0 = float2(fract(uvS.x + fmod(abs(row), 2.0f) * 0.5f) - 0.5f, fract(uvS.y));
        float2 f1 = float2(fract(uvS.x + fmod(abs(row + 1.0f), 2.0f) * 0.5f) - 0.5f, fract(uvS.y) - 0.5f);
        float d1 = length(f1);
        float rv = (d1 < 0.50f && f1.y >= -0.02f) ? d1 : length(f0);
        return smoothstep(0.65f, 0.92f, 0.5f + 0.5f * cos(rv * 37.6991f));
    } else if (patternCode == 43u) {
        float warp = procNoise3(p * 1.4f) * 0.55f;
        float strata = 0.5f + 0.5f * sin(p.y * 6.5f + warp * 4.2f);
        return strata * 0.55f + procNoise3(p * 9.0f) * 0.45f;
    } else if (patternCode == 44u) {
        return 0.45f * sin(p.x * 3.1f + p.z * 2.4f) + 0.35f * sin(-p.x * 2.2f + p.z * 3.8f) + 0.20f * procNoise3(p * 5.0f);
    } else if (patternCode == 45u) {
        float2 f = fract(float2((p.x + p.z) * 2.6f, p.y * 3.4f));
        float pane = smoothstep(0.05f, 0.10f, min(f.x, 1.0f - f.x)) * smoothstep(0.08f, 0.14f, min(f.y, 1.0f - f.y));
        return (1.0f - pane) * 0.70f + procNoise3(float3(p.x * 18.0f, p.y * 2.2f, p.z * 18.0f)) * 0.30f;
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
        return 0.5f + 0.5f * sin(p.y * 6.0f + procNoise3(p * 2.2f) * 5.0f);
    } else if (patternCode == 48u) {
        return procFBM3(p * 2.0f) * 0.65f + procNoise3(p * 10.5f) * 0.35f;
    } else if (patternCode == 49u) {
        float2 f = fract(float2((p.x + p.z * 0.7071f) * 2.4f, (p.y + p.z * 0.5f) * 2.4f)) - 0.5f;
        float r = length(f);
        return 1.0f - smoothstep(0.06f, 0.22f, abs(sin(atan2(f.y, f.x) * 4.0f + r * 12.0f)) * r);
    } else if (patternCode == 50u) {
        return 0.5f + 0.5f * sin(length(p.xy) * 6.5f + procNoise3(p * 2.4f) * 5.0f);
    } else if (patternCode == 51u) {
        float2 q = float2(p.x + p.z * 0.7071f, p.y * 1.15f) * 2.2f;
        float2 cellBase = floor(q);
        float2 f = fract(q);
        float d1 = 8.0f, d2 = 8.0f;
        for (int dx = -1; dx <= 1; ++dx) {
            for (int dy = -1; dy <= 1; ++dy) {
                float2 nb = float2(float(dx), float(dy));
                float2 id = cellBase + nb;
                float2 rnd = float2(procHash3(float3(id.x, id.y, 13.7f)), procHash3(float3(id.x, id.y, 57.1f)));
                float d = length(nb + 0.16f + 0.68f * rnd - f);
                if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
            }
        }
        return smoothstep(0.022f, 0.088f, d2 - d1) * (0.76f + 0.24f * procNoise3(p * 9.0f));
    } else if (patternCode == 52u) {
        float2 uvT = float2((p.x + p.z * 0.7071f) * 3.4f, (p.y + p.z * 0.5f) * 3.4f);
        return 0.5f + 0.5f * sin(uvT.x * 28.0f) * sin(uvT.y * 28.0f);
    } else if (patternCode == 53u) {
        float2 f = fract(float2((p.x + p.z * 0.7071f) * 2.6f, p.y * 2.2f));
        float groove = smoothstep(0.03f, 0.07f, min(f.y, 1.0f - f.y));
        float2 gc = abs(f - 0.5f);
        float ring = smoothstep(0.035f, 0.075f, abs(length(float2(gc.x * 1.45f, gc.y)) - 0.24f));
        return groove * ring * (0.82f + 0.18f * procNoise3(p * 11.0f));
    } else if (patternCode == 54u) {
        float drift = procNoise3(p * 0.8f) * 1.8f;
        return 0.65f * sin(p.x * 5.2f + p.z * 2.8f + drift * 2.4f) + 0.35f * sin(p.x * 11.5f + p.z * 6.2f + drift * 3.1f);
    } else if (patternCode == 55u) {
        return procNoise3(p * 5.5f) * 0.65f + procNoise3(p * 14.0f) * 0.35f;
    } else if (patternCode == 56u) {
        float2 f = fract(float2((p.x + p.z) * 3.0f, p.y * 2.4f));
        float pane = smoothstep(0.045f, 0.085f, min(f.x, 1.0f - f.x)) * smoothstep(0.055f, 0.095f, min(f.y, 1.0f - f.y));
        return (1.0f - pane) * 0.85f + procNoise3(p * 14.0f) * 0.15f;
    } else if (patternCode == 57u) {
        float drift = procNoise3(p * 1.15f);
        return 0.52f * sin(p.x * 2.8f + p.z * 1.9f + drift * 3.0f) + 0.30f * drift + 0.18f * procNoise3(p * 14.0f);
    } else if (patternCode == 58u) {
        float2 uvT = float2((p.x + p.z) * 1.35f, p.y * 1.15f);
        float2 cell = floor(uvT);
        float2 f = fract(uvT);
        float beamH = 1.0f - smoothstep(0.065f, 0.095f, min(f.y, 1.0f - f.y));
        float beamV = 1.0f - smoothstep(0.058f, 0.088f, min(f.x, 1.0f - f.x));
        float diagSign = (fmod(abs(cell.x + cell.y), 2.0f) < 1.0f) ? 1.0f : -1.0f;
        float dDiag = abs((f.x - 0.5f) + diagSign * (f.y - 0.5f)) * 0.70710678f;
        float beamDiag = (1.0f - smoothstep(0.042f, 0.068f, dDiag)) * step(0.18f, procHash3(float3(cell.x, cell.y, 19.3f)));
        float timber = saturate(max(max(beamH, beamV), beamDiag));
        return timber * 0.84f + procNoise3(p * 6.5f) * 0.16f;
    } else if (patternCode == 59u) {
        float2 uvD = float2((p.x + p.z * 0.7071f) * 2.4f, (p.y + p.z * 0.5f) * 2.4f);
        float row = floor(uvD.y);
        float2 f = float2(fract(uvD.x + fmod(abs(row), 2.0f) * 0.5f), fract(uvD.y)) - 0.5f;
        float r = length(f);
        float ang = atan2(f.y, f.x);
        float petal = 0.22f + 0.14f * cos(ang * 4.0f) + 0.06f * cos(ang * 8.0f);
        return (1.0f - smoothstep(petal - 0.045f, petal + 0.035f, r)) * 0.80f + (0.5f + 0.5f * sin(uvD.x * 38.0f) * sin(uvD.y * 38.0f)) * 0.20f;
    } else if (patternCode == 60u) {
        return procFBM3(p * 2.2f) * 0.65f + procNoise3(p * 8.5f) * 0.35f;
    } else if (patternCode == 61u) {
        float2 uvH = float2(p.x, p.z) * 1.95f;
        float2 r = float2(1.0f, 1.7320508f);
        float2 h = r * 0.5f;
        float2 a = uvH - r * floor(uvH / r) - h;
        float2 b = (uvH - h) - r * floor((uvH - h) / r) - h;
        float2 gv = (dot(a, a) < dot(b, b)) ? a : b;
        float edgeD = 0.5f - max(dot(abs(gv), normalize(r)), abs(gv.x));
        return smoothstep(0.020f, 0.072f, edgeD) * (0.76f + 0.24f * procNoise3(p * 6.5f));
    } else if (patternCode == 62u) {
        float2 f = fract(float2((p.x + p.z * 0.7071f) * 2.8f, (p.y + p.z * 0.5f) * 2.8f));
        float seam = smoothstep(0.015f, 0.045f, min(min(f.x, 1.0f - f.x), min(f.y, 1.0f - f.y)));
        return seam * 0.72f + procNoise3(p * 12.0f) * 0.28f;
    } else if (patternCode == 63u) {
        float3 pw = p * 2.6f + procFBM3(p * 1.9f) * 1.85f;
        float vA = pow(saturate(1.0f - abs(sin(pw.x * 2.4f + cos(pw.z * 2.1f) * 1.4f + pw.y * 1.6f))), 7.0f);
        return vA * 0.65f + procNoise3(p * 8.0f) * 0.35f;
    } else if (patternCode == 64u) {
        float2 uvC = float2(p.x + p.y * 0.25f, p.z + p.y * 0.25f) * 1.35f;
        return 0.5f + 0.32f * sin(uvC.x * 120.0f) * sin(uvC.y * 120.0f) + 0.18f * procNoise3(p * 14.0f);
    } else if (patternCode == 65u) {
        float3 q = p * 2.2f + procFBM3(p * 1.4f) * 1.15f;
        float stri = pow(saturate(1.0f - abs(sin(q.x * 2.6f + q.y * 1.4f - q.z * 2.1f))), 5.5f);
        return stri * 0.55f + procFBM3(p * 4.5f) * 0.45f;
    } else if (patternCode == 66u) {
        float2 f = fract(float2(p.x + p.z * 0.5f, p.y + p.z * 0.5f) * 1.65f) - 0.5f;
        float rad = length(f) * 2.0f;
        float ring = (1.0f - smoothstep(0.03f, 0.09f, abs(rad - 0.36f))) + (1.0f - smoothstep(0.03f, 0.09f, abs(rad - 0.74f)));
        return saturate(ring) * 0.72f + procNoise3(p * 14.0f) * 0.28f;
    } else if (patternCode == 67u) {
        float radial = (p.x == 0.0f && p.z == 0.0f) ? 0.0f : atan2(p.z, p.x);
        float rib = pow(saturate(0.5f + 0.5f * cos(radial * 16.0f + procFBM3(p * 2.2f) * 2.4f)), 4.0f);
        return rib * 0.65f + procNoise3(p * 6.0f) * 0.35f;
    } else if (patternCode == 68u) {
        float2 f = fract(float2(p.x + p.z * 0.7071f, p.y + p.z * 0.35f) * 2.4f) - 0.5f;
        float sA = 1.0f - smoothstep(0.05f, 0.12f, abs(length(f - float2(0.18f, 0.14f)) - 0.22f));
        float sB = 1.0f - smoothstep(0.05f, 0.12f, abs(length(f + float2(0.18f, 0.14f)) - 0.22f));
        return max(sA, sB) * 0.74f + procFBM3(p * 11.0f) * 0.26f;
    }
    return 0.0f;
}

static inline float3 applyProceduralSurfaceBump(
    uint patternCode,
    float scale,
    float3 metricLocalPos,
    float4x4 modelMatrix,
    float3 N,
    float3 geomN
) {
    if (patternCode == 0u) {
        return N;
    }
    float s = clamp(scale, 0.05f, 100.0f);
    float3 p = metricLocalPos * s + float3(0.0017f, 0.0031f, 0.0023f);
    float eps = 0.008f;
    float h0 = procPatternHeight(patternCode, p);
    float3 gradLocal = float3(
        procPatternHeight(patternCode, p + float3(eps, 0.0f, 0.0f)) - h0,
        procPatternHeight(patternCode, p + float3(0.0f, eps, 0.0f)) - h0,
        procPatternHeight(patternCode, p + float3(0.0f, 0.0f, eps)) - h0
    ) / eps;
    float3 r0 = safeNormalize(modelMatrix[0].xyz, float3(1.0f, 0.0f, 0.0f));
    float3 r1 = safeNormalize(modelMatrix[1].xyz, float3(0.0f, 1.0f, 0.0f));
    float3 r2 = safeNormalize(modelMatrix[2].xyz, float3(0.0f, 0.0f, 1.0f));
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
    float3 bumped = safeNormalize(N - gradTangent * amp, N);
    return (dot(bumped, geomN) > 0.05f) ? bumped : N;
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

fragment float4 skybox_fragment(
    SkyboxVaryings in [[stage_in]],
    constant FrameUniforms& frame [[buffer(1)]],
    texture2d<float> hdriTex [[texture(6)]],
    sampler hdriSampler [[sampler(6)]]
) {
    float2 ndcUnjittered = in.ndc - frame.viewportParams.zw;
    float4 nearH = frame.invViewProjMatrix * float4(ndcUnjittered, 0.0f, 1.0f);
    float4 farH  = frame.invViewProjMatrix * float4(ndcUnjittered, 1.0f, 1.0f);
    float3 pNear = nearH.xyz / ((abs(nearH.w) > 1e-6f) ? nearH.w : 1.0f);
    float3 pFar  = farH.xyz  / ((abs(farH.w)  > 1e-6f) ? farH.w  : 1.0f);
    float3 rayDir = safeNormalize(pFar - pNear, float3(0.0f, 0.0f, -1.0f));

    float rotRad = frame.hdriParams.x;
    float blur = saturate(frame.hdriParams.y);
    float3 skyColor = frame.hdriParams.z < 0.5f ? frame.backgroundColor.rgb : (blur > 0.01f)
        ? sampleHDRISpecular(hdriTex, hdriSampler, rayDir, blur * 0.72f, rotRad)
        : sample_hdri_equirect(hdriTex, hdriSampler, rayDir, rotRad);
    float3 up = float3(frame.viewProjMatrix[0][1], frame.viewProjMatrix[1][1], frame.viewProjMatrix[2][1]);
    float pixel = 2.0f / (max(frame.viewportParams.y, 1.0f) * max(length(up), 1e-6f));
    float3 ahead = float3(frame.viewProjMatrix[0][3], frame.viewProjMatrix[1][3], frame.viewProjMatrix[2][3]);
    skyColor += nightStars(rayDir, ahead, rotRad, pixel, uint(max(frame.hdriParams.z - 0.5f, 0.0f))) * (1.0f - smoothstep(0.2f, 0.5f, blur));

    float skyFog = computeHeightFogFactor(float3(0.0f), rayDir, 60.0f, frame.fogColorAndDensity, frame.fogHeightParams);
    skyColor = mix(skyColor, frame.fogColorAndDensity.rgb, skyFog);

    return float4(skyColor, 1.0f);
}

// ============================================================================
// 2. Main Scene PBR 2.0 / Solid / Diagnostic Pass
// ============================================================================

// Mask and face set share one number: mask + 2 * set.
inline float faceSetOf(float packed) { return floor(packed * 0.5f + 0.25f); }
inline float maskOf(float packed) { return packed > 1.0f ? saturate(packed - 2.0f * faceSetOf(packed)) : packed; }

struct MeshVaryings {
    float2 normalUV, combinedUV, emissionUV, occlusionUV, lightUV;
    float4 position [[position]];
    float3 worldPos;
    float3 localPos;
    float3 worldNormal;
    float3 worldTangent;
    float tangentParity;
    float2 uv;
    float mask;
    uint vertexIDLo [[flat]];
    uint faceIDLo [[flat]];
    uint instanceIndex [[flat]];
    uint3 softEdges [[flat, function_constant(kSoftens)]];
    float4 pointColor [[function_constant(kPointColors)]];
    float3 pointLight [[function_constant(kPointColors)]];
    float facetBend [[function_constant(kDrawnSurface)]];   // how round a form of flat facets is here
};

vertex MeshVaryings mesh_vertex_instanced(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    device const PGDisplayVertexMSL* vertices [[buffer(0)]],
    constant FrameUniforms& frame [[buffer(1)]],
    constant InstanceUniforms* instances [[buffer(2)]],
    device const Placement* placements [[buffer(5)]],
    device const float2* coordinates [[buffer(6)]],
    constant SurfaceMapUniforms& maps [[buffer(7)]]
) {
    InstanceUniforms inst = instanceAt(instances, placements, iid);
    PGDisplayVertexMSL v = vertices[vid];
    float4 worldPos4 = inst.modelMatrix * float4(float3(v.position), 1.0f);
    float4 clipPos = frame.viewProjMatrix * worldPos4;
    // Apply subpixel jitter in clip space (jitterNdc * clipPos.w) for 4x spatial sampling
    clipPos.xy += frame.viewportParams.zw * clipPos.w;

    float3x3 nMat = extractNormalMatrix(inst);
    float3x3 m3 = extractModel3x3(inst);
    float3 N = safeNormalize(nMat * float3(v.normal), float3(0.0f, 1.0f, 0.0f));
    float3 T = safeNormalize(m3 * float3(v.tangent.xyz), float3(1.0f, 0.0f, 0.0f));
    float detSign = ((inst.flags & kInstFlagNegativeScale) != 0u) ? -1.0f : 1.0f;
    float rawParity = (v.tangent.w < 0.0f) ? -1.0f : 1.0f;

    float3 objScale = float3(
        length(inst.modelMatrix[0].xyz),
        length(inst.modelMatrix[1].xyz),
        length(inst.modelMatrix[2].xyz)
    );
    MeshVaryings out;
    if (kSoftens) {
        out.softEdges = uint3(0u);
        if (maps.drawn.w != 0u) {
            float2 header = coordinates[maps.drawn.w - 1u];
            out.softEdges = uint3(uint2(coordinates[as_type<uint>(header.x) + vid]), as_type<uint>(header.y));
        }
    }
    out.instanceIndex = iid;
    out.position = clipPos;
    out.worldPos = worldPos4.xyz;
    out.localPos = float3(v.position) * objScale;
    out.worldNormal = N;
    out.worldTangent = T;
    out.tangentParity = rawParity * detSign;
    if (kPointColors) {
        out.pointColor = pointColorAt(maps.pointColor, vid, coordinates);
        out.pointLight = pointColorAt(uint4(maps.pointColor.z - 1u), vid, coordinates).rgb;
    }
    if (kDrawnSurface) out.facetBend = maps.pointColor.w == 0xffffffffu ? 0.0f : coordinates[maps.pointColor.w + vid].x;
    out.normalUV = mapUV(maps.normal, vid, float2(v.uv), coordinates);
    out.combinedUV = mapUV(maps.combined, vid, float2(v.uv), coordinates);
    out.emissionUV = mapUV(maps.emission, vid, float2(v.uv), coordinates);
    out.occlusionUV = mapUV(maps.occlusion, vid, float2(v.uv), coordinates);
    out.lightUV = mapUV(maps.light, vid, float2(v.uv), coordinates);
    out.uv = mapUV(maps.base, vid, float2(v.uv), coordinates);
    out.mask = maskOf(v.mask);
    out.vertexIDLo = v.vertexIDLo;
    out.faceIDLo = v.faceIDLo;
    return out;
}

inline float3 studioLighting(constant FrameUniforms& frame, float3 N, float3 color,
                             float mask, float4 selectionTint) {
    float3 viewN = safeNormalize((frame.viewMatrix * float4(N, 0.0f)).xyz, float3(0.0f, 0.0f, 1.0f));
    float3 keyDir = normalize(float3(0.35f, 0.60f, 0.72f));
    float3 fillDir = normalize(float3(-0.65f, 0.20f, 0.55f));
    float keyDiff = max(dot(viewN, keyDir), 0.0f);
    float fillDiff = max(dot(viewN, fillDir), 0.0f);
    float rim = pow(1.0f - max(viewN.z, 0.0f), 2.5f);
    float3 studioAlbedo = float3(0.54f, 0.55f, 0.57f) * color;
    // Subtle sculpt mask darkening when mask > 0
    studioAlbedo = mix(studioAlbedo, float3(0.18f, 0.16f, 0.20f), saturate(mask * 0.75f));
    float3 solidColor = studioAlbedo * (0.22f + 0.68f * keyDiff + 0.22f * fillDiff) + float3(0.10f) * rim;
    if (selectionTint.a > 0.001f) {
        solidColor = mix(solidColor, selectionTint.rgb, selectionTint.a);
    }
    return solidColor;
}

// Opaque studio surfaces need no UV streams, tangents or material samples.
// Pass the per-instance tint flat, including procedural placement colors.
struct StudioVaryings {
    float4 position [[position]];
    float3 worldNormal;
    float mask;
    float3 color [[flat]];
    float4 selectionTint [[flat]];
};

vertex StudioVaryings studio_vertex(
    uint vid [[vertex_id]], uint iid [[instance_id]],
    device const PGDisplayVertexMSL* vertices [[buffer(0)]],
    constant FrameUniforms& frame [[buffer(1)]],
    constant InstanceUniforms* instances [[buffer(2)]],
    device const Placement* placements [[buffer(5)]]
) {
    InstanceUniforms inst = instanceAt(instances, placements, iid);
    PGDisplayVertexMSL v = vertices[vid];
    StudioVaryings out;
    out.position = frame.viewProjMatrix * (inst.modelMatrix * float4(float3(v.position), 1.0f));
    out.position.xy += frame.viewportParams.zw * out.position.w;
    out.worldNormal = safeNormalize(extractNormalMatrix(inst) * float3(v.normal), float3(0, 1, 0));
    out.mask = maskOf(v.mask);
    out.color = placementColor(inst).rgb;
    out.selectionTint = inst.selectionTint;
    return out;
}

fragment float4 studio_fragment(StudioVaryings in [[stage_in]], bool front [[front_facing]],
                                 constant FrameUniforms& frame [[buffer(1)]]) {
    float3 N = safeNormalize(in.worldNormal, float3(0, 1, 0));
    return float4(studioLighting(frame, front ? N : -N, in.color, in.mask, in.selectionTint), 1.0f);
}

// Light from the sky, worked out once. Layer 0 is soft light and the others are sampleHDRISpecular, for every direction.
constant int kSkyLayers = 8;
constant float kSkySmoothest = 0.2f;
// Reflections from this one on are averaged over the whole sky. Smoother ones see too little of it to miss anything.
constant int kSkyFirstRough = 2;

inline float skyLayerRoughness(int layer) {
    return kSkySmoothest + (1.0f - kSkySmoothest) * float(layer) / float(kSkyLayers - 1);
}

// Gathers every pixel of the sky into a coarse map, so that not even the smallest sun is missed.
// Alpha is the solid angle of the cell. Rows near the poles cover less of the sky.
kernel void sky_gather_kernel(
    uint2 gid [[thread_position_in_grid]],
    texture2d<float> sky [[texture(0)]],
    texture2d<float, access::write> cells [[texture(1)]]
) {
    uint2 size = uint2(sky.get_width(), sky.get_height()), count = uint2(cells.get_width(), cells.get_height());
    // Skies smaller than the map repeat pixels in several cells, each with the angle of its own cell.
    uint2 first = gid * size / count, end = max((gid + 1u) * size / count, first + 1u);
    float3 sum = 0.0f;
    float weights = 0.0f;
    for (uint y = first.y; y < end.y; ++y) {
        float w = sin((float(y) + 0.5f) / float(size.y) * kPI);
        for (uint x = first.x; x < end.x; ++x) {
            sum += max(sky.read(uint2(x, y)).rgb, float3(0.0f)) * w;
            weights += w;
        }
    }
    float top = cos(float(gid.y) / float(count.y) * kPI), bottom = cos(float(gid.y + 1u) / float(count.y) * kPI);
    cells.write(float4(sum / max(weights, 1e-8f), (top - bottom) * 2.0f * kPI / float(count.x)), gid);
}

// Light on a surface facing each direction, from the whole sky. Layer 0 is soft light, weighted by the cosine.
// The others are reflections of a rough surface seen from straight ahead, weighted by how many of its facets mirror each cell.
kernel void sky_soft_kernel(
    uint3 gid [[thread_position_in_grid]],
    texture2d<float> cells [[texture(0)]],
    texture2d_array<float, access::write> soft [[texture(1)]]
) {
    uint2 count = uint2(cells.get_width(), cells.get_height());
    float2 place = (float2(gid.xy) + 0.5f) / float2(soft.get_width(), soft.get_height());
    float phi = (place.x - 0.5f) * 2.0f * kPI, theta = place.y * kPI;
    float3 n = float3(sin(theta) * cos(phi), cos(theta), sin(theta) * sin(phi));
    float roughness = gid.z == 0u ? 1.0f : skyLayerRoughness(int(gid.z) - 1 + kSkyFirstRough), a2 = pow(roughness, 4.0f);
    float3 sum = 0.0f;
    float weights = 0.0f;
    for (uint y = 0u; y < count.y; ++y) {
        float t = (float(y) + 0.5f) / float(count.y) * kPI, s = sin(t), c = cos(t);
        for (uint x = 0u; x < count.x; ++x) {
            float p = ((float(x) + 0.5f) / float(count.x) - 0.5f) * 2.0f * kPI;
            float facing = dot(n, float3(s * cos(p), c, s * sin(p)));
            if (facing <= 0.0f) continue;
            float4 cell = cells.read(uint2(x, y));
            float weight = facing * cell.a;
            if (gid.z > 0u) {
                // The facet lies halfway, so the square of its cosine is (1 + facing) / 2.
                float spread = (a2 - 1.0f) * (0.5f + 0.5f * facing) + 1.0f;
                weight *= a2 / (spread * spread);
            }
            sum += cell.rgb * weight;
            weights += weight;
        }
    }
    // For soft light the weights add up to pi. Dividing by their sum keeps an even sky exactly even.
    soft.write(float4(sum / max(weights, 1e-8f), 1.0f), gid.xy, gid.z);
}

kernel void sky_light_kernel(
    uint3 gid [[thread_position_in_grid]],
    texture2d<float> sky [[texture(0)]],
    texture2d_array<float, access::write> light [[texture(1)]],
    texture2d_array<float> soft [[texture(2)]],
    sampler skySampler [[sampler(0)]]
) {
    float2 uv = (float2(gid.xy) + 0.5f) / float2(light.get_width(), light.get_height());
    float phi = (uv.x - 0.5f) * 2.0f * kPI;
    float theta = uv.y * kPI;
    float3 dir = float3(sin(theta) * cos(phi), cos(theta), sin(theta) * sin(phi));
    int rough = int(gid.z) - 1 - kSkyFirstRough;
    float3 found = gid.z == 0u || rough >= 0 ? soft.sample(skySampler, uv, uint(max(rough + 1, 0)), level(0.0f)).rgb
        : sampleHDRISpecular(sky, skySampler, dir, skyLayerRoughness(int(gid.z) - 1), 0.0f);
    light.write(float4(found, 1.0f), gid.xy, gid.z);
}

// A single pixel stands for "not prepared", which only happens when there is no memory for it.
inline float3 skyDiffuse(texture2d<float> sky, texture2d_array<float> light, sampler s, float3 N, float rotation) {
    if (light.get_width() <= 1u) return sampleHDRIIrradiance(sky, s, N, rotation);
    return light.sample(s, directionToEquirectUV(N, rotation), 0u).rgb;
}

inline float3 skyReflection(texture2d<float> sky, texture2d_array<float> light, sampler s, float3 R, float roughness, float rotation) {
    // Smooth surfaces mirror more detail than the prepared light holds.
    if (roughness < kSkySmoothest || light.get_width() <= 1u) return sampleHDRISpecular(sky, s, R, roughness, rotation);
    float2 uv = directionToEquirectUV(R, rotation);
    float place = (min(roughness, 1.0f) - kSkySmoothest) / (1.0f - kSkySmoothest) * float(kSkyLayers - 1);
    uint layer = min(uint(place), uint(kSkyLayers - 2));
    return mix(light.sample(s, uv, layer + 1u).rgb, light.sample(s, uv, layer + 2u).rgb, place - float(layer));
}

// Any discard makes the GPU shade surfaces hidden behind nearer ones. Only
// cut-out materials need it, so opaque surfaces use a version compiled without it.
constant bool kAlphaCutout [[function_constant(0)]];
// Set for materials without a real size, pattern, clear coat, sheen, subsurface or stretched highlights. The chip pays for such parts
// in every pixel, even where no material uses them. SurfaceBinding.isPlain decides, and must know every part that is left out here.
constant bool kPlain [[function_constant(4)]];
constant bool kPlainSurface = is_function_constant_defined(kPlain) && kPlain;

constant bool kVaried [[function_constant(11)]]; // some materials give each copy a look of its own
constant bool kVariedCopies = is_function_constant_defined(kVaried) && kVaried;

// Set while glass and water are drawn, after everything solid. They then show what lies behind them. See LiveGlass.
constant bool kClear [[function_constant(6)]];
constant bool kSeesThrough = is_function_constant_defined(kClear) && kClear;

struct ClearScene {
    float4 ground; // x = height of the stage's ground relative to the camera, y = 1 when there is one, z = 1 when the background may show, w = 1 when there are smaller copies for blur
};

// Which object a place belongs to. Small enough for half precision.
inline float clearOwner(thread const InstanceUniforms& inst) { return float((inst.pickID & 1023u) + 1u); }

fragment float4 glass_exit_fragment(MeshVaryings in [[stage_in]],
                                    constant InstanceUniforms* instances [[buffer(2)]],
                                    device const Placement* placements [[buffer(5)]]) {
    InstanceUniforms inst = instanceAt(instances, placements, in.instanceIndex);
    return float4(safeNormalize(in.worldNormal, float3(0.0f, 1.0f, 0.0f)), clearOwner(inst));
}

constant float kGlassBlur = 0.75f; // How wide frosted glass spreads what is behind it, compared with the ray tracer

inline float3 clearToScreen(constant FrameUniforms& frame, float4 clip) {
    float3 p = clip.xyz / max(clip.w, 1e-6f);
    return float3((p.xy + frame.viewportParams.zw) * float2(0.5f, -0.5f) + 0.5f, p.z);
}

inline float3 clearToWorld(constant FrameUniforms& frame, float2 uv, float z) {
    float2 ndc = (uv - 0.5f) * float2(2.0f, -2.0f) - frame.viewportParams.zw;
    float4 p = frame.invViewProjMatrix * float4(ndc, z, 1.0f);
    return p.xyz / p.w;
}

inline bool clearOnScreen(float2 uv) { return all(uv > 0.0f) && all(uv < 1.0f); }

// `enter` is where the view goes into the glass, `outward` the way out of it there, and `room` how far from the eye its own bank or rim can be.
struct ClearLine { float3 from, along; float4 clip, clipStep; float3 enter, outward; float room; };

inline ClearLine clearLine(constant FrameUniforms& frame, float3 from, float3 along, float3 enter, float3 outward, float room) {
    return { from, along, frame.viewProjMatrix * float4(from, 1.0f), frame.viewProjMatrix * float4(along, 0.0f), enter, outward, room };
}

// Whether the picture shows something there that stands on this side of the glass, like the bank of a pond or grass in front of it.
// It hides what the line would meet, and is never what the view through the glass shows.
inline bool clearHides(constant FrameUniforms& frame, ClearLine line, float2 uv, float z) {
    if (z >= 1.0f) return false;
    float3 s = clearToWorld(frame, uv, z);
    // Water often reaches exactly to the top of its bank, which then lies in the same plane.
    return dot(s - line.enter, line.outward) > -2e-3f * length(line.enter) && length(s) < line.room;
}

// The same for a place and both its sides. With a wide `side` it finds only banks and rims, and no blades of grass. With a narrow
// one and `any`, it also finds places so close to a blade that blending between pixels would bring in its color.
inline bool clearHidesAcross(constant FrameUniforms& frame, depth2d<float> depth, sampler point, ClearLine line, float2 uv, float2 side, bool any) {
    if (clearHides(frame, line, uv, depth.sample(point, uv)) == any) return any;
    if (clearHides(frame, line, uv + side, depth.sample(point, uv + side)) == any) return any;
    return clearHides(frame, line, uv - side, depth.sample(point, uv - side));
}

// Whether something there stands nearer than this point of the glass. The view through it never leads to such a place. At the side of round
// glass the plane of `clearHides` stands askew, and a sign in front of the glass lies behind that plane.
inline bool clearNearer(constant FrameUniforms& frame, depth2d<float> depth, sampler point, ClearLine line, float2 uv, float2 side) {
    const float limit = 0.998f * length(line.enter);
    for (int i = -1; i <= 1; ++i) {
        const float2 near = uv + side * float(i);
        const float z = depth.sample(point, near);
        if (z < 1.0f && length(clearToWorld(frame, near, z)) < limit) return true;
    }
    return false;
}

// Where a line first passes behind something solid in the picture, between `before` and `t`. Negative when it doesn't.
// With `exact`, slipping behind an edge does not count: the line has to meet the surface itself.
inline float clearMeet(constant FrameUniforms& frame, depth2d<float> depth, sampler point, ClearLine line, float before, float t, float slack, bool exact,
                       thread bool& gone, thread bool& hidden) {
    float4 clip = line.clip + line.clipStep * t;
    gone = clip.w <= 1e-5f;
    if (gone) return -1.0f;
    float3 s = clearToScreen(frame, clip);
    gone = !clearOnScreen(s.xy) || s.z >= 1.0f;
    if (gone) {
        // A wall or floor usually goes on past the edge of the picture. Show its last visible part instead of the sky.
        float4 last = line.clip + line.clipStep * before;
        if (s.z >= 1.0f || last.w <= 1e-5f) return -1.0f;
        float2 a = clearToScreen(frame, last).xy, way = s.xy - a;
        float2 room = select((select(float2(0.0f), float2(1.0f), way > 0.0f) - a) / way, float2(1.0f), abs(way) < 1e-6f);
        const float part = saturate(min(room.x, room.y));
        float2 edge = clamp(a + way * part, 0.5f / frame.viewportParams.xy, 1.0f - 0.5f / frame.viewportParams.xy);
        if (!clearOnScreen(a) || depth.sample(point, edge) >= 1.0f) return -1.0f;
        // Where the line leaves the picture, not where the step ends. Steps would show as bands.
        return before + (t - before) * part * last.w / max(clip.w + part * (last.w - clip.w), 1e-6f);
    }
    float z = depth.sample(point, s.xy);
    if (z >= 1.0f || s.z < z) {
        hidden = false; // In the open
        return -1.0f;
    }
    // Behind something in front of the glass. What the line meets there can't be seen, until it comes out into the open again.
    if (hidden || clearHides(frame, line, s.xy, z)) {
        hidden = true;
        return -1.0f;
    }
    if (distance(clearToWorld(frame, s.xy, z), line.from + line.along * t) >= 2.0f * (t - before) + slack) return -1.0f;
    float near = before, far = t;
    for (uint k = 0u; k < 6u; ++k) {
        float middle = 0.5f * (near + far);
        float3 m = clearToScreen(frame, line.clip + line.clipStep * middle);
        float there = depth.sample(point, m.xy);
        if (m.z >= there && !clearHides(frame, line, m.xy, there)) far = middle; else near = middle;
    }
    if (exact) {
        float3 m = clearToScreen(frame, line.clip + line.clipStep * far);
        if (distance(clearToWorld(frame, m.xy, depth.sample(point, m.xy)), line.from + line.along * far) > 0.25f * (t - before)) return -1.0f;
    }
    return far;
}

// Follows the view through a clear object: it bends where it enters, and again where it leaves. Returns the light from there in rgb.
// w is 0 when the picture doesn't show that place. `leave` is then the direction to look up in the sky.
inline float4 lightThroughGlass(constant FrameUniforms& frame, constant ClearScene& scene, texture2d<float> behind, depth2d<float> behindDepth,
                                texture2d<float> exitNormal, depth2d<float> exitDepth, float3 P, float4 place, float3 V, float3 N,
                                float3 flatN, bool front, float owner, float ior, float roughness, thread float3& leave, thread float& deep) {
    constexpr sampler smooth(filter::linear, mip_filter::linear, address::clamp_to_edge);
    constexpr sampler point(filter::nearest, address::clamp_to_edge);
    const float2 size = frame.viewportParams.xy;
    float3 from = P;
    leave = -V;
    deep = -1.0f; // How far the way through the object is. Negative when it has no far side
    float2 here = place.xy / size;
    float zOut = exitDepth.sample(point, here);
    const float unit = 0.01f * max(length(P), 1e-3f);
    float reach = -1.0f;
    bool gone = false, hidden = false;
    const float3 outward = front ? flatN : float3(0.0f);
    float room = length(P);
    float3 bent = -V;
    // A single sheet has no far side, and light goes straight on.
    if (front && zOut < 1.0f && zOut > place.z && abs(exitNormal.sample(point, here).w - owner) < 0.5f) {
        float3 inside = refract(-V, N, 1.0f / ior);
        bent = inside;
        float thick = distance(clearToWorld(frame, here, zOut), P);
        from = P + inside * thick;
        float3 out = exitNormal.sample(point, here).xyz;
        // The bent line leaves somewhere else. Step to the surface that lies there, a few times, each time closer.
        for (uint i = 0u; i < 4u; ++i) {
            float2 uv = clearToScreen(frame, frame.viewProjMatrix * float4(from, 1.0f)).xy;
            if (!clearOnScreen(uv)) break;
            float4 there = exitNormal.sample(point, uv);
            if (abs(there.w - owner) > 0.5f) break;
            float3 place = clearToWorld(frame, uv, exitDepth.sample(point, uv));
            float down = dot(inside, there.xyz), t = dot(place - P, there.xyz) / max(down, 1e-3f);
            if (down < 0.05f || t <= 0.0f || t > 3.0f * distance(place, P)) break;
            from = P + inside * t;
            thick = t;
            out = there.xyz;
        }
        // Things may stand inside, like the floor of a pool. A label in front of the glass, or a stem far behind the line, is no hit.
        room += 2.0f * thick;
        const ClearLine through = clearLine(frame, P, inside, P, outward, room);
        for (uint i = 0u; i < 8u && reach < 0.0f && !gone; ++i) {
            // Stop just before the far side, so that glass standing on a floor always ends at the glass.
            const float part = 0.97f * thick / 8.0f;
            reach = clearMeet(frame, behindDepth, point, through, part * float(i), part * float(i + 1u), 4.0f * thick, true, gone, hidden);
        }
        gone = false;
        deep = reach >= 0.0f ? reach : thick;
        out = safeNormalize(out, inside);
        if (dot(out, inside) <= 0.0f) out = inside;
        leave = refract(inside, -out, ior);
        if (dot(leave, leave) < 1e-6f) leave = reflect(inside, out); // Mirrored inside
        leave = safeNormalize(leave, -V);
        if (reach >= 0.0f) {
            from = P;
            leave = inside;
        }
    }

    // Walk on from there in growing steps until the way passes behind something in the picture.
    const ClearLine onward = clearLine(frame, from, leave, P, outward, room);
    float before = 0.0f;
    // A way that ends behind the bank leads into it, not out into the open.
    const bool ends = hidden;
    for (uint i = 1u; i <= 18u && reach < 0.0f && !gone && !ends; ++i) {
        float t = unit * (pow(1.55f, float(i)) - 1.0f);
        reach = clearMeet(frame, behindDepth, point, onward, before, t, unit, false, gone, hidden);
        before = t;
    }
    if (reach < 0.0f && !hidden && scene.ground.y > 0.5f && leave.y < -1e-3f) {
        // The stage's ground has no depth.
        float t = (scene.ground.x - from.y) / leave.y;
        if (t > 0.0f) reach = t;
    }
    // Where the bent view ends behind the bank, the picture doesn't hold what it meets. Take it that the floor lies as deep
    // there as right behind this point.
    const float hereDepth = behindDepth.sample(point, here);
    if (hidden && reach < 0.0f && hereDepth < 1.0f) {
        const float3 straight = clearToWorld(frame, here, hereDepth) - P;
        const float sinks = dot(bent, outward), down = dot(straight, outward);
        const bool sure = sinks < -0.05f && down < 0.0f;
        from = P;
        leave = sure ? bent : -V;
        reach = sure ? min(down / sinks, 2.0f * length(straight)) : length(straight);
    }
    float4 clip = reach >= 0.0f ? frame.viewProjMatrix * float4(from + leave * reach, 1.0f) : frame.viewProjMatrix * float4(leave, 0.0f);
    if (clip.w <= 1e-5f) return float4(0.0f);
    float2 at = clearToScreen(frame, clip).xy;
    const float2 wanted = at;
    if (reach >= 0.0f) {
        // Near a bank and near the edge of the picture the view bends less and less, a quarter as fast as they come closer. So every
        // point still looks at a place of its own: nothing shows twice, and round stones stay nearly round.
        const float2 bend = at - here;
        const float2 room = select((select(float2(0.0f), float2(1.0f), bend > 0.0f) - here) / bend, float2(1e6f), abs(bend) < 1e-6f);
        float open = min(room.x, room.y);
        const float2 pixels = bend * size;
        const bool looks = front && length(pixels) > 1.0f;
        const float2 across = looks ? normalize(float2(-pixels.y, pixels.x)) / size : float2(0.0f);
        if (looks) {
            const float2 wide = across * (0.025f * size.y);
            const float pace = 0.25f;
            for (uint i = 1u; i <= 17u && pace * float(i) < open; ++i) {
                if (!clearHidesAcross(frame, behindDepth, point, onward, here + bend * (pace * float(i)), wide, false)) continue;
                float near = pace * float(i - 1u), far = pace * float(i);
                for (uint k = 0u; k < 6u; ++k) {
                    const float middle = 0.5f * (near + far);
                    if (clearHidesAcross(frame, behindDepth, point, onward, here + bend * middle, wide, false)) far = middle; else near = middle;
                }
                open = near;
                break;
            }
        }
        at = clamp(here + bend * saturate(0.25f * open), 0.5f / size, 1.0f - 0.5f / size);
        // A blade of grass in front of the water hides what lies there. Take what shows right beside it.
        if (looks && clearHidesAcross(frame, behindDepth, point, onward, at, across * 1.5f, true)) {
            const float pace = max(size.y / 480.0f, 1.0f) * 1.5f;
            bool found = false;
            for (uint k = 1u; k <= 24u && !found; ++k) {
                const float2 next = at + across * (pace * float((k + 1u) / 2u) * ((k & 1u) == 0u ? -1.0f : 1.0f));
                if (!clearOnScreen(next) || clearHidesAcross(frame, behindDepth, point, onward, next, across * 1.5f, true)) continue;
                at = next;
                found = true;
            }
            // Nothing free beside it: straight through, where the water itself is in sight.
            if (!found) at = here;
        }
        // The way there may lead across a sign in front of round glass. Straight on, the glass itself is in sight.
        if (looks && clearNearer(frame, behindDepth, point, onward, at, across * 1.5f)) at = here;
    } else if (!clearOnScreen(at)) {
        return float4(0.0f);
    }
    if (reach < 0.0f) {
        // Nothing solid that way. The background has no depth, and anything else there stands in front of it.
        if (scene.ground.z < 0.5f || behindDepth.sample(point, at) < 1.0f) return float4(0.0f);
    }
    // Past the edge of the picture this is a guess, so it fades into the sky.
    float2 beyond = max(wanted - 1.0f, -wanted);
    float sure = 1.0f - smoothstep(0.0f, 0.6f, max(beyond.x, beyond.y));
    // Frosted glass blurs what is far behind it more than what touches it.
    float spread = kGlassBlur * roughness * roughness * max(reach, 0.0f);
    float3 up = float3(frame.viewProjMatrix[0].y, frame.viewProjMatrix[1].y, frame.viewProjMatrix[2].y);
    float pixels = reach >= 0.0f ? spread * length(up) * 0.5f * size.y / clip.w : kGlassBlur * roughness * roughness * length(up) * 0.5f * size.y;
    const float blur = scene.ground.w * log2(max(2.0f * pixels, 1.0f));
    const float3 seen = behind.sample(smooth, at, level(blur)).rgb;
    return float4(seen, sure);
}

// ============================================================================
// Screen-space and planar reflections for the raster view. No ray tracing required.
constant bool kScreenMirrorGiven [[function_constant(5)]];
constant bool kMirrorsPicture = is_function_constant_defined(kScreenMirrorGiven) && kScreenMirrorGiven;
constant bool kScreenMirror = kMirrorsPicture && !kSeesThrough; // solid surfaces show what is in the last picture
constant bool kClearMirror = kMirrorsPicture && kSeesThrough;   // glass and water what is in this one

constant bool kShineGiven [[function_constant(20)]];
constant bool kShineOnly = is_function_constant_defined(kShineGiven) && kShineGiven; // writes where a surface mirrors to, not its color

// Rougher surfaces blur so widely that the sky's own reflection does as well. Matches ScreenMirror.fades.
inline float mirrorFade(float roughness) { return 1.0f - smoothstep(0.3f, 0.5f, roughness); }

// Matches MirrorSearch.Uniforms.
struct MirrorSearch {
    float4x4 fromClip; // this frame's camera
    float4x4 toClip;   // the camera of the picture to look things up in
    float4 toThen;     // xyz = from this frame's camera to that one, w = how much of the mirror shows yet
    float4 size;       // xy = size of its distances, which may be half a texel at the edge, z = most steps, w = its pixels in one of their texels
    float4 lens;       // see `mirrorFar`
    float4 flat;       // the plane of a flat mirror that has a picture of its own, relative to this frame's camera, or 0
    float4x4 flatClip; // into that picture
    float4x4 flatBack; // and back
    float4 flatShift;  // xy = its jitter
    float4 air, airHeight; // the haze between a mirror and what it shows, as in the frame
    float4 shift;      // xy = jitter of this frame in clip space, zw = shift of the search in texels, so that outlines get smooth in a still view
};

// A direction as two numbers from 0 to 1, and back.
inline float2 foldDirection(float3 d) {
    d /= abs(d.x) + abs(d.y) + abs(d.z);
    const float2 side = select(float2(-1.0f), float2(1.0f), d.xy >= 0.0f);
    return (d.z >= 0.0f ? d.xy : (1.0f - abs(d.yx)) * side) * 0.5f + 0.5f;
}

inline float3 unfoldDirection(float2 held) {
    const float2 f = held * 2.0f - 1.0f;
    const float z = 1.0f - abs(f.x) - abs(f.y), under = max(-z, 0.0f);
    return normalize(float3(f - select(float2(-under), float2(under), f >= 0.0f), z));
}

// Of four pixels the nearest one counts. Everywhere outside of the picture there is nothing.
inline float nearestOfFour(depth2d<float, access::read> depths, uint2 gid) {
    float nearest = 1.0f;
    for (uint k = 0u; k < 4u; ++k) {
        uint2 at = gid * 2u + uint2(k & 1u, k >> 1u);
        if (at.x < depths.get_width() && at.y < depths.get_height()) nearest = min(nearest, depths.read(at));
    }
    return nearest;
}

// Distances at half size, then again and again at half of that. A search jumps over everything that lies before the nearest thing there.
kernel void mirror_depth_kernel(uint2 gid [[thread_position_in_grid]], depth2d<float, access::read> depths [[texture(0)]],
                                texture2d<float, access::write> made [[texture(1)]]) {
    made.write(float4(nearestOfFour(depths, gid)), gid);
}

kernel void mirror_depth_half_kernel(uint2 gid [[thread_position_in_grid]], texture2d<float, access::read> finer [[texture(0)]],
                                     texture2d<float, access::write> made [[texture(1)]]) {
    uint2 at = gid * 2u;
    made.write(float4(min(min(finer.read(at).x, finer.read(at + uint2(1u, 0u)).x), min(finer.read(at + uint2(0u, 1u)).x, finer.read(at + uint2(1u, 1u)).x))), gid);
}

// The picture at half size. Of four pixels only those count that belong to the nearest thing, so that fine lines stay calm
// and no outline mixes with what is behind it.
kernel void screen_memory_kernel(
    uint2 gid [[thread_position_in_grid]],
    texture2d<float, access::read> picture [[texture(0)]],
    depth2d<float, access::read> depths [[texture(1)]],
    texture2d<float, access::write> memory [[texture(2)]]
) {
    if (gid.x >= memory.get_width() || gid.y >= memory.get_height()) return;
    uint2 size = uint2(picture.get_width(), picture.get_height());
    float nearest = nearestOfFour(depths, gid), count = 0.0f;
    float3 sum = float3(0.0f);
    for (uint k = 0u; k < 4u; ++k) {
        uint2 at = min(gid * 2u + uint2(k & 1u, k >> 1u), size - 1u);
        if (1.0f - depths.read(at) < 0.97f * (1.0f - nearest)) continue;
        sum += clamp(picture.read(at).rgb, float3(0.0f), float3(64.0f));
        count += 1.0f;
    }
    memory.write(float4(sum / max(count, 1.0f), 1.0f), gid);
}

constant uint kMirrorLevels = 6u; // Matches MirrorDepth.levels

// How far from the eye a value of the depth picture is, for both kinds of cameras.
inline float mirrorFar(float4 lens, float z) { return (lens.x + lens.y * z) / (lens.z + lens.w * z); }

// Follows a straight line through the picture until it passes behind something. `start` and `delta` are in texels of the finest distances,
// with the depth in z, which is even along such a line. Visits every texel that matters and jumps over the others.
// Returns how far to trust the find, 0 when there is none, its place in `at` as a share of the way, and in `spot` where to look up its color.
// A mirror often sees things from below, where the camera sees nothing. A line that passes not far behind the edge of something and then finds
// nothing else most likely met its underside. It gets the color of that edge, and `shade` makes it as dark as an underside.
inline float mirrorSearch(texture2d<float> depths, float2 size, float4 lens, float3 start, float3 delta, int most, thread float& at, thread float2& spot, thread float& shade) {
    shade = 1.0f;
    if (any(start.xy <= 0.0f) || any(start.xy >= size)) return 0.0f;
    const float2 way = select(delta.xy, float2(1e-5f), abs(delta.xy) < 1e-5f), turn = 1.0f / way;
    const float2 room = (select(float2(0.0f), size, way > 0.0f) - start.xy) * turn;
    const float reach = min(1.0f, min(room.x, room.y)), texel = 1.0f / length(way);
    // A surface must not find itself, and the nearest pixel of a texel can lie a little before it.
    float now = 2.0f * texel, behind = 0.0f, found = 0.0f, under = 0.0f, edge = 0.0f;
    uint step = 0u;
    for (int i = 0; i < most && now < reach; ++i) {
        const float cell = float(1u << step);
        const float2 place = floor((start.xy + way * (now + 0.01f * texel)) / cell);
        const float2 out = ((place + select(float2(0.0f), float2(1.0f), way > 0.0f)) * cell - start.xy) * turn;
        const float next = min(max(min(out.x, out.y), now + 0.02f * texel), reach);
        const float z = depths.read(uint2(max(place, 0.0f)), step).x;
        const float deepest = start.z + delta.z * (delta.z > 0.0f ? next : now);
        if (z >= 1.0f || deepest <= z) {
            now = next;
            behind = 0.0f;
            step = min(step + 1u, kMirrorLevels - 1u);
            continue;
        }
        if (step > 0u) { step -= 1u; continue; }
        const float meet = abs(delta.z) > 1e-9f ? clamp((z - start.z) / delta.z, now, next) : now;
        const float far = mirrorFar(lens, z), gap = mirrorFar(lens, start.z + delta.z * meet) - far;
        // Only the front of things is known, so they count as a little thick. What passes farther behind them goes on there, in growing steps.
        if (gap < 0.03f * far) {
            at = meet;
            shade = 1.0f - 0.5f * smoothstep(0.005f * far, 0.03f * far, gap);
            // Who comes in behind an edge stands on the border to what is beside it, so the color comes from the middle of the texel.
            spot = gap > 0.002f * far ? place + 0.5f : clamp(start.xy + way * meet, place + 0.05f, place + 0.95f);
            found = 1.0f;
            break;
        }
        if (under <= 0.0f && gap < 0.07f * far) {
            under = 1.0f - smoothstep(0.045f * far, 0.07f * far, gap);
            edge = meet;
            spot = place + 0.5f;
        }
        now = next + 0.5f * behind * texel;
        behind = min(behind + 1.0f, 12.0f);
    }
    if (found <= 0.0f) {
        if (under <= 0.0f) return 0.0f;
        found = under;
        at = edge;
        shade = 0.5f;
    }
    // Finds at the edge of the picture and at the end of the way come and go while the view turns.
    const float2 border = min(start.xy + way * at, size - start.xy - way * at) / size;
    return found * smoothstep(0.0f, 0.08f, min(border.x, border.y)) * (1.0f - smoothstep(0.8f, 1.0f, at));
}

struct MirrorFind { float2 spot; float shade, trust, blur, haze; bool isFlat; };

// The scene as seen in a flat mirror. Only things count, and nothing of the empty background between them, so that the sky's own
// reflection shows there and no edge gets a rim.
kernel void mirror_flat_kernel(uint2 gid [[thread_position_in_grid]], texture2d<float, access::read> scene [[texture(0)]],
                               depth2d<float, access::read> depths [[texture(1)]], texture2d<float, access::write> made [[texture(2)]]) {
    if (gid.x >= made.get_width() || gid.y >= made.get_height()) return;
    made.write(depths.read(gid) < 1.0f ? float4(clamp(scene.read(gid).rgb, float3(0.0f), float3(12.0f)), 1.0f) : float4(0.0f), gid);
}

inline float2 flatSpot(float4 clip, constant MirrorSearch& search) { return (clip.xy / clip.w + search.flatShift.xy) * float2(0.5f, -0.5f) + 0.5f; }

// Looks a mirrored direction up in the picture of its flat mirror. Without ripples that is one straight look. A ripple bends the
// direction, and then the distance of what is seen tells how far to the side it is. What lies outside of the picture is not found.
inline MirrorFind flatLook(float3 place, float3 way, float roughness, depth2d<float> flatDepth, constant MirrorSearch& search) {
    MirrorFind find = { float2(0.0f), 1.0f, 0.0f, 0.0f, 0.0f, false };
    constexpr sampler point(coord::normalized, address::clamp_to_edge, filter::nearest);
    const float away = max(length(place), 1e-3f), most = away * 1000.0f;
    float4 c = search.flatClip * float4(place, 1.0f);
    if (c.w <= 1e-5f) return find;
    float2 uv = flatSpot(c, search);
    const float2 foot = uv;
    float far = most;
    for (uint i = 0u; i < 3u; ++i) {
        const float z = flatDepth.sample(point, uv);
        const float4 q = search.flatBack * float4((uv - 0.5f) * float2(2.0f, -2.0f) - search.flatShift.xy, z, 1.0f);
        far = z < 1.0f ? min(distance(q.xyz / q.w, place), most) : most;
        c = search.flatClip * float4(place + way * far, 1.0f);
        if (c.w <= 1e-5f) return find;
        uv = flatSpot(c, search);
    }
    if (any(uv < -0.002f) || any(uv > 1.002f)) return find;
    find.spot = uv;
    find.trust = 1.0f;
    find.isFlat = true;
    float4 airHeight = search.airHeight;
    airHeight.z = max(airHeight.z - away, 0.0f);
    find.haze = far < most ? computeHeightFogFactor(place, way, far, search.air, airHeight) : 0.0f;
    // Rough surfaces blur what is farther from them, measured across the picture as the search does.
    find.blur = log2(1.0f + roughness * roughness * length((uv - foot) * float2(flatDepth.get_width(), flatDepth.get_height())));
    return find;
}

// Follows the mirrored direction that one texel of the direction picture holds.
inline MirrorFind mirrorLook(uint2 gid, texture2d<float, access::read> shine, depth2d<float, access::read> shineDepth, texture2d<float> depths,
                             depth2d<float> flatDepth, constant MirrorSearch& search) {
    MirrorFind find = { float2(0.0f), 1.0f, 0.0f, 0.0f, 0.0f, false };
    const float4 held = shine.read(gid);
    const float z = shineDepth.read(gid);
    if (held.w <= 0.0f || z >= 1.0f) return find;
    const float2 clip = (float2(gid) + 0.5f) / float2(shine.get_width(), shine.get_height()) * float2(2.0f, -2.0f) + float2(-1.0f, 1.0f) - search.shift.xy;
    const float4 p = search.fromClip * float4(clip, z, 1.0f), eye = search.fromClip * float4(clip, 0.0f, 1.0f);
    const float3 place = p.xyz / p.w, V = safeNormalize(eye.xyz / eye.w - place, float3(0.0f, 1.0f, 0.0f));
    const float3 way = unfoldDirection(held.xy);
    const float away = max(length(place), 1e-3f);
    if (dot(search.flat.xyz, search.flat.xyz) > 0.0f && abs(dot(search.flat.xyz, place) + search.flat.w) < away * 0.002f && dot(way, search.flat.xyz) > 0.0f) {
        const MirrorFind seen = flatLook(place, way, held.z, flatDepth, search);
        if (seen.isFlat) {
            find = seen;
            find.trust *= held.w;
            return find;
        }
    }
    // A direction back toward the eye would meet the side of things that the picture does not show.
    const float turned = 1.0f - smoothstep(0.35f, 0.75f, dot(way, V));
    if (turned <= 0.0f) return find;
    // The surface lies across the middle of both directions. A little above it the search cannot find the surface itself.
    float3 from = place + search.toThen.xyz + safeNormalize(way + V, V) * (away * 0.002f);
    float4 a = search.toClip * float4(from, 1.0f), b = search.toClip * float4(from + way * (away * 20.0f), 1.0f);
    if (a.w <= 1e-5f) return find;
    if (b.w < a.w * 0.05f) b = mix(a, b, (a.w * 0.95f) / (a.w - b.w)); // the part behind the eye is not in the picture
    const float3 scale = float3(0.5f, -0.5f, 1.0f) * float3(search.size.xy, 1.0f), middle = float3(0.5f * search.size.xy, 0.0f);
    float3 start = a.xyz / a.w * scale + middle;
    const float3 delta = b.xyz / b.w * scale + middle - start;
    start.xy += search.shift.zw;
    float at = 0.0f;
    find.trust = held.w * turned * search.toThen.w * mirrorSearch(depths, search.size.xy, search.lens, start, delta, int(search.size.z), at, find.spot, find.shade);
    // Rough surfaces blur what is farther from them.
    find.blur = log2(1.0f + held.z * held.z * search.size.w * length(delta.xy) * at);
    return find;
}

// What solid surfaces mirror, from the remembered picture. The color comes multiplied by alpha, which tells how far to trust it.
kernel void mirror_search_kernel(uint2 gid [[thread_position_in_grid]], constant MirrorSearch& search [[buffer(0)]],
                                 texture2d<float, access::read> shine [[texture(0)]], depth2d<float, access::read> shineDepth [[texture(1)]],
                                 texture2d<float> depths [[texture(2)]], texture2d<float> memory [[texture(3)]],
                                 texture2d<float, access::write> found [[texture(4)]],
                                 texture2d<float> flatMirror [[texture(6)]], depth2d<float> flatDepth [[texture(7)]]) {
    if (gid.x >= found.get_width() || gid.y >= found.get_height()) return;
    constexpr sampler smooth(coord::normalized, address::clamp_to_edge, filter::linear, mip_filter::linear);
    const MirrorFind find = mirrorLook(gid, shine, shineDepth, depths, flatDepth, search);
    float4 color = float4(0.0f);
    if (find.isFlat) {
        color = flatMirror.sample(smooth, find.spot, level(find.blur));
        color.rgb = mix(color.rgb, search.air.rgb * color.a, find.haze);
        color *= find.trust;
    } else if (find.trust > 0.0f) {
        const float2 uv = find.spot / float2(memory.get_width(), memory.get_height());
        color = float4(min(memory.sample(smooth, uv, level(min(find.blur, 5.0f))).rgb, float3(12.0f)) * find.shade, 1.0f) * find.trust;
    }
    found.write(color, gid);
}

// The same for glass and water, like a pond the house beside it. They look into the copy of this very picture that everything solid is in,
// so nothing lags behind.
kernel void mirror_search_clear_kernel(uint2 gid [[thread_position_in_grid]], constant MirrorSearch& search [[buffer(0)]],
                                       texture2d<float, access::read> shine [[texture(0)]], depth2d<float, access::read> shineDepth [[texture(1)]],
                                       texture2d<float> depths [[texture(2)]], texture2d<float> behind [[texture(3)]],
                                       texture2d<float, access::write> found [[texture(4)]], depth2d<float, access::read> behindDepth [[texture(5)]],
                                       texture2d<float> flatMirror [[texture(6)]], depth2d<float> flatDepth [[texture(7)]]) {
    if (gid.x >= found.get_width() || gid.y >= found.get_height()) return;
    constexpr sampler smooth(coord::normalized, address::clamp_to_edge, filter::linear, mip_filter::linear);
    const MirrorFind find = mirrorLook(gid, shine, shineDepth, depths, flatDepth, search);
    float4 color = float4(0.0f);
    if (find.isFlat) {
        // A ripple can sweep across several mirror texels within one pixel. Estimate
        // that footprint from adjacent outgoing directions. Use the existing mip chain,
        // capped to keep a hard shoreline from bleeding far into the water.
        const uint2 last = uint2(shine.get_width(), shine.get_height()) - 1u;
        const float3 way = unfoldDirection(shine.read(gid).xy);
        const float4 right = shine.read(min(gid + uint2(1u, 0u), last));
        const float4 below = shine.read(min(gid + uint2(0u, 1u), last));
        const float3 a = way - unfoldDirection(right.xy), b = way - unfoldDirection(below.xy);
        const float spread = max(right.w > 0.0f ? dot(a, a) : 0.0f, below.w > 0.0f ? dot(b, b) : 0.0f);
        const float pixels = float(flatMirror.get_height());
        const float blur = 0.5f * log2(clamp(spread * pixels * pixels - 1.0f, 1.0f, 64.0f));
        color = flatMirror.sample(smooth, find.spot, level(max(find.blur, blur)));
        color.rgb = mix(color.rgb, search.air.rgb * color.a, find.haze);
        color *= find.trust;
    } else if (find.trust > 0.0f) {
        // On an outline, only some of the texel's four pixels belong to the thing that was found. The nearest one does.
        const uint2 last = uint2(behindDepth.get_width(), behindDepth.get_height()) - 1u, first = uint2(max(find.spot, 0.0f)) * 2u;
        uint2 best = min(first, last);
        float nearest = 1.0f, farthest = 0.0f;
        for (uint k = 0u; k < 4u; ++k) {
            const uint2 pixel = min(first + uint2(k & 1u, k >> 1u), last);
            const float z = behindDepth.read(pixel);
            if (z < nearest) { nearest = z; best = pixel; }
            farthest = max(farthest, z);
        }
        const float2 uv = 1.0f - farthest < 0.97f * (1.0f - nearest) ? (float2(best) + 0.5f) / float2(last + 1u) : find.spot / search.size.xy;
        color = float4(min(behind.sample(smooth, uv, level(find.blur)).rgb, float3(12.0f)) * find.shade, 1.0f) * find.trust;
    }
    found.write(color, gid);
}

// What the search found for this pixel. While a view turns it is done for one of four pixels only. Then the neighbors on the same
// surface count, and depth is even across a flat surface on the screen, so its own slope tells which ones those are.
inline float4 mirrorFound(texture2d<float> found, depth2d<float> foundDepth, float4 position, float2 screen) {
    const float2 slope = float2(dfdx(position.z), dfdy(position.z)), size = float2(found.get_width(), found.get_height());
    if (size.x >= screen.x) return found.read(min(uint2(position.xy), uint2(size) - 1u));
    const float2 scale = screen / size, at = position.xy / scale - 0.5f, base = floor(at), part = at - base;
    const float near = 0.004f * (1.0f - position.z) + 0.25f * (abs(slope.x) + abs(slope.y)) + 1e-7f;
    float4 sum = float4(0.0f);
    float total = 0.0f;
    for (uint k = 0u; k < 4u; ++k) {
        const float2 step = float2(k & 1u, k >> 1u), texel = clamp(base + step, 0.0f, size - 1.0f);
        const float z = foundDepth.read(uint2(texel));
        if (z >= 1.0f) continue;
        const float off = abs(z - position.z - dot(slope, (texel + 0.5f) * scale - position.xy));
        const float2 share = mix(1.0f - part, part, step);
        // Never quite zero, so that a thin edge takes the nearest there is.
        const float weight = (share.x * share.y + 0.01f) * (1.0f - smoothstep(near, 2.0f * near, off)) + 1e-4f * near / (near + off);
        sum += found.read(uint2(texel)) * weight;
        total += weight;
    }
    return total > 0.0f ? sum / total : float4(0.0f);
}

// Shadows of lamps. See LampShadows.swift, which draws the pictures and has the same layout.
constant bool kLampShadowsGiven [[function_constant(15)]];
constant bool kLampShadows = is_function_constant_defined(kLampShadowsGiven) && kLampShadowsGiven;

struct LampShadow {
    float4 place;     // xyz = position relative to the camera, w = half the size of what glows
    float4 right;     // w = half the width of a side at a distance of 1
    float4 up;        // w = nearest distance
    float4 ahead;     // w = farthest distance
    uint4 pictures0;  // the picture of the sides ahead, behind, right and left, or 0xffffffff when nothing stands there
    uint4 pictures1;  // xy = above and below, z = number of sides, w = strength of the shadow as a float
};

struct LampShadows {
    float4 use; // x = size of a pixel, y = samples to find what is in the way, z = samples of the edge, w = turns their pattern
    LampShadow lamps[4];
};

// Where the picture of a lamp shows a place, given from the lamp. `deep` is the distance along the side it lies on.
inline float2 lampPlace(constant LampShadow& lamp, float3 way, thread uint& picture, thread float& deep) {
#pragma METAL fp math_mode(relaxed)
    float3 p = float3(dot(way, lamp.right.xyz), dot(way, lamp.up.xyz), dot(way, lamp.ahead.xyz)), size = abs(p);
    float2 at;
    if (lamp.pictures1.z == 1u || (size.z >= size.x && size.z >= size.y)) {
        bool front = p.z >= 0.0f;
        deep = size.z;
        at = float2(front ? p.x : -p.x, p.y);
        picture = front ? lamp.pictures0.x : lamp.pictures0.y;
    } else if (size.x >= size.y) {
        bool front = p.x >= 0.0f;
        deep = size.x;
        at = float2(front ? -p.z : p.z, p.y);
        picture = front ? lamp.pictures0.z : lamp.pictures0.w;
    } else {
        bool front = p.y >= 0.0f;
        deep = size.y;
        at = float2(p.x, front ? -p.z : p.z);
        picture = front ? lamp.pictures1.x : lamp.pictures1.y;
    }
    at /= max(deep, 1e-5f) * lamp.right.w;
    return float2(at.x, -at.y) * 0.5f + 0.5f;
}

// How much of a lamp a place sees. First it looks for what is in the way, then it blurs the edge by the size of the lamp and
// by how far that is from the surface. Samples lie on the surface's own plane, so a flat surface never shades itself.
inline float lampShadow(constant LampShadows& shadows, uint index, depth2d_array<float> pictures, sampler compare,
                        float3 worldPos, float3 n, float2 fragCoord) {
#pragma METAL fp math_mode(relaxed)
    constexpr sampler plain(coord::normalized, address::clamp_to_edge, filter::nearest);
    constant LampShadow& lamp = shadows.lamps[index];
    float3 way = worldPos - lamp.place.xyz;
    float away = length(way);
    if (away < lamp.up.w * 2.0f) return 1.0f;
    float3 L = way / -away, across, along;
    float facing = dot(n, L), pixel = 2.0f * lamp.right.w * away * shadows.use.x;
    way += n * (pixel * (0.75f + 2.25f * sqrt(max(1.0f - facing * facing, 0.0f))) + 0.0005f);
    makeOrthoBasis(L, across, along);
    float level = dot(way, n), near = lamp.up.w, far = lamp.ahead.w, narrow = pixel * 1.5f;
    // Wider would need more samples than a moving view has time for.
    float search = max(min(lamp.place.w * 1.5f, away * 0.25f), narrow);
    float turn = (interleavedGradientNoise(fragCoord + float(index) * 17.0f) + shadows.use.w) * (2.0f * kPI);

    int looks = int(shadows.use.y), taps = int(shadows.use.z);
    float covers = 0.0f, found = 0.0f;
    #pragma clang loop unroll(disable)
    for (int k = 0; k < looks; ++k) {
        float r = sqrt((float(k) + 0.5f) / float(looks)) * search, a = float(k) * 2.39996323f + turn;
        float3 q = way + across * (cos(a) * r) + along * (sin(a) * r);
        float onPlane = dot(q, n);
        if (level * onPlane > 0.0f) q *= clamp(level / onPlane, 0.5f, 2.0f);
        uint picture; float deep;
        float2 at = lampPlace(lamp, q, picture, deep);
        if (picture == 0xffffffffu) continue;
        float seen = pictures.sample(plain, at, picture);
        float caster = near * far / max(far - seen * (far - near), 1e-6f);
        if (caster < deep * 0.9995f) { covers += caster / deep; found += 1.0f; }
    }
    if (found < 0.5f) return 1.0f;
    float part = max(covers / found, 0.02f);
    float width = clamp(lamp.place.w * (1.0f / part - 1.0f), narrow, search);

    float light = 0.0f;
    #pragma clang loop unroll(disable)
    for (int k = 0; k < taps; ++k) {
        float r = sqrt((float(k) + 0.5f) / float(taps)) * width, a = float(k) * 2.39996323f + turn;
        float3 q = way + across * (cos(a) * r) + along * (sin(a) * r);
        float onPlane = dot(q, n);
        if (level * onPlane > 0.0f) q *= clamp(level / onPlane, 0.5f, 2.0f);
        uint picture; float deep;
        float2 at = lampPlace(lamp, q, picture, deep);
        if (picture == 0xffffffffu) { light += 1.0f; continue; }
        deep = max(deep * 0.9995f, near);
        light += pictures.sample_compare(compare, at, picture, far * (deep - near) / ((far - near) * deep));
    }
    return 1.0f - as_type<float>(lamp.pictures1.w) * (1.0f - light / float(taps));
}

fragment float4 pbr_fragment_instanced(
    MeshVaryings in [[stage_in]],
    bool isFrontFacing [[front_facing]],
    constant FrameUniforms& frame [[buffer(1)]],
    constant InstanceUniforms* instances [[buffer(2)]],
    device const Placement* placements [[buffer(5)]],
    constant MaterialUniforms& mat [[buffer(3)]],
    device const uint2* tiles [[buffer(6)]],
    constant SurfaceMapUniforms& maps [[buffer(7)]],
    constant LightUniform* lights [[buffer(4)]],
    texture2d_array<float> baseColorTex [[texture(0)]],
    texture2d_array<float> metallicRoughnessTex [[texture(1)]],
    texture2d_array<float> normalTex [[texture(2)]],
    texture2d_array<float> occlusionTex [[texture(3)]],
    texture2d_array<float> emissiveTex [[texture(4)]],
    depth2d_array<float> shadowMapTex [[texture(5)]],
    texture2d_array<float> clearShadowLight [[texture(14)]],
    texture2d_array<float> clearShadowDepth [[texture(15)]],
    texture2d<float> hdriTex [[texture(6)]],
    texture2d_array<float> skyLightTex [[texture(8)]],
    texture2d_array<float> bakedLightTex [[texture(9)]],
    constant ClearScene& clearScene [[buffer(18), function_constant(kSeesThrough)]],
    texture2d<float> behindTex [[texture(10), function_constant(kSeesThrough)]],
    depth2d<float> behindDepthTex [[texture(11), function_constant(kSeesThrough)]],
    texture2d<float> glassExitTex [[texture(12), function_constant(kSeesThrough)]],
    depth2d<float> glassExitDepthTex [[texture(13), function_constant(kSeesThrough)]],
#if MACPOLY_VOLUMES
    constant SmokeLight& smokeLight [[buffer(8)]],
    texture3d<float> smokeMap [[texture(7)]],
#endif
    constant CloseShadow& closeShadow [[buffer(19), function_constant(kDrawnSurface)]],
    depth2d<float> closeShadowTex [[texture(18), function_constant(kDrawnSurface)]],
    constant WeatherCover& weatherCover [[buffer(20), function_constant(kWetGround)]],
    depth2d<float> weatherCoverTex [[texture(19), function_constant(kWetGround)]],
    sampler baseColorSampler [[sampler(0)]],
    sampler metallicRoughnessSampler [[sampler(1)]],
    sampler normalSampler [[sampler(2)]],
    sampler occlusionSampler [[sampler(3)]],
    sampler emissiveSampler [[sampler(4)]],
    sampler shadowSampler [[sampler(5)]],
    sampler hdriSampler [[sampler(6)]],
    sampler bakedLightSampler [[sampler(7)]],
    constant LampShadows& lampShadows [[buffer(21), function_constant(kLampShadows)]],
    depth2d_array<float> lampShadowTex [[texture(20), function_constant(kLampShadows)]],
    texture2d<float> mirrorTex [[texture(16), function_constant(kMirrorsPicture)]],
    depth2d<float> mirrorDepthTex [[texture(17), function_constant(kMirrorsPicture)]]
) {
#pragma METAL fp math_mode(relaxed)
    InstanceUniforms inst = instanceAt(instances, placements, in.instanceIndex);
    // 1. Sample base color & evaluate alpha cutoff
    float4 baseColor = mat.baseColorFactor * placementColor(inst);
    const CopyLook own = copyLook(kVariedCopies ? copyNumber(inst) : 0u, maps.drawn.z);
    baseColor.rgb *= own.color;
    const bool sized = !kPlainSurface && maps.closure.w > 0.0f && (mat.flags & kMatFlagMissingTexture) == 0u;
    RealSurface real;
    RealCover cover = { float4(0.0f, 0.0f, 0.0f, 1.0f), float3(0.0f) };
    if (sized) {
        float3x3 model = extractModel3x3(inst);
        float3 scale = max(float3(length(model[0]), length(model[1]), length(model[2])), 1e-9f);
        float3x3 axes = float3x3(model[0] / scale.x, model[1] / scale.y, model[2] / scale.z);
        float3 wx = dfdx(in.worldPos), wy = dfdy(in.worldPos);
        float2 ux = dfdx(in.uv), uy = dfdy(in.uv);
        float det = ux.x * uy.y - ux.y * uy.x;
        float turn = abs(det) > 1e-14f ? 1.0f / det : 0.0f;
        const RealSize size = realSize(maps.closure, tiles);
        real = realSurface(size, maps, baseColorTex, metallicRoughnessTex, normalTex,
                           in.localPos + own.slide * (kCopySlide * size.meters), dfdx(in.localPos), dfdy(in.localPos),
                           normalize(transpose(axes) * in.worldNormal), axes, scale,
                           in.uv + own.slide.xy * (kCopySlide * size.meters / max(size.unwrapped, 1e-6f)), ux, uy,
                           safeNormalize((wx * uy.y - wy * ux.y) * turn, axes[0]),
                           safeNormalize((wy * ux.x - wx * uy.x) * turn, axes[1]), -1.0f);
        if ((size.flags & kRealCovered) != 0u) {
            cover.tint = sampleSurfaceMap(emissiveTex, emissiveSampler, in.emissionUV, maps.emission, tiles);
            cover.film = sampleSurfaceMap(occlusionTex, occlusionSampler, in.occlusionUV, maps.occlusion, tiles).rgb;
            realCoverRelief(real, cover);
        }
    }
    if (kVariedCopies && !sized) {
        in.uv += own.slide.xy;
        in.normalUV += own.slide.xy;
        in.combinedUV += own.slide.xy;
        in.emissionUV += own.slide.xy;
        in.occlusionUV += own.slide.xy;
    }
    if (kPointColors) baseColor *= in.pointColor;
    if ((mat.flags & kMatFlagMissingTexture) != 0u) {
        baseColor.rgb = fallbackCheckerLinear(in.uv);
    } else if (sized) {
        baseColor *= real.color;
    } else if ((mat.flags & kMatFlagBaseColorTex) != 0u) {
        float4 texSample = sampleSurfaceMap(baseColorTex, baseColorSampler, in.uv, maps.base, tiles);
        baseColor *= texSample;
    }

    if (kAlphaCutout && (mat.flags & kMatFlagAlphaMask) != 0u) {
        if (baseColor.a < mat.emissiveFactor.w) {
            discard_fragment();
        }
    }

    const float opacity = (mat.flags & kMatBlend) != 0u ? saturate(baseColor.a) : 1.0f;

    // 2. Sample packed linear PBR channels (R = occlusion, G = roughness, B = metallic)
    float4 mrSample = float4(1.0f, 1.0f, 1.0f, 1.0f);
    if (sized) {
        mrSample.rgb = real.packed;
    } else if ((mat.flags & kMatFlagMetallicRoughnessTex) != 0u) {
        mrSample = sampleSurfaceMap(metallicRoughnessTex, metallicRoughnessSampler, in.combinedUV, maps.combined, tiles);
    }
    // Only a shade picture shades. The red of a gloss picture means nothing by itself, and final pictures leave it out too.
    float occlusionRaw = 1.0f;
    if ((mat.flags & kMatFlagOcclusionTex) != 0u) {
        occlusionRaw = sized && (realSize(maps.closure, tiles).flags & kRealPackedAO) != 0u
            ? real.packed.r : sampleSurfaceMap(occlusionTex, occlusionSampler, in.occlusionUV, maps.occlusion, tiles).r;
    }
    float metallic = saturate(mat.pbrParams.x * mrSample.b);
    float roughness = saturate(mat.pbrParams.y * mrSample.g);
    if (sized) {
        roughness = realRoughness(real, roughness, mat.pbrParams.z);
        float3 covered = baseColor.rgb;
        realCoverLook(cover, covered, roughness, metallic);
        baseColor.rgb = covered;
    }
    if (kVariedCopies && maps.drawn.z != 0u) {
        baseColor.rgb = saturate(baseColor.rgb);
        roughness = saturate(roughness * own.roughness);
    }
    float ao = mix(1.0f, occlusionRaw, saturate(mat.pbrParams.w));

    const float3 patternPos = in.localPos + own.slide * (kCopySlide / max(mat.patternScale, 0.01f));
    uint procPatternCode = kPlainSurface ? 0u : (mat.flags >> 8u) & 0xFFu;
    float3 procEmissive = float3(0.0f);
    if (procPatternCode != 0u) {
        float3 procAlbedo = baseColor.rgb;
        procEmissive = applyProceduralSurfacePattern(procPatternCode, mat.patternScale, patternPos, procAlbedo, roughness);
        baseColor.rgb = procAlbedo;
    }

    // 3. Geometric & tangent-space normal with parity-aware bitangent and double-sided flip
    float3 geomN = safeNormalize(in.worldNormal, float3(0.0f, 1.0f, 0.0f));
    float3 T = safeNormalize(in.worldTangent - dot(in.worldTangent, geomN) * geomN,
                             (abs(geomN.y) < 0.99f) ? normalize(cross(float3(0.0f, 1.0f, 0.0f), geomN))
                                                    : normalize(cross(float3(1.0f, 0.0f, 0.0f), geomN)));
    float3 B = cross(geomN, T) * in.tangentParity;
    if (maps.normal.x < 0xfffffffeu) {
        float3 px = dfdx(in.worldPos), py = dfdy(in.worldPos);
        float2 ux = dfdx(in.normalUV), uy = dfdy(in.normalUV);
        float det = ux.x * uy.y - ux.y * uy.x;
        // Each derivative subtracts two interpolated floats. Propagate their
        // rounding through the determinant before trusting its sign. Keep U
        // and V separate so a narrow, well-resolved island still has a basis.
        float2 span = abs(ux) + abs(uy);
        float2 error = (abs(in.normalUV) + span) * (2.0f * FLT_EPSILON);
        if (abs(det) > max(1e-14f, dot(span, error.yx))) {
            float3 rawT = (px * uy.y - py * ux.y) / det;
            float3 rawB = (py * ux.x - px * uy.x) / det;
            T = safeNormalize(rawT - geomN * dot(rawT, geomN), T);
            B = cross(geomN, T) * (dot(cross(geomN, T), rawB) < 0.0f ? -1.0f : 1.0f);
        }
    }
    const float3 flatN = geomN;
    bool softened = false;
    if (kSoftens && in.softEdges.y != 0u) {
        float3x3 model = extractModel3x3(inst);
        float3 scale = max(float3(length(model[0]), length(model[1]), length(model[2])), 1e-9f);
        geomN = softEdges(geomN, in.localPos / scale, scale, extractNormalMatrix(inst),
                          in.softEdges.x, in.softEdges.y, as_type<float>(in.softEdges.z),
                          0.5f * (length(dfdx(in.worldPos)) + length(dfdy(in.worldPos))), tiles);
        softened = dot(geomN, flatN) < 0.99999f;
        // Light from the whole width of the rounding that one pixel covers, so that a thin edge glints and does not burn.
        float3 nx = dfdx(geomN), ny = dfdy(geomN);
        if (softened) roughness = sqrt(sqrt(saturate(roughness * roughness * roughness * roughness + min(0.5f * (dot(nx, nx) + dot(ny, ny)), 0.18f))));
    }
    float3 N = geomN;
    if (sized) {
        float nScale = mat.pbrParams.z;
        if (!kPlainSurface && maps.skin.x > 0.0f) nScale *= abs(maps.skin.w) - 1.0f;
        N = realNormal(real, geomN, nScale);
        T = safeNormalize(real.across - N * dot(real.across, N), T);
        B = cross(N, T);
    } else if ((mat.flags & kMatFlagNormalTex) != 0u && (mat.flags & kMatFlagMissingTexture) == 0u) {
        float3 nTS = sampleSurfaceMap(normalTex, normalSampler, in.normalUV, maps.normal, tiles).xyz * 2.0f - 1.0f;
        nTS.xy *= mat.pbrParams.z;
        if (!kPlainSurface && maps.skin.x > 0.0f) nTS.xy *= abs(maps.skin.w) - 1.0f;
        N = safeNormalize(T * nTS.x + B * nTS.y + geomN * nTS.z, geomN);
    }
    // Lacquer lies over the relief of the material and rounds the edges with it.
    float3 coatN = geomN;
    geomN = flatN;
    if (!isFrontFacing) {
        N = -N;
        coatN = -coatN;
        geomN = -geomN;
    }
    if (procPatternCode != 0u) {
        N = applyProceduralSurfaceBump(procPatternCode, mat.patternScale, patternPos, inst.modelMatrix, N, geomN);
    }

    // Camera is at origin in camera-relative world coordinates!
    float3 V = safeNormalize(-in.worldPos, float3(0.0f, 0.0f, 1.0f));
    // A flat view looks the same way everywhere. Otherwise mirrors, and what glass shows, would bend.
    if (kMirrorsPicture || kSeesThrough || kShineOnly || mat.edgeTint.w > 0.0f) {
        const float4x4 clip = frame.viewProjMatrix;
        if (max3(abs(clip[0].w), abs(clip[1].w), abs(clip[2].w)) < 1e-6f) V = safeNormalize(float3(clip[0].z, clip[1].z, clip[2].z) * -1000.0f, V);
    }
    if (mat.edgeTint.w > 0.0f) {
        float x = 1.0f - saturate(abs(dot(N, V)));
        baseColor.rgb = mix(baseColor.rgb, mat.edgeTint.rgb, x*x*x*x*x);
    }

    // 4. Unlit Diagnostic Modes (T13 exact linear verification)
    if (frame.diagnosticMode == 1u) {
        return float4(baseColor.rgb, 1.0f);
    }
    if (frame.diagnosticMode == 2u) {
        return float4(occlusionRaw, roughness, metallic, 1.0f);
    }
    if (frame.diagnosticMode == 3u) {
        return float4(N * 0.5f + 0.5f, 1.0f);
    }
    if (frame.diagnosticMode == 4u) {
        return float4(in.uv.x, in.uv.y, 0.0f, 1.0f);
    }

    // 5. Solid Shading Mode (clean studio MatCap/headlamp shading)
    if (frame.shadingMode == 1u) {
        float3 clay = placementColor(inst).rgb;
        if (kPointColors) clay *= in.pointColor.rgb;
        float3 solidColor = studioLighting(frame, N, clay, in.mask, inst.selectionTint);
        float alphaOut = ((inst.flags & kInstFlagXRay) != 0u) ? 0.45f : opacity;
        return float4(solidColor * alphaOut, alphaOut);
    }

    // 5b. Drawn as in a hand-drawn film
    if (kDrawnSurface && maps.drawn.x != 0u) {
        const AnimeLook look = animeLook(maps.drawn.x, tiles);
        uint count = min(frame.lightCount, kMaxLights);
        // Lamps of a fire come last. The path tracers draw no firelight on drawn surfaces either, and one fire is several lamps.
        while (count > 0u && lights[count - 1u].spotParams.z < -0.5f) --count;
        const int key = animeKey(lights, count);
        float3x3 model = extractModel3x3(inst);
        float3 scale = max(float3(length(model[0]), length(model[1]), length(model[2])), 1e-9f);
        float3 n = animeNormal(look, N, in.localPos / scale, extractNormalMatrix(inst));
        float cast = 1.0f;
        if (look.tones > 1u && look.received > 0.0f && key >= 0 && lights[key].positionAndKind.w < 0.5f && lights[key].spotParams.z > 0.5f) {
            float3 L = animeToLight(lights, key, in.worldPos, V);
            float3 from = in.worldPos + L * animeReach(look, scale);
            bool known;
            cast = closeShadowCast(from, geomN, L, frame, closeShadow, closeShadowTex, shadowSampler, known);
            if (!known) {
                float3 arrives = sampleShadowPCF(from, geomN, L, in.position.xy, frame, shadowMapTex, clearShadowLight, clearShadowDepth, shadowSampler);
                cast = max(arrives.r, max(arrives.g, arrives.b));
            }
        }
        const float3 own = in.localPos / scale;
        const float bend = max(in.facetBend, max(animeBend(look, length(dfdx(in.worldNormal)), length(dfdx(own))), animeBend(look, length(dfdy(in.worldNormal)), length(dfdy(own)))));
        float3 color = animeSurface(look, baseColor.rgb, n, N, V, in.worldPos, in.localPos, sqrt(length(cross(dfdx(in.localPos), dfdy(in.localPos)))), length(fwidth(n)), bend,
                                    lights, count, key, 0xffffffffu, cast,
                                    kPointColors && (mat.flags & (kMatFlagAlphaMask | kMatBlend)) == 0u ? in.pointColor.a : 1.0f);
        float3 glow = mat.emissiveFactor.rgb;
        if ((mat.flags & kMatFlagEmissiveTex) != 0u && (mat.flags & kMatFlagMissingTexture) == 0u) {
            glow *= sampleSurfaceMap(emissiveTex, emissiveSampler, in.emissionUV, maps.emission, tiles).rgb;
        }
        color += glow;
        if (frame.fogColorAndDensity.w > 1e-6f) {
            float away = length(in.worldPos);
            color = mix(color, frame.fogColorAndDensity.rgb, computeHeightFogFactor(float3(0.0f), in.worldPos / max(away, 1e-5f), away,
                                                                                   frame.fogColorAndDensity, frame.fogHeightParams));
        }
        if (inst.selectionTint.a > 0.001f) color = mix(color, inst.selectionTint.rgb, inst.selectionTint.a);
        float shown = ((inst.flags & kInstFlagXRay) != 0u) ? 0.50f : opacity;
        return float4(color * shown, shown);
    }

    // A pixel can span most of a groom tube. Evaluate one representative
    // facing normal across that width instead of a different glint for
    // every side of the triangle. Along V the hair still follows its curl.
    float fiberCoverage = 0.0f;
    float3 fiberAxis = B;
    if (maps.closure.z > 0.0f) {
        float2 du = float2(dfdx(in.uv.x), dfdy(in.uv.x));
        float3 along = du.x * dfdy(in.worldPos) - du.y * dfdx(in.worldPos);
        float bend = max(length(dfdx(in.worldNormal)), length(dfdy(in.worldNormal)));
        fiberCoverage = smoothstep(0.18f, 1.1f, bend) * smoothstep(0.04f, 0.20f, length(du));
        if (fiberCoverage > 0.0f) {
            fiberAxis = safeNormalize(along, B);
            float3 across = V - dot(V, fiberAxis) * fiberAxis;
            float3 mean = safeNormalize(across, N);
            N = safeNormalize(mix(N, mean, 0.975f * fiberCoverage), N);
            T = safeNormalize(cross(fiberAxis, N), T);
            B = cross(N, T);
            roughness = mix(roughness, max(roughness, 0.54f), fiberCoverage);
        }
    }

    // 5c. Rain on the ground
    if (kWetGround && geomN.y > 0.3f) {
        float3 color = baseColor.rgb;
        wetSurface(weatherCover, weatherOpen(weatherCover, weatherCoverTex, in.worldPos), in.worldPos, geomN, N, color, roughness, metallic);
        baseColor.rgb = color;
    }

    // 6. Physically-Based GGX Metallic-Roughness + Extended PBR 2.0 (Clearcoat, Charlie Sheen, Transmission/IOR)
    float NdotV = max(dot(N, V), 1e-4f);
    float clearcoatFactor = kPlainSurface ? 0.0f : saturate(mat.clearcoatTransmissionParams.x);
    float clearcoatRoughness = max(saturate(mat.clearcoatTransmissionParams.y), 0.04f);
    float transmissionFactor = saturate(mat.clearcoatTransmissionParams.z);
    if (sized) transmissionFactor *= 1.0f - cover.film.b;
    float ior = max(mat.clearcoatTransmissionParams.w, 1.0f);
    float3 sheenColor = max(mat.sheenColorAndRoughness.rgb, float3(0.0f));
    float sheenRoughness = clamp(mat.sheenColorAndRoughness.w, 0.2f, 1.0f);
    float sheenMax = kPlainSurface ? 0.0f : max(sheenColor.r, max(sheenColor.g, sheenColor.b));
    const float3 fibers = sheenMax > 1e-5f ? sheenBalance(NdotV, sheenRoughness, sheenMax) : float3(1.0f, 1.0f, 0.0f);
    float sssFactor = kPlainSurface ? 0.0f : saturate(mat.subsurfaceColorAndFactor.w) * (1.0f - metallic) * (1.0f - transmissionFactor);
    float3 sssColor = max(mat.subsurfaceColorAndFactor.rgb, float3(0.02f));
    bool skin = !kPlainSurface && maps.skin.x > 0.0f;
    if (skin && maps.skin.w < 0.0f) sssFactor *= mrSample.r;

    float f0Dielectric = (ior - 1.0f) / (ior + 1.0f);
    f0Dielectric = f0Dielectric * f0Dielectric;
    float3 F0 = mix(float3(f0Dielectric), baseColor.rgb, metallic);
    float iridFactor = saturate(mat.iridescenceFactor);
    const bool film = iridFactor > 1e-4f;
    if (film) {
        float3 iridSpec = evalThinFilmIridescence(NdotV, clamp(mat.iridescenceThicknessNM, 100.0f, 1200.0f), 1.42f);
        float3 iridF0 = mix(iridSpec * 0.85f, F0 * iridSpec * 1.45f, metallic);
        F0 = mix(F0, clamp(iridF0, float3(0.02f), float3(1.0f)), iridFactor);
    }
    float clampedRoughness = max(roughness, 0.04f);
    float NdotV_cc = max(dot(coatN, V), 1e-4f);
    float3 Lo = float3(0.0f);

    // Only where to look. The search follows in a pass of its own, and the color after that.
    if (kShineOnly) {
        if (!isFrontFacing && transmissionFactor > 0.01f) return float4(0.0f);
        const float4 part = skyShare(NdotV, clampedRoughness, F0, baseColor.rgb, metallic, ior, film);
        const float3 fit = facetFit(NdotV_cc, clearcoatRoughness);
        const float own = max3(part.r, part.g, part.b) * mirrorFade(clampedRoughness);
        const float coat = clearcoatFactor > 1e-5f ? fresnelSchlick(fit.x, float3(0.04f)).r / (1.0f + fit.y) * clearcoatFactor * mirrorFade(clearcoatRoughness) : 0.0f;
        // Under a coat there are two mirrors. The one that shows more leads, and the other takes what it finds.
        const bool leads = coat > own;
        float3 way = reflect(-V, leads ? geomN : N);
        if (dot(way, geomN) <= 0.0f) way = reflect(way, geomN);
        // Next to nothing needs no search.
        const float trust = smoothstep(0.002f, 0.008f, max(own, coat));
        return float4(foldDirection(way), leads ? clearcoatRoughness : clampedRoughness, trust);
    }

    // Baked light takes the place of every lamp and the sky, as it does in a game. Glass has none.
    bool baked = !kPlainSurface && (frame.flags & kFrameBakedLight) != 0u && (mat.flags & kMatBakedLight) != 0u && transmissionFactor < 0.5f;
    if (baked) {
        Lo = baseColor.rgb * sampleSurfaceMap(bakedLightTex, bakedLightSampler, in.lightUV, maps.light, tiles).rgb * as_type<float>(maps.light.y);
    }
    // Light on the corners works the same way, without an image.
    if (kPointColors) {
        if ((frame.flags & kFrameBakedLight) != 0u && maps.pointColor.z != 0u && transmissionFactor < 0.5f) {
            baked = true;
            Lo = baseColor.rgb * in.pointLight;
        }
    }
    uint count = baked ? 0u : min(frame.lightCount, kMaxLights);
    bool shadowUsed = false;
    for (uint i = 0u; i < count; ++i) {
        LightUniform light = lights[i];
        uint kind = uint(light.positionAndKind.w + 0.5f);
        float3 lightColor = light.colorAndIntensity.rgb;
        float intensity = max(light.colorAndIntensity.w, 0.0f);
        if ((frame.flags & 8u) != 0u) intensity = radiantIntensity(kind, intensity, light.spotParams.xy);
        if (intensity <= 0.0f) {
            continue;
        }

        // Calibrated rectangles integrate the BRDF across the emitter. The
        // legacy single representative sample keeps its original attenuation.
        uint samples = kind == 3u && (frame.flags & 8u) != 0u ? 4u : 1u;
        intensity /= float(samples);
        float lampSeen = -1.0f; // what the shadow of a lamp lets through, looked up once for all its points
        for (uint tap = 0u; tap < samples; ++tap) {
            float3 L = float3(0.0f, 1.0f, 0.0f);
            float attenuation = 1.0f;
            float shadowFactor = 1.0f;
#if MACPOLY_VOLUMES
            const bool fire = light.spotParams.z < -0.5f;
            float flames = 0.0f;
#endif

            if (kind == 0u) {
                // Directional light (intensity in lux)
                L = safeNormalize(-light.directionAndRange.xyz, float3(0.0f, 1.0f, 0.0f));
                if (!shadowUsed && light.spotParams.z > 0.5f) {
                    shadowUsed = true;
                    // Nothing below uses the shadow on a side that faces away.
                    if (dot(N, L) <= 0.0f && sssFactor <= 1e-4f) { continue; }
                    float3 arrives = sampleShadowPCF(in.worldPos, geomN, L, in.position.xy, frame, shadowMapTex,
                                                     clearShadowLight, clearShadowDepth, shadowSampler);
                    // Colored glass colors the light. The brightest part stays in the shadow, which other parts of this loop use.
                    shadowFactor = max(arrives.r, max(arrives.g, arrives.b));
                    if (shadowFactor > 1e-4f) lightColor *= arrives / shadowFactor;
#if MACPOLY_VOLUMES
                    shadowFactor *= smokeShade(smokeLight, smokeMap, in.worldPos);
#endif
                }
            } else if (kind == 3u) {
                // V1.8 Real-Time Rect Area Light (representative closest point on rectangular softbox)
                float areaW = max(light.spotParams.x, 1e-3f);
                float areaH = max(light.spotParams.y, 1e-3f);
                float rollRad = light.spotParams.w;
                float3 areaDir = safeNormalize(light.directionAndRange.xyz, float3(0.0f, -1.0f, 0.0f));
                float3 baseT, baseB;
                makeOrthoBasis(areaDir, baseT, baseB);
                float cr = cos(rollRad);
                float sr = sin(rollRad);
                float3 areaRight = baseT * cr + baseB * sr;
                float3 areaUp = -baseT * sr + baseB * cr;

                float3 relP = in.worldPos - light.positionAndKind.xyz;
                float localX = clamp(dot(relP, areaRight), -areaW * 0.5f, areaW * 0.5f);
                float localY = clamp(dot(relP, areaUp), -areaH * 0.5f, areaH * 0.5f);
                if (samples == 4u) {
                    // Two-point Gauss-Legendre per emitter axis, on [-0.5, 0.5].
                    localX = ((tap & 1u) == 0u ? -1.0f : 1.0f) * 0.2886751346f * areaW;
                    localY = ((tap & 2u) == 0u ? -1.0f : 1.0f) * 0.2886751346f * areaH;
                }
                float3 closestPos = light.positionAndKind.xyz + areaRight * localX + areaUp * localY;
                float3 toLight = closestPos - in.worldPos;
                float distSq = max(dot(toLight, toLight), 1e-3f);
                float dist = sqrt(distSq);
                L = toLight / dist;
                float cosLight = max(dot(-L, areaDir), 0.0f);
                attenuation = (cosLight * areaW * areaH) / max(distSq + (samples == 4u ? 0.0f : 0.25f * areaW * areaH), 1e-3f);
                float range = light.directionAndRange.w;
                if (range > 0.0f) {
                    float ratio = dist / range;
                    float r2 = ratio * ratio;
                    float window = saturate(1.0f - r2 * r2);
                    attenuation *= window * window;
                }
            } else {
                // Point (1) or Spot (2) light (intensity in candela)
                float3 toLight = light.positionAndKind.xyz - in.worldPos;
                float distSq = max(dot(toLight, toLight), 1e-4f);
                float dist = sqrt(distSq);
                L = toLight / dist;
                attenuation = 1.0f / distSq;
#if MACPOLY_VOLUMES
                // Light of flames, which are wide.
                if (fire) {
                    attenuation = 1.0f / (distSq + light.spotParams.w);
                    flames = light.spotParams.w * attenuation;
                    // Among the flames, light also comes from those in front of a surface that faces away from their middle. The 2 fits
                    // rays through the flames of a campfire, on its logs and on the ground.
                    L = safeNormalize(toLight + geomN * (2.0f * light.spotParams.w * attenuation * sqrt(light.spotParams.w)), geomN);
                }
#endif

                float range = light.directionAndRange.w;
                if (range > 0.0f) {
                    float ratio = dist / range;
                    float r2 = ratio * ratio;
                    float r4 = r2 * r2;
                    float window = saturate(1.0f - r4);
                    attenuation *= window * window;
                }

                if (kind == 2u) {
                    float3 spotAxis = safeNormalize(light.directionAndRange.xyz, float3(0.0f, -1.0f, 0.0f));
                    attenuation *= spotFalloff(light.spotParams.xy, L, spotAxis, (frame.flags & 8u) != 0u, dot(toLight, toLight) < distSq);
                }
            }

            float rawNdotL = dot(N, L);
            float NdotL = max(rawNdotL, 0.0f);
            if (attenuation <= 0.0f || (NdotL <= 0.0f && sssFactor <= 1e-4f)) {
                continue;
            }

            if (kLampShadows && kind != 0u && light.spotParams.z > 0.5f) {
                if (lampSeen < 0.0f) {
                    lampSeen = lampShadow(lampShadows, uint(light.spotParams.z) - 1u, lampShadowTex, shadowSampler, in.worldPos, geomN, in.position.xy);
                }
                shadowFactor *= lampSeen;
                if (shadowFactor <= 1e-4f) { continue; }
            }

            // Relief on a side that faces away from the light must not catch it.
            if (sized) shadowFactor *= smoothstep(0.0f, 0.12f, dot(geomN, L));
            float3 radiance = lightColor * (intensity * attenuation * shadowFactor);
            float3 directContrib = float3(0.0f);

            if (NdotL > 0.0f) {
                float3 H = safeNormalize(V + L, N);
                float NdotH = max(dot(N, H), 0.0f);
                float HdotV = max(dot(H, V), 0.0f);

#if MACPOLY_VOLUMES
                const float lobe = fire ? smokeLobe(clampedRoughness, flames) : clampedRoughness;
#else
                const float lobe = clampedRoughness;
#endif
                float D = !kPlainSurface && maps.closure.x > 0.0f
                    ? surfaceDistribution(N, T, B, H, lobe, maps.closure.x)
                    : distributionGGX(NdotH, lobe);
                float G = geometrySmith(NdotV, NdotL, clampedRoughness);
                float3 F = film ? fresnelSchlick(HdotV, F0) : surfaceFresnel(HdotV, baseColor.rgb, metallic, ior);

                float3 kS = F;
                float3 kD = (1.0f - kS) * (1.0f - metallic) * (1.0f - transmissionFactor);

                float3 diffuse = (kD * baseColor.rgb) / kPI;
                float3 specular = (D * G * F) / max(4.0f * NdotV * NdotL, 1e-5f);
#if MACPOLY_VOLUMES
                // Smooth surfaces show flames as they are drawn, as in the path tracers.
                if (fire) specular *= mix(light.directionAndRange.x, 1.0f, smokeAway(roughness));
#endif
                float3 brdf = diffuse + specular;

                // Charlie velvet sheen lobe
                if (sheenMax > 1e-5f) {
                    float Dsh = distributionCharlie(NdotH, sheenRoughness);
                    float Vsh = visibilityAshikhmin(NdotV, NdotL);
                    brdf = brdf * fibers.y + sheenColor * (Dsh * Vsh * fibers.x);
                }

                directContrib = brdf * NdotL;
                if (fiberCoverage > 0.0f) {
                    // Adapt ptFiberDirect to one raster sample across the fiber.
                    // Redistribute energy into pigment for unresolved subpixel glints.
                    float r = saturate(maps.closure.z);
                    float a = dot(fiberAxis, H) / mix(0.055f, 0.46f, r);
                    float stripe = exp(-0.5f * a * a) * (1.0f - 0.7f * r);
                    float retro = pow(saturate(dot(L, V)), 6.0f);
                    float3 pigment = saturate(baseColor.rgb);
                    float3 strand = 0.66f * pigment + 0.14f * retro * sqrt(pigment)
                                  + stripe * (0.07f + 0.13f * pigment);
                    directContrib = mix(directContrib, strand * (NdotL / kPI), 0.78f * fiberCoverage);
                }

                // GGX clearcoat specular lobe (IOR 1.5, Fresnel attenuation of base layer)
                if (clearcoatFactor > 1e-5f) {
                    float NdotL_cc = max(dot(coatN, L), 0.0f);
                    float NdotH_cc = max(dot(coatN, H), 0.0f);
                    float Fc = fresnelSchlick(HdotV, float3(0.04f)).r * clearcoatFactor;
#if MACPOLY_VOLUMES
                    float Dc = distributionGGX(NdotH_cc, fire ? smokeLobe(clearcoatRoughness, flames) : clearcoatRoughness);
#else
                    float Dc = distributionGGX(NdotH_cc, clearcoatRoughness);
#endif
                    float Gc = geometrySmith(NdotV_cc, max(NdotL_cc, 1e-4f), clearcoatRoughness);
                    float ccSpec = (Dc * Gc * Fc) / max(4.0f * NdotV_cc * max(NdotL_cc, 1e-4f), 1e-5f);
#if MACPOLY_VOLUMES
                    if (fire) ccSpec *= mix(light.directionAndRange.x, 1.0f, smokeAway(clearcoatRoughness));
#endif
                    directContrib = directContrib * (1.0f - Fc) + float3(ccSpec) * NdotL_cc;
                }
            }

            // V4.1 Physically-Based Subsurface Scattering (wrap diffuse terminator + view-dependent backlit translucency)
            if (skin && sssFactor > 1e-4f) {
                // A shadowed diffuse wrap while editing. Thickness needs traced geometry.
                float3 width = min(maps.skin.xyz * 100.0f, float3(0.65f));
                float3 wrap = saturate((rawNdotL + width) / (1.0f + width));
                float3 fill = max(wrap - NdotL, float3(0.0f));
                directContrib += baseColor.rgb * sssColor * fill * (sssFactor / kPI);
            } else if (sssFactor > 1e-4f) {
                float wrap = sssFactor * 0.65f;
                float wrapDiff = saturate((rawNdotL + wrap) / (1.0f + wrap));
                float terminator = pow(saturate(1.0f - abs(rawNdotL)), 2.0f) * wrapDiff;
                float3 Hback = safeNormalize(L + N * 0.35f, L);
                float backTrans = pow(saturate(dot(V, -Hback)), 3.0f) * sssFactor * 0.85f;
                // Where the surface faces the light, a shadow takes the glow with it. From behind, thin parts keep glowing.
                float shaded = mix(0.35f, 1.0f, smoothstep(0.0f, 0.2f, dot(geomN, L)));
                float3 sssRad = lightColor * (intensity * attenuation * mix(1.0f, shadowFactor, shaded));
                Lo += (sssColor * baseColor.rgb * terminator * 0.42f + sssColor * backTrans * 0.55f) / kPI * sssRad;
            }

            Lo += directContrib * radiance;
        }

    }

    // 7. HDRI Environment Diffuse Irradiance + Roughness-Driven Specular IBL + Clearcoat/Sheen/Transmission
    float ambientIntensity = baked ? 0.0f : frame.hdriParams.w;
    float rotRad = frame.hdriParams.x;
    bool skyboxVisible = (frame.hdriParams.z > 0.5f);

    // Match traced sky misses. A polished surface reflects the visible sky even
    // when ambient fill is off. Only matte light gets the full night lift.
    const bool surfaceSky = !baked && (frame.flags & kFrameSurfaceSky) != 0u;
    const float glossSky = surfaceSky ? max(ambientIntensity, skyboxVisible ? 1.0f : 0.25f) : ambientIntensity;
    if (glossSky > 0.0f || (!baked && (kScreenMirror || (transmissionFactor > 1e-5f && (skyboxVisible || kSeesThrough))))) {
        float4 share = skyShare(NdotV, clampedRoughness, F0, baseColor.rgb, metallic, ior, film);
        float3 kDenv = (1.0f - (film ? share.rgb : share.www)) * (1.0f - metallic) * (1.0f - transmissionFactor);

        float3 envDiff = skyDiffuse(hdriTex, skyLightTex, hdriSampler, N, rotRad);
        float3 R = reflect(-V, N);
        float3 envSpec = skyReflection(hdriTex, skyLightTex, hdriSampler, skyLean(R, N, NdotV, clampedRoughness), clampedRoughness, rotRad);

        float3 soft = kDenv * baseColor.rgb;
        // Cloth fibers catch the soft light, most of all at the edge, and shade what lies below them.
        if (sheenMax > 1e-5f) {
            soft = soft * fibers.y + sheenColor * (fibers.z * (1.0f - transmissionFactor));
            share.rgb *= fibers.y;
        }
        float3 mirrored = float3(0.0f); // light found in a picture, which already holds its own surroundings
        float4 found = float4(0.0f);
        if (kMirrorsPicture) {
            found = mirrorFound(mirrorTex, mirrorDepthTex, in.position, frame.viewportParams.xy);
            if (kClearMirror && !isFrontFacing) found = float4(0.0f);
            const float shows = mirrorFade(clampedRoughness);
            mirrored = found.rgb * share.rgb * shows;
            envSpec *= 1.0f - found.a * shows;
        }
        // Eyes used to the dark see matte things by a night sky's light. Mirrors go on showing the sky as it is.
        const float night = frame.envSkyColor.x;
        const float matteSky = ambientIntensity * night;
        const float specSky = mix(glossSky, matteSky, smoothstep(0.3f, 0.7f, clampedRoughness));
        float3 iblBase = (soft * envDiff * matteSky + envSpec * share.rgb * specSky) * ao;
        if (!skin && sssFactor > 1e-4f && ambientIntensity > 0.0f) {
            float3 envBack = skyDiffuse(hdriTex, skyLightTex, hdriSampler, -N, rotRad);
            iblBase += sssColor * envBack * (sssFactor * 0.24f * ambientIntensity * night);
        }

        // Fresnel-weighted transmission / glass blend with refracted HDRI environment lookup
        if (transmissionFactor > 1e-5f) {
            float eta = 1.0f / ior;
            float3 refrDir = refract(-V, N, eta);
            if (dot(refrDir, refrDir) < 1e-6f) {
                // Total internal reflection fallback
                refrDir = R;
            }
            float4 seen = float4(0.0f);
            float deep = -1.0f;
            if (kSeesThrough) {
                seen = lightThroughGlass(frame, clearScene, behindTex, behindDepthTex, glassExitTex, glassExitDepthTex,
                                         in.worldPos, in.position, V, N, geomN, isFrontFacing, clearOwner(inst), ior, clampedRoughness, refrDir, deep);
            }
            // With a tint depth, thin places let light through nearly unchanged and deep ones get dark.
            const float tintDepth = as_type<float>(maps.pointColor.y);
            float3 tint = tintDepth > 0.0f && deep >= 0.0f ? pow(clamp(baseColor.rgb, 1e-3f, 1.0f), deep / tintDepth) : baseColor.rgb;
            // Light bends less than it bounces, so it spreads less. The factor is the one closest to the ray tracer.
            float3 refrEnv = skyReflection(hdriTex, skyLightTex, hdriSampler, refrDir, clampedRoughness * 0.45f, rotRad);
            float3 Ftrans = fresnelSchlick(NdotV, float3(f0Dielectric));
            float transScale = skyboxVisible && (frame.flags & 8u) == 0u ? max(ambientIntensity, 1.0f) : ambientIntensity;
            float3 through = mix(refrEnv * transScale, seen.rgb, seen.w);
            float3 transmitted = through * tint * (1.0f - Ftrans) * (1.0f - metallic) * transmissionFactor;
            // Ensure specular reflection on glass stays bright at grazing angles
            float3 glassRefl = envSpec * Ftrans * (1.0f - metallic) * transmissionFactor * max(transScale - (surfaceSky ? specSky : ambientIntensity), 0.0f);
            iblBase += transmitted + glassRefl;
        }

        // Clearcoat IBL specular reflection with Fresnel attenuation of base IBL
        if (clearcoatFactor > 1e-5f && (glossSky > 0.0f || (kScreenMirror && !baked))) {
            float3 coat = facetFit(NdotV_cc, clearcoatRoughness);
            float coatShare = fresnelSchlick(coat.x, float3(0.04f)).r / (1.0f + coat.y) * clearcoatFactor;
            float coatShade = fresnelSchlick(NdotV_cc, float3(0.04f)).r * clearcoatFactor;
            float3 Rcc = reflect(-V, coatN);
            float3 envSpecCC = skyReflection(hdriTex, skyLightTex, hdriSampler, skyLean(Rcc, coatN, NdotV_cc, clearcoatRoughness), clearcoatRoughness, rotRad);
            if (kMirrorsPicture) {
                const float shows = mirrorFade(clearcoatRoughness);
                mirrored = mirrored * (1.0f - coatShade) + found.rgb * (coatShare * shows);
                envSpecCC *= 1.0f - found.a * shows;
            }
            iblBase = iblBase * (1.0f - coatShade) + envSpecCC * (coatShare * ao * mix(glossSky, matteSky, smoothstep(0.3f, 0.7f, clearcoatRoughness)));
        }

        Lo += iblBase + mirrored;
    }

    // 8. Emissive
    float3 emissive = mat.emissiveFactor.rgb;
    if ((mat.flags & kMatFlagEmissiveTex) != 0u && (mat.flags & kMatFlagMissingTexture) == 0u) {
        emissive *= sampleSurfaceMap(emissiveTex, emissiveSampler, in.emissionUV, maps.emission, tiles).rgb;
    }
    Lo += emissive + procEmissive; // The glow image colors the material's own glow, not the pattern's, as in final pictures.

    // Homogeneous single-slab attenuation, with a grazing-angle fiber lobe.
    if (maps.closure.y > 0) {
        float transmittance = exp(-maps.closure.y / max(0.05f, abs(dot(N, V))));
        Lo = mix(baseColor.rgb * ambientIntensity, Lo, transmittance);
    }
    if (maps.closure.z > 0) {
        float fiber = pow(saturate(1.0f - abs(dot(T, V))), 1.0f / max(0.02f, maps.closure.z));
        if (fiberCoverage > 0.0f) {
            // Average this lobe across the projected width of a cylinder.
            // At location x in [0,1], |T.V| = x * sin(view angle to axis).
            float k = length(cross(fiberAxis, V));
            float p = 1.0f + 1.0f / max(0.02f, maps.closure.z);
            float mean = k < 1e-4f ? 1.0f : (1.0f - pow(saturate(1.0f - k), p)) / (k * p);
            fiber = mix(fiber, saturate(mean), fiberCoverage);
        }
        Lo += baseColor.rgb * fiber * 0.25f;
    }

    // 8b. V2.9 Physically-Based Analytical Exponential Height Fog
    if (frame.fogColorAndDensity.w > 1e-6f) {
        float fragDist = length(in.worldPos);
        float3 viewRay = (fragDist > 1e-5f) ? (in.worldPos / fragDist) : float3(0.0f, 0.0f, -1.0f);
        float fogF = computeHeightFogFactor(float3(0.0f), viewRay, fragDist, frame.fogColorAndDensity, frame.fogHeightParams);
        Lo = mix(Lo, frame.fogColorAndDensity.rgb, fogF);
    }

    // 9. Optional viewport selection tint (always 0 in offscreen final render)
    if (inst.selectionTint.a > 0.001f) {
        Lo = mix(Lo, inst.selectionTint.rgb, inst.selectionTint.a);
    }

    float alphaOut = ((inst.flags & kInstFlagXRay) != 0u) ? 0.50f : opacity;
    return float4(Lo * alphaOut, alphaOut);
}

// ============================================================================
// 3. Wireframe Pass
// ============================================================================

struct SculptTintVaryings {
    float4 position [[position]];
    float mask;
    float faceSet [[flat]];
};

vertex SculptTintVaryings sculpt_tint_vertex(
    uint vid [[vertex_id]], uint iid [[instance_id]],
    device const PGDisplayVertexMSL* vertices [[buffer(0)]],
    constant FrameUniforms& frame [[buffer(1)]],
    constant InstanceUniforms* instances [[buffer(2)]],
    device const Placement* placements [[buffer(5)]]
) {
    InstanceUniforms inst = instanceAt(instances, placements, iid);
    PGDisplayVertexMSL v = vertices[vid];
    SculptTintVaryings out;
    out.position = frame.viewProjMatrix * (inst.modelMatrix * float4(float3(v.position), 1.0f));
    out.position.z = max(0.0f, out.position.z - 0.0001f * out.position.w);
    out.mask = maskOf(v.mask);
    out.faceSet = faceSetOf(v.mask);
    return out;
}

// amount.x is the opacity of a full mask, amount.y that of a face set. The colors match FaceSetSummary.
fragment float4 sculpt_tint_fragment(SculptTintVaryings in [[stage_in]], constant float2& amount [[buffer(0)]]) {
    float hue = fract(in.faceSet * 0.61803398875f) * 6.0f;
    float3 k = fmod(float3(5.0f, 3.0f, 1.0f) + hue, 6.0f);
    float3 color = 1.0f - 0.75f * saturate(min(k, 4.0f - k));
    float set = in.faceSet > 0.5f ? amount.y : 0.0f, mask = saturate(in.mask) * amount.x;
    float alpha = mask + set * (1.0f - mask);
    return alpha > 0.0f ? float4(color * (set * (1.0f - mask) / alpha) + float3(0.10f, 0.09f, 0.12f) * (mask / alpha), alpha) : float4(0.0f);
}

struct WireVaryings {
    float4 position [[position]];
    float4 color;
};

vertex WireVaryings wireframe_vertex_instanced(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    device const PGDisplayVertexMSL* vertices [[buffer(0)]],
    constant FrameUniforms& frame [[buffer(1)]],
    constant InstanceUniforms* instances [[buffer(2)]],
    device const Placement* placements [[buffer(5)]]
) {
    InstanceUniforms inst = instanceAt(instances, placements, iid);
    PGDisplayVertexMSL v = vertices[vid];
    float4 worldPos4 = inst.modelMatrix * float4(float3(v.position), 1.0f);
    float4 clipPos = frame.viewProjMatrix * worldPos4;
    // Tiny depth nudge toward camera so wireframe overlays cleanly over solid faces
    clipPos.z = max(0.0f, clipPos.z - 0.00015f * clipPos.w);

    float4 wireColor = float4(0.18f, 0.20f, 0.24f, 0.90f);
    if ((inst.flags & kInstFlagInvalidModifier) != 0u) {
        wireColor = float4(0.95f, 0.20f, 0.20f, 1.0f);
    } else if ((inst.flags & kInstFlagActive) != 0u) {
        wireColor = float4(1.0f, 0.62f, 0.14f, 1.0f);
    } else if ((inst.flags & kInstFlagSelected) != 0u) {
        wireColor = float4(0.95f, 0.48f, 0.12f, 1.0f);
    } else if (inst.selectionTint.a > 0.001f) {
        wireColor = float4(inst.selectionTint.rgb, inst.selectionTint.a);
    }

    WireVaryings out;
    if ((inst.flags & kInstFlagOutlineOnly) != 0u &&
        (inst.flags & (kInstFlagSelected | kInstFlagInvalidModifier)) == 0u) {
        out.position = float4(0, 0, -1, 1);
        out.color = float4(0);
        return out;
    }
    out.position = clipPos;
    out.color = wireColor;
    return out;
}

fragment float4 wireframe_fragment(WireVaryings in [[stage_in]]) {
    return in.color;
}

// ============================================================================
// 4. Editor Overlay Pass (Grid, Axes, Gizmos, Icons, Edit Cage, Points)
// ============================================================================

struct OverlayVaryings {
    float4 position [[position]];
    float4 color;
    float pointSize [[point_size]];
};

vertex OverlayVaryings overlay_vertex(
    uint vid [[vertex_id]],
    device const OverlayVertex* vertices [[buffer(0)]],
    constant FrameUniforms& frame [[buffer(1)]]
) {
    OverlayVertex v = vertices[vid];
    float4 clipPos = frame.viewProjMatrix * float4(v.position.xyz, 1.0f);
    OverlayVaryings out;
    out.position = clipPos;
    out.color = v.color;
    out.pointSize = max(v.position.w * frame.viewportParams.z, 1.0f);
    return out;
}

fragment float4 overlay_fragment(OverlayVaryings in [[stage_in]]) {
    return in.color;
}

fragment float4 overlay_point_fragment(
    OverlayVaryings in [[stage_in]],
    float2 pointCoord [[point_coord]]
) {
    float2 centered = pointCoord * 2.0f - 1.0f;
    float r2 = dot(centered, centered);
    if (r2 > 1.0f) {
        discard_fragment();
    }
    return in.color;
}

// ============================================================================
// 5. Offscreen ID Pick Pass (R32Uint)
// ============================================================================

struct PickVaryings {
    float opacity [[flat]];
    float4 position [[position]];
    float2 uv;
    uint outID [[flat]];
};

vertex PickVaryings pick_vertex_instanced(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    device const PGDisplayVertexMSL* vertices [[buffer(0)]],
    constant FrameUniforms& frame [[buffer(1)]],
    constant InstanceUniforms* instances [[buffer(2)]],
    device const Placement* placements [[buffer(5)]],
    device const float2* coordinates [[buffer(6)]],
    constant SurfaceMapUniforms& maps [[buffer(7)]]
) {
    InstanceUniforms inst = instanceAt(instances, placements, iid);
    PGDisplayVertexMSL v = vertices[vid];
    float4 worldPos4 = inst.modelMatrix * float4(float3(v.position), 1.0f);
    PickVaryings out;
    out.opacity = placementColor(inst).a;
    out.position = frame.viewProjMatrix * worldPos4;
    out.uv = mapUV(maps.base, vid, float2(v.uv), coordinates);
    if (inst.pickMode == 1u) {
        out.outID = v.faceIDLo;
    } else if (inst.pickMode == 2u) {
        out.outID = v.vertexIDLo;
    } else {
        out.outID = inst.pickID;
    }
    return out;
}

fragment uint pick_fragment(
    PickVaryings in [[stage_in]],
    constant MaterialUniforms& mat [[buffer(3)]],
    device const uint2* tiles [[buffer(6)]],
    constant SurfaceMapUniforms& maps [[buffer(7)]],
    texture2d_array<float> baseColorTex [[texture(0)]],
    sampler baseColorSampler [[sampler(0)]]
) {
    if ((mat.flags & (kMatFlagAlphaMask | kMatBlend)) != 0u) {
        float alpha = mat.baseColorFactor.a * in.opacity;
        if ((mat.flags & kMatFlagBaseColorTex) != 0u) {
            alpha *= sampleSurfaceMap(baseColorTex, baseColorSampler, in.uv, maps.base, tiles).a;
        }
        if (alpha < ((mat.flags & kMatBlend) != 0u ? 0.001f : mat.emissiveFactor.w)) {
            discard_fragment();
        }
    }
    return in.outID;
}

// ============================================================================
// 6. Fullscreen Linear Accumulation & Exposure / ToneMap / sRGB Resolve Pass
// ============================================================================

struct FullscreenVaryings {
    float4 position [[position]];
    float2 uv;
};

vertex FullscreenVaryings fullscreen_vertex(uint vid [[vertex_id]]) {
    float2 positions[3] = {
        float2(-1.0f, -1.0f),
        float2( 3.0f, -1.0f),
        float2(-1.0f,  3.0f)
    };
    float2 uvs[3] = {
        float2(0.0f, 1.0f),
        float2(2.0f, 1.0f),
        float2(0.0f, -1.0f)
    };
    FullscreenVaryings out;
    out.position = float4(positions[vid], 0.0f, 1.0f);
    out.uv = uvs[vid];
    return out;
}

// ============================================================================
// Sunbeams in haze and fog
// ============================================================================

struct ShaftUniforms {
    float4 sun;    // rgb = light of the sun, w = strength of the beams
    float4 toSun;  // xyz = direction to the sun, w = 1 when an empty background stays clear
};

// How strongly haze sends sunlight on toward the eye: half evenly, half forward. Realistic uses the same rule (ptHazePhase).
inline float hazePhase(float cosine) {
    const float g = 0.6f;
    return (0.5f + 0.5f * (1.0f - g * g) / pow(max(1.0f + g * g - 2.0f * g * cosine, 1e-3f), 1.5f)) / (4.0f * kPI);
}

// Half the size of the picture. Walks along the view through the haze and asks the shadow pictures where the sun gets in.
// rgb = what the haze gains or loses, w = how far the view goes.
kernel void shaft_gather_kernel(
    uint2 gid [[thread_position_in_grid]],
    constant FrameUniforms& frame [[buffer(0)]],
    constant ShaftUniforms& shaft [[buffer(1)]],
    texture2d<float, access::read> depthIn [[texture(0)]],
    texture2d<float, access::write> out [[texture(1)]],
    depth2d_array<float> shadowMap [[texture(2)]],
    texture2d_array<float> clearLight [[texture(14)]],
    texture2d_array<float> clearDepth [[texture(15)]],
    sampler shadowSampler [[sampler(0)]]
) {
    if (gid.x >= out.get_width() || gid.y >= out.get_height()) return;
    const uint2 full = uint2(depthIn.get_width(), depthIn.get_height());
    const uint2 pixel = min(gid * 2u, full - 1u);
    const float z = depthIn.read(pixel).r;
    const bool sky = z >= 1.0f;
    const float3 place = clearToWorld(frame, (float2(pixel) + 0.5f) / float2(full), sky ? 0.5f : z);
    const float3 ray = safeNormalize(place, float3(0.0f, 0.0f, -1.0f));
    // The haze in front of the sky counts as this deep everywhere.
    const float reach = sky ? 60.0f : length(place);
    const float total = computeHeightFogFactor(float3(0.0f), ray, reach, frame.fogColorAndDensity, frame.fogHeightParams);
    if (total < 1e-4f || (sky && shaft.toSun.w > 0.5f)) {
        out.write(float4(0.0f, 0.0f, 0.0f, reach), gid);
        return;
    }
    // Only this part of the way lies in the shadow pictures. The sun shines everywhere else.
    const float3 start = shadowPlace(frame, float3(0.0f)), step = shadowPlace(frame, ray) - start;
    const float3 inverse = 1.0f / select(step, float3(1e-9f), abs(step) < 1e-9f);
    const float3 a = -start * inverse, b = (1.0f - start) * inverse, low = min(a, b), high = max(a, b);
    const float from = clamp(max(low.x, max(low.y, low.z)), 0.0f, reach), to = clamp(min(high.x, min(high.y, high.z)), from, reach);
    float3 lit = float3(total);
    if (to - from > 1e-4f * reach) {
        float before = computeHeightFogFactor(float3(0.0f), ray, from, frame.fogColorAndDensity, frame.fogHeightParams);
        lit = float3(before + total - computeHeightFogFactor(float3(0.0f), ray, to, frame.fogColorAndDensity, frame.fogHeightParams));
        // Neighbors look at different places, and the next step takes their average. Pictures that are averaged look at other places
        // again. They differ by a part of a pixel, which picks these.
        const float shift = fract(dot(float2(gid), float2(0.7548777f, 0.5698403f)) + 0.5f * frame.viewportParams.z * frame.viewportParams.x);
        const uint looks = 14u;
        for (uint i = 0u; i < looks; ++i) {
            // Shorter steps near the eye, where beams are thin in the picture.
            const float next = from + (to - from) * pow(float(i + 1u) / float(looks), 1.4f);
            const float upTo = computeHeightFogFactor(float3(0.0f), ray, next, frame.fogColorAndDensity, frame.fogHeightParams);
            const float share = upTo - before;
            before = upTo;
            if (share <= 0.0f) continue;
            const float3 p = start + step * (from + (to - from) * pow((float(i) + shift) / float(looks), 1.4f));
            float2 uv = p.xy;
            uint layer = 0u;
            for (uint k = 0u; k < 2u; ++k) {
                const float4 one = frame.shadowWindows[k];
                if (one.z > 0.0f && all(abs((p.xy - one.xy) * one.z - 0.5f) < 0.495f)) {
                    uv = (p.xy - one.xy) * one.z;
                    layer = k + 1u;
                    break;
                }
            }
            float3 sun = float3(shadowMap.sample_compare(shadowSampler, uv, layer, p.z - frame.shadowParams.z, level(0)));
            if (frame.shadowUse.z > 0.5f && sun.x > 0.0f) sun *= clearShadow(clearLight, clearDepth, uv, p.z - frame.shadowParams.z, layer);
            lit += sun * share;
        }
    }
    const float3 gain = shaft.sun.rgb * hazePhase(dot(ray, shaft.toSun.xyz)) * lit;
    const float3 loss = 0.5f * frame.fogColorAndDensity.rgb * max(total - lit, 0.0f);
    out.write(float4(clamp((gain - loss) * shaft.sun.w, -6e4f, 6e4f), min(reach, 6e4f)), gid);
}

// How much two places count as neighbors by their distance. Never quite zero, so that thin things take the nearest there is.
inline float shaftNear(float one, float other) { return exp(-10.0f * abs(one - other) / max(min(one, other), 1e-3f)) + 1e-4f; }

// The average of the neighbors, with less of the outer ones. An even one leaves stripes on walls that run away from the eye.
kernel void shaft_soft_kernel(
    uint2 gid [[thread_position_in_grid]],
    texture2d<float, access::read> in [[texture(0)]],
    texture2d<float, access::write> out [[texture(1)]]
) {
    if (gid.x >= out.get_width() || gid.y >= out.get_height()) return;
    const int2 last = int2(out.get_width() - 1u, out.get_height() - 1u);
    const float away = in.read(gid).w;
    float4 sum = float4(0.0f);
    for (int y = -2; y <= 2; ++y) {
        for (int x = -2; x <= 2; ++x) {
            const float4 one = in.read(uint2(clamp(int2(gid) + int2(x, y), int2(0), last)));
            const float share = (abs(x) == 2 ? 0.5f : 1.0f) * (abs(y) == 2 ? 0.5f : 1.0f);
            sum += float4(one.rgb, 1.0f) * (share * shaftNear(one.w, away));
        }
    }
    out.write(float4(sum.rgb / sum.w, away), gid);
}

// Lays the beams over the picture at full size. The pipeline adds them.
fragment float4 shaft_fragment(
    FullscreenVaryings in [[stage_in]],
    constant FrameUniforms& frame [[buffer(0)]],
    texture2d<float, access::read> depthIn [[texture(0)]],
    texture2d<float, access::read> beams [[texture(1)]]
) {
    const uint2 pixel = uint2(in.position.xy);
    const float z = depthIn.read(min(pixel, uint2(depthIn.get_width(), depthIn.get_height()) - 1u)).r;
    const float2 full = float2(depthIn.get_width(), depthIn.get_height());
    const float away = z >= 1.0f ? 60.0f : length(clearToWorld(frame, (float2(pixel) + 0.5f) / full, z));
    const float2 at = float2(pixel) * 0.5f, corner = floor(at), part = at - corner;
    const int2 last = int2(beams.get_width() - 1u, beams.get_height() - 1u);
    float4 sum = float4(0.0f);
    for (uint k = 0u; k < 4u; ++k) {
        const int2 next = int2(int(k & 1u), int(k >> 1u));
        const float4 one = beams.read(uint2(clamp(int2(corner) + next, int2(0), last)));
        const float2 weight = mix(1.0f - part, part, float2(next));
        sum += float4(one.rgb, 1.0f) * ((weight.x * weight.y + 1e-4f) * shaftNear(one.w, away));
    }
    return float4(sum.rgb / sum.w, 0.0f);
}

fragment float4 accumulate_linear_fragment(
    FullscreenVaryings in [[stage_in]],
    constant ResolveUniforms& resolve [[buffer(0)]],
    texture2d<float> sampleHDR [[texture(0)]]
) {
    uint2 coord = uint2(in.position.xy);
    float4 sampleVal = sampleHDR.read(coord);
    return sampleVal * resolve.sampleWeight;
}

// The brightest value in each square of 16 by 16 pixels. Glare comes only from very bright pixels, so the resolve pass can
// leave out its many reads wherever none are near.
constant int kBrightTile = 16;

kernel void bright_tiles_kernel(
    uint2 tile [[thread_position_in_grid]],
    texture2d<float, access::read> picture [[texture(0)]],
    texture2d<float, access::write> tiles [[texture(1)]]
) {
    uint2 first = tile * uint(kBrightTile), end = min(first + uint(kBrightTile), uint2(picture.get_width(), picture.get_height()));
    float3 most = float3(0.0f);
    for (uint y = first.y; y < end.y; ++y) for (uint x = first.x; x < end.x; ++x) { most = max(most, picture.read(uint2(x, y)).rgb); }
    tiles.write(float4(max(most.r, max(most.g, most.b)), 0.0f, 0.0f, 0.0f), tile);
}

// Whether a pixel up to `reach` away may be brighter than `limit`. The margin covers rounding.
inline bool brightNear(texture2d<float> tiles, int2 coord, int2 reach, int2 size, float limit) {
    int2 low = max(coord - reach, int2(0)) / kBrightTile, high = min(coord + reach, size - 1) / kBrightTile;
    for (int y = low.y; y <= high.y; ++y) for (int x = low.x; x <= high.x; ++x) {
        if (!(tiles.read(uint2(int2(x, y))).r <= limit * 0.999f)) { return true; }
    }
    return false;
}

// Pictures for the screen keep 8 bits a channel, which shows as steps in soft backdrops. Shifting every pixel by less than
// half a level hides them. The shift depends only on the place in the whole picture, so it is the same every time and in every
// tile, and colors that already are a whole level stay exact. FineDither.swift does the same on the CPU.
inline float fineDither(uint2 pixel) {
    uint place = (pixel.x * 118u + pixel.y * 81u) & 255u;
    return ((float(place) + 0.5f) / 256.0f - 0.5f) / 255.0f;
}

fragment float4 resolve_linear_to_srgb_fragment(
    FullscreenVaryings in [[stage_in]],
    constant ResolveUniforms& resolve [[buffer(0)]],
    texture2d<float> linearHDR [[texture(0)]],
    texture2d<float> brightTiles [[texture(1)]]
) {
    uint2 coord = uint2(in.position.xy);
    float4 accum = linearHDR.read(coord);

    bool transparentBg = ((resolve.flags & kResolveFlagTransparent) != 0u);
    bool applyToneMap  = ((resolve.flags & kResolveFlagToneMap) != 0u);
    bool encodeSRGB    = ((resolve.flags & kResolveFlagEncodeSRGB) != 0u);

    float alpha = transparentBg ? saturate(accum.a) : 1.0f;
    if (transparentBg && alpha <= 1e-5f) {
        return float4(0.0f, 0.0f, 0.0f, 0.0f);
    }

    // Unpremultiply strictly in linear HDR light BEFORE exposure & tone mapping
    // so transparent edges carry true straight alpha without dark halos!
    float3 linearColor = transparentBg ? (accum.rgb / max(alpha, 1e-5f)) : accum.rgb;

    // V4.6 Cinema Optical Lens FX: Lateral Chromatic Aberration + Panavision Anamorphic Streak Glare
    float glareStrength = float((resolve.flags >> 8u) & 0xFFu) / 255.0f;
    float caStrength    = float((resolve.flags >> 16u) & 0xFFu) / 255.0f;
    int texW = int(linearHDR.get_width());
    int texH = int(linearHDR.get_height());
    if (caStrength > 0.002f && !transparentBg && texW > 2 && texH > 2) {
        float2 uv = (float2(coord) + 0.5f) / float2(float(texW), float(texH));
        float2 d = uv - 0.5f;
        float r2 = dot(d, d);
        float2 shiftPx = d * (r2 * caStrength * 0.024f) * float2(float(texW), float(texH));
        int2 cR = clamp(int2(round(float2(coord) + shiftPx)), int2(0), int2(texW - 1, texH - 1));
        int2 cB = clamp(int2(round(float2(coord) - shiftPx)), int2(0), int2(texW - 1, texH - 1));
        linearColor.r = linearHDR.read(uint2(cR)).r;
        linearColor.b = linearHDR.read(uint2(cB)).b;
    }

    linearColor = max(linearColor, float3(0.0f)) * resolve.exposureLinear;

    // Without the map every pixel looks for glare, which gives the same picture.
    bool hasTiles = (resolve.pad0 & 0x100u) != 0u;
    bool streaks = glareStrength > 0.002f && texW > 4
        && (!hasTiles || brightNear(brightTiles, int2(coord), int2(28, 0), int2(texW, texH), 1.25f / resolve.exposureLinear));
    // Rays need brighter pixels than streaks do, but also find them above and below.
    bool rays = glareStrength > 0.002f && texW > 4 && texH > 4
        && (!hasTiles || brightNear(brightTiles, int2(coord), int2(7, 12), int2(texW, texH), 2.8f / resolve.exposureLinear));
    if (streaks || rays) {
        // Silky-smooth contiguous 1px-stride 28-tap horizontal Panavision anamorphic lens streak (zero stepping or combing!)
        float3 streak = float3(0.0f);
        float weightSum = 0.0f;
        for (int dx = 1; dx <= 28 && streaks; ++dx) {
            float w = exp(-float(dx) * 0.105f);
            uint2 cL = uint2(uint(clamp(int(coord.x) - dx, 0, texW - 1)), coord.y);
            uint2 cR = uint2(uint(clamp(int(coord.x) + dx, 0, texW - 1)), coord.y);
            float3 sL = max(linearHDR.read(cL).rgb, float3(0.0f)) * resolve.exposureLinear;
            float3 sR = max(linearHDR.read(cR).rgb, float3(0.0f)) * resolve.exposureLinear;
            float3 exL = max(sL - float3(1.25f), float3(0.0f));
            float3 exR = max(sR - float3(1.25f), float3(0.0f));
            streak += (exL + exR) * w;
            weightSum += 2.0f * w;
        }
        streak /= max(weightSum * 0.28f, 1.0f);
        // Subtle Panavision blue-gold anamorphic optical coating tint
        float3 anamTint = mix(streak, streak * float3(0.76f, 0.94f, 1.32f), 0.36f);
        // V6.0 6-Point Cinema Optical Aperture Starburst Diffraction Spikes (±60 deg on HDR peaks)
        float3 starRays = float3(0.0f);
        float starW = 0.0f;
        if (rays) {
            for (int st = 1; st <= 14; ++st) {
                float w = exp(-float(st) * 0.22f);
                int ox = int(round(float(st) * 0.50f));
                int oy = int(round(float(st) * 0.866f));
                int2 pA = clamp(int2(coord) + int2( ox,  oy), int2(0), int2(texW - 1, texH - 1));
                int2 pB = clamp(int2(coord) + int2(-ox, -oy), int2(0), int2(texW - 1, texH - 1));
                int2 pC = clamp(int2(coord) + int2(-ox,  oy), int2(0), int2(texW - 1, texH - 1));
                int2 pD = clamp(int2(coord) + int2( ox, -oy), int2(0), int2(texW - 1, texH - 1));
                float3 eA = max(max(linearHDR.read(uint2(pA)).rgb, float3(0.0f)) * resolve.exposureLinear - float3(2.8f), float3(0.0f));
                float3 eB = max(max(linearHDR.read(uint2(pB)).rgb, float3(0.0f)) * resolve.exposureLinear - float3(2.8f), float3(0.0f));
                float3 eC = max(max(linearHDR.read(uint2(pC)).rgb, float3(0.0f)) * resolve.exposureLinear - float3(2.8f), float3(0.0f));
                float3 eD = max(max(linearHDR.read(uint2(pD)).rgb, float3(0.0f)) * resolve.exposureLinear - float3(2.8f), float3(0.0f));
                starRays += (eA + eB + eC + eD) * w;
                starW += 4.0f * w;
            }
            starRays /= max(starW * 0.55f, 1.0f);
        }
        linearColor += (anamTint * 0.36f + starRays * 0.16f) * glareStrength;
    }

    uint toneMapperCode = (resolve.flags >> 3u) & 3u;
    float3 mapped = applyToneMap ? applySelectedToneMap(linearColor, toneMapperCode) : saturate(linearColor);

    // V5.1 Cinema Color Grading Look LUT & 35mm Filmic Grain (zero extra pass)
    uint colorLookCode = ((resolve.flags >> 5u) & 7u) | ((resolve.flags >> 21u) & 8u);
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

    float grainStrength = float(resolve.pad0 & 0xFFu) / 255.0f;
    if (grainStrength > 0.002f && !transparentBg) {
        uint h1 = coord.x * 1664525u + coord.y * 1013904223u;
        h1 = (h1 ^ (h1 >> 13u)) * 1274126177u;
        uint h2 = (coord.x + 17u) * 2246822519u + (coord.y + 31u) * 3266489917u;
        h2 = (h2 ^ (h2 >> 15u)) * 668265263u;
        float triNoise = (float(h1 & 0xFFFFu) - float(h2 & 0xFFFFu)) * (1.0f / 65535.0f);
        float lumG = dot(mapped, float3(0.2126f, 0.7152f, 0.0722f));
        float midWeight = 4.0f * lumG * (1.0f - lumG) + 0.16f;
        mapped = saturate(mapped + triNoise * (0.055f * grainStrength * midWeight));
    }

    float3 finalRGB = encodeSRGB ? linearToSRGB(mapped) : mapped;
    if (encodeSRGB && (resolve.pad0 & 0x200u) != 0u) finalRGB = saturate(finalRGB + fineDither(coord));

    return float4(finalRGB, alpha);
}

// ============================================================================
// 7. V1.8 Real-Time Post-Processing Compute Kernels (SSAO, HDR Bloom, Vignette, FXAA)
// ============================================================================

inline float3 postReconstructViewPos(float2 uv, float depth, float4x4 invProj) {
    float2 ndc = float2(uv.x * 2.0f - 1.0f, 1.0f - uv.y * 2.0f);
    // Perspective/orthographic projection inverse has columns 0/1 diagonal in xy and w in col2/col3.
    float4 viewH = invProj[0] * ndc.x + invProj[1] * ndc.y + invProj[2] * depth + invProj[3];
    // A clear depth neighbor still participates in the normal estimate. Its reciprocal
    // distance can round to zero. Bound it well beyond SSAO range instead of putting
    // the background one metre from the camera.
    float invW = 1.0f / max(viewH.w, 1e-9f);
    return viewH.xyz * invW;
}

inline float postHash21(uint2 p) {
    uint n = p.x * 1664525u + p.y * 1013904223u;
    n = (n ^ (n >> 13u)) * 1274126177u;
    return float(n & 0x00FFFFFFu) * (1.0f / 16777216.0f);
}

constant bool kDrawn [[function_constant(9)]]; // some surfaces have the anime look
constant bool kDrawnParts = is_function_constant_defined(kDrawn) && kDrawn;
constant bool kSkyOnly [[function_constant(10)]]; // darkened corners take light of the surroundings only, never sun or lamps
constant bool kSoftSky = is_function_constant_defined(kSkyOnly) && kSkyOnly;

// How bright sun and lamps make a white, dull surface here. A short form of the loop in pbr_fragment_instanced: only the share
// of the light is needed, so rectangles count as one place and highlights not at all.
inline float lampLight(float3 place, float3 N, float2 pixel, constant FrameUniforms& frame, constant LightUniform* lights,
                       depth2d_array<float> shadowMap, texture2d_array<float> clearLight, texture2d_array<float> clearDepth, sampler shadowSampler) {
    const float3 eye = float3(0.2126f, 0.7152f, 0.0722f);
    float sum = 0.0f;
    bool shadowUsed = false;
    for (uint i = 0u; i < min(frame.lightCount, kMaxLights); ++i) {
        LightUniform light = lights[i];
        uint kind = uint(light.positionAndKind.w + 0.5f);
        float power = max(light.colorAndIntensity.w, 0.0f);
        if ((frame.flags & 8u) != 0u) power = radiantIntensity(kind, power, light.spotParams.xy);
        float3 color = light.colorAndIntensity.rgb, axis = safeNormalize(light.directionAndRange.xyz, float3(0.0f, -1.0f, 0.0f));
        if (kind == 0u) {
            bool shadows = !shadowUsed && light.spotParams.z > 0.5f;
            shadowUsed = shadowUsed || shadows;
            float facing = dot(N, -axis);
            if (facing <= 0.0f || power <= 0.0f) continue;
            if (shadows) color *= sampleShadowPCF(place, N, -axis, pixel, frame, shadowMap, clearLight, clearDepth, shadowSampler);
            sum += dot(color, eye) * power * facing;
            continue;
        }
        float3 from = light.positionAndKind.xyz;
        float2 size = max(light.spotParams.xy, 1e-3f);
        if (kind == 3u) {
            float3 baseT, baseB;
            makeOrthoBasis(axis, baseT, baseB);
            float c = cos(light.spotParams.w), s = sin(light.spotParams.w);
            float3 right = baseT * c + baseB * s, up = -baseT * s + baseB * c;
            from += right * clamp(dot(place - from, right), -0.5f * size.x, 0.5f * size.x) + up * clamp(dot(place - from, up), -0.5f * size.y, 0.5f * size.y);
        }
        float3 way = from - place;
        float squared = max(dot(way, way), kind == 3u ? 1e-3f : 1e-4f), away = sqrt(squared), part = 1.0f / squared;
        float3 L = way / away;
        if (kind == 3u) {
            part = max(dot(-L, axis), 0.0f) * size.x * size.y / (squared + 0.25f * size.x * size.y);
        } else if (kind == 2u) {
            part *= spotFalloff(light.spotParams.xy, L, axis, (frame.flags & 8u) != 0u, dot(way, way) < squared);
        }
        // Light of flames, which are wide. They mark themselves with a number below zero.
        if (light.spotParams.z < -0.5f) part = 1.0f / (squared + light.spotParams.w);
        float range = light.directionAndRange.w;
        if (range > 0.0f) {
            float r = away / range, window = saturate(1.0f - r * r * r * r);
            part *= window * window;
        }
        sum += dot(color, eye) * power * part * max(dot(N, L), 0.0f);
    }
    return sum / kPI;
}

kernel void post_ssao_kernel(
    uint2 gid [[thread_position_in_grid]],
    constant PostProcessUniforms& pp [[buffer(0)]],
    texture2d<float, access::read> hdrIn [[texture(0)]],
    texture2d<float, access::read> depthIn [[texture(1)]],
    texture2d<float, access::write> hdrOut [[texture(2)]],
    texture2d<uint, access::read> guide [[texture(3), function_constant(kDrawnParts)]],
    constant FrameUniforms& frame [[buffer(1), function_constant(kSoftSky)]],
    constant LightUniform* lights [[buffer(4), function_constant(kSoftSky)]],
    depth2d_array<float> shadowMapTex [[texture(5), function_constant(kSoftSky)]],
    texture2d<float> skyTex [[texture(6), function_constant(kSoftSky)]],
    texture2d_array<float> skyLightTex [[texture(8), function_constant(kSoftSky)]],
    texture2d_array<float> clearShadowLight [[texture(14), function_constant(kSoftSky)]],
    texture2d_array<float> clearShadowDepth [[texture(15), function_constant(kSoftSky)]],
    sampler shadowSampler [[sampler(5), function_constant(kSoftSky)]],
    sampler skySampler [[sampler(6), function_constant(kSoftSky)]]
) {
    if (gid.x >= pp.width || gid.y >= pp.height) {
        return;
    }

    float4 src = hdrIn.read(gid);
    // Drawn surfaces have their own shadows.
    if (kDrawnParts && guide.read(uint2((float2(gid) + 0.5f) / float2(pp.width, pp.height) * float2(guide.get_width(), guide.get_height()))).w % 0x800000u != 0u) {
        hdrOut.write(src, gid);
        return;
    }
    if ((pp.flags & kPostFlagSSAO) == 0u || pp.params0.x <= 1e-4f) {
        hdrOut.write(src, gid);
        return;
    }

    float centerDepth = depthIn.read(gid).r;
    if (centerDepth >= 0.99995f || centerDepth <= 1e-6f) {
        hdrOut.write(src, gid);
        return;
    }

    float2 invSize = 1.0f / float2(float(pp.width), float(pp.height));
    float2 uv = (float2(gid) + 0.5f) * invSize;
    float3 centerPos = postReconstructViewPos(uv, centerDepth, pp.invProjMatrix);

    // Far away, depth has steps as large as a pixel. Neighbors further apart still give a good normal there.
    float depthStep = abs(postReconstructViewPos(uv, centerDepth - 1.2e-7f, pp.invProjMatrix).z - centerPos.z);
    float pixelSize = max(abs(postReconstructViewPos(uv + float2(invSize.x, 0.0f), centerDepth, pp.invProjMatrix).x - centerPos.x), 1e-9f);
    uint apart = uint(clamp(ceil(depthStep / (0.06f * pixelSize)), 1.0f, 4.0f));

    // Reconstruct geometric normal from neighbor depth derivatives
    uint2 pxR = uint2(min(gid.x + apart, pp.width - 1u), gid.y);
    uint2 pxL = uint2(gid.x > apart ? gid.x - apart : 0u, gid.y);
    uint2 pxU = uint2(gid.x, gid.y > apart ? gid.y - apart : 0u);
    uint2 pxD = uint2(gid.x, min(gid.y + apart, pp.height - 1u));

    float3 posR = postReconstructViewPos((float2(pxR) + 0.5f) * invSize, depthIn.read(pxR).r, pp.invProjMatrix);
    float3 posL = postReconstructViewPos((float2(pxL) + 0.5f) * invSize, depthIn.read(pxL).r, pp.invProjMatrix);
    float3 posU = postReconstructViewPos((float2(pxU) + 0.5f) * invSize, depthIn.read(pxU).r, pp.invProjMatrix);
    float3 posD = postReconstructViewPos((float2(pxD) + 0.5f) * invSize, depthIn.read(pxD).r, pp.invProjMatrix);

    float3 dpdx = (abs(posR.z - centerPos.z) < abs(centerPos.z - posL.z)) ? (posR - centerPos) : (centerPos - posL);
    float3 dpdy = (abs(posD.z - centerPos.z) < abs(centerPos.z - posU.z)) ? (posD - centerPos) : (centerPos - posU);
    float3 viewN = safeNormalize(cross(dpdy, dpdx), float3(0.0f, 0.0f, 1.0f));
    if (viewN.z < 0.0f) {
        viewN = -viewN;
    }

    float radiusMeters = max(pp.params0.y, 0.05f);
    float intensity = clamp(pp.params0.x, 0.0f, 2.0f);
    float viewDist = max(abs(centerPos.z), 0.1f);
    float trueRadius = (radiusMeters / viewDist) * float(pp.height) * 0.45f;
    // Farther still, the effect is smaller than the picture can show, or depth too coarse for it. Both would draw marks on
    // surfaces that are smooth, so the effect fades out before.
    float fade = smoothstep(2.0f * pp.params1.z, 4.0f * pp.params1.z, trueRadius) * (1.0f - smoothstep(0.08f, 0.2f, depthStep / (pixelSize * float(apart))));
    if (fade <= 0.0f) {
        hdrOut.write(src, gid);
        return;
    }
    float pixelRadius = clamp(trueRadius, 4.0f * pp.params1.z, 36.0f * pp.params1.z);

    float rotAngle = (postHash21(gid) + pp.params1.w) * 2.0f * kPI;
    float occluded = 0.0f;
    const uint kSamples = (pp.flags & kPostFlagFewer) != 0u ? 6u : 12u;
    const float kCosGA = -0.73736888f; // cos(2.39996323f)
    const float kSinGA =  0.67549029f; // sin(2.39996323f)
    float sSin = sin(rotAngle), sCos = cos(rotAngle);
    float2 rotDir = float2(sCos, sSin);
    float invSamples = 1.0f / float(kSamples);
    float invRange = 1.0f / (radiusMeters * 1.8f);

    for (uint s = 0u; s < kSamples; ++s) {
        float rFrac = sqrt((float(s) + 0.5f) * invSamples);
        float2 offsetPx = rotDir * (rFrac * pixelRadius);
        rotDir = float2(rotDir.x * kCosGA - rotDir.y * kSinGA, rotDir.x * kSinGA + rotDir.y * kCosGA);
        int2 sampleCoord = int2(round(float2(gid) + offsetPx));
        if (sampleCoord.x < 0 || sampleCoord.y < 0 || sampleCoord.x >= int(pp.width) || sampleCoord.y >= int(pp.height)) {
            continue;
        }
        float sDepth = depthIn.read(uint2(sampleCoord)).r;
        if (sDepth >= 0.99995f || sDepth <= 1e-6f) {
            continue;
        }
        float3 sPos = postReconstructViewPos((float2(sampleCoord) + 0.5f) * invSize, sDepth, pp.invProjMatrix);
        float3 diff = sPos - centerPos;
        float distSq = dot(diff, diff);
        if (distSq < 1e-6f) {
            continue;
        }
        float invDist = rsqrt(distSq);
        float dist = distSq * invDist;
        float3 dir = diff * invDist;
        float horizon = max(dot(viewN, dir) - 0.12f - 2.0f * depthStep * invDist, 0.0f);
        float rangeFalloff = saturate(1.0f - dist * invRange);
        occluded += horizon * rangeFalloff * rangeFalloff;
    }

    float ao = saturate(1.0f - (occluded / float(kSamples)) * 2.2f * intensity * fade);
    ao = max(ao, 0.18f);
    // The color is finished, so the share of the surroundings in it is an estimate from the lights, their shadow and the sky.
    // They can add no more than a white surface would show. What is brighter, such as glow and highlights, came from elsewhere.
    if (kSoftSky && ao < 0.999f) {
        float4 lifted = frame.invViewProjMatrix * float4(uv.x * 2.0f - 1.0f, 1.0f - uv.y * 2.0f, centerDepth, 1.0f);
        float3 N = safeNormalize(float3(dot(frame.viewMatrix[0].xyz, viewN), dot(frame.viewMatrix[1].xyz, viewN), dot(frame.viewMatrix[2].xyz, viewN)), float3(0.0f, 1.0f, 0.0f));
        const float3 eye = float3(0.2126f, 0.7152f, 0.0722f);
        float sky = dot(skyDiffuse(skyTex, skyLightTex, skySampler, N, frame.hdriParams.x), eye) * max(frame.hdriParams.w * frame.envSkyColor.x, 0.0f);
        float lamps = lampLight(lifted.xyz / lifted.w, N, float2(gid) + 0.5f, frame, lights, shadowMapTex, clearShadowLight, clearShadowDepth, shadowSampler);
        ao = 1.0f - (1.0f - ao) * min(sky / max(sky + lamps, 1e-6f), sky / max(dot(src.rgb, eye), 1e-6f));
    }
    hdrOut.write(float4(src.rgb * ao, src.a), gid);
}

// ============================================================================
// 8. Ink lines. A small guide picture holds distance, normal, object and look of every pixel. Lines come from it alone, so the
//    working view and final pictures, which both draw this guide, get the same lines.
// ============================================================================

struct InkUniforms {
    float4 view;     // the parts of the projection that turn a pixel back into a place: P00, P11, P20, P21
    float4 more;     // P30, P31, 1 for perspective, pixels of the guide per unit of line weight
    uint4 size;      // guide width and height, guide pixels per picture pixel, reach
    float4 paper;    // tile origin, paper grains per picture pixel, contact radius in guide pixels
    float4 up;       // the way up in the world, as the camera sees it
    float4 fog;      // color and density of the air
    float4 fogHeight;
    float4 film;     // exposure, and the film curve that follows
};

struct InkVaryings {
    float4 position [[position]];
    float3 normal;
    float away;
    float2 uv;
    float opacity;
    float pen;
    float3 local;
    uint object [[flat]];
};

inline float2 inkFold(float3 n) {
    float2 p = n.xy / max(abs(n.x) + abs(n.y) + abs(n.z), 1e-9f);
    return n.z >= 0.0f ? p : (1.0f - abs(p.yx)) * select(float2(-1.0f), float2(1.0f), p >= 0.0f);
}

// By hand: `pack_float_to_snorm2x16` gave 0 for every value here, and lines in folds then found no surface that turns.
// 14 bits for each half of the direction, and 4 for the pattern in which edges wear off.
inline uint inkPack(float2 p, float pattern) {
    uint2 q = as_type<uint2>(int2(round(clamp(p, -1.0f, 1.0f) * 8191.0f))) & 0x3fffu;
    return q.x | q.y << 14u | uint(round(saturate(pattern) * 15.0f)) << 28u;
}

inline float3 inkUnfold(uint packed) {
    float2 p = float2(as_type<int2>(uint2(packed << 18u, packed << 4u)) >> 18) / 8191.0f;
    float3 n = float3(p, 1.0f - abs(p.x) - abs(p.y));
    if (n.z < 0.0f) n.xy = (1.0f - abs(n.yx)) * select(float2(-1.0f), float2(1.0f), n.xy >= 0.0f);
    return normalize(n);
}

vertex InkVaryings ink_guide_vertex(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    device const PGDisplayVertexMSL* vertices [[buffer(0)]],
    constant FrameUniforms& frame [[buffer(1)]],
    constant InstanceUniforms* instances [[buffer(2)]],
    device const Placement* placements [[buffer(5)]],
    device const float2* coordinates [[buffer(6)]],
    constant SurfaceMapUniforms& maps [[buffer(7)]],
    constant float& lift [[buffer(9)]]
) {
    InstanceUniforms inst = instanceAt(instances, placements, iid);
    PGDisplayVertexMSL v = vertices[vid];
    float4 world = inst.modelMatrix * float4(float3(v.position), 1.0f);
    InkVaryings out;
    out.position = frame.viewProjMatrix * world;
    out.normal = (frame.viewMatrix * float4(safeNormalize(extractNormalMatrix(inst) * float3(v.normal), float3(0.0f, 1.0f, 0.0f)), 0.0f)).xyz;
    out.away = -(frame.viewMatrix * world).z;
    out.local = float3(v.position);
    out.pen = maps.drawn.y < 0xfffffffeu ? coordinates[maps.drawn.y + vid].x : 1.0f;
    // Marked edges lie a hair in front of their own surface.
    if (lift > 0.0f) {
        const bool perspective = abs(frame.viewProjMatrix[0][3]) + abs(frame.viewProjMatrix[1][3]) + abs(frame.viewProjMatrix[2][3]) > 0.5f;
        float4 near = perspective ? float4(world.xyz * (1.0f - lift), 1.0f)
            : world + lift * out.away * float4(frame.viewMatrix[0][2], frame.viewMatrix[1][2], frame.viewMatrix[2][2], 0.0f);
        out.position = frame.viewProjMatrix * near;
    }
    out.uv = mapUV(maps.base, vid, float2(v.uv), coordinates);
    out.opacity = placementColor(inst).a;
    out.object = inst.pickID * 0x9E3779B1u ^ (iid + 1u) * 0x85EBCA77u;
    return out;
}

// The last value holds the look, whether the place is a marked edge, and the painted weight of lines.
constant bool kMark [[function_constant(7)]];
constant bool kInkMark = is_function_constant_defined(kMark) && kMark;
inline uint inkLook(uint packed) { return packed & 0x7fffffu; }

fragment uint4 ink_guide_fragment(
    InkVaryings in [[stage_in]],
    bool front [[front_facing]],
    constant MaterialUniforms& mat [[buffer(3)]],
    device const uint2* tiles [[buffer(6)]],
    constant SurfaceMapUniforms& maps [[buffer(7)]],
    texture2d_array<float> baseColorTex [[texture(0)]],
    sampler baseColorSampler [[sampler(0)]]
) {
    if ((mat.flags & (kMatFlagAlphaMask | kMatBlend)) != 0u) {
        float alpha = mat.baseColorFactor.a * in.opacity;
        if ((mat.flags & kMatFlagBaseColorTex) != 0u) alpha *= sampleSurfaceMap(baseColorTex, baseColorSampler, in.uv, maps.base, tiles).a;
        // Holes that a picture marks as half there, as in lace, belong to the shape. Only its outer edge gets a line.
        if (alpha < ((mat.flags & kMatBlend) != 0u ? 0.5f : 0.5f * mat.emissiveFactor.w)) discard_fragment();
    }
    float3 n = safeNormalize(in.normal, float3(0.0f, 0.0f, 1.0f));
    // The pattern lies on the object, so that worn places stay where they are when something moves.
    float pattern = 0.0f;
    if (maps.drawn.x != 0u) {
        AnimeLook a = animeLook(maps.drawn.x, tiles);
        if (a.wear > 0.0f) pattern = saturate(0.5f + 0.75f * (0.65f * animeNoise(in.local / (a.wearSize * 1.6f)) + 0.35f * animeNoise(in.local / (a.wearSize * 0.5f) + 9.0f)));
    }
    return uint4(as_type<uint>(in.away), inkPack(inkFold(front ? n : -n), pattern), in.object,
                 (maps.drawn.x & 0x7fffffu) | (kInkMark ? 0x800000u : 0u) | uint(round(saturate(in.pen) * 255.0f)) << 24);
}

struct InkPlace {
    float3 at, normal;
    float away, pen, pattern;
    uint object, look;
    bool empty, marked;
};

inline InkPlace inkPlace(texture2d<uint, access::read> guide, int2 pixel, constant InkUniforms& ink) {
    int2 size = int2(ink.size.xy);
    uint4 raw = guide.read(uint2(clamp(pixel, int2(0), size - 1)));
    InkPlace p;
    p.away = as_type<float>(raw.x);
    p.empty = raw.z == 0u;
    p.normal = inkUnfold(raw.y);
    p.pattern = float(raw.y >> 28u) / 15.0f;
    p.object = raw.z;
    p.look = inkLook(raw.w);
    p.marked = (raw.w & 0x800000u) != 0u;
    p.pen = float(raw.w >> 24) / 255.0f;
    float2 ndc = (float2(pixel) + 0.5f) / float2(size) * float2(2.0f, -2.0f) + float2(-1.0f, 1.0f);
    float w = ink.more.z > 0.5f ? p.away : 1.0f;
    p.at = float3((ndc * w + ink.view.zw * p.away - ink.more.xy) / ink.view.xy, -p.away);
    return p;
}

// Lines get thinner with distance, once a material asks for it.
// How large something is in the picture and not in the world, so that the same framing gets the same lines through every lens. The
// rules below were tuned with a lens of 65 mm in a picture of 4 to 5, where a step counts as a share of its distance.
inline float inkSpan(float away, constant InkUniforms& ink) { return (ink.more.z > 0.5f ? max(away, 1e-6f) : 1.0f) * 2.89f / max(ink.view.y, 1e-6f); }

inline float inkFar(AnimeLook a, float away) { return a.fade > 0.0f ? min(1.0f, a.fade / max(away, 1e-3f)) : 1.0f; }

// How far one surface stands off from its neighbor, as a part of the distance to the camera. The last pixel of a rim jumps in depth and
// direction from pixel to pixel, so both sides are measured a little farther in. Between them, any evenly bent surface runs at a right
// angle to its mean direction, which leaves the step alone.
inline float inkGap(texture2d<uint, access::read> guide, InkPlace p, InkPlace q, int2 at, int2 way, constant InkUniforms& ink, thread float& facing) {
    facing = 0.0f;
    if (p.empty || q.empty) return 1e9f;
    InkPlace a = p, b = q;
    float step = abs(q.away - p.away);
    for (int k = 1; k <= 2; ++k) {
        InkPlace next = inkPlace(guide, at - way * k, ink);
        if (next.empty || next.object != p.object || next.look != p.look || abs(next.away - a.away) > max(step, 0.002f * inkSpan(p.away, ink))) break;
        // The line belongs to the place of the largest step.
        if (k == 1 && p.look == q.look && p.object == q.object && abs(next.away - p.away) > step) return 0.0f;
        a = next;
    }
    for (int k = 1; k <= 2; ++k) {
        InkPlace next = inkPlace(guide, at + way * (k + 1), ink);
        if (next.empty || next.object != q.object || next.look != q.look || abs(next.away - b.away) > max(step, 0.002f * inkSpan(p.away, ink))) break;
        if (k == 1 && p.look == q.look && p.object == q.object && abs(next.away - q.away) > step) return 0.0f;
        b = next;
    }
    facing = min(max(a.normal.z, p.normal.z), max(b.normal.z, q.normal.z));
    if (facing > 0.2f && dot(p.normal, q.normal) < 0.95f) {
        // A groove gets a line where its sides run on evenly for a few widths of a line, not between thin strands of hair.
        int far = max(4, int(round(ink.more.w * 3.0f)));
        InkPlace u = inkPlace(guide, at - way * far, ink), v = inkPlace(guide, at + way * (far + 1), ink);
        float even = min(u.object == p.object && u.look == p.look ? dot(u.normal, a.normal) : 0.0f,
                         v.object == q.object && v.look == q.look ? dot(v.normal, b.normal) : 0.0f);
        facing *= smoothstep(0.55f, 0.85f, even);
    }
    return abs(dot(safeNormalize(a.normal + b.normal, a.normal), b.at - a.at)) / inkSpan(min(p.away, q.away), ink);
}

// How strong a line between two neighbors is, and whose line it is. 1 is a full outer line.
inline float inkBetween(InkPlace p, InkPlace q, float gap, float facing, device const uint2* tiles, thread uint& owner, thread bool& mine, thread float& frame) {
    owner = 0u;
    frame = 0.0f;
    if (p.empty && q.empty) return 0.0f;
    mine = q.empty || (!p.empty && p.away <= q.away);
    InkPlace near = p, far = q;
    if (!mine) { near = q; far = p; }
    bool same = !far.empty && near.object == far.object;
    bool flush = false;
    if (near.look == 0u) {
        // A plain thing in front of a drawn one keeps its own edge. Side by side, the drawn one brings the line.
        if (far.look == 0u || gap > 0.002f) return 0.0f;
        near = far;
        mine = !mine;
    }
    AnimeLook a = animeLook(near.look, tiles);
    if (a.line <= 0.0f) return 0.0f;
    // Neither has a material without lines that lies on this one, such as a painted highlight.
    if (far.look != 0u && gap < 0.004f && animeLook(far.look, tiles).line <= 0.0f) return 0.0f;
    owner = near.look;
    // Hair over a forehead, brows, a jaw in front of a neck: what frames a face keeps its line, so that the face stays readable.
    if (!far.empty && far.look != near.look && (!same || a.borders)) {
        AnimeLook b;
        b.frame = 0.0f;
        b.borders = true;
        if (far.look != 0u) b = animeLook(far.look, tiles);
        if (!same || b.borders) frame = max(a.frame, b.frame);
    }
    // Lines grow out of nothing where one part starts to stand off from another, which gives them pointed ends.
    float weight = mix(a.inner * smoothstep(0.0007f, 0.004f, gap), 1.0f, smoothstep(0.012f, 0.045f, gap));
    if (!same) {
        // Where two pieces of one material lie flush, as a sleeve on a blouse, only a bend between them gets a line.
        flush = !far.empty && far.look != 0u && animeLook(far.look, tiles).material == a.material;
        return max(max(weight, frame), a.inner * (flush ? smoothstep(0.03f, 0.25f, 1.0f - dot(p.normal, q.normal)) : 1.0f));
    }
    if (p.look != q.look) {
        bool agreed = a.borders && (p.look == 0u || animeLook(p.look, tiles).borders) && (q.look == 0u || animeLook(q.look, tiles).borders);
        if (agreed) weight = max(weight, max(a.inner * 0.85f, frame));
        else if (gap < 0.004f) weight = 0.0f;
    }
    if (a.folds > 0.0f && facing > 0.0f) {
        float bend = 1.0f - dot(p.normal, q.normal), least = mix(0.45f, 0.06f, a.folds);
        weight = max(weight, a.inner * 0.8f * smoothstep(least, least * 1.6f, bend) * smoothstep(0.1f, 0.3f, facing));
    }
    return weight;
}

// How far the part that owns a line goes on from its edge, in pixels of the guide. A pen presses less on narrow things.
inline float inkBreadth(texture2d<uint, access::read> guide, int2 at, int2 way, float reach, constant InkUniforms& ink) {
    InkPlace last = inkPlace(guide, at, ink);
    float went = 0.0f;
    for (uint k = 1u; k <= 7u; ++k) {
        float next = max(float(k), float(k) * reach * 1.2f);
        int2 place = at + way * int(round(next));
        if (any(place < 0) || any(place >= int2(ink.size.xy))) return 1e9f;
        InkPlace p = inkPlace(guide, place, ink);
        if (p.empty || p.object != last.object || p.look != last.look) return went + 1.0f;
        float3 step = p.at - last.at;
        // The part ends where the next one lies farther back. A round one only comes closer from its rim on.
        if (step.z < 0.0f && min(abs(dot(p.normal, step)), abs(dot(last.normal, step))) > max(0.0015f * inkSpan(last.away, ink), length(step.xy))) return went + 1.0f;
        last = p;
        went = next;
    }
    return 1e9f;
}

// How much of a place the air hides, the same as on its surface.
inline float inkAir(InkPlace p, constant InkUniforms& ink) {
    if (ink.fog.w <= 1e-6f || p.empty) return 0.0f;
    float away = max(length(p.at), 1e-5f);
    return computeHeightFogFactor(float3(0.0f), float3(0.0f, dot(p.at, ink.up.xyz) / away, 0.0f), away, ink.fog, ink.fogHeight);
}

// Soft dark where parts meet or one lies over another, such as under a chin or a tier of cloth. The 16 pixels of every tile of 4 by 4 look
// in different directions, and the next step takes the mean of a whole tile around each pixel, so it stays smooth.
inline float inkContact(texture2d<uint, access::read> guide, int2 at, InkPlace here, constant InkUniforms& ink, device const uint2* tiles) {
    if (here.empty || here.look == 0u) return 0.0f;
    AnimeLook a = animeLook(here.look, tiles);
    if (a.contact <= 0.0f) return 0.0f;
    float pixels = a.contactSize * ink.view.y * 0.5f * float(ink.size.y) / (ink.more.z > 0.5f ? max(here.away, 1e-4f) : 1.0f);
    if (pixels < 1.5f) return 0.0f;
    pixels = min(pixels, 160.0f);
    float turn = float((uint(at.x) & 3u) * 4u + (uint(at.y) & 3u)) * 0.1308997f, closed = 0.0f;
    for (uint k = 0u; k < 8u; ++k) {
        float angle = turn + float(k) * 2.3999632f, far = pixels * sqrt((float(k) + 0.5f + 0.06f * float((uint(at.x) + uint(at.y) * 2u) & 3u)) / 8.0f);
        InkPlace p = inkPlace(guide, at + int2(round(float2(cos(angle), sin(angle)) * far)), ink);
        if (p.empty) continue;
        float3 way = p.at - here.at;
        float size = length(way);
        closed += saturate(dot(here.normal, way) / max(size, 1e-6f) * 1.25f - 0.15f) * smoothstep(-a.contactSize * 1.6f, -a.contactSize * 0.4f, -size);
    }
    return saturate(closed / 8.0f * 4.5f) * min(a.contact, 1.0f);
}

kernel void ink_edges_kernel(
    uint2 gid [[thread_position_in_grid]],
    constant InkUniforms& ink [[buffer(0)]],
    device const uint2* tiles [[buffer(1)]],
    texture2d<uint, access::read> guide [[texture(0)]],
    texture2d<uint, access::write> edges [[texture(1)]]
) {
    if (any(gid >= ink.size.xy)) return;
    InkPlace here = inkPlace(guide, int2(gid), ink);
    const int2 steps[4] = { int2(1, 0), int2(-1, 0), int2(0, 1), int2(0, -1) };
    float most = 0.0f, framed = 0.0f;
    uint look = 0u;
    float3 normal = here.normal;
    float away = here.away, pen = here.pen;
    int2 from = int2(gid), inward = int2(0);
    for (uint k = 0u; k < 4u; ++k) {
        int2 next = int2(gid) + steps[k];
        if (any(next < 0) || any(next >= int2(ink.size.xy))) continue;
        InkPlace other = inkPlace(guide, next, ink);
        uint owner;
        bool mine = true;
        float facing, frame, gap = inkGap(guide, here, other, int2(gid), steps[k], ink, facing);
        float weight = inkBetween(here, other, gap, facing, tiles, owner, mine, frame);
        if (weight > most) {
            most = weight;
            framed = frame;
            look = owner;
            normal = here.look == owner ? here.normal : other.normal;
            away = other.away;
            pen = mine ? here.pen : other.pen;
            from = mine ? int2(gid) : next;
            inward = mine ? -steps[k] : steps[k];
        }
    }
    float reach = 0.0f;
    if (here.marked && here.look != 0u) {
        AnimeLook a = animeLook(here.look, tiles);
        if (a.line > 0.0f && a.inner > most) { most = a.inner; look = here.look; pen = here.pen; inward = int2(0); }
    }
    if (most > 0.0f) {
        // A pen presses harder on the underside.
        AnimeLook a = animeLook(look, tiles);
        float pressure = a.illustrated ? mix(1.18f, 0.53f, smoothstep(-0.45f, 0.90f, normal.y))
                                       : mix(1.18f, 0.82f, saturate(0.5f + 0.5f * normal.y));
        reach = most * a.line * inkFar(a, here.look == look ? here.away : away) * ink.more.w * pressure * pen;
        // Outlines against the background keep a thin line even on the narrowest leaf.
        if (reach > 0.0f && any(inward != 0)) {
            float breadth = inkBreadth(guide, from, inward, reach, ink);
            // At the small steps of a slanted strand the way inward runs along it, so the way across counts as well. Otherwise dots appear.
            if (breadth > reach) breadth = min(breadth, inkBreadth(guide, from, inward.yx, reach, ink) + inkBreadth(guide, from, -inward.yx, reach, ink) - 1.0f);
            // Between thin strands a line would only be clutter, so it fades there. An outline stays.
            float outline = smoothstep(0.6f, 1.0f, most);
            reach *= mix(max(0.45f * outline, 0.8f * framed), 1.0f, smoothstep(mix(2.5f, 1.0f, outline), mix(9.0f, 6.0f, outline), breadth / reach));
            // It never gets thinner than the eye can follow, however small the figure is.
            reach = max(reach, framed * a.line * 0.6f * float(ink.size.z));
        }
    }
    // Haze takes weight from a line as well as color.
    float air = reach > 0.0f && ink.fog.w > 1e-6f ? inkAir(inkPlace(guide, from, ink), ink) : 0.0f;
    reach *= 1.0f - 0.5f * air;
    float closed = inkContact(guide, int2(gid), here, ink, tiles);
    edges.write(uint4(uint(as_type<ushort>(half(reach))) | uint(round(saturate(air) * 255.0f)) << 16 | uint(round(closed * 255.0f)) << 24, look | uint(round(saturate(most) * 255.0f)) << 24, 0u, 0u), gid);
}

// Tight folds have no step in depth. There the surface turns toward itself within the width of a few lines.
inline float inkValley(texture2d<uint, access::read> guide, int2 at, constant InkUniforms& ink, device const uint2* tiles, thread uint& look) {
    InkPlace here = inkPlace(guide, at, ink);
    look = here.look;
    if (here.empty || here.look == 0u || here.normal.z < 0.15f) return 0.0f;
    AnimeLook a = animeLook(here.look, tiles);
    if (a.folds <= 0.0f || a.line <= 0.0f) return 0.0f;
    int far = max(1, int(round(ink.more.w * 1.6f)));
    const int2 ways[4] = { int2(1, 0), int2(0, 1), int2(1, 1), int2(1, -1) };
    float most = 0.0f;
    for (uint k = 0u; k < 4u; ++k) {
        InkPlace p = inkPlace(guide, at - ways[k] * far, ink), q = inkPlace(guide, at + ways[k] * far, ink);
        if (p.object != here.object || q.object != here.object || p.look != here.look || q.look != here.look) continue;
        float3 way = q.at - p.at;
        float size = length(way);
        if (size > 6.0f * length((q.at - here.at).xy) + 1e-6f || min(p.normal.z, q.normal.z) < 0.1f) continue;
        most = max(most, dot(p.normal - q.normal, way / max(size, 1e-9f)));
    }
    float least = mix(1.3f, 0.35f, a.folds);
    return smoothstep(least, least + 0.35f, most) * a.inner * inkFar(a, here.away) * here.pen;
}

// Narrow shadows inside folds: how far the surface closes over the width of a fold, 0 to 1. The strokes end in points by themselves.
inline float inkFoldShade(texture2d<uint, access::read> guide, int2 at, constant InkUniforms& ink, device const uint2* tiles, thread uint& look) {
    InkPlace here = inkPlace(guide, at, ink);
    look = here.look;
    if (here.empty || here.look == 0u) return 0.0f;
    AnimeLook a = animeLook(here.look, tiles);
    if (a.foldShade <= 0.0f) return 0.0f;
    float pixels = 0.25f * a.foldSize * ink.view.y * float(ink.size.y) / (ink.more.z > 0.5f ? max(here.away, 1e-4f) : 1.0f);
    if (pixels < 1.0f) return 0.0f;
    pixels = min(pixels, 48.0f);
    int patch = max(1, int(round(pixels * 0.35f)));
    float most = 0.0f;
    for (uint k = 0u; k < 8u; ++k) {
        float angle = float(k) * 0.3926991f;
        int2 way = int2(round(float2(cos(angle), sin(angle)) * pixels));
        InkPlace p = inkPlace(guide, at - way, ink), q = inkPlace(guide, at + way, ink);
        if (p.object != here.object || q.object != here.object || p.look != here.look || q.look != here.look) continue;
        float3 over = q.at - p.at;
        float size = length(over);
        // A step in depth is a hem or an edge, not a fold.
        if (abs(over.z) > 3.0f * length(over.xy) + 1e-6f || abs(dot(here.at - 0.5f * (p.at + q.at), here.normal)) > 0.6f * size) continue;
        // The mean slope of a patch on each side. Folds much finer than this one, as in a frill, cancel out in it. Read one by one they
        // would leave grainy spots.
        float3 one = p.normal, two = q.normal;
        for (uint m = 0u; m < 4u; ++m) {
            int2 aside = int2(m < 2u ? patch : -patch, (m & 1u) != 0u ? patch : -patch);
            InkPlace a1 = inkPlace(guide, at - way + aside, ink), b1 = inkPlace(guide, at + way + aside, ink);
            one += a1.object == here.object && a1.look == here.look ? a1.normal : p.normal;
            two += b1.object == here.object && b1.look == here.look ? b1.normal : q.normal;
        }
        most = max(most, dot(one - two, over / max(size, 1e-9f)) * 0.2f);
    }
    return smoothstep(0.28f, 0.42f, most) * a.foldShade * smoothstep(1.0f, 2.5f, pixels);
}

// Paint and dye wear off where a surface turns outward or ends: how far it has here, 0 to 1. Broken up, as wear is.
inline float inkWear(texture2d<uint, access::read> guide, int2 at, constant InkUniforms& ink, device const uint2* tiles) {
    InkPlace here = inkPlace(guide, at, ink);
    if (here.empty || here.look == 0u) return 0.0f;
    AnimeLook a = animeLook(here.look, tiles);
    if (a.wear <= 0.0f) return 0.0f;
    float pixels = 0.25f * a.wearSize * ink.view.y * float(ink.size.y) / (ink.more.z > 0.5f ? max(here.away, 1e-4f) : 1.0f);
    float small = smoothstep(0.35f, 1.0f, pixels);
    if (small <= 0.0f) return 0.0f;
    pixels = clamp(pixels, 1.0f, 48.0f);
    float turn = 0.0f, rim = 0.0f;
    for (uint k = 0u; k < 8u; ++k) {
        float angle = float(k) * 0.3926991f;
        int2 way = int2(round(float2(cos(angle), sin(angle)) * pixels));
        InkPlace p = inkPlace(guide, at - way, ink), q = inkPlace(guide, at + way, ink);
        bool inP = p.object == here.object && p.look == here.look, inQ = q.object == here.object && q.look == here.look;
        if (inP && inQ) {
            float3 over = q.at - p.at;
            float size = length(over);
            if (abs(dot(here.at - 0.5f * (p.at + q.at), here.normal)) <= 0.6f * size) turn = max(turn, dot(q.normal - p.normal, over / max(size, 1e-9f)));
        }
        // The end of a strap or a sole: what lies beyond is farther away. A round side that turns away has no such edge.
        if (inP != inQ) {
            InkPlace other = inP ? q : p;
            if (other.empty || other.away > here.away + 0.25f * a.wearSize) rim = max(rim, smoothstep(0.35f, 0.65f, here.normal.z));
        }
    }
    float most = max(smoothstep(0.35f, 0.95f, turn), 0.85f * rim);
    return smoothstep(0.0f, 0.3f, most - 0.95f * here.pattern) * a.wear * small;
}

kernel void ink_lines_kernel(
    uint2 gid [[thread_position_in_grid]],
    constant InkUniforms& ink [[buffer(0)]],
    device const uint2* tiles [[buffer(1)]],
    texture2d<uint, access::read> guide [[texture(0)]],
    texture2d<uint, access::read> edges [[texture(1)]],
    texture2d<float, access::read> source [[texture(2)]],
    texture2d<float, access::write> target [[texture(3)]]
) {
    if (gid.x >= target.get_width() || gid.y >= target.get_height()) return;
    float4 color = source.read(gid);
    const float scale = float(ink.size.z);
    const float2 middle = (float2(gid) + 0.5f) * scale - 0.5f;
    const int2 near = int2(round(middle)), size = int2(ink.size.xy);
    const int reach = max(int(ink.size.w), 2);
    // The soft shade comes in a pattern of 4 by 4 pixels. This many to each side, with half the weight at the ends, hold each of its places
    // equally often, so that none of it shows.
    const int even = max(2, int(ink.paper.w));
    const int extent = max(even, reach);
    uint folded = 0u;
    float shade = inkFoldShade(guide, clamp(near, int2(0), size - 1), ink, tiles, folded);
    if (shade > 0.0f) { AnimeLook f = animeLook(folded, tiles); color.rgb *= mix(float3(1.0f), animeTint(f.shadow, color.rgb, f.ownHue), shade); }
    float worn = inkWear(guide, clamp(near, int2(0), size - 1), ink, tiles);
    if (worn > 0.0f) color.rgb = mix(color.rgb, max(color.rgb, 0.0f) * 2.2f + 0.02f * color.a, worn);
    float cover = 0.0f, outer = 1.0f, air = 0.0f, closed = 0.0f, looked = 0.0f, company = 0.0f;
    uint look = 0u;
    int2 best = near;
    for (int y = -extent; y <= extent; ++y) {
        for (int x = -extent; x <= extent; ++x) {
            int2 at = near + int2(x, y);
            if (any(at < 0) || any(at >= size)) continue;
            uint2 edge = edges.read(uint2(at)).xy;
            if (abs(x) <= even && abs(y) <= even) {
                float share = (abs(x) == even ? 0.5f : 1.0f) * (abs(y) == even ? 0.5f : 1.0f);
                closed += share * float(edge.x >> 24);
                looked += share;
            }
            if (edge.y == 0u || abs(x) > reach || abs(y) > reach) continue;
            company += min(1.0f, float(as_type<half>(ushort(edge.x & 0xffffu))));
            float over = (float(as_type<half>(ushort(edge.x & 0xffffu))) - length(float2(at) - middle)) / scale + 0.5f - 0.5f / scale;
            if (over > cover) { cover = over; best = at; look = inkLook(edge.y); outer = float(edge.y >> 24) / 255.0f; air = float((edge.x >> 16) & 0xffu) / 255.0f; }
        }
    }
    // A line inside a shape runs on through its surroundings. Dots do not, and fade. Its ends get a finer point as well.
    if (cover > 0.0f && outer < 0.95f && (guide.read(uint2(clamp(best, int2(0), size - 1))).w & 0x800000u) == 0u) cover *= smoothstep(0.8f, 1.6f, company / float(2 * reach + 1));
    uint owned = inkLook(guide.read(uint2(clamp(near, int2(0), size - 1))).w);
    if (closed > 0.0f && owned != 0u) {
        AnimeLook a = animeLook(owned, tiles);
        float deep = closed / (looked * 255.0f), narrow = 0.0f, dark = max(a.contact - 1.0f, 0.0f);
        // Above 1 the shade gathers in narrow grooves, as between strands of hair, and goes on to the accent there. A broad hollow, as
        // under a layer of hair, is as deep all around and gets quieter instead.
        if (dark > 0.0f && deep > 0.02f) {
            InkPlace here = inkPlace(guide, clamp(near, int2(0), size - 1), ink);
            float pixels = min(a.contactSize * ink.view.y * 0.5f * float(ink.size.y) / (ink.more.z > 0.5f ? max(here.away, 1e-4f) : 1.0f), 160.0f), around = 0.0f;
            // Every place of the tile is read once, always with the same direction for the surroundings, so that none of the pattern shows.
            float inside = 0.0f;
            for (uint k = 0u; k < 16u; ++k) {
                int2 place = ((int2(int(k & 3u), int(k >> 2u)) - near + 2) & 3) - 2;
                float angle = (float((k * 7u) & 15u) + 0.5f) * 0.3926991f;
                int2 ring = int2(round(float2(cos(angle), sin(angle)) * pixels * ((k & 1u) != 0u ? 0.55f : 0.38f) * 0.25f)) * 4;
                inside += float(edges.read(uint2(clamp(near + place, int2(0), size - 1))).x >> 24) / 4080.0f;
                around += float(edges.read(uint2(clamp(near + place + ring, int2(0), size - 1))).x >> 24) / 4080.0f;
            }
            narrow = smoothstep(0.02f, 0.30f, inside - around);
        }
        color.rgb *= mix(float3(1.0f), animeTint(a.shadow, color.rgb, a.ownHue), deep * (1.0f - 0.7f * min(dark * 1.4f, 1.0f) * (1.0f - narrow)));
        color.rgb *= mix(float3(1.0f), animeTint(a.accent, color.rgb, a.ownHue), dark * smoothstep(0.30f, 0.75f, deep) * narrow);
    }
    float valley = 0.0f, strongest = 0.0f;
    uint own = 0u, other = 0u;
    for (uint k = 0u; k < ink.size.z; ++k) {
        float strength = inkValley(guide, int2(gid * ink.size.z) + int2(int(k)), ink, tiles, other);
        valley += strength / scale;
        // Use the strongest fold's ink. Ties keep the first spatial sample, independent of table offsets.
        if (strength > strongest) { strongest = strength; own = other; }
    }
    if (valley > cover) { cover = valley; look = own; outer = 0.5f; air = inkAir(inkPlace(guide, clamp(near, int2(0), size - 1), ink), ink); }
    if (look != 0u) {
        cover = saturate(cover);
        // Lines inside a shape are a darker shade of its own color, the outer one is ink with a hint of it.
        AnimeLook a = animeLook(look, tiles);
        float3 stroke = mix(animeStroke(a, color.rgb, outer), ink.fog.rgb, air);
        color = float4(mix(color.rgb, stroke, cover), max(color.a, cover));
    }
    // Quiet paper under the whole drawing.
    uint own2 = look != 0u ? look : inkLook(guide.read(uint2(clamp(near, int2(0), size - 1))).w);
    if (own2 != 0u) {
        float2 on = (float2(gid) + ink.paper.xy) * ink.paper.z;
        float grain = animeNoise(float3(on, 0.5f)) * 0.6f + animeNoise(float3(on * 0.31f, 7.5f)) * 0.4f;
        color.rgb *= 1.0f + 0.32f * animeLook(own2, tiles).paper * grain;
        if (ink.film.y >= 0.0f) {
            // What the air hides belongs to the haze behind it and takes the film curve as the haze does.
            float solid = color.a > 1e-4f ? min(color.a, 1.0f) : 1.0f;
            float3 seen = max(color.rgb / solid, 0.0f);
            float3 kept = beforeToneMap(seen * ink.film.x, uint(ink.film.y)) / ink.film.x;
            color.rgb = mix(kept, seen, inkAir(inkPlace(guide, clamp(near, int2(0), size - 1), ink), ink)) * solid;
        }
    }
    target.write(color, gid);
}

kernel void post_bloom_extract_kernel(
    uint2 gid [[thread_position_in_grid]],
    constant PostProcessUniforms& pp [[buffer(0)]],
    texture2d<float, access::read> hdrIn [[texture(0)]],
    texture2d<float, access::write> bloomOut [[texture(1)]]
) {
    if (gid.x >= bloomOut.get_width() || gid.y >= bloomOut.get_height()) {
        return;
    }

    // The glow works at half the size, and at full size in a small picture.
    uint every = bloomOut.get_width() < pp.width ? 2u : 1u;
    uint2 base = gid * every;
    float3 c0 = hdrIn.read(min(base + uint2(0u, 0u), uint2(pp.width - 1u, pp.height - 1u))).rgb;
    float3 c1 = hdrIn.read(min(base + uint2(1u, 0u) * (every - 1u), uint2(pp.width - 1u, pp.height - 1u))).rgb;
    float3 c2 = hdrIn.read(min(base + uint2(0u, 1u) * (every - 1u), uint2(pp.width - 1u, pp.height - 1u))).rgb;
    float3 c3 = hdrIn.read(min(base + uint2(1u, 1u) * (every - 1u), uint2(pp.width - 1u, pp.height - 1u))).rgb;

    float3 avg = max((c0 + c1 + c2 + c3) * 0.25f, float3(0.0f)) * pp.params1.y;
    float luma = dot(avg, float3(0.2126f, 0.7152f, 0.0722f));
    float threshold = max(pp.params0.z, 0.05f);
    float knee = threshold * 0.35f;
    float soft = clamp(luma - threshold + knee, 0.0f, 2.0f * knee);
    soft = (soft * soft) / max(4.0f * knee, 1e-4f);
    float contrib = max(soft, luma - threshold) / max(luma, 1e-4f);
    float3 bright = avg * max(contrib, 0.0f);
    bright = min(bright, float3(16.0f));
    bloomOut.write(float4(bright, 1.0f), gid);
}

kernel void post_bloom_blur_kernel(
    uint2 gid [[thread_position_in_grid]],
    constant PostProcessUniforms& pp [[buffer(0)]],
    texture2d<float, access::sample> bloomIn [[texture(0)]],
    texture2d<float, access::write> bloomOut [[texture(1)]]
) {
    uint bw = bloomIn.get_width();
    uint bh = bloomIn.get_height();
    if (gid.x >= bw || gid.y >= bh) {
        return;
    }

    // Each sample lies between two pixels and reads both, so that none is skipped. Skipped rows would show as stripes in the glow.
    // In a smaller picture the weights fall off sooner, which keeps the glow as wide as it is at full size.
    constexpr sampler between(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 pixel = 1.0f / float2(float(bw), float(bh));
    float2 uv = (float2(gid) + 0.5f) * pixel;
    // A wide glow takes several rounds. The later ones reach farther, over a picture that the earlier ones made smooth.
    float reach = max(length(pp.params1.zw), 1e-3f), apart = max(reach, 1.0f), narrow = min(reach, 1.0f);
    float2 step = pp.params1.zw / reach * apart * pixel;
    float fall = -0.5f / max(narrow * narrow * 12.917448f, 0.05f);
    float3 sum = bloomIn.sample(between, uv, level(0.0f)).rgb;
    float total = 1.0f;
    for (int k = 1; k < 8; k += 2) {
        float near = exp(float(k * k) * fall);
        float far = exp(float((k + 1) * (k + 1)) * fall);
        float weight = near + far;
        float2 away = step * (float(k) + far / max(weight, 1e-20f));
        sum += (bloomIn.sample(between, uv + away, level(0.0f)).rgb + bloomIn.sample(between, uv - away, level(0.0f)).rgb) * weight;
        total += 2.0f * weight;
    }
    sum /= total;
    bloomOut.write(float4(sum, 1.0f), gid);
}

kernel void post_bloom_composite_kernel(
    uint2 gid [[thread_position_in_grid]],
    constant PostProcessUniforms& pp [[buffer(0)]],
    texture2d<float, access::read> hdrIn [[texture(0)]],
    texture2d<float, access::sample> bloomTex [[texture(1)]],
    texture2d<float, access::write> hdrOut [[texture(2)]],
    sampler linearSampler [[sampler(0)]]
) {
    if (gid.x >= pp.width || gid.y >= pp.height) {
        return;
    }

    float4 base = hdrIn.read(gid);
    float2 uv = (float2(gid) + 0.5f) / float2(float(pp.width), float(pp.height));
    float3 color = base.rgb;

    if ((pp.flags & kPostFlagBloom) != 0u && pp.params0.w > 1e-4f) {
        // An odd row or column at the end is not in the glow, which must not stretch over it.
        float2 glowing = float2(float(bloomTex.get_width()), float(bloomTex.get_height())) * (bloomTex.get_width() < pp.width ? 2.0f : 1.0f);
        float3 bloom = bloomTex.sample(linearSampler, (float2(gid) + 0.5f) / glowing, level(0.0f)).rgb;
        float invExposure = 1.0f / max(pp.params1.y, 1e-4f);
        color += bloom * (pp.params0.w * invExposure);
    }

    float vignette = clamp(pp.params1.x, 0.0f, 1.0f);
    if (vignette > 1e-4f) {
        float2 d = uv * 2.0f - 1.0f;
        float r2 = dot(d, d);
        float vFactor = saturate(1.0f - r2 * 0.45f * vignette);
        color *= vFactor;
    }

    hdrOut.write(float4(color, base.a), gid);
}

// Resolve writes straight sRGB. FXAA keeps the center coverage, so a
// neighbor with less coverage supplies color only for the shared fraction.
// Invisible texels have no say in edge detection or the final blend.
static inline float3 fxaaNeighbor(float4 center, float4 tap) {
    if (tap.a >= center.a) return tap.rgb;
    return mix(center.rgb, tap.rgb, tap.a / center.a);
}

kernel void post_fxaa_kernel(
    uint2 gid [[thread_position_in_grid]],
    constant PostProcessUniforms& pp [[buffer(0)]],
    texture2d<float, access::read> srgbIn [[texture(0)]],
    texture2d<float, access::write> srgbOut [[texture(1)]]
) {
    if (gid.x >= pp.width || gid.y >= pp.height) {
        return;
    }

    float4 center = srgbIn.read(gid);
    if (center.a == 0.0f || (pp.flags & kPostFlagFXAA) == 0u || gid.x == 0u || gid.y == 0u || gid.x + 1u >= pp.width || gid.y + 1u >= pp.height) {
        srgbOut.write(center, gid);
        return;
    }

    float3 rgbNW = fxaaNeighbor(center, srgbIn.read(uint2(gid.x - 1u, gid.y - 1u)));
    float3 rgbNE = fxaaNeighbor(center, srgbIn.read(uint2(gid.x + 1u, gid.y - 1u)));
    float3 rgbSW = fxaaNeighbor(center, srgbIn.read(uint2(gid.x - 1u, gid.y + 1u)));
    float3 rgbSE = fxaaNeighbor(center, srgbIn.read(uint2(gid.x + 1u, gid.y + 1u)));
    float3 rgbN  = fxaaNeighbor(center, srgbIn.read(uint2(gid.x, gid.y - 1u)));
    float3 rgbS  = fxaaNeighbor(center, srgbIn.read(uint2(gid.x, gid.y + 1u)));
    float3 rgbW  = fxaaNeighbor(center, srgbIn.read(uint2(gid.x - 1u, gid.y)));
    float3 rgbE  = fxaaNeighbor(center, srgbIn.read(uint2(gid.x + 1u, gid.y)));

    const float3 lumaW = float3(0.299f, 0.587f, 0.114f);
    float lumaM  = dot(center.rgb, lumaW);
    float lumaN  = dot(rgbN, lumaW);
    float lumaS  = dot(rgbS, lumaW);
    float lumaW0 = dot(rgbW, lumaW);
    float lumaE0 = dot(rgbE, lumaW);

    float lumaMin = min(lumaM, min(min(lumaN, lumaS), min(lumaW0, lumaE0)));
    float lumaMax = max(lumaM, max(max(lumaN, lumaS), max(lumaW0, lumaE0)));
    float lumaRange = lumaMax - lumaMin;

    if (lumaRange < max(0.0312f, lumaMax * 0.125f)) {
        srgbOut.write(center, gid);
        return;
    }

    float lumaNW = dot(rgbNW, lumaW);
    float lumaNE = dot(rgbNE, lumaW);
    float lumaSW = dot(rgbSW, lumaW);
    float lumaSE = dot(rgbSE, lumaW);

    // An edge or thin rail already aligned to the pixel grid has no
    // staircase to smooth. Avoid bleeding across it with the subpixel mix.
    float alongX = max(max(abs(lumaNW - lumaN), abs(lumaNE - lumaN)),
                       max(max(abs(lumaW0 - lumaM), abs(lumaE0 - lumaM)),
                           max(abs(lumaSW - lumaS), abs(lumaSE - lumaS))));
    float alongY = max(max(abs(lumaNW - lumaW0), abs(lumaSW - lumaW0)),
                       max(max(abs(lumaN - lumaM), abs(lumaS - lumaM)),
                           max(abs(lumaNE - lumaE0), abs(lumaSE - lumaE0))));
    if (min(alongX, alongY) < lumaRange * 0.03125f) {
        srgbOut.write(center, gid);
        return;
    }

    float edgeH = abs(lumaNW + lumaNE - 2.0f * lumaN) + 2.0f * abs(lumaW0 + lumaE0 - 2.0f * lumaM) + abs(lumaSW + lumaSE - 2.0f * lumaS);
    float edgeV = abs(lumaNW + lumaSW - 2.0f * lumaW0) + 2.0f * abs(lumaN + lumaS - 2.0f * lumaM) + abs(lumaNE + lumaSE - 2.0f * lumaE0);
    bool isHoriz = (edgeH >= edgeV);

    float3 blendA = isHoriz ? (rgbN + rgbS) * 0.5f : (rgbW + rgbE) * 0.5f;
    float3 blendB = (rgbN + rgbS + rgbW + rgbE + 0.5f * (rgbNW + rgbNE + rgbSW + rgbSE)) / 6.0f;
    float subpix = saturate(abs(dot(blendB, lumaW) - lumaM) / max(lumaRange, 1e-4f));
    float subpixFactor = smoothstep(0.0f, 1.0f, subpix);
    subpixFactor = subpixFactor * subpixFactor * 0.65f;

    float3 outRGB = mix(center.rgb, mix(blendA, blendB, 0.35f), subpixFactor);
    srgbOut.write(float4(outRGB, center.a), gid);
}

// Expand the changed area of a smaller paint map into its atlas slice.
// The writable view is linear RGBA8 even when sampling the atlas as sRGB.
kernel void paint_preview_kernel(
    device const uchar4 *rgba [[buffer(0)]],
    constant uint4 &patch [[buffer(1)]],   // x, y, row length, slice
    constant uint4 &area [[buffer(2)]],    // atlas origin, source map dimensions
    texture2d_array<float, access::write> atlas [[texture(0)]],
    uint2 position [[thread_position_in_grid]]
) {
    uint2 to = area.xy + position;
    uint2 from = to * area.zw / uint2(atlas.get_width(), atlas.get_height()) - patch.xy;
    atlas.write(float4(rgba[from.y * patch.z + from.x]) / 255.0f, to, patch.w);
}

"""#
}
