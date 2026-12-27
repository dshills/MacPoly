// The surface patterns exactly as Sources/PolyMetal/Shaders/MacPolyShaders.metal draws them.
// pg_surface_pattern.cpp compiles this Metal code for the processor. Change the shader first and copy the
// functions here. SurfacePatternTests fails when the two differ.

inline float3 safeNormalize(float3 v, float3 fallback) {
    float lenSq = dot(v, v);
    if (lenSq > 1e-12f && isfinite(lenSq)) {
        return v * rsqrt(lenSq);
    }
    return fallback;
}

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
