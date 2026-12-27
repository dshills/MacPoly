/// Kernels of `FilmDenoiser`. See that type for the method.
enum FilmDenoiserSource {
    static let kernels = """
    #include <metal_stdlib>
    using namespace metal;

    struct FilmDenoiseUniforms {
        int width, height, windowRadius, patchRadius;
        float colorStrength, featureStrength, ridge, padding;
    };

    struct FilmScaleUniforms {
        int width, height;
        float gain, distance;
    };

    typedef texture2d<float, access::read> Source;
    typedef texture2d<float, access::write> Target;

    static inline uint2 fdAt(int2 p, constant FilmDenoiseUniforms& u) {
        return uint2(clamp(p, int2(0), int2(u.width - 1, u.height - 1)));
    }

    // Converts raw traced textures (color, albedo, normal, depth) directly into normalized denoiser inputs on GPU,
    // eliminating CPU readback, single-threaded Swift mapping, and texture re-upload.
    kernel void film_pack_inputs(uint2 gid [[thread_position_in_grid]],
                                 constant FilmScaleUniforms& s [[buffer(0)]],
                                 Source rawColor [[texture(0)]], Source rawAlbedo [[texture(1)]],
                                 Source rawNormal [[texture(2)]], Source rawDepth [[texture(3)]],
                                 Target outColor [[texture(4)]], Target outSurf [[texture(5)]],
                                 Target outDir [[texture(6)]]) {
        if (int(gid.x) >= s.width || int(gid.y) >= s.height) return;
        float4 c = rawColor.read(gid);
        float4 scaled = (isfinite(c.x) && isfinite(c.y) && isfinite(c.z))
            ? float4(c.rgb * s.gain, c.a)
            : float4(0.0f, 0.0f, 0.0f, c.a);
        outColor.write(scaled, gid);

        float3 alb = rawAlbedo.read(gid).rgb;
        float dep = rawDepth.read(gid).r;
        float dNorm = (dep > 0.0f && isfinite(dep)) ? (s.distance / (s.distance + dep)) : 0.0f;
        outSurf.write(float4(alb, dNorm), gid);

        float3 n = rawNormal.read(gid).xyz;
        outDir.write(float4(n * 0.5f, min(1.0f, length(n))), gid);
    }

    // Combines two traced half AOV sets on GPU when AOV export is requested.
    kernel void film_combine_aovs(uint2 gid [[thread_position_in_grid]],
                                  constant FilmScaleUniforms& s [[buffer(0)]],
                                  Source a0 [[texture(0)]], Source b0 [[texture(1)]],
                                  Source a1 [[texture(2)]], Source b1 [[texture(3)]],
                                  Source a2 [[texture(4)]], Source b2 [[texture(5)]],
                                  Target out0 [[texture(6)]], Target out1 [[texture(7)]],
                                  Target out2 [[texture(8)]]) {
        if (int(gid.x) >= s.width || int(gid.y) >= s.height) return;
        float share = s.gain;
        out0.write(mix(a0.read(gid), b0.read(gid), share), gid);
        out1.write(mix(a1.read(gid), b1.read(gid), share), gid);
        out2.write(mix(a2.read(gid), b2.read(gid), share), gid);
    }

    // Samples the same strided pixels as FilmScale on CPU, avoiding full-frame readback.
    kernel void film_sample_scale(uint tid [[thread_position_in_grid]],
                                  constant uint4& info [[buffer(0)]], // width, height, colorStep, depthStep
                                  Source colorA [[texture(0)]], Source colorB [[texture(1)]],
                                  Source depthA [[texture(2)]], Source depthB [[texture(3)]],
                                  device float4* outSum [[buffer(1)]],
                                  device float* outDepth [[buffer(2)]]) {
        uint w = info.x, h = info.y;
        uint total = w * h;
        uint cIdx = tid * info.z;
        if (cIdx < total) {
            uint2 p = uint2(cIdx % w, cIdx / w);
            outSum[tid] = colorA.read(p) + colorB.read(p);
        }
        uint dIdx = tid * info.w;
        if (dIdx < total) {
            uint2 p = uint2(dIdx % w, dIdx / w);
            outDepth[tid] = 0.5f * (depthA.read(p).r + depthB.read(p).r);
        }
    }

    // Pass 1a: Separable horizontal 9-tap max of abs(a - b) into scratch texture.
    kernel void film_prepare_hmax(uint2 gid [[thread_position_in_grid]],
                                  constant FilmDenoiseUniforms& u [[buffer(0)]],
                                  Source a [[texture(0)]], Source b [[texture(1)]],
                                  Target hmax [[texture(2)]]) {
    #pragma METAL fp math_mode(relaxed)
        if (int(gid.x) >= u.width || int(gid.y) >= u.height) return;
        float3 best = 0.0f;
        int y = int(gid.y);
        int gx = int(gid.x);
        for (int x = -4; x <= 4; ++x) {
            uint2 q = uint2(uint(clamp(gx + x, 0, u.width - 1)), uint(y));
            best = max(best, abs(a.read(q).rgb - b.read(q).rgb));
        }
        hmax.write(float4(best, 0.0f), gid);
    }

    // A sample far brighter than everything around it in both halves is a stray
    // light path. Limit it to the second brightest neighbor of either half.
    // Also sets a per-16x16 tile flag whenever any firefly energy is removed so
    // film_restore can skip untouched regions (typically 95%+ of the frame).
    kernel void film_prepare(uint2 gid [[thread_position_in_grid]],
                             uint2 tid [[thread_position_in_threadgroup]],
                             uint2 tgid [[threadgroup_position_in_grid]],
                             constant FilmDenoiseUniforms& u [[buffer(0)]],
                             device atomic_uint* tileFlags [[buffer(2)]],
                             Source a [[texture(0)]], Source b [[texture(1)]],
                             Source hmax [[texture(6)]],
                             Target outA [[texture(2)]], Target outB [[texture(3)]],
                             Target variance [[texture(4)]], Target removed [[texture(5)]]) {
    #pragma METAL fp math_mode(relaxed)
        if (int(gid.x) >= u.width || int(gid.y) >= u.height) return;
        float3 first = 0.0f, second = 0.0f;
        int2 p = int2(gid);
        for (int y = -1; y <= 1; ++y) for (int x = -1; x <= 1; ++x) {
            if (x == 0 && y == 0) continue;
            uint2 q = fdAt(p + int2(x, y), u);
            float3 va = a.read(q).rgb;
            second = max(second, min(first, va));
            first = max(first, va);
            float3 vb = b.read(q).rgb;
            second = max(second, min(first, vb));
            first = max(first, vb);
        }
        float4 ca = a.read(gid), cb = b.read(gid);
        // A real highlight can exceed the neighborhood only when both halves
        // are brighter than 'second'. Skip the entire search otherwise. The
        // eight other rows are already reduced. Only this row omits the center.
        float3 agreed = min(ca.rgb, cb.rgb);
        float3 stray = 0.0f;
        if (any(agreed > second)) {
            for (int i = -4; i <= 4; ++i) {
                if (i == 0) continue;
                uint2 q = fdAt(p + int2(i, 0), u);
                stray = max(stray, abs(a.read(q).rgb - b.read(q).rgb));
                stray = max(stray, hmax.read(fdAt(p + int2(0, i), u)).rgb);
            }
        }
        float3 real = select(float3(0.0f), 2.0f * agreed, agreed - second > 1.5f * stray);
        float3 limit = max(second, real);
        float3 limitA = select(limit, ca.rgb, ca.rgb <= 1.5f * limit);
        float3 limitB = select(limit, cb.rgb, cb.rgb <= 1.5f * limit);
        float3 extra = max(ca.rgb - limitA, 0.0f) + max(cb.rgb - limitB, 0.0f);
        float3 rem = 0.5f * min(extra, 8.0f * limit + 0.1f);
        removed.write(float4(rem, 0.0f), gid);
        if (any(rem > 0.0f)) {
            uint tilesX = (uint(u.width) + 15u) >> 4u;
            uint tileIdx = (gid.y >> 4u) * tilesX + (gid.x >> 4u);
            atomic_store_explicit(&tileFlags[tileIdx], 1u, memory_order_relaxed);
        }
        ca.rgb = min(min(ca.rgb, limitA), float3(60000.0f));
        cb.rgb = min(min(cb.rgb, limitB), float3(60000.0f));
        outA.write(ca, gid);
        outB.write(cb, gid);
        float3 d = ca.rgb - cb.rgb;
        variance.write(float4(min(0.5f * d * d, float3(60000.0f)), 0.0f), gid);
    }

    // Separable 7-tap Gaussian variance smoothing (horizontal then vertical) — exact match to 7x7 Gaussian.
    constant float kGauss7[7] = {
        0.22313016f, 0.51341712f, 0.84648172f, 1.0f, 0.84648172f, 0.51341712f, 0.22313016f
    };
    constant float kGauss7InvSum = 1.0f / 4.16605800f;

    kernel void film_smooth_variance_h(uint2 gid [[thread_position_in_grid]],
                                       constant FilmDenoiseUniforms& u [[buffer(0)]],
                                       Source variance [[texture(0)]], Target result [[texture(1)]]) {
    #pragma METAL fp math_mode(relaxed)
        if (int(gid.x) >= u.width || int(gid.y) >= u.height) return;
        float3 sum = 0.0f;
        int gx = int(gid.x);
        for (int x = -3; x <= 3; ++x) {
            uint2 q = uint2(uint(clamp(gx + x, 0, u.width - 1)), gid.y);
            sum += kGauss7[x + 3] * variance.read(q).rgb;
        }
        result.write(float4(sum * kGauss7InvSum, 0.0f), gid);
    }

    kernel void film_smooth_variance_v(uint2 gid [[thread_position_in_grid]],
                                       constant FilmDenoiseUniforms& u [[buffer(0)]],
                                       Source variance [[texture(0)]], Target result [[texture(1)]]) {
    #pragma METAL fp math_mode(relaxed)
        if (int(gid.x) >= u.width || int(gid.y) >= u.height) return;
        float3 sum = 0.0f;
        int gy = int(gid.y);
        for (int y = -3; y <= 3; ++y) {
            uint2 q = uint2(gid.x, uint(clamp(gy + y, 0, u.height - 1)));
            sum += kGauss7[y + 3] * variance.read(q).rgb;
        }
        result.write(float4(sum * kGauss7InvSum, 0.0f), gid);
    }

    // Surface layers carry noise too, through blur, hair and thin edges.
    // Threadgroup-cached 16x8 tile eliminates 95% of redundant feature texture reads.
    kernel void film_clean_features(uint2 gid [[thread_position_in_grid]],
                                    uint2 lid [[thread_position_in_threadgroup]],
                                    uint2 tgid [[threadgroup_position_in_grid]],
                                    constant FilmDenoiseUniforms& u [[buffer(0)]],
                                    Source a0 [[texture(0)]], Source b0 [[texture(1)]],
                                    Source a1 [[texture(2)]], Source b1 [[texture(3)]],
                                    Target out0 [[texture(4)]], Target out1 [[texture(5)]]) {
    #pragma METAL fp math_mode(relaxed)
        // Tile 16x8 + radius 3 halo = 22x14 = 308 pixels
        threadgroup half4 sM0[14][22];
        threadgroup half4 sM1[14][22];
        threadgroup half4 sD0[10][18]; // 16x8 + radius 1 halo = 18x10 for variance
        threadgroup half4 sD1[10][18];

        int2 origin = int2(tgid) * int2(16, 8) - int2(3, 3);
        uint flat = lid.y * 16u + lid.x; // 0..127
        for (uint idx = flat; idx < 308u; idx += 128u) {
            int ty = int(idx / 22u);
            int tx = int(idx % 22u);
            uint2 q = fdAt(origin + int2(tx, ty), u);
            float4 va0 = a0.read(q), vb0 = b0.read(q);
            float4 va1 = a1.read(q), vb1 = b1.read(q);
            sM0[ty][tx] = half4(0.5f * (va0 + vb0));
            sM1[ty][tx] = half4(0.5f * (va1 + vb1));
            if (tx >= 2 && tx < 20 && ty >= 2 && ty < 12) {
                float4 d0 = va0 - vb0, d1 = va1 - vb1;
                sD0[ty - 2][tx - 2] = half4(d0 * d0);
                sD1[ty - 2][tx - 2] = half4(d1 * d1);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        if (int(gid.x) >= u.width || int(gid.y) >= u.height) return;

        float4 var0 = 0.0f, var1 = 0.0f;
        int vx = int(lid.x) + 1, vy = int(lid.y) + 1;
        for (int y = -1; y <= 1; ++y) for (int x = -1; x <= 1; ++x) {
            var0 += float4(sD0[vy + y][vx + x]);
            var1 += float4(sD1[vy + y][vx + x]);
        }
        float4 invVar0 = 1.0f / (2.0f * (var0 * (1.0f / 36.0f)) + 1e-5f);
        float4 invVar1 = 1.0f / (2.0f * (var1 * (1.0f / 36.0f)) + 1e-5f);

        int cx = int(lid.x) + 3, cy = int(lid.y) + 3;
        float4 c0 = float4(sM0[cy][cx]);
        float4 c1 = float4(sM1[cy][cx]);
        float4 sum0 = 0.0f, sum1 = 0.0f;
        float total = 0.0f;
        for (int y = -3; y <= 3; ++y) for (int x = -3; x <= 3; ++x) {
            float4 q0 = float4(sM0[cy + y][cx + x]);
            float4 q1 = float4(sM1[cy + y][cx + x]);
            float4 d0 = q0 - c0, d1 = q1 - c1;
            float4 e0 = d0 * d0 * invVar0, e1 = d1 * d1 * invVar1;
            float distance = max(max(max(e0.x, e0.y), max(e0.z, e0.w)), max(max(e1.x, e1.y), max(e1.z, e1.w)));
            float w = exp(-0.5f * distance);
            sum0 += w * q0;
            sum1 += w * q1;
            total += w;
        }
        float invTotal = 1.0f / total;
        out0.write(sum0 * invTotal, gid);
        out1.write(sum1 * invTotal, gid);
    }

    // A weighted straight-line fit of color against the surface layers and the
    // position. The weights compare small patches of the other half, so the
    // noise in a half never chooses its own neighbors.
    constant int fdTerms = 11;
    constant int fdPairs = fdTerms * (fdTerms + 1) / 2;

    static inline void fdTermsAt(thread half* t, half4 d0, half4 d1, half2 offset) {
        t[0] = 1.0h;
        t[1] = d0.x; t[2] = d0.y; t[3] = d0.z; t[4] = d0.w;
        t[5] = d1.x; t[6] = d1.y; t[7] = d1.z; t[8] = d1.w;
        t[9] = offset.x; t[10] = offset.y;
    }

    // Value of both fits at the center, where every term but the first is zero.
    // The first number of each pair belongs to half A and the second to half B.
    static void fdSolve(thread float2* m, thread float2x3* r, float ridge) {
        float2 lift = ridge * m[0];
        for (int k = 1; k < fdTerms; ++k) m[k * (k + 1) / 2 + k] += lift;
        for (int k = fdTerms - 1; k > 0; --k) {
            int kk = k * (k + 1) / 2;
            float2 inverse = 1.0f / max(m[kk + k], 1e-9f);
            for (int i = 0; i < k; ++i) {
                float2 f = m[kk + i] * inverse;
                int ii = i * (i + 1) / 2;
                for (int j = 0; j <= i; ++j) m[ii + j] -= f * m[kk + j];
                r[i][0] -= f.x * r[k][0];
                r[i][1] -= f.y * r[k][1];
            }
        }
        float2 scale = 1.0f / max(m[0], 1e-9f);
        r[0][0] *= scale.x;
        r[0][1] *= scale.y;
    }

    // Single-half 11x11 solver: halves register/stack footprint vs solving both halves simultaneously,
    // and skips exact-zero off-diagonal rows (e.g. uniform normals/coverage).
    static float3 fdSolveOne(thread const half2* sums, thread const half3* sumC, bool isB, float ridge) {
        float m[fdPairs];
        float3 r[fdTerms];
        for (int i = 0; i < fdPairs; ++i) m[i] = isB ? float(sums[i].y) : float(sums[i].x);
        for (int i = 0; i < fdTerms; ++i) r[i] = float3(sumC[i]);
        float lift = ridge * m[0];
        for (int k = 1; k < fdTerms; ++k) m[k * (k + 1) / 2 + k] += lift;
        for (int k = fdTerms - 1; k > 0; --k) {
            int kk = k * (k + 1) / 2;
            float inverse = 1.0f / max(m[kk + k], 1e-9f);
            for (int i = 0; i < k; ++i) {
                float mki = m[kk + i];
                if (mki == 0.0f) continue;
                float f = mki * inverse;
                int ii = i * (i + 1) / 2;
                for (int j = 0; j <= i; ++j) m[ii + j] -= f * m[kk + j];
                r[i] -= f * r[k];
            }
        }
        return r[0] / max(m[0], 1e-9f);
    }

    // Fast 3x3 solve when all feature differences are identically zero across the window (flat/sky regions).
    static float2x3 fdSolveFlat(thread const half2* sums, thread const half3* sumA, thread const half3* sumB, float ridge) {
        // Indices 0, 9, 10 in lower-triangular storage:
        // (0,0)=0, (9,0)=45, (9,9)=54, (10,0)=55, (10,9)=64, (10,10)=65
        float2 m00 = float2(sums[0]);
        float2 lift = ridge * m00;
        float2 m10 = float2(sums[45]), m11 = float2(sums[54]) + lift;
        float2 m20 = float2(sums[55]), m21 = float2(sums[64]), m22 = float2(sums[65]) + lift;
        float2x3 r0 = float2x3(float3(sumA[0]), float3(sumB[0]));
        float2x3 r1 = float2x3(float3(sumA[9]), float3(sumB[9]));
        float2x3 r2 = float2x3(float3(sumA[10]), float3(sumB[10]));

        float2 inv2 = 1.0f / max(m22, 1e-9f);
        float2 f02 = m20 * inv2, f12 = m21 * inv2;
        m00 -= f02 * m20;
        m10 -= f12 * m20;
        m11 -= f12 * m21;
        r0[0] -= f02.x * r2[0]; r0[1] -= f02.y * r2[1];
        r1[0] -= f12.x * r2[0]; r1[1] -= f12.y * r2[1];

        float2 inv1 = 1.0f / max(m11, 1e-9f);
        float2 f01 = m10 * inv1;
        m00 -= f01 * m10;
        r0[0] -= f01.x * r1[0]; r0[1] -= f01.y * r1[1];

        float2 scale = 1.0f / max(m00, 1e-9f);
        return float2x3(r0[0] * scale.x, r0[1] * scale.y);
    }

    // Threadgroup-cooperative separable patch-distance regression kernel for standard R <= 4, P <= 2.
    // Uses 16x8 tiles (4.38x halo ratio) with double-buffered diffBuf + hSumBuf + TG-cached f0/f1 (19.6 KB TG SRAM).
    kernel void film_regress_fast(uint2 gid [[thread_position_in_grid]],
                                  uint2 lid [[thread_position_in_threadgroup]],
                                  uint2 tgid [[threadgroup_position_in_grid]],
                                  constant FilmDenoiseUniforms& u [[buffer(0)]],
                                  constant int& rowStart [[buffer(1)]],
                                  Source a [[texture(0)]], Source b [[texture(1)]],
                                  Source variance [[texture(2)]],
                                  Source f0 [[texture(3)]], Source f1 [[texture(4)]],
                                  Target outA [[texture(5)]], Target outB [[texture(6)]]) {
    #pragma METAL fp math_mode(relaxed)
        // Tile 16x8, max R=4, max P=2 => max halo H = 6 => tile footprint 28x20 = 560 pixels!
        // Features only need R halo => 24x16 = 384 pixels (6,144 B in half4).
        // Total TG memory: 13,536 + 6,144 = 19,680 bytes (< 32 KB Apple Silicon TG limit).
        threadgroup packed_half3 sA[20][28];
        threadgroup packed_half3 sB[20][28];
        threadgroup packed_half3 sV[20][28];
        threadgroup half4 sF0[16][24];
        threadgroup half4 sF1[16][24];
        threadgroup half2 diffBuf[2][12][20]; // double-buffered (16 + 2*P) x (8 + 2*P)
        threadgroup half2 hSumBuf[2][12][16]; // double-buffered 16 x (8 + 2*P)

        const int R = u.windowRadius;
        const int P = u.patchRadius;
        const int H = R + P; // <= 6
        const int tileW = 16 + 2 * H;
        const int tileH = 8 + 2 * H;
        const int fTileW = 16 + 2 * R;
        const int fTileH = 8 + 2 * R;
        const int2 tileOrigin = int2(int(tgid.x) * 16, int(tgid.y) * 8 + rowStart) - int2(H, H);
        const int2 fOrigin = int2(int(tgid.x) * 16, int(tgid.y) * 8 + rowStart) - int2(R, R);
        const uint flat = lid.y * 16u + lid.x; // 0..127

        const int totalLoad = tileW * tileH;
        for (int idx = int(flat); idx < totalLoad; idx += 128) {
            int ty = idx / tileW;
            int tx = idx - ty * tileW;
            uint2 q = fdAt(tileOrigin + int2(tx, ty), u);
            sA[ty][tx] = packed_half3(a.read(q).rgb);
            sB[ty][tx] = packed_half3(b.read(q).rgb);
            sV[ty][tx] = packed_half3(variance.read(q).rgb);
        }
        const int totalFLoad = fTileW * fTileH;
        for (int idx = int(flat); idx < totalFLoad; idx += 128) {
            int fy = idx / fTileW;
            int fx = idx - fy * fTileW;
            uint2 q = fdAt(fOrigin + int2(fx, fy), u);
            sF0[fy][fx] = half4(f0.read(q));
            sF1[fy][fx] = half4(f1.read(q));
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        int2 p = int2(int(gid.x), int(gid.y) + rowStart);
        bool inBounds = (p.x < u.width && p.y < u.height);

        half2 sums[fdPairs];
        half3 sumA[fdTerms], sumB[fdTerms];
        for (int i = 0; i < fdPairs; ++i) sums[i] = 0;
        for (int i = 0; i < fdTerms; ++i) { sumA[i] = 0; sumB[i] = 0; }

        int cx = int(lid.x) + H;
        int cy = int(lid.y) + H;
        int fcx = int(lid.x) + R;
        int fcy = int(lid.y) + R;
        float3 center = inBounds ? max(float3(sA[cy][cx]), float3(sB[cy][cx])) : float3(1.0f);
        float bright = max(1.0f, max(center.r, max(center.g, center.b)));
        float invBright = 1.0f / bright;
        float limit = 60000.0f / float((2 * R + 1) * (2 * R + 1));
        float4 c0 = inBounds ? float4(sF0[fcy][fcx]) : float4(0.0f);
        float4 c1 = inBounds ? float4(sF1[fcy][fcx]) : float4(0.0f);
        float scale = 1.0f / float(max(R, 1));
        half k2 = half(u.colorStrength * u.colorStrength);
        float invPatchCount = 1.0f / (float((2 * P + 1) * (2 * P + 1)) * 3.0f);

        const int diffW = 16 + 2 * P;
        const int diffH = 8 + 2 * P;
        const int diffTotal = diffW * diffH;
        const int hSumTotal = 16 * diffH;
        bool hasFeatureVariation = false;

        if (inBounds) {
            half3 cA = half3(min(float3(sA[cy][cx]) * invBright, limit));
            half3 cB = half3(min(float3(sB[cy][cx]) * invBright, limit));
            sums[0] = half2(1.0h, 1.0h);
            sumA[0] = cA;
            sumB[0] = cB;
        }

        uint dbuf = 0u;
        for (int oy = -R; oy <= R; ++oy) {
            for (int ox = -R; ox <= R; ++ox) {
                if (ox == 0 && oy == 0) continue;

                // 1. Cooperative pixel-wise patch distance into diffBuf[dbuf][diffH][diffW]
                for (int idx = int(flat); idx < diffTotal; idx += 128) {
                    int dy = idx / diffW;
                    int dx = idx - dy * diffW;
                    int sy = dy + R;
                    int sx = dx + R;
                    int ty = sy + oy;
                    int tx = sx + ox;
                    float3 vs = clamp(float3(sV[sy][sx]), 0.0f, 60000.0f);
                    float3 vt = clamp(float3(sV[ty][tx]), 0.0f, 60000.0f);
                    float3 noise = vs + min(vs, vt);
                    float3 invDen = 1.0f / (1e-7f + float(k2) * (vs + vt));
                    float3 da = float3(sA[sy][sx]) - float3(sA[ty][tx]);
                    float3 db = float3(sB[sy][sx]) - float3(sB[ty][tx]);
                    float dA = dot((da * da - noise) * invDen, 1.0f);
                    float dB = dot((db * db - noise) * invDen, 1.0f);
                    dA = isfinite(dA) ? clamp(dA, -1000.0f, 1000.0f) : 1000.0f;
                    dB = isfinite(dB) ? clamp(dB, -1000.0f, 1000.0f) : 1000.0f;
                    diffBuf[dbuf][dy][dx] = half2(half(dA), half(dB));
                }
                threadgroup_barrier(mem_flags::mem_threadgroup);

                // 2. Cooperative horizontal (2P+1)-tap sum into hSumBuf[dbuf][diffH][16]
                for (int idx = int(flat); idx < hSumTotal; idx += 128) {
                    int dy = idx >> 4;
                    int dx = idx & 15;
                    half2 acc = half2(0.0h);
                    for (int i = 0; i <= 2 * P; ++i) {
                        acc += diffBuf[dbuf][dy][dx + i];
                    }
                    hSumBuf[dbuf][dy][dx] = acc;
                }
                threadgroup_barrier(mem_flags::mem_threadgroup);

                // 3. Per-pixel vertical (2P+1)-tap sum + feature weight + normal-equation accumulation
                if (inBounds) {
                    int2 q = p + int2(ox, oy);
                    if (q.x >= 0 && q.y >= 0 && q.x < u.width && q.y < u.height) {
                        float4 d0 = float4(sF0[fcy + oy][fcx + ox]) - c0;
                        float4 d1 = float4(sF1[fcy + oy][fcx + ox]) - c1;
                        float feature = dot(d0, d0) + dot(d1, d1);
                        float wf = exp(-feature * u.featureStrength);
                        if (wf >= 0.005f) {
                            half2 patchSum = half2(0.0h);
                            int lx = int(lid.x);
                            int ly = int(lid.y);
                            for (int j = 0; j <= 2 * P; ++j) {
                                patchSum += hSumBuf[dbuf][ly + j][lx];
                            }
                            float wa = wf * exp(-max(float(patchSum.y) * invPatchCount, 0.0f));
                            float wb = wf * exp(-max(float(patchSum.x) * invPatchCount, 0.0f));
                            if (max(wa, wb) >= 1e-4f) {
                                half3 colorA = half3(min(float3(sA[cy + oy][cx + ox]) * invBright, limit));
                                half3 colorB = half3(min(float3(sB[cy + oy][cx + ox]) * invBright, limit));
                                half2 wPair = half2(half(wa), half(wb));
                                half oxH = half(float(ox) * scale);
                                half oyH = half(float(oy) * scale);
                                if (feature <= 1e-7f) {
                                    sums[0]  += wPair;
                                    sums[45] += wPair * oxH;
                                    sums[54] += wPair * (oxH * oxH);
                                    sums[55] += wPair * oyH;
                                    sums[64] += wPair * (oyH * oxH);
                                    sums[65] += wPair * (oyH * oyH);
                                    sumA[0]  += wPair.x * colorA;
                                    sumB[0]  += wPair.y * colorB;
                                    sumA[9]  += (wPair.x * oxH) * colorA;
                                    sumB[9]  += (wPair.y * oxH) * colorB;
                                    sumA[10] += (wPair.x * oyH) * colorA;
                                    sumB[10] += (wPair.y * oyH) * colorB;
                                } else {
                                    hasFeatureVariation = true;
                                    half t[fdTerms];
                                    fdTermsAt(t, half4(d0), half4(d1), half2(oxH, oyH));
                                    sums[0] += wPair;
                                    sumA[0] += wPair.x * colorA;
                                    sumB[0] += wPair.y * colorB;
                                    for (int i = 1; i < fdTerms; ++i) {
                                        half ti = t[i];
                                        if (abs(ti) <= 1e-3h) continue;
                                        half2 weighted = wPair * ti;
                                        int rowBase = i * (i + 1) / 2;
                                        sums[rowBase] += weighted;
                                        for (int j = 1; j <= i; ++j) {
                                            half tj = t[j];
                                            if (abs(tj) > 1e-3h) sums[rowBase + j] += weighted * tj;
                                        }
                                        sumA[i] += weighted.x * colorA;
                                        sumB[i] += weighted.y * colorB;
                                    }
                                }
                            }
                        }
                    }
                }
                dbuf ^= 1u;
            }
        }

        if (!inBounds) return;
        float3 resA, resB;
        if (!hasFeatureVariation) {
            float2x3 res = fdSolveFlat(sums, sumA, sumB, u.ridge);
            resA = res[0];
            resB = res[1];
        } else {
            resA = fdSolveOne(sums, sumA, false, u.ridge);
            resB = fdSolveOne(sums, sumB, true, u.ridge);
        }
        outA.write(float4(max(resA, 0.0f) * bright, a.read(uint2(p)).a), uint2(p));
        outB.write(float4(max(resB, 0.0f) * bright, b.read(uint2(p)).a), uint2(p));
    }

    // Fallback general regression kernel for custom caller settings with R > 4 or P > 2.
    kernel void film_regress(uint2 gid [[thread_position_in_grid]],
                             constant FilmDenoiseUniforms& u [[buffer(0)]],
                             constant int& rowStart [[buffer(1)]],
                             Source a [[texture(0)]], Source b [[texture(1)]],
                             Source variance [[texture(2)]],
                             Source f0 [[texture(3)]], Source f1 [[texture(4)]],
                             Target outA [[texture(5)]], Target outB [[texture(6)]]) {
    #pragma METAL fp math_mode(relaxed)
        int2 p = int2(gid) + int2(0, rowStart);
        if (p.x >= u.width || p.y >= u.height) return;
        half2 sums[fdPairs];
        half3 sumA[fdTerms], sumB[fdTerms];
        for (int i = 0; i < fdPairs; ++i) sums[i] = 0;
        for (int i = 0; i < fdTerms; ++i) { sumA[i] = 0; sumB[i] = 0; }
        float3 center = max(a.read(uint2(p)).rgb, b.read(uint2(p)).rgb);
        float bright = max(1.0f, max(center.r, max(center.g, center.b)));
        float limit = 60000.0f / float((2 * u.windowRadius + 1) * (2 * u.windowRadius + 1));
        float4 c0 = f0.read(uint2(p)), c1 = f1.read(uint2(p));
        int R = u.windowRadius, P = u.patchRadius;
        float scale = 1.0f / float(max(R, 1));
        float k2 = u.colorStrength * u.colorStrength;
        float patchCount = float((2 * P + 1) * (2 * P + 1)) * 3.0f;

        for (int y = -R; y <= R; ++y) for (int x = -R; x <= R; ++x) {
            int2 q = p + int2(x, y);
            if (any(q < int2(0)) || q.x >= u.width || q.y >= u.height) continue;
            float4 d0 = f0.read(uint2(q)) - c0, d1 = f1.read(uint2(q)) - c1;
            float feature = dot(d0, d0) + dot(d1, d1);
            float wf = exp(-feature * u.featureStrength);
            if (wf < 0.005f) continue;
            float distA = 0.0f, distB = 0.0f;
            for (int j = -P; j <= P; ++j) for (int i = -P; i <= P; ++i) {
                uint2 s = fdAt(p + int2(i, j), u), t = fdAt(q + int2(i, j), u);
                float3 vs = clamp(variance.read(s).rgb, 0.0f, 60000.0f);
                float3 vt = clamp(variance.read(t).rgb, 0.0f, 60000.0f);
                float3 noise = vs + min(vs, vt);
                float3 denominator = 1e-7f + k2 * (vs + vt);
                float3 da = a.read(s).rgb - a.read(t).rgb;
                float3 db = b.read(s).rgb - b.read(t).rgb;
                float termA = dot((da * da - noise) / denominator, 1.0f);
                float termB = dot((db * db - noise) / denominator, 1.0f);
                distA += isfinite(termA) ? termA : 1000.0f;
                distB += isfinite(termB) ? termB : 1000.0f;
            }
            float wa = wf * exp(-max(distB / patchCount, 0.0f));
            float wb = wf * exp(-max(distA / patchCount, 0.0f));
            if (max(wa, wb) < 1e-4f) continue;
            half t[fdTerms];
            fdTermsAt(t, half4(d0), half4(d1), half2(float2(x, y) * scale));
            half3 colorA = half3(min(a.read(uint2(q)).rgb / bright, limit));
            half3 colorB = half3(min(b.read(uint2(q)).rgb / bright, limit));
            int n = 0;
            for (int i = 0; i < fdTerms; ++i) {
                half2 weighted = half2(wa, wb) * t[i];
                for (int j = 0; j <= i; ++j, ++n) sums[n] += weighted * t[j];
                sumA[i] += weighted.x * colorA;
                sumB[i] += weighted.y * colorB;
            }
        }
        float2 m[fdPairs];
        float2x3 r[fdTerms];
        for (int i = 0; i < fdPairs; ++i) m[i] = float2(sums[i]);
        for (int i = 0; i < fdTerms; ++i) r[i] = float2x3(float3(sumA[i]), float3(sumB[i]));
        fdSolve(m, r, u.ridge);
        outA.write(float4(max(r[0][0], 0.0f) * bright, a.read(uint2(p)).a), uint2(p));
        outB.write(float4(max(r[0][1], 0.0f) * bright, b.read(uint2(p)).a), uint2(p));
    }

    // A speck stands alone in one half only. A real sparkle is in both, so it stays.
    kernel void film_despeckle(uint2 gid [[thread_position_in_grid]],
                               constant FilmDenoiseUniforms& u [[buffer(0)]],
                               Source a [[texture(0)]], Source b [[texture(1)]],
                               Target outA [[texture(2)]], Target outB [[texture(3)]]) {
    #pragma METAL fp math_mode(relaxed)
        if (int(gid.x) >= u.width || int(gid.y) >= u.height) return;
        float3 first = 0.0f, second = 0.0f;
        int2 p = int2(gid);
        for (int y = -1; y <= 1; ++y) for (int x = -1; x <= 1; ++x) {
            if (x == 0 && y == 0) continue;
            uint2 q = fdAt(p + int2(x, y), u);
            float3 v = min(a.read(q).rgb, b.read(q).rgb);
            second = max(second, min(first, v));
            first = max(first, v);
        }
        float4 ca = a.read(gid), cb = b.read(gid);
        float3 limit = max(second, min(ca.rgb, cb.rgb)) * 1.1f;
        outA.write(float4(min(ca.rgb, limit), ca.a), gid);
        outB.write(float4(min(cb.rgb, limit), cb.a), gid);
    }

    // Gives back the light of removed strays, evenly over nearby places on the same surface.
    // Skips 21x21 bilateral loop immediately when the 3x3 neighborhood of 16x16 tiles has zero removed light.
    kernel void film_restore(uint2 gid [[thread_position_in_grid]],
                             constant FilmDenoiseUniforms& u [[buffer(0)]],
                             device const uint* tileFlags [[buffer(2)]],
                             Source removed [[texture(0)]],
                             Source f0 [[texture(1)]], Source f1 [[texture(2)]],
                             Target result [[texture(3)]]) {
    #pragma METAL fp math_mode(relaxed)
        if (int(gid.x) >= u.width || int(gid.y) >= u.height) return;
        int tilesX = (u.width + 15) >> 4;
        int tilesY = (u.height + 15) >> 4;
        int tx = int(gid.x) >> 4;
        int ty = int(gid.y) >> 4;
        uint hasAny = 0u;
        for (int dy = -1; dy <= 1; ++dy) {
            int ny = clamp(ty + dy, 0, tilesY - 1);
            for (int dx = -1; dx <= 1; ++dx) {
                int nx = clamp(tx + dx, 0, tilesX - 1);
                hasAny |= tileFlags[ny * tilesX + nx];
            }
        }
        if (hasAny == 0u) {
            result.write(float4(0.0f), gid);
            return;
        }
        float4 c0 = f0.read(gid), c1 = f1.read(gid);
        float3 sum = 0.0f;
        float total = 0.0f;
        int2 p = int2(gid);
        for (int y = -10; y <= 10; ++y) for (int x = -10; x <= 10; ++x) {
            uint2 q = fdAt(p + int2(x, y), u);
            float4 d0 = f0.read(q) - c0, d1 = f1.read(q) - c1;
            float w = exp(-(dot(d0, d0) + dot(d1, d1)) * 20.0f - float(x * x + y * y) * (1.0f / 60.0f));
            sum += w * removed.read(q).rgb;
            total += w;
        }
        result.write(float4(sum / total, 0.0f), gid);
    }

    // The two filtered halves still differ where noise is left.
    // A last small average, guided by that difference, removes it.
    // When padding > 0, also divides RGB by padding (the FilmScale gain) directly on GPU!
    kernel void film_finish(uint2 gid [[thread_position_in_grid]],
                            constant FilmDenoiseUniforms& u [[buffer(0)]],
                            Source a [[texture(0)]], Source b [[texture(1)]],
                            Source f0 [[texture(2)]], Source f1 [[texture(3)]],
                            Source restored [[texture(4)]], Target result [[texture(5)]]) {
    #pragma METAL fp math_mode(relaxed)
        if (int(gid.x) >= u.width || int(gid.y) >= u.height) return;
        float3 residual = 0.0f;
        int2 p = int2(gid);
        for (int y = -2; y <= 2; ++y) for (int x = -2; x <= 2; ++x) {
            uint2 q = fdAt(p + int2(x, y), u);
            float3 d = a.read(q).rgb - b.read(q).rgb;
            residual += d * d;
        }
        residual *= 0.01f; // 25 pixels, and a quarter of the squared difference
        float4 ca = a.read(gid), cb = b.read(gid);
        float3 center = 0.5f * (ca.rgb + cb.rgb);
        float4 c0 = f0.read(gid), c1 = f1.read(gid);
        float3 sum = 0.0f;
        float total = 0.0f;
        for (int y = -2; y <= 2; ++y) for (int x = -2; x <= 2; ++x) {
            uint2 q = fdAt(p + int2(x, y), u);
            float3 value = 0.5f * (a.read(q).rgb + b.read(q).rgb);
            float3 d = value - center;
            float4 d0 = f0.read(q) - c0, d1 = f1.read(q) - c1;
            float w = exp(-dot(d * d / (2.0f * residual + 1e-7f), 1.0f) * (1.0f / 3.0f)
                          - (dot(d0, d0) + dot(d1, d1)) * 200.0f - float(x * x + y * y) * 0.25f);
            sum += w * value;
            total += w;
        }
        float invGain = u.padding > 0.0f ? (1.0f / u.padding) : 1.0f;
        result.write(float4((sum / total + restored.read(gid).rgb) * invGain, 0.5f * (ca.a + cb.a)), gid);
    }
    """
}
