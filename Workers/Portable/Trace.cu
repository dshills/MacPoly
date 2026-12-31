// Surface-1 paths, matched to the uncalibrated Metal tracer. See
// docs/DISTRIBUTED_SHADING.md for the sampling and transport contract.
#include <cuda_runtime.h>
#include "GPU.h"
#include <optix_device.h>

extern "C" {
__constant__ mp::Params params;
}

namespace {
constexpr float pi = 3.14159265358979323846f;
constexpr float slope = .25f; // squared roughness
constexpr float epsilon = .001f;
constexpr unsigned seed = 0x9e3779b9u;

__device__ float3 operator+(float3 a, float3 b) { return {a.x+b.x, a.y+b.y, a.z+b.z}; }
__device__ float3 operator-(float3 a, float3 b) { return {a.x-b.x, a.y-b.y, a.z-b.z}; }
__device__ float3 operator-(float3 v) { return {-v.x, -v.y, -v.z}; }
__device__ float3 operator*(float3 a, float3 b) { return {a.x*b.x, a.y*b.y, a.z*b.z}; }
__device__ float3 operator*(float3 a, float s) { return {a.x*s, a.y*s, a.z*s}; }
__device__ float3 operator/(float3 a, float s) { return {a.x/s, a.y/s, a.z/s}; }
__device__ float3 rgb(float4 c) { return {c.x, c.y, c.z}; }
__device__ float4 rgba(float3 c, float a) { return {c.x, c.y, c.z, a}; }
__device__ float dot(float3 a, float3 b) { return a.x*b.x + a.y*b.y + a.z*b.z; }
__device__ float3 cross(float3 a, float3 b) {
    return {a.y*b.z-a.z*b.y, a.z*b.x-a.x*b.z, a.x*b.y-a.y*b.x};
}
__device__ float peak(float3 v) { return fmaxf(v.x, fmaxf(v.y, v.z)); }
__device__ bool valid(float3 v) { return isfinite(v.x) && isfinite(v.y) && isfinite(v.z); }
__device__ float3 unit(float3 v, float3 fallback) {
    float d = dot(v, v);
    return d > 1.e-12f && isfinite(d) ? v * rsqrtf(d) : fallback;
}
__device__ float luminance(float3 c) { return dot(c, {.2126f, .7152f, .0722f}); }
__device__ float fract(float x) { return x - floorf(x); }
__device__ float3 blend(float3 a, float3 b, float w) { return a + (b - a)*w; }
__device__ float4 blend(float4 a, float4 b, float w) {
    return rgba(blend(rgb(a), rgb(b), w), a.w + (b.w - a.w)*w);
}

__device__ unsigned pcg(unsigned v) {
    unsigned a = v * 747796405u + 2891336453u;
    unsigned b = ((a >> ((a >> 28) + 4)) ^ a) * 277803737u;
    return b ^ (b >> 22);
}
__device__ float draw(unsigned& state) {
    state = pcg(state);
    return float(state & 0xffffffu) / 16777216.f;
}
__device__ unsigned initialState(unsigned x, unsigned y, unsigned s) {
    return pcg(x + y*4099u + s*104729u + seed*65537u + 17u);
}
__device__ float2 jitter(unsigned x, unsigned y, unsigned s) {
    unsigned p = pcg(x*1973u + y*9277u + seed*26699u + 911u);
    // Round separately even if nvcc otherwise contracts multiply-adds.
    float u = __fadd_rn(float(p & 65535u) / 65536.f, __fmul_rn(float(s+1), .7548776662466927f));
    float v = __fadd_rn(float(p >> 16) / 65536.f, __fmul_rn(float(s+1), .5698402909980532f));
    return {fract(u), fract(v)};
}
__device__ float3 unproject(float x, float y, float z) {
    const float* m = params.invVP;
    float3 p{m[0]*x + m[4]*y + m[8]*z + m[12],
             m[1]*x + m[5]*y + m[9]*z + m[13],
             m[2]*x + m[6]*y + m[10]*z + m[14]};
    float w = m[3]*x + m[7]*y + m[11]*z + m[15];
    // Metal multiplies by the reciprocal of the shared denominator. The
    // rounding order matters at a silhouette, even at constant sample index.
    return p * __frcp_rn(fabsf(w) > 1.e-6f ? w : 1.f);
}
__device__ float3 camera(unsigned x, unsigned y, float2 offset, float dx = 0, float dy = 0) {
    float nx = 2.f*((float(x)+offset.x)*__frcp_rn(float(params.width))) - 1.f;
    float ny = 1.f - 2.f*((float(y)+offset.y)*__frcp_rn(float(params.height)));
    nx += dx;
    ny += dy;
    float3 v = unproject(nx, ny, 1.f) - unproject(nx, ny, 0.f);
    float d = dot(v, v);
    // Round the reciprocal square root once, as in Metal precise::rsqrt.
    return d > 1.e-12f && isfinite(d) ? v * __frsqrt_rn(d) : float3{0,0,-1};
}

// Bilinear filtering at texel centers. Color maps repeat on both axes,
// while the studio dome clamps latitude to its first and last rows.
struct Axis { unsigned a, b; float weight; };
__device__ Axis axis(float uv, unsigned size, bool repeat) {
    float q = isfinite(uv) ? uv : 0.f;
    float p = (repeat ? fract(q) : __saturatef(q))*size - .5f;
    int i = int(floorf(p));
    unsigned a = i < 0 ? (repeat ? size-1 : 0) : unsigned(i);
    unsigned b = i+1 >= int(size) ? (repeat ? 0 : size-1) : unsigned(i+1);
    return {a, b, p - floorf(p)};
}
__device__ float linear(unsigned char value) {
    // Apple rgba8Unorm_srgb returns 12-bit linear texels. Match that grid
    // before filtering: a small shift in luminance can flip the sampled lobe.
    return params.linear[value];
}
__device__ float3 decode(uchar4 c) { return {linear(c.x), linear(c.y), linear(c.z)}; }
__device__ float3 decode(float4 c) { return rgb(c); }
template<typename T>
__device__ float3 bilinear(const T* image, unsigned w, Axis x, Axis y) {
    float3 a = blend(decode(image[y.a*w+x.a]), decode(image[y.a*w+x.b]), x.weight);
    float3 b = blend(decode(image[y.b*w+x.a]), decode(image[y.b*w+x.b]), x.weight);
    return blend(a, b, y.weight);
}
__device__ float3 albedo(const mp::Material& material, float2 uv) {
    float3 c = material.color;
    if (material.pixels) {
        c = c * bilinear(material.pixels, material.width, axis(uv.x, material.width, true),
                         axis(uv.y, material.height, true));
    }
    return {__saturatef(c.x), __saturatef(c.y), __saturatef(c.z)};
}
__device__ float3 dome(float3 d) {
    float u = (d.x == 0 && d.z == 0) ? .5f : atan2f(d.z, d.x)/(2*pi) + .5f;
    float v = acosf(fmaxf(-1.f, fminf(d.y, 1.f))) / pi;
    return bilinear(params.dome, 256, axis(u, 256, true), axis(v, 128, false));
}

struct Hit {
    bool exterior;
    unsigned instance, primitive;
    float2 bary;
    float distance;
    float3 position, geometric, normal, color;
};

// Visibility queries need neither a Hit in local memory nor a shader call.
// Only opaque shadows can stop early. Probes must find the closest primitive.
__device__ __forceinline__ bool intersect(float3 origin, float3 direction,
                                          float nearT, float farT, bool shadow) {
    unsigned flags = OPTIX_RAY_FLAG_DISABLE_ANYHIT;
    if (shadow) flags |= OPTIX_RAY_FLAG_TERMINATE_ON_FIRST_HIT;
    optixTraverse(params.world, origin, direction, nearT, farT, 0.f, OptixVisibilityMask(255),
                  flags, 0, 1, 0);
    return optixHitObjectIsHit();
}

// All geometry is triangle GAS under exactly one static instance transform.
__device__ float3 transformVector(const float4* m, float3 v) {
    return {dot(rgb(m[0]), v), dot(rgb(m[1]), v), dot(rgb(m[2]), v)};
}
__device__ float3 transformNormal(const float4* inv, float3 n) {
    return rgb(inv[0])*n.x + rgb(inv[1])*n.y + rgb(inv[2])*n.z;
}

__device__ __forceinline__ bool trace(Hit& hit, float3 origin, float3 direction,
                                      float nearT, float farT) {
    if (!intersect(origin, direction, nearT, farT, false)) return false;
    hit.instance = optixHitObjectGetInstanceId();
    hit.primitive = optixHitObjectGetPrimitiveIndex();
    // Triangle attributes 0 and 1 carry the two Float32 barycentrics.
    hit.bary = {__uint_as_float(optixHitObjectGetAttribute_0()),
                __uint_as_float(optixHitObjectGetAttribute_1())};
    if (params.mode == 2) return true;

    const auto& instance = params.instances[hit.instance];
    const auto& mesh = params.meshes[instance.mesh];
    uint3 tri = mesh.indices[hit.primitive];
    float u = hit.bary.x, v = hit.bary.y, w = fmaxf(0.f, 1.f-u-v);
    const auto& material = params.materials[instance.material];
    float2 uv{};
    if (material.pixels) {
        float2 a = mesh.uvs[tri.x], b = mesh.uvs[tri.y], c = mesh.uvs[tri.z];
        uv = {a.x*w+b.x*u+c.x*v, a.y*w+b.y*u+c.y*v};
    }
    hit.color = albedo(material, uv);
    if (params.mode == 1) return true;

    float3 p = mesh.positions[tri.x], q = mesh.positions[tri.y], r = mesh.positions[tri.z];
    auto handle = optixHitObjectGetTransformListHandle(0);
    const float4* m = optixGetInstanceTransformFromHandle(handle);
    hit.position = transformVector(m, p*w + q*u + r*v) + float3{m[0].w, m[1].w, m[2].w};
    hit.distance = optixHitObjectGetRayTmax();
    // Subtract locally, then normalize at unit scale to preserve small triangles.
    float3 face = cross(transformVector(m, q-p), transformVector(m, r-p));
    float major = peak({fabsf(face.x), fabsf(face.y), fabsf(face.z)});
    float3 ng = unit(face / fmaxf(major, 1.e-30f), {0,1,0});
    if (instance.parity < 0) ng = -ng;
    float3 view = -direction;
    bool front = dot(view, ng) > 0.f;
    hit.exterior = front || mesh.open;
    hit.geometric = front ? ng : -ng;
    float3 n = mesh.normals[tri.x]*w + mesh.normals[tri.y]*u + mesh.normals[tri.z]*v;
    n = unit(transformNormal(optixGetInstanceInverseTransformFromHandle(handle), n), ng);
    if (dot(n, hit.geometric) < 0) n = -n;
    hit.normal = dot(n, view) < 1.e-4f ? hit.geometric : n;
    return true;
}

__device__ float fresnel(float cosine) {
    float x = __saturatef(1.f-cosine), xx = x*x;
    return .04f + .96f*(xx*xx*x);
}
__device__ float smithLambda(float cosine) {
    float c2 = fmaxf(cosine*cosine, 1.e-6f);
    float t2 = fmaxf(1.f-c2, 0.f) / c2;
    return .5f*(sqrtf(1.f + slope*slope*t2) - 1.f);
}
__device__ float3 brdf(const Hit& hit, float3 view, float3 light, float nl) {
    float nv = fmaxf(dot(hit.normal, view), 1.e-4f);
    float3 halfWay = unit(view+light, hit.normal);
    float nh = fmaxf(dot(hit.normal, halfWay), 0.f);
    float denom = nh*nh*(slope*slope-1.f) + 1.f;
    float d = slope*slope / fmaxf(pi*denom*denom, 1.e-7f);
    float g = 1.f / (1.f + smithLambda(nv) + smithLambda(nl));
    float f = fresnel(dot(halfWay, view));
    float spec = d*g*f / fmaxf(4.f*nv*nl, 1.e-5f);
    return (hit.color * (1.f-f)) * (1.f/pi) + float3{spec, spec, spec};
}

// After the first scatter, sample one lamp in manifest order. The profile
// permits up to 16. An all-dark set consumes no random dimension.
__device__ float chooseLamp(const Hit& hit, unsigned& rng, unsigned& chosen) {
    float weights[16];
    float total = 0;
    for (unsigned i = 0; i < params.lightCount; ++i) {
        const auto& lamp = params.lights[i];
        float3 delta = lamp.position - hit.position;
        float d2 = fmaxf(dot(delta, delta), 1.e-3f);
        float facing = fmaxf(dot(hit.normal, delta * rsqrtf(d2)), .05f);
        weights[i] = (luminance(lamp.color) * lamp.intensity / d2) * facing;
        total += weights[i];
    }
    if (total <= 0.f) return 0.f;
    float target = draw(rng) * total, sum = 0;
    for (unsigned i = 0; i < params.lightCount; ++i) {
        if (weights[i] <= 0.f) continue;
        chosen = i;
        sum += weights[i];
        if (target <= sum) break;
    }
    return total / fmaxf(weights[chosen], 1.e-30f);
}
__device__ void direct(const Hit& hit, float3 view, float3 origin, float3 weight,
                       unsigned bounce, unsigned& rng, float3& radiance) {
    unsigned first = 0, count = params.lightCount;
    float share = 1;
    if (bounce && count > 1) {
        share = chooseLamp(hit, rng, first);
        if (share == 0) return;
        count = 1;
    }
    for (unsigned i = first; i < first+count; ++i) {
        const auto& lamp = params.lights[i];
        if (lamp.intensity <= 0) continue;
        float3 delta = lamp.position - hit.position;
        float d2 = fmaxf(dot(delta, delta), 1.e-4f);
        float distance = sqrtf(d2), attenuation = 1.f/d2;
        float3 light = delta / distance;
        float nl = dot(hit.normal, light);
        if (attenuation <= 1.e-6f || nl <= 1.e-4f) continue;
        if (intersect(origin, light, epsilon, fmaxf(distance - 2*epsilon, epsilon), true)) continue;
        float3 response = brdf(hit, view, light, nl) * nl;
        radiance = radiance + weight * response * (lamp.color * share) * (lamp.intensity * attenuation);
    }
}

// Heitz visible GGX normals. Preserve the disk radius near grazing angles
// as in Metal sampleGGXVNDF, avoiding subtraction of near-equal squares.
__device__ float3 visibleNormal(float3 view, float u, float w) {
    float3 h = unit({slope*view.x, slope*view.y, view.z}, {0,0,1});
    float len2 = h.x*h.x + h.y*h.y;
    float3 t = len2 > 1.e-7f ? float3{-h.y, h.x, 0} * rsqrtf(len2) : float3{1,0,0};
    float3 b = cross(h, t);
    float radius = sqrtf(u), phi = 2*pi*w;
    float x = radius*cosf(phi), y = radius*sinf(phi);
    float e = .5f*len2/(1.f+h.z), s = 1.f-e;
    float d = 1.f-u, height = sqrtf(d+y*y), gap = height-y;
    float z2 = s*(d + e*gap*gap);
    y = e*height + s*y;
    float3 n = t*x + b*y + h*sqrtf(fmaxf(0.f, z2));
    return unit({slope*n.x, slope*n.y, fmaxf(0.f, n.z)}, {0,0,1});
}
__device__ bool scatter(const Hit& hit, unsigned bounce, unsigned& rng,
                        float3& direction, float3& weight) {
    float3 n = hit.normal, ng = hit.geometric, view = -direction;
    float nv = fmaxf(dot(n, view), 1.e-4f);
    float f = fresnel(nv);
    float spec = fmaxf(f, 1.e-4f);
    float diffuse = fmaxf(luminance(hit.color * (1.f-f)), 1.e-4f);
    float probability = fminf(.95f, fmaxf(.08f, spec/(spec+diffuse)));
    float3 up = fabsf(n.y) < .99f ? float3{0,1,0} : float3{1,0,0};
    float3 tangent = unit(cross(up, n), {1,0,0}), bitangent = cross(n, tangent);
    float choice = draw(rng);
    float u = draw(rng);
    float w = draw(rng);
    if (choice < probability) {
        float3 h = visibleNormal({dot(view, tangent), dot(view, bitangent), nv}, u, w);
        h = unit(tangent*h.x + bitangent*h.y + n*h.z, n);
        float vh = dot(view, h);
        direction = h*(2.f*vh) - view;
        float nl = dot(n, direction);
        if (nl <= 1.e-4f || dot(ng, direction) <= 0) return false;
        float lv = smithLambda(nv);
        float ratio = (1.f+lv) / (1.f+lv+smithLambda(nl));
        weight = weight * (fresnel(vh) * ratio * (1.f/probability));
    } else {
        float radius = sqrtf(u), phi = 2*pi*w;
        direction = unit(tangent*(radius*cosf(phi)) + bitangent*(radius*sinf(phi)) + n*sqrtf(1.f-u), n);
        float elevation = dot(ng, direction);
        if (elevation <= 0.f) direction = unit(direction + ng*(.05f-elevation), ng);
        float3 h = unit(view + direction, n);
        float3 color = hit.color * (1.f - fresnel(dot(view, h)));
        weight = weight * (color * (1.f/(1.f-probability)));
    }
    float high = peak(weight);
    if (!valid(weight) || high <= 1.e-5f) return false;
    if (bounce >= 3) {
        float chance = fminf(.95f, fmaxf(.05f, high));
        if (draw(rng) > chance) return false;
        weight = weight / chance;
    }
    return true;
}

__device__ float4 diagnostic(float3 direction) {
    Hit hit;
    if (!trace(hit, params.eye, direction, params.nearClip, params.farClip)) {
        if (params.mode == 1 && !params.transparent) return rgba(params.environment, 1.f);
        return {};
    }
    if (params.mode == 1) return rgba(hit.color, 1.f);
    if (params.mode == 2) return {float(hit.instance+1), float(hit.primitive+1), hit.bary.x, hit.bary.y};
    return rgba(hit.normal, 1.f);
}

__device__ float4 beauty(float3 direction, unsigned rng, uint2& primary) {
    primary = {~0u, ~0u};
    float3 origin = params.eye, weight{1,1,1}, radiance{};
    for (unsigned bounce = 0; bounce < params.bounces; ++bounce) {
        Hit hit;
        if (!trace(hit, origin, direction, bounce ? epsilon : params.nearClip,
                   bounce ? 1.e6f : params.farClip)) {
            if (bounce) radiance = radiance + weight*(dome(direction)*.25f);
            else if (params.transparent) return {};
            else radiance = params.environment;
            break;
        }
        if (!bounce) primary = {hit.instance, hit.primitive};
        origin = hit.position + hit.geometric * fmaxf(epsilon, hit.distance*1.e-4f);
        if (hit.exterior) direct(hit, -direction, origin, weight, bounce, rng, radiance);
        if (bounce+1 == params.bounces || !scatter(hit, bounce, rng, direction, weight)) break;
    }
    if (!valid(radiance)) radiance = {};
    radiance = {fmaxf(0.f, radiance.x), fmaxf(0.f, radiance.y), fmaxf(0.f, radiance.z)};
    float high = peak(radiance);
    if (high > 25.f) radiance = radiance * (25.f/high);
    return rgba(radiance, 1.f);
}

// The Float32 raster addition and reciprocal multiply can each round by
// half a unit at one. In NDC the resulting uncertainty is twice FLT_EPSILON.
// Probe that tiny footprint for competing opaque surfaces. A ray exactly
// on a shared edge can legitimately resolve to either primitive across GPUs.
// Keep half the weight at the center, and one eighth at each corner. Reuse
// the center for the same primitive or a miss so alpha and silhouettes stay
// center-sampled. Every candidate uses the same absolute path RNG address.
__device__ float4 cameraSample(unsigned x, unsigned y, float2 offset, unsigned rng) {
    uint2 primary;
    float4 center = beauty(camera(x, y, offset), rng, primary);
    if (primary.x == ~0u) return center;
    // The center is always fully traced. Skip only the identity checks
    // when the same triangle covers the entire expanded 16x16 tile.
    if (params.uniformTiles && params.uniformTiles[(y/16)*((params.width+15)/16) + x/16]) return center;

    float3 color = rgb(center);
    constexpr float extent = 0x1p-22f;
    for (unsigned corner = 0; corner < 4; ++corner) {
        float3 ray = camera(x, y, offset, (corner & 1) ? extent : -extent,
                            (corner & 2) ? extent : -extent);
        if (!intersect(params.eye, ray, params.nearClip, params.farClip, false)
            || (optixHitObjectGetInstanceId() == primary.x &&
                optixHitObjectGetPrimitiveIndex() == primary.y)) continue;
        uint2 unused;
        float4 other = beauty(ray, rng, unused);
        color = color + (rgb(other) - rgb(center)) * .125f;
    }
    return rgba(color, center.w);
}
} // namespace

extern "C" __global__ void __raygen__trace() {
    uint3 pixel = optixGetLaunchIndex();
    unsigned x = pixel.x, y = pixel.y;
    if (x >= params.width || y >= params.height) return;
    float4& output = params.film[y*params.width+x];
    if (params.mode) {
        output = diagnostic(camera(x, y, {.5f, .5f}));
        return;
    }
    float4 block{};
    for (unsigned i = 0; i < params.sampleCount; ++i) {
        unsigned s = params.sampleStart + i;
        float4 value = cameraSample(x, y, jitter(x, y, s), initialState(x, y, s));
        block = i == 0 ? value : blend(block, value, 1.f/float(i+1));
    }
    if (params.sampleStart) {
        float share = float(params.sampleCount) / float(params.sampleStart + params.sampleCount);
        block = blend(output, block, share);
    }
    output = block;
}
