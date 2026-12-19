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
    float4 envSkyColor;
    float4 envGroundColor;
    float4 viewportParams;
    float4 shadowParams;
    float4 hdriParams; // x = rotationRadians, y = backgroundBlur, z = visibleInBackground, w = ambientIntensity
    float4 fogColorAndDensity; // rgb = linear fog color, w = extinction density (m^-1)
    float4 fogHeightParams;    // x = heightFalloff, y = camera-relative baseHeight, z = startDist, w = maxOpacity
    uint lightCount;
    uint shadingMode;
    uint diagnosticMode;
    uint flags;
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

struct MaterialUniforms {
    float4 baseColorFactor;
    float4 emissiveFactor;              // rgb = emissive, w = alphaCutoff
    float4 pbrParams;                   // x = metallic, y = roughness, z = normalScale, w = occlusionStrength
    float4 clearcoatTransmissionParams; // x = clearcoatFactor, y = clearcoatRoughness, z = transmissionFactor, w = ior
    float4 sheenColorAndRoughness;      // xyz = sheenColor, w = sheenRoughness
    uint flags;
    float iridescenceFactor;
    float iridescenceThicknessNM;
    uint pad2;
};

struct LightUniform {
    float4 positionAndKind;   // xyz = camera-relative pos, w = kind (0=dir, 1=point, 2=spot)
    float4 directionAndRange; // xyz = light travel dir, w = range (<= 0 infinite)
    float4 colorAndIntensity; // rgb = linear color, w = intensity
    float4 spotParams;        // x = innerCos, y = outerCos, z = castsShadows, w = 0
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

inline float3x3 extractNormalMatrix(constant InstanceUniforms& inst) {
    return float3x3(inst.normalMatrixCol0.xyz, inst.normalMatrixCol1.xyz, inst.normalMatrixCol2.xyz);
}

inline float3x3 extractModel3x3(constant InstanceUniforms& inst) {
    return float3x3(inst.modelMatrix[0].xyz, inst.modelMatrix[1].xyz, inst.modelMatrix[2].xyz);
}

inline float3 safeNormalize(float3 v, float3 fallback) {
    float lenSq = dot(v, v);
    if (lenSq > 1e-12f && isfinite(lenSq)) {
        return v * rsqrt(lenSq);
    }
    return fallback;
}

inline void makeOrthoBasis(float3 n, thread float3& t, thread float3& b) {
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
    float a = max(roughness * roughness, 0.002f);
    float a2 = a * a;
    float denom = (NdotH * NdotH) * (a2 - 1.0f) + 1.0f;
    return a2 / max(kPI * denom * denom, 1e-7f);
}

inline float geometrySchlickGGX(float NdotV, float roughness) {
    float r = roughness + 1.0f;
    float k = (r * r) * 0.125f;
    return NdotV / max(NdotV * (1.0f - k) + k, 1e-7f);
}

inline float geometrySmith(float NdotV, float NdotL, float roughness) {
    return geometrySchlickGGX(NdotV, roughness) * geometrySchlickGGX(NdotL, roughness);
}

inline float distributionCharlie(float NdotH, float roughness) {
    float alpha = max(roughness * roughness, 0.005f);
    float invR = 1.0f / alpha;
    float cos2h = NdotH * NdotH;
    float sin2h = max(1.0f - cos2h, 0.0078125f);
    return (2.0f + invR) * pow(sin2h, invR * 0.5f) / (2.0f * kPI);
}

inline float visibilityAshikhmin(float NdotV, float NdotL) {
    return 1.0f / max(4.0f * (NdotL + NdotV - NdotL * NdotV), 1e-5f);
}

inline float3 fresnelSchlick(float cosTheta, float3 F0) {
    float x = saturate(1.0f - cosTheta);
    float x2 = x * x;
    return F0 + (1.0f - F0) * (x2 * x2 * x);
}

inline float3 fresnelSchlickRoughness(float cosTheta, float3 F0, float roughness) {
    float x = saturate(1.0f - cosTheta);
    float x2 = x * x;
    return F0 + (max(float3(1.0f - roughness), F0) - F0) * (x2 * x2 * x);
}

// Equirectangular HDRI sampling (Y-up, right-handed, wrap-S / clamp-T)
inline float2 directionToEquirectUV(float3 dir, float rotationRadians) {
    float3 d = safeNormalize(dir, float3(0.0f, 1.0f, 0.0f));
    float c = cos(rotationRadians);
    float s = sin(rotationRadians);
    float3 r = float3(d.x * c - d.z * s, d.y, d.x * s + d.z * c);
    float phi = atan2(r.z, r.x);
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

// 16-tap Vogel-disk rotated soft PCF with slope-scaled bias
inline float sampleShadowPCF(
    float3 worldPos,
    float3 geomNormal,
    float3 lightDirToLight,
    float2 fragCoord,
    constant FrameUniforms& frame,
    depth2d<float> shadowMap,
    sampler shadowSampler
) {
    if (frame.shadowParams.x < 0.5f) {
        return 1.0f;
    }
    float3 biasedPos = worldPos + geomNormal * frame.shadowParams.w;
    float4 shadowClip = frame.lightViewProjMatrix * float4(biasedPos, 1.0f);
    if (abs(shadowClip.w) < 1e-6f) {
        return 1.0f;
    }
    float3 ndc = shadowClip.xyz / shadowClip.w;
    float2 uv = float2(ndc.x * 0.5f + 0.5f, 0.5f - ndc.y * 0.5f);
    if (uv.x < 0.0f || uv.x > 1.0f || uv.y < 0.0f || uv.y > 1.0f || ndc.z < 0.0f || ndc.z > 1.0f) {
        return 1.0f;
    }

    float NdotL = max(dot(geomNormal, lightDirToLight), 0.0f);
    float tanSlope = sqrt(max(1.0f - NdotL * NdotL, 0.0f)) / max(NdotL, 0.15f);
    float bias = clamp(frame.shadowParams.z * (1.0f + 0.85f * tanSlope), frame.shadowParams.z, frame.shadowParams.z * 8.0f);
    float compareDepth = ndc.z - bias;
    float filterRadius = frame.shadowParams.y * 2.25f;

    float rotAngle = interleavedGradientNoise(fragCoord) * (2.0f * kPI);
    const float goldenAngle = 2.39996323f;
    float visibility = 0.0f;

    for (int k = 0; k < 16; ++k) {
        float r = sqrt((float(k) + 0.5f) / 16.0f);
        float theta = float(k) * goldenAngle + rotAngle;
        float2 offset = float2(cos(theta), sin(theta)) * (r * filterRadius);
        visibility += shadowMap.sample_compare(shadowSampler, uv + offset, compareDepth);
    }
    return visibility * (1.0f / 16.0f);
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
    float4 position [[position]];
    float2 uv;
};

vertex ShadowVaryings shadow_vertex(
    uint vid [[vertex_id]],
    device const PGDisplayVertexMSL* vertices [[buffer(0)]],
    constant FrameUniforms& frame [[buffer(1)]],
    constant InstanceUniforms& inst [[buffer(2)]]
) {
    PGDisplayVertexMSL v = vertices[vid];
    float4 worldPos = inst.modelMatrix * float4(float3(v.position), 1.0f);
    ShadowVaryings out;
    out.position = frame.lightViewProjMatrix * worldPos;
    out.uv = float2(v.uv);
    return out;
}

fragment void shadow_fragment(
    ShadowVaryings in [[stage_in]],
    constant MaterialUniforms& mat [[buffer(3)]],
    texture2d<float> baseColorTex [[texture(0)]],
    sampler baseColorSampler [[sampler(0)]]
) {
    if ((mat.flags & kMatFlagAlphaMask) != 0u) {
        float alpha = mat.baseColorFactor.a;
        if ((mat.flags & kMatFlagBaseColorTex) != 0u) {
            alpha *= baseColorTex.sample(baseColorSampler, in.uv).a;
        }
        if (alpha < mat.emissiveFactor.w) {
            discard_fragment();
        }
    }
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
    float t0 = min(dist, startDist);
    float y0 = startPosRel.y + rayDir.y * t0;
    float y1 = startPosRel.y + rayDir.y * dist;
    float baseH = fogHeightParams.y;
    float falloff = max(fogHeightParams.x, 0.0f);
    float h0 = max(y0 - baseH, 0.0f);
    float h1 = max(y1 - baseH, 0.0f);

    float opticalDepth;
    if (falloff <= 1e-4f) {
        opticalDepth = density * d;
    } else {
        float a = falloff * (h1 - h0);
        float factor = (abs(a) > 1e-4f)
            ? ((1.0f - exp(-clamp(a, -40.0f, 40.0f))) / a)
            : (1.0f - 0.5f * a);
        opticalDepth = density * d * exp(-min(falloff * h0, 40.0f)) * factor;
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
    float3 skyColor = (blur > 0.01f)
        ? sampleHDRISpecular(hdriTex, hdriSampler, rayDir, blur * 0.72f, rotRad)
        : sample_hdri_equirect(hdriTex, hdriSampler, rayDir, rotRad);

    float skyFog = computeHeightFogFactor(float3(0.0f), rayDir, 60.0f, frame.fogColorAndDensity, frame.fogHeightParams);
    skyColor = mix(skyColor, frame.fogColorAndDensity.rgb, skyFog);

    return float4(skyColor, 1.0f);
}

// ============================================================================
// 2. Main Scene PBR 2.0 / Solid / Diagnostic Pass
// ============================================================================

struct MeshVaryings {
    float4 position [[position]];
    float3 worldPos;
    float3 worldNormal;
    float3 worldTangent;
    float tangentParity;
    float2 uv;
    float mask;
    uint vertexIDLo [[flat]];
    uint faceIDLo [[flat]];
};

vertex MeshVaryings mesh_vertex(
    uint vid [[vertex_id]],
    device const PGDisplayVertexMSL* vertices [[buffer(0)]],
    constant FrameUniforms& frame [[buffer(1)]],
    constant InstanceUniforms& inst [[buffer(2)]]
) {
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

    MeshVaryings out;
    out.position = clipPos;
    out.worldPos = worldPos4.xyz;
    out.worldNormal = N;
    out.worldTangent = T;
    out.tangentParity = rawParity * detSign;
    out.uv = float2(v.uv);
    out.mask = v.mask;
    out.vertexIDLo = v.vertexIDLo;
    out.faceIDLo = v.faceIDLo;
    return out;
}

fragment float4 pbr_fragment(
    MeshVaryings in [[stage_in]],
    bool isFrontFacing [[front_facing]],
    constant FrameUniforms& frame [[buffer(1)]],
    constant InstanceUniforms& inst [[buffer(2)]],
    constant MaterialUniforms& mat [[buffer(3)]],
    constant LightUniform* lights [[buffer(4)]],
    texture2d<float> baseColorTex [[texture(0)]],
    texture2d<float> metallicRoughnessTex [[texture(1)]],
    texture2d<float> normalTex [[texture(2)]],
    texture2d<float> occlusionTex [[texture(3)]],
    texture2d<float> emissiveTex [[texture(4)]],
    depth2d<float> shadowMapTex [[texture(5)]],
    texture2d<float> hdriTex [[texture(6)]],
    sampler baseColorSampler [[sampler(0)]],
    sampler metallicRoughnessSampler [[sampler(1)]],
    sampler normalSampler [[sampler(2)]],
    sampler occlusionSampler [[sampler(3)]],
    sampler emissiveSampler [[sampler(4)]],
    sampler shadowSampler [[sampler(5)]],
    sampler hdriSampler [[sampler(6)]]
) {
    // 1. Sample base color & evaluate alpha cutoff
    float4 baseColor = mat.baseColorFactor;
    if ((mat.flags & kMatFlagMissingTexture) != 0u) {
        baseColor.rgb = fallbackCheckerLinear(in.uv);
    } else if ((mat.flags & kMatFlagBaseColorTex) != 0u) {
        float4 texSample = baseColorTex.sample(baseColorSampler, in.uv);
        baseColor *= texSample;
    }

    if ((mat.flags & kMatFlagAlphaMask) != 0u) {
        if (baseColor.a < mat.emissiveFactor.w) {
            discard_fragment();
        }
    }

    // 2. Sample packed linear PBR channels (R = occlusion, G = roughness, B = metallic)
    float4 mrSample = float4(1.0f, 1.0f, 1.0f, 1.0f);
    if ((mat.flags & kMatFlagMetallicRoughnessTex) != 0u) {
        mrSample = metallicRoughnessTex.sample(metallicRoughnessSampler, in.uv);
    }
    float occlusionRaw = 1.0f;
    if ((mat.flags & kMatFlagOcclusionTex) != 0u) {
        occlusionRaw = occlusionTex.sample(occlusionSampler, in.uv).r;
    } else if ((mat.flags & kMatFlagMetallicRoughnessTex) != 0u) {
        occlusionRaw = mrSample.r;
    }
    float metallic = saturate(mat.pbrParams.x * mrSample.b);
    float roughness = saturate(mat.pbrParams.y * mrSample.g);
    float ao = mix(1.0f, occlusionRaw, saturate(mat.pbrParams.w));

    // 3. Geometric & tangent-space normal with parity-aware bitangent and double-sided flip
    float3 geomN = safeNormalize(in.worldNormal, float3(0.0f, 1.0f, 0.0f));
    float3 T = safeNormalize(in.worldTangent - dot(in.worldTangent, geomN) * geomN,
                             (abs(geomN.y) < 0.99f) ? normalize(cross(float3(0.0f, 1.0f, 0.0f), geomN))
                                                    : normalize(cross(float3(1.0f, 0.0f, 0.0f), geomN)));
    float3 B = cross(geomN, T) * in.tangentParity;
    float3 N = geomN;
    if ((mat.flags & kMatFlagNormalTex) != 0u && (mat.flags & kMatFlagMissingTexture) == 0u) {
        float3 nTS = normalTex.sample(normalSampler, in.uv).xyz * 2.0f - 1.0f;
        nTS.xy *= mat.pbrParams.z;
        N = safeNormalize(T * nTS.x + B * nTS.y + geomN * nTS.z, geomN);
    }
    if (!isFrontFacing) {
        N = -N;
        geomN = -geomN;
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

    // Camera is at origin in camera-relative world coordinates!
    float3 V = safeNormalize(-in.worldPos, float3(0.0f, 0.0f, 1.0f));

    // 5. Solid Shading Mode (clean studio MatCap/headlamp shading)
    if (frame.shadingMode == 1u) {
        float3 viewN = safeNormalize((frame.viewMatrix * float4(N, 0.0f)).xyz, float3(0.0f, 0.0f, 1.0f));
        float3 keyDir = normalize(float3(0.35f, 0.60f, 0.72f));
        float3 fillDir = normalize(float3(-0.65f, 0.20f, 0.55f));
        float keyDiff = max(dot(viewN, keyDir), 0.0f);
        float fillDiff = max(dot(viewN, fillDir), 0.0f);
        float rim = pow(1.0f - max(viewN.z, 0.0f), 2.5f);
        float3 studioAlbedo = float3(0.54f, 0.55f, 0.57f);
        // Subtle sculpt mask darkening when mask > 0
        studioAlbedo = mix(studioAlbedo, float3(0.18f, 0.16f, 0.20f), saturate(in.mask * 0.75f));
        float3 solidColor = studioAlbedo * (0.22f + 0.68f * keyDiff + 0.22f * fillDiff) + float3(0.10f) * rim;
        if (inst.selectionTint.a > 0.001f) {
            solidColor = mix(solidColor, inst.selectionTint.rgb, inst.selectionTint.a);
        }
        float alphaOut = ((inst.flags & kInstFlagXRay) != 0u) ? 0.45f : 1.0f;
        return float4(solidColor * alphaOut, alphaOut);
    }

    // 6. Physically-Based GGX Metallic-Roughness + Extended PBR 2.0 (Clearcoat, Charlie Sheen, Transmission/IOR)
    float NdotV = max(dot(N, V), 1e-4f);
    float clearcoatFactor = saturate(mat.clearcoatTransmissionParams.x);
    float clearcoatRoughness = max(saturate(mat.clearcoatTransmissionParams.y), 0.04f);
    float transmissionFactor = saturate(mat.clearcoatTransmissionParams.z);
    float ior = max(mat.clearcoatTransmissionParams.w, 1.0f);
    float3 sheenColor = max(mat.sheenColorAndRoughness.rgb, float3(0.0f));
    float sheenRoughness = clamp(mat.sheenColorAndRoughness.w, 0.07f, 1.0f);
    float sheenMax = max(sheenColor.r, max(sheenColor.g, sheenColor.b));

    float f0Dielectric = (ior - 1.0f) / (ior + 1.0f);
    f0Dielectric = f0Dielectric * f0Dielectric;
    float3 F0 = mix(float3(f0Dielectric), baseColor.rgb, metallic);
    float iridFactor = saturate(mat.iridescenceFactor);
    if (iridFactor > 1e-4f) {
        float3 iridSpec = evalThinFilmIridescence(NdotV, clamp(mat.iridescenceThicknessNM, 100.0f, 1200.0f), 1.42f);
        float3 iridF0 = mix(iridSpec * 0.85f, F0 * iridSpec * 1.45f, metallic);
        F0 = mix(F0, clamp(iridF0, float3(0.02f), float3(1.0f)), iridFactor);
    }
    float clampedRoughness = max(roughness, 0.04f);
    float NdotV_cc = max(dot(geomN, V), 1e-4f);
    float3 Lo = float3(0.0f);

    uint count = min(frame.lightCount, kMaxLights);
    bool shadowUsed = false;

    for (uint i = 0u; i < count; ++i) {
        LightUniform light = lights[i];
        uint kind = uint(light.positionAndKind.w + 0.5f);
        float3 lightColor = light.colorAndIntensity.rgb;
        float intensity = max(light.colorAndIntensity.w, 0.0f);
        if (intensity <= 0.0f) {
            continue;
        }

        float3 L = float3(0.0f, 1.0f, 0.0f);
        float attenuation = 1.0f;
        float shadowFactor = 1.0f;

        if (kind == 0u) {
            // Directional light (intensity in lux)
            L = safeNormalize(-light.directionAndRange.xyz, float3(0.0f, 1.0f, 0.0f));
            if (!shadowUsed && light.spotParams.z > 0.5f) {
                shadowFactor = sampleShadowPCF(in.worldPos, geomN, L, in.position.xy, frame, shadowMapTex, shadowSampler);
                shadowUsed = true;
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
            float3 closestPos = light.positionAndKind.xyz + areaRight * localX + areaUp * localY;
            float3 toLight = closestPos - in.worldPos;
            float distSq = max(dot(toLight, toLight), 1e-3f);
            float dist = sqrt(distSq);
            L = toLight / dist;
            float cosLight = max(dot(-L, areaDir), 0.0f);
            attenuation = (cosLight * areaW * areaH) / max(distSq + 0.25f * areaW * areaH, 1e-3f);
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
                float cosAngle = dot(-L, spotAxis);
                float innerCos = light.spotParams.x;
                float outerCos = light.spotParams.y;
                float cone = 0.0f;
                if (innerCos > outerCos + 1e-5f) {
                    cone = smoothstep(outerCos, innerCos, cosAngle);
                } else {
                    cone = (cosAngle >= outerCos) ? 1.0f : 0.0f;
                }
                attenuation *= cone;
            }
        }

        float NdotL = max(dot(N, L), 0.0f);
        if (NdotL <= 0.0f || attenuation <= 0.0f) {
            continue;
        }

        float3 H = safeNormalize(V + L, N);
        float NdotH = max(dot(N, H), 0.0f);
        float HdotV = max(dot(H, V), 0.0f);

        float D = distributionGGX(NdotH, clampedRoughness);
        float G = geometrySmith(NdotV, NdotL, clampedRoughness);
        float3 F = fresnelSchlick(HdotV, F0);

        float3 kS = F;
        float3 kD = (1.0f - kS) * (1.0f - metallic) * (1.0f - transmissionFactor);

        float3 diffuse = (kD * baseColor.rgb) / kPI;
        float3 specular = (D * G * F) / max(4.0f * NdotV * NdotL, 1e-5f);
        float3 brdf = diffuse + specular;

        // Charlie velvet sheen lobe
        if (sheenMax > 1e-5f) {
            float Dsh = distributionCharlie(NdotH, sheenRoughness);
            float Vsh = visibilityAshikhmin(NdotV, NdotL);
            float3 sheenLobe = sheenColor * (Dsh * Vsh);
            float sheenScale = saturate(1.0f - sheenMax * (0.15f + 0.35f * pow(1.0f - NdotV, 2.0f)));
            brdf = brdf * sheenScale + sheenLobe;
        }

        float3 radiance = lightColor * (intensity * attenuation * shadowFactor);
        float3 directContrib = brdf * NdotL;

        // GGX clearcoat specular lobe (IOR 1.5, Fresnel attenuation of base layer)
        if (clearcoatFactor > 1e-5f) {
            float NdotL_cc = max(dot(geomN, L), 0.0f);
            float NdotH_cc = max(dot(geomN, H), 0.0f);
            float Fc = fresnelSchlick(HdotV, float3(0.04f)).r * clearcoatFactor;
            float Dc = distributionGGX(NdotH_cc, clearcoatRoughness);
            float Gc = geometrySmith(NdotV_cc, max(NdotL_cc, 1e-4f), clearcoatRoughness);
            float ccSpec = (Dc * Gc * Fc) / max(4.0f * NdotV_cc * max(NdotL_cc, 1e-4f), 1e-5f);
            directContrib = directContrib * (1.0f - Fc) + float3(ccSpec) * NdotL_cc;
        }

        Lo += directContrib * radiance;
    }

    // 7. HDRI Environment Diffuse Irradiance + Roughness-Driven Specular IBL + Clearcoat/Sheen/Transmission
    float ambientIntensity = frame.hdriParams.w;
    float rotRad = frame.hdriParams.x;
    bool skyboxVisible = (frame.hdriParams.z > 0.5f);

    if (ambientIntensity > 0.0f || (transmissionFactor > 1e-5f && skyboxVisible)) {
        float3 Fenv = fresnelSchlickRoughness(NdotV, F0, clampedRoughness);
        float3 kDenv = (1.0f - Fenv) * (1.0f - metallic) * (1.0f - transmissionFactor);

        float3 envDiff = sampleHDRIIrradiance(hdriTex, hdriSampler, N, rotRad);
        float3 R = reflect(-V, N);
        float3 envSpec = sampleHDRISpecular(hdriTex, hdriSampler, R, clampedRoughness, rotRad);

        float2 envBRDF = float2(1.0f - clampedRoughness * 0.50f, clampedRoughness * 0.20f);
        float3 iblBase = (kDenv * baseColor.rgb * envDiff + envSpec * (Fenv * envBRDF.x + envBRDF.y)) * (ambientIntensity * ao);

        // Grazing velvet sheen environment bounce
        if (sheenMax > 1e-5f && ambientIntensity > 0.0f) {
            float sheenGrazing = pow(1.0f - NdotV, 3.0f);
            float3 sheenEnv = sampleHDRISpecular(hdriTex, hdriSampler, R, max(sheenRoughness, 0.35f), rotRad);
            float sheenScale = saturate(1.0f - sheenMax * (0.15f + 0.35f * pow(1.0f - NdotV, 2.0f)));
            iblBase = iblBase * sheenScale + sheenColor * sheenEnv * (0.35f + 0.65f * sheenGrazing) * (ambientIntensity * ao);
        }

        // Fresnel-weighted transmission / glass blend with refracted HDRI environment lookup
        if (transmissionFactor > 1e-5f) {
            float eta = 1.0f / ior;
            float3 refrDir = refract(-V, N, eta);
            if (dot(refrDir, refrDir) < 1e-6f) {
                // Total internal reflection fallback
                refrDir = R;
            }
            float3 refrEnv = sampleHDRISpecular(hdriTex, hdriSampler, refrDir, clampedRoughness * 0.55f, rotRad);
            float3 Ftrans = fresnelSchlick(NdotV, float3(f0Dielectric));
            float transScale = skyboxVisible ? max(ambientIntensity, 1.0f) : ambientIntensity;
            float3 transmitted = refrEnv * baseColor.rgb * (1.0f - Ftrans) * (1.0f - metallic) * transmissionFactor * transScale;
            // Ensure specular reflection on glass stays bright at grazing angles
            float3 glassRefl = envSpec * Ftrans * (1.0f - metallic) * transmissionFactor * max(transScale - ambientIntensity, 0.0f);
            iblBase += transmitted + glassRefl;
        }

        // Clearcoat IBL specular reflection with Fresnel attenuation of base IBL
        if (clearcoatFactor > 1e-5f && ambientIntensity > 0.0f) {
            float FcEnv = fresnelSchlickRoughness(NdotV_cc, float3(0.04f), clearcoatRoughness).r * clearcoatFactor;
            float3 Rcc = reflect(-V, geomN);
            float3 envSpecCC = sampleHDRISpecular(hdriTex, hdriSampler, Rcc, clearcoatRoughness, rotRad);
            iblBase = iblBase * (1.0f - FcEnv) + envSpecCC * (FcEnv * ambientIntensity * ao);
        }

        Lo += iblBase;
    }

    // 8. Emissive
    float3 emissive = mat.emissiveFactor.rgb;
    if ((mat.flags & kMatFlagEmissiveTex) != 0u && (mat.flags & kMatFlagMissingTexture) == 0u) {
        emissive *= emissiveTex.sample(emissiveSampler, in.uv).rgb;
    }
    Lo += emissive;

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

    float alphaOut = ((inst.flags & kInstFlagXRay) != 0u) ? 0.50f : 1.0f;
    return float4(Lo * alphaOut, alphaOut);
}

// ============================================================================
// 3. Wireframe Pass
// ============================================================================

struct WireVaryings {
    float4 position [[position]];
    float4 color;
};

vertex WireVaryings wireframe_vertex(
    uint vid [[vertex_id]],
    device const PGDisplayVertexMSL* vertices [[buffer(0)]],
    constant FrameUniforms& frame [[buffer(1)]],
    constant InstanceUniforms& inst [[buffer(2)]]
) {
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
    out.pointSize = max(v.position.w, 1.0f);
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
    float4 position [[position]];
    float2 uv;
    uint outID [[flat]];
};

vertex PickVaryings pick_vertex(
    uint vid [[vertex_id]],
    device const PGDisplayVertexMSL* vertices [[buffer(0)]],
    constant FrameUniforms& frame [[buffer(1)]],
    constant InstanceUniforms& inst [[buffer(2)]]
) {
    PGDisplayVertexMSL v = vertices[vid];
    float4 worldPos4 = inst.modelMatrix * float4(float3(v.position), 1.0f);
    PickVaryings out;
    out.position = frame.viewProjMatrix * worldPos4;
    out.uv = float2(v.uv);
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
    texture2d<float> baseColorTex [[texture(0)]],
    sampler baseColorSampler [[sampler(0)]]
) {
    if ((mat.flags & kMatFlagAlphaMask) != 0u) {
        float alpha = mat.baseColorFactor.a;
        if ((mat.flags & kMatFlagBaseColorTex) != 0u) {
            alpha *= baseColorTex.sample(baseColorSampler, in.uv).a;
        }
        if (alpha < mat.emissiveFactor.w) {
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

fragment float4 accumulate_linear_fragment(
    FullscreenVaryings in [[stage_in]],
    constant ResolveUniforms& resolve [[buffer(0)]],
    texture2d<float> sampleHDR [[texture(0)]]
) {
    uint2 coord = uint2(in.position.xy);
    float4 sampleVal = sampleHDR.read(coord);
    return sampleVal * resolve.sampleWeight;
}

fragment float4 resolve_linear_to_srgb_fragment(
    FullscreenVaryings in [[stage_in]],
    constant ResolveUniforms& resolve [[buffer(0)]],
    texture2d<float> linearHDR [[texture(0)]]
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
    linearColor = max(linearColor, float3(0.0f)) * resolve.exposureLinear;

    float3 mapped = applyToneMap ? acesFilmicToneMap(linearColor) : saturate(linearColor);
    float3 finalRGB = encodeSRGB ? linearToSRGB(mapped) : mapped;

    return float4(finalRGB, alpha);
}

// ============================================================================
// 7. V1.8 Real-Time Post-Processing Compute Kernels (SSAO, HDR Bloom, Vignette, FXAA)
// ============================================================================

inline float3 postReconstructViewPos(float2 uv, float depth, float4x4 invProj) {
    float2 ndc = float2(uv.x * 2.0f - 1.0f, 1.0f - uv.y * 2.0f);
    float4 viewH = invProj * float4(ndc, depth, 1.0f);
    float invW = (abs(viewH.w) > 1e-6f) ? (1.0f / viewH.w) : 1.0f;
    return viewH.xyz * invW;
}

inline float postHash21(uint2 p) {
    uint n = p.x * 1664525u + p.y * 1013904223u;
    n = (n ^ (n >> 13u)) * 1274126177u;
    return float(n & 0x00FFFFFFu) * (1.0f / 16777216.0f);
}

kernel void post_ssao_kernel(
    uint2 gid [[thread_position_in_grid]],
    constant PostProcessUniforms& pp [[buffer(0)]],
    texture2d<float, access::read> hdrIn [[texture(0)]],
    texture2d<float, access::read> depthIn [[texture(1)]],
    texture2d<float, access::write> hdrOut [[texture(2)]]
) {
    if (gid.x >= pp.width || gid.y >= pp.height) {
        return;
    }

    float4 src = hdrIn.read(gid);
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

    // Reconstruct geometric normal from neighbor depth derivatives
    uint2 pxR = uint2(min(gid.x + 1u, pp.width - 1u), gid.y);
    uint2 pxL = uint2(gid.x > 0u ? gid.x - 1u : 0u, gid.y);
    uint2 pxU = uint2(gid.x, gid.y > 0u ? gid.y - 1u : 0u);
    uint2 pxD = uint2(gid.x, min(gid.y + 1u, pp.height - 1u));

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
    float pixelRadius = clamp((radiusMeters / viewDist) * float(pp.height) * 0.45f, 4.0f, 36.0f);

    float rotAngle = postHash21(gid) * 2.0f * kPI;
    float occluded = 0.0f;
    const uint kSamples = 12u;
    const float kGoldenAngle = 2.39996323f;

    for (uint s = 0u; s < kSamples; ++s) {
        float rFrac = sqrt((float(s) + 0.5f) / float(kSamples));
        float theta = float(s) * kGoldenAngle + rotAngle;
        float2 offsetPx = float2(cos(theta), sin(theta)) * (rFrac * pixelRadius);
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
        float dist = sqrt(distSq);
        float3 dir = diff / dist;
        float horizon = max(dot(viewN, dir) - 0.12f, 0.0f);
        float rangeFalloff = saturate(1.0f - (dist / (radiusMeters * 1.8f)));
        occluded += horizon * rangeFalloff * rangeFalloff;
    }

    float ao = saturate(1.0f - (occluded / float(kSamples)) * 2.2f * intensity);
    ao = max(ao, 0.18f);
    hdrOut.write(float4(src.rgb * ao, src.a), gid);
}

kernel void post_bloom_extract_kernel(
    uint2 gid [[thread_position_in_grid]],
    constant PostProcessUniforms& pp [[buffer(0)]],
    texture2d<float, access::read> hdrIn [[texture(0)]],
    texture2d<float, access::write> bloomOut [[texture(1)]]
) {
    uint bw = max(pp.width / 2u, 1u);
    uint bh = max(pp.height / 2u, 1u);
    if (gid.x >= bw || gid.y >= bh) {
        return;
    }

    uint2 base = gid * 2u;
    float3 c0 = hdrIn.read(min(base + uint2(0u, 0u), uint2(pp.width - 1u, pp.height - 1u))).rgb;
    float3 c1 = hdrIn.read(min(base + uint2(1u, 0u), uint2(pp.width - 1u, pp.height - 1u))).rgb;
    float3 c2 = hdrIn.read(min(base + uint2(0u, 1u), uint2(pp.width - 1u, pp.height - 1u))).rgb;
    float3 c3 = hdrIn.read(min(base + uint2(1u, 1u), uint2(pp.width - 1u, pp.height - 1u))).rgb;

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
    texture2d<float, access::read> bloomIn [[texture(0)]],
    texture2d<float, access::write> bloomOut [[texture(1)]]
) {
    uint bw = max(pp.width / 2u, 1u);
    uint bh = max(pp.height / 2u, 1u);
    if (gid.x >= bw || gid.y >= bh) {
        return;
    }

    int2 dir = int2(int(round(pp.params1.z)), int(round(pp.params1.w)));
    const float weights[5] = { 0.227027f, 0.1945946f, 0.1216216f, 0.054054f, 0.016216f };
    float3 sum = bloomIn.read(gid).rgb * weights[0];
    for (int k = 1; k < 5; ++k) {
        int2 pPos = clamp(int2(gid) + dir * (k * 2), int2(0), int2(int(bw) - 1, int(bh) - 1));
        int2 pNeg = clamp(int2(gid) - dir * (k * 2), int2(0), int2(int(bw) - 1, int(bh) - 1));
        sum += (bloomIn.read(uint2(pPos)).rgb + bloomIn.read(uint2(pNeg)).rgb) * weights[k];
    }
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
        float3 bloom = bloomTex.sample(linearSampler, uv, level(0.0f)).rgb;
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
    if ((pp.flags & kPostFlagFXAA) == 0u || gid.x == 0u || gid.y == 0u || gid.x + 1u >= pp.width || gid.y + 1u >= pp.height) {
        srgbOut.write(center, gid);
        return;
    }

    float3 rgbNW = srgbIn.read(uint2(gid.x - 1u, gid.y - 1u)).rgb;
    float3 rgbNE = srgbIn.read(uint2(gid.x + 1u, gid.y - 1u)).rgb;
    float3 rgbSW = srgbIn.read(uint2(gid.x - 1u, gid.y + 1u)).rgb;
    float3 rgbSE = srgbIn.read(uint2(gid.x + 1u, gid.y + 1u)).rgb;
    float3 rgbN  = srgbIn.read(uint2(gid.x, gid.y - 1u)).rgb;
    float3 rgbS  = srgbIn.read(uint2(gid.x, gid.y + 1u)).rgb;
    float3 rgbW  = srgbIn.read(uint2(gid.x - 1u, gid.y)).rgb;
    float3 rgbE  = srgbIn.read(uint2(gid.x + 1u, gid.y)).rgb;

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

"""#
}
