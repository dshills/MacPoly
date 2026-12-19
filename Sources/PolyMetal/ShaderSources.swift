import Foundation

/// Embedded canonical Metal Shading Language source kept identical to
/// `Sources/PolyMetal/Shaders/MacPolyShaders.metal`.
/// Ensures `MacPoly.app`, standalone `macpoly` CLI, and all XCTest bundles always
/// compile shaders natively via `MTLDevice.makeLibrary(source:options:)`.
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
    float4x4 lightViewProjMatrix;
    float4 backgroundColor;
    float4 envSkyColor;
    float4 envGroundColor;
    float4 viewportParams;
    float4 shadowParams;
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
    float4 emissiveFactor; // rgb = emissive, w = alphaCutoff
    float4 pbrParams;      // x = metallic, y = roughness, z = normalScale, w = occlusionStrength
    uint flags;
    uint pad0;
    uint pad1;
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
// Helper Math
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

inline float sampleShadowPCF(
    float3 worldPos,
    float3 geomNormal,
    float3 lightDirToLight,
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

    float slope = 1.0f - max(dot(geomNormal, lightDirToLight), 0.0f);
    float bias = frame.shadowParams.z * (1.0f + 2.5f * slope);
    float compareDepth = ndc.z - bias;
    float texel = frame.shadowParams.y;

    float visibility = 0.0f;
    for (int dy = -1; dy <= 1; ++dy) {
        for (int dx = -1; dx <= 1; ++dx) {
            float2 offset = float2(float(dx), float(dy)) * texel;
            visibility += shadowMap.sample_compare(shadowSampler, uv + offset, compareDepth);
        }
    }
    return visibility / 9.0f;
}

inline float3 evalEnvironmentDiffuse(float3 N, float3 skyColor, float3 groundColor) {
    float t = N.y * 0.5f + 0.5f;
    return mix(groundColor, skyColor, t);
}

inline float3 evalEnvironmentSpecular(float3 R, float roughness, float3 skyColor, float3 groundColor) {
    float horizon = pow(1.0f - abs(R.y), 3.0f);
    float t = smoothstep(-0.35f, 0.65f, R.y);
    float3 env = mix(groundColor, skyColor, t);
    // Soft overhead studio softbox highlight attenuated by roughness
    float3 softboxDir = normalize(float3(0.35f, 0.85f, 0.40f));
    float specPower = mix(64.0f, 3.0f, roughness * roughness);
    float softbox = pow(max(dot(R, softboxDir), 0.0f), specPower) * mix(0.65f, 0.12f, roughness);
    float3 blurred = mix(env + skyColor * softbox + horizon * 0.12f * skyColor,
                         mix(groundColor, skyColor, 0.5f),
                         roughness * roughness);
    return blurred;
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
// 2. Main Scene PBR / Solid / Diagnostic Pass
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
    sampler baseColorSampler [[sampler(0)]],
    sampler metallicRoughnessSampler [[sampler(1)]],
    sampler normalSampler [[sampler(2)]],
    sampler occlusionSampler [[sampler(3)]],
    sampler emissiveSampler [[sampler(4)]],
    sampler shadowSampler [[sampler(5)]]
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

    // 6. Physically-Based GGX Metallic-Roughness Shading (sceneLit & materialPreview)
    float NdotV = max(dot(N, V), 1e-4f);
    float3 F0 = mix(float3(0.04f), baseColor.rgb, metallic);
    float clampedRoughness = max(roughness, 0.04f);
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
                shadowFactor = sampleShadowPCF(in.worldPos, geomN, L, frame, shadowMapTex, shadowSampler);
                shadowUsed = true;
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
        float3 kD = (1.0f - kS) * (1.0f - metallic);

        float3 diffuse = (kD * baseColor.rgb) / kPI;
        float3 specular = (D * G * F) / max(4.0f * NdotV * NdotL, 1e-5f);
        float3 radiance = lightColor * (intensity * attenuation * shadowFactor);

        Lo += (diffuse + specular) * radiance * NdotL;
    }

    // 7. Environment Diffuse + Specular IBL
    float ambientIntensity = frame.envSkyColor.w;
    if (ambientIntensity > 0.0f) {
        float3 Fenv = fresnelSchlickRoughness(NdotV, F0, clampedRoughness);
        float3 kDenv = (1.0f - Fenv) * (1.0f - metallic);
        float3 envDiff = evalEnvironmentDiffuse(N, frame.envSkyColor.rgb, frame.envGroundColor.rgb);
        float3 R = reflect(-V, N);
        float3 envSpec = evalEnvironmentSpecular(R, clampedRoughness, frame.envSkyColor.rgb, frame.envGroundColor.rgb);
        // Specular BRDF approximation for environment term
        float2 envBRDF = float2(1.0f - clampedRoughness * 0.55f, clampedRoughness * 0.25f);
        float3 ibl = (kDenv * baseColor.rgb * envDiff + envSpec * (Fenv * envBRDF.x + envBRDF.y)) * (ambientIntensity * ao);
        Lo += ibl;
    }

    // 8. Emissive
    float3 emissive = mat.emissiveFactor.rgb;
    if ((mat.flags & kMatFlagEmissiveTex) != 0u && (mat.flags & kMatFlagMissingTexture) == 0u) {
        emissive *= emissiveTex.sample(emissiveSampler, in.uv).rgb;
    }
    Lo += emissive;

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
"""#
}
